# Virtualized structured log explorer for `.jsonl` and `.ndjson` files:
#
#   - Interactive Skia stacked time-bucket histogram with drag-to-brush time range
#   - Live search (`text`, `key=value`, `level:error`, `/regex/`), level & service chips
#   - Live tailing (`Follow` toggle) with incremental byte-offset refresh
#   - Virtualized rows with inline expandable `JSONTree` detail and keyboard navigation

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border radius px Box Stack Column Row Scroll Alignment GrowType WrapMode Text TextAlign width height SemanticUI ConcreteRect TextInput Icon describe draw reuse! focus handled ishovered cursor rect window_of skia_font redraw_in! MouseScroll
@use "github.com/jkroso/MiniFB.jl/skia" sk_color measure_text
@use Skia
@use Colors: RGBA, @colorant_str
@use InteractiveUtils: clipboard
@use "../base" exports...
@use "../ext_kit" sk_paint
@use "../blocks/json_view" JSONTree plant! json_row json_toggle! json_copy json_row_h json_length
@use "./logs" LOGS LogLevel ALL_LEVELS level_bit level_name LogEntry LogIndex LogHistogramData LogSummary index_logs refresh_logs! read_log_line read_log_json filter_logs log_histogram logs_summary format_log_time

export LogsView, LogHistogramCanvas, LogChip, LogRowNode, InlineLogTree, logs_view_for,
       set_log_query!, toggle_log_level!, set_log_brush!, clear_log_filters!, toggle_log_expand!

const LOG_ROW_H = 24px
const HIST_H = 68.0
const HIST_AXIS_H = 16.0
const COMPACT_LOGS_H = 320px
const FULL_LOGS_H = 520px
const TAIL_INTERVAL = 0.5

# --- level colours (theme-aware) ---------------------------------------------------------------

level_colour(lvl::UInt8) = begin
  dark = dark_page()
  lvl == UInt8(LogLevel.fatal) && return dark ? colorant"#e04f5f" : colorant"#b91c1c"
  lvl == UInt8(LogLevel.error) && return dark ? colorant"#e5636d" : colorant"#dc2626"
  lvl == UInt8(LogLevel.warn)  && return dark ? colorant"#e5a03b" : colorant"#d97706"
  lvl == UInt8(LogLevel.info)  && return dark ? colorant"#5b94eb" : colorant"#2563eb"
  lvl == UInt8(LogLevel.debug) && return dark ? colorant"#7b8da6" : colorant"#64748b"
  lvl == UInt8(LogLevel.trace) && return dark ? colorant"#5d6b7e" : colorant"#94a3b8"
  colours.dim
end

# Stack order in histogram: quietest on bottom, errors/fatal on top so spikes stand out
const HIST_LEVEL_ORDER = (
  UInt8(LogLevel.raw),
  UInt8(LogLevel.trace),
  UInt8(LogLevel.debug),
  UInt8(LogLevel.info),
  UInt8(LogLevel.warn),
  UInt8(LogLevel.error),
  UInt8(LogLevel.fatal),
)

# --- widget types ------------------------------------------------------------------------------

"Clickable chip in `LogsView` toolbar (level filter, service filter, follow toggle, clear)."
@def mutable struct LogChip <: SemanticUI
  of::Any = nothing
  kind::Symbol = :level    # :level | :service | :follow | :clear
  value::Any = nothing
  label::String = ""
  count::Int = 0
  active::Bool = false
  tint::Any = nothing
end

"Skia stacked time-bucket histogram with drag-to-brush time windowing."
@def mutable struct LogHistogramCanvas <: SemanticUI
  of::Any = nothing
  box::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)
  brushing::Bool = false
  brush_start_x::Float64 = 0.0
  brush_end_x::Float64 = 0.0
  hover_bucket::Int = 0
  last_click::Float64 = 0.0
end

"Expandable inline JSON tree for a single log entry (reuses Ladder's `JSONTree` row layout)."
@def mutable struct InlineLogTree <: SemanticUI
  tree::JSONTree = JSONTree()
  entry_idx::Int = 0
