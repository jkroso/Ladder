# OpenSCAD Customizer parser, literal formatter, parameter coercion,
# surgical source rewriter, and JSON preset loader/saver.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/JSON.jl" => JSON

export ScadParam, ScadPresets, parse_customizer, scad_literal, coerce_param,
       apply_params, presets_path, load_presets, save_presets!,
       preset_values, active_values, param_sections

const NUM_RE = r"^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$"
const ASSIGN_RE = r"^[\t ]*([\$A-Za-z_][A-Za-z0-9_]*)[\t ]*=(?!=)"
const INCLUDE_RE = r"^(?:include|use)\s*<[^>]+>"
const STOP_KW_RE = r"^(?:module|function)\b"

@def struct ScadParam
  name::String = ""
  section::String = "Parameters"
  description::String = ""
  kind::Symbol = :number          # :slider, :spinbox, :number, :dropdown, :checkbox, :text, :vector
  value_type::Symbol = :float     # :int, :float, :bool, :string, :vec_num, :vec_bool
  default::Any = 0.0
  min::Union{Nothing,Float64} = nothing
  max::Union{Nothing,Float64} = nothing
  step::Union{Nothing,Float64} = nothing
  max_len::Union{Nothing,Int} = nothing
  options::Vector{Pair{Any,String}} = Pair{Any,String}[]
  line::Int = 0
  value_span::UnitRange{Int} = 1:0
end

@def mutable struct ScadPresets
  path::String = ""
  sets::Dict{String,Dict{String,Any}} = Dict{String,Dict{String,Any}}()
  order::Vector{String} = String[]
  extra::JSON.Object = JSON.Object()
end

# --- Source line & token scanning --------------------------------------------

"Split `src` into `(line_no, start_byte, end_byte)` tuples excluding CR/LF"
function source_lines(src::String)
  bytes = codeunits(src)
  n = length(bytes)
  lines = Tuple{Int,Int,Int}[]
  i = (n >= 3 && bytes[1] == 0xef && bytes[2] == 0xbb && bytes[3] == 0xbf) ? 4 : 1
  lineno = 1
  while i <= n
    start = i
    while i <= n && bytes[i] != 0x0a
      i += 1
    end
    stop = i - 1
    if stop >= start && bytes[stop] == 0x0d
      stop -= 1
    end
    push!(lines, (lineno, start, stop))
    i += 1
    lineno += 1
  end
  lines
end

"Advance past a multi-line expression line; returns `(ended, opens_block_comment)`"
function scan_multiline_line(bytes::AbstractVector{UInt8}, start::Int, stop::Int)
  i = start
  in_str = false
  escaped = false
  while i <= stop
    b = bytes[i]
    if in_str
      if escaped
        escaped = false
      elseif b == 0x5c
        escaped = true
      elseif b == 0x22
        in_str = false
      end
      i += 1
    elseif b == 0x22
      in_str = true
      i += 1
    elseif b == 0x2f && i < stop && bytes[i + 1] == 0x2f
      return (false, false)
    elseif b == 0x2f && i < stop && bytes[i + 1] == 0x2a
      j = i + 2
      closed = false
      while j < stop
        if bytes[j] == 0x2a && bytes[j + 1] == 0x2f
          i = j + 2
          closed = true
          break
        end
        j += 1
      end
      closed || return (false, true)
    elseif b == 0x3b
      return (true, false)
    else
      i += 1
    end
  end
  (false, false)
end

