package de.loicezt.stickers.link

import android.content.Context
import android.media.MediaMetadataRetriever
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
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.fixedRateTimer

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
                            result.success(withContext(Dispatchers.IO) {
                                val link = Bench.prepare(context, url)
                                Bench.options["cancel"]?.let { ms -> Thread { Thread.sleep(ms.toLong()); Bench.log("cancel"); this@LinkDownloader.cancel() }.start() }
                                download(id, link, directory).also { Bench.log("ready ${it.length()} files=${Bench.files(context)}") }
                            }.path)
                        } catch (e: Failure) {
                            Bench.log("error ${e.code} ${e.message?.takeLast(300)}")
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
        Thread { stop(id) }.start()
    }

    private fun stop(id: String) {
        try {
            YoutubeDL.destroyProcessById(id)
        } catch (e: Exception) {
            // It isn't made to be called while the process ends.
            Log.w("LinkDownloader", "Couldn't stop yt-dlp", e)
        }
    }

    private fun download(id: String, url: String, directory: File): File {
        val isTooLarge = AtomicBoolean()
        try {
            YoutubeDL.init(context)
            FFmpeg.init(context)
            update(id)
            checkCurrent(id)
            directory.mkdirs()
            if ("fail" in Bench.options && prefs().getString("release", null) == "bundled") throw IOException("ERROR: [bench] 1: Unable to extract")
            val request = YoutubeDLRequest(url)
                .addOption("--no-playlist")
                .addOption("--playlist-items", "1")
                .addOption("--match-filter", "!is_live & duration<=?$MAX_SECONDS")
                // Only for files whose size is known, and for each part of a stream. The rest is checked below.
                .addOption("--max-filesize", "$MAX_BYTES")
                // Stickers are 512 pixels wide, and all devices can decode H.264.
                .addOption("-S", "res:720,vcodec:h264,acodec:aac")
                .addOption("--merge-output-format", "mp4")
                .addOption("-o", File(directory, "video.%(ext)s").path)
            // Repeated, as cancel does nothing if yt-dlp is just being started.
            val watcher = fixedRateTimer("link", daemon = true, period = 500) {
                if (downloadedBytes(directory) > MAX_BYTES) isTooLarge.set(true)
                if (current != id || isTooLarge.get()) stop(id)
            }
            val response = try {
                Bench.log("yt-dlp started release=${prefs().getString("release", null)?.substringAfter("download/")} files=${Bench.files(context)}")
                    YoutubeDL.execute(request, id, false) { percent, _, line ->
                    if (line.startsWith("[") && "%" !in line) Bench.log("out $line")
                    if (percent >= 0) scope.launch {
                        if (current == id) channel.invokeMethod("progress", percent / 100.0)
                    }
                }
            } finally {
                watcher.cancel()
            }
            checkCurrent(id)
            // yt-dlp also succeeds when it skips the video, or when there is only sound.
            val video = directory.listFiles()?.firstOrNull { it.name.startsWith("video.") && it.extension in EXTENSIONS }
                ?: throw Failure(if (SKIPPED.containsMatchIn(response.out)) "TOO_LONG" else "NO_VIDEO")
            // The duration isn't always known before.
            if (video.length() > MAX_BYTES || seconds(video) > MAX_SECONDS) throw Failure("TOO_LONG")
            return video
        } catch (e: Exception) {
            directory.deleteRecursively()
            if (current != id) throw Failure("CANCELLED")
            if (isTooLarge.get()) throw Failure("TOO_LONG")
            if (e is Failure) throw e
            Log.w("LinkDownloader", "Couldn't download $url", e)
            throw Failure(reason(e.message ?: ""), e.message)
        }
    }

    private fun prefs() = context.getSharedPreferences("links", Context.MODE_PRIVATE)

    private fun checkCurrent(id: String) {
        if (current != id) throw Failure("CANCELLED")
    }

    /** Without what ffmpeg makes of the video and the sound, which are only deleted after it. */
    private fun downloadedBytes(directory: File): Long {
        val (parts, whole) = directory.listFiles().orEmpty()
            .filter { ".temp." !in it.name }
            .partition { it.name.startsWith("video.f") }
        return maxOf(parts.sumOf { it.length() }, whole.sumOf { it.length() })
    }

    /** Returns 0 if it isn't known. */
    private fun seconds(video: File): Long {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(video.path)
            (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0) / 1000
        } catch (e: RuntimeException) {
            0
        } finally {
            retriever.release()
        }
    }

    /**
     * Sites change often, and the yt-dlp that comes with the library soon stops working.
     *
     * Not done with [YoutubeDL.updateYoutubeDL], which can wait forever for the network and blocks [YoutubeDL.init]
     * meanwhile.
     */
    private fun update(id: String) {
        val prefs = context.getSharedPreferences("links", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        if (now - prefs.getLong("updated", 0) < UPDATE_INTERVAL_MS) return
        try {
            Bench.log("update started")
            // Redirects to the file of the latest version.
            val release = request(UPDATE_URL) { it.getHeaderField("Location") } ?: throw IOException("No release found")
            if (release != prefs.getString("release", null)) {
                request(release) { install(id, it) }
                prefs.edit().putString("release", release).apply()
                Bench.log("replaced files=${Bench.files(context)}")
            }
            prefs.edit().putLong("updated", now).apply()
            Bench.log("update finished")
        } catch (e: Exception) {
            if (current == id) Log.w("LinkDownloader", "Couldn't update yt-dlp", e)
        }
    }

    private fun install(id: String, connection: HttpURLConnection) {
        val directory = File(File(context.noBackupFilesDir, YoutubeDL.baseName), YoutubeDL.ytdlpDirName)
        val file = File.createTempFile("update", null, directory)
        try {
            connection.instanceFollowRedirects = true
            connection.inputStream.use { input ->
                file.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        checkCurrent(id)
                        output.write(buffer, 0, count)
                    }
                }
            }
            // Replaced at once, so a partial file is never used.
            if (!file.renameTo(File(directory, YoutubeDL.ytdlpBin))) throw IOException("Couldn't replace yt-dlp")
        } finally {
            file.delete()
        }
    }

    private fun <T> request(url: String, read: (HttpURLConnection) -> T): T {
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.instanceFollowRedirects = false
        connection.connectTimeout = 5_000
        connection.readTimeout = 10_000
        try {
            return read(connection)
        } finally {
            connection.disconnect()
        }
    }

    /** Only looks at the error itself: the link, its name and warnings can contain any word. */
    private fun reason(output: String): String {
        val line = output.lineSequence().firstOrNull { it.startsWith("ERROR:") } ?: output
        val error = line.replace(SOURCE, "").replace(LINK, "")
        return REASONS.firstOrNull { it.second.containsMatchIn(error) }?.first ?: "FAILED"
    }

    private companion object {
        const val MAX_SECONDS = 600
        const val MAX_BYTES = 200 * 1024 * 1024L
        const val UPDATE_INTERVAL_MS = 24 * 60 * 60 * 1000L
        const val UPDATE_URL = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp"
        val EXTENSIONS = setOf("mp4", "m4v", "mov", "mkv", "webm", "3gp")
        val SKIPPED = Regex("does not pass filter|larger than max-filesize")
        val SOURCE = Regex("""^ERROR: \[[^]]+] \S+: """)
        val LINK = Regex("""https?://\S+""")
        val REASONS = listOf(
            "NO_NETWORK" to Regex("resolve|no address associated|network is unreachable|timed out", RegexOption.IGNORE_CASE),
            "NO_VIDEO" to Regex("unsupported url|no video|no media", RegexOption.IGNORE_CASE),
            "LOGIN" to Regex("\\blog.?in(?![a-z])|cookies|sign in|rate.?limit|empty media", RegexOption.IGNORE_CASE),
        )
    }
}
