# Interactive Skia flamegraph, timeline, and hotspots widget for profiles and
# traces (`.cpuprofile`, Chrome Trace `.json`, `.folded`, `.stacks`, `.jlprof`,
# and live `ProfileResult` values from Julia code blocks).

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border radius px Box Stack Column Row Scroll Alignment GrowType WrapMode Text TextAlign width height SemanticUI ConcreteRect TextInput Icon describe draw reuse! focus handled ishovered cursor rect window_of skia_font redraw_in! MouseScroll
@use "github.com/jkroso/MiniFB.jl/skia" sk_color measure_text
@use Skia
@use Colors: RGBA, @colorant_str
@use Dates
@use "../base" exports...
@use "../ext_kit" sk_paint draw_round_rect choose_save_path
@use "../blocks/live_view" present present_inline present_outcome
@use "./profile" TRACES FrameKind TraceFrame FlameNode TraceLane TraceSpan TraceData HotspotRow TraceSummary load_trace layout_flame! hotspots trace_summary matching_frames format_trace_value filter_c_frames save_jlprof
@use "./julia_profile" ProfileResult resolve_source_path

export FlameView, FlameCanvas, FlameButton, HotspotItem, flame_search_box, flame_data, focus_flame!, reset_flame_zoom!, jump_to_frame!, flame_view_for, frame_fill

const ROW_H_FLAME = 22.0
const LANE_LABEL_W = 116.0
const AXIS_H_TIMELINE = 22.0
const COMPACT_FLAME_H = 300px

# --- colour palette (theme-aware) --------------------------------------------------------------

const USER_HUES_LIGHT = (
  colorant"#e07b53", colorant"#d99142", colorant"#c8a33a", colorant"#5aa469",
  colorant"#4596a8", colorant"#5b84c4", colorant"#8672c2", colorant"#c46b95",
)
const USER_HUES_DARK = (
  colorant"#b85b38", colorant"#b0702b", colorant"#9b7c28", colorant"#3e824c",
  colorant"#317585", colorant"#4268a3", colorant"#6854a0", colorant"#9c4c73",
)

frame_fill(f::TraceFrame, colour_by::Symbol) = begin
  dark = dark_page()
  if colour_by == :category
    f.kind == FrameKind.gc && return dark ? colorant"#b83b36" : colorant"#e0524c"
    f.kind == FrameKind.dispatch && return dark ? colorant"#b57224" : colorant"#e59835"
    f.kind == FrameKind.c && return dark ? colorant"#586475" : colorant"#95a3b5"
    f.kind == FrameKind.stdlib && return dark ? colorant"#466785" : colorant"#80a8cc"
    f.kind == FrameKind.other && return dark ? colorant"#555860" : colorant"#b5b9c0"
  end
  key = !isempty(f.mod) ? f.mod : !isempty(f.file) ? basename(f.file) : f.name
  h = mod1(Int(hash(key) % 8) + 1, 8)
  dark ? USER_HUES_DARK[h] : USER_HUES_LIGHT[h]
end

# --- widget types ------------------------------------------------------------------------------

"Clickable pill button inside `FlameView`'s toolbar."
@def mutable struct FlameButton <: SemanticUI
  of::Any = nothing
  kind::Symbol = :mode
  value::Any = nothing
  label::String = ""
  icon::String = ""
  active::Bool = false
end

"Clickable row inside `FlameView`'s Hotspots table."
@def mutable struct HotspotItem <: SemanticUI
  of::Any = nothing
  row::Any = nothing   # HotspotRow
  index::Int = 0
end

"Skia canvas drawing the Flamegraph or Timeline."
@def mutable struct FlameCanvas <: SemanticUI
  of::Any = nothing
  box::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)
  dragging::Bool = false
  drag_x::Float64 = 0.0
  drag_v0::Float64 = 0.0
  drag_v1::Float64 = 1.0
  drag_moved::Bool = false
  last_click::Float64 = 0.0
end

"Interactive profile & trace viewer (Flamegraph, Timeline, and Hotspots)."
@def mutable struct FlameView <: SemanticUI
  path::String = ""
  label::String = ""
  raw::Any = nothing                   # original TraceData
  filtered::Any = nothing              # cached C-filtered TraceData
  mtime::Float64 = 0.0
  mode::Symbol = :flame                # :flame | :timeline | :hotspots
  colour_by::Symbol = :category        # :category | :package
  hide_c::Bool = false
  left_heavy::Bool = true
  sort_by::Symbol = :self              # :self | :total (Hotspots table)
  focus_node::Int = 0                  # 0 = root (node 1)
  view_x0::Float64 = 0.0               # normalized [0, 1] viewport
  view_x1::Float64 = 1.0
  scroll_y::Float64 = 0.0
  hovered_node::Int = 0
  hovered_span::Int = 0
  query::String = ""
  match_frames::Set{Int} = Set{Int}()
  match_pct::Float64 = 0.0
  compact::Bool = false
  unsaved::Bool = false
  parts::Dict{Any,Any} = Dict{Any,Any}()
  hot_scroll::Scroll = Scroll(width(grow=grow), height(grow=grow))
