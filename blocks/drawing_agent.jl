# What Ladder's drawing components (`SketchView` and `CanvasView`) say to an
# agent, and the functions they offer in the agent's Julia REPL (`for_agents.jl`).
#
# Every mutating tool runs on the main thread via `on_main`, writes through the
# view's live Markdown block (`commit!`, sharing `⌘Z` undo), and returns plain
# serializable values (Dicts, Vectors, Strings, Numbers).

@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "../agent/session" agent_looks
@use "../image/io" => ImageIO
@use "../files/whole_file" write_beside
@use "./sketch" => Sketches
@use "./canvas" => Canvases
@use "./sketch_view" exports...
@use "./canvas_view" exports...
@use "./pengpt" => PenGPT
@use "../base" exports...
@use Skia
@use "github.com/jkroso/UI.jl" window_of redraw_in! px with_clip
@use Colors: RGBA

const DrawingView = Union{SketchView,CanvasView}

# --- Shared validation & serialization helpers ---------------------------------------

function _redraw!(v::DrawingView)
  w = window_of(v)
  w === nothing || redraw_in!(v, 0.001)
  nothing
end

function _colour(c)::Symbol
  sym = c isa Symbol ? c : Symbol(lowercase(strip(String(c))))
  sym in Sketches.COLOURS || error("Unknown colour '$c'. Expected one of: $(join(string.(Sketches.COLOURS), ", ")).")
  sym
end

function _points(pts)::Vector{Sketches.Place}
  out = Sketches.Place[]
  for p in pts
    length(p) == 2 || error("Each point must have 2 coordinates (x, y).")
    x, y = Float64(p[1]), Float64(p[2])
    (isfinite(x) && isfinite(y)) || error("Stroke coordinates must be finite numbers.")
    push!(out, (x, y))
  end
  length(out) >= 2 || error("A stroke needs at least 2 points.")
  out
end

function _bounds_vec(b)
  b === nothing && return nothing
  [round(Float64(b[1]); digits=1), round(Float64(b[2]); digits=1),
   round(Float64(b[3]); digits=1), round(Float64(b[4]); digits=1)]
end

function _bounds_overlap(a, b)
  a[1] <= b[3] && b[1] <= a[3] && a[2] <= b[4] && b[2] <= a[4]
end

function _parse_region(region)
  region === nothing && return nothing
  length(region) == 4 || error("`region` must be a 4-element tuple/vector `(x1, y1, x2, y2)`.")
  x1, y1, x2, y2 = Float64(region[1]), Float64(region[2]), Float64(region[3]), Float64(region[4])
  (min(x1, x2), min(y1, y2), max(x1, x2), max(y1, y2))
end

function _shape_dict(shape::Sketches.Shape, idx::Int; measure=Sketches.guess)
  b = Sketches.bounds(shape, measure)
  d = Dict{String,Any}(
    "index" => idx,
    "kind" => String(shape.kind),
    "colour" => String(shape.colour),
    "width" => shape.width,
    "bounds" => _bounds_vec(b),
  )
  if shape.kind == :text
    d["text"] = shape.text
    d["size"] = shape.size
    d["at"] = [round(shape.points[1][1]; digits=1), round(shape.points[1][2]; digits=1)]
  elseif shape.kind == :box
    d["radius"] = shape.radius
    d["points"] = [[round(p[1]; digits=1), round(p[2]; digits=1)] for p in shape.points]
  elseif shape.kind == :pen
    d["point_count"] = length(shape.points)
    # Keep point payloads compact if very long, while preserving full endpoints
    pts = length(shape.points) <= 64 ? shape.points :
      [shape.points[round(Int, t)] for t in range(1, length(shape.points); length=64)]
    d["points"] = [[round(p[1]; digits=1), round(p[2]; digits=1)] for p in pts]
  else
    d["points"] = [[round(p[1]; digits=1), round(p[2]; digits=1)] for p in shape.points]
  end
  d
end

function _card_dict(v::CanvasView, card::Canvases.Card, idx::Int)
  wh = card_size(v, card)
  b = Canvases.edges(card, wh)
  Dict{String,Any}(
    "index" => idx,
    "kind" => String(card.kind),
    "colour" => String(card.colour),
    "at" => [round(card.at[1]; digits=1), round(card.at[2]; digits=1)],
    "size" => [round(wh[1]; digits=1), round(wh[2]; digits=1)],
    "bounds" => _bounds_vec(b),
    "width" => card.width,
    "text_size" => card.size,
    "content" => card.content,
  )
end

function _nice_grid_step(span::Float64)
  raw = max(span / 8.0, 1.0)
  p10 = 10.0^floor(log10(raw))
  for m in (1.0, 2.0, 2.5, 5.0, 10.0)
    cand = m * p10
    cand >= raw && return cand
  end
  10.0 * p10
end

