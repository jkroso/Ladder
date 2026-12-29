# Skia layer compositor and offscreen multi-format renderer for Ladder's image editor.
#
# Composites any `Docs.Art` onto an offscreen RGBA Skia surface (for live canvas
# caching, full-resolution export, histogram/sampling, and agent visual inspection)
# using the exact same rendering path for preview and export.

@use Skia
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl/Interface/fonts" skia_font weight_name
@use "github.com/jkroso/UI.jl/Interface/objc" with_pool
@use "./doc" => Docs
@use "./io" => ImageIO
@use "./filters" => Filters

const SAMPLING_LINEAR = Skia.sk_sampling_options_t(
  Int32(0), false,
  Skia.sk_cubic_resampler_t(0f0, 0f0),
  Skia.SK_FILTER_MODE_LINEAR,
  Skia.SK_MIPMAP_MODE_LINEAR,
)

const SAMPLING_NEAREST = Skia.sk_sampling_options_t(
  Int32(0), false,
  Skia.sk_cubic_resampler_t(0f0, 0f0),
  Skia.SK_FILTER_MODE_NEAREST,
  Skia.SK_MIPMAP_MODE_NONE,
)

const DEFAULT_FONT = "Helvetica Neue"

# --- Skia primitive helpers ----------------------------------------------------------

function _make_raster_surface(w::Int, h::Int)::Ptr{Skia.sk_surface_t}
  ww = max(1, w)
  hh = max(1, h)
  info = Ref(Skia.sk_image_info_t(
    C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL,
    Int32(ww), Int32(hh),
  ))
  surf = GC.@preserve info Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
  surf == C_NULL && error("Failed to allocate Skia raster surface ($(ww)x$(hh))")
  surf
end

"""
Run `f(surface, canvas, gpu_ctx, off)` on a Metal GPU surface when available,
falling back cleanly to a CPU raster surface (`gpu_ctx == C_NULL`, `off === nothing`).
"""
function with_art_surface(f, w::Int, h::Int; backend::Symbol=:auto, use_window_ctx::Bool=false)
  backend in (:auto, :metal, :cpu) || throw(ArgumentError("Use backend=:auto, :metal or :cpu"))
  ww = max(1, w)
  hh = max(1, h)
  if backend != :cpu && MiniFBSkia.metal_available()
    ran = Ref(false)
    res = MiniFBSkia.with_metal_surface(ww, hh; srgb=false, use_window_ctx=use_window_ctx) do off
      ran[] = true
      ctx = use_window_ctx ? MiniFBSkia.metal_window_context() : MiniFBSkia.metal_offscreen_context()
      with_pool() do
        f(off.surface, off.canvas, ctx, off)
      end
    end
    ran[] && return res
    backend == :metal && error("Failed to allocate Metal offscreen surface ($(ww)x$(hh))")
  elseif backend == :metal
    error("Metal offscreen surface is unavailable")
  end

  surf = _make_raster_surface(ww, hh)
  try
    return f(surf, Skia.sk_surface_get_canvas(surf), Ptr{Skia.gr_direct_context_t}(C_NULL), nothing)
  finally
    Skia.sk_surface_unref(surf)
  end
end

function _read_surface_rgba(surface::Ptr{Skia.sk_surface_t}, off, w::Int, h::Int)::Tuple{Vector{UInt8},Int,Int}
  if off !== nothing
    buf = Vector{UInt8}(undef, 4 * w * h)
    ok = MiniFBSkia.metal_offscreen_read!(off, buf; premul=false)
    ok || error("Failed to read RGBA pixels from Metal offscreen surface ($(w)x$(h)).")
    return (buf, w, h)
  end
  snap = Skia.sk_surface_make_image_snapshot(surface)
  snap == C_NULL && error("Failed to snapshot Skia raster surface ($(w)x$(h)).")
  try
    return ImageIO.read_rgba_bytes(snap)
  finally
    Skia.sk_image_unref(snap)
  end
end

_skrect(x::Real, y::Real, w::Real, h::Real) =
  Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h))

function _draw_img_rect!(canvas::Ptr{Skia.sk_canvas_t}, img::Ptr{Skia.sk_image_t},
                         dst_rect::Skia.sk_rect_t, paint::Ptr{Skia.sk_paint_t};
                         src_rect::Union{Nothing,Skia.sk_rect_t}=nothing)
  sw = Int(Skia.sk_image_get_width(img))
  sh = Int(Skia.sk_image_get_height(img))
  sr = Ref(src_rect === nothing ? _skrect(0, 0, sw, sh) : src_rect)
  dr = Ref(dst_rect)
  samp = Ref(SAMPLING_LINEAR)
  GC.@preserve sr dr samp Skia.sk_canvas_draw_image_rect(
    canvas, img, pointer_from_objref(sr), pointer_from_objref(dr),
    pointer_from_objref(samp), paint, Skia.SRC_RECT_CONSTRAINT_FAST,
  )
end

function _compute_fit_rect(src_w::Real, src_h::Real, dst_x::Real, dst_y::Real,
                           dst_w::Real, dst_h::Real, fit::AbstractString)::NTuple{4,Float64}
  sw, sh = Float64(src_w), Float64(src_h)
  dw, dh = Float64(dst_w), Float64(dst_h)
  (sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0) && return (Float64(dst_x), Float64(dst_y), dw, dh)
  f = lowercase(strip(String(fit)))
  if f == "fill"
    return (Float64(dst_x), Float64(dst_y), dw, dh)
  end
  sx = dw / sw
  sy = dh / sh
  sc = f == "cover" ? max(sx, sy) : min(sx, sy)
  w = sw * sc
  h = sh * sc
  (Float64(dst_x) + (dw - w) * 0.5, Float64(dst_y) + (dh - h) * 0.5, w, h)
end

const _CHECKER_NEAREST = Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0), Skia.SK_FILTER_MODE_NEAREST, Skia.sk_mipmap_mode_t(0))
const _CHECKER_TILES = Dict{Tuple{UInt32,UInt32},Ptr{Skia.sk_image_t}}()

__init__() = (empty!(_CHECKER_TILES); nothing)

function _checker_tile(light::UInt32, dark::UInt32)
  get!(_CHECKER_TILES, (light, dark)) do
    pixels = UInt32[light, dark, dark, light]
    info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(2), Int32(2)))
    GC.@preserve info pixels begin
      data = Skia.sk_data_new_with_copy(pointer(pixels), Csize_t(sizeof(pixels)))
      img = Skia.sk_image_new_raster_data(pointer_from_objref(info), data, Csize_t(8))
      Skia.sk_data_unref(data)
      img
    end
  end
end

