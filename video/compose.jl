# Skia frame compositor and offscreen PNG renderer for Ladder's video editor.
#
# Composites a `Cut` at timeline time `t` onto any `Skia.sk_canvas_t` (both live
# preview windows and headless offscreen raster surfaces for frame export, agent
# visual inspection, and transparent text/caption overlay PNGs for FFmpeg).

@use Skia
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl/Interface/fonts" skia_font weight_name
@use "github.com/jkroso/UI.jl/Interface/objc" with_pool
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "./cut" => Cuts
@use "./media" => Media

# --- sampling & constants ------------------------------------------------------------

const SAMPLING = Skia.sk_sampling_options_t(
  Int32(0),
  false,
  Skia.sk_cubic_resampler_t(0f0, 0f0),
  Skia.SK_FILTER_MODE_LINEAR,
  Skia.SK_MIPMAP_MODE_LINEAR,
)

const DEFAULT_FONT_FAMILY = "Helvetica Neue"
const DEFAULT_CAPTION_BG = "#000000b0"

# --- pure geometry, envelope, color, and cue helpers ---------------------------------

"""
Compute the linear fade envelope in `[0, 1]` for `clip` at timeline time `t`.
Returns `0.0` outside `[clip.at, clip.at + clip.dur]`.
"""
function fade_alpha(clip::Cuts.Clip, t::Real)::Float64
  tf = Float64(t)
  (!isfinite(tf) || clip.dur <= 0.0) && return 0.0
  t0 = clip.at
  t1 = clip.at + clip.dur
  (tf < t0 || tf > t1) && return 0.0
  a_in = clip.fade_in > 0.0 ? clamp((tf - t0) / clip.fade_in, 0.0, 1.0) : 1.0
  a_out = clip.fade_out > 0.0 ? clamp((t1 - tf) / clip.fade_out, 0.0, 1.0) : 1.0
  min(a_in, a_out)
end

"""
Compute the centered `(x, y, w, h)` placement rectangle for a `src_w × src_h`
source inside a `dst_w × dst_h` destination using `"contain"` (letterbox) or
`"cover"` (fill, cropping excess). Guards zero or non-positive dimensions safely.
"""
function compute_fit_rect(src_w::Real, src_h::Real, dst_w::Real, dst_h::Real,
                          fit::AbstractString="cover")::NTuple{4,Float64}
  sw = Float64(src_w)
  sh = Float64(src_h)
  dw = Float64(dst_w)
  dh = Float64(dst_h)
  (!isfinite(dw) || !isfinite(dh) || dw <= 0.0 || dh <= 0.0) && return (0.0, 0.0, 0.0, 0.0)
  (!isfinite(sw) || !isfinite(sh) || sw <= 0.0 || sh <= 0.0) && return (0.0, 0.0, dw, dh)
  sx = dw / sw
  sy = dh / sh
  sc = lowercase(strip(String(fit))) == "contain" ? min(sx, sy) : max(sx, sy)
  w = sw * sc
  h = sh * sc
  x = (dw - w) * 0.5
  y = (dh - h) * 0.5
  (x, y, w, h)
end

"Parse a hex colour string (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`) into `(r, g, b, a)` bytes."
function parse_hex_rgba(hex::AbstractString,
                        fallback::NTuple{4,UInt8}=(0x00, 0x00, 0x00, 0xff))::NTuple{4,UInt8}
  s = strip(String(hex))
  (isempty(s) || !isascii(s)) && return fallback
  if startswith(s, '#')
    s = s[2:end]
  end
  (isempty(s) || !all(isxdigit, s)) && return fallback
  n = ncodeunits(s)
  if n == 3 || n == 4
    vals = ntuple(4) do i
      if i == 4 && n == 3
        return 0xff
      end
      d = tryparse(UInt8, s[i:i]; base=16)
      d === nothing ? nothing : UInt8(d * 0x11)
    end
    any(v -> v === nothing, vals) && return fallback
    return (vals[1]::UInt8, vals[2]::UInt8, vals[3]::UInt8, vals[4]::UInt8)
  elseif n == 6 || n == 8
    r = tryparse(UInt8, s[1:2]; base=16)
    g = tryparse(UInt8, s[3:4]; base=16)
    b = tryparse(UInt8, s[5:6]; base=16)
    a = n == 8 ? tryparse(UInt8, s[7:8]; base=16) : 0xff
    (r === nothing || g === nothing || b === nothing || a === nothing) && return fallback
    return (r, g, b, a)
  end
  fallback
end

"Pack `(r, g, b, a)` bytes into a Skia `sk_color_t` (`0xAARRGGBB`)."
@inline function _rgba_to_skcolor(rgba::NTuple{4,UInt8})::UInt32
  (UInt32(rgba[4]) << 24) | (UInt32(rgba[1]) << 16) | (UInt32(rgba[2]) << 8) | UInt32(rgba[3])
end

"""
Return the active `CaptionCue` at clip-local time `local_t` where
`cue.start <= local_t < cue.stop` (or `<= cue.stop` at the final cue end), or `nothing`.
"""
function active_cue(clip::Cuts.Clip, local_t::Real)::Union{Nothing,Cuts.CaptionCue}
  lt = Float64(local_t)
  cues = clip.cues
  n = length(cues)
  (!isfinite(lt) || n == 0) && return nothing
  # Fast O(log N) binary search when cues are sorted by start time (typical SRT/VTT)
  if n >= 8 && cues[1].start <= cues[n].start
    lo, hi = 1, n
    while lo < hi
      mid = (lo + hi + 1) >>> 1
      cues[mid].start <= lt ? (lo = mid) : (hi = mid - 1)
    end
    c = cues[lo]
    if c.start <= lt && lt < c.stop
      return c
    end
  end
  max_stop = -Inf
  for cue in cues
    if cue.start <= lt && lt < cue.stop
      return cue
    end
    cue.stop > max_stop && (max_stop = cue.stop)
  end
  if abs(lt - max_stop) <= 1e-9
    for cue in Iterators.reverse(cues)
      if cue.start <= lt && lt <= cue.stop && abs(cue.stop - max_stop) <= 1e-9
        return cue
      end
    end
  end
  nothing
end

