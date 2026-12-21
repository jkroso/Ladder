# Where the value of a name comes from, and the names that one part of the page has from another

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of focus ui hide_tooltip! redraw_in!
@use "../markdown" Kind
@use "../blocks/sheet" SHEET Given name_values ident sheetcells parts assign! IMPORTS_VERSION has_page_use
@use "../blocks/calc_async" CalcSlot async_calc calc_slot! calc_run! calc_done_count safe_same
@use "../base" exports...
@use "../blocks/sheet_view" exports...
@use "../page/slides_view" exports...
@use "./code_names" exports...
@use "./code_nav" exports...
@use "../page/page_extras" exports...
@use "./levels_view" exports...
@use "../window/showed_before" note_place!
@use "../blocks/columns_view" item_under
@use "./run_code" made_workspace
@use "./page_import" publish_page_vars!
@use "../blocks/sleep" given_names given_version

export NO_GIVERS, block_givers!, block_names_ver, cmd_words, follows, giver, giver_at, givers, go_to_giver!,
       inline_given!, inline_given_version, mark_clickable, name_givers, named_sums, place_span, sum_names, value_name,
       value_name_at, CmdCard, cmd_card, GAVE, forget_gone!, forget!, uses_any, want!, wanted!,
       find_page_given, set_page_given!, code_given

# --- where the value of a name comes from ---------------------------------------------------------------
#
# A sum in a line of text that is only a name, like !`energy`, shows the value
# of that name. Another part of the page gives the name its value: a sum like
# !`energy = convert(TWh, …)`, a row of a sheet like "Energy = …", or the code
# of a `julia` block. Over that value the mouse is a hand. A click on it goes
# to the part that gives the name its value, and selects it there. A cell of a
# table works the same way. ⌘⌥← comes back to where the click was.
#
# A name can get a value in more than one place. The sums run from the top of
# the page down, so the click goes to the last place over the value. When no
# place is over it, the click goes to the first place under it.

"""
The sum in a line of text whose value is drawn at the point `pos` of the
window, when the sum's code is only a name, like !`energy`: the name, and the
line and the column where the sum's code starts. It's nothing anywhere else,
and where the line shows its code.
"""
value_name_at(e, pos) = begin
  b = e.buf
  (isempty(e.layout) || b.view != :markdown || !runs_sums(e) || slideshow(e) !== nothing) && return nothing
  dx, dy = pos[1] - e.origin[1], pos[2] - e.origin[2]
  (dy >= 0px && pos[2] >= above_page(e)) || return nothing
  it = e.layout[item_under(e, dx, dy)]
  # Until the next frame, the layout is of the page that showed before, which can have more lines than this one
  it.last <= length(b.lines) || return nothing
  dx -= item_room(e, it)[1]   # a column of a group starts at its own left edge
  dy -= it.top
  c = it.content
  c isa Flow && return value_name(b, it.first, c, dx, dy)
  c isa Grid || return nothing
  # Locate the single cell under (dx, dy) in O(log R + log C)
  gy = dy - TABLE_GAP
  r = searchsortedlast(c.row_y, gy)
  (1 <= r <= length(c.rows) && gy < c.row_y[r] + c.heights[r]) || return nothing
  col = searchsortedlast(c.col_x, dx)
  (1 <= col <= length(c.flows[r]) && dx < c.col_x[col] + c.widths[col]) || return nothing
  cx, cy = cell_origin(c, r, col)
  value_name(b, c.rows[r], c.flows[r][col], dx - cx, dy - cy)
end

"`value_name_at` for the text `f` of line `i`, at `dx` across and `dy` down from its top left"
value_name(b::Buffer, i::Int, f::Flow, dx::px, dy::px) = begin
  f.raw && return nothing
  k = findfirst(vl -> f.above + vl.top <= dy < f.above + vl.top + vl.high, f.lines)
  k === nothing && return nothing
  hit = findfirst(seg -> seg.x <= dx < seg.x + seg.w, f.lines[k].segs)
  hit === nothing && return nothing
  seg = f.lines[k].segs[hit]
  (seg.atomic && seg.node === nothing && 1 <= i <= length(b.lines)) || return nothing
  line = b.lines[i]
  for m in eachmatch(r"!`([^`]+)`", line)
    from = length(line, 1, m.offset) + 1   # the column where the code starts, after the ! and the `
    n = length(m[1])
    # The first word of a value stands for all of its code. The words after it are at the code's end: see `wrap`.
    (later_word(seg) ? seg.col == from + n : seg.col == from && seg.n == n) || continue
    name = strip(m[1])
    return Base.isidentifier(name) ? (name=String(name), line=i, col=from) : nothing
  end
  nothing
end

