# A TOML file's values
#
# A TOML file shows as a tree of its values, as a JSON file does: see "a JSON
# file as a tree". So its values are read as JSON values. A table is a
# JSONObject and a list is a list. A number, a date and a time are each a
# JSONNumber, whose text is the value as TOML writes it, so it shows without
# quotes. Julia's TOML reader gives each table as a Dict, which has no order,
# so `toml_order` finds where each key comes in the text, and the keys of a
# table are in that order.
#
# ⌘C on a row of the tree copies its value as TOML. A table is its keys: a
# line for each value, then a [heading] for each table in it.

@use TOML
@use "github.com/jkroso/JSON.jl" JSONObject JSONNumber write_json

export TOMLS, toml_value, toml_order, toml_copy

const TOMLS = (".toml",)

"""
What the TOML `text` holds, as JSON values, with the keys of each table in the
order that the text has them. It's nothing when the text isn't TOML that
Julia reads. Julia doesn't read a time with an offset other than Z, like
07:32:00-07:00.
"""
toml_value(text::AbstractString) = begin
  d = try TOML.tryparse(String(text)) catch; nothing end
  d isa AbstractDict || return nothing
  toml_tree(d, String[], toml_order(text))
end

"The TOML value `x`, whose keys from the top are `path`, as JSON values, with the keys of each table in the order of `order`"
toml_tree(x::AbstractDict, path, order) = begin
  names = collect(String, keys(x))
  rank = [get(order, [path; k], typemax(Int)) for k in names]
  names = names[sortperm(collect(zip(rank, names)))]
  JSONObject(names, Any[toml_tree(x[k], [path; k], order) for k in names])
end
toml_tree(x::AbstractVector, path, order) = Any[toml_tree(y, path, order) for y in x]
toml_tree(x::AbstractString, _, _) = String(x)
toml_tree(x::Bool, _, _) = x
toml_tree(x, _, _) = JSONNumber(toml_text(x))

"A number, a date or a time as TOML writes it"
toml_text(x::AbstractFloat) = isnan(x) ? "nan" : isinf(x) ? (x > 0 ? "inf" : "-inf") : string(x)
toml_text(x) = string(x)

# --- the order of the keys ---------------------------------------------------------------------
#
# The text is valid TOML, as Julia read it first, so these read only as much
# of it as they need to find each key: a [heading], a key before its =, and
# the keys of a table that's written in { }. They step over strings, so that
# an = in a string isn't a key.

"""
Where each key of the TOML `text` first comes, by its keys from the top: 1 for
the first, 2 for the next, and so on. A key of a table in a list of tables,
[[like.this]], has the keys of the list, so the tables of the list all have
their keys in one order.
"""
toml_order(text::AbstractString) = begin
  s = codeunits(String(text))
  n = length(s)
  order = Dict{Vector{String},Int}()
  table = String[]
  i = 1
  while (i = toml_space(s, i, true)) <= n
    start = i
    if s[i] == UInt8('[')
      i += i < n && s[i+1] == UInt8('[') ? 2 : 1
      table, i = toml_key_at(s, i)
      toml_seen!(order, table, 1)
      while i <= n && s[i] != UInt8('\n')   # the ] or ]], and a comment
        i += 1
      end
    else
      key, i = toml_key_at(s, i)
      path = [table; key]
      toml_seen!(order, path, length(table) + 1)
      i = toml_skip(s, toml_space(s, i) + 1, path, order)   # the value after the =
    end
    i = max(i, start + 1)
  end
  order
end

"Give `path`, and each shorter path in it of at least `from` keys, the next place in `order` if it has none yet"
toml_seen!(order, path, from) =
  for k in max(from, 1):length(path)
    p = path[1:k]
    haskey(order, p) || (order[p] = length(order) + 1)
  end

"Where the bytes `s` go on after the spaces and tabs at `i`. With `lines`, it goes past line breaks and comments too."
toml_space(s, i, lines=false) = begin
  while i <= length(s)
    c = s[i]
    if c == UInt8(' ') || c == UInt8('\t') || (lines && (c == UInt8('\n') || c == UInt8('\r')))
      i += 1
    elseif lines && c == UInt8('#')
      while i <= length(s) && s[i] != UInt8('\n')
        i += 1
      end
    else
      break
    end
  end
  i
end

"The parts of the key at `i` in the bytes `s`, like [\"a\", \"b c\"] for a.\"b c\", and where the bytes go on after it"
toml_key_at(s, i) = begin
  parts = String[]
  while (i = toml_space(s, i)) <= length(s)
    c = s[i]
    if c == UInt8('"')
      j = i + 1
      while j <= length(s) && s[j] != UInt8('"')
        j += s[j] == UInt8('\\') ? 2 : 1
      end
      push!(parts, unescape_string(String(s[i+1:min(j, length(s) + 1)-1])))
      i = j + 1
    elseif c == UInt8('\'')
      j = something(findnext(==(UInt8('\'')), s, i + 1), length(s) + 1)
      push!(parts, String(s[i+1:j-1]))
      i = j + 1
    else
      j = i
      while j <= length(s) && !(s[j] in b" \t.=]\r\n")
        j += 1
      end
      push!(parts, String(s[i:j-1]))
      i = j
    end
    i = toml_space(s, i)
    (i <= length(s) && s[i] == UInt8('.')) || break
    i += 1
  end
  parts, i
