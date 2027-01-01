# A JSON file as a tree
#
# A JSON file shows as a tree of its values, as the inspector of a `ui` block
# shows a Julia value. The first row is the file's whole value, so you can see
# whether the file holds an object or a list. Each key of an object, and each
# item of a list, is a row, a step in from the row of what holds it. The row
# of an object or a list has an arrow, and a click on the row opens it or
# closes it. ⌥-click opens or closes everything in it too. A closed one shows
# on its row what it holds, as much as the row has room for. An open one says
# how many keys or items it has, in its brackets: {3 keys} or [22 items]. At
# first the tree is open as far as about a window of rows goes. The place of
# an item in its list counts from 0, as JSON's own tools count it.
#
# A click also chooses the row and gives the tree the keyboard. Then ↑ and ↓
# go from row to row, → opens a row or goes into it, ← closes it or goes to
# the row that holds it, and Return opens or closes it. ⌘C copies the value of
# the row: a string as its text, and an object or a list as JSON. Esc gives
# the keyboard back to the page.
#
# The tree is the file at its highest level, as the graphics are of a page. ⌘E
# goes down a level to the file's text, which you can select and search, and
# ⌘E again goes back up to the tree, open as it was. The file has two more
# levels under its text: its bytes in hexadecimal, and under those its bits.
# The ladder in the top bar opens into a slider with a stop for each of the
# four levels. See "the slider of the levels". From its bits to its bytes to
# its text, the window stays at the same place in the file. A file that isn't
# JSON after all, and one bigger than MOST_JSON, only shows as text.
#
# Only the rows that are in the window are made, so a long tree costs no more
# to draw than a short one.
#
# A TOML file shows as the same tree, with its tables as objects. Its keys
# are in the order that the file has them, and a date or a time shows as the
# file writes it, in the colour of a number. ⌘C copies a row's value as TOML.
# See files/toml.jl.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe window_of focus handled rect ishovered cursor Icon
@use "./sheet" parts shown
@use "github.com/jkroso/JSON.jl" JSONObject JSONNumber json_value write_json
@use "../term/view" => Terms
@use "../video/view" => Videos
@use "../image/view" => Images
@use "../pasteboard" => Pasteboard
@use "github.com/jkroso/URI.jl/FS" => FS
@use "../base" exports...
@use "./sketch_view" exports...
@use "./csv_view" exports...
@use "../term/terminal_view" term_page
@use "../files/pictures" pdf_page
@use "../files/toml" exports...
@use "../files/whole_file" write_whole

export JSONS, TOMLS, TREES, toml_value, toml_copy, MOST_JSON, JSON_STEP, JSON_ARROW, JSON_PAD, MOST_STRING, JSON_READ, json_of, json_page,
       json_items, json_length, json_holder, json_count, json_copy, JSONRow, JSONTree, plant!, json_rows,
       json_rows!, json_opened, json_toggle!, json_each, json_row_h, json_face, json_words, json_quoted,
       json_brief, json_peek, json_shown, json_under, json_row, json_choose!, file_level!, place_in_file,
       line_of_byte, byte_place, byte_at

const JSONS = (".json", ".geojson")
"The kinds of file whose values show as a tree: JSON files and TOML files"
const TREES = (JSONS..., TOMLS...)
const MOST_JSON = 32_000_000   # bytes. A bigger JSON file only shows as text.
const JSON_STEP = 18px         # how far in each level of the tree is
const JSON_ARROW = 16px        # the room for the arrow of an object or a list
const JSON_PAD = 6px           # between the ends of a row's highlight and its text
const MOST_STRING = 2000       # characters. A longer string stops there on its row.

"What each JSON file that was read holds, with when the file had last changed then. Only the last few are kept."
const JSON_READ = Dict{String,Tuple{Float64,Any}}()

