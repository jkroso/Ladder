# The lines of a long file
#
# A file of code can be tens of thousands of lines long. To lay out a line takes
# time: its code is cut into parts, each part is measured, and the parts are
# wrapped. So the lines of a file are laid out in a way that costs less, and the
# layout is kept from one frame to the next.
#
#   - A line is laid out as runs of text in one colour, and nothing is
#     measured. In a font whose characters are all one width, a run is as wide
#     as its characters are many, so where a long line breaks can be counted.
#     The line gets its colours when it's drawn, and only the lines on screen
#     are drawn: see `in_colour`.
#   - A line with a character that may be of another width is laid out in full,
#     and so is a line with a word that's too long for the window.
#   - After a change, only the lines that changed are laid out again.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe version with_theme handled ishovered cursor image_source Icon STLViewer Mesh load! AudioPlayer VideoPlayer click_starts! click_ends! redraw_in! open_url
@use "../dates" time_text
@use "./pictures" natural thumbnail pdf_pages reads_pdfs
@use "../markdown" Kind Line words
@use "../blocks/sheet" parts
@use "../base" exports...
@use "../blocks/changes_view" exports...
@use "../code/julia_levels" exports...
@use "../blocks/csv_view" exports...
@use "../blocks/csv_grid" exports...
@use "../blocks/json_view" exports...
@use "../window/fill_view" exports...
@use "./file_view" exports...
@use "./bytes_look" byte_flow
@use "./database_view" exports...
@use "./solids" solid_state solid!
@use "../blocks/live_view" exports...
@use "./webpage_view" html_shown
@use "../term/terminal_view" term_shown
@use "../trace/profile" is_trace_file is_trace_json trace_summary format_trace_value
@use "../trace/logs" is_log_file logs_summary
@use "../trace/flame_view" FlameView flame_view_for flame_data
@use "../trace/logs_view" LogsView logs_view_for

export Laid, pitches, pitch, typeable, quick_rows, quick_line, file_lines, in_colour, HexButton, file_item,
       model_part, model_shown, file_about, file_fill, file_zoom, video_part, file_covers, file_key!, fitted,
       viewer, grid_view

"The layout of a file's lines, kept from one frame to the next, with the lines that it's of"
mutable struct Laid
  version::Int
  lines::Vector{String}
  items::Union{Vector{Item},FileLayout}
end

const pitches = Dict{Tuple{String,String,Float32},Union{Nothing,px}}()

"""
How wide one character of `face` is, when each character that a keyboard types
is that wide, in the face and in the slanted one that comments are in. Code's
own fonts are like that. Nothing for a font whose characters differ.
"""
pitch(face::Face) = get!(pitches, (face.family, face.style, Float32(num(face.size)))) do
  wide = measure(face, "M")
  near(w, n=1) = abs(num(w) - n * num(wide)) < 0.01
  slant = Face(face, style=codeslant())
  # Two characters side by side can be nearer than they are apart, in a font that isn't code's
  even = all(c -> near(measure(face, string(c))) && near(measure(slant, string(c))), ' ':'~') &&
         near(measure(face, "AVAVfifiWoTo"), 12) && near(measure(face, "    ->==!="), 10)
  even && num(wide) > 0 ? wide : nothing
end

"True when each character of `text` is one that a keyboard types: a letter, a digit, a mark or a space"
typeable(text::String) = all(c -> 0x20 <= c <= 0x7e, codeunits(text))

"""
Where the line `text` breaks into lines on screen, as `wrap` breaks the line
that `file_line` gives it: the first and the last column of each. Each
character is `wide` across, the lines are `limit` across, and each after the
first starts at `hang`. Nothing when that can't be told without measuring:
a word that's too long for a line breaks between two parts of its code, and
a word that ends within half a pixel of the edge could go either way.
"""
quick_rows(text::String, wide::Float64, limit::Float64, hang::Float64) = begin
  chars = codeunits(text)
  n = length(chars)
  rows = Tuple{Int,Int}[]
  x = start = 0.0
  from = at = 0
  # The spaces that start the line go on its first line, however many they are
  while at < n && chars[at+1] == 0x20; at += 1 end
  x += at * wide
  while at < n
    word = at
    while word < n && chars[word+1] != 0x20; word += 1 end
    next = word
    while next < n && chars[next+1] == 0x20; next += 1 end
    w = (word - at) * wide
    w <= limit - hang - 0.5 || return nothing
    over = x + w - limit
    abs(over) < 0.5 && return nothing
    if over > 0 && x > start
      push!(rows, (from, at))
      from, x, start = at, hang, hang
    end
    # The spaces after a word may hang past the edge
    x += (next - at) * wide
    at = next
  end
  push!(rows, (from, n))