"Scan RHS of `name = <rhs>; [// annotation]` on a single line"
function scan_assignment_rhs(bytes::AbstractVector{UInt8}, lstart::Int, lstop::Int, after_eq::Int)
  pos = lstart + after_eq - 1
  while pos <= lstop && (bytes[pos] == 0x20 || bytes[pos] == 0x09)
    pos += 1
  end
  val_start = pos
  i = val_start
  in_str = false
  escaped = false
  while i <= lstop
    b = bytes[i]
    if in_str
      if escaped
        escaped = false
      elseif b == 0x5c
        escaped = true
      elseif b == 0x22
        in_str = false
      end
      i += 1
    elseif b == 0x22
      in_str = true
      i += 1
    elseif b == 0x2f && i < lstop && bytes[i + 1] == 0x2f
      return (val_start, 0, "", false, false)
    elseif b == 0x2f && i < lstop && bytes[i + 1] == 0x2a
      j = i + 2
      closed = false
      while j < lstop
        if bytes[j] == 0x2a && bytes[j + 1] == 0x2f
          i = j + 2
          closed = true
          break
        end
        j += 1
      end
      closed || return (val_start, 0, "", false, true)
    elseif b == 0x3b
      val_end = i - 1
      while val_end >= val_start && (bytes[val_end] == 0x20 || bytes[val_end] == 0x09)
        val_end -= 1
      end
      j = i + 1
      while j <= lstop && (bytes[j] == 0x20 || bytes[j] == 0x09)
        j += 1
      end
      ann = if j < lstop && bytes[j] == 0x2f && bytes[j + 1] == 0x2f
        String(strip(String(bytes[j + 2:lstop])))
      else
        ""
      end
      return (val_start, val_end, ann, true, false)
    else
      i += 1
    end
  end
  (val_start, 0, "", false, false)
end

# --- Literal parsing ---------------------------------------------------------

"Parse a numeric OpenSCAD literal into `(value, :int | :float)` or `nothing`"
function parse_scad_number(s::AbstractString)
  occursin(NUM_RE, s) || return nothing
  if !occursin(r"[.eE]", s)
    iv = tryparse(Int, s)
    iv !== nothing && return (iv, :int)
  end
  fv = tryparse(Float64, s)
  (fv !== nothing && isfinite(fv)) ? (fv, :float) : nothing
end

"Parse a double-quoted OpenSCAD string literal, rejecting multi-token expressions"
function parse_scad_string(s::AbstractString)
  bytes = codeunits(s)
  n = length(bytes)
  (n >= 2 && bytes[1] == 0x22 && bytes[n] == 0x22) || return nothing
  io = IOBuffer()
  i = 2
  while i < n
    b = bytes[i]
    if b == 0x22
      return nothing
    elseif b == 0x5c
      i + 1 < n || return nothing
      nxt = bytes[i + 1]
      if nxt == 0x22
        write(io, '"')
      elseif nxt == 0x5c
        write(io, '\\')
      elseif nxt == 0x6e
        write(io, '\n')
      elseif nxt == 0x74
        write(io, '\t')
      elseif nxt == 0x72
        write(io, '\r')
      else
        write(io, '\\', nxt)
      end
      i += 2
    else
      write(io, b)
      i += 1
    end
  end
  String(take!(io))
end

"Parse a supported OpenSCAD Customizer literal into `(value, value_type, elem_strs)` or `nothing`"
function parse_scad_literal(rhs::AbstractString)
  isempty(rhs) && return nothing
  rhs == "true" && return (true, :bool, String[])
  rhs == "false" && return (false, :bool, String[])
  num = parse_scad_number(rhs)
  num !== nothing && return (num[1], num[2], String[])
  if startswith(rhs, '"') && endswith(rhs, '"')
    str = parse_scad_string(rhs)
    return str === nothing ? nothing : (str, :string, String[])
  end
  if startswith(rhs, '[') && endswith(rhs, ']')
    inner = strip(rhs[2:prevind(rhs, lastindex(rhs))])
    (isempty(inner) || occursin('[', inner) || occursin('"', inner)) && return nothing
    parts = [String(strip(p)) for p in split(inner, ',')]
    1 <= length(parts) <= 4 || return nothing
    if all(p -> p == "true" || p == "false", parts)
      return (Bool[p == "true" for p in parts], :vec_bool, parts)
    end
    parsed = [parse_scad_number(p) for p in parts]
    any(isnothing, parsed) && return nothing
    if all(r -> r[2] == :int, parsed)
      return (Int[r[1] for r in parsed], :vec_num, parts)
    else
      return (Float64[Float64(r[1]) for r in parsed], :vec_num, parts)
    end
  end
  nothing
end

# --- Annotation parsing ------------------------------------------------------

function decimal_places(s::AbstractString)
  occursin(r"[eE]", s) && return 1
  dot = findfirst('.', s)
  dot === nothing && return 0
  length(s[nextind(s, dot):end])
end

function infer_step(strs::AbstractString...)
  places = maximum(decimal_places, strs; init=0)
  places == 0 ? (1.0, false) : (parse(Float64, "1e-$places"), true)
