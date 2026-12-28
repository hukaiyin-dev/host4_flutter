#import "Host4FlutterLibretroPlugin.h"

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "Libretro/libretro.h"

typedef UIView *(*RAEmbedStart)(const char *, const char *, const char *, NSData *);
typedef void (*RAEmbedStop)(void);
typedef void (*RAEmbedButton)(unsigned, unsigned, bool);
typedef void (*RAEmbedAxis)(unsigned, unsigned, int16_t, int16_t);
typedef void (*RAEmbedVoid)(void);
typedef void (*RAEmbedRate)(double);
typedef bool (*RAFastMotion)(bool);
typedef NSData *(*RAEmbedSave)(void);
// Match RetroArch's retro_ctx_serialize_info_t. The embedded file-based
// save API can return before its asynchronous write has completed.
typedef struct {
  const void *data_const;
  void *data;
  size_t size;
} RAStateInfo;
typedef size_t (*RAStateSize)(void);
typedef bool (*RAStateSave)(RAStateInfo *);
typedef bool (*RAStateLoad)(const void *, size_t);

static int Host4LibretroButtonId(NSString *button);

@interface Host4RetroArchPlatformView : NSObject <FlutterPlatformView>
- (instancetype)initWithFrame:(CGRect)frame
                viewIdentifier:(int64_t)viewId
              binaryMessenger:(NSObject<FlutterBinaryMessenger> *)messenger
                 methodHandler:(FlutterMethodCallHandler)methodHandler;
- (void)attachGameView:(UIView *)gameView;
- (void)detachGameView:(UIView *)gameView;
@end

@implementation Host4RetroArchPlatformView {
  UIView *_container;
  UIView *_gameView;
  FlutterMethodChannel *_channel;
}

- (instancetype)initWithFrame:(CGRect)frame
                viewIdentifier:(int64_t)viewId
              binaryMessenger:(NSObject<FlutterBinaryMessenger> *)messenger
                 methodHandler:(FlutterMethodCallHandler)methodHandler {
  if ((self = [super init])) {
    _container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, frame.size.width, frame.size.height)];
    _container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    NSString *name = [NSString stringWithFormat:@"host4_flutter_libretro/game_surface/%lld", viewId];
    _channel = [FlutterMethodChannel methodChannelWithName:name binaryMessenger:messenger];
    [_channel setMethodCallHandler:methodHandler];
  }
  return self;
}

- (UIView *)view { return _container; }

- (void)attachGameView:(UIView *)gameView {
  if (_gameView == gameView) return;
  [_gameView removeFromSuperview];
  _gameView = gameView;
  if (!_gameView) return;
  _gameView.frame = _container.bounds;
  _gameView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_container addSubview:_gameView];
}

- (void)detachGameView:(UIView *)gameView {
  if (gameView && _gameView != gameView) return;
  [_gameView removeFromSuperview];
  _gameView = nil;
}

@end

@interface Host4FlutterLibretroPlugin () <FlutterPlatformViewFactory>
@property(nonatomic, strong) FlutterMethodChannel *channel;
@property(nonatomic, strong) NSObject<FlutterBinaryMessenger> *messenger;
@property(nonatomic, assign) void *raLibrary;
@property(nonatomic, strong) UIView *raGameView;
@property(nonatomic, weak) Host4RetroArchPlatformView *platformView;
@property(nonatomic, strong) NSString *raConfigPath;
@property(nonatomic, strong) NSNumber *previousIOBufferDuration;
@property(nonatomic, assign) NSUInteger raGeneration;
@property(nonatomic, strong) NSTimer *bootTimer;
@property(nonatomic, strong) UIActivityIndicatorView *bootIndicator;
@property(nonatomic, assign) BOOL bootFastForward;
@end

