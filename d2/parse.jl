# Reading D2 (d2lang.com): the shapes, the connections between them, and the
# containers that hold shapes, each with where the code writes it. So a change
# made in the diagram changes only the code that says the thing that changed.
#
#     d = parse_d2("""
#       direction: right
#       web: Web app
#       cloud: {
#         api: API { shape: hexagon }
#         db: Postgres { shape: cylinder }
#         api -> db: reads
#       }
#       web -> cloud.api: HTTPS
#       """)
#     [s.id for s in d.shapes]   # ["web", "cloud", "cloud.api", "cloud.db"]
#
# What's read: names and paths (`a.b.c`, `_` for the container a name is in),
# labels, connections (`->`, `<-`, `<->`, `--`, in chains), maps in braces,
# `shape`, `style`, `label`, `icon`, `tooltip`, `link`, `near`, `width`,
# `height`, `direction`, `vars` with `${name}`, `classes` and `class`, the
# rows of `sql_table` and `class` shapes, arrowheads, `(a -> b)[0]` to change a
# connection, `#` comments, quoted names and labels, and `|md ...|` blocks.
# Layers, scenarios, steps, globs and imports are read past and left out.

const NO_SPAN = 1:0

"Words that D2 keeps for attributes. A path that has one names an attribute, not a shape."
const RESERVED = Set(["label", "shape", "style", "icon", "tooltip", "link", "near", "width", "height", "direction",
                      "class", "classes", "vars", "constraint", "source-arrowhead", "target-arrowhead", "grid-rows",
                      "grid-columns", "grid-gap", "vertical-gap", "horizontal-gap", "top", "left", "layers",
                      "scenarios", "steps", "filled", "label.near", "icon.near"])

"The shapes that D2 has, in the order its docs list them"
const SHAPE_KINDS = ["rectangle", "square", "page", "parallelogram", "document", "cylinder", "queue", "package", "step",
                     "callout", "stored_data", "person", "diamond", "oval", "circle", "hexagon", "cloud", "text", "code",
                     "class", "sql_table", "image", "sequence_diagram", "c4-person"]

"A shape, or a container: a shape with shapes in it"
mutable struct D2Shape
  id::String                 # its path, in lower case: D2's names don't care about case
  path::Vector{String}       # its path as written
  label::String
  shape::String
  parent::String             # the id of the container that it's in, or ""
  style::Dict{String,String}
  meta::Dict{String,String}  # icon, tooltip, link, near, constraint, width, height, direction and the rest
  classes::Vector{String}
  rows::Vector{NTuple{3,String}}   # a table's or a class's rows: name, type and constraint
  at::UnitRange{Int}         # where the code first names it, in bytes
  label_at::UnitRange{Int}   # its label as written, or NO_SPAN when its label is its name
  set_at::Dict{String,UnitRange{Int}}   # the value of the last statement that set each attribute, like "shape" or "style.fill"
  says::Vector{UnitRange{Int}}          # the statements about it alone, like `x`, `x: label`, `x: {...}` and `x.shape: circle`
end
D2Shape(id, path, parent, at) = D2Shape(id, path, path[end], "rectangle", parent, Dict{String,String}(), Dict{String,String}(),
                                        String[], NTuple{3,String}[], at, NO_SPAN, Dict{String,UnitRange{Int}}(), UnitRange{Int}[])

"A connection between two shapes"
mutable struct D2Edge
  from::String
  to::String
  label::String
  src::Symbol                # what each end has: :none or :arrow
  dst::Symbol
  src_shape::String          # an arrowhead's own shape, like "diamond", or ""
  dst_shape::String
  style::Dict{String,String}
  classes::Vector{String}
  chain::Int                 # the statement that draws it, in `chains`
  step::Int                  # which of that statement's connections it is
  label_at::UnitRange{Int}
  set_at::Dict{String,UnitRange{Int}}
end

"A statement that draws connections: `a -> b -> c: label {…}`"
struct Chain
  at::UnitRange{Int}                 # the whole statement
  key_at::UnitRange{Int}             # the part before its colon
  ends::Vector{UnitRange{Int}}       # the shape at each end, as written
  ops::Vector{UnitRange{Int}}        # the arrows between them
  scope::Vector{String}              # the path of the container that it's written in
  edges::Vector{Int}
end

