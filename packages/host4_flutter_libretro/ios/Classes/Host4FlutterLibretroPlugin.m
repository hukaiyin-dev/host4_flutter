#import "Host4FlutterLibretroPlugin.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "Libretro/libretro.h"

typedef void (*CoreInit)(void);
typedef void (*CoreDeinit)(void);
typedef void (*CoreSetEnvironment)(retro_environment_t);
typedef void (*CoreSetVideo)(retro_video_refresh_t);
typedef void (*CoreSetAudio)(retro_audio_sample_t);
typedef void (*CoreSetAudioBatch)(retro_audio_sample_batch_t);
typedef void (*CoreSetInputPoll)(retro_input_poll_t);
typedef void (*CoreSetInputState)(retro_input_state_t);
typedef void (*CoreGetSystemInfo)(struct retro_system_info *);
typedef void (*CoreGetAVInfo)(struct retro_system_av_info *);
typedef bool (*CoreLoadGame)(const struct retro_game_info *);
typedef void (*CoreUnloadGame)(void);
typedef void (*CoreRun)(void);
typedef void (*CoreReset)(void);
typedef void (*CoreSetPortDevice)(unsigned, unsigned);
typedef size_t (*CoreSerializeSize)(void);
typedef bool (*CoreSerialize)(void *, size_t);
typedef bool (*CoreUnserialize)(const void *, size_t);
typedef void *(*CoreGetMemoryData)(unsigned);
typedef size_t (*CoreGetMemorySize)(unsigned);
typedef UIView *(*RAEmbedStart)(const char *, const char *, const char *, NSData *, UIView *);
typedef void (*RAEmbedStop)(void);
typedef void (*RAEmbedButton)(unsigned, unsigned, bool);
typedef void (*RAEmbedAxis)(unsigned, unsigned, int16_t, int16_t);
typedef void (*RAEmbedVoid)(void);
typedef void (*RAEmbedRate)(double);
typedef double (*RAEmbedAspect)(void);
typedef NSData *(*RAEmbedSave)(void);
typedef BOOL (*RAEmbedLoad)(NSData *);

@interface Host4RetroArchPlatformView : NSObject <FlutterPlatformView>
- (instancetype)initWithFrame:(CGRect)frame;
@end

@implementation Host4RetroArchPlatformView {
  UIView *_container;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super init])) {
    _container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, frame.size.width, frame.size.height)];
  }
  return self;
}
- (UIView *)view { return _container; }
@end

@class Host4FlutterLibretroPlugin;
static __weak Host4FlutterLibretroPlugin *currentHost;
static bool Host4LibretroEnvironment(unsigned command, void *data);
static void Host4LibretroVideo(const void *data, unsigned width, unsigned height, size_t pitch);
static void Host4LibretroAudio(int16_t left, int16_t right);
static size_t Host4LibretroAudioBatch(const int16_t *data, size_t frames);
static void Host4LibretroInputPoll(void);
static int16_t Host4LibretroInputState(unsigned port, unsigned device, unsigned index, unsigned id);
static int Host4LibretroButtonId(NSString *button);
static uintptr_t Host4LibretroCurrentFramebuffer(void);
static retro_proc_address_t Host4LibretroGLProcAddress(const char *name);

@interface Host4FlutterLibretroPlugin () <FlutterTexture, FlutterPlatformViewFactory> {
@public
  uint16_t _buttons[4];
  int16_t _axes[4][2][2];
}
@property(nonatomic, strong) id<FlutterTextureRegistry> textures;
@property(nonatomic, strong) FlutterMethodChannel *channel;
@property(nonatomic, strong) NSLock *frameLock;
@property(nonatomic, assign) CVPixelBufferRef frame;
@property(nonatomic, assign) int64_t textureId;
@property(nonatomic, strong) dispatch_queue_t coreQueue;
@property(nonatomic, strong) dispatch_source_t timer;
@property(nonatomic, strong) NSData *romData;
@property(nonatomic, strong) AVAudioEngine *audioEngine;
@property(nonatomic, strong) AVAudioPlayerNode *audioPlayer;
@property(nonatomic, strong) AVAudioFormat *audioFormat;
@property(nonatomic, assign) void *library;
@property(nonatomic, assign) BOOL running;
@property(nonatomic, assign) BOOL initialized;
@property(nonatomic, assign) BOOL paused;
@property(nonatomic, assign) double fps;
@property(nonatomic, assign) double rate;
@property(nonatomic, assign) enum retro_pixel_format pixelFormat;
@property(nonatomic, assign) char *systemPath;
@property(nonatomic, assign) char *savePath;
@property(nonatomic, assign) char *corePath;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSData *> *coreOptions;
@property(nonatomic, assign) void *raLibrary;
@property(nonatomic, strong) UIView *raGameView;
@property(nonatomic, strong) UIView *raGameContainer;
@property(nonatomic, strong) NSString *raConfigPath;
@property(nonatomic, assign) CoreDeinit coreDeinit;
@property(nonatomic, assign) CoreRun coreRun;
@property(nonatomic, assign) CoreReset coreReset;
@property(nonatomic, assign) CoreUnloadGame coreUnloadGame;
@property(nonatomic, assign) CoreSerializeSize coreSerializeSize;
@property(nonatomic, assign) CoreSerialize coreSerialize;
@property(nonatomic, assign) CoreUnserialize coreUnserialize;
@property(nonatomic, assign) CoreGetMemoryData coreGetMemoryData;
@property(nonatomic, assign) CoreGetMemorySize coreGetMemorySize;
@property(nonatomic, strong) EAGLContext *glContext;
@property(nonatomic, assign) struct retro_hw_render_callback hardware;
@property(nonatomic, assign) GLuint framebuffer;
@property(nonatomic, assign) GLuint colorTexture;
@property(nonatomic, assign) GLuint depthRenderbuffer;
@end

