# A number of the page that you type in the place of what it shows

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys
@use "github.com/jkroso/UI.jl" Box Row Text TextInput WrapMode Alignment width height border px focus window_of handled redraw_in!
@use "github.com/jkroso/UI.jl/Interface/abstract" sized theme
@use "../markdown" Kind
@use "../blocks/sheet" number_at retyped units
@use "../base" exports...
@use "../blocks/sheet_view" exports...
@use "../code/givers" name_givers
@use "../code/run_code" made_workspace
@use "./page_mouse" exports...

export NumberField, number_field, type_number!, number_tick!, number_preview, makes_sense

# --- a number that you type --------------------------------------------------------------------
#
# A click on a number that a drag changes puts a field in its place, with the
# number and its unit in it and selected: 1,800mm becomes 1800mm. It has no box
# round it, so the words round the number stay where they are. Return, Tab and a
# click anywhere else write what's typed into the page's text, as one change,
# and the sums that use the number follow. Escape leaves the number as it was.
#
# The page's text changes only then, and not with each key. Half of a number,
# like the 2 of 2000mm, is a number too, and a model or a study of the page
# would be made again for each one.
#
# A sheet has no such field, as its rows show the text of their numbers. Nor
# has a page whose part under the caret shows as text, where a click on the
# number shows its code.

"The number of a page that's typed now, which the window keeps: see `type_number!`"
@def mutable struct NumberField
  input::Union{Nothing,TextInput} = nothing   # the field, or nothing while no number is typed
  buf::Any = nothing                          # the page that the number is in
  version::Int = 0                            # which version of the page's text the place is of, and how many lines that had
  rows::Int = 0
  line::Int = 0                               # the number's line, and where the number and its unit start and end there
  lo::Int = 0
  hi::Int = 0
  was::String = ""                            # the number and its unit, as the page has them
  wrong::Union{Nothing,String} = nothing      # what was typed when it couldn't be read: a red line is under it till it changes
  opened::Float64 = 0.0                       # when the click put the field there
end

"The number that's typed now in the page of `e`, or nothing"
number_field(e) = (f = get(e.states, NumberField, nothing); f === nothing || f.input === nothing ? nothing : f)

"""
What shows in place of the number that's typed now, as `scrub_preview` gives it
for a number that's dragged, with the field that it's typed in. Nothing while
no number is typed.
"""
number_preview(e) = begin
  f = number_field(e)
  f === nothing || f.buf !== e.buf ? nothing : (line=f.line, lo=f.lo, hi=f.hi, text=f.input.text, display=f.was, field=f.input)
end

"""
Put a field in the place of the number that starts at column `lo` of line `i`,
in the code of a sum. It's false, and nothing changes, for a number that shows
its own text already: one in a sheet, or in a part of the page that shows as
text.
"""
type_number!(e, i::Int, lo::Int) = begin
  b = e.buf
  (rich(b) && !readonly(b) && !b.fixed && 1 <= i <= length(b.lines) && !insheet(b, i)) || return false
  code = rest(b.lines[i], lo)
  stop = findfirst('`', code)
  stop === nothing && return false
  was = String(rstrip(code[1:prevind(code, stop)]))
  f = state_of(e, NumberField)
  input = TextInput(text=was, placeholder="", anchor=0, cursor=length(was), look=(input, _) -> number_look(f, input),
                    pressed=(_, key, _) -> number_key!(e, key))
  # It's part of its line. It can reach the document, and it isn't one of the document's children.
  setfield!(input, :parent, node!(Document, e, :document))
  f.input, f.buf, f.version, f.rows = input, b, b.version, length(b.lines)
  f.line, f.lo, f.hi, f.was = i, lo, lo + length(was), was
  f.wrong, f.opened = nothing, time()
  empty!(b.others)
  focus(input)
  redraw_in!(e, 0)
  true
end

"""
How the field looks: the text alone, where the number was, with a red line
under it when it can't be read. The field is always as wide as its text (see
`typed_piece`), so the text never moves sideways in it.
"""
number_look(f::NumberField, input::TextInput) = begin
  size = sized(input.font_size, theme(input))
  text = Text(input.text; size, family=input.font_family, color=input.color, wrap=WrapMode.none)
  # It's taller than its letters, so a click just over them or under them is in the field too
  field = Row(width(grow=grow), height(size * TYPED_HIGH), Alignment.Center, Row(width(grow=grow), Box(text)))
  f.wrong == input.text && (field.border = border(1px, :solid, CHECK_BAD)[:bottom])
  field
