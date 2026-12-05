# Changing a D2 diagram where it's drawn. UI.jl's Mermaid component asks four
# functions of each kind of diagram that can be changed (see `EDITORS` in its
# main.jl), and these are D2's:
#
#   - `said(code, kind, key)`: the words of a part, as you type them.
#   - `reword(code, kind, key, text)`: the code with other words for the part.
#   - `tools(code, kind, key)`: what you can do to the part that's selected.
#   - `use(code, tool, kind, key, arg)`: the code after a tool is used.
#
# A change rewrites only the code that says the thing that changed: a label is
# changed where it's written, an arrow where it's drawn, and an attribute that
# the code doesn't give yet goes on a line of its own at the end, like
# `api.shape: hexagon`. The rest of the code, with its comments, stays as it was.

@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid/picture" Tool
@use "./parse" D2Diagram D2Shape D2Edge Chain parse_d2 cut idof unquoted NO_SPAN SHAPE_KINDS RESERVED

"`code` with the bytes `at` replaced by `new`"
spliced(code::AbstractString, at::UnitRange{Int}, new::AbstractString) =
  String(codeunits(code)[1:first(at)-1]) * new * String(codeunits(code)[last(at)+1:end])

"`code` with `line` added at its end, on a line of its own"
appended(code::AbstractString, lines::AbstractString...) = begin
  body = rstrip(code, ['\n', ' ', '\t'])
  isempty(body) ? join(lines, "\n") * "\n" : body * "\n" * join(lines, "\n") * "\n"
end

"A label as D2 code writes it: as it is when it can be, else in double quotes"
written(text::AbstractString) = begin
  t = String(text)
  plain = !isempty(t) && t == strip(t) && !occursin(r"[;{}#|\"'\[\]\n\\]", t) && !startswith(t, "-") && !occursin(r"->|<-|--", t)
  plain ? t : "\"" * replace(t, "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n") * "\""
end

"A name in a path as D2 code writes it: as it is when it can be, else in double quotes"
written_name(name::AbstractString) =
  occursin(r"^[\p{L}\p{N}_][\p{L}\p{N}_ ]*(?<! )$", name) ? String(name) :
  "\"" * replace(name, "\\" => "\\\\", "\"" => "\\\"") * "\""

"The path of a shape as code at the root writes it"
path_text(s::D2Shape) = join(written_name.(s.path), ".")

"The words that the part `key` of the kind `kind` shows, as you type them: what's written in the code, before its `\${…}` are filled in"
d2_said(code, kind::Symbol, key) = begin
  d = parse_d2(code)
  if kind in (:box, :group)
    haskey(d.index, key) || return ""
    s = d.shapes[d.index[key]]
    isempty(s.label_at) && return s.label
    raw = cut(code, s.label_at)
    startswith(raw, "|") ? s.label : unquoted(raw)
  elseif kind == :line
    1 <= key <= length(d.edges) || return ""
    e = d.edges[key]
    isempty(e.label_at) ? "" : unquoted(cut(code, e.label_at))
  else
    ""
  end
end

"The D2 `code` with `text` as the words of the part `key` of the kind `kind`"
d2_reword(code, kind::Symbol, key, text) = begin
  d = parse_d2(code)
  text = strip(text)
  if kind in (:box, :group)
    (haskey(d.index, key) && !isempty(text)) || return code
    s = d.shapes[d.index[key]]
    isempty(s.label_at) || return spliced(code, s.label_at, written(text))
    # A shape that only its name labels gets a label where it's first named alone, as `x` or `x: {`
    for at in s.says
      stmt = cut(code, at)
      m = match(r"^([^:{]*?)\s*(:\s*)?(\{.*)?$"s, stmt)
      m === nothing && continue
      key_part = m[1]
      any(n -> lowercase(strip(n)) in RESERVED, split(key_part, '.')) && continue
      if m[3] === nothing && m[2] === nothing
        return spliced(code, at, key_part * ": " * written(text))
      elseif m[3] !== nothing
        return spliced(code, at, key_part * ": " * written(text) * " " * m[3])
      end
    end
    appended(code, path_text(s) * ": " * written(text))
  elseif kind == :line
    1 <= key <= length(d.edges) || return code
    e = d.edges[key]
    isempty(e.label_at) || return isempty(text) ? remove_label(code, d, e) : spliced(code, e.label_at, written(text))
    isempty(text) && return code
    c = d.chains[e.chain]
    if length(c.edges) == 1 && cut(code, last(c.key_at)+1:last(c.at)) |> strip |> isempty
      return spliced(code, c.key_at, cut(code, c.key_at) * ": " * written(text))
    end
    appended(code, edge_ref(d, key) * ".label: " * written(text))
  else
    code
  end