end

"Create or reuse a `FlameView` for `path`, reloading if the file changed on disk."
flame_view_for(path::AbstractString; compact::Bool=false) = begin
  td = load_trace(path)
  has_c = any(f -> f.kind == FrameKind.c, td.frames)
  FlameView(path=String(path), raw=td, mtime=isfile(path) ? Float64(mtime(path)) : 0.0,
            hide_c=td.kind == :jlprof && has_c, compact=compact)
end

"Current `TraceData` displayed by `v` (applying `hide_c` projection when enabled)."
flame_data(v::FlameView) = begin
  if !isempty(v.path)
    now_t = time()
    if v.raw === nothing || now_t - get(v.parts, :mtime_checked, 0.0) >= 0.5
      v.parts[:mtime_checked] = now_t
      if isfile(v.path)
        mt = Float64(mtime(v.path))
        if v.raw === nothing || mt != v.mtime
          v.raw = load_trace(v.path)
          v.filtered = nothing
          v.mtime = mt
          v.focus_node = 0
          v.view_x0 = 0.0
          v.view_x1 = 1.0
        end
      end
    end
  end
  td = v.raw
  td === nothing && return TraceData(problem="No trace data loaded.")
  if v.hide_c && isempty(td.problem)
    v.filtered === nothing && (v.filtered = filter_c_frames(td))
    return v.filtered::TraceData
  end
  td::TraceData
end

"Focus the flamegraph on `nid` (1-based node index) and zoom horizontally to its span."
focus_flame!(v::FlameView, nid::Int) = begin
  td = flame_data(v)
  (1 <= nid <= length(td.nodes)) || return v
  n = td.nodes[nid]
  if nid <= 1
    reset_flame_zoom!(v)
  else
    v.focus_node = nid
    v.view_x0 = n.x0
    v.view_x1 = max(n.x1, n.x0 + 1e-9)
  end
  v
end

"Reset zoom and focus back to the whole profile."
reset_flame_zoom!(v::FlameView) = begin
  v.focus_node = 0
  v.view_x0 = 0.0
  v.view_x1 = 1.0
  v.scroll_y = 0.0
  v
end

is_zoomed(v::FlameView) = v.focus_node > 1 || v.view_x0 > 1e-6 || v.view_x1 < 1.0 - 1e-6

"Open the source file & line of `frame` in Ladder when it exists on disk."
jump_to_frame!(v::FlameView, f::TraceFrame) = begin
  e = editor(v)
  e === nothing && return false
  isempty(f.file) && return false
  root = isempty(v.path) ? (isempty(e.buf.path) ? "" : dirname(e.buf.path)) : dirname(v.path)
  resolved = resolve_source_path(f.file; root=root)
  if resolved === nothing
    say_result!(e, "Can't find source file $(basename(f.file)).")
    return false
  end
  show_path!(e, resolved)
  f.line > 0 && show_line!(e, f.line)
  true
end

update_search!(v::FlameView, text::AbstractString; force::Bool=false) = begin
  s = String(text)
  (!force && s == v.query) && return
  v.query = s
  td = flame_data(v)
  res = matching_frames(td, s)
  v.match_frames = res.frames
  v.match_pct = res.pct
end

flame_search_box(v::FlameView) = get!(v.parts, :search) do
  own!(v, TextInput(placeholder="Search frames…", font_family=SANS, font_size=12px,
                    look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text)))
end

flame_canvas(v::FlameView) = get!(v.parts, :canvas) do
  own!(v, FlameCanvas(of=v))
end

# --- Skia text & rect helpers ------------------------------------------------------------------

draw_skia_text(ctx, font_obj, text::AbstractString, x::Float64, y::Float64, colour) = begin
  isempty(text) && return
  s = String(text)
  blob = GC.@preserve s Skia.sk_textblob_make_from_text(pointer(s), Csize_t(ncodeunits(s)), font_obj.raw, Skia.SK_TEXT_ENCODING_UTF8)
  blob == C_NULL && return
  p = sk_paint(colour)
  Skia.sk_canvas_draw_text_blob(ctx, blob, Float32(x), Float32(y), p)
  Skia.sk_paint_delete(p)
  Skia.sk_textblob_unref(blob)
end

