# OpenSCAD CLI discovery, backend probing, Makefile -d dependency parsing,
# stderr diagnostic parsing, async coalesced compilation & caching, and
# synchronous one-shot model export.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/JSON.jl" => JSON
@use "./customizer" scad_literal
@use SHA: sha1

export PLACE, FOLDER, MOST_CACHED, ScadMessage, CompileResult,
       program, available, supports_manifold, backend_name,
       parse_deps, parse_messages, compile_args,
       compile_state, pump!, cancel!, stop_all!, export_model, clear_cache!

@def struct ScadMessage
  kind::Symbol = :echo     # :echo, :warning, :error
  text::String = ""
  file::String = ""
  line::Int = 0
end

@def struct CompileResult
  output::String = ""                  # cached .3mf / .stl / .svg path, or "" if pending/failed
  format::Symbol = :none               # :threemf, :stl, :svg, :none
  is2d::Bool = false
  compiling::Bool = false
  waiting::Bool = false
  seconds::Float64 = 0.0
  duration::Float64 = 0.0
  backend::String = ""                 # "Manifold" or "CGAL"
  deps::Vector{String} = String[]
  messages::Vector{ScadMessage} = ScadMessage[]
  problem::String = ""
  key::String = ""                     # cache hash key of this output
end

mutable struct Job
  id::Int
  slot::String
  base_key::String
  key::String
  src::String
  src_label::String
  cwd::String
  overrides::Dict{String,Any}
  backend::String
  manifold::Bool
  format::Symbol
  process::Any
  created::Float64
  ready_at::Float64
  started::Float64
end

"Folder containing an `openscad` / `OpenSCAD` executable, overriding normal discovery (used by tests)."
const PLACE = Ref("")

"Folder for OpenSCAD cached renders, overriding Ladder's default cache folder (used by tests)."
const FOLDER = Ref("")

"Maximum number of rendered models kept in the cache folder. Oldest go first."
const MOST_CACHED = 200

"Maximum number of OpenSCAD compiles running concurrently."
const AT_ONCE = 2

const MISSING_PROGRAM_MSG =
  "Ladder renders OpenSCAD files with OpenSCAD, which isn't on this Mac. Install it with `brew install --cask openscad@snapshot` or from openscad.org."

const FORMAT_FLAGS = Dict{Symbol,String}(
  :threemf => "3mf",
  :stl => "binstl",
  :asciistl => "asciistl",
  :svg => "svg",
  :obj => "obj",
  :off => "off",
  :dxf => "dxf",
  :png => "png",
  :amf => "amf",
  :csg => "csg",
  :pdf => "pdf",
  :echo => "echo",
)

const FORMAT_EXTS = Dict{Symbol,String}(
  :threemf => "3mf",
  :stl => "stl",
  :asciistl => "stl",
  :svg => "svg",
  :obj => "obj",
  :off => "off",
  :dxf => "dxf",
  :png => "png",
  :amf => "amf",
  :csg => "csg",
  :pdf => "pdf",
)

const EXT_FORMATS = Dict{String,Symbol}(
  ".3mf" => :threemf,
  ".stl" => :stl,
  ".obj" => :obj,
  ".off" => :off,
  ".svg" => :svg,
  ".dxf" => :dxf,
  ".png" => :png,
  ".amf" => :amf,
  ".csg" => :csg,
  ".pdf" => :pdf,
)

const MANIFOLD_CACHE = Dict{String,Bool}()
const JOBS = Dict{String,Job}()
const KNOWN_DEPS = Dict{String,Vector{String}}()
const FAILED = Dict{String,CompileResult}()
const NEXT_JOB_ID = Ref(0)
const HOOKED = Ref(false)

cache_folder() = isempty(FOLDER[]) ? joinpath(homedir(), "Library", "Caches", "Ladder", "openscad") : FOLDER[]
next_job_id!() = (NEXT_JOB_ID[] += 1)

# --- CLI discovery & backend probing -----------------------------------------

