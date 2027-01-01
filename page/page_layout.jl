# The page's lines, laid out: where the page starts, how wide its text is, and an item for each line and block

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" epoch padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe redraw_in!
@use "../markdown" Kind Line isdivider front_matter MATTER TOML_MATTER MATH
@use "../markdown" COMMENT wide_above
@use "../blocks/sheet" parts
@use "../blocks/calc_async" CALC_GEN
@use "../code/givers" block_names_ver
@use "../files/eml" => Eml
@use "../base" exports...
@use "../blocks/math_view" exports...
@use "../code/julia_levels" exports...
@use "../blocks/csv_view" exports...
@use "../blocks/json_view" exports...
@use "../files/file_view" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/columns_view" exports...
@use "./wide_code" exports...
@use "../files/long_file" exports...
@use "./slides_view" exports...
@use "./cover_view" exports...
@use "../files/email_view" exports...
@use "../files/email_head" exports...
@use "../files/media_view" exports...
@use "./page_extras" exports...
@use "../agent/window" exports...
@use "../code/sum_functions" exports...
@use "../window/top_bar" exports...
@use "./editing" exports...
@use "../window/tabs" side_least
@use "../window/fill_view" fill_wide
@use "./caret_span" caret_span
@use "./kpi_bar" kpi_room
@use "./page_async" PageLoadState LoadingBox page_async page_load_state page_pending LAYOUT_BUDGET UNSEEN_BUDGET FORCE_SYNC_PAGE

export reusable_text, PLAIN_KINDS, keep_plain!, page_margin, page_x, reveal!, sheet_page, text_inset, right_room, right_beside,
       own_page, unlist!, text_room, table_room, widest, at_width, widen_text!

# --- the page's lines, laid out ----------------------------------------------------
#
# How far under the top bar the page starts, how wide its text is, and where
# its left edge is. `layout!` makes an item for each line and block of the
# page, and `reveal!` scrolls the page so that the caret shows.

"True when the page shows a CSV file as a table, or a database's tables"
sheet_page(b::Buffer) = b.view == :file && lowercase(splitext(b.path)[2]) in (TABLES..., DATABASES...)

const PAGE_TOP_HOOK = HookCache(Tuple{Any,Any})
const PAGE_MARGIN_HOOK = HookCache(Tuple{Any,Any})
const PAGE_FILLS_HOOK = HookCache(Tuple{Any,Any})
const TABLE_VIEW_HOOK = HookCache(Tuple{Any,Any,Any,Any,Any})

"How far under the top bar the page starts. A CSV file's table and a JSON file's tree start nearer than the text of a page does, and a kind of folder can say how near its own page starts."
page_top(e) = begin
  o = page_object(e)
  own = (o === nothing || hook_is_default(PAGE_TOP_HOOK, page_top, typeof(e), typeof(o))) ? nothing : Base.invokelatest(page_top, e, o)
  own !== nothing ? convert(px, own) : sheet_page(e.buf) || (e.buf.view == :file && json_page(e.buf)) ? SHEET_ABOVE : PAGE_TOP
end

"""
How far under the top bar the page of `o` starts, for a file or a folder that's
shown its own way, or nothing for the room that a page of text has. What the
page shows is `LIVE_GAP` further down. A kind of folder has a method of this,
and of `page_margin`, for a page like a table, which wants less room round it.
"""
page_top(e, @nospecialize(o)) = nothing

"How much room the page of `o` has at each side, for a file or a folder that's shown its own way, or nothing for the room that a page of text has"
page_margin(e, @nospecialize(o)) = nothing

"How much room the page has at each side: the least beside a page's text, or what the kind of the file or folder that shows says"
page_x(e) = (o = page_object(e); (o === nothing || hook_is_default(PAGE_MARGIN_HOOK, page_margin, typeof(e), typeof(o))) ? PAGE_X : convert(px, something(Base.invokelatest(page_margin, e, o), PAGE_X)))

"""
How much of the window's width the outline at the right takes from the page's
text, so the outline never lies over the words you read. A page that covers the
page's space lays itself out beside the outline, and in agent mode the page's
card has its own room. Another panel, like git's, is beside the page and not
over it: see `right_beside`.
"""
right_room(e) = agent_shows(e) || page_covered(e) || !(right_view(e) isa OutlinePane) ? 0px : right_w(e) * right_opened(e)

"""
How much of the window's width a panel at the right like git's takes from the
page, as far as it's open. It's beside the page in the window's row, so every
page is narrower while it shows, a page that covers the page's space too. The
outline lies over the page instead (see `right_room`), and in agent mode the
page's card has its own room.
"""
right_beside(e) = agent_shows(e) ? 0px : (v = right_view(e); v === nothing || v isa OutlinePane ? 0px : right_w(e) * right_opened(e))

"How wide the page's text could be: the room that the window has for it, less the room at each side of the text"
text_room(e) = begin
  w, _ = window_size(e)
  # While the sidebar slides, the text keeps the width it has beside the
  # sidebar, so it doesn't wrap again on each frame
  # The numbers of a file's lines have room on the left of the text
  # The lines of a block that fill the window have no sidebar beside them
  alone = lowered(e) !== nothing
  # A side menu's compact form keeps its width beside the text while the sidebar is closed
  beside = alone ? 0px : e.panel || sliding(e) ? panel_w(e) : side_least(e)
  # In agent mode, the text is on the page's card, which keeps its width while a pane slides.
  # The outline at the right takes its room, and so does another panel, like git's, which is beside the page.
  (agent_shows(e) ? page_card_wide(e) : w - beside - right_room(e) - right_beside(e)) - 2page_x(e) - gutter(e)
end

"How wide the page's text is in the window"
text_width(e) = begin
  room = text_room(e)
  alone = lowered(e) !== nothing
  # A file of code or of text takes all the room that the window has, and so do a CSV file's table and
  # the lines of a block that fill the window. A page is no wider than the settings say. A page of a blog is
  # as wide as its site's text, for as many words to a line. A page with comments leaves room for them at its right.
  (numbered(e.buf) || alone || json_page(e.buf) || bytes_page(e.buf) || sheet_page(e.buf) || own_page(e)) && return max(room, 240px)
  look = given_look(e)
  clamp(room - comment_room(e), 240px, e.look == :site ? SITE_MEASURE * TEXT_SIZE * e.zoom :
                                       look !== nothing ? look.measure * TEXT_SIZE * e.zoom : e.widest * e.zoom)
end

"""
How wide a table on the page can be. A table whose columns don't fit across the
page's text can be wider than the text, out into the room at each side of it,
when the window has that room and a line `%%wide%%` is just above the table:
see `grid` and `widened`. A page with comments in its margin and a page that
shows as slides keep their tables as wide as their text.
"""
table_room(e) = begin
  w = text_width(e)
  comment_room(e) > 0px || slideshow(e) !== nothing || hosted(e) !== nothing ? w : max(w, text_room(e))
end

"""
How far the left edge of the page's text is from the left edge of the window.
A page's text is in the middle of the space beside the file panel. A file with
numbered lines starts at the left of that space, after its numbers, unless it's
scrolled to the right.
"""
text_left(e) = begin
  side, space = page_span(e)
  # The lines of a file's bytes start at the left too, and scroll to the right as numbered lines do
  # ... and a page of text is in the middle of the page's room, beside the outline or git's panel at the right
  numbered(e.buf) || bytes_page(e.buf) ? side + PAGE_X + gutter(e) - sideways(e) :
  # The lines of a block that fill the window have their numbers at the left, and fill the rest of the room
  numbers(e) ? side + page_x(e) + gutter(e) : side + text_inset(e, space)
end

"""
How far the left edge of a page's text is from the left edge of `space`, the
room beside the file panel. The text is in the middle of it. When the page's
comments at its right don't fit in the margin there, the text and the comments
are in the middle together, so the text is to the left of the middle.
"""
text_inset(e, space) = begin
  extra = comment_room(e)
  extra == 0px && return max(page_x(e), (space - e.width) / 2)
  before = comment_balance(e, space)
  max(page_x(e), (space - e.width - extra - before) / 2) + before
end

# A page of Markdown is laid out again in each frame, since what a block shows
# can change with no change to the text. A line of plain text is different: it
# only changes when its text does. So each such line is kept by its number,
# with what it was laid out from, and the next frame takes it as it is when
# the line still has that text and is still the same kind of line. A long
# page then costs little more in a frame than a short one. The lines are kept
# with the other layouts, in `e.flows`, so what empties those empties them too.

"The kinds of line that are laid out from their own text alone. A to-do item is left out: on a day before today its box shows that day's tick."
const PLAIN_KINDS = (Kind.blank, Kind.paragraph, Kind.heading, Kind.bullet, Kind.ordered, Kind.blockquote, Kind.code, Kind.rule)

"Keep line `i` as it was laid out in this frame, for the next frame, when its layout came from its text alone (or footnote stamp for footnotes)"
keep_plain!(e, kept::Vector{Union{Nothing,PlainLine}}, b::Buffer, i::Int, line::Line, flow::Flow, tall::px) = begin
  text = b.lines[i]
  # A picture, what inline code made, and comments come from more than the line's text;
  # a footnote's number only changes when the footnote numbering changes
  plain = line.kind in PLAIN_KINDS && !occursin("![", text) && !occursin(INLINE, text) && !occursin("%%", text) &&
          raw_part(b, i) === nothing
  if plain
    ver = (!flow.raw && occursin("[^", text)) ? notes_stamp(e) : 0
    open = line.kind == Kind.code ? string_opens(b)[i] : '\0'
    kept[i] = PlainLine(text, line, flow.raw, open, flow, tall, ver)
  else
    kept[i] = nothing
  end
end

"True when line `i` is inside an active column or a folded `columns` block header/blank"
in_col_or_fold(columns, i::Int) = begin
  columns === nothing && return false
  columns.now !== nothing && return true
  fold_for_line(columns, i) !== nothing
