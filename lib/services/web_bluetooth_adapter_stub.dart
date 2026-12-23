import 'ble_service.dart';

/// Returns `null` on non-Web targets so Dart VM tests and Android builds use
/// the native `flutter_blue_plus` or injected test adapter.
BleAdapter? createPlatformWebBleAdapter({
  void Function(String message)? onDebugLog,
}) =>
    null;
