# A fenced code block that Ladder shows as something of its own, like a chart
# or a map, is a type that `BLOCKS` names by the block's language. This file has
# the functions that the page asks of a block, with what each does when a type
# doesn't say. A block's own file gives its type the methods that differ.
#
#     BLOCKS[ASK] = AskView        # the block of the language `ask`
#     block_name(::Type{AskView}) = "Question"

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe focus handled draw ui rect show_tooltip! hide_tooltip! ishovered cursor Icon click_starts! click_ends! paint_key
@use "../paths" inside_path relative
@use "../html" html
@use "../shared" StagedSyncDict in_latest
@use "../markdown" Kind words
@use "./sheet" parts
@use "./calc_async" CALC_GEN CalcSlot
@use Colors: RGBA
@use "../host" editor scrub_deferring
@use "../folder_page" own! node!
@use "../look" exports...
@use "../flow" exports...
@use "../buffer" exports...
@use "../editor_type" exports...
@use "../faces" exports...
@use "../rich" exports...

export act!, keyboard_part, reread!, BlockKind, BLOCKS, block_name, block_icon, block_make, block_insert,
       block_is_code, block_julia, block_safe, block_outline_inside, block_outline, block_table_kind, block_tables!,
       block_names, block_names_version, block_names_whole, block_waits, block_follow!, block_takes, block_take!, block_will_give, block_gives_itself, block_job, block_came!, block_places, block_lines, block_view, prepare_block!, measure_block!, block_item,
       block_layout, block_place, block_registry, view_lines, block_html, write_block!, block_tick!, before_save!, blocks_tick!,
       block_close!, evict_blocks!, close_blocks!, block_costly, block_reads, block_files, block_ready, block_loading, blocks_loading, block_state, block_state!, block_deferred, sleeping_item, forget_sleepers!,
       block_part!, part!, BlockButton, PlanButton, block_button!, CornerButton, corner_button!, corner_buttons, corner_room, block_look, block_bar, block_note,
       BLOCK_ROUND, block_file, inner_round, css_colour, can_fill, filling, fillable_registry, unfill!, full_block, before_fill!, fill_focus, full!, named,
       LAYOUT_AT, WIDE_ROOM, block_widens_itself

# Each kind of block decides these for its own parts, so this file only names them.

"Do what the button `action` of the block `v` says, in the window `w`"
function act! end

"""
The buttons that the block `v` has beside its top right corner while the mouse
is over it, each a `CornerButton` that it keeps, like the button of a contact
block that adds a contact. They're under the button that lets the block be
wider than the text, when it has that one. A block that shows a part that can
fill the window, like a video, has them under that part's buttons, in the
same column. See page/corner_buttons.jl.
"""
function corner_buttons end
corner_buttons(_) = ()

"""
The room of the block `v` that its buttons go beside, from `r`, the room that
the page gives it, as its left, top, width and height. It's `r`, unless the
block draws out from its room, like the line round a part of another page.
"""
function corner_room end
corner_room(_, r) = r

"The part of the block `v` that takes the keys, while the block fills the window"
function keyboard_part end

"Read the block `v` again from its lines `lines`, when they changed"
function reread! end

# --- blocks ------------------------------------------------------------------------------
#
# Every built-in fenced code block that Ladder shows as something of its own is
# a type (its view type, or a tag type for stateless/grid blocks), mapped from
# its fence language in `BLOCKS`. Behaviour is defined by methods on that type
# (and on view instances), matching Ladder's folder dispatch (`AbstractDirectory`):
# `block_name`, `block_icon`, `block_insert`, `block_is_whole`, `block_is_code`,
# `block_safe`, `block_outline`, `block_layout`, `block_html`,
# `block_tables!`, `block_table_kind`, `block_names`, `block_places`, `reread!`,
# `block_tick!`, `before_save!`, `full!`.
#
# A view-backed block has these fields: `n`, its place among the page's blocks
# in its language, `first` and `last`, the lines of its block, `lines`, the lines
# that it was last read from, and `parts`, its buttons and the rest that's kept
# between frames. `reread!(view, lines)` reads it again.

