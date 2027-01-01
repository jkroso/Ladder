# Pictures that macOS makes, for the files that Skia can't read itself.
#
# - `picture(path)` reads a picture of a kind that macOS knows and Skia doesn't,
#   like HEIC, TIFF and SVG.
# - `thumbnail(path)` is the picture that the Finder shows for a file: the first
#   page of a Word file, the letters of a font and so on.
# - `pdf_page(path, n, wide)` draws one page of a PDF file.
#
# Each gives the key of a picture, to draw with `Image(key)`, or nothing when
# macOS has no picture for the file. A picture is made once and kept, so it
# costs nothing to ask for it in every frame.
#
# On Windows and Linux, Skia makes the small pictures and PDFium reads the PDF
# files: see pdf/pdfium.jl.

@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use Skia
@use "github.com/jkroso/UI.jl/Interface/Web/svg" => WebSvg
@use "../shared" working! STARTUP_WAKE
@use "../pdf/pdfium" => Pdfium
@use "./video_picture" video_picture pictures_video
@use "../image/tiff" istiff tiff_pixels held turned
@use "../image/by_ffmpeg" needs_ffmpeg as_png

const AppKit = "/System/Library/Frameworks/AppKit.framework/AppKit"
const QuickLook = "/System/Library/Frameworks/QuickLook.framework/QuickLook"
const ImageIO = "/System/Library/Frameworks/ImageIO.framework/ImageIO"
const CoreGraphics = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
const CoreFoundation = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"

const Object = Ptr{Cvoid}
const Rect = NTuple{4,Float64}   # where it starts, how wide it is and how tall

release(object) = object == C_NULL || ccall((:CFRelease, CoreFoundation), Cvoid, (Object,), object)
fileurl(path) = msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(path)))

"The bytes of a PNG file of `image`, one of macOS's CGImages"
png(image::Object) = begin
  data = msg(cls("NSMutableData"), "data")
  to = ccall((:CGImageDestinationCreateWithData, ImageIO), Object, (Object, Object, Csize_t, Object), data, nsstring("public.png"), 1, C_NULL)
  to == C_NULL && return UInt8[]
  ccall((:CGImageDestinationAddImage, ImageIO), Cvoid, (Object, Object, Object), to, image, C_NULL)
  done = ccall((:CGImageDestinationFinalize, ImageIO), Bool, (Object,), to)
  release(to)
  done || return UInt8[]
  n = ccall((:objc_msgSend, libobjc), UInt, (Object, Object), data, sel("length"))
  copy(unsafe_wrap(Array, Ptr{UInt8}(msg(data, "bytes")), n))
end

"Render `image` (a macOS CGImage) directly into premultiplied BGRA pixels without a PNG encode/decode round-trip"
cgimage_to_bgra(image::Object, tw::Int=0, th::Int=0) = begin
  w = tw > 0 ? tw : Int(ccall((:CGImageGetWidth, CoreGraphics), Csize_t, (Object,), image))
  h = th > 0 ? th : Int(ccall((:CGImageGetHeight, CoreGraphics), Csize_t, (Object,), image))
  (w > 0 && h > 0) || return nothing
  pixels = zeros(UInt8, 4 * w * h)
  colours = ccall((:CGColorSpaceCreateDeviceRGB, CoreGraphics), Object, ())
  ctx = GC.@preserve pixels ccall((:CGBitmapContextCreate, CoreGraphics), Object,
                                  (Ptr{Cvoid}, Csize_t, Csize_t, Csize_t, Csize_t, Object, UInt32),
                                  pointer(pixels), w, h, 8, 4 * w, colours, UInt32(2 | 8192))
  release(colours)
  ctx == C_NULL && return nothing
  GC.@preserve pixels ccall((:CGContextDrawImage, CoreGraphics), Cvoid, (Object, Rect, Object),
                            ctx, (0.0, 0.0, Float64(w), Float64(h)), image)
  release(ctx)
  (pixels, w, h)
end

"Register premultiplied BGRA8888 `pixels` (`w` by `h`) directly into UI.jl's image cache under `key`"
register_bgra!(key::String, pixels::Vector{UInt8}, w::Int, h::Int) = begin
  (w > 0 && h > 0 && length(pixels) >= 4 * w * h) || return nothing
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
  sk_img = GC.@preserve info pixels begin
    data = Skia.sk_data_new_with_copy(pointer(pixels), Csize_t(4 * w * h))
    img = Skia.sk_image_new_raster_data(pointer_from_objref(info), data, Csize_t(4 * w))
    Skia.sk_data_unref(data)
    img
  end
  sk_img == C_NULL && return nothing
  register_sk_image!(key, sk_img, w, h)
end

const PICTURE_MAX_BYTES = 256 * 1024 * 1024
const PICTURE_LRU = Dict{String,Tuple{Int,Int}}()   # key => (tick, bytes)
const PICTURE_SLOTS = Dict{String,String}()         # (kind:abspath:more) => latest stamped key
const PICTURE_BYTES = Ref(0)
const PICTURE_TICK = Ref(0)

"Mark `key` as recently used in `PICTURE_LRU`."
touch_picture!(key::String) = begin
  hit = get(PICTURE_LRU, key, nothing)
  hit === nothing && return
  PICTURE_TICK[] += 1
  PICTURE_LRU[key] = (PICTURE_TICK[], hit[2])
end

"Evict least-recently-used registered Skia pictures while over `PICTURE_MAX_BYTES`."
evict_pictures!(protect::String="") = begin
  while PICTURE_BYTES[] > PICTURE_MAX_BYTES && length(PICTURE_LRU) > 1
    oldest_key = ""
    oldest_tick = typemax(Int)
    for (k, (t, _)) in PICTURE_LRU
      k == protect && continue
      if t < oldest_tick
        oldest_tick = t
        oldest_key = k
      end
    end
    isempty(oldest_key) && break
    forget_picture(oldest_key)
  end
end

"Register an existing Skia `sk_image_t` (`w` by `h`) directly into UI.jl's image cache under `key`"
register_sk_image!(key::String, sk_img::Ptr, w::Int, h::Int) = begin
  (sk_img != C_NULL && w > 0 && h > 0) || return nothing
  imgs = parentmodule(register_image)._images
  old = get(imgs, key, nothing)
  old === nothing || old.raw == C_NULL || Skia.sk_image_unref(old.raw)
  imgs[key] = ImageSource(sk_img, w, h)
  sz = w * h * 4
  prev = get(PICTURE_LRU, key, nothing)
  prev === nothing || (PICTURE_BYTES[] = max(0, PICTURE_BYTES[] - prev[2]))
  PICTURE_TICK[] += 1
  PICTURE_LRU[key] = (PICTURE_TICK[], sz)
  PICTURE_BYTES[] += sz
  evict_pictures!(key)
  key
end

# The keys of the files that macOS had no picture for, so that it's asked once
const none = Set{String}()
const APPKIT_LOADED = Ref(false)
ensure_appkit!() = (APPKIT_LOADED[] || (Base.Libc.Libdl.dlopen(AppKit); APPKIT_LOADED[] = true); nothing)

"""
The key of the picture that `make()` gives: one of macOS's CGImages, which is
released here, or C_NULL. The picture is kept under `key`.
"""
keep(make, key::String) = begin
  has_image(key) && (touch_picture!(key); return key)
  (key in none || !Sys.isapple()) && return nothing
  raster = try
    with_pool() do
      image = make()
      image == C_NULL && return nothing
      out = cgimage_to_bgra(image)
      release(image)
      out
    end
  catch
    nothing
  end
  if raster === nothing
    length(none) >= 10_000 && empty!(none)
    push!(none, key)
    return nothing
  end
  pixels, w, h = raster
  made = try
    register_bgra!(key, pixels, w, h)
  catch
    nothing
  end
  made === nothing && (length(none) >= 10_000 && empty!(none); push!(none, key))
  made
end

