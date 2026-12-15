#import "CallVideoEffects.h"
@import AVKit;
@import CoreImage;
@import Vision;
@import WebRTC;
@import flutter_webrtc;

@interface CallSampleView : UIView
@end
@implementation CallSampleView
+ (Class)layerClass { return AVSampleBufferDisplayLayer.class; }
@end

// Keep the remote renderer separate from the camera processor. Only remote
// frames are eligible for the system picture-in-picture window.
@interface CallVideoEffects () <RTCVideoRenderer, ExternalVideoProcessingDelegate, AVPictureInPictureControllerDelegate>
@property(nonatomic, strong) LocalVideoTrack *camera;
@property(nonatomic, strong) RTCVideoTrack *remote;
@property(nonatomic, strong) AVPictureInPictureController *pip;
@property(atomic, strong) AVSampleBufferDisplayLayer *display;
@property(nonatomic, strong) CIContext *context;
@property(nonatomic, strong) VNGeneratePersonSegmentationRequest *segmentation;
@property(nonatomic, copy) void (^pending)(BOOL);
@end

@implementation CallVideoEffects
- (instancetype)init {
  if ((self = [super init])) {
    _context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO}];
  }
  return self;
}

- (BOOL)blur:(NSString *)track enabled:(BOOL)enabled {
  [self.camera removeProcessing:self];
  self.camera = nil;
  if (!enabled) return YES;
  FlutterWebRTCPlugin *plugin = self.plugin;
  id local = plugin.localTracks[track];
  if (![local isKindOfClass:LocalVideoTrack.class]) return NO;
  self.camera = local;
  self.segmentation = [VNGeneratePersonSegmentationRequest new];
  self.segmentation.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelFast;
  self.segmentation.outputPixelFormat = kCVPixelFormatType_OneComponent8;
  [self.camera addProcessing:self];
  return YES;
}

static CVPixelBufferRef NewBuffer(int w,int h,OSType type) CF_RETURNS_RETAINED {
  CVPixelBufferRef pixel = NULL;
  CVPixelBufferCreate(NULL,w,h,type,(__bridge CFDictionaryRef)@{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey:@{}},&pixel);
  return pixel;
}

static CVPixelBufferRef FrameBuffer(RTCVideoFrame *frame) CF_RETURNS_RETAINED {
  if ([frame.buffer isKindOfClass:RTCCVPixelBuffer.class]) {
    return CVPixelBufferRetain(((RTCCVPixelBuffer *)frame.buffer).pixelBuffer);
  }
  id<RTCI420Buffer> planar = [frame.buffer toI420];
  CVPixelBufferRef output = NewBuffer(planar.width,planar.height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
  if (!output) return NULL;
  if (CVPixelBufferLockBaseAddress(output,0) != kCVReturnSuccess) {
    CVPixelBufferRelease(output);
    return NULL;
  }
  uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(output,0);
  uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(output,1);
  for (int row=0; row<planar.height; row++) {
    memcpy(y,planar.dataY+row*planar.strideY,planar.width);
    y += CVPixelBufferGetBytesPerRowOfPlane(output,0);
  }
  for (int row=0; row<planar.chromaHeight; row++) {
    for (int i=0; i<planar.chromaWidth; i++) {
      uv[2*i] = planar.dataU[row*planar.strideU+i];
      uv[2*i+1] = planar.dataV[row*planar.strideV+i];
    }
    uv += CVPixelBufferGetBytesPerRowOfPlane(output,1);
  }
  CVPixelBufferUnlockBaseAddress(output,0);
  return output;
}

- (RTCVideoFrame *)onFrame:(RTCVideoFrame *)frame {
  @autoreleasepool {
    CVPixelBufferRef input = FrameBuffer(frame);
    if (!input) return frame;
    CIImage *image = [CIImage imageWithCVPixelBuffer:input];
    CVPixelBufferRelease(input);
    CGRect bounds = image.extent;
    CIImage *blur = [[[image imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:14] imageByCroppingToRect:bounds];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCIImage:image options:@{}];
    VNGeneratePersonSegmentationRequest *request = self.segmentation;
    if ([handler performRequests:@[request] error:nil] && request.results.firstObject) {
      VNPixelBufferObservation *person = request.results.firstObject;
      CIImage *mask = [CIImage imageWithCVPixelBuffer:person.pixelBuffer];
      mask = [mask imageByApplyingTransform:CGAffineTransformMakeScale(
        bounds.size.width/mask.extent.size.width, bounds.size.height/mask.extent.size.height)];
      blur = [image imageByApplyingFilter:@"CIBlendWithMask" withInputParameters:@{
        kCIInputBackgroundImageKey:blur, kCIInputMaskImageKey:mask
      }];
    }
    CVPixelBufferRef output = NewBuffer(frame.width,frame.height,kCVPixelFormatType_32BGRA);
    if (!output) return frame;
    [self.context render:blur toCVPixelBuffer:output];
    RTCCVPixelBuffer *buffer = [[RTCCVPixelBuffer alloc] initWithPixelBuffer:output];
    CVPixelBufferRelease(output);
    return [[RTCVideoFrame alloc] initWithBuffer:buffer rotation:frame.rotation timeStampNs:frame.timeStampNs];
  }
}

- (void)picture:(NSString *)track source:(UIView *)view completion:(void (^)(BOOL))completion {
  FlutterWebRTCPlugin *plugin = self.plugin;
  RTCMediaStreamTrack *source = [plugin remoteTrackForId:track];
  if (![AVPictureInPictureController isPictureInPictureSupported] ||
      ![source isKindOfClass:RTCVideoTrack.class] || !view.window || self.pip) {
    completion(NO);
    return;
  }
  AVPictureInPictureVideoCallViewController *vc = [AVPictureInPictureVideoCallViewController new];
  vc.preferredContentSize = CGSizeMake(360,640);
  CallSampleView *preview = [[CallSampleView alloc] initWithFrame:vc.view.bounds];
  preview.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
  [vc.view addSubview:preview];
  self.display = (AVSampleBufferDisplayLayer *)preview.layer;
  self.display.videoGravity = AVLayerVideoGravityResizeAspect;
  AVPictureInPictureControllerContentSource *content =
      [[AVPictureInPictureControllerContentSource alloc] initWithActiveVideoCallSourceView:view contentViewController:vc];
  self.pip = [[AVPictureInPictureController alloc] initWithContentSource:content];
  self.pip.delegate = self;
  self.pending = completion;
  self.remote = (RTCVideoTrack *)source;
  [self.remote addRenderer:self];
  [self startWhenReady:self.pip attempts:30];
}

- (void)startWhenReady:(AVPictureInPictureController *)pip attempts:(NSInteger)attempts {
  if (self.pip != pip) return;
  if (pip.pictureInPicturePossible) {
    [pip startPictureInPicture];
  } else if (attempts > 0) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
      [self startWhenReady:pip attempts:attempts-1];
    });
  } else {
    [self detach];
  }
}

