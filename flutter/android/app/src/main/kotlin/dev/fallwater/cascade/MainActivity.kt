package dev.fallwater.cascade

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// audio_service's activity, so playback can live in its foreground service.
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Links open in the browser (updater.dart openLink): https only.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cascade/links").setMethodCallHandler { call, result ->
            val uri = (call.arguments as? String)?.let(Uri::parse)
            if (call.method != "open" || uri?.scheme != "https") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                startActivity(Intent(Intent.ACTION_VIEW, uri))
                result.success(null)
            } catch (e: ActivityNotFoundException) {
                result.error("no-browser", "Nothing on this device opens links", null)
            }
        }
    }
}
