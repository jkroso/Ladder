# A sheet for the panel of an extension
#
# An extension can put a sheet in a panel of its own, as ArchLang.lad does for
# the parameters of a floor plan. It's the sheet of a page, as the panel of a
# SolidCraft design's parameters is: see "the sheet of a SolidCraft design's
# parameters". Each row has a name and its code, and shows what the code comes
# to. The keys work as they do in a page's sheet: Tab goes to the next cell,
# and Return starts a row. Esc, ⌘S and the window's keys go on to the panel
# that holds it, then to the window. So does ⌘Z when nothing was typed in it.
#
# The extension reads its rows, and puts other rows in it, when it likes: as
# SolidCraft's sheet does, when the caret leaves a row, say. `field_row` says
# which row the caret is in.
#
#     s = sheet_field([("width", "4.5m"), ("depth", "3.8m")])
#     field_rows(s)              # the rows, each a name and its code
#     set_field_rows!(s, rows)   # show other rows, which ⌘Z in the sheet doesn't take back
#     field_row(s)               # the row with the caret while the sheet has the keyboard, or 0
#     field_wide(s)              # how wide the sheet must be to show each row whole
#
# The values of a page
#
# `page_values(e)` gives what each name of the page of `e` comes to, as a
# sheet at the end of the page would work it out: the sums of its lines, the
# rows of its sheets, and the names that its blocks give. ArchLang.lad gives a
# plan's parameters the page's values with it.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" px Row width height GrowType Alignment SemanticUI describe window_of focus with_theme handled hittest rect cursor
@use "../blocks/sheet" SHEET Given parts ident work unknown units has_page_use IMPORTS_VERSION
@use "../blocks/calc_async" async_calc calc_slot! calc_run! safe_same
@use "../base" exports...
@use "../files/file_view" exports...
@use "./givers" block_names_ver
@use "./code_names" page_bounds
@use "../blocks/sheet_view" SHEET_X chip_w
@use "../blocks/check_view" CHECK_PAGE_VALUES
@use "../blocks/view_block" SHEET_VALUES

export PanelSheet, sheet_field, field_rows, set_field_rows!, field_row, field_wide, page_values

const SHEET_OPEN = "```" * SHEET   # the line that opens the block of the sheet

"A sheet for the panel of an extension: see \"a sheet for the panel of an extension\""
@def mutable struct PanelSheet <: SemanticUI
  sub::Any = nothing     # the editor of its page, which has the one block of the sheet
  size::px = 14px        # how big its text is
  wide::px = 240px       # how wide it is before it has been drawn
  took::Bool = false     # the editor took the last key, which goes no further: see its `owner_key!`
end

"""
A sheet with the rows `rows`, each a name and its code, with text `size` big.
`given` are the names that its rows can use with their values, as pairs.
"""
sheet_field(rows=Tuple{String,String}[]; size=14px, given=()) = begin
  s = PanelSheet(size=size isa px ? size : px(size))
  buf = Buffer(lines=[SHEET_OPEN; row_lines(rows); "```"])
  buf.caret = buf.anchor = (2, 0)
  s.sub = small_editor(s, buf)
  ties(s.sub).given = Tuple{String,Any}[(String(n), Given(x)) for (n, x) in given]
  s
end

"The lines of the rows `rows`: an empty row when there are none"
row_lines(rows) = isempty(rows) ? [" = "] : ["$n = $c" for (n, c) in rows]

"The rows of the sheet `s`, each a name and its code, with no spaces round them"
field_rows(s::PanelSheet) = (b = s.sub.buf; Tuple{String,String}[strip.(parts(l)) for l in view(b.lines, 2:length(b.lines)-1)])

"""
Show the rows `rows` in the sheet `s`. ⌘Z in the sheet doesn't take them
back. The caret stays in the row with the same name, or else on the same row.
"""
set_field_rows!(s::PanelSheet, rows) = begin
  b = s.sub.buf
  at = b.caret
  name = 1 < at[1] < length(b.lines) ? strip(parts(b.lines[at[1]])[1]) : nothing
  edit!(b, (1, 0), line_end(b, length(b.lines)), join([SHEET_OPEN; row_lines(rows); "```"], '\n'))
  empty!(b.undo)
  empty!(b.redo)
  k = name === nothing || isempty(name) ? nothing : findfirst(r -> r[1] == name, rows)
  i = clamp(k === nothing ? at[1] : k + 1, 2, length(b.lines) - 1)
  b.caret = b.anchor = (i, min(at[2], length(b.lines[i])))
  s
