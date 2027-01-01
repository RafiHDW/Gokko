package app.glaze.flutter

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

/// Files another app shared with Gokko or opened in it, copied into the cache
/// and kept until the Dart side (shared_files.dart) takes them.
object SharedFiles {
    private const val CHANNEL = "app.glaze.flutter/shared_files"
    private const val KEEP_MS = 60 * 60 * 1000L

    private val main = Handler(Looper.getMainLooper())

    // Both only touched on the main thread.
    private val waiting = mutableListOf<Map<String, String>>()
    private var channel: MethodChannel? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        clearOld(context)
        channel = MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        result.success(waiting.toList())
                        waiting.clear()
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /// Another app fills the intent, so anything can be in it: what is not an
    /// address is left out, and one that cannot be unpacked holds no files.
    @Suppress("DEPRECATION")
    fun urisOf(intent: Intent): List<Uri> = try {
        when (intent.action) {
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE ->
                when (val stream = intent.extras?.get(Intent.EXTRA_STREAM)) {
                    is Uri -> listOf(stream)
                    is List<*> -> stream.filterIsInstance<Uri>()
                    else -> emptyList()
                }
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            else -> emptyList()
        }
    } catch (e: RuntimeException) {
        emptyList()
    }

    /// Copies [uris] off the main thread, tells the app, then calls [done] on
    /// the main thread. The caller has to stay open until then: the right to
    /// read the files ends with it. A file that cannot be copied is passed on
    /// all the same, and the app says that it cannot read it.
    fun receive(context: Context, uris: List<Uri>, done: () -> Unit) {
        val app = context.applicationContext
        Thread {
            clearOld(app)
            val files = uris.map { uri ->
                val name = try {
                    nameOf(app, uri)
                } catch (e: Exception) {
                    "file"
                }
                val folder = File(folderOf(app), UUID.randomUUID().toString())
                val copy = File(folder, name)
                try {
                    copyTo(app, uri, copy)
                } catch (e: Exception) {
                    // A half-written copy must not pass for the file.
                    copy.delete()
                }
                mapOf("path" to copy.path, "name" to name)
            }
            main.post {
                waiting.addAll(files)
                channel?.invokeMethod("received", null)
                done()
            }
        }.start()
    }

    private fun copyTo(context: Context, uri: Uri, target: File) {
        if (!isForeign(context, uri)) throw SecurityException("Not a shared file")
        target.parentFile?.mkdirs()
        val input = context.contentResolver.openInputStream(uri)
            ?: throw java.io.IOException("Nothing to read")
        input.use { from -> target.outputStream().use { from.copyTo(it) } }
    }

    /// Any app can start this with any address, also that of a file only Gokko
    /// itself may read.
    private fun isForeign(context: Context, uri: Uri): Boolean {
        val authority = uri.authority?.substringAfterLast('@') ?: return false
        return uri.scheme == ContentResolver.SCHEME_CONTENT &&
            authority != context.packageName &&
            !authority.startsWith("${context.packageName}.")
    }

    /// The name the other app gives the file, as a plain file name.
    private fun nameOf(context: Context, uri: Uri): String {
        val given = if (!isForeign(context, uri)) null else {
            context.contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
            )?.use { if (it.moveToFirst()) it.getString(0) else null }
        }
        val name = (given ?: uri.lastPathSegment.orEmpty())
            .substringAfterLast('/')
            .replace(Regex("[\\\\:*?\"<>|\\p{Cntrl}]"), "_")
            .trim()
            .takeLast(120)
        return if (name.isEmpty() || name.all { it == '.' }) "file" else name
    }

    private fun folderOf(context: Context) = File(context.cacheDir, "shared_files")

    private fun clearOld(context: Context) {
        val before = System.currentTimeMillis() - KEEP_MS
        folderOf(context).listFiles()
            ?.filter { it.lastModified() < before }
            ?.forEach { it.deleteRecursively() }
    }
}
