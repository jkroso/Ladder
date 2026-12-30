# Editing: typing, deleting, the pairs of brackets and quotes, and copying the selection

@use "github.com/jkroso/Prospects.jl" @def
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font light describe window_of ui skia_font
@use "../markdown" Kind LISTED classify is_more spans words opens_callout wide_above indented_code
@use "../code/highlight" tokens
@use "../blocks/sheet" SHEET parts sheetcells
@use "../blocks/spreadsheet" SPREADSHEET moved
@use "../pasteboard" => Pasteboard
@use InteractiveUtils: clipboard
import Base.Unicode: graphemes
@use "../base" exports...
@use "../code/julia_levels" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/contact_view" exports...
@use "../blocks/result_block" exports...
@use "../code/code_names" exports...
@use "./page_extras" exports...
@use "../agent/window" exports...
@use "../agent/pane" exports...
@use "../code/sum_functions" exports...
@use "./dropped_files" exports...
@use "./copied_blocks" exports...

@use "../blocks/canvas_view" keep_copy keep_pasted passing
export CLOSING, ENDING, OPENERS, OPENING, PAIRS, PAIR_REACH, SLIDE_TIME, backstep, bracket_pair,
       bracket_glyphs, bracket_runs, caret_pair, carry, copy_selection!, delete_blocks!, erase!, glow_bracket_pair, in_empty_pair,
       in_long_string, indent!, indent_lines!, neighbour, newline!, next_cell!, opened, pair!,
       parts_of, pass, quotes, screen_edge, shift_lines!, sidebar_room!, sliding, surround!,
       text_size, typed_code, word_step, zoom!, BracketsState, after, opens, toggle_panel!,
       with_others, code_span, code_step, tab_indented, opens_tag, opened_tag, block_closer, EMPTY_TAGS,
       TAG_LANGS, code_lead, pasted_code, copied_text, touched

# --- editing -----------------------------------------------------------------------------

"The spaces, or the tab, that start each line of the block of code that's indented, and that line `i` is in"
code_lead(b::Buffer, i::Int) = (s = codeblock(b, i)[1]; head(b.lines[s], kinds(b)[s].prefix))

"""
`new` as it's typed at `p`. An empty line in a block of code that's indented
can start with fewer spaces than the code does. As rich text you can't see
that, so what's typed there gets the spaces that it needs to be code too.
"""
kept_in_code(b::Buffer, (i, col)::Pos, new::AbstractString) = begin
  (rich(b) && !isempty(new) && first(new) != '\n' && indented_code(kinds(b)[i]) && isempty(strip(b.lines[i]))) || return new
  lead = code_lead(b, i)
  col < length(lead) && length(b.lines[i]) < length(lead) ? rest(lead, col) * new : new
end

"`text` as it's pasted at the start of the selection. In a block of code that's indented, each line of it starts as far in as the code does."
pasted_code(b::Buffer, text::AbstractString) = begin
  i, col = selection(b)[1]
  (occursin('\n', text) && b.view == :markdown && indented_code(kinds(b)[i]) && col >= kinds(b)[i].prefix) || return text
  lead = code_lead(b, i)
  replace(text, r"\n(?=[^\n])" => "\n" * lead)
end

"""
The text from `lo` to `hi` as it's copied. Code from inside a block that's
indented comes without that indent, as you can't see it in rich text.
"""
copied_text(b::Buffer, lo::Pos, hi::Pos) = begin
  text = excerpt(b, lo, hi)
  (rich(b) && lo[1] < hi[1] && indented_code(kinds(b)[lo[1]]) && lo[2] >= kinds(b)[lo[1]].prefix && hi[1] <= codeblock(b, lo[1])[2]) || return text
  replace(text, "\n" * code_lead(b, lo[1]) => "\n")
end

"Put `new` where the selection is, or at the caret"
type!(e, new; typing=false) = begin
  b = e.buf
  run = picked(b)
  if run !== nothing
    isempty(new) && return e
    # What's pasted or inserted while the caret is on a part as a whole goes on a line of its own under the part
    b.caret = b.anchor = line_end(b, run[2])
    new = "\n" * new
  end
  cell = cellat(b, b.caret)
  if cell !== nothing && b.caret[1] == b.anchor[1]
    # In a row of a table, typing only ever changes the cell the caret is in
    lo, hi = selection(b)
    (within(cell, lo[2]) && within(cell, hi[2])) || (b.anchor = b.caret)
    new = replace(new, '\n' => ' ')
  end
  lo, hi = selection(b)
  # A third ` that opens a code block. Inside a block it would close that block instead.
  fence = new == "`" && lo == hi && kinds(b)[lo[1]].kind != Kind.code && strip(b.lines[lo[1]]) == "``" && lo[2] == length(b.lines[lo[1]])
  # A \ that's typed on a page shows, as rich text: see `as_typed`. The words of a field, like those that go to
  # an agent, go as they're typed.
  typing && lo == hi && length(new) == 1 && (owner_of(e) === nothing || hosted(e) !== nothing) && (new = as_typed(b, lo, first(new)))
  new = kept_in_code(b, lo, new)
  if rich(b) && lo != hi
    # As rich text, the markup of text that's only partly selected stays, after what's typed
    from, to, kept = richcut(b, lo, hi, typed=!isempty(new))
    edit!(b, from, to, new * kept; typing)
    parts = split(new, '\n')
    b.caret = b.anchor = (from[1] + length(parts) - 1, length(parts) == 1 ? from[2] + length(new) : length(last(parts)))
  else
    edit!(b, lo, hi, new; typing)
  end
  if fence
    # The line that closes the block is typed too. Without it, the block would
    # take the line that opens the next block as its end, and turn every block
    # after it inside out.
    at = b.caret
    edit!(b, at, at, "\n```")
    b.caret = b.anchor = at
  end
  touch!(e)
end

"The place one letter of the file before or after `p`"
neighbour(b::Buffer, (i, col)::Pos, by::Int) =
  by < 0 ? (col > 0 ? (i, letter_step(b.lines[i], col, by)) : i > 1 ? line_end(b, i - 1) : (i, col)) :
           (col < length(b.lines[i]) ? (i, letter_step(b.lines[i], col, by)) : i < length(b.lines) ? (i + 1, 0) : (i, col))