"Path to the OpenSCAD CLI binary on this Mac, or `nothing` if unavailable."
function program()
  if !isempty(PLACE[])
    isdir(PLACE[]) || return nothing
    entries = readdir(PLACE[])
    for name in ("openscad", "OpenSCAD")
      p = joinpath(PLACE[], name)
      name in entries && isfile(p) && return p
    end
    return nothing
  end
  places = String[]
  env_cli = get(ENV, "OPENSCAD_CLI", "")
  isempty(env_cli) || push!(places, env_cli)
  push!(
    places,
    "/Applications/OpenSCAD.app/Contents/MacOS/OpenSCAD",
    joinpath(homedir(), "Applications", "OpenSCAD.app", "Contents", "MacOS", "OpenSCAD"),
  )
  i = findfirst(isfile, places)
  i === nothing ? Sys.which("openscad") : places[i]
end

available() = program() !== nothing

"Return `true` if `cli` advertises `--backend` with `Manifold` support in `--help`."
function supports_manifold(cli = program())::Bool
  (cli === nothing || isempty(cli) || !isfile(cli)) && return false
  st = stat(cli)
  cache_key = "$(cli)|$(st.mtime)|$(st.size)"
  haskey(MANIFOLD_CACHE, cache_key) && return MANIFOLD_CACHE[cache_key]
  supported = try
    io = IOBuffer()
    run(pipeline(ignorestatus(Cmd([String(cli), "--help"])), stdin=devnull, stdout=io, stderr=io))
    help_txt = String(take!(io))
    occursin("--backend", help_txt) && occursin(r"\bmanifold\b"i, help_txt)
  catch
    false
  end
  MANIFOLD_CACHE[cache_key] = supported
end

backend_name(cli = program())::String = supports_manifold(cli) ? "Manifold" : "CGAL"

# --- Makefile -d dependency parser -------------------------------------------

"Index of the first unescaped `:` in `line`, or `0` if none."
function find_unescaped_colon(line::AbstractString)::Int
  escaped = false
  for i in eachindex(line)
    c = line[i]
    if escaped
      escaped = false
    elseif c == '\\'
      escaped = true
    elseif c == ':'
      return i
    end
  end
  0
end

"Parse Makefile `-d` dependency text into deduplicated file paths in order."
function parse_deps(text::AbstractString)::Vector{String}
  isempty(text) && return String[]
  collapsed = replace(text, r"\\\r?\n" => " ")
  deps = String[]
  seen = Set{String}()
  for raw_line in split(collapsed, '\n')
    colon = find_unescaped_colon(raw_line)
    colon == 0 && continue
    rhs = raw_line[nextind(raw_line, colon):end]
    io = IOBuffer()
    i = firstindex(rhs)
    last_i = lastindex(rhs)
    while i <= last_i
      c = rhs[i]
      if c == '\\' && i < last_i
        nxt_i = nextind(rhs, i)
        nxt = rhs[nxt_i]
        if nxt == ' ' || nxt == '\t' || nxt == '#' || nxt == ':' || nxt == '\\'
          print(io, nxt)
          i = nextind(rhs, nxt_i)
        else
          print(io, c)
          i = nxt_i
        end
      elseif c == ' ' || c == '\t' || c == '\r'
        if position(io) > 0
          tok = String(take!(io))
          if !(tok in seen)
            push!(seen, tok)
            push!(deps, tok)
          end
        end
        i = nextind(rhs, i)
      else
        print(io, c)
        i = nextind(rhs, i)
      end
    end
    if position(io) > 0
      tok = String(take!(io))
      if !(tok in seen)
        push!(seen, tok)
        push!(deps, tok)
      end
    end
  end
  deps
end

# --- Stderr diagnostic parser ------------------------------------------------

const ECHO_RE = r"^ECHO:\s*(.*)$"
const PARSER_ERR_RE = r"^(?:ERROR:\s*)?(Parser error|Syntax error)\s+in file\s+(.+?),\s*line\s+(\d+)(?::\s*(.*))?$"
const DIAG_LOC_RE = r"^(WARNING|ERROR):\s*(.*?)(?:,)?\s+in file\s+(.+?),\s*line\s+(\d+)\s*$"
const DIAG_PLAIN_RE = r"^(WARNING|ERROR):\s*(.+?)\s*$"