"What a piece of D2 code describes"
mutable struct D2Diagram
  code::String
  shapes::Vector{D2Shape}
  index::Dict{String,Int}
  edges::Vector{D2Edge}
  chains::Vector{Chain}
  direction::String
  direction_at::UnitRange{Int}
  vars::Dict{String,String}
  classes::Dict{String,Dict{String,String}}
  problems::Vector{Tuple{Int,String}}   # line and what's wrong
  skipped::Vector{String}               # what's written that isn't drawn here
  alias::Dict{String,String}            # a row of a table or a class: the shape that it's in
end
D2Diagram(code) = D2Diagram(code, D2Shape[], Dict{String,Int}(), D2Edge[], Chain[], "down", NO_SPAN, Dict{String,String}(),
                            Dict{String,Dict{String,String}}(), Tuple{Int,String}[], String[], Dict{String,String}())

"Where a statement's map is read into: the root, a shape, some connections, a style, vars, classes or a class"
struct Scope
  kind::Symbol            # :root, :shape, :edges, :style, :vars, :classes, :class, :arrowhead or :skip
  path::Vector{String}    # a shape's path, or a class's name in a path of one
  edges::Vector{Int}
  which::Symbol           # what a :style is of (:shape or :edges), or which end an :arrowhead is (:src or :dst)
end
Scope(kind; path=String[], edges=Int[], which=:none) = Scope(kind, path, edges, which)

mutable struct Reader
  code::String
  b::Base.CodeUnits{UInt8,String}
  i::Int
  d::D2Diagram
end

# --- small helpers -------------------------------------------------------------------

"The bytes `at` of `code` as a String"
cut(code::AbstractString, at::UnitRange{Int}) = isempty(at) ? "" : String(codeunits(code)[at])

"The number of the line that byte `i` of `code` is on"
line_of(code::AbstractString, i::Int) = 1 + count(==(UInt8('\n')), @view codeunits(code)[1:clamp(i - 1, 0, ncodeunits(code))])

"A shape's id: its path in lower case, with a dot between each two names"
idof(path) = join(lowercase.(path), ".")

peekb(r::Reader, k=0) = r.i + k <= length(r.b) ? r.b[r.i+k] : 0x00
blank(c::UInt8) = c == UInt8(' ') || c == UInt8('\t') || c == UInt8('\r')

problem!(r::Reader, at::Int, words) = push!(r.d.problems, (line_of(r.code, at), String(words)))

"Step over spaces, and with `lines` over line breaks and semicolons too"
skip!(r::Reader; lines=true) = begin
  while r.i <= length(r.b)
    c = r.b[r.i]
    (blank(c) || (lines && (c == UInt8('\n') || c == UInt8(';')))) || break
    r.i += 1
  end
end

"Step over a quoted string that starts at `r.i`. Returns false when it has no end."
skip_quoted!(r::Reader) = begin
  q = r.b[r.i]
  r.i += 1
  while r.i <= length(r.b)
    c = r.b[r.i]
    c == UInt8('\\') && (r.i += 2; continue)
    c == UInt8('\n') && return false
    r.i += 1
    c == q && return true
  end
  false
end

"`s` without the quotes round it and with its escapes read"
unquoted(s::AbstractString) = begin
  s = strip(s)
  if length(s) >= 2 && (s[1] == '"' || s[1] == '\'') && s[end] == s[1]
    inner = s[nextind(s, 1):prevind(s, lastindex(s))]
    return replace(inner, r"\\(.)" => s"\1")
  end
  String(s)
end

"The bytes `at` without the spaces at each end"
trimmed(code, at::UnitRange{Int}) = begin
  a, z = first(at), last(at)
  b = codeunits(code)
  while a <= z && (blank(b[a]) || b[a] == UInt8('\n')); a += 1 end
  while z >= a && (blank(b[z]) || b[z] == UInt8('\n')); z -= 1 end
  a:z
end

"""
The names of a path like `a.b."c.d"`, without quotes, each with its place in
`code`. `at` is the path's place.
"""
split_path(code, at::UnitRange{Int}) = begin
  b = codeunits(code)
  out = Tuple{String,UnitRange{Int}}[]
  start = first(at)
  i = first(at)
  while i <= last(at)
    c = b[i]
    if c == UInt8('"') || c == UInt8('\'')
      j = i + 1
      while j <= last(at) && b[j] != c
        b[j] == UInt8('\\') && (j += 1)
        j += 1
      end
      i = j + 1
    elseif c == UInt8('.')
      s = trimmed(code, start:i-1)
      push!(out, (unquoted(cut(code, s)), s))
      start = i + 1
      i += 1
    else
      i += 1
    end
  end
  s = trimmed(code, start:last(at))
  push!(out, (unquoted(cut(code, s)), s))
  out
