package com.securechat.app

import org.junit.Assert.assertEquals
import org.junit.Test
import java.nio.ByteBuffer

class SegmentationFrameTest {
    @Test
    fun paddedPlanesProduceAnOwnedImageForAllRotations() {
        val y = ByteBuffer.wrap(byteArrayOf(16, 235.toByte(), 0, 90, 160.toByte(), 0))
        val uv = ByteBuffer.wrap(byteArrayOf(128.toByte(), 0))
        for ((rotation, expected) in listOf(0 to 0, 90 to 255, 180 to 65535, 270 to 65280)) {
            val result = SegmentationFrame.pixels(2, 2, rotation, y, 3, uv, 2, uv, 2)
            assertEquals(65536, result.size)
            assertEquals(0xff000000.toInt(), result[expected])
            assertEquals(0, y.position())
            y.put(0, 100)
            assertEquals(0xff000000.toInt(), result[expected])
            y.put(0, 16)
        }
    }

    @Test
    fun cameraResolutionChangesKeepDetectorInputSizeAndOpaquePixels() {
        for ((width, height) in listOf(1280 to 720, 480 to 270, 320 to 180, 640 to 480)) {
            val y = ByteBuffer.wrap(ByteArray(width * height) { 235.toByte() })
            val uv = ByteBuffer.wrap(ByteArray(width * height / 4) { 128.toByte() })
            val out = SegmentationFrame.pixels(width, height, 270, y, width, uv, width / 2, uv, width / 2)
            assertEquals(256 * 256, out.size)
            assertEquals(true, out.all { it == -1 })
        }
    }
}
