package de.loicezt.stickers.link

import android.content.Context
import android.util.Log
import com.yausername.youtubedl_android.R
import com.yausername.youtubedl_android.YoutubeDL
import java.io.File
import java.io.InputStream
import java.io.OutputStream

/** Only for measuring. Options come after the # of the link: updated=<hours ago>, bundled, slow, fail, cancel=<ms>. */
object Bench {
    @Volatile var options = emptyMap<String, String>()

    fun log(message: String) { Log.i("LinksBench", message) }

    fun prepare(context: Context, link: String): String {
        options = link.substringAfter("#", "").split(",").filter { it.isNotEmpty() }.associate { it.substringBefore("=") to it.substringAfter("=", "") }
        val prefs = context.getSharedPreferences("links", Context.MODE_PRIVATE)
        val directory = File(File(context.noBackupFilesDir, YoutubeDL.baseName), YoutubeDL.ytdlpDirName)
        options["updated"]?.let { prefs.edit().putLong("updated", System.currentTimeMillis() - it.toLong() * 3_600_000).remove("tried").commit() }
        if ("bundled" in options) {
            val file = File(directory, "bench")
            context.resources.openRawResource(R.raw.ytdlp).use { input -> file.outputStream().use { input.copyTo(it) } }
            file.renameTo(File(directory, YoutubeDL.ytdlpBin))
            prefs.edit().putString("release", "bundled").commit()
        }
        log("received options=$options release=${prefs.getString("release", null)?.substringAfter("download/")} files=${files(context)}")
        return link.substringBefore("#")
    }

    fun files(context: Context) = File(File(context.noBackupFilesDir, YoutubeDL.baseName), YoutubeDL.ytdlpDirName)
        .listFiles().orEmpty().sortedBy { it.name }.joinToString { "${it.name}:${it.length()}" }

    fun copy(input: InputStream, output: OutputStream) {
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return
            output.write(buffer, 0, count)
            if ("slow" in options) Thread.sleep(300)
        }
    }
}