"""
The places of the page that give the name `name` a value, from the top of the
page down. Each is the first and the last place of the part that gives it: a
sum in a line of text, like !`energy = …`, a row of a block, like a sheet's
"Energy = …", or a name that a `julia` block makes outside of a function.
"""
givers(e, name::AbstractString) = get(name_givers(e), name, NO_GIVERS)

const NO_GIVERS = Tuple{Pos,Pos}[]

"List of `(lang, n)` block instances in `e.buf` for languages registered in `BLOCKS`, cached per buffer version"
block_instances(e) = begin
  b = e.buf
  slot = (:block_instances, b.path)
  nblocks = length(BLOCKS)
  hit = get(e.flows, slot, nothing)
  if hit isa Tuple && length(hit) == 4 && hit[1] === b && hit[2] == nblocks
    ks = kinds(b)
    if hit[3] === ks
      return hit[4]::Vector{Tuple{String,Int}}
    end
  end
  ks = kinds(b)
  counts = nothing
  out = Tuple{String,Int}[]
  i = 1
  while i <= length(ks)
    k = ks[i]
    if k.kind == Kind.fence && k.level == 0
      t = codeblock(b, i)[2]
      if t > i && ks[t].kind == Kind.fence && ks[t].level == 1
        if haskey(BLOCKS, k.lang)
          counts === nothing && (counts = Dict{String,Int}())
          n = counts[k.lang] = get(counts, k.lang, 0) + 1
          push!(out, (k.lang, n))
        end
        i = t
      end
    end
    i += 1
  end
  e.flows[slot] = (b, nblocks, ks, out)
  out
end

"Combined version of any dynamic block values on the page of `e` (e.g. a 3D SolidCraft design's measured mass)"
block_names_ver(e) = begin
  h = UInt(0)
  for (lang, n) in block_instances(e)
    T = get(BLOCKS, lang, nothing)
    T === nothing && continue
    v = given_version(e, lang, T, n)
    v == UInt(0) || (h = hash((lang, n, v), h))
  end
  h
end

"`givers` for each name of the page. They're found again when the page has changed."
name_givers(e) = begin
  b = e.buf
  ver = (b.version, block_names_ver(e))
  slot = (:name_givers, b.path)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == ver && return hit[2]
  blocks = block_instances(e)
  inlines = inline_lines(e, b)
  bounds = page_bounds(e)
  out = Dict{String,Vector{Tuple{Pos,Pos}}}()
  if !isempty(blocks) || !isempty(inlines) || !isempty(bounds)
    give!(name, from, to) = push!(get!(() -> Tuple{Pos,Pos}[], out, name), (from, to))
    ks = kinds(b)
    if !isempty(blocks)
      counts = Dict{String,Int}()
      i = 1
      while i <= length(ks)
        k = ks[i]
        if k.kind == Kind.fence && k.level == 0
          t = codeblock(b, i)[2]
          if t > i && ks[t].kind == Kind.fence && ks[t].level == 1
            if haskey(BLOCKS, k.lang)
              n = counts[k.lang] = get(counts, k.lang, 0) + 1
              block_givers!(give!, e, k.lang, i, t, n)
            end
            i = t
          end
        end
        i += 1
      end
    end
    for i in inlines
      k = @inbounds ks[i]
      k.kind in (Kind.fence, Kind.code) && continue
      # From the ! to the ` that ends the sum
      for (_, _, code, col) in get!(() -> named_sums(b.lines[i]), e.flows, (:named_sums, b.lines[i]))
        give!(String(sum_name(code)), (i, col - 2), (i, col + length(code) + 1))
      end
    end
    for m in bounds
      # A line that brings a name in from another file, like `using Dates`, doesn't give it a value here
      (m.span === nothing && !occursin(r"^\s*(@use|using|import)\b", b.lines[m.at[1]])) || continue
      give!(m.name, m.at, (m.at[1], m.at[2] + length(m.name)))
    end
    foreach(sort!, values(out))
  end
  e.flows[slot] = (ver, out)
  out
end

"""
Give `give!` the place of each name that the block in the language `lang`, from
line `i` to line `t`, gives. A sum uses the name of a row as Julia knows it:
\"Wall length\" is `wall_length`. The place is the start of the first line
of the block that starts with the name, or else has it, or else the block's first line.
"""
block_givers!(give!, e, lang, i::Int, t::Int, n::Int=1) = begin
  lines = e.buf.lines[i+1:t-1]
  isempty(lines) && return
  T = BLOCKS[lang]
  v = given_version(e, lang, T, n)
  names = v == UInt(0) ? get!(() -> in_latest(block_names, T, e, lines, n), e.flows, (:block_names, lang, lines)) : versioned_names(e, lang, T, lines, n, v)
  isempty(names) && return
  # The block's lines in lower case, once and not once for each name: a design gives a name for each of its bodies
  lows = map(lowercase, lines)
  for (name, _) in names
    id = ident(name)
    isempty(id) && continue
    low = lowercase(strip(name))
    j = something(findfirst(l -> startswith(lstrip(l), low), lows), findfirst(l -> occursin(low, l), lows), 1)
    at = (i + j, length(lines[j]) - length(lstrip(lines[j])))
    give!(id, at, at)
  end
