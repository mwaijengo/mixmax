package com.mixmax

import com.mixmax.player.NativeRadioPlayer
import com.mixmax.player.NativeStreamPlayer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var texturePlayer: NativeStreamPlayer? = null
    private var radioPlayer: NativeRadioPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        texturePlayer?.detach()
        texturePlayer = NativeStreamPlayer(this, flutterEngine).also { it.attach() }
        radioPlayer?.detach()
        radioPlayer = NativeRadioPlayer(this, flutterEngine).also { it.attach() }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        texturePlayer?.detach()
        texturePlayer = null
        radioPlayer?.detach()
        radioPlayer = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