"Draw a subtle alpha transparency checkerboard inside `rect = (x, y, w, h)`."
function draw_checkerboard!(canvas::Ptr{Skia.sk_canvas_t}, rect::NTuple{4,Float64};
                            cell::Float64=10.0, light::UInt32=0xfff0f0f0, dark::UInt32=0xffd8d8d8)
  x, y, w, h = rect
  (w <= 0 || h <= 0) && return nothing
  cs = Float32(max(4.0, cell))
  tile = _checker_tile(light, dark)
  r = Ref(_skrect(x, y, w, h))
  p = Skia.sk_paint_new()
  m = Ref(Skia.sk_matrix_t(cs, 0f0, Float32(x), 0f0, cs, Float32(y), 0f0, 0f0, 1f0))
  samp = Ref(_CHECKER_NEAREST)
  shader = GC.@preserve m samp Skia.sk_image_make_shader(tile, Skia.sk_tile_mode_t(1), Skia.sk_tile_mode_t(1),
                                                         pointer_from_objref(samp), pointer_from_objref(m))
  try
    Skia.sk_paint_set_shader(p, shader)
    GC.@preserve r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(r), p)
  finally
    shader == C_NULL || Skia.sk_shader_unref(shader)
    Skia.sk_paint_delete(p)
  end
  nothing
end

function _clip_vector_mask!(canvas::Ptr{Skia.sk_canvas_t}, mask::Docs.Mask)
  op = mask.invert ? Skia.SK_CLIP_OP_DIFFERENCE : Skia.SK_CLIP_OP_INTERSECT
  if mask.kind === :rect
    rx, ry, rw, rh = mask.rect
    path = Skia.sk_path_new()
    try
      r = Ref(_skrect(rx, ry, rw, rh))
      rad = Float32(max(0.0, min(mask.radius, min(rw, rh) * 0.5)))
      if rad > 0.0f0
        GC.@preserve r Skia.sk_path_add_rounded_rect(path, pointer_from_objref(r), rad, rad, Skia.SK_PATH_DIRECTION_CW)
      else
        GC.@preserve r Skia.sk_path_add_rect(path, pointer_from_objref(r), Skia.SK_PATH_DIRECTION_CW)
      end
      Skia.sk_canvas_clip_path_with_operation(canvas, path, op, true)
    finally
      Skia.sk_path_delete(path)
    end
  elseif mask.kind === :oval
    rx, ry, rw, rh = mask.rect
    path = Skia.sk_path_new()
    try
      r = Ref(_skrect(rx, ry, rw, rh))
      GC.@preserve r Skia.sk_path_add_oval(path, pointer_from_objref(r), Skia.SK_PATH_DIRECTION_CW)
      Skia.sk_canvas_clip_path_with_operation(canvas, path, op, true)
    finally
      Skia.sk_path_delete(path)
    end
  elseif mask.kind === :path && length(mask.points) >= 3
    path = Skia.sk_path_new()
    try
      Skia.sk_path_move_to(path, Float32(mask.points[1][1]), Float32(mask.points[1][2]))
      for pt in @view mask.points[2:end]
        Skia.sk_path_line_to(path, Float32(pt[1]), Float32(pt[2]))
      end
      Skia.sk_path_close(path)
      Skia.sk_canvas_clip_path_with_operation(canvas, path, op, true)
    finally
      Skia.sk_path_delete(path)
    end
  end
  nothing
end

function _apply_drop_shadow_filter!(paint::Ptr{Skia.sk_paint_t}, sh::Docs.DropShadow)::Ptr{Skia.sk_image_filter_t}
  Docs.is_default(sh) && return Ptr{Skia.sk_image_filter_t}(C_NULL)
  rgba = Filters.parse_hex_rgba(sh.color, (0x00, 0x00, 0x00, 0x66))
  sigma = Float32(max(0.1, sh.blur * 0.5))
  flt = Skia.sk_imagefilter_new_drop_shadow(
    Float32(sh.dx), Float32(sh.dy), sigma, sigma,
    Filters.rgba_to_skcolor(rgba), C_NULL, C_NULL,
  )
  flt != C_NULL && Skia.sk_paint_set_imagefilter(paint, flt)
  flt
end

# --- layer draw routines -------------------------------------------------------------

function _draw_fill_layer!(canvas::Ptr{Skia.sk_canvas_t}, l::Docs.Layer, cw::Int, ch::Int)
  kind, angle, cols = Filters.parse_fill_spec(l.fill_spec)
  paint = Skia.sk_paint_new()
  shader = Ptr{Skia.sk_shader_t}(C_NULL)
  try
    Skia.sk_paint_set_antialias(paint, true)
    r = Ref(_skrect(0, 0, cw, ch))
    if kind === :solid
      Skia.sk_paint_set_color(paint, Filters.rgba_to_skcolor(cols[1]))
    elseif kind === :linear
      rad = deg2rad(angle)
      dx = cos(rad)
      dy = sin(rad)
      cx = cw * 0.5
      cy = ch * 0.5
      len = abs(cw * dx) * 0.5 + abs(ch * dy) * 0.5
      pts = Skia.sk_point_t[
        Skia.sk_point_t(Float32(cx - dx * len), Float32(cy - dy * len)),
        Skia.sk_point_t(Float32(cx + dx * len), Float32(cy + dy * len)),
      ]
      skcols = UInt32[Filters.rgba_to_skcolor(c) for c in cols]
      n = length(skcols)
      pos = Float32[i / (n - 1) for i in 0:n-1]
      shader = GC.@preserve pts skcols pos Skia.sk_shader_new_linear_gradient(
        pointer(pts), pointer(skcols), pointer(pos), Int32(n),
        Skia.SK_TILE_MODE_CLAMP, C_NULL,
      )
      shader != C_NULL && Skia.sk_paint_set_shader(paint, shader)
    elseif kind === :radial
      ctr = Ref(Skia.sk_point_t(Float32(cw * 0.5), Float32(ch * 0.5)))
      rad = Float32(hypot(cw, ch) * 0.5)
      skcols = UInt32[Filters.rgba_to_skcolor(c) for c in cols]
      n = length(skcols)
      pos = Float32[i / (n - 1) for i in 0:n-1]
      shader = GC.@preserve ctr skcols pos Skia.sk_shader_new_radial_gradient(
        pointer_from_objref(ctr), rad, pointer(skcols), pointer(pos), Int32(n),
        Skia.SK_TILE_MODE_CLAMP, C_NULL,
      )
      shader != C_NULL && Skia.sk_paint_set_shader(paint, shader)
    end
    GC.@preserve r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(r), paint)
  finally
    shader != C_NULL && Skia.sk_shader_unref(shader)
    Skia.sk_paint_delete(paint)
  end
  nothing
end

