package com.securechat.app

import com.cloudwebrtc.webrtc.video.LocalVideoTrack
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import org.webrtc.JavaI420Buffer
import org.webrtc.VideoFrame
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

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
        .setDetectorMode(SelfieSegmenterOptions.STREAM_MODE).build())
    private val processing = AtomicBoolean()
    private data class Mask(val width:Int, val height:Int, val confidence:FloatArray)
    @Volatile private var mask:Mask? = null
    private var lastOutput:VideoFrame? = null

    fun close() {
        segmenter.close()
        lastOutput?.release()
        lastOutput = null
    }

    override fun onFrame(frame:VideoFrame):VideoFrame {
        val input = frame.buffer.toI420() ?: return frame
        try {
            if (processing.compareAndSet(false,true)) {
                runCatching { segment(input,frame.rotation) }.onFailure { processing.set(false) }
            }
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

    private fun segment(input:VideoFrame.I420Buffer, rotation:Int) {
        val w = input.width and -2
        val h = input.height and -2
        val bytes = ByteArray(w*h*3/2)
        val y = input.dataY
        for(row in 0 until h) {
            y.position(row*input.strideY)
            y.get(bytes,row*w,w)
        }
        val u = input.dataU
        val v = input.dataV
        var offset = w*h
        for(row in 0 until h/2) for(x in 0 until w/2) {
            bytes[offset++] = v[row*input.strideV+x]
            bytes[offset++] = u[row*input.strideU+x]
        }
        val image = InputImage.fromByteArray(bytes,w,h,rotation,InputImage.IMAGE_FORMAT_NV21)
        segmenter.process(image).addOnSuccessListener {
            val values = FloatArray(it.width*it.height)
            it.buffer.asFloatBuffer().get(values)
            mask=Mask(it.width,it.height,values)
        }.addOnCompleteListener { processing.set(false) }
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
