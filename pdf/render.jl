# Retina tiled PDF page renderer, bounded LRU tile/thumbnail cache, and live
# Skia overlay engine for Ladder's PDF editor.
#
# Base PDF pages are rasterized at Retina resolution via CoreGraphics
# (`files/pictures.jl` `pdf_part` / `pdf_page`) into bounded LRU-cached Skia
# images, with live Skia canvas transforms for unsaved in-memory rotations and
# crop boxes. Interactive form fields, all 17 annotation kinds, pending text
# edits, pending redactions, search hits, text selections, draft previews, and
# resize handles are rendered directly on top via Skia.

@use Skia
@use "github.com/jkroso/UI.jl" skia_font has_image image_source
@use "../files/pictures" => Pictures
@use "./document" => PDFDoc

export TileCache, clear_cache!, invalidate_cache!, invalidate_page!, invalidate_path!,
       render_page_bitmap!, thumbnail_key, draw_page_base!,
       parse_hex_color, resize_handle_positions, hit_resize_handle, selection_frame,
       draw_page_overlays!, render_page_offscreen

const TILE_SIZE = 1024
const HANDLE_HALF = 3.5
# How far the selection frame sits outside the selected object, so no handle covers it.
const HANDLE_GAP = HANDLE_HALF + 1.5

const LINEAR_SAMPLING = Skia.sk_sampling_options_t(
  0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
  Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_NONE
)

# ---------------------------------------------------------------------------
# Color & Paint Helpers
# ---------------------------------------------------------------------------

@inline function _argb(r::Real, g::Real, b::Real, a::Real=1.0)::UInt32
  ar = round(UInt8, clamp(Float64(a), 0.0, 1.0) * 255.0)
  rr = round(UInt8, clamp(Float64(r), 0.0, 1.0) * 255.0)
  gg = round(UInt8, clamp(Float64(g), 0.0, 1.0) * 255.0)
  bb = round(UInt8, clamp(Float64(b), 0.0, 1.0) * 255.0)
  (UInt32(ar) << 24) | (UInt32(rr) << 16) | (UInt32(gg) << 8) | UInt32(bb)
end

@inline function _hex_nibble(c::Char)::Int
  if '0' <= c <= '9'
    Int(c) - Int('0')
  elseif 'a' <= c <= 'f'
    Int(c) - Int('a') + 10
  elseif 'A' <= c <= 'F'
    Int(c) - Int('A') + 10
  else
    -1
  end
end

@inline function _hex_byte(s::AbstractString, i::Int)::Int
  hi = _hex_nibble(s[i])
  lo = _hex_nibble(s[i + 1])
  (hi < 0 || lo < 0) ? -1 : (hi << 4) | lo
end

"""
Parse a CSS hex color string (`#rgb`, `#rgba`, `#rrggbb`, or `#rrggbbaa`, with
or without leading `#`) into a Skia ARGB `UInt32`, multiplying its alpha by
`alpha ∈ [0, 1]`. Gracefully falls back to black on empty or malformed input.
"""
function parse_hex_color(hex::AbstractString, alpha::Real=1.0)::UInt32
  s = strip(String(hex))
  if startswith(s, '#')
    s = s[2:end]
  end
  r, g, b, base_a = 0, 0, 0, 255
  if isascii(s)
    n = length(s)
    if n == 3 || n == 4
      rn = _hex_nibble(s[1])
      gn = _hex_nibble(s[2])
      bn = _hex_nibble(s[3])
      an = n == 4 ? _hex_nibble(s[4]) : 15
      if rn >= 0 && gn >= 0 && bn >= 0 && an >= 0
        r, g, b, base_a = rn * 17, gn * 17, bn * 17, an * 17
      end
    elseif n == 6 || n == 8
      rb = _hex_byte(s, 1)
      gb = _hex_byte(s, 3)
      bb = _hex_byte(s, 5)
      ab = n == 8 ? _hex_byte(s, 7) : 255
      if rb >= 0 && gb >= 0 && bb >= 0 && ab >= 0
        r, g, b, base_a = rb, gb, bb, ab
      end
    end
  end
  af = clamp(Float64(alpha), 0.0, 1.0)
  a_out = round(UInt8, (base_a / 255.0) * af * 255.0)
  (UInt32(a_out) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
end

function _fill_paint(color_argb::UInt32; blend_mode=nothing)
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, color_argb)
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
  blend_mode === nothing || Skia.sk_paint_set_blend_mode(paint, blend_mode)
  paint
end

function _stroke_paint(color_argb::UInt32, width::Real;
                       dashed::Bool=false,
                       dash_pattern::NTuple{2,Float32}=(4f0, 3f0),
                       cap=Skia.SK_STROKE_CAP_ROUND,
                       join=Skia.SK_STROKE_JOIN_ROUND)
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, color_argb)
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
  Skia.sk_paint_set_stroke_width(paint, Float32(max(0.5, width)))
  Skia.sk_paint_set_stroke_cap(paint, cap)
  Skia.sk_paint_set_stroke_join(paint, join)
  if dashed
    dashes = Float32[dash_pattern[1], dash_pattern[2]]
    eff = Skia.sk_path_effect_create_dash(dashes, Cint(2), 0f0)
    Skia.sk_paint_set_path_effect(paint, eff)
    Skia.sk_path_effect_unref(eff)
  end
  paint
end

@inline _sk_rect(x::Real, y::Real, w::Real, h::Real) =
  Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))