"""
The column one letter before or after `col` in `text`. A letter can be many
characters, like a flag, or an e with its accent after it.
"""
letter_step(text::AbstractString, col::Int, by::Int) = begin
  isascii(text) && return col + by
  start = 0
  for letter in graphemes(text)
    stop = start + length(letter)
    by < 0 && stop >= col && return start
    by > 0 && stop > col && return stop
    start = stop
  end
  start
end

"""
The place one letter before or after `p`. As rich text that's one
letter that shows: the place is past any markup that's in the way, and past
the whole of something that shows as one thing, like the number of a footnote.
"""
beside(b::Buffer, p::Pos, by::Int) = begin
  rich(b) || return neighbour(b, p, by)
  run = p == b.caret ? picked(b) : nothing
  # From a part that the caret is on as a whole, it's the end of the line before the part or the start of the line after it
  run === nothing || return by < 0 ? (run[1] > 1 ? line_end(b, run[1] - 1) : p) : (run[2] < length(b.lines) ? (run[2] + 1, 0) : p)
  i, col = p
  hidden, whole = unseen(b, i), wholes(b, i)
  if by < 0
    for (a, z) in hidden
      a < col <= z && (col = a)
    end
    col <= 0 && return neighbour(b, (i, 0), by)
    k = findfirst(r -> r[2] == col, whole)
    (i, k === nothing ? letter_step(b.lines[i], col, by) : whole[k][1])
  else
    for (a, z) in hidden
      a <= col < z && (col = z)
    end
    col >= length(b.lines[i]) && return neighbour(b, line_end(b, i), by)
    k = findfirst(r -> r[1] == col, whole)
    (i, k === nothing ? letter_step(b.lines[i], col, by) : whole[k][2])
  end
end

"The place one word before or after `p`"
word_step(b::Buffer, p::Pos, by::Int) = begin
  i, col = p
  chars = collect(b.lines[i])
  # As rich text, a line's text can start after characters that don't show, like the # of a heading
  (by < 0 ? col <= first_stop(b, i) : col == length(chars)) && return beside(b, p, by)
  if by < 0
    while col > 0 && !isword(chars[col]); col -= 1 end
    while col > 0 && isword(chars[col]); col -= 1 end
  else
    while col < length(chars) && !isword(chars[col+1]); col += 1 end
    while col < length(chars) && isword(chars[col+1]); col += 1 end
  end
  (i, col)
end



"The place one line up or down from the caret, which is in row `r`, column `c` of a table"
vertical(e, it::Item, (r, c), by::Int) = begin
  b = e.buf
  g = it.content::Grid
  f = g.flows[r][c]
  k, x = spot(f, b.caret[2])
  x = e.goal = something(e.goal, x)
  1 <= k + by <= length(f.lines) && return (b.caret[1], cellcol(f, k + by, x, g.cells[r][c]))
  r += by
  if r < 1
    return it.first > 1 ? line_end(b, it.first - 1) : b.caret
  elseif r > length(g.rows)
    # ↓ on the last row of a table at the end of the document starts a line below it
    it.last == length(b.lines) && edit!(b, line_end(b, it.last), line_end(b, it.last), "\n")
    return (it.last + 1, 0)
  end
  isempty(g.cells[r]) && return (g.rows[r], 0)
  c = min(c, length(g.cells[r]))
  f = g.flows[r][c]
  (g.rows[r], cellcol(f, by < 0 ? length(f.lines) : 1, x, g.cells[r][c]))
end

"The start or end of the line of the screen that the caret is on"
screen_edge(e, by::Int) = begin
  cell = cellat(e.buf, e.buf.caret)
  cell === nothing || return (e.buf.caret[1], by < 0 ? cell.lo : cell.hi)
  i, col = e.buf.caret
  f = flow(e, i)
  k, _ = spot(f, col)
  vl = f.lines[k]
  by < 0 ? (i, vl.from) : (i, k < length(f.lines) ? max(vl.from, vl.to - 1) : vl.to)
end

"""
Where a selection that grows to `p` ends. It steps over the ``` lines of a code
block that the selection didn't start in, and over the whole of a block that
shows as one thing, like a diagram or a contact, because those lines don't show.
"""
pass(b::Buffer, p::Pos, by::Int) = begin
  ks = kinds(b)
  i = p[1]
  ks[i].kind in (Kind.fence, Kind.code) || return p
  s, t = codeblock(b, i)
  s <= b.anchor[1] <= t && return p
  whole = solid(b, i)
  if whole !== nothing && whole[1] < whole[2]
    # Under a block that ends the document there's no line to go to, so the selection ends where the block does
    by > 0 && whole[2] == length(b.lines) && return line_end(b, whole[2])
    i = by < 0 ? whole[1] - 1 : whole[2] + 1
  elseif ks[i].kind == Kind.fence
    i += by
  else
    return p
  end
  1 <= i <= length(b.lines) || return p
  by < 0 ? line_end(b, i) : (i, 0)
end

"Move the caret to `p`, which was reached by going in the direction `by`. With `extend`, the selection grows to it."
move!(e, p::Pos, extend::Bool; keep_goal=false, by=0) = begin
  p = settle(e.buf, p, by)
  extend && by != 0 && (p = pass(e.buf, p, by))
  e.buf.caret = p
  extend || (e.buf.anchor = p)
  touch!(e; keep_goal)
end

"""
Take away the blocks of the page that are selected as whole blocks. Where
that would leave two empty lines together, or one at the start or the end of
the page, one of them goes too. So does a line `%%wide%%` just above them.
"""
delete_blocks!(e) = begin
  b = e.buf
  s, t = block_selection(b)
  wide_above(b.lines, s) && (s -= 1)
  bare(i) = 1 <= i <= length(b.lines) && isempty(strip(b.lines[i]))
  bare(t + 1) && (s == 1 || bare(s - 1)) ? (t += 1) : t == length(b.lines) && bare(s - 1) && (s -= 1)
  if t < length(b.lines)
    edit!(b, (s, 0), (t + 1, 0), "")
  elseif s > 1
    edit!(b, line_end(b, s - 1), line_end(b, t), "")
  else
    edit!(b, (1, 0), line_end(b, t), "")
  end
  # The caret comes to the line afresh, so in rich text it isn't left on a line that doesn't show
  b.caret = b.anchor = settle(b, (min(s, length(b.lines)), 0), 1, from=(0, 0))
  touch!(e)
end