"Parse OpenSCAD stderr output into structured `ScadMessage` diagnostics."
function parse_messages(stderr::AbstractString)::Vector{ScadMessage}
  msgs = ScadMessage[]
  for raw in split(stderr, '\n')
    line = strip(raw)
    isempty(line) && continue
    m = match(ECHO_RE, line)
    if m !== nothing
      push!(msgs, ScadMessage(kind=:echo, text=String(strip(m.captures[1]))))
      continue
    end
    m = match(PARSER_ERR_RE, line)
    if m !== nothing
      detail = m.captures[4] === nothing ? "" : String(strip(m.captures[4]))
      txt = isempty(detail) ? String(m.captures[1]) : detail
      push!(msgs, ScadMessage(
        kind = :error,
        text = txt,
        file = String(strip(m.captures[2])),
        line = parse(Int, m.captures[3]),
      ))
      continue
    end
    m = match(DIAG_LOC_RE, line)
    if m !== nothing
      kind = m.captures[1] == "WARNING" ? :warning : :error
      push!(msgs, ScadMessage(
        kind = kind,
        text = String(strip(m.captures[2])),
        file = String(strip(m.captures[3])),
        line = parse(Int, m.captures[4]),
      ))
      continue
    end
    m = match(DIAG_PLAIN_RE, line)
    if m !== nothing
      kind = m.captures[1] == "WARNING" ? :warning : :error
      push!(msgs, ScadMessage(kind=kind, text=String(strip(m.captures[2]))))
    end
  end
  msgs
end

# --- Command argument builder ------------------------------------------------

format_flag(fmt::Symbol)::String = get(FORMAT_FLAGS, fmt, string(fmt))
format_ext(fmt::Symbol)::String = get(FORMAT_EXTS, fmt, string(fmt))

"Build OpenSCAD CLI arguments for compiling `src` to `out` with `-d deps`."
function compile_args(src::AbstractString, out::AbstractString, deps::AbstractString;
                      format::Symbol = :threemf,
                      overrides::AbstractDict = Dict{String,Any}(),
                      manifold::Bool = false)::Vector{String}
  args = String["-o", String(out), "--export-format", format_flag(format)]
  isempty(deps) || append!(args, ("-d", String(deps)))
  manifold && append!(args, ("--backend", "Manifold"))
  for k in sort!(collect(keys(overrides)); by = string)
    push!(args, "-D", "$(k)=$(scad_literal(overrides[k]))")
  end
  push!(args, String(src))
  args
end

# --- Hashing, dependency stamps, & cache metadata ----------------------------

const STAMP_CACHE = Dict{String,Tuple{Float64,Int64,String}}()

function file_stamp(path::AbstractString)::String
  st = stat(path)
  isfile(st) || return "MISSING|$(path)"
  if st.size <= 262_144
    hit = get(STAMP_CACHE, path, nothing)
    hit !== nothing && hit[1] == st.mtime && hit[2] == st.size && return hit[3]
    val = "$(path)|$(st.mtime)|$(st.size)|$(bytes2hex(sha1(read(path))))"
    length(STAMP_CACHE) > 512 && empty!(STAMP_CACHE)
    STAMP_CACHE[String(path)] = (st.mtime, st.size, val)
    return val
  end
  "$(path)|$(st.mtime)|$(st.size)"
end

function overrides_fingerprint(overrides::AbstractDict)::String
  isempty(overrides) && return ""
  io = IOBuffer()
  for k in sort!(collect(keys(overrides)); by = string)
    print(io, k, '=', scad_literal(overrides[k]), '\0')
  end
  String(take!(io))
end

function compute_base_key(src_id::AbstractString, overrides::AbstractDict, backend::AbstractString)::String
  bytes2hex(sha1(string(src_id, '\n', overrides_fingerprint(overrides), '\n', backend)))
end

function compute_full_key(base_key::AbstractString, deps::Vector{String})::String
  isempty(deps) && return String(base_key)
  io = IOBuffer()
  print(io, base_key)
  for d in deps
    print(io, '\n', file_stamp(d))
  end
  bytes2hex(sha1(take!(io)))
end

meta_path(key::AbstractString) = joinpath(cache_folder(), "$(key).meta.json")

