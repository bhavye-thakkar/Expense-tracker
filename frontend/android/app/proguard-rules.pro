# Read by Flutter's release build (code shrinking). Without these, flutter_local_notifications can't plan
# reminders in release builds: "reminders not planned: Missing type parameter".

# Gson, which the plugin uses to keep planned notifications, reads generic types at runtime.
# From https://github.com/google/gson/blob/main/examples/android-proguard-example/proguard.cfg
-keepattributes Signature
-keepattributes *Annotation*
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken
-keepclassmembers,allowobfuscation class * { @com.google.gson.annotations.SerializedName <fields>; }

# The plugin's own classes are saved as JSON by field name: keep the names the same from build to build.
-keep class com.dexterous.** { *; }