"A key for the file at `path` that changes when the file does; forgets any previous mtime image for the same slot."
stamp(kind, path, more...) = begin
  ap = abspath(path)
  key = join((kind, ap, mtime(path), more...), ':')
  slot = isempty(more) ? string(kind, ':', ap) : join((kind, ap, more...), ':')
  prev = get(PICTURE_SLOTS, slot, "")
  if !isempty(prev) && prev != key
    forget_picture(prev)
  end
  length(PICTURE_SLOTS) > 20_000 && empty!(PICTURE_SLOTS)
  PICTURE_SLOTS[slot] = key
  key
end

"""
The picture in the file at `path`. SVGs are rasterized with Ladder's own Skia
SVG renderer (`UI.jl/Interface/Web/svg.jl`) at `side` pixels along their longer side; other
formats that Skia can't read (like HEIC and TIFF) go through macOS. Windows and
Linux read what `decode_skia_bgra` does.
"""
picture(path::AbstractString, side::Integer=1600) = begin
  key = stamp("picture", path, side)
  lowercase(splitext(path)[2]) == ".svg" && return keep_svg(path, side, key)
  Sys.isapple() ? keep(() -> read_picture(path, side, key), key) : skia_picture(path, side, key)
end

"""
The same without macOS, kept under `key`. The bytes say what kind of picture it
is, since a picture from the web often has no ending on its name.
"""
skia_picture(path::AbstractString, side::Integer, key::String) = begin
  has_image(key) && (touch_picture!(key); return key)
  (key in none || !isfile(path)) && return nothing
  occursin(r"^\s*<[^<]*(<[^<]*){0,8}<?svg\b"i, String(read(path, 2000))) && return keep_svg(path, side, key)
  made = try
    pixels, w, h = decode_skia_bgra(path)
    length(sizes) >= 10_000 && empty!(sizes)
    sizes[key] = (w, h)
    register_bgra!(key, pixels, w, h)
  catch
    nothing
  end
  made === nothing && (length(none) >= 10_000 && empty!(none); push!(none, key))
  made
end

"Rasterize an SVG file with Ladder's own Skia renderer and keep it under `key`"
keep_svg(path::AbstractString, side::Integer, key::String) = begin
  has_image(key) && (touch_picture!(key); return key)
  key in none && return nothing
  made = try
    isfile(path) || return nothing
    res = WebSvg.image(read(path); scale=Float64(side), most=Int(side))
    res === nothing && return nothing
    w, h, sk_img, _ = res
    pw, ph = Int(Skia.sk_image_get_width(sk_img)), Int(Skia.sk_image_get_height(sk_img))
    out = register_sk_image!(key, sk_img, pw, ph)
    if out === nothing
      Skia.sk_image_unref(sk_img)
      return nothing
    end
    length(sizes) >= 10_000 && empty!(sizes)
    sizes[key] = (w, h)
    out
  catch
    nothing
  end
  made === nothing && (length(none) >= 10_000 && empty!(none); push!(none, key))
  made
end

# How big macOS says each picture of `picture` is, in px. A picture that's made of shapes has more pixels than that.
const sizes = Dict{String,NTuple{2,Float64}}()

"How wide and how tall the picture that `picture` kept under `key` is on a page, in px, or nothing for any other picture"
natural(key::AbstractString) = get(sizes, key, nothing)

read_picture(path, side, key) = begin
  ensure_appkit!()
  # macOS finds the kind of picture from the bytes, so the end of the file's name doesn't matter
  data = msg(cls("NSData"), "dataWithContentsOfFile:", nsstring(abspath(path)))
  data == C_NULL && return C_NULL
  image = msg(msg(msg(cls("NSImage"), "alloc"), "initWithData:", data), "autorelease")
  image == C_NULL && return C_NULL
  w, h = ccall((:objc_msgSend, libobjc), NTuple{2,Float64}, (Object, Object), image, sel("size"))
  (w > 0 && h > 0) || return C_NULL
  length(sizes) >= 10_000 && empty!(sizes)
  sizes[key] = (w, h)
  # A picture made of pixels comes at its own size. One made of shapes comes at the size that's asked for.
  k = side / max(w, h)
  room = Ref{Rect}((0.0, 0.0, w * k, h * k))
  made = ccall((:objc_msgSend, libobjc), Object, (Object, Object, Ptr{Cvoid}, Object, Object), image,
               sel("CGImageForProposedRect:context:hints:"), room, C_NULL, C_NULL)
  # The picture belongs to the NSImage, which goes when this is done, so take a share in it
  made == C_NULL || ccall((:CFRetain, CoreFoundation), Object, (Object,), made)
  made
end

"""
The picture that the Finder shows for the file at `path`, no more than `side`
pixels wide or tall. Windows and Linux aren't asked: there Ladder makes it, as
`has_small` says.
"""
thumbnail(path::AbstractString, side::Integer=1000) = begin
  key = stamp("thumbnail", path, side)
  Sys.isapple() || return small_picture(path, side, key)
  keep(key) do
    ccall((:QLThumbnailImageCreate, QuickLook), Object, (Object, Object, NTuple{2,Float64}, Object),
          C_NULL, fileurl(path), (Float64(side), Float64(side)), C_NULL)
  end
end

"Can Ladder itself make a small picture of the file at `path`? It can of a picture, of a video and of a PDF file, by the end of the file's name."
has_small(path::AbstractString) = begin
  ending = lowercase(splitext(path)[2])
  ending in RASTER_EXTS || ending in MORE_EXTS || pictures_video(path) || ending == ".pdf" && Pdfium.used()
end

"The pixels of that picture, no more than `side` wide or tall, how wide and how tall they are, and how big the whole is"
small_pixels(path::AbstractString, side::Integer) = begin
  pictures_video(path) && return video_picture(path, side)
  lowercase(splitext(path)[2]) == ".pdf" || return decode_skia_bgra(path, side)
  room = Pdfium.size(path, 1)
  room === nothing && return nothing
  made = pdfium_page(path, 1, max(1, round(Int, side * min(1, room[1] / room[2]))), false; patient=true)
  made === nothing ? nothing : (made..., room)
end

"The picture that `small_pixels` makes of the file at `path`, kept under `key`. It's nothing for a file that Ladder can't read."
small_picture(path::AbstractString, side::Integer, key::String) = begin
  has_image(key) && (touch_picture!(key); return key)
  (key in none || !has_small(path)) && return nothing
  found = try small_pixels(path, side) catch; nothing end
  made = found === nothing ? nothing : register_bgra!(key, found[1], found[2], found[3])
  made === nothing && (length(none) >= 10_000 && empty!(none); push!(none, key))
  made
end

"""
The icon that the Finder shows for the folder or the file at `path`, `side`
pixels wide and tall: a folder's own icon, or the icon of the app that opens
the file. It's kept by the path, since an icon seldom changes.
"""
finder_icon(path::AbstractString, side::Integer=128) = keep(join(("icon", abspath(path), side), ':')) do
  ensure_appkit!()
  image = msg(msg(cls("NSWorkspace"), "sharedWorkspace"), "iconForFile:", nsstring(abspath(path)))
  image == C_NULL && return C_NULL
  room = Ref{Rect}((0.0, 0.0, Float64(side), Float64(side)))
  made = ccall((:objc_msgSend, libobjc), Object, (Object, Object, Ptr{Cvoid}, Object, Object), image,
               sel("CGImageForProposedRect:context:hints:"), room, C_NULL, C_NULL)
  # The picture belongs to the NSImage, which goes when this is done, so take a share in it
  made == C_NULL || ccall((:CFRetain, CoreFoundation), Object, (Object,), made)
  made
end

"How many pages the PDF file at `path` has, or 0 if it isn't a PDF file that Ladder can read"
pdf_pages(path::AbstractString) = begin
  Pdfium.used() && return Pdfium.pages(path)
  Sys.isapple() || return 0
  doc = pdf(path)
  doc == C_NULL ? 0 : Int(ccall((:CGPDFDocumentGetNumberOfPages, CoreGraphics), Csize_t, (Object,), doc))
end