end

const ARROW = r"^(<-+>|<-+|-+>|--+)"

"""
The ends and the arrows of a chain like `a -> b <- c`, each with its place, or
nothing when the key `at` has no arrow outside its quotes.
"""
split_chain(code, at::UnitRange{Int}) = begin
  b = codeunits(code)
  ends, ops = UnitRange{Int}[], UnitRange{Int}[]
  start = first(at)
  i = first(at)
  while i <= last(at)
    c = b[i]
    if c == UInt8('"') || c == UInt8('\'')
      j = i + 1
      while j <= last(at) && b[j] != c
        b[j] == UInt8('\\') && (j += 1)
        j += 1
      end
      i = j + 1
      continue
    end
    if c == UInt8('<') || c == UInt8('-')
      m = match(ARROW, cut(code, i:last(at)))
      if m !== nothing
        push!(ends, trimmed(code, start:i-1))
        n = ncodeunits(m.match)
        push!(ops, i:i+n-1)
        i += n
        start = i
        continue
      end
    end
    i += 1
  end
  isempty(ops) && return nothing
  push!(ends, trimmed(code, start:last(at)))
  ends, ops
end

"What each end of a connection drawn with the arrow `op` has"
heads(op::AbstractString) = startswith(op, "<") && endswith(op, ">") ? (:arrow, :arrow) :
                            startswith(op, "<") ? (:arrow, :none) : endswith(op, ">") ? (:none, :arrow) : (:none, :none)

# --- reading -----------------------------------------------------------------------

"The span of a key: up to its colon, its map, or the end of its statement"
read_key!(r::Reader) = begin
  start = r.i
  depth = 0
  while r.i <= length(r.b)
    c = r.b[r.i]
    if c == UInt8('"') || c == UInt8('\'')
      skip_quoted!(r) || (problem!(r, start, "A quote here has no end"); break)
      continue
    end
    c == UInt8('(') && (depth += 1)
    c == UInt8(')') && (depth = max(0, depth - 1))
    if depth == 0
      (c == UInt8(':') || c == UInt8('{') || c == UInt8('}') || c == UInt8(';') || c == UInt8('\n')) && break
      c == UInt8('#') && (r.i == start || blank(r.b[r.i-1])) && break
    end
    r.i += 1
  end
  trimmed(r.code, start:r.i-1)
end

"""
The value after a colon: its text, its place, and what kind it is: :none,
:plain, :quoted, :block (between pipes) or :array (between brackets).
"""
read_value!(r::Reader) = begin
  skip!(r; lines=false)
  c = peekb(r)
  (c == 0x00 || c == UInt8('{') || c == UInt8('}') || c == UInt8('\n') || c == UInt8(';') || c == UInt8('#')) && return ("", NO_SPAN, :none)
  start = r.i
  if c == UInt8('"') || c == UInt8('\'')
    skip_quoted!(r) || problem!(r, start, "A quote here has no end")
    at = start:r.i-1
    return (unquoted(cut(r.code, at)), at, :quoted)
  elseif c == UInt8('|')
    k = 0
    while peekb(r) == UInt8('|'); k += 1; r.i += 1 end
    # A word straight after the pipes says what the text is, like md or go
    while r.i <= length(r.b) && !(blank(r.b[r.i]) || r.b[r.i] == UInt8('\n')); r.i += 1 end
    from = r.i
    close = findnext(repeat("|", k), r.code, r.i)
    if close === nothing
      problem!(r, start, "This block of text has no closing " * repeat("|", k))
      r.i = length(r.b) + 1
      return (strip(cut(r.code, from:length(r.b))), start:length(r.b), :block)
    end
    r.i = last(close) + 1
    return (String(strip(cut(r.code, from:first(close)-1))), start:r.i-1, :block)
  elseif c == UInt8('[')
    close = findnext(']', r.code, r.i)
    stop = close === nothing ? length(r.b) : close
    r.i = stop + 1
    return (cut(r.code, start+1:stop-1), start:stop, :array)
  end
  while r.i <= length(r.b)
    c = r.b[r.i]
    # A ${name} in the text is part of it, braces and all
    if c == UInt8('$') && peekb(r, 1) == UInt8('{')
      close = findnext('}', r.code, r.i)
      (close === nothing || something(findnext('\n', r.code, r.i), typemax(Int)) < close) || (r.i = close + 1; continue)
    end
    (c == UInt8('\n') || c == UInt8(';') || c == UInt8('{') || c == UInt8('}')) && break
    c == UInt8('#') && blank(r.b[r.i-1]) && break
    r.i += 1
  end
  at = trimmed(r.code, start:r.i-1)
  (cut(r.code, at), at, :plain)
