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
    private var events: EventChannel.EventSink? = null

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
                    output.setArmed(armed)
                    if (!armed) guard.abandonFocus()
                    result.success(null)
                }
                "start" -> {
                    val rate = call.arguments as Int
                    when {
                        !output.armed -> result.success("notArmed")
                        !guard.requestFocus() -> result.success("noFocus")
                        !output.start(rate) -> result.success("notArmed")
                        else -> result.success("ok")
                    }
                }
                "write" -> {
                    val data = call.arguments as FloatArray
                    output.write(data) { ok -> runOnUiThread { result.success(ok) } }
                }
                "playbackFrames" -> result.success(output.playbackFrames())
                "underruns" -> result.success(output.underruns())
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

    override fun onDestroy() {
        if (::output.isInitialized) output.setArmed(false)
        if (::guard.isInitialized) guard.unregister()
        super.onDestroy()
    }

    private fun viewUri(intent: Intent?) =
        if (intent?.action == Intent.ACTION_VIEW) intent.data else null
}