end

"The code without the label of the connection `e`, and the colon before it"
remove_label(code, d::D2Diagram, e::D2Edge) = begin
  c = d.chains[e.chain]
  tail = cut(code, last(c.key_at)+1:first(e.label_at)-1)
  occursin(r"^\s*:\s*$", tail) || return spliced(code, e.label_at, "\"\"")
  spliced(code, last(c.key_at)+1:last(e.label_at), "")
end

"How code at the root names the connection `i`: `(a -> b)[0]`"
edge_ref(d::D2Diagram, i::Int) = begin
  e = d.edges[i]
  n = count(k -> d.edges[k].from == e.from && d.edges[k].to == e.to, 1:i-1)
  "(" * path_text(d.shapes[d.index[e.from]]) * " -> " * path_text(d.shapes[d.index[e.to]]) * ")[$n]"
end

"A name for a new shape in the container `parent` that no shape has yet"
fresh(d::D2Diagram, parent::AbstractString="") = begin
  n = 1
  while haskey(d.index, (isempty(parent) ? "" : parent * ".") * "shape$n")
    n += 1
  end
  "shape$n"
end

"""
The code with `attr`, like "shape" or "style.fill", set to `value` for the
shape `s`: where the code sets it now, or on a line of its own at the end.
"""
set_attr(code, s::D2Shape, attr::AbstractString, value::AbstractString) =
  haskey(s.set_at, attr) ? spliced(code, s.set_at[attr], written(value)) :
  appended(code, path_text(s) * "." * attr * ": " * written(value))

"The same for the connection `i`"
set_edge_attr(code, d::D2Diagram, i::Int, attr::AbstractString, value::AbstractString) = begin
  e = d.edges[i]
  haskey(e.set_at, attr) ? spliced(code, e.set_at[attr], written(value)) :
  appended(code, edge_ref(d, i) * "." * attr * ": " * written(value))
end

"""
`code` without the bytes of each of `spans`. A span that's the only thing on
its lines takes its lines with it. A span in another one goes with that one.
"""
removed(code::AbstractString, spans) = begin
  spans = sort!(unique(filter(!isempty, collect(spans))), by=first)
  kept = UnitRange{Int}[]
  for s in spans
    isempty(kept) || last(kept[end]) < first(s) || (last(s) <= last(kept[end]) ? continue : (kept[end] = first(kept[end]):last(s); continue))
    push!(kept, s)
  end
  b = codeunits(code)
  for s in reverse(kept)
    a, z = first(s), last(s)
    # Spaces and a semicolon after it go too
    while z < length(b) && (b[z+1] == UInt8(' ') || b[z+1] == UInt8('\t')); z += 1 end
    z < length(b) && b[z+1] == UInt8(';') && (z += 1; while z < length(b) && b[z+1] == UInt8(' '); z += 1 end)
    line_start = something(findprev(==(UInt8('\n')), b, a - 1), 0) + 1
    line_end = something(findnext(==(UInt8('\n')), b, z + 1), length(b) + 1)
    before = String(b[line_start:a-1])
    after = String(b[z+1:line_end-1])
    if isempty(strip(before)) && (isempty(strip(after)) || startswith(strip(after), "#"))
      a, z = line_start, min(line_end, length(b))
    end
    code = String(b[1:a-1]) * String(b[z+1:end])
    b = codeunits(code)
  end
  code
end

"The ids of the shape `id` and of each shape in it"
inside(d::D2Diagram, id::AbstractString) = Set(s.id for s in d.shapes if s.id == id || startswith(s.id, id * "."))

"""
A chain without some of its connections, as code: runs of the shapes that it
joins with their arrows, with a semicolon between two runs. A shape that's on
its own in a run stays, as a name. `gone(k)` is true for the connection `k` of
the chain that goes, and `dropped` for the shapes that go too.
"""
rechained(code, c::Chain, gone::Function, dropped::Set{String}, ids::Vector{String}) = begin
  tail = cut(code, last(c.key_at)+1:last(c.at))
  runs = String[]
  run = String[]
  joins = 0
  close!() = begin
    isempty(run) && return
    push!(runs, joins > 0 ? join(run) * tail : run[1])
    empty!(run); joins = 0
  end
  for k in eachindex(c.ends)
    if ids[k] in dropped
      close!()
      continue
    end
    if isempty(run)
      push!(run, cut(code, c.ends[k]))
    elseif gone(k - 1)
      close!()
      push!(run, cut(code, c.ends[k]))
    else
      push!(run, " " * cut(code, c.ops[k-1]) * " " * cut(code, c.ends[k]))
      joins += 1
    end
  end
  close!()
  join(runs, "; ")