end

"Read the statements of a map, up to its `}` or the end of the code"
read_map!(r::Reader, scope::Scope, opened::Int=0) = begin
  while true
    skip!(r)
    if r.i > length(r.b)
      scope.kind == :root || problem!(r, opened, "This { has no } to close it")
      return
    end
    c = r.b[r.i]
    if c == UInt8('#')
      while r.i <= length(r.b) && r.b[r.i] != UInt8('\n'); r.i += 1 end
      continue
    end
    if c == UInt8('"') && peekb(r, 1) == UInt8('"') && peekb(r, 2) == UInt8('"')
      close = findnext("\"\"\"", r.code, r.i + 3)
      r.i = close === nothing ? length(r.b) + 1 : last(close) + 1
      continue
    end
    if c == UInt8('}')
      r.i += 1
      scope.kind == :root || return
      problem!(r, r.i - 1, "This } closes nothing")
      continue
    end
    before = r.i
    statement!(r, scope)
    r.i == before && (r.i += 1)   # never stop on a character that no statement takes
  end
end

"Read one statement in `scope`"
statement!(r::Reader, scope::Scope) = begin
  start = r.i
  key_at = read_key!(r)
  key = cut(r.code, key_at)
  value, value_at, kind = "", NO_SPAN, :none
  if peekb(r) == UInt8(':')
    r.i += 1
    value, value_at, kind = read_value!(r)
    skip!(r; lines=false)
  end
  opens = peekb(r) == UInt8('{') ? r.i : 0
  opens > 0 && (r.i += 1)
  if startswith(key, "...@") || startswith(key, "@")
    push!(r.d.skipped, "imports")
    opens > 0 && read_map!(r, Scope(:skip), opens)
    return
  end
  k = scope.kind
  if k == :skip
    opens > 0 && read_map!(r, scope, opens)
  elseif k == :vars
    opens > 0 ? read_map!(r, Scope(:skip), opens) : (r.d.vars[unquoted(key)] = value)
  elseif k == :classes
    name = unquoted(key)
    get!(Dict{String,String}, r.d.classes, name)
    opens > 0 && read_map!(r, Scope(:class, path=[name]), opens)
  elseif k == :class
    attrs = r.d.classes[scope.path[1]]
    names = first.(split_path(r.code, key_at))
    if opens > 0 && names == ["style"]
      read_map!(r, Scope(:class, path=[scope.path[1], "style"]), opens)
    else
      attrs[join([scope.path[2:end]; names], ".")] = value
      opens > 0 && read_map!(r, Scope(:skip), opens)
    end
  elseif k == :style
    prop = lowercase(unquoted(key))
    target = scope.which == :edges ? Scope(:edges, edges=scope.edges) : Scope(:shape, path=scope.path)
    set_attr!(r, target, ["style", prop], value, value_at, kind, 0, start)
    opens > 0 && read_map!(r, Scope(:skip), opens)
  elseif k == :arrowhead
    names = lowercase.(first.(split_path(r.code, key_at)))
    for i in scope.edges
      e = r.d.edges[i]
      if names == ["shape"]
        scope.which == :src ? (e.src_shape = lowercase(value)) : (e.dst_shape = lowercase(value))
      end
    end
    opens > 0 && read_map!(r, Scope(:skip), opens)
  else
    # The root, a shape's map or a map of connections
    chain = startswith(key, "(") ? nothing : split_chain(r.code, key_at)
    if startswith(key, "(")
      edge_ref!(r, scope, key_at, value, value_at, kind, opens, start)
    elseif chain !== nothing
      chain!(r, scope, key_at, chain..., value, value_at, kind, opens, start)
    else
      path_statement!(r, scope, key_at, value, value_at, kind, opens, start)
    end
  end
  nothing
end

"The container path that names in `scope` are relative to"
base(scope::Scope) = scope.kind == :shape ? scope.path : String[]