"""
Build a 20-element 4×5 Skia color matrix combining `"brightness"` (additive offset,
default `0.0`), `"contrast"` (multiplicative around `0.5`, default `1.0`), and
`"saturation"` (BT.709 luma weights `[0.2126, 0.7152, 0.0722]`, default `1.0`).
Returns `nothing` when all parameters are at identity defaults.
"""
function build_color_matrix(fx::AbstractDict{<:AbstractString,<:Real})::Union{Nothing,Vector{Float32}}
  b_raw = get(fx, "brightness", 0.0)
  c_raw = get(fx, "contrast", 1.0)
  s_raw = get(fx, "saturation", 1.0)

  b = isfinite(b_raw) ? Float64(b_raw) : 0.0
  c = isfinite(c_raw) ? Float64(c_raw) : 1.0
  s = isfinite(s_raw) ? Float64(s_raw) : 1.0

  if abs(b) < 1e-6 && abs(c - 1.0) < 1e-6 && abs(s - 1.0) < 1e-6
    return nothing
  end

  lr, lg, lb = 0.2126, 0.7152, 0.0722
  inv_s = 1.0 - s
  sr = inv_s * lr
  sg = inv_s * lg
  sb = inv_s * lb
  offset = 0.5 * (1.0 - c) + b

  Float32[
    c * (sr + s), c * sg,       c * sb,       0.0, offset,
    c * sr,       c * (sg + s), c * sb,       0.0, offset,
    c * sr,       c * sg,       c * (sb + s), 0.0, offset,
    0.0,          0.0,          0.0,          1.0, 0.0,
  ]
end

# --- image cache & Skia image helpers ------------------------------------------------

"Bounded LRU cache of decoded `Skia.sk_image_t` handles keyed by absolute path and file mtime."
mutable struct ImageCache
  entries::Dict{String,Tuple{Float64,Float64,Int,Int,Ptr{Skia.sk_image_t}}}   # (mtime, checked_at, tick, bytes, img)
  bytes::Int
  max_bytes::Int
  tick::Int

  function ImageCache(max_bytes::Int=128 * 1024 * 1024)
    cache = new(Dict{String,Tuple{Float64,Float64,Int,Int,Ptr{Skia.sk_image_t}}}(), 0, max(1, max_bytes), 0)
    finalizer(clear!, cache)
    cache
  end
end

"Unref all cached Skia images and empty `cache`."
function clear!(cache::ImageCache)
  for (_, (_, _, _, _, img)) in cache.entries
    img != C_NULL && Skia.sk_image_unref(img)
  end
  empty!(cache.entries)
  cache.bytes = 0
  cache
end

function _evict_images!(cache::ImageCache, protect::String="")
  while cache.bytes > cache.max_bytes && length(cache.entries) > 1
    oldest_key = ""
    oldest_tick = typemax(Int)
    for (k, (_, _, t, _, _)) in cache.entries
      k == protect && continue
      if t < oldest_tick
        oldest_tick = t
        oldest_key = k
      end
    end
    isempty(oldest_key) && break
    _, _, _, sz, img = pop!(cache.entries, oldest_key)
    cache.bytes = max(0, cache.bytes - sz)
    img != C_NULL && Skia.sk_image_unref(img)
  end
end

"Decode raw encoded image bytes (PNG/JPEG/WebP) into a `Skia.sk_image_t` (caller unrefs)."
function _decode_image_bytes(bytes::Vector{UInt8})::Ptr{Skia.sk_image_t}
  isempty(bytes) && return Ptr{Skia.sk_image_t}(C_NULL)
  data = GC.@preserve bytes Skia.sk_data_new_with_copy(pointer(bytes), Csize_t(length(bytes)))
  data == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
  try
    return Skia.sk_image_new_from_encoded(data)
  finally
    Skia.sk_data_unref(data)
  end
end

"""
Load and cache a still image (PNG/JPEG/WebP) via Skia, reloading automatically if
the file's `mtime` changed (checked at most every 0.5s). The returned `sk_image_t` is owned by `cache`.
"""
function load_image!(cache::ImageCache, path::AbstractString)::Ptr{Skia.sk_image_t}
  p = abspath(String(path))
  now = time()
  hit = get(cache.entries, p, nothing)
  if hit !== nothing
    cached_mt, checked_at, _, sz, cached_img = hit
    if cached_img != C_NULL && now - checked_at < 0.5
      cache.tick += 1
      cache.entries[p] = (cached_mt, checked_at, cache.tick, sz, cached_img)
      return cached_img
    end
    if isfile(p)
      mt = Float64(mtime(p))
      if cached_mt == mt && cached_img != C_NULL
        cache.tick += 1
        cache.entries[p] = (cached_mt, now, cache.tick, sz, cached_img)
        return cached_img
      end
    end
    cached_img != C_NULL && Skia.sk_image_unref(cached_img)
    cache.bytes = max(0, cache.bytes - sz)
    delete!(cache.entries, p)
  end

  isfile(p) || return Ptr{Skia.sk_image_t}(C_NULL)
  mt = Float64(mtime(p))
  bytes = try read(p) catch; return Ptr{Skia.sk_image_t}(C_NULL) end
  img = _decode_image_bytes(bytes)
  img == C_NULL && return Ptr{Skia.sk_image_t}(C_NULL)
  sz = max(1, Int(Skia.sk_image_get_width(img)) * Int(Skia.sk_image_get_height(img)) * 4)
  cache.tick += 1
  cache.entries[p] = (mt, now, cache.tick, sz, img)
  cache.bytes += sz
  _evict_images!(cache, p)
  img
end

"""
Extract a single decoded video frame at `src_t` seconds via `ffmpeg` and return it
as a `Skia.sk_image_t` (caller is responsible for calling `Skia.sk_image_unref`).
Returns `C_NULL` if extraction fails.
"""
function ffmpeg_frame_image(path::AbstractString, src_t::Real)::Ptr{Skia.sk_image_t}
  p = abspath(String(path))
  isfile(p) || return Ptr{Skia.sk_image_t}(C_NULL)
  t = isfinite(Float64(src_t)) ? max(0.0, Float64(src_t)) : 0.0
  ffmpeg = Media.find_bin("ffmpeg")

  out = IOBuffer()
  proc = run(pipeline(
    ignorestatus(`$ffmpeg -v error -ss $(t) -i $p -frames:v 1 -f image2pipe -vcodec png pipe:1`),
    stdout=out, stderr=devnull,
  ))
  bytes = take!(out)
  ok = success(proc) && !isempty(bytes)

  if !ok && t > 0.0
    out2 = IOBuffer()
    proc2 = run(pipeline(
      ignorestatus(`$ffmpeg -v error -sseof -0.05 -i $p -frames:v 1 -f image2pipe -vcodec png pipe:1`),
      stdout=out2, stderr=devnull,
    ))
    if success(proc2)
      bytes = take!(out2)
      ok = !isempty(bytes)
    end
  end

  ok || return Ptr{Skia.sk_image_t}(C_NULL)
  _decode_image_bytes(bytes)
