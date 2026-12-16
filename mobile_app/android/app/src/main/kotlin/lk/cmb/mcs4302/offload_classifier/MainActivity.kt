package lk.cmb.mcs4302.offload_classifier

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Passes string extras of the launch intent to Flutter, so a benchmark can be
 * started from a script, e.g.
 *   adb shell am start -n lk.cmb.mcs4302.offload_classifier/.MainActivity \
 *       --es bench 1 --es network 3g --es modes device,edge,cloud,auto
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "launch_args")
            .setMethodCallHandler { call, result ->
                if (call.method == "get") {
                    val extras = intent?.extras
                    val map = HashMap<String, String>()
                    extras?.keySet()?.forEach { k -> extras.getString(k)?.let { map[k] = it } }
                    result.success(map)
                } else {
                    result.notImplemented()
                }
            }
    }
}