function _draw_image_rect(ctx, img::Ptr, from::NTuple{4,<:Real}, to::NTuple{4,<:Real}; alpha::Real=1.0)
  img == C_NULL && return
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  if alpha < 1.0
    Skia.sk_paint_set_color(paint, _argb(1.0, 1.0, 1.0, alpha))
  end
  src = _sk_rect(from[1], from[2], from[3], from[4])
  dst = _sk_rect(to[1], to[2], to[3], to[4])
  Skia.sk_canvas_draw_image_rect(ctx, img, src, dst, Ref(LINEAR_SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_FAST)
  Skia.sk_paint_delete(paint)
end

# ---------------------------------------------------------------------------
# Bounded LRU Tile & Thumbnail Cache
# ---------------------------------------------------------------------------

"Bounded LRU cache of Retina Skia page tiles, sidebar thumbnail keys, fast page previews, and decoded annotation images."
mutable struct TileCache
  tiles::Dict{Any,Tuple{Int,Ptr{Cvoid}}}
  thumbs::Dict{Any,Tuple{Int,String}}
  previews::Dict{Any,Tuple{Int,String}}
  loaded_images::Dict{String,Ptr{Cvoid}}
  loaded_image_mtimes::Dict{String,Float64}
  loaded_image_ticks::Dict{String,Int}
  max_tiles::Int
  max_thumbs::Int
  max_previews::Int
  max_images::Int
  tick::Int
  scratch::Vector{UInt32}
end

function _finalize_tile_cache!(cache::TileCache)
  for (_, ptr) in values(cache.tiles)
    ptr == C_NULL || Skia.sk_image_unref(ptr)
  end
  empty!(cache.tiles)
  for ptr in values(cache.loaded_images)
    ptr == C_NULL || Skia.sk_image_unref(ptr)
  end
  empty!(cache.loaded_images)
  empty!(cache.loaded_image_mtimes)
  empty!(cache.loaded_image_ticks)
  for (_, pic_key) in values(cache.thumbs)
    Pictures.forget_picture(pic_key)
  end
  empty!(cache.thumbs)
  for (_, pic_key) in values(cache.previews)
    Pictures.forget_picture(pic_key)
  end
  empty!(cache.previews)
  empty!(cache.scratch)
  nothing
end

function TileCache(; max_tiles::Int=32, max_thumbs::Int=64, max_previews::Int=8, max_images::Int=32)
  c = TileCache(
    Dict{Any,Tuple{Int,Ptr{Cvoid}}}(),
    Dict{Any,Tuple{Int,String}}(),
    Dict{Any,Tuple{Int,String}}(),
    Dict{String,Ptr{Cvoid}}(),
    Dict{String,Float64}(),
    Dict{String,Int}(),
    max(1, max_tiles),
    max(1, max_thumbs),
    max(1, max_previews),
    max(1, max_images),
    0,
    UInt32[]
  )
  finalizer(_finalize_tile_cache!, c)
  c
end

TileCache(max_tiles::Int, max_thumbs::Int=64, max_images::Int=32) =
  TileCache(; max_tiles=max_tiles, max_thumbs=max_thumbs, max_images=max_images)

"Release all cached Skia tile images, loaded annotation images, fast previews, and sidebar thumbnails."
function clear_cache!(cache::TileCache)
  for (_, ptr) in values(cache.tiles)
    ptr == C_NULL || Skia.sk_image_unref(ptr)
  end
  empty!(cache.tiles)
  for (_, pic_key) in values(cache.thumbs)
    Pictures.forget_picture(pic_key)
  end
  empty!(cache.thumbs)
  for (_, pic_key) in values(cache.previews)
    Pictures.forget_picture(pic_key)
  end
  empty!(cache.previews)
  for ptr in values(cache.loaded_images)
    ptr == C_NULL || Skia.sk_image_unref(ptr)
  end
  empty!(cache.loaded_images)
  empty!(cache.loaded_image_mtimes)
  empty!(cache.loaded_image_ticks)
  empty!(cache.scratch)
  sizehint!(cache.scratch, 0)
  nothing
end

"Evict cached tiles and thumbnails for a specific `(path, source_index)` page."
function invalidate_page!(cache::TileCache, path::AbstractString, source_index::Integer)
  ap = abspath(String(path))
  idx = Int(source_index)
  drop_tiles = Any[]
  for (k, (_, ptr)) in cache.tiles
    if k isa Tuple && length(k) >= 2 && k[1] == ap && k[2] == idx
      ptr == C_NULL || Skia.sk_image_unref(ptr)
      push!(drop_tiles, k)
    end
  end
  for k in drop_tiles
    delete!(cache.tiles, k)
  end

  for bucket in (cache.thumbs, cache.previews)
    drop = Any[]
    for (k, (_, pic_key)) in bucket
      if k isa Tuple && length(k) >= 2 && k[1] == ap && k[2] == idx
        Pictures.forget_picture(pic_key)
        push!(drop, k)
      end
    end
    for k in drop
      delete!(bucket, k)
    end
  end
  nothing
end

"Evict all cached tiles and thumbnails associated with `path`."
function invalidate_path!(cache::TileCache, path::AbstractString)
  ap = abspath(String(path))
  drop_tiles = Any[]
  for (k, (_, ptr)) in cache.tiles
    if k isa Tuple && !isempty(k) && k[1] == ap
      ptr == C_NULL || Skia.sk_image_unref(ptr)
      push!(drop_tiles, k)
    end
  end
  for k in drop_tiles
    delete!(cache.tiles, k)
  end

  for bucket in (cache.thumbs, cache.previews)
    drop = Any[]
    for (k, (_, pic_key)) in bucket
      if k isa Tuple && !isempty(k) && k[1] == ap
        Pictures.forget_picture(pic_key)
        push!(drop, k)
      end
    end
    for k in drop
      delete!(bucket, k)
    end
  end
  nothing
end

invalidate_cache!(cache::TileCache) = clear_cache!(cache)
invalidate_cache!(cache::TileCache, path::AbstractString) = invalidate_path!(cache, path)
invalidate_cache!(cache::TileCache, path::AbstractString, source_index::Integer) = invalidate_page!(cache, path, source_index)

function _evict_tiles!(cache::TileCache, protect_key=nothing)
  while length(cache.tiles) > cache.max_tiles
    oldest_key = nothing
    oldest_tick = typemax(Int)
    for (k, (t, _)) in cache.tiles
      k == protect_key && continue
      if t < oldest_tick
        oldest_tick = t
        oldest_key = k
      end
    end
    oldest_key === nothing && break
    _, ptr = pop!(cache.tiles, oldest_key)
    ptr == C_NULL || Skia.sk_image_unref(ptr)
  end
end

function _evict_pic_bucket!(bucket::Dict{Any,Tuple{Int,String}}, limit::Int, protect_key=nothing)
  while length(bucket) > limit
    oldest_key = nothing
    oldest_tick = typemax(Int)
    for (k, (t, _)) in bucket
      k == protect_key && continue
      if t < oldest_tick
        oldest_tick = t
        oldest_key = k
      end
    end
    oldest_key === nothing && break
    _, pic_key = pop!(bucket, oldest_key)
    Pictures.forget_picture(pic_key)
  end
end

_evict_thumbs!(cache::TileCache, protect_key=nothing) =
  _evict_pic_bucket!(cache.thumbs, cache.max_thumbs, protect_key)

_evict_previews!(cache::TileCache, protect_key=nothing) =
  _evict_pic_bucket!(cache.previews, cache.max_previews, protect_key)

function _evict_images!(cache::TileCache, protect_key=nothing)
  while length(cache.loaded_images) > cache.max_images
    oldest_key = nothing
    oldest_tick = typemax(Int)
    for k in keys(cache.loaded_images)
      k == protect_key && continue
      t = get(cache.loaded_image_ticks, k, 0)
      if t < oldest_tick
        oldest_tick = t
        oldest_key = k
      end
    end
    oldest_key === nothing && break
    ptr = pop!(cache.loaded_images, oldest_key)
    delete!(cache.loaded_image_mtimes, oldest_key)
    delete!(cache.loaded_image_ticks, oldest_key)
    ptr == C_NULL || Skia.sk_image_unref(ptr)
  end
end

function _load_annotation_image!(cache::Union{Nothing,TileCache}, image_path::AbstractString)::Tuple{Ptr{Cvoid},Bool}
  isempty(image_path) && return (C_NULL, false)
  ap = abspath(String(image_path))
  isfile(ap) || return (C_NULL, false)
  mt = mtime(ap)
  if cache !== nothing
    existing = get(cache.loaded_images, ap, C_NULL)
    if existing != C_NULL && get(cache.loaded_image_mtimes, ap, -1.0) == mt
      cache.tick += 1
      cache.loaded_image_ticks[ap] = cache.tick
      return (existing, false)
    elseif existing != C_NULL
      Skia.sk_image_unref(existing)
      delete!(cache.loaded_images, ap)
      delete!(cache.loaded_image_mtimes, ap)
      delete!(cache.loaded_image_ticks, ap)
    end
  end
  bytes = try
    read(ap)
  catch
    UInt8[]
  end
  isempty(bytes) && return (C_NULL, false)
  img = GC.@preserve bytes begin
    data = Skia.sk_data_new_with_copy(pointer(bytes), UInt64(length(bytes)))
    if data == C_NULL
      C_NULL
    else
      im = Skia.sk_image_new_from_encoded(data)
      Skia.sk_data_unref(data)
      im
    end
  end
  img == C_NULL && return (C_NULL, false)
  if cache !== nothing
    cache.tick += 1
    cache.loaded_images[ap] = img
    cache.loaded_image_mtimes[ap] = mt
    cache.loaded_image_ticks[ap] = cache.tick
    _evict_images!(cache, ap)
    return (img, false)
  end
  (img, true)
end

# ---------------------------------------------------------------------------
# Retina Tile & Thumbnail Rendering
# ---------------------------------------------------------------------------

@inline _quantize_k(k::Real)::Float64 = max(1.0 / 64.0, round(Float64(k) * 64.0) / 64.0)

"""
Render (or retrieve from `cache`) a Retina Skia image tile of page `source_index`
in `path` at `k` pixels per PDF point, covering `(tx, ty, tw, th)` in on-disk
displayed pixel coordinates. Returns a `Ptr{Cvoid}` (`Skia.sk_image_t`) owned by
`cache`, or `C_NULL` if rendering fails.
"""
function render_page_bitmap!(cache::TileCache, path::AbstractString, source_index::Integer,
                             k::Real, tx::Integer, ty::Integer, tw::Integer, th::Integer)::Ptr{Cvoid}
  (tw > 0 && th > 0 && k > 0 && source_index > 0) || return C_NULL
  ap = abspath(String(path))
  isfile(ap) || return C_NULL
  qk = _quantize_k(k)
  mt = mtime(ap)
  key = (ap, Int(source_index), mt, qk, Int(tx), Int(ty), Int(tw), Int(th))

  hit = get(cache.tiles, key, nothing)
  if hit !== nothing
    _, ptr = hit
    cache.tick += 1
    cache.tiles[key] = (cache.tick, ptr)
    return ptr
  end

  need = Int(tw) * Int(th)
  length(cache.scratch) < need && resize!(cache.scratch, need)
  pixels = cache.scratch
  Pictures.pdf_part_into!(pixels, ap, Int(source_index), qk, Int(tx), Int(ty), Int(tw), Int(th)) || return C_NULL

  info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL,
    Int32(tw), Int32(th)
  ))
  img = GC.@preserve info pixels begin
    data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4 * need))
    if data == C_NULL
      C_NULL
    else
      im = Skia.sk_image_new_raster_data(info, data, Csize_t(4 * Int(tw)))
      Skia.sk_data_unref(data)
      im
    end
  end
  img == C_NULL && return C_NULL

  cache.tick += 1
  cache.tiles[key] = (cache.tick, img)
  _evict_tiles!(cache, key)
  img
end

"""
Return a cached `files/pictures.jl` image key for sidebar thumbnails of
`doc.pages[page_idx]`, or `nothing` for blank/missing pages. Evicts least
recently used thumbnails via `Pictures.forget_picture` when exceeding
`cache.max_thumbs`.
"""
function thumbnail_key(cache::TileCache, doc::PDFDoc.Document, page_idx::Integer;
                       wide::Int=220, preview::Bool=wide > 512)::Union{Nothing,String}
  (1 <= page_idx <= length(doc.pages) && wide > 0) || return nothing
  page_info = doc.pages[page_idx]
  (page_info.blank || page_info.source_index <= 0) && return nothing
  src_path = isempty(page_info.source_path) ? doc.path : page_info.source_path
  (isempty(src_path) || !isfile(src_path)) && return nothing

  bucket = preview ? cache.previews : cache.thumbs
  ap = abspath(src_path)
  mt = mtime(ap)
  key = (ap, Int(page_info.source_index), Int(wide), mt)
  hit = get(bucket, key, nothing)
  if hit !== nothing
    _, pic_key = hit
    if has_image(pic_key)
      cache.tick += 1
      bucket[key] = (cache.tick, pic_key)
      return pic_key
    else
      delete!(bucket, key)
    end
  end

  pic_key = Pictures.pdf_page(ap, Int(page_info.source_index), Int(wide))
  pic_key === nothing && return nothing
  cache.tick += 1
  bucket[key] = (cache.tick, pic_key)
  preview ? _evict_previews!(cache, key) : _evict_thumbs!(cache, key)
  pic_key