function _draw_image_layer!(canvas::Ptr{Skia.sk_canvas_t}, l::Docs.Layer, cw::Int, ch::Int,
                            cache::ImageIO.ImageCache, base_dir::AbstractString)
  isempty(strip(l.src)) && return nothing
  full = ImageIO.resolve_path(l.src, base_dir)
  img = ImageIO.load_image!(cache, full)
  img == C_NULL && return nothing

  sw = Int(Skia.sk_image_get_width(img))
  sh = Int(Skia.sk_image_get_height(img))
  dw = l.size[1] > 0 ? l.size[1] : Float64(cw)
  dh = l.size[2] > 0 ? l.size[2] : Float64(ch)
  fx, fy, fw, fh = _compute_fit_rect(sw, sh, l.pos[1], l.pos[2], dw, dh, l.fit)

  Skia.sk_canvas_save(canvas)
  try
    cx = l.pos[1] + dw * 0.5
    cy = l.pos[2] + dh * 0.5
    if abs(l.rotate) > 1e-6 || l.flip_h || l.flip_v
      Skia.sk_canvas_translate(canvas, Float32(cx), Float32(cy))
      abs(l.rotate) > 1e-6 && Skia.sk_canvas_rotate_radians(canvas, Float32(deg2rad(l.rotate)))
      (l.flip_h || l.flip_v) && Skia.sk_canvas_scale(canvas, l.flip_h ? -1.0f0 : 1.0f0, l.flip_v ? -1.0f0 : 1.0f0)
      Skia.sk_canvas_translate(canvas, Float32(-cx), Float32(-cy))
    end

    # Effective visible card frame: target box for "cover", fitted rect for "contain"/"fill"
    is_cover = lowercase(l.fit) == "cover"
    bx, by, bw, bh = is_cover ? (l.pos[1], l.pos[2], dw, dh) : (fx, fy, fw, fh)

    # Draw drop shadow first outside any rounded clip
    if !Docs.is_default(l.shadow)
      sp = Skia.sk_paint_new()
      sflt = _apply_drop_shadow_filter!(sp, l.shadow)
      try
        Skia.sk_paint_set_antialias(sp, true)
        Skia.sk_paint_set_color(sp, 0xff000000)
        rr = Ref(_skrect(bx, by, bw, bh))
        rad = Float32(max(0.0, min(l.radius, min(bw, bh) * 0.5)))
        if rad > 0.0f0
          GC.@preserve rr Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(rr), rad, rad, sp)
        else
          GC.@preserve rr Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(rr), sp)
        end
      finally
        sflt != C_NULL && Skia.sk_imagefilter_unref(sflt)
        Skia.sk_paint_delete(sp)
      end
    end

    # Clip to target frame (rounded if radius > 0, or bounding box for cover fit)
    if l.radius > 1e-6
      path = Skia.sk_path_new()
      try
        rr = Ref(_skrect(bx, by, bw, bh))
        rad = Float32(min(l.radius, min(bw, bh) * 0.5))
        GC.@preserve rr Skia.sk_path_add_rounded_rect(path, pointer_from_objref(rr), rad, rad, Skia.SK_PATH_DIRECTION_CW)
        Skia.sk_canvas_clip_path_with_operation(canvas, path, Skia.SK_CLIP_OP_INTERSECT, true)
      finally
        Skia.sk_path_delete(path)
      end
    elseif is_cover
      cr = Ref(_skrect(bx, by, bw, bh))
      GC.@preserve cr Skia.sk_canvas_clip_rect_with_operation(canvas, pointer_from_objref(cr), Skia.SK_CLIP_OP_INTERSECT, true)
    end

    paint = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(paint, true)
      _draw_img_rect!(canvas, img, _skrect(fx, fy, fw, fh), paint)
    finally
      Skia.sk_paint_delete(paint)
    end
  finally
    Skia.sk_canvas_restore(canvas)
  end
  nothing
end

function _draw_adjust_layer!(surface::Ptr{Skia.sk_surface_t}, canvas::Ptr{Skia.sk_canvas_t},
                             l::Docs.Layer, cw::Int, ch::Int, off=nothing)
  adj = l.adjust
  Docs.is_default(adj) && return nothing

  # Snapshot current composite below this adjustment layer (or read RGBA for non-linear tone LUT)
  working = Ptr{Skia.sk_image_t}(C_NULL)
  try
    # 1. Optional non-linear highlights / shadows / vibrance LUT pass
    if Filters.needs_tone_pass(adj)
      rgba, w, h = _read_surface_rgba(surface, off, cw, ch)
      Filters.apply_tone_pass!(rgba, adj)
      working = ImageIO.skimage_from_rgba(rgba, w, h)
      working == C_NULL && return nothing
    else
      working = Skia.sk_surface_make_image_snapshot(surface)
      working == C_NULL && return nothing
    end

    # 2. Draw filtered snapshot back with color matrix + sharpen convolution
    paint = Skia.sk_paint_new()
    cf = Ptr{Skia.sk_color_filter_t}(C_NULL)
    iflt = Ptr{Skia.sk_image_filter_t}(C_NULL)
    try
      Skia.sk_paint_set_antialias(paint, true)
      Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
      mat = Filters.build_color_matrix(adj)
      if mat !== nothing
        cf = GC.@preserve mat Skia.sk_colorfilter_new_color_matrix(pointer(mat))
        cf != C_NULL && Skia.sk_paint_set_colorfilter(paint, cf)
      end
      if adj.sharpen > 1e-6
        s = Float32(clamp(adj.sharpen, 0.0, 2.0) * 0.7)
        kernel = Float32[
          0, -s, 0,
          -s, 1 + 4s, -s,
          0, -s, 0,
        ]
        ksz = Ref(Skia.sk_isize_t(Int32(3), Int32(3)))
        koff = Ref(Skia.sk_ipoint_t(Int32(1), Int32(1)))
        iflt = GC.@preserve kernel ksz koff Skia.sk_imagefilter_new_matrix_convolution(
          pointer_from_objref(ksz), pointer(kernel), 1.0f0, 0.0f0,
          pointer_from_objref(koff), Skia.SK_TILE_MODE_CLAMP, false, C_NULL, C_NULL,
        )
        iflt != C_NULL && Skia.sk_paint_set_imagefilter(paint, iflt)
      end
      _draw_img_rect!(canvas, working, _skrect(0, 0, cw, ch), paint)
    finally
      iflt != C_NULL && Skia.sk_imagefilter_unref(iflt)
      cf != C_NULL && Skia.sk_colorfilter_unref(cf)
      Skia.sk_paint_delete(paint)
    end

    # 3. Optional vignette radial darkening
    if adj.vignette > 1e-6
      v = clamp(adj.vignette, 0.0, 1.0)
      vp = Skia.sk_paint_new()
      vsh = Ptr{Skia.sk_shader_t}(C_NULL)
      try
        ctr = Ref(Skia.sk_point_t(Float32(cw * 0.5), Float32(ch * 0.5)))
        rad = Float32(hypot(cw, ch) * 0.55)
        alpha = round(UInt8, v * 0.85 * 255)
        skcols = UInt32[0x00000000, 0x00000000, (UInt32(alpha) << 24)]
        pos = Float32[0.0f0, 0.45f0, 1.0f0]
        vsh = GC.@preserve ctr skcols pos Skia.sk_shader_new_radial_gradient(
          pointer_from_objref(ctr), rad, pointer(skcols), pointer(pos), Int32(3),
          Skia.SK_TILE_MODE_CLAMP, C_NULL,
        )
        vsh != C_NULL && Skia.sk_paint_set_shader(vp, vsh)
        dst = Ref(_skrect(0, 0, cw, ch))
        GC.@preserve dst Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(dst), vp)
      finally
        vsh != C_NULL && Skia.sk_shader_unref(vsh)
        Skia.sk_paint_delete(vp)
      end
    end
  finally
    working != C_NULL && Skia.sk_image_unref(working)
  end
  nothing
