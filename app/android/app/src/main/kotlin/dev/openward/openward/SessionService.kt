package dev.openward.openward

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the process, and so what goes on in it (SSH sessions, transfers,
 * tunnels), alive while the app is in the background, with a notification
 * that says it (ARCHITECTURE §3.7). It runs only while there is something:
 * Dart says how much and how to say it (`SessionKeeper`).
 *
 * All of it on the main thread.
 */
class SessionService : Service() {
    companion object {
        private const val CHANNEL = "sessions"
        private const val NOTIFICATION = 1
        private const val TAG = "SessionService"
        private var asked = false

        /// What goes on, and the words for it.
        private var count = 0
        private var text = ""

        /// The service in the foreground, if it is.
        private var live: SessionService? = null

        /// Asked for and not there yet. Until then it cannot be stopped:
        /// Android ends an app whose service goes without having shown
        /// its notification.
        private var starting = false

        fun update(activity: Activity, count: Int, text: String) {
            this.count = count
            this.text = text
            live?.refresh() ?: resume(activity)
        }

        /** Starts it if it should be there and is not. */
        fun resume(activity: Activity) {
            if (count <= 0 || starting || live != null) return
            askToNotify(activity)
            try {
                ContextCompat.startForegroundService(
                    activity, Intent(activity, SessionService::class.java),
                )
                starting = true
            } catch (e: IllegalStateException) {
                // From the background, Android 12 and later refuse. The
                // activity asks again when it comes back.
                Log.w(TAG, "not started from the background", e)
            }
        }

        // The notification needs this permission from Android 13 on.
        // Without it the service still runs; only the notification hides.
        private fun askToNotify(activity: Activity) {
            if (asked || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            ) {
                return
            }
            asked = true
            ActivityCompat.requestPermissions(
                activity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1,
            )
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        starting = false
        live = this
        manager().createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                getString(R.string.sessions_channel),
                NotificationManager.IMPORTANCE_LOW,
            ),
        )
        ServiceCompat.startForeground(
            this, NOTIFICATION, notification(),
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            } else {
                0
            },
        )
        // It may have ended while this was on its way.
        if (count <= 0) end()
        return START_NOT_STICKY
    }

    private fun manager() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun notification(): Notification {
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_openward)
            .setColor(getColor(R.color.notification))
            .setContentTitle(text)
            .setContentText(getString(R.string.sessions_text))
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .build()
    }

    /// It is in the foreground already: only its words change, which
    /// Android allows from the background too.
    private fun refresh() {
        if (count <= 0) end() else manager().notify(NOTIFICATION, notification())
    }

    private fun end() {
        if (live === this) live = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    // Swiped away from the recent apps: what goes on goes with the app.
    override fun onTaskRemoved(rootIntent: Intent?) {
        count = 0
        end()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (live === this) live = null
        super.onDestroy()
    }
}
