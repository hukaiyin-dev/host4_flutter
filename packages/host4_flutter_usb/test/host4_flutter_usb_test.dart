import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:host4_flutter_usb/host4_flutter_usb.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('host4_flutter_device_native');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('lists attached USB devices with and without a readable SN', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'listUsbDevices');
      return [
        {
          'vendorId': 9029,
          'productId': 57607,
          'serialNumber': 'SN-001',
          'deviceName': '/dev/bus/usb/001/002',
          'productName': 'Controller',
          'manufacturerName': 'Example',
          'hasPermission': true,
        },
        {
          'vendorId': 9029,
          'productId': 57607,
          'deviceName': '/dev/bus/usb/001/003',
          'hasPermission': false,
        },
      ];
    });

    final List<NativeUsbDeviceInfo> devices = await Host4Usb().listDevices();

    expect(devices, hasLength(2));
    expect(devices.first.vendorId, 9029);
    expect(devices.first.productId, 57607);
    expect(devices.first.serialNumber, 'SN-001');
    expect(devices.first.productName, 'Controller');
    expect(devices.first.manufacturerName, 'Example');
    expect(devices.last.serialNumber, isNull);
  });

  test(
    'returns an empty list off Android without invoking the channel',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      expect(await Host4Usb().listDevices(), isEmpty);
    },
  );

  test('usb package exposes discovery and connect API', () {
    final usb = Host4Usb();

    expect(usb.isImplemented, isTrue);
    expect(usb.discovery(), isA<Host4UsbDiscovery>());
    expect(usb.reconnect, isA<Function>());
    expect(usb.release, isA<Function>());
  });
}