end

"Split comma-separated options while respecting double-quoted strings"
function split_options(s::AbstractString)
  out = String[]
  io = IOBuffer()
  in_str = false
  escaped = false
  for c in s
    if in_str
      print(io, c)
      if escaped
        escaped = false
      elseif c == '\\'
        escaped = true
      elseif c == '"'
        in_str = false
      end
    elseif c == '"'
      in_str = true
      print(io, c)
    elseif c == ','
      push!(out, String(strip(String(take!(io)))))
    else
      print(io, c)
    end
  end
  tail = String(strip(String(take!(io))))
  isempty(tail) || push!(out, tail)
  out
end

"Strip optional double quotes from an option value or label"
function unquote_option(s::AbstractString)
  if startswith(s, '"') && endswith(s, '"') && sizeof(s) >= 2
    parsed = parse_scad_string(s)
    parsed !== nothing && return parsed
  end
  String(s)
end

"Split `key:label` on the first unquoted colon"
function split_option_pair(item::AbstractString)
  in_str = false
  escaped = false
  for i in eachindex(item)
    c = item[i]
    if in_str
      if escaped
        escaped = false
      elseif c == '\\'
        escaped = true
      elseif c == '"'
        in_str = false
      end
    elseif c == '"'
      in_str = true
    elseif c == ':'
      return (String(strip(item[1:prevind(item, i)])), String(strip(item[nextind(item, i):end])))
    end
  end
  (String(strip(item)), nothing)
end

function parse_string_options(inner::AbstractString)
  items = split_options(inner)
  opts = Pair{Any,String}[]
  for item in items
    isempty(item) && continue
    k, lbl = split_option_pair(item)
    val = unquote_option(k)
    label = lbl === nothing ? val : unquote_option(lbl)
    push!(opts, Pair{Any,String}(val, label))
  end
  opts
end

function parse_num_options(inner::AbstractString, vtype::Symbol)
  items = split_options(inner)
  isempty(items) && return nothing
  raw_pairs = Tuple{Any,Symbol,String}[]
  any_float = vtype == :float
  for item in items
    isempty(item) && return nothing
    k_str, lbl = split_option_pair(item)
    parsed = parse_scad_number(k_str)
    parsed === nothing && return nothing
    parsed[2] == :float && (any_float = true)
    label = lbl === nothing ? k_str : unquote_option(lbl)
    push!(raw_pairs, (parsed[1], parsed[2], label))
  end
  promoted = any_float ? :float : :int
  opts = Pair{Any,String}[
    Pair{Any,String}(any_float ? Float64(v) : Int(v), lbl)
    for (v, _, lbl) in raw_pairs
  ]
  (opts, promoted)
end

"Parse range/step annotation on numeric scalars or numeric vectors"
function parse_range_annotation(ann::AbstractString, base_strs::Vector{String})
  isempty(ann) && return nothing
  if startswith(ann, '[') && endswith(ann, ']')
    inner = strip(ann[2:prevind(ann, lastindex(ann))])
    (isempty(inner) || occursin(',', inner)) && return nothing
    parts = [String(strip(p)) for p in split(inner, ':')]
    if length(parts) == 1
      pa = parse_scad_number(parts[1])
      if pa !== nothing && Float64(pa[1]) > 0
        step_v, is_flt = infer_step(base_strs..., parts[1])
        return (:slider, 0.0, Float64(pa[1]), step_v, is_flt)
      end
    elseif length(parts) == 2
      pa, pb = parse_scad_number(parts[1]), parse_scad_number(parts[2])
      if pa !== nothing && pb !== nothing && Float64(pa[1]) < Float64(pb[1])
        step_v, is_flt = infer_step(base_strs..., parts[1], parts[2])
        return (:slider, Float64(pa[1]), Float64(pb[1]), step_v, is_flt)
      end
    elseif length(parts) == 3
      pa, pb, pc = parse_scad_number(parts[1]), parse_scad_number(parts[2]), parse_scad_number(parts[3])
      if pa !== nothing && pb !== nothing && pc !== nothing && Float64(pb[1]) > 0 && Float64(pa[1]) < Float64(pc[1])
        step_v = Float64(pb[1])
        is_flt = pa[2] == :float || pb[2] == :float || pc[2] == :float || !isinteger(step_v)
        return (:slider, Float64(pa[1]), Float64(pc[1]), step_v, is_flt)
      end
    end
    return nothing
  end
  ps = parse_scad_number(ann)
  if ps !== nothing && Float64(ps[1]) > 0
    step_v = Float64(ps[1])
    is_flt = ps[2] == :float || !isinteger(step_v)
    return (:spinbox, nothing, nothing, step_v, is_flt)
  end
  nothing