end

# Only the active document can reuse its last layout. Keep a weak reference
# so a tab switch doesn't leave a second item vector pinned by the cache.
struct TextRegion
  key::Tuple
  items::WeakRef
  ready::Bool
end

text_key(e, b, room; columns=false) = begin
  caret, anchor = b.caret, b.anchor
  # On ordinary rich paragraphs the caret affects only the paint. Keep
  # exact positions for selections, markup, comments and embedded content.
  i = caret[1]
  if columns && rich(b) && caret == anchor && 1 <= i <= length(b.lines) &&
     kinds(b)[i].kind == Kind.paragraph && by_runs(b, i) && !comment_only(b.lines[i])
    caret = anchor = nothing
  end
  (objectid(b), b.path, b.version, caret, anchor, b.reading, b.fixed, b.plain,
   block_selection(b), picked(b), e.width, room, body(e), e.look, e.theme,
   e.code_font, e.code_weight, e.code_scale, e.indent, notes_stamp(e), epoch[],
   objectid(b.lines), length(b.lines))
end

# Prove eligibility only when a second frame asks for the same layout. Typing
# successive characters should never add a scan to the ordinary layout pass.
static_text(items, cache::PlainCache, nstamp::Int) = begin
  length(items) == length(cache.kept) || return false
  for (i, it) in enumerate(items)
    line = cache.kept[i]
    line !== nothing && line.flow === it.content && (line.ver == 0 || line.ver == nstamp) || return false
    it.first == it.last == i || return false
    for row in line.flow.lines, seg in row.segs
      seg.node === nothing || return false
    end
  end
  true
end

const PAGE_CHUNK = 64
const PAGE_CHUNK_MIN = 256

page_style_key(e, b, room) =
  (objectid(b), b.path, b.reading, b.fixed, b.plain, block_selection(b),
   e.width, room, body(e), e.look, e.theme, e.code_font, e.code_weight,
   e.code_scale, e.indent, notes_stamp(e))

static_flow(f::Flow) = begin
  for row in f.lines
    for seg in row.segs
      seg.node === nothing || return false
    end
  end
  true
end

static_grid(g::Grid, b::Buffer, from::Int, to::Int, runs::Vector{Tuple{Int,Int}},
            caret_line::Int, anchor_line::Int, pv) = begin
  isspread(g) && return false
  (from <= caret_line <= to || from <= anchor_line <= to) && return false
  pv !== nothing && from <= pv.line <= to && return false
  @inbounds for L in from:to
    runs[L][1] == 0 || return false
    t = b.lines[L]
    (occursin("![", t) || occursin(INLINE, t) || occursin("%%", t)) && return false
  end
  for row in g.flows
    for f in row
      static_flow(f) || return false
    end
  end
  true
end

shift_grid_chunk(c::PageChunk, delta::Int) = begin
  (delta == 0 || c.grids == 0) && return c
  items = Vector{Item}(undef, length(c.items))
  @inbounds for j in eachindex(c.items)
    it = c.items[j]
    if it.content isa Grid
      g = it.content::Grid
      g2 = Grid(g.rows .+ delta, g.widths, g.heights, g.cells, g.flows, g.head, g.left, g.values, g.col_x, g.row_y)
      items[j] = Item(it.first, it.last, it.top, it.tall, g2)
    else
      items[j] = it
    end
  end
  PageChunk(c.count, c.lines, items, c.height, c.static, c.has_code, c.grids)
end

"Slice globally-positioned `items` covering `first_line..last_line` into local-coordinate `PageChunk`s."
append_page_chunks!(out::Vector{PageChunk}, items::Vector{Item}, kept::Vector{Union{Nothing,PlainLine}},
                    ks::Vector{Line}, runs::Vector{Tuple{Int,Int}}, b::Buffer, caret_line::Int,
                    anchor_line::Int, pv, no_table_obj::Bool) = begin
  isempty(items) && return out
  m = length(items)
  idx = 1
  while idx <= m
    c_start_idx = idx
    c_first = @inbounds items[idx].first
    c_top = @inbounds items[idx].top
    c_static = true
    c_has_code = false
    c_grids = 0
    c_last = c_first
    c_end_y = c_top
    while idx <= m
      it = @inbounds items[idx]
      c_last = it.last
      c_end_y = it.top + it.tall
      if it.content isa Grid
        c_grids += 1
        c_static && (c_static = no_table_obj && static_grid(it.content::Grid, b, it.first, it.last, runs, caret_line, anchor_line, pv))
      elseif c_static
        if it.first != it.last || !(it.content isa Flow) || @inbounds(runs[it.first][1]) != 0
          c_static = false
        else
          kl = @inbounds kept[it.first]
          c_static = (kl !== nothing && kl.flow === it.content && static_flow(it.content))
        end
      end
      if !c_has_code && it.first == it.last && @inbounds(ks[it.first].kind) == Kind.code
        c_has_code = true
      end
      idx += 1
      c_last - c_first + 1 >= PAGE_CHUNK && break
    end
    cnt = idx - c_start_idx
    local_items = Vector{Item}(undef, cnt)
    l_off = c_first - 1
    l_top = 0px
    @inbounds for j in 1:cnt
      it = items[c_start_idx + j - 1]
      local_items[j] = Item(it.first - l_off, it.last - l_off, l_top, it.tall, it.content)
      l_top += it.tall
    end
    push!(out, PageChunk(cnt, c_last - c_first + 1, local_items, l_top, c_static, c_has_code, c_grids))
  end
  out
end

build_page_layout(chunks::Vector{PageChunk}, b::Buffer, ks::Vector{Line}, opens, skey, full_key) = begin
  nc = length(chunks)
  ends = Vector{Int}(undef, nc)
  line_ends = Vector{Int}(undef, nc)
  bottoms = Vector{px}(undef, nc)
  ec = 0
  lc = 0
  yc = 0px
  all_st = true
  @inbounds for k in 1:nc
    c = chunks[k]
    ec += c.count
    lc += c.lines
    yc += c.height
    all_st &= c.static
    ends[k] = ec
    line_ends[k] = lc
    bottoms[k] = yc
  end
  PageLayout(chunks, ends, line_ends, bottoms, ec, lc, b.version, ks, opens,
             b.caret[1], b.anchor[1], picked(b), skey, all_st, full_key)
end

rich_layout_key(e, base, scroll) =
  (base, sums_run[], table_reads[], CALC_GEN[], CODE_RUNS[],
   block_names_ver(e), PICTURES_EPOCH[], pointed(e), scrub_preview(e), scroll, window_size(e)[2], e.zoom)

"True when an item's layout height depends only on rich_layout_key (no self-resizing interactive widget)."
reusable_column_item(it::Item) = it.content isa Flow || it.content isa Grid
reusable_rich_item(it::Item) =
  reusable_column_item(it) || it.content isa Sheet ||
  (it.content isa Live && it.content.node isa ChartView && !it.content.node.sourcing)

reusable_text(e) = begin
  b = e.buf
  pc = page_cache(e, b)
  if b.view == :code
    e.layout isa FileLayout && return true
    laid = pc.laid
    return laid isa Laid && laid.version == b.version && laid.items === e.layout
  end
  if e.layout isa PageLayout
    return e.layout.all_static
  end
  r = pc.text_region
  r isa TextRegion && r.ready && r.items.value === e.layout
end

# --- viewport-first frame-budgeted progressive layout --------------------------------

const EMPTY_VLINES = VLine[]

"Lightweight placeholder Flow for an estimated item; tall(f) == h and renders as empty space."
est_flow(h::px) = Flow(EMPTY_VLINES, 0px, 0px, h, 0px, Kind.blank, false)

"Clear `PageLoadState.layout_incomplete` without allocating state if none exists."
clear_layout_incomplete!(e) = begin
  st = get(e.states, PageLoadState, nothing)
  st isa PageLoadState && (st.layout_incomplete = false)
  nothing
end

"In-progress viewport-first layout for a Markdown buffer, stored in `PageCache.prog_layout`."
mutable struct ProgressiveLayout
  key::Tuple
  caret::Pos
  anchor::Pos
  picked::Union{Nothing,Tuple{Int,Int}}
  items::Vector{Item}
  real::BitVector
  ordinals::Vector{Int}
  est_count::Int
  scan_cursor::Int
  wide_spans::Vector{CodeSpan}
  dyn_stamp::Tuple{Int,Int,Int,Int,UInt,Int}
  pic_epoch::Int
  calc_gen::Int
end

prog_base_key(e, b, room) =
  (objectid(b), b.path, b.version, b.plain, b.reading, b.fixed, block_selection(b),
   e.width, room, body(e), e.look, e.theme, e.code_font, e.code_weight, e.code_scale,
   e.indent, notes_stamp(e), epoch[], objectid(b.lines), length(b.lines))

"Buffer + style identity key used after progressive layout completes so ordinary typing edits stay synchronous."
prog_style_key(e, b, room) =
  (objectid(b), b.path, b.plain, b.reading, b.fixed,
   e.width, room, body(e), e.look, e.theme, e.code_font, e.code_weight, e.code_scale, e.indent)

current_dyn_stamp(e) = (sums_run[], table_reads[], CALC_GEN[], CODE_RUNS[], block_names_ver(e), PICTURES_EPOCH[])

item_has_picture_syntax(b::Buffer, it::Item) = begin
  n = length(b.lines)
  @inbounds for L in it.first:min(it.last, n)
    occursin("![", b.lines[L]) && return true
  end
  false
end

"Mark realized picture placeholders, picture-syntax items, and view blocks dirty in `prog` when decoded images or PDF pages arrive."
invalidate_prog_pictures!(prog::ProgressiveLayout, b::Buffer) = begin
  @inbounds for k in eachindex(prog.items)
    prog.real[k] || continue
    it = prog.items[k]
    it.content isa Live && it.content.node isa Picture && continue
    if (it.content isa Live && (it.content.node isa LoadingBox || it.content.node isa ViewBlock)) || item_has_picture_syntax(b, it)
      prog.real[k] = false
      prog.est_count += 1
      prog.scan_cursor = min(prog.scan_cursor, k)
    end
  end
  nothing
