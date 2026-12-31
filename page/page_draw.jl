# Drawing the page's text: its lines, the selection, the boxes of to-do items and the guides of a block

@use "github.com/jkroso/MiniFB.jl/skia" => SkiaDraw
@use "github.com/jkroso/MiniFB.jl/skia" sk_color rectangle font_metrics
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" inputs padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font WrapMode describe reuse! window_of with_theme cursor Icon icon_cache SVGPath skia_font with_clip draw paint_key paint_key_pure refresh_enter refresh_exit
@use "../markdown" Kind Line callout opens_indented
@use "../markdown" COMMENT
@use "github.com/jkroso/UI.jl/Interface/Web/selection_shape" fill_joined
@use "../code/highlight" tokens
@use "../blocks/sheet" shown
@use Colors: RGBA
@use "../base" exports...
@use "../blocks/takeoff_view" exports...
@use "../code/julia_levels" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/columns_view" exports...
@use "../files/long_file" exports...
@use "../blocks/timelog_view" exports...
@use "../files/webpage_view" exports...
@use "../term/terminal_view" exports...
@use "./slides_view" exports...
@use "../folders/git_page" exports...
@use "../code/code_nav" exports...
@use "./page_extras" exports...
@use "../agent/pane" exports...
@use "./drag_number" exports...
@use "../code/givers" exports...
@use "./page_mouse" exports...
@use "./caret_glide" folder_document exports...
@use "./page_layout" exports...
@use "../window/tabs" exports...
@use "./transclusion" exports...
@use "./peek_cards" scrubbing
@use "../window/fill_view" zoomed_node
@use "../window/windows" page_cover
@use "./block_band" on_text
@use "../files/bytes_view" byte_map_shows byte_map_room byte_map_over
@use "./kpi_bar" kpi_room
@use "./page_async" page_pending page_pending_view

export blocktype, guide_under, nofile_view

# --- drawing the text -----------------------------------------------------------------

# The tick of a done to-do item, in a square 16 wide: a line 1.67 thick with
# round ends, 60% of the square across, with its middle at the square's middle
const TODO_TICK = "M4.619 7.751L6.714 9.779L11.331 4.457A0.837 0.837 0 0 1 12.512 4.374A0.837 0.837 0 0 1 12.595 5.554L7.399 11.543A0.837 0.837 0 0 1 6.185 11.596L3.455 8.954A0.837 0.837 0 0 1 3.435 7.77A0.837 0.837 0 0 1 4.619 7.751Z"

"The name of the tick's icon. It goes among UI.jl's icons the first time that it's asked for."
todo_tick() = begin
  kept = get(icon_cache, "todo-tick", nothing)
  (kept === nothing || first(kept.paths).d != TODO_TICK) && (icon_cache["todo-tick"] = (paths=[SVGPath(d=TODO_TICK)], viewbox=(0f0, 0f0, 16f0, 16f0)))
  "todo-tick"
end

"""
The box of a to-do item: empty, or filled and ticked when the item is done.
The tick's icon is as big as the box and draws the tick in its middle.
"""
todo_box(seg::Seg) = begin
  side = px(round(num(seg.face.size) * 0.82))
  box = seg.text == TODO_DONE ?
    Box(fixed(side), height(side), radius(side * 0.22), background(colours.accent),
        Icon(todo_tick(), size=side, color=colours.bg)) :
    Box(fixed(side), height(side), radius(side * 0.22), border(1.5px, :solid, colours.marker))
  Box(fixed(seg.w), Alignment.Start, box)
end

describe(seg::Seg) = begin
  # What inline code made is drawn in place of the code
  seg.node === nothing || return Box(fixed(seg.w), Alignment.Start, geometry(seg.node.node))
  isbox(seg) && return todo_box(seg)
  f = seg.face
  # A character that the font lacks, like the raised minus of yr⁻¹ in Charter, is in a font that has it
  t = hasall(f, seg.text) ? Text(seg.text, size=f.size, family=f.family, subfamily=f.style, color=f.color, wrap=WrapMode.none) :
                            Row(Alignment.Start, spared(seg.text, f)...)
  # The number of a footnote is at the top of a box as tall as the text beside it, so it sits high in the line
  seg.atomic && startswith(seg.link, '^') && !endswith(seg.text, ' ') && return Box(fixed(seg.w), height(f.size * 1.9), Alignment.Start, t)
  # ==Words== have a highlighter's colour behind them
  f.highlit && !f.chip && return Box(fixed(seg.w), Alignment.Start, radius(2px), background(highlighter()), t)
  # A Text on its own would take a share of the spare room in its row
  f.chip || return Box(fixed(seg.w), Alignment.Start, t)
  isempty(f.lang) || (t = Row(Alignment.Start, [part for tok in tokens(seg.text, f.lang) for part in coloured(tok, f)]...))
  Box(fixed(seg.w), height(f.size * 1.5), padding(CHIP_X, 0px), radius(4px), background(colours.chip), border(1px, :solid, colours.chip_line), t)
end