@implementation Host4FlutterLibretroPlugin

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  Host4FlutterLibretroPlugin *plugin = [[Host4FlutterLibretroPlugin alloc] init];
  plugin.textures = registrar.textures;
  plugin.frameLock = [[NSLock alloc] init];
  plugin.coreQueue = dispatch_queue_create("com.host4.flutter.libretro", DISPATCH_QUEUE_SERIAL);
  plugin.textureId = [plugin.textures registerTexture:plugin];
  plugin.channel = [FlutterMethodChannel methodChannelWithName:@"host4_flutter_libretro"
                                               binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:plugin channel:plugin.channel];
  [registrar registerViewFactory:plugin withId:@"host4_flutter_libretro/retroarch"];
}

- (NSObject<FlutterMessageCodec> *)createArgsCodec {
  return [FlutterStandardMessageCodec sharedInstance];
}

- (NSObject<FlutterPlatformView> *)createWithFrame:(CGRect)frame
                                    viewIdentifier:(int64_t)viewId
                                         arguments:(id)arguments {
  Host4RetroArchPlatformView *platformView = [[Host4RetroArchPlatformView alloc] initWithFrame:frame];
  self.raGameContainer = platformView.view;
  return platformView;
}

- (CVPixelBufferRef)copyPixelBuffer {
  [self.frameLock lock];
  CVPixelBufferRef result = self.frame ? CVPixelBufferRetain(self.frame) : NULL;
  [self.frameLock unlock];
  return result;
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  NSDictionary *arguments = [call.arguments isKindOfClass:NSDictionary.class]
      ? call.arguments : @{};
  NSString *method = call.method;
  if ([method isEqualToString:@"viewReady"]) {
    dispatch_async(dispatch_get_main_queue(), ^{
      BOOL ready = self.raGameContainer.window != nil &&
          !CGRectIsEmpty(self.raGameContainer.bounds);
      result(ready ? @YES : @NO);
    });
    return;
  }
  BOOL raLaunch = [method isEqualToString:@"launch"] &&
      [arguments[@"useRetroArchRuntime"] boolValue];
  if (raLaunch || (self.raGameView && ![method isEqualToString:@"launch"])) {
    dispatch_async(dispatch_get_main_queue(), ^{
      NSError *error = nil;
      id value = [self performRetroArchMethod:method arguments:arguments error:&error];
      result(error ? [FlutterError errorWithCode:@"libretro_error"
                                          message:error.localizedDescription details:nil]
                   : value ?: [NSNull null]);
    });
    return;
  }
  dispatch_async(self.coreQueue, ^{
    NSError *error = nil;
    id value = [self performMethod:method arguments:arguments error:&error];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (error) {
        result([FlutterError errorWithCode:@"libretro_error"
                                  message:error.localizedDescription
                                  details:nil]);
      } else {
        result(value ?: [NSNull null]);
      }
    });
  });
}