end

"The ids of the shapes at the ends of the chain `c`, as the diagram `d` knows them"
chain_ids(d::D2Diagram, c::Chain) = begin
  ids = String[]
  for (k, i) in enumerate(c.edges)
    e = d.edges[i]
    k == 1 && push!(ids, e.from)
    push!(ids, e.to)
  end
  length(ids) == length(c.ends) ? ids : [i <= length(ids) ? ids[i] : "" for i in eachindex(c.ends)]
end

"The code without the shape `id`, what's in it, and the connections to them"
without_shape(code, d::D2Diagram, id) = begin
  gone = inside(d, id)
  spans = UnitRange{Int}[]
  for s in d.shapes
    s.id in gone && append!(spans, s.says)
  end
  for e in d.edges
    (e.from in gone || e.to in gone) && haskey(e.set_at, ":ref") && push!(spans, e.set_at[":ref"])
  end
  changes = Tuple{UnitRange{Int},String}[]
  for c in d.chains
    ids = chain_ids(d, c)
    any(in(gone), ids) || continue
    if count(!in(gone), ids) == 0 || (length(ids) == 2)
      push!(spans, c.at)
    else
      push!(changes, (c.at, rechained(code, c, _ -> false, gone, ids)))
    end
  end
  # Rewrite the chains from the end of the code first, then take the rest away
  apply(code, spans, changes)
end

"The code without the connection `i`. The shapes at its ends stay."
without_edge(code, d::D2Diagram, i) = begin
  e = d.edges[i]
  c = d.chains[e.chain]
  spans = UnitRange{Int}[]
  haskey(e.set_at, ":ref") && push!(spans, e.set_at[":ref"])
  length(c.ends) == 2 && return apply(code, push!(spans, c.at), Tuple{UnitRange{Int},String}[])
  apply(code, spans, [(c.at, rechained(code, c, k -> k == e.step, Set{String}(), chain_ids(d, c)))])
end

"The code with each of `changes` made and each of `spans` taken away, from its end back"
apply(code, spans, changes) = begin
  # A span in another one that goes is gone already
  spans = filter(!isempty, collect(spans))
  within(a, b) = a !== b && first(b) <= first(a) && last(a) <= last(b)
  spans = [s for s in spans if !any(o -> within(s, o), spans)]
  unique!(spans)
  changes = [(a, t) for (a, t) in changes if !any(o -> first(o) <= first(a) && last(a) <= last(o), spans)]
  edits = [[(s, nothing) for s in spans]; [(a, t) for (a, t) in changes]]
  sort!(edits, by=x -> first(x[1]), rev=true)
  for (at, text) in edits
    code = text === nothing ? removed(code, [at]) : spliced(code, at, text)
  end
  code
end

const SHAPE_CHOICES = ["Rectangle" => "rectangle", "Square" => "square", "Oval" => "oval", "Circle" => "circle",
                       "Diamond" => "diamond", "Hexagon" => "hexagon", "Parallelogram" => "parallelogram",
                       "Cylinder" => "cylinder", "Queue" => "queue", "Page" => "page", "Document" => "document",
                       "Package" => "package", "Step" => "step", "Callout" => "callout", "Stored data" => "stored_data",
                       "Person" => "person", "Cloud" => "cloud", "Text" => "text"]
const FILL_CHOICES = ["Blue" => "#dbeafe", "Green" => "#dcfce7", "Yellow" => "#fef9c3", "Orange" => "#ffedd5",
                      "Red" => "#fee2e2", "Purple" => "#ede9fe", "Grey" => "#f1f5f9", "White" => "#ffffff"]
const ARROW_CHOICES = ["Arrow" => "->", "Arrow back" => "<-", "Arrow at both ends" => "<->", "Line with no arrow" => "--"]
const WAY_CHOICES = ["Down" => "down", "Right" => "right", "Up" => "up", "Left" => "left"]

"What you can do to the D2 `code` while the part `key` of the kind `kind` is selected, or with `kind` :none while nothing is"
d2_tools(code, kind::Symbol, key) =
  kind == :box ? [Tool(:add, "node-plus", "Add a shape that this one connects to"),
                  Tool(:join, "bezier2", "Connect this shape: click the shape that it goes to", target=true),
                  Tool(:shape, "pentagon", "Change the kind of shape", choices=SHAPE_CHOICES),
                  Tool(:fill, "palette", "Change the colour of the shape", choices=FILL_CHOICES),
                  Tool(:delete, "trash3", "Take the shape away  ⌫")] :
  kind == :group ? [Tool(:add, "plus-square", "Add a shape in this container"),
                    Tool(:join, "bezier2", "Connect this container: click the shape that it goes to", target=true),
                    Tool(:fill, "palette", "Change the colour of the container", choices=FILL_CHOICES),
                    Tool(:delete, "trash3", "Take the container away, with what's in it  ⌫")] :
  kind == :line ? [Tool(:look, "arrow-right", "Change the arrows of the connection", choices=ARROW_CHOICES),
                   Tool(:turn, "arrow-left-right", "Turn the connection round"),
                   Tool(:dash, "dash-lg", "Make the line dashed, or solid again"),
                   Tool(:delete, "trash3", "Take the connection away  ⌫")] :
  [Tool(:add, "plus-square", "Add a shape"), Tool(:way, "signpost-split", "Change which way the diagram goes", choices=WAY_CHOICES)]