end

"The row of the sheet `s` that the caret is in while the sheet has the keyboard, counted from 1, or else 0"
field_row(s::PanelSheet) = begin
  w = window_of(s)
  (w !== nothing && w.focus === s.sub) || return 0
  s.sub.buf.caret[1] - 1
end

"""
How wide the sheet `s` must be, in px, to show the whole of each row: its
name, its code and what it comes to, as `sheetgrid` lays them out. The
names in its code are chips, which take a little more.
"""
field_wide(s::PanelSheet) = begin
  follow_field!(s)
  sub = s.sub
  size = body(sub).size * 0.86
  ink = Face(SHEET_FONT, SHEET_WEIGHT, size, colours.ink, false)
  rows = field_rows(s)
  name = max(maximum(r -> measure(ink, r[1]), rows, init=0px) + 2px, 3size)
  code = maximum(r -> measure(ink, r[2]), rows, init=0px)
  g = isempty(sub.layout) ? nothing : sub.layout[1].content
  chip = g isa Sheet ? maximum(r -> chip_w(ink, r), g.results, init=0px) : 0px
  num(name + code + chip + 7SHEET_X + 3px)
end

"The window's editor that the sheet `s` is in, or nothing while it's in none"
field_host(s::PanelSheet) = begin
  node = s.parent
  while node !== nothing && !(node isa Editor)
    node = node.parent
  end
  node
end

"The size and the font that the text of a sheet was last laid out at"
@def mutable struct PanelSheetStyle
  key::Union{Nothing,Tuple} = nothing
end

"Give the editor of the sheet `s` the colours and the keys of the page that it's in, and the sheet's size of text"
follow_field!(s::PanelSheet) = begin
  sub = s.sub
  e = field_host(s)
  e === nothing || follow_host!(sub, e)
  sub.wrap = true
  sub.font, sub.look = SANS, :own
  # `sheetgrid` makes a sheet's text 0.86 times as big as the page's
  sub.zoom = num(s.size) / (num(TEXT_SIZE) * 0.86)
  key = (sub.zoom, sub.font)
  style = state_of(sub, PanelSheetStyle)
  style.key == key || (style.key = key; empty!(sub.flows))
  s
end

"""
Keep the sheet `s` a sheet: a key that changed the lines that open and close
its block is taken back, and the caret stays in its rows.
"""
mend!(s::PanelSheet) = begin
  b = s.sub.buf
  whole(b) = (n = length(b.lines); n >= 3 && b.lines[1] == SHEET_OPEN && b.lines[n] == "```" && !any(l -> startswith(lstrip(l), "```"), view(b.lines, 2:n-1)))
  if !whole(b)
    isempty(b.undo) || (undo!(b); pop!(b.redo))
    whole(b) || set_field_rows!(s, [strip.(parts(l)) for l in b.lines if !startswith(lstrip(l), "```")])
  end
  n = length(b.lines)
  inside(p) = p[1] <= 1 ? (2, 0) : p[1] >= n ? line_end(b, n - 1) : p
  b.caret, b.anchor = inside(b.caret), inside(b.anchor)
  s
end

describe(s::PanelSheet) = begin
  sub = s.sub
  follow_field!(s)
  mend!(s)
  w = window_of(s)
  b = sub.buf
  # The selection shows only while the sheet has the keyboard
  (w !== nothing && w.focus === sub) || (b.anchor = b.caret)
  r = rect(s)
  wide = r === nothing ? s.wide : r.width
  layout!(sub, wide)
  tall = isempty(sub.layout) ? s.size * 1.7 : lowest(sub, sub.layout)
  e = field_host(s)
  # The sheet is made in the theme at its usual size, so it's as big as it was laid out
  with_theme(unscaled(component_theme(e === nothing ? 1.0 : e.zoom))) do
    Row(width(grow=GrowType.Grow), height(tall), Alignment.Start, clip_x=true, node!(Document, sub, :document))
  end
end