fit_label(font_obj, text::AbstractString, max_w::Float64) = begin
  max_w < 18.0 && return ""
  tw = Float64(measure_text(font_obj, String(text))[1])
  tw <= max_w && return String(text)
  # Binary estimate then trim with ellipsis
  chars = collect(text)
  n = length(chars)
  est = clamp(floor(Int, n * (max_w - 8.0) / max(tw, 1.0)), 1, n)
  while est > 1 && Float64(measure_text(font_obj, String(chars[1:est]) * "…")[1]) > max_w
    est -= 1
  end
  est <= 1 ? "" : String(chars[1:est]) * "…"
end

is_ancestor(td::TraceData, anc::Int, nid::Int) = begin
  cur = nid
  while cur > 0
    cur == anc && return true
    cur = td.nodes[cur].parent
  end
  false
end

# --- hit testing -------------------------------------------------------------------------------

hit_flame(v::FlameView, mx::Float64, my::Float64) = begin
  c = flame_canvas(v)
  x0, y0, wide, tall = c.box
  (wide <= 0 || tall <= 0) && return 0
  td = flame_data(v)
  isempty(td.nodes) && return 0
  depth = floor(Int, (my - y0 + v.scroll_y) / ROW_H_FLAME)
  depth < 0 && return 0
  vx = v.view_x0 + ((mx - x0) / wide) * (v.view_x1 - v.view_x0)
  for (i, n) in enumerate(td.nodes)
    n.depth == depth || continue
    n.x0 <= vx <= n.x1 && return i
  end
  0
end

hit_timeline(v::FlameView, mx::Float64, my::Float64) = begin
  c = flame_canvas(v)
  x0, y0, wide, tall = c.box
  track_w = wide - LANE_LABEL_W
  (track_w <= 0 || mx < x0 + LANE_LABEL_W || my < y0 + AXIS_H_TIMELINE) && return 0
  td = flame_data(v)
  (isempty(td.lanes) || isempty(td.spans)) && return 0
  t_span = max(td.t_max - td.t_min, 1.0)
  vt0 = td.t_min + v.view_x0 * t_span
  vt1 = td.t_min + v.view_x1 * t_span
  t = vt0 + ((mx - (x0 + LANE_LABEL_W)) / track_w) * (vt1 - vt0)
  ry = my - (y0 + AXIS_H_TIMELINE) + v.scroll_y
  ly = 0.0
  for lane in td.lanes
    lh = max(1, lane.max_depth) * ROW_H_FLAME + 12.0
    if ly <= ry < ly + lh
      d = floor(Int, (ry - ly - 4.0) / ROW_H_FLAME)
      d < 0 && return 0
      for (idx, sp) in enumerate(td.spans)
        sp.lane == lane.id && sp.depth == d && sp.t0 <= t <= sp.t1 && return idx
      end
      return 0
    end
    ly += lh
  end
  0
end

# --- Skia canvas drawing -----------------------------------------------------------------------

flame_content_height(v::FlameView, td::TraceData) =
  v.mode == :timeline && !isempty(td.lanes) ?
    sum(l -> max(1, l.max_depth) * ROW_H_FLAME + 12.0, td.lanes) + AXIS_H_TIMELINE + 16.0 :
    (maximum(n -> n.depth, td.nodes; init=0) + 2) * ROW_H_FLAME + 16.0

describe(c::FlameCanvas) = begin
  v = c.of::FlameView
  max_d = flame_content_height(v, flame_data(v))
  h = v.compact ? COMPACT_FLAME_H : px(clamp(max_d, 260.0, 560.0))
  Box(width(grow=grow), height(h), radius(6px), background(colours.block), border(1px, :solid, colours.line), clip=true, name="FlameCanvas")
end

draw(ctx, size, ui::ConcreteRect, c::FlameCanvas) = begin
  v = c.of::FlameView
  x0, y0, wide, tall = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  c.box = (x0, y0, wide, tall)
  (wide <= 2 || tall <= 2) && return
  td = flame_data(v)
  (isempty(td.nodes) || !isempty(td.problem)) && return

  Skia.sk_canvas_save(ctx)
  clip_r = Ref(Skia.sk_rect_t(Float32(x0), Float32(y0), Float32(x0 + wide), Float32(y0 + tall)))
  Skia.sk_canvas_clip_rect_with_operation(ctx, clip_r, Skia.SK_CLIP_OP_INTERSECT, true)

  if v.mode == :timeline && !isempty(td.spans) && !isempty(td.lanes)
    draw_timeline(ctx, v, td, x0, y0, wide, tall)
  else
    draw_flamegraph(ctx, v, td, x0, y0, wide, tall)
  end

  Skia.sk_canvas_restore(ctx)
end