erase!(e, to::Pos) = begin
  b = e.buf
  picked(b) === nothing || return delete_lines!(e)   # the part that the caret is on as a whole goes
  block_selection(b) === nothing || return delete_blocks!(e)   # so do blocks that are selected as whole blocks
  insheet(b, b.caret[1]) && !selecting(b) && erase_row!(e, to) && return
  cell = cellat(b, b.caret)
  # In a table, a cell's edges can't be deleted
  cell === nothing || selecting(b) || (to[1] == b.caret[1] && within(cell, to[2])) || return
  selecting(b) || (b.anchor = to)
  type!(e, "")
end

"Return starts a new line. What else it does depends on the block the caret is in."
newline!(e) = begin
  b = e.buf
  picked(b) === nothing || return enter_part!(e)   # Return gives the keyboard to the part that the caret is on
  insheet(b, b.caret[1]) && b.caret[1] == b.anchor[1] && return next_row!(e)
  isempty(rowcells(b, b.caret)) || return next_cell!(e, false, down=true)
  selecting(b) ? type!(e, "\n") : newline!(e, block(b, b.caret[1]))
end

newline!(e, block) = begin
  b = e.buf
  i, col = b.caret
  if rich(b) && kinds(b)[i].kind == Kind.heading && col <= first_stop(b, i) < length(b.lines[i])
    # As rich text, Return at the start of a heading's text moves the heading down a line
    edit!(b, (i, 0), (i, 0), "\n")
    b.caret = b.anchor = (i + 1, col)
    return touch!(e)
  end
  shut, opened = halves!(b)
  type!(e, shut * "\n" * opened)
end

# In a list or a quote, the new line carries it on
newline!(e, ::Type{<:Union{List,Quote,Paragraph}}) = begin
  b = e.buf
  i, col = b.caret
  text, line = b.lines[i], kinds(b)[i]
  k = line.kind
  col < line.prefix && return type!(e, "\n")
  lead = head(text, line.prefix)
  # The line after the one that names a callout is a line of the callout: it starts with the > and no more
  if opens_callout(line)
    shut, opened = halves!(b)
    return type!(e, shut * "\n> " * opened)
  end
  # Return on an empty list item ends the list
  # What starts the item goes as it's written. As rich text, a selection that's
  # deleted keeps what starts its line, so `type!` would leave the item there.
  if length(text) == line.prefix && k != Kind.paragraph
    edit!(b, (i, 0), (i, line.prefix), "")
    return touch!(e)
  end
  # As rich text, bold text that the new line cuts in two is bold on both lines
  shut, opened = halves!(b)
  type!(e, shut * "\n" * carry(lead, k) * opened)
end

"What starts the line after a list item or a quote that starts with `lead`: the next number, or a to-do box with no tick"
carry(lead, k::Kind) = begin
  k == Kind.todo && return replace(lead, r"\[[xX]\]" => "[ ]")
  m = k == Kind.ordered ? match(r"^(\s*)(\d+)(.*)$", lead) : nothing
  m === nothing ? lead : string(m[1], parse(Int, m[2]) + 1, m[3])
end

# In code, the new line starts under the text of the line before. It starts
# one step further in after a line that opens a block. Between a bracket and
# the one that closes it, like {} or (), or between a tag of HTML and its end,
# like <div></div>, the closing one goes to a line of its own under the line
# that opens the block, and the caret goes to the line between them.
newline!(e, ::Type{CodeBlock}) = begin
  b = e.buf
  i, col = b.caret
  line = kinds(b)[i]
  if line.kind == Kind.fence && line.level == 0 && line.lang == SHEET && col == length(b.lines[i])
    # The line that opens a sheet. Its first row starts with a place for a name.
    type!(e, "\n = ")
    b.caret = b.anchor = (i + 1, 0)
    return touch!(e)
  end
  if line.kind == Kind.fence && line.level == 0 && line.lang == SPREADSHEET && col == length(b.lines[i])
    # The line that opens a spreadsheet. Its first row starts with three cells, and the caret goes to the first.
    type!(e, "\n|  |  |  |")
    b.caret = b.anchor = (i + 1, 2)
    return touch!(e)
  end
  line.kind == Kind.fence && return type!(e, "\n")
  before = head(b.lines[i], col)
  lead = match(r"^[ \t]*", before).match   # the line's own indentation, of spaces or tabs
  opens(before, line.lang) || return type!(e, "\n" * lead)
  step = code_step(e)
  shut = block_closer(before, line.lang)
  (shut === nothing || !startswith(rest(b.lines[i], col), shut)) && return type!(e, "\n" * lead * step)
  type!(e, "\n" * lead * step * "\n" * lead)
  b.caret = b.anchor = (i + 1, length(lead) + length(step))
  touch!(e)
end

"""
One step of indentation in the code that the caret is in: as many spaces as
the settings page says, or a tab in a file that's indented with tabs (see
`tab_indented`).
"""
code_step(e) = tab_indented(e.buf) ? "\t" : indentation(e, CodeBlock)

"""
True when `b` is a file whose lines are indented with tabs: a Makefile, or a
file of code or of text with more lines that start with a tab than with a
space, like most Go files. Its Tab key types a tab, as the file's own lines have.
"""
tab_indented(b::Buffer) = begin
  b.view in (:code, :text) || return false
  file_lang(b.path) in ("makefile", "gnumakefile", "mk") && return true
  tabs = spaces = 0
  for l in Iterators.take(b.lines, 5000)
    isempty(l) && continue
    c = first(l)
    c == '\t' ? (tabs += 1) : c == ' ' && (spaces += 1)
  end
  tabs > spaces
end

const OPENERS = r"^\s*(function|if|elseif|else|for|while|let|try|catch|finally|struct|mutable struct|module|macro|quote)\b"

# The tags of HTML that hold nothing, so they have no tag that closes them
const EMPTY_TAGS = ("area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr")

const TAG_LANGS = ("html", "htm", "xhtml", "xml", "svg", "vue")   # the languages that a tag opens a block in

"""
True when the line of HTML or XML `s` ends with a tag that opens, like `<div
class="a">`, so that what's in the tag goes on the next lines. A tag that
holds nothing, like `<br>` or `<path/>`, opens nothing.
"""
opens_tag(s::AbstractString) = opened_tag(s) !== nothing

