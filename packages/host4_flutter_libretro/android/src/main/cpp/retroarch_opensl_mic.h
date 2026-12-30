/*  RetroArch - A frontend for libretro.
 *  Copyright (C) 2010-2014 - Hans-Kristian Arntzen
 *  Copyright (C) 2011-2017 - Daniel De Matteis
 *
 *  RetroArch is free software: you can redistribute it and/or modify it under the terms
 *  of the GNU General Public License as published by the Free Software Found-
 *  ation, either version 3 of the License, or (at your option) any later version.
 *
 *  RetroArch is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
 *  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
 *  PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with RetroArch.
 *  If not, see <http://www.gnu.org/licenses/>.
 */

/* Backported from RetroArch 2a3ef41f78 audio/drivers/opensl.c.
 * The embedded 92514b4580 driver ABI ends at wait_readable, so use
 * upstream's copying read path without the newer buffer loan callbacks. */
static microphone_driver_t microphone_opensl;

#define SL_MIC_SLOTS 4

typedef struct sl_mic
{
   SLObjectItf engine;
   SLObjectItf recorder;
   SLRecordItf record;
   SLAndroidSimpleBufferQueueItf queue;
   size_t block;
   size_t offset;
   unsigned first;
   int submitted[SL_MIC_SLOTS];
   retro_atomic_int_t take; /* Odd while recording. */
   retro_atomic_int_t failed;
} sl_mic_t;

/* A late completion only wakes a reader. Queue ownership is determined
 * from the live recorder's GetState, never from a callback count. */
static retro_eventcount_t sl_mic_park;
static bool sl_mic_park_ready;

static void sl_mic_callback(SLAndroidSimpleBufferQueueItf queue, void *ctx)
{
   retro_eventcount_notify(&sl_mic_park);
}

static void *sl_mic_init(void)
{
   if (!sl_mic_park_ready)
      sl_mic_park_ready = retro_eventcount_init(&sl_mic_park);
   return sl_mic_park_ready ? &microphone_opensl : NULL;
}

static void sl_mic_free(void *ctx) {}

static void sl_mic_close(void *ctx, void *handle)
{
   sl_mic_t *m = (sl_mic_t*)handle;
   if (!m)
      return;
   if (m->record)
      (*m->record)->SetRecordState(m->record, SL_RECORDSTATE_STOPPED);
   if (m->queue)
      (*m->queue)->Clear(m->queue);
   if (m->recorder)
      SLObjectItf_Destroy(m->recorder);
   if (m->engine)
      SLObjectItf_Destroy(m->engine);
   free(m);
}

static unsigned char *sl_mic_slot(sl_mic_t *m, unsigned i)
{
   return (unsigned char*)(m + 1) + i * m->block;
}

static void *sl_mic_open(void *ctx, const char *device, unsigned rate,
      unsigned latency, unsigned *new_rate)
{
   SLEngineItf engine;
   const SLInterfaceID iid = SL_IID_ANDROIDSIMPLEBUFFERQUEUE;
   const SLboolean required = SL_BOOLEAN_TRUE;
   SLDataLocator_IODevice input = { SL_DATALOCATOR_IODEVICE,
      SL_IODEVICE_AUDIOINPUT, SL_DEFAULTDEVICEID_AUDIOINPUT, NULL };
   SLDataLocator_AndroidSimpleBufferQueue queue = {
      SL_DATALOCATOR_ANDROIDSIMPLEBUFFERQUEUE, SL_MIC_SLOTS };
   SLDataFormat_PCM format = { SL_DATAFORMAT_PCM, 1, 0,
      SL_PCMSAMPLEFORMAT_FIXED_16, SL_PCMSAMPLEFORMAT_FIXED_16,
      SL_SPEAKER_FRONT_CENTER, SL_BYTEORDER_LITTLEENDIAN };
   SLDataSource src = { &input, NULL };
   SLDataSink sink = { &queue, &format };
   sl_mic_t *m;
   unsigned i;
   size_t frames;
   if (!ctx || !new_rate || !rate || rate > 192000 ||
         (device && *device && strcmp(device, "default")) ||
         !frontend_android_microphone_permission())
      return NULL;
   frames = MAX((size_t)1, (size_t)rate * MIN(latency ? latency : 32, 256u)
         / (1000 * SL_MIC_SLOTS));
   m = (sl_mic_t*)calloc(1, sizeof(*m) + SL_MIC_SLOTS * frames * sizeof(int16_t));
   if (!m)
      return NULL;
   m->block = frames * sizeof(int16_t);
   retro_atomic_int_init(&m->take, 0);
   retro_atomic_int_init(&m->failed, 0);
   format.samplesPerSec = rate * 1000;
   if (slCreateEngine(&m->engine, 0, NULL, 0, NULL, NULL) != SL_RESULT_SUCCESS ||
         SLObjectItf_Realize(m->engine, SL_BOOLEAN_FALSE) != SL_RESULT_SUCCESS ||
         SLObjectItf_GetInterface(m->engine, SL_IID_ENGINE, &engine) != SL_RESULT_SUCCESS ||
         (*engine)->CreateAudioRecorder(engine, &m->recorder, &src, &sink, 1,
               &iid, &required) != SL_RESULT_SUCCESS ||
         SLObjectItf_Realize(m->recorder, SL_BOOLEAN_FALSE) != SL_RESULT_SUCCESS ||
         SLObjectItf_GetInterface(m->recorder, SL_IID_RECORD, &m->record) != SL_RESULT_SUCCESS ||
         SLObjectItf_GetInterface(m->recorder, iid, &m->queue) != SL_RESULT_SUCCESS ||
         (*m->queue)->RegisterCallback(m->queue, sl_mic_callback, NULL) != SL_RESULT_SUCCESS)
      goto error;
   for (i = 0; i < SL_MIC_SLOTS; i++)
   {
      m->submitted[i] = 1;
      if ((*m->queue)->Enqueue(m->queue, sl_mic_slot(m, i), m->block) != SL_RESULT_SUCCESS)
         goto error;
   }
   *new_rate = rate;
   return m;
error:
   sl_mic_close(ctx, m);
   return NULL;
}

