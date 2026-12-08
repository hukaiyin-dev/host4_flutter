/* SPDX-License-Identifier: GPL-3.0-or-later */

#include "griffin/griffin.c"
#include <android/native_window_jni.h>

#define HOST4_JNI(method) Java_com_host4_libretro_RetroArchSession_##method
#define HOST4_PLAYERS 4

static const char *const host4_buttons[] = {
   "b", "y", "select", "start", "up", "down", "left", "right",
   "a", "x", "l", "r", "l2", "r2", "l3", "r3"
};

static struct {
   struct android_app app;
   ANativeActivity context;
   ANativeWindow *window;
   char config_path[PATH_MAX_LENGTH];
   bool initialized_lifecycle;
   JNIEnv *env;
   jobject session;
   jmethodID dispatch;
   jmethodID ready;
   jbyteArray initial_sram;
   jbyteArray initial_state;
   bool deinitialized;
   bool running;
   bool presented;
   bool failed;
   uint64_t first_frame_count;
} host4;

/* NativeActivity shutdown would exit the Launcher process. */
static void host4_use_cli(int *argc, char *argv[], void *data, void *params)
{
   /* A NULL hook would replace the supplied argv. */
}

static void host4_deinit(void *data)
{
   host4.deinitialized = true;
}

static frontend_ctx_driver_t host4_platform = {
   .environment_get = host4_use_cli,
   .deinit = host4_deinit,
   .get_display_type = frontend_unix_get_display_type,
   .get_architecture = frontend_unix_get_arch,
   .ident = "android"
};

static bool host4_path(JNIEnv *env, jstring value, char *path, size_t capacity)
{
   if (!value)
      return false;
   jsize units = (*env)->GetStringLength(env, value);
   const jchar *chars = (*env)->GetStringChars(env, value, NULL);
   if (!chars)
      return false;
   size_t bytes = 0;
   bool ok = utf16_conv_utf8(NULL, &bytes, chars, units)
      && bytes > 0 && bytes < capacity
      && utf16_conv_utf8((uint8_t*)path, &bytes, chars, units);
   (*env)->ReleaseStringChars(env, value, chars);
   if (!ok)
      return false;
   path[bytes] = '\0';
   return path[0] == '/' && !memchr(path, '\0', bytes);
}

static bool host4_config(const char *system, const char *save)
{
   int n = snprintf(host4.config_path, sizeof(host4.config_path),
         "%s/.host4-retroarch-XXXXXX", save);
   if (n < 0 || (size_t)n >= sizeof(host4.config_path))
   {
      host4.config_path[0] = '\0';
      return false;
   }
   int fd = mkstemp(host4.config_path);
   if (fd < 0)
   {
      host4.config_path[0] = '\0';
      return false;
   }
   close(fd);
   config_file_set_io_default(config_file_io_filestream());
   config_file_t *cfg = config_file_new_alloc();
   if (!cfg)
      return false;
   config_set_string(cfg, "video_driver", "gl");
   config_set_string(cfg, "video_context_driver", "egl_android");
   config_set_string(cfg, "video_threaded", "false");
   config_set_string(cfg, "audio_driver", "opensl");
   config_set_string(cfg, "input_driver", "null");
   config_set_string(cfg, "input_joypad_driver", "android");
   config_set_string(cfg, "input_sensors_enable", "false");
   config_set_string(cfg, "pause_nonactive", "false");
   config_set_string(cfg, "config_save_on_exit", "false");
   config_set_string(cfg, "history_list_enable", "false");
   config_set_string(cfg, "content_runtime_log", "false");
   config_set_string(cfg, "content_runtime_log_aggregate", "false");
   config_set_string(cfg, "savestate_auto_save", "false");
   config_set_string(cfg, "savestate_auto_load", "false");
   config_set_string(cfg, "autosave_interval", "0");
   config_set_string(cfg, "video_font_enable", "false");
   config_set_string(cfg, "system_directory", system);
   config_set_string(cfg, "savefile_directory", save);
   config_set_string(cfg, "savestate_directory", save);
   config_set_uint(cfg, "input_max_users", HOST4_PLAYERS);
   for (unsigned p = 0; p < HOST4_PLAYERS; ++p)
   {
      char key[64];
      snprintf(key, sizeof(key), "input_player%u_joypad_index", p + 1);
      config_set_uint(cfg, key, p);
      for (unsigned i = 0; i < ARRAY_SIZE(host4_buttons); ++i)
      {
         snprintf(key, sizeof(key), "input_player%u_%s_btn", p + 1, host4_buttons[i]);
         config_set_uint(cfg, key, i);
      }
      const char *const axes[] = {"l_x", "l_y", "r_x", "r_y"};
      for (unsigned i = 0; i < ARRAY_SIZE(axes); ++i)
      {
         char value[8];
         snprintf(key, sizeof(key), "input_player%u_%s_minus_axis", p + 1, axes[i]);
         snprintf(value, sizeof(value), "-%u", i);
         config_set_string(cfg, key, value);
         snprintf(key, sizeof(key), "input_player%u_%s_plus_axis", p + 1, axes[i]);
         snprintf(value, sizeof(value), "+%u", i);
         config_set_string(cfg, key, value);
      }
   }
   bool ok = config_file_write(cfg, host4.config_path, false);
   config_file_free(cfg);
   return ok;
}

