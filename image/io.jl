# Native image I/O for Ladder's image editor: Skia + macOS ImageIO/CoreGraphics
# decoding (with EXIF orientation normalization), multi-format encoding
# (PNG, JPEG, WebP, HEIC, TIFF, BMP), atomic disk writes, mtime-keyed SkImage
# caching, asset management, and macOS pasteboard image copy/paste.

@use Skia
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use "../pasteboard" => Pasteboard
@use "./tiff" istiff tiff_pixels
@use "./by_ffmpeg" needs_ffmpeg as_png
@use "./write" tiff_file bmp_file

const AppKit = "/System/Library/Frameworks/AppKit.framework/AppKit"
const ImageIO = "/System/Library/Frameworks/ImageIO.framework/ImageIO"
const CoreGraphics = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
const CoreFoundation = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"

const ObjPtr = Ptr{Cvoid}

const SUPPORTED_READ_EXTS = (
  ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp",
  ".heic", ".heif", ".tif", ".tiff", ".svg", ".ico", ".icns", ".psd",
)

# Only macOS writes HEIC files
const EXPORT_FORMATS = Sys.isapple() ? ("png", "jpg", "webp", "heic", "tiff") : ("png", "jpg", "webp", "tiff", "bmp")

_cf_release(o::ObjPtr) = (o == C_NULL || ccall((:CFRelease, CoreFoundation), Cvoid, (ObjPtr,), o); nothing)

# --- path & asset helpers ------------------------------------------------------------

"Resolve `src` relative to `base_dir` (if non-empty and `src` is relative)."
function resolve_path(src::AbstractString, base_dir::AbstractString="")::String
  s = expanduser(strip(String(src)))
  isempty(s) && return ""
  (isabspath(s) || isempty(base_dir)) && return abspath(s)
  abspath(joinpath(String(base_dir), s))
end

"Atomically write `bytes` to `target_path` via a sibling temp file."
function write_bytes_atomic(target_path::AbstractString, bytes::AbstractVector{UInt8})::String
  target = abspath(String(target_path))
  mkpath(dirname(target))
  tmp_path, tmp_io = mktemp(dirname(target))
  try
    write(tmp_io, bytes)
    close(tmp_io)
    mv(tmp_path, target; force=true)
  catch
    try isopen(tmp_io) && close(tmp_io) catch end
    isfile(tmp_path) && rm(tmp_path; force=true)
    rethrow()
  end
  target
end

"""
Save generated or pasted asset bytes inside `assets/` under `project_dir` with a
unique filename, returning the relative path (e.g. `"assets/mask-1.png"`).
"""
function save_asset_bytes!(project_dir::AbstractString, prefix::AbstractString,
                           ext::AbstractString, bytes::AbstractVector{UInt8})::String
  assets_dir = joinpath(abspath(String(project_dir)), "assets")
  mkpath(assets_dir)
  clean_ext = startswith(ext, '.') ? ext[2:end] : String(ext)
  n = 1
  while true
    fname = "$(prefix)-$(n).$(clean_ext)"
    full = joinpath(assets_dir, fname)
    if !isfile(full)
      write_bytes_atomic(full, bytes)
      return joinpath("assets", fname)
    end
    n += 1
  end
end

# --- Skia / macOS ImageIO decoding ---------------------------------------------------

"Decode encoded image bytes (PNG/JPEG/WebP/GIF/BMP) directly into a `Skia.sk_image_t`."
function decode_skia_bytes(bytes::AbstractVector{UInt8})::Ptr{Skia.sk_image_t}
  isempty(bytes) && return Ptr{Skia.sk_image_t}(C_NULL)
  raw = bytes isa Vector{UInt8} ? bytes : Vector{UInt8}(bytes)
  if istiff(raw)   # Skia doesn't read these
    found = tiff_pixels(raw)
    return found === nothing ? Ptr{Skia.sk_image_t}(C_NULL) : skimage_from_rgba(found...)
  end
  data = GC.@preserve raw Skia.sk_data_new_with_copy(pointer(raw), Csize_t(length(raw)))
  data == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
  try
    return Skia.sk_image_new_from_encoded(data)
  finally
    Skia.sk_data_unref(data)
  end
end