end

"""
Line `i` of a file, laid out for the layout of the whole file. It's what
`file_line` gives, but for the colours of its code, and nothing is measured:
`wide` is how wide one character of `face` is, so a run of text is as wide as
its characters are many. A line with a character that a keyboard doesn't type,
or in a font whose characters differ, when `wide` is nothing, is laid out by
`file_line`. So is a line that `quick_rows` can't break.
"""
quick_line(e, text::String, line::Line, i::Int, face::Face, lh::px, wide, opening=string_open(e.buf, i, text)) = begin
  wide === nothing && return file_line(e, text, line, i)
  s = FileStyle(face, line, lh, wide, e.width, e.indent, wraps(e))
  counted_line(s, text, opening)
end

counted_line(s::FileStyle, text, opening) = begin
  typeable(text) || return detailed(s, text, opening)
  face, lh, wide = s.face, s.lh, s.wide
  n = ncodeunits(text)
  run(from, to, x) = Seg[Seg(from == 0 && to == n ? text : text[from+1:to], from, to - from, face, false, "", x, (to - from) * wide, nothing)]
  flow(lines) = Flow(lines, lh, face.size, 0px, 0px, Kind.paragraph, false)
  # A line that's sure to fit, or that goes on past the edge of the window, is one line on screen
  (!s.wrap || n * wide <= s.width - 1px) && return flow([VLine(n == 0 ? Seg[] : run(0, n, 0px), 0px, 0, n, 0px, lh)])
  # A line that goes on under itself starts there one step of indentation further in, as `file_line` has it
  lead = something(findfirst(!=(0x20), codeunits(text)), n + 1) - 1
  hang = min((lead + s.indent) * wide, s.width / 2)
  rows = quick_rows(text, num(wide), num(s.width), num(hang))
  rows === nothing && return detailed(s, text, opening)
  flow([VLine(run(from, to, k == 1 ? 0px : hang), k == 1 ? 0px : hang, from, to, lh * (k - 1), lh) for (k, (from, to)) in enumerate(rows)])
end

# Enough for several screens of typical code. Charge the strings and both
# vector levels as well as the entry itself. Oversized rows bypass the cache.
const FLOW_BUDGET = 512 * 1024
const CHUNK_LINES = 128

detailed(s::FileStyle, text, opening) =
  file_line(s, text, s.line, 0, s.face, s.lh, s.wrap, opening)

line_flow(a::FileLayout, i, colour=false) = begin
  s, text, opening = a.style, a.texts[i], a.openings[i]
  cache = a.cache
  key = (text, opening, colour)
  old = get(cache.entries, key, nothing)
  old === nothing || return old
  f = colour ? detailed(s, text, opening) : counted_line(s, text, opening)
  bytes = 256 + sizeof(text) + sizeof(f.lines)
  for v in f.lines
    bytes += 64 + sizeof(v.segs)
    for seg in v.segs
      bytes += 32 + sizeof(seg.text)
    end
  end
  bytes > FLOW_BUDGET && return f
  if cache.bytes + bytes > FLOW_BUDGET
    empty!(cache.entries)
    cache.bytes = 0
  end
  cache.bytes += bytes
  cache.entries[key] = f
end

Base.getindex(a::FileLayout, i::Int) = begin
  @boundscheck checkbounds(a, i)
  top = file_top(a, i)
  f = line_flow(a, i)
  Item(i, i, top, tall(f), f)
end

"Measure unusual lines exactly. Ordinary lines need no segments or row vectors."
measure_chunk(s, lines, at, lo, hi) = begin
  bottoms = px[]
  height = reach = 0px
  for i in lo:hi
    text = lines[i]
    w = sizeof(text) * s.wide
    h = s.lh
    if !typeable(text) || (s.wrap && w > s.width - 1px)
      f = counted_line(s, text, at[i])
      h = tall(f)
      w = extent(f)
    end
    reach = max(reach, w)
    if h != s.lh && isempty(bottoms)
      bottoms = [j * s.lh for j in 1:i-lo]
    end
    height += h
    (h != s.lh || !isempty(bottoms)) && push!(bottoms, height)
  end
  FileChunk(hi-lo+1, bottoms, height, reach)