"A path read from `base`: `_` goes out to the container that `base` is in"
resolve(base::Vector{String}, names::Vector{String}) = begin
  out = copy(base)
  for n in names
    n == "_" ? (isempty(out) || pop!(out)) : push!(out, n)
  end
  out
end

"Make the shape at `path` and each container that it's in, if the code hasn't named them yet. Returns its id."
declare!(r::Reader, path::Vector{String}, at::UnitRange{Int}) = begin
  d = r.d
  for k in eachindex(path)
    id = idof(path[1:k])
    haskey(d.index, id) && continue
    push!(d.shapes, D2Shape(id, path[1:k], k > 1 ? idof(path[1:k-1]) : "", at))
    d.index[id] = length(d.shapes)
  end
  idof(path)
end

shape_of(d::D2Diagram, id) = d.shapes[d.index[id]]

"A statement whose key is a path: a shape, or an attribute of one"
path_statement!(r::Reader, scope::Scope, key_at, value, value_at, kind, opens, start) = begin
  parts = split_path(r.code, key_at)
  names = first.(parts)
  isempty(key_at) && (opens > 0 && read_map!(r, Scope(:skip), opens); return)
  if any(n -> n == "*" || occursin('*', n), names)
    push!(r.d.skipped, "globs")
    opens > 0 && read_map!(r, Scope(:skip), opens)
    return
  end
  # The first name that D2 keeps for an attribute: the names before it are the shape, the rest the attribute
  k = findfirst(n -> lowercase(n) in RESERVED, names)
  if k === nothing
    path = resolve(base(scope), names)
    if scope.kind == :edges || isempty(path)
      opens > 0 && read_map!(r, Scope(:skip), opens)
      return
    end
    id = declare!(r, path, key_at)
    s = shape_of(r.d, id)
    if kind != :none
      s.label = kind == :block ? markdown_text(value) : value
      s.label_at = value_at
      s.set_at["label"] = value_at
    end
    opens > 0 && read_map!(r, Scope(:shape, path=path), opens)
    push!(s.says, start:r.i-1)
    return
  end
  attr = lowercase.(names[k:end])
  if k == 1
    # An attribute of what the map is of
    if scope.kind == :root
      set_root!(r, attr, value, value_at, opens, start)
    else
      set_attr!(r, scope, attr, value, value_at, kind, opens, start)
    end
  else
    path = resolve(base(scope), names[1:k-1])
    (isempty(path) || scope.kind == :edges) && (opens > 0 && read_map!(r, Scope(:skip), opens); return)
    id = declare!(r, path, key_at)
    set_attr!(r, Scope(:shape, path=path), attr, value, value_at, kind, opens, start)
    push!(shape_of(r.d, id).says, start:r.i-1)
  end
end

"An attribute that's written at the root of the code: its direction, its vars, its classes"
set_root!(r::Reader, attr, value, value_at, opens, start) = begin
  a = attr[1]
  if a == "direction"
    r.d.direction = lowercase(strip(value))
    r.d.direction_at = value_at
    opens > 0 && read_map!(r, Scope(:skip), opens)
  elseif a == "vars"
    opens > 0 && read_map!(r, Scope(:vars), opens)
  elseif a == "classes"
    opens > 0 && read_map!(r, Scope(:classes), opens)
  else
    a in ("layers", "scenarios", "steps") && push!(r.d.skipped, a)
    opens > 0 && read_map!(r, Scope(:skip), opens)
  end
end