"Adapter for extensions that register a block as `BLOCKS[lang] = BlockKind(name, icon, view, html)`"
struct BlockKind
  name::String   # what the sidebar calls it
  icon::String   # and the icon beside that name
  view::Any      # the type or constructor of its view
  html::Any      # `html(e, view)` is the block as HTML, or nothing to show its lines
end

"The languages whose blocks show as a component or built-in view, mapped to their block type"
const BLOCKS = StagedSyncDict{String,Any}()

# --- block dispatch protocol (defaults; each block type overrides only where it differs) ---

block_name(T::Type) = string(nameof(T))
block_name(k::BlockKind) = k.name

block_icon(T::Type) = "puzzle"
block_icon(k::BlockKind) = k.icon

block_make(T::Type, n::Int) = T(n=n)
block_make(k::BlockKind, n::Int) = k.view(n=n)

"The Insert menu entry `(menu_name, lines, caret)` for a block type, or nothing"
block_insert(T) = nothing
block_insert(lang::AbstractString) = in_latest(block_insert, BLOCKS[lang])

"True when the closed block of type `T` with body `code` is stepped over as a whole unit by the caret"
block_is_whole(T, code::AbstractString) = true
block_is_whole(b::Buffer, lang::AbstractString, s::Int, t::Int) =
  haskey(BLOCKS, lang) && in_latest(block_is_whole, BLOCKS[lang], join(b.lines[s+1:t-1], "\n"))

"True when the block's lines are Julia code that participates in name completion"
block_is_code(T) = false

"""
The lines `lines` of a block of type `T`, as Julia code that runs where it is,
or nothing when they aren't such code. While the page shows the lines of such
a block, they're Julia code as the lines of a `julia` block are: ⌘Return runs
a piece and shows what it comes to. A line that's no code, like a line of
settings, is left empty, so each line keeps its number.
"""
block_julia(T, lines) = nothing

"True when the block is shown on foreign pages without trust"
block_safe(T) = false

"True when clicking the block's sidebar outline entry puts the caret inside (`i + 1`) instead of after (`close + 1`)"
block_outline_inside(T) = false

"The sidebar outline entry for a block of type `T` opening at line `i` and closing at `close`, or nothing"
block_outline(T, lines::Vector{String}, i::Int, close::Int) =
  Entry(i, 7, in_latest(block_name, T), in_latest(block_icon, T), min((in_latest(block_outline_inside, T) ? i : close) + 1, length(lines)))

"What a form/source calls a table contributed by a block of type `T`"
block_table_kind(T) = "block"

"Contribute any table(s) from a closed block of type `T` (lines `i`..`t`) to `out` as `(first=i, last=t, under=..., rows=..., headed=true, ranged=false)` (`headed` and `ranged` default to `true` and `false`)"
block_tables!(T, e, i::Int, t::Int, under::AbstractString, out) = nothing

"Named values contributed by a block of type `T` for sheets and inline sums"
block_names(T, lines) = Tuple{String,String}[]

"Named values contributed by the `n`th block of type `T` on the page `e` (defaults to `block_names(T, lines)`)"
block_names(T, e, lines, n::Int) = in_latest(block_names, T, lines)

"Version of dynamic values contributed by the `n`th block of type `T` on `e` (0 for static blocks)"
block_names_version(T, e, n::Int) = UInt(0)

"Extensions say here that their blocks give names to sheets over them too. No block does since 28 Dec 2026: a name goes only to the parts under the one that gives it."
block_names_whole(T) = false

# A page runs from the top down: see code/page_run.jl. A block that takes long to
# make what it gives the page, like a SolidCraft design or a 3D print's slice,
# says so with these. The steps under it that use what it gives wait for it.

"True while the `n`th block of type `T` on the page `e` still works on what it gives the page"
block_waits(T, e, n::Int) = false

"Let the `n`th block of type `T` on `e` go on with its work while the window doesn't draw it"
block_follow!(T, e, n::Int) = nothing