end

function build_param(name, section, desc, val, vtype, rhs, elem_strs, ann, lineno, span)
  kind = :number
  min_v = nothing
  max_v = nothing
  step_v = nothing
  max_len = nothing
  options = Pair{Any,String}[]

  if vtype == :bool
    kind = :checkbox
  elseif vtype == :string
    kind = :text
    if !isempty(ann)
      if startswith(ann, '[') && endswith(ann, ']')
        inner = strip(ann[2:prevind(ann, lastindex(ann))])
        if !isempty(inner)
          opts = parse_string_options(inner)
          if !isempty(opts)
            kind = :dropdown
            options = opts
          end
        end
      elseif occursin(r"^\d+$", ann)
        ml = tryparse(Int, ann)
        ml !== nothing && ml > 0 && (max_len = ml)
      end
    end
  elseif vtype == :int || vtype == :float
    rng = parse_range_annotation(ann, [String(rhs)])
    if rng !== nothing
      kind, min_v, max_v, step_v, is_flt = rng
      if is_flt && vtype == :int
        vtype = :float
        val = Float64(val)
      end
    elseif startswith(ann, '[') && endswith(ann, ']')
      inner = strip(ann[2:prevind(ann, lastindex(ann))])
      is_dropdown_cand = occursin(',', inner) || begin
        k, lbl = split_option_pair(inner)
        lbl !== nothing &&
          parse_scad_number(k) !== nothing &&
          parse_scad_number(lbl) === nothing &&
          !all(p -> parse_scad_number(strip(p)) !== nothing, split(lbl, ':'))
      end
      parsed_opts = is_dropdown_cand ? parse_num_options(inner, vtype) : nothing
      if parsed_opts !== nothing
        options, promoted = parsed_opts
        kind = :dropdown
        if promoted == :float && vtype == :int
          vtype = :float
          val = Float64(val)
        end
      end
    end
  elseif vtype == :vec_num
    kind = :vector
    rng = parse_range_annotation(ann, elem_strs)
    if rng !== nothing
      _, min_v, max_v, step_v, is_flt = rng
      if is_flt && val isa Vector{Int}
        val = Float64.(val)
      end
    end
  elseif vtype == :vec_bool
    kind = :vector
  end

  ScadParam(
    name = name,
    section = section,
    description = desc,
    kind = kind,
    value_type = vtype,
    default = val,
    min = min_v,
    max = max_v,
    step = step_v,
    max_len = max_len,
    options = options,
    line = lineno,
    value_span = span,
  )
end

# --- Public API --------------------------------------------------------------

