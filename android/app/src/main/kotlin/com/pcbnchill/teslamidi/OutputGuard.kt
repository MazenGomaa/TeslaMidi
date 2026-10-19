package com.pcbnchill.teslamidi

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * One place for the Android events that must stop output
 * (safety-engine.md §4, CLAUDE.md rule 7):
 * - audio-focus loss of any kind (never duck) → stop + disarm;
 * - output-device change → stop + disarm;
 * - ACTION_AUDIO_BECOMING_NOISY → stop + disarm;
 * - ACTION_SCREEN_OFF → stop + disarm (user 2026-10-19: while armed the
 *   screen stays on, so it only goes off by the power button; the app must
 *   not keep playing then).
 *
 * The guard silences [output] itself first, then reports to Dart via [report].
 */
class OutputGuard(
    private val context: Context,
    private val output: PcmOutput,
    private val report: (String) -> Unit,
) {
    private val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var focusRequest: AudioFocusRequest? = null
    private var outputDevices: Set<Int> = currentOutputDevices()

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            val event = when (intent.action) {
                AudioManager.ACTION_AUDIO_BECOMING_NOISY -> "noisy"
                Intent.ACTION_SCREEN_OFF -> "screenOff"
                else -> return
            }
            // Like every stop: disarm here too, not only via Dart (M1).
            output.setArmed(false)
            abandonFocus()
            report(event)
        }
    }

    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = check()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = check()

        // Registration also calls onAudioDevicesAdded with the current devices,
        // so compare against a snapshot instead of reacting to every call.
        private fun check() {
            val now = currentOutputDevices()
            if (now != outputDevices) {
                outputDevices = now
                output.setArmed(false)
                report("deviceChange")
            }
        }
    }

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        // Any loss, including transient and "can duck": stop and disarm.
        if (change < 0) {
            output.setArmed(false)
            abandonFocus()
            report("focusLoss")
        }
    }

    fun register() {
        outputDevices = currentOutputDevices()
        am.registerAudioDeviceCallback(deviceCallback, main)
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY).apply {
            // Only deliverable to a receiver registered at runtime.
            addAction(Intent.ACTION_SCREEN_OFF)
        }
        // UNVERIFIED on device: system broadcasts reach a not-exported receiver.
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(noisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(noisyReceiver, filter)
        }
    }

    fun unregister() {
        am.unregisterAudioDeviceCallback(deviceCallback)
        try {
            context.unregisterReceiver(noisyReceiver)
        } catch (_: IllegalArgumentException) {
        }
        abandonFocus()
    }

    /** Requests AUDIOFOCUS_GAIN. Returns false if not granted now. */
    fun requestFocus(): Boolean {
        abandonFocus() // a new request replaces the previous one
        val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            .setAcceptsDelayedFocusGain(false)
            // We handle "can duck" ourselves (by stopping), so the system
            // never ducks our output.
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener(focusListener, main)
            .build()
        val granted = am.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        focusRequest = if (granted) req else null
        return granted
    }

    fun abandonFocus() {
        focusRequest?.let { am.abandonAudioFocusRequest(it) }
        focusRequest = null
    }

    private fun currentOutputDevices(): Set<Int> =
        am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.id }.toSet()
}
