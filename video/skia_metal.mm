// Skia.jl exposes the canvas operations but only creates GL and raster surfaces.
// Keep Skia's C++ objects and their ownership on this side of the boundary.
#import <Metal/Metal.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#include <memory>
#include <algorithm>
#include "include/core/SkColorSpace.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendSurface.h"
#include "include/core/SkSurface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendContext.h"
#include "include/gpu/ganesh/mtl/GrMtlDirectContext.h"

static sk_sp<GrDirectContext> makeContext(id<MTLDevice> device) {
  id<MTLCommandQueue> queue = [device newCommandQueue];
  if (!queue) return nullptr;
  GrMtlBackendContext backend;
  backend.fDevice.retain((__bridge const void *)device);
  backend.fQueue.retain((__bridge const void *)queue);
  return GrDirectContexts::MakeMetal(backend);
}

struct FilmSurface {
  sk_sp<GrDirectContext> context;
  sk_sp<SkSurface> surface;
  SkImageInfo output;
};

extern "C" FilmSurface *ladder_metal_create(int width, int height) {
  @autoreleasepool {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    auto context = makeContext(device);
    if (!context) return nullptr;
    auto info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType);
    auto surface = SkSurfaces::RenderTarget(context.get(), skgpu::Budgeted::kNo,
                                           info, 1, kTopLeft_GrSurfaceOrigin, nullptr);
    if (!surface) return nullptr;
    return new FilmSurface{std::move(context), std::move(surface), info};
  }
}

extern "C" SkCanvas *ladder_metal_canvas(FilmSurface *film) {
  return film->surface->getCanvas();
}

extern "C" bool ladder_metal_read(FilmSurface *film, void *rgba, size_t bytes) {
  @autoreleasepool {
    const auto &info = film->output;
    if (bytes < info.computeMinByteSize()) return false;
    return film->surface->readPixels(info, rgba, info.minRowBytes(), 0, 0);
  }
}

extern "C" void ladder_metal_destroy(FilmSurface *film) {
  @autoreleasepool {
    delete film;
  }
}

// One writer per export. The Skia render target aliases the writer's pixel
// buffer. Keep both alive until Metal finishes, then let AVFoundation own it.
struct Movie {
  id<MTLDevice> device;
  sk_sp<GrDirectContext> context;
  AVAssetWriter *writer;
  AVAssetWriterInput *input;
  AVAssetWriterInputPixelBufferAdaptor *adaptor;
  MTLTextureDescriptor *descriptor;
  sk_cfp<CVPixelBufferRef> pixels;
  sk_cfp<CMVideoFormatDescriptionRef> format;
  sk_sp<SkSurface> surface;
  int64_t time = 0;
  int32_t step, scale;

  ~Movie() {
    if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
  }

  bool prepare() {
    CVPixelBufferPoolRef pool = adaptor.pixelBufferPool;
    CVPixelBufferRef buffer = nullptr;
    if (!pool || CVPixelBufferPoolCreatePixelBuffer(nullptr, pool, &buffer) != kCVReturnSuccess)
      return false;
    pixels.reset(buffer);
    if (!format.get()) {
      CMVideoFormatDescriptionRef desc = nullptr;
      if (CMVideoFormatDescriptionCreateForImageBuffer(nullptr, buffer, &desc) != noErr) return false;
      format.reset(desc);
    }
    IOSurfaceRef shared = CVPixelBufferGetIOSurface(buffer);
    if (!shared) return false;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor iosurface:shared plane:0];
    if (!texture) return false;
    GrMtlTextureInfo info;
    info.fTexture.retain((__bridge const void *)texture);
    auto target = GrBackendRenderTargets::MakeMtl(descriptor.width, descriptor.height, info);
    surface = SkSurfaces::WrapBackendRenderTarget(context.get(), target, kTopLeft_GrSurfaceOrigin,
                                                  kBGRA_8888_SkColorType, nullptr, nullptr);
    return surface != nullptr;
  }
};

// Keep Objective-C exceptions and autoreleased objects inside the bridge.
static bool failure(char *error, NSString *message) {
  snprintf(error, 1024, "%s", message.UTF8String);
  return false;
}

template<typename Action>
static auto movieCall(char *error, Action action) -> decltype(action()) {
  @autoreleasepool {
    @try {
      return action();
    } @catch (NSException *exception) {
      failure(error, exception.reason ?: exception.name);
      return {};
    }
  }
}

