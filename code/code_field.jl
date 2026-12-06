# A field of Julia code, for the panel of an extension
#
# An extension can put a field of Julia code in a panel of its own, as
# ArchLang.lad does for each length of a part of a floor plan. The field is
# Ladder's own editor of text, as a field of a SolidCraft design and the
# field of a cell of a CSV table are: see "the fields of a SolidCraft design".
# Its text is a file of Julia code with no file, so it has the colours of
# code, and its caret, what's selected, and the keys that move and change the
# text look and work as they do on a page: ⌘D, ⌃↑, ⌘/ and the rest.
#
# ⌘Return runs the code, or the part of it that's selected, in the module
# that the field was given, as it runs code in a Julia file. What it comes to
# shows in a box after the code. The box goes when the code changes.
#
# Return and esc are its owner's: the field gives them no `handled`, so they
# go on to the nodes that hold it. So do ⌘Z when nothing was typed in it, and
# the commands of the window, like ⌘S. Tab goes to the next field of the
# window, and ⇧Tab to the one before.
#
# Its text is as wide as the field was in the last frame, less the box. Text
# that's longer than that goes on to the next line, and the field gets taller.
# A field that's made with `below` keeps all of its width for its text: the
# box hangs under the field, that far under its text, over what's there, as a
# toolbar's field that's only as wide as its code needs. A box that hangs
# shows all of its line, however long, and moves left when it would go past
# the window's right edge. A box after the text is cut short with … to fit
# the room that the text leaves.
#
#     f = code_field("1m + 20cm", workspace=m)   # a field that holds that code, and runs it in the module m
#     f = code_field("5kN", below=12px)          # a field whose box hangs 12px under its text
#     field_code(f)                              # what it holds now
#     set_field_code!(f, "1.2m")                 # put other code in it, which ⌘Z doesn't take back

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" px Box Row Column Stack width height GrowType Alignment SemanticUI describe window_of focus tabstop tabbed! with_theme handled hittest rect cursor
@use "github.com/jkroso/UI.jl/Interface/draw" tab!
@use "../base" exports...
@use "../files/file_view" exports...
@use "./run_code" exports...
@use "./julia_levels" extent

export CodeField, code_field, field_code, set_field_code!

"A field of Julia code for the panel of an extension: see \"a field of Julia code\""
@def mutable struct CodeField <: SemanticUI
  sub::Any = nothing     # the editor of its text
  size::px = 12px        # how big its text is
  wide::px = 120px       # how wide it is before it has been drawn
  took::Bool = false     # the editor of its text took the last key, which goes no further: see its `owner_key!`
  below::Union{Nothing,px} = nothing   # how far under its text the box of what its code came to hangs, out of the flow, or nothing to put the box after the text
end

"""
A field of Julia code that holds `text`, `size` big, with the caret at its
end. ⌘Return runs its code in the module `workspace`, or in a module of its
own when that's nothing. With `below`, the box of what the code came to
hangs that far under its text, and takes none of the text's room.
"""
code_field(text::AbstractString=""; size=12px, workspace::Union{Nothing,Module}=nothing, below=nothing) = begin
  f = CodeField(size=size isa px ? size : px(size), below=below === nothing || below isa px ? below : px(below))
  lines = String.(split(text, '\n'))
  buf = Buffer(lines=lines, view=:code, lang="julia")
  buf.caret = buf.anchor = line_end(buf, length(lines))
  f.sub = small_editor(f, buf)
  workspace === nothing || (window_modules(f.sub).workspace = workspace)
  f
end

"The code in the field `f`"
field_code(f::CodeField) = join(f.sub.buf.lines, '\n')

"Put `text` in the field `f`, with the caret at its end. ⌘Z in the field doesn't take it back."
set_field_code!(f::CodeField, text::AbstractString) = begin
  b = f.sub.buf
  edit!(b, (1, 0), line_end(b, length(b.lines)), String(text))
  empty!(b.undo)
  empty!(b.redo)
  b.anchor = b.caret = line_end(b, length(b.lines))
  f
end