end

"One virtualized row in `LogsView`."
@def mutable struct LogRowNode <: SemanticUI
  of::Any = nothing
  pos::Int = 0          # 1-based position in `v.matched`
  entry_idx::Int = 0    # 1-based index in `v.index.entries`
end

"Interactive structured log explorer widget."
@def mutable struct LogsView <: SemanticUI
  path::String = ""
  index::LogIndex = LogIndex()
  matched::Vector{Int} = Int[]
  hist::Any = nothing                  # cached LogHistogramData
  levels::UInt8 = ALL_LEVELS
  services::Set{UInt16} = Set{UInt16}()
  brush_t0::Float64 = -Inf
  brush_t1::Float64 = Inf
  query::String = ""
  follow::Bool = false
  chosen::Int = 0                      # 1-based index into `matched`
  expanded::Set{Int} = Set{Int}()      # entry_idx set
  trees::Dict{Int,InlineLogTree} = Dict{Int,InlineLogTree}()
  dirty::Bool = true
  compact::Bool = false
  last_poll::Float64 = 0.0
  last_count::Int = 0
  parts::Dict{Any,Any} = Dict{Any,Any}()
  scroll::Scroll = Scroll(width(grow=grow), height(grow=grow))
end

"Construct a `LogsView` for `path`."
logs_view_for(path::AbstractString; compact::Bool=false) = begin
  idx = index_logs(path)
  v = LogsView(path=String(path), index=idx, compact=compact, dirty=true, last_count=length(idx.entries))
  recompute_logs!(v)
  v
end

recompute_logs!(v::LogsView) = begin
  v.dirty || return v
  v.matched = filter_logs(v.index; levels=v.levels,
                          services=isempty(v.services) ? nothing : v.services,
                          t_min=v.brush_t0, t_max=v.brush_t1, query=v.query)
  # Histogram shows distribution across full time range with level/service/query applied (ignoring brush so brush stays visible)
  hist_ids = isfinite(v.brush_t0) || isfinite(v.brush_t1) ?
    filter_logs(v.index; levels=v.levels, services=isempty(v.services) ? nothing : v.services, query=v.query) :
    v.matched
  v.hist = log_histogram(v.index, hist_ids; buckets=80)
  v.dirty = false
  v
end

set_log_query!(v::LogsView, q::AbstractString) = begin
  s = String(q)
  sb = get(v.parts, :search, nothing)
  sb !== nothing && sb.text != s && (sb.text = s; sb.anchor = sb.cursor = length(s))
  s == v.query && return v
  v.query = s
  v.dirty = true
  v.chosen = 0
  recompute_logs!(v)
end

toggle_log_level!(v::LogsView, lvl::UInt8; solo::Bool=false) = begin
  bit = level_bit(lvl)
  if solo
    v.levels = v.levels == bit ? ALL_LEVELS : bit
  else
    v.levels = xor(v.levels, bit)
    v.levels == 0 && (v.levels = ALL_LEVELS)
  end
  v.dirty = true
  v.chosen = 0
  recompute_logs!(v)
end

set_log_brush!(v::LogsView, t0::Float64, t1::Float64) = begin
  lo, hi = minmax(t0, t1)
  v.brush_t0, v.brush_t1 = lo, hi
  v.dirty = true
  v.chosen = 0
  recompute_logs!(v)
end

clear_log_filters!(v::LogsView) = begin
  v.levels = ALL_LEVELS
  empty!(v.services)
  v.brush_t0 = -Inf
  v.brush_t1 = Inf
  v.query = ""
  sb = get(v.parts, :search, nothing)
  sb !== nothing && (sb.text = ""; sb.anchor = sb.cursor = 0)
  v.dirty = true
  v.chosen = 0
  recompute_logs!(v)
end

toggle_log_expand!(v::LogsView, entry_idx::Int) = begin
  if entry_idx in v.expanded
    delete!(v.expanded, entry_idx)
    delete!(v.trees, entry_idx)
  else
    length(v.trees) >= 64 && empty!(v.trees)
    push!(v.expanded, entry_idx)
  end
  v
