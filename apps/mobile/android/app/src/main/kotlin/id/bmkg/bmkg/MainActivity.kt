package id.bmkg.bmkg

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // FR-006 Android-only bridge; iOS has no counterpart and the Dart side never calls it there.
        NotificationBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        AppUpdateBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        NotificationBridge.detach()
        AppUpdateBridge.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