end

# On-disk cropBox and rotation for `source_index` in `path`, matching `Pictures.pdf_part`.
function _disk_page_geometry(path::AbstractString, source_index::Integer)
  Sys.isapple() || return nothing
  pdf_doc = Pictures.pdf(path)
  pdf_doc == C_NULL && return nothing
  page = ccall((:CGPDFDocumentGetPage, Pictures.CoreGraphics), Ptr{Cvoid},
               (Ptr{Cvoid}, Csize_t), pdf_doc, Csize_t(source_index))
  page == C_NULL && return nothing
  bx, by, bw, bh = ccall((:CGPDFPageGetBoxRect, Pictures.CoreGraphics),
                         NTuple{4,Float64}, (Ptr{Cvoid}, Int32), page, Int32(1))
  (bw > 0 && bh > 0) || return nothing
  rot = PDFDoc.normalize_rotation(Int(ccall((:CGPDFPageGetRotationAngle, Pictures.CoreGraphics),
                                            Int32, (Ptr{Cvoid},), page)))
  disk_box = PDFDoc.Rect(bx, by, bw, bh)
  dw, dh = (rot == 90 || rot == 270) ? (bh, bw) : (bw, bh)
  (disk_box, rot, dw, dh)
end

function _box_rot_pdf_to_view(box::PDFDoc.Rect, rot::Int, x::Real, y::Real)::NTuple{2,Float64}
  lx = Float64(x) - box.x
  ly = Float64(y) - box.y
  bw, bh = box.w, box.h
  if rot == 0
    (lx, bh - ly)
  elseif rot == 90
    (ly, lx)
  elseif rot == 180
    (bw - lx, ly)
  else
    (bh - ly, bw - lx)
  end
end

function _box_rot_view_to_pdf(box::PDFDoc.Rect, rot::Int, vx::Real, vy::Real)::NTuple{2,Float64}
  fvx, fvy = Float64(vx), Float64(vy)
  bw, bh = box.w, box.h
  lx, ly = if rot == 0
    (fvx, bh - fvy)
  elseif rot == 90
    (fvy, fvx)
  elseif rot == 180
    (bw - fvx, fvy)
  else
    (bw - fvy, bh - fvx)
  end
  (box.x + lx, box.y + ly)
end

function _draw_paper_shadow!(ctx, x::Float64, y::Float64, w::Float64, h::Float64)
  paint = _fill_paint(_argb(0.0, 0.0, 0.0, 0.18))
  blur = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, 5f0, true)
  Skia.sk_paint_set_maskfilter(paint, blur)
  Skia.sk_canvas_draw_rect(ctx, _sk_rect(x, y + 2.0, w, h), paint)
  Skia.sk_maskfilter_unref(blur)
  Skia.sk_paint_delete(paint)
end

"""
Draw page `page_idx` of `doc` onto Skia canvas `ctx` at `(ox, oy)` with CSS
scale `scale` (px per PDF pt) and device pixel ratio `dpr`, clipped to
`clip_rect = (cx, cy, cw, ch)`. Draws drop shadow, white paper, Retina tiles
(applying live delta rotation & crop-box transforms when modified in memory),
and crisp 1px paper border. Returns `true` if the page intersected `clip_rect`.
"""
function draw_page_base!(ctx, cache::TileCache, doc::PDFDoc.Document, page_idx::Integer,
                         ox::Real, oy::Real, scale::Real, dpr::Real,
                         clip_rect::NTuple{4,<:Real};
                         draw_shadow::Bool=true,
                         draw_border::Bool=true,
                         fast_preview::Bool=false)::Bool
  (1 <= page_idx <= length(doc.pages) && scale > 0 && dpr > 0) || return false
  page_info = doc.pages[page_idx]
  vw, vh = PDFDoc.display_size(page_info)
  (vw > 0 && vh > 0) || return false

  px0 = Float64(ox)
  py0 = Float64(oy)
  sc = Float64(scale)
  dp = Float64(dpr)
  pw_px = vw * sc
  ph_px = vh * sc

  cx, cy, cw, ch = Float64(clip_rect[1]), Float64(clip_rect[2]), Float64(clip_rect[3]), Float64(clip_rect[4])
  (cw <= 0.0 || ch <= 0.0) && return false
  margin = draw_shadow ? 18.0 : 1.0
  if px0 + pw_px + margin < cx || py0 + ph_px + margin < cy ||
     px0 - margin > cx + cw || py0 - margin > cy + ch
    return false
  end

  if draw_shadow
    _draw_paper_shadow!(ctx, px0, py0, pw_px, ph_px)
  end

  # Crisp white paper fill
  paper_paint = _fill_paint(0xFFFFFFFF)
  Skia.sk_canvas_draw_rect(ctx, _sk_rect(px0, py0, pw_px, ph_px), paper_paint)
  Skia.sk_paint_delete(paper_paint)

  if !page_info.blank && page_info.source_index > 0
    src_path = isempty(page_info.source_path) ? doc.path : page_info.source_path
    if !isempty(src_path) && isfile(src_path)
      geom = _disk_page_geometry(src_path, page_info.source_index)
      if geom !== nothing
        disk_box, disk_rot, dw, dh = geom
        target_box = page_info.crop_box === nothing ? disk_box : PDFDoc.normalize_rect(page_info.crop_box)
        target_rot = PDFDoc.normalize_rotation(page_info.rotation)
        delta_rot = mod(target_rot - disk_rot, 360)

        # Intersect page canvas rect with viewport clip_rect
        ix0 = max(px0, cx)
        iy0 = max(py0, cy)
        ix1 = min(px0 + pw_px, cx + cw)
        iy1 = min(py0 + ph_px, cy + ch)

        if ix1 > ix0 && iy1 > iy0
          # Visible subrect in target view points
          vx0 = clamp((ix0 - px0) / sc, 0.0, vw)
          vy0 = clamp((iy0 - py0) / sc, 0.0, vh)
          vx1 = clamp((ix1 - px0) / sc, 0.0, vw)
          vy1 = clamp((iy1 - py0) / sc, 0.0, vh)

          # Map visible corners target-view -> unrotated PDF -> on-disk view points
          # Using `target_box` preserves non-zero MediaBox origins when `crop_box === nothing`.
          dx_min, dy_min = Inf, Inf
          dx_max, dy_max = -Inf, -Inf
          for (tvx, tvy) in ((vx0, vy0), (vx1, vy0), (vx1, vy1), (vx0, vy1))
            ux, uy = _box_rot_view_to_pdf(target_box, target_rot, tvx, tvy)
            ddx, ddy = _box_rot_pdf_to_view(disk_box, disk_rot, ux, uy)
            dx_min = min(dx_min, ddx)
            dy_min = min(dy_min, ddy)
            dx_max = max(dx_max, ddx)
            dy_max = max(dy_max, ddy)
          end
          dx_min = clamp(dx_min, 0.0, dw)
          dy_min = clamp(dy_min, 0.0, dh)
          dx_max = clamp(dx_max, 0.0, dw)
          dy_max = clamp(dy_max, 0.0, dh)

          if dx_max > dx_min && dy_max > dy_min
            # Where on-disk (0, 0) lands in target view points
            p0_pdf_x, p0_pdf_y = _box_rot_view_to_pdf(disk_box, disk_rot, 0.0, 0.0)
            p0_vx, p0_vy = _box_rot_pdf_to_view(target_box, target_rot, p0_pdf_x, p0_pdf_y)

            Skia.sk_canvas_save(ctx)
            Skia.sk_canvas_clip_rect_with_operation(ctx, _sk_rect(px0, py0, pw_px, ph_px),
                                                    Skia.SK_CLIP_OP_INTERSECT, true)
            Skia.sk_canvas_translate(ctx, Float32(px0 + p0_vx * sc), Float32(py0 + p0_vy * sc))
            if delta_rot != 0
              Skia.sk_canvas_rotate_radians(ctx, Float32(deg2rad(Float64(delta_rot))))
            end

            drew_fast = false
            if fast_preview
              pic_key = thumbnail_key(cache, doc, page_idx; wide=1200)
              if pic_key !== nothing && has_image(pic_key)
                src_img = image_source(pic_key)
                _draw_image_rect(ctx, src_img.raw,
                                 (0.0, 0.0, Float64(src_img.width), Float64(src_img.height)),
                                 (0.0, 0.0, dw * sc, dh * sc))
                drew_fast = true
              end
            end

            if !drew_fast
              qk = _quantize_k(sc * dp)
              full_w = max(1, ceil(Int, dw * qk))
              full_h = max(1, ceil(Int, dh * qk))

              px_min = clamp(floor(Int, dx_min * qk), 0, full_w - 1)
              py_min = clamp(floor(Int, dy_min * qk), 0, full_h - 1)
              px_max = clamp(ceil(Int, dx_max * qk), 1, full_w)
              py_max = clamp(ceil(Int, dy_max * qk), 1, full_h)

              c0 = px_min ÷ TILE_SIZE
              c1 = (px_max - 1) ÷ TILE_SIZE
              r0 = py_min ÷ TILE_SIZE
              r1 = (py_max - 1) ÷ TILE_SIZE

              for r in r0:r1, c in c0:c1
                tx = c * TILE_SIZE
                ty = r * TILE_SIZE
                tw = min(TILE_SIZE, full_w - tx)
                th = min(TILE_SIZE, full_h - ty)
                (tw > 0 && th > 0) || continue
                img = render_page_bitmap!(cache, src_path, page_info.source_index, qk, tx, ty, tw, th)
                img == C_NULL && continue
                dst_x = (tx / qk) * sc
                dst_y = (ty / qk) * sc
                dst_w = (tw / qk) * sc
                dst_h = (th / qk) * sc
                _draw_image_rect(ctx, img, (0.0, 0.0, Float64(tw), Float64(th)),
                                 (dst_x, dst_y, dst_w, dst_h))
              end
            end

            Skia.sk_canvas_restore(ctx)
          end
        end
      end
    end
  end

  if draw_border
    border_paint = _stroke_paint(_argb(0.0, 0.0, 0.0, 0.16), 1.0)
    Skia.sk_canvas_draw_rect(ctx, _sk_rect(px0 - 0.5, py0 - 0.5, pw_px + 1.0, ph_px + 1.0), border_paint)
    Skia.sk_paint_delete(border_paint)
  end

  true