end

# --- text & caption rendering --------------------------------------------------------

"Resolve a cached `SkiaFont` for a clip's font family, size, and weight."
function _clip_font(clip::Cuts.Clip)
  family = isempty(strip(clip.font)) ? DEFAULT_FONT_FAMILY : strip(clip.font)
  fsize = max(6.0, isfinite(clip.font_size) ? Float64(clip.font_size) : 48.0)
  subfamily = clip.font_weight == 400 ? "" : weight_name(clip.font_weight)
  skia_font(family, px(fsize), subfamily)
end

"Measure the advance width of UTF-8 string `s` with raw Skia font pointer `font_raw`."
function _measure_text(font_raw::Ptr{Skia.sk_font_t}, s::AbstractString)::Float64
  isempty(s) && return 0.0
  str = String(s)
  GC.@preserve str Float64(Skia.sk_font_measure_text(
    font_raw, pointer(str), UInt64(ncodeunits(str)),
    Skia.SK_TEXT_ENCODING_UTF8, C_NULL, C_NULL,
  ))
end

"Split a single oversized token (e.g. CJK run or long URL) by character so each piece fits `max_w`."
function _split_long_token!(lines::Vector{String}, font_raw::Ptr{Skia.sk_font_t},
                            tok::String, max_w::Float64)::String
  _measure_text(font_raw, tok) <= max_w && return tok
  cur = ""
  for ch in tok
    s = string(ch)
    if isempty(cur)
      cur = s
    elseif _measure_text(font_raw, cur * s) <= max_w
      cur *= s
    else
      push!(lines, cur)
      cur = s
    end
  end
  cur
end

"Word-wrap `text` into lines fitting within `max_w` pixels, preserving explicit newlines."
function _wrap_text(font_raw::Ptr{Skia.sk_font_t}, text::AbstractString, max_w::Float64)::Vector{String}
  lines = String[]
  normalized = replace(String(text), "\r\n" => "\n", "\r" => "\n")
  for para in split(normalized, '\n')
    words = split(para)
    if isempty(words)
      push!(lines, "")
      continue
    end
    cur = _split_long_token!(lines, font_raw, String(words[1]), max_w)
    for w in @view words[2:end]
      ws = String(w)
      cand = cur * " " * ws
      if _measure_text(font_raw, cand) <= max_w
        cur = cand
      else
        push!(lines, cur)
        cur = _split_long_token!(lines, font_raw, ws, max_w)
      end
    end
    push!(lines, cur)
  end
  lines
end

"Compute `(box_x, box_y)` placement for a text/caption box of size `(box_w, box_h)` inside `(cw, ch)`."
function _place_text_box(pos, box_w::Float64, box_h::Float64, cw::Float64, ch::Float64)::Tuple{Float64,Float64}
  if pos isa Tuple{Real,Real}
    ox = isfinite(Float64(pos[1])) ? Float64(pos[1]) : 0.0
    oy = isfinite(Float64(pos[2])) ? Float64(pos[2]) : 0.0
    return (cw * 0.5 + ox - box_w * 0.5, ch * 0.5 + oy - box_h * 0.5)
  end

  mx = cw * 0.06
  my = ch * 0.07
  preset = pos isa AbstractString ? lowercase(strip(pos)) : "center"

  bx, by = if preset == "bottom"
    ((cw - box_w) * 0.5, ch - my - box_h)
  elseif preset == "top"
    ((cw - box_w) * 0.5, my)
  elseif preset == "bottom-left"
    (mx, ch - my - box_h)
  elseif preset == "bottom-right"
    (cw - mx - box_w, ch - my - box_h)
  elseif preset == "top-left"
    (mx, my)
  elseif preset == "top-right"
    (cw - mx - box_w, my)
  elseif preset == "left"
    (mx, (ch - box_h) * 0.5)
  elseif preset == "right"
    (cw - mx - box_w, (ch - box_h) * 0.5)
  else # "center", "middle", ""
    ((cw - box_w) * 0.5, (ch - box_h) * 0.5)
  end

  (clamp(bx, 0.0, max(0.0, cw - box_w)), clamp(by, 0.0, max(0.0, ch - box_h)))
end

"""
How `text` lies in the frame of `cut` as clip `clip` shows it at `pos`: its lines,
their widths, the font's measures, and its box `(box_x, box_y, box_w, box_h)`
before the clip's scale. `nothing` when there is nothing to show.
"""
function _text_layout(text::AbstractString, clip::Cuts.Clip, cut::Cuts.Cut, pos)
  isempty(strip(text)) && return nothing
  cw = Float64(cut.width)
  ch = Float64(cut.height)
  (cw <= 0.0 || ch <= 0.0) && return nothing

  font = _clip_font(clip)
  font_raw = font.raw
  font_raw == C_NULL && return nothing

  fsize = max(6.0, isfinite(clip.font_size) ? Float64(clip.font_size) : 48.0)
  max_w = max(20.0, 0.86 * cw)
  lines = _wrap_text(font_raw, text, max_w)
  isempty(lines) && return nothing

  line_widths = Float64[_measure_text(font_raw, line) for line in lines]
  max_line_w = maximum(line_widths)

  metrics = Ref{Skia.sk_font_metrics_t}()
  Skia.sk_font_get_metrics(font_raw, metrics)
  ascent = Float64(-metrics[].ascent)
  descent = Float64(metrics[].descent)
  leading = max(0.0, Float64(metrics[].leading))
  if !isfinite(ascent) || ascent <= 0.0
    ascent = fsize * 0.8
    descent = fsize * 0.25
    leading = 0.0
  end
  line_h = max(fsize * 1.25, ascent + descent + leading)

  pad_x = max(8.0, fsize * 0.42)
  pad_y = max(5.0, fsize * 0.25)
  box_w = max_line_w + 2.0 * pad_x
  box_h = length(lines) * line_h + 2.0 * pad_y
  box_x, box_y = _place_text_box(pos, box_w, box_h, cw, ch)
  (; font, font_raw, fsize, lines, line_widths, ascent, descent, line_h, pad_x, pad_y, box_x, box_y, box_w, box_h)