end

function _draw_effect_layer!(surface::Ptr{Skia.sk_surface_t}, canvas::Ptr{Skia.sk_canvas_t},
                             l::Docs.Layer, cw::Int, ch::Int, off=nothing)
  ek = lowercase(l.effect_kind)
  if ek == "solid"
    paint = Skia.sk_paint_new()
    try
      rgba = Filters.parse_hex_rgba(l.effect_color, (0x00, 0x00, 0x00, 0xff))
      Skia.sk_paint_set_color(paint, Filters.rgba_to_skcolor(rgba))
      r = Ref(_skrect(0, 0, cw, ch))
      GC.@preserve r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(r), paint)
    finally
      Skia.sk_paint_delete(paint)
    end
    return nothing
  end

  if ek == "blur"
    snap = Skia.sk_surface_make_image_snapshot(surface)
    snap == C_NULL && return nothing
    try
      sigma = Float32(max(0.5, l.effect_amount * 0.5))
      paint = Skia.sk_paint_new()
      blur = Skia.sk_imagefilter_new_blur(sigma, sigma, Skia.SK_TILE_MODE_CLAMP, C_NULL, C_NULL)
      try
        Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
        blur != C_NULL && Skia.sk_paint_set_imagefilter(paint, blur)
        _draw_img_rect!(canvas, snap, _skrect(0, 0, cw, ch), paint)
      finally
        blur != C_NULL && Skia.sk_imagefilter_unref(blur)
        Skia.sk_paint_delete(paint)
      end
    finally
      Skia.sk_image_unref(snap)
    end
  elseif ek == "pixelate"
    rgba, w, h = _read_surface_rgba(surface, off, cw, ch)
    Filters.pixelate_rgba!(rgba, w, h, max(2, round(Int, l.effect_amount)))
    pix_img = ImageIO.skimage_from_rgba(rgba, w, h)
    if pix_img != C_NULL
      paint = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
        _draw_img_rect!(canvas, pix_img, _skrect(0, 0, cw, ch), paint)
      finally
        Skia.sk_paint_delete(paint)
        Skia.sk_image_unref(pix_img)
      end
    end
  end
  nothing
end

function _draw_shape_layer!(canvas::Ptr{Skia.sk_canvas_t}, l::Docs.Layer)
  sk = lowercase(l.shape_kind)
  Skia.sk_canvas_save(canvas)
  try
    if abs(l.rotate) > 1e-6 && !(sk in ("line", "arrow"))
      cx = l.pos[1] + l.size[1] * 0.5
      cy = l.pos[2] + l.size[2] * 0.5
      Skia.sk_canvas_translate(canvas, Float32(cx), Float32(cy))
      Skia.sk_canvas_rotate_radians(canvas, Float32(deg2rad(l.rotate)))
      Skia.sk_canvas_translate(canvas, Float32(-cx), Float32(-cy))
    end

    # Fill (for rect / oval)
    if !isempty(strip(l.fill_color)) && sk in ("rect", "oval")
      fp = Skia.sk_paint_new()
      sflt = _apply_drop_shadow_filter!(fp, l.shadow)
      try
        Skia.sk_paint_set_antialias(fp, true)
        Skia.sk_paint_set_style(fp, Skia.SK_PAINT_STYLE_FILL)
        Skia.sk_paint_set_color(fp, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(l.fill_color)))
        r = Ref(_skrect(l.pos[1], l.pos[2], l.size[1], l.size[2]))
        if sk == "rect"
          rad = Float32(max(0.0, l.radius))
          if rad > 0.0f0
            GC.@preserve r Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(r), rad, rad, fp)
          else
            GC.@preserve r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(r), fp)
          end
        else
          GC.@preserve r Skia.sk_canvas_draw_oval(canvas, pointer_from_objref(r), fp)
        end
      finally
        sflt != C_NULL && Skia.sk_imagefilter_unref(sflt)
        Skia.sk_paint_delete(fp)
      end
    end

    # Stroke
    if !isempty(strip(l.stroke_color)) && l.stroke_width > 0
      sp = Skia.sk_paint_new()
      pe = Ptr{Skia.sk_path_effect_t}(C_NULL)
      sflt = isempty(strip(l.fill_color)) ? _apply_drop_shadow_filter!(sp, l.shadow) : Ptr{Skia.sk_image_filter_t}(C_NULL)
      try
        Skia.sk_paint_set_antialias(sp, true)
        Skia.sk_paint_set_style(sp, Skia.SK_PAINT_STYLE_STROKE)
        Skia.sk_paint_set_stroke_width(sp, Float32(l.stroke_width))
        Skia.sk_paint_set_stroke_cap(sp, Skia.SK_STROKE_CAP_ROUND)
        Skia.sk_paint_set_stroke_join(sp, Skia.SK_STROKE_JOIN_ROUND)
        Skia.sk_paint_set_color(sp, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(l.stroke_color)))
        if !isempty(l.dash)
          iv = Float32[Float32(max(0.5, d)) for d in l.dash]
          length(iv) == 1 && push!(iv, iv[1])
          pe = GC.@preserve iv Skia.sk_path_effect_create_dash(pointer(iv), Int32(length(iv)), 0.0f0)
          pe != C_NULL && Skia.sk_paint_set_path_effect(sp, pe)
        end

        if sk == "rect"
          r = Ref(_skrect(l.pos[1], l.pos[2], l.size[1], l.size[2]))
          rad = Float32(max(0.0, l.radius))
          if rad > 0.0f0
            GC.@preserve r Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(r), rad, rad, sp)
          else
            GC.@preserve r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(r), sp)
          end
        elseif sk == "oval"
          r = Ref(_skrect(l.pos[1], l.pos[2], l.size[1], l.size[2]))
          GC.@preserve r Skia.sk_canvas_draw_oval(canvas, pointer_from_objref(r), sp)
        elseif sk == "line" || sk == "arrow"
          x1, y1 = l.p1
          x2, y2 = l.p2
          Skia.sk_canvas_draw_line(canvas, Float32(x1), Float32(y1), Float32(x2), Float32(y2), sp)
          if sk == "arrow"
            dx = x2 - x1
            dy = y2 - y1
            len = hypot(dx, dy)
            if len > 1e-3
              ang = atan(dy, dx)
              head = max(12.0, l.stroke_width * 4.0)
              spread = 0.45
              ax1 = x2 - head * cos(ang - spread)
              ay1 = y2 - head * sin(ang - spread)
              ax2 = x2 - head * cos(ang + spread)
              ay2 = y2 - head * sin(ang + spread)
              Skia.sk_canvas_draw_line(canvas, Float32(x2), Float32(y2), Float32(ax1), Float32(ay1), sp)
              Skia.sk_canvas_draw_line(canvas, Float32(x2), Float32(y2), Float32(ax2), Float32(ay2), sp)
            end
          end
        end
      finally
        sflt != C_NULL && Skia.sk_imagefilter_unref(sflt)
        pe != C_NULL && Skia.sk_path_effect_unref(pe)
        Skia.sk_paint_delete(sp)
      end
    end
  finally
    Skia.sk_canvas_restore(canvas)
  end
  nothing