static void host4_stop(JNIEnv *env)
{
   host4.running = false;
   if (host4.initialized_lifecycle)
   {
      android_lifecycle_window_retire(&host4.app.lc);
      android_lifecycle_free(&host4.app.lc);
   }
   g_android = NULL;
   if (host4.window)
      ANativeWindow_release(host4.window);
   if (host4.context.clazz)
      (*env)->DeleteGlobalRef(env, host4.context.clazz);
   if (*host4.config_path)
      unlink(host4.config_path);
   memset(&host4, 0, sizeof(host4));
   for (unsigned p = 0; p < HOST4_PLAYERS; ++p)
      memset(android_input_pad_view(p), 0, sizeof(input_pad_view_t));
}

static int commands_pending;

static bool host4_restore(JNIEnv *env)
{
   runloop_state_t *loop = runloop_state_get_ptr();
   if (loop->current_core_type != CORE_TYPE_PLAIN
         || !(loop->current_core.flags & RETRO_CORE_FLAG_GAME_LOADED)
         || !string_is_equal(video_driver_get_ident(), "gl")
         || !string_is_equal(audio_driver_get_ident(), "opensl")
         || !audio_state_get_ptr()->context_audio_data)
      return false;

   jbyteArray sram = host4.initial_sram;
   if (sram && (*env)->GetArrayLength(env, sram) > 0)
   {
      retro_ctx_memory_info_t memory = {.id = RETRO_MEMORY_SAVE_RAM};
      if (!core_get_memory(&memory) || !memory.data
            || memory.size != (size_t)(*env)->GetArrayLength(env, sram))
         return false;
      (*env)->GetByteArrayRegion(env, sram, 0, (jsize)memory.size, memory.data);
      if ((*env)->ExceptionCheck(env))
         return false;
   }
   jbyteArray state = host4.initial_state;
   if (state)
   {
      jbyte *bytes = (*env)->GetByteArrayElements(env, state, NULL);
      if (!bytes)
         return false;
      bool ok = content_deserialize_state(bytes, (*env)->GetArrayLength(env, state));
      (*env)->ReleaseByteArrayElements(env, state, bytes, JNI_ABORT);
      if (!ok)
         return false;
   }
   return true;
}

static void host4_process_events(void)
{
   JNIEnv *env = host4.env;
   if (!host4.running)
   {
      if (!host4_restore(env))
         goto fail;
      host4.running = true;
      host4.first_frame_count = video_driver_get_frame_count();
   }
   if (!host4.presented && video_driver_get_frame_count() != host4.first_frame_count
         && video_driver_cached_frame_info(NULL, NULL, NULL))
   {
      host4.presented = true;
      (*env)->CallVoidMethod(env, host4.session, host4.ready);
   }
   if (__atomic_exchange_n(&commands_pending, 0, __ATOMIC_ACQ_REL))
      (*env)->CallVoidMethod(env, host4.session, host4.dispatch);
   if (!(video_state_get_ptr()->main_flags & VIDEO_FLAG_ACTIVE) || (*env)->ExceptionCheck(env))
      goto fail;
   return;
fail:
   host4.failed = true;
   command_event(CMD_EVENT_QUIT, NULL);
}