"Give an attribute, a path like [\"style\", \"fill\"], to the shape or the connections of `target`"
set_attr!(r::Reader, target::Scope, attr::Vector{String}, value, value_at, kind, opens, start) = begin
  a = attr[1]
  key = join(attr, ".")
  if target.kind == :shape
    s = shape_of(r.d, idof(target.path))
    if a == "label" && length(attr) == 1
      kind == :none || (s.label = kind == :block ? markdown_text(value) : value; s.label_at = value_at)
    elseif a == "shape"
      s.shape = lowercase(strip(value))
    elseif a == "style" && length(attr) >= 2
      s.style[attr[2]] = value
    elseif a == "style" && opens > 0
      read_map!(r, Scope(:style, path=target.path, which=:shape), opens)
      return
    elseif a == "class"
      s.classes = names_in(value)
    elseif a in ("width", "height", "icon", "tooltip", "link", "near", "direction", "constraint")
      s.meta[a] = a in ("direction", "near", "constraint") ? lowercase(strip(value)) : value
    end
    isempty(value_at) || (s.set_at[key] = value_at)
  elseif target.kind == :edges
    for i in target.edges
      e = r.d.edges[i]
      if a == "label" && length(attr) == 1
        kind == :none || (e.label = value; e.label_at = value_at)
      elseif a == "style" && length(attr) >= 2
        e.style[attr[2]] = value
      elseif a == "class"
        e.classes = names_in(value)
      elseif a in ("source-arrowhead", "target-arrowhead")
        which = a == "source-arrowhead" ? :src : :dst
        if length(attr) >= 2 && attr[2] == "shape"
          which == :src ? (e.src_shape = lowercase(value)) : (e.dst_shape = lowercase(value))
        end
      end
      isempty(value_at) || (e.set_at[key] = value_at)
    end
    if a == "style" && length(attr) == 1 && opens > 0
      read_map!(r, Scope(:style, edges=target.edges, which=:edges), opens)
      return
    elseif a in ("source-arrowhead", "target-arrowhead") && opens > 0
      read_map!(r, Scope(:arrowhead, edges=target.edges, which=a == "source-arrowhead" ? :src : :dst), opens)
      return
    end
  end
  opens > 0 && read_map!(r, Scope(:skip), opens)
end

"The names in a class's value: one name, or a list in brackets with ; or , between them"
names_in(value::AbstractString) = [String(strip(unquoted(n))) for n in split(value, r"[;,]") if !isempty(strip(n))]

"A statement that draws connections, like `a -> b -> c: label {…}`"
chain!(r::Reader, scope::Scope, key_at, ends, ops, value, value_at, kind, opens, start) = begin
  d = r.d
  if scope.kind == :edges
    opens > 0 && read_map!(r, Scope(:skip), opens)
    return
  end
  any(isempty, ends) && problem!(r, first(key_at), "A connection needs a shape at each end")
  ids = String[]
  for at in ends
    names = first.(split_path(r.code, at))
    path = resolve(base(scope), names)
    push!(ids, isempty(at) || isempty(path) ? "" : declare!(r, path, at))
  end
  made = Int[]
  ci = length(d.chains) + 1
  for k in eachindex(ops)
    (isempty(ids[k]) || isempty(ids[k+1])) && continue
    src, dst = heads(cut(r.code, ops[k]))
    push!(d.edges, D2Edge(ids[k], ids[k+1], kind == :none ? "" : value, src, dst, "", "", Dict{String,String}(), String[],
                          ci, k, value_at, Dict{String,UnitRange{Int}}()))
    push!(made, length(d.edges))
  end
  opens > 0 && read_map!(r, Scope(:edges, edges=made), opens)
  push!(d.chains, Chain(start:r.i-1, key_at, ends, ops, base(scope), made))
end

"A statement that changes connections that the code drew before: `(a -> b)[0].style.stroke: red`"
edge_ref!(r::Reader, scope::Scope, key_at, value, value_at, kind, opens, start) = begin
  key = cut(r.code, key_at)
  m = match(r"^\((.*)\)\s*\[\s*(\d+|\*)\s*\]\s*\.?(.*)$"s, key)
  if m === nothing
    opens > 0 && read_map!(r, Scope(:skip), opens)
    return
  end
  inner_at = first(key_at)+1:first(key_at)+ncodeunits(m[1])
  chain = split_chain(r.code, inner_at)
  if chain === nothing || length(chain[2]) != 1
    opens > 0 && read_map!(r, Scope(:skip), opens)
    return
  end
  ends, _ = chain
  from = idof(resolve(base(scope), first.(split_path(r.code, ends[1]))))
  to = idof(resolve(base(scope), first.(split_path(r.code, ends[2]))))
  between = [i for (i, e) in enumerate(r.d.edges) if e.from == from && e.to == to]
  chosen = m[2] == "*" ? between : (n = parse(Int, m[2]) + 1; n <= length(between) ? [between[n]] : Int[])
  rest = strip(m[3])
  if isempty(rest)
    opens > 0 && read_map!(r, Scope(:edges, edges=chosen), opens)
  else
    attr = lowercase.(split(rest, '.'))
    set_attr!(r, Scope(:edges, edges=chosen), String.(attr), value, value_at, kind, opens, start)
  end
  for i in chosen
    e = r.d.edges[i]
    e.set_at[":ref"] = start:r.i-1
  end