extern "C" Movie *ladder_movie_create(const char *path, int w, int h, int scale, int step,
                                      bool grain, char *error) {
  return movieCall(error, [&]() -> Movie * {
    auto m = std::make_unique<Movie>();
    m->device = MTLCreateSystemDefaultDevice();
    m->context = makeContext(m->device);
    if (!m->context) {
      failure(error, @"Metal is unavailable");
      return nullptr;
    }
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    NSString *ext = url.pathExtension.lowercaseString;
    AVFileType type = [ext isEqualToString:@"mov"] ? AVFileTypeQuickTimeMovie :
                      [ext isEqualToString:@"m4v"] ? AVFileTypeAppleM4V : AVFileTypeMPEG4;
    NSError *reason = nil;
    m->writer = [[AVAssetWriter alloc] initWithURL:url fileType:type error:&reason];
    if (!m->writer) {
      failure(error, reason.localizedDescription ?: @"Cannot open the movie file");
      return nullptr;
    }
    m->scale = scale;
    m->step = step;
    m->writer.movieTimeScale = scale;
    double fps = double(scale) / step;
    double bitrate = std::clamp(w * double(h) * fps * (grain ? 0.10 : 0.06), 300000., 100000000.);
    NSDictionary *settings = @{
      AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h),
      AVVideoColorPropertiesKey: @{
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
      },
      AVVideoCompressionPropertiesKey: @{
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoAverageBitRateKey: @(llround(bitrate)),
        AVVideoExpectedSourceFrameRateKey: @(fps),
        AVVideoAllowFrameReorderingKey: @NO
      }
    };
    m->input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    m->input.mediaTimeScale = scale;
    m->adaptor = [AVAssetWriterInputPixelBufferAdaptor
      assetWriterInputPixelBufferAdaptorWithAssetWriterInput:m->input
      sourcePixelBufferAttributes:@{
        (NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        (NSString *)kCVPixelBufferWidthKey: @(w), (NSString *)kCVPixelBufferHeightKey: @(h),
        (NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (NSString *)kCVPixelBufferMetalCompatibilityKey: @YES
      }];
    if (![m->writer canAddInput:m->input]) {
      failure(error, @"Unsupported H.264 settings");
      return nullptr;
    }
    [m->writer addInput:m->input];
    if (![m->writer startWriting]) {
      failure(error, m->writer.error.localizedDescription ?: @"Cannot start the movie writer");
      return nullptr;
    }
    [m->writer startSessionAtSourceTime:kCMTimeZero];
    m->descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                       width:w height:h mipmapped:NO];
    m->descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    m->descriptor.storageMode = MTLStorageModeShared;
    // Probe the entire path before any page drawing can have side effects.
    if (!m->prepare()) {
      failure(error, @"Cannot render into the writer's Metal pixel buffer");
      return nullptr;
    }
    return m.release();
  });
}

extern "C" SkCanvas *ladder_movie_canvas(Movie *m, char *error) {
  return movieCall(error, [&]() -> SkCanvas * {
    if (!m->surface && !m->prepare()) {
      failure(error, @"Cannot acquire a Metal video frame");
      return nullptr;
    }
    return m->surface->getCanvas();
  });
}

extern "C" bool ladder_movie_append(Movie *m, char *error) {
  return movieCall(error, [&] {
    m->context->flush();
    if (!m->context->submit(GrSyncCpu::kYes)) return failure(error, @"Metal submission failed");
    m->surface.reset();
    // Offline encoding can apply backpressure. Never drop a frame.
    double deadline = NSProcessInfo.processInfo.systemUptime + 30;
    while (!m->input.readyForMoreMediaData) {
      if (m->writer.status != AVAssetWriterStatusWriting || NSProcessInfo.processInfo.systemUptime > deadline)
        return failure(error, m->writer.error.localizedDescription ?: @"Movie writer stalled");
      [NSThread sleepForTimeInterval:0.001];
    }
    // A bare pixel buffer carries no duration. In particular the writer
    // cannot infer a single-frame movie's duration from the next timestamp.
    CMSampleTimingInfo timing = {CMTimeMake(m->step, m->scale), CMTimeMake(m->time, m->scale),
                                 kCMTimeInvalid};
    CMSampleBufferRef sample = nullptr;
    if (CMSampleBufferCreateReadyWithImageBuffer(nullptr, m->pixels.get(), m->format.get(),
                                                 &timing, &sample) != noErr)
      return failure(error, @"Cannot timestamp the video frame");
    sk_cfp<CMSampleBufferRef> frame(sample);
    if (![m->input appendSampleBuffer:frame.get()])
      return failure(error, m->writer.error.localizedDescription ?: @"Cannot append the video frame");
    m->pixels.reset();
    m->time += m->step;
    return true;
  });
}

extern "C" bool ladder_movie_finish(Movie *m, char *error) {
  return movieCall(error, [&] {
    [m->writer endSessionAtSourceTime:CMTimeMake(m->time, m->scale)];
    [m->input markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [m->writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return m->writer.status == AVAssetWriterStatusCompleted ||
           failure(error, m->writer.error.localizedDescription ?: @"Cannot finish the movie");
  });
}

extern "C" void ladder_movie_destroy(Movie *m) {
  @autoreleasepool { delete m; }
}
