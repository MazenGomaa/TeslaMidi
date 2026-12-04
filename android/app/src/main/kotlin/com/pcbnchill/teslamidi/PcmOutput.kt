package com.pcbnchill.teslamidi

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import java.util.concurrent.Executors

/**
 * Streams interleaved stereo float PCM to one AudioTrack.
 *
 * Safety: [stopNow] silences output immediately (pause + flush + release) and
 * invalidates every pending write. Writes are refused while not armed. The
 * writer thread uses non-blocking writes under [lock], so a stop from the
 * main thread never waits on a blocked write.
 */
class PcmOutput(private val context: Context) {
    private val lock = Any()
    private val writer = Executors.newSingleThreadExecutor()
    private var track: AudioTrack? = null
    private var rate = 48000

    /** Frames written into [track] since [start]. */
    private var written = 0L

    /** Last value of [playbackFrames] (kept monotonic). */
    private var lastFrames = 0L

    @Volatile
    var armed = false
        private set

    /** Incremented on every stop; writes from an older generation are dropped. */
    @Volatile
    private var generation = 0

    fun nativeSampleRate(): Int {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        // UNVERIFIED per device: some report 44100, most 48000.
        return am.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull() ?: 48000
    }

    /**
     * The foreground service (Stop notification, output with the screen off)
     * runs while armed: arming always happens in the foreground, so Android
     * 12+ allows the start. Before M9 it was started per play segment, which
     * Android refuses from the background (seek / next song, screen off).
     */
    fun setArmed(value: Boolean) {
        if (!value) stopNow()
        armed = value
        if (value) PlaybackService.start(context) else PlaybackService.stop(context)
    }

    /**
     * Opens a stream at [sampleRate]. Returns false when not armed.
     * [lowLatency] (live mode): the low-latency path and ≈ 50 ms filled,
     * instead of ≈ 0.25 s.
     */
    fun start(sampleRate: Int, lowLatency: Boolean = false): Boolean {
        synchronized(lock) {
            if (!armed) return false
            // Writes queued for the previous track never reach this one.
            generation++
            releaseLocked()
            val minBytes = AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_STEREO,
                AudioFormat.ENCODING_PCM_FLOAT,
            )
            // About 0.25 s of buffer for files (enough against jitter; Stop
            // flushes it anyway); ≈ 50 ms for live playing (see below).
            val wanted = if (lowLatency) sampleRate / 20 * 2 * 4 else sampleRate / 4 * 2 * 4
            val t = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                        .build(),
                )
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setPerformanceMode(
                    if (lowLatency) AudioTrack.PERFORMANCE_MODE_LOW_LATENCY
                    else AudioTrack.PERFORMANCE_MODE_NONE,
                )
                .setBufferSizeInBytes(maxOf(minBytes, wanted))
                .build()
            if (lowLatency) {
                // The capacity is at least getMinBufferSize, which some phones
                // report as far more than asked (test phone: 8208 frames =
                // 171 ms, on the fast mixer all the same). The writer fills
                // the track as far as it may, so live played 171 ms behind
                // (device test 2026-12-04). Limit the fill level to 50 ms:
                // 20 and 30 ms gave short underruns on the test phone (live renders
                // on the UI isolate), 50 ms gave none in 70 s. An underrun
                // plays digital zero; it never moves pulses closer together.
                t.bufferSizeInFrames = sampleRate / 20
            }
            t.play()
            track = t
            rate = sampleRate
            written = 0
            lastFrames = 0
            return true
        }
    }

    /**
     * Queues [data] (interleaved stereo). [done] gets true when fully written,
     * false when refused or cut off by a stop. Called back on the writer thread.
     */
    fun write(data: FloatArray, done: (Boolean) -> Unit) {
        val gen = generation
        if (writer.isShutdown) return done(false)
        writer.execute {
            var offset = 0
            var ok = true
            while (offset < data.size) {
                var wrote: Int
                synchronized(lock) {
                    val t = track
                    if (!armed || gen != generation || t == null) {
                        ok = false
                        wrote = -1
                    } else {
                        wrote = t.write(data, offset, data.size - offset, AudioTrack.WRITE_NON_BLOCKING)
                        if (wrote > 0) written += wrote / 2
                    }
                }
                if (!ok || wrote < 0) {
                    ok = false
                    break
                }
                offset += wrote
                if (wrote == 0) Thread.sleep(5)
            }
            done(ok)
        }
    }

    /** Frames played since start (wraps after ~24 h at 48 kHz). */
    fun playbackFrames(): Long {
        synchronized(lock) {
            val t = track ?: return 0
            val head = t.playbackHeadPosition.toLong() and 0xFFFFFFFFL
            // The frame being heard now (presentation timestamp), so the note
            // display follows the sound; whether a Bluetooth sink's delay is
            // included depends on the phone (UNVERIFIED). Falls back to the
            // play head; never ahead of it, never backwards.
            var f = head
            val ts = android.media.AudioTimestamp()
            if (t.getTimestamp(ts) && ts.nanoTime > 0) {
                val now = ts.framePosition +
                    (System.nanoTime() - ts.nanoTime) * rate / 1_000_000_000.0
                f = minOf(head, maxOf(0L, now.toLong()))
            }
            if (f < lastFrames) f = lastFrames
            lastFrames = f
            return f
        }
    }

    /**
     * Output delay in seconds: "buffered" = frames written but not yet
     * played (the app's own buffer); "total" = from write to the device
     * output, from AudioTrack.getTimestamp (whether a Bluetooth sink's delay
     * is included depends on the phone: UNVERIFIED). Missing when unknown.
     */
    fun delay(): Map<String, Double> {
        synchronized(lock) {
            val t = track ?: return emptyMap()
            val played = t.playbackHeadPosition.toLong() and 0xFFFFFFFFL
            val out = HashMap<String, Double>()
            out["buffered"] = maxOf(0L, written - played).toDouble() / rate
            val ts = android.media.AudioTimestamp()
            if (t.getTimestamp(ts)) {
                val nowFrame = ts.framePosition +
                    (System.nanoTime() - ts.nanoTime) * rate / 1_000_000_000.0
                out["total"] = maxOf(0.0, (written - nowFrame) / rate)
            }
            return out
        }
    }

    /** Times the track ran out of data since [start] (API 24+). */
    fun underruns(): Int {
        synchronized(lock) {
            return track?.underrunCount ?: 0
        }
    }

    /** Stops output and ends the writer thread (activity destroyed). */
    fun release() {
        setArmed(false)
        writer.shutdown()
    }

    /** Stops output at once: no fade, buffered audio is discarded. */
    fun stopNow() {
        synchronized(lock) {
            generation++
            releaseLocked()
        }
    }

    private fun releaseLocked() {
        val t = track ?: return
        track = null
        try {
            t.pause()
            t.flush()
            t.stop()
        } catch (_: IllegalStateException) {
        }
        t.release()
    }
}
