/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef HOST4_AUDIO_H
#define HOST4_AUDIO_H

#include <features/features_cpu.h>

/* Owned by the emulation loop. Never reconfigure a driver in its callback. */
typedef struct {
   int64_t next_check;
   size_t underruns;
   unsigned original_ms, target_ms, underrun_windows;
   bool original_threaded, short_period, warming_up;
} host4_audio_t;

static bool host4_audio_due(host4_audio_t *state)
{
   int64_t now = cpu_features_get_time_usec();
   if (now < state->next_check)
      return false;
   state->next_check = now + 1000000;
   if (runloop_state_get_ptr()->flags & (RUNLOOP_FLAG_PAUSED |
            RUNLOOP_FLAG_FASTMOTION | RUNLOOP_FLAG_SLOWMOTION))
   {
      state->underrun_windows = 0;
      state->underruns = audio_driver_get_underruns();
      return false;
   }
   return true;
}

static void host4_audio_update(host4_audio_t *state, double period_ms, bool route_changed)
{
   settings_t *settings = config_get_ptr();
   size_t count = audio_driver_get_underruns();
   unsigned target = state->target_ms;
   if (!state->original_ms)
   {
      state->original_ms = settings->uints.audio_latency;
      state->original_threaded = settings->bools.audio_threaded_pipeline;
      state->warming_up = true;
      route_changed = true;
   }
   else if (state->warming_up)
   {
      /* Use the first window as a baseline so startup stalls don't trigger fallback. */
      state->underruns = count;
      state->warming_up = false;
   }

   bool short_period = period_ms > 0 && period_ms <= 5.0;
   /* CoreAudio sizes the ring from the full request. AAudio first
    * subtracts the device buffer negotiated by RetroArch. */
   double device_ms = 0;
#ifdef ANDROID
   device_ms = audio_driver_get_device_latency_ms();
   if (device_ms <= 0)
      device_ms = period_ms * 2;
#endif
   if (route_changed || short_period != state->short_period)
   {
      state->short_period = short_period;
      state->underrun_windows = 0;
      double fps = video_driver_get_original_fps();
      target = state->original_ms;
      /* RA still enforces any larger minimum requested by the core. */
      if (short_period && fps >= 50 && fps <= 120)
      {
         /* Leave one frame and a spare callback, with at least four
          * periods so a half-full ring can cover two callbacks. */
         double ring_ms = MAX(1000.0 / fps + period_ms, period_ms * 4);
         if (device_ms + ring_ms < target)
            target = (unsigned)ceil(device_ms + ring_ms);
      }
   }
   else if (count < state->underruns)
      state->underrun_windows = 0; /* RA reopened the driver. */
   else if (target < state->original_ms && count > state->underruns)
   {
      /* Count affected windows, not callbacks. Two in three seconds
       * catches intermittent stalls without reacting to one burst. */
      if (state->underrun_windows)
      {
         /* A core's minimum may already exceed the intermediate step. */
         double actual_ms = audio_driver_get_buffer_latency_ms() + device_ms;
         target = target < 40 && actual_ms < 40
            ? MIN(40u, state->original_ms) : state->original_ms;
      }
      else
         state->underrun_windows = 2;
   }
   else if (state->underrun_windows)
      state->underrun_windows--;
   state->underruns = count;
   state->target_ms = target;
   bool threaded = target == state->original_ms && state->original_threaded;
   if (settings->uints.audio_latency == target &&
         settings->bools.audio_threaded_pipeline == threaded)
      return;

   configuration_set_uint(settings, settings->uints.audio_latency, target);
   configuration_set_bool(settings, settings->bools.audio_threaded_pipeline, threaded);
   command_event(CMD_EVENT_AUDIO_REINIT, NULL);
   if (!audio_state_get_ptr()->context_audio_data && target != state->original_ms)
   {
      state->target_ms = state->original_ms;
      configuration_set_uint(settings, settings->uints.audio_latency, state->original_ms);
      configuration_set_bool(settings, settings->bools.audio_threaded_pipeline, state->original_threaded);
      command_event(CMD_EVENT_AUDIO_REINIT, NULL);
   }
   state->underrun_windows = 0;
   state->underruns = audio_driver_get_underruns();
}
#endif
