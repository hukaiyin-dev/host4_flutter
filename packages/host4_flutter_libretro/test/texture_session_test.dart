import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:host4_flutter_libretro/host4_flutter_libretro.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('host4_flutter_libretro');
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  late String? current;
  Completer<String>? pendingSave;
  late List<String?> stopped;
  late List<Host4LibretroController> controllers;
  late List<Object> errors;

  setUp(() {
    current = null;
    pendingSave = null;
    stopped = [];
    controllers = [];
    errors = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      switch (call.method) {
        case 'launch':
          current = null;
          final rom = call.arguments['romPath'] as String;
          if (rom == 'bad.nes') throw PlatformException(code: 'rejected');
          current = rom;
          return {'textureId': 7, 'aspectRatio': 1.5};
        case 'stop':
          stopped.add(current);
          current = null;
          return true;
        case 'saveState':
          return pendingSave?.future ?? current;
        default:
          throw UnsupportedError(call.method);
      }
    });
  });

  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  Future<void> show(WidgetTester tester, String rom) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Host4LibretroView(
          key: ValueKey(rom),
          core: 'fceumm_libretro_ios',
          romPath: rom,
          systemPath: '/system',
          savePath: '/save',
          sramBase64: null,
          onControllerReady: controllers.add,
          onLaunched: () {},
          onError: errors.add,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    'replacing a texture view in one frame keeps the next game running',
    (tester) async {
      await show(tester, 'first.nes');
      final first = controllers.single;
      await show(tester, 'next.nes');
      expect(await controllers.last.saveState(), 'next.nes');
      expect(find.byType(UiKitView), findsOneWidget);
      await first.exit();
      expect(current, 'next.nes');
      await tester.pumpWidget(const SizedBox());
      expect(stopped.whereType<String>(), ['next.nes']);
      expect(errors, isEmpty);
    },
    variant: ios,
  );

  testWidgets(
    'a replaced texture session rejects data operations and ignores late playback controls',
    (tester) async {
      await show(tester, 'first.nes');
      final old = controllers.single;
      pendingSave = Completer<String>();
      final lateSave = old.saveState();
      await show(tester, 'next.nes');

      await expectLater(old.saveState(), throwsStateError);
      await expectLater(old.saveSram(), throwsStateError);
      await expectLater(old.loadState('AQID'), throwsStateError);
      await expectLater(old.restart(), throwsStateError);
      final lateResult = expectLater(lateSave, throwsStateError);
      pendingSave!.complete('AQID');
      await lateResult;
      pendingSave = null;

      await old.pause();
      await old.resume(rate: 2);
      await old.setRate(1);
      await old.recoverForeground();
      await old.exit();
      expect(await controllers.last.saveState(), 'next.nes');
      await tester.pumpWidget(const SizedBox());
      expect(stopped, ['next.nes']);
    },
    variant: ios,
  );

  testWidgets(
    'retrying a failed texture launch survives disposal of the failed view',
    (tester) async {
      await show(tester, 'bad.nes');
      expect(errors.single, isA<PlatformException>());
      expect(controllers, isEmpty);
      await show(tester, 'retry.nes');
      expect(await controllers.single.saveState(), 'retry.nes');
      expect(find.byType(UiKitView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(stopped.whereType<String>(), ['retry.nes']);
    },
    variant: ios,
  );

  test(
    'iOS digital directions also drive and release the left stick',
    () async {
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return true;
      });
      for (final core in [
        'parallel_dc_libretro_ios',
        'pcsx2_libretro_ios',
        'dolphin_libretro_ios',
        'fceumm_libretro_ios',
      ]) {
        final controller = Host4LibretroController();
        await controller.launch(
          core: core,
          romPath: 'game',
          systemPath: '/system',
          savePath: '/save',
        );
        calls.clear();
        await controller.keyEvent('right');
        await controller.keyEvent('right', action: 'up');
        final axes = calls.where((call) => call.method == 'axis');
        expect(
          axes.map((call) => call.arguments['x']),
          core == 'fceumm_libretro_ios' ? isEmpty : equals([32767, 0]),
          reason: core,
        );
        final buttons = calls.where((call) => call.method == 'button');
        expect(buttons.map((call) => call.arguments['down']), [true, false]);
        await controller.exit();
      }
    },
  );

  testWidgets(
    'a standalone controller can exit and launch again, stopping each game once',
    (tester) async {
      final controller = Host4LibretroController();
      Future<void> launch(String rom) async {
        await controller.launch(
          core: 'fceumm_libretro_ios',
          romPath: rom,
          systemPath: '/system',
          savePath: '/save',
        );
      }

      await launch('one.nes');
      await controller.exit();
      await controller.exit();
      await launch('two.nes');
      expect(await controller.saveState(), 'two.nes');
      controller.dispose();
      controller.dispose();
      await controller.exit();
      expect(stopped.whereType<String>(), ['one.nes', 'two.nes']);
    },
    variant: ios,
  );
}
