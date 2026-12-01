<!--
This README describes the package. If you publish this package to pub.dev,
this README's contents appear on the landing page for your package.

For information about how to write a good package README, see the guide for
[writing package pages](https://dart.dev/tools/pub/writing-package-pages).

For general information about developing packages, see the Dart guide for
[creating packages](https://dart.dev/guides/libraries/create-packages)
and the Flutter guide for
[developing packages and plugins](https://flutter.dev/to/develop-packages).
-->

TODO: Put a short description of the package here that helps potential users
know whether this package might be useful for them.

## Features

TODO: List what your package can do. Maybe include images, gifs, or videos.

## Getting started

TODO: List prerequisites and provide or point to information on how to
start using the package.

## Usage

Query the USB peripherals currently attached to Android:

```dart
import 'package:host4_flutter_usb/host4_flutter_usb.dart';

Future<List<NativeUsbDeviceInfo>> listControllers() async {
  final devices = await Host4Usb().listDevices();
  return devices
      .where((device) => device.vendorId == 0x2345 && device.productId == 0xE107)
      .toList();
}
```

Each entry includes integer `vendorId` (VID) and `productId` (PID),
`deviceName` (Android USB path), optional `productName` and `manufacturerName`,
`hasPermission`, and optional `serialNumber` (SN).

The query does not connect to devices or request USB permission. If permission
is missing or the device does not expose a serial number, `serialNumber` is
`null`. After permission is granted through the existing connection flow,
query again to read the SN. No attached devices and non-Android platforms
return an empty list.

## Additional information

TODO: Tell users more about the package: where to find more information, how to
contribute to the package, how to file issues, what response they can expect
from the package authors, and more.
