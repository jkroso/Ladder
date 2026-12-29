// Skia.jl exposes the canvas operations but only creates GL and raster surfaces.
// Keep Skia's C++ objects and their ownership on this side of the boundary.
#import <Metal/Metal.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#include <algorithm>
#include <cstdio>
#include <memory>
#include <mutex>
#include "include/core/SkAlphaType.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkColorType.h"
#include "include/core/SkImage.h"
#include "include/core/SkSurface.h"
#include "include/gpu/ganesh/GrBackendSemaphore.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/SkImageGanesh.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendContext.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendSemaphore.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendSurface.h"
#include "include/gpu/ganesh/mtl/GrMtlDirectContext.h"

namespace {

// Persistent process-wide Metal + Skia context so repeated exports reuse
// compiled Skia Metal pipelines instead of recompiling shaders on every export.
// Intentionally leaked to avoid static teardown ordering races with Metal/ObjC.
struct LadderMetalRuntime {
  std::recursive_mutex mu;
  id<MTLDevice> device = nil;
  id<MTLCommandQueue> queue = nil;
  sk_sp<GrDirectContext> context;

  bool ensure(void *shared_device, void *shared_queue) {
    if (context) return true;
    if (shared_device && shared_queue) {
      device = (__bridge id<MTLDevice>)shared_device;
      queue = (__bridge id<MTLCommandQueue>)shared_queue;
    } else {
      device = MTLCreateSystemDefaultDevice();
      if (!device) return false;
      queue = [device newCommandQueue];
    }
    if (!device || !queue) {
      device = nil;
      queue = nil;
      return false;
    }
    GrMtlBackendContext backend;
    backend.fDevice.retain((__bridge const void *)device);
    backend.fQueue.retain((__bridge const void *)queue);
    context = GrDirectContexts::MakeMetal(backend);
    if (!context) {
      device = nil;
      queue = nil;
      return false;
    }
    return true;
  }
};

LadderMetalRuntime &runtime() {
  static LadderMetalRuntime *rt = new LadderMetalRuntime();
  return *rt;
}

// Keep Objective-C exceptions and autoreleased objects inside the bridge.
bool failure(char *error, NSString *message) {
  const char *utf8 = message ? message.UTF8String : nullptr;
  snprintf(error, 1024, "%s", utf8 ? utf8 : "Unknown error");
  return false;
}

template<typename Action>
auto movieCall(char *error, Action action) -> decltype(action()) {
  @autoreleasepool {
    @try {
      return action();
    } @catch (NSException *exception) {
      failure(error, exception.reason ?: exception.name);
      return {};
    }
  }
}

}  // namespace

struct FilmSurface {
  GrDirectContext *context = nullptr;
  sk_sp<SkSurface> surface;
  SkImageInfo output;
};

extern "C" GrDirectContext *ladder_metal_context() {
  @autoreleasepool {
    auto &rt = runtime();
    std::lock_guard<std::recursive_mutex> guard(rt.mu);
    return rt.context.get();
  }
}

extern "C" FilmSurface *ladder_metal_create(int width, int height,
                                            void *shared_device, void *shared_queue) {
  @autoreleasepool {
    if (width <= 0 || height <= 0) return nullptr;
    auto &rt = runtime();
    std::lock_guard<std::recursive_mutex> guard(rt.mu);
    if (!rt.ensure(shared_device, shared_queue)) return nullptr;
    auto info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType);
    auto surface = SkSurfaces::RenderTarget(rt.context.get(), skgpu::Budgeted::kNo,
                                            info, 1, kTopLeft_GrSurfaceOrigin, nullptr);
    if (!surface) return nullptr;
    return new FilmSurface{rt.context.get(), std::move(surface), info};
  }
}

extern "C" GrDirectContext *ladder_metal_surface_context(FilmSurface *film) {
  std::lock_guard<std::recursive_mutex> guard(runtime().mu);
  return film ? film->context : nullptr;
}

extern "C" SkCanvas *ladder_metal_canvas(FilmSurface *film) {
  std::lock_guard<std::recursive_mutex> guard(runtime().mu);
  return (film && film->surface) ? film->surface->getCanvas() : nullptr;
}

extern "C" bool ladder_metal_read(FilmSurface *film, void *rgba, size_t bytes) {
  @autoreleasepool {
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    if (!film || !film->surface || !rgba) return false;
    const auto &info = film->output;
    if (bytes < info.computeMinByteSize()) return false;
    return film->surface->readPixels(info, rgba, info.minRowBytes(), 0, 0);
  }
}

extern "C" void ladder_metal_destroy(FilmSurface *film) {
  @autoreleasepool {
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    delete film;
  }
}