# A click on the sheet gives it the keyboard, and goes no further: the panel would take the keyboard back. A click on
# the text was the text's, and comes here after. One past the text puts the caret in the nearest row.
onkey(s::PanelSheet, ev::KeyPress{Keys.mouse_left}) = (hittest(ev.window) === s && (focus(s); press!(s.sub, ev.window.mouse)); mend!(s); handled)
cursor(::PanelSheet) = :ibeam
# A key that the editor took goes no further. The panel, and then the page, would take it too, as ⌘Z.
onkey(s::PanelSheet, ::KeyPress) = s.took ? (s.took = false; mend!(s); handled) : nothing
focus(s::PanelSheet) = focus(s.sub)

"The commands of a page that a sheet in a panel has no use for: they go on to the panel, the page and the window"
const NOT_IN_SHEET_FIELD = (:commands, :find, :find_next, :find_last, :plain, :slides, :forward, :bold, :italic, :add_comment)

owner_key!(s::PanelSheet, e, w, K, command, select) = begin
  done = sheet_field_key(s, e, w, K, command)
  s.took = done === :text
  done
end

"""
What a key does in the sheet `s` of a panel, before its editor does what it
does with a key: `handled`, nothing when the key goes on to the panel, then the
page and the window, or :text when the editor does what it does with the key.
See "a sheet for the panel of an extension".
"""
sheet_field_key(s::PanelSheet, e, w, K, command) = begin
  K == Keys.escape && unmodified(w) && return nothing
  b = e.buf
  # ⌘A selects the rows, and not the lines of the block round them
  command in (:select_all, :select_more) && ((b.anchor, b.caret) = ((2, 0), line_end(b, length(b.lines) - 1)); touch!(e); return handled)
  command === nothing && return :text
  # ⌘Z goes on when the sheet has nothing of its own to take back
  command in (:undo, :redo) && isempty(command == :undo ? b.undo : b.redo) && return nothing
  command_kind(command) == :window || command in NOT_IN_SHEET_FIELD ? nothing : :text
end

# --- the values of a page --------------------------------------------------------------------------

"""
What each name that the page of `e` gives comes to, by the name that Julia
knows it by: "Living width" is living_width. It's worked out as a sheet at
the end of the page would work it out, from the sums of its lines, the rows
of its sheets and the names that its blocks give. A name that went wrong is
left out.

So is a name of `besides`, and a name whose code uses one of them, or uses a
name that does. Those are the second thing it gives. A plan gives the page its
numbers by its name, and a value that uses them can't be one of its parameters.
"""
has_ident_part(words::AbstractString, t::AbstractString) = begin
  isempty(t) && return true
  n = ncodeunits(words)
  at = firstindex(words)
  while at <= n
    r = findnext(t, words, at)
    r === nothing && return false
    lo, hi = first(r), last(r)
    ok_lo = lo == 1 || codeunit(words, lo - 1) == UInt8('_')
    next_b = nextind(words, hi)
    ok_hi = next_b > n || codeunit(words, next_b) == UInt8('_')
    ok_lo && ok_hi && return true
    at = nextind(words, lo)
  end
  false
end

"Evaluate `rows` into a Dict of `ident => value`, omitting failed rows."
eval_rows_dict(rows) = begin
  results, named = work(rows; format=false)
  values = Dict{String,Any}(id => x for (id, x) in named)
  for ((n, _), r) in zip(rows, results)
    r.failed && delete!(values, ident(n))
  end
  values
end

"""
The names, as `ident` gives them, that the code `c` of a sum, a row or a block
uses. A field name isn't one: `bom` in `x.bom`, in `(bom = rows,)` or in
`f(bom = rows)` is no value of the page. A circuit's value has a field `bom`,
and a page that makes its own `bom` from it must still get the circuit's value.
Code that Julia can't read, like a row that uses `Living width`, gives nothing:
its words are found in its text instead.
"""
code_uses(c::AbstractString) = begin
  ex = try Meta.parse(c) catch; return nothing end
  ex isa Expr && ex.head in (:error, :incomplete) && return nothing
  used = Set{String}()
  key(a) = a isa Expr && a.head in (:(=), :kw) && a.args[1] isa Symbol
  walk(x) =
    x isa Symbol ? (id = ident(String(x)); isempty(id) || push!(used, id)) :
    !(x isa Expr) ? nothing :
    x.head === :kw ? walk(x.args[2]) :
    x.head in (:tuple, :parameters) ? foreach(a -> key(a) ? walk(a.args[2]) : walk(a), x.args) :
    foreach(walk, x.args)
  walk(ex)
  used