end

"""
Where the value that the name `name` has at the column `col` of line `i` comes
from, as a place that `givers` gives: the last place over it, or else the
first place under it. Nothing when no part of the page gives the name a value.
"""
giver(e, name::AbstractString, i::Int, col::Int) = begin
  places = givers(e, name)
  isempty(places) && return nothing
  places[something(findlast(p -> p[1] < (i, col), places), 1)]
end

"The place that gives a value to the name whose value is at the point `pos` of the window, as `giver` gives it, or nothing"
giver_at(e, pos) = begin
  found = value_name_at(e, pos)
  found === nothing ? nothing : giver(e, found.name, found.line, found.col)
end

"How far the place `p` of the page is under the page's top, and how far the end of its line on screen is"
place_span(e, p::Pos) = begin
  it = item(e, p[1])
  c = it.content
  if c isa Flow
    k = spot(c, p[2])[1]
    top = it.top + line_top(c, k)
    return (top, top + c.lines[k].high)
  elseif c isa Sheet && !isempty(c.rows)
    r = clamp(p[1] - it.first, 1, length(c.rows))
    top = it.top + row_top(c, r)
    return (top, top + c.heights[r])
  end
  (it.top, it.top + it.tall)
end

"""
Go to the part of the page from `from` to `to`, which gives a name its value,
and select it. A part that's on screen stays where it is. Another comes a
third of the way down the window. ⌘⌥← comes back.
"""
go_to_giver!(e, (from, to)) = begin
  note_place!(e)
  b = e.buf
  b.anchor, b.caret = from, to
  e.popup = :none
  # The mouse is still down. A move must not select from here to the mouse: see `drag!`.
  e.clicked = (time(), (from[1], 0), 0)
  focus(e)
  s = e.scroll
  top, bottom = place_span(e, from)[1], place_span(e, to)[2]
  (s.offset <= PAGE_TOP + top - 30px && PAGE_TOP + bottom + 40px <= s.offset + s.viewport) ||
    (s.offset = max(0px, PAGE_TOP + top - s.viewport / 3))
  touch!(e)
  e
end

"""
The words that a click with ⌘ at the point `pos` acts on, as the line and the
columns where they start and end: a link, or a name of Julia code that has a
place where it's defined. It's nothing where a click with ⌘ does neither.
`cursor(::Document)` and `press!` find the same.
"""
cmd_words(e, pos) = begin
  line, col = locate(e, pos)
  it = item(e, line)
  it.content isa Flow || return nothing
  segs = [seg for vl in it.content.lines for seg in vl.segs]
  k = findfirst(s -> s.col <= col < s.col + s.n && !isempty(s.link), segs)
  if k !== nothing
    # A link's words can be in several runs of text, as where part of them is bold
    a = z = k
    while a > 1 && segs[a-1].link == segs[k].link; a -= 1 end
    while z < length(segs) && segs[z+1].link == segs[k].link; z += 1 end
    return (line, segs[a].col, segs[z].col + segs[z].n)
  end
  found = name_at(e.buf, (line, col))
  (found === nothing || Base.invokelatest(definition, e, (line, col)) === nothing) && return nothing
  (line, found.col, found.col + length(found.name))
end

"""
The card that shows while ⌘ is held and the mouse rests on words, which the
window keeps: see `peek!`. It's here, and not with `peek!`, since the mark of
the words under the mouse takes the card away when ⌘ comes up.
"""
@def mutable struct CmdCard
  peek::Union{Nothing,NamedTuple{(:words, :since, :shown)}} = nothing   # the words that the mouse is on, since when, and whether their card shows
  mouse::Any = nothing   # where the mouse was when ⌘ went down, :moved once it has moved from there, and nothing while ⌘ is up
end

"What the window of `e` keeps of the card that shows while ⌘ is held: see `CmdCard`"
cmd_card(e) = state_of(e, CmdCard)