end

"The scale of clip `clip`: 1 when it has none, or a bad one."
_clip_scale(clip::Cuts.Clip)::Float64 = (isfinite(clip.scale) && clip.scale > 0.0) ? Float64(clip.scale) : 1.0

"Where a text clip's words go when it names no place: a title in the middle, captions as their style says."
function text_pos(clip::Cuts.Clip)
  (clip.pos isa Tuple{Real,Real} || (clip.pos isa AbstractString && !isempty(strip(clip.pos)))) && return clip.pos
  clip.kind == :captions ? (isempty(strip(clip.caption_style)) ? "bottom" : clip.caption_style) : "center"
end

"""
The box that clip `clip` covers in the frame of `cut` at timeline time `t`, as
`(x, y, w, h)` in the frame's pixels, after its scale, move and crop, and cut to
the frame. A video or image needs the size of its pictures, `media_size`: without
it, the box is the whole frame. `nothing` when the clip shows nothing then.
"""
function clip_box(clip::Cuts.Clip, cut::Cuts.Cut, t::Real;
                  media_size::Union{Nothing,Tuple{<:Real,<:Real}}=nothing)
  cw = Float64(cut.width)
  ch = Float64(cut.height)
  (cw <= 0.0 || ch <= 0.0) && return nothing
  sc = _clip_scale(clip)
  x0, y0, x1, y1 = if clip.kind == :text || clip.kind == :captions
    words = clip.kind == :text ? clip.text : (cue = active_cue(clip, Float64(t) - clip.at); cue === nothing ? "" : cue.text)
    l = _text_layout(words, clip, cut, text_pos(clip))
    l === nothing && return nothing
    mx, my = l.box_x + l.box_w * 0.5, l.box_y + l.box_h * 0.5
    (mx - l.box_w * sc * 0.5, my - l.box_h * sc * 0.5, mx + l.box_w * sc * 0.5, my + l.box_h * sc * 0.5)
  elseif media_size === nothing || media_size[1] <= 0 || media_size[2] <= 0
    (0.0, 0.0, cw, ch)
  else
    # As _draw_media_image! places the picture: its layer, cropped, then scaled and moved about the middle
    fx, fy, fw, fh = compute_fit_rect(media_size[1], media_size[2], cw, ch, clip.fit)
    ox, oy = _media_pos_offset(clip.pos, fw * sc, fh * sc, cw, ch)
    lx0, ly0, lx1, ly1 = max(fx, 0.0), max(fy, 0.0), min(fx + fw, cw), min(fy + fh, ch)
    if clip.crop !== nothing
      cl, ct, cr, cb = (isfinite(Float64(c)) ? clamp(Float64(c), 0.0, 1.0) : 0.0 for c in clip.crop)
      lw, lh = lx1 - lx0, ly1 - ly0
      lx0, lx1, ly0, ly1 = lx0 + cl * lw, lx1 - cr * lw, ly0 + ct * lh, ly1 - cb * lh
    end
    place(x, mid, o) = mid + o + sc * (x - mid)
    (place(lx0, cw * 0.5, ox), place(ly0, ch * 0.5, oy), place(lx1, cw * 0.5, ox), place(ly1, ch * 0.5, oy))
  end
  x0, y0, x1, y1 = max(x0, 0.0), max(y0, 0.0), min(x1, cw), min(y1, ch)
  (x1 <= x0 || y1 <= y0) ? nothing : (x0, y0, x1 - x0, y1 - y0)
end

"Shared renderer for `:text` and `:captions` clips onto composition coordinates `0..cut.width × 0..cut.height`."
function _draw_styled_text!(canvas::Ptr{Skia.sk_canvas_t}, text::AbstractString,
                            clip::Cuts.Clip, cut::Cuts.Cut;
                            pos, bg::AbstractString)
  l = _text_layout(text, clip, cut, pos)
  l === nothing && return nothing
  (; font, font_raw, fsize, lines, line_widths, ascent, descent, line_h, pad_x, pad_y, box_x, box_y, box_w, box_h) = l

  sc = (isfinite(clip.scale) && clip.scale > 0.0) ? Float64(clip.scale) : 1.0
  scaled = abs(sc - 1.0) > 1e-4

  if scaled
    Skia.sk_canvas_save(canvas)
    Skia.sk_canvas_translate(canvas, Float32(box_x + box_w * 0.5), Float32(box_y + box_h * 0.5))
    Skia.sk_canvas_scale(canvas, Float32(sc), Float32(sc))
    Skia.sk_canvas_translate(canvas, Float32(-(box_x + box_w * 0.5)), Float32(-(box_y + box_h * 0.5)))
  end

  try
    bg_rgba = isempty(strip(bg)) ? (0x00, 0x00, 0x00, 0x00) : parse_hex_rgba(bg, (0x00, 0x00, 0x00, 0x00))
    has_pill = bg_rgba[4] > 0x00

    if has_pill
      bg_paint = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_antialias(bg_paint, true)
        Skia.sk_paint_set_style(bg_paint, Skia.SK_PAINT_STYLE_FILL)
        Skia.sk_paint_set_color(bg_paint, _rgba_to_skcolor(bg_rgba))
        rad = min(box_h * 0.25, max(5.0, fsize * 0.22))
        pill = Ref(Skia.sk_rect_t(Float32(box_x), Float32(box_y), Float32(box_x + box_w), Float32(box_y + box_h)))
        Skia.sk_canvas_draw_round_rect(canvas, pill, Float32(rad), Float32(rad), bg_paint)
      finally
        Skia.sk_paint_delete(bg_paint)
      end
    end

    fg_rgba = parse_hex_rgba(clip.color, (0xff, 0xff, 0xff, 0xff))
    fg_paint = Skia.sk_paint_new()
    shadow_paint = has_pill ? Ptr{Skia.sk_paint_t}(C_NULL) : Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(fg_paint, true)
      Skia.sk_paint_set_style(fg_paint, Skia.SK_PAINT_STYLE_FILL)
      Skia.sk_paint_set_color(fg_paint, _rgba_to_skcolor(fg_rgba))

      if shadow_paint != C_NULL
        Skia.sk_paint_set_antialias(shadow_paint, true)
        Skia.sk_paint_set_style(shadow_paint, Skia.SK_PAINT_STYLE_FILL)
        Skia.sk_paint_set_color(shadow_paint, 0xb0000000)
      end

      align = lowercase(strip(clip.align))
      shadow_off = max(1.0, fsize * 0.045)
      v_pad = (line_h - (ascent + descent)) * 0.5

      for (i, line) in enumerate(lines)
        isempty(line) && continue
        lw = line_widths[i]
        tx = if align == "left"
          box_x + pad_x
        elseif align == "right"
          box_x + box_w - pad_x - lw
        else
          box_x + (box_w - lw) * 0.5
        end
        ty = box_y + pad_y + (i - 1) * line_h + ascent + v_pad

        str = String(line)
        blob = GC.@preserve str Skia.sk_textblob_make_from_text(pointer(str), Csize_t(ncodeunits(str)), font_raw, Skia.SK_TEXT_ENCODING_UTF8)
        blob == C_NULL && continue
        try
          if shadow_paint != C_NULL
            Skia.sk_canvas_draw_text_blob(canvas, blob, Float32(tx + shadow_off), Float32(ty + shadow_off), shadow_paint)
          end
          Skia.sk_canvas_draw_text_blob(canvas, blob, Float32(tx), Float32(ty), fg_paint)
        finally
          Skia.sk_textblob_unref(blob)
        end
      end
    finally
      Skia.sk_paint_delete(fg_paint)
      shadow_paint != C_NULL && Skia.sk_paint_delete(shadow_paint)
    end
  finally
    scaled && Skia.sk_canvas_restore(canvas)
  end
  nothing