end

# Keep whole chunks on both sides of the edit, including a shifted suffix.
# Absorb a short neighbour so repeated insertions can't fragment the index.
file_index(s, lines, at, was, head, tail) = begin
  n = length(lines)
  # As in the eager layout, update the snapshot in place for a single edit
  # that cannot change geometry. Cache entries are keyed by text, not index.
  if was isa FileLayout && was.style === s && n == length(was) &&
     at === was.openings && head + tail == n-1
    i = head+1
    old, new = was.texts[i], lines[i]
    if typeable(old) && typeable(new)
      chunk = was.chunks[searchsortedfirst(was.ends, i)]
      w, v = sizeof(old) * s.wide, sizeof(new) * s.wide
      if (!s.wrap || max(w, v) <= s.width - 1px) &&
         (w == v || (w < chunk.reach && v <= chunk.reach))
        was.texts[i] = new
        return was
      end
    end
  end
  chunks = FileChunk[]
  lo, hi = 1, n
  cache = FileFlows(Dict(), 0)
  if was isa FileLayout && was.style === s
    cache = was.cache
    m = length(was)
    p = searchsortedlast(was.ends, head)
    z = searchsortedfirst(was.ends, m-tail) + 1
    m == tail && (z = 1)
    p > 0 && was.chunks[p].count < CHUNK_LINES ÷ 2 && (p -= 1)
    z <= length(was.chunks) && was.chunks[z].count < CHUNK_LINES ÷ 2 && (z += 1)
    if at !== was.openings
      same_chars(at, 1, was.openings, 1, head) || (p = 0)
      same_chars(at, n-tail+1, was.openings, m-tail+1, tail) || (z = length(was.chunks)+1)
    end
    append!(chunks, view(was.chunks, 1:p))
    lo = p == 0 ? 1 : was.ends[p]+1
    hi = n - m + (z == 1 ? 0 : was.ends[z-1])
  else
    z = 0
  end
  for i in lo:CHUNK_LINES:hi
    push!(chunks, measure_chunk(s, lines, at, i, min(i+CHUNK_LINES-1, hi)))
  end
  z > 0 && append!(chunks, view(was.chunks, z:length(was.chunks)))
  ends = cumsum([c.count for c in chunks])
  bottoms = accumulate(+, [c.height for c in chunks])
  FileLayout(copy(lines), at, s, chunks, ends, bottoms, maximum(c -> c.reach, chunks), cache)
end

