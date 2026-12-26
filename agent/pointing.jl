# Parts of a page that you point at
#
# The page that an HTML file makes is one part of the window, so the Point
# command looks in it for the element under the mouse, like a button, a
# heading or a picture: a `WebPart`. Its label names it as CSS would, like
# `a.button`, with the line of the file where its tag starts. Show Code shows
# that line.
#
# In agent mode, the Point command (⌘⌥P) enters pointing mode to point at any
# part of a page — an element of an
# HTML page, or a block, run or widget of a Markdown, code or file page — for
# your next message. Each gets a number in a dot at its top left corner, and
# the agent is told each part by its number, so you can write "make 1 smaller".
# A click on it again stops pointing at it, and the rest count again from 1.
# They go with the message, and they go when the window shows another file.
#
# While pointing over an HTML page, the element under the mouse is lit as a
# browser's inspector lights it: its content in blue, its padding in green, its
# border in yellow and its margin in orange, with a label under it that gives
# its name, its size in the page's px and the line of the file where it is.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" px SemanticUI rect redraw_in! with_clip
@use Colors: @colorant_str, RGBA
@use "../base" exports...
@use "../additions" add_command!
@use "../files/webpage_view" exports...
@use "./window" agent_shows PageCard
@use "github.com/jkroso/UI.jl/Interface/Web/browser" => Browsers
@use "github.com/jkroso/UI.jl/Interface/Web/source" => Sources

export WebPart, web_part, part_box, part_name, part_line, part_told, WrittenAt, PointedUI, PointedParts,
       same_point, point_rect, pointed_at, point_at!, pointing, stop_pointing!, point!, point_told,
       points_told, points_words, drop_points!, draw_points, POINT_COLOUR, POINT_DOT, inspect_layers,
       inspect_words, draw_inspected

"""
An element of the page that an HTML file makes, as pointing picks it: `element`
in the page that the Browser `browser` shows, which the HTML file `file`
made. The page is one part of the window, so the element isn't a part of
the window of its own.
"""
@def mutable struct WebPart <: SemanticUI
  element::Any = nothing
  browser::Any = nothing
  file::String = ""
end

"""
The element of the page that an HTML file makes under the mouse of the
window `w`, when `node`, the part of the window under the mouse, shows that
page. It's `node` itself anywhere else, and where the page has no element.
"""
web_part(node, w) = begin
  (node isa Browsers.Browser && node.parent isa HTMLPage && node.view.page !== nothing) || return node
  at = Browsers.point(node, (w.mouse[1], w.mouse[2]))
  at === nothing && return node
  x = Browsers.element(node, at...)
  x === nothing && return node
  p = WebPart(element=x, browser=node, file=node.parent.path)
  setfield!(p, :parent, node)   # so it can reach the editor, and ⌥↑ goes from it to the page
  p
end

"""
Where the element `x` of the page that the Browser `b` shows is in the
window, as the page is drawn now: round each of its boxes, like the lines
of a link. It's nothing for an element with no box.
"""
part_box(b, x) = begin
  p = b.view.page
  r = rect(b)
  (p === nothing || r === nothing) && return nothing
  box = nothing
  for q in p.list.places
    q.element === x || continue
    box = box === nothing ? (q.left, q.top, q.left + q.wide, q.top + q.tall) :
      (min(box[1], q.left), min(box[2], q.top), max(box[3], q.left + q.wide), max(box[4], q.top + q.tall))
  end
  box === nothing && return nothing
  z, s = p.zoom, Browsers.scrolled(b)
  (left=r.left + px(box[1] * z), top=r.top + px(box[2] * z - s), width=px((box[3] - box[1]) * z), height=px((box[4] - box[2]) * z))
end

"Where the part `p` is in the window: the part of its box that the page shows now, or nothing when none of it shows"
rect(p::WebPart) = begin
  box = part_box(p.browser, p.element)
  r = rect(p.browser)
  (box === nothing || r === nothing) && return nothing
  left, top = max(box.left, r.left), max(box.top, r.top)
  right, bottom = min(box.left + box.width, r.left + r.width), min(box.top + box.height, r.top + r.height)
  (right > left && bottom > top) || return nothing
  (left=left, top=top, width=right - left, height=bottom - top)
end

