package com.pcbnchill.teslamidi

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var output: PcmOutput
    private lateinit var guard: OutputGuard
    private lateinit var files: FileOpener
    private lateinit var midi: MidiInput
    private var events: EventChannel.EventSink? = null
    private var midiEvents: EventChannel.EventSink? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        files = FileOpener(this)
        files.incoming = viewUri(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        output = PcmOutput(this)
        guard = OutputGuard(this, output) { name -> runOnUiThread { events?.success(name) } }
        guard.register()
        // The notification's Stop: silence and disarm at once (natively too,
        // M1), then tell Dart.
        PlaybackService.onStop = {
            runOnUiThread {
                output.setArmed(false)
                guard.abandonFocus()
                keepScreenOn(false)
                events?.success("notificationStop")
            }
        }

        midi = MidiInput(
            this,
            onBytes = { bytes -> midiEvents?.success(bytes) },
            onChange = { runOnUiThread { midiEvents?.success("changed") } },
        )
        midi.register()
        EventChannel(messenger, "teslamidi/midi_events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    midiEvents = sink
                }

                override fun onCancel(arguments: Any?) {
                    midiEvents = null
                }
            },
        )
        MethodChannel(messenger, "teslamidi/midi").setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(midi.available)
                "list" -> result.success(midi.list())
                "scanning" -> result.success(midi.scanning)
                "open" -> midi.open(call.arguments as String) { err -> result.success(err) }
                "close" -> {
                    midi.close()
                    result.success(null)
                }
                "scan" -> result.success(midi.scan())
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, "teslamidi/output_events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    events = sink
                }

                override fun onCancel(arguments: Any?) {
                    events = null
                }
            },
        )

        MethodChannel(messenger, "teslamidi/output").setMethodCallHandler { call, result ->
            when (call.method) {
                "nativeSampleRate" -> result.success(output.nativeSampleRate())
                "setArmed" -> {
                    val armed = call.arguments as Boolean
                    // Arm starts the foreground service: ask for the
                    // notification permission (its Stop button) once.
                    if (armed) askNotificationPermissionOnce()
                    output.setArmed(armed)
                    if (!armed) guard.abandonFocus()
                    keepScreenOn(armed)
                    result.success(null)
                }
                "start" -> {
                    val rate = call.argument<Int>("rate")!!
                    val low = call.argument<Boolean>("lowLatency") ?: false
                    when {
                        !output.armed -> result.success("notArmed")
                        !guard.requestFocus() -> result.success("noFocus")
                        !output.start(rate, low) -> {
                            guard.abandonFocus()
                            result.success("notArmed")
                        }
                        else -> result.success("ok")
                    }
                }
                "write" -> {
                    val data = call.arguments as FloatArray
                    output.write(data) { ok -> runOnUiThread { result.success(ok) } }
                }
                "playbackFrames" -> result.success(output.playbackFrames())
                "underruns" -> result.success(output.underruns())
                "delay" -> result.success(output.delay())
                "mediaVolume" -> {
                    // UNVERIFIED: some phones show 150 fine steps in their UI; the API may report 15.
                    val am = getSystemService(AUDIO_SERVICE) as android.media.AudioManager
                    result.success(listOf(
                        am.getStreamVolume(android.media.AudioManager.STREAM_MUSIC),
                        am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC),
                    ))
                }
                "stop" -> {
                    output.stopNow()
                    guard.abandonFocus()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val prefs = getSharedPreferences("teslamidi", MODE_PRIVATE)
        MethodChannel(messenger, "teslamidi/settings").setMethodCallHandler { call, result ->
            when (call.method) {
                "getString" -> result.success(prefs.getString(call.arguments as String, null))
                "filesDir" -> result.success(filesDir.absolutePath)
                "setString" -> {
                    val key = call.argument<String>("key")!!
                    val value = call.argument<String>("value")!!
                    prefs.edit().putString(key, value).apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "teslamidi/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> files.pick { result.success(it) }
                "takeIncoming" -> files.takeIncoming { result.success(it) }
                "pickJson" -> files.pickJson { result.success(it) }
                "pickFolder" -> files.pickFolder { result.success(it) }
                "listFolder" -> files.listFolder(call.arguments as String) { result.success(it) }
                "readUri" -> files.readUri(call.arguments as String) { result.success(it) }
                "save" -> {
                    val name = call.argument<String>("name")!!
                    val mime = call.argument<String>("mime")!!
                    val bytes = call.argument<ByteArray>("bytes")!!
                    files.save(name, mime, bytes) { ok -> result.success(ok) }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Armed: the screen stays on (no dim, no lock); disarmed: the phone's
     *  own timeout again (user 2026-10-18). */
    private fun keepScreenOn(on: Boolean) {
        val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (on) window.addFlags(flag) else window.clearFlags(flag)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        viewUri(intent)?.let {
            files.incoming = it
            events?.success("fileOpened")
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!files.onActivityResult(requestCode, resultCode, data)) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    /**
     * Android 13+: the foreground service's Stop notification is only shown
     * with this permission. Asked once, the first time output starts; output
     * works either way.
     */
    private fun askNotificationPermissionOnce() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        val perm = android.Manifest.permission.POST_NOTIFICATIONS
        if (checkSelfPermission(perm) == android.content.pm.PackageManager.PERMISSION_GRANTED) return
        val prefs = getSharedPreferences("teslamidi", MODE_PRIVATE)
        if (prefs.getBoolean("askedNotifications", false)) return
        prefs.edit().putBoolean("askedNotifications", true).apply()
        requestPermissions(arrayOf(perm), 4102)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == MidiInput.PERMISSION_REQUEST && ::midi.isInitialized) {
            midi.onPermissionResult(
                grantResults.isNotEmpty() &&
                    grantResults.all { it == android.content.pm.PackageManager.PERMISSION_GRANTED },
            )
        }
    }

    override fun onDestroy() {
        PlaybackService.onStop = null
        if (::midi.isInitialized) midi.unregister()
        if (::output.isInitialized) output.release()
        if (::files.isInitialized) files.release()
        if (::guard.isInitialized) guard.unregister()
        super.onDestroy()
    }

    private fun viewUri(intent: Intent?) =
        if (intent?.action == Intent.ACTION_VIEW) intent.data else null
}
