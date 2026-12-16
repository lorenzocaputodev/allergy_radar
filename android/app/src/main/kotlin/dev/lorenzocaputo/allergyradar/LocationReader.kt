package dev.lorenzocaputo.allergyradar

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

class LocationReader(private val context: Context) {
    private val manager get() = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager

    fun granted() = context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED

    fun enabled(): Boolean = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        manager.isLocationEnabled
    } else {
        listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER).any { manager.isProviderEnabled(it) }
    }

    // --- Ultima posizione nota ---
    private fun providers(): List<String> {
        val candidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(LocationManager.FUSED_PROVIDER)
            add(LocationManager.NETWORK_PROVIDER)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(LocationManager.GPS_PROVIDER)
        }
        val available = manager.allProviders
        return candidates.filter { it in available && manager.isProviderEnabled(it) }
    }

    fun lastKnown(maxAgeNs: Long = LAST_KNOWN_MAX_AGE_NS): Location? = manager.allProviders
        .mapNotNull {
            try {
                manager.getLastKnownLocation(it)
            } catch (_: SecurityException) {
                null
            }
        }
        .filter { SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos <= maxAgeNs }
        .maxByOrNull { it.elapsedRealtimeNanos }

    // --- Posizione attuale ---
    fun current(done: (Location?) -> Unit) {
        lastKnown(RECENT_MAX_AGE_NS)?.let { return done(it) }
        val providers = providers()
        if (providers.isEmpty()) return done(lastKnown())

        val handler = Handler(Looper.getMainLooper())
        var finished = false
        var pending = providers.size
        val signals = mutableListOf<CancellationSignal>()
        val listeners = mutableListOf<LocationListener>()
        fun finish(location: Location?) {
            if (finished) return
            finished = true
            handler.removeCallbacksAndMessages(null)
            signals.forEach { it.cancel() }
            listeners.forEach { manager.removeUpdates(it) }
            done(location ?: lastKnown())
        }
        fun answer(location: Location?) {
            pending--
            if (location != null || pending <= 0) finish(location)
        }
        handler.postDelayed({ finish(null) }, TIMEOUT_MS)
        providers.forEach { provider ->
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val signal = CancellationSignal().also { signals.add(it) }
                    manager.getCurrentLocation(provider, signal, context.mainExecutor) { answer(it) }
                } else {
                    val listener = object : LocationListener {
                        override fun onLocationChanged(location: Location) = answer(location)

                        @Deprecated("Richiesto prima di Android 10")
                        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

                        override fun onProviderEnabled(provider: String) {}

                        override fun onProviderDisabled(provider: String) = answer(null)
                    }
                    listeners.add(listener)
                    @Suppress("DEPRECATION")
                    manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                }
            } catch (_: Exception) {
                answer(null)
            }
        }
    }

    companion object {
        const val PERMISSION = Manifest.permission.ACCESS_COARSE_LOCATION
        private const val TIMEOUT_MS = 15_000L
        private const val LAST_KNOWN_MAX_AGE_NS = 60 * 60 * 1_000_000_000L
        private const val RECENT_MAX_AGE_NS = 2 * 60 * 1_000_000_000L
    }
}