"""
The lines of the file that `b` shows, laid out. Each is a line of code. The
whole page is code, so the lines have no background of their own and start at
the edge of the page. See "the lines of a long file".
"""
file_lines(e, b::Buffer) = begin
  pc = page_cache(e, b)
  key = (b.path, b.view)
  kept = pc.laid_key == key ? pc.laid : nothing
  current = kept isa Laid && kept.version == b.version
  current && kept.items isa Vector && return kept.items
  # What was laid out before, and the lines that it was of. Julia knows the types of these two, so the loops below are quick.
  was, before = kept isa Laid ? (kept.items, kept.lines) : (Item[], String[])
  ks, lines = kinds(b), b.lines
  n = length(lines)
  n == 0 && return Item[]
  # Every line of a file is a line of code in the file's language, so one face and one height do for all
  f = face(e, ks[1])
  lh = code_size(e) * 1.5 / CODE_SCALE
  wide = pitch(f)
  virtual = b.view == :code && n >= 512 && wide !== nothing
  if virtual
    style = FileStyle(f, ks[1], lh, wide, e.width, e.indent, wraps(e))
    current && was isa FileLayout && was.style === style && return was
    head, tail = was isa FileLayout ? unchanged(b, kept.version, before) : (0, 0)
    items = file_index(style, lines, string_opens(b), was, head, tail)
    pc.laid_key = key
    pc.laid = Laid(b.version, items.texts, items)
    pc.opens = nothing
    return items
  elseif was isa FileLayout
    kept, was, before = nothing, Item[], String[]
  end
  # The lines before the first that changed, and the lines after the last, keep their layout
  m = length(before)
  head, tail = kept isa Laid ? unchanged(b, kept.version, before) : (0, 0)
  # Except a line that `file_line` laid out in its colours, when a docstring above it opened or closed. Its text is the same, so it's as tall.
  at = string_opens(b)::Vector{Char}
  laid = pc.laid_key == key ? pc.opens : nothing
  laid_at::Vector{Char} = kept isa Laid && laid isa Opens ? laid.at : Char[]
  recoloured(it, i) = all(vl -> length(vl.segs) == 1, it.content.lines) ? it : Item(i, i, it.top, it.tall, quick_line(e, lines[i], ks[i], i, f, lh, wide, at[i]))
  # O(1) in-place fast path when line count, changed-span total height, and surrounding string-open state are unchanged
  if kept isa Laid && n == m && length(was) == n && head + tail < n &&
     length(laid_at) == n && (at === laid_at || (same_chars(at, 1, laid_at, 1, head) && same_chars(at, n - tail + 1, laid_at, n - tail + 1, tail)))
    top = head > 0 ? was[head].top + was[head].tall : 0px
    old_span_end = was[n - tail].top + was[n - tail].tall
    new_items = Item[]
    sizehint!(new_items, n - tail - head)
    for i in head+1:n-tail
      fl = quick_line(e, lines[i], ks[i], i, f, lh, wide, at[i])
      high = tall(fl)
      push!(new_items, Item(i, i, top, high, fl))
      top += high
    end
    if top == old_span_end
      for (idx, i) in enumerate(head+1:n-tail)
        @inbounds was[i] = new_items[idx]
        @inbounds before[i] = lines[i]
      end
      pc.laid_key = key
      pc.laid = Laid(b.version, before, was)
      pc.opens = Opens(b.path, b.view, b.version, Line[], at)
      return was
    end
  end
  items = Vector{Item}(undef, n)
  top = 0px
  copyto!(items, 1, was, 1, head)
  h = min(head, length(laid_at))
  if !same_chars(at, 1, laid_at, 1, h)
    for i in 1:h
      @inbounds laid_at[i] == at[i] || (items[i] = recoloured(items[i], i))
    end
  end
  head > 0 && (top = items[head].top + items[head].tall)
  for i in head+1:n-tail
    flow = quick_line(e, lines[i], ks[i], i, f, lh, wide, at[i])
    high = tall(flow)
    items[i] = Item(i, i, top, high, flow)
    top += high
  end
  # A long file has many lines after the change, and most often a docstring opened or closed above none of them
  kept_same = m == length(laid_at) && same_chars(at, n - tail + 1, laid_at, m - tail + 1, tail)
  for i in n-tail+1:n
    j = i - n + m
    it = was[j]
    kept_same || j > length(laid_at) || laid_at[j] == at[i] || (it = recoloured(it, i))
    items[i] = Item(i, i, top, it.tall, it.content)
    top += it.tall
  end
  pc.laid_key = key
  pc.laid = Laid(b.version, copy(lines), items)
  pc.opens = Opens(b.path, b.view, b.version, Line[], at)
  items
end

"""
The Flow `f` of the item `it`, with the colours of its code, to draw. A line of
a file whose lines on screen are each one run of text is in one colour: see
`quick_line`. The line as `file_line` lays it out has its colours, and is kept
by its text. It's drawn only if it breaks where `f` does, so the page's lines
stay where the layout put them.
"""
in_colour(e, it::Item, f::Flow) = begin
  b = e.buf
  (b.view != :markdown && it.first == it.last && 1 <= it.first <= length(b.lines)) || return f
  all(vl -> length(vl.segs) == 1, f.lines) || return f
  text = b.lines[it.first]
  (last(f.lines).to == length(text) && startswith(text, f.lines[1].segs[1].text)) || return f
  # A line of a file's bytes has the colours of its bytes: see bytes_look.jl
  bytes_page(b) && return byte_flow(e, it, f)
  line = kinds(b)[it.first]
  spare_flows!(e)
  a = e.layout
  full = if a isa FileLayout
    line_flow(a, it.first, true)
  else
    get!(() -> file_line(e, text, line, it.first), e.flows, (:file, text, line, string_opens(b)[it.first]))::Flow
  end
  length(full.lines) == length(f.lines) && all(k -> full.lines[k].from == f.lines[k].from, eachindex(f.lines)) ? full : f