"Read EXIF orientation tag (1..8, 1 = normal upright) using macOS ImageIO."
function read_exif_orientation(path::AbstractString)::Int
  (Sys.isapple() && isfile(path)) || return 1
  try
    with_pool() do
      url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(path))))
      src = ccall((:CGImageSourceCreateWithURL, ImageIO), ObjPtr, (ObjPtr, ObjPtr), url, C_NULL)
      src == C_NULL && return 1
      try
        props = ccall((:CGImageSourceCopyPropertiesAtIndex, ImageIO), ObjPtr, (ObjPtr, Csize_t, ObjPtr), src, 0, C_NULL)
        props == C_NULL && return 1
        try
          val = msg(props, "objectForKey:", nsstring("Orientation"))
          val == C_NULL && return 1
          return Int(ccall((:objc_msgSend, libobjc), Int64, (ObjPtr, ObjPtr), val, sel("integerValue")))
        finally
          _cf_release(props)
        end
      finally
        _cf_release(src)
      end
    end
  catch
    1
  end
end

"Convert a macOS `CGImageRef` into PNG bytes using `CGImageDestination`."
function _cgimage_to_bytes(cgimg::ObjPtr, uti::AbstractString="public.png"; quality::Float64=0.92)::Vector{UInt8}
  cgimg == C_NULL && return UInt8[]
  data = msg(cls("NSMutableData"), "data")
  dest = ccall((:CGImageDestinationCreateWithData, ImageIO), ObjPtr,
               (ObjPtr, ObjPtr, Csize_t, ObjPtr), data, nsstring(uti), 1, C_NULL)
  dest == C_NULL && return UInt8[]
  try
    opts = if uti != "public.png" && uti != "public.tiff" && uti != "com.microsoft.bmp"
      qnum = ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, Float64),
                   cls("NSNumber"), sel("numberWithDouble:"), clamp(quality, 0.01, 1.0))
      ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, ObjPtr, ObjPtr),
            cls("NSDictionary"), sel("dictionaryWithObject:forKey:"),
            qnum, nsstring("kCGImageDestinationLossyCompressionQuality"))
    else
      C_NULL
    end
    ccall((:CGImageDestinationAddImage, ImageIO), Cvoid, (ObjPtr, ObjPtr, ObjPtr), dest, cgimg, opts)
    done = ccall((:CGImageDestinationFinalize, ImageIO), Bool, (ObjPtr,), dest)
    done || return UInt8[]
    n = Int(ccall((:objc_msgSend, libobjc), UInt, (ObjPtr, ObjPtr), data, sel("length")))
    n == 0 && return UInt8[]
    copy(unsafe_wrap(Array, Ptr{UInt8}(msg(data, "bytes")), n))
  finally
    _cf_release(dest)
  end
end