end

has_active_filters(v::LogsView) =
  v.levels != ALL_LEVELS || !isempty(v.services) || isfinite(v.brush_t0) || isfinite(v.brush_t1) || !isempty(strip(v.query))

logs_search_box(v::LogsView) = get!(v.parts, :search) do
  own!(v, TextInput(placeholder="Search text, key=value, or /regex/…", font_family=SANS, font_size=12px,
                    look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text)))
end

logs_hist_canvas(v::LogsView) = get!(v.parts, :hist) do
  own!(v, LogHistogramCanvas(of=v))
end

# --- Skia histogram drawing & brushing ---------------------------------------------------------

draw_hist_text(ctx, font_obj, text::AbstractString, x::Float64, y::Float64, colour) = begin
  isempty(text) && return
  s = String(text)
  blob = GC.@preserve s Skia.sk_textblob_make_from_text(pointer(s), Csize_t(ncodeunits(s)), font_obj.raw, Skia.SK_TEXT_ENCODING_UTF8)
  blob == C_NULL && return
  p = sk_paint(colour)
  Skia.sk_canvas_draw_text_blob(ctx, blob, Float32(x), Float32(y), p)
  Skia.sk_paint_delete(p)
  Skia.sk_textblob_unref(blob)
end

describe(c::LogHistogramCanvas) =
  Box(width(grow=grow), height(px(HIST_H + HIST_AXIS_H)), radius(6px),
      background(colours.block), border(1px, :solid, colours.line), clip=true, name="LogHistogram")

draw(ctx, size, ui::ConcreteRect, c::LogHistogramCanvas) = begin
  v = c.of::LogsView
  x0, y0, wide, tall = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  c.box = (x0, y0, wide, tall)
  (wide <= 4 || tall <= 4) && return
  h = v.hist
  (h isa LogHistogramData && h.max_bucket > 0) || return

  pad_x = 8.0
  pad_top = 6.0
  plot_x = x0 + pad_x
  plot_w = max(1.0, wide - 2pad_x)
  plot_h = max(1.0, HIST_H - pad_top - 2.0)
  plot_bottom = y0 + HIST_H - 2.0
  bw = plot_w / h.buckets

  # Draw stacked bars
  for b in 1:h.buckets
    tot = h.totals[b]
    tot == 0 && continue
    bx = plot_x + (b - 1) * bw
    bar_w = max(1.5, bw - 1.5)
    cur_y = plot_bottom
    for lvl in HIST_LEVEL_ORDER
      cnt = h.counts[b][Int(lvl)+1]
      cnt == 0 && continue
      bh = max(1.5, (cnt / h.max_bucket) * plot_h)
      top_y = max(y0 + pad_top, cur_y - bh)
      col = level_colour(lvl)
      r = Ref(Skia.sk_rect_t(Float32(bx), Float32(top_y), Float32(bx + bar_w), Float32(cur_y)))
      p = sk_paint(RGBA(col.r, col.g, col.b, b == c.hover_bucket ? 1.0 : 0.86))
      Skia.sk_canvas_draw_rect(ctx, r, p)
      Skia.sk_paint_delete(p)
      cur_y = top_y
    end
  end

  # Active brush overlay (either being dragged or committed)
  span = max(h.t_max - h.t_min, 1.0)
  if c.brushing
    bx0, bx1 = minmax(c.brush_start_x, c.brush_end_x)
    bx0 = clamp(bx0, plot_x, plot_x + plot_w)
    bx1 = clamp(bx1, plot_x, plot_x + plot_w)
    if bx1 - bx0 >= 2.0
      r = Ref(Skia.sk_rect_t(Float32(bx0), Float32(y0), Float32(bx1), Float32(plot_bottom)))
      p = sk_paint(RGBA(colours.accent.r, colours.accent.g, colours.accent.b, 0.22))
      Skia.sk_canvas_draw_rect(ctx, r, p)
      Skia.sk_paint_delete(p)
    end
  elseif isfinite(v.brush_t0) && isfinite(v.brush_t1)
    bx0 = plot_x + clamp((v.brush_t0 - h.t_min) / span, 0.0, 1.0) * plot_w
    bx1 = plot_x + clamp((v.brush_t1 - h.t_min) / span, 0.0, 1.0) * plot_w
    r = Ref(Skia.sk_rect_t(Float32(bx0), Float32(y0), Float32(max(bx0 + 2.0, bx1)), Float32(plot_bottom)))
    p = sk_paint(RGBA(colours.accent.r, colours.accent.g, colours.accent.b, 0.20))
    Skia.sk_canvas_draw_rect(ctx, r, p)
    Skia.sk_paint_delete(p)
    sp = sk_paint(colours.accent, 1.5)
    Skia.sk_canvas_draw_line(ctx, Float32(bx0), Float32(y0), Float32(bx0), Float32(plot_bottom), sp)
    Skia.sk_canvas_draw_line(ctx, Float32(bx1), Float32(y0), Float32(bx1), Float32(plot_bottom), sp)
    Skia.sk_paint_delete(sp)
  end

  # Time axis labels
  af = skia_font(SANS, 9.5px, "Regular")
  t_left = format_log_time(h.t_min, span)
  t_mid = format_log_time((h.t_min + h.t_max) / 2, span)
  t_right = format_log_time(h.t_max, span)
  ty = y0 + HIST_H + 11.5
  draw_hist_text(ctx, af, t_left, plot_x, ty, colours.dim)
  mw = Float64(measure_text(af, t_mid)[1])
  draw_hist_text(ctx, af, t_mid, plot_x + (plot_w - mw) / 2, ty, colours.dim)
  rw = Float64(measure_text(af, t_right)[1])
  draw_hist_text(ctx, af, t_right, plot_x + plot_w - rw, ty, colours.dim)