static ui_application_t host4_application = {.process_events = host4_process_events};
static ui_companion_driver_t host4_ui = {.application = &host4_application, .ident = "android"};

JNIEXPORT jboolean JNICALL HOST4_JNI(run)(JNIEnv *env, jobject session,
      jobject context, jobject surface, jstring core_arg, jstring rom_arg,
      jstring system_arg, jstring save_arg, jbyteArray sram, jbyteArray state)
{
   char core[PATH_MAX_LENGTH], rom[PATH_MAX_LENGTH];
   char system[PATH_MAX_LENGTH], save[PATH_MAX_LENGTH];
   if (host4.running || !context || !surface
         || !host4_path(env, core_arg, core, sizeof(core))
         || !host4_path(env, rom_arg, rom, sizeof(rom))
         || !host4_path(env, system_arg, system, sizeof(system))
         || !host4_path(env, save_arg, save, sizeof(save)))
      return JNI_FALSE;

   jclass cls = (*env)->GetObjectClass(env, session);
   host4.ready = (*env)->GetMethodID(env, cls, "firstFrame", "()V");
   host4.dispatch = (*env)->GetMethodID(env, cls, "dispatchCommand", "()V");
   if (!host4.ready || !host4.dispatch)
      goto fail;
   host4.env = env;
   host4.session = session;
   host4.initial_sram = sram;
   host4.initial_state = state;
   host4.window = ANativeWindow_fromSurface(env, surface);
   if (!host4.window || !android_lifecycle_init(&host4.app.lc))
      goto fail;
   host4.initialized_lifecycle = true;
   android_lifecycle_window_set(&host4.app.lc, host4.window);
   host4.context.clazz = (*env)->NewGlobalRef(env, context);
   if (!host4.context.clazz || (*env)->GetJavaVM(env, &host4.context.vm) != JNI_OK)
      goto fail;
   /* This view has no NativeActivity JNI method table. */
   host4.app.activity = &host4.context;
   host4.app.msgread = host4.app.msgwrite = -1;
   host4.app.looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
   g_android = &host4.app;
   android_env_derive_application_info(env, context);
   android_env_derive_audio(env, context);
   if (!host4_config(system, save))
      goto fail;

   frontend_ctx_drivers[0] = &host4_platform;
   ui_companion_drivers[0] = &host4_ui;
   /* Flutter handles input; the EGL-selected driver must not poll Java's Looper. */
   input_android = input_null;
   char *args[] = {"retroarch", "-v", "-c", host4.config_path, "-L", core,
         "--sram-mode=noload-nosave", rom, NULL};
   /* Launcher can start another rarch_main in the same process. */
   runloop_state_get_ptr()->flags &= ~(RUNLOOP_FLAG_SHUTDOWN_INITIATED
         | RUNLOOP_FLAG_CORE_SHUTDOWN_INITIATED | RUNLOOP_FLAG_PAUSED);
   int result = rarch_main(ARRAY_SIZE(args) - 1, args, NULL);
   if (!host4.deinitialized)
      main_exit(NULL);
   bool ok = result == 0 && !host4.failed && host4.presented;
   host4_stop(env);
   return ok;
fail:
   host4_stop(env);
   return JNI_FALSE;
}

JNIEXPORT void JNICALL HOST4_JNI(notifyCommand)(JNIEnv *env, jclass type)
{
   __atomic_store_n(&commands_pending, 1, __ATOMIC_RELEASE);
}

JNIEXPORT void JNICALL HOST4_JNI(requestExit)(JNIEnv *env, jclass type)
{
   command_event(CMD_EVENT_QUIT, NULL);
}