end

"What the key `key` does in the field, before the field itself has it"
number_key!(e, key) = begin
  if key in (Keys.enter, Keys.tab)
    settle_number!(e) && past_number!(e)
  elseif key == Keys.escape
    drop_number!(e)
    past_number!(e)
  else
    return nothing
  end
  handled
end

"Give the keyboard back to the page, with the caret after the number that was typed, so that you can go on with the line"
past_number!(e) = begin
  f, b = state_of(e, NumberField), e.buf
  focus(e)
  1 <= f.line <= length(b.lines) || return e
  stop = findfirst('`', rest(b.lines[f.line], f.hi))
  b.caret = b.anchor = settle(b, (f.line, f.hi + something(stop, 0)))
  touch!(e)
end

"""
Write the number that's typed into the page's text, and take the field away.
It's false, and the field stays with a red line under it, when what's typed
can't be read. It's true when no number is typed.
"""
settle_number!(e) = begin
  f = number_field(e)
  f === nothing && return true
  there!(f) || return drop_number!(e)
  new = retyped(f.was, f.input.text)
  (new !== nothing && makes_sense(e, new, f.line)) || (f.wrong = f.input.text; redraw_in!(e, 0); return false)
  f.input = nothing
  new == f.was && return true
  b = f.buf
  b.typed = 0.0   # ⌘Z takes it back by itself, and not with what was typed before it or after it
  edit!(b, (f.line, f.lo), (f.line, f.hi), new, keep_caret=true)
  b.typed = 0.0
  number_moved!(e, f.line, f.hi, length(new) - (f.hi - f.lo))
  f.hi = f.lo + length(new)
  true
end

"Take the field away, and leave the number as it was. It's true."
drop_number!(e) = begin
  f = number_field(e)
  f === nothing || (f.input = nothing; redraw_in!(e, 0))
  true
end

"""
True when the number that's typed is still in the page, where `f` says. Its
line goes up or down with the lines over it, as when an agent writes in the
page while you type.
"""
there!(f::NumberField) = begin
  b = f.buf
  if b.version != f.version
    ch = change_since(b, f.version, f.rows)
    ch === nothing || f.line <= ch.old_length - ch.tail || (f.line += ch.new_length - ch.old_length)
    f.version, f.rows = b.version, length(b.lines)
  end
  1 <= f.line <= length(b.lines) && startswith(rest(b.lines[f.line], f.lo), f.was)
end

"""
What happens in each frame to the number that's typed in the page of `e`. A
click anywhere else took the keyboard from the field, so what's typed there is
written. If it can't be read, the number stays as it was.
"""
number_tick!(e) = begin
  f = number_field(e)
  f === nothing && return e
  (there!(f) && f.buf === e.buf && rich(e.buf)) || (drop_number!(e); return e)
  w = window_of(e)
  input = f.input
  if 0 < input.last_click - f.opened < 0.4
    # The second click of two lands in the field. All of the number stays selected, as after the first.
    input.anchor, input.cursor, input.picked_word = 0, length(input.text), true
    f.opened = 0.0
  end
  w === nothing || w.focus === input || settle_number!(e) || drop_number!(e)
  e
end

"True when Julia can read `code`, typed as a sum on line `i`, and the page knows each name in it. So 20mmm, with a unit that there isn't, makes no sense."
makes_sense(e, code::AbstractString, i::Int) = begin
  # A ` would end the sum, and a | would end the cell of a table
  (occursin('`', code) || (occursin('|', code) && kinds(e.buf)[i].kind == Kind.table)) && return false
  at = number_at(code)
  at !== nothing && at[1] == 0 && return true   # a number and its unit, with no name before it
  ex = Meta.parse(code; raise=false)
  known(x) = x isa Symbol ? names_something(e, x) : !(x isa Expr) ? true :
             x.head in (:error, :incomplete, :(=)) ? false : all(known, x.head == :kw ? x.args[2:end] : x.args)
  ex !== nothing && known(ex)
end

"True when a sum of the page of `e` can use the name `n`: a unit, a function, or a name that the page gives a value"
names_something(e, n::Symbol) = begin
  m = made_workspace(e)
  Base.invokelatest(isdefined, units(), n) || haskey(name_givers(e), String(n)) || (m !== nothing && Base.invokelatest(isdefined, m, n))
end