"""
Use a tool on the D2 `code`. `arg` is the choice, or the part that was clicked,
for a tool that needs one. Returns the new code, the part that's selected after
it, and whether the words of that part are typed next.
"""
d2_use(code, tool::Symbol, kind::Symbol, key, arg) = begin
  d = parse_d2(code)
  same = (code, kind == :none ? nothing : (kind, key), false)
  shape = kind in (:box, :group) && haskey(d.index, key) ? d.shapes[d.index[key]] : nothing
  if tool == :add
    if shape === nothing
      name = fresh(d)
      return (appended(code, name * ": New shape"), (:box, name), true)
    elseif kind == :group
      name = fresh(d, shape.id)
      return (appended(code, path_text(shape) * "." * name * ": New shape"), (:box, shape.id * "." * name), true)
    else
      parent = isempty(shape.parent) ? nothing : d.shapes[d.index[shape.parent]]
      name = fresh(d, shape.parent)
      new = (parent === nothing ? "" : path_text(parent) * ".") * name
      return (appended(code, new * ": New shape", path_text(shape) * " -> " * new), (:box, idof([parent === nothing ? String[] : parent.path; name])), true)
    end
  elseif tool == :join && shape !== nothing
    (arg isa Tuple && arg[1] in (:box, :group) && haskey(d.index, arg[2])) || return same
    to = d.shapes[d.index[arg[2]]]
    (appended(code, path_text(shape) * " -> " * path_text(to)), (:line, length(d.edges) + 1), false)
  elseif tool == :shape && shape !== nothing
    arg isa AbstractString || return same
    (set_attr(code, shape, "shape", arg), (kind, key), false)
  elseif tool == :fill && shape !== nothing
    arg isa AbstractString || return same
    (set_attr(code, shape, "style.fill", arg), (kind, key), false)
  elseif tool == :look && kind == :line
    (arg isa AbstractString && 1 <= key <= length(d.edges)) || return same
    e = d.edges[key]
    (spliced(code, d.chains[e.chain].ops[e.step], arg), (kind, key), false)
  elseif tool == :turn && kind == :line
    1 <= key <= length(d.edges) || return same
    e = d.edges[key]
    at = d.chains[e.chain].ops[e.step]
    op = cut(code, at)
    turned = startswith(op, "<") && endswith(op, ">") ? op : startswith(op, "<") ? op[2:end] * ">" : endswith(op, ">") ? "<" * op[1:end-1] : op
    (spliced(code, at, turned), (kind, key), false)
  elseif tool == :dash && kind == :line
    1 <= key <= length(d.edges) || return same
    dashed = (n = tryparse(Float64, strip(get(d.edges[key].style, "stroke-dash", "0")))) !== nothing && n > 0
    (set_edge_attr(code, d, key, "style.stroke-dash", dashed ? "0" : "4"), (kind, key), false)
  elseif tool == :delete
    shape !== nothing ? (without_shape(code, d, shape.id), nothing, false) :
    kind == :line && 1 <= key <= length(d.edges) ? (without_edge(code, d, key), nothing, false) : same
  elseif tool == :way
    arg isa AbstractString || return same
    isempty(d.direction_at) ? ("direction: $arg\n" * code, nothing, false) : (spliced(code, d.direction_at, arg), nothing, false)
  else
    same
  end
end

"The way that the connections of the D2 `code` go: :right, :left, :down or :up"
d2_flow(code) = (d = lowercase(parse_d2(code).direction); d == "right" ? :right : d == "left" ? :left : d == "up" ? :up : :down)

"How D2 diagrams are changed. See `EDITORS` in UI.jl's Mermaid/main.jl."
const d2_edits = (said=d2_said, reword=d2_reword, tools=d2_tools, use=d2_use, flow=d2_flow)

export d2_edits, d2_said, d2_reword, d2_tools, d2_use, d2_flow, spliced, appended, written, removed, set_attr,
       without_shape, without_edge, SHAPE_CHOICES, FILL_CHOICES