"The window's editor that the field `f` is in, or nothing while it's in none"
field_host(f::CodeField) = begin
  node = f.parent
  while node !== nothing && !(node isa Editor)
    node = node.parent
  end
  node
end

"The size and the font that the text of a field of code was last laid out at"
@def mutable struct CodeFieldStyle
  key::Union{Nothing,Tuple} = nothing   # the field's zoom and font, or nothing before its first layout
end

"""
Give the editor of the field `f` the colours and the keys of the page that it's
in, and the field's size of text. Its lines wrap at the field's edge, and it
has no numbers of lines.
"""
follow_field!(f::CodeField) = begin
  sub = f.sub
  e = field_host(f)
  e === nothing || follow_host!(sub, e)
  sub.numbers = sub.shade = false
  sub.guide = 0
  sub.wrap = true
  sub.font, sub.look = SANS, :own
  sub.zoom = num(f.size) / (num(TEXT_SIZE) * sub.code_scale)
  # Text that was laid out at another size is laid out again
  key = (sub.zoom, sub.font)
  style = state_of(sub, CodeFieldStyle)
  style.key == key || (style.key = key; empty!(sub.flows))
  f
end

const CODE_BOX_COLS = 32   # the most characters that the box of what a field's code came to shows

"How wide the box `o` of what a field's code came to is, with the gap before it, or 0px for no box"
code_box_room(o) = o === nothing ? 0px : OUTCOME_GAP + outcome_wide(o, measure(outcome_face(o.size), "0"))

"""
Cut what the box `o` shows until the box and its gap are no wider than `most`,
with … at the end of what's left. It keeps one character, at least.
"""
fit_code_box!(o, most) = begin
  while length(o.shown) > 2 && code_box_room(o) > most
    o.shown = first(o.shown, length(o.shown) - 2) * "…"
  end
  o
end

"""
How far to the left the box `o` that hangs under the field at `r` in the
window `w` moves, so that it ends 8px inside the window's right edge. It
moves no further than 8px inside the window's left edge.
"""
hang_shift(o, r, w) = begin
  (r === nothing || w === nothing) && return 0px
  over = r.left + code_box_room(o) - OUTCOME_GAP - (w.size[1] - 8px)
  over <= 0px ? 0px : -min(over, max(r.left - 8px, 0px))
end

"""
The box of what the code of the field `f` came to when ⌘Return last ran it,
or nothing when its code hasn't run or has changed since. It's as a field of
a SolidCraft design shows it: see `field_outcome!`. It has no more to open.
A box that hangs under the field shows all of its line. A box after the code
shows `CODE_BOX_COLS` characters at most.
"""
code_outcome!(f::CodeField) = begin
  sub = f.sub
  list = follow_outcomes!(sub)
  isempty(list) && return nothing
  o = last(list)
  size = body(sub).size * 0.8   # as a page's box is beside its text
  o.size, o.high = size, px(round(num(size * 1.7)))
  o.low = nothing   # a field has no levels
  o.shown = f.below !== nothing || length(o.brief) <= CODE_BOX_COLS ? o.brief : first(o.brief, CODE_BOX_COLS - 1) * "…"
  o.rest, o.from = "", 2
  o.more = false
  o.across = 0px
  o
end