"""
While ⌘ is held by itself, mark the words under the mouse that a click would
act on: a soft box behind them and a line under them, as the mouse is a hand
there. The page's text is at `ui`.
"""
mark_clickable(ctx, e, ui) = begin
  w = window_of(e)
  if !(w !== nothing && only_held(w, Keys.cmd) && e.popup == :none && e.buf.view != :file && slideshow(e) === nothing)
    # The card of a name goes when ⌘ comes up
    card = cmd_card(e)
    w === nothing || (was = card.peek; card.peek = nothing; was === nothing) || hide_tooltip!(w)
    card.mouse = nothing
    return
  end
  redraw_in!(e, 1/30)   # the mark follows the mouse, and goes when ⌘ comes up
  found = cmd_words(e, w.mouse)
  peek!(e, w, found)
  found === nothing && return
  line, lo, hi = found
  it = item(e, line)
  f = it.content::Flow
  k1, x1 = spot(f, lo)
  k2, x2 = spot(f, hi)
  # Words that wrap onto a second line are marked on each line that they're on
  for k in k1:k2
    vl = f.lines[k]
    isempty(vl.segs) && continue
    left = k == k1 ? x1 : first(vl.segs).x
    right = k == k2 ? x2 : last(vl.segs).x + last(vl.segs).w
    right > left || continue
    top = ui.top + it.top + line_top(f, k)
    round_box(ctx, num(ui.left + left) - 1, num(top), num(right - left) + 2, num(vl.high), 3; fill=tint(colours.accent, MARK_FILL))
    y = num(top + vl.high / 2) + num(f.size) * 0.62
    trace(ctx, [(num(ui.left + left), y), (num(ui.left + right), y)], colours.accent, 1.0)
  end
end

# --- names that one part of the page has from another -------------------------------------------
#
# A row of a sheet can use a name from a part of the page over it, the way
# it uses the name of a row above it: a measure of a takeoff, a task of a
# time log, and a row of another sheet. So "Tiles = kitchen floor tiles /
# 0.36m^2" follows the outline that's drawn on the plan. A sum in a line of
# text can use the same names, and the names of every sheet of the page, as
# Julia knows them: !`wall_length` for the row "Wall length". The code of the
# page's `julia` blocks can use them too.
#
# No part sends its values anywhere. `block_names(lang, lines)` says what the
# block of one kind gives: each name with an expression for its value, as a
# row of a sheet has. A sheet asks for the names of the blocks over it with
# `page_given`, and works them out as rows over its first row.

"""
What a block in the language `lang` gives the rest of its page: names, each
with an expression for its value, as a row of a sheet has. `lines` are the
lines of the block. A sheet gives its rows, a takeoff gives each measure with
its amount, and a time log gives each task with its hours.
"""
block_names(lang::AbstractString, lines) =
  haskey(BLOCKS, lang) ? in_latest(block_names, BLOCKS[lang], lines) : Tuple{String,String}[]

"""
The names that the sums in a line of text give, each with the code of its
value: !`farm = 2GW` gives ("farm", "2GW"). A sum that gives no name, like
!`farm * 2`, gives nothing. A `_` of a name is a space, so a row of a sheet
can use !`farm_cost = …` as "farm cost", the way a sum uses the row "Farm
cost" as `farm_cost`.
"""
sum_names(text::AbstractString) = [(name, expr) for (name, expr, _, _) in named_sums(text)]

"What `sum_names` gives, with the code of each sum and the column where its code starts in `text`"
named_sums(text::AbstractString) = begin
  out = Tuple{String,String,String,Int}[]
  occursin(INLINE, text) || return out
  for m in eachmatch(r"!`([^`]+)`", text)
    code = String(m[1])
    name = sum_name(code)
    name === nothing && continue
    # The name has no =, so the first = is the one after it
    push!(out, (replace(String(name), '_' => ' '), String(strip(code[nextind(code, findfirst('=', code)):end])), code, length(text, 1, m.offset) + 1))
  end
  out
end

"The name that the code of a sum gives, like `:farm` for `farm = 2GW`, or nothing"
sum_name(code::AbstractString) = begin
  ex = try Meta.parse(code, raise=false) catch; nothing end
  ex isa Expr && ex.head == :(=) && length(ex.args) == 2 && ex.args[1] isa Symbol ? ex.args[1] : nothing
end

"""
True when the code of a sum uses one of `names` for its value. The name that
the sum gives doesn't count, nor does the name of a keyword: in
`p = ProgressBar(value=x)` only `x` counts.
"""
follows(code::AbstractString, names) = begin
  ex = try Meta.parse(code, raise=false) catch; return false end
  sum_name(code) === nothing || (ex = ex.args[2])
  found = false
  look(x) = if x isa Symbol
    x in names && (found = true)
  elseif x isa Expr
    foreach(look, x.head in (:kw, :(=)) && x.args[1] isa Symbol ? x.args[2:end] : x.args)
  end
  look(ex)
  found
end

"""
The names that the parts of the page over line `upto` give, each with an
expression for its value. With no line, it's the names of the whole page.
With `sums`, the sums in the lines of text give their names too, so a sheet
can use !`farm = 2GW` as `farm`. They're found again when the page has changed.
"""
page_given(e, upto::Int=typemax(Int); sums::Bool=false) = given_and_sums(e, upto, sums)[1]

