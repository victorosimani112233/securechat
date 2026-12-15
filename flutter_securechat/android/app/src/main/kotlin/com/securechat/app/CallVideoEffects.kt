package com.securechat.app

import android.graphics.Bitmap
import android.os.SystemClock
import com.cloudwebrtc.webrtc.video.LocalVideoTrack
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import org.webrtc.JavaI420Buffer
import org.webrtc.VideoFrame
import java.nio.ByteBuffer


class CallVideoEffects {
    private var camera: LocalVideoTrack? = null
    private var processor: BackgroundBlur? = null

    fun set(track: LocalVideoTrack?, enabled: Boolean): Boolean {
        clear()
        if (!enabled) return true
        if (track == null) return false
        return runCatching {
            val effect = BackgroundBlur()
            track.addProcessor(effect)
            camera = track
            processor = effect
            true
        }.getOrDefault(false)
    }

    fun clear() {
        processor?.let {
            camera?.removeProcessor(it)
            it.close()
        }
        camera = null
        processor = null
    }
}

private class BackgroundBlur : LocalVideoTrack.ExternalVideoFrameProcessing {
    private val segmenter = Segmentation.getClient(SelfieSegmenterOptions.Builder()
        .setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE)
        .enableRawSizeMask()
        .build())
    private var processing = false
    private var closed = false
    private var nextFrameMs = 0L
    private data class Mask(val width:Int, val height:Int, val confidence:FloatArray)
    @Volatile private var mask:Mask? = null
    private var lastOutput:VideoFrame? = null

    @Synchronized
    fun close() {
        if (closed) return
        closed = true
        if (!processing) segmenter.close()
        lastOutput?.release()
        lastOutput = null
    }

    override fun onFrame(frame:VideoFrame):VideoFrame {
        val input = frame.buffer.toI420() ?: return frame
        try {
            segment(input, frame.rotation)
            val out = JavaI420Buffer.allocate(input.width,input.height)
            val current = mask
            blurPlane(input.dataY,input.strideY,out.dataY,out.strideY,input.width,input.height,current,frame.rotation)
            val w = (input.width+1)/2
            val h = (input.height+1)/2
            blurPlane(input.dataU,input.strideU,out.dataU,out.strideU,w,h,current,frame.rotation)
            blurPlane(input.dataV,input.strideV,out.dataV,out.strideV,w,h,current,frame.rotation)
            // flutter_webrtc forwards the result synchronously. A retaining sink
            // owns its own reference once onFrameCaptured has returned.
            lastOutput?.release()
            return VideoFrame(out,frame.rotation,frame.timestampNs).also { lastOutput=it }
        } finally {
            input.release()
        }
    }

    // Native segmentation aborts the whole process on an empty ImageFrame.
    // Send one independently owned, upright bitmap at a time. Never close the
    // segmenter or release its input while the native task is still running.
    @Synchronized
    private fun segment(input: VideoFrame.I420Buffer, rotation: Int) {
        val now = SystemClock.elapsedRealtime()
        if (closed || processing || now < nextFrameMs) return
        nextFrameMs = now + 100
        val size = SegmentationFrame.SIZE
        val pixels = SegmentationFrame.pixels(
            input.width, input.height, rotation,
            input.dataY, input.strideY, input.dataU, input.strideU, input.dataV, input.strideV
        )
        val bitmap = Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888)
        processing = true
        try {
            segmenter.process(InputImage.fromBitmap(bitmap, 0)).addOnCompleteListener { task ->
                try {
                    mask = if (task.isSuccessful) {
                        val result = task.result
                        val values = FloatArray(result.width * result.height)
                        result.buffer.asFloatBuffer().get(values)
                        Mask(result.width, result.height, values)
                    } else null
                } finally {
                    finish(bitmap)
                }
            }
        } catch (_: RuntimeException) {
            mask = null
            finish(bitmap)
        }
    }

    @Synchronized
    private fun finish(bitmap: Bitmap) {
        bitmap.recycle()
        processing = false
        if (closed) segmenter.close()
    }

    // A sliding box filter keeps per-pixel cost independent of the radius.
    private fun blurPlane(src:ByteBuffer,stride:Int,dst:ByteBuffer,outStride:Int,
                          w:Int,h:Int,mask:Mask?,rotation:Int) {
        val r = (w/44).coerceIn(2,32)
        val columns=IntArray(w)
        fun add(row:Int,sign:Int){
            val offset=row*stride
            for(x in 0 until w) columns[x]+=sign*(src[offset+x].toInt() and 255)
        }
        for(y in 0 until minOf(r,h)) add(y,1)
        for(y in 0 until h){
            if(y+r<h)add(y+r,1)
            if(y>r)add(y-r-1,-1)
            val rows=minOf(y+r+1,h)-maxOf(y-r,0)
            var sum=0
            for(x in 0 until minOf(r,w))sum+=columns[x]
            for(x in 0 until w){
                if(x+r<w)sum+=columns[x+r]
                if(x>r)sum-=columns[x-r-1]
                val average=sum/(rows*(minOf(x+r+1,w)-maxOf(x-r,0)))
                val original=src[y*stride+x].toInt() and 255
                val alpha=if(mask==null) 0f else {
                    val mx=when(rotation){
                        90 -> (h-1-y)*mask.width/h
                        180 -> (w-1-x)*mask.width/w
                        270 -> y*mask.width/h
                        else -> x*mask.width/w
                    }
                    val my=when(rotation){
                        90 -> x*mask.height/w
                        180 -> (h-1-y)*mask.height/h
                        270 -> (w-1-x)*mask.height/w
                        else -> y*mask.height/h
                    }
                    ((mask.confidence[my*mask.width+mx]-0.3f)*2f).coerceIn(0f,1f)
                }
                dst.put(y*outStride+x,(average+(original-average)*alpha).toInt().toByte())
            }
        }
    }
}