draw_flamegraph(ctx, v::FlameView, td::TraceData, x0::Float64, y0::Float64, wide::Float64, tall::Float64) = begin
  span = max(v.view_x1 - v.view_x0, 1e-9)
  has_search = !isempty(strip(v.query))
  sf = skia_font(codefont(), 11px, "Regular")
  fg_light = colorant"#ffffff"
  fg_dark = colorant"#181818"
  match_hi = colorant"#d946ef"
  hover_stroke = colours.ink
  focused = 1 < v.focus_node <= length(td.nodes) ? v.focus_node : 0
  fn = focused > 0 ? td.nodes[focused] : nothing
  fill_paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(fill_paint, true)
  Skia.sk_paint_set_style(fill_paint, Skia.SK_PAINT_STYLE_FILL)
  rect_ref = Ref{Skia.sk_rect_t}()

  try
    for (i, n) in enumerate(td.nodes)
      (n.x1 <= v.view_x0 || n.x0 >= v.view_x1) && continue
      ry = y0 + n.depth * ROW_H_FLAME - v.scroll_y + 4.0
      (ry + ROW_H_FLAME < y0 || ry > y0 + tall) && continue

      rx0 = x0 + max(0.0, (n.x0 - v.view_x0) / span) * wide
      rx1 = x0 + min(1.0, (n.x1 - v.view_x0) / span) * wide
      rw = rx1 - rx0
      rw < 0.6 && continue

      f = td.frames[n.frame]
      base_col = frame_fill(f, v.colour_by)
      alpha = 0.94
      # O(1) interval containment replaces parent-pointer walk `is_ancestor`
      if fn !== nothing && n.depth < fn.depth && n.x0 <= fn.x0 && fn.x1 <= n.x1
        alpha = 0.45
      end
      matched = has_search && (n.frame in v.match_frames)
      if has_search
        base_col = matched ? match_hi : base_col
        alpha = matched ? 0.98 : 0.24
      end

      col = RGBA(base_col.r, base_col.g, base_col.b, alpha)
      rh = ROW_H_FLAME - 2.0
      w_draw = max(1.0, rw - 1.0)
      rect_ref[] = Skia.sk_rect_t(Float32(rx0), Float32(ry), Float32(rx0 + w_draw), Float32(ry + rh))
      Skia.sk_paint_set_color(fill_paint, sk_color(col))
      Skia.sk_canvas_draw_rect(ctx, rect_ref, fill_paint)

      if i == v.hovered_node
        sp = sk_paint(hover_stroke, 1.5)
        Skia.sk_canvas_draw_rect(ctx, rect_ref, sp)
        Skia.sk_paint_delete(sp)
      end

      if w_draw >= 24.0
        lbl = fit_label(sf, f.name, w_draw - 8.0)
        if !isempty(lbl)
          lum = 0.299 * base_col.r + 0.587 * base_col.g + 0.114 * base_col.b
          tcol = has_search && !matched ? colours.dim : (lum > 0.62 ? fg_dark : fg_light)
          draw_skia_text(ctx, sf, lbl, rx0 + 4.0, ry + 13.5, tcol)
        end
      end
    end
  finally
    Skia.sk_paint_delete(fill_paint)
  end
end