"True when `a` and `b` refer to the same sheet/parameter name (matching `ident`, or camelCase/snake_case normalized)."
same_given_name(a::AbstractString, b::AbstractString) = begin
  ia, ib = ident(String(a)), ident(String(b))
  !isempty(ia) && ia == ib && return true
  na = lowercase(replace(String(a), r"[^A-Za-z0-9]" => ""))
  nb = lowercase(replace(String(b), r"[^A-Za-z0-9]" => ""))
  !isempty(na) && na == nb
end

"""
Find the last sheet row or inline named sum above `upto` that defines `name`.
Returns `(kind, line, lo, hi, name, expr)` with 0-based character columns `(lo, hi)`
spanning the value expression on `line`, or `nothing` when not found.
"""
find_page_given(e, name::AbstractString; upto::Int=typemax(Int)) = begin
  b = e.buf
  ks = kinds(b)
  found = nothing
  i = 1
  while i <= length(ks)
    k = ks[i]
    if k.kind == Kind.fence && k.level == 0
      t = codeblock(b, i)[2]
      if t > i && ks[t].kind == Kind.fence && ks[t].level == 1
        if k.lang == SHEET && t < upto
          for r in (i + 1):(t - 1)
            line = b.lines[r]
            cells = sheetcells(line)
            length(cells) == 2 || continue
            raw_name, expr = parts(line)
            if !isempty(raw_name) && same_given_name(raw_name, name)
              found = (kind=:sheet, line=r, lo=cells[2].lo, hi=cells[2].hi, name=raw_name, expr=expr)
            end
          end
        end
        i = t
      end
    elseif i < upto && !(k.kind in (Kind.fence, Kind.code))
      line = b.lines[i]
      if occursin(INLINE, line)
        for m in eachmatch(r"!`([^`]+)`", line)
          code = String(m[1])
          sn = sum_name(code)
          sn === nothing && continue
          sname = replace(String(sn), '_' => ' ')
          same_given_name(sname, name) || continue
          eq = findfirst('=', code)
          eq === nothing && continue
          rhs_raw = code[nextind(code, eq):end]
          lead = length(rhs_raw) - length(lstrip(rhs_raw))
          expr = String(strip(rhs_raw))
          code_start_char = length(line, 1, m.offset) + 1   # 0-based char offset of first char inside `...`
          eq_chars = length(code, 1, eq)
          lo = code_start_char + eq_chars + lead
          hi = lo + length(expr)
          found = (kind=:sum, line=i, lo=lo, hi=hi, name=sname, expr=expr)
        end
      end
    end
    i += 1
  end
  found
end

"Preserve a trailing unit from `old_expr` (like `22mm`, `5V`, `10mA`) when `new_expr` is a bare number."
keep_given_unit(old_expr::AbstractString, new_expr::AbstractString) = begin
  s = strip(String(new_expr))
  occursin(r"^[+-]?(?:\d+\.?\d*|\.\d+)$", s) || return String(s)
  m = match(r"^[+-]?(?:\d+\.?\d*|\.\d+)\s*([A-Za-zΩµμ°%]+(?:/[A-Za-z0-9^]+)?)$", strip(String(old_expr)))
  m === nothing ? String(s) : String(s) * String(m.captures[1])
end

"""
Propagate a new value or expression back up to the sheet row or inline named sum
above `upto` that defines `name`. Preserves existing sheet alignment and trailing
units when `expr` is a bare number, and records a normal undoable buffer edit.
Returns `true` when an edit was applied. A control calls it, like a slider of
a `ui` block, so the caret and the page stay where they are.
"""
set_page_given!(e, name::AbstractString, expr::AbstractString; upto::Int=typemax(Int)) = begin
  spot = find_page_given(e, name; upto=upto)
  spot === nothing && return false
  new_expr = keep_given_unit(spot.expr, expr)
  isempty(new_expr) && return false
  new_expr == strip(spot.expr) && return false
  edit!(e.buf, (spot.line, spot.lo), (spot.line, spot.hi), new_expr; keep_caret=true)
  window_of(e) !== nothing && redraw_in!(e, 0)
  true
end

"""
The names that the `n`th block in `lang` gives when they change with its
version `v`, like the mass of a SolidCraft design. They're worked out again
only when its version or its lines change. Each sheet of the page asks for
them after each edit, and a design's names took most of the frame.
"""
versioned_names(e, lang, T, lines, n, v) = begin
  slot = (:versioned_names, e.buf.path, lang, n)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == v && hit[2] == lines && return hit[3]
  got = given_names(e, lang, T, lines, n)
  e.flows[slot] = (v, lines, got)
  got
end