end

"Draw a `:text` clip in composition coordinates."
function draw_text_clip!(canvas::Ptr{Skia.sk_canvas_t}, clip::Cuts.Clip, cut::Cuts.Cut)
  pos = (clip.pos isa Tuple{Real,Real} || (clip.pos isa AbstractString && !isempty(strip(clip.pos)))) ? clip.pos : "center"
  _draw_styled_text!(canvas, clip.text, clip, cut; pos=pos, bg=clip.bg)
end

"Draw a `:captions` clip at clip-local time `local_t` (or an explicit `cue`) in composition coordinates."
function draw_caption_clip!(canvas::Ptr{Skia.sk_canvas_t}, clip::Cuts.Clip, cut::Cuts.Cut,
                            local_t::Real; cue::Union{Nothing,Cuts.CaptionCue}=nothing)
  target = cue !== nothing ? cue : active_cue(clip, local_t)
  target === nothing && return nothing
  pos = if clip.pos isa Tuple{Real,Real} || (clip.pos isa AbstractString && !isempty(strip(clip.pos)))
    clip.pos
  else
    isempty(strip(clip.caption_style)) ? "bottom" : clip.caption_style
  end
  bg = isempty(strip(clip.bg)) ? DEFAULT_CAPTION_BG : clip.bg
  _draw_styled_text!(canvas, target.text, clip, cut; pos=pos, bg=bg)
end

# --- image / video placement & clip compositing --------------------------------------

"Compute center offset `(ox, oy)` for a visual image/video clip with `pos` and scaled size `(sw, sh)`."
function _media_pos_offset(pos, sw::Float64, sh::Float64, cw::Float64, ch::Float64)::Tuple{Float64,Float64}
  if pos isa Tuple{Real,Real}
    ox = isfinite(Float64(pos[1])) ? Float64(pos[1]) : 0.0
    oy = isfinite(Float64(pos[2])) ? Float64(pos[2]) : 0.0
    return (ox, oy)
  end
  if pos isa AbstractString
    preset = lowercase(strip(pos))
    (isempty(preset) || preset == "center" || preset == "middle") && return (0.0, 0.0)
    margin = 0.04 * min(cw, ch)
    left_x = margin + sw * 0.5 - cw * 0.5
    right_x = (cw - margin - sw * 0.5) - cw * 0.5
    top_y = margin + sh * 0.5 - ch * 0.5
    bot_y = (ch - margin - sh * 0.5) - ch * 0.5
    if preset == "top-left"
      return (left_x, top_y)
    elseif preset == "top-right"
      return (right_x, top_y)
    elseif preset == "bottom-left"
      return (left_x, bot_y)
    elseif preset == "bottom-right"
      return (right_x, bot_y)
    elseif preset == "top"
      return (0.0, top_y)
    elseif preset == "bottom"
      return (0.0, bot_y)
    elseif preset == "left"
      return (left_x, 0.0)
    elseif preset == "right"
      return (right_x, 0.0)
    end
  end
  (0.0, 0.0)
end

"Clockwise display rotation in degrees (0, 90, 180, 270) for a frame provider's image of `clip`."
frame_turn(provider, clip::Cuts.Clip) = 0