end

"""
Forget laid-out lines when too many accumulate in `e.flows`. Keeps `Laid`,
`Opens`, and `PlainLine` caches only for the active file and open tabs, so
closed files don't stay resident forever.
"""
spare_flows!(e) = begin
  length(e.flows) > 4000 || return e
  live = Set{String}(tab_paths(e))
  isempty(e.buf.path) || push!(live, e.buf.path)
  keep_key(k) = k isa Tuple && (
    (length(k) >= 2 && k[2] isa String && k[2] in live) ||
    (length(k) == 2 && k[1] === :opens && k[2] isa Tuple && length(k[2]) >= 2 && k[2][2] isa String && k[2][2] in live))
  kept = [p for p in e.flows if (p.second isa Laid || p.second isa Opens || p.second isa PlainCache) && keep_key(p.first)]
  empty!(e.flows.dict)
  foreach(p -> e.flows[p.first] = p.second, kept)
  e
end

"The button under the words that say a file is binary. A click shows the file's bytes."
@def mutable struct HexButton <: SemanticUI end

describe(b::HexButton) = Box(height(30px), padding(14px, 0px), radius(6px), background(ishovered(b) ? colours.active : colours.hover),
                             label("View as hexadecimal", 13px))
cursor(::HexButton) = :hand
onkey(b::HexButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::HexButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> (hex!(editor(b)); handled), b, ev)

"The button under a file that only another program can show here: it opens the file at `path` in the one that the system uses for it"
@def mutable struct OpenButton <: SemanticUI; path::String = "" end

describe(b::OpenButton) = Box(height(30px), padding(14px, 0px), radius(6px), background(ishovered(b) ? colours.active : colours.hover),
                              label("Open in another program", 13px))
cursor(::OpenButton) = :hand
onkey(b::OpenButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::OpenButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> (open_url(b.path); handled), b, ev)

"What the kind of file with the ending `ext` is called, when macOS draws or plays it for Ladder and nothing does here yet. It's nothing on a Mac."
only_on_a_mac(ext) = Sys.isapple() ? nothing : ext == ".pdf" ? (reads_pdfs() ? nothing : "PDF files") : ext in VIDEOS ? "videos" : ext in SOUNDS ? "sounds" : nothing

cursor(::FileView) = :arrow

"The one item of the page of a file that shows in a viewer"
file_item(e, b::Buffer; measure::Bool=true) = begin
  v = node!(() -> FileView(path=b.path), e, (:fileview, b.path))
  # What covers the page's whole space isn't one of the page's items, so it has no height to learn
  b === e.buf && (page_covered(e) || html_shown(e) || term_shown(e) || chat_shown(e) || file_covers(e)) && return Item(1, 1, 0px, 1px, Live(v, 1px))
  # A root window's single FileView is laid out naturally in Document, avoiding a redundant full describe+layout pass
  measure || return Item(1, 1, 0px, 0px, Live(v, 0px))
  # Lay it out once to learn how tall it is (for printing or transclusion)
  concrete = describe(Column(fixed(e.width), Alignment.Start, geometry(v)), (e.width, 9999px))
  high = concrete.height + 2LIVE_GAP
  Item(1, 1, 0px, high, Live(v, high))
end

# A file that you open is all that its page shows. So a model, a picture, a PDF file and a video cover the
# page's whole space in the window, under the top bar, as the page of an HTML file does. One in another
# page, like a model in a gallery, has the room that the page gives it, and so does a part of another page.

"""
The viewer that covers the page's space with the model in the file that
shows, or nothing if the page shows no file that can be read as a model. A
STEP or IGES file covers it once SolidCraft has made its model.
"""
model_part(e) = begin
  b = e.buf
  ext = lowercase(splitext(b.path)[2])
  (b.view == :file && hosted(e) === nothing && (ext in MODELS || ext in SOLIDS) && isfile(b.path)) || return nothing
  m = node!(() -> STLViewer(path=b.path, fill=true), e, (:model_page, b.path))
  if ext in SOLIDS
    solid!(m, b.path) === nothing && return nothing
  else
    load!(m) isa Mesh || return nothing
  end
  # The top bar says how big the file is and when it changed, as it does for a table
  b.about = file_about(b.path)
  m