end

# ---------------------------------------------------------------------------
# Font & Text Layout Helpers
# ---------------------------------------------------------------------------

function _resolve_font(font_name::AbstractString, px_size::Real; force_bold::Bool=false, force_italic::Bool=false)
  lower = lowercase(String(font_name))
  family = if occursin("courier", lower) || occursin("mono", lower) || occursin("menlo", lower)
    "Menlo"
  elseif occursin("times", lower) || occursin("serif", lower) || occursin("georgia", lower) || occursin("charter", lower)
    "Times"
  else
    "Helvetica"
  end
  is_bold = force_bold || occursin("bold", lower) || occursin("semibold", lower) || occursin("heavy", lower)
  is_italic = force_italic || occursin("italic", lower) || occursin("oblique", lower)
  subfamily = if is_bold && is_italic
    "Bold Italic"
  elseif is_bold
    "Bold"
  elseif is_italic
    "Italic"
  else
    ""
  end
  qsize = clamp(round(Float32(px_size) * 4f0) / 4f0, 4f0, 256f0)
  skia_font(family, qsize, subfamily).raw
end

function _measure_width(font_raw, text::AbstractString)::Float64
  isempty(text) && return 0.0
  s = String(text)
  GC.@preserve s Float64(Skia.sk_font_measure_text(
    font_raw, pointer(s), UInt64(ncodeunits(s)),
    Skia.SK_TEXT_ENCODING_UTF8, C_NULL, C_NULL
  ))
end

function _font_metrics(font_raw)::Skia.sk_font_metrics_t
  m = Ref{Skia.sk_font_metrics_t}()
  Skia.sk_font_get_metrics(font_raw, m)
  m[]
end

function _draw_text_line(ctx, text::AbstractString, x::Real, baseline_y::Real,
                         font_raw, color_argb::UInt32)
  isempty(text) && return
  s = String(text)
  blob = GC.@preserve s Skia.sk_textblob_make_from_text(pointer(s), Csize_t(ncodeunits(s)), font_raw, Skia.SK_TEXT_ENCODING_UTF8)
  blob == C_NULL && return
  paint = _fill_paint(color_argb)
  Skia.sk_canvas_draw_text_blob(ctx, blob, Float32(x), Float32(baseline_y), paint)
  Skia.sk_paint_delete(paint)
  Skia.sk_textblob_unref(blob)
end

function _wrap_lines(text::AbstractString, font_raw, max_width::Float64)::Vector{String}
  norm = replace(String(text), "\r\n" => "\n", '\r' => '\n')
  out = String[]
  for para in split(norm, '\n')
    if isempty(para)
      push!(out, "")
      continue
    end
    if max_width <= 0.0 || _measure_width(font_raw, para) <= max_width
      push!(out, String(para))
      continue
    end
    words = split(para, ' ')
    cur = ""
    for w in words
      cand = isempty(cur) ? String(w) : string(cur, " ", w)
      if !isempty(cur) && _measure_width(font_raw, cand) > max_width
        push!(out, cur)
        cur = String(w)
      else
        cur = cand
      end
    end
    push!(out, cur)
  end
  out
end

function _draw_text_in_rect(ctx, text::AbstractString,
                            rx::Float64, ry::Float64, rw::Float64, rh::Float64,
                            font_raw, color_argb::UInt32;
                            align::Symbol=:left,
                            multiline::Bool=false,
                            pad_x::Float64=3.0,
                            pad_y::Float64=2.0)
  (isempty(text) || rw <= 1.0 || rh <= 1.0) && return
  m = _font_metrics(font_raw)
  ascent = max(1.0, Float64(-m.ascent))
  descent = max(0.0, Float64(m.descent))
  leading = max(0.0, Float64(m.leading))
  line_h = max(1.0, (ascent + descent + leading) * 1.12)

  inner_w = max(1.0, rw - 2.0 * pad_x)
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_rect_with_operation(ctx, _sk_rect(rx, ry, rw, rh),
                                          Skia.SK_CLIP_OP_INTERSECT, true)

  if !multiline
    line = replace(String(text), "\r\n" => " ", '\r' => ' ', '\n' => ' ')
    tw = _measure_width(font_raw, line)
    tx = if align == :center
      rx + (rw - tw) * 0.5
    elseif align == :right
      rx + rw - pad_x - tw
    else
      rx + pad_x
    end
    baseline = ry + (rh + ascent - descent) * 0.5
    _draw_text_line(ctx, line, tx, baseline, font_raw, color_argb)
  else
    lines = _wrap_lines(text, font_raw, inner_w)
    baseline = ry + pad_y + ascent
    for line in lines
      baseline - ascent > ry + rh && break
      tw = _measure_width(font_raw, line)
      tx = if align == :center
        rx + (rw - tw) * 0.5
      elseif align == :right
        rx + rw - pad_x - tw
      else
        rx + pad_x
      end
      _draw_text_line(ctx, line, tx, baseline, font_raw, color_argb)
      baseline += line_h
    end
  end

  Skia.sk_canvas_restore(ctx)
end

# ---------------------------------------------------------------------------
# Vector Primitives (Checkmark, Cross, Chevron, Smooth Ink, Arrow)
# ---------------------------------------------------------------------------

function _draw_checkmark(ctx, rx::Float64, ry::Float64, rw::Float64, rh::Float64, color_argb::UInt32)
  side = min(rw, rh)
  side <= 1.0 && return
  cx = rx + rw * 0.5
  cy = ry + rh * 0.5
  s = side * 0.5
  path = Skia.sk_path_new()
  Skia.sk_path_move_to(path, Float32(cx - s * 0.62), Float32(cy + s * 0.04))
  Skia.sk_path_line_to(path, Float32(cx - s * 0.14), Float32(cy + s * 0.54))
  Skia.sk_path_line_to(path, Float32(cx + s * 0.66), Float32(cy - s * 0.50))
  paint = _stroke_paint(color_argb, max(1.6, side * 0.15))
  Skia.sk_canvas_draw_path(ctx, path, paint)
  Skia.sk_paint_delete(paint)
  Skia.sk_path_delete(path)
end

function _draw_cross(ctx, rx::Float64, ry::Float64, rw::Float64, rh::Float64, color_argb::UInt32)
  side = min(rw, rh)
  side <= 1.0 && return
  inset = side * 0.20
  x0, y0 = rx + inset, ry + inset
  x1, y1 = rx + rw - inset, ry + rh - inset
  paint = _stroke_paint(color_argb, max(1.6, side * 0.14))
  Skia.sk_canvas_draw_line(ctx, Float32(x0), Float32(y0), Float32(x1), Float32(y1), paint)
  Skia.sk_canvas_draw_line(ctx, Float32(x0), Float32(y1), Float32(x1), Float32(y0), paint)
  Skia.sk_paint_delete(paint)
end

function _draw_chevron_down(ctx, cx::Float64, cy::Float64, size::Float64, color_argb::UInt32)
  hs = size * 0.45
  vs = size * 0.25
  path = Skia.sk_path_new()
  Skia.sk_path_move_to(path, Float32(cx - hs), Float32(cy - vs))
  Skia.sk_path_line_to(path, Float32(cx), Float32(cy + vs))
  Skia.sk_path_line_to(path, Float32(cx + hs), Float32(cy - vs))
  paint = _stroke_paint(color_argb, max(1.2, size * 0.16))
  Skia.sk_canvas_draw_path(ctx, path, paint)
  Skia.sk_paint_delete(paint)
  Skia.sk_path_delete(path)
end