end

"The words of a block of Markdown, as a label shows them: no marks for headings, bold, links or code"
markdown_text(text::AbstractString) = begin
  lines = [replace(strip(l), r"^#+\s*" => "", r"^[-*+]\s+" => "• ") for l in split(text, '\n')]
  s = join(filter(!isempty, lines), "\n")
  replace(s, r"\*\*|__" => "", r"`" => "", r"\[([^\]]*)\]\([^)]*\)" => s"\1")
end

# --- after reading -------------------------------------------------------------------

"Put `vars` in each `\${name}` of `text`. A name with no value stays as it was written."
substitute(text::AbstractString, vars::AbstractDict) =
  occursin("\${", text) ? replace(text, r"\$\{([^}]*)\}" => m -> get(vars, strip(m[3:end-1]), m)) : String(text)

"""
Read the D2 `code`. `given` are values from outside it, like the sums of the
page that it's in, which `\${name}` can show. The code's own `vars` come first.
"""
parse_d2(code::AbstractString; given::AbstractDict=Dict{String,String}()) = begin
  code = String(code)
  d = D2Diagram(code)
  r = Reader(code, codeunits(code), 1, d)
  read_map!(r, Scope(:root))
  # The rows of a table and of a class are its fields, not shapes of their own
  tables = Set(s.id for s in d.shapes if s.shape in ("sql_table", "class"))
  if !isempty(tables)
    for s in d.shapes
      s.parent in tables || continue
      t = shape_of(d, s.parent)
      type = isempty(s.label_at) ? "" : s.label
      push!(t.rows, (s.path[end], type, get(s.meta, "constraint", "")))
      d.alias[s.id] = t.id
    end
    filter!(s -> !haskey(d.alias, s.id), d.shapes)
    for s in d.shapes
      while haskey(d.alias, s.parent)   # never: a row has no rows
        s.parent = d.alias[s.parent]
      end
    end
    empty!(d.index)
    for (i, s) in enumerate(d.shapes)
      d.index[s.id] = i
    end
    for e in d.edges
      e.from = get(d.alias, e.from, e.from)
      e.to = get(d.alias, e.to, e.to)
    end
  end
  # A class gives the shapes and the connections that name it the attributes that they don't give themselves
  for s in d.shapes, c in s.classes
    attrs = get(d.classes, c, nothing)
    attrs === nothing && continue
    for (k, v) in attrs
      if k == "shape"
        haskey(s.set_at, "shape") || (s.shape = lowercase(v))
      elseif startswith(k, "style.")
        get!(s.style, k[7:end], v)
      elseif k == "label"
        isempty(s.label_at) && (s.label = v)
      else
        get!(s.meta, k, v)
      end
    end
  end
  for e in d.edges, c in e.classes
    attrs = get(d.classes, c, nothing)
    attrs === nothing && continue
    for (k, v) in attrs
      startswith(k, "style.") && get!(e.style, k[7:end], v)
      k == "label" && isempty(e.label) && (e.label = v)
    end
  end
  vars = merge(Dict{String,String}(string(k) => string(v) for (k, v) in given), d.vars)
  if !isempty(vars)
    for s in d.shapes
      s.label = substitute(s.label, vars)
      for (k, v) in s.style
        s.style[k] = substitute(v, vars)
      end
      s.rows = [(substitute(a, vars), substitute(b, vars), c) for (a, b, c) in s.rows]
    end
    for e in d.edges
      e.label = substitute(e.label, vars)
    end
  end
  unique!(d.skipped)
  d
end

"True when the shape `id` has shapes in it"
container(d::D2Diagram, id::AbstractString) = any(s -> s.parent == id, d.shapes)

"The names in `\${…}` in `code` that its own vars don't give"
wanted_names(code::AbstractString) = begin
  occursin("\${", code) || return String[]
  d = parse_d2(code)
  names = String[]
  for m in eachmatch(r"\$\{([^}]*)\}", code)
    n = String(strip(m[1]))
    haskey(d.vars, n) || n in names || push!(names, n)
  end
  names
end

export NO_SPAN, RESERVED, SHAPE_KINDS, D2Shape, D2Edge, Chain, D2Diagram, parse_d2, container, cut, line_of, idof,
       split_path, split_chain, heads, unquoted, markdown_text, substitute, wanted_names, shape_of