"Draw a Skia `img` onto `canvas` in composition coordinates with `clip`'s crop, fit, scale, and pos."
function _draw_media_image!(canvas::Ptr{Skia.sk_canvas_t}, img::Ptr{Skia.sk_image_t},
                            clip::Cuts.Clip, cut::Cuts.Cut; turn::Int=0)
  img == C_NULL && return nothing
  iw = Int(Skia.sk_image_get_width(img))
  ih = Int(Skia.sk_image_get_height(img))
  (iw <= 0 || ih <= 0) && return nothing

  uw, uh = (turn == 90 || turn == 270) ? (ih, iw) : (iw, ih)
  cw = Float64(cut.width)
  ch = Float64(cut.height)

  Skia.sk_canvas_save(canvas)
  try
    fx, fy, fw, fh = compute_fit_rect(uw, uh, cw, ch, clip.fit)
    sc = (isfinite(clip.scale) && clip.scale > 0.0) ? Float64(clip.scale) : 1.0
    ox, oy = _media_pos_offset(clip.pos, fw * sc, fh * sc, cw, ch)

    if abs(sc - 1.0) > 1e-4 || abs(ox) > 1e-4 || abs(oy) > 1e-4
      Skia.sk_canvas_translate(canvas, Float32(cw * 0.5 + ox), Float32(ch * 0.5 + oy))
      Skia.sk_canvas_scale(canvas, Float32(sc), Float32(sc))
      Skia.sk_canvas_translate(canvas, Float32(-cw * 0.5), Float32(-ch * 0.5))
    end

    # The layer is the part of the picture that the frame holds: a covering picture is cut to
    # the frame, as the export cuts it. A crop takes its share of each side of the layer, after
    # the scale and the move, so the preview cuts where the export does.
    x0, y0 = max(fx, 0.0), max(fy, 0.0)
    x1, y1 = min(fx + fw, cw), min(fy + fh, ch)
    if clip.crop !== nothing
      cl, ct, cr, cb = clip.crop
      cl_f = isfinite(Float64(cl)) ? clamp(Float64(cl), 0.0, 1.0) : 0.0
      ct_f = isfinite(Float64(ct)) ? clamp(Float64(ct), 0.0, 1.0) : 0.0
      cr_f = isfinite(Float64(cr)) ? clamp(Float64(cr), 0.0, 1.0) : 0.0
      cb_f = isfinite(Float64(cb)) ? clamp(Float64(cb), 0.0, 1.0) : 0.0
      lw, lh = x1 - x0, y1 - y0
      x0, x1 = x0 + cl_f * lw, x1 - cr_f * lw
      y0, y1 = y0 + ct_f * lh, y1 - cb_f * lh
    end
    (x1 <= x0 || y1 <= y0) && return nothing
    layer_rect = Ref(Skia.sk_rect_t(Float32(x0), Float32(y0), Float32(x1), Float32(y1)))
    Skia.sk_canvas_clip_rect_with_operation(canvas, layer_rect, Skia.SK_CLIP_OP_INTERSECT, true)

    paint = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(paint, true)
      src_rect = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(iw), Float32(ih)))
      if turn == 0
        dst_rect = Ref(Skia.sk_rect_t(Float32(fx), Float32(fy), Float32(fx + fw), Float32(fy + fh)))
        Skia.sk_canvas_draw_image_rect(canvas, img, src_rect, dst_rect, Ref(SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_FAST)
      else
        dw, dh = (turn == 90 || turn == 270) ? (fh, fw) : (fw, fh)
        Skia.sk_canvas_translate(canvas, Float32(fx + fw * 0.5), Float32(fy + fh * 0.5))
        Skia.sk_canvas_rotate_radians(canvas, Float32(turn * (pi / 180.0)))
        dst_rect = Ref(Skia.sk_rect_t(Float32(-dw * 0.5), Float32(-dh * 0.5), Float32(dw * 0.5), Float32(dh * 0.5)))
        Skia.sk_canvas_draw_image_rect(canvas, img, src_rect, dst_rect, Ref(SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_FAST)
      end
    finally
      Skia.sk_paint_delete(paint)
    end
  finally
    Skia.sk_canvas_restore(canvas)
  end
  nothing
end

"Draw a clip's visual payload (video frame, image, text, or captions) onto `canvas`."
function _draw_clip_content!(canvas::Ptr{Skia.sk_canvas_t}, clip::Cuts.Clip, cut::Cuts.Cut,
                             t::Float64;
                             frame_provider, image_cache::ImageCache, base_dir::AbstractString)
  if clip.kind == :video
    if frame_provider !== nothing
      src_t = clip.in_pt + (t - clip.at) * clip.speed
      img = frame_provider(clip, src_t)
      if img !== nothing && img != C_NULL
        _draw_media_image!(canvas, img, clip, cut; turn=frame_turn(frame_provider, clip))
      end
    end
  elseif clip.kind == :image
    if !isempty(clip.src)
      path = Media.resolve_path(clip.src, base_dir)
      img = load_image!(image_cache, path)
      img != C_NULL && _draw_media_image!(canvas, img, clip, cut)
    end
  elseif clip.kind == :text
    draw_text_clip!(canvas, clip, cut)
  elseif clip.kind == :captions
    draw_caption_clip!(canvas, clip, cut, t - clip.at)
  end
  nothing
end

"Draw a single visual clip, using a fast direct save/restore when opaque with no fx, or `sk_canvas_save_layer` otherwise."
function _draw_clip!(canvas::Ptr{Skia.sk_canvas_t}, clip::Cuts.Clip, cut::Cuts.Cut,
                     t::Float64, alpha::Float64;
                     frame_provider, image_cache::ImageCache, base_dir::AbstractString)
  (!isfinite(alpha) || alpha <= 1e-4) && return nothing
  a_byte = round(UInt8, clamp(alpha, 0.0, 1.0) * 255.0)
  a_byte == 0x00 && return nothing

  cm = build_color_matrix(clip.fx)
  blur_raw = get(clip.fx, "blur", 0.0)
  blur_sigma = isfinite(blur_raw) ? Float64(blur_raw) : 0.0
  has_blur = blur_sigma > 1e-4

  if a_byte == 0xff && cm === nothing && !has_blur
    Skia.sk_canvas_save(canvas)
    try
      _draw_clip_content!(canvas, clip, cut, t;
                          frame_provider=frame_provider, image_cache=image_cache, base_dir=base_dir)
    finally
      Skia.sk_canvas_restore(canvas)
    end
    return nothing
  end

  cw = Float64(cut.width)
  ch = Float64(cut.height)

  layer_paint = Skia.sk_paint_new()
  cf = C_NULL
  imf = C_NULL
  saved = false

  try
    Skia.sk_paint_set_color(layer_paint, (UInt32(a_byte) << 24) | 0x00ffffff)

    if cm !== nothing
      cf = Skia.sk_colorfilter_new_color_matrix(cm)
      cf != C_NULL && Skia.sk_paint_set_colorfilter(layer_paint, cf)
    end

    if has_blur
      imf = Skia.sk_imagefilter_new_blur(
        Float32(blur_sigma), Float32(blur_sigma),
        Skia.SK_TILE_MODE_CLAMP, C_NULL, C_NULL,
      )
      imf != C_NULL && Skia.sk_paint_set_imagefilter(layer_paint, imf)
    end

    if a_byte == 0xff && cf == C_NULL && imf == C_NULL
      Skia.sk_canvas_save(canvas)
    else
      bounds = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(cw), Float32(ch)))
      Skia.sk_canvas_save_layer(canvas, bounds, layer_paint)
    end
    saved = true

    _draw_clip_content!(canvas, clip, cut, t;
                        frame_provider=frame_provider, image_cache=image_cache, base_dir=base_dir)
  finally
    saved && Skia.sk_canvas_restore(canvas)
    cf != C_NULL && Skia.sk_colorfilter_unref(cf)
    imf != C_NULL && Skia.sk_imagefilter_unref(imf)
    Skia.sk_paint_delete(layer_paint)
  end
  nothing
end