function _draw_smooth_stroke(ctx, pts::AbstractVector{NTuple{2,Float64}}, color_argb::UInt32, width::Float64)
  n = length(pts)
  n == 0 && return
  if n == 1
    paint = _fill_paint(color_argb)
    Skia.sk_canvas_draw_circle(ctx, Float32(pts[1][1]), Float32(pts[1][2]), Float32(max(0.8, width * 0.5)), paint)
    Skia.sk_paint_delete(paint)
    return
  end
  path = Skia.sk_path_new()
  Skia.sk_path_move_to(path, Float32(pts[1][1]), Float32(pts[1][2]))
  if n == 2
    Skia.sk_path_line_to(path, Float32(pts[2][1]), Float32(pts[2][2]))
  else
    for i in 2:(n - 1)
      mx = (pts[i][1] + pts[i + 1][1]) * 0.5
      my = (pts[i][2] + pts[i + 1][2]) * 0.5
      Skia.sk_path_quad_to(path, Float32(pts[i][1]), Float32(pts[i][2]), Float32(mx), Float32(my))
    end
    Skia.sk_path_line_to(path, Float32(pts[n][1]), Float32(pts[n][2]))
  end
  paint = _stroke_paint(color_argb, width)
  Skia.sk_canvas_draw_path(ctx, path, paint)
  Skia.sk_paint_delete(paint)
  Skia.sk_path_delete(path)
end

function _draw_line_or_arrow(ctx, x1::Float64, y1::Float64, x2::Float64, y2::Float64,
                             color_argb::UInt32, width::Float64; arrow::Bool=false)
  dx = x2 - x1
  dy = y2 - y1
  len = hypot(dx, dy)
  if arrow && len > 1e-3
    ux, uy = dx / len, dy / len
    head_len = clamp(width * 4.5, 8.0, max(8.0, len * 0.45))
    head_w = max(4.0, head_len * 0.48)
    sx2 = x2 - ux * (head_len * 0.65)
    sy2 = y2 - uy * (head_len * 0.65)
    stroke_p = _stroke_paint(color_argb, width)
    Skia.sk_canvas_draw_line(ctx, Float32(x1), Float32(y1), Float32(sx2), Float32(sy2), stroke_p)
    Skia.sk_paint_delete(stroke_p)

    bx = x2 - ux * head_len
    by = y2 - uy * head_len
    px, py = -uy * head_w, ux * head_w
    head = Skia.sk_path_new()
    Skia.sk_path_move_to(head, Float32(x2), Float32(y2))
    Skia.sk_path_line_to(head, Float32(bx + px), Float32(by + py))
    Skia.sk_path_line_to(head, Float32(bx - px), Float32(by - py))
    Skia.sk_path_close(head)
    fill_p = _fill_paint(color_argb)
    Skia.sk_canvas_draw_path(ctx, head, fill_p)
    Skia.sk_paint_delete(fill_p)
    Skia.sk_path_delete(head)
  else
    stroke_p = _stroke_paint(color_argb, width)
    Skia.sk_canvas_draw_line(ctx, Float32(x1), Float32(y1), Float32(x2), Float32(y2), stroke_p)
    Skia.sk_paint_delete(stroke_p)
  end
end

function _draw_note_badge(ctx, rx::Float64, ry::Float64, rw::Float64, rh::Float64, color_argb::UInt32)
  w = max(rw, 14.0)
  h = max(rh, 14.0)
  rad = min(4.0, min(w, h) * 0.2)
  fold = min(w, h) * 0.26

  fill_p = _fill_paint(color_argb)
  Skia.sk_canvas_draw_round_rect(ctx, _sk_rect(rx, ry, w, h), Float32(rad), Float32(rad), fill_p)
  Skia.sk_paint_delete(fill_p)

  border_p = _stroke_paint(_argb(0.45, 0.32, 0.02, 0.70), 1.0)
  Skia.sk_canvas_draw_round_rect(ctx, _sk_rect(rx, ry, w, h), Float32(rad), Float32(rad), border_p)
  Skia.sk_paint_delete(border_p)

  # Fold triangle in bottom-right corner
  tri = Skia.sk_path_new()
  Skia.sk_path_move_to(tri, Float32(rx + w - fold), Float32(ry + h))
  Skia.sk_path_line_to(tri, Float32(rx + w - fold), Float32(ry + h - fold))
  Skia.sk_path_line_to(tri, Float32(rx + w), Float32(ry + h - fold))
  Skia.sk_path_close(tri)
  fold_p = _fill_paint(_argb(0.35, 0.25, 0.0, 0.28))
  Skia.sk_canvas_draw_path(ctx, tri, fold_p)
  Skia.sk_paint_delete(fold_p)
  Skia.sk_path_delete(tri)

  # Comment lines inside badge
  line_p = _stroke_paint(_argb(0.28, 0.20, 0.02, 0.65), max(1.0, h * 0.07))
  for (frac_y, frac_w) in ((0.30, 0.62), (0.50, 0.62), (0.70, 0.40))
    ly = ry + h * frac_y
    Skia.sk_canvas_draw_line(ctx, Float32(rx + w * 0.18), Float32(ly),
                             Float32(rx + w * (0.18 + frac_w)), Float32(ly), line_p)
  end
  Skia.sk_paint_delete(line_p)
end

function _draw_redaction_preview(ctx, rx::Float64, ry::Float64, rw::Float64, rh::Float64,
                                 color_hex::AbstractString, label::AbstractString, scale::Float64)
  (rw <= 0.0 || rh <= 0.0) && return
  fill_col = parse_hex_color(isempty(color_hex) ? "#000000" : color_hex, 0.48)
  fp = _fill_paint(fill_col)
  Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
  Skia.sk_paint_delete(fp)

  # Clipped diagonal warning stripes
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_rect_with_operation(ctx, _sk_rect(rx, ry, rw, rh),
                                          Skia.SK_CLIP_OP_INTERSECT, true)
  stripe_p = _stroke_paint(_argb(0.92, 0.16, 0.16, 0.42), max(1.0, 1.2 * scale))
  step = max(8.0, 10.0 * scale)
  span = rw + rh
  d = -rh
  while d <= span
    Skia.sk_canvas_draw_line(ctx, Float32(rx + d), Float32(ry + rh),
                             Float32(rx + d + rh), Float32(ry), stripe_p)
    d += step
  end
  Skia.sk_paint_delete(stripe_p)
  Skia.sk_canvas_restore(ctx)

  # Red border
  bp = _stroke_paint(0xFFE53935, max(1.25, 1.5 * scale), dashed=true, dash_pattern=(5f0, 3f0))
  Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), bp)
  Skia.sk_paint_delete(bp)

  if !isempty(label)
    fs = clamp(rh * 0.55, 8.0, max(10.0, 14.0 * scale))
    font_raw = _resolve_font("Helvetica", fs; force_bold=true)
    _draw_text_in_rect(ctx, label, rx, ry, rw, rh, font_raw, 0xFFFFFFFF; align=:center, multiline=false)
  end
end

# ---------------------------------------------------------------------------
# Selection Handle Geometry & Hit Testing
# ---------------------------------------------------------------------------

@inline _rect_tuple(r::PDFDoc.Rect)::NTuple{4,Float64} = (r.x, r.y, r.w, r.h)
@inline _rect_tuple(r::NTuple{4,<:Real})::NTuple{4,Float64} = (Float64(r[1]), Float64(r[2]), Float64(r[3]), Float64(r[4]))

"""
The frame drawn round a selected object at `view_rect`: the same rectangle grown by
`HANDLE_GAP` on each side. Its handles lie outside the object, so a small object such as
a check mark stays visible. Hit tests of the handles use this frame too.
"""
function selection_frame(view_rect)::NTuple{4,Float64}
  x, y, w, h = _rect_tuple(view_rect)
  g = HANDLE_GAP
  (x - g, y - g, w + 2g, h + 2g)
end

"""
Return the 8 `(kind::Symbol, x::Float64, y::Float64)` resize handle anchor
positions for `view_rect` (either `PDFDoc.Rect` or `(x, y, w, h)` tuple):
4 corners (`:nw`, `:ne`, `:se`, `:sw`) and 4 edge midpoints (`:n`, `:e`, `:s`, `:w`).
"""
function resize_handle_positions(view_rect)::Vector{Tuple{Symbol,Float64,Float64}}
  x, y, w, h = _rect_tuple(view_rect)
  mx = x + w * 0.5
  my = y + h * 0.5
  x2 = x + w
  y2 = y + h
  Tuple{Symbol,Float64,Float64}[
    (:nw, x,  y),
    (:ne, x2, y),
    (:se, x2, y2),
    (:sw, x,  y2),
    (:n,  mx, y),
    (:e,  x2, my),
    (:s,  mx, y2),
    (:w,  x,  my),
  ]
end

"""
Test whether `(mx, my)` hits one of the 8 resize handles of `view_rect` within
tolerance `tol` (in the same coordinate space as `view_rect`). Returns one of
`:nw`, `:n`, `:ne`, `:e`, `:se`, `:s`, `:sw`, `:w`, or `:none`.
"""
function hit_resize_handle(view_rect, mx::Real, my::Real; tol::Real=6.0)::Symbol
  _, _, w, h = _rect_tuple(view_rect)
  (w < 0.0 || h < 0.0) && return :none
  fmx, fmy, ftol = Float64(mx), Float64(my), Float64(tol)
  best = :none
  best_d2 = Inf
  for (sym, hx, hy) in resize_handle_positions(view_rect)
    if abs(fmx - hx) <= ftol && abs(fmy - hy) <= ftol
      d2 = (fmx - hx)^2 + (fmy - hy)^2
      if d2 < best_d2
        best_d2 = d2
        best = sym
      end
    end
  end
  best
end

