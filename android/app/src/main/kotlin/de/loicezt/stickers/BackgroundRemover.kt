package de.loicezt.stickers

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Debug
import android.os.SystemClock
import android.util.Log
import org.tensorflow.lite.Interpreter
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

/** PROTOTYPE for #17: finds the main subject of a photo with U²-Netp, and measures how long that takes. */
object BackgroundRemover {
    private const val TAG = "BackgroundRemover"
    private const val SIDE = 320
    private val mean = floatArrayOf(.485f, .456f, .406f)
    private val deviation = floatArrayOf(.229f, .224f, .225f)

    /** The photo as a PNG with a transparent background, and the measurements. */
    fun remove(context: Context, photo: File): Map<String, Any> {
        val pssBefore = Debug.getPss()
        val start = SystemClock.elapsedRealtime()
        val source = BitmapFactory.decodeFile(photo.path) ?: throw IllegalArgumentException("Not an image")
        val width = source.width
        val height = source.height
        val input = toInput(source)
        val output = ByteBuffer.allocateDirect(SIDE * SIDE * 4).order(ByteOrder.nativeOrder())
        val prepared = SystemClock.elapsedRealtime()

        val model = context.assets.openFd("u2netp.tflite").use { asset ->
            FileInputStream(asset.fileDescriptor).use {
                it.channel.map(FileChannel.MapMode.READ_ONLY, asset.startOffset, asset.declaredLength)
            }
        }
        val pssPeak: Long
        val loaded: Long
        val ran: Long
        // With XNNPACK, LiteRT's Java API ignores the number of threads and runs on one: 3.6 s instead of 2.5 s.
        Interpreter(model, Interpreter.Options().setNumThreads(4).setUseXNNPACK(false)).use {
            loaded = SystemClock.elapsedRealtime()
            it.run(input, output)
            ran = SystemClock.elapsedRealtime()
            pssPeak = Debug.getPss()
        }

        output.rewind()
        val mask = FloatArray(SIDE * SIDE).also { output.asFloatBuffer().get(it) }
        val small = Bitmap.createBitmap(
            IntArray(mask.size) {
                val value = (mask[it].coerceIn(0f, 1f) * 255).toInt()
                // Opaque, so that scaling doesn't premultiply it.
                (0xFF shl 24) or (value shl 16) or (value shl 8) or value
            },
            SIDE, SIDE, Bitmap.Config.ARGB_8888
        )
        val scaled = Bitmap.createScaledBitmap(small, width, height, true)
        val pixels = IntArray(width * height).also { source.getPixels(it, 0, width, 0, 0, width, height) }
        val alphas = IntArray(width * height).also { scaled.getPixels(it, 0, width, 0, 0, width, height) }
        for (i in pixels.indices) {
            val alpha = (pixels[i] ushr 24) * (alphas[i] and 0xFF) / 255
            pixels[i] = (alpha shl 24) or (pixels[i] and 0xFFFFFF)
        }
        val png = ByteArrayOutputStream()
        Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
            .compress(Bitmap.CompressFormat.PNG, 100, png)
        val end = SystemClock.elapsedRealtime()

        val report = "${width}x$height total=${end - start}ms prepare=${prepared - start} load=${loaded - prepared} " +
            "run=${ran - loaded} finish=${end - ran} memory=${pssBefore / 1024}->${pssPeak / 1024}MB " +
            "max=%.2f kept=%.0f%%".format(mask.max(), mask.count { it > .5f } * 100f / mask.size)
        Log.i(TAG, report)
        return mapOf("png" to png.toByteArray(), "report" to report)
    }

    private fun toInput(source: Bitmap): ByteBuffer {
        val pixels = IntArray(SIDE * SIDE)
        Bitmap.createScaledBitmap(source, SIDE, SIDE, true).getPixels(pixels, 0, SIDE, 0, 0, SIDE, SIDE)
        val brightest = pixels.maxOf { maxOf((it shr 16) and 0xFF, (it shr 8) and 0xFF, it and 0xFF) }.coerceAtLeast(1)
        val input = ByteBuffer.allocateDirect(SIDE * SIDE * 3 * 4).order(ByteOrder.nativeOrder())
        for (pixel in pixels) {
            for (channel in 0..2) {
                val value = ((pixel shr (16 - 8 * channel)) and 0xFF).toFloat() / brightest
                input.putFloat((value - mean[channel]) / deviation[channel])
            }
        }
        input.rewind()
        return input
    }
}