end

"""
Where the bytes `s` go on after the value at `i`, whose keys from the top are
`path`. Each key of a table in { } in it goes into `order`.
"""
toml_skip(s, i, path, order) = begin
  i = toml_space(s, i)
  i > length(s) && return i
  c = s[i]
  (c == UInt8('"') || c == UInt8('\'')) && return toml_string(s, i)
  if c == UInt8('{') || c == UInt8('[')
    close = c == UInt8('{') ? UInt8('}') : UInt8(']')
    i += 1
    while (i = toml_space(s, i, true)) <= length(s) && s[i] != close
      start = i
      if s[i] == UInt8(',')
        i += 1
      elseif c == UInt8('{')
        key, i = toml_key_at(s, i)
        inner = [path; key]
        toml_seen!(order, inner, length(path) + 1)
        i = toml_skip(s, toml_space(s, i) + 1, inner, order)
      else
        i = toml_skip(s, i, path, order)   # an item of a list has the path of its list
      end
      i = max(i, start + 1)
    end
    return i + 1
  end
  # A number, a date, a time, true or false: up to what ends it
  while i <= length(s) && !(s[i] in b",]}\r\n#")
    i += 1
  end
  i
end

"Where the bytes `s` go on after the string that starts at `i`: in \" or ', or in three of them over many lines"
toml_string(s, i) = begin
  q = s[i]
  three(j) = j + 2 <= length(s) && s[j] == q && s[j+1] == q && s[j+2] == q
  many = three(i)
  i += many ? 3 : 1
  while i <= length(s)
    if q == UInt8('"') && s[i] == UInt8('\\')
      i += 2
    elseif s[i] == q && (!many || three(i))
      i += many ? 3 : 1
      # A string in three quotes can end with one or two quotes of its own
      while many && i <= length(s) && s[i] == q
        i += 1
      end
      return i
    else
      i += 1
    end
  end
  i
end

# --- copying as TOML ---------------------------------------------------------------------------

"""
What ⌘C copies of the value `v` of a TOML file's tree: a string as its text, a
table as its keys in TOML, and anything else as TOML writes it after an =.
"""
toml_copy(v::AbstractString) = String(v)
toml_copy(v::JSONObject) = (io = IOBuffer(); toml_table(io, v, String[]); String(strip(String(take!(io)))))
toml_copy(v) = toml_inline(v)

"""
Write the table `t`, whose keys from the top are `path`: a line for each
value, then a heading for each table in it, and one for each table of a list
of tables. A table with a value after it is on its line, in { }, so the keys
stay in their order.
"""
toml_table(io, t::JSONObject, path) = begin
  upto = something(findlast(x -> !toml_section(x), t.values), 0)   # the last value that has no heading of its own
  for (k, x) in zip(t.keys[1:upto], t.values[1:upto])
    println(io, toml_key(k), " = ", toml_inline(x))
  end
  for (k, x) in zip(t.keys[upto+1:end], t.values[upto+1:end])
    head = join(map(toml_key, [path; k]), ".")
    for y in (x isa JSONObject ? (x,) : x)
      # A table that holds only tables needs no heading: each of them has its own
      (x isa Vector || isempty(y.keys) || !all(toml_section, y.values)) && println(io, "\n", x isa JSONObject ? "[$head]" : "[[$head]]")
      toml_table(io, y, [path; k])
    end
  end
end

"True when `x` has a heading of its own in TOML: a table, or a list of only tables"
toml_section(x) = x isa JSONObject || (x isa Vector{Any} && !isempty(x) && all(y -> y isa JSONObject, x))

"The key `k` as TOML writes it: bare when it can be, or else in quotes"
toml_key(k::AbstractString) = occursin(r"^[A-Za-z0-9_-]+$", k) ? String(k) : sprint(write_json, k, 0)

"The value `x` as TOML writes it after an =, on one line"
toml_inline(x::AbstractString) = sprint(write_json, x, 0)
toml_inline(x::JSONNumber) = x.text
toml_inline(x::Bool) = string(x)
toml_inline(x::Vector{Any}) = "[" * join(map(toml_inline, x), ", ") * "]"
toml_inline(x::JSONObject) = "{" * join((toml_key(k) * " = " * toml_inline(y) for (k, y) in zip(x.keys, x.values)), ", ") * "}"