function _draw_coord_grid!(ctx, x1::Float64, y1::Float64, x2::Float64, y2::Float64,
                           ox::Float64, oy::Float64, scale::Float64,
                           pad_l::Float64, pad_t::Float64, pw::Int, ph::Int, step::Float64)
  line_col = RGBA(colours.ink, dark_page() ? 0.14 : 0.10)
  axis_col = RGBA(colours.ink, dark_page() ? 0.28 : 0.22)
  label_face = Face(SANS, "", 10px, RGBA(colours.ink, 0.55), false)
  # Vertical grid lines & X labels
  gx0 = ceil(x1 / step) * step
  gx = gx0
  while gx <= x2 + 1e-6
    sx = ox + gx * scale
    if pad_l - 1 <= sx <= pw
      col = abs(gx) < 1e-6 ? axis_col : line_col
      trace(ctx, [(sx, pad_t), (sx, Float64(ph))], col, abs(gx) < 1e-6 ? 1.2 : 0.75)
      lbl = Sketches.figure(gx)
      write_ink(ctx, lbl, sx + 2.0, pad_t - 6.0, label_face)
    end
    gx += step
  end
  # Horizontal grid lines & Y labels
  gy0 = ceil(y1 / step) * step
  gy = gy0
  while gy <= y2 + 1e-6
    sy = oy + gy * scale
    if pad_t - 1 <= sy <= ph
      col = abs(gy) < 1e-6 ? axis_col : line_col
      trace(ctx, [(pad_l, sy), (Float64(pw), sy)], col, abs(gy) < 1e-6 ? 1.2 : 0.75)
      lbl = Sketches.figure(gy)
      write_ink(ctx, lbl, 4.0, sy + 3.5, label_face)
    end
    gy += step
  end
  # Subtle border separating ruler margins from canvas area
  trace(ctx, [(pad_l, pad_t), (Float64(pw), pad_t)], axis_col, 0.8)
  trace(ctx, [(pad_l, pad_t), (pad_l, Float64(ph))], axis_col, 0.8)
end

function _make_raster_surface(w::Int, h::Int)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(max(1, w)), Int32(max(1, h))))
  surf = GC.@preserve info Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
  surf == C_NULL && error("Failed to allocate Skia raster surface ($(w)x$(h))")
  surf
end

function _render_snapshot(v::DrawingView; region=nothing, grid::Bool=true, grid_step::Real=0, max_side::Integer=1200)
  reg = _parse_region(region)
  x1, y1, x2, y2 = if reg !== nothing
    reg
  elseif v isa SketchView
    (0.0, 0.0, Sketches.WIDE, Sketches.tall(v.data))
  else
    if v.zoom > 0 && v.box[3] > 10 && v.box[4] > 10
      (v.at[1], v.at[2], v.at[1] + v.box[3] / v.zoom, v.at[2] + v.box[4] / v.zoom)
    else
      l, t, r, b = board_extent(v)
      (l - 32.0, t - 32.0, r + 32.0, b + 32.0)
    end
  end
  rw = max(x2 - x1, 20.0)
  rh = max(y2 - y1, 20.0)
  pad_l = grid ? 38.0 : 0.0
  pad_t = grid ? 22.0 : 0.0
  pad_r = grid ? 10.0 : 0.0
  pad_b = grid ? 10.0 : 0.0
  avail = max(Float64(max_side) - max(pad_l + pad_r, pad_t + pad_b), 120.0)
  scale = clamp(min(2.0, avail / max(rw, rh)), 0.2, 4.0)
  pw = max(64, round(Int, rw * scale + pad_l + pad_r))
  ph = max(64, round(Int, rh * scale + pad_t + pad_b))
  ox = pad_l - x1 * scale
  oy = pad_t - y1 * scale
  step = grid_step > 0 ? Float64(grid_step) : _nice_grid_step(max(rw, rh))

  surf = _make_raster_surface(pw, ph)
  img = C_NULL
  try
    ctx = Skia.sk_surface_get_canvas(surf)
    bg = v isa SketchView ? takeoff_back() : canvas_back()
    round_box(ctx, 0.0, 0.0, Float64(pw), Float64(ph), 0.0; fill=bg)
    grid && _draw_coord_grid!(ctx, x1, y1, x2, y2, ox, oy, scale, pad_l, pad_t, pw, ph, step)
    with_clip(ctx, px(pad_l), px(pad_t), px(pw - pad_l - pad_r), px(ph - pad_t - pad_b)) do
      if v isa SketchView
        for shape in v.data.shapes
          draw_shape(ctx, shape, ox, oy, scale)
        end
        v.animating isa StrokeAnimation && draw_stroke_animation(ctx, v.animating, ox, oy, scale)
      else
        e = editor(v)
        draw_board_ink(ctx, e, v.data, docdir(e), ox, oy, scale)
        v.animating isa StrokeAnimation && draw_stroke_animation(ctx, v.animating, ox, oy, scale)
      end
    end
    img = Skia.sk_surface_make_image_snapshot(surf)
    bytes = ImageIO.encode_skimage(img, "png")
    dir = mkpath(agent_looks())
    out = joinpath(dir, "drawing-$(objectid(v) % 100000)-$(round(Int, time() * 1000) % 100000).png")
    write_beside(out, bytes)
    Dict{String,Any}(
      "path" => out,
      "region" => [round(x1; digits=1), round(y1; digits=1), round(x2; digits=1), round(y2; digits=1)],
      "width" => pw,
      "height" => ph,
      "grid" => grid,
      "grid_step" => grid ? step : 0.0,
    )
  finally
    img == C_NULL || Skia.sk_image_unref(img)
    Skia.sk_surface_unref(surf)
  end