draw_timeline(ctx, v::FlameView, td::TraceData, x0::Float64, y0::Float64, wide::Float64, tall::Float64) = begin
  track_x = x0 + LANE_LABEL_W
  track_w = max(1.0, wide - LANE_LABEL_W)
  t_span = max(td.t_max - td.t_min, 1.0)
  vt0 = td.t_min + v.view_x0 * t_span
  vt1 = td.t_min + v.view_x1 * t_span
  vspan = max(vt1 - vt0, 1e-6)
  has_search = !isempty(strip(v.query))
  sf = skia_font(codefont(), 11px, "Regular")
  axis_f = skia_font(SANS, 10px, "Regular")
  match_hi = colorant"#d946ef"

  # Header axis strip & grid lines
  hdr_r = Ref(Skia.sk_rect_t(Float32(x0), Float32(y0), Float32(x0 + wide), Float32(y0 + AXIS_H_TIMELINE)))
  hp = sk_paint(colours.head)
  Skia.sk_canvas_draw_rect(ctx, hdr_r, hp)
  Skia.sk_paint_delete(hp)

  nticks = clamp(floor(Int, track_w / 110.0), 2, 10)
  grid_p = sk_paint(RGBA(colours.line.r, colours.line.g, colours.line.b, 0.7), 1.0)
  for k in 0:nticks
    frac = k / nticks
    gx = track_x + frac * track_w
    Skia.sk_canvas_draw_line(ctx, Float32(gx), Float32(y0 + AXIS_H_TIMELINE), Float32(gx), Float32(y0 + tall), grid_p)
    rel_t = (vt0 - td.t_min) + frac * vspan
    draw_skia_text(ctx, axis_f, format_trace_value(rel_t, td.unit), gx + 4.0, y0 + 14.5, colours.dim)
  end
  Skia.sk_paint_delete(grid_p)

  # Lane backgrounds, labels, and spans
  ly = y0 + AXIS_H_TIMELINE - v.scroll_y
  sep_p = sk_paint(colours.line, 1.0)
  for lane in td.lanes
    lh = max(1, lane.max_depth) * ROW_H_FLAME + 12.0
    if ly + lh >= y0 + AXIS_H_TIMELINE && ly <= y0 + tall
      # Lane separator & label
      Skia.sk_canvas_draw_line(ctx, Float32(x0), Float32(ly + lh), Float32(x0 + wide), Float32(ly + lh), sep_p)
      lbl = fit_label(axis_f, lane.name, LANE_LABEL_W - 14.0)
      draw_skia_text(ctx, axis_f, lbl, x0 + 8.0, ly + 17.0, colours.dim)
      for (idx, sp) in enumerate(td.spans)
        sp.lane == lane.id || continue
        (sp.t1 <= vt0 || sp.t0 >= vt1) && continue
        sx0 = track_x + max(0.0, (sp.t0 - vt0) / vspan) * track_w
        sx1 = track_x + min(1.0, (sp.t1 - vt0) / vspan) * track_w
        sw = sx1 - sx0
        sw < 0.8 && continue
        ry = ly + 4.0 + sp.depth * ROW_H_FLAME
        f = td.frames[sp.frame]
        base_col = frame_fill(f, v.colour_by)
        matched = has_search && (sp.frame in v.match_frames)
        col = has_search ? (matched ? RGBA(match_hi.r, match_hi.g, match_hi.b, 0.96) : RGBA(base_col.r, base_col.g, base_col.b, 0.22)) :
                           RGBA(base_col.r, base_col.g, base_col.b, 0.92)
        r = Ref(Skia.sk_rect_t(Float32(sx0), Float32(ry), Float32(sx0 + max(1.2, sw - 0.8)), Float32(ry + ROW_H_FLAME - 2.0)))
        fp = sk_paint(col)
        Skia.sk_canvas_draw_rect(ctx, r, fp)
        Skia.sk_paint_delete(fp)
        if idx == v.hovered_span
          hp2 = sk_paint(colours.ink, 1.5)
          Skia.sk_canvas_draw_rect(ctx, r, hp2)
          Skia.sk_paint_delete(hp2)
        end
        if sw >= 26.0
          t = fit_label(sf, f.name, sw - 8.0)
          isempty(t) || draw_skia_text(ctx, sf, t, sx0 + 4.0, ry + 13.5, colorant"#ffffff")
        end
      end
    end
    ly += lh
  end
  Skia.sk_paint_delete(sep_p)

  # Vertical divider between lane labels and tracks
  div_p = sk_paint(colours.line, 1.0)
  Skia.sk_canvas_draw_line(ctx, Float32(track_x), Float32(y0), Float32(track_x), Float32(y0 + tall), div_p)
  Skia.sk_paint_delete(div_p)
end

# --- FlameCanvas mouse & keyboard events -------------------------------------------------------

cursor(::FlameCanvas) = :hand

onmouse(c::FlameCanvas, ev::MouseMove) = begin
  v = c.of::FlameView
  mx, my = num(ev.position[1]), num(ev.position[2])
  if c.dragging
    dx = mx - c.drag_x
    abs(dx) > 3.0 && (c.drag_moved = true)
    wide = v.mode == :timeline ? max(1.0, c.box[3] - LANE_LABEL_W) : max(1.0, c.box[3])
    span = c.drag_v1 - c.drag_v0
    shift = -(dx / wide) * span
    nv0 = clamp(c.drag_v0 + shift, 0.0, max(0.0, 1.0 - span))
    v.view_x0 = nv0
    v.view_x1 = min(1.0, nv0 + span)
    return handled
  end
  if v.mode == :timeline
    v.hovered_span = hit_timeline(v, mx, my)
    v.hovered_node = 0
  else
    v.hovered_node = hit_flame(v, mx, my)
    v.hovered_span = 0
  end
  handled
end