end

cursor(::LogHistogramCanvas) = :crosshair

hist_time_at(c::LogHistogramCanvas, mx::Float64) = begin
  v = c.of::LogsView
  h = v.hist
  h isa LogHistogramData || return NaN
  plot_x = c.box[1] + 8.0
  plot_w = max(1.0, c.box[3] - 16.0)
  frac = clamp((mx - plot_x) / plot_w, 0.0, 1.0)
  h.t_min + frac * max(h.t_max - h.t_min, 1.0)
end

onmouse(c::LogHistogramCanvas, ev::MouseMove) = begin
  v = c.of::LogsView
  mx = num(ev.position[1])
  if c.brushing
    c.brush_end_x = mx
    return handled
  end
  h = v.hist
  if h isa LogHistogramData && c.box[3] > 16.0
    plot_x = c.box[1] + 8.0
    plot_w = max(1.0, c.box[3] - 16.0)
    b = clamp(floor(Int, (mx - plot_x) / plot_w * h.buckets) + 1, 1, h.buckets)
    c.hover_bucket = b
  end
  handled
end

onkey(c::LogHistogramCanvas, ev::KeyPress{Keys.mouse_left}) = begin
  v = c.of::LogsView
  now_t = time()
  if now_t - c.last_click < 0.35
    c.last_click = 0.0
    v.brush_t0 = -Inf
    v.brush_t1 = Inf
    v.dirty = true
    recompute_logs!(v)
    return handled
  end
  c.last_click = now_t
  mx = num(ev.window.mouse[1])
  c.brushing = true
  c.brush_start_x = mx
  c.brush_end_x = mx
  handled
end

onkey(c::LogHistogramCanvas, ev::KeyRelease{Keys.mouse_left}) = begin
  c.brushing || return nothing
  c.brushing = false
  v = c.of::LogsView
  if abs(c.brush_end_x - c.brush_start_x) >= 4.0
    t0 = hist_time_at(c, c.brush_start_x)
    t1 = hist_time_at(c, c.brush_end_x)
    if isfinite(t0) && isfinite(t1)
      set_log_brush!(v, t0, t1)
    end
  else
    # Single click clears existing brush
    if isfinite(v.brush_t0) || isfinite(v.brush_t1)
      v.brush_t0 = -Inf
      v.brush_t1 = Inf
      v.dirty = true
      recompute_logs!(v)
    end
  end
  handled