"The name of the tag that opens at the end of the line of HTML or XML `s`, like div for `<div class=\"a\">`, or nothing: see `opens_tag`"
opened_tag(s::AbstractString) = begin
  m = match(r"<([A-Za-z][\w:.-]*)[^<>]*>$", s)
  (m === nothing || endswith(s, "/>") || lowercase(m[1]) in EMPTY_TAGS) ? nothing : String(m[1])
end

"""
What closes the block that the line of code `before` opens at its end: the
bracket that closes its last bracket, like ) for (, or the start of the tag
that closes its last tag, like </div for <div>. Nothing for a line that
opens a block with no such end, like a line of Python that ends with a :.
"""
block_closer(before::AbstractString, lang::AbstractString) = begin
  s = rstrip(before)
  isempty(s) && return nothing
  last(s) in "([{" && return string(PAIRS[last(s)])
  lowercase(lang) in TAG_LANGS || return nothing
  name = opened_tag(s)
  name === nothing ? nothing : "</" * name
end

"True when a line of code that ends with `text` opens a block, so the next line goes further in"
opens(text::AbstractString, lang::AbstractString) = begin
  s = rstrip(text)
  isempty(s) && return false
  last(s) in "([{" && return true
  lowercase(lang) in ("python", "py", "yaml", "yml") && return last(s) == ':'
  lowercase(lang) in TAG_LANGS && return opens_tag(s)
  lowercase(lang) in ("julia", "jl", LIVE, RESULT) || return false
  occursin(r"\b(begin|do( [\w, ]+)?)$", s) || (occursin(OPENERS, s) && !occursin(r"\bend$", s))
end

"Where backspace deletes back to from the caret: one character, or one step of `n` of the spaces that start a line"
backstep(b::Buffer, block, n=length(STEP)) = begin
  i, col = b.caret
  indented = col > 0 && !selecting(b) && all(==(' '), head(b.lines[i], col))
  indented ? (i, col - (col - 1) % n - 1) : beside(b, b.caret, -1)
end

# In a table the spaces belong to a cell
backstep(b::Buffer, ::Type{Table}, n=0) = beside(b, b.caret, -1)

# In code, a bracket that you type comes with the bracket that closes it, and
# the caret stays between the two. A quote comes with the quote that ends the
# string. This is so in a file of code and in a code block of a page.
#
#   - The closing one only comes where it can't join a word: at the end of the
#     line, or before a space, a comma or another closing bracket.
#   - A closing bracket or a quote that you type where the same one already is
#     goes over that one. So `f(x)` typed one key after another is `f(x)`.
#   - With text selected, a bracket or a quote goes round the text, and the
#     text stays selected. This is so anywhere on a page, in its words and in
#     a sum among them too, and not only in code.
#   - A quote that's typed in a string ends the string, and comes alone. A ' after
#     a name is Julia's transpose, or the ' of a word like "don't", and comes alone too.
#   - A third quote after two makes the six quotes of a string of several lines.
#   - ⌫ between the two of a pair that has nothing in it takes both away.

const PAIRS = Dict('(' => ')', '[' => ']', '{' => '}', '"' => '"', '\'' => '\'')
const CLOSING = Set(values(PAIRS))

"True when line `i` is code that's typed as text. A row of a sheet or a spreadsheet is typed as a cell."
typed_code(b::Buffer, i::Int) = (k = kinds(b)[i]; k.kind == Kind.code && k.lang != CELL_LANG && !insheet(b, i) && !inspread(b, i))

"How many quotes in `text` start or end a string. One after a \\ is a character of its string."
quotes(text::AbstractString) = count(r"(?<!\\)\"", text)

"The first and the last line of the code that line `i` is in: the whole file, in a file of code or of text, or the lines inside a code block"
code_span(b::Buffer, i::Int) =
  b.view in (:code, :text) ? (1, length(b.lines)) : indented_code(kinds(b)[i]) ? codeblock(b, i) : codeblock(b, i) .+ (1, -1)

"True when line `i` up to `before` is inside a string of several lines: an odd number of \"\"\" come before it in its code"
in_long_string(b::Buffer, i::Int, before::AbstractString) = begin
  top = code_span(b, i)[1]
  isodd(sum(l -> count("\"\"\"", l), @view(b.lines[top:i-1]), init=0) + count("\"\"\"", before))
end

"""
Type the character `c` at the caret, as code does: a bracket or a quote comes
with the one that closes it. With text selected, anywhere on the page, the two
go round it. It returns false, and types nothing, where `c` is typed as any
other character is.
"""
pair!(e, c::Char) = begin
  b = e.buf
  picked(b) === nothing || return false
  lo, hi = minmax(b.caret, b.anchor)
  close = get(PAIRS, c, nothing)
  if lo != hi
    # A bracket or a quote goes round the text that's selected, and the text stays selected
    close === nothing && return false
    back = b.caret < b.anchor
    edit!(b, lo, hi, c * excerpt(b, lo, hi) * close)
    from, to = (lo[1], lo[2] + 1), (hi[1], hi[2] + (lo[1] == hi[1]))
    b.anchor, b.caret = back ? (to, from) : (from, to)
    touch!(e)
    return true
  end
  typed_code(b, lo[1]) || return false
  i, col = lo
  before, after = head(b.lines[i], col), rest(b.lines[i], col)
  next = isempty(after) ? nothing : first(after)
  if next == c && c in CLOSING
    # The one that closes is already here, so the caret goes over it
    b.caret = b.anchor = (i, col + 1)
    touch!(e)
    return true
  end
  close === nothing && return false
  # Before a word, the one that closes would have to be moved to the word's end by hand
  roomy = next === nothing || isspace(next) || next in ")]},;:" || (c in "([{" && next == '"')
  roomy || return false
  if c == '"' && endswith(before, "\"\"") && !endswith(before, "\"\"\"")
    # The third quote of three. It starts a string of several lines, or it ends the one that the caret is in.
    in_long_string(b, i, chop(before, tail=2)) && return false
    close = "\"\"\""
  elseif c == '"'
    isodd(quotes(before)) && return false   # this quote ends a string
  elseif c == '\'' && !isempty(before)
    prev = last(before)
    (isnamechar(prev) || prev in ")]}'") && return false
  end
  edit!(b, lo, lo, c * close, typing=true)
  b.caret = b.anchor = (i, col + 1)
  touch!(e)
  true
end

