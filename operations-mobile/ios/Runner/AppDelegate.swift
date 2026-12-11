import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SurePesaDeviceIntegrity") else { return }
    let channel = FlutterMethodChannel(name: "surepesa/device_integrity", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "status":
        result([
          "jailbroken": DeviceIntegrity.isJailbroken(),
          "debuggerAttached": DeviceIntegrity.isDebuggerAttached(),
        ])
      case "openDeveloperSettings":
        // iOS has no public link to Developer Mode; open the app's Settings page instead.
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
          result(true)
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// iOS does not let apps read whether Developer Mode is on. The equivalent risks an app can see
/// are a jailbroken device and a debugger attached to the running app.
enum DeviceIntegrity {
  static func isJailbroken() -> Bool {
    #if targetEnvironment(simulator)
      return false
    #else
      let paths = [
        "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib", "/usr/sbin/sshd", "/etc/apt",
        "/private/var/lib/apt/", "/bin/bash", "/usr/libexec/sftp-server", "/var/jb",
      ]
      if paths.contains(where: { FileManager.default.fileExists(atPath: $0) }) { return true }
      // A sandboxed app cannot write outside its container.
      let probe = "/private/surepesa-integrity-\(UUID().uuidString)"
      if (try? "x".write(toFile: probe, atomically: true, encoding: .utf8)) != nil {
        try? FileManager.default.removeItem(atPath: probe)
        return true
      }
      return false
    #endif
  }

  static func isDebuggerAttached() -> Bool {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else { return false }
    return (info.kp_proc.p_flag & P_TRACED) != 0
  }
}
