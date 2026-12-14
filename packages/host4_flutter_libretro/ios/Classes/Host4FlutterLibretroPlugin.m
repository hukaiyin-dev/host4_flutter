#import "Host4FlutterLibretroPlugin.h"

#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "Libretro/libretro.h"

typedef UIView *(*RAEmbedStart)(const char *, const char *, const char *, NSData *);
typedef void (*RAEmbedStop)(void);
typedef void (*RAEmbedButton)(unsigned, unsigned, bool);
typedef void (*RAEmbedAxis)(unsigned, unsigned, int16_t, int16_t);
typedef void (*RAEmbedVoid)(void);
typedef void (*RAEmbedRate)(double);
typedef NSData *(*RAEmbedSave)(void);
typedef BOOL (*RAEmbedLoad)(NSData *);

static int Host4LibretroButtonId(NSString *button);

typedef void (*RAEmbedPointer)(UIView *, CGPoint, bool);

@interface Host4StylusView : UIView
@property(nonatomic, assign) RAEmbedPointer sendPointer;
- (void)releasePointer;
@end

@implementation Host4StylusView {
  UITouch *_activeTouch;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_activeTouch || !self.sendPointer) return;
  _activeTouch = touches.anyObject;
  self.sendPointer(self, [_activeTouch locationInView:self], true);
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_activeTouch && [touches containsObject:_activeTouch])
    self.sendPointer(self, [_activeTouch locationInView:self], true);
}

- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (!self.window) [self releasePointer];
}

- (void)applicationWillResignActive:(NSNotification *)notification {
  [self releasePointer];
}

- (void)releasePointer {
  if (!_activeTouch) return;
  _activeTouch = nil;
  self.sendPointer(self, CGPointZero, false);
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_activeTouch && [touches containsObject:_activeTouch]) [self releasePointer];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self touchesEnded:touches withEvent:event];
}
@end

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
@property(nonatomic, assign) NSUInteger raGeneration;
@property(nonatomic, strong) Host4StylusView *stylus;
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
    self.raConfigPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"pantas-retroarch-%@.cfg", NSUUID.UUID.UUIDString]];
    BOOL usesStylus = [coreName isEqualToString:@"desmume_libretro_ios"];
#if DEBUG
    if ([coreName isEqualToString:@"flycast_libretro"]) {
      NSString *documents = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject.path;
      NSString *logDir = [documents stringByAppendingPathComponent:@"LibretroDiagnostics/Flycast"];
      config = [config stringByAppendingFormat:@"log_verbosity = \"true\"\nlog_to_file = \"true\"\nfrontend_log_level = \"0\"\nlibretro_log_level = \"0\"\nlog_dir = \"%@\"\n", escape(logDir)];
      NSLog(@"[LibretroDiag] Flycast runtime logs: %@", logDir);
    }
#endif
    NSString *optionsPath = [self.raConfigPath stringByAppendingPathExtension:@"opt"];
    if (usesStylus) {
      NSString *options = @"desmume_pointer_mouse = \"enabled\"\ndesmume_pointer_type = \"touch\"\n";
      if (![options writeToFile:optionsPath atomically:YES encoding:NSUTF8StringEncoding error:error]) {
        self.raConfigPath = nil;
        return nil;
      }
      config = [config stringByAppendingFormat:@"core_options_path = \"%@\"\ngame_specific_options = \"false\"\n", escape(optionsPath)];
    }
    if (![config writeToFile:self.raConfigPath atomically:YES encoding:NSUTF8StringEncoding error:error]) {
      if (usesStylus) [files removeItemAtPath:optionsPath error:nil];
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
      if (usesStylus) [files removeItemAtPath:optionsPath error:nil];
      [files removeItemAtPath:self.raConfigPath error:nil];
      self.raConfigPath = nil;
      *error = [self error:@"RetroArch could not start this game"];
      return nil;
    }
    [self.platformView attachGameView:self.raGameView];
    if (usesStylus) {
      Host4StylusView *stylus = [[Host4StylusView alloc] initWithFrame:self.raGameView.bounds];
      stylus.sendPointer = (RAEmbedPointer)dlsym(self.raLibrary, "ra_embed_set_pointer");
      if (!stylus.sendPointer) {
        [self stopRetroArchSession];
        *error = [self error:@"RetroArch touch input unavailable"];
        return nil;
      }
      stylus.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
      [[NSNotificationCenter defaultCenter] addObserver:stylus selector:@selector(applicationWillResignActive:)
          name:UIApplicationWillResignActiveNotification object:nil];
      [self.raGameView addSubview:stylus];
      self.stylus = stylus;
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
    [self.stylus releasePointer];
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
    const char *symbol = [method isEqualToString:@"saveState"] ? "ra_embed_save_state" : "ra_embed_save_sram";
    RAEmbedSave save = (RAEmbedSave)dlsym(self.raLibrary, symbol);
    NSData *data = save ? save() : nil;
    if (!data && [method isEqualToString:@"saveState"]) {
      *error = [self error:@"Core does not support save states"];
      return nil;
    }
    return [data base64EncodedStringWithOptions:0] ?: @"";
  }
  if ([method isEqualToString:@"loadState"]) {
    NSData *data = [arguments[@"state"] isKindOfClass:NSString.class]
        ? [[NSData alloc] initWithBase64EncodedString:arguments[@"state"] options:0] : nil;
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

- (void)stopRetroArchSession {
  UIView *gameView = self.raGameView;
  if (!gameView && !self.raConfigPath) return;
  if (self.stylus) {
    [self.stylus releasePointer];
    [[NSNotificationCenter defaultCenter] removeObserver:self.stylus];
    self.stylus.sendPointer = NULL;
    [self.stylus removeFromSuperview];
    self.stylus = nil;
  }
  [self.platformView detachGameView:gameView];
  RAEmbedStop stop = (RAEmbedStop)dlsym(self.raLibrary, "ra_embed_stop");
  if (stop) stop();
  NSLog(@"[LibretroDiag] ios_ra_stop_cleanup generation=%lu subviews=%lu",
        (unsigned long)self.raGeneration, (unsigned long)gameView.subviews.count);
  // The current Runtime exposes a reused Cocoa root view.  Detach any stale
  // render subviews after the Runtime stop so the next launch cannot inherit
  // an old GL surface.  Runtime-level teardown remains the authoritative
  // cleanup and this is deliberately kept as a defensive host-side barrier.
  [gameView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
  self.raGameView = nil;
  if (self.raConfigPath) {
    [NSFileManager.defaultManager removeItemAtPath:[self.raConfigPath stringByAppendingPathExtension:@"opt"] error:nil];
    [NSFileManager.defaultManager removeItemAtPath:self.raConfigPath error:nil];
  }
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