- (id)performRetroArchMethod:(NSString *)method
                  arguments:(NSDictionary *)arguments
                      error:(NSError **)error {
  if ([method isEqualToString:@"launch"]) {
    NSString *binary = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:@"RetroArchRuntime.framework/RetroArchRuntime"];
    if (!self.raLibrary) self.raLibrary = dlopen(binary.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!self.raLibrary) {
      *error = [self error:[NSString stringWithUTF8String:dlerror() ?: "Unable to load RetroArch runtime"]];
      return nil;
    }
    NSString *core = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:[arguments[@"core"] stringByAppendingString:@".dylib"]];
    NSString *rom = arguments[@"romPath"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:core] ||
        ![[NSFileManager defaultManager] fileExistsAtPath:rom]) {
      *error = [self error:@"RetroArch core or ROM is unavailable"];
      return nil;
    }
    NSString *system = arguments[@"systemPath"];
    NSString *save = arguments[@"savePath"];
    if (![system isKindOfClass:NSString.class] || ![save isKindOfClass:NSString.class]) {
      *error = [self error:@"RetroArch system or save path is unavailable"];
      return nil;
    }
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtPath:system withIntermediateDirectories:YES attributes:nil error:error] ||
        ![files createDirectoryAtPath:save withIntermediateDirectories:YES attributes:nil error:error])
      return nil;
    if ([arguments[@"core"] isEqualToString:@"mame2003_plus_libretro_ios"]) {
      NSString *documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject.path;
      NSString *optionsDir = [documents stringByAppendingPathComponent:@"RetroArch/config/MAME 2003-Plus"];
      if (![files createDirectoryAtPath:optionsDir withIntermediateDirectories:YES attributes:nil error:error])
        return nil;
      NSString *optionsPath = [optionsDir stringByAppendingPathComponent:@"MAME 2003-Plus.opt"];
      NSString *options = [NSString stringWithContentsOfFile:optionsPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
      NSString *disabled = @"mame2003-plus_skip_disclaimer = \"disabled\"";
      NSString *enabled = @"mame2003-plus_skip_disclaimer = \"enabled\"";
      NSString *updated = [options containsString:disabled]
          ? [options stringByReplacingOccurrencesOfString:disabled withString:enabled]
          : [options containsString:enabled] ? options
              : [options stringByAppendingFormat:@"%@%@\n", options.length && ![options hasSuffix:@"\n"] ? @"\n" : @"", enabled];
      if (![updated isEqualToString:options] &&
          ![updated writeToFile:optionsPath atomically:YES encoding:NSUTF8StringEncoding error:error])
        return nil;
    }
    NSString *(^escape)(NSString *) = ^NSString *(NSString *path) {
      return [[path stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
          stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    };
    NSString *config = [NSString stringWithFormat:
        @"system_directory = \"%@\"\nsavefile_directory = \"%@\"\nsavestate_directory = \"%@\"\nvideo_driver = \"gl\"\nvideo_font_enable = \"false\"\nmenu_enable_widgets = \"false\"\ncore_info_savestate_bypass = \"true\"\n",
        escape(system), escape(save), escape(save)];
    self.raConfigPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"pantas-retroarch-%@.cfg", NSUUID.UUID.UUIDString]];
    if (![config writeToFile:self.raConfigPath atomically:YES encoding:NSUTF8StringEncoding error:error]) {
      self.raConfigPath = nil;
      return nil;
    }
    id value = arguments[@"sram"];
    NSData *sram = [value isKindOfClass:NSString.class]
        ? [[NSData alloc] initWithBase64EncodedString:value options:0] : nil;
    RAEmbedStart start = (RAEmbedStart)dlsym(self.raLibrary, "ra_embed_start");
    self.raGameView = start ? start(core.fileSystemRepresentation, rom.fileSystemRepresentation,
                                   self.raConfigPath.fileSystemRepresentation, sram,
                                   self.raGameContainer) : nil;
    if (!self.raGameView) {
      [files removeItemAtPath:self.raConfigPath error:nil];
      self.raConfigPath = nil;
      *error = [self error:@"RetroArch could not start this game"];
      return nil;
    }
    RAEmbedAspect getAspect = (RAEmbedAspect)dlsym(self.raLibrary, "ra_embed_aspect_ratio");
    double aspectRatio = getAspect ? getAspect() : 0;
    return @{@"textureId": @(-1), @"aspectRatio": @(aspectRatio > 0 ? aspectRatio : 4.0 / 3.0)};
  }
  if ([method isEqualToString:@"stop"]) {
    RAEmbedStop stop = (RAEmbedStop)dlsym(self.raLibrary, "ra_embed_stop");
    if (stop) stop();
    self.raGameView = nil;
    self.raGameContainer = nil;
    if (self.raConfigPath) [NSFileManager.defaultManager removeItemAtPath:self.raConfigPath error:nil];
    self.raConfigPath = nil;
    return @YES;
  }
  if (!self.raGameView) {
    *error = [self error:@"No RetroArch game is running"];
    return nil;
  }
  if ([method isEqualToString:@"button"]) {
    int player = [arguments[@"player"] intValue] - 1;
    int button = Host4LibretroButtonId(arguments[@"button"]);
    if (player < 0 || player >= 4 || button < 0) {
      *error = [self error:@"Invalid player or button"];
      return nil;
    }
    RAEmbedButton send = (RAEmbedButton)dlsym(self.raLibrary, "ra_embed_set_button");
    if (send) send(player, button, [arguments[@"down"] boolValue]);
    return @YES;
  }
  if ([method isEqualToString:@"axis"]) {
    int player = [arguments[@"player"] intValue] - 1;
    int stick = [arguments[@"stick"] intValue];
    if (player < 0 || player >= 4 || stick < 0 || stick > 1) {
      *error = [self error:@"Invalid player or stick"];
      return nil;
    }
    int x = MAX(-32767, MIN(32767, [arguments[@"x"] intValue]));
    int y = MAX(-32767, MIN(32767, [arguments[@"y"] intValue]));
    RAEmbedAxis send = (RAEmbedAxis)dlsym(self.raLibrary, "ra_embed_set_axis");
    if (send) send(player, stick, x, -y);
    return @YES;
  }
  if ([method isEqualToString:@"pause"] || [method isEqualToString:@"resume"] ||
      [method isEqualToString:@"restart"]) {
    const char *symbol = [method isEqualToString:@"pause"] ? "ra_embed_pause" :
        [method isEqualToString:@"resume"] ? "ra_embed_resume" : "ra_embed_reset";
    RAEmbedVoid action = (RAEmbedVoid)dlsym(self.raLibrary, symbol);
    if (action) action();
    return @YES;
  }
  if ([method isEqualToString:@"setRate"]) {
    RAEmbedRate setRate = (RAEmbedRate)dlsym(self.raLibrary, "ra_embed_set_rate");
    if (setRate) setRate(MAX(1.0, MIN(4.0, [arguments[@"rate"] doubleValue])));
    return @YES;
  }
  if ([method isEqualToString:@"saveState"] || [method isEqualToString:@"saveSram"]) {
    RAEmbedSave save = (RAEmbedSave)dlsym(self.raLibrary,
        [method isEqualToString:@"saveState"] ? "ra_embed_save_state" : "ra_embed_save_sram");
    NSData *data = save ? save() : nil;
    if (!data && [method isEqualToString:@"saveState"]) {
      *error = [self error:@"Core does not support save states"];
      return nil;
    }
    return [data base64EncodedStringWithOptions:0] ?: @"";
  }
  if ([method isEqualToString:@"loadState"]) {
    id value = arguments[@"state"];
    NSData *data = [value isKindOfClass:NSString.class]
        ? [[NSData alloc] initWithBase64EncodedString:value options:0] : nil;
    RAEmbedLoad load = (RAEmbedLoad)dlsym(self.raLibrary, "ra_embed_load_state");
    if (!data || !load || !load(data)) {
      *error = [self error:@"Failed to load state"];
      return nil;
    }
    return @YES;
  }
  *error = [self error:[NSString stringWithFormat:@"Unsupported RetroArch action: %@", method]];
  return nil;
}

