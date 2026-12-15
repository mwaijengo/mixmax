# Room databases are created by reflection (<Name>_Impl). R8 strips/renames
# them in release builds, which crashed WorkManager (pulled in by
# better_player_plus) at startup.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.** { *; }
-keep class androidx.work.** { *; }
-keep class androidx.startup.** { *; }

# Video player plugins (ExoPlayer / Media3) use reflection for renderers & extensions.
-keep class com.google.android.exoplayer2.** { *; }
-keep class androidx.media3.** { *; }
-keep class uz.shift.** { *; }
-keep class com.jhomlala.better_player.** { *; }
-dontwarn com.google.android.exoplayer2.**
-dontwarn androidx.media3.**

# WebView JS bridges (webview_flutter / youtube_player_iframe)
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