"""
`page_given`, and where each name that a sum gives is: its place in that
list, and the code and the ordinal that `made` keeps the sum by.
"""
given_and_sums(e, upto::Int, sums::Bool) = begin
  b = e.buf
  ver = block_names_ver(e)
  slot = (:given_sums, b.path, upto, sums)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == (b.version, ver) && return hit[2]
  blocks = block_instances(e)
  inlines = sums ? inline_lines(e, b) : Int[]
  out = Tuple{String,String}[]
  spots = Tuple{Int,String,Int}[]
  if !isempty(blocks) || !isempty(inlines)
    ks = kinds(b)
    if isempty(blocks)
      for i in inlines
        i < upto || break
        k = @inbounds ks[i]
        k.kind in (Kind.fence, Kind.code) && continue
        for (name, expr, code, col) in get!(() -> named_sums(b.lines[i]), e.flows, (:named_sums, b.lines[i]))
          push!(out, (name, expr))
          push!(spots, (length(out), code, ordinal(e, i, col, code)))
        end
      end
    else
      counts = Dict{String,Int}()
      i = 1
      while i <= length(ks)
        k = ks[i]
        if k.kind == Kind.fence && k.level == 0
          t = codeblock(b, i)[2]
          if t > i && ks[t].kind == Kind.fence && ks[t].level == 1
            if haskey(BLOCKS, k.lang)
              n = counts[k.lang] = get(counts, k.lang, 0) + 1
              T = BLOCKS[k.lang]
              if t < upto || in_latest(block_names_whole, T)
                lines = b.lines[i+1:t-1]
                v = given_version(e, k.lang, T, n)
                got = v == UInt(0) ? get!(() -> in_latest(block_names, T, e, lines, n), e.flows, (:block_names, k.lang, lines)) : versioned_names(e, k.lang, T, lines, n, v)
                isempty(got) || append!(out, got)
              end
            end
            i = t
          end
        elseif i < upto && sums && !(k.kind in (Kind.fence, Kind.code)) && occursin(INLINE, @inbounds(b.lines[i]))
          for (name, expr, code, col) in get!(() -> named_sums(b.lines[i]), e.flows, (:named_sums, b.lines[i]))
            push!(out, (name, expr))
            push!(spots, (length(out), code, ordinal(e, i, col, code)))
          end
        end
        i += 1
      end
    end
  end
  res = (out, spots)
  e.flows[slot] = ((b.version, ver), res)
  res
end

"""
What the sheet whose block opens on line `upto` has from the parts of the
page over it: what `page_given` gives with `sums`, but a sum that didn't go
wrong gives what it came to, as a `Given`, in place of its code. The sheet
takes that value as it is. So a sum that takes long, like one that adds up
thousands of numbers, runs once for its line, and not again for each sheet
under it.

A sum over the sheet that hasn't run since the page changed runs here, as it
would when its line is laid out, from the top down. A chart near the top of
the page asks for every table of the page before the sums under it are laid
out, and the sheet then has the same values for it as for the rest of the frame.

A sheet that's on no page has the names that the part that shows it gives:
the sheet of a SolidCraft design's parameters has the design's.
"""
sheet_given(e, upto::Int) = begin
  outside = ties(e).given
  outside === nothing || return outside
  b = e.buf
  given, spots = given_and_sums(e, upto, true)
  foreach(((_, code, n),) -> made(e, code, n), spots)
  ver = block_names_ver(e)
  imp = IMPORTS_VERSION[]
  slot = (:sheet_given, b.path, upto)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == (b.version, sums_run[], ver, CODE_RUNS[], imp) && return hit[2]
  values = get(e.nodes, (:sum_values, b.path), nothing)
  out = Tuple{String,Any}[given...]
  if values !== nothing
    for (k, code, n) in spots
      made = get(e.nodes, (:inline, b.path, code, n), nothing)
      (made isa Tuple && !made[2] && haskey(values, (code, n))) || continue
      out[k] = (given[k][1], Given(values[(code, n)]))
    end
  end
  # What the page's `julia` code made comes first, so that a sum or a row over the sheet with the same name takes the name
  out = Tuple{String,Any}[code_given(e, made_workspace(e))..., out...]
  e.flows[slot] = ((b.version, sums_run[], ver, CODE_RUNS[], imp), out)
  out
end

"""
The names that the page's `julia` code made, each with its value in the
page's module `m` as a `Given`: what a sheet has from that code, as a sum in a
line of text has it. A block's names are there once ⌘Return has run it. A
name in `apart` is left out, as is a macro, which a sheet can't use.
"""
code_given(e, m::Module, apart=()) = begin
  out = Tuple{String,Any}[]
  seen = Set{Symbol}()
  for x in page_bounds(e)
    s = Symbol(x.name)
    (x.span === nothing && !startswith(x.name, '@') && !(s in seen) && !(s in apart)) || continue
    push!(seen, s)
    Base.invokelatest(isdefined, m, s) && push!(out, (x.name, Given(Base.invokelatest(getglobal, m, s))))
  end
  out