end

# Connect host hook so Live watch in sketch_view/canvas_view can trigger clean snapshots
drawing_snapshot(v::DrawingView; region=nothing, grid::Bool=true, grid_step::Real=0, max_side::Integer=1200) =
  _render_snapshot(v; region=region, grid=grid, grid_step=grid_step, max_side=max_side)

# --- Shared inspection & batching tools ----------------------------------------------

function snapshot(v::DrawingView; region=nothing, grid::Bool=true, grid_step::Real=0, max_side::Integer=1200)
  on_main() do
    _render_snapshot(v; region=region, grid=grid, grid_step=grid_step, max_side=max_side)
  end
end

function batch!(f::Function, v::DrawingView)
  on_main() do
    finish_animation!(v)
    was = v.batching
    v.batching = true
    was || (v.batch_dirty = false)
    try
      return f()
    finally
      v.batching = was
      if !was && v.batch_dirty
        v.batch_dirty = false
        commit!(v)
        _redraw!(v)
      end
    end
  end
end
batch!(v::DrawingView, f::Function) = batch!(f, v)

function undo!(v::DrawingView)
  on_main() do
    finish_animation!(v)
    ok = undo!(editor(v).buf)
    _redraw!(v)
    ok
  end
end

function redo!(v::DrawingView)
  on_main() do
    finish_animation!(v)
    ok = redo!(editor(v).buf)
    _redraw!(v)
    ok
  end
end

function clear!(v::SketchView)
  on_main() do
    finish_animation!(v)
    n = length(v.data.shapes)
    empty!(v.data.shapes)
    v.picked = 0
    clear_user_delta!(v)
    commit!(v)
    _redraw!(v)
    n
  end
end

function clear!(v::CanvasView)
  on_main() do
    finish_animation!(v)
    n = length(v.data.cards) + length(v.data.strokes)
    empty!(v.data.cards)
    empty!(v.data.strokes)
    empty!(v.data.joins)
    v.picked = nothing
    clear_user_delta!(v)
    commit!(v)
    _redraw!(v)
    n
  end
end

# --- Shared pen, multi-stroke, and PenGPT handwriting tools --------------------------

function _add_pen_shapes!(v::DrawingView, shapes::Vector{Sketches.Shape}; animate::Bool=true, speed::Real=ANIM_SPEED)
  isempty(shapes) && return Dict{String,Any}("count" => 0, "bounds" => nothing, "animated" => false)
  clear_user_delta!(v)
  b = nothing
  for s in shapes
    b = bounds_union(b, Sketches.bounds(s))
  end
  do_anim = animate && !v.batching && window_of(v) !== nothing
  if do_anim
    enqueue_animation!(v, shapes; speed=speed)
    return Dict{String,Any}("count" => length(shapes), "bounds" => _bounds_vec(b), "animated" => true)
  end
  finish_animation!(v)
  if v isa SketchView
    first_idx = length(v.data.shapes) + 1
    append!(v.data.shapes, shapes)
    commit!(v)
    _redraw!(v)
    return Dict{String,Any}("count" => length(shapes), "indices" => collect(first_idx:length(v.data.shapes)),
                            "bounds" => _bounds_vec(b), "animated" => false)
  else
    first_idx = length(v.data.strokes) + 1
    append!(v.data.strokes, shapes)
    commit!(v)
    _redraw!(v)
    return Dict{String,Any}("count" => length(shapes), "indices" => collect(first_idx:length(v.data.strokes)),
                            "bounds" => _bounds_vec(b), "animated" => false)
  end
end

function pen!(v::DrawingView, points; colour="ink", width::Real=2.0, simplify::Bool=true,
              slack::Real=0.6, animate::Bool=true, speed::Real=ANIM_SPEED)
  col = _colour(colour)
  pts = _points(points)
  if simplify && length(pts) > 2
    pts = Sketches.simplify(pts, Float64(slack))
  end
  shape = Sketches.Shape(:pen, col, pts)
  Sketches.set!(shape, :width, width)
  on_main() do
    _add_pen_shapes!(v, Sketches.Shape[shape]; animate=animate, speed=speed)
  end
end

function strokes!(v::DrawingView, stroke_list; colour="ink", width::Real=2.0, simplify::Bool=true,
                  slack::Real=0.6, animate::Bool=true, speed::Real=ANIM_SPEED)
  col = _colour(colour)
  built = Sketches.Shape[]
  for item in stroke_list
    if item isa AbstractDict
      c = haskey(item, "colour") ? _colour(item["colour"]) : haskey(item, "color") ? _colour(item["color"]) : col
      w = haskey(item, "width") ? Float64(item["width"]) : Float64(width)
      pts = _points(item["points"])
    else
      c, w, pts = col, Float64(width), _points(item)
    end
    simplify && length(pts) > 2 && (pts = Sketches.simplify(pts, Float64(slack)))
    s = Sketches.Shape(:pen, c, pts)
    Sketches.set!(s, :width, w)
    push!(built, s)
  end
  on_main() do
    _add_pen_shapes!(v, built; animate=animate, speed=speed)
  end