end

"True when the page shows a model's file as the model, which covers the page's whole space"
model_shown(e) = model_part(e) !== nothing

"What the top bar says of a file that's only shown: how big it is and when it changed"
file_about(path) = bytes(filesize(path)) * "  ·  Changed " * time_text("%-d %b %Y, %H:%M", mtime(path))

"What of the file at `path` fills its own page as a picture does: a picture. Nothing for any other file."
file_fill(path) = begin
  ext = lowercase(splitext(path)[2])
  if ext in PICTURES || ext in MAC_PICTURES
    key = picture_key(path)
    key === nothing ? nothing : (:picture, key)
  end
end

"""
The view that covers the page's space with the picture that shows, or nothing
if the page shows no picture. It's what fills the window for a picture in a
document, without the room round it and the button that closes it: the picture
fits the page's space, a pinch or a scroll with ⌘ makes it bigger, and a drag
moves it. Its bar of buttons shows while the mouse is over the foot of the page.
"""
file_zoom(e) = begin
  b = e.buf
  (b.view == :file && hosted(e) === nothing && isfile(b.path)) || return nothing
  v = get(e.nodes, (:file_zoom, b.path), nothing)
  # The file is looked at again only when it changes, since this is asked several times in each frame
  read = mtime(b.path)
  if v === nothing || v.read != read
    what = file_fill(b.path)
    what === nothing && return nothing
    v = node!(() -> ZoomView(bare=true), e, (:file_zoom, b.path))
    v.read = read
    if !same_what(v.what, what)
      v.what, v.path, v.zoom, v.fits, v.grab = what, b.path, 0.0, true, nothing
    end
  end
  s = subject_size(v)
  about = s === nothing ? "" : "$(round(Int, s[1])) × $(round(Int, s[2]))"
  b.about = (isempty(about) ? "" : about * "  ·  ") * file_about(b.path)
  v
end

"""
What a key that changes the size of a picture does on the page of a SolidCraft
design that shows its drawing: `command` is :bigger, :smaller or :usual_size.
It's `handled`, or nothing. blocks/shop_drawing.jl gives it its method.
"""
sheet_size_key!(e, command) = nothing

"The player that covers the page's space with the video in the file that shows, or nothing if the page shows no video"
video_part(e) = begin
  b = e.buf
  (b.view == :file && hosted(e) === nothing && Sys.isapple() && lowercase(splitext(b.path)[2]) in VIDEOS && isfile(b.path)) || return nothing
  p = node!(() -> VideoPlayer(path=b.path), e, (:video_page, b.path))
  b.about = file_about(b.path)
  p
end

"True when the file that shows covers the page's whole space: a model, a picture or a video"
file_covers(e) = model_shown(e) || file_zoom(e) !== nothing || video_part(e) !== nothing

"""
The view of the file that fills the window of `e` as a table, while the
table shows, or nothing. It's a CSV file's table, the values of a JSON file
shown as a table, or a database's table. See csv_grid.jl. It's also a table in
a part of the page, like the table that a `result` block's code gives, while
cells of it are selected.
"""
grid_view(e) = begin
  g = page_grid(e)
  g === nothing || return g
  b = e.buf
  (b.view == :file && hosted(e) === nothing) || return nothing
  v = get(e.nodes, (:fileview, b.path), nothing)
  (v isa FileView && v.table isa FileSheet) || return nothing
  ext = lowercase(splitext(b.path)[2])
  shows = ext in DATABASES ? !(b.path in DB_DIAGRAM) : (ext in TABLES || ext in TREES) && shown_way(e, b.path) == :table
  shows ? v : nothing
end

