package tz.surepesa.surepesa

import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity (not FlutterActivity) because local_auth's biometric prompt needs a
// FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(
                    mapOf(
                        "developerOptions" to globalFlag(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED),
                        "usbDebugging" to globalFlag(Settings.Global.ADB_ENABLED),
                    ),
                )
                "openDeveloperSettings" -> {
                    result.success(open(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS) || open(Settings.ACTION_SETTINGS))
                }
                else -> result.notImplemented()
            }
        }
    }

    /** True when the Settings.Global flag is set to 1. Unreadable counts as off. */
    private fun globalFlag(name: String): Boolean =
        try {
            Settings.Global.getInt(contentResolver, name, 0) == 1
        } catch (e: SecurityException) {
            false
        }

    private fun open(action: String): Boolean =
        try {
            startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }

    companion object {
        const val CHANNEL = "surepesa/device_integrity"
    }
}
