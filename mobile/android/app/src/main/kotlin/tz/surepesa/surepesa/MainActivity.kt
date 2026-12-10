package tz.surepesa.surepesa

import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityToken
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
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

        // Play Integrity (Standard API): prepare a token provider, then request request-hash-bound
        // tokens. See lib/services/integrity_service.dart and docs/play-integrity-design.md.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, INTEGRITY_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "prepare" -> {
                    val projectNumber = (call.argument<Any>("cloudProjectNumber") as? Number)?.toLong()
                    if (projectNumber == null || projectNumber == 0L) {
                        result.error("NO_PROJECT", "cloudProjectNumber required", null)
                    } else {
                        IntegrityManagerFactory.createStandard(applicationContext)
                            .prepareIntegrityToken(
                                PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(projectNumber).build(),
                            )
                            .addOnSuccessListener { provider ->
                                integrityProvider = provider
                                result.success(true)
                            }
                            .addOnFailureListener { e -> result.error("PREPARE_FAILED", e.message, null) }
                    }
                }
                "token" -> {
                    val provider = integrityProvider
                    if (provider == null) {
                        result.error("NOT_PREPARED", "Call prepare before token", null)
                    } else {
                        provider.request(
                            StandardIntegrityTokenRequest.builder()
                                .setRequestHash(call.argument<String>("requestHash"))
                                .build(),
                        )
                            .addOnSuccessListener { token: StandardIntegrityToken -> result.success(token.token()) }
                            .addOnFailureListener { e -> result.error("TOKEN_FAILED", e.message, null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private var integrityProvider: StandardIntegrityTokenProvider? = null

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
        const val INTEGRITY_CHANNEL = "surepesa/play_integrity"
    }
}