onkey(c::FlameCanvas, ev::KeyPress{Keys.mouse_left}) = begin
  focus(c)
  v = c.of::FlameView
  mx, my = num(ev.window.mouse[1]), num(ev.window.mouse[2])
  now_t = time()
  if now_t - c.last_click < 0.35
    c.last_click = 0.0
    reset_flame_zoom!(v)
    return handled
  end
  c.last_click = now_t

  if only_held(ev.window, Keys.cmd)
    td = flame_data(v)
    if v.mode == :timeline
      sid = hit_timeline(v, mx, my)
      sid > 0 && jump_to_frame!(v, td.frames[td.spans[sid].frame])
    else
      nid = hit_flame(v, mx, my)
      nid > 0 && jump_to_frame!(v, td.frames[td.nodes[nid].frame])
    end
    return handled
  end

  c.dragging = true
  c.drag_x = mx
  c.drag_v0 = v.view_x0
  c.drag_v1 = v.view_x1
  c.drag_moved = false
  handled
end

onkey(c::FlameCanvas, ev::KeyRelease{Keys.mouse_left}) = begin
  v = c.of::FlameView
  was_drag = c.dragging
  moved = c.drag_moved
  c.dragging = false
  c.drag_moved = false
  if was_drag && !moved && v.mode == :flame
    mx, my = num(ev.window.mouse[1]), num(ev.window.mouse[2])
    nid = hit_flame(v, mx, my)
    nid > 0 && focus_flame!(v, nid)
  end
  handled
end

onscroll(c::FlameCanvas, ev::MouseScroll) = begin
  v = c.of::FlameView
  dx, dy = num(ev.delta[1]), num(ev.delta[2])
  mx = num(ev.window.mouse[1])
  x0 = v.mode == :timeline ? c.box[1] + LANE_LABEL_W : c.box[1]
  wide = v.mode == :timeline ? max(1.0, c.box[3] - LANE_LABEL_W) : max(1.0, c.box[3])
  if only_held(ev.window, Keys.cmd)
    factor = exp(-dy * 0.08)
    span = v.view_x1 - v.view_x0
    new_span = clamp(span * factor, 1e-4, 1.0)
    anchor = clamp((mx - x0) / wide, 0.0, 1.0)
    center = v.view_x0 + anchor * span
    nv0 = clamp(center - anchor * new_span, 0.0, max(0.0, 1.0 - new_span))
    v.view_x0 = nv0
    v.view_x1 = min(1.0, nv0 + new_span)
    return handled
  end
  if abs(dx) > 0 && is_zoomed(v)
    span = v.view_x1 - v.view_x0
    shift = -dx * 0.015 * span
    nv0 = clamp(v.view_x0 + shift, 0.0, max(0.0, 1.0 - span))
    v.view_x0 = nv0
    v.view_x1 = min(1.0, nv0 + span)
    return handled
  end
  max_y = max(0.0, flame_content_height(v, flame_data(v)) - c.box[4])
  max_y <= 0.0 && return nothing
  v.scroll_y = clamp(v.scroll_y - dy * 18.0, 0.0, max_y)
  handled
end

const KEY_ZERO = getproperty(Keys, Symbol("0"))
onkey(c::FlameCanvas, ev::KeyPress{Keys.escape}) = (reset_flame_zoom!(c.of); handled)
onkey(c::FlameCanvas, ev::KeyPress{KEY_ZERO}) = unmodified(ev) ? (reset_flame_zoom!(c.of); handled) : nothing

# --- Toolbar buttons & Hotspots rows -----------------------------------------------------------

cursor(::FlameButton) = :hand

describe(b::FlameButton) = begin
  bg = b.active ? colours.active : ishovered(b) ? colours.hover : colours.chip
  fg = b.active ? colours.ink : colours.dim
  Row(padding(8px, 3px), child_gap=4px, Alignment.Center, radius(5px),
      background(bg), border(1px, :solid, colours.chip_line),
      (isempty(b.icon) ? () : (Icon(b.icon, size=11px, color=fg),))...,
      label(b.label, 11.5px, color=fg))
end

onkey(b::FlameButton, ev::KeyPress{Keys.mouse_left}) = begin
  v = b.of::FlameView
  if b.kind == :mode
    v.mode = b.value::Symbol
  elseif b.kind == :hide_c
    v.hide_c = !v.hide_c
    v.focus_node = 0
    v.view_x0 = 0.0
    v.view_x1 = 1.0
    v.hovered_node = 0
    update_search!(v, v.query; force=true)
  elseif b.kind == :colour
    v.colour_by = v.colour_by == :category ? :package : :category
  elseif b.kind == :reset
    reset_flame_zoom!(v)
  elseif b.kind == :sort
    v.sort_by = b.value::Symbol
  elseif b.kind == :save
    td = flame_data(v)
    stamp = Dates.format(Dates.now(), "yyyy-mm-dd-HHMMSS")
    out = choose_save_path("Save Profile", "profile-$stamp.jlprof", "jlprof")
    if out !== nothing && !isempty(out)
      save_jlprof(out, td)
      v.path = out
      v.unsaved = false
      e = editor(v)
      e !== nothing && say_result!(e, "Saved $(basename(out)).")
    end
  end
  handled
