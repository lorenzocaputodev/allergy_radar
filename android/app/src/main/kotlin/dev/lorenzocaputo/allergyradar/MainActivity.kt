package dev.lorenzocaputo.allergyradar

import android.content.Intent
import android.location.Location
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private val reader by lazy { LocationReader(this) }

    // --- Canale della posizione ---
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "enabled" -> result.success(reader.enabled())
                "permission" -> permission(call.argument<Boolean>("ask") == true, result)
                "current" -> current(result)
                "lastKnown" -> lastKnownNow(call.argument<Number>("maxAgeMs")?.toLong() ?: 0L, result)
                "openSettings" -> {
                    startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)),
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    // --- Permesso ---
    private fun permission(ask: Boolean, result: MethodChannel.Result) {
        when {
            reader.granted() -> result.success("granted")
            !ask -> result.success("denied")
            pendingPermission != null -> result.error("busy", "Richiesta di permesso già in corso", null)
            else -> {
                pendingPermission = result
                requestPermissions(arrayOf(LocationReader.PERMISSION), REQUEST_CODE)
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_CODE) return
        val result = pendingPermission ?: return
        pendingPermission = null
        val prefs = getSharedPreferences(PERMISSION_PREFS, MODE_PRIVATE)
        val rationale = shouldShowRequestPermissionRationale(LocationReader.PERMISSION)
        if (rationale) prefs.edit().putBoolean(DENIED_ONCE, true).apply()
        result.success(
            when {
                reader.granted() -> "granted"
                rationale || !prefs.getBoolean(DENIED_ONCE, false) -> "denied"
                else -> "deniedForever"
            },
        )
    }

    // --- Posizione ---
    private fun lastKnownNow(maxAgeMs: Long, result: MethodChannel.Result) {
        if (!reader.granted()) return result.error("denied", "Permesso di posizione assente", null)
        val location = reader.lastKnown(maxAgeMs * 1_000_000L) ?: return result.success(null)
        reply(result, location)
    }

    private fun current(result: MethodChannel.Result) {
        if (!reader.granted()) return result.error("denied", "Permesso di posizione assente", null)
        reader.current { reply(result, it) }
    }

    private fun reply(result: MethodChannel.Result, location: Location?) {
        result.success(location?.let { mapOf("lat" to it.latitude, "lon" to it.longitude) })
    }

    companion object {
        private const val CHANNEL = "dev.lorenzocaputo.allergyradar/location"
        private const val REQUEST_CODE = 4710
        private const val PERMISSION_PREFS = "location_permission"
        private const val DENIED_ONCE = "denied_once"
    }
}