"""
One part of a line of code in a chip, in the colour of its kind, as the parts
of a row. Each is as wide as its text measures, so the caret lines up with it.
"""
coloured(tok, f::Face) =
  spared(tok.text, Face(f, color=tok.kind == :plain ? f.color : getfield(colours, tok.kind), style=tok.kind == :comment ? codeslant() : f.style))



describe(e::Editor, it::Item) = gone_under(e, it, describe(e, it, it.content))

describe(e::Editor, it::Item, f::Flow) = begin
  f = in_colour(e, it, f)   # a line of a file gets the colours of its code here
  k = f.kind
  if k == Kind.rule && !f.raw
    return Box(width(grow=grow), height(tall(f)), Box(width(grow=grow), height(1px), background(colours.line)))
  end
  edge = k == Kind.blockquote ? 3px : 0px
  col = if length(f.lines) == 1
    Column(width(grow=grow), Alignment.Start, padding(f.above, 0px, f.below, 0px), flow_row(f.lines[1], edge))
  else
    Column(width(grow=grow), Alignment.Start, padding(f.above, 0px, f.below, 0px), rows(f, edge)...)
  end
  if (k == Kind.code || k == Kind.fence) && !(1 <= it.first <= length(e.buf.lines) && kinds(e.buf)[it.first].lang == COMMENT)
    # The lines of a block that fill the window are on the page's own colour, as a file of code is
    alone_lines(e) === nothing && (col.background = background(colours.block))
  elseif k == Kind.blockquote
    # A callout has its kind's colour down its left, and a little of that colour behind it
    kind = 1 <= it.first <= length(e.buf.lines) ? callout(kinds(e.buf)[it.first]) : ""
    col.border = border(edge, :solid, isempty(kind) ? colours.line : callout_colour(kind))[:left]
    isempty(kind) || (col.background = background(callout_tint(kind)))
  end
  col
end

describe(e::Editor, it::Item, g::Grid) = begin
  isspread(g) && return spreadsheet(e, it, g)
  line = border(1px, :solid, colours.line; between=true)
  # Its corners are round, as a chart's are
  n_rows = length(g.rows)
  n_cols = length(g.widths)
  r_lo, r_hi = 1, n_rows
  if hosted(e) === nothing && n_rows > 40
    _, win_h = window_size(e)
    base_y = it.top + TABLE_GAP
    vis_lo = e.scroll.offset - PAGE_TOP - 200px - base_y
    vis_hi = e.scroll.offset + win_h + 200px - base_y
    a, b_hi = 1, n_rows
    while a < b_hi
      mid = (a + b_hi) >>> 1
      @inbounds g.row_y[mid] + g.heights[mid] < vis_lo ? (a = mid + 1) : (b_hi = mid)
    end
    r_lo = a
    a, b_hi = r_lo, n_rows
    while a < b_hi
      mid = (a + b_hi + 1) >>> 1
      @inbounds g.row_y[mid] <= vis_hi ? (a = mid) : (b_hi = mid - 1)
    end
    r_hi = @inbounds g.row_y[a] <= vis_hi ? a : r_lo
  end
  children = Any[]
  sizehint!(children, (r_hi - r_lo + 1) + (r_lo > 1) + (r_hi < n_rows))
  if r_lo > 1
    top_h = g.row_y[r_lo] - 2px
    top_h > 0px && push!(children, Box(width(grow=grow), height(top_h)))
  end
  for r in r_lo:r_hi
    fr = g.flows[r]
    cells = Vector{Column}(undef, n_cols)
    for c in 1:n_cols
      fc = fr[c]
      cells[c] = length(fc.lines) == 1 ?
        Column(fixed(g.widths[c]), height(grow=grow), Alignment.Start, justify=Alignment.Center, flow_row(fc.lines[1])) :
        Column(fixed(g.widths[c]), height(grow=grow), Alignment.Start, justify=Alignment.Center, rows(fc)...)
    end
    push!(children, Row(width(grow=grow), height(g.heights[r]), Alignment.Start, line[:between], inner_round(r, n_rows),
                        background(r == 1 ? colours.head : iseven(r) ? colours.bg : colours.stripe), cells...))
  end
  if r_hi < n_rows
    bot_h = (g.row_y[n_rows] + g.heights[n_rows]) - (g.row_y[r_hi] + g.heights[r_hi]) - 1px
    bot_h > 0px && push!(children, Box(width(grow=grow), height(bot_h)))
  end
  table = Column(width(grow=grow), Alignment.Start, line, radius(BLOCK_ROUND), name="Table", children...)
  Box(width(grow=grow), padding(0px, TABLE_GAP), table)
end

describe(e::Editor, it::Item, l::Live) = begin
  # A part that's wider than the text is described while the text is as wide as the part, as it was made: so a
  # model whose line `aspect:` sets its height from the text's width gets the height that the layout gave it
  l.left < 0px && return at_width(() -> live_part(e, it, l), e, e.width - 2l.left)
  live_part(e, it, l)
end