end

"Mark realized deferred block items dirty in `prog` so the next frame can initialize them within its budget."
invalidate_prog_deferred_views!(prog::ProgressiveLayout) = begin
  @inbounds for k in eachindex(prog.items)
    prog.real[k] || continue
    it = prog.items[k]
    if it.content isa Live && in_latest(block_deferred, it.content.node)
      prog.real[k] = false
      prog.est_count += 1
      prog.scan_cursor = min(prog.scan_cursor, k)
    end
  end
  nothing
end

"Mark realized non-picture `Live` items (blocks, transclusions) dirty in `prog` when async calculations finish."
invalidate_prog_calcs!(prog::ProgressiveLayout) = begin
  @inbounds for k in eachindex(prog.items)
    prog.real[k] || continue
    it = prog.items[k]
    if it.content isa Live && !(it.content.node isa Picture)
      prog.real[k] = false
      prog.est_count += 1
      prog.scan_cursor = min(prog.scan_cursor, k)
    end
  end
  nothing
end

"Mutable context shared by synchronous `layout!` and progressive `advance_progressive!`."
mutable struct LayoutCtx
  e::Editor
  b::Buffer
  ks::Vector{Line}
  n::Int
  room::px
  kept::Union{Nothing,Vector{Union{Nothing,PlainLine}}}
  runs::Union{Nothing,Vector{Tuple{Int,Int}}}
  columns::Union{Nothing,PageColumns}
  sent::Any
  email_file::Bool
  room_at_end::Bool
  no_table_obj::Bool
  vis_from::px
  vis_to::px
  code_until::Int
  nstamp::Int
  opens::Any
  seen::Union{Nothing,Dict{String,Int}}
  grids::Int
  parts::Int
end

"Binary search for the item index whose `last >= line`."
find_item_for_line(items::Vector{Item}, line::Int) = begin
  lo, hi = 1, length(items)
  while lo < hi
    mid = (lo + hi) >>> 1
    @inbounds items[mid].last < line ? (lo = mid + 1) : (hi = mid)
  end
  lo
end

"Binary search for the inclusive index range `(lo, hi)` of `items` overlapping `[from, to]`."
find_visible_range(items::Vector{Item}, from::px, to::px) = begin
  m = length(items)
  m == 0 && return (1, 0)
  a, b_hi = 1, m
  while a < b_hi
    mid = (a + b_hi) >>> 1
    @inbounds items[mid].top + items[mid].tall < from ? (a = mid + 1) : (b_hi = mid)
  end
  lo = a
  a, b_hi = lo, m
  while a < b_hi
    mid = (a + b_hi + 1) >>> 1
    @inbounds items[mid].top <= to ? (a = mid) : (b_hi = mid - 1)
  end
  hi = @inbounds(items[a].top <= to) ? a : lo
  (lo, hi)
end

"Fast O(n) check for small (< 80 line) pages to skip progressive mode on tiny prose notes."
has_heavy_content(b::Buffer, ks::Vector{Line}, runs::Vector{Tuple{Int,Int}}) = begin
  @inbounds for i in eachindex(ks)
    k = ks[i].kind
    (k == Kind.fence || k == Kind.table) && return true
    runs[i][1] != 0 && return true
    if k == Kind.paragraph
      line = b.lines[i]
      (occursin("![", line) || (occursin("\$\$", line) && maths_text(line) !== nothing)) && return true
    end
  end
  false
end

"Fast O(N) structural estimator (<1ms for 2,000+ lines) with precomputed per-item ordinals."
estimate_items(e, b::Buffer, ks::Vector{Line}, runs::Vector{Tuple{Int,Int}}, room::px) = begin
  n = length(b.lines)
  items = Item[]
  ordinals = Int[]
  sizehint!(items, n)
  sizehint!(ordinals, n)
  seen = Dict{String,Int}()
  grids = 0
  parts = 0
  base_h = body(e).size * 1.65
  top::px = 0px
  i = 1
  while i <= n
    k = @inbounds ks[i]
    # 1. Front matter
    if i == 1 && k.kind == Kind.fence && k.lang in (MATTER, TOML_MATTER) && !incode(b, 1)
      t = front_matter(b.lines)
      if t > 1
        h = 120px
        push!(items, Item(1, t, top, h, est_flow(h)))
        push!(ordinals, 0)
        top += h
        i = t + 1
        continue
      end
    end
    # 2. Comment fence block
    if k.kind == Kind.fence && k.level == 0 && k.lang == COMMENT && !incode(b, i)
      t = codeblock(b, i)[2]
      fold = comment_fold(b, i)[2]
      (caretless(b) || !(t < b.caret[1] <= fold || t < b.anchor[1] <= fold)) && (t = fold)
      push!(items, Item(i, t, top, 0px, est_flow(0px)))
      push!(ordinals, 0)
      i = t + 1
      continue
    end
    # 3. BLOCKS fence
    if k.kind == Kind.fence && k.level == 0 && haskey(BLOCKS, k.lang)
      lang = k.lang
      ord = seen[lang] = get(seen, lang, 0) + 1
      t = codeblock(b, i)[2]
      h = 120px
      push!(items, Item(i, t, top, h, est_flow(h)))
      push!(ordinals, ord)
      top += h
      i = t + 1
      continue
    end
    # 4. File-defined block
    if k.kind == Kind.fence && k.level == 0 && !isempty(k.lang) && !known_lang(k.lang)
      lang = k.lang
      ord = seen[lang] = get(seen, lang, 0) + 1
      t = codeblock(b, i)[2]
      h = 120px
      push!(items, Item(i, t, top, h, est_flow(h)))
      push!(ordinals, ord)
      top += h
      i = t + 1
      continue
    end
    # 5. MATH fence
    if k.kind == Kind.fence && k.level == 0 && k.lang == MATH
      t = codeblock(b, i)[2]
      h = 64px
      push!(items, Item(i, t, top, h, est_flow(h)))
      push!(ordinals, 0)
      top += h
      i = t + 1
      continue
    end
    # 6. Wide ordinary code fence
    if room > e.width && k.kind == Kind.fence && k.level == 0 && k.lang != COMMENT && widened(b, i)
      t = codeblock(b, i)[2]
      h = base_h * (t - i + 1)
      push!(items, Item(i, t, top, h, est_flow(h)))
      push!(ordinals, 0)
      top += h
      i = t + 1
      continue
    end
    # 7. Special paragraph lines
    if k.kind == Kind.paragraph
      if !israw(b, i) && transcludes(b, i)
        parts += 1
        h = 120px
        push!(items, Item(i, i, top, h, est_flow(h)))
        push!(ordinals, parts)
        top += h
        i += 1
        continue
      end
      if !alone(b, i) && comment_only(@inbounds b.lines[i])
        t = something(comment_fold(b, i), (i, i))[2]
        (caretless(b) || !(i < b.caret[1] <= t || i < b.anchor[1] <= t)) || (t = i)
        push!(items, Item(i, t, top, 0px, est_flow(0px)))
        push!(ordinals, 0)
        i = t + 1
        continue
      end
      r = @inbounds runs[i]
      if r[1] == i && !html_typed(b, r[1], r[2])
        t = r[2]
        h = 120px
        push!(items, Item(i, t, top, h, est_flow(h)))
        push!(ordinals, 0)
        top += h
        i = t + 1
        continue
      end
      if !israw(b, i) && occursin("![", @inbounds b.lines[i])
        h = 200px
        push!(items, Item(i, i, top, h, est_flow(h)))
        push!(ordinals, 0)
        top += h
        i += 1
        continue
      end
    end
    # 8. Markdown table
    if k.kind == Kind.table
      j = i
      while j < n && @inbounds(ks[j + 1].kind) == Kind.table
        j += 1
      end
      if j > i && isdivider(@inbounds b.lines[i + 1]) && !israw(b, i + 1)
        grids += 1
        h = 28px * (j - i)
        push!(items, Item(i, j, top, h, est_flow(h)))
        push!(ordinals, grids)
        top += h
        i = j + 1
        continue
      end
    end
    # 9. Ordinary single line
    h = k.kind == Kind.heading ? base_h * HEADINGS[clamp(k.level, 1, length(HEADINGS))] : base_h
    push!(items, Item(i, i, top, h, est_flow(h)))
    push!(ordinals, 0)
    top += h
    i += 1
  end
  (items, falses(length(items)), ordinals)
end

