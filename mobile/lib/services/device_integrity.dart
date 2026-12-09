import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Why SurePesa refuses to run on this device. Empty = the device is fine.
///
/// Android: Developer options or USB debugging is on (another app or a connected computer can
/// then watch or drive the phone). iOS cannot report Developer Mode to apps, so the iOS checks
/// are the equivalent risks it can see: a jailbroken device, or a debugger attached to the app.
class DeviceIntegrity {
  DeviceIntegrity._();

  static const _channel = MethodChannel('surepesa/device_integrity');

  /// Release builds always check. Debug and profile builds skip it so developers can run the
  /// app with Developer options on; build with `--dart-define=ENFORCE_DEVICE_INTEGRITY=true` to
  /// see the block screen while developing.
  static bool get enforced =>
      !kIsWeb && (kReleaseMode || const bool.fromEnvironment('ENFORCE_DEVICE_INTEGRITY'));

  static Future<List<DeviceRisk>> risks() async {
    if (!enforced) return const [];
    try {
      return fromStatus(await _channel.invokeMapMethod<String, bool>('status') ?? const {});
    } on MissingPluginException {
      return const []; // platforms without the native check (desktop)
    }
  }

  /// The native `status` map (Android: developerOptions, usbDebugging; iOS: jailbroken,
  /// debuggerAttached) as the risks that block the app.
  @visibleForTesting
  static List<DeviceRisk> fromStatus(Map<String, bool> status) => [
        if (status['developerOptions'] == true) DeviceRisk.developerOptions,
        if (status['usbDebugging'] == true) DeviceRisk.usbDebugging,
        if (status['jailbroken'] == true) DeviceRisk.jailbroken,
        if (status['debuggerAttached'] == true) DeviceRisk.debuggerAttached,
      ];

  /// Opens the system settings page where the user can turn Developer options off.
  static Future<void> openSettings() async {
    try {
      await _channel.invokeMethod<bool>('openDeveloperSettings');
    } on PlatformException {
      // Nothing to open; the screen already says where to go.
    } on MissingPluginException {
      // Same.
    }
  }
}

enum DeviceRisk {
  developerOptions('Developer options is turned on'),
  usbDebugging('USB debugging is turned on'),
  jailbroken('This iPhone appears to be jailbroken'),
  debuggerAttached('A debugger is attached to SurePesa');

  const DeviceRisk(this.label);

  final String label;
}