"The part of the page that `l` shows, in the room of the item `it`"
live_part(e, it::Item, l::Live) = begin
  # In a part of this page that another page shows, a live block is only shown: a cover over it takes its clicks.
  # What an agent says is shown by the window's page too, but its blocks take the mouse as a page's do: a chart shows its
  # buttons while the mouse is on it.
  inner = hosted(e) === nothing || l.node isa Transclusion || is_reply(e.buf.path) ? geometry(l.node) :
    Stack(width(grow=grow), Alignment.Start, geometry(l.node), live_cover(e, it))
  l.tall > 0px ? Box(width(grow=grow), height(l.tall), Alignment.Start, padding(0px, LIVE_GAP), inner) :
    Box(width(grow=grow), Alignment.Start, padding(0px, LIVE_GAP), inner)
end

"The kind of block that an item is part of, or nothing for a blank line"
blocktype(it::Item) = begin
  c = it.content
  c isa Grid && return Table
  c isa Sheet && return SheetBlock
  c isa Live ? LiveBlock : blocktype(c.kind)
end

blocktype(k::Kind) =
  k == Kind.paragraph ? Paragraph : k == Kind.heading ? Heading : k in (Kind.bullet, Kind.ordered, Kind.todo) ? List :
  k == Kind.blockquote ? Quote : k in (Kind.code, Kind.fence) ? CodeBlock : k == Kind.table ? Table :
  k == Kind.rule ? Rule : nothing

"The kind of block that line `i` is in. The keys that edit the text do different things in different blocks."
block(b::Buffer, i::Int) = blocktype(kinds(b)[i].kind)

const BLOCK_SEQ = Ref(0)

static_block_items(items::Vector{Item}) = begin
  for it in items
    c = it.content
    c isa Flow || return false
    for row in c.lines, seg in row.segs
      seg.node === nothing || return false
    end
  end
  true
end

const CODE_BUCKET = 4

same_block_items(a::Vector{Item}, b::Vector{Item}) = begin
  length(a) == length(b) || return false
  for k in eachindex(a)
    ak, bk = @inbounds(a[k]), @inbounds(b[k])
    ak.first == bk.first && ak.last == bk.last && ak.tall == bk.tall && ak.content === bk.content || return false
  end
  true
end

make_block(T, first::Int, last::Int, items::Vector{Item}) = begin
  if T === Paragraph || T === Heading || T === List || T === Quote || T === CodeBlock || T === Rule
    seq = (BLOCK_SEQ[] += 1)
    st = static_block_items(items)
    return T === Paragraph ? Paragraph(first=first, last=last, items=items, seq=seq, static=st) :
           T === Heading ? Heading(first=first, last=last, items=items, seq=seq, static=st) :
           T === List ? List(first=first, last=last, items=items, seq=seq, static=st) :
           T === Quote ? Quote(first=first, last=last, items=items, seq=seq, static=st) :
           T === CodeBlock ? CodeBlock(first=first, last=last, items=items, seq=seq, static=st) :
           Rule(first=first, last=last, items=items, seq=seq, static=st)
  end
  T === Table ? Table(first=first, last=last, items=items) :
  T === LiveBlock ? LiveBlock(first=first, last=last, items=items) :
  T === SheetBlock ? SheetBlock(first=first, last=last, items=items) :
  T(first=first, last=last, items=items)
end

reuse_block(d, T, group::Vector{Item}, prev_parts, same_ver::Bool) = begin
  first_i, last_i = group[1].first, group[end].last
  if prev_parts !== nothing && (T === SheetBlock || T === LiveBlock) && length(group) == 1
    c = group[1].content
    for x in prev_parts
      if typeof(x) === T && length(x.items) == 1 && x.items[1].content === c
        x.first = first_i
        x.last = last_i
        x.items[1] = group[1]
        return own!(d, x)
      end
    end
  end
  can_reuse = prev_parts !== nothing &&
              (T === Paragraph || T === Heading || T === List || T === CodeBlock || T === Rule || (T === Quote && same_ver))
  if can_reuse
    for x in prev_parts
      if typeof(x) === T && x.first == first_i && x.last == last_i && x.static && same_block_items(x.items, group)
        @inbounds for k in eachindex(group)
          x.items[k] = group[k]
        end
        return own!(d, x)
      end
    end
  end
  b = make_block(T, first_i, last_i, copy(group))
  # A block that has a number is known to be the block that it was on the frame before: see `same` in UI.jl.
  # With none, a table under the mouse was a new part on each frame, and the window drew again without end.
  setfield!(b, :slot, first_i)
  own!(d, b)
end

"The items as the nodes of the document: one for each paragraph, list, table and so on"
# Reattach the same semantic blocks on a blink, scroll or rich-page repeat frame.
# The document rebuilds its child list every frame for hit testing and block selection.
# Keep only the current viewport, never a history of scrolled-out blocks.
blocks(d::Document, items) = begin
  e = editor(d)
  old = blocks_before(d, items)
  # What `items` came to in the frame before is what they come to now, when nothing of the page has changed
  if old !== nothing && (reusable_text(e) || hosted(e) !== nothing) && old.layout.value === e.layout &&
     old.version == e.buf.version && old.shown == e.shown
    for x in old.parts
      x isa Block && own!(d, x)
    end
    return old.parts
  end
  parts = blocks(d, items, old)
  keep_blocks!(d, items, parts)
  parts
