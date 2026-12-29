# A colour that code comes to shows as a colour picker, which changes the colour in the code
#
# Run code that comes to a colour, like `accent = rgb"tomato"`, and the box
# after it opens on a colour picker. So does a `result` block whose code
# comes to one. A click or a drag in the picker writes the new colour into the
# page's text, where the old one is. ⌘Z takes a drag back as one step.
#
# The picker writes a colour the way that the code has it:
#
#   - `rgb"#474b50"` stays a hex code, with its alpha when it has one, and
#     `rgb"rgb(71, 75, 80)"` stays three numbers. A name, like `tomato`,
#     becomes a hex code. `colorant"#474b50"` is the same, and keeps its word.
#   - `RGB(0.2, 0.4, 0.6)` gets three new numbers, and so does a colour of
#     another kind, like `HSV(210, 0.5, 0.9)`, or UI.jl's `rgb(51, 102, 153)`.
#     A fourth number, the alpha, stays.
#
# Code that's only a name, like `accent`, changes the colour where the page's
# code gives the name its value. When the mouse button comes up, a line of a
# `julia` block or of a Julia file that gives a name the colour runs again, so
# the name has the new colour, and what uses it follows.
#
# A colour that's worked out, like `weighted_color_mean(0.5, a, b)`, has no
# one place in the text that says it. It shows as a square of the colour with
# its hex code, and no picker.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove onkey onmouse
@use "github.com/jkroso/UI.jl" padding background border px Box Row Text width height GrowType Alignment radius SemanticUI describe describe! carry! handled ColorPicker focus
@use Colors: Colors, Colorant, Color, TransparentColor, RGB, RGBA, HSV, alpha, color, color_type, base_color_type, comp1, comp2, comp3
@use "../base" exports...
@use "../blocks/live_view" present present_inline present_code stays_shown colour_chip
@use "../blocks/result_block" RESULT ResultBlock
@use "./run_code" Outcome outcomes julia_code julia_lines statements node_wide run_code
@use "../window/toasts" toast! untoast!
@use "./code_names" page_bounds

export ColourValue, colour_text, colour_code

const Syntax = Base.JuliaSyntax
const PICKER_W = 226px   # how wide UI.jl's ColorPicker is

"What shows a colour that code came to: a picker that changes the colour in the text, or a square of the colour when no text says it"
@def mutable struct ColourValue <: SemanticUI
  colour::Any = nothing     # the Colorant
  owner::Any = nothing      # the Outcome or the ResultBlock whose code came to it, or nothing for a colour with no text to change
  picker::Any = nothing     # its ColorPicker, kept between frames
  picking::Bool = false     # the mouse has picked a colour, and its button is still down
end

"The colour `c` as a hex code, like #474b50, with its alpha after it when it isn't opaque"
colour_code(c::Colorant) = "#" * (alpha(c) < 1 ? Colors.hex(RGBA(c), :rrggbbaa) : Colors.hex(RGB(color(c)), :rrggbb))

present(c::Colorant) = ColourValue(colour=c)
# In a line of text a colour stays as text, since a picker has no room there
present_inline(::Colorant) = nothing

present_code(c::Colorant, e, code, owner) = begin
  (readonly(e.buf) || e.buf.fixed) && return nothing
  at = ran_at(owner, e)
  t = at === nothing ? nothing : colour_text(e, at)
  t === nothing && return nothing
  # Code that works a colour out can end with a colour that isn't what it came to. While a drag goes on, the
  # text is ahead of the code that ran, so the two say nothing of each other.
  rstrip(at.code) == rstrip(code) && !says(t, c) && return nothing
  ColourValue(colour=c, owner=owner)
end

# --- the colour in the text --------------------------------------------------------------

"""
Where the code of `owner` is in the page now: its first line, the column that
it starts at there, and the code. It's nothing when the page hasn't got it.
"""
ran_at(o::Outcome, e) = begin
  b = e.buf
  any(p -> p === o, outcomes(e)) && o.last <= length(b.lines) || return nothing
  b.lines[o.first:o.last] == o.code || return nothing
  o.part === nothing && return (line=o.first, col=0, code=join(o.code, "\n"))
  (line=o.first, col=o.part[1], code=excerpt(b, (o.first, o.part[1]), (o.last, o.part[2])))