- (id)performMethod:(NSString *)method
          arguments:(NSDictionary *)arguments
              error:(NSError **)error {
  if ([method isEqualToString:@"launch"]) {
    [self stopCore];
    NSString *core = arguments[@"core"];
    NSString *rom = arguments[@"romPath"];
    NSString *system = arguments[@"systemPath"];
    NSString *save = arguments[@"savePath"];
    if (![core isKindOfClass:NSString.class] ||
        ![rom isKindOfClass:NSString.class] ||
        ![system isKindOfClass:NSString.class] ||
        ![save isKindOfClass:NSString.class] ||
        !([core hasSuffix:@"_libretro_ios"] || [core hasSuffix:@"_libretro"])) {
      *error = [self error:@"Invalid libretro launch arguments"];
      return nil;
    }
    NSString *filename = [core stringByAppendingPathExtension:@"dylib"];
    NSString *path = [[NSBundle mainBundle].privateFrameworksPath
        stringByAppendingPathComponent:filename];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
      *error = [self error:[NSString stringWithFormat:@"Core not bundled: %@", core]];
      return nil;
    }
    self.library = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!self.library) {
      *error = [self error:[NSString stringWithUTF8String:dlerror() ?: "dlopen failed"]];
      return nil;
    }
#define CORE_SYMBOL(name, type) type name = (type)dlsym(self.library, #name)
    CORE_SYMBOL(retro_set_environment, CoreSetEnvironment);
    CORE_SYMBOL(retro_set_video_refresh, CoreSetVideo);
    CORE_SYMBOL(retro_set_audio_sample, CoreSetAudio);
    CORE_SYMBOL(retro_set_audio_sample_batch, CoreSetAudioBatch);
    CORE_SYMBOL(retro_set_input_poll, CoreSetInputPoll);
    CORE_SYMBOL(retro_set_input_state, CoreSetInputState);
    CORE_SYMBOL(retro_get_system_info, CoreGetSystemInfo);
    CORE_SYMBOL(retro_get_system_av_info, CoreGetAVInfo);
    CORE_SYMBOL(retro_load_game, CoreLoadGame);
    CORE_SYMBOL(retro_init, CoreInit);
    CORE_SYMBOL(retro_set_controller_port_device, CoreSetPortDevice);
    self.coreDeinit = (CoreDeinit)dlsym(self.library, "retro_deinit");
    self.coreRun = (CoreRun)dlsym(self.library, "retro_run");
    self.coreReset = (CoreReset)dlsym(self.library, "retro_reset");
    self.coreUnloadGame = (CoreUnloadGame)dlsym(self.library, "retro_unload_game");
    self.coreSerializeSize = (CoreSerializeSize)dlsym(self.library, "retro_serialize_size");
    self.coreSerialize = (CoreSerialize)dlsym(self.library, "retro_serialize");
    self.coreUnserialize = (CoreUnserialize)dlsym(self.library, "retro_unserialize");
    self.coreGetMemoryData = (CoreGetMemoryData)dlsym(self.library, "retro_get_memory_data");
    self.coreGetMemorySize = (CoreGetMemorySize)dlsym(self.library, "retro_get_memory_size");