JNIEXPORT void JNICALL HOST4_JNI(button)(JNIEnv *env, jclass type,
      jint player, jstring button, jboolean down)
{
   if (!host4.running || !button || player < 1 || player > HOST4_PLAYERS)
      return;
   const char *name = (*env)->GetStringUTFChars(env, button, NULL);
   if (!name)
      return;
   input_pad_view_t *pad = android_input_pad_view(player - 1);
   for (unsigned i = 0; i < ARRAY_SIZE(host4_buttons); ++i)
      if (strcmp(name, host4_buttons[i]) == 0)
      {
         if (down)
            BIT256_SET(pad->buttons, i);
         else
            BIT256_CLEAR(pad->buttons, i);
         break;
      }
   (*env)->ReleaseStringUTFChars(env, button, name);
}

JNIEXPORT void JNICALL HOST4_JNI(axis)(JNIEnv *env, jclass type,
      jint player, jint stick, jint x, jint y)
{
   if (!host4.running || player < 1 || player > HOST4_PLAYERS || stick < 0 || stick > 1)
      return;
   input_pad_view_t *pad = android_input_pad_view(player - 1);
   pad->axes[stick * 2] = (int16_t)MAX(INT16_MIN, MIN(INT16_MAX, x));
   pad->axes[stick * 2 + 1] = (int16_t)MAX(INT16_MIN, MIN(INT16_MAX, y));
}

JNIEXPORT void JNICALL HOST4_JNI(setRate)(JNIEnv *env, jclass type, jdouble rate)
{
   if (!host4.running || !isfinite(rate))
      return;
   rate = MAX(0.5, MIN(4.0, rate));
   settings_t *settings = config_get_ptr();
   settings->floats.fastforward_ratio = rate > 1 ? (float)rate : 1.0f;
   settings->floats.slowmotion_ratio = rate < 1 ? (float)(1 / rate) : 1.0f;
   runloop_set_slowmotion(rate < 1);
   runloop_set_fastmotion(rate > 1);
   runloop_set_frame_limit(&video_state_get_ptr()->av_info, settings->floats.fastforward_ratio);
}

JNIEXPORT void JNICALL HOST4_JNI(reset)(JNIEnv *env, jclass type)
{
   if (host4.running)
      command_event(CMD_EVENT_RESET, NULL);
}

JNIEXPORT void JNICALL HOST4_JNI(pause)(JNIEnv *env, jclass type, jboolean paused)
{
   if (host4.running)
      command_event(paused ? CMD_EVENT_PAUSE : CMD_EVENT_UNPAUSE, NULL);
}

JNIEXPORT jbyteArray JNICALL HOST4_JNI(saveState)(JNIEnv *env, jclass type)
{
   size_t size = host4.running ? content_get_serialized_size_rewind() : 0;
   if (!size || size > INT32_MAX)
      return NULL;
   void *buffer = malloc(size);
   jbyteArray bytes = NULL;
   if (buffer && content_serialize_state_rewind(buffer, size))
   {
      bytes = (*env)->NewByteArray(env, (jsize)size);
      if (bytes)
         (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)size, buffer);
   }
   free(buffer);
   return bytes;
}

JNIEXPORT jboolean JNICALL HOST4_JNI(loadState)(JNIEnv *env, jclass type, jbyteArray state)
{
   if (!host4.running || !state)
      return JNI_FALSE;
   jsize size = (*env)->GetArrayLength(env, state);
   jbyte *bytes = (*env)->GetByteArrayElements(env, state, NULL);
   if (!bytes)
      return JNI_FALSE;
   bool ok = content_deserialize_state(bytes, size);
   (*env)->ReleaseByteArrayElements(env, state, bytes, JNI_ABORT);
   return ok;
}

JNIEXPORT jbyteArray JNICALL HOST4_JNI(saveSram)(JNIEnv *env, jclass type)
{
   retro_ctx_memory_info_t memory = {.id = RETRO_MEMORY_SAVE_RAM};
   if (!host4.running || !core_get_memory(&memory) || !memory.data
         || !memory.size || memory.size > INT32_MAX)
      return NULL;
   jbyteArray bytes = (*env)->NewByteArray(env, (jsize)memory.size);
   if (bytes)
      (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)memory.size, memory.data);
   return bytes;
}