end
ran_at(v::ResultBlock, e) = begin
  isempty(v.file) || return nothing
  span = block_lines(e.buf, RESULT, v.n)
  span === nothing && return nothing
  (line=span[1] + 1, col=0, code=join(julia_lines(e.buf, span[1] + 1, span[2] - 1), "\n"))
end

kids(n) = something(Syntax.children(n), ())
iskind(n, kinds...) = Syntax.kind(n) in kinds
source(n) = String(strip(Syntax.sourcetext(n)))

"The last statement of the code whose tree is `n`"
last_statement(n) = iskind(n, Syntax.K"toplevel") && !isempty(kids(n)) ? last_statement(last(kids(n))) : n

"The `x = …` that the statement `n` is, without the `const` or the documentation before it, or `n` itself"
assignment(n) = iskind(n, Syntax.K"const", Syntax.K"global", Syntax.K"doc") && !isempty(kids(n)) ? assignment(last(kids(n))) : n

"The part of the statement `n` that says what it comes to: the right side of `x = …`, or all of it"
value_part(n) = (n = assignment(n); iskind(n, Syntax.K"=") && length(kids(n)) == 2 ? value_part(kids(n)[2]) : n)

"The place in the page of the byte `k` of the code that `at` says"
place_of_byte(at, k::Int) = begin
  before = SubString(at.code, 1, prevind(at.code, k))
  cut = findlast('\n', before)
  cut === nothing ? (at.line, at.col + length(before)) : (at.line + count('\n', before), length(SubString(before, nextind(before, cut))))
end

const COLOUR_WORD = r"^\s*(?:rgb|colorant)\"([^\"\\]+)\"\s*$"
const NUMBER = raw"[-+]?(?:\d[\d_]*\.?\d*|\.\d+)(?:[ef][-+]?\d+)?"
const COLOUR_NUMBERS = Regex("^\\s*([\\w.]+)(?:\\{[^{}]*\\})?\\(\\s*($NUMBER\\s*,\\s*$NUMBER\\s*,\\s*$NUMBER)\\s*[,)]")

"""
The text of the page that says the colour that the code `at` comes to (see
`ran_at`), or nothing when no one place says it: its line and the columns that
it's between, the text, whether it's a `:word` or `:numbers`, the most that a
number of it can be, and the statement to run again after a change, or "".
"""
colour_text(e, at) = begin
  tree = parsed(at.code)
  tree === nothing && return nothing
  s = last_statement(tree)
  value_text_of(e, at, s, value_part(s))
end

parsed(code) = try Syntax.parseall(Syntax.SyntaxNode, code) catch; nothing end

value_text_of(e, at, statement, n, deep=0) = begin
  (Syntax.byte_range(n) |> isempty) && return nothing
  text, from = String(Syntax.sourcetext(n)), first(Syntax.byte_range(n))
  if iskind(n, Syntax.K"Identifier")
    # A name has the colour that the page's code gave it. Names that give each other their values go round for ever.
    return deep < 8 ? named_text(e, source(n), place_of_byte(at, from), deep + 1) : nothing
  end
  word, numbers = match(COLOUR_WORD, text), match(COLOUR_NUMBERS, text)
  word === nothing && numbers === nothing && return nothing
  kind = word === nothing ? :numbers : :word
  # UI.jl's rgb counts to 255
  most = kind == :numbers && last(split(numbers[1], '.')) == "rgb" ? 255 : 1
  old, start = kind == :word ? (String(word[1]), word.offsets[1]) : (String(numbers[2]), numbers.offsets[2])
  line, col = place_of_byte(at, from + start - 1)
  runs = assignment(statement) !== n && lowercase(kinds(e.buf)[line].lang) in JULIA
  (; line, from=col, to=col + length(old), old, kind, most, again=runs ? source(statement) : "")
end