function _annot_pdf_bounds(a::PDFDoc.Annot)::Union{Nothing,PDFDoc.Rect}
  if !isempty(a.rect)
    return PDFDoc.normalize_rect(a.rect)
  elseif !isempty(a.quads)
    r = PDFDoc.union_rect(a.quads)
    return isempty(r) ? nothing : r
  elseif a.kind == :line || a.kind == :arrow
    lp = a.line_points
    (lp[1] == 0.0 && lp[2] == 0.0 && lp[3] == 0.0 && lp[4] == 0.0) && return nothing
    return PDFDoc.normalize_rect(lp[1], lp[2], lp[3], lp[4])
  elseif !isempty(a.strokes)
    xs = Float64[]
    ys = Float64[]
    for s in a.strokes, (px, py) in s
      push!(xs, px); push!(ys, py)
    end
    isempty(xs) && return nothing
    return PDFDoc.normalize_rect(minimum(xs), minimum(ys), maximum(xs), maximum(ys))
  end
  nothing
end

function _draw_selection_handles(ctx, rx::Float64, ry::Float64, rw::Float64, rh::Float64)
  blue = 0xFF1A73E8
  box_p = _stroke_paint(blue, 1.25)
  Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), box_p)
  Skia.sk_paint_delete(box_p)

  fill_p = _fill_paint(0xFFFFFFFF)
  stroke_p = _stroke_paint(blue, 1.25)
  hs = HANDLE_HALF
  for (_, hx, hy) in resize_handle_positions((rx, ry, rw, rh))
    hr = _sk_rect(hx - hs, hy - hs, 2.0 * hs, 2.0 * hs)
    Skia.sk_canvas_draw_rect(ctx, hr, fill_p)
    Skia.sk_canvas_draw_rect(ctx, hr, stroke_p)
  end
  Skia.sk_paint_delete(fill_p)
  Skia.sk_paint_delete(stroke_p)
end

# ---------------------------------------------------------------------------
# Live Skia Overlay Renderer
# ---------------------------------------------------------------------------