extern "C" SkImage *ladder_metal_wrap_texture(
    GrDirectContext *ctx, void *mtl_texture, int w, int h, bool srgb, bool is_bgra) {
  @autoreleasepool {
    if (!ctx || !mtl_texture || w <= 0 || h <= 0) return nullptr;
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    GrMtlTextureInfo info;
    info.fTexture.retain(mtl_texture);
    auto backend_tex = GrBackendTextures::MakeMtl(w, h, skgpu::Mipmapped::kNo, info);
    if (!backend_tex.isValid()) return nullptr;
    SkColorType ct = is_bgra ? kBGRA_8888_SkColorType : kRGBA_8888_SkColorType;
    sk_sp<SkColorSpace> cs = srgb ? SkColorSpace::MakeSRGB() : nullptr;
    auto img = SkImages::BorrowTextureFrom(
        ctx, backend_tex, kTopLeft_GrSurfaceOrigin, ct, kPremul_SkAlphaType, std::move(cs));
    return img.release();
  }
}

struct FrameSlot {
  sk_cfp<CVPixelBufferRef> pixels;
  sk_sp<SkSurface> surface;
  id<MTLCommandBuffer> fence = nil;
  int64_t pts = 0;
  bool in_flight = false;
};

// One writer per export. Two pixel-buffer slots pipeline GPU rendering of
// frame i with AVFoundation encoding/completion of frame i-1.
struct Movie {
  id<MTLDevice> device = nil;
  id<MTLCommandQueue> queue = nil;
  GrDirectContext *context = nullptr;
  AVAssetWriter *writer = nil;
  AVAssetWriterInput *input = nil;
  AVAssetWriterInputPixelBufferAdaptor *adaptor = nil;
  MTLTextureDescriptor *descriptor = nil;
  sk_cfp<CMVideoFormatDescriptionRef> format;
  FrameSlot slots[2];
  int current = 0;
  int pending = -1;
  int64_t time = 0;
  int32_t step = 0, scale = 0;

  ~Movie() {
    bool had_open_surface = false;
    for (auto &slot : slots) {
      if (slot.surface) {
        had_open_surface = true;
        slot.surface.reset();
      }
    }
    if (had_open_surface && context) {
      context->flush();
      context->submit(GrSyncCpu::kYes);
    }
    for (auto &slot : slots) {
      if (slot.in_flight && slot.fence) {
        [slot.fence waitUntilCompleted];
      }
      slot.fence = nil;
      slot.in_flight = false;
      slot.pixels.reset();
    }
    if (context) {
      context->checkAsyncWorkCompletion();
    }
    if (writer && writer.status == AVAssetWriterStatusWriting) {
      [writer cancelWriting];
    }
  }

  bool prepare(int idx) {
    FrameSlot &slot = slots[idx];
    CVPixelBufferPoolRef pool = adaptor.pixelBufferPool;
    CVPixelBufferRef buffer = nullptr;
    if (!pool || CVPixelBufferPoolCreatePixelBuffer(nullptr, pool, &buffer) != kCVReturnSuccess)
      return false;
    slot.pixels.reset(buffer);
    if (!format.get()) {
      CMVideoFormatDescriptionRef desc = nullptr;
      if (CMVideoFormatDescriptionCreateForImageBuffer(nullptr, buffer, &desc) != noErr) {
        slot.pixels.reset();
        return false;
      }
      format.reset(desc);
    }
    IOSurfaceRef shared = CVPixelBufferGetIOSurface(buffer);
    if (!shared) {
      slot.pixels.reset();
      return false;
    }
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor iosurface:shared plane:0];
    if (!texture) {
      slot.pixels.reset();
      return false;
    }
    GrMtlTextureInfo info;
    info.fTexture.retain((__bridge const void *)texture);
    auto target = GrBackendRenderTargets::MakeMtl(descriptor.width, descriptor.height, info);
    slot.surface = SkSurfaces::WrapBackendRenderTarget(context, target, kTopLeft_GrSurfaceOrigin,
                                                       kBGRA_8888_SkColorType, nullptr, nullptr);
    if (!slot.surface) {
      slot.pixels.reset();
      return false;
    }
    return true;
  }

  bool drainSlot(int idx, char *error) {
    FrameSlot &slot = slots[idx];
    if (!slot.in_flight) return true;
    if (slot.fence) {
      [slot.fence waitUntilCompleted];
      NSError *gpu_error = slot.fence.error;
      MTLCommandBufferStatus status = slot.fence.status;
      slot.fence = nil;
      if (context) context->checkAsyncWorkCompletion();
      if (gpu_error || status == MTLCommandBufferStatusError) {
        slot.pixels.reset();
        slot.in_flight = false;
        return failure(error, gpu_error.localizedDescription ?: @"Metal rendering failed");
      }
    }
    // Offline encoding can apply backpressure. Never drop a frame.
    double deadline = NSProcessInfo.processInfo.systemUptime + 30;
    while (!input.readyForMoreMediaData) {
      if (writer.status != AVAssetWriterStatusWriting || NSProcessInfo.processInfo.systemUptime > deadline) {
        slot.pixels.reset();
        slot.in_flight = false;
        return failure(error, writer.error.localizedDescription ?: @"Movie writer stalled");
      }
      [NSThread sleepForTimeInterval:0.001];
    }
    // A bare pixel buffer carries no duration. In particular the writer
    // cannot infer a single-frame movie's duration from the next timestamp.
    CMSampleTimingInfo timing = {CMTimeMake(step, scale), CMTimeMake(slot.pts, scale),
                                 kCMTimeInvalid};
    CMSampleBufferRef sample = nullptr;
    if (CMSampleBufferCreateReadyWithImageBuffer(nullptr, slot.pixels.get(), format.get(),
                                                 &timing, &sample) != noErr) {
      slot.pixels.reset();
      slot.in_flight = false;
      return failure(error, @"Cannot timestamp the video frame");
    }
    sk_cfp<CMSampleBufferRef> frame(sample);
    bool ok = [input appendSampleBuffer:frame.get()];
    slot.pixels.reset();
    slot.in_flight = false;
    if (!ok) {
      return failure(error, writer.error.localizedDescription ?: @"Cannot append the video frame");
    }
    return true;
  }
};