function write_json_atomic(path::AbstractString, obj)
  mkpath(dirname(path))
  tmp = "$(path).$(getpid()).$(next_job_id!()).tmp"
  write(tmp, JSON.json(obj))
  mv(tmp, path; force=true)
end

function load_known_deps(base_key::AbstractString)::Vector{String}
  haskey(KNOWN_DEPS, base_key) && return KNOWN_DEPS[base_key]
  mp = meta_path(base_key)
  isfile(mp) || return String[]
  obj = try JSON.parse_json(read(mp, String), JSON.Object) catch; nothing end
  obj isa JSON.Object || return String[]
  raw = get(obj, "deps", nothing)
  raw isa AbstractVector || return String[]
  deps = String[string(d) for d in raw]
  length(KNOWN_DEPS) > 512 && empty!(KNOWN_DEPS)
  KNOWN_DEPS[base_key] = deps
  deps
end

function load_cached(key::AbstractString)::Union{Nothing,CompileResult}
  mp = meta_path(key)
  isfile(mp) || return nothing
  obj = try JSON.parse_json(read(mp, String), JSON.Object) catch; nothing end
  obj isa JSON.Object || return nothing
  out = string(get(obj, "output", ""))
  (isempty(out) || !isfile(out) || filesize(out) == 0) && return nothing
  raw_deps = get(obj, "deps", Any[])
  deps = raw_deps isa AbstractVector ? String[string(d) for d in raw_deps] : String[]
  raw_msgs = get(obj, "messages", Any[])
  msgs = ScadMessage[]
  if raw_msgs isa AbstractVector
    for m in raw_msgs
      m isa JSON.Object || continue
      push!(msgs, ScadMessage(
        kind = Symbol(string(get(m, "kind", "echo"))),
        text = string(get(m, "text", "")),
        file = string(get(m, "file", "")),
        line = Int(round(Float64(get(m, "line", 0)))),
      ))
    end
  end
  CompileResult(
    output = out,
    format = Symbol(string(get(obj, "format", "none"))),
    is2d = get(obj, "is2d", false) === true,
    compiling = false,
    waiting = false,
    seconds = 0.0,
    duration = Float64(get(obj, "duration", 0.0)),
    backend = string(get(obj, "backend", "")),
    deps = deps,
    messages = msgs,
    problem = "",
    key = String(key),
  )
end

function save_meta!(res::CompileResult, base_key::AbstractString)
  msg_list = Any[
    JSON.Object("kind" => string(m.kind), "text" => m.text, "file" => m.file, "line" => m.line)
    for m in res.messages
  ]
  full_obj = JSON.Object(
    "output" => res.output,
    "format" => string(res.format),
    "is2d" => res.is2d,
    "duration" => res.duration,
    "backend" => res.backend,
    "deps" => res.deps,
    "messages" => msg_list,
    "key" => res.key,
  )
  write_json_atomic(meta_path(res.key), full_obj)
  if res.key != base_key
    write_json_atomic(meta_path(base_key), JSON.Object("deps" => res.deps))
  end
end

function resolve_deps(deps::Vector{String}, cwd::AbstractString)::Vector{String}
  out = String[]
  seen = Set{String}()
  for d in deps
    resolved = if isabspath(d)
      normpath(d)
    elseif !isempty(cwd) && isdir(cwd)
      normpath(joinpath(cwd, d))
    else
      abspath(d)
    end
    if !(resolved in seen)
      push!(seen, resolved)
      push!(out, resolved)
    end
  end
  out
end

# --- Job paths, subprocess lifecycle, & fallback detection -------------------

part_path(j::Job) = joinpath(cache_folder(), "$(j.key).$(j.id).part.$(format_ext(j.format))")
said_path(j::Job) = joinpath(cache_folder(), "$(j.key).$(j.id).stderr.txt")
deps_path(j::Job) = joinpath(cache_folder(), "$(j.key).$(j.id).deps.d")

function cleanup_job_temps!(j::Job)
  for ext in ("3mf", "stl", "svg")
    rm(joinpath(cache_folder(), "$(j.key).$(j.id).part.$(ext)"); force=true)
  end
  rm(said_path(j); force=true)
  rm(deps_path(j); force=true)
end

is_2d_object_error(stderr::AbstractString)::Bool =
  occursin(r"not a 3d object"i, stderr) || occursin(r"top level object is a 2d object"i, stderr)