end

"The blocks of `run`, some of the items of the page. The ones of `old`, the frame before, that show the same are used again."
blocks(d::Document, run, old) =
  old === nothing || bytes_page(editor(d).buf) ? build_blocks(d, run) : build_blocks(d, run, old.parts, old.version == editor(d).buf.version)

"True when the blocks of `items` can be used again: they're the items that the window shows, with nothing between them"
keeps_blocks(e, items) = gone_now(e) === nothing && slideshow(e) === nothing &&
                         items isa SubArray && parent(items) === e.layout && parentindices(items) == (e.shown,)

# Unchanged blocks are used again across edits too, and not just while the page scrolls
blocks_before(d::Document, items) = begin
  e = editor(d)
  old = keeps_blocks(e, items) ? page_cache(e).visible_blocks : nothing
  old !== nothing && old.document === d && old.path == e.buf.path && old.view == e.buf.view ? old : nothing
end

keep_blocks!(d::Document, items, parts) = begin
  e = editor(d)
  page_cache(e).visible_blocks = !keeps_blocks(e, items) ? nothing :
    (layout=WeakRef(e.layout), version=e.buf.version, shown=e.shown, document=d, parts=parts, path=e.buf.path, view=e.buf.view)
  nothing
end

build_blocks(d, items, prev_parts=nothing, same_ver::Bool=true) = begin
  e = editor(d)
  b = e.buf
  ks = kinds(b)
  bucket_code = b.view in (:code, :text) && !bytes_page(b)
  out, group = Any[], Item[]
  T = nothing
  bucket = -1
  for it in items
    U = blocktype(it)
    cur_bucket = (bucket_code && (U === CodeBlock || U === Paragraph)) ? ((it.first - 1) ÷ CODE_BUCKET) : -1
    # A heading, a rule, a table and a live block each stand alone, and a ``` line that opens a block starts a new one.
    # Source/text files split visible CodeBlocks into fixed line-aligned buckets so typing or scrolling only rebuilds affected lines.
    alone = U === Heading || U === Rule || U === LiveBlock || U === SheetBlock || it.content isa Grid ||
            (U === CodeBlock && ((ks[it.first].kind == Kind.fence && ks[it.first].level == 0) || opens_indented(ks[it.first]))) ||
            (cur_bucket != bucket)
    if (U !== T || alone) && !isempty(group)
      T === nothing ? append!(out, group) : push!(out, reuse_block(d, T, group, prev_parts, same_ver))
      empty!(group)
    end
    T = U
    bucket = cur_bucket
    push!(group, it)
  end
  if !isempty(group)
    T === nothing ? append!(out, group) : push!(out, reuse_block(d, T, group, prev_parts, same_ver))
  end
  out
end

# layout! detaches the previous children via unlist!(d) when the layout changes.
# When layout! reuses e.layout (static text, rich sheet/chart pages, or hosted
# agent replies/fields), children stay attached and Document reuses its geometry
# while UI.jl's refresh! still updates any unmemoized embedded blocks.
inputs(d::Document) = begin
  e = editor(d)
  gone_now(e) === nothing || return nothing
  (objectid(e.layout), e.buf.version, e.scroll.offset, hosted(e) === nothing ? window_size(e)[2] : 0px, wraps(e), e.width, e.reach, e.theme, e.look, folder_document(e))
end

inputs(b::LiveBlock) = begin
  e = editor(b)
  gone_now(e) === nothing || return nothing
  # Extension blocks defined in a newer world need `live_part`'s `Base.invokelatest` path until the next top-level world.
  Base.tls_world_age() < Base.get_world_counter() && !(b.items[1].content.node isa ChartView) && return nothing
  (objectid(b.items[1].content), overhang(b), e.width)
end

# When the block's geometry is used again, UI.jl still describes the part in it, and not through `describe(e, it, ::Live)`.
# So the text is as wide as the part here too, or a page of the web in a wide `view` block would go back to the text's width.
refresh_enter(b::LiveBlock) = begin
  out = overhang(b)
  out < 0px || return nothing
  e = editor(b)
  saved = Some((e.width, e.flows))
  widen_text!(e, e.width - 2out)
  saved
end
refresh_exit(b::LiveBlock, saved::Some) = (e = editor(b); (e.width, e.flows) = something(saved); nothing)

const DirectBlock = Union{Paragraph,Heading,List,Quote,CodeBlock,Rule}

direct_flow_item(it::Item) = begin
  f = it.content
  f isa Flow || return false
  for vl in f.lines
    for seg in vl.segs
      (seg.node !== nothing || isbox(seg) || seg.face.chip || seg.face.highlit ||
       (seg.atomic && startswith(seg.link, '^') && !endswith(seg.text, ' '))) && return false
    end
  end
  true
end

direct_flow_block(e::Editor, b::DirectBlock) = begin
  (b.static && gone_now(e) === nothing && !isempty(b.items)) || return false
  for it in b.items
    direct_flow_item(it) || return false
  end
  true
end

