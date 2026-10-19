package com.pcbnchill.teslamidi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps output running while another app is in front (screens.md:
 * background playback; the screen going off stops and disarms instead,
 * user 2026-10-19): a foreground service with a media notification whose
 * Stop action silences the output and disarms. Runs while the app is armed
 * (started on Arm, which is always in the foreground; stopped on disarm).
 * UNVERIFIED on a device until the user's test.
 */
class PlaybackService : Service() {
    companion object {
        const val ACTION_STOP = "com.pcbnchill.teslamidi.STOP"
        private const val CHANNEL = "output"
        private const val ID = 1

        /** Set by MainActivity: stops output and disarms. */
        @Volatile
        var onStop: (() -> Unit)? = null

        /** True from [start] until [stop]. */
        @Volatile
        private var wanted = false

        /** True once the running service has called startForeground. */
        @Volatile
        private var inForeground = false

        fun start(context: Context) {
            wanted = true
            try {
                context.startForegroundService(Intent(context, PlaybackService::class.java))
            } catch (_: Exception) {
                // Not allowed right now (should not happen: arming is done in
                // the foreground). Output still plays while the app is visible.
            }
        }

        fun stop(context: Context) {
            wanted = false
            // A service still starting calls startForeground first and then
            // stops itself (stopping it before that can crash the app on
            // some Android versions, UNVERIFIED).
            if (inForeground) context.stopService(Intent(context, PlaybackService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            onStop?.invoke()
            return START_NOT_STICKY
        }
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Output", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Shown while Tesla MIDI can send pulses to the coil."
            },
        )
        val stop = PendingIntent.getService(
            this,
            0,
            Intent(this, PlaybackService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = PendingIntent.getActivity(
            this,
            1,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle("Tesla MIDI: armed")
            .setContentText("Output can reach the coil.")
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(
                Notification.Action.Builder(null, "Stop", stop).build(),
            )
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(ID, notification)
        }
        inForeground = true
        if (!wanted) stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        inForeground = false
        super.onDestroy()
    }
}