end
code_given(e, ::Nothing, apart=()) = Tuple{String,Any}[]

"""
Keep what the `n`th sum `code` of the page came to, when it gives a name and
didn't go wrong, so that `sheet_given` can give it to the sheets under it.
`out` is what the sum shows, and true when that says what went wrong. A sum
that went wrong for want of a name runs again once the name has a value:
see `want!`.
"""
keep_value!(e, code::String, n::Int, (text, failed)::Tuple) = begin
  values = get!(() -> Dict{Tuple{String,Int},Any}(), e.nodes, (:sum_values, e.buf.path))
  delete!(values, (code, n))
  failed && want!(e, code, n, text)
  name = sum_name(code)
  (failed || name === nothing) && return
  # A drag makes a new sum on each step, so the values of sums that the page no longer has are forgotten
  length(values) > 400 && filter!(((k, _),) -> haskey(e.nodes, (:inline, e.buf.path, k...)), values)
  try
    values[(code, n)] = Base.invokelatest(getglobal, workspace(e), name)
  catch
  end
end

"Names injected into each page workspace module by `inline_given!`, keyed by module so reopens and multiple windows share ownership."
const GIVEN_NAMES = WeakKeyDict{Module,Set{Symbol}}()
given_names(m::Module) = get!(() -> Set{Symbol}(), GIVEN_NAMES, m)

"Completion counter for async `inline_given!` on the current page, so `inline_tick!` runs again once background values land."
inline_given_version(e) = begin
  slot = get(e.nodes, (:inline_given_calc, e.buf.path), nothing)
  slot isa CalcSlot ? calc_done_count(slot) : 0
end

"""
Give the page's code the names of the page's sheets, takeoffs and time logs,
with their values, and say what they came to. A sum in a line of text, and
the code of a `julia` block, can then use a row called "Wall length" as
`wall_length`. A name that the page's code already has, like `sum`, stays as
it is. `inline_tick!` runs the page's sums again when what this gives changes.
"""
inline_given!(e) = begin
  given = page_given(e)
  isempty(given) && return nothing
  path = e.buf.path
  slot_key = (:name_values, path)
  imp = has_page_use(given) ? IMPORTS_VERSION[] : 0
  hit = get(e.flows, slot_key, nothing)
  values, fresh = if hit isa Tuple && length(hit) == 3 && hit[3] == imp && safe_same(hit[1], given)
    (hit[2], true)
  elseif !async_calc(e) || sandboxed(path)
    v = sheet_work(() -> name_values(given), e)
    e.flows[slot_key] = (given, v, imp)
    (v, true)
  else
    cslot = calc_slot!(e, (:inline_given_calc, path))
    snap = copy(given)
    v, ok = calc_run!(cslot, (snap, imp), () -> name_values(snap), e; fallback=() -> Pair{String,Any}[])
    ok && (e.flows[slot_key] = (given, v, imp))
    (v, ok)
  end
  fresh || return get(e.nodes, (:inline_given_hash, path), nothing)
  h = hash((given, imp))
  m = workspace(e)
  last_inj = get(e.nodes, (:inline_given_injected, path), nothing)
  last_inj isa Tuple && last_inj[1] === m && last_inj[2] == h && return h
  ours = given_names(m)
  have = Set{Symbol}()
  to_set = Pair{Symbol,Any}[]
  for (id, value) in values
    name = Symbol(id)
    push!(have, name)
    (name in ours || !Base.invokelatest(isdefined, m, name)) || continue
    push!(to_set, name => value)
    push!(ours, name)
  end
  isempty(to_set) || assign!(m, to_set)
  # Forget names previously injected by `inline_given!` whose expression now fails (e.g. half-edited sheet row)
  for name in collect(ours)
    name in have && continue
    forget!(m, name)
    delete!(ours, name)
  end
  e.nodes[(:inline_given_hash, path)] = h
  e.nodes[(:inline_given_injected, path)] = (m, h)
  pub = Pair{Symbol,Any}[Symbol(id) => val for (id, val) in values]
  sv = get(e.nodes, (:sum_values, path), nothing)
  if sv !== nothing
    for ((code, _), val) in sv
      sn = sum_name(code)
      sn === nothing || push!(pub, sn => val)
    end
  end
  publish_page_vars!(e, pub)
  h
end

# --- a name that the page no longer gives -----------------------------------------------
#
# A name keeps its value in the page's module after you delete the part of the
# page that gave it, like the sum !`area = 5`, the row "Area" of a sheet or
# the line `area = 5` of a `julia` block. Without more, a sum that still uses
# `area` would show the old value, and its error would only show when Ladder
# next opened the page. So when a change to the page takes away the last part
# that gives a name, the name goes from the module, and each sum and live
# block that uses it runs again, and shows the error.