"""
Decode any macOS-supported image (HEIC, TIFF, SVG, RAW, EXIF-rotated JPEG, etc.)
upright into PNG bytes using CoreGraphics/AppKit so Skia can ingest it losslessly.
"""
function decode_macos_to_png_bytes(path::AbstractString; svg_side::Int=2048)::Vector{UInt8}
  (Sys.isapple() && isfile(path)) || return UInt8[]
  p = abspath(String(path))
  ext = lowercase(splitext(p)[2])
  try
    with_pool() do
      Base.Libc.Libdl.dlopen(AppKit)
      if ext == ".svg" || ext == ".icns" || ext == ".ico"
        data = msg(cls("NSData"), "dataWithContentsOfFile:", nsstring(p))
        data == C_NULL && return UInt8[]
        nsimg = msg(msg(msg(cls("NSImage"), "alloc"), "initWithData:", data), "autorelease")
        nsimg == C_NULL && return UInt8[]
        w, h = ccall((:objc_msgSend, libobjc), NTuple{2,Float64}, (ObjPtr, ObjPtr), nsimg, sel("size"))
        (w > 0 && h > 0) || return UInt8[]
        k = ext == ".svg" ? svg_side / max(w, h) : 1.0
        room = Ref{NTuple{4,Float64}}((0.0, 0.0, w * k, h * k))
        cg = ccall((:objc_msgSend, libobjc), ObjPtr,
                   (ObjPtr, ObjPtr, Ptr{Cvoid}, ObjPtr, ObjPtr),
                   nsimg, sel("CGImageForProposedRect:context:hints:"), room, C_NULL, C_NULL)
        cg == C_NULL && return UInt8[]
        return _cgimage_to_bytes(cg, "public.png")
      end

      url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(p))
      src = ccall((:CGImageSourceCreateWithURL, ImageIO), ObjPtr, (ObjPtr, ObjPtr), url, C_NULL)
      src == C_NULL && return UInt8[]
      try
        cg = ccall((:CGImageSourceCreateImageAtIndex, ImageIO), ObjPtr, (ObjPtr, Csize_t, ObjPtr), src, 0, C_NULL)
        cg == C_NULL && return UInt8[]
        try
          orient = read_exif_orientation(p)
          if orient == 1
            return _cgimage_to_bytes(cg, "public.png")
          end
          # Normalize EXIF orientation into an upright RGBA bitmap
          ow = Int(ccall((:CGImageGetWidth, CoreGraphics), Csize_t, (ObjPtr,), cg))
          oh = Int(ccall((:CGImageGetHeight, CoreGraphics), Csize_t, (ObjPtr,), cg))
          swapped = orient in (5, 6, 7, 8)
          dw, dh = swapped ? (oh, ow) : (ow, oh)
          cs = ccall((:CGColorSpaceCreateDeviceRGB, CoreGraphics), ObjPtr, ())
          ctx = ccall((:CGBitmapContextCreate, CoreGraphics), ObjPtr,
                      (ObjPtr, Csize_t, Csize_t, Csize_t, Csize_t, ObjPtr, UInt32),
                      C_NULL, dw, dh, 8, 0, cs, UInt32(1))
          _cf_release(cs)
          ctx == C_NULL && return _cgimage_to_bytes(cg, "public.png")
          try
            if orient == 2       # flip H
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), 0.0)
              ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, -1.0, 1.0)
            elseif orient == 3   # rotate 180
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), Float64(dh))
              ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(pi))
            elseif orient == 4   # flip V
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 0.0, Float64(dh))
              ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 1.0, -1.0)
            elseif orient == 5   # transpose
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), Float64(dh))
              ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(pi / 2))
              ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, -1.0, 1.0)
            elseif orient == 6   # rotate 90 CW (in CG coords: -pi/2)
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 0.0, Float64(dh))
              ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(-pi / 2))
            elseif orient == 7   # transverse
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 0.0, 0.0)
              ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(-pi / 2))
              ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, -1.0, 1.0)
            elseif orient == 8   # rotate 90 CCW (in CG coords: +pi/2)
              ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), 0.0)
              ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(pi / 2))
            end
            ccall((:CGContextDrawImage, CoreGraphics), Cvoid, (ObjPtr, NTuple{4,Float64}, ObjPtr),
                  ctx, (0.0, 0.0, Float64(ow), Float64(oh)), cg)
            upright = ccall((:CGBitmapContextCreateImage, CoreGraphics), ObjPtr, (ObjPtr,), ctx)
            upright == C_NULL && return _cgimage_to_bytes(cg, "public.png")
            try
              return _cgimage_to_bytes(upright, "public.png")
            finally
              _cf_release(upright)
            end
          finally
            _cf_release(ctx)
          end
        finally
          _cf_release(cg)
        end
      finally
        _cf_release(src)
      end
    end
  catch
    UInt8[]
  end
end