"True when the caret is in code between a bracket or a quote and the one that closes it, with nothing between them"
in_empty_pair(b::Buffer) = begin
  i, col = b.caret
  line = b.lines[i]
  (!selecting(b) && 0 < col < length(line) && typed_code(b, i)) || return false
  at = nextind(line, 0, col)
  get(PAIRS, line[at], nothing) == line[nextind(line, at)]
end

# In code, the two brackets that the caret is between glow: the nearest ( [
# or { before the caret that's still open there, and the bracket that closes
# it. The two can be on different lines. Each has a soft light in its own
# shape, in the colour of a link, and two that touch have one light.
#
#   - A bracket in a string or a comment isn't one of the code's brackets. With
#     the caret in a string or a comment, the brackets are the ones in the
#     strings or the comments of the caret's line.
#   - A bracket that's closed by another kind of bracket doesn't glow.
#   - A row of a sheet is code of its own, so its brackets are only those of its
#     expression.
#   - Nothing glows while text is selected.

const PAIR_REACH = 2000   # lines. A bracket that's further from the caret than this isn't looked for.
const OPENING, ENDING = "([{", ")]}"

"What each character of line `i` is a part of: :code, :string or :comment"
parts_of(b::Buffer, i::Int) = begin
  out = Symbol[]
  for t in tokens(b.lines[i], shared_lang(kinds(b)[i].lang), look_in_block(b, i))
    k = t.kind in (:string, :comment) ? t.kind : :code
    for _ in 1:length(t.text)
      push!(out, k)
    end
  end
  out
end

"""
The brackets of `text` that are in its `part`: :code, :string or :comment. Each
is the number of its character and the character, or it's nothing when there
are none. `text` is the end of a line, after the line's first `pos` characters.
`open` is what `tokens` needs for it.
"""
line_brackets(text::AbstractString, lang::String, part::Symbol, pos::Int=0, open::Char='\0') = begin
  any(c -> c in "()[]{}", text) || return nothing
  out = Tuple{Int,Char}[]
  for t in tokens(text, lang, open)
    k = t.kind in (:string, :comment) ? t.kind : :code
    if k == part
      for c in t.text
        pos += 1
        (c in OPENING || c in ENDING) && push!(out, (pos, c))
      end
    else
      pos += length(t.text)
    end
  end
  isempty(out) ? nothing : out
end

"""
The places of the two brackets that the caret is between, in code: the one that
opens and the one that closes. Nothing when the caret isn't between two.
"""
bracket_pair(b::Buffer) = begin
  i, col = b.caret
  row = insheet(b, i)
  (!selecting(b) && picked(b) === nothing && (row || typed_code(b, i))) || return nothing
  ks = kinds(b)
  # The code of a row of a sheet is Julia, and starts after the row's name
  start = row ? sheetcells(b.lines[i])[end].lo : 0
  col < start && return nothing
  lang_of(l) = row ? "julia" : shared_lang(ks[l].lang)
  code(l) = row ? rest(b.lines[l], start) : b.lines[l]
  # Find the part (:code, :string, :comment) before and after `col` without allocating a per-char Vector{Symbol}
  before = :code
  after = :code
  pos = start
  for t in tokens(code(i), lang_of(i), row ? '\0' : look_in_block(b, i))
    k = t.kind in (:string, :comment) ? t.kind : :code
    n = length(t.text)
    if col > pos && col <= pos + n
      before = k
    end
    if col + 1 > pos && col + 1 <= pos + n
      after = k
    end
    pos += n
  end
  col = min(col, pos)   # a caret that a change left past the end of its line is at the end
  col >= pos && (after = before == :comment ? :comment : :code)
  # At the edge of a string, the caret is in the code
  part = before == after ? before : :code
  top, bottom = row ? (i, i) : code_span(b, i)
  top, bottom = part == :code ? (max(top, i - PAIR_REACH), min(bottom, i + PAIR_REACH)) : (i, i)
  # The characters of line `l` that are brackets of the caret's part, or nothing when it has none
  brackets(l) = line_brackets(code(l), lang_of(l), part, start, row ? '\0' : look_in_block(b, l))
  open = nothing
  closed = Char[]   # the brackets between the caret and here that close one before here
  for l in i:-1:top
    found = brackets(l)
    found === nothing && continue
    for (k, c) in Iterators.reverse(found)
      l == i && k > col && continue
      if c in ENDING
        push!(closed, c)
      elseif isempty(closed)
        open = (l, k - 1, c)
        break
      elseif closed[end] == PAIRS[c]
        pop!(closed)
      end
    end
    open === nothing || break
  end
  open === nothing && return nothing
  opened = Char[]   # what closes the brackets that open between the caret and here
  for l in i:bottom
    found = brackets(l)
    found === nothing && continue
    for (k, c) in found
      l == i && k <= col && continue
      if c in OPENING
        push!(opened, PAIRS[c])
      elseif isempty(opened)
        return c == PAIRS[open[3]] ? ((open[1], open[2]), (l, k - 1)) : nothing
      elseif opened[end] == c
        pop!(opened)
      end
    end
  end
  nothing
end

"What a window keeps of the brackets that the caret is between"
@def mutable struct BracketsState
  pair::Union{Nothing,Tuple} = nothing   # the text and the place of the caret that the brackets were last looked for at, and what was found
end

"The two brackets that the caret is between. They're looked for once for each place of the caret in each version of the text."
caret_pair(e) = begin
  b = e.buf
  key = (b.path, b.version, b.caret, b.anchor)
  s = state_of(e, BracketsState)
  kept = s.pair
  kept !== nothing && kept[1] == key && return kept[2]
  found = bracket_pair(b)
  s.pair = (key, found)
  found
end

"""
The runs of text that glow for the two brackets at `found`: the line of each,
and its columns. Two brackets with nothing between them are one run, so they
have one light.
"""
bracket_runs((open, close)) =
  open[1] == close[1] && close[2] == open[2] + 1 ? [(open[1], open[2], open[2] + 2)] : [(i, col, col + 1) for (i, col) in (open, close)]