end

# --- Toolbar chips -----------------------------------------------------------------------------

cursor(::LogChip) = :hand

describe(ch::LogChip) = begin
  bg = if ch.active && ch.tint !== nothing
    RGBA(ch.tint.r, ch.tint.g, ch.tint.b, dark_page() ? 0.28 : 0.16)
  elseif ch.active
    colours.active
  elseif ishovered(ch)
    colours.hover
  else
    colours.chip
  end
  fg = ch.active && ch.tint !== nothing ? ch.tint : ch.active ? colours.ink : colours.dim
  txt = ch.count > 0 ? "$(ch.label) $(commas(ch.count))" : ch.label
  Row(padding(7px, 3px), child_gap=4px, Alignment.Center, radius(5px),
      background(bg), border(1px, :solid, ch.active && ch.tint !== nothing ? RGBA(ch.tint.r, ch.tint.g, ch.tint.b, 0.45) : colours.chip_line),
      label(txt, 11px, color=fg))
end

onkey(ch::LogChip, ev::KeyPress{Keys.mouse_left}) = begin
  v = ch.of::LogsView
  if ch.kind == :level
    toggle_log_level!(v, ch.value::UInt8; solo=only_held(ev.window, Keys.opt))
  elseif ch.kind == :service
    sid = ch.value::UInt16
    if sid in v.services
      delete!(v.services, sid)
    else
      push!(v.services, sid)
    end
    v.dirty = true
    recompute_logs!(v)
  elseif ch.kind == :follow
    v.follow = !v.follow
    if v.follow
      refresh_logs!(v.index) && (v.dirty = true; recompute_logs!(v))
    end
  elseif ch.kind == :clear
    clear_log_filters!(v)
  end
  handled
end

# --- Inline expandable JSONTree for one log row ------------------------------------------------

inline_tree_under(it::InlineLogTree) = begin
  r = rect(it)
  w = window_of(it)
  (r === nothing || w === nothing) && return 0
  mx, my = w.mouse
  (r.left <= mx <= r.left + r.width && r.top <= my <= r.top + r.height) || return 0
  h = json_row_h(editor(it))
  i = floor(Int, (my - r.top) / h) + 1
  1 <= i <= length(it.tree.rows) ? i : 0
end

describe(it::InlineLogTree) = begin
  e = editor(it)
  t = it.tree
  over = inline_tree_under(it)
  w = window_of(it)
  has_keys = w !== nothing && w.focus === it
  cap = min(length(t.rows), 80)
  Column(width(grow=grow), padding(14px, 6px, 8px, 28px), background(colours.block),
         border(1px, :solid, colours.line)[:bottom], Alignment.Start,
         [json_row(t, e, i, i == over, has_keys) for i in 1:cap]...)
end

cursor(it::InlineLogTree) = (i = inline_tree_under(it); i > 0 && json_length(it.tree.rows[i].value) > 0 ? :hand : :arrow)

onkey(it::InlineLogTree, ev::KeyPress{Keys.mouse_left}) = begin
  i = inline_tree_under(it)
  focus(it)
  i == 0 && return handled
  it.tree.chosen = i
  json_toggle!(it.tree, i; all=only_held(ev.window, Keys.opt))
  handled
end

onkey(it::InlineLogTree, ev::KeyPress{Keys.c}) = begin
  only_held(ev.window, Keys.cmd) || return nothing
  i = it.tree.chosen
  1 <= i <= length(it.tree.rows) && clipboard(json_copy(it.tree.rows[i].value))
  handled
end

# --- Virtualized log rows ----------------------------------------------------------------------

cursor(::LogRowNode) = :hand