"""
Draw all live interactive overlays for `doc.pages[page_idx]` onto Skia canvas
`ctx` at `(ox, oy)` with scale `scale` (CSS px per PDF pt):
- Pending Phase 2 text edits (`doc.text_edits`)
- Search hits (`search_hits` & `active_hit`)
- Text selection quads (`selection_quads`)
- Interactive form fields (`doc.fields`)
- All 17 annotation kinds (`doc.annotations`)
- Pending Phase 2 redactions (`doc.redactions`)
- In-progress draft stroke / rect / line
- Selected annotation bounding box and 8 resize handles
"""
function draw_page_overlays!(ctx, cache::Union{Nothing,TileCache}, doc::PDFDoc.Document,
                             page_idx::Integer, ox::Real, oy::Real, scale::Real;
                             show_form_tint::Bool=true,
                             active_field_id::Union{Nothing,AbstractString}=nothing,
                             dirty_field_ids::AbstractSet{<:AbstractString}=Set{String}(),
                             mask_native_fields::Bool=false,
                             active_annot_id::Union{Nothing,AbstractString}=nothing,
                             selected_annot_id::Union{Nothing,AbstractString}=nothing,
                             search_hits::AbstractVector{PDFDoc.SearchHit}=PDFDoc.SearchHit[],
                             active_hit::Union{Nothing,Int,PDFDoc.SearchHit}=nothing,
                             selection_quads::AbstractVector{PDFDoc.Rect}=PDFDoc.Rect[],
                             draft_stroke::Union{Nothing,AbstractVector{NTuple{2,Float64}}}=nothing,
                             draft_rect::Union{Nothing,PDFDoc.Rect}=nothing,
                             draft_line::Union{Nothing,NTuple{4,Float64}}=nothing,
                             draft_kind::Symbol=:rect,
                             draft_color::AbstractString="#1565c0",
                             draft_stroke_width::Real=2.0)
  (1 <= page_idx <= length(doc.pages) && scale > 0) || return
  page_info = doc.pages[page_idx]
  px0 = Float64(ox)
  py0 = Float64(oy)
  sc = Float64(scale)

  @inline to_canvas_pt(x_pdf::Real, y_pdf::Real) = begin
    vx, vy = PDFDoc.pdf_to_view(page_info, x_pdf, y_pdf)
    (px0 + vx * sc, py0 + vy * sc)
  end

  @inline to_canvas_rect(r::PDFDoc.Rect) = begin
    vr = PDFDoc.pdf_rect_to_view(page_info, r)
    (px0 + vr.x * sc, py0 + vr.y * sc, vr.w * sc, vr.h * sc)
  end

  # 1. Pending Phase 2 Text Edits
  for edit in doc.text_edits
    edit.page == page_idx || continue
    rx, ry, rw, rh = to_canvas_rect(edit.rect)
    (rw > 0.0 && rh > 0.0) || continue
    cover_p = _fill_paint(0xFFFFFFFF)
    Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx - 1.0, ry - 1.0, rw + 2.0, rh + 2.0), cover_p)
    Skia.sk_paint_delete(cover_p)

    if !isempty(edit.replacement)
      fs = max(6.0, (edit.font_size > 0 ? edit.font_size : 12.0) * sc)
      font_raw = _resolve_font(edit.font_name, fs)
      col = parse_hex_color(edit.color)
      _draw_text_in_rect(ctx, edit.replacement, rx, ry, rw + 4.0, rh, font_raw, col;
                         align=:left, multiline=false, pad_x=1.0, pad_y=0.0)
    end
  end

  # 2. Search Hits
  for (hi, hit) in enumerate(search_hits)
    hit.page == page_idx || continue
    is_active = (active_hit isa Int && active_hit == hi) ||
                (active_hit isa PDFDoc.SearchHit && active_hit === hit)
    fill_col = is_active ? _argb(1.0, 0.58, 0.0, 0.45) : _argb(1.0, 0.90, 0.12, 0.36)
    fp = _fill_paint(fill_col)
    bp = is_active ? _stroke_paint(_argb(0.92, 0.45, 0.0, 0.95), 1.5) : C_NULL
    for q in hit.quads
      qx, qy, qw, qh = to_canvas_rect(q)
      (qw > 0.0 && qh > 0.0) || continue
      sr = _sk_rect(qx, qy, qw, qh)
      Skia.sk_canvas_draw_rect(ctx, sr, fp)
      bp == C_NULL || Skia.sk_canvas_draw_rect(ctx, sr, bp)
    end
    Skia.sk_paint_delete(fp)
    bp == C_NULL || Skia.sk_paint_delete(bp)
  end

  # 3. Text Selection Quads
  if !isempty(selection_quads)
    sel_p = _fill_paint(_argb(0.20, 0.50, 0.98, 0.28))
    for q in selection_quads
      qx, qy, qw, qh = to_canvas_rect(q)
      (qw > 0.0 && qh > 0.0) || continue
      Skia.sk_canvas_draw_rect(ctx, _sk_rect(qx, qy, qw, qh), sel_p)
    end
    Skia.sk_paint_delete(sel_p)
  end

  # 4. Form Fields
  for f in doc.fields
    f.page == page_idx || continue
    rx, ry, rw, rh = to_canvas_rect(f.rect)
    (rw > 0.0 && rh > 0.0) || continue
    is_active = (active_field_id !== nothing && f.id == active_field_id)
    needs_opaque_mask = !f.synthetic && (is_active || mask_native_fields || (f.id in dirty_field_ids))

    # Paint an opaque paper backing rect over edited/active native AcroForm widgets
    # so old on-disk appearance streams never ghost behind updated values before save.
    if needs_opaque_mask
      mask_p = _fill_paint(0xFFFFFFFF)
      Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), mask_p)
      Skia.sk_paint_delete(mask_p)
    end

    if show_form_tint
      if f.synthetic
        fp = _fill_paint(_argb(0.08, 0.65, 0.62, is_active ? 0.16 : 0.10))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
        Skia.sk_paint_delete(fp)
        bp = _stroke_paint(_argb(0.06, 0.55, 0.52, is_active ? 0.88 : 0.50),
                           is_active ? 1.5 : 1.0; dashed=true, dash_pattern=(4f0, 3f0))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), bp)
        Skia.sk_paint_delete(bp)
      else
        fp = _fill_paint(_argb(0.22, 0.52, 0.96, is_active ? 0.16 : 0.10))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
        Skia.sk_paint_delete(fp)
        bp = _stroke_paint(_argb(0.18, 0.48, 0.95, is_active ? 0.92 : 0.35),
                           is_active ? 1.75 : 1.0)
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), bp)
        Skia.sk_paint_delete(bp)
      end
    end

    if f.kind == :text || f.kind == :choice
      if !is_active
        fs = f.font_size > 0 ? f.font_size * sc :
             clamp(rh * (f.multiline ? 0.24 : 0.62), 7.5, max(10.0, 14.0 * sc))
        font_raw = _resolve_font("Helvetica", fs)
        ink_col = 0xFF1A1A1A
        if f.comb && f.max_len > 0
          cell_w = rw / f.max_len
          div_p = _stroke_paint(_argb(0.25, 0.32, 0.42, 0.35), 0.75)
          for ci in 1:(f.max_len - 1)
            lx = rx + ci * cell_w
            Skia.sk_canvas_draw_line(ctx, Float32(lx), Float32(ry + 1.0),
                                     Float32(lx), Float32(ry + rh - 1.0), div_p)
          end
          Skia.sk_paint_delete(div_p)
          chars = collect(f.value)
          for ci in 1:min(length(chars), f.max_len)
            cx = rx + (ci - 1) * cell_w
            _draw_text_in_rect(ctx, string(chars[ci]), cx, ry, cell_w, rh,
                               font_raw, ink_col; align=:center, multiline=false, pad_x=0.5)
          end
        elseif !isempty(f.value)
          text_w = f.kind == :choice ? max(4.0, rw - min(18.0, rh)) : rw
          _draw_text_in_rect(ctx, f.value, rx, ry, text_w, rh, font_raw, ink_col;
                             align=f.align, multiline=f.multiline)
        end
      end
      if f.kind == :choice
        chev_sz = clamp(rh * 0.42, 6.0, 11.0)
        _draw_chevron_down(ctx, rx + rw - max(8.0, chev_sz * 0.9), ry + rh * 0.5,
                           chev_sz, _argb(0.25, 0.30, 0.38, 0.75))
      end
    elseif f.kind == :checkbox
      bp = _stroke_paint(_argb(0.20, 0.24, 0.30, 0.75), 1.25)
      Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), bp)
      Skia.sk_paint_delete(bp)
      if f.checked
        _draw_checkmark(ctx, rx, ry, rw, rh, 0xFF111827)
      end
    elseif f.kind == :radio
      cx = rx + rw * 0.5
      cy = ry + rh * 0.5
      r = max(2.0, min(rw, rh) * 0.44)
      bp = _stroke_paint(_argb(0.20, 0.24, 0.30, 0.75), 1.25)
      Skia.sk_canvas_draw_circle(ctx, Float32(cx), Float32(cy), Float32(r), bp)
      Skia.sk_paint_delete(bp)
      if f.checked
        dp = _fill_paint(0xFF111827)
        Skia.sk_canvas_draw_circle(ctx, Float32(cx), Float32(cy), Float32(max(1.5, r * 0.55)), dp)
        Skia.sk_paint_delete(dp)
      end
    elseif f.kind == :signature
      if isempty(f.value)
        fs = clamp(rh * 0.38, 8.0, max(10.0, 12.0 * sc))
        font_raw = _resolve_font("Helvetica", fs; force_italic=true)
        _draw_text_in_rect(ctx, "Sign here", rx, ry, rw, rh, font_raw,
                           _argb(0.22, 0.36, 0.58, 0.70); align=:center, multiline=false)
      else
        fs = clamp(rh * 0.48, 9.0, max(12.0, 16.0 * sc))
        font_raw = _resolve_font("Times", fs; force_italic=true)
        _draw_text_in_rect(ctx, f.value, rx, ry, rw, rh, font_raw,
                           0xFF0D47A1; align=:center, multiline=false)
      end
    end
  end

  # 5. Annotations (all 17 kinds)
  selected_annot = nothing
  for a in doc.annotations
    a.page == page_idx || continue
    if selected_annot_id !== nothing && a.id == selected_annot_id
      selected_annot = a
    end
    is_editing_annot = (active_annot_id !== nothing && a.id == active_annot_id)
    alpha = clamp(a.opacity, 0.0, 1.0)

    if a.kind == :highlight
      quads = isempty(a.quads) ? [a.rect] : a.quads
      col = parse_hex_color(a.color, alpha * 0.35)
      fp = _fill_paint(col; blend_mode=Skia.SK_BLEND_MODE_MULTIPLY)
      for q in quads
        qx, qy, qw, qh = to_canvas_rect(q)
        (qw > 0.0 && qh > 0.0) || continue
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(qx, qy, qw, qh), fp)
      end
      Skia.sk_paint_delete(fp)

    elseif a.kind == :underline
      quads = isempty(a.quads) ? [a.rect] : a.quads
      col = parse_hex_color(a.color, alpha)
      lw = max(1.2, 1.5 * sc)
      sp = _stroke_paint(col, lw)
      for q in quads
        qn = PDFDoc.normalize_rect(q)
        isempty(qn) && continue
        inset = min(qn.h * 0.25, (lw * 0.5) / sc)
        x1, y1 = to_canvas_pt(qn.x, qn.y + inset)
        x2, y2 = to_canvas_pt(qn.x + qn.w, qn.y + inset)
        Skia.sk_canvas_draw_line(ctx, Float32(x1), Float32(y1), Float32(x2), Float32(y2), sp)
      end
      Skia.sk_paint_delete(sp)

    elseif a.kind == :strikeout
      quads = isempty(a.quads) ? [a.rect] : a.quads
      col = parse_hex_color(a.color, alpha)
      lw = max(1.2, 1.5 * sc)
      sp = _stroke_paint(col, lw)
      for q in quads
        qn = PDFDoc.normalize_rect(q)
        isempty(qn) && continue
        mid_y = qn.y + qn.h * 0.5
        x1, y1 = to_canvas_pt(qn.x, mid_y)
        x2, y2 = to_canvas_pt(qn.x + qn.w, mid_y)
        Skia.sk_canvas_draw_line(ctx, Float32(x1), Float32(y1), Float32(x2), Float32(y2), sp)
      end
      Skia.sk_paint_delete(sp)

    elseif a.kind == :freetext
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      (rw > 0.0 && rh > 0.0) || continue
      if !isempty(a.fill_color)
        fp = _fill_paint(parse_hex_color(a.fill_color, alpha))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
        Skia.sk_paint_delete(fp)
      end
      if !isempty(a.fill_color) && a.stroke_width > 0.0
        bp = _stroke_paint(parse_hex_color(a.color, alpha * 0.45), max(0.75, 0.75 * sc))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), bp)
        Skia.sk_paint_delete(bp)
      end
      if !is_editing_annot && !isempty(a.text)
        fs = max(6.0, (a.font_size > 0 ? a.font_size : 12.0) * sc)
        font_raw = _resolve_font(a.font_name, fs)
        col = parse_hex_color(a.color, alpha)
        _draw_text_in_rect(ctx, a.text, rx, ry, rw, rh, font_raw, col;
                           align=a.align, multiline=true)
      end

    elseif a.kind == :note
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      col = parse_hex_color(isempty(a.color) ? "#fbc02d" : a.color, alpha)
      _draw_note_badge(ctx, rx, ry, rw, rh, col)

    elseif a.kind == :ink || a.kind == :signature
      col = parse_hex_color(a.color, alpha)
      sw = max(1.0, a.stroke_width * sc)
      for s in a.strokes
        isempty(s) && continue
        cpts = NTuple{2,Float64}[to_canvas_pt(pt[1], pt[2]) for pt in s]
        _draw_smooth_stroke(ctx, cpts, col, sw)
      end

    elseif a.kind == :line || a.kind == :arrow
      lp = a.line_points
      x1, y1 = to_canvas_pt(lp[1], lp[2])
      x2, y2 = to_canvas_pt(lp[3], lp[4])
      col = parse_hex_color(a.color, alpha)
      sw = max(1.0, a.stroke_width * sc)
      _draw_line_or_arrow(ctx, x1, y1, x2, y2, col, sw; arrow=(a.kind == :arrow))

    elseif a.kind == :rect
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      (rw > 0.0 && rh > 0.0) || continue
      if !isempty(a.fill_color)
        fp = _fill_paint(parse_hex_color(a.fill_color, alpha))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
        Skia.sk_paint_delete(fp)
      end
      sp = _stroke_paint(parse_hex_color(a.color, alpha), max(1.0, a.stroke_width * sc))
      Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), sp)
      Skia.sk_paint_delete(sp)

    elseif a.kind == :oval
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      (rw > 0.0 && rh > 0.0) || continue
      sr = _sk_rect(rx, ry, rw, rh)
      if !isempty(a.fill_color)
        fp = _fill_paint(parse_hex_color(a.fill_color, alpha))
        Skia.sk_canvas_draw_oval(ctx, sr, fp)
        Skia.sk_paint_delete(fp)
      end
      sp = _stroke_paint(parse_hex_color(a.color, alpha), max(1.0, a.stroke_width * sc))
      Skia.sk_canvas_draw_oval(ctx, sr, sp)
      Skia.sk_paint_delete(sp)

    elseif a.kind == :stamp
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      (rw > 0.0 && rh > 0.0) || continue
      base_hex = isempty(a.color) ? "#c62828" : a.color
      rad = min(6.0, min(rw, rh) * 0.22)
      sr = _sk_rect(rx, ry, rw, rh)
      fp = _fill_paint(parse_hex_color(base_hex, alpha * 0.14))
      Skia.sk_canvas_draw_round_rect(ctx, sr, Float32(rad), Float32(rad), fp)
      Skia.sk_paint_delete(fp)
      sp = _stroke_paint(parse_hex_color(base_hex, alpha), max(1.5, 2.0 * sc))
      Skia.sk_canvas_draw_round_rect(ctx, sr, Float32(rad), Float32(rad), sp)
      Skia.sk_paint_delete(sp)
      lbl = uppercase(isempty(a.stamp_label) ? (isempty(a.text) ? "STAMP" : a.text) : a.stamp_label)
      fs = clamp(rh * 0.48, 8.0, max(10.0, 20.0 * sc))
      font_raw = _resolve_font("Helvetica", fs; force_bold=true)
      # Shrink slightly if label is wider than stamp box
      tw = _measure_width(font_raw, lbl)
      if tw > rw - 8.0 && tw > 0.0
        fs = max(6.0, fs * (rw - 8.0) / tw)
        font_raw = _resolve_font("Helvetica", fs; force_bold=true)
      end
      _draw_text_in_rect(ctx, lbl, rx, ry, rw, rh, font_raw,
                         parse_hex_color(base_hex, alpha); align=:center, multiline=false)

    elseif a.kind == :image
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      (rw > 0.0 && rh > 0.0) || continue
      img, owned = _load_annotation_image!(cache, a.image_path)
      if img != C_NULL
        iw = Float64(Skia.sk_image_get_width(img))
        ih = Float64(Skia.sk_image_get_height(img))
        _draw_image_rect(ctx, img, (0.0, 0.0, iw, ih), (rx, ry, rw, rh); alpha=alpha)
        owned && Skia.sk_image_unref(img)
      else
        # Clean missing-image placeholder frame
        fp = _fill_paint(_argb(0.92, 0.93, 0.95, 0.85))
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
        Skia.sk_paint_delete(fp)
        sp = _stroke_paint(_argb(0.50, 0.55, 0.62, 0.85), 1.0; dashed=true)
        Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), sp)
        Skia.sk_canvas_draw_line(ctx, Float32(rx), Float32(ry), Float32(rx + rw), Float32(ry + rh), sp)
        Skia.sk_canvas_draw_line(ctx, Float32(rx), Float32(ry + rh), Float32(rx + rw), Float32(ry), sp)
        Skia.sk_paint_delete(sp)
      end

    elseif a.kind == :check
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      _draw_checkmark(ctx, rx, ry, rw, rh, parse_hex_color(a.color, alpha))

    elseif a.kind == :cross
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      _draw_cross(ctx, rx, ry, rw, rh, parse_hex_color(a.color, alpha))

    elseif a.kind == :dot
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      cx, cy = rx + rw * 0.5, ry + rh * 0.5
      r = max(2.0, min(rw, rh) * 0.38)
      dp = _fill_paint(parse_hex_color(a.color, alpha))
      Skia.sk_canvas_draw_circle(ctx, Float32(cx), Float32(cy), Float32(r), dp)
      Skia.sk_paint_delete(dp)

    elseif a.kind == :redact
      rx, ry, rw, rh = to_canvas_rect(a.rect)
      (rw > 0.0 && rh > 0.0) || continue
      fp = _fill_paint(parse_hex_color(isempty(a.color) ? "#000000" : a.color, 0.38))
      Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), fp)
      Skia.sk_paint_delete(fp)
      bp = _stroke_paint(0xFFE53935, max(1.2, 1.5 * sc); dashed=true, dash_pattern=(5f0, 3f0))
      Skia.sk_canvas_draw_rect(ctx, _sk_rect(rx, ry, rw, rh), bp)
      Skia.sk_paint_delete(bp)
    end
  end

  # 6. Pending Phase 2 Redactions
  for red in doc.redactions
    red.page == page_idx || continue
    rx, ry, rw, rh = to_canvas_rect(red.rect)
    _draw_redaction_preview(ctx, rx, ry, rw, rh, red.color, red.label, sc)
  end

  # 7. Live Draft Preview
  if draft_stroke !== nothing && !isempty(draft_stroke)
    cpts = NTuple{2,Float64}[to_canvas_pt(pt[1], pt[2]) for pt in draft_stroke]
    _draw_smooth_stroke(ctx, cpts, parse_hex_color(draft_color, 0.85), max(1.0, Float64(draft_stroke_width) * sc))
  end

  if draft_rect !== nothing && !isempty(draft_rect)
    rx, ry, rw, rh = to_canvas_rect(draft_rect)
    if rw > 0.0 && rh > 0.0
      if draft_kind == :redact
        _draw_redaction_preview(ctx, rx, ry, rw, rh, "#000000", "", sc)
      elseif draft_kind == :oval
        sr = _sk_rect(rx, ry, rw, rh)
        fp = _fill_paint(parse_hex_color(draft_color, 0.14))
        Skia.sk_canvas_draw_oval(ctx, sr, fp)
        Skia.sk_paint_delete(fp)
        sp = _stroke_paint(parse_hex_color(draft_color, 0.90), max(1.2, Float64(draft_stroke_width) * sc); dashed=true)
        Skia.sk_canvas_draw_oval(ctx, sr, sp)
        Skia.sk_paint_delete(sp)
      else
        sr = _sk_rect(rx, ry, rw, rh)
        fp = _fill_paint(parse_hex_color(draft_color, 0.16))
        Skia.sk_canvas_draw_rect(ctx, sr, fp)
        Skia.sk_paint_delete(fp)
        sp = _stroke_paint(parse_hex_color(draft_color, 0.90), max(1.2, Float64(draft_stroke_width) * sc); dashed=true)
        Skia.sk_canvas_draw_rect(ctx, sr, sp)
        Skia.sk_paint_delete(sp)
      end
    end
  end

  if draft_line !== nothing
    x1, y1 = to_canvas_pt(draft_line[1], draft_line[2])
    x2, y2 = to_canvas_pt(draft_line[3], draft_line[4])
    _draw_line_or_arrow(ctx, x1, y1, x2, y2, parse_hex_color(draft_color, 0.90),
                        max(1.0, Float64(draft_stroke_width) * sc); arrow=(draft_kind == :arrow))
  end

  # 8. Selection Bounding Box & 8 Resize Handles
  if selected_annot !== nothing
    bounds = _annot_pdf_bounds(selected_annot)
    if bounds !== nothing
      rx, ry, rw, rh = to_canvas_rect(bounds)
      if selected_annot.kind == :line || selected_annot.kind == :arrow || rw == 0.0 || rh == 0.0
        pad = max(4.0, selected_annot.stroke_width * sc)
        if rw < pad
          rx -= (pad - rw) * 0.5
          rw = pad
        end
        if rh < pad
          ry -= (pad - rh) * 0.5
          rh = pad
        end
      end
      if rw > 0.0 && rh > 0.0
        _draw_selection_handles(ctx, selection_frame((rx, ry, rw, rh))...)
      end
    end
  end

  nothing