"Lay out one logical item starting at line `i`, appending it to `out` and returning `(next_i, new_top)`."
layout_step!(ctx::LayoutCtx, out::Vector{Item}, i::Int, top::px, ord::Int=0)::Tuple{Int,px} = begin
  e, b, ks, n, room = ctx.e, ctx.b, ctx.ks, ctx.n, ctx.room
  kept, runs, columns, sent = ctx.kept, ctx.runs, ctx.columns, ctx.sent
  if kept !== nothing && !in_col_or_fold(columns, i) && i > ctx.code_until && !(ctx.room_at_end && i == length(b.lines))
    was = @inbounds kept[i]
    if was !== nothing && was.line.kind == Kind.code
      ctx.opens === nothing && (ctx.opens = string_opens(b))
      was.open == ctx.opens[i] || (was = nothing)
    end
    if was !== nothing && (was.ver == 0 || ((ctx.nstamp < 0 && (ctx.nstamp = notes_stamp(e)); was.ver == ctx.nstamp))) &&
       pointer(was.text) == pointer(@inbounds b.lines[i]) && (was.line === @inbounds(ks[i]) || was.line == @inbounds(ks[i])) &&
       was.raw == israw(b, i) && raw_part(b, i) === nothing && @inbounds(runs[i][1]) == 0
      push!(out, Item(i, i, top, was.tall, was.flow))
      return (i + 1, top + was.tall)
    end
  end
  j = i
  if @inbounds(ks[i].kind) == Kind.table
    while j < n && @inbounds(ks[j + 1].kind) == Kind.table
      j += 1
    end
  end
  # A wide part like a picture, a diagram or a model, as `widened` finds it, is made with the room at the
  # sides of the text, as a table is. A part in a column keeps to the column. A sheet lays itself out in that room.
  ki = @inbounds ks[i]
  can_widen = ki.kind == Kind.fence ? widened(b, i) : ki.kind == Kind.paragraph && wide_above(b.lines, i)
  spare = room > e.width && can_widen && (columns === nothing || columns.now === nothing) ? room : e.width
  wide = nothing
  if spare > e.width && !(ki.kind == Kind.fence && haskey(BLOCKS, ki.lang) && in_latest(block_widens_itself, BLOCKS[ki.lang]))
    wide = (i, e.width, e.flows)
    e.width, e.flows = room, get!(() -> FlowStore(false), e.flows, (:wide, room))
  end
  try
    # Front matter shows as a card, unless the caret is in it
    if i == 1 && ki.kind == Kind.fence && ki.lang in (MATTER, TOML_MATTER) && !incode(b, 1)
      t = front_matter(b.lines)
      if t > 1
        content = matter_card(e, t)
        if content === nothing
          push!(out, flat(e, 1, t, top))
          return (t + 1, top)
        else
          push!(out, Item(1, t, top, content.tall, content))
          return (t + 1, top + content.tall)
        end
      end
    end
    # A comment on lines of its own takes no room, unless the caret is in it. Nor do the empty lines after it that
    # `comment_fold` counts, unless the caret is on one of them, which then shows.
    if ki.kind == Kind.fence && ki.level == 0 && ki.lang == COMMENT && !incode(b, i)
      t = codeblock(b, i)[2]
      fold = comment_fold(b, i)[2]
      (caretless(b) || !(t < b.caret[1] <= fold || t < b.anchor[1] <= fold)) && (t = fold)
      push!(out, flat(e, i, t, top))
      return (t + 1, top)
    end
    # An email shows as it was sent, in place of the lines that were made of it, once its pictures are there
    if sent !== nothing && i == sent[2][1]
      content = sent_item(e, sent[1])
      push!(out, Item(i, sent[2][2], top, content.tall, content))
      return (sent[2][2] + 1, top + content.tall)
    end
    # A block in one of the languages of `BLOCKS` shows as its component, grid or view
    if ki.kind == Kind.fence && ki.level == 0 && haskey(BLOCKS, ki.lang)
      lang = ki.lang
      n_ord = ord > 0 ? ord : (ctx.seen[lang] = get(ctx.seen, lang, 0) + 1)
      LAYOUT_AT[] = (top, ctx.vis_from, ctx.vis_to)
      WIDE_ROOM[] = spare
      laid = try
        in_latest(block_layout, BLOCKS[lang], e, lang, i, n_ord)
      finally
        LAYOUT_AT[] = (0px, px(-1e9), px(1e9))
        WIDE_ROOM[] = 0px
      end
      if laid !== nothing
        t, content = laid
        h = tall(content)
        push!(out, Item(i, t, top, h, content))
        return (t + 1, top + h)
      end
    end
    # A block in a language that a file defines shows what the file's function makes of it, unless the caret is in it
    if ki.kind == Kind.fence && ki.level == 0 && !isempty(ki.lang) && !known_lang(ki.lang)
      lang = ki.lang
      n_ord = ord > 0 ? ord : (ctx.seen[lang] = get(ctx.seen, lang, 0) + 1)
      source = block_source(b, i)
      t = codeblock(b, i)[2]
      if source !== nothing && !incode(b, i) && t > i && ks[t].kind == Kind.fence && ks[t].level == 1
        content = file_block_item(e, lang, source, i, t, n_ord)
        push!(out, Item(i, t, top, content.tall, content))
        return (t + 1, top + content.tall)
      end
    end
    # A formula between two lines of $$, or in a `math` code block, shows as it's set, unless the caret is in it
    if ki.kind == Kind.fence && ki.level == 0 && ki.lang == MATH && !incode(b, i)
      t = codeblock(b, i)[2]
      content = t > i && ks[t].kind == Kind.fence && ks[t].level == 1 ? equation_item(e, join(b.lines[i+1:t-1], "\n")) : nothing
      if content !== nothing
        push!(out, Item(i, t, top, content.tall, content))
        return (t + 1, top + content.tall)
      end
    end
    # A line that holds only a formula between $$ and $$ shows the formula, unless the caret is in the line
    if ki.kind == Kind.paragraph && !israw(b, i) && maths_line(b, i)
      content = equation_item(e, maths_text(b.lines[i]))
      if content !== nothing
        push!(out, Item(i, i, top, content.tall, content))
        return (i + 1, top + content.tall)
      end
    end
    # The links at the end of an email to the files that came with it show as file icons, at both of its levels
    if ctx.email_file && ki.kind == Kind.paragraph && !israw(b, i)
      content = attached_item(e, i)
      if content !== nothing
        push!(out, Item(i, content.node.to, top, content.tall, content))
        return (content.node.to + 1, top + content.tall)
      end
    end
    # A line that holds only a link like ![[Ideas#Plans]] shows that part of the other page, unless the caret is in the line
    if ki.kind == Kind.paragraph && !israw(b, i) && transcludes(b, i)
      p_ord = ord > 0 ? ord : (ctx.parts += 1)
      content = transclusion_item(e, i, p_ord)
      push!(out, Item(i, i, top, content.tall, content))
      return (i + 1, top + content.tall)
    end
    # A line that holds only a comment takes no room either, unless the caret is on it
    if ki.kind == Kind.paragraph && !alone(b, i) && comment_only(b.lines[i])
      t = something(comment_fold(b, i), (i, i))[2]
      (caretless(b) || !(i < b.caret[1] <= t || i < b.anchor[1] <= t)) || (t = i)
      push!(out, flat(e, i, t, top))
      return (t + 1, top)
    end
    # Lines of HTML show as a browser draws them, unless the caret is in them: see "HTML in a page"
    if ki.kind == Kind.paragraph && (tags = html_block(b, i)) !== nothing && tags[1] == i && !html_typed(b, tags...)
      content = html_item(e, tags...)
      if content !== nothing
        push!(out, Item(i, tags[2], top, content.tall, content))
        return (tags[2] + 1, top + content.tall)
      end
    end
    # A line that holds only a picture shows the picture, unless the caret is on the line
    if ki.kind == Kind.paragraph && !israw(b, i) && occursin("![", b.lines[i])
      content = picture_item(e, i)
      if content !== nothing
        push!(out, Item(i, i, top, content.tall, content))
        return (i + 1, top + content.tall)
      end
    end
    # A kind of folder can show a table its own way, unless the caret is in the table: see `table_view`. A page
    # that you can't change has a caret on its first line, which doesn't count.
    divider = j > i && isdivider(b.lines[i + 1])
    if divider && !ctx.no_table_obj && (caretless(b) || block_selection(b) !== nothing || !(i <= b.caret[1] <= j))
      content = table_item(e, i, j)
      if content !== nothing
        push!(out, Item(i, j, top, content.tall, content))
        return (j + 1, top + content.tall)
      end
    end
    # The line is no such part, so it's as wide as the text
    wide === nothing || (wide = unwiden!(e, out, wide))
    # But for the lines of a wide block of code: they're as wide as the longest of them needs
    if room > e.width && ki.kind == Kind.fence && ki.level == 0 && ki.lang != COMMENT &&
       (columns === nothing || columns.now === nothing) && widened(b, i)
      ctx.code_until = widen_code!(e, i, room)
    end
    # A table needs its line of dashes. It shows as plain lines while the caret is on that line.
    if divider && !israw(b, i + 1)
      g_ord = ord > 0 ? ord : (ctx.grids += 1)
      # A table is as wide as the page's text, unless a line `%%wide%%` above it lets it be wider. A table in a column keeps to the column.
      content = grid(e, i, j, (columns === nothing || columns.now === nothing) && wide_above(b.lines, i) ? room : e.width; nth=g_ord)
      h = tall(content)
      push!(out, Item(i, j, top, h, content))
      return (j + 1, top + h)
    else
      content = flow(e, i)::Flow
      high = tall(content)
      push!(out, Item(i, i, top, high, content))
      if kept !== nothing && !(ctx.room_at_end && i == length(b.lines))
        (i <= ctx.code_until || in_col_or_fold(columns, i)) ? (kept[i] = nothing) : keep_plain!(e, kept, b, i, ki, content, high)
      end
      return (i + 1, top + high)
    end
  finally
    wide === nothing || unwiden!(e, out, wide)
  end
end

"True when caret/anchor movement on line `L` can change multi-line item grouping."
line_is_block_sensitive(b::Buffer, ks::Vector{Line}, runs::Vector{Tuple{Int,Int}}, L::Int) = begin
  (1 <= L <= length(ks)) || return true
  k = @inbounds ks[L].kind
  k in (Kind.fence, Kind.code, Kind.table) && return true
  @inbounds(runs[L][1]) != 0 && return true
  k == Kind.paragraph && comment_only(@inbounds b.lines[L]) && return true
  false
end