"""
Decode a macOS-supported image (HEIC, TIFF, EXIF-rotated JPEG, etc.) upright directly into
an owned `Ptr{Skia.sk_image_t}` via CoreGraphics without an intermediate PNG encode/decode.
"""
function decode_macos_to_skimage(path::AbstractString)::Ptr{Skia.sk_image_t}
  (Sys.isapple() && isfile(path)) || return Ptr{Skia.sk_image_t}(C_NULL)
  p = abspath(String(path))
  ext = lowercase(splitext(p)[2])
  ext in (".svg", ".icns", ".ico") && return decode_skia_bytes(decode_macos_to_png_bytes(p))
  try
    with_pool() do
      url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(p))
      src = ccall((:CGImageSourceCreateWithURL, ImageIO), ObjPtr, (ObjPtr, ObjPtr), url, C_NULL)
      src == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
      try
        cg = ccall((:CGImageSourceCreateImageAtIndex, ImageIO), ObjPtr, (ObjPtr, Csize_t, ObjPtr), src, 0, C_NULL)
        cg == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
        try
          orient = read_exif_orientation(p)
          ow = Int(ccall((:CGImageGetWidth, CoreGraphics), Csize_t, (ObjPtr,), cg))
          oh = Int(ccall((:CGImageGetHeight, CoreGraphics), Csize_t, (ObjPtr,), cg))
          (ow > 0 && oh > 0) || return Ptr{Skia.sk_image_t}(C_NULL)
          swapped = orient in (5, 6, 7, 8)
          dw, dh = swapped ? (oh, ow) : (ow, oh)
          pixels = zeros(UInt32, dw * dh)
          cs = ccall((:CGColorSpaceCreateDeviceRGB, CoreGraphics), ObjPtr, ())
          # BGRA premultiplied little-endian (matches SK_COLOR_TYPE_BGRA_8888)
          ctx = GC.@preserve pixels ccall((:CGBitmapContextCreate, CoreGraphics), ObjPtr,
                      (ObjPtr, Csize_t, Csize_t, Csize_t, Csize_t, ObjPtr, UInt32),
                      pointer(pixels), dw, dh, 8, 4 * dw, cs, UInt32(2 | 8192))
          _cf_release(cs)
          ctx == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
          try
            GC.@preserve pixels begin
              if orient == 2
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), 0.0)
                ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, -1.0, 1.0)
              elseif orient == 3
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), Float64(dh))
                ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(pi))
              elseif orient == 4
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 0.0, Float64(dh))
                ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 1.0, -1.0)
              elseif orient == 5
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), Float64(dh))
                ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(pi / 2))
                ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, -1.0, 1.0)
              elseif orient == 6
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 0.0, Float64(dh))
                ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(-pi / 2))
              elseif orient == 7
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, 0.0, 0.0)
                ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(-pi / 2))
                ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, -1.0, 1.0)
              elseif orient == 8
                ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64, Float64), ctx, Float64(dw), 0.0)
                ccall((:CGContextRotateCTM, CoreGraphics), Cvoid, (ObjPtr, Float64), ctx, Float64(pi / 2))
              end
              ccall((:CGContextDrawImage, CoreGraphics), Cvoid, (ObjPtr, NTuple{4,Float64}, ObjPtr),
                    ctx, (0.0, 0.0, Float64(ow), Float64(oh)), cg)
            end
          finally
            _cf_release(ctx)
          end
          info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(dw), Int32(dh)))
          return GC.@preserve info pixels begin
            data = Skia.sk_data_new_with_copy(pointer(pixels), Csize_t(4 * dw * dh))
            if data == C_NULL
              Ptr{Skia.sk_image_t}(C_NULL)
            else
              im = Skia.sk_image_new_raster_data(info, data, Csize_t(4 * dw))
              Skia.sk_data_unref(data)
              im
            end
          end
        finally
          _cf_release(cg)
        end
      finally
        _cf_release(src)
      end
    end
  catch
    Ptr{Skia.sk_image_t}(C_NULL)
  end
end

"Decode an image file on disk into an owned `Ptr{Skia.sk_image_t}` (caller unrefs)."
function decode_image_file(path::AbstractString)::Ptr{Skia.sk_image_t}
  p = abspath(String(path))
  isfile(p) || return Ptr{Skia.sk_image_t}(C_NULL)
  ext = lowercase(splitext(p)[2])

  # Prefer macOS ImageIO for non-Skia formats or EXIF-rotated photos
  needs_macos = ext in (".heic", ".heif", ".tif", ".tiff", ".svg", ".ico", ".icns", ".psd") ||
                (ext in (".jpg", ".jpeg") && read_exif_orientation(p) != 1)

  if needs_macos
    img = decode_macos_to_skimage(p)
    img != C_NULL && return img
  end

  raw = try read(p) catch; UInt8[] end
  !Sys.isapple() && needs_ffmpeg(raw) && (raw = try as_png(p) catch; UInt8[] end)
  img = decode_skia_bytes(raw)
  img != C_NULL && return img

  # Last-chance macOS fallback for misnamed files
  decode_macos_to_skimage(p)
end