describe(r::LogRowNode) = begin
  v = r.of::LogsView
  en = v.index.entries[r.entry_idx]
  is_sel = v.chosen == r.pos
  is_open = r.entry_idx in v.expanded
  bg = is_sel ? colours.select : ishovered(r) ? colours.hover : iseven(r.pos) ? colours.stripe : colours.bg
  lcol = level_colour(en.level)
  lbg = RGBA(lcol.r, lcol.g, lcol.b, dark_page() ? 0.24 : 0.14)
  span_ms = v.index.has_ts ? max(v.index.max_ts - v.index.min_ts, 0.0) : 0.0
  ts_txt = isfinite(en.ts_ms) ? format_log_time(en.ts_ms, span_ms) : lpad(string(en.line_no), 5)
  svc_txt = en.service_id > 0 && en.service_id <= length(v.index.services) ? v.index.services[en.service_id] : ""

  Row(width(grow=grow), height(LOG_ROW_H), padding(8px, 0px), child_gap=8px, Alignment.Center, background(bg), clip=true,
      Icon(is_open ? "chevron-down" : "chevron-right", size=10px, color=colours.dim),
      Box(fixed(84px), clip=true, Text(ts_txt, size=11px, family=codefont(), color=colours.dim, wrap=WrapMode.none)),
      Row(fixed(48px), height(17px), justify=Alignment.Center, Alignment.Center, radius(4px), background(lbg),
          Text(level_name(en.level), size=9.5px, family=SANS, color=lcol, wrap=WrapMode.none)),
      (isempty(svc_txt) ? () : (Row(padding(5px, 1px), radius(4px), background(colours.chip),
          Text(svc_txt, size=10.5px, family=SANS, color=colours.dim, wrap=WrapMode.none)),))...,
      Row(width(grow=grow), clip=true,
          Text(en.preview, size=11.5px, family=codefont(), color=colours.ink, wrap=WrapMode.none)))
end

onkey(r::LogRowNode, ev::KeyPress{Keys.mouse_left}) = begin
  v = r.of::LogsView
  focus(v)
  v.chosen = r.pos
  toggle_log_expand!(v, r.entry_idx)
  handled
end

# --- Main LogsView layout & keyboard handling --------------------------------------------------

onkey(v::LogsView, ev::KeyPress{Keys.down}) = begin
  unmodified(ev) || return nothing
  isempty(v.matched) && return handled
  v.chosen = clamp(v.chosen + 1, 1, length(v.matched))
  handled
end

onkey(v::LogsView, ev::KeyPress{Keys.up}) = begin
  unmodified(ev) || return nothing
  isempty(v.matched) && return handled
  v.chosen = clamp(v.chosen <= 1 ? 1 : v.chosen - 1, 1, length(v.matched))
  handled
end

onkey(v::LogsView, ev::KeyPress{Keys.enter}) = begin
  unmodified(ev) || return nothing
  1 <= v.chosen <= length(v.matched) && toggle_log_expand!(v, v.matched[v.chosen])
  handled
end

onkey(v::LogsView, ev::KeyPress{Keys.escape}) = begin
  if isfinite(v.brush_t0) || isfinite(v.brush_t1)
    v.brush_t0 = -Inf
    v.brush_t1 = Inf
    v.dirty = true
    recompute_logs!(v)
    return handled
  end
  nothing
end

onkey(v::LogsView, ev::KeyPress{Keys.c}) = begin
  only_held(ev.window, Keys.cmd) || return nothing
  if 1 <= v.chosen <= length(v.matched)
    raw = read_log_line(v.index, v.matched[v.chosen])
    isempty(raw) || clipboard(raw)
    e = editor(v)
    e !== nothing && say_result!(e, "Copied log line.")
  end
  handled
end