"The names of the page, as Julia knows them, that the `n`th block of type `T` on `e` takes, like a design's parameters"
block_takes(T, e, n::Int) = String[]

"Give the `n`th block of type `T` on `e` the values that the page has over it, by their names, in SI units"
block_take!(T, e, n::Int, values) = nothing

"The names, as Julia knows them, that the `n`th block of type `T` on `e` gives once it's done, or nothing when they're the ones that `block_names` gives now"
block_will_give(T, e, n::Int) = nothing

"True when a block of type `T` has code of its own, which the page's run runs as it runs a sum, as a `result` block has: see `block_job`"
block_gives_itself(T) = false

"""
What the code of the `n`th block of type `T` on `e` has to do now, with the
names over it and their values, by the names that Julia knows them by. It's
nothing for a block with no code. `run` runs the code, on the worker thread,
and gives true with what it came to, or false with what went wrong, and then
the names that it gave a value before that. `gives` has
the names that each run of the code gives a value in the page's module, and
`stays` the ones that it makes only once, like a function. A block that ran
with these values already needs no run: it has only `gave`, the `Gave` that
`block_came!` got then.
"""
block_job(T, e, n::Int, names) = nothing

"Tell the `n`th block of type `T` on `e` what its code came to, with the `Gave` that it gave the page. It can be on its way to run again."
block_came!(T, e, n::Int, ok::Bool, value, gave) = nothing

# A block that costs a lot to start, like a board that tscircuit compiles or a
# design that SolidCraft opens, sleeps behind a picture of itself when its page
# opens, and starts when it's used: see blocks/sleep.jl. Its view says so with
# these.

"True when the view `v` of a block costs a lot to start, so that its page shows a picture of it until it's used"
block_costly(v) = false

"""
The names of the page, as Julia knows them, that the view `v` reads by itself,
as a board reads its parameters. A sleeping block wakes when one of them, or
one of the names that `block_takes` says, gets another value.
"""
block_reads(v) = String[]

"The whole paths of the files that what the view `v` shows comes from. A sleeping block wakes when one of them changes."
block_files(v) = (f = block_file(v); isempty(f) ? String[] : String[f])

"True when the view `v` shows what it's made to show, as a board does once its 3D model has loaded, so its picture can go"
block_ready(v) = true

"True while block view `v` is actively loading or running background work."
block_loading(v) = false

"True while any registered block view on the active page of `e` is actively loading."
blocks_loading(e) = blocks_loading(e, get(e.nodes, :block_registry, nothing))

# Dispatch once on the registry stored in e.nodes. Its concrete element
# type lets both frame loops read the tuples without boxing every entry.
blocks_loading(e, reg) = begin
  reg === nothing && return false
  path = e.buf.path
  for (_, bpath, node) in reg
    bpath == path || continue
    in_latest(block_loading, node) && return true
  end
  false
end

"""
How the view `v` is seen, that its block's lines don't say: where its camera
is, which side of a board shows. A Dict of numbers, strings, true and false,
and lists of them, as JSON keeps them, or nothing. A sleeping block keeps it
with its picture, so that the view it wakes to looks as its picture does.
"""
block_state(v) = nothing

"""
Give the view `v`, made as its page opened, the `state` that `block_state`
gave last time. True when it took it, and false when it can't yet, so that
Ladder gives it again in the next frame.
"""
block_state!(v, state) = true

"""
What the page shows in the place of the `n`th block in `lang`, from line `i`
to line `t`, while the block sleeps or wakes: a `Live`, a function that takes
the block's own `Live` and gives what shows, or nothing for the block's own
view. See blocks/sleep.jl.
"""
sleeping_item(e, lang, i, t, n) = nothing

"Forget what the sleeping blocks of the page at `path` show, as its tab closes"
forget_sleepers!(e, path) = nothing

"Map places contributed by a block of type `T`"
block_places(T, lines) = @NamedTuple{name::String, place::String, line::Int}[]