is_threemf_unsupported(stderr::AbstractString)::Bool =
  occursin(r"3mf"i, stderr) &&
  occursin(r"(unknown|invalid|unsupported|not supported|not compiled|disabled|export[- ]?format)"i, stderr)

function extract_problem(msgs::Vector{ScadMessage}, stderr::AbstractString, label::AbstractString)::String
  idx = findfirst(m -> m.kind == :error, msgs)
  if idx !== nothing
    m = msgs[idx]
    return m.line > 0 && !isempty(m.file) ? "$(m.text) ($(basename(m.file)):$(m.line))" : m.text
  end
  for raw in split(stderr, '\n')
    s = strip(raw)
    isempty(s) || return String(s)
  end
  "OpenSCAD couldn't compile $(label)."
end

function ensure_atexit!()
  HOOKED[] && return
  # While the app is being built, Julia is already writing it out, and takes no quit hook
  Base.generating_output() && return
  HOOKED[] = true
  atexit(stop_all!)
end

function build_cmd(cli::AbstractString, args::Vector{String}, cwd::AbstractString)::Cmd
  cmd = Cmd(String[String(cli); args])
  !isempty(cwd) && isdir(cwd) ? Cmd(cmd; dir=String(cwd)) : cmd
end

function begin!(j::Job)
  ensure_atexit!()
  cli = program()
  if cli === nothing
    fail!(j, MISSING_PROGRAM_MSG, ScadMessage[], String[])
    return
  end
  mkpath(cache_folder())
  args = compile_args(j.src, part_path(j), deps_path(j);
                      format=j.format, overrides=j.overrides, manifold=j.manifold)
  cmd = build_cmd(cli, args, j.cwd)
  j.started == 0.0 && (j.started = time())
  j.process = try
    run(pipeline(cmd, stdin=devnull, stdout=devnull, stderr=said_path(j)), wait=false)
  catch err
    fail!(j, "Ladder couldn't start OpenSCAD: $(sprint(showerror, err))", ScadMessage[], String[])
    nothing
  end
end

function finish!(j::Job)
  said = isfile(said_path(j)) ? read(said_path(j), String) : ""
  part = part_path(j)
  if success(j.process) && isfile(part) && filesize(part) > 0
    raw_deps = isfile(deps_path(j)) ? parse_deps(read(deps_path(j), String)) : String[]
    deps = resolve_deps(raw_deps, j.cwd)
    msgs = parse_messages(said)
    final_key = compute_full_key(j.base_key, deps)
    final_out = joinpath(cache_folder(), "$(final_key).$(format_ext(j.format))")
    mv(part, final_out; force=true)
    cleanup_job_temps!(j)
    KNOWN_DEPS[j.base_key] = deps
    res = CompileResult(
      output = final_out,
      format = j.format,
      is2d = j.format == :svg,
      compiling = false,
      waiting = false,
      seconds = 0.0,
      duration = max(0.0, time() - j.started),
      backend = j.backend,
      deps = deps,
      messages = msgs,
      problem = "",
      key = final_key,
    )
    save_meta!(res, j.base_key)
    delete!(FAILED, j.key)
    delete!(FAILED, final_key)
    get(JOBS, j.slot, nothing) === j && delete!(JOBS, j.slot)
    trim!()
    return
  end

  if j.format != :svg && is_2d_object_error(said)
    cleanup_job_temps!(j)
    j.format = :svg
    j.process = nothing
    j.ready_at = 0.0
    return
  end

  if j.format == :threemf && is_threemf_unsupported(said)
    cleanup_job_temps!(j)
    j.format = :stl
    j.process = nothing
    j.ready_at = 0.0
    return
  end

  raw_deps = isfile(deps_path(j)) ? parse_deps(read(deps_path(j), String)) : String[]
  deps = resolve_deps(raw_deps, j.cwd)
  msgs = parse_messages(said)
  prob = extract_problem(msgs, said, j.src_label)
  fail!(j, prob, msgs, deps)
end