end

function writers(v::DrawingView; filter::AbstractString="")
  m = PenGPT.load_pen()
  PenGPT.writers_list(m; filter=filter)
end

function handwrite!(v::DrawingView, text::AbstractString, x::Real, y::Real;
                    writer::AbstractString="", height::Real=28.0, colour="blue", width::Real=2.0,
                    max_width::Union{Nothing,Real}=nothing, temperature::Real=0.0,
                    seed::Integer=0, animate::Bool=true, speed::Real=ANIM_SPEED)
  col = _colour(colour)
  # Run PenGPT inference on the agent's REPL thread so the UI never stalls
  raw_strokes, b, wname = PenGPT.generate_handwriting(
    text, x, y; writer=writer, height=height, max_width=max_width, temperature=temperature, seed=seed,
  )
  slack = clamp(Float64(height) * 0.015, 0.25, 1.0)
  shapes = Sketches.Shape[]
  for pts in raw_strokes
    length(pts) < 2 && continue
    simp = length(pts) > 2 ? Sketches.simplify(pts, slack) : pts
    length(simp) < 2 && continue
    s = Sketches.Shape(:pen, col, simp)
    Sketches.set!(s, :width, width)
    push!(shapes, s)
  end
  res = on_main() do
    _add_pen_shapes!(v, shapes; animate=animate, speed=speed)
  end
  res["writer"] = wname
  res["bounds"] = _bounds_vec(b)
  res
end

# --- SketchView-specific tools -------------------------------------------------------

function info(v::SketchView)
  on_main() do
    Dict{String,Any}(
      "kind" => "sketch",
      "block_index" => v.n,
      "width" => Sketches.WIDE,
      "height" => Sketches.tall(v.data),
      "shapes" => length(v.data.shapes),
      "selected" => v.picked,
      "tool" => String(v.tool),
      "colour" => String(v.colour),
      "colours" => [String(c) for c in Sketches.COLOURS],
      "fullscreen" => v.full,
      "live" => v.live,
      "animating" => v.animating !== nothing,
      "user_added" => v.user_added,
      "user_bounds" => _bounds_vec(v.user_bounds),
    )
  end
end

function shapes(v::SketchView; since::Integer=0)
  on_main() do
    finish_animation!(v)
    lo = max(1, Int(since) + 1)
    [_shape_dict(v.data.shapes[i], i; measure=sketch_measure) for i in lo:length(v.data.shapes)]
  end
end

function _add_sketch_shape!(v::SketchView, kind::Symbol, pts::Vector{Sketches.Place};
                            colour="ink", width::Real=2.0, radius::Real=Sketches.RADIUS,
                            size::Real=Sketches.TEXT_SIZE, text::AbstractString="")
  col = _colour(colour)
  on_main() do
    finish_animation!(v)
    clear_user_delta!(v)
    s = Sketches.Shape(kind, col, pts, String(text))
    kind != :text && Sketches.set!(s, :width, width)
    kind == :box && Sketches.set!(s, :radius, radius)
    kind == :text && Sketches.set!(s, :size, size)
    push!(v.data.shapes, s)
    commit!(v)
    _redraw!(v)
    _shape_dict(s, length(v.data.shapes); measure=sketch_measure)
  end
end

line!(v::SketchView, x1::Real, y1::Real, x2::Real, y2::Real; colour="ink", width::Real=2.0) =
  _add_sketch_shape!(v, :line, Sketches.Place[(Float64(x1), Float64(y1)), (Float64(x2), Float64(y2))]; colour=colour, width=width)

arrow!(v::SketchView, x1::Real, y1::Real, x2::Real, y2::Real; colour="ink", width::Real=2.0) =
  _add_sketch_shape!(v, :arrow, Sketches.Place[(Float64(x1), Float64(y1)), (Float64(x2), Float64(y2))]; colour=colour, width=width)

box!(v::SketchView, x1::Real, y1::Real, x2::Real, y2::Real; colour="ink", width::Real=2.0, radius::Real=Sketches.RADIUS) =
  _add_sketch_shape!(v, :box, Sketches.Place[(Float64(x1), Float64(y1)), (Float64(x2), Float64(y2))]; colour=colour, width=width, radius=radius)

oval!(v::SketchView, x1::Real, y1::Real, x2::Real, y2::Real; colour="ink", width::Real=2.0) =
  _add_sketch_shape!(v, :oval, Sketches.Place[(Float64(x1), Float64(y1)), (Float64(x2), Float64(y2))]; colour=colour, width=width)

text!(v::SketchView, words::AbstractString, x::Real, y::Real; colour="ink", size::Real=Sketches.TEXT_SIZE) =
  _add_sketch_shape!(v, :text, Sketches.Place[(Float64(x), Float64(y))]; colour=colour, size=size, text=words)

function move!(v::SketchView, index::Integer, dx::Real, dy::Real)
  on_main() do
    finish_animation!(v)
    idx = Int(index)
    1 <= idx <= length(v.data.shapes) || error("Shape index $idx out of range (1..$(length(v.data.shapes))).")
    Sketches.move!(v.data.shapes[idx], Float64(dx), Float64(dy))
    commit!(v)
    _redraw!(v)
    _shape_dict(v.data.shapes[idx], idx; measure=sketch_measure)
  end
