# Where the value of a name comes from, and the names that one part of the page has from another

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of focus ui hide_tooltip! redraw_in!
@use "../markdown" Kind
@use "../blocks/sheet" SHEET Given NO_VALUE ident sheetcells parts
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
@use "./page_gave" own_value sheet_names
@use "../blocks/sleep" given_names given_version

export NO_GIVERS, block_givers!, block_names_ver, cmd_words, follows, giver, giver_at, givers, go_to_giver!,
       mark_clickable, name_givers, named_sums, place_span, sum_names, value_name,
       value_name_at, CmdCard, cmd_card, GAVE, forget_gone!, uses_any,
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
  for m in eachmatch(INLINE_CODE, line)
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
  for m in eachmatch(INLINE_CODE, text)
    code = String(m[1])
    name = sum_name(code)
    name === nothing && continue
    # The name has no =, so the first = is the one after it
    push!(out, (replace(String(name), '_' => ' '), String(strip(code[nextind(code, findfirst('=', code)):end])), code, length(text, 1, m.offset) + 1))
  end
  out
end

# The name that the code of each sum gives, by the code. A key pressed on a page asks for the name of each of its sums
# more than once, and Julia takes longer to read their code than all else that the key does to the page's run.
const SUM_NAMES = Dict{String,Union{Nothing,Symbol}}()
const SUM_NAMES_LOCK = ReentrantLock()

"The name that the code of a sum gives, like `:farm` for `farm = 2GW`, or nothing"
sum_name(code::AbstractString) = lock(SUM_NAMES_LOCK) do
  length(SUM_NAMES) >= 4096 && empty!(SUM_NAMES)
  get!(() -> read_sum_name(code), SUM_NAMES, String(code))
end

read_sum_name(code::AbstractString) = begin
  ex = try Meta.parse(code, raise=false) catch; nothing end
  ex isa Expr && ex.head == :(=) && length(ex.args) == 2 && ex.args[1] isa Symbol ? ex.args[1] : nothing
end

"What a sum's code gives its name, as text: `2GW` for `farm = 2GW`"
given_text(code::AbstractString) = (eq = findfirst('=', code); eq === nothing ? "" : String(strip(code[nextind(code, eq):end])))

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
        for m in eachmatch(INLINE_CODE, line)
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
How far down `given_and_sums` has read a page, and what it found. Each sheet of
a page asks for the names over it, so each goes on from where the one before it
stopped, and the page is read once for all of them.
"""
mutable struct GivenScan
  line::Int                                # the next line to read
  counts::Dict{String,Int}                 # how many blocks of each language are over that line
  out::Vector{Tuple{String,String}}        # each name so far, with the expression for its value
  ends::Vector{Int}                        # the last line of the part that gives each of them
  spots::Vector{Tuple{Int,String,Int}}     # for each name that a sum gives, its place in `out`, the sum's code and its ordinal
end
GivenScan() = GivenScan(1, Dict{String,Int}(), Tuple{String,String}[], Int[], Tuple{Int,String,Int}[])

"Read the page of `e` on from where `s` stopped, down to the parts that are all over line `upto`"
scan_given!(s::GivenScan, e, upto::Int, sums::Bool) = begin
  b = e.buf
  ks = kinds(b)
  while s.line <= length(ks) && s.line < upto
    i = s.line
    k = ks[i]
    t = i
    if k.kind == Kind.fence && k.level == 0
      t = codeblock(b, i)[2]
      if t > i && ks[t].kind == Kind.fence && ks[t].level == 1
        t < upto || break
        if haskey(BLOCKS, k.lang)
          n = get(s.counts, k.lang, 0) + 1
          T = BLOCKS[k.lang]
          lines = b.lines[i+1:t-1]
          v = given_version(e, k.lang, T, n)
          got = v == UInt(0) ? get!(() -> in_latest(block_names, T, e, lines, n), e.flows, (:block_names, k.lang, lines)) : versioned_names(e, k.lang, T, lines, n, v)
          s.counts[k.lang] = n
          append!(s.out, got)
          append!(s.ends, fill(t, length(got)))
        end
      else
        t = i
      end
    elseif sums && !(k.kind in (Kind.fence, Kind.code)) && occursin(INLINE, @inbounds(b.lines[i]))
      for (name, expr, code, col) in get!(() -> named_sums(b.lines[i]), e.flows, (:named_sums, b.lines[i]))
        push!(s.out, (name, expr))
        push!(s.ends, i)
        push!(s.spots, (length(s.out), code, ordinal(e, i, col, code)))
      end
    end
    s.line = t + 1
  end
  s
end

"""
`page_given`, and where each name that a sum gives is: its place in that
list, and the code and the ordinal that `made` keeps the sum by.
"""
given_and_sums(e, upto::Int, sums::Bool) = begin
  b = e.buf
  now = (b.version, block_names_ver(e))
  slot = (:given_sums, b.path, upto, sums)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == now && return hit[2]
  read = (:given_scan, b.path, sums)
  had = get(e.flows, read, nothing)
  scan = had isa Tuple && had[1] == now ? had[2]::GivenScan : GivenScan()
  e.flows[read] = (now, scan)
  isempty(block_instances(e)) && !(sums && !isempty(inline_lines(e, b))) || scan_given!(scan, e, upto, sums)
  k = searchsortedlast(scan.ends, upto - 1)
  res = (scan.out[1:k], scan.spots[1:searchsortedlast(scan.spots, k, by=first)])
  e.flows[slot] = (now, res)
  res
end

"""
What the sheet whose block opens on line `upto` has from the parts of the
page over it: each name with its value as a `Given`, as the page's run worked
it out, so nothing runs again for a sheet that reads it. A name whose part
went wrong, or hasn't run yet, has `NO_VALUE`. A row over a range gives its
expression, as `hand_down` says.