"The first and the last line of the `n`th code block of `b` in the language `lang`, or nothing"
block_lines(b::Buffer, lang::String, n::Int) = begin
  ks = kinds(b)
  seen = 0
  for i in eachindex(ks)
    (ks[i].kind == Kind.fence && ks[i].level == 0 && ks[i].lang == lang) || continue
    (seen += 1) == n || continue
    t = codeblock(b, i)[2]
    return t > i && ks[t].kind == Kind.fence && ks[t].level == 1 ? (i, t) : nothing
  end
  nothing
end

# Current layout cursor `(top, vis_from, vis_to)` set by `page_layout.jl` so offscreen blocks can reuse cached heights.
const LAYOUT_AT = Ref{Tuple{px,px,px}}((0px, px(-1e9), px(1e9)))

# The room that the block being laid out may take at the sides of the page's text, set by `page_layout.jl`. It's
# more than the text's width only for a wide block outside the page's columns: see `widened`.
const WIDE_ROOM = Ref{px}(0px)

"""
True when a wide block of type `T`, as `widened` finds it, lays itself out
in the room beside the page's text, which `WIDE_ROOM` holds. Other blocks are
made while the text is as wide as that room: see `widen_part`.
"""
block_widens_itself(T) = false

"The views of the blocks that `blocks_tick!` goes through in each frame, each with its language and the path of its page"
block_registry(e) = get!(() -> Tuple{String,String,Any}[], e.nodes, :block_registry)::Vector{Tuple{String,String,Any}}
fillable_registry(e) = get!(() -> Tuple{String,Any}[], e.nodes, :fillable_registry)::Vector{Tuple{String,Any}}

"The first and the last line of the block of the page of `e` that `v` is the view of, or nothing when the page has no such block now"
view_lines(e, v) = begin
  list = block_registry(e)
  k = findfirst(x -> x[3] === v && x[2] == e.buf.path, list)
  k === nothing ? nothing : block_lines(e.buf, list[k][1], v.n)
end

"The view of the `n`th block of the page that shows in the language `lang`"
block_view(e, lang, n) = begin
  key = (:block, lang, e.buf.path, n)
  v = get(e.nodes, key, nothing)
  if v === nothing
    v = in_latest(block_make, BLOCKS[lang], n)
    e.nodes[key] = v
    push!(block_registry(e), (String(lang), e.buf.path, v))
    in_latest(can_fill, v) && push!(fillable_registry(e), (e.buf.path, v))
  end
  own!(node!(Document, e, :document), v)
  v
end

"Prepare a block view `v` after `reread!` and before measuring its height in `block_item`"
prepare_block!(e, v) = v

"True when `v.lines` already matches `lines[from:to]` by string pointer identity"
same_block_lines(v, lines::Vector{String}, from::Int, to::Int) = begin
  hasfield(typeof(v), :lines) || return false
  vl = getfield(v, :lines)
  vl isa Vector{String} || return false
  len = to - from + 1
  length(vl) == len || return false
  @inbounds for k in 1:len
    pointer(vl[k]) == pointer(lines[from + k - 1]) || return false
  end
  true
end

"True when block view `v` is currently showing a deferred loading placeholder whose height must not be cached."
block_deferred(v) = false

"Measure the height of a block view `v` for page layout"
measure_block!(e, v) = begin
  top_y, vis_from, vis_to = LAYOUT_AT[]
  cg = CALC_GEN[]
  if hosted(e) === nothing && !in_latest(block_deferred, v)
    cached = get(e.flows, (:block_h, v), nothing)
    if cached !== nothing && cached[2] == e.width && cached[3] == e.zoom && cached[4] == theme_shown(e) &&
       cached[5] == e.look && cached[6] == table_reads[] && cached[7] == cg &&
       (scrub_deferring(e) || top_y + cached[1] < vis_from || top_y > vis_to)
      return cached[1]::px
    end
  end
  concrete = in_latest(describe, Column(fixed(e.width), Alignment.Start, in_latest(geometry, v)), (e.width, 9999px))
  h = concrete.height
  in_latest(can_fill, v) && (v.tall = h)
  if in_latest(block_deferred, v)
    delete!(e.flows, (:block_h, v))
  else
    e.flows[(:block_h, v)] = (h, e.width, e.zoom, theme_shown(e), e.look, table_reads[], cg)
  end
  h