end

draw_page_overlays!(ctx, doc::PDFDoc.Document, page_idx::Integer, ox::Real, oy::Real, scale::Real; kw...) =
  draw_page_overlays!(ctx, nothing, doc, page_idx, ox, oy, scale; kw...)

# ---------------------------------------------------------------------------
# Offscreen Headless Renderer
# ---------------------------------------------------------------------------

"""
Render `doc.pages[page_idx]` plus all overlays onto an offscreen Skia raster
surface and return `(width::Int, height::Int, pixels::Vector{UInt32})` in BGRA
`0xAARRGGBB` pixel packing (matching `Pictures.pdf_part`). Frees all temporary
Skia surface/snapshot resources cleanly before returning.
"""
function render_page_offscreen(doc::PDFDoc.Document, page_idx::Integer;
                               scale::Real=1.0,
                               dpr::Real=1.0,
                               cache::Union{Nothing,TileCache}=nothing,
                               draw_shadow::Bool=false,
                               draw_border::Bool=false,
                               kw...)::Tuple{Int,Int,Vector{UInt32}}
  (1 <= page_idx <= length(doc.pages) && scale > 0 && dpr > 0) ||
    error("Invalid page index ($page_idx) or scale/dpr for render_page_offscreen")

  page_info = doc.pages[page_idx]
  vw, vh = PDFDoc.display_size(page_info)
  sc = Float64(scale)
  dp = Float64(dpr)
  W = max(1, round(Int, vw * sc * dp))
  H = max(1, round(Int, vh * sc * dp))

  own_cache = (cache === nothing)
  tc = own_cache ? TileCache() : cache

  surf_info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL,
    Int32(W), Int32(H)
  ))
  pixels = Vector{UInt32}(undef, W * H)

  try
    GC.@preserve surf_info pixels begin
      surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(surf_info), C_NULL)
      surface == C_NULL && error("Failed to allocate Skia raster surface ($W x $H)")
      try
        ctx = Skia.sk_surface_get_canvas(surface)
        Skia.sk_canvas_clear(ctx, 0xFFFFFFFF)
        Skia.sk_canvas_save(ctx)
        if dp != 1.0
          Skia.sk_canvas_scale(ctx, Float32(dp), Float32(dp))
        end
        draw_page_base!(ctx, tc, doc, page_idx, 0.0, 0.0, sc, dp, (0.0, 0.0, vw * sc, vh * sc);
                        draw_shadow=draw_shadow, draw_border=draw_border)
        draw_page_overlays!(ctx, tc, doc, page_idx, 0.0, 0.0, sc; kw...)
        Skia.sk_canvas_restore(ctx)

        snap = Skia.sk_surface_make_image_snapshot(surface)
        snap == C_NULL && error("Failed to snapshot Skia surface")
        try
          ok = Skia.sk_image_read_pixels(snap, pointer_from_objref(surf_info), pointer(pixels),
                                         UInt64(4 * W), Cint(0), Cint(0), Skia.SK_IMAGE_CACHING_HINT_ALLOW)
          ok || error("Failed to read pixels from Skia snapshot ($W x $H)")
        finally
          Skia.sk_image_unref(snap)
        end
      finally
        Skia.sk_surface_unref(surface)
      end
    end
  finally
    own_cache && clear_cache!(tc)
  end

  (W, H, pixels)
end