A sheet that's on no page has the names that the part that shows it gives:
the sheet of a SolidCraft design's parameters has the design's.
"""
sheet_given(e, upto::Int) = begin
  outside = ties(e).given
  outside === nothing || return outside
  page_runs(e) || return Tuple{String,Any}[]
  gave = page_gave(e)
  slot, ver = (:sheet_given, e.buf.path, upto), (e.buf.version, sums_run[], block_names_ver(e), CODE_RUNS[])
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == ver && return hit[2]
  # What the page's `julia` code made comes first, so that a sum or a row over the sheet with the same name takes the name
  out = [code_given(e, made_workspace(e)); sheet_names(gave, upto - 1)]
  have = Set{String}(ident(name) for (name, _) in out)
  for (name, _) in page_given(e, upto; sums=true)
    ident(name) in have || push!(out, (name, NO_VALUE))
  end
  e.flows[slot] = (ver, out)
  out
end

"True when the block of code on line `i` of the page of `e` runs in the page's run, as a `result` block does, and not with ⌘Return"
runs_itself(e, i::Int) = (T = get(BLOCKS, kinds(e.buf)[i].lang, nothing); T !== nothing && in_latest(block_gives_itself, T))

"The names, with where each is, that the code of the page of `e` that runs with ⌘Return makes"
own_bounds(e) = [x for x in page_bounds(e) if x.span === nothing && !startswith(x.name, '@') && !runs_itself(e, x.at[1])]

"Those names, as symbols"
own_code_names(e::Editor) = begin
  slot = (:own_code_names, e.buf.path)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == e.buf.version && return hit[2]::Set{Symbol}
  out = Set{Symbol}(Symbol(x.name) for x in own_bounds(e))
  e.flows[slot] = (e.buf.version, out)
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
  for x in own_bounds(e)
    s = Symbol(x.name)
    (s in seen || s in apart) && continue
    push!(seen, s)
    # The value that the code gave, and not one that a sum with the same name has put in its place
    value = own_value(m, s)
    value === nothing || push!(out, (x.name, Given(something(value))))
  end
  out
end
code_given(e, ::Nothing, apart=()) = Tuple{String,Any}[]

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
window showed the page counts too. The page's run takes each name that went
out of the page's module: see `gone_names!` in code/page_run.jl.
"""
forget_gone!(e, before) = begin
  gave = Set{Symbol}(Symbol(n) for n in keys(name_givers(e)))
  path = e.buf.path
  foreign(path) && return (gave, Set{Symbol}())
  if !isempty(path)
    key = page_key(path)
    before = something(before, get(GAVE, key, gave))
    GAVE[key] = gave
  end
  (gave, before === nothing ? Set{Symbol}() : setdiff(before, gave))
end

"True when the code `code`, of one line or more, uses one of the names `names`"
uses_any(code::AbstractString, names) = begin
  isempty(names) && return false
  found = false
  look(x) = x isa Symbol ? (x in names && (found = true)) : x isa Expr && foreach(look, x.args)
  look(try Meta.parseall(code) catch; nothing end)
  found
end