#undef CORE_SYMBOL
    if (!retro_set_environment || !retro_set_video_refresh ||
        !retro_set_audio_sample || !retro_set_audio_sample_batch ||
        !retro_set_input_poll || !retro_set_input_state ||
        !retro_get_system_info || !retro_get_system_av_info ||
        !retro_load_game || !retro_init || !self.coreRun || !self.coreDeinit ||
        !self.coreUnloadGame) {
      *error = [self error:@"Core is missing required libretro symbols"];
      [self stopCore];
      return nil;
    }
    self.systemPath = strdup(system.fileSystemRepresentation);
    self.savePath = strdup(save.fileSystemRepresentation);
    self.corePath = strdup(path.fileSystemRepresentation);
    self.coreOptions = [NSMutableDictionary dictionary];
    [[NSFileManager defaultManager] createDirectoryAtPath:system
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:error];
    if (*error) { [self stopCore]; return nil; }
    [[NSFileManager defaultManager] createDirectoryAtPath:save
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:error];
    if (*error) { [self stopCore]; return nil; }
    self.pixelFormat = RETRO_PIXEL_FORMAT_0RGB1555;
    currentHost = self;
    retro_set_environment(Host4LibretroEnvironment);
    retro_set_video_refresh(Host4LibretroVideo);
    retro_set_audio_sample(Host4LibretroAudio);
    retro_set_audio_sample_batch(Host4LibretroAudioBatch);
    retro_set_input_poll(Host4LibretroInputPoll);
    retro_set_input_state(Host4LibretroInputState);
    retro_init();
    self.initialized = YES;
    struct retro_system_info info = {0};
    retro_get_system_info(&info);
    const char *romPath = rom.fileSystemRepresentation;
    if (![[NSFileManager defaultManager] fileExistsAtPath:rom]) {
      *error = [self error:@"ROM is unavailable"];
      [self stopCore];
      return nil;
    }
    if (!info.need_fullpath) {
      self.romData = [NSData dataWithContentsOfFile:rom options:NSDataReadingMappedIfSafe error:error];
      if (!self.romData || *error) { [self stopCore]; return nil; }
    }
    struct retro_game_info game = {
      .path = romPath,
      .data = self.romData.bytes,
      .size = self.romData.length,
      .meta = NULL,
    };
    if (!retro_load_game(&game)) {
      *error = [self error:@"Core rejected the game"];
      [self stopCore];
      return nil;
    }
    self.running = YES;
    if (retro_set_controller_port_device) retro_set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
    id sramValue = arguments[@"sram"];
    NSData *sram = [sramValue isKindOfClass:NSString.class]
        ? [[NSData alloc] initWithBase64EncodedString:sramValue options:0]
        : nil;
    if (sram.length && self.coreGetMemoryData && self.coreGetMemorySize) {
      size_t size = self.coreGetMemorySize(RETRO_MEMORY_SAVE_RAM);
      void *memory = self.coreGetMemoryData(RETRO_MEMORY_SAVE_RAM);
      if (memory && size == sram.length) memcpy(memory, sram.bytes, size);
    }
    struct retro_system_av_info av = {0};
    retro_get_system_av_info(&av);
    if (self.glContext) {
      unsigned width = MAX(av.geometry.max_width, av.geometry.base_width);
      unsigned height = MAX(av.geometry.max_height, av.geometry.base_height);
      if (![self prepareHardwareFrameWidth:width height:height]) {
        *error = [self error:@"Unable to create the libretro OpenGL ES framebuffer"];
        [self stopCore];
        return nil;
      }
      if (self.hardware.context_reset) self.hardware.context_reset();
    }
    self.fps = av.timing.fps > 0 ? av.timing.fps : 60;
    double aspectRatio = av.geometry.aspect_ratio > 0
        ? av.geometry.aspect_ratio
        : (double)av.geometry.base_width / MAX(1, av.geometry.base_height);
    self.rate = 1;
    [self configureAudio:av.timing.sample_rate > 0 ? av.timing.sample_rate : 44100];
    [self startTimer];
    return @{@"textureId": @(self.textureId),
             @"core": core,
             @"fps": @(self.fps),
             @"aspectRatio": @(aspectRatio)};
  }
  if ([method isEqualToString:@"stop"]) {
    [self stopCore];
    return @YES;
  }
  if (!self.running) {
    *error = [self error:@"No libretro game is running"];
    return nil;
  }
  if ([method isEqualToString:@"pause"]) { self.paused = YES; [self.audioPlayer pause]; return @YES; }
  if ([method isEqualToString:@"resume"]) { self.paused = NO; [self.audioPlayer play]; return @YES; }
  if ([method isEqualToString:@"restart"]) { self.coreReset(); return @YES; }
  if ([method isEqualToString:@"setRate"]) {
    self.rate = MAX(0.5, MIN(4, [arguments[@"rate"] doubleValue]));
    [self startTimer];
    return @YES;
  }
  if ([method isEqualToString:@"button"]) {
    int player = [arguments[@"player"] intValue] - 1;
    int button = Host4LibretroButtonId(arguments[@"button"]);
    if (player < 0 || player >= 4 || button < 0) {
      *error = [self error:@"Invalid player or button"];
      return nil;
    }
    if ([arguments[@"down"] boolValue]) _buttons[player] |= (uint16_t)(1 << button);
    else _buttons[player] &= (uint16_t)~(1 << button);
    return @YES;
  }
  if ([method isEqualToString:@"axis"]) {
    int player = [arguments[@"player"] intValue] - 1;
    int stick = [arguments[@"stick"] intValue];
    if (player < 0 || player >= 4 || stick < 0 || stick > 1) {
      *error = [self error:@"Invalid player or stick"];
      return nil;
    }
    _axes[player][stick][0] = (int16_t)MAX(-32768, MIN(32767, [arguments[@"x"] intValue]));
    _axes[player][stick][1] = (int16_t)MAX(-32768, MIN(32767, [arguments[@"y"] intValue]));
    return @YES;
  }
  if ([method isEqualToString:@"saveState"]) {
    size_t size = self.coreSerializeSize ? self.coreSerializeSize() : 0;
    if (!size || !self.coreSerialize) { *error = [self error:@"Core does not support save states"]; return nil; }
    NSMutableData *state = [NSMutableData dataWithLength:size];
    if (!self.coreSerialize(state.mutableBytes, size)) {
      *error = [self error:@"Failed to save state"];
      return nil;
    }
    return [state base64EncodedStringWithOptions:0];
  }
  if ([method isEqualToString:@"loadState"]) {
    NSData *state = [[NSData alloc] initWithBase64EncodedString:arguments[@"state"] ?: @"" options:0];
    if (!state || !self.coreUnserialize || !self.coreUnserialize(state.bytes, state.length)) {
      *error = [self error:@"Failed to load state"];
      return nil;
    }
    return @YES;
  }
  if ([method isEqualToString:@"saveSram"]) {
    size_t size = self.coreGetMemorySize ? self.coreGetMemorySize(RETRO_MEMORY_SAVE_RAM) : 0;
    void *memory = self.coreGetMemoryData ? self.coreGetMemoryData(RETRO_MEMORY_SAVE_RAM) : NULL;
    return memory && size ? [[NSData dataWithBytes:memory length:size] base64EncodedStringWithOptions:0] : @"";
  }
  *error = [self error:[NSString stringWithFormat:@"Unsupported libretro action: %@", method]];
  return nil;
}