@implementation Host4FlutterLibretroPlugin

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  Host4FlutterLibretroPlugin *plugin = [[Host4FlutterLibretroPlugin alloc] init];
  plugin.messenger = registrar.messenger;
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
  __weak Host4FlutterLibretroPlugin *weakSelf = self;
  Host4RetroArchPlatformView *view = [[Host4RetroArchPlatformView alloc]
      initWithFrame:frame
      viewIdentifier:viewId
      binaryMessenger:self.messenger
      methodHandler:^(FlutterMethodCall *call, FlutterResult result) {
        [weakSelf handleMethodCall:call result:result];
      }];
  self.platformView = view;
  if (self.raGameView) [view attachGameView:self.raGameView];
  return view;
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  NSDictionary *arguments = [call.arguments isKindOfClass:NSDictionary.class] ? call.arguments : @{};
  NSLog(@"[LibretroDiag] ios_method method=%@ view=%p", call.method, self.platformView);
  dispatch_async(dispatch_get_main_queue(), ^{
    NSError *error = nil;
    id value = [self performRetroArchMethod:call.method arguments:arguments error:&error];
    if (error) {
      result([FlutterError errorWithCode:@"libretro_error"
                                  message:error.localizedDescription
                                  details:nil]);
    } else {
      result(value ?: [NSNull null]);
    }
  });
}