end

cursor(::HotspotItem) = :hand

describe(item::HotspotItem) = begin
  v = item.of::FlameView
  td = flame_data(v)
  r = item.row::HotspotRow
  bg = ishovered(item) ? colours.hover : iseven(item.index) ? colours.stripe : colours.bg
  loc = isempty(r.file) ? r.mod : r.line > 0 ? "$(basename(r.file)):$(r.line)" : basename(r.file)
  dot_col = frame_fill(td.frames[r.frame], v.colour_by)
  Row(width(grow=grow), height(24px), padding(8px, 0px), child_gap=8px, Alignment.Center, background(bg),
      Box(fixed(8px), height(8px), radius(4px), background(dot_col)),
      Row(width(grow=grow), clip=true, label(r.name, 12px, color=colours.ink)),
      Row(fixed(160px), clip=true, label(loc, 11.5px, color=colours.dim)),
      Row(fixed(86px), justify=Alignment.End, label(format_trace_value(r.self_val, td.unit), 11.5px, color=colours.ink)),
      Row(fixed(86px), justify=Alignment.End, label(format_trace_value(r.total_val, td.unit), 11.5px, color=colours.dim)),
      Row(fixed(54px), justify=Alignment.End, label("$(round(r.self_pct, digits=1))%", 11.5px, color=colours.dim)))
end

onkey(item::HotspotItem, ev::KeyPress{Keys.mouse_left}) = begin
  v = item.of::FlameView
  r = item.row::HotspotRow
  td = flame_data(v)
  if only_held(ev.window, Keys.cmd)
    jump_to_frame!(v, td.frames[r.frame])
  else
    # Clicking a hotspot searches/highlights it and switches back to Flamegraph if wanted, or jumps if it has a file
    jump_to_frame!(v, td.frames[r.frame])
  end
  handled
end

# --- Main FlameView layout ---------------------------------------------------------------------

flame_status_text(v::FlameView, td::TraceData) = begin
  if v.mode == :flame && 1 <= v.hovered_node <= length(td.nodes)
    n = td.nodes[v.hovered_node]
    f = td.frames[n.frame]
    loc = isempty(f.file) ? f.mod : f.line > 0 ? "$(basename(f.file)):$(f.line)" : basename(f.file)
    pct = td.total > 0 ? round(n.total_val / td.total * 100.0, digits=1) : 0.0
    self_pct = td.total > 0 ? round(n.self_val / td.total * 100.0, digits=1) : 0.0
    parts = [f.name]
    isempty(loc) || push!(parts, loc)
    push!(parts, "Total $(format_trace_value(n.total_val, td.unit)) ($pct%)")
    n.self_val > 0 && push!(parts, "Self $(format_trace_value(n.self_val, td.unit)) ($self_pct%)")
    f.kind == FrameKind.gc && push!(parts, "GC")
    f.kind == FrameKind.dispatch && push!(parts, "Runtime dispatch")
    return join(parts, "  ·  ")
  elseif v.mode == :timeline && 1 <= v.hovered_span <= length(td.spans)
    sp = td.spans[v.hovered_span]
    f = td.frames[sp.frame]
    dur = sp.t1 - sp.t0
    return "$(f.name)  ·  $(format_trace_value(dur, td.unit))  ·  @ $(format_trace_value(sp.t0 - td.t_min, td.unit))"
  end
  sum_hit = get(v.parts, :summary_cache, nothing)
  s = if sum_hit isa Tuple && sum_hit[1] === td
    sum_hit[2]
  else
    val = trace_summary(td)
    v.parts[:summary_cache] = (td, val)
    val
  end
  parts = [format_trace_value(s.total, s.unit), "$(s.frame_count) frames"]
  s.gc_pct >= 0.5 && push!(parts, "GC $(round(s.gc_pct, digits=1))%")
  s.dispatch_pct >= 0.5 && push!(parts, "Dispatch $(round(s.dispatch_pct, digits=1))%")
  isempty(s.top_name) || push!(parts, "Top: $(s.top_name)")
  join(parts, "  ·  ")
end