"What a label calls the element `x`: the name of its tag, then its id after a # and its classes after dots, as CSS picks it, like `a.button.primary`"
part_name(x) = begin
  name = x.tag
  id = get(x.attrs, "id", "")
  isempty(id) || (name *= "#" * id)
  for c in split(get(x.attrs, "class", ""))
    name *= "." * c
  end
  length(name) > 48 ? first(name, 47) * "…" : name
end

"The HTML of each file, and its start tags, as `Sources.start_tags` gives them, with when the file last changed"
const FILE_TAGS = Dict{String,Tuple{Float64,String,Vector{Sources.StartTag}}}()

"The HTML of the file `path`, and its start tags, kept until the file changes"
file_tags(path) = begin
  at = mtime(path)
  kept = get(FILE_TAGS, path, nothing)
  kept !== nothing && kept[1] == at && return (kept[2], kept[3])
  html = isfile(path) ? read(path, String) : ""
  tags = Sources.start_tags(html)
  length(FILE_TAGS) > 64 && empty!(FILE_TAGS)
  FILE_TAGS[path] = (at, html, tags)
  (html, tags)
end

"The tag of the element `x` that each element was last found to have, as `part_tag` gives it, with the file and when it changed"
const TAG_OF = WeakKeyDict{Any,Tuple{String,Float64,Any}}()

"""
The start tag in the HTML file `path` of the element `x` of the page that
the file made, or nothing: see "where an element's tag is" in
UI.jl/Interface/Web/source.jl. It's kept until the file changes, since the label of the part
under the mouse asks for it in each frame.
"""
part_tag(path, x) = begin
  at = mtime(path)
  kept = get(TAG_OF, x, nothing)
  kept !== nothing && kept[1] == path && kept[2] == at && return kept[3]
  html, tags = file_tags(path)
  t = Sources.tag_of(tags, x)
  TAG_OF[x] = (path, at, t)
  t
end

"The line of the HTML file `path` where the tag of the element `x` starts, or 0 when Ladder can't tell"
part_line(path, x) = (t = part_tag(path, x); t === nothing ? 0 : Sources.line_column(file_tags(path)[1], t.from)[1])

"Where a part of a web page is written: its HTML file, and the line of the file where its tag starts, or 0 when Ladder can't tell"
struct WrittenAt
  file::String
  line::Int
end

const MOST_PART_WORDS = 160   # characters of a part's words that the agent is told
const MOST_TAG = 400          # characters of its tag

"The words in the element `x`, on one line, without what a <script> or a <style> holds, cut short after `most` characters"
part_words(x; most=MOST_PART_WORDS) = begin
  io = IOBuffer()
  walk(n) = n isa Browsers.Element ? (n.tag in ("script", "style", "template") || foreach(walk, n.children)) : print(io, n.text, ' ')
  walk(x)
  words = strip(replace(String(take!(io)), r"\s+" => " "))
  length(words) > most ? first(words, most - 1) * "…" : String(words)
end

"The start tag `t` as the HTML `html` writes it, on one line, cut short after `MOST_TAG` characters"
written_tag(html, t) = begin
  tag = replace(html[t.from:prevind(html, t.upto)], r"\s*\n\s*" => " ")
  length(tag) > MOST_TAG ? first(tag, MOST_TAG - 2) * "…>" : tag
end