"Return `(width, height, format)` for an image file on disk, or `nothing` if unreadable."
function probe_image(path::AbstractString)::Union{Nothing,Tuple{Int,Int,String}}
  p = abspath(String(path))
  isfile(p) || return nothing
  ext = lstrip(lowercase(splitext(p)[2]), '.')
  fmt = isempty(ext) ? "png" : ext
  # Fast header-only probe via macOS ImageIO (avoids full pixel decode on open)
  if Sys.isapple() && ext != "svg"
    dims = try
      with_pool() do
        url = msg(cls("NSURL"), "fileURLWithPath:", nsstring(p))
        src = ccall((:CGImageSourceCreateWithURL, ImageIO), ObjPtr, (ObjPtr, ObjPtr), url, C_NULL)
        src == C_NULL && return nothing
        try
          props = ccall((:CGImageSourceCopyPropertiesAtIndex, ImageIO), ObjPtr, (ObjPtr, Csize_t, ObjPtr), src, 0, C_NULL)
          props == C_NULL && return nothing
          try
            wv = msg(props, "objectForKey:", nsstring("PixelWidth"))
            hv = msg(props, "objectForKey:", nsstring("PixelHeight"))
            (wv == C_NULL || hv == C_NULL) && return nothing
            w = Int(ccall((:objc_msgSend, libobjc), Int64, (ObjPtr, ObjPtr), wv, sel("integerValue")))
            h = Int(ccall((:objc_msgSend, libobjc), Int64, (ObjPtr, ObjPtr), hv, sel("integerValue")))
            (w > 0 && h > 0) || return nothing
            ov = msg(props, "objectForKey:", nsstring("Orientation"))
            orient = ov == C_NULL ? 1 : Int(ccall((:objc_msgSend, libobjc), Int64, (ObjPtr, ObjPtr), ov, sel("integerValue")))
            orient in (5, 6, 7, 8) ? (h, w) : (w, h)
          finally
            _cf_release(props)
          end
        finally
          _cf_release(src)
        end
      end
    catch
      nothing
    end
    dims !== nothing && return (dims[1], dims[2], fmt)
  end
  img = decode_image_file(p)
  img == C_NULL && return nothing
  try
    w = Int(Skia.sk_image_get_width(img))
    h = Int(Skia.sk_image_get_height(img))
    return (w, h, fmt)
  finally
    Skia.sk_image_unref(img)
  end
end

# --- mtime-keyed SkImage cache -------------------------------------------------------

mutable struct ImageCache
  entries::Dict{String,Tuple{Float64,Int,Int,Ptr{Skia.sk_image_t}}}   # (mtime, tick, bytes, img)
  bytes::Int
  max_bytes::Int
  tick::Int

  function ImageCache(max_bytes::Int=256 * 1024 * 1024)
    c = new(Dict{String,Tuple{Float64,Int,Int,Ptr{Skia.sk_image_t}}}(), 0, max(1, max_bytes), 0)
    finalizer(clear!, c)
    c
  end
end

function clear!(cache::ImageCache)
  for (_, (_, _, _, img)) in cache.entries
    img != C_NULL && Skia.sk_image_unref(img)
  end
  empty!(cache.entries)
  cache.bytes = 0
  cache
end

function _evict!(cache::ImageCache, protect::String="")
  while cache.bytes > cache.max_bytes && length(cache.entries) > 1
    oldest_key = ""
    oldest_tick = typemax(Int)
    for (k, (_, t, _, _)) in cache.entries
      k == protect && continue
      if t < oldest_tick
        oldest_tick = t
        oldest_key = k
      end
    end
    isempty(oldest_key) && break
    _, _, sz, img = pop!(cache.entries, oldest_key)
    cache.bytes = max(0, cache.bytes - sz)
    img != C_NULL && Skia.sk_image_unref(img)
  end
end

"Load and cache a decoded `Skia.sk_image_t` from `path`, invalidating on `mtime` changes."
function load_image!(cache::ImageCache, path::AbstractString)::Ptr{Skia.sk_image_t}
  p = abspath(String(path))
  st = stat(p)
  isfile(st) || return Ptr{Skia.sk_image_t}(C_NULL)
  mt = Float64(st.mtime)
  if haskey(cache.entries, p)
    old_mt, _, sz, old_img = cache.entries[p]
    if old_mt == mt && old_img != C_NULL
      cache.tick += 1
      cache.entries[p] = (old_mt, cache.tick, sz, old_img)
      return old_img
    end
    old_img != C_NULL && Skia.sk_image_unref(old_img)
    cache.bytes = max(0, cache.bytes - sz)
    delete!(cache.entries, p)
  end
  img = decode_image_file(p)
  img == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
  sz = max(1, Int(Skia.sk_image_get_width(img)) * Int(Skia.sk_image_get_height(img)) * 4)
  cache.tick += 1
  cache.entries[p] = (mt, cache.tick, sz, img)
  cache.bytes += sz
  _evict!(cache, p)
  img