- (void)setSize:(CGSize)size {}
- (void)renderFrame:(RTCVideoFrame *)frame {
  @autoreleasepool {
    AVSampleBufferDisplayLayer *layer = self.display;
    if (!frame || !layer.readyForMoreMediaData) return;
    CVPixelBufferRef pixel = FrameBuffer(frame);
    if (!pixel) return;
    CMVideoFormatDescriptionRef desc = NULL;
    CMSampleBufferRef sample = NULL;
    CMSampleTimingInfo timing = {kCMTimeInvalid,CMClockGetTime(CMClockGetHostTimeClock()),kCMTimeInvalid};
    if (CMVideoFormatDescriptionCreateForImageBuffer(NULL,pixel,&desc)==noErr) {
      CMSampleBufferCreateReadyWithImageBuffer(NULL,pixel,desc,&timing,&sample);
      CFRelease(desc);
    }
    CVPixelBufferRelease(pixel);
    if (!sample) return;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample,true);
    if (attachments && CFArrayGetCount(attachments) > 0) {
      CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments,0),
                           kCMSampleAttachmentKey_DisplayImmediately,kCFBooleanTrue);
    }
    dispatch_async(dispatch_get_main_queue(),^{
      if (self.display == layer) {
        layer.affineTransform = CGAffineTransformMakeRotation(frame.rotation*M_PI/180.0);
        [layer enqueueSampleBuffer:sample];
      }
      CFRelease(sample);
    });
  }
}

- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)pip {
  if (pip != self.pip) return;
  if (self.pending) self.pending(YES);
  self.pending = nil;
}
- (void)pictureInPictureController:(AVPictureInPictureController *)pip failedToStartPictureInPictureWithError:(NSError *)error {
  if (pip == self.pip) [self detach];
}
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pip {
  if (pip == self.pip) [self detach];
}
- (void)detach {
  [self.remote removeRenderer:self];
  self.remote = nil;
  self.display = nil;
  self.pip.delegate = nil;
  self.pip = nil;
  if (self.pending) self.pending(NO);
  self.pending = nil;
}
- (void)clear {
  [self.camera removeProcessing:self];
  self.camera = nil;
  [self.pip stopPictureInPicture];
  [self detach];
}
@end