- (NSError *)error:(NSString *)message {
  return [NSError errorWithDomain:@"Host4FlutterLibretro" code:1
                        userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (void)startTimer {
  if (self.timer) { dispatch_source_cancel(self.timer); self.timer = nil; }
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.coreQueue);
  uint64_t period = (uint64_t)(NSEC_PER_SEC / MAX(1, self.fps * self.rate));
  dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), period, period / 8);
  __weak typeof(self) weakSelf = self;
  dispatch_source_set_event_handler(timer, ^{
    typeof(self) strongSelf = weakSelf;
    if (strongSelf.running && !strongSelf.paused) {
      if (strongSelf.glContext) [EAGLContext setCurrentContext:strongSelf.glContext];
      strongSelf.coreRun();
    }
  });
  self.timer = timer;
  dispatch_resume(timer);
}

- (void)configureAudio:(double)sampleRate {
  self.audioEngine = [[AVAudioEngine alloc] init];
  self.audioPlayer = [[AVAudioPlayerNode alloc] init];
  self.audioFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:sampleRate channels:2];
  [self.audioEngine attachNode:self.audioPlayer];
  [self.audioEngine connect:self.audioPlayer to:self.audioEngine.mainMixerNode format:self.audioFormat];
  NSError *error = nil;
  [self.audioEngine startAndReturnError:&error];
  if (!error) [self.audioPlayer play];
}

- (void)stopCore {
  if (self.timer) { dispatch_source_cancel(self.timer); self.timer = nil; }
  if (self.glContext) [EAGLContext setCurrentContext:self.glContext];
  [self.audioPlayer stop];
  [self.audioEngine stop];
  self.audioPlayer = nil;
  self.audioEngine = nil;
  self.audioFormat = nil;
  if (self.running && self.coreUnloadGame) self.coreUnloadGame();
  if (self.glContext && self.hardware.context_destroy) self.hardware.context_destroy();
  if (self.initialized && self.coreDeinit) self.coreDeinit();
  if (self.depthRenderbuffer) glDeleteRenderbuffers(1, &_depthRenderbuffer);
  if (self.colorTexture) glDeleteTextures(1, &_colorTexture);
  if (self.framebuffer) glDeleteFramebuffers(1, &_framebuffer);
  self.depthRenderbuffer = 0;
  self.colorTexture = 0;
  self.framebuffer = 0;
  if (self.glContext) [EAGLContext setCurrentContext:nil];
  self.glContext = nil;
  memset(&_hardware, 0, sizeof(_hardware));
  self.running = NO;
  self.initialized = NO;
  self.paused = NO;
  self.romData = nil;
  memset(_buttons, 0, sizeof(_buttons));
  memset(_axes, 0, sizeof(_axes));
  if (self.library) { dlclose(self.library); self.library = NULL; }
  if (self.systemPath) { free(self.systemPath); self.systemPath = NULL; }
  if (self.savePath) { free(self.savePath); self.savePath = NULL; }
  if (self.corePath) { free(self.corePath); self.corePath = NULL; }
  self.coreOptions = nil;
  self.coreDeinit = NULL;
  self.coreUnloadGame = NULL;
  currentHost = nil;
  [self.frameLock lock];
  if (self.frame) { CVPixelBufferRelease(self.frame); self.frame = NULL; }
  [self.frameLock unlock];
}

- (void)receiveFrame:(const void *)data width:(unsigned)width
              height:(unsigned)height pitch:(size_t)pitch {
  if (!data || !width || !height) return;
  CVPixelBufferRef frame = NULL;
  NSDictionary *attributes = @{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{}};
  if (CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                          kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attributes,
                          &frame) != kCVReturnSuccess) return;
  CVPixelBufferLockBaseAddress(frame, 0);
  uint8_t *output = CVPixelBufferGetBaseAddress(frame);
  size_t outputPitch = CVPixelBufferGetBytesPerRow(frame);
  for (unsigned y = 0; y < height; ++y) {
    const uint8_t *row = (const uint8_t *)data + y * pitch;
    uint8_t *target = output + y * outputPitch;
    for (unsigned x = 0; x < width; ++x) {
      uint8_t r, g, b;
      if (self.pixelFormat == RETRO_PIXEL_FORMAT_XRGB8888) {
        uint32_t pixel = ((const uint32_t *)row)[x];
        r = (pixel >> 16) & 255; g = (pixel >> 8) & 255; b = pixel & 255;
      } else {
        uint16_t pixel = ((const uint16_t *)row)[x];
        if (self.pixelFormat == RETRO_PIXEL_FORMAT_RGB565) {
          r = ((pixel >> 11) & 31) * 255 / 31;
          g = ((pixel >> 5) & 63) * 255 / 63;
          b = (pixel & 31) * 255 / 31;
        } else {
          r = ((pixel >> 10) & 31) * 255 / 31;
          g = ((pixel >> 5) & 31) * 255 / 31;
          b = (pixel & 31) * 255 / 31;
        }
      }
      target[x * 4] = b;
      target[x * 4 + 1] = g;
      target[x * 4 + 2] = r;
      target[x * 4 + 3] = 255;
    }
  }
  CVPixelBufferUnlockBaseAddress(frame, 0);
  [self.frameLock lock];
  if (self.frame) CVPixelBufferRelease(self.frame);
  self.frame = frame;
  [self.frameLock unlock];
  dispatch_async(dispatch_get_main_queue(), ^{
    [self.textures textureFrameAvailable:self.textureId];
  });
}