function fail!(j::Job, problem::AbstractString, msgs::Vector{ScadMessage}, deps::Vector{String})
  get(JOBS, j.slot, nothing) === j && delete!(JOBS, j.slot)
  cleanup_job_temps!(j)
  dur = j.started > 0.0 ? max(0.0, time() - j.started) : 0.0
  final_key = isempty(deps) ? j.key : compute_full_key(j.base_key, deps)
  isempty(deps) || (length(KNOWN_DEPS) > 512 && empty!(KNOWN_DEPS); KNOWN_DEPS[j.base_key] = deps)
  res = CompileResult(
    output = "",
    format = :none,
    is2d = false,
    compiling = false,
    waiting = false,
    seconds = 0.0,
    duration = dur,
    backend = j.backend,
    deps = deps,
    messages = msgs,
    problem = String(problem),
    key = final_key,
  )
  length(FAILED) > 512 && empty!(FAILED)
  FAILED[j.key] = res
  FAILED[final_key] = res
end

function stop!(j::Job)
  get(JOBS, j.slot, nothing) === j && delete!(JOBS, j.slot)
  if j.process !== nothing && !process_exited(j.process)
    try kill(j.process) catch end
  end
  cleanup_job_temps!(j)
end

function trim!(limit::Int = MOST_CACHED)
  dir = cache_folder()
  isdir(dir) || return
  cap = max(limit, 0)
  entries = readdir(dir; join=true)

  models = filter(entries) do f
    (endswith(f, ".3mf") || endswith(f, ".stl") || endswith(f, ".svg")) &&
      !occursin(".part.", basename(f))
  end
  if length(models) > cap
    sort!(models; by = mtime)
    for f in models[1:end - cap]
      stem = splitext(f)[1]
      rm(f; force=true)
      rm("$(stem).meta.json"; force=true)
    end
    models = models[end - cap + 1:end]
  end

  protected_meta = Set{String}("$(splitext(f)[1]).meta.json" for f in models)
  active_srcs = Set{String}()
  for j in values(JOBS)
    push!(protected_meta, meta_path(j.base_key), meta_path(j.key))
    push!(active_srcs, j.src)
  end

  orphan_meta = filter(entries) do f
    endswith(f, ".meta.json") && !(f in protected_meta) && isfile(f)
  end
  if length(orphan_meta) > cap
    for f in sort!(orphan_meta; by = mtime)[1:end - cap]
      rm(f; force=true)
    end
  end

  orphan_srcs = filter(entries) do f
    b = basename(f)
    startswith(b, "src_") && endswith(b, ".scad") && !(f in active_srcs) && isfile(f)
  end
  if length(orphan_srcs) > cap
    for f in sort!(orphan_srcs; by = mtime)[1:end - cap]
      rm(f; force=true)
    end
  end
end

# --- Public async API --------------------------------------------------------

"Finish exited compiles and start queued compiles up to `AT_ONCE`."
function pump!()
  for j in collect(values(JOBS))
    j.process === nothing && continue
    process_exited(j.process) || continue
    finish!(j)
  end
  now = time()
  running = count(j -> j.process !== nothing, values(JOBS))
  queued = [j for j in values(JOBS) if j.process === nothing && now >= j.ready_at]
  sort!(queued; by = j -> (j.ready_at, j.created, j.slot))
  for j in queued
    running >= AT_ONCE && break
    begin!(j)
    j.process !== nothing && (running += 1)
  end
  nothing
end

"Cancel any running or queued compile for `slot`."
function cancel!(slot::AbstractString)
  j = get(JOBS, String(slot), nothing)
  j === nothing || stop!(j)
  nothing
end

"Cancel all active OpenSCAD compiles."
function stop_all!()
  for j in collect(values(JOBS))
    stop!(j)
  end
  nothing
end

"Delete all cached OpenSCAD artifacts and reset in-memory job, dep, and failure state."
function clear_cache!()
  stop_all!()
  empty!(KNOWN_DEPS)
  empty!(FAILED)
  dir = cache_folder()
  if isdir(dir)
    for f in readdir(dir; join=true)
      rm(f; force=true, recursive=true)
    end
  end
  nothing
end

function prepare_inline_source(code::AbstractString, code_hash::AbstractString)::String
  mkpath(cache_folder())
  p = joinpath(cache_folder(), "src_$(code_hash).scad")
  isfile(p) || write(p, code)
  p