"The text that says the colour that the page's code gives `name`, which is used at the place `used`: see `colour_text`"
named_text(e, name, used, deep) = begin
  made = sort!([m.at for m in page_bounds(e) if m.span === nothing && m.name == name])
  isempty(made) && return nothing
  at = made[something(findlast(<(used), made), length(made))]
  b = e.buf
  block = julia_code(b, at[1])
  block === nothing && return nothing
  rs = statements(julia_lines(b, block...))
  k = findfirst(r -> at[1] in r .+ (block[1] - 1), rs)
  k === nothing && return nothing
  r = rs[k] .+ (block[1] - 1)
  from = (line=first(r), col=0, code=join(b.lines[r], "\n"))
  tree = parsed(from.code)
  tree === nothing && return nothing
  for s in kids(tree)
    n = assignment(s)
    iskind(n, Syntax.K"=") && length(kids(n)) == 2 || continue
    left, right = kids(n)
    isname(x) = iskind(x, Syntax.K"Identifier") && source(x) == name
    here(x) = place_of_byte(from, first(Syntax.byte_range(x))) == at
    isname(left) && here(left) && return value_text_of(e, from, s, value_part(right), deep)
    # dull, copper = rgb"#474b50", rgb"#ff974c"
    (iskind(left, Syntax.K"tuple") && iskind(right, Syntax.K"tuple") && length(kids(left)) == length(kids(right))) || continue
    i = findfirst(x -> isname(x) && here(x), collect(kids(left)))
    i === nothing || return value_text_of(e, from, s, kids(right)[i], deep)
  end
  nothing
end

same_colour(a, b) = Colors.hex(RGBA(a), :rrggbbaa) == Colors.hex(RGBA(b), :rrggbbaa)
said_colour(word) = try parse(Colorant, word) catch; nothing end
numbers_in(text) = [something(tryparse(Float64, replace(strip(x), '_' => "", 'f' => 'e')), NaN) for x in split(text, ',')]
comps(c) = (o = color(c); Float64[comp1(o), comp2(o), comp3(o)])

"True when the text `t`, which `colour_text` gave, says the colour `c`"
says(t, c::Colorant) = begin
  t.kind == :word && return (said = said_colour(t.old); said !== nothing && same_colour(said, c))
  length(color(c)) == 3 && all(abs.(numbers_in(t.old) .- comps(c) .* t.most) .<= 0.005 * t.most)
end

"The text for the colour `picked`, written the way that `t` is, and the colour that the code comes to with it. `c` is the colour that it came to before."
repainted(t, c::Colorant, picked::RGB) = begin
  if t.kind == :word
    new = colour_word(t.old, picked)
    return new, parse(Colorant, new)
  end
  C = typeof(c)
  now = c isa TransparentColor ? C(convert(color_type(C), picked), alpha(c)) : convert(C, picked)
  # The numbers of the picked colour, and not of `now`, whose type can round them
  numbers = comps(convert(base_color_type(C){Float64}, picked)) .* t.most
  written = [t.most == 255 ? string(round(Int, x)) : string(round(x, digits=3)) for x in numbers]
  join((replace(part, strip(part) => w) for (part, w) in zip(split(t.old, ','), written)), ","), now
end

"The words of `rgb\"…\"` for the colour `picked`, written the way that `old` is: a hex code or `rgb(…)`, with the alpha that `old` has"
colour_word(old, picked::RGB) = begin
  m = match(r"^(\s*rgba?\(\s*)[^,]+?(\s*,\s*)[^,]+?(\s*,\s*)[^,)]+?(\s*[,)].*)$", old)
  m === nothing || return string(m[1], round(Int, 255picked.r), m[2], round(Int, 255picked.g), m[3], round(Int, 255picked.b), m[4])
  m = match(r"^(#|0x)([0-9a-fA-F]+)$", old)
  # A hex code that says that it's clear stays clear. The word `transparent` becomes a colour that shows.
  a = old == "transparent" ? 1 : alpha(parse(Colorant, old))
  digits = a < 1 || (m !== nothing && length(m[2]) in (4, 8)) ? Colors.hex(RGBA(picked, a), :rrggbbaa) : Colors.hex(picked, :rrggbb)
  m === nothing ? "#" * digits : m[1] * (occursin(r"[A-F]", m[2]) ? uppercase(digits) : digits)
end

# --- picking a colour --------------------------------------------------------------------