"""
Scan OpenSCAD `source` for top-level Customizer parameters before the first
`module`, `function`, or geometry/control call.
"""
function parse_customizer(source::AbstractString)::Vector{ScadParam}
  src = String(source)
  bytes = codeunits(src)
  lines = source_lines(src)
  params = ScadParam[]
  section = "Parameters"
  hidden = false
  pending_desc = String[]
  in_block_comment = false
  in_multiline_expr = false

  for (lineno, lstart, lstop) in lines
    line_offset = lstart
    line_str = lstop >= line_offset ? String(bytes[line_offset:lstop]) : ""

    if in_block_comment
      close_rng = findfirst("*/", line_str)
      close_rng === nothing && continue
      in_block_comment = false
      after = last(close_rng) + 1
      after > ncodeunits(line_str) && continue
      line_offset = lstart + after - 1
      line_str = String(bytes[line_offset:lstop])
      isempty(strip(line_str)) && continue
    end

    if in_multiline_expr
      ended, opens_bc = scan_multiline_line(bytes, line_offset, lstop)
      opens_bc && (in_block_comment = true)
      ended && (in_multiline_expr = false)
      continue
    end

    trimmed = strip(line_str)
    if isempty(trimmed)
      empty!(pending_desc)
      continue
    end

    if startswith(trimmed, "/*")
      empty!(pending_desc)
      skip_line = false
      while startswith(trimmed, "/*")
        open_rng = findfirst("/*", line_str)
        close_rng = findnext("*/", line_str, nextind(line_str, last(open_rng)))
        if close_rng === nothing
          in_block_comment = true
          skip_line = true
          break
        end
        inner = strip(line_str[nextind(line_str, last(open_rng)):prevind(line_str, first(close_rng))])
        after = last(close_rng) + 1
        rest_str = after <= ncodeunits(line_str) ? String(bytes[line_offset + after - 1:lstop]) : ""
        rest_trimmed = strip(rest_str)
        if (isempty(rest_trimmed) || startswith(rest_trimmed, "//")) &&
           startswith(inner, '[') && endswith(inner, ']')
          sec = String(strip(inner[2:prevind(inner, lastindex(inner))]))
          if !isempty(sec) && !occursin(']', sec)
            if lowercase(sec) == "hidden"
              hidden = true
            else
              hidden = false
              section = lowercase(sec) == "global" ? "Global" : sec
            end
          end
          skip_line = true
          break
        end
        if isempty(rest_trimmed)
          skip_line = true
          break
        end
        line_offset = line_offset + after - 1
        line_str = rest_str
        trimmed = rest_trimmed
      end
      skip_line && continue
    end

    if startswith(trimmed, "//")
      txt = String(strip(trimmed[3:end]))
      isempty(txt) || push!(pending_desc, txt)
      continue
    end

    if occursin(INCLUDE_RE, trimmed) || trimmed == ";"
      empty!(pending_desc)
      continue
    end

    occursin(STOP_KW_RE, trimmed) && break

    m = match(ASSIGN_RE, line_str)
    m === nothing && break

    name = String(m.captures[1])
    desc = join(pending_desc, " ")
    empty!(pending_desc)

    val_start, val_end, ann, complete, opens_bc =
      scan_assignment_rhs(bytes, line_offset, lstop, sizeof(m.match) + 1)
    if !complete
      in_multiline_expr = true
      opens_bc && (in_block_comment = true)
      continue
    end

    hidden && continue
    val_end >= val_start || continue
    rhs = String(bytes[val_start:val_end])
    lit = parse_scad_literal(rhs)
    lit === nothing && continue

    val, vtype, elem_strs = lit
    push!(params, build_param(name, section, desc, val, vtype, rhs, elem_strs, ann, lineno, val_start:val_end))
  end

  params
end

"Format a Julia value as a valid OpenSCAD literal"
scad_literal(val::Bool)::String = val ? "true" : "false"
scad_literal(val::Integer)::String = string(val)

function scad_literal(val::AbstractFloat)::String
  isfinite(val) || throw(ArgumentError("OpenSCAD numeric literal must be finite, got $val"))
  v = iszero(val) ? 0.0 : Float64(val)
  string(v)
end

function scad_literal(val::AbstractString)::String
  io = IOBuffer()
  write(io, '"')
  for c in val
    if c == '\\'
      write(io, "\\\\")
    elseif c == '"'
      write(io, "\\\"")
    elseif c == '\n'
      write(io, "\\n")
    elseif c == '\r'
      write(io, "\\r")
    elseif c == '\t'
      write(io, "\\t")
    else
      print(io, c)
    end
  end
  write(io, '"')
  String(take!(io))
end

scad_literal(val::AbstractVector)::String = "[" * join((scad_literal(x) for x in val), ", ") * "]"

# --- Coercion & surgical rewriting -------------------------------------------

function clamp_bound(p::ScadParam, v::Float64)
  p.min !== nothing && (v = max(v, p.min))
  p.max !== nothing && (v = min(v, p.max))
  v
end

function parse_numeric_raw(raw)
  raw isa Bool && return nothing
  if raw isa Integer
    return Float64(raw)
  elseif raw isa AbstractFloat
    return isfinite(raw) ? Float64(raw) : nothing
  elseif raw isa JSON.JSONNumber
    v = tryparse(Float64, raw.text)
    return (v !== nothing && isfinite(v)) ? v : nothing
  elseif raw isa AbstractString
    v = tryparse(Float64, strip(raw))
    return (v !== nothing && isfinite(v)) ? v : nothing
  end
  nothing