"""
Where the brackets at `found` are written on the screen: the text of each run
of them with its face, where its left end is from the left of the page's text,
and where the line that it stands on is from the top. A bracket that's scrolled
off the screen isn't there.
"""
bracket_glyphs(e, found) = begin
  out = Tuple{SubString{String},Face,px,px}[]
  isempty(e.shown) && return out
  first_line = e.layout[first(e.shown)].first
  last_line = e.layout[last(e.shown)].last
  for (i, from, to) in bracket_runs(found)
    (first_line <= i <= last_line) || continue
    it = item(e, i)
    f, left, top = it.content, 0px, it.top
    if f isa Sheet
      # In a sheet, they're in the expression of their row
      s, r = f, findfirst(==(i), f.rows)
      r === nothing && continue
      f, x = cellflow(s, r, length(s.cells[r]))
      left, top = item_room(e, it)[1] + x, it.top + row_top(s, r)
    elseif !(f isa Flow && it.first == i)
      continue
    end
    for (k, vl) in enumerate(f.lines), seg in vl.segs
      lo, hi = max(from, seg.col), min(to, seg.col + seg.n)
      (hi > lo && seg.node === nothing && !seg.atomic) || continue
      words = SubString(seg.text, nextind(seg.text, 0, lo - seg.col + 1), nextind(seg.text, 0, hi - seg.col))
      push!(out, (words, seg.face, left + seg.x + inset(seg, lo - seg.col), top + line_top(f, k) + (vl.high + capital(seg.face)) / 2))
    end
  end
  out
end

"""
Make the two brackets that the caret is between glow: a soft light in the shape
of each bracket, and the bracket over it in the light's colour. The page's text
is at `ui`.
"""
glow_bracket_pair(ctx, e, ui) = begin
  b = e.buf
  (caretless(b) || readonly(b)) && return
  w = window_of(e)
  (w !== nothing && w.focus === e) || return   # as the caret does, the light shows while the page has the keyboard
  found = caret_pair(e)
  found === nothing && return
  light, lit = ink(tint(colours.accent, 0.65)), ink(colours.accent)
  blur = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, 1.5f0, true)
  Skia.sk_paint_set_maskfilter(light, blur)
  for (words, face, x, y) in bracket_glyphs(e, found)
    # The light is drawn twice, since a bracket is thin
    for paint in (light, light, lit)
      write_ink(ctx, words, num(ui.left + x), num(ui.top + y), face, paint)
    end
  end
  Skia.sk_maskfilter_unref(blur)
  Skia.sk_paint_delete(light)
  Skia.sk_paint_delete(lit)
end

"The first and last line that the selection touches. A selection that ends at the start of a line doesn't touch that line."
touched(b::Buffer) = begin
  run = picked(b)
  run === nothing || return run   # all the lines of the part that the caret is on as a whole
  lo, hi = minmax(b.caret, b.anchor)
  (lo[1], hi[2] == 0 && hi[1] > lo[1] ? hi[1] - 1 : hi[1])
end

"""
Tab moves text in, and shift-Tab moves it back out. With text selected, they
move each line that the selection is on. With none, what they move depends on
the block the caret is in.
"""
indent!(e, out::Bool) = begin
  b = e.buf
  insheet(b, b.caret[1]) && return sheet_tab!(e, out)
  isempty(rowcells(b, b.caret)) || return next_cell!(e, out)
  selecting(b) ? indent_lines!(e, out) : indent!(e, out, block(b, b.caret[1]))
end

indent!(e, out::Bool, block) = out ? nothing : type!(e, STEP)

# In code, Tab goes to the next step, and shift-Tab moves the line out. In a file that's indented with tabs, a step is a tab.
indent!(e, out::Bool, ::Type{CodeBlock}) = begin
  out && return indent_lines!(e, out)
  tab = code_step(e)   # as many spaces as the settings page says, or a tab
  type!(e, tab == "\t" ? tab : " " ^ (length(tab) - e.buf.caret[2] % length(tab)))
end

"In a list, Tab moves the item in and shift-Tab moves it back out"
indent!(e, out::Bool, ::Type{List}) = indent_lines!(e, out)

"""
Where each of the lines `s` to `t` of a block of code takes a step: after the
indent that makes it code, so no line moves out of its block. It's nothing for
a line that stays, like one that opens or closes the block.
"""
code_steps(b::Buffer, s::Int, t::Int) =
  Union{Int,Nothing}[k.kind != Kind.code ? nothing : indented_code(k) ? k.prefix : 0 for k in view(kinds(b), s:t)]

"""
Where each of the lines `s` to `t` of the page takes a step, or nothing for a
line that stays. The items of a list and the lines of text move. What's
indented under an item, like a block of code, moves when the item does, so it
stays in the item. Anything else stays, since a heading with spaces before it
is no heading, and code with more of them is other code.
"""
text_steps(b::Buffer, s::Int, t::Int, out::Bool) = begin
  ks = kinds(b)
  item = nothing   # whether the item that the line is under moves, or nothing under none that's selected
  fence = false    # whether the line that opened the block of code moves
  map(s:t) do i
    line, text = ks[i], b.lines[i]
    inset = startswith(text, r"[ \t]")
    moves = if line.kind in LISTED
      item = !out || inset
    elseif (line.kind == Kind.code && !indented_code(line)) || (line.kind == Kind.fence && line.level == 1)
      fence
    elseif inset
      something(item, line.kind == Kind.paragraph)
    else
      line.kind == Kind.blank || is_more(text, line, i == 1 ? nothing : ks[i-1]) || (item = nothing)
      !out && line.kind == Kind.paragraph
    end
    line.kind == Kind.fence && line.level == 0 && (fence = moves)
    moves ? 0 : nothing
  end
end

"How many characters of `step` the line `text` starts with. A tab is a whole step, whichever way the step is written."
step_in(text::AbstractString, step::AbstractString) =
  startswith(text, '\t') ? 1 : step == "\t" ? 0 : findfirst(!=(' '), first(text, length(step)) * ".") - 1

"""
Move the lines from `s` in by `step`, or with `out` back out by as much of
`step` as each starts with. `steps` has the column where each line takes the
step, or nothing for a line that stays. A line with nothing in it stays too. The
caret and the selection keep their place in the text.
"""
shift_lines!(e, out::Bool, step::AbstractString, s::Int, steps) = begin
  b = e.buf
  caret, anchor, whole = b.caret, b.anchor, block_selection(b)
  t = s + length(steps) - 1
  new = b.lines[s:t]
  moved((i, col), at, from, n) = i == at ? (i, max(from, col + n)) : (i, col)
  for (k, from) in enumerate(steps)
    (from === nothing || isempty(new[k])) && continue
    text = rest(new[k], from)
    n = out ? -step_in(text, step) : length(step)
    n == 0 && continue
    new[k] = head(new[k], from) * (out ? rest(text, -n) : step * text)
    caret, anchor = moved(caret, s + k - 1, from, n), moved(anchor, s + k - 1, from, n)
  end
  new == view(b.lines, s:t) && return
  out || !makes_code(b, s, new) || return
  edit!(b, (s, 0), line_end(b, t), join(new, '\n'))
  b.caret, b.anchor = caret, anchor
  # Blocks that are selected as whole blocks stay selected that way
  whole === nothing || select_blocks!(b, whole...)
  touch!(e)
