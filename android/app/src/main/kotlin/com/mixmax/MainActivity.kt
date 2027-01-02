package com.mixmax

import android.content.Intent
import com.mixmax.player.NativeRadioPlayer
import com.mixmax.player.NativeStreamPlayer
import com.mixmax.push.PushHelper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var texturePlayer: NativeStreamPlayer? = null
    private var radioPlayer: NativeRadioPlayer? = null
    private var wallpaperHelper: WallpaperHelper? = null
    private var pushHelper: PushHelper? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        texturePlayer?.detach()
        texturePlayer = NativeStreamPlayer(this, flutterEngine).also { it.attach() }
        radioPlayer?.detach()
        radioPlayer = NativeRadioPlayer(this, flutterEngine).also { it.attach() }
        wallpaperHelper?.detach()
        wallpaperHelper = WallpaperHelper(this, flutterEngine).also { it.attach() }
        pushHelper?.detach()
        pushHelper = PushHelper(this, flutterEngine).also { it.attach() }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pushHelper?.handleNewIntent(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        texturePlayer?.detach()
        texturePlayer = null
        radioPlayer?.detach()
        radioPlayer = null
        wallpaperHelper?.detach()
        wallpaperHelper = null
        pushHelper?.detach()
        pushHelper = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
