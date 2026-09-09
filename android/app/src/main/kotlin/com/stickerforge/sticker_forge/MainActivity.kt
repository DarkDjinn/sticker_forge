package com.stickerforge.sticker_forge

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var whatsAppBridge: WhatsAppBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        WebPEncoderChannel.registerWith(flutterEngine.dartExecutor.binaryMessenger)
        AnimatedWebPEncoderChannel.registerWith(flutterEngine.dartExecutor.binaryMessenger)
        VideoFrameExtractorChannel.registerWith(flutterEngine.dartExecutor.binaryMessenger)
        whatsAppBridge = WhatsAppBridge(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        whatsAppBridge?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        whatsAppBridge?.release()
        super.onDestroy()
    }
}
