package de.loicezt.stickers.link

import android.content.Context
import android.util.Log
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

/** Downloads the videos of links with yt-dlp, one at a time. */
class LinkDownloader(context: Context, messenger: BinaryMessenger, private val scope: CoroutineScope) {
    private class Failure(val code: String, message: String? = null) : Exception(message)

    private val context = context.applicationContext
    private val channel = MethodChannel(messenger, "de.loicezt.stickers/links")

    /** The running download. The others were cancelled. */
    @Volatile
    private var current: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "download" -> {
                    val args = call.arguments as Map<*, *>
                    val url = args["url"] as String
                    val directory = File(args["directory"] as String)
                    cancel()
                    val id = UUID.randomUUID().toString()
                    current = id
                    scope.launch {
                        try {
                            result.success(withContext(Dispatchers.IO) { download(id, url, directory) }.path)
                        } catch (e: Failure) {
                            result.error(e.code, e.message, null)
                        } finally {
                            if (current == id) current = null
                        }
                    }
                }

                "cancel" -> {
                    cancel()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }

    fun cancel() {
        val id = current ?: return
        current = null
        // Can wait for a process.
        Thread { YoutubeDL.destroyProcessById(id) }.start()
    }

    private fun download(id: String, url: String, directory: File): File {
        try {
            YoutubeDL.init(context)
            FFmpeg.init(context)
            update()
            checkCurrent(id)
            directory.mkdirs()
            val request = YoutubeDLRequest(url)
                .addOption("--no-playlist")
                .addOption("--playlist-items", "1")
                .addOption("--match-filter", "!is_live & duration<=?$MAX_SECONDS")
                .addOption("--max-filesize", "200M")
                // Stickers are 512 pixels wide, and all devices can decode H.264.
                .addOption("-S", "res:720,vcodec:h264,acodec:aac")
                .addOption("--merge-output-format", "mp4")
                .addOption("-o", File(directory, "video.%(ext)s").path)
            YoutubeDL.execute(request, id, false) { percent, _, _ ->
                if (percent >= 0) scope.launch {
                    if (current == id) channel.invokeMethod("progress", percent / 100.0)
                }
            }
            checkCurrent(id)
            // yt-dlp also succeeds when it skips the video.
            return directory.listFiles()?.firstOrNull { it.name.startsWith("video.") && it.extension in EXTENSIONS }
                ?: throw Failure("TOO_LONG")
        } catch (e: Exception) {
            directory.deleteRecursively()
            if (current != id) throw Failure("CANCELLED")
            if (e is Failure) throw e
            Log.w("LinkDownloader", "Couldn't download $url", e)
            throw Failure(reason(e.message ?: ""), e.message)
        }
    }

    private fun checkCurrent(id: String) {
        if (current != id) throw Failure("CANCELLED")
    }

    /** Sites change often, and the yt-dlp that comes with the library soon stops working. */
    private fun update() {
        val prefs = context.getSharedPreferences("links", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        if (now - prefs.getLong("updated", 0) < UPDATE_INTERVAL_MS) return
        try {
            YoutubeDL.updateYoutubeDL(context, YoutubeDL.UpdateChannel.STABLE)
            prefs.edit().putLong("updated", now).apply()
        } catch (e: Exception) {
            Log.w("LinkDownloader", "Couldn't update yt-dlp", e)
        }
    }

    private fun reason(error: String): String = REASONS.firstOrNull { it.second.containsMatchIn(error) }?.first ?: "FAILED"

    private companion object {
        const val MAX_SECONDS = 600
        const val UPDATE_INTERVAL_MS = 24 * 60 * 60 * 1000L
        val EXTENSIONS = setOf("mp4", "m4v", "mov", "mkv", "webm", "3gp")
        val REASONS = listOf(
            "NO_NETWORK" to Regex("resolve|no address associated|network is unreachable|timed out", RegexOption.IGNORE_CASE),
            "LOGIN" to Regex("log.?in|cookies|sign in|rate.?limit|empty media", RegexOption.IGNORE_CASE),
            "NO_VIDEO" to Regex("unsupported url|no video|no media", RegexOption.IGNORE_CASE),
        )
    }
}