- (BOOL)prepareHardwareFrameWidth:(unsigned)width height:(unsigned)height {
  if (!width || !height || width > 4096 || height > 4096 ||
      ![EAGLContext setCurrentContext:self.glContext]) return NO;
  glGenFramebuffers(1, &_framebuffer);
  glBindFramebuffer(GL_FRAMEBUFFER, self.framebuffer);
  glGenTextures(1, &_colorTexture);
  glBindTexture(GL_TEXTURE_2D, self.colorTexture);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0,
               GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                         GL_TEXTURE_2D, self.colorTexture, 0);
  if (self.hardware.depth || self.hardware.stencil) {
    glGenRenderbuffers(1, &_depthRenderbuffer);
    glBindRenderbuffer(GL_RENDERBUFFER, self.depthRenderbuffer);
    glRenderbufferStorage(GL_RENDERBUFFER,
                          self.hardware.stencil ? GL_DEPTH24_STENCIL8 : GL_DEPTH_COMPONENT24,
                          width, height);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT,
                              GL_RENDERBUFFER, self.depthRenderbuffer);
    if (self.hardware.stencil) {
      glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_STENCIL_ATTACHMENT,
                                GL_RENDERBUFFER, self.depthRenderbuffer);
    }
  }
  return glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
}

- (void)receiveHardwareFrameWidth:(unsigned)width height:(unsigned)height {
  if (!self.glContext || !self.framebuffer || !width || !height ||
      width > 4096 || height > 4096) return;
  glBindFramebuffer(GL_FRAMEBUFFER, self.framebuffer);
  NSMutableData *pixels = [NSMutableData dataWithLength:(NSUInteger)width * height * 4];
  glPixelStorei(GL_PACK_ALIGNMENT, 1);
  glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, pixels.mutableBytes);
  CVPixelBufferRef frame = NULL;
  NSDictionary *attributes = @{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{}};
  if (CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                          kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attributes,
                          &frame) != kCVReturnSuccess) return;
  CVPixelBufferLockBaseAddress(frame, 0);
  uint8_t *output = CVPixelBufferGetBaseAddress(frame);
  const uint8_t *input = pixels.bytes;
  size_t outputPitch = CVPixelBufferGetBytesPerRow(frame);
  for (unsigned y = 0; y < height; ++y) {
    const uint8_t *source = input + (self.hardware.bottom_left_origin ? height - y - 1 : y) * width * 4;
    uint8_t *target = output + y * outputPitch;
    for (unsigned x = 0; x < width; ++x) {
      target[x * 4] = source[x * 4 + 2];
      target[x * 4 + 1] = source[x * 4 + 1];
      target[x * 4 + 2] = source[x * 4];
      target[x * 4 + 3] = 255;
    }
  }
  CVPixelBufferUnlockBaseAddress(frame, 0);
  [self.frameLock lock];
  if (self.frame) CVPixelBufferRelease(self.frame);
  self.frame = frame;
  [self.frameLock unlock];
  dispatch_async(dispatch_get_main_queue(), ^{
    [self.textures textureFrameAvailable:self.textureId];
  });
}

- (size_t)receiveAudio:(const int16_t *)data frames:(size_t)frames {
  if (!self.audioPlayer || !self.audioFormat || !frames) return frames;
  AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.audioFormat
                                                          frameCapacity:(AVAudioFrameCount)frames];
  buffer.frameLength = (AVAudioFrameCount)frames;
  float *left = buffer.floatChannelData[0];
  float *right = buffer.floatChannelData[1];
  for (size_t i = 0; i < frames; ++i) {
    left[i] = data[i * 2] / 32768.0f;
    right[i] = data[i * 2 + 1] / 32768.0f;
  }
  [self.audioPlayer scheduleBuffer:buffer completionHandler:nil];
  return frames;
}