"""
Page `n` of the PDF file at `path`, drawn `wide` pixels wide on white paper.
With `clear`, nothing is behind the page: what the page doesn't cover shows
what's under the picture.
"""
pdf_page(path::AbstractString, n::Integer, wide::Integer; clear::Bool=false) = begin
  key = clear ? stamp("pdf", path, n, wide, :clear) : stamp("pdf", path, n, wide)
  has_image(key) && return key
  (key in none || !(Sys.isapple() || Pdfium.used()) || wide <= 0) && return nothing
  raster = try
    Pdfium.used() ? pdfium_page(path, n, wide, clear) : with_pool() do
      doc = pdf(path)
      found = pdf_box(doc, n)
      found === nothing && return nothing
      page, w, h = found
      tall = max(1, round(Int, wide * h / w))
      pixels = clear ? zeros(UInt8, 4 * Int(wide) * tall) : Vector{UInt8}(undef, 4 * Int(wide) * tall)
      colours = ccall((:CGColorSpaceCreateDeviceRGB, CoreGraphics), Object, ())
      paper = GC.@preserve pixels ccall((:CGBitmapContextCreate, CoreGraphics), Object,
                                        (Ptr{Cvoid}, Csize_t, Csize_t, Csize_t, Csize_t, Object, UInt32),
                                        pointer(pixels), wide, tall, 8, 4 * Int(wide), colours, UInt32(2 | 8192))
      release(colours)
      paper == C_NULL && return nothing
      GC.@preserve pixels begin
        if !clear
          ccall((:CGContextSetRGBFillColor, CoreGraphics), Cvoid, (Object, Float64, Float64, Float64, Float64), paper, 1.0, 1.0, 1.0, 1.0)
          ccall((:CGContextFillRect, CoreGraphics), Cvoid, (Object, Rect), paper, (0.0, 0.0, Float64(wide), Float64(tall)))
        end
        ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (Object, Float64, Float64), paper, wide / w, wide / w)
        # This puts the page in a box of its own size, the right way up
        place = ccall((:CGPDFPageGetDrawingTransform, CoreGraphics), NTuple{6,Float64}, (Object, Int32, Rect, Int32, Bool),
                      page, 1, (0.0, 0.0, w, h), 0, true)
        ccall((:CGContextConcatCTM, CoreGraphics), Cvoid, (Object, NTuple{6,Float64}), paper, place)
        ccall((:CGContextDrawPDFPage, CoreGraphics), Cvoid, (Object, Object), paper, page)
      end
      release(paper)
      (pixels, Int(wide), tall)
    end
  catch
    nothing
  end
  if raster === nothing
    length(none) >= 10_000 && empty!(none)
    push!(none, key)
    return nothing
  end
  made = try
    register_bgra!(key, raster[1], raster[2], raster[3])
  catch
    nothing
  end
  made === nothing && (length(none) >= 10_000 && empty!(none); push!(none, key))
  made
end

"Can this computer read PDF files? A Mac always can. The others need PDFium's library, which comes with the app."
reads_pdfs() = Sys.isapple() || Pdfium.available()

"Page `n` of a PDF file as PDFium draws it: its pixels, and how wide and tall they are"
pdfium_page(path, n, wide, clear; patient::Bool=false) = begin
  made = Pdfium.draw(path, n, wide; clear, patient)
  made === nothing ? nothing : (collect(reinterpret(UInt8, made[1])), made[2], made[3])
end

# The PDF files that a takeoff shows, kept open while they don't change, so that a part of a page is quick to draw.
# Each has when its file last changed and macOS's document. Bounded so native CGPDFDocument memory cannot grow unboundedly.
const open_pdfs = Dict{String,Tuple{Float64,Object}}()
const open_pdf_order = String[]
const MAX_OPEN_PDFS = 16

# The build draws the welcome page, which has a takeoff of plan.pdf, so the app's image holds a document of the
# process that built it. In the app that pointer points at nothing, and the first takeoff of that file crashed.
# They aren't released: they were never this process's.
__init__() = begin
  empty!(open_pdfs)
  empty!(open_pdf_order)
  APPKIT_LOADED[] = false
  lock(PIC_LOCK) do
    PIC_ACTIVE[] = 0
    empty!(PIC_QUEUE)
    empty!(PIC_INFLIGHT)
    empty!(PIC_READY)
  end
  empty!(PIC_HEADER_CACHE)
  empty!(PIC_FAILED)
  nothing
end

"macOS's document for the PDF file at `path`, or C_NULL if it isn't a PDF file that macOS can read. It's kept, so don't release it."
pdf(path::AbstractString) = begin
  path = abspath(path)
  at = mtime(path)
  kept = get(open_pdfs, path, nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  kept === nothing || release(kept[2])
  if kept === nothing && length(open_pdfs) >= MAX_OPEN_PDFS
    while !isempty(open_pdf_order) && length(open_pdfs) >= MAX_OPEN_PDFS
      victim = popfirst!(open_pdf_order)
      old = pop!(open_pdfs, victim, nothing)
      old === nothing || release(old[2])
    end
  end
  doc = Sys.isapple() && isfile(path) ? with_pool(() -> ccall((:CGPDFDocumentCreateWithURL, CoreGraphics), Object, (Object,), fileurl(path))) : C_NULL
  open_pdfs[path] = (at, doc)
  kept === nothing && push!(open_pdf_order, path)
  doc
end

"Page `n` of a PDF document, how wide and how tall it shows in points, and whether it's turned on its side. It's nothing when there's no such page."
pdf_box(doc::Object, n::Integer) = begin
  doc == C_NULL && return nothing
  page = ccall((:CGPDFDocumentGetPage, CoreGraphics), Object, (Object, Csize_t), doc, n)
  page == C_NULL && return nothing
  _, _, w, h = ccall((:CGPDFPageGetBoxRect, CoreGraphics), Rect, (Object, Int32), page, 1)
  ccall((:CGPDFPageGetRotationAngle, CoreGraphics), Int32, (Object,), page) % 180 == 0 || ((w, h) = (h, w))
  (w > 0 && h > 0) ? (page, w, h) : nothing
end

"How wide and how tall page `n` of the PDF file at `path` is, in points: 72 to an inch of paper. It's nothing when there's no such page."
pdf_size(path::AbstractString, n::Integer) = begin
  Pdfium.used() && return Pdfium.size(path, n)
  found = pdf_box(pdf(path), n)
  found === nothing ? nothing : (found[2], found[3])
end

"""
Render a part of page `n` of the PDF file at `path` directly into `out::Vector{UInt32}`
(length >= `w * h`, BGRA premultiplied) without allocating an extra CoreGraphics buffer
or copying rows. Returns `true` on success.
"""
pdf_part_into!(out::Vector{UInt32}, path::AbstractString, n::Integer, k::Real, x::Real, y::Real, w::Integer, h::Integer)::Bool = begin
  (w > 0 && h > 0 && k > 0 && length(out) >= Int(w) * Int(h)) || return false
  Pdfium.used() && return Pdfium.draw_part!(out, path, n, k, x, y, w, h)
  found = pdf_box(pdf(path), n)
  found === nothing && return false
  page, pw, ph = found
  with_pool() do
    colours = ccall((:CGColorSpaceCreateDeviceRGB, CoreGraphics), Object, ())
    # 8 bits for each of blue, green, red and alpha, in that order. 2 says that alpha is in the highest byte, and 8192 that the low byte comes first.
    paper = GC.@preserve out ccall((:CGBitmapContextCreate, CoreGraphics), Object, (Object, Csize_t, Csize_t, Csize_t, Csize_t, Object, UInt32),
                  pointer(out), w, h, 8, 4 * Int(w), colours, 2 | 8192)
    release(colours)
    paper == C_NULL && return false
    GC.@preserve out begin
      ccall((:CGContextSetRGBFillColor, CoreGraphics), Cvoid, (Object, Float64, Float64, Float64, Float64), paper, 1.0, 1.0, 1.0, 1.0)
      ccall((:CGContextFillRect, CoreGraphics), Cvoid, (Object, Rect), paper, (0.0, 0.0, Float64(w), Float64(h)))
      # macOS measures up from the bottom, so the part's bottom edge is what's put at the bottom of the pixels
      ccall((:CGContextTranslateCTM, CoreGraphics), Cvoid, (Object, Float64, Float64), paper, -Float64(x), h + Float64(y) - ph * k)
      ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (Object, Float64, Float64), paper, Float64(k), Float64(k))
      place = ccall((:CGPDFPageGetDrawingTransform, CoreGraphics), NTuple{6,Float64}, (Object, Int32, Rect, Int32, Bool),
                    page, 1, (0.0, 0.0, pw, ph), 0, true)
      ccall((:CGContextConcatCTM, CoreGraphics), Cvoid, (Object, NTuple{6,Float64}), paper, place)
      ccall((:CGContextDrawPDFPage, CoreGraphics), Cvoid, (Object, Object), paper, page)
      release(paper)
    end
    true
  end
