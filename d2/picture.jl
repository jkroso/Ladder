# The picture of a D2 diagram, as UI.jl's Mermaid component draws pictures:
# its shapes, its connections and its containers, each with its place. The
# boxes are placed by the same layout as a Mermaid flowchart's, so a D2
# diagram looks like the other diagrams in a page, in the page's own colours.
# A colour that the code gives, like `style.fill: "#e0f0ff"`, is that colour.
#
# Each shape is a part that you can select: a :box with its id as its key, a
# container a :group, and a connection a :line with its number. edits.jl says
# how each is changed.

@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid/picture" Point Part Shape Stroke Words Picture Problem Pen Label label write! flat halfway paint on
@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid/graph" => Graph
@use Colors: RGB, RGBA
@use "./parse" D2Diagram D2Shape D2Edge parse_d2 container

"The way that the boxes of a diagram or a container go, from what its `direction` says"
way(direction::AbstractString) = (d = lowercase(strip(direction));
  d == "right" ? :LR : d == "left" ? :RL : d == "up" ? :BT : :TB)

"The outline that each kind of D2 shape is drawn with. See `outline!` in UI.jl's Mermaid/main.jl."
const OUTLINES = Dict(
  "rectangle" => :rect, "square" => :rect, "page" => :page, "parallelogram" => :lean_right, "document" => :document,
  "cylinder" => :cylinder, "queue" => :queue, "package" => :package, "step" => :step, "callout" => :callout,
  "stored_data" => :stored_data, "person" => :person, "c4-person" => :person, "diamond" => :diamond, "oval" => :circle,
  "circle" => :circle, "hexagon" => :hexagon, "cloud" => :cloud, "text" => :text, "code" => :rect, "class" => :table,
  "sql_table" => :table, "image" => :rect, "sequence_diagram" => :rect)

outline_of(s::D2Shape) = begin
  k = get(OUTLINES, s.shape, :rect)
  k == :rect && (n = tryparse(Float64, strip(get(s.style, "border-radius", "0")))) !== nothing && n > 0 && return :round
  k == :circle && truthy(get(s.style, "double-border", "")) && return :double_circle
  k
end

"True for a style's value that says yes"
truthy(v::AbstractString) = lowercase(strip(v)) in ("true", "1", "yes")

"Where a connection stops when it meets a box of the outline `k`"
meets(k::Symbol) = k == :diamond ? :diamond : k in (:circle, :double_circle) ? :circle : :rect

"A number that a style or an attribute gives, or nothing"
number(v) = v === nothing ? nothing : tryparse(Float64, replace(strip(v), r"px$" => ""))

"How big a shape of the outline `k` is around a label that's `w` by `h`, for text of the size `u`"
room(k::Symbol, s::D2Shape, w, h, u) = begin
  wide, tall = w + 2.2u, h + 1.3u
  k == :diamond ? (t = h + 2.4u; (w * t / (t - h) + u, t)) :
  k in (:circle, :double_circle) ? (s.shape == "circle" ? (d = hypot(w, h) + 1.2u; (d, d)) : (1.42w + 1.2u, 1.42h + 1.0u)) :
  k == :hexagon ? (wide + 0.5tall, tall) :
  k == :cylinder ? (wide, tall + 1.1u) :
  k == :queue ? (wide + 1.2u, tall) :
  k == :lean_right ? (wide + 0.7tall, tall) :
  k == :step ? (wide + 0.7tall, tall) :
  k == :page ? (wide + 0.6u, tall) :
  k in (:document, :package) ? (wide, tall + 0.6u) :
  k == :callout ? (wide, tall + 0.8u) :
  k == :stored_data ? (wide + 1.2u, tall) :
  k == :cloud ? (1.4wide, 1.6tall) :
  k == :person ? (max(w + 0.4u, 3.2u), 3.8u + h) :
  k == :text ? (w + 0.4u, h + 0.2u) :
  s.shape == "square" ? (d = max(wide, tall); (d, d)) : (max(wide, 2.6u), tall)