end

"""
Return the current compilation state for `slot` from either a file (`path`) or
inline OpenSCAD source (`code`). Serves cached results immediately when valid,
otherwise schedules/coalesces a background OpenSCAD compile.
"""
function compile_state(slot::AbstractString;
                       path::AbstractString = "",
                       code::Union{Nothing,AbstractString} = nothing,
                       overrides::AbstractDict = Dict{String,Any}(),
                       cwd::AbstractString = "",
                       debounce::Float64 = 0.0)::CompileResult
  slot_key = String(slot)
  cli = program()
  manifold = supports_manifold(cli)
  backend = manifold ? "Manifold" : "CGAL"

  local src_path::String, src_label::String, work_dir::String, src_id::String
  if code !== nothing
    code_str = String(code)
    code_hash = bytes2hex(sha1(code_str))
    work_dir = isempty(cwd) ? (isempty(path) ? "" : dirname(abspath(String(path)))) : abspath(String(cwd))
    src_id = "code|$(code_hash)|$(work_dir)"
    src_path = ""
    src_label = isempty(path) ? "inline.scad" : basename(String(path))
  else
    if isempty(path)
      cancel!(slot_key)
      return CompileResult(problem="No OpenSCAD source was provided.", backend=backend)
    elseif !isfile(path)
      cancel!(slot_key)
      return CompileResult(problem="There's no file at $(path).", backend=backend)
    end
    src_path = abspath(String(path))
    work_dir = isempty(cwd) ? dirname(src_path) : abspath(String(cwd))
    src_id = "file|" * file_stamp(src_path) * "|" * work_dir
    src_label = basename(src_path)
  end

  base_key = compute_base_key(src_id, overrides, backend)
  deps = load_known_deps(base_key)
  full_key = compute_full_key(base_key, deps)

  cached = load_cached(full_key)
  if cached !== nothing
    existing = get(JOBS, slot_key, nothing)
    existing !== nothing && stop!(existing)
    return cached
  end

  failed = get(FAILED, full_key, nothing)
  if failed !== nothing
    existing = get(JOBS, slot_key, nothing)
    existing !== nothing && stop!(existing)
    return failed
  end

  j = get(JOBS, slot_key, nothing)
  if j !== nothing && j.key != full_key
    stop!(j)
    j = nothing
  elseif j !== nothing && j.process === nothing && j.ready_at > 0.0 && debounce <= 0.0
    j.ready_at = 0.0
  end

  if j === nothing
    cli === nothing && return CompileResult(problem=MISSING_PROGRAM_MSG, backend=backend, key=full_key)
    # While the app's image is built, its warm-up draws the welcome page's model. Julia takes no exit hook then,
    # and the image can't keep a running program, so the model waits and OpenSCAD doesn't start.
    Base.generating_output() && return CompileResult(compiling=true, waiting=true, seconds=0.0, backend=backend, key=full_key)
    actual_src =code !== nothing ? prepare_inline_source(code, bytes2hex(sha1(String(code)))) : src_path
    now = time()
    ov_copy = Dict{String,Any}(string(k) => v for (k, v) in overrides)
    j = JOBS[slot_key] = Job(
      next_job_id!(),
      slot_key,
      base_key,
      full_key,
      actual_src,
      src_label,
      work_dir,
      ov_copy,
      backend,
      manifold,
      :threemf,
      nothing,
      now,
      debounce > 0.0 ? now + debounce : 0.0,
      0.0,
    )
  end

  pump!()

  # Re-check cache & failures using updated deps in case `pump!()` just finished this job
  new_full_key = compute_full_key(base_key, load_known_deps(base_key))
  cached = load_cached(new_full_key)
  cached !== nothing && return cached

  j = get(JOBS, slot_key, nothing)
  if j === nothing
    f = get(FAILED, new_full_key, get(FAILED, full_key, nothing))
    f !== nothing && return f
    return CompileResult(problem="OpenSCAD stopped.", backend=backend, key=new_full_key)
  end

  if j.process === nothing
    return CompileResult(compiling=true, waiting=true, seconds=0.0, backend=j.backend, key=j.key)
  end
  CompileResult(
    compiling = true,
    waiting = false,
    seconds = max(0.0, time() - j.started),
    backend = j.backend,
    key = j.key,
  )