end

"What the block in the language `lang` from line `i` to line `t` shows. `n` is its place among the page's blocks in that language."
block_item(e, lang, i, t, n) = begin
  asleep = in_latest(sleeping_item, e, lang, i, t, n)
  asleep isa Live && return asleep
  v = block_view(e, lang, n)
  v.first, v.last = i, t
  if !same_block_lines(v, e.buf.lines, i + 1, t - 1)
    delete!(e.flows, (:block_h, v))
    in_latest(reread!, v, e.buf.lines[i+1:t-1])
  end
  in_latest(prepare_block!, e, v)
  # A block that fills the window is drawn over the page, and its room in the page stays empty
  filling(v) && return Live(Box(width(grow=grow), height(v.tall)), v.tall + 2LIVE_GAP)
  live = Live(v, measure_block!(e, v) + 2LIVE_GAP)
  # A block that wakes shows its picture over its view, until the view is ready
  asleep === nothing ? live : asleep(live)
end

"Lay out the block of type `T` in `lang` opening on line `i` (the `n`th in `lang` on the page). Returns `(last_line, content)` or nothing."
block_layout(T, e, lang::AbstractString, i::Int, n::Int) = begin
  b = e.buf
  ks = kinds(b)
  t = codeblock(b, i)[2]
  (!incode(b, i) && t > i && ks[t].kind == Kind.fence && ks[t].level == 1) || return nothing
  (t, block_item(e, lang, i, t, n))
end

"The place of the block that opens on line `s` among the blocks of `b` in the language `lang`"
block_place(b::Buffer, lang, s) = count(i -> (k = kinds(b)[i]; k.kind == Kind.fence && k.level == 0 && k.lang == lang), 1:s)

"A view-backed block as HTML, or nothing to show its lines"
block_html(e, v) = nothing

"""
The whole path of the file that the block `v` shows, or "" when what it shows
is all in its own lines, as for most blocks. While the window shows what
changed since the last commit, a block of a file that has a change is marked,
as its lines are the same as before: see `block_change`.
"""
block_file(v) = ""

"The closed block of type `T` in `lang` from line `s` to line `t` as HTML, or nothing to show its lines"
block_html(T, e, lang::AbstractString, s::Int, t::Int) = begin
  v = block_view(e, lang, block_place(e.buf, lang, s))
  v.first, v.last = s, t
  in_latest(reread!, v, e.buf.lines[s+1:t-1])
  in_latest(block_html, e, v)
end
block_html(k::BlockKind, e, lang::AbstractString, s::Int, t::Int) = begin
  k.html === nothing && return nothing
  v = block_view(e, lang, block_place(e.buf, lang, s))
  v.first, v.last = s, t
  in_latest(reread!, v, e.buf.lines[s+1:t-1])
  in_latest(k.html, e, v)
end

"The block in the language `lang` that opens on line `s`, as HTML, or nothing to show its lines"
block_html(e, lang::AbstractString, s::Int, t::Int) = begin
  haskey(BLOCKS, lang) || return nothing
  ks = kinds(e.buf)
  t > s && ks[t].kind == Kind.fence && ks[t].level == 1 || return nothing
  in_latest(block_html, BLOCKS[lang], e, lang, s, t)
end