"Reconcile caret/anchor changes against an in-progress `ProgressiveLayout`, or return `false` to re-estimate."
reconcile_prog_caret!(prog::ProgressiveLayout, b::Buffer, ks::Vector{Line}, runs::Vector{Tuple{Int,Int}}) = begin
  pk = picked(b)
  (prog.caret == b.caret && prog.anchor == b.anchor && prog.picked == pk) && return true
  if prog.picked !== nothing || pk !== nothing ||
     line_is_block_sensitive(b, ks, runs, prog.caret[1]) || line_is_block_sensitive(b, ks, runs, prog.anchor[1]) ||
     line_is_block_sensitive(b, ks, runs, b.caret[1]) || line_is_block_sensitive(b, ks, runs, b.anchor[1])
    return false
  end
  for L in (prog.caret[1], prog.anchor[1], b.caret[1], b.anchor[1])
    (1 <= L <= length(b.lines)) || continue
    k = find_item_for_line(prog.items, L)
    if k <= length(prog.items) && prog.real[k]
      prog.real[k] = false
      prog.est_count += 1
      prog.scan_cursor = min(prog.scan_cursor, k)
    end
  end
  prog.caret = b.caret
  prog.anchor = b.anchor
  prog.picked = pk
  true
end

"What the last layout of `e` was for, so a resize keeps previous heights and anchors scroll."
mutable struct LayoutState
  buf::WeakRef
  view::Symbol
  version::Int
  plain::Bool
  width::px
  room::px
end
LayoutState() = LayoutState(WeakRef(nothing), :markdown, -1, false, 0px, 0px)

"""
The window shows the page `b` again, after another page. When it has the layout
that the page had when it left, the page has that one again, and `layout!`
looks whether it still holds, as it does in each frame.
"""
came_back!(e, b::Buffer, pc::PageCache) = begin
  rich = get(e.flows, (:rich_layout, b.path), nothing)
  kept = pc.chunk_layout isa PageLayout ? pc.chunk_layout : rich isa Tuple ? rich[1] : nothing
  kept === nothing && return nothing
  e.layout = kept
  unlist!(node!(Document, e, :document))   # its parts are the other page's
  pc.wide_code === nothing ? no_wide_code!(e) : (s = state_of(e, WideCode); s.path = b.path; s.spans = copy(pc.wide_code))
  nothing
end

"Keep the blocks of code that a full layout of the page `b` found to be wider than its text, for `came_back!`"
keep_wide_code!(e, b::Buffer, pc::PageCache) = begin
  s = get(e.states, WideCode, nothing)
  pc.wide_code = s === nothing || s.path != b.path || isempty(s.spans) ? nothing : copy(s.spans)
end

remember_layout!(e, b::Buffer, width::px, room::px) = begin
  lst = state_of(e, LayoutState)
  lst.buf = WeakRef(b)
  lst.view = b.view
  lst.version = b.version
  lst.plain = b.plain
  lst.width = width
  lst.room = room
  nothing
end

"Carry over known item heights from `prev` into `est_items` so a resize keeps accurate vertical positions."
seed_layout_heights!(est_items::Vector{Item}, prev::AbstractVector{Item}) = begin
  (isempty(est_items) || isempty(prev)) && return est_items
  m = length(prev)
  p = 1
  top = 0px
  @inbounds for k in eachindex(est_items)
    it = est_items[k]
    f, l = it.first, it.last
    while p <= m && prev[p].last < f
      p += 1
    end
    h = 0px
    matched = false
    q = p
    while q <= m
      pit = prev[q]
      pit.first > l && break
      ov_lo = max(f, pit.first)
      ov_hi = min(l, pit.last)
      if ov_lo <= ov_hi
        matched = true
        if ov_lo == pit.first && ov_hi == pit.last
          h += pit.tall
        else
          h += pit.tall * ((ov_hi - ov_lo + 1) / (pit.last - pit.first + 1))
        end
      end
      pit.last <= l || break
      q += 1
    end
    p = q
    tall_k = matched ? h : it.tall
    est_items[k] = Item(f, l, top, tall_k, est_flow(tall_k))
    top += tall_k
  end
  est_items
end

"Find `(line, top)` of the item at the top of the viewport for scroll anchoring across width changes."
scroll_anchor(e, layout) = begin
  (hosted(e) === nothing && !FORCE_SYNC_PAGE[] && e.buf.caret[1] != 0 &&
   e.scroll.offset > 0px && !isempty(layout) && next_frame(e).hold === nothing) || return (0, 0px)
  y = max(0px, e.scroll.offset - page_top(e))
  it = if layout isa FileLayout
    layout[file_row(layout, y, true)]
  elseif layout isa PageLayout
    layout[page_row(layout, y, true)]
  elseif layout isa Vector{Item}
    ak, _ = find_visible_range(layout, y, y)
    1 <= ak <= length(layout) ? @inbounds(layout[ak]) : return (0, 0px)
  else
    return (0, 0px)
  end
  (it.first, it.top)
end

"Keep `anchor_first` at the same vertical screen position after a resize re-layout."
restore_scroll_anchor!(e, anchor_first::Int, anchor_old_top::px) = begin
  (anchor_first > 0 && !isempty(e.layout) && next_frame(e).hold === nothing) || return nothing
  new_top = item(e, clamp(anchor_first, 1, length(e.buf.lines))).top
  delta = new_top - anchor_old_top
  delta == 0px || (e.scroll.offset = max(0px, e.scroll.offset + delta))
  nothing
end

"Realize estimated item `k` in `prog`, splicing if a grouped block falls back to line-by-line flows. Returns `(index_shift, height_delta)`."
realize_item!(ctx::LayoutCtx, prog::ProgressiveLayout, k::Int) = begin
  it = @inbounds prog.items[k]
  s, t = it.first, it.last
  ord = @inbounds prog.ordinals[k]
  buf = Item[]
  cur = s
  y = it.top
  ctx.code_until = 0
  end_k = k
  while true
    while cur <= t
      next_i, y = layout_step!(ctx, buf, cur, y, cur == s ? ord : 0)
      cur = next_i
    end
    # Defensive: if an extension block consumed lines beyond `t`, absorb overlapped trailing items
    # and realize any remaining lines `cur..t` from the absorbed item(s)
    if cur > t + 1 && end_k < length(prog.items)
      while cur > t + 1 && end_k < length(prog.items)
        end_k += 1
        nxt = prog.items[end_k]
        prog.real[end_k] || (prog.est_count -= 1)
        t = nxt.last
      end
      cur <= t && continue
    end
    break
  end
  old_end_y = @inbounds(prog.items[end_k].top + prog.items[end_k].tall)
  dh = y - old_end_y
  m = length(buf)
  if m == 1 && end_k == k
    @inbounds prog.items[k] = buf[1]
    @inbounds prog.real[k] = true
    prog.est_count -= 1
    return (0, dh)
  end
  splice!(prog.items, k:end_k, buf)
  splice!(prog.real, k:end_k, trues(m))
  splice!(prog.ordinals, k:end_k, fill(0, m))
  prog.est_count -= 1
  (m - (end_k - k + 1), dh)
end

"True when item `k` is a potentially expensive multi-line/block/picture item."
item_is_heavy(b::Buffer, ks::Vector{Line}, it::Item) =
  it.last > it.first || @inbounds(ks[it.first].kind) == Kind.fence ||
  (@inbounds(ks[it.first].kind) == Kind.paragraph && occursin("![", @inbounds b.lines[it.first]))

