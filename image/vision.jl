# Native macOS Vision framework integration for Ladder's image editor:
# - `detect_text_boxes(path, w, h)` — OCR via `VNRecognizeTextRequest` returning
#   recognized text strings and top-left pixel bounding boxes for Smart Redaction.
#   Windows and Linux find them with `system/words_in.jl`.
# - `generate_foreground_mask_png(path)` — On-device subject isolation via
#   `VNGenerateForegroundInstanceMaskRequest` (macOS 14+), producing an RGBA PNG
#   alpha matte that attaches non-destructively to any layer's `Mask(:alpha)`.

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg get_value nsstring jstring with_pool
@use "./io" => ImageIO
@use "../system/words_in" words_in can_read
@use Skia

const Vision = "/System/Library/Frameworks/Vision.framework/Vision"
const CoreVideo = "/System/Library/Frameworks/CoreVideo.framework/CoreVideo"
const CoreFoundation = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"
const ObjPtr = Ptr{Cvoid}

struct TextBox
  text::String
  x::Float64
  y::Float64
  w::Float64
  h::Float64
end

_cf_release(o::ObjPtr) = (o == C_NULL || ccall((:CFRelease, CoreFoundation), Cvoid, (ObjPtr,), o); nothing)

"What to say when no text was found: that there's none, or that this computer can't look"
nothing_found() = Sys.isapple() || can_read() ? "No text detected" :
                  Sys.islinux() ? "To find text in pictures, install the program tesseract" : "This Windows has no text recognition for your languages"

found_text_boxes(path, img_w, img_h) = begin
  img = ImageIO.decode_image_file(path)
  img == C_NULL && return TextBox[]
  pixels, w, h = try ImageIO.read_rgba_bytes(img) finally Skia.sk_image_unref(img) end
  across, down = img_w / max(w, 1), img_h / max(h, 1)
  TextBox[TextBox(l.text, l.x * across, l.y * down, l.w * across, l.h * down) for l in words_in(pixels, w, h)]
end

"""
Run macOS Vision OCR on the image at `path` (dimensions `img_w × img_h`) and return
a `Vector{TextBox}` with top-left pixel coordinates suitable for smart redaction.
"""
function detect_text_boxes(path::AbstractString, img_w::Real, img_h::Real)::Vector{TextBox}
  out = TextBox[]
  (isfile(path) && img_w > 0 && img_h > 0) || return out
  Sys.isapple() || return found_text_boxes(path, img_w, img_h)
  Base.Libc.Libdl.dlopen(Vision)
  with_pool() do
    url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(path))))
    handler = msg(ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, ObjPtr, ObjPtr),
                        msg(cls("VNImageRequestHandler"), "alloc"),
                        sel("initWithURL:options:"), url,
                        msg(cls("NSDictionary"), "dictionary")), "autorelease")
    handler == C_NULL && return out
    request = msg(msg(msg(cls("VNRecognizeTextRequest"), "alloc"), "init"), "autorelease")
    request == C_NULL && return out
    requests = msg(cls("NSArray"), "arrayWithObject:", request)
    ok = @ccall gc_safe=true libobjc.objc_msgSend(
      handler::ObjPtr, sel("performRequests:error:")::ObjPtr, requests::ObjPtr, C_NULL::ObjPtr,
    )::Bool
    ok || return out
    results = msg(request, "results")
    results == C_NULL && return out
    n = Int(get_value(UInt, results, "count"))
    for i in 0:n-1
      obs = ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, UInt), results, sel("objectAtIndex:"), UInt(i))
      obs == C_NULL && continue
      cand = msg(ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, UInt), obs, sel("topCandidates:"), UInt(1)), "firstObject")
      cand == C_NULL && continue
      txt = jstring(msg(cand, "string"))
      isempty(strip(txt)) && continue
      # VNRecognizedTextObservation.boundingBox is normalized with origin at bottom-left
      bx, by, bw, bh = ccall((:objc_msgSend, libobjc), NTuple{4,Float64}, (ObjPtr, ObjPtr), obs, sel("boundingBox"))
      px = bx * Float64(img_w)
      py = (1.0 - by - bh) * Float64(img_h)
      pw = bw * Float64(img_w)
      ph = bh * Float64(img_h)
      push!(out, TextBox(txt, px, py, pw, ph))
    end
    out
  end
end

