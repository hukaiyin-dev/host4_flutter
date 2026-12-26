import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:host4_flutter_libretro/host4_flutter_libretro.dart';

class _AndroidSession {
  _AndroidSession(int id)
    : channel = MethodChannel('host4_flutter_libretro/game_surface/$id');

  final MethodChannel channel;
  final Completer<bool> firstFrame = Completer<bool>();
  final List<MethodCall> calls = [];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    return switch (call.method) {
      'launch' => await firstFrame.future,
      'saveState' => 'c3RhdGU=',
      'saveSram' => 'cmFt',
      _ => true,
    };
  }

  Future<void> runtimeError(String message) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('runtimeError', message)),
          null,
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<_AndroidSession> sessions;
  late List<Host4LibretroController> controllers;
  late List<String> launches;
  late List<Object> errors;

  setUp(() {
    sessions = [];
    controllers = [];
    launches = [];
    errors = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final args = call.arguments as Map;
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          expect(args['viewType'], 'host4_flutter_libretro/retroarch');
        } else {
          expect(args['viewType'], 'host4_flutter_libretro/game_surface');
          expect(args['hybridFallback'], true);
        }
        final session = _AndroidSession(args['id'] as int);
        sessions.add(session);
        messenger.setMockMethodCallHandler(session.channel, session.handle);
      }
      return null;
    });
  });

  Future<void> show(
    WidgetTester tester,
    String rom, {
    String core = 'fceumm',
    bool? acceptsTouch,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Host4LibretroView(
          key: ValueKey(rom),
          core: core,
          acceptsTouch: acceptsTouch,
          romPath: '/games/$rom',
          systemPath: '/system',
          savePath: '/save',
          sramBase64: 'cmFt',
          onControllerReady: controllers.add,
          onLaunched: () => launches.add(rom),
          onError: errors.add,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('shared cores only forward touch for the selected platform', (
    tester,
  ) async {
    for (final touch in [true, false]) {
      await show(
        tester,
        touch ? 'game.nds' : 'game.gba',
        core: 'noods',
        acceptsTouch: touch,
      );
      final session = sessions.last;
      expect(
        tester
            .widget<Host4GameSurface>(find.byType(Host4GameSurface))
            .acceptsTouch,
        touch,
      );
      expect(session.calls.first.arguments['acceptsTouch'], touch);
      session.firstFrame.complete(true);
      await tester.pump();
    }
  });

  test('touch-capable cores are recognized', () {
    expect(host4CoreUsesTouchInput('desmume_libretro_android'), isTrue);
    expect(host4CoreUsesTouchInput('azahar_libretro_android'), isTrue);
    expect(host4CoreUsesTouchInput('citra_libretro_android'), isTrue);
    expect(host4CoreUsesTouchInput('snes9x_libretro_android'), isFalse);
  });

  testWidgets(
    'waits for the first frame and sends controls to the created view',
    (tester) async {
      await show(tester, 'first.nes');
      final session = sessions.single;
      expect(session.calls.single.method, 'launch');
      expect(session.calls.single.arguments, {
        'core': 'fceumm',
        'romPath': '/games/first.nes',
        'systemPath': '/system',
        'savePath': '/save',
        'sram': 'cmFt',
      });
      expect(controllers, isEmpty);
      expect(launches, isEmpty);

      session.firstFrame.complete(true);
      await tester.pump();
      expect(launches, ['first.nes']);
      final game = controllers.single;
      await game.keyEvent('a', player: 2);
      await game.keyEvent('a', player: 2, action: 'up');
      await game.pause();
      await game.resume(rate: 2);
      await game.restart();
      expect(await game.saveState(), 'c3RhdGU=');
      await game.loadState('c3RhdGU=');
      expect(await game.saveSram(), 'cmFt');
      await game.exit();
      expect(session.calls.skip(1).map((call) => call.method), [
        'button',
        'button',
        'pause',
        'resume',
        'setRate',
        'restart',
        'saveState',
        'loadState',
        'saveSram',
        'stop',
      ]);
      expect(session.calls[1].arguments, {
        'button': 'a',
        'player': 2,
        'down': true,
      });
      expect(session.calls[2].arguments, {
        'button': 'a',
        'player': 2,
        'down': false,
      });
      expect(session.calls[5].arguments, {'rate': 2.0});
      expect(session.calls[8].arguments, {'state': 'c3RhdGU='});
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'iOS platform view uses the same launch and control callbacks',
    (tester) async {
      await show(tester, 'game.nes');
      expect(find.byType(Host4GameSurface), findsOneWidget);
      expect(find.byType(AndroidViewSurface), findsNothing);
      expect(find.byType(UiKitView), findsOneWidget);
      final session = sessions.single;
      final calls = session.calls;
      expect(calls.single.arguments, isNot(contains('acceptsTouch')));
      session.firstFrame.complete(true);
      await tester.pump();
      expect(launches, ['game.nes']);
      final controller = controllers.single;
      await controller.keyEvent('a');
      await controller.pause();
      await controller.resume(rate: 2);
      await tester.pumpWidget(const SizedBox());
      expect(calls.map((call) => call.method), [
        'launch',
        'button',
        'pause',
        'resume',
        'setRate',
        'stop',
      ]);
      expect(errors, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'replacement ignores late first frames and errors on the disposed channel',
    (tester) async {
      await show(tester, 'old.nes');
      final old = sessions.single;
      await show(tester, 'new.nes');
      final current = sessions.last;
      expect(current.channel.name, isNot(old.channel.name));
      expect(old.calls.map((call) => call.method), ['launch', 'stop']);
      expect(current.calls.map((call) => call.method), ['launch']);

      old.firstFrame.complete(true);
      await old.runtimeError('late failure');
      await tester.pump();
      expect(controllers, isEmpty);
      expect(launches, isEmpty);
      expect(errors, isEmpty);
      current.firstFrame.complete(true);
      await tester.pump();
      await current.runtimeError('video stopped');
      expect(controllers, hasLength(1));
      expect(launches, ['new.nes']);
      expect(errors.single.toString(), contains('video stopped'));
    },
  );

  testWidgets(
    'native launch failure is reported and closes only that session',
    (tester) async {
      await show(tester, 'bad.nes');
      final session = sessions.single;
      session.firstFrame.completeError(
        PlatformException(code: 'libretro_error', message: 'ROM rejected'),
      );
      await tester.pump();
      expect(errors.single, isA<PlatformException>());
      expect(launches, isEmpty);
      expect(controllers, isEmpty);
      expect(session.calls.last.method, 'stop');

      await show(tester, 'unpresented.nes');
      sessions.last.firstFrame.complete(false);
      await tester.pump();
      expect(errors, hasLength(2));
      expect(launches, isEmpty);
      expect(controllers, isEmpty);
      expect(sessions.last.calls.last.method, 'stop');
    },
  );

  Future<void> setLifecycle(AppLifecycleState state) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemChannels.lifecycle.name,
          SystemChannels.lifecycle.codec.encodeMessage(state.toString()),
          null,
        );
  }

  testWidgets('first frame can arrive after a long background pause', (
    tester,
  ) async {
    await setLifecycle(AppLifecycleState.resumed);
    await show(tester, 'background.nes');
    final session = sessions.single;
    await tester.pump(const Duration(seconds: 20));
    await setLifecycle(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 1));
    await setLifecycle(AppLifecycleState.resumed);
    expect(errors, isEmpty);
    expect(session.calls.map((call) => call.method), ['launch']);
    expect(controllers, isEmpty);
    session.firstFrame.complete(true);
    await tester.pump();
    expect(launches, ['background.nes']);
    expect(controllers, hasLength(1));
  });

  testWidgets('a launch started while inactive starts timing on resume', (
    tester,
  ) async {
    await setLifecycle(AppLifecycleState.inactive);
    await show(tester, 'inactive.nes');
    final session = sessions.single;
    await tester.pump(const Duration(minutes: 1));
    await setLifecycle(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 29));
    expect(errors, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(errors.single, isA<TimeoutException>());
    expect(launches, isEmpty);
    expect(session.calls.last.method, 'stop');
  });

  testWidgets(
    'a missing first frame times out and a later native reply is ignored',
    (tester) async {
      await setLifecycle(AppLifecycleState.resumed);
      await show(tester, 'invalid-surface.nes');
      final session = sessions.single;
      await tester.pump(const Duration(seconds: 31));
      expect(errors.single, isA<TimeoutException>());
      expect(session.calls.last.method, 'stop');
      session.firstFrame.complete(true);
      await tester.pump();
      expect(errors, hasLength(1));
      expect(controllers, isEmpty);
      expect(launches, isEmpty);
    },
  );
}