"Advance viewport-first, frame-budgeted progressive layout and return `e.layout`."
advance_progressive!(ctx::LayoutCtx, prog::ProgressiveLayout, pc::PageCache, cache,
                     fresh::Bool, can_chunk::Bool, chunk_skey, key, rich_key, chunk_pv;
                     seeded::Bool=false) = begin
  e, b, ks, runs = ctx.e, ctx.b, ctx.ks, ctx.runs
  # Restore wide code spans already discovered on earlier progressive frames
  if !isempty(prog.wide_spans)
    ws = state_of(e, WideCode)
    ws.path = b.path
    append!(ws.spans, prog.wide_spans)
  end

  # Capture scroll anchor before realization when scrolled down
  anchor_first = 0
  anchor_old_top = 0px
  if e.scroll.offset > 0px && !isempty(prog.items)
    ak, _ = find_visible_range(prog.items, e.scroll.offset - PAGE_TOP, e.scroll.offset - PAGE_TOP)
    if 1 <= ak <= length(prog.items)
      anchor_first = @inbounds prog.items[ak].first
      anchor_old_top = @inbounds prog.items[ak].top
    end
  end

  t0 = time()
  budget = LAYOUT_BUDGET[]
  min_dirty = typemax(Int)

  # Ensure caret and anchor lines are always realized so caret geometry never sees an estimated item
  for L in (b.caret[1], b.anchor[1])
    (1 <= L <= length(b.lines) && prog.est_count > 0) || continue
    ck = find_item_for_line(prog.items, L)
    if 1 <= ck <= length(prog.items) && !@inbounds(prog.real[ck])
      realize_item!(ctx, prog, ck)
      min_dirty = min(min_dirty, ck)
    end
  end

  # 1. On-screen viewport first: always finish visible text lines; yield between heavy blocks if over budget.
  # When seeded from a previous layout (e.g. pane/window resize), finish every on-screen item so visible blocks never flash blank.
  _, win_h = window_size(e)
  screen_from = e.scroll.offset - PAGE_TOP
  screen_to = screen_from + win_h
  slo, shi = find_visible_range(prog.items, screen_from, screen_to)
  realized_vis = false
  dy_vis = 0px
  k = slo
  while k <= shi && prog.est_count > 0
    if !@inbounds(prog.real[k])
      if !seeded && realized_vis && item_is_heavy(b, ks, @inbounds prog.items[k]) && time() - t0 >= budget
        break
      end
      shift, dh = realize_item!(ctx, prog, k)
      min_dirty = min(min_dirty, k)
      dy_vis += dh
      shi += shift
      k += shift
      if seeded && dy_vis < 0px
        while shi < length(prog.items) && @inbounds(prog.items[shi + 1].top) + dy_vis <= screen_to
          shi += 1
        end
      end
      realized_vis = true
    end
    k += 1
  end

  # What's out of sight can wait a frame, so it gets less time than what shows. A page that's laid out
  # again at a new size gets all of the time, because one that isn't done yet would jump.
  stop = seeded ? t0 + budget : min(t0 + budget, time() + UNSEEN_BUDGET[])

  # 2. Overscan margin [vis_from, vis_to] while within budget
  if prog.est_count > 0 && time() < stop
    vlo, vhi = find_visible_range(prog.items, ctx.vis_from, ctx.vis_to)
    k = vlo
    while k <= vhi && prog.est_count > 0
      if !@inbounds(prog.real[k])
        shift, _ = realize_item!(ctx, prog, k)
        min_dirty = min(min_dirty, k)
        vhi += shift
        k += shift
        time() >= stop && break
      end
      k += 1
    end
  end

  # 3. Off-screen background realization (skip on frame 1 of a fresh open so first paint returns immediately,
  #    but run within budget on a seeded resize so pages that fit finish in a single frame)
  if !fresh || seeded
    while prog.est_count > 0 && time() < stop
      c = prog.scan_cursor
      c > length(prog.items) && (c = 1)
      nxt = findnext(!, prog.real, c)
      if nxt === nothing && c > 1
        nxt = findnext(!, prog.real, 1)
      end
      nxt === nothing && break
      shift, _ = realize_item!(ctx, prog, nxt)
      min_dirty = min(min_dirty, nxt)
      prog.scan_cursor = nxt + 1 + shift
    end
  end

  # Recompute cumulative top offsets from earliest modified item onward
  if min_dirty <= length(prog.items)
    y = min_dirty == 1 ? 0px : @inbounds(prog.items[min_dirty - 1].top + prog.items[min_dirty - 1].tall)
    @inbounds for idx in min_dirty:length(prog.items)
      it = prog.items[idx]
      if it.top != y
        prog.items[idx] = Item(it.first, it.last, y, it.tall, it.content)
      end
      y += it.tall
    end
  end

  # Keep scroll position stable when items strictly above the visible anchor change height
  if anchor_first > 0
    ak = find_item_for_line(prog.items, anchor_first)
    if 1 <= ak <= length(prog.items)
      delta = @inbounds(prog.items[ak].top) - anchor_old_top
      delta == 0px || (e.scroll.offset = max(0px, e.scroll.offset + delta))
    end
  end

  # Persist discovered wide code spans across progressive frames
  ws = get(e.states, WideCode, nothing)
  if ws !== nothing && ws.path == b.path && !isempty(ws.spans)
    prog.wide_spans = copy(ws.spans)
  else
    empty!(prog.wide_spans)
  end

  if prog.est_count > 0
    page_load_state(e).layout_incomplete = true
    delete!(e.flows, (:rich_layout, b.path))
    redraw_in!(e, 0)
    # Return a fresh Vector copy so objectid(e.layout) advances for Document memoization
    return e.layout = copy(prog.items)
  end

  keep_wide_code!(e, b, pc)
  # Completed! Finalize identically to synchronous layout, storing `prog_style_key` sentinel so ordinary edits don't re-enter progressive mode
  pc.prog_layout = prog_style_key(e, b, ctx.room)
  clear_layout_incomplete!(e)
  dyn_changed = current_dyn_stamp(e) != prog.dyn_stamp
  items = prog.items
  if can_chunk && ctx.kept !== nothing && runs !== nothing
    out_chunks = PageChunk[]
    sizehint!(out_chunks, max(1, cld(length(b.lines), PAGE_CHUNK)))
    append_page_chunks!(out_chunks, items, ctx.kept, ks, runs, b, b.caret[1], b.anchor[1], chunk_pv, ctx.no_table_obj)
    opens = ctx.opens
    if opens === nothing && any(c -> c.has_code, out_chunks)
      opens = string_opens(b)
    end
    pl = build_page_layout(out_chunks, b, ks, opens, chunk_skey, key)
    pc.chunk_layout = pl
    dyn_changed && redraw_in!(e, 0)
    return e.layout = pl
  end
  pc.chunk_layout = nothing
  if key !== nothing && cache !== nothing && length(items) == length(b.lines)
    pc.text_region = TextRegion(key, WeakRef(items), false)
  end
  if !dyn_changed && rich_key !== nothing && !isempty(items) && all(reusable_rich_item, items)
    e.flows[(:rich_layout, b.path)] = (items, rich_key)
  else
    delete!(e.flows, (:rich_layout, b.path))
    dyn_changed && redraw_in!(e, 0)
  end
  e.layout = items
end