end

"""
A part of page `n` of the PDF file at `path`, as pixels. The page is drawn `k`
pixels to the point, on white paper. The part starts `x` pixels from the left
of that drawing and `y` from its top, and is `w` pixels wide and `h` tall. Each
pixel is a number with blue in its lowest byte, then green, red and alpha. It's
nothing when the page can't be drawn.
"""
pdf_part(path::AbstractString, n::Integer, k::Real, x::Real, y::Real, w::Integer, h::Integer) = begin
  (w > 0 && h > 0 && k > 0) || return nothing
  out = Vector{UInt32}(undef, Int(w) * Int(h))
  pdf_part_into!(out, path, n, k, x, y, w, h) ? out : nothing
end

# --- the lines of a page of a PDF file ------------------------------------------------
#
# A page of a PDF file is a list of things to draw: move here, a line to there,
# stroke it. macOS reads the list and calls a function for each kind of step.
# The functions below follow the steps that make lines, and keep each line that
# the page paints. A takeoff snaps to those lines.

const Place = NTuple{6,Float64}   # how a step's points are moved, turned and scaled, as a PDF file writes it
const Line = NTuple{4,Float64}     # from one point to another

"What follows the steps of a page: where its points go, the path that's being made, and the lines so far"
mutable struct Reader
  place::Place
  kept::Vector{Place}           # the ones that `q` put by, for `Q` to put back
  path::Vector{Line}             # the lines of the path that's being made. A step that paints keeps them.
  path_ends::Vector{UInt8}
  start::NTuple{2,Float64}       # where the path's part began, for a step that closes it
  at::NTuple{2,Float64}
  lines::Vector{Line}
  ends::Vector{UInt8}            # the ends of each line that are corners: 1 is its start, 2 its end, 3 both
  table::Object                  # macOS's table of the functions
  depth::Int                     # how many drawings inside drawings it's in
end

const MOST_LINES = 1_500_000   # a page with more lines than this gives its first ones
const CURVE_PIECES = 8         # the straight lines that stand for a curve

"`m`, then `n`"
times(m::Place, n::Place) = (m[1] * n[1] + m[2] * n[3], m[1] * n[2] + m[2] * n[4], m[3] * n[1] + m[4] * n[3], m[3] * n[2] + m[4] * n[4],
                               m[5] * n[1] + m[6] * n[3] + n[5], m[5] * n[2] + m[6] * n[4] + n[6])
through(m::Place, x, y) = (x * m[1] + y * m[3] + m[5], x * m[2] + y * m[4] + m[6])

reader(info::Object) = unsafe_pointer_to_objref(info)::Reader

"The last number before the step. A step's numbers come off last first."
number(scanner::Object) = (x = Ref(0.0); ccall((:CGPDFScannerPopNumber, CoreGraphics), Bool, (Object, Ref{Float64}), scanner, x); x[])
"The point before the step, where the page shows it"
point(r::Reader, scanner::Object) = (y = number(scanner); x = number(scanner); through(r.place, x, y))

line!(r::Reader, to, ends=0x03) = (push!(r.path, (r.at..., to...)); push!(r.path_ends, ends); r.at = to; nothing)

"A curve from where the path is to `c`, pulled towards `a` and then `b`. Only its two ends are corners."
curve!(r::Reader, a, b, c) = begin
  p = r.at
  for k in 1:CURVE_PIECES
    t = k / CURVE_PIECES
    u = 1 - t
    line!(r, (u^3 * p[1] + 3u^2 * t * a[1] + 3u * t^2 * b[1] + t^3 * c[1], u^3 * p[2] + 3u^2 * t * a[2] + 3u * t^2 * b[2] + t^3 * c[2]),
          k == 1 ? 0x01 : k == CURVE_PIECES ? 0x02 : 0x00)
  end
end

"The path was painted, so its lines are on the page"
keep!(r::Reader) = begin
  length(r.lines) < MOST_LINES && (append!(r.lines, r.path); append!(r.ends, r.path_ends))
  drop!(r)
end
drop!(r::Reader) = (empty!(r.path); empty!(r.path_ends); nothing)
close!(r::Reader) = (r.at == r.start || isempty(r.path) || line!(r, r.start); nothing)

# The steps. Each is named for the letters that a PDF file writes for it.
step_q(::Object, info::Object)::Cvoid = (r = reader(info); push!(r.kept, r.place); nothing)
step_Q(::Object, info::Object)::Cvoid = (r = reader(info); isempty(r.kept) || (r.place = pop!(r.kept)); nothing)
step_cm(scanner::Object, info::Object)::Cvoid = begin
  r = reader(info)
  f, e, d, c, b, a = number(scanner), number(scanner), number(scanner), number(scanner), number(scanner), number(scanner)
  r.place = times((a, b, c, d, e, f), r.place)
  nothing
end
step_m(scanner::Object, info::Object)::Cvoid = (r = reader(info); r.start = r.at = point(r, scanner); nothing)
step_l(scanner::Object, info::Object)::Cvoid = (r = reader(info); line!(r, point(r, scanner)))
step_c(scanner::Object, info::Object)::Cvoid = (r = reader(info); c = point(r, scanner); b = point(r, scanner); a = point(r, scanner); curve!(r, a, b, c))
step_v(scanner::Object, info::Object)::Cvoid = (r = reader(info); c = point(r, scanner); b = point(r, scanner); curve!(r, r.at, b, c))
step_y(scanner::Object, info::Object)::Cvoid = (r = reader(info); c = point(r, scanner); a = point(r, scanner); curve!(r, a, c, c))
step_h(::Object, info::Object)::Cvoid = close!(reader(info))
step_re(scanner::Object, info::Object)::Cvoid = begin
  r = reader(info)
  h, w, y, x = number(scanner), number(scanner), number(scanner), number(scanner)
  r.start = r.at = through(r.place, x, y)
  line!(r, through(r.place, x + w, y))
  line!(r, through(r.place, x + w, y + h))
  line!(r, through(r.place, x, y + h))
  line!(r, r.start)
end
step_paint(::Object, info::Object)::Cvoid = keep!(reader(info))
step_close_paint(::Object, info::Object)::Cvoid = (r = reader(info); close!(r); keep!(r))
# A path that isn't painted only says where the next things may show
step_n(::Object, info::Object)::Cvoid = drop!(reader(info))