end

"""
True when the lines `new`, in place of as many lines of the page from `s`,
would make code of a line that's text now, as four spaces under an empty line
do. A list or a paragraph can only move in as far as it's still one.
"""
makes_code(b::Buffer, s::Int, new) = begin
  (b.view == :markdown && !foreign(b.path)) || return false
  ks = kinds(b)
  lines = copy(b.lines)
  lines[s:s+length(new)-1] = new
  then = classify(lines)
  any(i -> indented_code(then[i]) && !indented_code(ks[i]), s:s+length(new)-1)
end

"""
What ⌘] and ⌘[ do: they move the lines that the caret or the selection is on
in or out a step, wherever the caret is in the line. In code a step is the
indent that the settings page gives, and in a list it's a level of the list. A
line of text moves only when some of it is selected.
"""
indent_lines!(e, out::Bool) = begin
  b = e.buf
  picked(b) === nothing || return   # the caret is on a part as a whole, like a chart, and not in its lines
  i = b.caret[1]
  s, t = touched(b)
  kind = block(b, i)
  if kind === CodeBlock && (code = codeblock(b, i); code[1] <= b.anchor[1] <= code[2])
    shift_lines!(e, out, code_step(e), s, code_steps(b, s, t))
  elseif kind === List || selecting(b)
    shift_lines!(e, out, STEP, s, text_steps(b, s, t, out))
  end
end

# ⌘] and ⌘[ have a use only on a page that you can change. On one that you can't, the keys go to another
# command that has them, if code from the startup page added one. See `command_here`.
works_here(e, ::Union{Val{:indent_line},Val{:outdent_line}}) = !readonly(e.buf) && !e.buf.fixed

"""
Go to the next cell of a table and select what's in it, or with `back` the one
before. With `down`, go to the same cell of the next row. Going on from the end
of the table adds a row.
"""
next_cell!(e, back::Bool; down=false) = begin
  b = e.buf
  i, col = b.caret
  rows = gridrows(b, i)
  r = findfirst(==(i), rows)
  cs = rowcells(b, b.caret)
  c = nearest(cs, col)
  if down
    r += 1
  elseif back
    c -= 1
    c < 1 && (r -= 1; c = 0)
  else
    c += 1
    c > length(cs) && (r += 1; c = 1)
  end
  r < 1 && return
  if r > length(rows)
    t = last(rows)
    edit!(b, line_end(b, t), line_end(b, t), "\n|" * repeat("  |", maximum(i -> length(rowcells(b, (i, 0))), rows)))
    push!(rows, t + 1)
  end
  cs = rowcells(b, (rows[r], 0))
  isempty(cs) && return move!(e, (rows[r], 0), false)
  cell = cs[c == 0 ? length(cs) : min(c, length(cs))]
  b.anchor, b.caret = (rows[r], cell.lo), (rows[r], cell.hi)
  touch!(e)
end

"Put `mark` around the selection, or take it away if it's there already"
surround!(e, mark::String) = begin
  b = e.buf
  picked(b) === nothing || return
  lo, hi = selection(b)
  lo[1] == hi[1] || return
  if rich(b)
    # As rich text, each end of a selection can be on either side of markup that doesn't show. A selection
    # of all the text that `mark` marks is that text, whichever side its ends are on.
    _, ss = richspans(b, lo[1])
    hidden = unseen(b, lo[1])
    for (o, c) in markpairs(ss)
      ss[o].text == mark || continue
      from, to = ss[o].col + length(mark), ss[c].col
      opens = findfirst(r -> r[1] <= ss[o].col && from <= r[2], hidden)
      closes = findfirst(r -> r[1] <= to && to + length(mark) <= r[2], hidden)
      (opens === nothing || closes === nothing) && continue
      hidden[opens][1] <= lo[2] <= hidden[opens][2] && hidden[closes][1] <= hi[2] <= hidden[closes][2] || continue
      lo, hi = (lo[1], from), (hi[1], to)
      break
    end
  end
  i, n = lo[1], length(mark)
  line = b.lines[i]
  inner = rest(head(line, hi[2]), lo[2])
  if lo[2] >= n && rest(head(line, lo[2]), lo[2] - n) == mark && head(rest(line, hi[2]), n) == mark
    edit!(b, (i, lo[2] - n), (i, hi[2] + n), inner)
    b.anchor, b.caret = (i, lo[2] - n), (i, hi[2] - n)
  else
    edit!(b, lo, hi, mark * inner * mark)
    b.anchor, b.caret = (i, lo[2] + n), (i, hi[2] + n)
  end
  touch!(e)
end

"""
Copy what's selected. With several selections, each one's text goes on a line
of its own, in the order of the page. With none, the part that the caret is on
as a whole, like a board or a picture, is copied as its lines. A whole block
pastes in another page as a part of this one: see "a block that's copied
pastes as a part of its page". Rows of a sheet paste as a sheet: see "rows
that are copied from a sheet paste as a sheet". Whole blocks are copied with
the line `%%wide%%` just above them, so a wide table is still wide where it's pasted.
"""
copy_selection!(e) = begin
  b = e.buf
  run = picked(b)
  (selecting(b) || run !== nothing) && write_blocks!(e)   # a block that a file defines is copied as what it holds now
  spans = selecting(b) ? [selection(b)] : Tuple{Pos,Pos}[]
  with_others(() -> selecting(b) && push!(spans, selection(b)), b)
  isempty(spans) && run !== nothing && push!(spans, ((run[1], 0), line_end(b, run[2])))
  isempty(spans) && return false
  text = join((copied_text(b, s...) for s in sort(spans)), "\n")
  whole = run === nothing ? block_selection(b) : run
  whole !== nothing && wide_above(b.lines, whole[1]) && (text = WIDE_MARK * "\n" * text)
  span = length(spans) == 1 ? only(spans) : nothing
  copied!(e, span, text)
  copied_rows!(e, span, text)
  copy_text!(e, text)