end

function _measure_str(font_raw::Ptr{Skia.sk_font_t}, s::AbstractString)::Float64
  isempty(s) && return 0.0
  str = String(s)
  GC.@preserve str Float64(Skia.sk_font_measure_text(
    font_raw, pointer(str), UInt64(ncodeunits(str)),
    Skia.SK_TEXT_ENCODING_UTF8, C_NULL, C_NULL,
  ))
end

function _draw_text_layer!(canvas::Ptr{Skia.sk_canvas_t}, l::Docs.Layer)
  isempty(l.text) && return nothing
  family = isempty(strip(l.font)) ? DEFAULT_FONT : strip(l.font)
  fsize = max(6.0, l.font_size)
  sub = l.font_weight == 400 ? "" : weight_name(l.font_weight)
  sf = skia_font(family, px(fsize), sub)
  font_raw = sf.raw

  lines = String.(split(replace(l.text, "\r\n" => "\n", "\r" => "\n"), '\n'))
  widths = [_measure_str(font_raw, ln) for ln in lines]
  max_w = maximum(widths; init=0.0)
  line_h = fsize * 1.28
  text_h = line_h * length(lines)
  pad_v, pad_h = l.pad
  box_w = l.size[1] > 0 ? l.size[1] : (max_w + 2 * pad_h)
  box_h = l.size[2] > 0 ? l.size[2] : (text_h + 2 * pad_v)

  Skia.sk_canvas_save(canvas)
  try
    if abs(l.rotate) > 1e-6
      cx = l.pos[1] + box_w * 0.5
      cy = l.pos[2] + box_h * 0.5
      Skia.sk_canvas_translate(canvas, Float32(cx), Float32(cy))
      Skia.sk_canvas_rotate_radians(canvas, Float32(deg2rad(l.rotate)))
      Skia.sk_canvas_translate(canvas, Float32(-cx), Float32(-cy))
    end

    if !isempty(strip(l.bg))
      bp = Skia.sk_paint_new()
      sflt = _apply_drop_shadow_filter!(bp, l.shadow)
      try
        Skia.sk_paint_set_antialias(bp, true)
        Skia.sk_paint_set_color(bp, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(l.bg)))
        r = Ref(_skrect(l.pos[1], l.pos[2], box_w, box_h))
        rad = Float32(max(0.0, l.radius))
        if rad > 0.0f0
          GC.@preserve r Skia.sk_canvas_draw_round_rect(canvas, pointer_from_objref(r), rad, rad, bp)
        else
          GC.@preserve r Skia.sk_canvas_draw_rect(canvas, pointer_from_objref(r), bp)
        end
      finally
        sflt != C_NULL && Skia.sk_imagefilter_unref(sflt)
        Skia.sk_paint_delete(bp)
      end
    end

    tp = Skia.sk_paint_new()
    sflt = isempty(strip(l.bg)) ? _apply_drop_shadow_filter!(tp, l.shadow) : Ptr{Skia.sk_image_filter_t}(C_NULL)
    try
      Skia.sk_paint_set_antialias(tp, true)
      Skia.sk_paint_set_color(tp, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(l.color, (0xff, 0xff, 0xff, 0xff))))
      for (i, ln) in enumerate(lines)
        isempty(ln) && continue
        lw = widths[i]
        tx = if l.align == "center"
          l.pos[1] + (box_w - lw) * 0.5
        elseif l.align == "right"
          l.pos[1] + box_w - pad_h - lw
        else
          l.pos[1] + pad_h
        end
        ty = l.pos[2] + pad_v + (i - 1) * line_h + fsize * 0.92
        GC.@preserve ln Skia.sk_canvas_draw_simple_text(
          canvas, pointer(ln), UInt64(ncodeunits(ln)),
          Skia.SK_TEXT_ENCODING_UTF8, Float32(tx), Float32(ty), font_raw, tp,
        )
      end
    finally
      sflt != C_NULL && Skia.sk_imagefilter_unref(sflt)
      Skia.sk_paint_delete(tp)
    end
  finally
    Skia.sk_canvas_restore(canvas)
  end
  nothing
end

function _draw_badge_layer!(canvas::Ptr{Skia.sk_canvas_t}, l::Docs.Layer)
  cx, cy = l.pos
  rad = max(8.0, l.badge_size * 0.5)
  bg_hex = isempty(strip(l.bg)) ? "#ef4444" : l.bg
  bp = Skia.sk_paint_new()
  sflt = _apply_drop_shadow_filter!(bp, Docs.is_default(l.shadow) ? Docs.DropShadow(0.0, 2.0, 6.0, "#00000044") : l.shadow)
  try
    Skia.sk_paint_set_antialias(bp, true)
    Skia.sk_paint_set_color(bp, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(bg_hex)))
    Skia.sk_canvas_draw_circle(canvas, Float32(cx), Float32(cy), Float32(rad), bp)
  finally
    sflt != C_NULL && Skia.sk_imagefilter_unref(sflt)
    Skia.sk_paint_delete(bp)
  end

  txt = l.badge
  isempty(txt) && return nothing
  fsize = rad * 1.15
  sf = skia_font(DEFAULT_FONT, px(fsize), weight_name(700))
  font_raw = sf.raw
  tw = _measure_str(font_raw, txt)
  tp = Skia.sk_paint_new()
  try
    Skia.sk_paint_set_antialias(tp, true)
    Skia.sk_paint_set_color(tp, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(l.color, (0xff, 0xff, 0xff, 0xff))))
    tx = cx - tw * 0.5
    ty = cy + fsize * 0.36
    GC.@preserve txt Skia.sk_canvas_draw_simple_text(
      canvas, pointer(txt), UInt64(ncodeunits(txt)),
      Skia.SK_TEXT_ENCODING_UTF8, Float32(tx), Float32(ty), font_raw, tp,
    )
  finally
    Skia.sk_paint_delete(tp)
  end
  nothing