"""
Run macOS Vision `VNGenerateForegroundInstanceMaskRequest` (macOS 14+) on `path`
and return `(png_bytes::Union{Nothing,Vector{UInt8}}, reason::String)`.
The returned PNG is an RGBA matte (white pixels whose alpha equals the foreground mask)
ready to attach to a layer's `Mask(kind=:alpha, src=...)`.
"""
function generate_foreground_mask_png(path::AbstractString)::Tuple{Union{Nothing,Vector{UInt8}},String}
  Sys.isapple() || return (nothing, "Foreground background removal requires macOS 14+.")
  isfile(path) || return (nothing, "Image file not found: $path")
  Base.Libc.Libdl.dlopen(Vision)
  Base.Libc.Libdl.dlopen(CoreVideo)

  req_cls = cls("VNGenerateForegroundInstanceMaskRequest")
  req_cls == C_NULL && return (nothing, "VNGenerateForegroundInstanceMaskRequest requires macOS 14 or newer.")

  try
    with_pool() do
      url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(path))))
      handler = msg(ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, ObjPtr, ObjPtr),
                          msg(cls("VNImageRequestHandler"), "alloc"),
                          sel("initWithURL:options:"), url,
                          msg(cls("NSDictionary"), "dictionary")), "autorelease")
      handler == C_NULL && return (nothing, "Could not open image for Vision analysis.")

      request = msg(msg(msg(req_cls, "alloc"), "init"), "autorelease")
      requests = msg(cls("NSArray"), "arrayWithObject:", request)
      ok = @ccall gc_safe=true libobjc.objc_msgSend(
        handler::ObjPtr, sel("performRequests:error:")::ObjPtr, requests::ObjPtr, C_NULL::ObjPtr,
      )::Bool
      ok || return (nothing, "Vision foreground segmentation request failed.")

      results = msg(request, "results")
      results == C_NULL && return (nothing, "No foreground subject detected.")
      n = Int(get_value(UInt, results, "count"))
      n == 0 && return (nothing, "No foreground subject detected.")

      obs = ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, UInt), results, sel("objectAtIndex:"), UInt(0))
      instances = msg(obs, "allInstances")
      instances == C_NULL && return (nothing, "No foreground instances found.")

      pb = ccall((:objc_msgSend, libobjc), ObjPtr,
                 (ObjPtr, ObjPtr, ObjPtr, ObjPtr, ObjPtr),
                 obs, sel("generateScaledMaskForImageForInstances:fromRequestHandler:error:"),
                 instances, handler, C_NULL)
      pb == C_NULL && return (nothing, "Failed to generate foreground mask buffer.")

      try
        ccall((:CVPixelBufferLockBaseAddress, CoreVideo), Int32, (ObjPtr, UInt64), pb, UInt64(1))
        try
          w = Int(ccall((:CVPixelBufferGetWidth, CoreVideo), Csize_t, (ObjPtr,), pb))
          h = Int(ccall((:CVPixelBufferGetHeight, CoreVideo), Csize_t, (ObjPtr,), pb))
          bpr = Int(ccall((:CVPixelBufferGetBytesPerRow, CoreVideo), Csize_t, (ObjPtr,), pb))
          base = ccall((:CVPixelBufferGetBaseAddress, CoreVideo), Ptr{UInt8}, (ObjPtr,), pb)
          fmt = ccall((:CVPixelBufferGetPixelFormatType, CoreVideo), UInt32, (ObjPtr,), pb)
          (base == C_NULL || w <= 0 || h <= 0) && return (nothing, "Empty foreground mask buffer.")

          rgba = Vector{UInt8}(undef, 4 * w * h)
          # kCVPixelFormatType_OneComponent32Float = 0x4c303066 ('L00f'), OneComponent8 = 0x4c303038 ('L008')
          is_f32 = (fmt == 0x4c303066) || (bpr >= 4 * w)
          @inbounds for y in 0:h-1
            row_ptr = base + y * bpr
            dst_row = y * w
            if is_f32
              frow = Ptr{Float32}(row_ptr)
              for x in 0:w-1
                a = round(UInt8, clamp(unsafe_load(frow, x + 1), 0.0f0, 1.0f0) * 255.0f0)
                idx = 4 * (dst_row + x) + 1
                rgba[idx] = 0xff; rgba[idx + 1] = 0xff; rgba[idx + 2] = 0xff; rgba[idx + 3] = a
              end
            else
              for x in 0:w-1
                a = unsafe_load(row_ptr, x + 1)
                idx = 4 * (dst_row + x) + 1
                rgba[idx] = 0xff; rgba[idx + 1] = 0xff; rgba[idx + 2] = 0xff; rgba[idx + 3] = a
              end
            end
          end

          skimg = ImageIO.skimage_from_rgba(rgba, w, h)
          skimg == C_NULL && return (nothing, "Failed to wrap mask pixels as SkImage.")
          try
            png = ImageIO.encode_skimage(skimg, "png")
            return (png, "")
          finally
            Skia.sk_image_unref(skimg)
          end
        finally
          ccall((:CVPixelBufferUnlockBaseAddress, CoreVideo), Int32, (ObjPtr, UInt64), pb, UInt64(1))
        end
      finally
        _cf_release(pb)
      end
    end
  catch err
    return (nothing, "Vision foreground removal error: $(sprint(showerror, err))")
  end
end