static bool Host4LibretroEnvironment(unsigned command, void *data) {
  Host4FlutterLibretroPlugin *host = currentHost;
  if (!host) return false;
  switch (command) {
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
      *(const char **)data = host.systemPath; return true;
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
      *(const char **)data = host.savePath; return true;
    case RETRO_ENVIRONMENT_GET_CORE_ASSETS_DIRECTORY:
      *(const char **)data = host.systemPath; return true;
    case RETRO_ENVIRONMENT_GET_LIBRETRO_PATH:
      *(const char **)data = host.corePath; return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
      host.pixelFormat = *(const enum retro_pixel_format *)data; return true;
    case RETRO_ENVIRONMENT_GET_CAN_DUPE:
      *(bool *)data = true; return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
      *(bool *)data = false; return true;
    case RETRO_ENVIRONMENT_SET_VARIABLES: {
      const struct retro_variable *variables = data;
      if (!variables) return true;
      for (NSUInteger index = 0; index < 1024 && variables[index].key; ++index) {
        if (!variables[index].value) continue;
        NSString *key = [NSString stringWithUTF8String:variables[index].key];
        NSString *definition = [NSString stringWithUTF8String:variables[index].value];
        if (!key || !definition) continue;
        NSRange separator = [definition rangeOfString:@";"];
        NSString *choices = separator.location == NSNotFound
            ? definition : [definition substringFromIndex:separator.location + 1];
        NSString *value = [[[choices componentsSeparatedByString:@"|"] firstObject]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!value.length) continue;
        NSMutableData *bytes = [[value dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
        uint8_t zero = 0;
        [bytes appendBytes:&zero length:1];
        host.coreOptions[key] = bytes;
      }
      return true;
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
      struct retro_variable *variable = data;
      if (!variable || !variable->key) return false;
      NSString *key = [NSString stringWithUTF8String:variable->key];
      NSData *value = key ? host.coreOptions[key] : nil;
      variable->value = value ? value.bytes : NULL;
      return value != nil;
    }
    case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
      *(unsigned *)data = 0; return true;
    case RETRO_ENVIRONMENT_GET_LANGUAGE:
      *(unsigned *)data = RETRO_LANGUAGE_ENGLISH; return true;
    case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
      return true;
    case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER:
      *(enum retro_hw_context_type *)data = RETRO_HW_CONTEXT_OPENGLES3; return true;
    case RETRO_ENVIRONMENT_SET_HW_RENDER: {
      struct retro_hw_render_callback *hardware = data;
      if (!hardware || (hardware->context_type != RETRO_HW_CONTEXT_OPENGLES2 &&
          hardware->context_type != RETRO_HW_CONTEXT_OPENGLES3 &&
          hardware->context_type != RETRO_HW_CONTEXT_OPENGLES_VERSION)) return false;
      if (hardware->context_type == RETRO_HW_CONTEXT_OPENGLES_VERSION &&
          (hardware->version_major > 3 ||
           (hardware->version_major == 3 && hardware->version_minor > 0))) return false;
      if (!host.glContext) host.glContext = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
      if (!host.glContext || ![EAGLContext setCurrentContext:host.glContext]) return false;
      hardware->get_current_framebuffer = Host4LibretroCurrentFramebuffer;
      hardware->get_proc_address = Host4LibretroGLProcAddress;
      host.hardware = *hardware;
      return true;
    }
    default:
      return false;
  }
}

static void Host4LibretroVideo(const void *data, unsigned width, unsigned height, size_t pitch) {
  Host4FlutterLibretroPlugin *host = currentHost;
  if (data == RETRO_HW_FRAME_BUFFER_VALID) {
    [host receiveHardwareFrameWidth:width height:height];
  } else {
    [host receiveFrame:data width:width height:height pitch:pitch];
  }
}

static uintptr_t Host4LibretroCurrentFramebuffer(void) {
  return currentHost.framebuffer;
}

static retro_proc_address_t Host4LibretroGLProcAddress(const char *name) {
  return (retro_proc_address_t)dlsym(RTLD_DEFAULT, name);
}

static void Host4LibretroAudio(int16_t left, int16_t right) {
  int16_t stereo[2] = {left, right};
  [(Host4FlutterLibretroPlugin *)currentHost receiveAudio:stereo frames:1];
}

static size_t Host4LibretroAudioBatch(const int16_t *data, size_t frames) {
  return [(Host4FlutterLibretroPlugin *)currentHost receiveAudio:data frames:frames];
}

static void Host4LibretroInputPoll(void) {}

static int16_t Host4LibretroInputState(unsigned port, unsigned device, unsigned index, unsigned id) {
  Host4FlutterLibretroPlugin *host = currentHost;
  if (!host || port >= 4) return 0;
  if (device == RETRO_DEVICE_JOYPAD) {
    if (id == RETRO_DEVICE_ID_JOYPAD_MASK) return host->_buttons[port];
    return id < 16 && (host->_buttons[port] & (1 << id)) ? 1 : 0;
  }
  if (device == RETRO_DEVICE_ANALOG && index < 2 && id < 2) return host->_axes[port][index][id];
  return 0;
}

static int Host4LibretroButtonId(NSString *button) {
  if ([button isEqualToString:@"b"]) return RETRO_DEVICE_ID_JOYPAD_B;
  if ([button isEqualToString:@"y"]) return RETRO_DEVICE_ID_JOYPAD_Y;
  if ([button isEqualToString:@"select"]) return RETRO_DEVICE_ID_JOYPAD_SELECT;
  if ([button isEqualToString:@"start"]) return RETRO_DEVICE_ID_JOYPAD_START;
  if ([button isEqualToString:@"up"]) return RETRO_DEVICE_ID_JOYPAD_UP;
  if ([button isEqualToString:@"down"]) return RETRO_DEVICE_ID_JOYPAD_DOWN;
  if ([button isEqualToString:@"left"]) return RETRO_DEVICE_ID_JOYPAD_LEFT;
  if ([button isEqualToString:@"right"]) return RETRO_DEVICE_ID_JOYPAD_RIGHT;
  if ([button isEqualToString:@"a"]) return RETRO_DEVICE_ID_JOYPAD_A;
  if ([button isEqualToString:@"x"]) return RETRO_DEVICE_ID_JOYPAD_X;
  if ([button isEqualToString:@"l"]) return RETRO_DEVICE_ID_JOYPAD_L;
  if ([button isEqualToString:@"r"]) return RETRO_DEVICE_ID_JOYPAD_R;
  if ([button isEqualToString:@"l2"]) return RETRO_DEVICE_ID_JOYPAD_L2;
  if ([button isEqualToString:@"r2"]) return RETRO_DEVICE_ID_JOYPAD_R2;
  if ([button isEqualToString:@"l3"]) return RETRO_DEVICE_ID_JOYPAD_L3;
  if ([button isEqualToString:@"r3"]) return RETRO_DEVICE_ID_JOYPAD_R3;
  return -1;
}

@end