end

"""
Put what the clipboard holds into the text at the caret. Files that were
copied in the Finder go in the way a dropped file does: a picture shows as a
picture, and a video, a sound, a PDF or any other file as a path that shows
what's in the file. A picture that was copied as itself, like a screenshot, is
written to a file in the media folder beside the document first. So is a PDF,
a sound or a video that was copied as itself. Anything else is pasted as text.

A file in a folder for temporary files is copied to that media folder,
and the copy is what goes in. An app that takes screenshots puts its picture
on the clipboard as a file like that, and macOS removes the file later.
"""
paste!(e) = begin
  part = owner_of(e)
  part isa PaneField && return paste_for_agent!(part.pane, e)
  # Words that wait for an agent take text. A picture goes with words while you type them in the field.
  part isa PaneWaiting && return each_selection!(() -> type!(e, replace(Sys.isapple() ? Pasteboard.text() : clipboard(), "\r\n" => "\n", '\r' => '\n', '\t' => "  ")), e)
  b = e.buf
  paths = Pasteboard.files()
  if isempty(paths)
    text = Sys.isapple() ? Pasteboard.text() : clipboard()
    # A whole block that was copied from another page goes in as a part of that page
    link = pasted_part(e, text)
    link === nothing || return paste_part!(e, link)
    # Rows that were copied from a sheet go in as a sheet, or join the sheet that the caret is in
    rows = pasted_rows(e, text)
    rows === nothing || return paste_rows!(e, rows.rows; rows.wide)
    # A contact that was copied in the Contacts app goes in as a block of contacts
    list = copied_contacts(e, text)
    isempty(list) || return paste_contacts!(e, list)
    # A picture that's copied from a web page comes with its address as text, and the picture is what's wanted
    found = isempty(strip(text)) || occursin(r"^\s*\w+://\S+\s*$", text) ? Pasteboard.media() : nothing
    path = found === nothing ? nothing : keep_pasted(e, found...)
    path === nothing && return each_selection!(() -> type!(e, pasted_code(b, replace(text, "\r\n" => "\n", '\r' => '\n', '\t' => "  "))), e)
    paths = [path]
  end
  paths = [passing(e, p) ? something(keep_copy(e, p), p) : p for p in paths]
  selecting(b) && type!(e, "")
  put_files!(e, paths, settle(b, b.caret))
end





"A path in `dir` that no file has yet: `stem` and `ext`, with a number after the stem if that name is taken"
unused(dir, stem, ext) = begin
  path = joinpath(dir, stem * ext)
  n = 1
  while ispath(path)
    path = joinpath(dir, "$stem-$(n += 1)$ext")
  end
  path
end





zoom!(e, z) = (e.zoom = clamp(z, 0.6, 2.5); save_settings!(e); rerun!(e, :zoom); restyle!(e))

"The size of the page's text, to the nearest pixel"
text_size(e) = round(Int, TEXT_SIZE.value * e.zoom)
# The page's text is a whole number of pixels tall, so the settings page can show its size as a number
"The zoom that makes the page's text `size` pixels tall. Sizes are whole numbers from 11 to 42."
zoom_for(size) = clamp(round(Int, size), 11, 42) / TEXT_SIZE.value

"The one after `x` in `list`, going back to the start after the last"
after(list, x) = list[mod1(findfirst(==(x), list) + 1, length(list))]

const SLIDE_TIME = 0.25   # seconds for the sidebar to slide in or out

"""
Show the sidebar if it's hidden, or hide it. It slides from where it is now.
In agent mode it's at the left of the agent's pane, and the window grows by
its width where the screen has room: see `sidebar_room!`.
"""
toggle_panel!(e) = begin
  e.slid_from = opened(e)
  e.slid = time()
  e.panel = !e.panel
  agent_shows(e) && sidebar_room!(e)
  e.panel
end

"""
In agent mode, make the window of `e` wider by the sidebar's width as the
sidebar opens, at the window's left edge. So the agent's pane and the page's
card keep their widths, and they stay where they are on the screen, as far
as the screen allows. As the sidebar closes, the window gives back what it
grew by. The sidebar is then there or gone at once, with no slide, as the
window's new size is. A window that can't grow, like one that fills a
screen, stays as it is: there the pane and the card give the sidebar its room.
"""
sidebar_room!(e) = begin
  w = window_of(e)
  (w === nothing || e.full_screen) && return nothing
  wide, tall = w.size
  x, y = w.position
  if e.panel
    screen = w.screen
    grow = px(round(num(clamp(screen.size[1] - wide, 0px, clamp(e.side, PANEL_MIN, PANEL_MAX)))))
    grow > 0px || return nothing
    left = px(round(num(clamp(x - grow, screen.position[1], max(screen.position[1], screen.position[1] + screen.size[1] - wide - grow)))))
    state_of(e, AgentMode).grew = (grew=grow, moved=left - x)
    w.position = typeof(w.position)(left, y)
    w.size = typeof(w.size)(wide + grow, tall)
  else
    mode = state_of(e, AgentMode)
    was, mode.grew = mode.grew, nothing
    was === nothing && return nothing
    w.size = typeof(w.size)(max(wide - was.grew, 400px), tall)
    w.position = typeof(w.position)(x - was.moved, y)
  end
  e.slid = 0.0
  empty!(e.flows)   # the page's text is as wide as its new place allows
  nothing
end

sliding(e) = time() - e.slid < SLIDE_TIME

"How far a slide from `from` to `to` that started at the time `at` has gone. It takes `take` seconds."
eased(from, to, at; take=SLIDE_TIME) = begin
  t = (time() - at) / take
  t < 1 || return to
  t = t < 0.5 ? 4t^3 : 1 - (2 - 2t)^3 / 2   # slow at the start and the end
  from + (to - from) * t
end

"How far the sidebar is open, from 0 to 1"
opened(e) = eased(e.slid_from, e.panel ? 1.0 : 0.0, e.slid)

"Do `f` with each of the other selections in the main one's place, then put the main one back. It's for drawing them."
with_others(f, b::Buffer) = begin
  list = copy(others(b))
  isempty(list) && return
  main, many = (b.anchor, b.caret), b.many
  b.many = true
  try
    for s in list
      b.anchor, b.caret = s
      f()
    end
  finally
    b.anchor, b.caret = main
    b.many = many
  end
end