# Static text blocks have immutable flow contents and reuse geometry even on rich Markdown pages and across edits.
inputs(b::DirectBlock) = begin
  b.static || return nothing
  e = editor(b)
  gone_now(e) === nothing || return nothing
  code = b isa CodeBlock ? (wide_code_at(e, b.first), alone_lines(e) !== nothing) : nothing
  if hosted(e) !== nothing && overhang(b) == 0px && direct_flow_block(e, b)
    return (b.seq, e.width, e.theme, e.look, code)
  end
  (b.seq, e.width, e.theme, e.look, code, colours.bg, colours.ink,
   colours.line, colours.block, colours.accent, colours.chip, colours.chip_line, colours.marker)
end

paint_key_pure(::DirectBlock) = true

paint_key(b::DirectBlock, ui::ConcreteRect) = begin
  isempty(ui.children) || return :none
  e = editor(b)
  code = b isa CodeBlock ? (wide_code_at(e, b.first), alone_lines(e) !== nothing) : nothing
  (b.seq, e.theme, e.look, code, colours.bg, colours.ink, colours.line, colours.block, colours.accent)
end

draw(ctx, size, ui::ConcreteRect, b::DirectBlock) = begin
  isempty(ui.children) || return nothing
  e = editor(b)
  buf = e.buf
  ks = kinds(buf)
  nlines = length(buf.lines)
  code = b isa CodeBlock ? wide_code_at(e, b.first) : nothing
  x_shift = code === nothing ? 0px : -code.left
  alone = alone_lines(e) !== nothing
  with_clip(ctx, ui.left, ui.top, ui.width, ui.height) do
    y_item = ui.top
    for it in b.items
      f = in_colour(e, it, it.content::Flow)
      k = f.kind
      if k == Kind.rule && !f.raw
        rectangle(ctx, ui.left, y_item + (it.tall - 1px) / 2, ui.width, 1px, background=colours.line, border=0px)
        y_item += it.tall
        continue
      end
      if (k == Kind.code || k == Kind.fence) && !(1 <= it.first <= nlines && @inbounds(ks[it.first].lang) == COMMENT)
        alone || rectangle(ctx, ui.left, y_item, ui.width, it.tall, background=colours.block, border=0px)
      elseif k == Kind.blockquote
        ckind = 1 <= it.first <= nlines ? callout(@inbounds ks[it.first]) : ""
        isempty(ckind) || rectangle(ctx, ui.left, y_item, ui.width, it.tall, background=callout_tint(ckind), border=0px)
        rectangle(ctx, ui.left, y_item, 3px, it.tall, background=isempty(ckind) ? colours.line : callout_colour(ckind), border=0px)
      end
      y_vl = y_item + f.above
      for vl in f.lines
        if !isempty(vl.segs)
          for seg in vl.segs
            sf = seg.face
            sx = ui.left + seg.x + x_shift
            if hasall(sf, seg.text)
              skf = skia_font(sf.family, sf.size, sf.style)
              caph = px(font_metrics(skf).capHeight)
              SkiaDraw.text(ctx, (sx, y_vl + (vl.high + caph) / 2), skf, sf.color, seg.text)
            else
              px_x = sx
              for (part, pf) in runs(seg.text, sf)
                skf = skia_font(pf.family, pf.size, pf.style)
                caph = px(font_metrics(skf).capHeight)
                SkiaDraw.text(ctx, (px_x, y_vl + (vl.high + caph) / 2), skf, pf.color, part)
                px_x += measure(pf, part)
              end
            end
          end
        end
        y_vl += vl.high
      end
      y_item += it.tall
    end
  end
  nothing
end

"""
How far a table or another part that's wider than the page's text sticks out
at the text's left: see `grid` and `widen_part`. Its block moves left that far, so
its box is where it's drawn. Nothing else sticks out.
"""
overhang(b::Block) = length(b.items) == 1 ? overhang(b.items[1].content) : 0px
overhang(g::Grid) = min(g.left, 0px)
overhang(l::Live) = min(l.left, 0px)
overhang(s::Sheet) = min(s.left, 0px)
overhang(x) = 0px

# A part that's wider than the text has a block as wide as itself, so its box takes in all of it, and so does the
# box of the page's text: see `describe(::Document)`. A table's block stays as wide as the text. A sheet whose
# names are in the margin sticks out at the text's left, and the page puts the caret in it, as in a table. Its
# results stick out at the right.
describe(b::Block) = begin
  out = overhang(b)
  e = editor(b)
  # A block of code that's wider than the text has a block as wide as itself too. Its lines were laid out from
  # the text's left edge, so that the caret finds them, and they're drawn from the block's own: see page/wide_code.jl.
  code = b isa CodeBlock ? wide_code_at(e, b.first) : nothing
  if b isa DirectBlock && out == 0px && direct_flow_block(e, b)
    total_h = sum(it -> it.tall, b.items; init=0px)
    return code === nothing ? Box(width(grow=grow), height(total_h), Alignment.Start) :
                              Box(fixed(code.wide), height(total_h), Alignment.Start, offset_x=code.left)
  end
  if code !== nothing
    col = Column(fixed(code.wide), Alignment.Start, offset_x=code.left)
    for it in b.items
      with_children!(col, (describe(e, Item(it.first, it.last, it.top, it.tall, shifted(it.content, -code.left))),))
    end
    return col
  end
  wide = out == 0px ? width(grow=grow) : b isa LiveBlock ? fixed(e.width - 2out) : b isa SheetBlock ? fixed(e.width - out + b.items[1].content.right) : width(grow=grow)
  col = Column(wide, Alignment.Start, offset_x=out)
  for it in b.items
    with_children!(col, (describe(e, it),))
  end
  col