"""
Composite `cut` at timeline time `t` into `dst = (dx, dy, dw, dh)` on `canvas`.
Draws enabled visual clips overlapping `t` in ascending `track_order` (`v1` below `v2`
below `v3`), applying opacity/fades, color matrix, blur, crop, and transforms.
"""
function draw_composition!(canvas::Ptr{Skia.sk_canvas_t}, cut::Cuts.Cut, t::Real,
                           dst::NTuple{4,Float64};
                           frame_provider=nothing,
                           image_cache::Union{Nothing,ImageCache}=nothing,
                           base_dir::AbstractString="",
                           clear_bg::Bool=true)
  dx, dy, dw, dh = dst
  (canvas == C_NULL || !isfinite(dx) || !isfinite(dy) || !isfinite(dw) || !isfinite(dh) ||
   dw <= 0.0 || dh <= 0.0 || cut.width <= 0 || cut.height <= 0) && return nothing

  cw = Float64(cut.width)
  ch = Float64(cut.height)
  tf = Float64(t)
  isfinite(tf) || return nothing

  owns_cache = image_cache === nothing
  cache = owns_cache ? ImageCache() : image_cache

  Skia.sk_canvas_save(canvas)
  try
    dst_rect = Ref(Skia.sk_rect_t(Float32(dx), Float32(dy), Float32(dx + dw), Float32(dy + dh)))
    Skia.sk_canvas_clip_rect_with_operation(canvas, dst_rect, Skia.SK_CLIP_OP_INTERSECT, true)
    Skia.sk_canvas_translate(canvas, Float32(dx), Float32(dy))
    Skia.sk_canvas_scale(canvas, Float32(dw / cw), Float32(dh / ch))

    if clear_bg
      bg_rgba = parse_hex_rgba(cut.bg, (0x00, 0x00, 0x00, 0xff))
      bg_paint = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_style(bg_paint, Skia.SK_PAINT_STYLE_FILL)
        Skia.sk_paint_set_color(bg_paint, _rgba_to_skcolor(bg_rgba))
        comp_rect = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(cw), Float32(ch)))
        Skia.sk_canvas_draw_rect(canvas, comp_rect, bg_paint)
      finally
        Skia.sk_paint_delete(bg_paint)
      end
    end

    active = Tuple{Tuple{Int,Int},Int,Cuts.Clip}[]
    for (idx, clip) in enumerate(cut.clips)
      (!clip.on || clip.kind == :audio || Cuts.is_audio_track(clip.track)) && continue
      clip.dur <= 0.0 && continue
      if clip.at <= tf && tf < clip.at + clip.dur
        push!(active, (Cuts.track_order(clip.track), idx, clip))
      end
    end
    sort!(active; by=item -> (item[1], item[2]))

    for (_, _, clip) in active
      raw_alpha = clip.opacity * fade_alpha(clip, tf)
      (!isfinite(raw_alpha) || raw_alpha <= 1e-4) && continue
      alpha = clamp(raw_alpha, 0.0, 1.0)
      _draw_clip!(canvas, clip, cut, tf, alpha;
                  frame_provider=frame_provider, image_cache=cache, base_dir=base_dir)
    end
  finally
    Skia.sk_canvas_restore(canvas)
    owns_cache && clear!(cache)
  end
  nothing
end

# --- offscreen PNG rendering & pixel inspection --------------------------------------

"Write raw bytes atomically to `path`, creating parent directories as needed."
function _write_bytes_atomic(path::AbstractString, bytes::Vector{UInt8})::String
  target = abspath(String(path))
  parent = dirname(target)
  !isdir(parent) && mkpath(parent)
  tmp_path, tmp_io = mktemp(parent)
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

"Snapshot `surface` and encode it as PNG bytes."
function _encode_surface_png(surface::Ptr{Skia.sk_surface_t},
                             gpu_ctx::Ptr{Skia.gr_direct_context_t}=Ptr{Skia.gr_direct_context_t}(C_NULL))::Vector{UInt8}
  img = Skia.sk_surface_make_image_snapshot(surface)
  img == C_NULL && error("Failed to snapshot Skia surface")
  encoded = Ptr{Skia.sk_data_t}(C_NULL)
  try
    encoded = Skia.sk_encode_png(gpu_ctx, img, Int32(6))
    encoded == C_NULL && error("Failed to encode Skia surface to PNG")
    ptr = Ptr{UInt8}(Skia.sk_data_get_data(encoded))
    sz = Int(Skia.sk_data_get_size(encoded))
    return copy(unsafe_wrap(Array, ptr, sz))
  finally
    encoded != C_NULL && Skia.sk_data_unref(encoded)
    Skia.sk_image_unref(img)
  end
end

"Snapshot `surface`, encode it as PNG, and write it atomically to `out_png`."
function _save_surface_png(surface::Ptr{Skia.sk_surface_t}, out_png::AbstractString;
                           gpu_ctx::Ptr{Skia.gr_direct_context_t}=Ptr{Skia.gr_direct_context_t}(C_NULL))::String
  _write_bytes_atomic(out_png, _encode_surface_png(surface, gpu_ctx))
end

"Run `f(surface, canvas, gpu_ctx)` on a warm Metal offscreen surface when available, falling back to CPU raster."
function with_compose_surface(f, w::Int, h::Int; backend::Symbol=:auto)
  backend in (:auto, :metal, :cpu) || throw(ArgumentError("Use backend=:auto, :metal or :cpu"))
  if backend != :cpu && MiniFBSkia.metal_available()
    ran = Ref(false)
    res = MiniFBSkia.with_metal_surface(w, h; srgb=false) do off
      ran[] = true
      ctx = MiniFBSkia.metal_offscreen_context()
      with_pool() do
        f(off.surface, off.canvas, ctx)
      end
    end
    ran[] && return res
    backend == :metal && error("Failed to allocate Metal offscreen surface ($(w)x$(h))")
  elseif backend == :metal
    error("Metal offscreen surface is unavailable")
  end

  info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL,
    Int32(w), Int32(h),
  ))
  surface = GC.@preserve info Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
  surface == C_NULL && error("Failed to allocate Skia raster surface ($(w)x$(h))")
  try
    return f(surface, Skia.sk_surface_get_canvas(surface), Ptr{Skia.gr_direct_context_t}(C_NULL))
  finally
    Skia.sk_surface_unref(surface)
  end
end