hotspots_panel(v::FlameView, td::TraceData) = begin
  hkey = (objectid(td), v.sort_by)
  hcache = get(v.parts, :hot_rows_cache, nothing)
  rows = if hcache isa Tuple && hcache[1] == hkey
    hcache[2]
  else
    hs = hotspots(td; by=v.sort_by, limit=200)
    rs = [own!(v, HotspotItem(of=v, row=r, index=i)) for (i, r) in enumerate(hs)]
    v.parts[:hot_rows_cache] = (hkey, rs)
    rs
  end
  v.parts[:hot_rows] = rows
  btn_self = get!(v.parts, :sort_self) do; own!(v, FlameButton(of=v, kind=:sort, value=:self, label="Self")) end
  btn_self.active = v.sort_by == :self
  btn_total = get!(v.parts, :sort_total) do; own!(v, FlameButton(of=v, kind=:sort, value=:total, label="Total")) end
  btn_total.active = v.sort_by == :total
  hdr = Row(width(grow=grow), height(26px), padding(8px, 0px), child_gap=8px, Alignment.Center,
            background(colours.head), border(1px, :solid, colours.line)[:bottom],
            Box(fixed(8px)),
            Row(width(grow=grow), label("Function", 11px, color=colours.dim)),
            Row(fixed(160px), label("Location", 11px, color=colours.dim)),
            Row(fixed(86px), justify=Alignment.End, btn_self),
            Row(fixed(86px), justify=Alignment.End, btn_total),
            Row(fixed(54px), justify=Alignment.End, label("%", 11px, color=colours.dim)))
  tall = v.compact ? COMPACT_FLAME_H : 420px
  Column(width(grow=grow), height(tall), radius(6px), border(1px, :solid, colours.line), clip=true,
         hdr,
         reuse!(v.hot_scroll, Column(width(grow=grow), Alignment.Start, rows...)))
end

describe(v::FlameView) = begin
  td = flame_data(v)
  if !isempty(td.problem)
    return Column(width(grow=grow), padding(24px, 16px), child_gap=6px, Alignment.Center,
                  Icon("activity", size=24px, color=colours.faint),
                  Box(label(td.problem, 13px, color=colours.dim)))
  end

  # Sync search input -> match state
  sb = flame_search_box(v)
  update_search!(v, sb.text)

  has_timeline = !isempty(td.spans) && !isempty(td.lanes)
  has_c = v.raw !== nothing && any(f -> f.kind == FrameKind.c, v.raw.frames)

  btn(key, kind, val, lbl; icon="", active=false) = begin
    b = get!(v.parts, key) do; own!(v, FlameButton(of=v, kind=kind, value=val, label=lbl, icon=icon)) end
    b.label = lbl
    b.active = active
    b
  end

  mode_btns = Any[btn(:m_flame, :mode, :flame, "Flamegraph", active=v.mode == :flame)]
  has_timeline && push!(mode_btns, btn(:m_time, :mode, :timeline, "Timeline", active=v.mode == :timeline))
  push!(mode_btns, btn(:m_hot, :mode, :hotspots, "Hotspots", active=v.mode == :hotspots))

  opt_btns = Any[]
  has_c && push!(opt_btns, btn(:opt_c, :hide_c, nothing, "Hide C", active=v.hide_c))
  push!(opt_btns, btn(:opt_col, :colour, nothing, v.colour_by == :category ? "Category" : "Package"))
  is_zoomed(v) && push!(opt_btns, btn(:opt_rst, :reset, nothing, "Reset"))
  v.unsaved && push!(opt_btns, btn(:opt_save, :save, nothing, "Save .jlprof"))

  search_pill = Row(fixed(180px), height(24px), padding(7px, 0px), child_gap=4px, Alignment.Center,
                    radius(5px), background(colours.bg), border(1px, :solid, colours.line),
                    Icon("search", size=11px, color=colours.dim),
                    sb,
                    (!isempty(strip(v.query)) ? (label("$(round(v.match_pct, digits=1))%", 10.5px, color=colorant"#d946ef"),) : ())...)

  toolbar = Row(width(grow=grow), child_gap=6px, Alignment.Center,
                mode_btns..., Box(width(grow=grow)), opt_btns..., search_pill)

  status = Row(width(grow=grow), height(20px), padding(2px, 0px), Alignment.Center, clip=true,
               label(flame_status_text(v, td), 11.5px, color=colours.dim))

  body = v.mode == :hotspots ? hotspots_panel(v, td) : flame_canvas(v)

  Column(width(grow=grow), padding(v.compact ? 8px : 14px, v.compact ? 6px : 10px), child_gap=6px, Alignment.Start,
         name="FlameView", toolbar, status, body)
end

# --- Inline rendering of live Julia `ProfileResult` values -------------------------------------

present(p::ProfileResult) = FlameView(raw=p.data, label=p.label, compact=true, unsaved=true,
                                      hide_c=any(f -> f.kind == FrameKind.c, p.data.frames))
present_inline(p::ProfileResult) = present(p)
present_outcome(p::ProfileResult) = present(p)