"""
Do what the key `K` does to the picture or the video that covers a file's own
page, or to the table that fills it. It's `handled`, or nothing for a key that
the page takes as it always does. The keys that change the size of a page's
text change the size of a picture.
"""
file_key!(e, K, w, command) = begin
  g = grid_view(e)
  g === nothing || grid_key!(g, e, K, w, command) !== handled || return handled
  design_file(e.buf.path) && top_way(e) == :drawing && return sheet_size_key!(e, command)
  v = file_zoom(e)
  if v !== nothing
    command == :bigger && return zoom_by!(v, ZOOM_STEP, view_middle(v)...)
    command == :smaller && return zoom_by!(v, 1 / ZOOM_STEP, view_middle(v)...)
    command == :usual_size && return fit_now!(v)
    return nothing
  end
  p = video_part(e)
  (p === nothing || !unmodified(w)) && return nothing
  # F makes the video fill the screen. Space plays and stops it, and ← and → go back and on in it.
  K == Keys.f && return screen_video!(e, p)
  K == Keys.space ? onkey(p, KeyPress{Keys.space}(0, w)) :
  K == Keys.left ? onkey(p, KeyPress{Keys.left}(0, w)) :
  K == Keys.right ? onkey(p, KeyPress{Keys.right}(0, w)) : nothing
end

"The picture kept under `key`, `wide` across, and no wider than the page's text"
fitted(e, key, wide; line=false) = begin
  source = image_source(key)
  w = min(e.width, px(wide))
  h = w * source.height / source.width
  line ? Image(key, fixed(w), height(h), radius(3px), border(1px, :solid, colours.line)) : Image(key, fixed(w), height(h), radius(4px))
end

"""
What shows the file of `v`, or nothing if Ladder has nothing that shows it.
`note(words)` adds words to the line that says how big the file is.
"""
viewer(v::FileView, e, note) = begin
  path = v.path
  ext = lowercase(splitext(path)[2])
  mac = Sys.isapple()
  _, h = window_size(e)
  room = clamp(h - above_page(e) - PAGE_TOP - 150px, 240px, 800px)   # how tall a model or a video shows
  # What's made for the file is kept, so the model stays as it was turned and the file plays on
  made(make, T) = v.viewer isa T ? v.viewer : (v.viewer = own!(v, make()))
  if ext in PICTURES || ext in MAC_PICTURES
    key = picture_key(path)
    key === nothing && return nothing
    source = image_source(key)
    # A picture of pixels is a pixel to the px. One that macOS read, like an SVG, is the size that macOS says it is.
    size = something(natural(key), (source.width, source.height))
    note("$(round(Int, size[1])) × $(round(Int, size[2]))")
    return fillable(v, (:picture, key), fitted(e, key, size[1]))
  elseif ext in MODELS
    m = made(() -> STLViewer(path=path), STLViewer)
    zoomed_node(e, m) || (m.height = room)   # one that fills the window is as tall as the window
    return load!(m) isa Mesh ? fillable(v, (:node, m), m, wide=:grow) : nothing
  elseif ext in SOLIDS
    m = made(() -> STLViewer(path=path), STLViewer)
    zoomed_node(e, m) || (m.height = room)
    solid!(m, path) === nothing || return fillable(v, (:node, m), m, wide=:grow)
    # Until SolidCraft has made the model, the page says how long that has taken
    s = solid_state(path)
    isempty(s.problem) && redraw_in!(v, 1)
    return solid_wait(s, basename(path))
  elseif mac && ext in SOUNDS
    return made(() -> AudioPlayer(path=path), AudioPlayer)
  elseif mac && ext in VIDEOS
    p = made(() -> VideoPlayer(path=path), VideoPlayer)
    zoomed_node(e, p) || (p.height = room)
    return fillable(v, (:node, p), p, wide=video_wide(p))
  elseif ext == ".pdf" && reads_pdfs()
    p = made(() -> Pages(path=path, count=pdf_pages(path)), Pages)
    p.count == 0 && return nothing
    p.wide = e.width
    return p
  elseif is_log_file(path)
    way = shown_way(e, path)
    way == :logs || return way_view(v, e, note, way)
    lv = made(() -> logs_view_for(path), LogsView)
    s = logs_summary(lv.index)
    note("$(commas(s.lines)) lines")
    return lv
  elseif is_trace_file(path)
    if is_trace_json(path)
      way = shown_way(e, path)
      if way == :tree
        root = json_of(path)
        root === nothing && return nothing
        t = made(() -> JSONTree(path=path), JSONTree)
        t.root === root || plant!(t, root)
        json_holder(root) && note(json_count(root))
        return t
      elseif way != :trace
        return way_view(v, e, note, way)
      end
    end
    fv = made(() -> flame_view_for(path), FlameView)
    s = trace_summary(flame_data(fv))
    s.total > 0 && note(format_trace_value(s.total, s.unit))
    return fv
  elseif ext in TREES   # a JSON file or a TOML file
    root = json_of(path)
    root === nothing && return nothing
    # The file that the window is on shows as its tree, or as a table or a chart of its values: see `top_way`
    way = shown_way(e, path)
    way == :tree || return way_view(v, e, note, way)
    t = made(() -> JSONTree(path=path), JSONTree)
    t.root === root || plant!(t, root)   # a file that changed shows afresh
    json_holder(root) && note(json_count(root))
    return t
  elseif ext in TABLES
    # The file that the window is on shows as its table, or as a tree or a chart of its rows
    way = shown_way(e, path)
    way == :table || return way_view(v, e, note, way)
    return sheet_view(v, e, note)
  elseif ext in DATABASES
    return database_view(v, e, note)
  end
  # The picture that the Finder shows: the first page of a Word file, the letters of a font,
  # and what it has for many kinds of file that have no viewer here
  key = thumbnail(path)
  key === nothing && return nothing
  fillable(v, (:picture, key), fitted(e, key, image_source(key).width / 2, line=ext in DOCUMENTS))   # the picture has two pixels to the px