end

# --- encoding (PNG, JPEG, WebP, HEIC, TIFF, BMP) -------------------------------------

function _skdata_to_bytes(data::Ptr{Skia.sk_data_t})::Vector{UInt8}
  data == C_NULL && return UInt8[]
  try
    ptr = Ptr{UInt8}(Skia.sk_data_get_data(data))
    sz = Int(Skia.sk_data_get_size(data))
    sz == 0 && return UInt8[]
    return copy(unsafe_wrap(Array, ptr, sz))
  finally
    Skia.sk_data_unref(data)
  end
end

function _encode_via_macos(png_bytes::Vector{UInt8}, uti::AbstractString; quality::Int=90)::Vector{UInt8}
  (Sys.isapple() && !isempty(png_bytes)) || return UInt8[]
  with_pool() do
    nsdata = ccall((:objc_msgSend, libobjc), ObjPtr, (ObjPtr, ObjPtr, Ptr{UInt8}, UInt),
                   cls("NSData"), sel("dataWithBytes:length:"), png_bytes, UInt(length(png_bytes)))
    nsdata == C_NULL && return UInt8[]
    src = ccall((:CGImageSourceCreateWithData, ImageIO), ObjPtr, (ObjPtr, ObjPtr), nsdata, C_NULL)
    src == C_NULL && return UInt8[]
    try
      cg = ccall((:CGImageSourceCreateImageAtIndex, ImageIO), ObjPtr, (ObjPtr, Csize_t, ObjPtr), src, 0, C_NULL)
      cg == C_NULL && return UInt8[]
      try
        return _cgimage_to_bytes(cg, uti; quality=clamp(quality, 1, 100) / 100.0)
      finally
        _cf_release(cg)
      end
    finally
      _cf_release(src)
    end
  end
end

"""
Encode a `Ptr{Skia.sk_image_t}` into bytes for `format` (`png`, `jpg`, `webp`, `heic`, `tiff`, `bmp`).
It's an error when nothing comes of it, so that a file is never written over with nothing.
"""
function encode_skimage(img::Ptr{Skia.sk_image_t}, format::AbstractString="png"; options...)::Vector{UInt8}
  out = _encoded(img, format; options...)
  isempty(out) && error("Ladder couldn't write the picture as $(uppercase(format)).")
  out
end

function _encoded(img::Ptr{Skia.sk_image_t}, format::AbstractString;
                  quality::Integer=90,
                  ctx::Ptr{Skia.gr_direct_context_t}=Ptr{Skia.gr_direct_context_t}(C_NULL))::Vector{UInt8}
  img == C_NULL && error("Cannot encode null SkImage.")
  fmt = lstrip(lowercase(strip(String(format))), '.')
  q = clamp(Int(quality), 1, 100)
  if fmt == "png"
    return _skdata_to_bytes(Skia.sk_encode_png(ctx, img, Int32(6)))
  elseif fmt == "jpg" || fmt == "jpeg"
    return _skdata_to_bytes(Skia.sk_encode_jpeg(ctx, img, Int32(q)))
  elseif fmt == "webp"
    return _skdata_to_bytes(Skia.sk_encode_webp(ctx, img, Float32(q), q < 100))
  elseif fmt == "heic" || fmt == "heif"
    png = _skdata_to_bytes(Skia.sk_encode_png(ctx, img, Int32(1)))
    out = _encode_via_macos(png, "public.heic"; quality=q)
    !isempty(out) && return out
    error(Sys.isapple() ? "macOS HEIC encoding is unavailable on this machine." : "Ladder writes HEIC files only on a Mac.")
  elseif fmt in ("tif", "tiff", "bmp")
    png = _skdata_to_bytes(Skia.sk_encode_png(ctx, img, Int32(1)))
    Sys.isapple() && return _encode_via_macos(png, fmt == "bmp" ? "com.microsoft.bmp" : "public.tiff"; quality=q)
    isempty(png) && return png
    # The picture can be on the graphics card, and the one that's read back isn't
    flat = decode_skia_bytes(png)
    pixels, w, h = try read_rgba_bytes(flat) finally flat == C_NULL || Skia.sk_image_unref(flat) end
    return isempty(pixels) ? pixels : (fmt == "bmp" ? bmp_file : tiff_file)(pixels, w, h)
  else
    error("Unsupported export format '$format' (supported: png, jpg, webp, heic, tiff, bmp).")
  end