end

function parse_bool_raw(raw)
  raw isa Bool && return raw
  if raw isa AbstractString
    s = lowercase(strip(raw))
    s == "true" && return true
    s == "false" && return false
  elseif raw isa Integer
    raw == 1 && return true
    raw == 0 && return false
  end
  nothing
end

function split_vec_raw(raw)
  raw isa AbstractVector && return collect(Any, raw)
  if raw isa AbstractString
    s = strip(raw)
    if startswith(s, '[') && endswith(s, ']')
      inner = strip(s[2:prevind(s, lastindex(s))])
      isempty(inner) && return nothing
      return Any[String(strip(p)) for p in split(inner, ',')]
    end
  end
  nothing
end

function safe_round_int(v::Float64)
  r = round(v)
  (isfinite(r) && r >= Float64(typemin(Int)) && r < Float64(typemax(Int))) ? Int(r) : nothing
end

"Coerce `raw` (from JSON presets or UI controls) to the native type and bounds of `p`"
function coerce_param(p::ScadParam, raw)
  if p.value_type == :int
    v = parse_numeric_raw(raw)
    v === nothing && return p.default
    iv = safe_round_int(clamp_bound(p, v))
    return iv === nothing ? p.default : iv
  elseif p.value_type == :float
    v = parse_numeric_raw(raw)
    v === nothing && return p.default
    return clamp_bound(p, v)
  elseif p.value_type == :bool
    b = parse_bool_raw(raw)
    return b === nothing ? p.default : b
  elseif p.value_type == :string
    raw === nothing && return p.default
    s = raw isa JSON.JSONNumber ? raw.text : String(raw isa AbstractString ? raw : string(raw))
    if p.max_len !== nothing && length(s) > p.max_len
      s = String(first(s, p.max_len))
    end
    return s
  elseif p.value_type == :vec_num
    elems = split_vec_raw(raw)
    (elems === nothing || !(1 <= length(elems) <= 4)) && return p.default
    nums = Float64[]
    for e in elems
      v = parse_numeric_raw(e)
      v === nothing && return p.default
      push!(nums, clamp_bound(p, v))
    end
    if p.default isa Vector{Int}
      out = Int[]
      for x in nums
        iv = safe_round_int(x)
        iv === nothing && return p.default
        push!(out, iv)
      end
      return out
    end
    return nums
  elseif p.value_type == :vec_bool
    elems = split_vec_raw(raw)
    (elems === nothing || !(1 <= length(elems) <= 4)) && return p.default
    out = Bool[]
    for e in elems
      b = parse_bool_raw(e)
      b === nothing && return p.default
      push!(out, b)
    end
    return out
  end
  p.default
end

"Surgically replace parameter value spans in `source` using raw UTF-8 byte slices"
function apply_params(source::AbstractString, params::Vector{ScadParam}, overrides::AbstractDict)::String
  src = String(source)
  edits = Tuple{UnitRange{Int},String}[]
  for p in params
    haskey(overrides, p.name) || continue
    isempty(p.value_span) && continue
    val = coerce_param(p, overrides[p.name])
    val == p.default && typeof(val) == typeof(p.default) && continue
    push!(edits, (p.value_span, scad_literal(val)))
  end
  isempty(edits) && return src
  sort!(edits; by = e -> first(e[1]), rev = true)
  bytes = Vector{UInt8}(codeunits(src))
  for (span, lit) in edits
    splice!(bytes, span, Vector{UInt8}(codeunits(lit)))
  end
  String(bytes)
end

# --- Presets & grouping ------------------------------------------------------

"Path to the OpenSCAD JSON presets sidecar for `scad_path`"
presets_path(scad_path::AbstractString)::String = splitext(String(scad_path))[1] * ".json"

function unpack_json_value(v)
  if v isa JSON.JSONObject
    d = JSON.Object()
    for (k, val) in zip(v.keys, v.values)
      d[k] = unpack_json_value(val)
    end
    return d
  elseif v isa JSON.JSONNumber
    if !occursin(r"[.eE]", v.text)
      iv = tryparse(Int, v.text)
      iv !== nothing && return iv
    end
    fv = tryparse(Float64, v.text)
    return fv === nothing ? v.text : fv
  elseif v isa AbstractVector
    return Any[unpack_json_value(x) for x in v]
  end
  v