extern "C" Movie *ladder_movie_create(const char *path, int w, int h, int scale, int step,
                                      bool grain, void *shared_device, void *shared_queue,
                                      char *error) {
  return movieCall(error, [&]() -> Movie * {
    if (!path || w <= 0 || h <= 0 || scale <= 0 || step <= 0) {
      failure(error, @"Invalid movie parameters");
      return nullptr;
    }
    auto &rt = runtime();
    std::lock_guard<std::recursive_mutex> guard(rt.mu);
    auto m = std::make_unique<Movie>();
    if (!rt.ensure(shared_device, shared_queue)) {
      failure(error, @"Metal is unavailable");
      return nullptr;
    }
    m->device = rt.device;
    m->queue = rt.queue;
    m->context = rt.context.get();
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
    if (!m->prepare(0)) {
      failure(error, @"Cannot render into the writer's Metal pixel buffer");
      return nullptr;
    }
    return m.release();
  });
}

extern "C" GrDirectContext *ladder_movie_context(Movie *m) {
  std::lock_guard<std::recursive_mutex> guard(runtime().mu);
  return m ? m->context : nullptr;
}

extern "C" SkCanvas *ladder_movie_canvas(Movie *m, char *error) {
  return movieCall(error, [&]() -> SkCanvas * {
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    FrameSlot &slot = m->slots[m->current];
    if (!slot.surface && !m->prepare(m->current)) {
      failure(error, @"Cannot acquire a Metal video frame");
      return nullptr;
    }
    return slot.surface->getCanvas();
  });
}

extern "C" bool ladder_movie_append(Movie *m, char *error) {
  return movieCall(error, [&] {
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    int cur = m->current;
    FrameSlot &slot = m->slots[cur];
    GrBackendSemaphore sem;
    GrFlushInfo flush_info;
    flush_info.fNumSemaphores = 1;
    flush_info.fSignalSemaphores = &sem;
    GrSemaphoresSubmitted sem_submitted = m->context->flush(flush_info);
    id<MTLEvent> event = nil;
    uint64_t event_value = 0;
    if (sem.isInitialized()) {
      id<MTLEvent> transferred =
          (__bridge_transfer id<MTLEvent>)GrBackendSemaphores::GetMtlHandle(sem);
      if (sem_submitted == GrSemaphoresSubmitted::kYes) {
        event = transferred;
        event_value = GrBackendSemaphores::GetMtlValue(sem);
      }
    }
    if (!m->context->submit(GrSyncCpu::kNo))
      return failure(error, @"Metal submission failed");
    slot.surface.reset();
    id<MTLCommandBuffer> fence = [m->queue commandBuffer];
    if (!fence) {
      m->context->submit(GrSyncCpu::kYes);
      return failure(error, @"Cannot create Metal fence command buffer");
    }
    if (event) {
      [fence encodeWaitForEvent:event value:event_value];
    }
    [fence commit];
    slot.fence = fence;
    slot.pts = m->time;
    slot.in_flight = true;
    m->time += m->step;
    if (m->pending >= 0) {
      if (!m->drainSlot(m->pending, error)) return false;
      m->pending = -1;
    }
    m->pending = cur;
    m->current = 1 - cur;
    return true;
  });
}

extern "C" bool ladder_movie_finish(Movie *m, char *error) {
  return movieCall(error, [&] {
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    if (m->pending >= 0) {
      if (!m->drainSlot(m->pending, error)) return false;
      m->pending = -1;
    }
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
  @autoreleasepool {
    std::lock_guard<std::recursive_mutex> guard(runtime().mu);
    delete m;
  }
}