end

function style!(v::SketchView, index::Integer; colour=nothing, width=nothing, radius=nothing, size=nothing, text=nothing)
  on_main() do
    finish_animation!(v)
    idx = Int(index)
    1 <= idx <= length(v.data.shapes) || error("Shape index $idx out of range (1..$(length(v.data.shapes))).")
    s = v.data.shapes[idx]
    colour === nothing || (s.colour = _colour(colour))
    width === nothing || Sketches.set!(s, :width, width)
    radius === nothing || Sketches.set!(s, :radius, radius)
    size === nothing || Sketches.set!(s, :size, size)
    text === nothing || (s.kind == :text ? (s.text = String(text)) : error("Only text shapes have `text`."))
    commit!(v)
    _redraw!(v)
    _shape_dict(s, idx; measure=sketch_measure)
  end
end

function delete!(v::SketchView, index::Union{Integer,AbstractVector{<:Integer}})
  on_main() do
    finish_animation!(v)
    idxs = index isa Integer ? Int[Int(index)] : sort!(unique(Int.(index)))
    for i in idxs
      1 <= i <= length(v.data.shapes) || error("Shape index $i out of range (1..$(length(v.data.shapes))).")
    end
    for i in reverse(idxs)
      deleteat!(v.data.shapes, i)
    end
    v.picked = 0
    commit!(v)
    _redraw!(v)
    length(v.data.shapes)
  end
end

# --- CanvasView-specific tools -------------------------------------------------------

function _canvas_viewport(v::CanvasView)
  if v.zoom > 0 && v.box[3] > 0 && v.box[4] > 0
    return (v.at[1], v.at[2], v.at[1] + v.box[3] / v.zoom, v.at[2] + v.box[4] / v.zoom)
  end
  board_extent(v)
end

function info(v::CanvasView)
  on_main() do
    vp = _canvas_viewport(v)
    ext = Canvases.extent(v.data, c -> card_size(v, c))
    Dict{String,Any}(
      "kind" => "canvas",
      "block_index" => v.n,
      "cards" => length(v.data.cards),
      "strokes" => length(v.data.strokes),
      "joins" => length(v.data.joins),
      "viewport" => _bounds_vec(vp),
      "extent" => _bounds_vec(ext),
      "zoom" => round(v.zoom; digits=3),
      "tool" => String(v.tool),
      "colour" => String(v.colour),
      "colours" => [String(c) for c in Canvases.COLOURS],
      "fullscreen" => v.full,
      "live" => v.live,
      "animating" => v.animating !== nothing,
      "user_added" => v.user_added,
      "user_bounds" => _bounds_vec(v.user_bounds),
    )
  end
end

function viewport(v::CanvasView)
  on_main() do
    vp = _canvas_viewport(v)
    Dict{String,Any}(
      "bounds" => _bounds_vec(vp),
      "center" => [round((vp[1] + vp[3]) / 2; digits=1), round((vp[2] + vp[4]) / 2; digits=1)],
      "zoom" => round(v.zoom; digits=3),
      "pan" => [round(v.at[1]; digits=1), round(v.at[2]; digits=1)],
    )
  end
end

function pan_to!(v::CanvasView, x::Real, y::Real; zoom=nothing)
  on_main() do
    if zoom !== nothing
      v.zoom = clamp(Float64(zoom), CANVAS_ZOOMS...)
    elseif v.zoom <= 0
      v.zoom = 1.0
    end
    bw = v.box[3] > 0 ? v.box[3] : 800.0
    bh = v.box[4] > 0 ? v.box[4] : 600.0
    v.at = (Float64(x) - bw / (2 * v.zoom), Float64(y) - bh / (2 * v.zoom))
    _redraw!(v)
    viewport(v)
  end
end

function fit!(v::CanvasView; region=nothing)
  on_main() do
    bw = v.box[3] > 0 ? v.box[3] : 800.0
    bh = v.box[4] > 0 ? v.box[4] : 600.0
    reg = _parse_region(region)
    if reg === nothing
      fit_board!(v, bw, bh)
    else
      l, t, r, b = reg
      m = CANVAS_ROOM
      v.zoom = clamp(min((bw - 2m) / max(r - l, 1.0), (bh - 2m) / max(b - t, 1.0), 2.0), CANVAS_ZOOMS...)
      v.at = ((l + r) / 2 - bw / (2 * v.zoom), (t + b) / 2 - bh / (2 * v.zoom))
    end
    _redraw!(v)
    viewport(v)
  end
end

function strokes(v::CanvasView; region=nothing, since::Integer=0)
  reg = _parse_region(region)
  on_main() do
    finish_animation!(v)
    lo = max(1, Int(since) + 1)
    out = Dict{String,Any}[]
    for i in lo:length(v.data.strokes)
      s = v.data.strokes[i]
      reg !== nothing && !_bounds_overlap(Sketches.bounds(s), reg) && continue
      push!(out, _shape_dict(s, i))
    end
    out
  end
end

