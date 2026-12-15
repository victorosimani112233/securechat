package com.securechat.app

import java.nio.ByteBuffer

/** Copy from WebRTC's borrowed planes before the camera recycles them.
 * Keep the detector input independent of adaptive camera size and row padding. */
internal object SegmentationFrame {
    const val SIZE = 256

    fun pixels(
        width: Int, height: Int, rotation: Int,
        y: ByteBuffer, strideY: Int,
        u: ByteBuffer, strideU: Int,
        v: ByteBuffer, strideV: Int
    ): IntArray {
        require(width > 0 && height > 0 && rotation in 0..270 && rotation % 90 == 0)
        val output = IntArray(SIZE * SIZE)
        for (row in 0 until SIZE) {
            val sy = row * height / SIZE
            for (col in 0 until SIZE) {
                val sx = col * width / SIZE
                val luma = 298 * ((y[sy * strideY + sx].toInt() and 255) - 16)
                val cb = (u[(sy / 2) * strideU + sx / 2].toInt() and 255) - 128
                val cr = (v[(sy / 2) * strideV + sx / 2].toInt() and 255) - 128
                val r = channel(luma + 409 * cr)
                val g = channel(luma - 100 * cb - 208 * cr)
                val b = channel(luma + 516 * cb)
                val index = when (rotation) {
                    90 -> col * SIZE + SIZE - 1 - row
                    180 -> output.lastIndex - row * SIZE - col
                    270 -> (SIZE - 1 - col) * SIZE + row
                    else -> row * SIZE + col
                }
                output[index] = (255 shl 24) or (r shl 16) or (g shl 8) or b
            }
        }
        return output
    }

    private fun channel(value: Int) = ((value + 128) shr 8).coerceIn(0, 255)
}
