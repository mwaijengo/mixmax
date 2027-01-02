# Room databases are created by reflection (<Name>_Impl).
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.** { *; }
-keep class androidx.work.** { *; }
-keep class androidx.startup.** { *; }

# Video player (ExoPlayer / Media3 / OkHttp / MixMax NativeStreamPlayer)
-keep class com.google.android.exoplayer2.** { *; }
-keep class androidx.media3.** { *; }
-keep class com.mixmax.player.** { *; }
-keep class okhttp3.** { *; }
-dontwarn com.google.android.exoplayer2.**
-dontwarn androidx.media3.**
-dontwarn okhttp3.**
-dontwarn okio.**

# WebView JS bridges (flutter_inappwebview)
-keep class com.pichillilorenzo.flutter_inappwebview_android.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Firebase Cloud Messaging + MixMax push bridge
-keep class com.mixmax.push.** { *; }
-keep class com.google.firebase.messaging.** { *; }