function cards(v::CanvasView; region=nothing)
  reg = _parse_region(region)
  on_main() do
    cs = Dict{String,Any}[]
    for (i, c) in enumerate(v.data.cards)
      b = Canvases.edges(c, card_size(v, c))
      reg !== nothing && !_bounds_overlap(b, reg) && continue
      push!(cs, _card_dict(v, c, i))
    end
    js = Vector{Int}[]
    for (a, b) in v.data.joins
      ia = findfirst(k -> k === a, v.data.cards)
      ib = findfirst(k -> k === b, v.data.cards)
      (ia === nothing || ib === nothing) || push!(js, Int[ia, ib])
    end
    Dict{String,Any}("cards" => cs, "joins" => js)
  end
end

function _add_canvas_card!(v::CanvasView, kind::Symbol, content::AbstractString, x::Real, y::Real;
                           colour="ink", width=nothing, size::Real=Canvases.TEXT_SIZE)
  col = _colour(colour)
  on_main() do
    finish_animation!(v)
    clear_user_delta!(v)
    w = width === nothing ? getfield(Canvases.WIDTHS, kind) : Float64(width)
    card = Canvases.Card(kind, (Float64(x), Float64(y)), String(content); colour=col, width=w, size=Float64(size))
    push!(v.data.cards, card)
    commit!(v)
    _redraw!(v)
    _card_dict(v, card, length(v.data.cards))
  end
end

add_note!(v::CanvasView, text::AbstractString, x::Real, y::Real; colour="ink", width::Real=Canvases.WIDTHS.note) =
  _add_canvas_card!(v, :note, text, x, y; colour=colour, width=width)

add_text!(v::CanvasView, text::AbstractString, x::Real, y::Real; colour="ink", size::Real=Canvases.TEXT_SIZE, width::Real=0.0) =
  _add_canvas_card!(v, :text, text, x, y; colour=colour, width=width, size=size)

add_picture!(v::CanvasView, path::AbstractString, x::Real, y::Real; width::Real=Canvases.WIDTHS.picture) =
  _add_canvas_card!(v, :picture, path, x, y; width=width)

add_page!(v::CanvasView, name::AbstractString, x::Real, y::Real; width::Real=Canvases.WIDTHS.page) =
  _add_canvas_card!(v, :page, Canvases.page_name(name), x, y; width=width)

add_link!(v::CanvasView, url::AbstractString, x::Real, y::Real; width::Real=Canvases.WIDTHS.link) =
  _add_canvas_card!(v, :link, url, x, y; width=width)

function join!(v::CanvasView, from_idx::Integer, to_idx::Integer)
  on_main() do
    finish_animation!(v)
    a, b = Int(from_idx), Int(to_idx)
    n = length(v.data.cards)
    (1 <= a <= n && 1 <= b <= n) || error("Card indices ($a, $b) out of range (1..$n).")
    ok = Canvases.join!(v.data, v.data.cards[a], v.data.cards[b])
    ok && (commit!(v); _redraw!(v))
    ok
  end
end

function unjoin!(v::CanvasView, from_idx::Integer, to_idx::Integer)
  on_main() do
    finish_animation!(v)
    a, b = Int(from_idx), Int(to_idx)
    n = length(v.data.cards)
    (1 <= a <= n && 1 <= b <= n) || error("Card indices ($a, $b) out of range (1..$n).")
    ok = Canvases.unjoin!(v.data, v.data.cards[a], v.data.cards[b])
    ok && (commit!(v); _redraw!(v))
    ok
  end
end

function move_card!(v::CanvasView, index::Integer, dx::Real, dy::Real)
  on_main() do
    finish_animation!(v)
    idx = Int(index)
    1 <= idx <= length(v.data.cards) || error("Card index $idx out of range (1..$(length(v.data.cards))).")
    Canvases.move!(v.data.cards[idx], Float64(dx), Float64(dy))
    commit!(v)
    _redraw!(v)
    _card_dict(v, v.data.cards[idx], idx)
  end
end

function move_stroke!(v::CanvasView, index::Integer, dx::Real, dy::Real)
  on_main() do
    finish_animation!(v)
    idx = Int(index)
    1 <= idx <= length(v.data.strokes) || error("Stroke index $idx out of range (1..$(length(v.data.strokes))).")
    Sketches.move!(v.data.strokes[idx], Float64(dx), Float64(dy))
    commit!(v)
    _redraw!(v)
    _shape_dict(v.data.strokes[idx], idx)
  end
end

function delete_card!(v::CanvasView, index::Integer)
  on_main() do
    finish_animation!(v)
    idx = Int(index)
    1 <= idx <= length(v.data.cards) || error("Card index $idx out of range (1..$(length(v.data.cards))).")
    card = v.data.cards[idx]
    v.picked === card && (v.picked = nothing)
    Canvases.remove!(v.data, card)
    commit!(v)
    _redraw!(v)
    length(v.data.cards)
  end
end

function delete_stroke!(v::CanvasView, index::Union{Integer,AbstractVector{<:Integer}})
  on_main() do
    finish_animation!(v)
    idxs = index isa Integer ? Int[Int(index)] : sort!(unique(Int.(index)))
    for i in idxs
      1 <= i <= length(v.data.strokes) || error("Stroke index $i out of range (1..$(length(v.data.strokes))).")
    end
    for i in reverse(idxs)
      v.picked === v.data.strokes[i] && (v.picked = nothing)
      deleteat!(v.data.strokes, i)
    end
    commit!(v)
    _redraw!(v)
    length(v.data.strokes)
  end