"""
Write `new` as the lines of the block of `v`, a view in the language `lang`.
The caret stays where it was in the text, and ⌘Z takes the change back. With
`typing`, changes that come one soon after another are taken back together.
"""
write_block!(v, lang, new::Vector{String}; typing=false, reread::Bool=true) = begin
  e = editor(v)
  b = e.buf
  readonly(b) && return v
  span = block_lines(b, lang, v.n)
  span === nothing && return v
  i, t = span
  v.first, v.last = i, t
  old = b.lines[i+1:t-1]
  new == old && return (reread ? in_latest(reread!, v, new) : (v.lines = new; v))
  caret, anchor = b.caret, b.anchor
  edit!(b, line_end(b, i), line_end(b, t - 1), isempty(new) ? "" : "\n" * join(new, "\n"); typing)
  by = length(new) - length(old)
  moved(p) = p[1] >= t ? (p[1] + by, p[2]) : p[1] > i ? (i, 0) : p
  b.caret, b.anchor = moved(caret), moved(anchor)
  v.last += by
  reread ? in_latest(reread!, v, new) : (v.lines = new; v)
end

"Release native resources held by a block view when its tab or window closes"
block_close!(v) = nothing

"Release and remove all cached block views belonging to closed page `path`"
evict_blocks!(e, path::AbstractString) = begin
  reg = get(e.nodes, :block_registry, nothing)
  if reg !== nothing
    dead_slots = Base.IdSet{Any}()
    for (lang, bpath, node) in reg
      bpath == path || continue
      try in_latest(block_close!, node) catch end
      delete!(e.nodes, (:block, lang, path, node.n))
      delete!(e.flows, (:block_h, node))
      for skey in ((:find_async, objectid(node)), (:gallery_async, objectid(node)))
        sv = pop!(e.nodes, skey, nothing)
        sv isa CalcSlot && push!(dead_slots, sv)
      end
    end
    if !isempty(dead_slots)
      slots = get(e.nodes, :calc_slots, nothing)
      slots isa Vector && filter!(s -> !(s in dead_slots), slots)
    end
    filter!(x -> x[2] != path, reg)
  end
  in_latest(forget_sleepers!, e, path)
  freg = get(e.nodes, :fillable_registry, nothing)
  freg === nothing || filter!(x -> x[1] != path, freg)
  nothing
end

"Release native resources held by all block views in window `e` on window close"
close_blocks!(e) = begin
  reg = get(e.nodes, :block_registry, nothing)
  reg === nothing && return nothing
  for (_, _, node) in reg
    try in_latest(block_close!, node) catch end
  end
  empty!(reg)
  freg = get(e.nodes, :fillable_registry, nothing)
  freg === nothing || empty!(freg)
  nothing
end

"What happens to a block's view in each frame, before the page is laid out. Most kinds of block need nothing."
block_tick!(v) = v

"What a block's view does right before its page is saved. Most kinds of block need nothing."
before_save!(v) = v

"Do what each block of the page that shows needs in this frame"
blocks_tick!(e) = blocks_tick!(e, get(e.nodes, :block_registry, nothing))

blocks_tick!(e, reg) = begin
  reg === nothing && return nothing
  path = e.buf.path
  # Iterate over a snapshot only if non-empty, scanning just registered blocks instead of all of `e.nodes`
  n = length(reg)
  i = 1
  while i <= n && i <= length(reg)
    lang, bpath, node = reg[i]
    i += 1
    bpath == path || continue
    in_latest(block_tick!, node)
    filling(node) || continue
    # A block whose lines have gone goes back to the page. Under one that fills the window, the page stays where it was.
    block_lines(e.buf, lang, node.n) === nothing ? (node.full = false) : (e.scroll.offset = node.pinned)
  end
  nothing
end

"A part of the block view `v` that's kept between frames"
block_part!(make, v, key) = begin
  node = get!(make, v.parts, key)
  node.parent === nothing && setfield!(node, :parent, v)
  node
end
part!(make, v, key) = block_part!(make, v, key)

"A button of a block. A click does `act!(view, action, window)`."
@def mutable struct BlockButton <: SemanticUI
  of::Any = nothing
  action::Any = :none
  icon::String = ""
  words::String = ""
  tip::String = ""
  on::Bool = false                            # it's lit, like the kind of chart that shows now
  off::Bool = false                           # it does nothing now, and shows that
  bold::Bool = false                          # it's filled with colour, like the one button that a question waits for
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)   # where it was last drawn, to put its tooltip under it
  quiet::Bool = false                         # clicked, so no tooltip until the mouse leaves it