end

"Read raw RGBA8888 unpremultiplied pixel bytes (`4 * w * h`) from `img`."
function read_rgba_bytes(img::Ptr{Skia.sk_image_t})::Tuple{Vector{UInt8},Int,Int}
  img == C_NULL && return (UInt8[], 0, 0)
  w = Int(Skia.sk_image_get_width(img))
  h = Int(Skia.sk_image_get_height(img))
  (w > 0 && h > 0) || return (UInt8[], 0, 0)
  buf = Vector{UInt8}(undef, 4 * w * h)
  info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL,
    Int32(w), Int32(h),
  ))
  ok = GC.@preserve info buf Skia.sk_image_read_pixels(
    img, pointer_from_objref(info), pointer(buf), UInt64(4 * w),
    Int32(0), Int32(0), Skia.SK_IMAGE_CACHING_HINT_ALLOW,
  )
  ok || error("Failed to read RGBA pixels from SkImage.")
  (buf, w, h)
end

"Read a single unpremultiplied RGBA8888 pixel `(r, g, b, a)` at 0-based `(x, y)` without copying the whole image."
function read_rgba_pixel(img::Ptr{Skia.sk_image_t}, x::Integer, y::Integer)::Union{Nothing,NTuple{4,UInt8}}
  img == C_NULL && return nothing
  w = Int(Skia.sk_image_get_width(img))
  h = Int(Skia.sk_image_get_height(img))
  (w > 0 && h > 0) || return nothing
  px_x = clamp(Int(x), 0, w - 1)
  px_y = clamp(Int(y), 0, h - 1)
  pix = Ref(UInt32(0))
  info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL,
    Int32(1), Int32(1),
  ))
  ok = GC.@preserve info pix Skia.sk_image_read_pixels(
    img, pointer_from_objref(info), pointer_from_objref(pix), UInt64(4),
    Int32(px_x), Int32(px_y), Skia.SK_IMAGE_CACHING_HINT_ALLOW,
  )
  ok || return nothing
  v = pix[]
  (UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff))
end

"Construct a `Skia.sk_image_t` from raw RGBA8888 bytes (caller unrefs)."
function skimage_from_rgba(buf::Vector{UInt8}, w::Integer, h::Integer; premul::Bool=false)::Ptr{Skia.sk_image_t}
  ww, hh = Int(w), Int(h)
  length(buf) == 4 * ww * hh || error("RGBA buffer length mismatch.")
  at = premul ? Skia.SK_ALPHA_TYPE_PREMUL : Skia.SK_ALPHA_TYPE_UNPREMUL
  info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, at,
    Int32(ww), Int32(hh),
  ))
  data = GC.@preserve buf Skia.sk_data_new_with_copy(pointer(buf), Csize_t(length(buf)))
  data == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
  try
    return GC.@preserve info Skia.sk_image_new_raster_data(pointer_from_objref(info), data, Csize_t(4 * ww))
  finally
    Skia.sk_data_unref(data)
  end
end

# --- a picture on the clipboard -------------------------------------------------------

"Write PNG image bytes onto the clipboard (on a Mac, `pb` names another than the general one)."
copy_png_to_pasteboard(png_bytes::AbstractVector{UInt8}; pb::ObjPtr=C_NULL)::Bool =
  Pasteboard.set_picture!(Vector{UInt8}(png_bytes), pb == C_NULL ? Pasteboard.board() : pb)

"Read an image (`(ext, bytes)`) from the clipboard, or `nothing` if none."
function read_pasteboard_image(; pb::ObjPtr=C_NULL)::Union{Nothing,Tuple{String,Vector{UInt8}}}
  found = pb == C_NULL ? Pasteboard.media() : Pasteboard.media(pb)
  found === nothing && return nothing
  ext, bytes = found
  ext in ("png", "jpg", "jpeg", "gif", "webp", "tiff") ? (ext, bytes) : nothing
end