end

# --- Offer registration (agent/for_agents.jl) ----------------------------------------

Offer.about(::SketchView) =
  "Ladder's interactive `sketch` drawing block (720 wide × dynamic height; origin (0, 0) at top-left). " *
  "Every edit writes to the live Markdown block and undoes with `⌘Z` (wrap multi-step edits in `batch!(shown) do ... end`). " *
  "Call `snapshot(shown; grid=true)` to inspect the drawing visually with a labeled coordinate grid so you can align shapes and strokes accurately. " *
  "Use `handwrite!(shown, text, x, y)` for natural PenGPT handwriting and `pen!` / `strokes!` for freehand drawing (animated stroke-by-stroke by default)."

function Offer.status(v::SketchView)
  on_main() do
    n = length(v.data.shapes)
    h = round(Int, Sketches.tall(v.data))
    parts = String["Active sketch block #$(v.n) (720×$(h), $n shape$(n == 1 ? "" : "s"), tool: $(v.tool), colour: $(v.colour))."]
    v.picked > 0 && push!(parts, "Selected shape #$(v.picked).")
    v.live && push!(parts, "Live watch is ON.")
    if v.user_added > 0
      b = v.user_bounds
      where = b === nothing ? "" : " in region [$(round(Int, b[1])), $(round(Int, b[2]))]–[$(round(Int, b[3])), $(round(Int, b[4]))]"
      push!(parts, "User added $(v.user_added) new shape$(v.user_added == 1 ? "" : "s") since your last edit$where.")
    end
    join(parts, " ")
  end
end

Offer.tools(::SketchView) = Tool[
  Tool(info, "info(shown)", "Return sketch dimensions, shape count, palette, selection, and recent user stroke bounds."),
  Tool(shapes, "shapes(shown; since=0)", "List shapes as plain Dicts with index, kind, colour, bounds, and points/text."),
  Tool(snapshot, "snapshot(shown; region=nothing, grid=true, grid_step=0, max_side=1200)", "Render a clean PNG of the sketch (or `(x1,y1,x2,y2)` region) with an optional labeled coordinate grid; returns Dict with `path` and `region`."),
  Tool(pen!, "pen!(shown, points; colour=\"ink\", width=2.0, simplify=true, animate=true)", "Draw a freehand pen stroke through `points` (vector of `(x, y)`), animated stroke-by-stroke by default."),
  Tool(strokes!, "strokes!(shown, stroke_list; colour=\"ink\", width=2.0, animate=true)", "Draw multiple polylines in one undoable batch (and sequential pen animation)."),
  Tool(handwrite!, "handwrite!(shown, text, x, y; writer=\"\", height=28.0, colour=\"blue\", width=2.0, max_width=nothing, animate=true)", "Write natural PenGPT handwriting starting at `(x, y)` as animated pen strokes. Returns bounds and stroke count."),
  Tool(writers, "writers(shown; filter=\"\")", "List available PenGPT handwriting styles (optionally filtered by substring)."),
  Tool(line!, "line!(shown, x1, y1, x2, y2; colour=\"ink\", width=2.0)", "Add a straight line segment."),
  Tool(arrow!, "arrow!(shown, x1, y1, x2, y2; colour=\"ink\", width=2.0)", "Add a directed arrow from `(x1, y1)` to `(x2, y2)`."),
  Tool(box!, "box!(shown, x1, y1, x2, y2; colour=\"ink\", width=2.0, radius=3.0)", "Add a rectangle with optional corner radius."),
  Tool(oval!, "oval!(shown, x1, y1, x2, y2; colour=\"ink\", width=2.0)", "Add an ellipse inscribed in `(x1, y1)`–`(x2, y2)`."),
  Tool(text!, "text!(shown, words, x, y; colour=\"ink\", size=16.0)", "Add typed text at baseline `(x, y)`."),
  Tool(move!, "move!(shown, index, dx, dy)", "Translate shape `index` by `(dx, dy)`."),
  Tool(style!, "style!(shown, index; colour, width, radius, size, text)", "Update colour, line width, radius, text size, or text of shape `index`."),
  Tool(delete!, "delete!(shown, index)", "Delete shape `index` (or a vector of indices)."),
  Tool(batch!, "batch!(shown) do ... end", "Group multiple edits into a single undoable Markdown block commit."),
  Tool(clear!, "clear!(shown)", "Remove all shapes from the sketch (single undoable step)."),
  Tool(undo!, "undo!(shown)", "Undo the last sketch edit."),
  Tool(redo!, "redo!(shown)", "Redo the last undone sketch edit."),
]

Offer.about(::CanvasView) =
  "Ladder's infinite 2D `canvas` block (unbounded coordinates in ℝ², pan/zoom viewport, cards, joins, and freehand `pen` strokes). " *
  "Every edit writes to the live Markdown block and undoes with `⌘Z` (wrap multi-step edits in `batch!(shown) do ... end`). " *
  "Call `viewport(shown)` and `snapshot(shown; grid=true)` to see exactly what the user is looking at with a labeled coordinate grid. " *
  "Use `handwrite!(shown, text, x, y)` for natural PenGPT handwriting and `pen!` / `strokes!` for freehand doodling and games (animated stroke-by-stroke by default)."