end

describe(v::FileView) = begin
  e = editor(v)
  # A Text on its own would take the whole width and start at the left, so each is in a box that the column centres
  words(parts) = Column(width(grow=grow), padding(90px, 0px, 30px, 0px), child_gap=10px, [p isa Text ? Box(p) : p for p in parts]...)
  # A kind of folder can show a file that it holds, or itself, its own way
  o = e.buf.path == v.path ? page_object(e) : object(e, v.path)
  own = if o === nothing
    nothing
  else
    obj = Ref{Any}(o)
    with_theme(() -> in_latest(page_view, e, obj[]), component_theme(e.zoom))
  end
  own === nothing || return Box(width(grow=grow), Alignment.Start, own)
  # A folder with no page of its own shows its folders and files as the sidebar does
  isdir(v.path) && return Box(width(grow=grow), Alignment.Start, node!(() -> FolderPage(path=v.path), e, (:folder_page, v.path)))
  isfile(v.path) || return words((label("$(basename(v.path)) isn't there any more", 15px),))
  about = bytes(filesize(v.path)) * "  ·  Changed " * time_text("%-d %b %Y, %H:%M", mtime(v.path))
  # An empty CSV file that the page changes shows a table to write in
  filesize(v.path) == 0 && !(e.buf.path == v.path && table_text(e.buf)) &&
    return words((label("$(basename(v.path)) is empty", 15px), label(about, 12px, color=colours.dim)))
  # A model and a player are components, so they get the colours and the text size that a live block gives them
  with_theme(component_theme(e.zoom)) do
    content = try
      viewer(v, e, more -> (about *= "  ·  " * more))
    catch
      nothing
    end
    line = label(about, 12px, color=colours.dim)
    if content === nothing
      kind = only_on_a_mac(lowercase(splitext(v.path)[2]))
      if kind !== nothing
        v.button isa OpenButton || (v.button = own!(v, OpenButton(path=v.path)))
        return words((Icon("file-earmark", size=34px, color=colours.faint),
                      label("Ladder shows $kind only on a Mac for now", 15px), line, Box(height(4px)), v.button))
      end
      # Nothing shows this file, so the page says what it is, and its bytes are a click away
      v.button === nothing && (v.button = own!(v, HexButton()))
      return words((Icon("file-earmark-binary", size=34px, color=colours.faint), label("$(basename(v.path)) is a binary file", 15px),
                    line, Box(height(4px)), v.button))
    end
    # A table and the tree of a JSON file can be long, so what's said about them is in the top bar, where it
    # stays in sight while they scroll. Anything else has the line about it under it.
    if lowercase(splitext(v.path)[2]) in (TABLES..., TREES..., DATABASES...) || is_trace_file(v.path) || is_log_file(v.path)
      if e.buf.path == v.path && e.buf.about != about
        e.buf.about = about
        redraw_in!(e, 0)
      end
      return Box(width(grow=grow), Alignment.Start, content)
    end
    Column(width(grow=grow), child_gap=10px, content, Box(line))
  end
end