end

"The size of a table's rows, its header's and each column's, for text of the size `u`"
table_room(pen::Pen, s::D2Shape, u) = begin
  head = label(pen, s.label; bold=true)
  names = [label(pen, r[1]; size=0.92u) for r in s.rows]
  types = [label(pen, r[2]; size=0.92u) for r in s.rows]
  tags = [label(pen, constraint_tag(r[3]); size=0.75u, bold=true) for r in s.rows]
  wn = maximum((l.w for l in names); init=0.0)
  wt = maximum((l.w for l in types); init=0.0)
  wc = maximum((l.w for l in tags); init=0.0)
  row = 1.7u
  w = max(head.w + 2.4u, wn + wt + wc + 3.6u + (wc > 0 ? 0.8u : 0.0))
  (w=w, h=2.1u + row * length(s.rows), head=head, names=names, types=types, tags=tags, row=row, wc=wc)
end

"The short word for a column's constraint, as D2 shows it"
constraint_tag(c::AbstractString) = (c = lowercase(strip(c));
  isempty(c) ? "" : c == "primary_key" ? "PK" : c == "foreign_key" ? "FK" : c == "unique" ? "UNQ" : uppercase(first(c, 3)))

"The colour, the edge, the thickness of the edge, its dashes and the colour of the text that a shape's style gives"
looks(style::AbstractDict, u; fill=:node, line=:edge, thick=0.08u, text=:text) = begin
  if haskey(style, "fill")
    f = paint(unquote(style["fill"]))
    f === nothing || (fill = f; text = on(f))
  end
  haskey(style, "stroke") && (line = something(paint(unquote(style["stroke"])), line))
  (n = number(get(style, "stroke-width", nothing))) === nothing || (thick = n * u / 16)
  dash = (n = number(get(style, "stroke-dash", nothing))) !== nothing && n > 0 ? :dashed : :solid
  haskey(style, "font-color") && (text = something(paint(unquote(style["font-color"])), text))
  (n = number(get(style, "opacity", nothing))) === nothing || (fill = (fill, clamp(n, 0.0, 1.0)))
  fill, line, thick, dash, text
end

unquote(s::AbstractString) = (s = strip(s); length(s) >= 2 && s[1] in ('"', '\'') && s[end] == s[1] ? s[2:end-1] : String(s))

"The size of a shape's words, from its style's font-size, which D2 counts from 16"
text_size(style, u; base=u) = (n = number(get(style, "font-size", nothing))) === nothing ? base : n * u / 16

"What the end of a connection has, from D2's name for an arrowhead's shape"
arrowhead(shape::AbstractString, has::Symbol) =
  isempty(shape) ? has :
  shape in ("triangle",) ? :arrow :
  shape == "arrow" ? :open :
  shape in ("diamond",) ? :hollow :
  shape in ("filled-diamond",) ? :diamond :
  shape in ("circle", "filled-circle") ? :circle :
  shape == "box" || shape == "filled-box" ? :cross :
  startswith(shape, "cf-") ? :open :
  shape == "none" ? :none : has

const NEAR = Set(["top-left", "top-center", "top-right", "center-left", "center-right", "bottom-left", "bottom-center", "bottom-right"])

"True for a shape that's placed at an edge of the diagram, like a title, instead of among the others"
placed_near(d::D2Diagram, s::D2Shape) = get(s.meta, "near", "") in NEAR && !container(d, s.id)

"""
The picture of the D2 diagram that `code` describes, with its text measured by
`pen`. It's a `Problem` for code that can't be read. `given` gives values to
`\${name}` in labels, like the sums of the page that the diagram is in.
"""
d2_picture(code::AbstractString, pen::Pen; given=Dict{String,String}()) = begin
  d = parse_d2(code; given)
  isempty(d.problems) || throw(Problem(d.problems[1]...))
  picture_of(d, pen)
end