end

function _draw_stroke_layer!(canvas::Ptr{Skia.sk_canvas_t}, l::Docs.Layer)
  isempty(l.points) && return nothing
  path = Skia.sk_path_new()
  paint = Skia.sk_paint_new()
  mflt = Ptr{Skia.sk_mask_filter_t}(C_NULL)
  try
    Skia.sk_paint_set_antialias(paint, true)
    Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_width(paint, Float32(max(0.5, l.stroke_width)))
    Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
    Skia.sk_paint_set_stroke_join(paint, Skia.SK_STROKE_JOIN_ROUND)
    Skia.sk_paint_set_color(paint, Filters.rgba_to_skcolor(Filters.parse_hex_rgba(l.stroke_color, (0xef, 0x44, 0x44, 0xff))))
    if l.softness > 1e-6
      sigma = Float32(l.softness * max(2.0, l.stroke_width * 0.45))
      mflt = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, sigma, true)
      mflt != C_NULL && Skia.sk_paint_set_maskfilter(paint, mflt)
    end
    pts = l.points
    if length(pts) == 1
      Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_FILL)
      Skia.sk_canvas_draw_circle(canvas, Float32(pts[1][1]), Float32(pts[1][2]), Float32(l.stroke_width * 0.5), paint)
    else
      Skia.sk_path_move_to(path, Float32(pts[1][1]), Float32(pts[1][2]))
      if length(pts) == 2
        Skia.sk_path_line_to(path, Float32(pts[2][1]), Float32(pts[2][2]))
      else
        for i in 2:length(pts)-1
          mx = (pts[i][1] + pts[i+1][1]) * 0.5
          my = (pts[i][2] + pts[i+1][2]) * 0.5
          Skia.sk_path_quad_to(path, Float32(pts[i][1]), Float32(pts[i][2]), Float32(mx), Float32(my))
        end
        Skia.sk_path_line_to(path, Float32(pts[end][1]), Float32(pts[end][2]))
      end
      Skia.sk_canvas_draw_path(canvas, path, paint)
    end
  finally
    mflt != C_NULL && Skia.sk_maskfilter_unref(mflt)
    Skia.sk_paint_delete(paint)
    Skia.sk_path_delete(path)
  end
  nothing
end

function _draw_single_layer!(surface::Ptr{Skia.sk_surface_t}, canvas::Ptr{Skia.sk_canvas_t},
                             l::Docs.Layer, cw::Int, ch::Int,
                             cache::ImageIO.ImageCache, base_dir::AbstractString, off=nothing)
  l.on || return nothing
  op = clamp(l.opacity, 0.0, 1.0)
  op <= 1e-4 && return nothing

  # Adjustment & effect layers sample the underlying composite surface first
  needs_alpha_mask = l.mask.kind === :alpha && !isempty(strip(l.mask.src))
  needs_vec_mask = l.mask.kind in (:rect, :oval, :path)
  needs_layer_iso = op < 0.999 || l.blend != "normal" || needs_alpha_mask

  Skia.sk_canvas_save(canvas)
  try
    needs_vec_mask && _clip_vector_mask!(canvas, l.mask)

    if needs_layer_iso
      lp = Skia.sk_paint_new()
      try
        Skia.sk_paint_set_color(lp, (UInt32(round(UInt8, op * 255)) << 24) | 0x00ffffff)
        Skia.sk_paint_set_blend_mode(lp, Filters.blend_mode_skia(l.blend))
        Skia.sk_canvas_save_layer(canvas, C_NULL, lp)
      finally
        Skia.sk_paint_delete(lp)
      end
    end

    if l.kind === :fill
      _draw_fill_layer!(canvas, l, cw, ch)
    elseif l.kind === :image
      _draw_image_layer!(canvas, l, cw, ch, cache, base_dir)
    elseif l.kind === :adjust
      _draw_adjust_layer!(surface, canvas, l, cw, ch, off)
    elseif l.kind === :effect
      _draw_effect_layer!(surface, canvas, l, cw, ch, off)
    elseif l.kind === :shape
      _draw_shape_layer!(canvas, l)
    elseif l.kind === :text
      _draw_text_layer!(canvas, l)
    elseif l.kind === :badge
      _draw_badge_layer!(canvas, l)
    elseif l.kind === :stroke
      _draw_stroke_layer!(canvas, l)
    end

    # Apply alpha matte image mask using DST_IN (or DST_OUT if inverted)
    if needs_alpha_mask
      mpath = ImageIO.resolve_path(l.mask.src, base_dir)
      mimg = ImageIO.load_image!(cache, mpath)
      if mimg != C_NULL
        mp = Skia.sk_paint_new()
        try
          Skia.sk_paint_set_blend_mode(mp, l.mask.invert ? Skia.SK_BLEND_MODE_DSTOUT : Skia.SK_BLEND_MODE_DSTIN)
          dst_r = if l.kind === :image
            dw = l.size[1] > 0 ? l.size[1] : Float64(cw)
            dh = l.size[2] > 0 ? l.size[2] : Float64(ch)
            _skrect(l.pos[1], l.pos[2], dw, dh)
          else
            _skrect(0, 0, cw, ch)
          end
          _draw_img_rect!(canvas, mimg, dst_r, mp)
        finally
          Skia.sk_paint_delete(mp)
        end
      end
    end

    needs_layer_iso && Skia.sk_canvas_restore(canvas)
  finally
    Skia.sk_canvas_restore(canvas)
  end
  nothing
end

# --- full composition & export entry points ------------------------------------------