end

# --- Synchronous one-shot export ---------------------------------------------

"Synchronously export an OpenSCAD model to `out_path`."
function export_model(out_path::AbstractString;
                      path::AbstractString = "",
                      code::Union{Nothing,AbstractString} = nothing,
                      overrides::AbstractDict = Dict{String,Any}(),
                      cwd::AbstractString = "",
                      format::Union{Nothing,Symbol} = nothing,
                      timeout::Float64 = 120.0)::NamedTuple{(:ok,:path,:messages,:problem)}
  out_abs = abspath(String(out_path))
  ext = lowercase(splitext(out_abs)[2])
  fmt = format === nothing ? get(EXT_FORMATS, ext, nothing) : format
  if fmt === nothing
    return (
      ok = false,
      path = out_abs,
      messages = ScadMessage[],
      problem = "Unsupported OpenSCAD export format for $(basename(out_abs)).",
    )
  end

  cli = program()
  if cli === nothing
    return (ok=false, path=out_abs, messages=ScadMessage[], problem=MISSING_PROGRAM_MSG)
  end

  if code === nothing && (isempty(path) || !isfile(path))
    prob = isempty(path) ? "No OpenSCAD source was provided." : "There's no file at $(path)."
    return (ok=false, path=out_abs, messages=ScadMessage[], problem=prob)
  end

  mkpath(dirname(out_abs))
  id = next_job_id!()
  part_ext = isempty(ext) ? "." * format_ext(fmt) : ext
  part_out = joinpath(dirname(out_abs), ".ladder_export_$(getpid())_$(id)$(part_ext)")
  said_tmp = joinpath(tempdir(), "ladder_export_$(getpid())_$(id).stderr.txt")
  tmp_src = ""

  try
    local src_path::String, work_dir::String, src_label::String
    if code !== nothing
      tmp_src = joinpath(tempdir(), "ladder_export_$(getpid())_$(id).scad")
      write(tmp_src, code)
      src_path = tmp_src
      work_dir = isempty(cwd) ? (isempty(path) ? "" : dirname(abspath(String(path)))) : abspath(String(cwd))
      src_label = isempty(path) ? "inline.scad" : basename(String(path))
    else
      src_path = abspath(String(path))
      work_dir = isempty(cwd) ? dirname(src_path) : abspath(String(cwd))
      src_label = basename(src_path)
    end

    args = compile_args(src_path, part_out, "";
                        format=fmt, overrides=overrides, manifold=supports_manifold(cli))
    cmd = build_cmd(cli, args, work_dir)
    proc = try
      run(pipeline(cmd, stdin=devnull, stdout=devnull, stderr=said_tmp), wait=false)
    catch err
      return (
        ok = false,
        path = out_abs,
        messages = ScadMessage[],
        problem = "Ladder couldn't start OpenSCAD: $(sprint(showerror, err))",
      )
    end

    t0 = time()
    timed_out = false
    while !process_exited(proc)
      if time() - t0 >= timeout
        timed_out = true
        try kill(proc) catch end
        break
      end
      sleep(0.02)
    end
    if timed_out
      wait_end = time()
      while !process_exited(proc) && time() - wait_end < 1.0
        sleep(0.01)
      end
      if !process_exited(proc)
        try kill(proc, Base.SIGKILL) catch end
      end
    end

    said = isfile(said_tmp) ? read(said_tmp, String) : ""
    msgs = parse_messages(said)

    if timed_out
      return (
        ok = false,
        path = out_abs,
        messages = msgs,
        problem = "OpenSCAD export timed out after $(timeout)s.",
      )
    end

    if success(proc) && isfile(part_out) && filesize(part_out) > 0
      mv(part_out, out_abs; force=true)
      return (ok=true, path=out_abs, messages=msgs, problem="")
    end

    return (
      ok = false,
      path = out_abs,
      messages = msgs,
      problem = extract_problem(msgs, said, src_label),
    )
  finally
    isempty(tmp_src) || rm(tmp_src; force=true)
    rm(part_out; force=true)
    rm(said_tmp; force=true)
  end
end