picture_of(d::D2Diagram, pen::Pen) = begin
  u = pen.size
  boxes, links = Graph.Box[], Graph.Link[]
  box_of = Dict{String,Int}()
  labels = Dict{String,Label}()
  tables = Dict{String,Any}()
  laid = filter(s -> !placed_near(d, s), d.shapes)
  for s in laid
    inside = isempty(s.parent) ? 0 : get(box_of, s.parent, 0)
    bold = truthy(get(s.style, "bold", ""))
    italic = truthy(get(s.style, "italic", ""))
    if container(d, s.id)
      l = label(pen, s.label; most=24u, size=text_size(s.style, u; base=1.05u), bold=true, italic)
      labels[s.id] = l
      push!(boxes, Graph.Box(max(l.w + 2u, 5u), l.h + 2.4u; inside, dir=way(get(s.meta, "direction", d.direction)),
                             head=isempty(l.lines) ? 0.0 : l.h + 0.5u, least=l.w + 2u, pad=1.3u))
    elseif outline_of(s) == :table
      t = table_room(pen, s, u)
      tables[s.id] = t
      push!(boxes, Graph.Box(t.w, t.h; inside))
    else
      k = outline_of(s)
      l = label(pen, s.label; most=(k == :text ? 30u : 15u), size=text_size(s.style, u), bold, italic)
      labels[s.id] = l
      w, h = room(k, s, l.w, l.h, u)
      (n = number(get(s.meta, "width", nothing))) === nothing || (w = n * u / 16)
      (n = number(get(s.meta, "height", nothing))) === nothing || (h = n * u / 16)
      push!(boxes, Graph.Box(w, h; shape=meets(k), inside))
    end
    box_of[s.id] = length(boxes)
  end
  edge_labels = Label[]
  drawn = Int[]   # the connections that have a box at each end
  for (i, e) in enumerate(d.edges)
    (haskey(box_of, e.from) && haskey(box_of, e.to)) || continue
    l = label(pen, e.label; most=13u, size=0.92text_size(e.style, u))
    push!(edge_labels, l)
    push!(drawn, i)
    push!(links, Graph.Link(box_of[e.from], box_of[e.to]; lw=isempty(l.lines) ? 0.0 : l.w + 0.8u, lh=isempty(l.lines) ? 0.0 : l.h + 0.3u))
  end
  w, h = isempty(boxes) ? (0.0, 0.0) : Graph.arrange!(boxes, links; dir=way(d.direction), nodesep=2.6u, ranksep=3.4u, pad=1.2u)

  # Shapes placed near an edge of the diagram, like a title, go over it or under it
  near = filter(s -> placed_near(d, s), d.shapes)
  near_label(s) = label(pen, s.label; most=40u, size=text_size(s.style, u; base=s.shape == "text" ? u : u),
                        bold=truthy(get(s.style, "bold", "")), italic=truthy(get(s.style, "italic", "")))
  tops = [(s, near_label(s)) for s in near if !startswith(s.meta["near"], "bottom")]
  bottoms = [(s, near_label(s)) for s in near if startswith(s.meta["near"], "bottom")]
  above = sum((l.h + 0.8u for (_, l) in tops); init=0.0)
  below = sum((l.h + 0.8u for (_, l) in bottoms); init=0.0)
  wide = max(w, maximum((l.w + 1u for (_, l) in [tops; bottoms]); init=0.0))
  edge = 0.5u
  ox = edge + (wide - w) / 2
  oy = edge + above

  items, parts = Any[], Part[]
  moved(p) = (p[1] + ox, p[2] + oy)
  rect(id) = (b = boxes[box_of[id]]; (ox + b.x - b.w / 2, oy + b.y - b.h / 2, b.w, b.h))
  # The containers first, the outer ones under the inner ones
  depth(s) = (n = 0; p = s.parent; while !isempty(p) && haskey(d.index, p); n += 1; p = d.shapes[d.index[p]].parent end; n)
  for s in sort(filter(s -> container(d, s.id) && haskey(box_of, s.id), laid), by=depth)
    x, y, bw, bh = rect(s.id)
    k = outline_of(s)
    k in (:table, :text, :person) && (k = :rect)
    fill, line, thick, dash, text = looks(s.style, u; fill=:group, line=:line)
    push!(items, Shape(k, x, y, bw, bh; fill, line, thick, dash))
    l = labels[s.id]
    write!(items, l, x + bw / 2, y + 0.55u + l.h / 2; colour=text == :text ? :dim : text)
    push!(parts, Part(:group, s.id, (x, y, bw, bh); shape=k, words=(x + bw / 2, y + 0.55u + max(l.h, 1.35u) / 2), room=(l.w, l.h)))
  end
  for (k, i) in enumerate(drawn)
    e = d.edges[i]
    l = links[k]
    isempty(l.path) && continue
    colour = haskey(e.style, "stroke") ? something(paint(unquote(e.style["stroke"])), :link) : :link
    thick = (n = number(get(e.style, "stroke-width", nothing))) === nothing ? 0.09u : n * u / 16
    dash = (n = number(get(e.style, "stroke-dash", nothing))) !== nothing && n > 0 ? :dashed : :solid
    el = edge_labels[k]
    around = isempty(el.lines) ? NTuple{4,Float64}[] : [(ox + l.lx - l.lw / 2 + 0.15u, oy + l.ly - l.lh / 2, l.lw - 0.3u, l.lh)]
    push!(items, Stroke(moved.(l.path); curved=true, colour, thick, dash,
                        from=arrowhead(e.src_shape, e.src), to=arrowhead(e.dst_shape, e.dst), tip=0.75u, around))
    text = haskey(e.style, "font-color") ? something(paint(unquote(e.style["font-color"])), :text) : :text
    write!(items, el, ox + l.lx, oy + l.ly; colour=text)
    path = flat(moved.(l.path))
    words = isempty(el.lines) ? halfway(path) : (ox + l.lx, oy + l.ly)
    box = isempty(el.lines) ? (words[1], words[2], 0.0, 0.0) : (ox + l.lx - l.lw / 2, oy + l.ly - l.lh / 2, l.lw, l.lh)
    push!(parts, Part(:line, i, box; path, words, room=(el.w, el.h)))
  end
  for s in laid
    (container(d, s.id) || !haskey(box_of, s.id)) && continue
    x, y, bw, bh = rect(s.id)
    k = outline_of(s)
    if k == :table
      table!(items, s, tables[s.id], x, y, bw, u)
      push!(parts, Part(:box, s.id, (x, y, bw, bh); shape=:rect, words=(x + bw / 2, y + 1.05u), room=(tables[s.id].head.w, tables[s.id].head.h)))
      continue
    end
    fill, line, thick, dash, text = looks(s.style, u)
    l = labels[s.id]
    if k == :text
      write!(items, l, x + bw / 2, y + bh / 2; colour=text)
      push!(parts, Part(:box, s.id, (x, y, bw, bh); shape=:rect, words=(x + bw / 2, y + bh / 2), room=(l.w, l.h)))
      continue
    end
    # Copies behind a shape, for `multiple` and `3d`, and its shadow
    lift = 0.3u
    truthy(get(s.style, "shadow", "")) && push!(items, Shape(k, x + lift, y + lift, bw, bh; fill=(:text, 0.12), line=nothing))
    if truthy(get(s.style, "multiple", "")) || truthy(get(s.style, "3d", ""))
      push!(items, Shape(k, x + lift, y - lift, bw, bh; fill, line, thick, dash))
    end
    if k == :person
      fig = (x + bw / 2 - 1.4u, y, 2.8u, 3.4u)
      push!(items, Shape(k, fig...; fill, line, thick, dash))
      ty = y + 3.8u + l.h / 2
      write!(items, l, x + bw / 2, ty; colour=haskey(s.style, "font-color") ? text : :text)
      push!(parts, Part(:box, s.id, (x, y, bw, bh); shape=:rect, words=(x + bw / 2, ty), room=(l.w, l.h)))
      continue
    end
    push!(items, Shape(k, x, y, bw, bh; fill, line, thick, dash))
    if k in (:rect, :round) && truthy(get(s.style, "double-border", ""))
      push!(items, Shape(k, x + 0.25u, y + 0.25u, bw - 0.5u, bh - 0.5u; fill=nothing, line, thick, dash))
    end
    # The words of a drum are under its lid, and those of a sheet with a wave over the wave
    dy = k == :cylinder ? 0.3u : k in (:document, :callout) ? -0.3u : k == :package ? 0.3u : 0.0
    write!(items, l, x + bw / 2, y + bh / 2 + dy; colour=text)
    push!(parts, Part(:box, s.id, (x, y, bw, bh); shape=k, words=(x + bw / 2, y + bh / 2 + dy), room=(l.w, l.h)))
  end
  # The shapes near an edge: titles over the diagram and notes under it
  W = wide + 2edge
  ty = edge
  for (s, l) in tops
    x = endswith(s.meta["near"], "left") ? edge + l.w / 2 : endswith(s.meta["near"], "right") ? W - edge - l.w / 2 : W / 2
    _, _, _, _, text = looks(s.style, u)
    write!(items, l, x, ty + l.h / 2; colour=text)
    push!(parts, Part(:box, s.id, (x - l.w / 2, ty, l.w, l.h); words=(x, ty + l.h / 2), room=(l.w, l.h)))
    ty += l.h + 0.8u
  end
  by = oy + h + 0.8u
  for (s, l) in bottoms
    x = endswith(s.meta["near"], "left") ? edge + l.w / 2 : endswith(s.meta["near"], "right") ? W - edge - l.w / 2 : W / 2
    _, _, _, _, text = looks(s.style, u)
    write!(items, l, x, by + l.h / 2; colour=text)
    push!(parts, Part(:box, s.id, (x - l.w / 2, by, l.w, l.h); words=(x, by + l.h / 2), room=(l.w, l.h)))
    by += l.h + 0.8u
  end
  # A click chooses a shape before a connection, and a connection before a container: the smallest of those first
  order(p::Part) = p.kind == :box ? (1, 0.0) : p.kind == :line ? (2, 0.0) : (3, p.box[3] * p.box[4])
  Picture(W, oy + h + below + edge, items, sort(parts, by=order))