"""
Composite `art` (and optional crop/rotate/flip/downscale pass) onto a single
Metal or CPU Skia surface and invoke `f(surface, gpu_ctx, off, w, h)` while the
surface and context remain live.
"""
function _render_art_on_surface(f, art::Docs.Art;
                                base_dir::AbstractString="",
                                image_cache::Union{Nothing,ImageIO.ImageCache}=nothing,
                                apply_crop::Bool=true,
                                skip_edits::Bool=false,
                                max_side::Int=0,
                                backend::Symbol=:auto,
                                use_window_ctx::Bool=false)
  cw = max(1, art.width)
  ch = max(1, art.height)
  owned_cache = image_cache === nothing
  cache = owned_cache ? ImageIO.ImageCache() : image_cache

  has_xform = apply_crop && (art.crop !== nothing || abs(art.rotate) > 1e-6 || art.flip_h || art.flip_v)
  ow, oh = apply_crop ? Docs.output_size(art) : (cw, ch)
  scale = (max_side > 0 && max(ow, oh) > max_side) ? (max_side / max(ow, oh)) : 1.0
  fw = max(1, round(Int, ow * scale))
  fh = max(1, round(Int, oh * scale))

  try
    return with_art_surface(cw, ch; backend=backend, use_window_ctx=use_window_ctx) do base_surf, canvas, gpu_ctx, base_off
      bg_col = Filters.rgba_to_skcolor(Filters.parse_hex_rgba(art.bg, (0x00, 0x00, 0x00, 0x00)))
      Skia.sk_canvas_clear(canvas, bg_col)

      if skip_edits
        # Before view: draw only the first visible image layer without masks/shadows
        idx = findfirst(l -> l.kind === :image, art.layers)
        if idx !== nothing
          orig = Docs.clone_layer(art.layers[idx])
          orig.on = true
          orig.mask = Docs.Mask()
          orig.shadow = Docs.DropShadow()
          orig.radius = 0.0
          _draw_single_layer!(base_surf, canvas, orig, cw, ch, cache, base_dir, base_off)
        end
      else
        for l in art.layers
          _draw_single_layer!(base_surf, canvas, l, cw, ch, cache, base_dir, base_off)
        end
      end

      if !has_xform && scale >= 0.9999
        return f(base_surf, gpu_ctx, base_off, cw, ch)
      end

      base_img = Skia.sk_surface_make_image_snapshot(base_surf)
      base_img == C_NULL && error("Failed to snapshot rendered Art surface.")
      # Keep second pass on the exact same backend & Metal GrDirectContext (GPU-to-GPU)
      out_backend = base_off === nothing ? :cpu : :metal
      try
        return with_art_surface(fw, fh; backend=out_backend, use_window_ctx=use_window_ctx) do out_surf, oc, out_gpu_ctx, out_off
          Skia.sk_canvas_clear(oc, bg_col)
          Skia.sk_canvas_save(oc)
          cx, cy, r_w, r_h = if apply_crop && art.crop !== nothing
            art.crop
          else
            (0.0, 0.0, Float64(cw), Float64(ch))
          end

          # Map cropped region into output surface center with rotation & flip
          Skia.sk_canvas_translate(oc, Float32(fw * 0.5), Float32(fh * 0.5))
          Skia.sk_canvas_scale(oc, Float32(scale), Float32(scale))
          if apply_crop
            (art.flip_h || art.flip_v) && Skia.sk_canvas_scale(oc, art.flip_h ? -1.0f0 : 1.0f0, art.flip_v ? -1.0f0 : 1.0f0)
            abs(art.rotate) > 1e-6 && Skia.sk_canvas_rotate_radians(oc, Float32(deg2rad(art.rotate)))
          end

          paint = Skia.sk_paint_new()
          try
            Skia.sk_paint_set_antialias(paint, true)
            _draw_img_rect!(oc, base_img, _skrect(-r_w * 0.5, -r_h * 0.5, r_w, r_h), paint;
                            src_rect=_skrect(cx, cy, r_w, r_h))
          finally
            Skia.sk_paint_delete(paint)
          end
          Skia.sk_canvas_restore(oc)
          return f(out_surf, out_gpu_ctx, out_off, fw, fh)
        end
      finally
        Skia.sk_image_unref(base_img)
      end
    end
  finally
    owned_cache && ImageIO.clear!(cache)
  end
end

"""
Render `art` into `(img, is_gpu)`, where `img` is an owned `Ptr{Skia.sk_image_t}`
(caller must unref) and `is_gpu` reports whether `img` is backed by a live Metal
GPU texture on the window context.
Throws `ArgumentError` if `keep_gpu=true` with `use_window_ctx=false`.
"""
function render_art_to_skimage_with_flag(art::Docs.Art;
                                         base_dir::AbstractString="",
                                         image_cache::Union{Nothing,ImageIO.ImageCache}=nothing,
                                         apply_crop::Bool=true,
                                         skip_edits::Bool=false,
                                         max_side::Int=0,
                                         backend::Symbol=:auto,
                                         keep_gpu::Bool=false,
                                         use_window_ctx::Bool=keep_gpu)::Tuple{Ptr{Skia.sk_image_t},Bool}
  keep_gpu && !use_window_ctx && throw(ArgumentError(
    "keep_gpu=true requires use_window_ctx=true (offscreen Metal SkImages cannot outlive OFFSCREEN_LOCK)"))
  _render_art_on_surface(art; base_dir, image_cache, apply_crop, skip_edits, max_side,
                         backend, use_window_ctx) do surf, _, off, w, h
    if off !== nothing && !keep_gpu
      buf = Vector{UInt8}(undef, 4 * w * h)
      ok = MiniFBSkia.metal_offscreen_read!(off, buf; premul=true)
      ok || error("Failed to read RGBA pixels from Metal offscreen surface ($(w)x$(h)).")
      img = ImageIO.skimage_from_rgba(buf, w, h; premul=true)
      img == C_NULL && error("Failed to construct raster SkImage from Metal render ($(w)x$(h)).")
      return (img, false)
    end
    img = Skia.sk_surface_make_image_snapshot(surf)
    img == C_NULL && error("Failed to snapshot rendered Art surface.")
    return (img, off !== nothing && keep_gpu)
  end
end

"""
Render `art` into an owned `Ptr{Skia.sk_image_t}` (caller must unref).
- `apply_crop=true` applies `art.crop`, `art.rotate`, and `art.flip_h`/`art.flip_v`.
- `skip_edits=true` renders only the bottom base `:image` layer (for Before/After compare).
- `max_side > 0` downscales proportionally so `max(w, h) <= max_side`.
- `keep_gpu=true` returns a Metal GPU-resident `SkImage` on the window context (main thread only)
  when Metal is available; `keep_gpu=false` (default) materializes a portable raster `SkImage`.
"""
function render_art_to_skimage(art::Docs.Art;
                               base_dir::AbstractString="",
                               image_cache::Union{Nothing,ImageIO.ImageCache}=nothing,
                               apply_crop::Bool=true,
                               skip_edits::Bool=false,
                               max_side::Int=0,
                               backend::Symbol=:auto,
                               keep_gpu::Bool=false,
                               use_window_ctx::Bool=keep_gpu)::Ptr{Skia.sk_image_t}
  render_art_to_skimage_with_flag(art; base_dir, image_cache, apply_crop, skip_edits,
                                  max_side, backend, keep_gpu, use_window_ctx)[1]
end

