package de.loicezt.stickers

import android.content.Context
import org.tensorflow.lite.Interpreter
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

/** Finds the main subject of photos with U²-Netp, on the phone. */
object BackgroundRemover {
    /** Side of the photos and masks of the model. */
    private const val SIDE = 320
    private val mean = floatArrayOf(.485f, .456f, .406f)
    private val deviation = floatArrayOf(.229f, .224f, .225f)

    /**
     * How much each pixel belongs to the subject, from 0 to 255, given the RGBA pixels of a photo resized to [SIDE].
     *
     * One at a time, as it takes a lot of memory.
     */
    @Synchronized
    fun findSubject(context: Context, rgba: ByteArray): ByteArray {
        require(rgba.size == SIDE * SIDE * 4) { "Unexpected size" }
        val input = toInput(rgba)
        val output = ByteBuffer.allocateDirect(SIDE * SIDE * 4).order(ByteOrder.nativeOrder())
        val model = context.assets.openFd("u2netp.tflite").use { asset ->
            FileInputStream(asset.fileDescriptor).use {
                it.channel.map(FileChannel.MapMode.READ_ONLY, asset.startOffset, asset.declaredLength)
            }
        }
        // With XNNPACK, LiteRT's Java API ignores the number of threads and runs on one: 3.6 s instead of 2.5 s.
        Interpreter(model, Interpreter.Options().setNumThreads(4).setUseXNNPACK(false)).use { it.run(input, output) }
        output.rewind()
        val mask = output.asFloatBuffer()
        return ByteArray(SIDE * SIDE) { (mask.get(it).coerceIn(0f, 1f) * 255).toInt().toByte() }
    }

    /** Normalized like the photos the model was trained with. */
    private fun toInput(rgba: ByteArray): ByteBuffer {
        fun channel(pixel: Int, channel: Int) = rgba[pixel * 4 + channel].toInt() and 0xFF
        var brightest = 1
        for (pixel in 0 until SIDE * SIDE) {
            for (channel in 0..2) brightest = maxOf(brightest, channel(pixel, channel))
        }
        val input = ByteBuffer.allocateDirect(SIDE * SIDE * 3 * 4).order(ByteOrder.nativeOrder())
        for (pixel in 0 until SIDE * SIDE) {
            for (channel in 0..2) {
                input.putFloat((channel(pixel, channel).toFloat() / brightest - mean[channel]) / deviation[channel])
            }
        }
        input.rewind()
        return input
    }
}