end

"""
How far the box of the page's text goes past the text at each side, so that
it takes in the parts among `items` that stick out, like a model that's wider
than the text. A part takes the mouse only where every box round it holds the
mouse. A table that sticks out doesn't count: the page puts the caret in it.
Nor do a sheet's names, but its results in the margin do, so that the ! of a
row that went wrong says what went wrong while the mouse is over it.
"""
spill(items) = maximum(it -> it.content isa Live ? -overhang(it.content) : it.content isa Sheet ? it.content.right : 0px, items, init=0px)

describe(d::Document) = begin
  e = editor(d)
  unlist!(d)
  items = e.layout
  total = isempty(items) ? 0px : lowest(e, items)
  _, h = window_size(e)
  # Only the lines on screen, and a few either side, are built
  from, to = e.scroll.offset - PAGE_TOP - 200px, e.scroll.offset + h + 200px
  cols = laid_columns(e)
  if !isempty(items)
    n = length(items)
    if items isa FileLayout
      lo = file_row(items, from, true)
      hi = max(lo, file_row(items, to))
    elseif items isa PageLayout
      lo = page_row(items, from, true)
      hi = max(lo, page_row(items, to))
    elseif cols === nothing || isempty(cols.columns)
      a, b_hi = 1, n
      while a < b_hi
        mid = (a + b_hi) >>> 1
        items[mid].top + items[mid].tall < from ? (a = mid + 1) : (b_hi = mid)
      end
      lo = a
      a, b_hi = lo, n
      while a < b_hi
        mid = (a + b_hi + 1) >>> 1
        items[mid].top <= to ? (a = mid) : (b_hi = mid - 1)
      end
      hi = items[a].top <= to ? a : lo
    else
      a, b_hi = 1, n
      while a < b_hi
        mid = (a + b_hi) >>> 1
        it = items[mid]
        gr = group_for_line(cols, it.first)
        bot = gr === nothing ? it.top + it.tall : gr.top + gr.tall
        bot < from ? (a = mid + 1) : (b_hi = mid)
      end
      lo = a
      a, b_hi = lo, n
      while a < b_hi
        mid = (a + b_hi + 1) >>> 1
        it = items[mid]
        gr = group_for_line(cols, it.first)
        top_y = gr === nothing ? it.top : gr.top
        top_y <= to ? (a = mid) : (b_hi = mid - 1)
      end
      it = items[a]
      gr = group_for_line(cols, it.first)
      hi = (gr === nothing ? it.top : gr.top) <= to ? a : lo
    end
  else
    lo, hi = 1, 0
  end
  # A part of this page that another page shows is built whole. That page's own scroll says what's on screen.
  hosted(e) === nothing || ((lo, hi) = (1, length(items)))
  lo, hi = whole_groups(e, items, lo, hi)   # a group of columns is built whole
  e.shown = lo:hi
  # Parts that are wider than the text make the box wider at each side, with the text where it was
  e.spill = wraps(e) ? spill(view(items, lo:hi)) : 0px
  # Each row of text cuts off what's past its end, so long lines that don't wrap need a page as wide as the longest
  col = Column(fixed(wraps(e) ? e.width + 2e.spill : max(e.width, e.reach + SIDE_ROOM)), padding(e.spill, 0px), Alignment.Start, name="Document")
  # A folder occupies the whole document. Zero-height spacers around it
  # would make the renderer compare the entire file viewer as one block.
  if folder_document(e) && length(items) == 1 && gone_now(e) === nothing
    return with_children!(col, page_parts(d, e, items))
  end
  with_children!(col, gone_over(e, items, lo))
  with_children!(col, page_parts(d, e, view(items, lo:hi)))
  with_children!(col, (spacer(total - lowest(e, view(items, lo:hi))),))
end

# With ⌘ and no other key held, a click on a link opens it, so the mouse shows a hand there. In a page
# that's never changed, a click on a link opens it with no key held.
cursor(d::Document) = begin
  e = editor(d)
  e.buf.view == :file && return :arrow   # a viewer has no text to select
  slideshow(e) === nothing || return slide_cursor(e)   # nor has a slide
  w = window_of(e)
  w === nothing && return :ibeam
  # Beside the text, where the page's box takes in a part that's wider than the text, the page has the mouse: see `spill`
  e.spill > 0px && !on_text(e, w.mouse) && return nothing
  # A click on a to-do item's box ticks it
  todo_at(e, w.mouse) === nothing || return :hand
  # A drag on what a number comes to changes the number
  (scrubbing(e) || scrub_at(e, w.mouse) !== nothing) && return :resize_x
  # A click on the value of a name goes to where the page gives the name its value
  unmodified(w) && giver_at(e, w.mouse) !== nothing && return :hand
  # With ⌘ held, a click on a name of Julia code goes to where the name is defined. Julia compiles definition only when ⌘ is first held.
  # ⌘ with another key held, like ⇧ or ⌃, does neither, so the mouse isn't a hand.
  cmd = only_held(w, Keys.cmd)
  if cmd
    link_at(e, w.mouse) !== nothing && return :hand
    Base.invokelatest(definition, e, locate(e, w.mouse)) !== nothing && return :hand
    return :ibeam
  end
  unmodified(w) && link_on(e, w.mouse) !== nothing ? :hand : :ibeam