expanded_detail(v::LogsView, entry_idx::Int) = begin
  en = v.index.entries[entry_idx]
  if en.is_json
    obj = read_log_json(v.index, entry_idx)
    if obj !== nothing
      it = get!(v.trees, entry_idx) do
        t = JSONTree(path=v.path)
        plant!(t, obj, 40)
        own!(v, InlineLogTree(tree=t, entry_idx=entry_idx))
      end
      return it
    end
  end
  raw = read_log_line(v.index, entry_idx)
  Box(width(grow=grow), padding(14px, 6px, 8px, 28px), background(colours.block),
      border(1px, :solid, colours.line)[:bottom], Alignment.Start,
      Text(raw, size=11.5px, family=codefont(), color=colours.dim, wrap=WrapMode.words))
end

cached_logs_summary(v::LogsView) = begin
  idx = v.index
  key = (idx.indexed_bytes, length(idx.entries))
  hit = get(v.parts, :summary_cache, nothing)
  hit isa Tuple && hit[1] == key && return hit[2]::LogSummary
  s = logs_summary(idx)
  v.parts[:summary_cache] = (key, s)
  s
end

cached_service_order(v::LogsView) = begin
  idx = v.index
  key = (idx.indexed_bytes, length(idx.entries))
  hit = get(v.parts, :svc_order_cache, nothing)
  hit isa Tuple && hit[1] == key && return hit[2]::Vector{Int}
  order = first(sortperm(idx.service_counts; rev=true), 5)
  v.parts[:svc_order_cache] = (key, order)
  order
end

logs_status_line(v::LogsView) = begin
  c = logs_hist_canvas(v)
  h = v.hist
  if ishovered(c) && h isa LogHistogramData && 1 <= c.hover_bucket <= h.buckets && h.max_bucket > 0
    span = max(h.t_max - h.t_min, 1.0)
    bt0 = h.t_min + (c.hover_bucket - 1) / h.buckets * span
    bt1 = h.t_min + c.hover_bucket / h.buckets * span
    tot = h.totals[c.hover_bucket]
    errs = h.counts[c.hover_bucket][Int(LogLevel.error)+1] + h.counts[c.hover_bucket][Int(LogLevel.fatal)+1]
    warns = h.counts[c.hover_bucket][Int(LogLevel.warn)+1]
    parts = ["$(format_log_time(bt0, span)) – $(format_log_time(bt1, span))", "$tot lines"]
    errs > 0 && push!(parts, "$errs errors")
    warns > 0 && push!(parts, "$warns warns")
    return join(parts, "  ·  ")
  end
  s = cached_logs_summary(v)
  shown = length(v.matched)
  parts = [shown == s.lines ? "$(commas(s.lines)) lines" : "$(commas(shown)) / $(commas(s.lines)) lines"]
  s.errors > 0 && push!(parts, "$(commas(s.errors)) errors ($(round(s.error_rate, digits=1))%)")
  s.warns > 0 && push!(parts, "$(commas(s.warns)) warns")
  s.has_latency && push!(parts, "p50 $(round(s.p50_ms, digits=1)) ms · p95 $(round(s.p95_ms, digits=1)) ms")
  v.follow && push!(parts, "Following live")
  join(parts, "  ·  ")
end