end

"Put a table, a `sql_table` or a `class`, in the picture: a header with its name, then a row for each of its columns or members"
table!(items, s::D2Shape, t, x, y, w, u) = begin
  fill, line, thick, dash, text = looks(s.style, u)
  head_fill = haskey(s.style, "fill") ? fill : :accent
  head_text = haskey(s.style, "fill") ? text : :on_accent
  push!(items, Shape(:rect, x, y, w, t.h; fill=:node, line, thick, dash))
  push!(items, Shape(:rect, x, y, w, 2.1u; fill=head_fill, line, thick, dash))
  write!(items, t.head, x + w / 2, y + 1.05u; colour=head_text)
  for (i, r) in enumerate(s.rows)
    ry = y + 2.1u + t.row * (i - 0.5)
    i > 1 && push!(items, Stroke([(x + 0.5u, ry - t.row / 2), (x + w - 0.5u, ry - t.row / 2)]; colour=:line, thick=0.05u))
    write!(items, t.names[i], x + 1u + t.names[i].w / 2, ry; colour=:text)
    tl = t.types[i]
    right = x + w - 1u - (t.wc > 0 ? t.wc + 0.8u : 0.0)
    write!(items, tl, right - tl.w / 2, ry; colour=:dim)
    tag = t.tags[i]
    isempty(tag.lines) || write!(items, tag, x + w - 1u - tag.w / 2, ry; colour=:accent)
  end
  items
end

export d2_picture, picture_of, way, OUTLINES, outline_of