describe(f::CodeField) = begin
  sub = f.sub
  follow_field!(f)
  run_tick!(sub)   # what code that runs in a thread of its own came to
  w = window_of(f)
  b = sub.buf
  # The selection shows only while the field has the keyboard
  (w !== nothing && w.focus === sub) || (b.anchor = b.caret)
  o = code_outcome!(f)
  r = rect(f)
  full = r === nothing ? f.wide : r.width
  # A box that hangs under the field takes none of the text's room
  hang = o !== nothing && f.below !== nothing
  if o !== nothing && !hang
    # The box has the room that the text leaves on its line, or half the field when the text needs more
    layout!(sub, full)
    alone = length(sub.layout) == 1 && sub.layout[1].content isa Flow && length(sub.layout[1].content.lines) == 1
    fit_code_box!(o, alone ? max(full - extent(sub.layout[1].content) - 2px, full / 2) : full / 2)
  end
  # The text wraps at the field's edge, before the box of what its code came to
  room = hang ? full : max(full - code_box_room(o), 24px)
  layout!(sub, room)
  tall = isempty(sub.layout) ? f.size * 1.5 : lowest(sub, sub.layout)
  one = length(sub.layout) == 1 && sub.layout[1].content isa Flow && length(sub.layout[1].content.lines) == 1
  # On one line, the box is just after the text, as it is after a line of a Julia file
  across = o !== nothing && one && !hang ? min(extent(sub.layout[1].content) + 2px, room) : room
  e = field_host(f)
  # The text and the box are made in the theme at its usual size, so they're as big as they were laid out
  with_theme(unscaled(component_theme(e === nothing ? 1.0 : e.zoom))) do
    text = Row(width(grow=GrowType.Grow), height(tall), child_gap=OUTCOME_GAP, one ? Alignment.Center : Alignment.End, clip_x=true,
               Row(fixed(across), height(tall), Alignment.Start, clip_x=true, node!(Document, sub, :document)),
               (o === nothing || hang ? () : (o,))...)
    hang || return text
    # The box hangs from a place 1px big at the bottom left of the text, so the field is as big as its text. The place
    # cuts off what's in it, so a wide box doesn't make the field or what it's in wider. The box is above the rest: it's
    # drawn over what's under the field, and the place doesn't cut it off. A place of 0px isn't drawn, and a size of 0px
    # would fit the box. The box's own height has a least, or the place would squash it.
    Stack(width(grow=GrowType.Grow), height(tall), Alignment.Start, text,
          Box(width(max=1px), height(max=1px), Alignment.Start, clip=true, offset_y=tall - 1px,
              Box(height(preferred=o.high, min=o.high), Alignment.Start, above=true,
                  offset_x=hang_shift(o, r, w), offset_y=f.below + 1px, o)))
  end
end

# A click on the field, past its text, puts the caret in the text. A click on the text was the text's, and comes here after.
onkey(f::CodeField, ev::KeyPress{Keys.mouse_left}) = (hittest(ev.window) === f && (focus(f); press!(f.sub, ev.window.mouse)); handled)
cursor(::CodeField) = :ibeam
# A key that the editor of its text took goes no further. The editor gives no `handled`, and the page would take it too, as ⌘Z.
onkey(f::CodeField, ::KeyPress) = f.took ? (f.took = false; handled) : nothing
focus(f::CodeField) = focus(f.sub)
# Tab stops at the field, and selects all of its text
tabstop(::CodeField) = true
tabbed!(f::CodeField) = (select_all!(f.sub); nothing)

"The commands of the page that a field of code has no use for: they go on to its owner, the page and the window"
const NOT_IN_CODE_FIELD = (:find, :find_next, :find_last, :bold, :italic, :add_comment)

# A key in the editor of the field's text is the field's first. The field notes a key that its editor takes, so that the
# key goes no further.
owner_key!(f::CodeField, e, w, K, command, select) = begin
  done = code_field_key(f, e, w, K, command)
  f.took = done === :text
  done
end

"""
What a key does in a field of code, before its editor does what it does with
a key: `handled`, nothing when the key goes on to the field's owner, then the
page and the window, or :text when the editor does what it does with the key.
See "a field of Julia code".
"""
code_field_key(f::CodeField, e, w, K, command) = begin
  K in (Keys.enter, Keys.escape) && unmodified(w) && return nothing
  if K == Keys.tab && (unmodified(w) || only_held(w, Keys.shft))
    # The field is the tab stop, and not its editor. A window with no other field keeps the keyboard in this one.
    w.focus = f
    tab!(w, only_held(w, Keys.shft) ? -1 : 1) === handled || (w.focus = e)
    return handled
  end
  command === nothing && return :text
  b = e.buf
  # ⌘Z goes on to the owner when the field has nothing of its own to take back
  command in (:undo, :redo) && isempty(command == :undo ? b.undo : b.redo) && return nothing
  command_kind(command) == :window || command in NOT_IN_CODE_FIELD ? nothing : :text
end