static bool sl_mic_alive(const void *ctx, const void *handle)
{
   const sl_mic_t *m = (const sl_mic_t*)handle;
   return m && (retro_atomic_load_acquire_int(&m->take) & 1) &&
         !retro_atomic_load_acquire_int(&m->failed);
}

static bool sl_mic_state(void *handle, bool active)
{
   sl_mic_t *m = (sl_mic_t*)handle;
   int take;
   if (!m || retro_atomic_load_acquire_int(&m->failed))
      return false;
   take = retro_atomic_load_acquire_int(&m->take);
   if ((bool)(take & 1) == active)
      return true;
   if ((*m->record)->SetRecordState(m->record,
            active ? SL_RECORDSTATE_RECORDING : SL_RECORDSTATE_STOPPED) != SL_RESULT_SUCCESS)
      return false;
   retro_atomic_store_release_int(&m->take, (take + 1u) & INT_MAX);
   retro_eventcount_notify(&sl_mic_park);
   return true;
}

static bool sl_mic_start(void *ctx, void *handle) { return sl_mic_state(handle, true); }
static bool sl_mic_stop(void *ctx, void *handle) { return sl_mic_state(handle, false); }

/* Reader owns first and offset. A completed slot stays out of the
 * device queue through the final release, even if control restarts. */
static void sl_mic_release(void *handle, size_t len)
{
   sl_mic_t *m = (sl_mic_t*)handle;
   unsigned i = m->first;
   m->offset += len;
   if (m->offset != m->block)
      return;
   m->submitted[i] = retro_atomic_load_acquire_int(&m->take);
   if ((*m->queue)->Enqueue(m->queue, sl_mic_slot(m, i), m->block) != SL_RESULT_SUCCESS)
      retro_atomic_store_release_int(&m->failed, 1);
   m->first = (i + 1) % SL_MIC_SLOTS;
   m->offset = 0;
}

static size_t sl_mic_available(sl_mic_t *m)
{
   SLAndroidSimpleBufferQueueState state;
   unsigned ready;
   int take = retro_atomic_load_acquire_int(&m->take);
   if (!(take & 1) || retro_atomic_load_acquire_int(&m->failed) ||
         (*m->queue)->GetState(m->queue, &state) != SL_RESULT_SUCCESS ||
         state.count > SL_MIC_SLOTS)
      return 0;
   ready = SL_MIC_SLOTS - state.count;
   while (ready && m->submitted[m->first] != take)
   {
      sl_mic_release(m, m->block - m->offset);
      ready--;
   }
   return ready ? m->block - m->offset : 0;
}

static size_t sl_mic_wait(void *ctx, void *handle, size_t len)
{
   sl_mic_t *m = (sl_mic_t*)handle;
   size_t avail;
   if (!m)
      return 0;
   avail = sl_mic_available(m);
   if (!avail && sl_mic_alive(ctx, m))
   {
      int key = retro_eventcount_prepare_wait(&sl_mic_park);
      avail = sl_mic_available(m);
      if (avail || !sl_mic_alive(ctx, m))
         retro_eventcount_cancel_wait(&sl_mic_park);
      else
      {
         retro_eventcount_commit_wait_timeout(&sl_mic_park, key, 10000);
         avail = sl_mic_available(m);
      }
   }
   return avail;
}

static int sl_mic_read(void *ctx, void *handle, void *dst, size_t len)
{
   sl_mic_t *m = (sl_mic_t*)handle;
   size_t avail;
   if (!m || !dst)
      return -1;
   avail = sl_mic_available(m);
   len = MIN(len, avail) & ~(size_t)1;
   if (len)
   {
      memcpy(dst, sl_mic_slot(m, m->first) + m->offset, len);
      sl_mic_release(m, len);
   }
   return (int)len;
}

static microphone_driver_t microphone_opensl = {
   sl_mic_init, sl_mic_free, sl_mic_read, "opensl", NULL, NULL,
   sl_mic_open, sl_mic_close, sl_mic_alive, sl_mic_start, sl_mic_stop,
   NULL, sl_mic_wait
};