- (id)performRetroArchMethod:(NSString *)method
                    arguments:(NSDictionary *)arguments
                        error:(NSError **)error {
  if ([method isEqualToString:@"launch"]) {
    // Flutter can create the replacement PlatformView before the previous
    // view's asynchronous dispose callback reaches native code.  Never
    // overwrite an active Runtime session: close it through the same cleanup
    // path used by an explicit stop first.
    if (self.raGameView) {
      NSLog(@"[LibretroDiag] ios_ra_launch_replacing generation=%lu gameView=%p",
            (unsigned long)self.raGeneration, self.raGameView);
      [self stopRetroArchSession];
    }
    self.raGeneration += 1;
    NSLog(@"[LibretroDiag] ios_ra_launch_begin generation=%lu existingView=%p existingConfig=%@",
          (unsigned long)self.raGeneration, self.raGameView, self.raConfigPath ? @"yes" : @"no");
    NSString *binary = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:@"RetroArchRuntime.framework/RetroArchRuntime"];
    if (!self.raLibrary) self.raLibrary = dlopen(binary.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!self.raLibrary) {
      *error = [self error:[NSString stringWithUTF8String:dlerror() ?: "Unable to load RetroArch runtime"]];
      return nil;
    }
    NSString *coreName = [arguments[@"core"] isKindOfClass:NSString.class] ? arguments[@"core"] : nil;
    NSString *rom = [arguments[@"romPath"] isKindOfClass:NSString.class] ? arguments[@"romPath"] : nil;
    NSString *core = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:[coreName stringByAppendingString:@".dylib"]];
    if (!coreName || !rom || ![[NSFileManager defaultManager] fileExistsAtPath:core] ||
        ![[NSFileManager defaultManager] fileExistsAtPath:rom]) {
      *error = [self error:@"RetroArch core or ROM is unavailable"];
      return nil;
    }
    NSString *system = [arguments[@"systemPath"] isKindOfClass:NSString.class] ? arguments[@"systemPath"] : nil;
    NSString *save = [arguments[@"savePath"] isKindOfClass:NSString.class] ? arguments[@"savePath"] : nil;
    if (!system || !save) {
      *error = [self error:@"RetroArch system or save path is unavailable"];
      return nil;
    }
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtPath:system withIntermediateDirectories:YES attributes:nil error:error] ||
        ![files createDirectoryAtPath:save withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSString *(^escape)(NSString *) = ^NSString *(NSString *path) {
      return [[path stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
          stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    };
    BOOL accelerateBoot = [coreName isEqualToString:@"parallel_dc_libretro_ios"] ||
        [coreName isEqualToString:@"pcsx_rearmed_libretro_ios"] ||
        [coreName isEqualToString:@"mednafen_saturn_libretro_ios"];
    NSString *config = [NSString stringWithFormat:
        @"system_directory = \"%@\"\n"
         "savefile_directory = \"%@\"\n"
         "savestate_directory = \"%@\"\n"
         "video_driver = \"gl\"\n"
         "audio_driver = \"coreaudio\"\n"
         "input_driver = \"cocoa\"\n"
         "input_joypad_driver = \"mfi\"\n"
         "config_save_on_exit = \"false\"\n"
         "history_list_enable = \"false\"\n"
         "video_font_enable = \"false\"\n"
         "menu_enable_widgets = \"false\"\n"
         "fps_show = \"false\"\n"
         "statistics_show = \"false\"\n"
         "content_runtime_log = \"false\"\n"
         "input_max_users = \"4\"\n"
         "input_player1_b_btn = \"0\"\n"
         "input_player1_y_btn = \"1\"\n"
         "input_player1_select_btn = \"2\"\n"
         "input_player1_start_btn = \"3\"\n"
         "input_player1_up_btn = \"4\"\n"
         "input_player1_down_btn = \"5\"\n"
         "input_player1_left_btn = \"6\"\n"
         "input_player1_right_btn = \"7\"\n"
         "input_player1_a_btn = \"8\"\n"
         "input_player1_x_btn = \"9\"\n"
         "input_player1_l_btn = \"10\"\n"
         "input_player1_r_btn = \"11\"\n"
         "input_player1_l2_btn = \"12\"\n"
         "input_player1_r2_btn = \"13\"\n"
         "input_player1_l3_btn = \"14\"\n"
         "input_player1_r3_btn = \"15\"\n"
         "input_player1_joypad_index = \"0\"\n",
        escape(system), escape(save), escape(save)];
    if (accelerateBoot) {
      config = [config stringByAppendingString:@"fastforward_ratio = \"4.0\"\n"
                                                "notification_show_fast_forward = \"false\"\n"];
    }
    NSString *options = nil;
    if ([coreName isEqualToString:@"azahar_libretro"]) {
      options = @"citra_use_fastinterp = \"disabled\"\n"
                 "citra_graphics_api = \"Software\"\n";
    } else if ([coreName isEqualToString:@"parallel_dc_libretro_ios"] &&
               [@[@"cdi", @"zip", @"7z"] containsObject:rom.pathExtension.lowercaseString]) {
      // Use REIOS for CDI and NAOMI archives. The core still loads the
      // required hardware BIOS when it detects an Atomiswave cartridge.
      options = @"reicast_use_real_bios = \"disabled\"\n";
    } else if ([coreName isEqualToString:@"geolith_libretro_ios"]) {
      options = @"geolith_system_type = \"mvs\"\n";
    } else if ([coreName isEqualToString:@"pcsx2_libretro_ios"]) {
      options = @"pcsx2_ee_cpu = \"Interpreter\"\n"
                 "pcsx2_mtvu = \"disabled\"\n"
                 "pcsx2_fastcdvd = \"enabled\"\n"
                 "pcsx2_renderer = \"Software (SW)\"\n";
    } else if ([coreName isEqualToString:@"dolphin_libretro_ios"]) {
      options = @"dolphin_cpu_core = \"4\"\n"
                 "dolphin_wiimote_default_device = \"nunchuk\"\n"
                 "dolphin_osd_enabled = \"disabled\"\n"
                 "dolphin_log_popups_enabled = \"disabled\"\n"
                 "dolphin_fastmem = \"disabled\"\n"
                 "dolphin_dsp_jit = \"disabled\"\n";
    }
    if (options) {
      NSString *path = [system stringByAppendingPathComponent:@"pantas-core-options.cfg"];
      if (![options writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error]) return nil;
      config = [config stringByAppendingFormat:@"global_core_options = \"true\"\ncore_options_path = \"%@\"\n", escape(path)];
    }
    // Keep the runtime defaults on other cores and routes with longer audio callbacks.
    if ([coreName isEqualToString:@"fceumm_libretro_ios"]) {
      AVAudioSession *session = AVAudioSession.sharedInstance;
      if ([session.currentRoute.outputs.firstObject.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker]) {
        NSTimeInterval previous = session.preferredIOBufferDuration;
        if ([session setPreferredIOBufferDuration:0.005 error:nil]) {
          self.previousIOBufferDuration = @(previous);
          if (session.IOBufferDuration > 0 && session.IOBufferDuration <= 0.006) {
            config = [config stringByAppendingString:@"audio_latency = \"32\"\n"
                                                       "audio_threaded_pipeline = \"false\"\n"];
          } else {
            [self restoreIOBufferDuration];
          }
        }
      }
    }
    self.raConfigPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"pantas-retroarch-%@.cfg", NSUUID.UUID.UUIDString]];
    if (![config writeToFile:self.raConfigPath atomically:YES encoding:NSUTF8StringEncoding error:error]) {
      [self restoreIOBufferDuration];
      self.raConfigPath = nil;
      return nil;
    }
    NSData *sram = [arguments[@"sram"] isKindOfClass:NSString.class]
        ? [[NSData alloc] initWithBase64EncodedString:arguments[@"sram"] options:0] : nil;
    RAEmbedStart start = (RAEmbedStart)dlsym(self.raLibrary, "ra_embed_start");
    NSLog(@"[LibretroDiag] ios_ra_symbols start=%p library=%p", start, self.raLibrary);
    self.raGameView = start ? start(core.fileSystemRepresentation, rom.fileSystemRepresentation,
                                    self.raConfigPath.fileSystemRepresentation, sram) : nil;
    if (!self.raGameView) {
      [files removeItemAtPath:self.raConfigPath error:nil];
      [self restoreIOBufferDuration];
      self.raConfigPath = nil;
      *error = [self error:@"RetroArch could not start this game"];
      return nil;
    }
    [self.platformView attachGameView:self.raGameView];
    // Keep normal timing for PCSX2, Dolphin and Azahar during blank startup frames.
    if (accelerateBoot || [coreName isEqualToString:@"pcsx2_libretro_ios"] ||
        [coreName isEqualToString:@"dolphin_libretro_ios"] ||
        [coreName isEqualToString:@"azahar_libretro"]) {
      [self monitorBootWithFastForward:accelerateBoot];
    }
    NSLog(@"[LibretroDiag] ios_ra_launch_ready generation=%lu gameView=%p platformView=%p",
          (unsigned long)self.raGeneration, self.raGameView, self.platformView);
    return @YES;
  }
  if ([method isEqualToString:@"stop"]) {
    NSLog(@"[LibretroDiag] ios_ra_stop_begin generation=%lu gameView=%p platformView=%p",
          (unsigned long)self.raGeneration, self.raGameView, self.platformView);
    [self stopRetroArchSession];
    NSLog(@"[LibretroDiag] ios_ra_stop_end generation=%lu", (unsigned long)self.raGeneration);
    return @YES;
  }
  if (!self.raGameView) {
    *error = [self error:@"No RetroArch game is running"];
    return nil;
  }
  if (self.bootTimer && ([method isEqualToString:@"setRate"] ||
                         [method isEqualToString:@"loadState"] ||
                         [method isEqualToString:@"pause"] ||
                         [method isEqualToString:@"restart"])) [self finishBoot];
  if ([method isEqualToString:@"button"]) {
    int player = [arguments[@"player"] intValue] - 1;
    int button = Host4LibretroButtonId(arguments[@"button"]);
    if (player < 0 || player >= 4 || button < 0) {
      *error = [self error:@"Invalid player or button"];
      return nil;
    }
    RAEmbedButton send = (RAEmbedButton)dlsym(self.raLibrary, "ra_embed_set_button");
    NSLog(@"[LibretroDiag] ios_ra_button player=%d button=%d down=%d symbol=%p", player, button,
          [arguments[@"down"] boolValue], send);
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
    NSLog(@"[LibretroDiag] ios_ra_axis player=%d stick=%d x=%d y=%d symbol=%p", player, stick, x, y, send);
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
  if ([method isEqualToString:@"saveSram"]) {
    RAEmbedSave save = (RAEmbedSave)dlsym(self.raLibrary, "ra_embed_save_sram");
    NSData *data = save ? save() : nil;
    return [data base64EncodedStringWithOptions:0] ?: @"";
  }
  if ([method isEqualToString:@"saveState"]) {
    RAStateSize size = (RAStateSize)dlsym(self.raLibrary, "core_serialize_size");
    RAStateSave save = (RAStateSave)dlsym(self.raLibrary, "core_serialize");
    size_t length = size ? size() : 0;
    if (!length || !save) {
      *error = [self error:@"Core does not support save states"];
      return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:length];
    RAStateInfo info = {.data = data.mutableBytes, .size = length};
    if (!info.data || !save(&info)) {
      *error = [self error:@"Failed to save state"];
      return nil;
    }
    return [data base64EncodedStringWithOptions:0];
  }
  if ([method isEqualToString:@"loadState"]) {
    NSData *data = [arguments[@"state"] isKindOfClass:NSString.class]
        ? [[NSData alloc] initWithBase64EncodedString:arguments[@"state"] options:0] : nil;
    // RetroArch accepts both raw core data and its eight-byte RASTATE header.
    RAStateLoad load = (RAStateLoad)dlsym(self.raLibrary, "content_deserialize_state");
    if (data.length < 8 || !load || !load(data.bytes, data.length)) {
      *error = [self error:@"Failed to load state"];
      return nil;
    }
    return @YES;
  }
  *error = [self error:[NSString stringWithFormat:@"Unsupported RetroArch action: %@", method]];
  return nil;
}