end
const PlanButton = BlockButton

"The button of the block view `v` that's kept under `key`, with what it does and shows now"
block_button!(v, key, action; icon="", words="", tip="", on=false, off=false, bold=false) = begin
  b = block_part!(() -> BlockButton(of=v), v, (:button, key))
  b.action, b.icon, b.words, b.tip, b.on, b.off, b.bold = action, icon, words, tip, on, off, bold
  b
end

describe(b::BlockButton) = begin
  ishovered(b) || (b.quiet = false)
  filled = b.bold && !b.off
  colour = b.off ? colours.faint : filled ? colours.bg : b.on ? colours.accent : colours.dim
  back = filled ? (ishovered(b) ? RGBA(colours.accent, 0.85) : colours.accent) :
         b.on ? colours.active : ishovered(b) && !b.off ? colours.hover : clear
  Box(height(26px), padding(filled ? 10px : 7px, 0px), radius(6px), Alignment.Center, name="Button", background(back),
    Row(Alignment.Center, child_gap=5px,
      (isempty(b.icon) ? () : (Icon(b.icon, size=14px, color=colour),))...,
      (isempty(b.words) ? () : (label(b.words, 12px, color=b.off ? colours.faint : filled ? colours.bg : colours.ink, weight=filled ? "Semibold" : ""),))...))
end

cursor(b::BlockButton) = b.off ? :arrow : :hand
paint_key(b::BlockButton, ui::ConcreteRect) = (b.rect = (ui.left, ui.top, ui.width, ui.height); :none)
draw(ctx, size, ui::ConcreteRect, b::BlockButton) = (b.rect = (ui.left, ui.top, ui.width, ui.height); nothing)

onmouse(b::BlockButton, ev::MouseMove) = begin
  (b.quiet || isempty(b.tip)) && return
  show_tooltip!(ev.window, tip_label(b.tip), b.rect..., placement=:bottom, gap=6px)
end

onkey(b::BlockButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::BlockButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  b.quiet = true
  hide_tooltip!(ev.window)
  b.off ? handled : in_latest(act!, b.of, b.action, ev.window)
end

"""
A button beside the top right corner of a block, which shows while the mouse
is over the block: see `corner_buttons`. It looks like the button that makes a
picture fill the window. A click does `act!(view, action, window)`.
"""
@def mutable struct CornerButton <: SemanticUI
  of::Any = nothing
  action::Any = :none
  icon::String = ""
  tip::String = ""
  on::Bool = false                            # what it opens shows now: it's lit, and it stays while the mouse is away from the block
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)   # where it was last drawn, to put its tooltip beside it
  quiet::Bool = false                         # clicked, so no tooltip until the mouse leaves it
end

"The button beside the top right corner of the block view `v` that's kept under `key`, with what it does and shows now"
corner_button!(v, key, action; icon="", tip="", on=false) = begin
  b = block_part!(() -> CornerButton(of=v), v, (:corner, key))
  b.action, b.icon, b.tip, b.on = action, icon, tip, on
  b
end

describe(b::CornerButton) = begin
  ishovered(b) || (b.quiet = false)
  Box(width(FILL_SIDE), height(FILL_SIDE), radius(6px), Alignment.Center, justify=Alignment.Center, name="Button",
      background(ishovered(b) || b.on ? colours.hover : colours.float), border(1px, :solid, colours.line),
    Icon(b.icon, size=12px, color=colours.dim))
end

cursor(::CornerButton) = :hand
paint_key(b::CornerButton, ui::ConcreteRect) = (b.rect = (ui.left, ui.top, ui.width, ui.height); :none)
draw(ctx, size, ui::ConcreteRect, b::CornerButton) = (b.rect = (ui.left, ui.top, ui.width, ui.height); nothing)