"The names that the page at each path gave values to, when a window last looked: see `forget_gone!`"
const GAVE = Dict{String,Set{Symbol}}()

"""
The names that the page of `e` gives values to now, and the names that it
gave values to before and gives none to now. `before` is what this gave for
the page last time, or nothing when the window first shows the page: then
it's what any window last saw of the page, so a part that went while no
window showed the page counts too. Each name that went is taken out of the
page's module: see `forget!`. With `now` false, they stay in it: a page that
runs from the top down takes them out in its run, which has the module.
"""
forget_gone!(e, before; now::Bool=true) = begin
  gave = Set{Symbol}(Symbol(n) for n in keys(name_givers(e)))
  path = e.buf.path
  foreign(path) && return (gave, Set{Symbol}())
  if !isempty(path)
    key = page_key(path)
    before = something(before, get(GAVE, key, gave))
    GAVE[key] = gave
  end
  before === nothing && return (gave, Set{Symbol}())
  gone = setdiff(before, gave)
  now || return (gave, gone)
  # A page whose code hasn't run yet has no module, and nothing to take out of it. The module isn't made for this.
  m = made_workspace(e)
  if m !== nothing
    foreach(n -> forget!(m, n), gone)
    ours = get(GIVEN_NAMES, m, nothing)
    ours === nothing || setdiff!(ours, gone)
  end
  (gave, gone)
end

"""
Take the name `n` out of the module `m` of a page, so that code that uses it
fails, as it would in a new module. A name that a module that `m` uses also
gives, like the unit `m` or a name of the window, gets that value back. A name
that `m` has from another module stays. True when `m` had a value of its own.
"""
forget!(m::Module, n::Symbol) = begin
  (n in (:Usual, :Kip, :eval, :include) || !Base.invokelatest(isdefined, m, n)) && return false
  kind = Base.invokelatest(Base.binding_kind, m, n)
  Base.is_some_imported(kind) && return false
  from = Base.invokelatest(() -> unique(objectid, [getglobal(u, n) for u in ccall(:jl_module_usings, Any, (Any,), m)
                                                   if Base.isexported(u, n) && isdefined(u, n)]))
  # A name that two of the modules give, with two values, has none in a new module
  (length(from) == 1 && !Base.is_defined_const_binding(kind)) || Base.delete_binding(m, n)
  length(from) == 1 && Core.eval(m, Expr(:global, Expr(:(=), n, QuoteNode(only(from)))))
  true
end

# --- a sum that went wrong for want of a name -------------------------------------------
#
# The sums run from the top of the page down, as their lines are laid out. A
# sum that gives a name can still run after the sums that use the name: one
# whose code shows, as the caret is in it, runs when the caret leaves it, or
# when a sheet under it asks for it. And a `julia` block gives its names when
# ⌘Return runs it. A sum that ran before that went wrong, since the name had no
# value then. So it runs again once the name has one. Undo brings back a sum
# that gave a name, and the sums that went wrong without it then follow.

"""
Note that the `n`th sum `code` of the page went wrong for want of a name,
when `text`, what the sum shows, says so and the page's module hasn't got the
name. `wanted!` runs the sum again once the name has a value. A name that the
module has, and the sum still lacks, is another module's or a local one, and
isn't noted, so the sum doesn't run again and again.
"""
want!(e, code::String, n::Int, text::AbstractString) = begin
  found = match(r"^UndefVarError: `([^`]+)` not defined in `", text)
  found === nothing && return
  name = Symbol(found[1])
  m = made_workspace(e)
  (m === nothing || Base.invokelatest(isdefined, m, name)) && return
  wanting = get!(() -> Dict{Symbol,Set{Tuple{String,Int}}}(), e.nodes, (:wanting, e.buf.path))
  push!(get!(Set{Tuple{String,Int}}, wanting, name), (code, n))
  nothing
end

"Run again each sum of the page that went wrong for want of a name that now has a value: see `want!`. It runs when its line is next laid out."
wanted!(e) = begin
  wanting = get(e.nodes, (:wanting, e.buf.path), nothing)
  (wanting === nothing || isempty(wanting)) && return
  m = made_workspace(e)
  m === nothing && return
  for (name, sums) in collect(wanting)
    Base.invokelatest(isdefined, m, name) || continue
    delete!(wanting, name)
    for (code, n) in sums
      key = (:inline, e.buf.path, code, n)
      was = get(e.nodes, key, nothing)
      was isa Tuple && was[2] && delete!(e.nodes, key)
    end
  end
end

"True when the code `code`, of one line or more, uses one of the names `names`"
uses_any(code::AbstractString, names) = begin
  isempty(names) && return false
  found = false
  look(x) = x isa Symbol ? (x in names && (found = true)) : x isa Expr && foreach(look, x.args)
  look(try Meta.parseall(code) catch; nothing end)
  found
end
