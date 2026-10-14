package com.pcbnchill.teslamidi

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Opens MIDI files through the system picker (ACTION_OPEN_DOCUMENT, no
 * storage permission) and the "open with" intent. Reads at most 16 MB.
 */
class FileOpener(private val activity: Activity) {
    companion object {
        const val REQUEST_CODE = 0x7E51
        private const val MAX_BYTES = 16 * 1024 * 1024
        val MIME_TYPES = arrayOf(
            "audio/midi", "audio/x-midi", "audio/mid", "audio/sp-midi",
            "application/x-midi", "application/x-riff",
            // Many file managers report .mid as octet-stream. UNVERIFIED per device.
            "application/octet-stream",
        )
    }

    private val io = Executors.newSingleThreadExecutor()
    private var pending: ((Map<String, Any?>?) -> Unit)? = null

    /** Uri from an "open with" intent, waiting for Dart to take it. */
    var incoming: Uri? = null

    fun pick(result: (Map<String, Any?>?) -> Unit) {
        pending?.invoke(null)
        pending = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, MIME_TYPES)
        }
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, REQUEST_CODE)
    }

    /** Returns true if the result was ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val cb = pending ?: return true
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            cb(null)
        } else {
            read(uri, cb)
        }
        return true
    }

    fun takeIncoming(result: (Map<String, Any?>?) -> Unit) {
        val uri = incoming ?: return result(null)
        incoming = null
        read(uri, result)
    }

    private fun read(uri: Uri, result: (Map<String, Any?>?) -> Unit) {
        io.execute {
            val reply: Map<String, Any?> = try {
                val name = displayName(uri)
                val bytes = activity.contentResolver.openInputStream(uri)?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        if (out.size() > MAX_BYTES) throw IllegalStateException("File is too large.")
                    }
                    out.toByteArray()
                } ?: throw IllegalStateException("Cannot open the file.")
                mapOf("name" to name, "bytes" to bytes)
            } catch (e: Exception) {
                mapOf("error" to (e.message ?: "Cannot read the file."))
            }
            activity.runOnUiThread { result(reply) }
        }
    }

    private fun displayName(uri: Uri): String {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { c -> if (c.moveToFirst()) return c.getString(0) ?: "" }
        return uri.lastPathSegment ?: ""
    }
}