# A page can draw another drawing that the file holds, like a title block that every page has
step_Do(scanner::Object, info::Object)::Cvoid = begin
  r = reader(info)
  name = Ref{Cstring}(C_NULL)
  ccall((:CGPDFScannerPopName, CoreGraphics), Bool, (Object, Ref{Cstring}), scanner, name) || return nothing
  r.depth < 12 || return nothing
  stream = ccall((:CGPDFScannerGetContentStream, CoreGraphics), Object, (Object,), scanner)
  object = ccall((:CGPDFContentStreamGetResource, CoreGraphics), Object, (Object, Cstring, Cstring), stream, "XObject", name[])
  object == C_NULL && return nothing
  form = Ref{Object}(C_NULL)
  # 9 asks for the steps of a drawing
  ccall((:CGPDFObjectGetValue, CoreGraphics), Bool, (Object, Int32, Ref{Object}), object, 9, form) || return nothing
  about = ccall((:CGPDFStreamGetDictionary, CoreGraphics), Object, (Object,), form[])
  kind = Ref{Cstring}(C_NULL)
  # A picture is drawn this way too, and has no lines
  (ccall((:CGPDFDictionaryGetName, CoreGraphics), Bool, (Object, Cstring, Ref{Cstring}), about, "Subtype", kind) && unsafe_string(kind[]) == "Form") || return nothing
  place = (1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
  array = Ref{Object}(C_NULL)
  if ccall((:CGPDFDictionaryGetArray, CoreGraphics), Bool, (Object, Cstring, Ref{Object}), about, "Matrix", array) &&
     ccall((:CGPDFArrayGetCount, CoreGraphics), Csize_t, (Object,), array[]) == 6
    x = Ref(0.0)
    place = ntuple(i -> (ccall((:CGPDFArrayGetNumber, CoreGraphics), Bool, (Object, Csize_t, Ref{Float64}), array[], i - 1, x); x[]), 6)
  end
  resources = Ref{Object}(C_NULL)
  ccall((:CGPDFDictionaryGetDictionary, CoreGraphics), Bool, (Object, Cstring, Ref{Object}), about, "Resources", resources)
  inner = ccall((:CGPDFContentStreamCreateWithStream, CoreGraphics), Object, (Object, Object, Object), form[], resources[], stream)
  inner == C_NULL && return nothing
  was, kept = r.place, r.kept
  r.place, r.kept = times(place, r.place), Place[]
  r.depth += 1
  follow!(r, inner)
  r.depth -= 1
  r.place, r.kept = was, kept
  ccall((:CGPDFContentStreamRelease, CoreGraphics), Cvoid, (Object,), inner)
  nothing
end

"Follow the steps of `stream`"
follow!(r::Reader, stream::Object) = begin
  scanner = ccall((:CGPDFScannerCreate, CoreGraphics), Object, (Object, Object, Any), stream, r.table, r)
  ccall((:CGPDFScannerScan, CoreGraphics), Bool, (Object,), scanner)
  ccall((:CGPDFScannerRelease, CoreGraphics), Cvoid, (Object,), scanner)
  nothing
end

"macOS's table of the function for each step"
steps() = begin
  table = ccall((:CGPDFOperatorTableCreate, CoreGraphics), Object, ())
  set(name, f) = ccall((:CGPDFOperatorTableSetCallback, CoreGraphics), Cvoid, (Object, Cstring, Ptr{Cvoid}), table, name, f)
  set("q", @cfunction(step_q, Cvoid, (Object, Object)))
  set("Q", @cfunction(step_Q, Cvoid, (Object, Object)))
  set("cm", @cfunction(step_cm, Cvoid, (Object, Object)))
  set("m", @cfunction(step_m, Cvoid, (Object, Object)))
  set("l", @cfunction(step_l, Cvoid, (Object, Object)))
  set("c", @cfunction(step_c, Cvoid, (Object, Object)))
  set("v", @cfunction(step_v, Cvoid, (Object, Object)))
  set("y", @cfunction(step_y, Cvoid, (Object, Object)))
  set("h", @cfunction(step_h, Cvoid, (Object, Object)))
  set("re", @cfunction(step_re, Cvoid, (Object, Object)))
  # The steps that stroke a path, fill it, or do both
  foreach(name -> set(name, @cfunction(step_paint, Cvoid, (Object, Object))), ("S", "f", "F", "f*", "B", "B*"))
  # The ones that close it first
  foreach(name -> set(name, @cfunction(step_close_paint, Cvoid, (Object, Object))), ("s", "b", "b*"))
  set("n", @cfunction(step_n, Cvoid, (Object, Object)))
  set("Do", @cfunction(step_Do, Cvoid, (Object, Object)))
  table
end

"""
The lines that page `n` of the PDF file at `path` draws, and which ends of each
are corners: 1 is its start, 2 its end and 3 both. A curve is a few straight
lines, and only its two ends are corners. A line goes from one point to
another, each measured in points from the top left of the page as it shows,
like the points of `pdf_size`. A page that's a scan of paper has none. It's
nothing when there's no such page.
"""
pdf_lines(path::AbstractString, n::Integer) = begin
  Pdfium.used() && return Pdfium.lines(path, n)
  found = pdf_box(pdf(path), n)
  found === nothing && return nothing
  page, w, h = found
  with_pool() do
    # This puts the page in a box of its own size, the right way up. macOS measures up from the bottom, so the last part turns it over.
    place = ccall((:CGPDFPageGetDrawingTransform, CoreGraphics), Place, (Object, Int32, Rect, Int32, Bool), page, 1, (0.0, 0.0, w, h), 0, true)
    r = Reader(times(place, (1.0, 0.0, 0.0, -1.0, 0.0, h)), Place[], Line[], UInt8[], (0.0, 0.0), (0.0, 0.0), Line[], UInt8[], steps(), 0)
    stream = ccall((:CGPDFContentStreamCreateWithPage, CoreGraphics), Object, (Object,), page)
    stream == C_NULL || GC.@preserve r follow!(r, stream)
    stream == C_NULL || ccall((:CGPDFContentStreamRelease, CoreGraphics), Cvoid, (Object,), stream)
    ccall((:CGPDFOperatorTableRelease, CoreGraphics), Cvoid, (Object,), r.table)
    (r.lines, r.ends)
  end
end

export picture, natural, thumbnail, pdf_pages, pdf_page, pdf_page_async, pdf_size, pdf_part, pdf_lines,
       image_header_size, decode_imageio_bgra, PIC_DECODER, PICTURES_EPOCH,
       picture_async_key, picture_async, thumbnail_async, pictures_busy, pictures_tick!

# --- async off-thread image decoding --------------------------------------------------

const RASTER_EXTS = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp")
const MORE_EXTS = (".heic", ".heif", ".tif", ".tiff", ".ico", ".psd")   # that Ladder reads itself on Windows and Linux, and macOS on a Mac
const PicDecodeResult = Union{Nothing,Tuple{Vector{UInt8},Int,Int,Union{Nothing,NTuple{2,Float64}}}}

struct PicJob
  kind::Symbol      # :image or :pdf
  key::String
  path::String
  mt::Float64
  arg1::Int         # side (:image) or wide (:pdf)
  arg2::Int         # 0 (:image) or page n (:pdf)
  flag::Bool        # is_mac (:image) or clear (:pdf)
end

const PIC_LOCK = ReentrantLock()
const PIC_MAX_WORKERS = 4
const PIC_ACTIVE = Ref(0)
const PIC_QUEUE = PicJob[]
const PIC_INFLIGHT = Set{String}()                                    # keys queued, decoding, or awaiting registration
const PIC_READY = Tuple{String,String,Float64,PicDecodeResult}[]      # completed decodes awaiting thread-1 registration
const PIC_HEADER_CACHE = Dict{Tuple{String,Float64},Union{Nothing,NTuple{2,Int}}}()
const PIC_FAILED = Dict{String,Float64}()                             # path => mtime for failed decodes
const PIC_DECODER = Ref{Any}(nothing)                                 # optional testable hook (path, side, is_mac) -> PicDecodeResult
const PICTURES_EPOCH = Ref(0)                                         # increments on thread 1 whenever decoded images settle

wake_pictures!() = (f = STARTUP_WAKE[]; f == C_NULL || ccall(f, Cvoid, ()); nothing)

"""
Fast header dimension sniffer (<50μs) for PNG, GIF, JPEG, and WebP.
Reads only the header bytes needed to extract `(width, height)`, returning `nothing` on any other format or error.
"""
image_header_size(path::AbstractString)::Union{Nothing,NTuple{2,Int}} = begin
  isfile(path) || return nothing
  try
    open(path, "r") do io
      buf = Vector{UInt8}(undef, 32)
      n = readbytes!(io, buf, 32)
      # PNG: 8-byte signature + IHDR chunk at bytes 13..24
      if n >= 24 && buf[1] == 0x89 && buf[2] == 0x50 && buf[3] == 0x4e && buf[4] == 0x47 &&
         buf[5] == 0x0d && buf[6] == 0x0a && buf[7] == 0x1a && buf[8] == 0x0a &&
         buf[13] == UInt8('I') && buf[14] == UInt8('H') && buf[15] == UInt8('D') && buf[16] == UInt8('R')
        w = (Int(buf[17]) << 24) | (Int(buf[18]) << 16) | (Int(buf[19]) << 8) | Int(buf[20])
        h = (Int(buf[21]) << 24) | (Int(buf[22]) << 16) | (Int(buf[23]) << 8) | Int(buf[24])
        return (w > 0 && h > 0) ? (w, h) : nothing
      end
      # GIF: GIF87a / GIF89a + little-endian uint16 width, height at bytes 7..10
      if n >= 10 && buf[1] == UInt8('G') && buf[2] == UInt8('I') && buf[3] == UInt8('F') &&
         buf[4] == UInt8('8') && (buf[5] == UInt8('7') || buf[5] == UInt8('9')) && buf[6] == UInt8('a')
        w = Int(buf[7]) | (Int(buf[8]) << 8)
        h = Int(buf[9]) | (Int(buf[10]) << 8)
        return (w > 0 && h > 0) ? (w, h) : nothing
      end
      # WebP: RIFF....WEBP + VP8 / VP8L / VP8X
      if n >= 25 && buf[1] == UInt8('R') && buf[2] == UInt8('I') && buf[3] == UInt8('F') && buf[4] == UInt8('F') &&
         buf[9] == UInt8('W') && buf[10] == UInt8('E') && buf[11] == UInt8('B') && buf[12] == UInt8('P') &&
         buf[13] == UInt8('V') && buf[14] == UInt8('P') && buf[15] == UInt8('8')
        if buf[16] == UInt8(' ') && n >= 30 && buf[24] == 0x9d && buf[25] == 0x01 && buf[26] == 0x2a
          w = (Int(buf[27]) | (Int(buf[28]) << 8)) & 0x3fff
          h = (Int(buf[29]) | (Int(buf[30]) << 8)) & 0x3fff
          return (w > 0 && h > 0) ? (w, h) : nothing
        elseif buf[16] == UInt8('L') && buf[21] == 0x2f
          bits = UInt32(buf[22]) | (UInt32(buf[23]) << 8) | (UInt32(buf[24]) << 16) | (UInt32(buf[25]) << 24)
          w = Int(bits & 0x3fff) + 1
          h = Int((bits >> 14) & 0x3fff) + 1
          return (w > 0 && h > 0) ? (w, h) : nothing
        elseif buf[16] == UInt8('X') && n >= 30
          w = (Int(buf[25]) | (Int(buf[26]) << 8) | (Int(buf[27]) << 16)) + 1
          h = (Int(buf[28]) | (Int(buf[29]) << 8) | (Int(buf[30]) << 16)) + 1
          return (w > 0 && h > 0) ? (w, h) : nothing
        end
        return nothing
      end
      # JPEG: SOI (FF D8), scan marker segments until SOF0/1/2/...
      if n >= 2 && buf[1] == 0xff && buf[2] == 0xd8
        seek(io, 2)
        seg = Vector{UInt8}(undef, 5)
        way = 0   # how the camera was held, as the first of the parts with a photo's facts says
        for _ in 1:256
          eof(io) && return nothing
          b = read(io, UInt8)
          while b != 0xff
            eof(io) && return nothing
            b = read(io, UInt8)
          end
          while b == 0xff
            eof(io) && return nothing
            b = read(io, UInt8)
          end
          m = b
          m == 0x00 && continue
          (m == 0xd9 || m == 0xda) && return nothing
          (m == 0x01 || (0xd0 <= m <= 0xd8)) && continue
          eof(io) && return nothing
          hi = read(io, UInt8)
          eof(io) && return nothing
          lo = read(io, UInt8)
          len = (Int(hi) << 8) | Int(lo)
          len < 2 && return nothing
          if m in (0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf)
            len < 7 && return nothing
            readbytes!(io, seg, 5) == 5 || return nothing
            h = (Int(seg[2]) << 8) | Int(seg[3])
            w = (Int(seg[4]) << 8) | Int(seg[5])
            return (w > 0 && h > 0) ? (way >= 5 ? (h, w) : (w, h)) : nothing
          end
          if m == 0xe1 && len > 16
            facts = read(io, len - 2)
            way == 0 && facts[1:6] == b"Exif\0\0" && (way = held(facts[7:end]))
            continue
          end
          skip(io, len - 2)
        end
      end
      nothing
    end
  catch
    nothing
  end
end

"""
What `decode_imageio_bgra` gives, read by Skia for Windows and Linux. Each
call has a picture of its own, so any thread can make it. With a `side`, a
picture that's wider or taller than that many pixels is made smaller, and the
size that it had comes last.
"""
decode_skia_bgra(path::AbstractString, side::Integer=0)::PicDecodeResult = begin
  file = read(path)
  isempty(file) && return nothing
  sized(pixels, w, h) = side > 0 && max(w, h) > side ? (shrink(pixels, w, h, side)..., (Float64(w), Float64(h))) : (pixels, w, h, nothing)
  if istiff(file)   # Skia doesn't read these
    found = tiff_pixels(file)
    return found === nothing ? nothing : sized(bgra!(found[1]), found[2], found[3])
  end
  needs_ffmpeg(file) && (file = as_png(path))
  isempty(file) && return nothing
  data = GC.@preserve file Skia.sk_data_new_with_copy(pointer(file), Csize_t(length(file)))
  image = Skia.sk_image_new_from_encoded(data)
  Skia.sk_data_unref(data)
  image == C_NULL && return nothing
  try
    w, h = Int(Skia.sk_image_get_width(image)), Int(Skia.sk_image_get_height(image))
    (w > 0 && h > 0) || return nothing
    pixels = Vector{UInt8}(undef, 4 * w * h)
    # A photo with a colour profile, as a phone's has, comes as the colours of a usual screen
    info = Ref(Skia.sk_image_info_t(Skia.sk_colorspace_new_srgb(), Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
    # Skia reads the file's pixels here, straight to ours
    ok = GC.@preserve info pixels Skia.sk_image_read_pixels(image, pointer_from_objref(info), pointer(pixels), Csize_t(4 * w), Cint(0), Cint(0),
                                                            Skia.SK_IMAGE_CACHING_HINT_DISALLOW)
    ok ? sized(pixels, w, h) : nothing
  finally
    Skia.sk_image_unref(image)
  end
end

"Turn RGBA bytes into the BGRA ones that a window draws, with each colour already as faint as the pixel is clear"
bgra!(pixels::Vector{UInt8}) = begin
  faint(c, a) = a == 0xff ? c : UInt8((UInt32(c) * a + 0x7f) ÷ 0xff)
  @inbounds for i in 1:4:length(pixels)-3
    r, g, b, a = pixels[i], pixels[i+1], pixels[i+2], pixels[i+3]
    pixels[i], pixels[i+1], pixels[i+2] = faint(b, a), faint(g, a), faint(r, a)
  end
  pixels
end

"""
The picture of `w` by `h` pixels in `pixels`, no more than `side` pixels wide or
tall. Each new pixel is the average of the ones that it's in the place of.
"""
shrink(pixels::Vector{UInt8}, w::Int, h::Int, side::Integer) = begin
  k = side / max(w, h)
  k >= 1 && return (pixels, w, h)
  tw, th = max(1, round(Int, w * k)), max(1, round(Int, h * k))
  out = Vector{UInt8}(undef, 4tw * th)
  sums, counts = zeros(UInt32, 4tw), zeros(UInt32, tw)
  across = [min(tw, (x - 1) * tw ÷ w + 1) for x in 1:w]   # the new column of each old one
  @inbounds for t in 1:th
    fill!(sums, 0); fill!(counts, 0)
    for y in (t-1) * h ÷ th : max((t-1) * h ÷ th, t * h ÷ th - 1)
      row = 4w * y
      for x in 1:w
        c, p = across[x], row + 4x - 3
        to = 4c - 3
        sums[to] += pixels[p]; sums[to+1] += pixels[p+1]; sums[to+2] += pixels[p+2]; sums[to+3] += pixels[p+3]
        counts[c] += 0x00000001
      end
    end
    for c in 1:tw, i in 4c-3:4c
      out[4tw * (t - 1) + i] = (sums[i] + counts[c] ÷ 0x00000002) ÷ counts[c] % UInt8
    end
  end
  (out, tw, th)
end

"""
Thread-safe off-thread image decoder using macOS ImageIO + CoreGraphics (no AppKit / NSImage),
or Skia on Windows and Linux. Returns `(pixels, w, h, nat)` or `nothing` on failure.
"""
decode_imageio_bgra(path::AbstractString, side::Integer=1600; is_mac::Bool=false)::PicDecodeResult = begin
  isfile(path) || return nothing
  (pictures_video(path) || Pdfium.used() && endswith(lowercase(path), ".pdf")) && return (try small_pixels(path, side) catch; nothing end)
  Sys.isapple() || return (try decode_skia_bgra(path, is_mac ? side : 0) catch; nothing end)
  try
    with_pool() do
      src = ccall((:CGImageSourceCreateWithURL, ImageIO), Object, (Object, Object), fileurl(path), C_NULL)
      src == C_NULL && return nothing
      try
        img = ccall((:CGImageSourceCreateImageAtIndex, ImageIO), Object, (Object, Csize_t, Object), src, 0, C_NULL)
        img == C_NULL && return nothing
        try
          orig_w = Int(ccall((:CGImageGetWidth, CoreGraphics), Csize_t, (Object,), img))
          orig_h = Int(ccall((:CGImageGetHeight, CoreGraphics), Csize_t, (Object,), img))
          (orig_w > 0 && orig_h > 0) || return nothing
          way = held_as(src)   # these are the pixels of a photo as the camera was held
          if is_mac && side > 0 && max(orig_w, orig_h) > side
            k = side / max(orig_w, orig_h)
            tw = max(1, round(Int, orig_w * k))
            th = max(1, round(Int, orig_h * k))
            raster = cgimage_to_bgra(img, tw, th)
            raster === nothing && return nothing
            (turned(raster..., way)..., way >= 5 ? (Float64(orig_h), Float64(orig_w)) : (Float64(orig_w), Float64(orig_h)))
          else
            raster = cgimage_to_bgra(img)
            raster === nothing && return nothing
            (turned(raster..., way)..., nothing)
          end
        finally
          release(img)
        end
      finally
        release(src)
      end
    end
  catch
    nothing
  end
end

"How the camera was held for the first picture of a macOS image source, from 1, which is the right way up, to 8"
held_as(src::Object) = begin
  facts = ccall((:CGImageSourceCopyPropertiesAtIndex, ImageIO), Object, (Object, Csize_t, Object), src, 0, C_NULL)
  facts == C_NULL && return 1
  found = msg(facts, "objectForKey:", nsstring("Orientation"))
  way = found == C_NULL ? 1 : Int(ccall((:objc_msgSend, libobjc), Int, (Object, Object), found, sel("integerValue")))
  release(facts)
  way in 1:8 ? way : 1
end

"Image cache key matching synchronous `picture_key(path)` (`abspath(path)` for standard rasters, stamped key for macOS pictures)."
picture_async_key(path::AbstractString, is_mac::Bool, side::Integer=1600) =
  is_mac ? stamp("picture", path, side) : String(abspath(path))

cached_header_size(path::String, mt::Float64) = begin
  k = (path, mt)
  hit = get(PIC_HEADER_CACHE, k, :miss)
  hit !== :miss && return hit::Union{Nothing,NTuple{2,Int}}
  dims = image_header_size(path)
  length(PIC_HEADER_CACHE) >= 2048 && empty!(PIC_HEADER_CACHE)
  PIC_HEADER_CACHE[k] = dims
  dims
end

"Thread-safe off-thread PDF page rasterizer using a local `CGPDFDocument` (never shares `open_pdfs`)."
raster_pdf_page_bgra(path::AbstractString, n::Integer, wide::Integer; clear::Bool=false)::PicDecodeResult = begin
  (wide > 0 && isfile(path)) || return nothing
  if Pdfium.used()
    made = try pdfium_page(path, n, wide, clear; patient=true) catch; nothing end
    return made === nothing ? nothing : (made..., nothing)
  end
  Sys.isapple() || return nothing
  try
    with_pool() do
      doc = ccall((:CGPDFDocumentCreateWithURL, CoreGraphics), Object, (Object,), fileurl(path))
      doc == C_NULL && return nothing
      try
        found = pdf_box(doc, n)
        found === nothing && return nothing
        page, w, h = found
        tall = max(1, round(Int, wide * h / w))
        pixels = clear ? zeros(UInt8, 4 * Int(wide) * tall) : Vector{UInt8}(undef, 4 * Int(wide) * tall)
        colours = ccall((:CGColorSpaceCreateDeviceRGB, CoreGraphics), Object, ())
        paper = GC.@preserve pixels ccall((:CGBitmapContextCreate, CoreGraphics), Object,
                                          (Ptr{Cvoid}, Csize_t, Csize_t, Csize_t, Csize_t, Object, UInt32),
                                          pointer(pixels), wide, tall, 8, 4 * Int(wide), colours, UInt32(2 | 8192))
        release(colours)
        paper == C_NULL && return nothing
        try
          GC.@preserve pixels begin
            if !clear
              ccall((:CGContextSetRGBFillColor, CoreGraphics), Cvoid, (Object, Float64, Float64, Float64, Float64), paper, 1.0, 1.0, 1.0, 1.0)
              ccall((:CGContextFillRect, CoreGraphics), Cvoid, (Object, Rect), paper, (0.0, 0.0, Float64(wide), Float64(tall)))
            end
            ccall((:CGContextScaleCTM, CoreGraphics), Cvoid, (Object, Float64, Float64), paper, wide / w, wide / w)
            place = ccall((:CGPDFPageGetDrawingTransform, CoreGraphics), NTuple{6,Float64}, (Object, Int32, Rect, Int32, Bool),
                          page, 1, (0.0, 0.0, w, h), 0, true)
            ccall((:CGContextConcatCTM, CoreGraphics), Cvoid, (Object, NTuple{6,Float64}), paper, place)
            ccall((:CGContextDrawPDFPage, CoreGraphics), Cvoid, (Object, Object), paper, page)
          end
        finally
          release(paper)
        end
        (pixels, Int(wide), tall, nothing)
      finally
        release(doc)
      end
    end
  catch
    nothing
  end
end

pic_worker!() = begin
  try
    while true
      job = lock(PIC_LOCK) do
        if isempty(PIC_QUEUE)
          PIC_ACTIVE[] = max(0, PIC_ACTIVE[] - 1)
          return nothing
        end
        popfirst!(PIC_QUEUE)
      end
      job === nothing && return
      res = try
        if job.kind === :pdf
          raster_pdf_page_bgra(job.path, job.arg2, job.arg1; clear=job.flag)
        else
          decoder = PIC_DECODER[]
          if decoder !== nothing
            Base.invokelatest(decoder, job.path, job.arg1, job.flag)
          else
            decode_imageio_bgra(job.path, job.arg1; is_mac=job.flag)
          end
        end
      catch
        nothing
      end
      valid::PicDecodeResult = res isa Tuple && length(res) == 4 && res[1] isa Vector{UInt8} && res[2] isa Int && res[3] isa Int ?
        (res[1]::Vector{UInt8}, res[2]::Int, res[3]::Int, res[4] === nothing ? nothing : (Float64(res[4][1]), Float64(res[4][2]))) : nothing
      lock(PIC_LOCK) do
        push!(PIC_READY, (job.key, job.path, job.mt, valid))
      end
      wake_pictures!()
    end
  catch
    lock(PIC_LOCK) do
      PIC_ACTIVE[] = max(0, PIC_ACTIVE[] - 1)
    end
  end
  nothing
end

enqueue_pic_job!(job::PicJob) = begin
  spawn = false
  lock(PIC_LOCK) do
    job.key in PIC_INFLIGHT && return
    push!(PIC_INFLIGHT, job.key)
    push!(PIC_QUEUE, job)
    if PIC_ACTIVE[] < PIC_MAX_WORKERS
      PIC_ACTIVE[] += 1
      spawn = true
    end
  end
  spawn && working!(Threads.@spawn pic_worker!())
  nothing
end

enqueue_picture!(key::String, path::String, mt::Float64, side::Int, is_mac::Bool) =
  enqueue_pic_job!(PicJob(:image, key, path, mt, side, 0, is_mac))

"""
Non-blocking PDF page lookup for thread 1. Returns:
- `(:ready, key::String)` when already rasterized in UI.jl's image cache
- `(:loading, nothing)` while rasterizing off-thread
- `(:none, "")` when the file is missing, nothing here reads PDF files, the width is invalid, or the page is known unrenderable
"""
pdf_page_async(path::AbstractString, n::Integer, wide::Integer; clear::Bool=false) = begin
  (reads_pdfs() && wide > 0 && isfile(path)) || return (:none, "")
  p = String(abspath(path))
  key = clear ? stamp("pdf", p, n, wide, :clear) : stamp("pdf", p, n, wide)
  if has_image(key)
    touch_picture!(key)
    return (:ready, key)
  end
  key in none && return (:none, "")
  mt = mtime(p)
  enqueue_pic_job!(PicJob(:pdf, key, p, mt, Int(wide), Int(n), clear))
  (:loading, nothing)
end

"""
Non-blocking picture lookup for thread 1. Returns:
- `(:ready, key::String)` when already decoded in UI.jl's image cache
- `(:loading, dims::Union{Nothing,NTuple{2,Int}})` while decoding off-thread
- `(:sync, "")` when caller should fall back to synchronous `picture_key(path)`, as for `.svg`
- `(:none, "")` when the file is missing or known undecodable
"""
picture_async(path::AbstractString; side::Integer=1600) = begin
  p = String(abspath(path))
  isfile(p) || return (:none, "")
  ext = lowercase(splitext(p)[2])
  ext == ".svg" && return (:sync, "")
  mt = mtime(p)
  is_mac = !(ext in RASTER_EXTS)
  key = picture_async_key(p, is_mac, side)
  if has_image(key)
    touch_picture!(key)
    return (:ready, key)
  end
  prev_fail = get(PIC_FAILED, p, -1.0)
  if prev_fail == mt
    return (:none, "")
  elseif prev_fail >= 0.0
    delete!(PIC_FAILED, p)
    delete!(none, key)
  end
  key in none && return (:none, "")
  dims = cached_header_size(p, mt)
  enqueue_picture!(key, p, mt, Int(side), is_mac)
  (:loading, dims)
end

"""
What `thumbnail` gives for Windows and Linux, made on another thread, so that
the window doesn't wait for a big photo. It gives what `picture_async` gives,
but no size while the picture is on its way.
"""
thumbnail_async(path::AbstractString, side::Integer) = begin
  p = String(abspath(path))
  (isfile(p) && has_small(p)) || return (:none, "")
  key = stamp("thumbnail", p, side)
  has_image(key) && (touch_picture!(key); return (:ready, key))
  key in none && return (:none, "")
  enqueue_picture!(key, p, mtime(p), Int(side), true)
  (:loading, nothing)
end

"True while any image decode is queued, in progress, or awaiting thread-1 registration."
pictures_busy() = lock(() -> !isempty(PIC_INFLIGHT) || !isempty(PIC_READY), PIC_LOCK)

mark_picture_failed!(key::String, path::String, mt::Float64, not_pictures) = begin
  length(none) >= 10_000 && empty!(none)
  push!(none, key)
  startswith(key, "pdf:") && return nothing
  length(PIC_FAILED) >= 1024 && empty!(PIC_FAILED)
  PIC_FAILED[path] = mt
  if not_pictures !== nothing
    length(not_pictures) > 1024 && empty!(not_pictures)
    not_pictures[path] = mt
  end
  nothing
end

"Drain completed off-thread image decodes on thread 1 within `budget` seconds (always processing at least one)."
pictures_tick!(e; budget::Float64=0.004, not_pictures=nothing) = begin
  t0 = time()
  processed = 0
  while true
    item = lock(PIC_LOCK) do
      isempty(PIC_READY) ? nothing : popfirst!(PIC_READY)
    end
    item === nothing && break
    key, path, mt, res = item
    if res !== nothing
      pixels, w, h, nat = res
      made = try
        register_bgra!(key, pixels, w, h)
      catch
        nothing
      end
      if made !== nothing
        if nat !== nothing
          length(sizes) >= 10_000 && empty!(sizes)
          sizes[key] = nat
        end
        delete!(PIC_FAILED, path)
        delete!(none, key)
        not_pictures === nothing || delete!(not_pictures, path)
      else
        mark_picture_failed!(key, path, mt, not_pictures)
      end
    else
      mark_picture_failed!(key, path, mt, not_pictures)
    end
    lock(PIC_LOCK) do
      delete!(PIC_INFLIGHT, key)
    end
    processed += 1
    (time() - t0 >= budget) && break
  end
  if processed > 0
    PICTURES_EPOCH[] += 1
    delete!(e.flows, (:rich_layout, e.buf.path))
    redraw_in!(e, 0)
  end
  pictures_busy() && redraw_in!(e, 0.02)
  processed
end

"""
Forget the picture that's kept under `key`, so that its memory is free. A
view that makes a picture for each of thousands of files, like a grid of
photos, forgets the ones that it hasn't shown for a while.
"""
forget_picture(key::AbstractString) = begin
  k = String(key)
  hit = pop!(PICTURE_LRU, k, nothing)
  hit === nothing || (PICTURE_BYTES[] = max(0, PICTURE_BYTES[] - hit[2]))
  forget_image!(k)
end

"Let go of every picture that was read from one of `files`, whole paths"
forget_pictures!(files) = begin
  # The key of a picture is the path of its file, or it has the path between two colons: see `stamp`
  foreach(forget_picture, files)
  foreach(k -> any(f -> occursin(string(':', f, ':'), k), files) && forget_picture(k), collect(keys(PICTURE_LRU)))
end

"""
Where the photo in the file at `path` was taken, as a latitude and a
longitude, or nothing when the file doesn't say. A camera or a phone writes
it into the file. macOS reads only the start of the file to find it.
"""
photo_place(path::AbstractString) = begin
  Sys.isapple() || return nothing
  try
    with_pool() do
      source = ccall((:CGImageSourceCreateWithURL, ImageIO), Object, (Object, Object), fileurl(path), C_NULL)
      source == C_NULL && return nothing
      facts = ccall((:CGImageSourceCopyPropertiesAtIndex, ImageIO), Object, (Object, Csize_t, Object), source, 0, C_NULL)
      release(source)
      facts == C_NULL && return nothing
      # macOS's dictionary is one of Objective-C's too
      gps = msg(facts, "objectForKey:", nsstring("{GPS}"))
      number(key) = (v = gps == C_NULL ? C_NULL : msg(gps, "objectForKey:", nsstring(key)); v == C_NULL ? nothing : ccall((:objc_msgSend, libobjc), Float64, (Object, Object), v, sel("doubleValue")))
      side(key) = (v = gps == C_NULL ? C_NULL : msg(gps, "objectForKey:", nsstring(key)); v == C_NULL ? "" : jstring(msg(v, "description")))
      lat, lon = number("Latitude"), number("Longitude")
      found = (lat === nothing || lon === nothing || (lat == 0 && lon == 0)) ? nothing :
              (side("LatitudeRef") == "S" ? -lat : lat, side("LongitudeRef") == "W" ? -lon : lon)
      release(facts)
      found
    end
  catch
    nothing
  end
end