end

"""
A table that's wider than the page's text sticks out at each side of it, where
the mouse is over the page and not over its text. There the mouse shows what it
shows over the text. Elsewhere the page leaves the mouse to what it's in.
"""
cursor(p::Page) = begin
  e = editor(p)
  page_pending(e) && return nothing
  w = window_of(e)
  (w === nothing || isempty(e.layout)) && return nothing
  dx, dy = w.mouse[1] - e.origin[1], w.mouse[2] - e.origin[2]
  it = e.layout[item_under(e, dx, dy)]
  g = it.content
  out = g isa Grid && g.left < 0px && it.top <= dy < it.top + it.tall && g.left <= dx < e.width - g.left ||
        g isa Sheet && (g.left < 0px || g.right > 0px) && it.top <= dy < it.top + it.tall && g.left <= dx < e.width + g.right ||
        # So does a block of code that's wider than the text
        g isa Flow && it.top <= dy < it.top + it.tall && (code = wide_code_at(e, it.first)) !== nothing && code.left <= dx < code.left + code.wide
  out ? cursor(node!(Document, e, :document)) : nothing
end

"""
The room under the last line of the page. A code file scrolls on until its last
lines are at the top of the window, so a box that opens under them has room to
show. A page has room for the bar of its KPIs too, while it's open as a
card. A kind of folder whose own page has no text to type at its end can have
less: see `page_bottom(e, o)`.
"""
const PAGE_BOTTOM_HOOK = HookCache(Tuple{Any,Any})

page_bottom(e) = numbered(e.buf) ? max(PAGE_BOTTOM, e.scroll.viewport - CODE_END) :
  (o = page_object(e); (o === nothing || hook_is_default(PAGE_BOTTOM_HOOK, page_bottom, typeof(e), typeof(o))) ? max(PAGE_BOTTOM, kpi_room(e) + 40px) : convert(px, something(Base.invokelatest(page_bottom, e, o), PAGE_BOTTOM)))

"The room under the page that `page_view` gives for `o`, or nothing for a page's own room"
page_bottom(e, @nospecialize(o)) = nothing

inputs(p::Page) = begin
  e = editor(p)
  page_pending(e) && return nothing
  (!nofile(e) && e.buf.view in (:markdown, :code, :text) && page_object(e) === nothing &&
   page_cover(e) === nothing && !html_shown(e) && !term_shown(e) && !chat_shown(e) && !bytes_page(e.buf) &&
   !has_comments(e) && e.guide == 0 && page_foot(e) === nothing &&
   (reusable_text(e) || getfield(node!(Document, e, :document), :firstchild) !== nothing)) || return nothing
  (wraps(e), numbered(e.buf), page_top(e), page_x(e), right_room(e), page_bottom(e),
   gutter(e), sideways(e), outline_shows(e), e.width, window_size(e), e.theme, e.look, colours.bg)
end

describe(p::Page) = begin
  e = editor(p)
  nofile(e) && return nofile_view(e)
  page_pending(e) && return page_pending_view(e)
  # A kind of folder or of file can cover the page's whole space, as a desktop does with its wallpaper
  cover = page_cover(e)
  cover === nothing || return cover
  # An HTML file at its highest level covers it with the page that its HTML makes, as a browser's window would show it
  html_shown(e) && return Box(width(grow=grow), height(grow=grow), Alignment.Start, html_part(e))
  # A terminal's file covers it with the terminal
  term_shown(e) && return Box(width(grow=grow), height(grow=grow), Alignment.Start, term_part(e))
  # A session's file covers it with what you and the agent said
  chat_shown(e) && return Box(width(grow=grow), height(grow=grow), Alignment.Start, chat_part(e))
  # A model's file covers it with the model, which is a component, so it gets a live block's colours and text size
  model = model_part(e)
  model === nothing || return with_theme(() -> Box(width(grow=grow), height(grow=grow), Alignment.Start, model), component_theme(e.zoom))
  # A picture and a PDF file fit it, and can be made bigger and moved
  shown = file_zoom(e)
  shown === nothing || return Box(width(grow=grow), height(grow=grow), Alignment.Start, shown)
  # A video has all of it, with black round its picture and its controls over the foot of the picture, as when it fills a
  # screen. While it does fill the screen, it's there and not here.
  video = video_part(e)
  if video !== nothing
    zoomed_node(e, video) && return Box(width(grow=grow), height(grow=grow), background(RGBA(0, 0, 0, 1)))
    video.screen, video.height = true, page_room(e)[2]
    return with_theme(() -> Box(width(grow=grow), height(grow=grow), Alignment.Start, background(RGBA(0, 0, 0, 1)), video), component_theme(e.zoom))
  end
  # Long lines that don't wrap go on to the right edge of the window, or to the outline at the right. The text moves
  # left as the page scrolls sideways. None of it shows past the edges of the page, and the numbers of the lines go over it.
  # A kind of folder can show something under the text of each page that it holds
  foot = page_foot(e)
  page = wraps(e) ?
    Row(width(grow=grow), Alignment.Start, justify=numbered(e.buf) ? Alignment.Start : Alignment.Center,
        padding(page_top(e), page_x(e) + right_room(e), page_bottom(e), page_x(e) + gutter(e)),
      with_comments(e, foot === nothing ? node!(Document, e, :document) : Column(Alignment.Start, node!(Document, e, :document), foot))) :
    Row(width(grow=grow), Alignment.Start, padding(page_top(e), right_room(e) + byte_map_room(e), page_bottom(e), PAGE_X + gutter(e)), clip_x=true,
      Box(Alignment.Start, offset_x=-sideways(e), node!(Document, e, :document)))
  # The outline shows where you are in the page, in place of the scroll bar. So does the strip at the right of a file's bytes.
  e.scroll.scrollbar = outline_shows(e) || byte_map_shows(e) ? ScrollbarMode.never : ScrollbarMode.hover
  byte_map_over(e, reuse!(e.scroll, guide_under(e, page)))