"""
What the JSON file or the TOML file at `path` holds, as JSON values, or nothing
if it isn't JSON or TOML or is bigger than MOST_JSON. A file is read once, and
again when it changes.
"""
json_of(path) = begin
  at = mtime(path)
  kept = get(JSON_READ, path, nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  toml = lowercase(splitext(path)[2]) in TOMLS
  value = 0 < filesize(path) <= MOST_JSON ? (try toml ? toml_value(read(path, String)) : json_value(read(path)) catch; nothing end) : nothing
  length(JSON_READ) >= 4 && empty!(JSON_READ)
  JSON_READ[path] = (at, value)
  value
end

"True when the page shows a JSON file or a TOML file that can show as a tree: as the tree, or at a level under it, as the file's text, its bytes in hexadecimal or its bits"
json_page(b::Buffer) = b.view in FILE_VIEWS && lowercase(splitext(b.path)[2]) in TREES && isfile(b.path) && json_of(b.path) !== nothing

json_items(o::JSONObject) = zip(o.keys, o.values)
json_items(l::Vector{Any}) = zip(0:length(l)-1, l)
"How many keys or items `v` has. A value that's neither an object nor a list has none."
json_length(o::JSONObject) = length(o.keys)
json_length(l::Vector{Any}) = length(l)
json_length(_) = 0
json_holder(v) = v isa JSONObject || v isa Vector{Any}

"How many keys or items `v` has, in words"
json_count(o::JSONObject) = (n = length(o.keys); "$(commas(n)) key$(n == 1 ? "" : "s")")
json_count(l::Vector{Any}) = (n = length(l); "$(commas(n)) item$(n == 1 ? "" : "s")")

"What ⌘C copies of `v`: a string as its text, and any other value as JSON"
json_copy(v::AbstractString) = String(v)
json_copy(v) = sprint(write_json, v, 0)

"A row of a JSON file's tree: how many steps in it is, the key of its value or its place in its list, and its value"
struct JSONRow
  depth::Int
  key::Union{Nothing,String,Int}
  value::Any
end

"The tree of the JSON file at `path`"
@def mutable struct JSONTree <: SemanticUI
  path::String = ""
  root::Any = nothing
  open::IdDict{Any,Bool} = IdDict{Any,Bool}()   # the objects and the lists that are open
  rows::Vector{JSONRow} = JSONRow[]             # the rows that show, worked out again when one opens or closes
  chosen::Int = 0                               # the row that the arrow keys are on, or 0 for none
end

"""
Show the tree of `root`, open as far as about `most` rows go. The top object
or list is always open. Then each level opens as a whole while there's room
for all of it.
"""
plant!(t::JSONTree, root, most=60) = begin
  t.root, t.chosen = root, 0
  empty!(t.open)
  level = json_holder(root) ? Any[root] : Any[]
  count = 0
  while !isempty(level)
    n = sum(json_length, level)
    count > 0 && count + n > most && break
    foreach(v -> t.open[v] = true, level)
    count += n
    level = Any[x for v in level for (_, x) in json_items(v) if json_length(x) > 0]
  end
  t.rows = json_rows(t)
  t
end

"""
The rows that show. The first is the file's whole value, so a file that holds
a list shows that it's a list, and with that row closed the tree is that one
row. Under each object or list that's open are the rows of its keys or items.
"""
json_rows(t::JSONTree) = json_rows!(JSONRow[], t.open, 0, nothing, t.root)
json_rows!(rows, open, depth, key, value) = begin
  push!(rows, JSONRow(depth, key, value))
  if json_holder(value) && get(open, value, false)
    for (k, x) in json_items(value)
      json_rows!(rows, open, depth + 1, k, x)
    end
  end
  rows
end

"True when row `i` is an object or a list that's open"
json_opened(t::JSONTree, i) = (v = t.rows[i].value; json_holder(v) && get(t.open, v, false))

"Open row `i` if it's closed, or close it. With `all`, everything in it opens or closes with it."
json_toggle!(t::JSONTree, i; all=false) = begin
  v = t.rows[i].value
  json_length(v) > 0 || return t
  shut = json_opened(t, i)
  set!(x) = shut ? delete!(t.open, x) : (t.open[x] = true)
  all ? json_each(set!, v) : set!(v)
  t.rows = json_rows(t)
  t
end

"Call `f` on `v` and on each object and list in it that has something in it"
json_each(f, v) = begin
  json_length(v) > 0 || return
  f(v)
  for (_, x) in json_items(v)
    json_each(f, x)
  end
end

"How far apart the rows of the tree are: as far as the lines of the file's text"
json_row_h(e) = code_size(e) * 1.5 / CODE_SCALE

"The face of the tree's text: the font of code, in `colour`"
json_face(e, colour=colours.ink) = Face(codefont(), codestyle(), code_size(e), colour, false)

"Words of the tree, in `colour`. Each is in a box, so it's as wide as it is and no wider."
json_words(e, s, colour) = Box(height(grow=grow), Alignment.Center,
  Text(s, size=code_size(e), family=codefont(), subfamily=codestyle(), color=colour, wrap=WrapMode.none))

"`s` as a string of JSON, in its quotes, no longer than `room` characters. A longer one stops with an …"
json_quoted(s, room) = begin
  q = sprint(write_json, length(s) > MOST_STRING ? first(s, MOST_STRING) : s, 0)
  length(q) <= room && length(s) <= MOST_STRING ? q : first(q, max(2, room - 2)) * "…\""
end

"What `x` shows as in a closed object or list: an object or a list in short, and a string no longer than 40 characters"
json_brief(x) = json_holder(x) ? (x isa JSONObject ? (json_length(x) == 0 ? "{}" : "{…}") : (json_length(x) == 0 ? "[]" : "[…]")) :
                x isa AbstractString ? json_quoted(x, 40) : sprint(write_json, x, 0)

"""
What a closed object or list holds, on one line of no more than `room`
characters, as far as there's room. The end says how many more there are.
"""
json_peek(v, room) = begin
  object = v isa JSONObject
  n = json_length(v)
  parts = String[]
  used = 2
  for (key, x) in json_items(v)
    part = (object ? key * ": " : "") * json_brief(x)
    left = n - length(parts) - 1   # how many come after this one
    more = left > 0 ? length(", … $(commas(left)) more") : 0
    !isempty(parts) && used + 2 + length(part) + more > room && break
    used += (isempty(parts) ? 0 : 2) + length(part)
    push!(parts, part)
  end
  left = n - length(parts)
  inside = join(parts, ", ") * (left > 0 ? ", … $(commas(left)) more" : "")
  object ? "{" * inside * "}" : "[" * inside * "]"
end

"The text of the value of a row, and its colour, no longer than `room` characters"
json_shown(t::JSONTree, i, room) = begin
  v = t.rows[i].value
  v isa AbstractString ? (json_quoted(v, room), colours.string) :
  v isa JSONNumber ? (v.text, colours.number) :
  v isa Bool || v === nothing ? (sprint(write_json, v, 0), colours.keyword) :
  json_length(v) == 0 ? (json_brief(v), colours.dim) :
  json_opened(t, i) ? (v isa JSONObject ? "{" * json_count(v) * "}" : "[" * json_count(v) * "]", colours.dim) :
                      (json_peek(v, room), colours.dim)
end

"The row of the tree that the mouse is over, or 0"
json_under(t::JSONTree) = begin
  ishovered(t) || return 0
  r, w = rect(t), window_of(t)
  (r === nothing || w === nothing) && return 0
  i = floor(Int, (w.mouse[2] - r.top) / json_row_h(editor(t))) + 1
  1 <= i <= length(t.rows) ? i : 0
end

"Row `i` of the tree. `over` is true while the mouse is over it, and `keys` while the tree has the keyboard."
json_row(t::JSONTree, e, i, over, keys) = begin
  row = t.rows[i]
  h = json_row_h(e)
  tint = i == t.chosen ? (keys ? colours.select : colours.active) : over ? colours.hover : clear
  key = row.key === nothing ? () :
        row.key isa Int ? (json_words(e, string(row.key), colours.faint), json_words(e, ": ", colours.faint)) :
                          (json_words(e, row.key, colours.call), json_words(e, ": ", colours.dim))
  # The code font is monospaced, so the room for the value is a number of characters
  wide = measure(json_face(e), "0")
  keyed = row.key === nothing ? 0 : length(string(row.key)) + 2
  room = max(12, floor(Int, (e.width - 2JSON_PAD - JSON_STEP * row.depth - JSON_ARROW) / wide) - keyed)
  text, colour = json_shown(t, i, room)
  arrow = json_length(row.value) > 0 ? Icon(json_opened(t, i) ? "chevron-down" : "chevron-right", size=10px, color=colours.dim) : Box()
  Row(width(grow=grow), height(h), Alignment.Center, padding(JSON_PAD, 0px), radius(4px), background(tint), clip=true,
    Box(width(JSON_STEP * row.depth)), Box(width(JSON_ARROW), height(grow=grow), Alignment.Center, arrow),
    key..., json_words(e, text, colour))
end

describe(t::JSONTree) = begin
  e = editor(t)
  h = json_row_h(e)
  n = length(t.rows)
  _, high = window_size(e)
  # Only the rows that are in the window are made, and a few more above and below
  lo = clamp(floor(Int, (e.scroll.offset - page_top(e) - LIVE_GAP) / h) - 6, 0, n)
  hi = min(n, lo + ceil(Int, high / h) + 12)
  over = json_under(t)
  w = window_of(t)
  keys = w !== nothing && w.focus === t
  Column(width(grow=grow), Alignment.Start,
    spacer(h * lo), [json_row(t, e, i, i == over, keys) for i in lo+1:hi]..., spacer(h * (n - hi)))
end

cursor(t::JSONTree) = (i = json_under(t); i > 0 && json_length(t.rows[i].value) > 0 ? :hand : :arrow)

# A click chooses a row and gives the tree the keyboard. On an object or a list it opens it or closes it,
# and with ⌥ it opens or closes everything in it too.
onkey(t::JSONTree, ev::KeyPress{Keys.mouse_left}) = begin
  i = json_under(t)
  focus(t)
  i == 0 && return handled
  t.chosen = i
  json_toggle!(t, i, all=only_held(ev, Keys.opt))
  handled
end

"Choose row `i`, and scroll the page so that it's in the window"
json_choose!(t::JSONTree, i) = begin
  isempty(t.rows) && return handled
  t.chosen = clamp(i, 1, length(t.rows))
  e = editor(t)
  r = rect(t)
  r === nothing && return handled
  h = json_row_h(e)
  top = r.top + h * (t.chosen - 1)   # where the row is in the window
  _, high = window_size(e)
  top < above_page(e) + h ? scroll_page!(e, top - above_page(e) - h) : top + 2h > high ? scroll_page!(e, top + 2h - high) : nothing
  handled
end

onkey(t::JSONTree, ev::KeyPress{Keys.down}) = unmodified(ev) ? json_choose!(t, t.chosen + 1) : nothing
onkey(t::JSONTree, ev::KeyPress{Keys.up}) = unmodified(ev) ? json_choose!(t, max(1, t.chosen - 1)) : nothing
# → opens a closed row, and goes into one that's open
onkey(t::JSONTree, ev::KeyPress{Keys.right}) = begin
  unmodified(ev) || return nothing
  i = t.chosen
  i == 0 && return json_choose!(t, 1)
  json_length(t.rows[i].value) == 0 && return handled
  json_opened(t, i) ? json_choose!(t, i + 1) : (json_toggle!(t, i); handled)
end
# ← closes an open row, and goes out of one that's closed, to the row that holds it
onkey(t::JSONTree, ev::KeyPress{Keys.left}) = begin
  unmodified(ev) || return nothing
  i = t.chosen
  i == 0 && return json_choose!(t, 1)
  json_opened(t, i) && return (json_toggle!(t, i); handled)
  d = t.rows[i].depth
  d == 0 ? handled : json_choose!(t, findprev(r -> r.depth < d, t.rows, i))
end
onkey(t::JSONTree, ev::KeyPress{Keys.enter}) = unmodified(ev) ? (t.chosen > 0 && json_toggle!(t, t.chosen); handled) : nothing
onkey(t::JSONTree, ev::KeyPress{Keys.c}) = begin
  only_held(ev, Keys.cmd) || return nothing
  # A row of a TOML file's tree copies as TOML
  t.chosen > 0 && (v = t.rows[t.chosen].value; Pasteboard.set_text!(lowercase(splitext(t.path)[2]) in TOMLS ? toml_copy(v) : json_copy(v)))
  handled
end

"Where the lines `a` first differ from the lines `b`, as a place in `a`"
change_place(a::Vector{String}, b::Vector{String}) = begin
  isempty(a) && return (1, 0)
  i = something(findfirst(i -> a[i] != b[i], 1:min(length(a), length(b))), min(length(a), length(b) + 1))
  i > length(b) && return (i, 0)
  n = 0
  for (x, y) in zip(a[i], b[i])
    x == y || break
    n += 1
  end
  (i, n)
end

"""
The steps that ⌘Z takes in the text of a file, which the window keeps while
the file shows at a level whose view keeps none, like the page that an HTML
file makes, or its bytes. `of` has them by the file's path, with the text that
they lead up to and the Buffer whose they are.
"""
mutable struct KeptSteps
  of::Dict{String,Any}   # (buf, lines, undo, redo)
end
KeptSteps() = KeptSteps(Dict{String,Any}())

"""
Give the steps that ⌘Z takes in the text of `b` to the view of its file, when
that view keeps steps: see `file_view_history`. A view that keeps none leaves
them with the window, till the text shows again. The page is about to show
another level of the file.
"""
give_history!(e, b) = begin
  o = file_object(b.path)
  if o === nothing || Base.invokelatest(file_view_history, e, o) === nothing
    state_of(e, KeptSteps).of[b.path] = (buf=b, lines=copy(b.lines), undo=copy(b.undo), redo=copy(b.redo))
    return nothing
  end
  whole(lines) = join(lines, "\n")
  Base.invokelatest(file_view_history!, e, o, whole(b.lines), String[whole(s[1]) for s in b.undo], String[whole(s[1]) for s in b.redo])
  nothing
end

"""
Make the steps that the view of the file of `b` keeps the steps that ⌘Z takes
in its text, which the page has just come to. The caret of a step is where
its text differs from the text after it. A view that keeps none gives back
the steps that the text had when it left: see `KeptSteps`.
"""
take_history!(e, b) = begin
  o = file_object(b.path)
  h = o === nothing ? nothing : Base.invokelatest(file_view_history, e, o)
  h === nothing && return take_kept!(e, b)
  text, undo, redo = h
  now = join(b.lines, "\n")
  # A change that the view didn't make, to the file's bytes or from outside Ladder, is one more step
  text == now || (undo = [undo; text]; redo = String[])
  lines(s) = String.(split(replace(s, "\r\n" => "\n"), '\n'))
  steps(texts) = begin
    out = Any[]
    after = b.lines
    for l in Iterators.reverse(map(lines, texts))
      at = change_place(l, after)
      pushfirst!(out, (l, at, at, stamp[] += 1, Tuple{Pos,Pos}[], false))
      after = l
    end
    out
  end
  b.undo, b.redo = steps(undo), steps(redo)
  nothing
end

"""
Give the text of `b` back the steps that the window kept when it left the text
for a level whose view keeps none. Only the Buffer that had them gets them: a
file that was closed and opened again starts with none. A change to the file
while the other level showed, to its bytes or from outside Ladder, is one more
step.
"""
take_kept!(e, b) = begin
  kept = pop!(state_of(e, KeptSteps).of, b.path, nothing)
  (kept === nothing || kept.buf !== b) && return nothing
  b.undo, b.redo = kept_steps(kept, b.lines)
  nothing
end

"""
The steps that ⌘Z and ⇧⌘Z take from the lines `now` of a file, as `kept`
has them: see `KeptSteps`. A change to the file since they were kept, to its
bytes or from outside Ladder, is one more step.
"""
kept_steps(kept, now::Vector{String}) = kept.lines == now ? (kept.undo, kept.redo) : (Any[kept.undo; [step_to(kept.lines, now)]], Any[])

"A step that ⌘Z takes from the lines `after` back to the lines `l`. Its caret is where they first differ."
step_to(l::Vector{String}, after::Vector{String}) = (at = change_place(l, after); (l, at, at, stamp[] += 1, Tuple{Pos,Pos}[], false))

"""
Take back the last change to the text of the file that the page shows, or
with `again` make it again, while a level of the file whose view keeps no
steps shows: see `KeptSteps`. Ladder writes the file, so the page shows the
change. The text gets the steps back when it shows again. False when there's
no step to take, or the file can't be written.
"""
kept_undo!(e, again::Bool) = begin
  b = e.buf
  held = state_of(e, KeptSteps).of
  kept = get(held, b.path, nothing)
  (kept === nothing || kept.buf !== b || !isfile(b.path) || protected(b.path)) && return false
  now = text(b.path)
  undo, redo = kept_steps(kept, now)
  from, to = again ? (redo, undo) : (undo, redo)
  isempty(from) && return false
  lines = convert(Vector{String}, pop!(from)[1])
  push!(to, step_to(now, lines))
  write_whole(b.path, join(lines, crlf(b.path) ? "\r\n" : "\n"))
  held[b.path] = (buf=b, lines=lines, undo=undo, redo=redo)
  true
end

# ⌘Z and ⇧⌘Z on the page that an HTML file makes take back a change to its text and make it again. The page reads the file again.
page_undo!(e, ::Union{FS.File{:html}, FS.File{:htm}, FS.File{:HTML}, FS.File{:HTM}}, again::Bool) = kept_undo!(e, again)

"Show the file of the page at the level `view`: :bits, :hex, :text, or :file for the tree of a JSON file and the table of a CSV file"
file_level!(e, view::Symbol) = begin
  b = e.buf
  # A level of text or of bytes shows its caret, though a click on a part of the level above took the caret away
  view == :file || (b.reading = false)
  # A CSV file's table and its text are the same lines, so a change at one level shows at the other. Its bytes are
  # the file's, so a change that isn't saved is written first. See "changing a CSV file".
  table_text(b) && view in (:file, :text) && return table_level!(e, view)
  # The other levels read the file, like the page that an HTML file makes, so a change to the text is written first
  # So are bytes that you changed in the file's bytes or its bits
  (table_text(b) || text_source(b) || bytes_page(b)) && b.saved != b.version && save!(b)
  pdf_page(b) && return pdf_level!(e, view)
  edits = table_text(b) || text_source(b)
  at = place_in_file(e)
  # A terminal writes its file a moment after its shell writes. It writes it now, so that the file's text is what the terminal shows.
  term_page(b) && (v = get(e.nodes, (:term, b.path), nothing); v === nothing || Terms.save!(v))
  # A session's file is written now too, so that its text is what the session shows
  chat_page(b) && (p = get(e.nodes, (:chat, b.path), nothing); p === nothing || keep_talk!(p))
  # A video project pauses playback and saves unsaved timeline edits before stepping down to text/bytes
  if cut_page(b) && b.view == :file
    v = get(e.nodes, (:video, b.path), nothing)
    if v isa Videos.VideoView
      Videos.pause!(v)
      Videos.edited(v) && Videos.save!(v)
    end
  end
  # Save any visual edits to a .art image project before stepping down to text mode
  if art_page(b) && b.view == :file
    v = get(e.nodes, (:image, b.path), nothing)
    v isa Images.ImageView && Images.edited(v) && Images.save!(v)
  end
  # Let an extension flush edits from its `:file` view before stepping down to text/bytes. The bytes that the view
  # has selected are selected in the file's text, bytes or bits, and the byte with the caret there is what the view selects.
  was = b.view
  picked = nothing
  if was == :file && view != :file
    o = file_object(b.path)
    if o !== nothing
      view in (:bits, :hex, :text) && (picked = Base.invokelatest(file_view_bytes, e, o))
      Base.invokelatest(leave_file_view!, e, o)
    end
  end
  caret_byte = was in (:bits, :hex) && view == :file ? byte_at(b, b.caret) : nothing
  # The steps that ⌘Z takes stay with the file, between its text and its view
  text_source(b) && view != :text && give_history!(e, b)
  shown = look(b.path, view)
  b.lines, b.about, b.view = shown.lines, shown.about, shown.view
  bytes_page(b) && (b.disk = shown.disk)
  text_source(b) && (b.fixed = shown.fixed)
  b.caret = b.anchor = (1, 0)
  b.saved = b.version = (stamp[] += 1)
  # A step back from the bytes to the text, or on, would put lines of one level in place of the other's
  (edits || table_text(b) || text_source(b) || bytes_page(b) || was in (:bits, :hex)) && (empty!(b.undo); empty!(b.redo))
  text_source(b) && was != :text && take_history!(e, b)
  if table_text(b) || text_source(b)
    b.disk = copy(b.lines)
    if text_source(b)
      b.told = copy(b.lines)
      b.sent = b.told
      isfile(b.path) && (b.disk_at = mtime(b.path))
    end
  end
  # Returning to the visual image editor reloads any changes made in text mode
  if view == :file && art_page(b)
    v = get(e.nodes, (:image, b.path), nothing)
    v isa Images.ImageView && Images.reload!(v)
  end
  # Returning to the visual video editor reloads any changes made in text mode
  if view == :file && cut_page(b)
    v = get(e.nodes, (:video, b.path), nothing)
    v isa Videos.VideoView && Videos.reload!(v)
  end
  # Let an extension reload its `:file` view after returning from text/bytes
  if was != :file && b.view == :file
    o = file_object(b.path)
    if o !== nothing
      Base.invokelatest(reload_file_view!, e, o)
      caret_byte === nothing || Base.invokelatest(file_view_at!, e, o, caret_byte)
    end
  end
  e.scroll.offset = 0px
  if picked isa AbstractRange && !isempty(picked) && b.view in (:bits, :hex)
    # The bytes that the view had selected are selected here, and the window shows them
    b.anchor, b.caret = byte_place(b, first(picked)), byte_place(b, last(picked), after=true)
    at = first(picked)
  end
  # The text that the view had selected is selected in the file's text, and no bytes put the caret there
  text_picked = picked isa AbstractRange && b.view == :text && !isempty(b.lines)
  text_picked && ((b.anchor, b.caret) = (text_place(b, first(picked)), text_place(b, last(picked) + 1)))
  # The window stays at the same place in the file, between its bits, its bytes and its text
  line = text_picked ? b.anchor[1] : line_of_byte(b, at)
  line > 1 && hold!(e, max(1, line - (picked === nothing ? 0 : 3)), 0px)
  focus(e)
  e
end

"""
Where byte `at` of the file, counted from 0, is in the lines of `b`, which show
the file's bytes in hexadecimal or its bits: the line, and the column where its
digits start. With `after`, the column after its digits.
"""
byte_place(b::Buffer, at::Int; after=false) = begin
  row, width = b.view == :bits ? (BITS_ROW, 9) : (16, 3)
  line = clamp(at ÷ row + 1, 1, max(1, length(b.lines)))
  k = at % row
  # A line of hexadecimal has a second space after its 8th byte
  col = HEX_BYTES + width * k + (b.view == :hex && k >= 8 ? 1 : 0)
  (line, after ? col + width - 1 : col)
end

"""
Where the place before byte `at` of the file, counted from 0, is in the lines
of `b`, which show the file's text: its line and its column. The lines have
no `\\r` of a line break `\\r\\n`, so the place is found in the file's bytes.
"""
text_place(b::Buffer, at::Int) = begin
  s = isfile(b.path) ? read(b.path, String) : join(b.lines, "\n")
  i = clamp(at, 0, ncodeunits(s))
  before = SubString(s, 1, prevind(s, i + 1))
  line = clamp(count(==('\n'), before) + 1, 1, length(b.lines))
  edge = findlast(==('\n'), before)
  (line, clamp(length(edge === nothing ? before : SubString(before, edge + 1)), 0, length(b.lines[line])))
end

"The byte of the file, counted from 0, at the place `p` in the lines of `b`, which show its bytes in hexadecimal or its bits"
byte_at(b::Buffer, p) = begin
  row, width = b.view == :bits ? (BITS_ROW, 9) : (16, 3)
  k = p[2] - HEX_BYTES
  b.view == :hex && k >= 8width && (k -= 1)
  (p[1] - 1) * row + clamp(k ÷ width, 0, row - 1)
end

"""
How far into its file the line at the top of the window starts, in bytes, while
the page shows a file's bits, its bytes in hexadecimal or its text, or a page of
Markdown. It's 0 for anything else. A line of text counts as its characters and
its line break, so in a file with tabs or with very long lines it's only near the place.
"""
place_in_file(e) = begin
  b = e.buf
  (b.view in (:bits, :hex, :text, :markdown) && !isempty(e.layout) && e.scroll.offset > 0px) || return 0
  k = something(findfirst(it -> it.top + it.tall > e.scroll.offset, e.layout), 1)
  line = e.layout[k].first
  b.view == :bits ? BITS_ROW * (line - 1) : b.view == :hex ? 16(line - 1) : sum(l -> ncodeunits(l) + 1, @view(b.lines[1:line-1]), init=0)
end

"The line of the page that has byte `at` of its file, counted from 0, for a page that shows a file's bits, its bytes in hexadecimal or its text, or a page of Markdown. It's 1 for any other page."
line_of_byte(b::Buffer, at::Int) = begin
  n = length(b.lines)
  b.view == :bits && return clamp(at ÷ BITS_ROW + 1, 1, n)
  b.view == :hex && return clamp(at ÷ 16 + 1, 1, n)
  b.view in (:text, :markdown) || return 1
  upto = 0
  for (i, l) in enumerate(b.lines)
    upto += ncodeunits(l) + 1
    upto > at && return i
  end
  n
end