"Write the colour that the picker of `v` has into the text"
pick!(v::ColourValue) = begin
  e = editor(v)
  b = e.buf
  at = ran_at(v.owner, e)
  t = at === nothing ? nothing : colour_text(e, at)
  t === nothing && return nothing
  new, colour = repainted(t, v.colour, convert(RGB{Float64}, v.picker.color))
  if !v.picking
    v.picking = true
    b.typed = 0.0   # ⌘Z takes the drag back by itself, and not with what was typed before it
  end
  if new != t.old
    caret, anchor = b.caret, b.anchor
    edit!(b, (t.line, t.from), (t.line, t.to), new; typing=true, keep_caret=true)
    # A caret that's inside the colour stays between the same two letters
    length(new) == length(t.old) && ((b.caret, b.anchor) = (caret, anchor))
    v.colour = colour
    repainted!(v.owner, e, t, length(new) - length(t.old), colour)
  end
  focus(e)   # so ⌘Z is the page's
  nothing
end

"The text `t` of the page of `e` is now the colour `colour`, and `by` letters longer. The box `o` stays, and shows the colour."
repainted!(o::Outcome, e, t, by, colour) = begin
  moved(col, line) = line == t.line && t.from < col ? col + by : col
  cols(p, last) = p === nothing ? nothing : (moved(p[1], o.first), moved(p[2], last))
  o.part, o.cols = cols(o.part, o.last), cols(o.cols, o.first)
  o.code, o.total = e.buf.lines[o.first:o.last], length(e.buf.lines)
  o.given = colour
  o.full = join([split(o.full, '\n')[1:o.printed]; value_text(colour, workspace(e))], '\n')
  o.brief = String(first(split(o.full, '\n')))
end
# The block's code runs again by itself, as its lines have changed
repainted!(::ResultBlock, e, t, by, colour) = nothing

"The mouse button came up, so the statement that gives a name the colour runs again, and what uses the name follows"
picked!(v::ColourValue) = begin
  v.picking = false
  e = editor(v)
  e.buf.typed = 0.0
  at = ran_at(v.owner, e)
  t = at === nothing ? nothing : colour_text(e, at)
  (t === nothing || isempty(t.again)) && return nothing
  value, _, failed = run_code(e, t.again)
  failed ? toast!(:colour, "The line with the new colour failed", Base.invokelatest(sprint, showerror, value); in_window=e) : untoast!(:colour, in_window=e)
  rerun_below!(e, t.line)
  nothing
end

picker!(v::ColourValue) = begin
  v.picker === nothing || return v.picker
  # The box of the outcome, or the frame of the block, is its card
  p = ColorPicker(color=convert(HSV{Float64}, color(v.colour)), card=false)
  p.onchange = _ -> pick!(v)
  v.picker = own!(v, p)
end

# The code of a `result` block runs again as you drag, and gives a new colour each time. The picker that the mouse holds goes on.
carry!(new::ColourValue, old::ColourValue) = begin
  (new.owner === nothing || old.picker === nothing) && return nothing
  p = new.picker = old.picker
  setfield!(p, :parent, new)
  p.onchange = _ -> pick!(new)
  new.picking = old.picking
  # A colour from somewhere else, like ⌘Z, shows in the picker. A colour that the picker gave keeps the picker's
  # hue, which a grey has none of.
  new.picking || same_colour(RGB(p.color), RGB(color(new.colour))) || (p.color = convert(HSV{Float64}, color(new.colour)))
  nothing
end

# The picker is in a box, so it has a place of its own in the window
describe(v::ColourValue) = v.owner === nothing ? colour_square(v.colour) : Box(Alignment.Start, describe!(picker!(v)))

"A square of the colour `c` with its hex code"
colour_square(c) = Row(width(grow=grow), padding(BLOCK_X, 10px), background(colours.block), child_gap=8px, Alignment.Center,
  colour_chip(c, 14px), Text(colour_code(c), size=13px, family=codefont(), subfamily=codestyle(), color=colours.ink))

onkey(v::ColourValue, ::KeyRelease{Keys.mouse_left}) = v.picking ? (picked!(v); handled) : nothing
# A click or a drag in the picker is the picker's, and doesn't pick the block or select the page's text
onkey(v::ColourValue, ::KeyPress{Keys.mouse_left}) = v.owner === nothing ? nothing : handled

stays_shown(v::ColourValue) = v.owner !== nothing
node_wide(::ColourValue) = PICKER_W