end

"What the page shows in a window with no file: the keys that open a file and that close the window, or the tab while a tab is open"
nofile_view(e) = begin
  open_keys, close_keys = strip(hint(e, :open)), strip(hint(e, :close))
  Box(width(grow=grow), height(grow=grow),
    Column(child_gap=8px,
      Box(label("No file is open", 15px, color=colours.dim)),
      (isempty(open_keys) ? () : (Box(label("$open_keys finds a file", 13px, color=colours.faint)),))...,
      (isempty(close_keys) ? () : (Box(label("$close_keys closes the $(new_tab(e) || !isempty(tabs(e)) ? "tab" : "window")", 13px, color=colours.faint)),))...))
end

"""
Put a faint line down a file of code, under the text of `page`, after the
number of characters that the settings page chooses. It moves with the text
when the page scrolls sideways.
"""
guide_under(e, page) = begin
  (e.guide > 0 && numbered(e.buf)) || return page
  x = PAGE_X + gutter(e) + measure(face(e, Line(Kind.code, 0, 0, "")), "0") * e.guide - sideways(e)
  Stack(width(grow=grow), Alignment.Start,
    Box(fixed(1px), height(grow=grow), background(colours.line), offset_x=x),
    page)
end

"The part of line `i` that's selected, as columns, and whether the selection goes on past it"
selected(b::Buffer, i::Int) = begin
  lo, hi = selection(b)
  (lo[1] <= i <= hi[1] && lo != hi) || return nothing
  (i == lo[1] ? lo[2] : 0, i == hi[1] ? hi[2] : length(b.lines[i]), i < hi[1])
end

"""
The boxes that cover the selected part of each line of `f`, whose top left
corner is at (x, y). The first and last boxes take in the space above and below
the lines, so the boxes of one line of the document meet those of the next.
With `margin`, a box that starts at the start of its line also takes in the
space to the left of the text, like the inset of a code block. That's for a
line that the selection came into from the line above: it keeps the left edge
of the selection straight from one kind of line to the next. The line that the
selection starts in has no `margin`, so its box starts where its text does. A
selection that's all in one code block has no `margin` on any line. See `within_code`.
"""
marks(f::Flow, x, y, (from, to, more); margin=true, edge=0px) = begin
  out = Rect[]
  n = length(f.lines)
  for (k, vl) in enumerate(f.lines)
    (from <= vl.to && to >= vl.from) || continue
    # `edge` is the left edge of the line's column of the page, where the space to the left of its text starts
    # A selection from the end of inline code starts after its last words, which can start the line
    starts = from > vl.from || (from == vl.from && !isempty(vl.segs) && later_word(first(vl.segs)))
    left, x2 = col_edges(vl, max(from, vl.from), min(to, vl.to))
    x1 = starts ? left : margin ? edge : vl.x
    # A little extra shows that the end of the line is selected too
    (to > vl.to || (more && k == n)) && (x2 += 7px)
    # A line with none of its text selected has no box, not even over its margin
    x2 > max(x1, vl.x) || continue
    top = k == 1 ? 0px : line_top(f, k)
    bottom = line_top(f, k) + vl.high + (k == n ? f.below : 0px)
    push!(out, (num(x + x1), num(y + top), num(x + x2), num(y + bottom)))
  end
  out
end

"""
Fill the selection with `colour`. Boxes that sit on top of each other are
joined into one shape, and every corner of that shape is rounded, the ones
that point in as well as the ones that point out.
"""
fill_selection(ctx, rects::Vector{Rect}, colour=colours.select) = fill_joined(ctx, rects, sk_color(colour))