# The tooltip is at the right of the button, so that it covers none of the buttons under it
onmouse(b::CornerButton, ev::MouseMove) = begin
  b.quiet || isempty(b.tip) || show_tooltip!(ev.window, tip_label(b.tip), b.rect..., placement=:right, gap=6px)
  handled
end

onkey(b::CornerButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::CornerButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  b.quiet = true
  hide_tooltip!(ev.window)
  in_latest(act!, b.of, b.action, ev.window)
end

const BLOCK_ROUND = 8px   # how round the corners of a block are, and of a table

"What a block's box looks like in the page: round corners and a thin line, as a schedule has"
block_look() = (width(grow=grow), Alignment.Start, radius(BLOCK_ROUND), border(1px, :solid, colours.line), background(takeoff_back()))

"""
The corners of row `r` of the `n` rows in a box with round corners and a 1px
line round it, like a table. The first row's top corners and the last row's
bottom corners follow the inside of that line, so the row's colour stays in it.
"""
inner_round(r, n) = radius(r == 1 ? BLOCK_ROUND - 1px : 0px, r == n ? BLOCK_ROUND - 1px : 0px)

"The row of buttons at the top of a block"
block_bar(parts...) = Row(width(grow=grow), height(38px), padding(6px, 0px), child_gap=2px, Alignment.Center, background(colours.block), parts...)

"""
A line of quiet words in a block that has nothing to show yet. With `centred`,
the words are in the middle of the block, for one that keeps the room of a
picture while the picture is made.
"""
block_note(words; centred=false) = Row(width(grow=grow), padding(16px, 20px), Alignment.Center, clip=true,
                                       Box(width(grow=grow), Text(words, size=13px, family=SANS, color=colours.dim, wrap=WrapMode.words,
                                                                  align=centred ? TextAlign.Center : TextAlign.Left)))

"A colour as CSS writes it, like #2a78d6"
css_colour(c) = (c = RGBA(c); "#" * join(string(round(Int, 255x), base=16, pad=2) for x in (c.r, c.g, c.b)))

"""
True for a kind of view that can fill the window, over the page: a takeoff, a
schedule, a sketch or a canvas. Such a view has the fields `full`, `tall`, which
is how tall it was in the page, and `pinned`, which is how far the page was scrolled.
"""
can_fill(v) = hasfield(typeof(v), :full) && hasfield(typeof(v), :pinned)
"True for a view that fills the window now"
filling(v) = in_latest(can_fill, v) && v.full

"Put the block of the current page that fills the window back in the page"
unfill!(e) = begin
  reg = get(e.nodes, :fillable_registry, nothing)
  reg === nothing && return nothing
  path = e.buf.path
  for (bpath, node) in reg
    bpath == path && node.full && (node.full = false)
  end
  nothing
end

"The block of the page that fills the window, or nothing"
full_block(e) = begin
  reg = get(e.nodes, :fillable_registry, nothing)
  reg === nothing && return nothing
  path = e.buf.path
  for (bpath, node) in reg
    bpath == path && node.full && return node
  end
  nothing
end

"Per-view preparation before toggling fullscreen"
before_fill!(v, on::Bool) = v
"Where keyboard focus goes after toggling fullscreen"
fill_focus(v, on::Bool) = on ? in_latest(keyboard_part, v) : editor(v)

"Make a fillable block fill the window, or put it back in the page"
full!(v, on::Bool) = begin
  e = editor(v)
  on && unfill!(e)   # one block of the page at a time fills the window
  in_latest(before_fill!, v, on)
  v.full = on
  v.pinned = e.scroll.offset
  target = in_latest(fill_focus, v, on)
  target === nothing || focus(target)
  handled
end

"The function called `name` of the module `from`, or nothing if the module has none"
named(from, name::Symbol) = Base.invokelatest(isdefined, from, name) ? Base.invokelatest(getglobal, from, name) : nothing

"`path` as the text names it: from the folder of the document when it's in that folder, and whole when it isn't"
named(e, path) = (dir = docdir(e); inside_path(path, dir) ? relative(path, dir) : path)