describe(v::LogsView) = begin
  # Live tailing poll
  if v.follow && !isempty(v.path)
    now_t = time()
    if now_t - v.last_poll >= TAIL_INTERVAL
      v.last_poll = now_t
      prev_bytes = v.index.indexed_bytes
      if refresh_logs!(v.index)
        v.index.indexed_bytes < prev_bytes && (empty!(v.trees); empty!(v.expanded))
        v.dirty = true
      end
    end
    redraw_in!(v, TAIL_INTERVAL)
  end

  # Sync search input
  sb = logs_search_box(v)
  sb.text == v.query || set_log_query!(v, sb.text)
  recompute_logs!(v)

  if !isempty(v.index.problem)
    return Column(width(grow=grow), padding(24px, 16px), child_gap=6px, Alignment.Center,
                  Icon("file-earmark-text", size=24px, color=colours.faint),
                  Box(label(v.index.problem, 13px, color=colours.dim)))
  end

  chip(key, kind, val, lbl, cnt, active, tint=nothing) = begin
    ch = get!(v.parts, key) do; own!(v, LogChip(of=v, kind=kind, value=val, label=lbl)) end
    ch.label = lbl
    ch.count = cnt
    ch.active = active
    ch.tint = tint
    ch
  end

  # Level filter chips (only levels present in file)
  lvl_chips = Any[]
  for lvl in (LogLevel.fatal, LogLevel.error, LogLevel.warn, LogLevel.info, LogLevel.debug, LogLevel.trace, LogLevel.raw)
    c_u8 = UInt8(lvl)
    cnt = v.index.level_counts[Int(c_u8)+1]
    cnt == 0 && continue
    on = (v.levels & level_bit(c_u8)) != 0
    push!(lvl_chips, chip((:lvl, c_u8), :level, c_u8, level_name(c_u8), cnt, on, level_colour(c_u8)))
  end

  # Service chips (when multiple services exist, show top 5)
  svc_chips = Any[]
  if length(v.index.services) > 1
    for sid in cached_service_order(v)
      u16 = UInt16(sid)
      push!(svc_chips, chip((:svc, u16), :service, u16, v.index.services[sid], v.index.service_counts[sid], u16 in v.services))
    end
  end

  search_pill = Row(width(grow=grow, min=180px), height(24px), padding(7px, 0px), child_gap=5px, Alignment.Center,
                    radius(5px), background(colours.bg), border(1px, :solid, colours.line),
                    Icon("search", size=11px, color=colours.dim), sb)

  follow_btn = chip(:follow, :follow, nothing, v.follow ? "Following" : "Follow", 0, v.follow, v.follow ? colours.added : nothing)
  clear_btns = has_active_filters(v) ? (chip(:clear, :clear, nothing, "Clear", 0, false),) : ()

  bar1 = Row(width(grow=grow), child_gap=6px, Alignment.Center, search_pill, clear_btns..., follow_btn)
  bar2 = Row(width(grow=grow), child_gap=5px, Alignment.Center, lvl_chips...,
             (isempty(svc_chips) ? () : (Box(fixed(8px)), svc_chips...))...)

  hist_nodes = v.index.has_ts && v.hist isa LogHistogramData && v.hist.max_bucket > 0 ? (logs_hist_canvas(v),) : ()

  status = Row(width(grow=grow), height(18px), padding(2px, 0px), Alignment.Center, clip=true,
               label(logs_status_line(v), 11.5px, color=colours.dim))

  # Virtualized row list
  view_h = v.compact ? COMPACT_LOGS_H : FULL_LOGS_H
  n = length(v.matched)
  if v.follow && length(v.index.entries) > v.last_count
    v.last_count = length(v.index.entries)
    v.scroll.offset = max(0px, LOG_ROW_H * n - view_h)
  end
  lo = clamp(floor(Int, v.scroll.offset / LOG_ROW_H) - 4, 0, n)
  hi = min(n, lo + ceil(Int, view_h / LOG_ROW_H) + 10)

  row_nodes = Any[]
  for pos in (lo+1):hi
    eidx = v.matched[pos]
    push!(row_nodes, own!(v, LogRowNode(of=v, pos=pos, entry_idx=eidx)))
    if eidx in v.expanded
      push!(row_nodes, expanded_detail(v, eidx))
    end
  end

  list_inner = n == 0 ?
    Column(width(grow=grow), padding(24px, 16px), Alignment.Center, label("No log lines match the current filter.", 12.5px, color=colours.dim)) :
    Column(width(grow=grow), Alignment.Start, spacer(LOG_ROW_H * lo), row_nodes..., spacer(LOG_ROW_H * max(0, n - hi)))

  list_box = Box(width(grow=grow), height(view_h), radius(6px), background(colours.bg),
                 border(1px, :solid, colours.line), clip=true,
                 reuse!(v.scroll, list_inner))

  Column(width(grow=grow), padding(v.compact ? 8px : 14px, v.compact ? 6px : 10px), child_gap=6px, Alignment.Start,
         name="LogsView", bar1, bar2, hist_nodes..., status, list_box)
end