"Read unpremultiplied RGBA8888 bytes `(rgba, w, h)` from either a raster or Metal GPU `SkImage`."
function read_skimage_rgba(img::Ptr{Skia.sk_image_t}; use_window_ctx::Bool=false)::Tuple{Vector{UInt8},Int,Int}
  img == C_NULL && return (UInt8[], 0, 0)
  use_window_ctx || return ImageIO.read_rgba_bytes(img)
  iw = Int(Skia.sk_image_get_width(img))
  ih = Int(Skia.sk_image_get_height(img))
  (iw > 0 && ih > 0) || return (UInt8[], 0, 0)
  with_art_surface(iw, ih; backend=:metal, use_window_ctx=true) do surf, c, _, off
    Skia.sk_canvas_clear(c, UInt32(0))
    paint = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
      sr = Ref(_skrect(0, 0, iw, ih))
      dr = Ref(_skrect(0, 0, iw, ih))
      samp = Ref(SAMPLING_NEAREST)
      GC.@preserve sr dr samp Skia.sk_canvas_draw_image_rect(
        c, img, pointer_from_objref(sr), pointer_from_objref(dr),
        pointer_from_objref(samp), paint, Skia.SRC_RECT_CONSTRAINT_FAST,
      )
    finally
      Skia.sk_paint_delete(paint)
    end
    _read_surface_rgba(surf, off, iw, ih)
  end
end

"Read a single unpremultiplied RGBA8888 pixel `(r, g, b, a)` at 0-based `(x, y)` from either a raster or Metal GPU `SkImage`."
function read_skimage_pixel(img::Ptr{Skia.sk_image_t}, x::Integer, y::Integer;
                            use_window_ctx::Bool=false)::Union{Nothing,NTuple{4,UInt8}}
  img == C_NULL && return nothing
  use_window_ctx || return ImageIO.read_rgba_pixel(img, x, y)
  w = Int(Skia.sk_image_get_width(img))
  h = Int(Skia.sk_image_get_height(img))
  (w > 0 && h > 0) || return nothing
  px_x = clamp(Int(x), 0, w - 1)
  px_y = clamp(Int(y), 0, h - 1)
  with_art_surface(1, 1; backend=:metal, use_window_ctx=true) do _, c, _, off
    Skia.sk_canvas_clear(c, UInt32(0))
    paint = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
      sr = Ref(_skrect(px_x, px_y, 1, 1))
      dr = Ref(_skrect(0, 0, 1, 1))
      samp = Ref(SAMPLING_NEAREST)
      GC.@preserve sr dr samp Skia.sk_canvas_draw_image_rect(
        c, img, pointer_from_objref(sr), pointer_from_objref(dr),
        pointer_from_objref(samp), paint, Skia.SRC_RECT_CONSTRAINT_STRICT,
      )
    finally
      Skia.sk_paint_delete(paint)
    end
    buf = Vector{UInt8}(undef, 4)
    ok = MiniFBSkia.metal_offscreen_read!(off, buf; premul=false)
    ok ? (buf[1], buf[2], buf[3], buf[4]) : nothing
  end
end

"Downscale an already-rendered `Skia.sk_image_t` to at most `max_side` and return unpremultiplied `(rgba, w, h)`."
function downscale_rgba(img::Ptr{Skia.sk_image_t}, max_side::Int=256;
                        backend::Symbol=:auto, use_window_ctx::Bool=false)::Tuple{Vector{UInt8},Int,Int}
  img == C_NULL && return (UInt8[], 0, 0)
  iw = Int(Skia.sk_image_get_width(img))
  ih = Int(Skia.sk_image_get_height(img))
  (iw > 0 && ih > 0) || return (UInt8[], 0, 0)
  if max_side <= 0 || max(iw, ih) <= max_side
    return read_skimage_rgba(img; use_window_ctx=use_window_ctx)
  end
  scale = max_side / max(iw, ih)
  fw = max(1, round(Int, iw * scale))
  fh = max(1, round(Int, ih * scale))
  eff_backend = use_window_ctx ? :metal : backend
  with_art_surface(fw, fh; backend=eff_backend, use_window_ctx=use_window_ctx) do surf, c, _, off
    Skia.sk_canvas_clear(c, UInt32(0))
    paint = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_antialias(paint, true)
      _draw_img_rect!(c, img, _skrect(0.0, 0.0, Float64(fw), Float64(fh)), paint;
                      src_rect=_skrect(0.0, 0.0, Float64(iw), Float64(ih)))
    finally
      Skia.sk_paint_delete(paint)
    end
    _read_surface_rgba(surf, off, fw, fh)
  end
end

"Render `art` into raw unpremultiplied RGBA8888 bytes `(rgba, w, h)`."
function render_art_rgba(art::Docs.Art;
                         base_dir::AbstractString="",
                         image_cache::Union{Nothing,ImageIO.ImageCache}=nothing,
                         apply_crop::Bool=true,
                         skip_edits::Bool=false,
                         max_side::Int=0,
                         backend::Symbol=:auto)::Tuple{Vector{UInt8},Int,Int}
  _render_art_on_surface(art; base_dir, image_cache, apply_crop, skip_edits, max_side,
                         backend, use_window_ctx=false) do surf, _, off, w, h
    _read_surface_rgba(surf, off, w, h)
  end
end

"Render `art` and encode to `format` (`png`, `jpg`, `webp`, `heic`, `tiff`, `bmp`) bytes."
function encode_art_bytes(art::Docs.Art;
                          format::AbstractString="png",
                          quality::Integer=90,
                          base_dir::AbstractString="",
                          image_cache::Union{Nothing,ImageIO.ImageCache}=nothing,
                          max_side::Int=0,
                          backend::Symbol=:auto)::Vector{UInt8}
  _render_art_on_surface(art; base_dir, image_cache, apply_crop=true, max_side=max_side,
                         backend, use_window_ctx=false) do surf, gpu_ctx, _, _, _
    img = Skia.sk_surface_make_image_snapshot(surf)
    img == C_NULL && error("Failed to snapshot rendered Art surface.")
    try
      return ImageIO.encode_skimage(img, format; quality=quality, ctx=gpu_ctx)
    finally
      Skia.sk_image_unref(img)
    end
  end
end

"Render and atomically export `art` to `out_path`. Format defaults to `out_path`'s extension."
function export_art(art::Docs.Art, out_path::AbstractString;
                    format::AbstractString="",
                    quality::Integer=90,
                    base_dir::AbstractString="",
                    image_cache::Union{Nothing,ImageIO.ImageCache}=nothing,
                    max_side::Int=0,
                    backend::Symbol=:auto)::String
  fmt = isempty(strip(format)) ? lstrip(lowercase(splitext(String(out_path))[2]), '.') : String(format)
  isempty(fmt) && (fmt = "png")
  bytes = encode_art_bytes(art; format=fmt, quality=quality, base_dir=base_dir, image_cache=image_cache, max_side=max_side, backend=backend)
  ImageIO.write_bytes_atomic(out_path, bytes)
end