"The element `x` as a start tag that has what its tag says now, which a script can have changed"
made_tag(x) = begin
  keys_ = sort!(collect(keys(x.attrs)), by=k -> (k != "id", k != "class", k))
  "<" * x.tag * join(" $k=\"$(replace(x.attrs[k], '"' => "&quot;"))\"" for k in keys_) * ">"
end

"Where the element `x` is in its page, as CSS picks it: the names of it and of the elements round it, from the <body> in, like `main > section.hero > a.button`"
part_path(x) = begin
  names = String[]
  while x !== nothing && !(x.tag in ("body", "html"))
    pushfirst!(names, part_name(x))
    x = x.parent
  end
  join(names, " > ")
end

"""
What the agent is told of the element `x` of the page that the HTML file
`path` made: its tag as the file writes it, with the line and the column
where it starts, and its words. An element whose tag Ladder can't find in
the file, like one that a script made, has its tag as the page has it, where
it is in the page, and the nearest element round it whose tag the file has.
"""
part_told(path, x) = begin
  html, _ = file_tags(path)
  t = part_tag(path, x)
  words = part_words(x)
  said = isempty(words) ? "" : " Its words, as the page shows them: \"$words\"."
  if t !== nothing
    line, column = Sources.line_column(html, t.from)
    return "$(written_tag(html, t)), at line $line, column $column of the file.$said"
  end
  told = "$(made_tag(x)), which Ladder can't find in the file. Its place in the page: $(part_path(x)).$said"
  up = x.parent
  while up !== nothing && !(up.tag in ("body", "html"))
    u = part_tag(path, up)
    if u !== nothing
      line, column = Sources.line_column(html, u.from)
      return told * " It's inside $(written_tag(html, u)), at line $line, column $column of the file."
    end
    up = up.parent
  end
  told
end

# --- the parts that you point at ---

"""
A UI component of a non-HTML page or the window that you pointed at for your
next message to the agent: its node (re-resolved each frame via `point_rect`),
its name, where its drawing method lives (`file`, `line`), the lines of the
page that it shows (`page_lines`, if any), and its shown words.
"""
struct PointedUI
  node::Any
  name::String
  file::String
  line::Int
  page_lines::Union{Nothing,Tuple{Int,Int}}
  words::String
end

same_point(a, b) = a === b

point_rect(e, x::Browsers.Element) = html_shown(e) ? part_box(html_browser(html_part(e)), x) : nothing
point_rect(e, x) = nothing

"What a window keeps of the parts of a page that you pointed at, for your next message to the agent"
@def mutable struct PointedParts
  path::String = ""           # the file whose page they're on
  parts::Vector{Any} = Any[]  # their elements (HTML) or `PointedUI`s, in the order that you pointed at them
  pointing::Bool = false      # true while the Point command's pointing mode is on
end

"The root of the tree that the element `x` is in"
root_of(x) = (while x.parent !== nothing; x = x.parent end; x)

"True while pointing mode from the Point command is active in the window of `e`"
pointing(e) = begin
  s = state_of(e, PointedParts)
  (agent_shows(e) && s.pointing && s.path == e.buf.path && e.popup == :none) || return false
  true
end

"Leave pointing mode in the window of `e`, keeping any parts already pointed at"
stop_pointing!(e) = begin
  s = state_of(e, PointedParts)
  s.pointing || return nothing
  s.pointing = false
  redraw_in!(e, 0)
  nothing
end

"""
Enter or leave pointing mode in agent mode: hover to inspect parts of the page,
and click to point at them for your next message to the agent.
"""
point!(e) = begin
  agent_shows(e) || return nothing
  s = state_of(e, PointedParts)
  s.path == e.buf.path || (s.path = e.buf.path; empty!(s.parts))
  s.pointing = !s.pointing
  redraw_in!(e, 0)
  nothing
end
add_command!(point!, title="Point at parts of the page for your next message to the agent", keys="cmd+opt+p")
works_here(e, ::Val{:point}) = agent_shows(e)

"""
The parts that you pointed at on the page in the window of `e`, in their order,
while agent mode shows the file that they're on. For elements of an HTML page,
when the page is made again after a change to its file, each is the element at
the same place in the new page, with the same tag, or it goes.
"""
pointed_at(e) = begin
  s = state_of(e, PointedParts)
  isempty(s.parts) && return s.parts
  (agent_shows(e) && s.path == e.buf.path) || return Any[]
  has_html = any(x -> x isa Browsers.Element, s.parts)
  if has_html
    if !html_shown(e)
      filter!(x -> !(x isa Browsers.Element), s.parts)
      return s.parts
    end
    p = html_browser(html_part(e)).view.page
    if p !== nothing && !isempty(p.list.places)
      root = root_of(first(p.list.places).element)
      for (k, x) in enumerate(s.parts)
        x isa Browsers.Element || continue
        root_of(x) === root && continue
        at = Browsers.order_of(x)
        y = root
        for i in at
          y = 1 <= i <= length(y.children) ? y.children[i] : nothing
          y isa Browsers.Element || (y = nothing; break)
        end
        s.parts[k] = y !== nothing && y.tag == x.tag ? y : nothing
      end
      filter!(!isnothing, s.parts)
      unique!(s.parts)
    end
  end
  s.parts
end

"""
Point at the part `x` of the page in the window of `e`, for your next message
to the agent, or stop pointing at it when you did already. Parts of another
file's page go.
"""
point_at!(e, x) = begin
  s = state_of(e, PointedParts)
  s.path == e.buf.path || (s.path = e.buf.path; empty!(s.parts))
  k = findfirst(p -> same_point(p, x), s.parts)
  k === nothing ? push!(s.parts, x) : deleteat!(s.parts, k)
  redraw_in!(e, 0)
  nothing
end

"Stop pointing at the parts of the page in the window of `e`, and leave pointing mode, as when they went to the agent with a message"
drop_points!(e) = (s = state_of(e, PointedParts); empty!(s.parts); s.pointing = false; redraw_in!(e, 0); nothing)

"What the agent is told of one pointed part `x` of the window of `e`"
point_told(e, x::Browsers.Element) = part_told(e.buf.path, x)
point_told(e, x::PointedUI) = begin
  drawn = isempty(x.file) ? "" : " (drawn at $(x.file):$(x.line))"
  if x.page_lines !== nothing
    from, to = x.page_lines
    lines = e.buf.lines
    where = from == to ? "line $from" : "lines $from to $to"
    if 1 <= from <= to <= length(lines)
      shown = [length(l) > 400 ? first(l, 399) * "…" : l for l in lines[from:min(to, from + 11)]]
      to > from + 11 && push!(shown, "…")
      return "A $(x.name) of the page, on $where$drawn:\n" * join(("    " * l for l in shown), "\n")
    end
    return "A $(x.name) of the page, on $where$drawn."
  end
  said = isempty(x.words) ? "" : " Its words, as the window shows them: \"$(x.words)\"."
  "A $(x.name) in the window$drawn.$said"
end

"""
What the agent is told of the parts of the page in the window of `e` that
you pointed at, for the `<ladder>` block, or "" when there are none. Each
has the number that the page shows by it.
"""
points_told(e) = begin
  parts = pointed_at(e)
  isempty(parts) && return ""
  head = length(parts) == 1 ? "The user pointed at a part of the page, which shows the number 1 by it:" :
    "The user pointed at $(length(parts)) parts of the page, which show these numbers by them:"
  join([head; ["$n. " * point_told(e, x) for (n, x) in enumerate(parts)]], "\n")
end

"The few words for you that say how many parts you pointed at, like \" · 2 points\", or \"\""
points_words(e) = (n = length(pointed_at(e)); n == 0 ? "" : n == 1 ? " · 1 point" : " · $n points")

const POINT_COLOUR = RGBA(48/255, 128/255, 236/255, 1.0)   # the line and the dot of a part that you pointed at
const POINT_DOT = 9.0   # px: the radius of the dot with a part's number

"True when `node` lies inside the window's `PageCard`"
in_page_card(node) = begin
  while node !== nothing
    node isa PageCard && return true
    node = try node.parent catch; nothing end
  end
  false
end

"The clip and clamp bounds `(left, top, wide, tall)` for drawing a pin on `x`"
point_bounds(w, e, x::Browsers.Element) = begin
  html_shown(e) || return nothing
  r = rect(html_browser(html_part(e)))
  r === nothing ? nothing : (r.left, r.top, r.width, r.height)
end
point_bounds(w, e, x::PointedUI) = begin
  if x.page_lines !== nothing || in_page_card(x.node)
    card = get(e.nodes, :page_card, nothing)
    r = card === nothing ? nothing : try rect(card) catch; nothing end
    r === nothing || return (r.left, r.top, r.width, r.height)
  end
  (0px, 0px, w.size[1], w.size[2])
end

"""
Draw a line round each part of the page in the window `w` of `e` that you
pointed at, and its number in a dot at its top left corner. They're drawn
where the page shows the parts now, so they follow it as it scrolls. A part
that's out of view shows nothing, and a dot stays inside its bounds.
"""
draw_points(ctx, w, e) = begin
  parts = pointed_at(e)
  isempty(parts) && return nothing
  face = Face(SANS, "Bold", 11px, colorant"white", false)
  for (n, x) in enumerate(parts)
    bounds = point_bounds(w, e, x)
    bounds === nothing && continue
    box = point_rect(e, x)
    box === nothing && continue
    rl, rt, rw, rh = bounds
    left, top, wide, tall = num(rl), num(rt), num(rw), num(rh)
    x0, y0, x1, y1 = num(box.left), num(box.top), num(box.left + box.width), num(box.top + box.height)
    (x1 > left && x0 < left + wide && y1 > top && y0 < top + tall) || continue
    with_clip(ctx, rl, rt, rw, rh) do
      round_box(ctx, x0 + 0.5, y0 + 0.5, max(1, x1 - x0 - 1), max(1, y1 - y0 - 1), 3;
                fill=RGBA(POINT_COLOUR.r, POINT_COLOUR.g, POINT_COLOUR.b, 0.08), line=POINT_COLOUR, wide=1.5)
    end
    cx = clamp(x0, left + POINT_DOT + 1, left + wide - POINT_DOT - 1)
    cy = clamp(y0, top + POINT_DOT + 1, top + tall - POINT_DOT - 1)
    disc(ctx, cx, cy, POINT_DOT + 1.5, colorant"white")
    disc(ctx, cx, cy, POINT_DOT, POINT_COLOUR)
    words = string(n)
    write_ink(ctx, words, cx - num(measure(face, words)) / 2, cy + 4, face)
  end
  nothing
end

# --- the part under the mouse, as an inspector lights it ---

"The box of each element of the page `p`, as its layout made it, for the last page that was asked about"
const PAGE_BOXES = Ref{Tuple{Any,IdDict{Any,Any}}}((nothing, IdDict{Any,Any}()))

"The first box that the layout of the page that the Browser `b` shows made for the element `x`, or nothing"
layout_box(b, x) = begin
  p = b.view.page
  p === nothing && return nothing
  kept = PAGE_BOXES[]
  if kept[1] !== p
    boxes = IdDict{Any,Any}()
    note(o) = (o.element === nothing || haskey(boxes, o.element) || (boxes[o.element] = o); foreach(note, o.children); foreach(note, o.over))
    note(p.root)
    PAGE_BOXES[] = kept = (p, boxes)
  end
  get(kept[2], x, nothing)
end

"""
The layers of the element `x` of the page that the Browser `b` shows, as an
inspector lights them: for each of its boxes, its margin, its border, its
padding and its content, each as `(left, top, right, bottom)` in the window,
in px as numbers. An element in lines of text, like a link, has a box on each
line, and those have content only: the four are the same. It's empty for an
element with no box.
"""
inspect_layers(b, x) = begin
  p = b.view.page
  r = rect(b)
  (p === nothing || r === nothing) && return NTuple{4,NTuple{4,Float64}}[]
  z, s = p.zoom, Browsers.scrolled(b)
  left, top = num(r.left), num(r.top)
  places = [q for q in p.list.places if q.element === x]
  o = length(places) == 1 ? layout_box(b, x) : nothing
  out = NTuple{4,NTuple{4,Float64}}[]
  for q in places
    edge = (left + q.left * z, top + q.top * z - s, left + (q.left + q.wide) * z, top + (q.top + q.tall) * z - s)
    if o === nothing
      push!(out, (edge, edge, edge, edge))
      continue
    end
    # Each is top, right, bottom, left, as CSS has them. A margin that pulls a box in has nothing to light.
    grow(a, by) = (a[1] - by[4] * z, a[2] - by[1] * z, a[3] + by[2] * z, a[4] + by[3] * z)
    shrink(a, by) = (a[1] + by[4] * z, a[2] + by[1] * z, max(a[1] + by[4] * z, a[3] - by[2] * z), max(a[2] + by[1] * z, a[4] - by[3] * z))
    margin = grow(edge, max.(o.margin, 0.0))
    inner = shrink(edge, o.border)
    push!(out, (margin, edge, inner, shrink(inner, o.padding)))
  end
  out
end

"A length in the page's px as an inspector writes it: with at most two places after the point, and none for a whole number"
page_px(v) = (t = string(round(v, digits=2)); endswith(t, ".0") ? t[1:end-2] : t)

"""
The words of the label of the element `x`, as an inspector writes them:
its name as CSS picks it, its border's width and height in the page's px,
and where the file has it, `place`, like "index.html:98"
"""
inspect_words(b, x, place) = begin
  p = b.view.page
  places = p === nothing ? () : [q for q in p.list.places if q.element === x]
  isempty(places) && return (part_name(x), "", place)
  wide = maximum(q.left + q.wide for q in places) - minimum(q.left for q in places)
  tall = maximum(q.top + q.tall for q in places) - minimum(q.top for q in places)
  (part_name(x), "$(page_px(wide)) × $(page_px(tall))", place)
end

# An inspector's colours: the content, the padding, the border and the margin
const INSPECT_CONTENT = RGBA(111/255, 168/255, 220/255, 0.66)
const INSPECT_PADDING = RGBA(147/255, 196/255, 125/255, 0.55)
const INSPECT_BORDER = RGBA(255/255, 229/255, 153/255, 0.66)
const INSPECT_MARGIN = RGBA(246/255, 178/255, 107/255, 0.66)
const INSPECT_TAG = RGBA(136/255, 18/255, 128/255, 1.0)      # the name of the tag in the label
const INSPECT_NAMES = RGBA(26/255, 26/255, 166/255, 1.0)     # its id and its classes
const INSPECT_SIZE = RGBA(0.33, 0.33, 0.33, 1.0)              # its size, and where the file has it

"Fill what's inside `outer` and not inside `inner`, each `(left, top, right, bottom)`, with `colour`: four strips"
fill_ring(ctx, outer, inner, colour) = begin
  strip(x0, y0, x1, y1) = (x1 > x0 && y1 > y0) && round_box(ctx, x0, y0, x1 - x0, y1 - y0, 0; fill=colour)
  strip(outer[1], outer[2], outer[3], inner[2])
  strip(outer[1], inner[4], outer[3], outer[4])
  strip(outer[1], inner[2], inner[1], inner[4])
  strip(inner[3], inner[2], outer[3], inner[4])
  nothing
end

"""
Light the part `p` under the mouse of the window `w` as a browser's
inspector does: its margin, border, padding and content in their colours,
in the page only, and a label with `place`, where the file has it, under the
part, or over it where there's no room under it.
"""
draw_inspected(ctx, w, p::WebPart, place) = begin
  b = p.browser
  r = rect(b)
  r === nothing && return nothing
  layers = inspect_layers(b, p.element)
  isempty(layers) && return nothing
  with_clip(ctx, r.left, r.top, r.width, r.height) do
    for (margin, edge, inner, content) in layers
      fill_ring(ctx, margin, edge, INSPECT_MARGIN)
      fill_ring(ctx, edge, inner, INSPECT_BORDER)
      fill_ring(ctx, inner, content, INSPECT_PADDING)
      content[3] > content[1] && content[4] > content[2] &&
        round_box(ctx, content[1], content[2], content[3] - content[1], content[4] - content[2], 0; fill=INSPECT_CONTENT)
    end
  end
  # The label goes under the margin of the whole part, as wide as its words
  name, size, at = inspect_words(b, p.element, place)
  tag = p.element.tag
  face(colour, style="") = Face(SANS, style, 11px, colour, false)
  pieces = [(tag, face(INSPECT_TAG, "Medium")), (name[ncodeunits(tag)+1:end], face(INSPECT_NAMES)),
            ("  " * size, face(INSPECT_SIZE)), ("  " * at, face(INSPECT_SIZE))]
  filter!(x -> !isempty(strip(x[1])), pieces)
  across = sum(num(measure(f, t)) for (t, f) in pieces) + 16
  tall = 22.0
  low, high = minimum(l[1][2] for l in layers), maximum(l[1][4] for l in layers)
  left = clamp(minimum(l[1][1] for l in layers), num(r.left) + 4, max(num(r.left) + 4, num(r.left + r.width) - across - 4))
  bottom = num(r.top + r.height)
  top = high + 6 + tall <= bottom - 4 ? high + 6 : low - 6 - tall >= num(r.top) + 4 ? low - 6 - tall : num(r.top) + 4
  round_box(ctx, left, top + 1, across, tall, 3; fill=RGBA(0, 0, 0, 0.12))   # its shadow
  round_box(ctx, left, top, across, tall, 3; fill=RGBA(1, 1, 1, 1), line=RGBA(0, 0, 0, 0.15), wide=1.0)
  x = left + 8
  for (t, f) in pieces
    write_ink(ctx, t, x, top + 15, f)
    x += num(measure(f, t))
  end
  nothing
end