"""
Work out what the page shows and how tall each part is, for text that's `width`
wide. A table can be as wide as `room`. The window's own page has the room at
the sides of its text, and a page that's laid out to a width of its own has none.
"""
layout!(e) = layout!(e, text_width(e), table_room(e); measure_file=false)
layout!(e, width, room=width; measure_file::Bool=true) = begin
  b = e.buf
  was_views_deferred = false
  if hosted(e) === nothing && !page_pending(e)
    st = page_load_state(e)
    was_views_deferred = st.views_deferred
    if st.first_frame_path != b.path || st.page_frames == 0
      st.first_frame_path = b.path
      st.page_frames = 1
    else
      st.page_frames += 1
    end
    st.views_started_this_frame = 0
    st.views_deferred = false
  end
  doc = node!(Document, e, :document)
  # The page is written as rich text or as plain text, as the switch in the top bar says. After a
  # change, the caret's place is looked at afresh.
  shows = e.plain && b.view == :markdown
  b.plain == shows || (b.plain = shows; b.stood = nothing)
  stand!(b)
  ks = kinds(b)
  prev_layout = e.layout
  lst = get(e.states, LayoutState, nothing)
  same_mode = lst isa LayoutState && lst.buf.value === b && lst.view == b.view &&
              lst.version == b.version && lst.plain == b.plain && !isempty(prev_layout)
  size_changed = same_mode && (lst.width != width || lst.room != room)
  anchor_first, anchor_old_top = size_changed && b.view in (:markdown, :code, :text) ?
    scroll_anchor(e, prev_layout) : (0, 0px)
  width == e.width || (turn_width!(e.flows, e.width, convert(px, width)::px); e.width = width)
  can_keep = b.view == :markdown && hosted(e) === nothing && lowered(e) === nothing &&
             alone_lines(e) === nothing && slideshow(e) === nothing && isempty(b.others) &&
             end_room(e) == 0px && !Eml.isemail(b.path)
  # The positions of the groups belong to one complete layout. Check
  # before page_columns! replaces them. Only text and grids qualify, so
  # scrolling cannot wake a widget or change any of the heights.
  previous_columns = can_keep ? laid_columns(e) : nothing
  if same_mode && !size_changed && previous_columns !== nothing &&
     previous_columns.now === nothing && !previous_columns.busy && previous_columns.flows === e.flows
    saved = get(e.flows, (:rich_layout, b.path), nothing)
    if saved isa Tuple && length(saved) == 3 && saved[1] === e.layout &&
       saved[3].value === previous_columns && saved[2] == rich_layout_key(e, text_key(e, b, room; columns=true), nothing)
      clear_layout_incomplete!(e)
      remember_layout!(e, b, width, room)
      return e.layout
    end
  end
  columns = page_columns!(e)   # the blocks that show side by side after a `columns` block, or nothing when the page has none
  # A file that's only shown is one viewer, or lines of text that are laid out once and kept
  if b.view == :file
    no_wide_code!(e)
    clear_layout_incomplete!(e)
    unlist!(doc)
    e.layout = [file_item(e, b; measure=measure_file || hosted(e) !== nothing)]
    remember_layout!(e, b, width, room)
    return e.layout
  end
  # The text of a CSV file is lines of text too, which a key can change
  if readonly(b) || b.view == :text
    no_wide_code!(e)
    clear_layout_incomplete!(e)
    res = file_lines(e, b)
    (res === e.layout && reusable_text(e)) || unlist!(doc)
    e.layout = res
    restore_scroll_anchor!(e, anchor_first, anchor_old_top)
    remember_layout!(e, b, width, room)
    return e.layout
  end
  # A file of code is lines of text too, which a key can change
  if b.view == :code && columns === nothing && lowered(e) === nothing
    no_wide_code!(e)
    clear_layout_incomplete!(e)
    res = slide_items(e, file_lines(e, b))
    (res === e.layout && reusable_text(e)) || unlist!(doc)
    e.layout = res
    restore_scroll_anchor!(e, anchor_first, anchor_old_top)
    remember_layout!(e, b, width, room)
    return e.layout
  end
  # Only the whole layout can be reused across columns. A chunk can end
  # halfway through a group, before the tallest column is known.
  rich_base = can_keep ? text_key(e, b, room; columns=columns !== nothing) : nothing
  key = columns === nothing ? rich_base : nothing
  pc = page_cache(e, b)
  key === nothing || (lst isa LayoutState && lst.buf.value === b) || came_back!(e, b, pc)
  previous = pc.text_region
  pc.text_region = nothing
  n::Int = length(b.lines)
  can_chunk = key !== nothing && n >= PAGE_CHUNK_MIN
  if can_chunk
    prev_pl = pc.chunk_layout
    if prev_pl isa PageLayout && prev_pl === e.layout && prev_pl.all_static && prev_pl.full_key == key
      clear_layout_incomplete!(e)
      remember_layout!(e, b, width, room)
      return e.layout
    end
  elseif key !== nothing && previous isa TextRegion && key == previous.key && previous.items.value === e.layout
    cache = pc.plain_cache
    if cache isa PlainCache && (previous.ready || static_text(e.layout, cache, key[20]))
      pc.text_region = previous.ready ? previous : TextRegion(key, previous.items, true)
      clear_layout_incomplete!(e)
      remember_layout!(e, b, width, room)
      return e.layout
    end
    key = nothing
  end
  rich_key = rich_base === nothing ? nothing : rich_layout_key(e, rich_base, columns === nothing ? e.scroll.offset : nothing)
  if columns === nothing && rich_key !== nothing && !isempty(e.layout)
    prev_rich = get(e.flows, (:rich_layout, b.path), nothing)
    if prev_rich isa Tuple && prev_rich[1] === e.layout && prev_rich[2] == rich_key
      clear_layout_incomplete!(e)
      remember_layout!(e, b, width, room)
      return e.layout
    end
  end
  no_wide_code!(e)             # the blocks of code that are wider than the text are found afresh: see page/wide_code.jl
  unlist!(doc)
  items = Item[]
  # These three have their types written out. What a block or a table gives has no type that Julia knows before it
  # runs, and without these the loop below would look up the type of each of them for every line of the page.
  top::px = 0px
  i::Int = 1
  # The lines of a block that went down a level from the window it filled show by themselves, and so do
  # the lines of a part of this page that another page shows
  span = hosted(e) === nothing ? alone_lines(e) : shown_span(e)
  span === nothing || ((i, n) = span)
  # The email as it was sent, with the lines that it stands for, or nothing when the page shows its lines
  sent = span === nothing ? sent_email(e) : nothing
  sent === nothing || (lines = sent_lines(e); sent = lines === nothing ? nothing : (sent, lines))
  grids = 0   # how many Markdown tables have been laid out on this page
  email_file = Eml.isemail(b.path)
  can_chunk &= (sent === nothing && !email_file && span === nothing)
  # The lines of plain text as the frame before laid them out: see `PlainLine`. Lines inside a column
  # (or a folded `columns` block) bypass `kept`, while all other lines on a page with columns still use it.
  cache = if sent === nothing && !email_file
    pc.plain_cache isa PlainCache ? pc.plain_cache::PlainCache : (pc.plain_cache = PlainCache())::PlainCache
  else
    nothing
  end
  kept = if cache === nothing
    nothing
  else
    kvec = cache.kept
    if length(kvec) != length(b.lines)
      m, nlines = length(cache.lines), length(b.lines)
      head, tail = m == length(kvec) ? unchanged(b, cache.version, cache.lines) : (0, 0)
      next_kept = Vector{Union{Nothing,PlainLine}}(nothing, nlines)
      head > 0 && copyto!(next_kept, 1, kvec, 1, head)
      tail > 0 && copyto!(next_kept, nlines - tail + 1, kvec, m - tail + 1, tail)
      cache.kept = kvec = next_kept
      cache.lines = copy(b.lines)
      cache.version = b.version
    elseif isempty(cache.lines) && !isempty(b.lines)
      cache.lines = copy(b.lines)
      cache.version = b.version
    end
    kvec
  end
  opens = nothing
  # The last line, while it leaves room at its end for a button, is laid out afresh and not kept: see `end_room`
  room_at_end = end_room(e) > 0px
  runs = kept === nothing ? nothing : html_runs(b)
  _, win_h = window_size(e)
  vis_from = e.scroll.offset - PAGE_TOP - 200px
  vis_to = e.scroll.offset + win_h + 200px
  no_table_obj = if key !== nothing
    o = text_object(e)
    o === nothing || hook_is_default(TABLE_VIEW_HOOK, table_view, typeof(e), typeof(o.parent), typeof(o), Int, Int)
  else
    false
  end
  chunk_skey = can_chunk ? page_style_key(e, b, room) : nothing
  chunk_pv = can_chunk ? scrub_preview(e) : nothing

  # Viewport-first, frame-budgeted progressive Markdown layout when async page loading is enabled
  can_prog = page_async(e) && key !== nothing && sent === nothing && !email_file && span === nothing &&
             no_table_obj && kept !== nothing && runs !== nothing && n > 0
  if can_prog
    pkey = prog_base_key(e, b, room)
    pskey = prog_style_key(e, b, room)
    prog = pc.prog_layout
    if !(prog isa Tuple && prog == pskey)
      resumed = prog isa ProgressiveLayout && prog.key == pkey && prog.est_count > 0 &&
                reconcile_prog_caret!(prog, b, ks, runs)
      if !resumed
        pc.prog_layout = nothing
        # Reuse incremental PageLayout chunks on already-loaded long docs instead of re-entering progressive mode
        has_reusable_chunks = can_chunk && pc.chunk_layout isa PageLayout &&
                              pc.chunk_layout.style_key == chunk_skey && !isempty(pc.chunk_layout.chunks)
        if !has_reusable_chunks && (n >= 80 || has_heavy_content(b, ks, runs))
          est_items, est_real, est_ords = estimate_items(e, b, ks, runs, room)
          seeded = same_mode && (prev_layout isa Vector{Item} || prev_layout isa PageLayout)
          seeded && seed_layout_heights!(est_items, prev_layout)
          prog = ProgressiveLayout(pkey, b.caret, b.anchor, picked(b), est_items, est_real, est_ords,
                                   length(est_items), 1, CodeSpan[], current_dyn_stamp(e), PICTURES_EPOCH[], CALC_GEN[])
          pc.prog_layout = prog
          ctx = LayoutCtx(e, b, ks, n, room, kept, runs, nothing, nothing, false, false, true,
                          vis_from, vis_to, 0, -1, nothing, Dict{String,Int}(), 0, 0)
          res = advance_progressive!(ctx, prog, pc, cache, true, can_chunk, chunk_skey, key, rich_key, chunk_pv; seeded)
          remember_layout!(e, b, width, room)
          return res
        end
      else
        if prog.pic_epoch != PICTURES_EPOCH[]
          invalidate_prog_pictures!(prog, b)
          prog.pic_epoch = PICTURES_EPOCH[]
        end
        if prog.calc_gen != CALC_GEN[]
          invalidate_prog_calcs!(prog)
          prog.calc_gen = CALC_GEN[]
        end
        if was_views_deferred
          invalidate_prog_deferred_views!(prog)
        end
        ctx = LayoutCtx(e, b, ks, n, room, kept, runs, nothing, nothing, false, false, true,
                        vis_from, vis_to, 0, -1, nothing, Dict{String,Int}(), 0, 0)
        res = advance_progressive!(ctx, prog::ProgressiveLayout, pc, cache, false, can_chunk, chunk_skey, key, rich_key, chunk_pv)
        remember_layout!(e, b, width, room)
        return res
      end
    end
  else
    pc.prog_layout = nothing
  end
  clear_layout_incomplete!(e)

  # For eligible long Markdown pages, reuse untouched static prefix and suffix PageChunks in O(1)
  chunk_prev::Union{Nothing,PageLayout} = nothing
  p_cnt = 0
  s_start = 1
  chunk_delta = 0
  loop_end::Int = n
  if can_chunk && kept !== nothing && runs !== nothing
    prev_pl = pc.chunk_layout
    if prev_pl isa PageLayout && prev_pl.style_key == chunk_skey && !isempty(prev_pl.chunks)
      chunk_prev = prev_pl
      old_n = prev_pl.nlines
      nc_prev = length(prev_pl.chunks)
      s_start = nc_prev + 1
      chunk_delta = n - old_n
      ch_ok = false
      head = 0
      tail = 0
      if b.version == prev_pl.version && n == old_n && ks === prev_pl.ks
        head = n; tail = n; ch_ok = true
      else
        ch = prev_pl.version >= 0 ? change_since(b, prev_pl.version, old_n) : nothing
        kc = b.kinds_change
        if ch !== nothing && !ch.lookback && (ks === prev_pl.ks || (kc !== nothing && kc.before == prev_pl.version && kc.after == b.version))
          head = ks === prev_pl.ks ? ch.head : min(ch.head, kc.head)
          tail = ks === prev_pl.ks ? ch.tail : min(ch.tail, kc.tail)
          ch_ok = true
        end
      end
      if ch_ok
        head = max(0, head - 1)
        tail = max(0, tail - 1)
        if b.plain
          shrink_old!(L::Int) = begin
            L <= head && (head = min(head, max(0, L - 2)))
            L > old_n - tail && (tail = min(tail, max(0, old_n - (L + 1))))
          end
          shrink_new!(L::Int) = begin
            L <= head && (head = min(head, max(0, L - 2)))
            L > n - tail && (tail = min(tail, max(0, n - (L + 1))))
          end
          shrink_old!(prev_pl.caret_line); shrink_old!(prev_pl.anchor_line)
          if prev_pl.picked !== nothing
            shrink_old!(prev_pl.picked[1]); shrink_old!(prev_pl.picked[2])
          end
          shrink_new!(b.caret[1]); shrink_new!(b.anchor[1])
          pk = picked(b)
          if pk !== nothing
            shrink_new!(pk[1]); shrink_new!(pk[2])
          end
        end
        if head + tail > min(n, old_n)
          tail = max(0, min(n, old_n) - head)
        end
        grid_chunk_safe(c::PageChunk, old_first::Int, old_last::Int, new_first::Int, new_last::Int) = begin
          c.grids == 0 && return true
          no_table_obj || return false
          (old_first <= prev_pl.caret_line <= old_last || old_first <= prev_pl.anchor_line <= old_last) && return false
          (new_first <= b.caret[1] <= new_last || new_first <= b.anchor[1] <= new_last) && return false
          chunk_pv !== nothing && new_first <= chunk_pv.line <= new_last && return false
          true
        end
        # True when the lines `from` to `to` of a chunk with code, now `delta` lines further on, have the colours that they
        # had. In C++, an edit can change the colours of any line of its block, also above the edit: see `string_opens`.
        same_opens(from::Int, to::Int, delta::Int) = begin
          opens === nothing && (opens = string_opens(b))
          was = prev_pl.opens
          was !== nothing && (opens === was && delta == 0 || same_chars(opens, from + delta, was, from, to - from + 1))
        end
        while p_cnt < nc_prev
          c = @inbounds prev_pl.chunks[p_cnt + 1]
          c_first = p_cnt == 0 ? 1 : @inbounds(prev_pl.line_ends[p_cnt]) + 1
          c_last = @inbounds(prev_pl.line_ends[p_cnt + 1])
          (c.static && c_last <= head && grid_chunk_safe(c, c_first, c_last, c_first, c_last)) || break
          c.has_code && !same_opens(c_first, c_last, 0) && break
          p_cnt += 1
        end
        prefix_end = p_cnt == 0 ? 0 : @inbounds(prev_pl.line_ends[p_cnt])
        s_idx = nc_prev
        while s_idx > p_cnt
          c = @inbounds prev_pl.chunks[s_idx]
          old_first = s_idx == 1 ? 1 : @inbounds(prev_pl.line_ends[s_idx - 1]) + 1
          old_last = @inbounds(prev_pl.line_ends[s_idx])
          (c.static && old_first > old_n - tail && old_first > prefix_end &&
           grid_chunk_safe(c, old_first, old_last, old_first + chunk_delta, old_last + chunk_delta)) || break
          c.has_code && !same_opens(old_first, old_last, chunk_delta) && break
          s_idx -= 1
        end
        s_start = s_idx + 1
        i = prefix_end + 1
        top = p_cnt == 0 ? 0px : @inbounds(prev_pl.bottoms[p_cnt])
        if p_cnt > 0
          @inbounds for k in 1:p_cnt
            grids += prev_pl.chunks[k].grids
          end
        end
        loop_end = if s_start <= nc_prev
          old_sf = s_start == 1 ? 1 : @inbounds(prev_pl.line_ends[s_start - 1]) + 1
          old_sf + chunk_delta - 1
        else
          n
        end
      end
    end
    sizehint!(items, max(16, loop_end - i + 1))
  else
    sizehint!(items, n)
  end
  ctx = LayoutCtx(e, b, ks, n, room, kept, runs, columns, sent, email_file, room_at_end,
                  no_table_obj, vis_from, vis_to, 0, -1, opens, Dict{String,Int}(), grids, 0)
  while true
    while i <= loop_end
      # In a column, the page's text is as wide as the column, and each column starts level with the first
      columns === nothing || (top = column_turn!(columns, e, items, i, top))
      i, top = layout_step!(ctx, items, i, top, 0)
    end
    if chunk_prev !== nothing && (i > loop_end + 1 || ctx.code_until > loop_end)
      # A multi-line item or wide code block crossed into the suffix chunks; drop overlapped suffix chunks and keep going
      reach_line = max(i - 1, ctx.code_until)
      nc_prev = length(chunk_prev.chunks)
      while s_start <= nc_prev
        old_sf = s_start == 1 ? 1 : @inbounds(chunk_prev.line_ends[s_start - 1]) + 1
        old_sf + chunk_delta <= reach_line || break
        s_start += 1
      end
      loop_end = if s_start <= nc_prev
        old_sf = s_start == 1 ? 1 : @inbounds(chunk_prev.line_ends[s_start - 1]) + 1
        old_sf + chunk_delta - 1
      else
        n
      end
      i <= loop_end && continue
    end
    break
  end
  columns === nothing || column_turn!(columns, e, items, n + 1, top)   # the page ends in a column
  keep_wide_code!(e, b, pc)
  if can_chunk && kept !== nothing && runs !== nothing
    nc_prev = chunk_prev === nothing ? 0 : length(chunk_prev.chunks)
    out_chunks = PageChunk[]
    sizehint!(out_chunks, p_cnt + max(1, cld(loop_end - (p_cnt == 0 ? 0 : chunk_prev.line_ends[p_cnt]), PAGE_CHUNK)) + max(0, nc_prev - s_start + 1))
    if chunk_prev !== nothing && p_cnt > 0
      append!(out_chunks, view(chunk_prev.chunks, 1:p_cnt))
    end
    append_page_chunks!(out_chunks, items, kept, ks, runs, b, b.caret[1], b.anchor[1], chunk_pv, no_table_obj)
    if chunk_prev !== nothing && s_start <= nc_prev
      if chunk_delta == 0
        append!(out_chunks, view(chunk_prev.chunks, s_start:nc_prev))
      else
        for k in s_start:nc_prev
          push!(out_chunks, shift_grid_chunk(@inbounds(chunk_prev.chunks[k]), chunk_delta))
        end
      end
    end
    opens = ctx.opens
    if opens === nothing && any(c -> c.has_code, out_chunks)
      opens = string_opens(b)
    end
    pl = build_page_layout(out_chunks, b, ks, opens, chunk_skey, key)
    pc.chunk_layout = pl
    e.layout = pl
    restore_scroll_anchor!(e, anchor_first, anchor_old_top)
    remember_layout!(e, b, width, room)
    return e.layout
  end
  pc.chunk_layout = nothing
  if key !== nothing && cache !== nothing && sent === nothing && length(items) == length(b.lines)
    pc.text_region = TextRegion(key, WeakRef(items), false)
  end
  out_layout = slide_items(e, items)   # while the page shows as slides, only the items of one slide
  reusable = columns === nothing ? reusable_rich_item : reusable_column_item
  if rich_key !== nothing && out_layout === items && !isempty(items) && all(reusable, items)
    e.flows[(:rich_layout, b.path)] = columns === nothing ? (out_layout, rich_key) : (out_layout, rich_key, WeakRef(columns))
  else
    delete!(e.flows, (:rich_layout, b.path))
  end
  e.layout = out_layout
  restore_scroll_anchor!(e, anchor_first, anchor_old_top)
  remember_layout!(e, b, width, room)
  e.layout