end

"Load OpenSCAD JSON presets alongside `scad_path`, preserving preset order and extra keys"
function load_presets(scad_path::AbstractString)::ScadPresets
  path = presets_path(scad_path)
  isfile(path) || return ScadPresets(path = path)
  root = JSON.json_value(read(path, String))
  root isa JSON.JSONObject || return ScadPresets(path = path)
  sets = Dict{String,Dict{String,Any}}()
  order = String[]
  extra = JSON.Object()
  for (k, v) in zip(root.keys, root.values)
    if k == "parameterSets" && v isa JSON.JSONObject
      for (pname, pval) in zip(v.keys, v.values)
        pval isa JSON.JSONObject || continue
        push!(order, pname)
        sets[pname] = unpack_json_value(pval)
      end
    elseif k != "fileFormatVersion"
      extra[k] = unpack_json_value(v)
    end
  end
  ScadPresets(path = path, sets = sets, order = order, extra = extra)
end

"Write `presets` to its JSON file in standard OpenSCAD format"
function save_presets!(presets::ScadPresets)
  isempty(presets.path) && throw(ArgumentError("ScadPresets.path must be non-empty"))
  set_keys = String[]
  set_vals = Any[]
  seen = Set{String}()
  for name in presets.order
    (haskey(presets.sets, name) && !(name in seen)) || continue
    push!(seen, name)
    push!(set_keys, name)
    inner = presets.sets[name]
    ik = sort!(collect(String, keys(inner)))
    push!(set_vals, JSON.JSONObject(ik, Any[inner[k] for k in ik]))
  end
  for name in sort!(collect(String, keys(presets.sets)))
    name in seen && continue
    push!(set_keys, name)
    inner = presets.sets[name]
    ik = sort!(collect(String, keys(inner)))
    push!(set_vals, JSON.JSONObject(ik, Any[inner[k] for k in ik]))
  end
  root_keys = String["fileFormatVersion", "parameterSets"]
  root_vals = Any["1", JSON.JSONObject(set_keys, set_vals)]
  for k in sort!(collect(String, keys(presets.extra)))
    (k == "fileFormatVersion" || k == "parameterSets") && continue
    push!(root_keys, k)
    push!(root_vals, presets.extra[k])
  end
  dir = dirname(presets.path)
  !isempty(dir) && mkpath(dir)
  io = IOBuffer()
  JSON.write_json(io, JSON.JSONObject(root_keys, root_vals), 0)
  write(io, '\n')
  write(presets.path, take!(io))
  presets
end

function save_presets!(scad_path::AbstractString, presets::ScadPresets)
  presets.path = presets_path(scad_path)
  save_presets!(presets)
end

"Return coerced parameter values defined by preset `name`"
function preset_values(presets::ScadPresets, name::AbstractString, params::Vector{ScadParam})::Dict{String,Any}
  raw_set = get(presets.sets, String(name), nothing)
  raw_set === nothing && return Dict{String,Any}()
  Dict{String,Any}(p.name => coerce_param(p, raw_set[p.name]) for p in params if haskey(raw_set, p.name))
end

"Return full parameter map with `overrides` applied over `params` defaults"
active_values(params::Vector{ScadParam}, overrides::AbstractDict)::Dict{String,Any} =
  Dict{String,Any}(p.name => get(overrides, p.name, p.default) for p in params)

"Group `params` by section in appearance order, placing \"Global\" first if present"
function param_sections(params::Vector{ScadParam})::Vector{Pair{String,Vector{ScadParam}}}
  groups = Pair{String,Vector{ScadParam}}[]
  idx = Dict{String,Int}()
  for p in params
    i = get(idx, p.section, 0)
    if i == 0
      push!(groups, p.section => ScadParam[p])
      idx[p.section] = length(groups)
    else
      push!(groups[i].second, p)
    end
  end
  g = get(idx, "Global", 0)
  if g > 1
    global_pair = popat!(groups, g)
    pushfirst!(groups, global_pair)
  end
  groups
end
