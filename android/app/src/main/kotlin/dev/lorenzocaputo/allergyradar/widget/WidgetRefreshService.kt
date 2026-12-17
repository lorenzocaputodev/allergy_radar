package dev.lorenzocaputo.allergyradar.widget

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.os.Build
import android.os.IBinder
import androidx.work.ExistingWorkPolicy
import dev.lorenzocaputo.allergyradar.LocationReader
import dev.lorenzocaputo.allergyradar.R
import org.json.JSONObject

class WidgetRefreshService : Service() {
    private var running = false

    override fun onBind(intent: Intent?): IBinder? = null

    // --- Avvio dal tocco sul widget ---
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val reader = LocationReader(this)
        val following = AllergyWidgetProvider.following(this)
        val canLocate = following && reader.granted() && reader.enabled()
        val locating = canLocate && goForeground(true)
        if (!locating && !goForeground(false)) {
            if (!running) AllergyWidgetProvider.refresh(this)
            stopSelf()
            return START_NOT_STICKY
        }
        if (running) return START_NOT_STICKY
        running = true
        AllergyWidgetProvider.showUpdating(this)
        when {
            !following -> finish(null, null)
            !reader.enabled() -> finish(null, "off")
            !reader.granted() -> finish(null, "denied")
            !locating -> finish(null, "none")
            else -> try {
                reader.current { finish(it, "none") }
            } catch (_: Exception) {
                finish(null, "none")
            }
        }
        return START_NOT_STICKY
    }

    private fun goForeground(location: Boolean): Boolean {
        val notification = notification()
        return try {
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> startForeground(
                    ID,
                    notification,
                    if (location) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE,
                )
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> startForeground(
                    ID,
                    notification,
                    if (location) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else ServiceInfo.FOREGROUND_SERVICE_TYPE_NONE,
                )
                else -> startForeground(ID, notification)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    // --- Posizione al compito Dart ---
    private fun finish(location: Location?, error: String?) {
        if (location != null || error != null) {
            val fix = JSONObject().put("at", System.currentTimeMillis())
            if (location != null) fix.put("lat", location.latitude).put("lon", location.longitude) else fix.put("error", error)
            getSharedPreferences(AllergyWidgetProvider.PREFS, Context.MODE_PRIVATE).edit()
                .putString(FIX_KEY, fix.toString())
                .apply()
        }
        AllergyWidgetProvider.enqueueRefresh(this, ExistingWorkPolicy.APPEND_OR_REPLACE)
        running = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) stopForeground(STOP_FOREGROUND_REMOVE) else stopForeground(true)
        stopSelf()
    }

    private fun notification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, getString(R.string.widget_channel), NotificationManager.IMPORTANCE_MIN),
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_logo)
            .setContentTitle(getString(R.string.widget_locating))
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val ID = 4711
        private const val CHANNEL = "widget_refresh"
        private const val FIX_KEY = "flutter.widget_fix"
    }
}