end

"Names in `codes` that are in `apart` or transitively reference any name in `apart`, content-keyed by `codes`."
page_tied(e, codes, apart::Set{String}) = begin
  isempty(apart) && return Set{String}()
  slot = (:page_tied, apart)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == codes && return hit[2]::Set{String}
  tied = copy(apart)
  uses = Dict{String,Any}(c => code_uses(c) for (_, c) in codes)
  grew = true
  while grew
    grew = false
    for (n, c) in codes
      id = ident(n)
      (isempty(id) || id in tied) && continue
      used = uses[c]
      words = used === nothing ? ident(c) : ""
      any(t -> used === nothing ? has_ident_part(words, t) : t in used, tied) || continue
      push!(tied, id)
      grew = true
    end
  end
  e.flows[slot] = (codes, tied)
  tied
end

"Evaluate `rows` under a single-slot cache in `e.flows` and a coalesced background worker when async."
eval_page_rows(e, flow_slot, calc_key, rows) = begin
  imp = has_page_use(rows) ? IMPORTS_VERSION[] : 0
  hit = get(e.flows, flow_slot, nothing)
  if hit isa Tuple && length(hit) == 3 && hit[3] == imp && safe_same(hit[1], rows)
    return (hit[2]::Dict{String,Any}, true)
  end
  if !async_calc(e) || sandboxed(e.buf.path)
    vals = sheet_work(() -> eval_rows_dict(rows), e)
    e.flows[flow_slot] = (rows, vals, imp)
    return (vals, true)
  end
  cslot = calc_slot!(e, calc_key)
  snap = copy(rows)
  vals, fresh = calc_run!(cslot, (snap, imp), () -> eval_rows_dict(snap), e; fallback=() -> Dict{String,Any}())
  fresh && (e.flows[flow_slot] = (rows, vals, imp))
  (vals::Dict{String,Any}, fresh)
end

page_values(e; besides=()) = begin
  b = e.buf
  apart = Set{String}(ident(String(n)) for n in besides)
  given = sheet_given(e, typemax(Int))
  codes = given_and_sums(e, typemax(Int), true)[1]
  tied = page_tied(e, codes, apart)
  umod = units()
  can_share = isempty(tied) || (!any(r -> unknown(r[2]) !== nothing, given) &&
                                !any(t -> isdefined(umod, Symbol(t)) || isdefined(Base, Symbol(t)), tied))
  if can_share
    base_vals, _ = eval_page_rows(e, (:base_page_values, b.path), (:page_values_calc, b.path), given)
    isempty(tied) && return (base_vals, Set{String}())
    sub_slot = (:page_values_sub, b.path, apart)
    sub_hit = get(e.flows, sub_slot, nothing)
    if sub_hit isa Tuple && sub_hit[1] === base_vals && sub_hit[2] == tied
      return (sub_hit[3]::Dict{String,Any}, sub_hit[4]::Set{String})
    end
    filtered = Dict{String,Any}(k => v for (k, v) in base_vals if !(k in tied))
    extra = setdiff(tied, apart)
    e.flows[sub_slot] = (base_vals, tied, filtered, extra)
    return (filtered, extra)
  end
  rows = Tuple{String,Any}[(n, x) for (n, x) in given if !(ident(n) in tied)]
  vals, _ = eval_page_rows(e, (:page_values_special, b.path, apart), (:page_values_calc, b.path, apart), rows)
  (vals, setdiff(tied, apart))
end

"Reactive page values together with top-level symbols defined by explicit `julia` code blocks on `e`."
check_page_context(e) = begin
  vals = page_values(e)[1]
  b = e.buf
  code_syms = get!(e.flows, (:check_code_syms, b.path, b.version)) do
    Set{Symbol}(Symbol(m.name) for m in page_bounds(e)
                if m.span === nothing && 1 <= m.at[1] <= length(b.lines) && !occursin(r"^\s*(@use|using|import)\b", b.lines[m.at[1]]))
  end
  (vals, code_syms)
end

__init__() = (CHECK_PAGE_VALUES[] = check_page_context; SHEET_VALUES[] = page_values; nothing)
CHECK_PAGE_VALUES[] = check_page_context
SHEET_VALUES[] = page_values