end

# --- parts that are wider than the text ------------------------------------------------
#
# A table can be wider than the page's text, and so can a picture, a diagram, a
# model, a video and the other parts that can fill the window, a filter block
# and a board. The setting `wide` on the line that opens a block, or a line
# `%%wide%%` just above any part, lets it take the room at each side of the text, as
# far as the window has room. A picture is then as wide as its own size, and a
# diagram as wide as it's drawn, and the rest take all of that room. Each is in
# the middle of the text, so it sticks out as far at each side. The part is
# made while the page's text is as wide as that room, as a part in a column is
# made while the text is as wide as the column: see `in_column`. The button
# beside it that puts either in, or takes it out, is in page/wide_table.jl.

"""
How wide the part that `node` shows can be when it has `room` across: a
picture no wider than its own size, a diagram no wider than it's drawn. The
rest take all the room. A filter block and a board have theirs in
page/wide_table.jl.
"""
widest(node, room) = room
widest(p::Picture, room) = isempty(p.key) ? room : min(room, own_width(p.key))
widest(b::LoadingBox, room) = b.wide === nothing ? room : min(room, b.wide)
widest(s::Shown, room) = (w = fill_wide(s.value); w isa px ? min(w, room) : room)

"""
`l`, a part that was made with `room` across, where the page's text is
`width` wide: as wide as it can be, but no narrower than the text, and in the
middle of the text
"""
widen_part(l::Live, width, room) = begin
  w, r = convert(px, width)::px, convert(px, room)::px
  got = convert(px, widest(l.node, r))::px
  Live(l.node, l.tall, min(0px, (w - clamp(got, w, r)) / 2))
end

"Make the page's text `width` wide, with its layouts for that width. The caller keeps `e.width` and `e.flows`, and puts them back."
widen_text!(e, width) = ((e.width, e.flows) = (width, get!(() -> FlowStore(false), e.flows, (:wide, width))); nothing)

"Do `f` while the page's text is `width` wide, as a part that's wider than the text is made and described"
at_width(f, e, width) = begin
  was, flows = e.width, e.flows
  widen_text!(e, width)
  try
    f()
  finally
    e.width, e.flows = was, flows
  end
end

"""
Give the page back the width and the layouts that its text had before the part
that starts on line `wide[1]` was made, and make that part, when it's the last
of `items`, as wide as it can be. Gives nothing, for `wide`.
"""
unwiden!(e, items, wide) = begin
  first, width, flows = wide
  room = e.width
  e.width, e.flows = width, flows
  if !isempty(items) && items[end].first == first && items[end].content isa Live
    it = items[end]
    items[end] = Item(it.first, it.last, it.top, it.tall, widen_part(it.content, width, room))
  end
  nothing
end

"Scroll so the caret is on screen"
reveal!(e) = begin
  e.buf.view == :file && return   # a viewer has no caret
  top, bottom = caret_span(e)
  # A long line that doesn't wrap scrolls sideways to show the caret, with a little of the line on each side of it
  it = item(e, e.buf.caret[1])
  if it.content isa Flow && !wraps(e)
    x = spot(it.content, e.buf.caret[2])[2]
    b = e.buf
    x < b.across + SIDE_ROOM && (b.across = x - SIDE_ROOM)
    x > b.across + e.width - SIDE_ROOM && (b.across = x - e.width + SIDE_ROOM)
    scroll_sideways!(e, 0px)
  end
  # The caret stays over the bar of the page's KPIs, which floats at the foot of the window
  lo, hi = PAGE_TOP + top - 30px, PAGE_TOP + bottom + 40px + kpi_room(e)
  # A span taller than the window would bounce between its top and its bottom on each reveal
  e.scroll.viewport > 0px && (hi = min(hi, lo + e.scroll.viewport))
  scroll_into_view!(e.scroll, lo, hi)
end

"True when a kind of folder or of file shows the page its own way, as wide as the window has room for"
own_page(e) = (o = page_object(e); o !== nothing && !hook_is_default(PAGE_FILLS_HOOK, page_fills, typeof(e), typeof(o)) && in_latest(page_fills, e, o))

"""
Take every child out of the document's list. Each one keeps the document as
its parent, so a node that an earlier frame made can still reach the editor.
"""
unlist!(d::Document) = begin
  child = getfield(d, :firstchild)
  while child !== nothing
    next = getfield(child, :nextsibling)
    setfield!(child, :prevsibling, nothing)
    setfield!(child, :nextsibling, nothing)
    child = next
  end
  setfield!(d, :firstchild, nothing)
  d
end