// Hardware cores can submit blank frames throughout BIOS startup. Sample only
// the game surface, excluding controls, letterboxing and the activity indicator.
static BOOL BootFrameIsBlank(UIView *view) {
  uint8_t pixels[12][16][4] = {0};
  CGColorSpaceRef color = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = CGBitmapContextCreate(pixels, 16, 12, 8, 64, color,
      (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(color);
  if (!context) return NO;
  UIGraphicsPushContext(context);
  BOOL drawn = [view drawViewHierarchyInRect:CGRectMake(0, 0, 16, 12) afterScreenUpdates:NO];
  UIGraphicsPopContext();
  CGContextRelease(context);
  if (!drawn) return NO;
  for (int y = 4; y < 8; y++)
    for (int x = 3; x < 13; x++)
      if (pixels[y][x][0] + pixels[y][x][1] + pixels[y][x][2] > 24) return NO;
  return YES;
}

- (void)monitorBootWithFastForward:(BOOL)accelerate {
  RAFastMotion fast = accelerate ? (RAFastMotion)dlsym(self.raLibrary, "runloop_set_fastmotion") : NULL;
  __weak typeof(self) weakSelf = self;
  __block int blank = 0, visible = 0, samples = 0;
  self.bootTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
    typeof(self) host = weakSelf;
    UIView *view = host.raGameView;
    // Allow for a BIOS logo preceding the blank interval. Stop after 15 s of
    // continuous picture, with a hard limit of 60 s for the entire launch.
    if (++samples >= 120 || visible >= 30) {
      [host finishBoot];
      return;
    }
    if (!view.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (!BootFrameIsBlank(view)) {
      visible++;
      blank = 0;
      [host stopBootActivity];
      return;
    }
    visible = 0;
    if (++blank != 2) return;
    UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    indicator.color = UIColor.whiteColor;
    indicator.userInteractionEnabled = NO;
    indicator.center = view.center;
    indicator.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
        UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [view.superview addSubview:indicator];
    [indicator startAnimating];
    host.bootIndicator = indicator;
    host.bootFastForward = fast && fast(true);
  }];
}

- (void)stopBootActivity {
  [self.bootIndicator removeFromSuperview];
  self.bootIndicator = nil;
  if (self.bootFastForward) {
    RAFastMotion fast = (RAFastMotion)dlsym(self.raLibrary, "runloop_set_fastmotion");
    if (fast) fast(false);
    self.bootFastForward = NO;
  }
}

- (void)finishBoot {
  [self.bootTimer invalidate];
  self.bootTimer = nil;
  [self stopBootActivity];
}

- (void)restoreIOBufferDuration {
  if (!self.previousIOBufferDuration) return;
  [AVAudioSession.sharedInstance setPreferredIOBufferDuration:self.previousIOBufferDuration.doubleValue error:nil];
  self.previousIOBufferDuration = nil;
}

- (void)stopRetroArchSession {
  [self finishBoot];
  UIView *gameView = self.raGameView;
  if (!gameView && !self.raConfigPath) return;
  [self.platformView detachGameView:gameView];
  RAEmbedStop stop = (RAEmbedStop)dlsym(self.raLibrary, "ra_embed_stop");
  if (stop) stop();
  [self restoreIOBufferDuration];
  NSLog(@"[LibretroDiag] ios_ra_stop_cleanup generation=%lu subviews=%lu",
        (unsigned long)self.raGeneration, (unsigned long)gameView.subviews.count);
  // The current Runtime exposes a reused Cocoa root view.  Detach any stale
  // render subviews after the Runtime stop so the next launch cannot inherit
  // an old GL surface.  Runtime-level teardown remains the authoritative
  // cleanup and this is deliberately kept as a defensive host-side barrier.
  [gameView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
  self.raGameView = nil;
  if (self.raConfigPath) [NSFileManager.defaultManager removeItemAtPath:self.raConfigPath error:nil];
  self.raConfigPath = nil;
}

- (NSError *)error:(NSString *)message {
  return [NSError errorWithDomain:@"Host4FlutterLibretro" code:1
                          userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (void)dealloc {
  [self stopRetroArchSession];
  if (self.raLibrary) dlclose(self.raLibrary);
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
