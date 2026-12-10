# R8 keep rules for the SurePesa release build.
#
# Flutter's engine and most plugins ship their own consumer ProGuard rules, so this file only
# adds the rules that are known to be needed on top of them for the plugins SurePesa uses.

# --- Flutter deferred components / Play Core -------------------------------------------------
# main.dart uses `deferred as` imports. The Flutter embedding references Play Core split-install
# classes even in an app with no dynamic feature modules; without these R8 fails the release
# build ("Missing class com.google.android.play.core...").
-dontwarn com.google.android.play.core.**
-keep class com.google.android.play.core.** { *; }

# --- Firebase Cloud Messaging (push notifications) -------------------------------------------
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**

# --- ML Kit barcode scanning (mobile_scanner, QR payments) -----------------------------------
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-dontwarn com.google.mlkit.**

# --- Biometric unlock (local_auth) ----------------------------------------------------------
-keep class androidx.biometric.** { *; }

# --- Play Integrity (device attestation) ----------------------------------------------------
-keep class com.google.android.play.core.integrity.** { *; }
-dontwarn com.google.android.play.core.integrity.**

# --- Keep annotations and Flutter plugin registration ---------------------------------------
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.plugin.** { *; }