function Offer.status(v::CanvasView)
  on_main() do
    nc, ns, nj = length(v.data.cards), length(v.data.strokes), length(v.data.joins)
    vp = _canvas_viewport(v)
    parts = String["Active infinite canvas block #$(v.n) ($nc card$(nc == 1 ? "" : "s"), $ns stroke$(ns == 1 ? "" : "s"), $nj join$(nj == 1 ? "" : "s"), viewport [$(round(Int, vp[1])), $(round(Int, vp[2]))]–[$(round(Int, vp[3])), $(round(Int, vp[4]))], tool: $(v.tool))."]
    v.live && push!(parts, "Live watch is ON.")
    if v.user_added > 0
      b = v.user_bounds
      where = b === nothing ? "" : " in region [$(round(Int, b[1])), $(round(Int, b[2]))]–[$(round(Int, b[3])), $(round(Int, b[4]))]"
      push!(parts, "User added $(v.user_added) new stroke$(v.user_added == 1 ? "" : "s") since your last edit$where.")
    end
    join(parts, " ")
  end
end

Offer.tools(::CanvasView) = Tool[
  Tool(info, "info(shown)", "Return canvas counts, viewport, extent, zoom, palette, and recent user stroke bounds."),
  Tool(viewport, "viewport(shown)", "Return the currently visible world-coordinate rectangle, center, zoom, and pan."),
  Tool(snapshot, "snapshot(shown; region=nothing, grid=true, grid_step=0, max_side=1200)", "Render a clean PNG of the visible viewport (or `(x1,y1,x2,y2)` region) with an optional labeled coordinate grid; returns Dict with `path` and `region`."),
  Tool(strokes, "strokes(shown; region=nothing, since=0)", "List hand-drawn pen strokes with index, colour, width, bounds, and points."),
  Tool(cards, "cards(shown; region=nothing)", "List cards (notes, text, pictures, pages, links) and joins."),
  Tool(pen!, "pen!(shown, points; colour=\"ink\", width=2.0, simplify=true, animate=true)", "Draw a freehand pen stroke through `points` (vector of `(x, y)`), animated stroke-by-stroke by default."),
  Tool(strokes!, "strokes!(shown, stroke_list; colour=\"ink\", width=2.0, animate=true)", "Draw multiple polylines in one undoable batch (and sequential pen animation)."),
  Tool(handwrite!, "handwrite!(shown, text, x, y; writer=\"\", height=28.0, colour=\"blue\", width=2.0, max_width=nothing, animate=true)", "Write natural PenGPT handwriting starting at `(x, y)` as animated pen strokes. Returns bounds and stroke count."),
  Tool(writers, "writers(shown; filter=\"\")", "List available PenGPT handwriting styles (optionally filtered by substring)."),
  Tool(pan_to!, "pan_to!(shown, x, y; zoom=nothing)", "Center the infinite canvas camera on `(x, y)` (optionally setting zoom)."),
  Tool(fit!, "fit!(shown; region=nothing)", "Fit the whole canvas (or an explicit `(x1,y1,x2,y2)` region) into view."),
  Tool(add_note!, "add_note!(shown, text, x, y; colour=\"ink\", width=220.0)", "Add a sticky note card at `(x, y)`."),
  Tool(add_text!, "add_text!(shown, text, x, y; colour=\"ink\", size=20.0, width=0.0)", "Add frameless text directly on the canvas at `(x, y)`."),
  Tool(add_picture!, "add_picture!(shown, path, x, y; width=240.0)", "Add an image card from `path` at `(x, y)`."),
  Tool(add_page!, "add_page!(shown, name, x, y; width=220.0)", "Add a wiki-linked page card at `(x, y)`."),
  Tool(add_link!, "add_link!(shown, url, x, y; width=260.0)", "Add a web link card at `(x, y)`."),
  Tool(join!, "join!(shown, from_idx, to_idx)", "Connect two cards with a mind-map curve."),
  Tool(unjoin!, "unjoin!(shown, from_idx, to_idx)", "Remove the connecting curve between two cards."),
  Tool(move_card!, "move_card!(shown, index, dx, dy)", "Translate card `index` by `(dx, dy)`."),
  Tool(move_stroke!, "move_stroke!(shown, index, dx, dy)", "Translate stroke `index` by `(dx, dy)`."),
  Tool(delete_card!, "delete_card!(shown, index)", "Delete card `index` and its incident joins."),
  Tool(delete_stroke!, "delete_stroke!(shown, index)", "Delete stroke `index` (or a vector of indices)."),
  Tool(batch!, "batch!(shown) do ... end", "Group multiple edits into a single undoable Markdown block commit."),
  Tool(clear!, "clear!(shown)", "Clear all cards, joins, and strokes from the canvas (single undoable step)."),
  Tool(undo!, "undo!(shown)", "Undo the last canvas edit."),
  Tool(redo!, "redo!(shown)", "Redo the last undone canvas edit."),
]