"""
Render `cut` at timeline time `t` onto an offscreen `cut.width × cut.height` RGBA
Skia surface and write a PNG file to `out_png`, returning `abspath(out_png)`.
When `frame_provider` is `nothing`, video frames are decoded headlessly via `ffmpeg`.
"""
function render_frame(cut::Cuts.Cut, t::Real, out_png::AbstractString;
                      base_dir::AbstractString="", frame_provider=nothing,
                      backend::Symbol=:auto)::String
  (cut.width > 0 && cut.height > 0) || error("Invalid cut dimensions: $(cut.width)x$(cut.height)")

  cache = ImageCache()
  owned_frames = Ptr{Skia.sk_image_t}[]
  predecoded = Dict{UInt,Ptr{Skia.sk_image_t}}()
  tf = Float64(t)

  try
    # Decode external video/image files before acquiring the Metal offscreen surface
    # so subprocess/file I/O never yields while holding the native offscreen lock.
    if isfinite(tf)
      for clip in cut.clips
        (!clip.on || clip.kind == :audio || Cuts.is_audio_track(clip.track)) && continue
        (clip.dur <= 0.0 || !(clip.at <= tf && tf < clip.at + clip.dur)) && continue
        raw_alpha = clip.opacity * fade_alpha(clip, tf)
        (!isfinite(raw_alpha) || raw_alpha <= 1e-4) && continue
        if clip.kind == :video && frame_provider === nothing && !isempty(clip.src)
          p = Media.resolve_path(clip.src, base_dir)
          src_t = clip.in_pt + (tf - clip.at) * clip.speed
          img = ffmpeg_frame_image(p, src_t)
          if img != C_NULL
            push!(owned_frames, img)
            predecoded[objectid(clip)] = img
          end
        elseif clip.kind == :image && !isempty(clip.src)
          p = Media.resolve_path(clip.src, base_dir)
          load_image!(cache, p)
        end
      end
    end

    provider = if frame_provider !== nothing
      frame_provider
    else
      (clip::Cuts.Clip, _src_t::Real) -> get(predecoded, objectid(clip), Ptr{Skia.sk_image_t}(C_NULL))
    end

    bytes = with_compose_surface(cut.width, cut.height; backend=backend) do surface, canvas, gpu_ctx
      Skia.sk_canvas_clear(canvas, 0x00000000)
      draw_composition!(canvas, cut, t, (0.0, 0.0, Float64(cut.width), Float64(cut.height));
                        frame_provider=provider, image_cache=cache, base_dir=base_dir, clear_bg=true)
      _encode_surface_png(surface, gpu_ctx)
    end
    return _write_bytes_atomic(out_png, bytes)
  finally
    for img in owned_frames
      img != C_NULL && Skia.sk_image_unref(img)
    end
    clear!(cache)
  end
end

"""
Render a single `:text` clip or a `:captions` `CaptionCue` onto a transparent
`cut.width × cut.height` RGBA Skia surface and write a PNG to `out_png`, returning
`abspath(out_png)`. Used by FFmpeg export for pixel-identical text/caption overlays.
"""
function render_overlay_png(clip::Cuts.Clip, cut::Cuts.Cut, out_png::AbstractString;
                            cue::Union{Nothing,Cuts.CaptionCue}=nothing,
                            backend::Symbol=:auto)::String
  (cut.width > 0 && cut.height > 0) || error("Invalid cut dimensions: $(cut.width)x$(cut.height)")

  bytes = with_compose_surface(cut.width, cut.height; backend=backend) do surface, canvas, gpu_ctx
    Skia.sk_canvas_clear(canvas, 0x00000000)
    if clip.kind == :text
      draw_text_clip!(canvas, clip, cut)
    elseif clip.kind == :captions
      target_cue = cue !== nothing ? cue : (isempty(clip.cues) ? nothing : clip.cues[1])
      if target_cue !== nothing
        draw_caption_clip!(canvas, clip, cut, target_cue.start; cue=target_cue)
      end
    end
    _encode_surface_png(surface, gpu_ctx)
  end
  _write_bytes_atomic(out_png, bytes)
end

"""
Read the `(r, g, b, a)` pixel bytes at 0-based coordinates `(x, y)` from a PNG file
via Skia. Returns unpremultiplied RGBA bytes.
"""
function read_png_pixel(path::AbstractString, x::Integer, y::Integer)::NTuple{4,UInt8}
  p = abspath(String(path))
  isfile(p) || error("PNG file not found: $p")
  img = _decode_image_bytes(read(p))
  img == C_NULL && error("Failed to decode PNG: $p")
  try
    w = Int(Skia.sk_image_get_width(img))
    h = Int(Skia.sk_image_get_height(img))
    (0 <= x < w && 0 <= y < h) || error("Pixel ($x, $y) out of bounds for $(w)x$(h) PNG '$p'")
    one = Ref(Skia.sk_image_info_t(
      C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(1), Int32(1),
    ))
    out = zeros(UInt8, 4)
    ok = GC.@preserve one out Skia.sk_image_read_pixels(
      img, pointer_from_objref(one), pointer(out), Csize_t(4),
      Cint(x), Cint(y), Skia.SK_IMAGE_CACHING_HINT_ALLOW,
    )
    ok || error("Failed to read pixel ($x, $y) from '$p'")
    return (out[1], out[2], out[3], out[4])
  finally
    Skia.sk_image_unref(img)
  end
end

"""
Read all unpremultiplied RGBA pixel bytes from a PNG file via Skia, returning
`(width, height, rgba_bytes)` where pixel `(x, y)` (0-based) starts at
`4 * (y * width + x) + 1`.
"""
function read_png_rgba(path::AbstractString)::Tuple{Int,Int,Vector{UInt8}}
  p = abspath(String(path))
  isfile(p) || error("PNG file not found: $p")
  img = _decode_image_bytes(read(p))
  img == C_NULL && error("Failed to decode PNG: $p")
  try
    w = Int(Skia.sk_image_get_width(img))
    h = Int(Skia.sk_image_get_height(img))
    info = Ref(Skia.sk_image_info_t(
      C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(w), Int32(h),
    ))
    out = Vector{UInt8}(undef, 4 * w * h)
    ok = GC.@preserve info out Skia.sk_image_read_pixels(
      img, pointer_from_objref(info), pointer(out), Csize_t(4 * w),
      Cint(0), Cint(0), Skia.SK_IMAGE_CACHING_HINT_ALLOW,
    )
    ok || error("Failed to read pixels from '$p'")
    return (w, h, out)
  finally
    Skia.sk_image_unref(img)
  end
end
