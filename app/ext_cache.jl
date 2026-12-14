# Precompile `.lad` extensions into Julia package caches (`.ji` + `.dylib`)
# against the app's `ladder.dylib` sysimage so subsequent launches load them
# without parsing, lowering, or compiling their code from source.
#
# Safety rules:
# - Only caches `.lad` repos that are safe to precompile: either `view.jl` defines
#   `__init__()` so top-level registrations re-run on cache load, or `view.jl` does
#   not read `ladder[]` at top level and `main.jl`/`view.jl` registers inside
#   `start(L::Module)`. Older repos that mutate `Ladder` at top level without
#   `__init__()` load from source.
# - Cache keys include `UNPACK_STAMP`, the repo path, every local `.jl` file's
#   contents, and the `icons/` directory contents, so any app upgrade or repo
#   update automatically compiles a fresh cache.
# - Never blocks first launch: if a cache doesn't exist yet, startup loads from
#   source as usual and compiles the cache in the background afterward.

import SHA, TOML

const EXT_CACHE_LOCK = ReentrantLock()
const EXT_RESOLVED_LOCK = ReentrantLock()
const BUILTIN_MOD_NAMES = ("Base", "Core", "Main", "Kip")

"Extract the top-level package name from a `using` or `import` AST argument, skipping relative imports and builtins."
import_pkg_name(ex) = begin
  ex isa Expr || return nothing
  if ex.head == :(:) || ex.head == :as
    return isempty(ex.args) ? nothing : import_pkg_name(ex.args[1])
  elseif ex.head == :.
    isempty(ex.args) && return nothing
    first_sym = ex.args[1]
    (first_sym isa Symbol && first_sym != Symbol(".")) || return nothing
    name = String(first_sym)
    return name in BUILTIN_MOD_NAMES ? nothing : name
  end
  nothing
end

"Extract all `@use`, `using`, and `import` statements from an AST: local string paths, GitHub specs, and Julia package names."
function _scan_ext_uses!(locals::Vector{String}, externals::Vector{String}, pkgs::Vector{String},
                         splats::Ref{Bool}, ex, dir::String)
  ex isa Expr || return
  ex.head == :quote && return
  if ex.head in (:using, :import)
    for a in ex.args
      pkg = import_pkg_name(a)
      pkg === nothing || push!(pkgs, pkg)
    end
    return
  end
  if ex.head == :macrocall && !isempty(ex.args) && ex.args[1] == Symbol("@use")
    args = [a for a in ex.args[2:end] if !(a isa LineNumberNode)]
    isempty(args) && return
    first_arg = args[1]
    # Unwrap `path => Alias`
    spec = (first_arg isa Expr && first_arg.head == :call && first_arg.args[1] == :(=>) && length(first_arg.args) == 3) ?
           first_arg.args[2] : first_arg
    if spec isa Expr && spec.head == :... && !isempty(spec.args) && spec.args[1] isa String
      spec = spec.args[1]
    end
    if spec isa String
      for a in args[2:end]
        if a isa Expr && a.head == :... && !(length(a.args) == 1 && a.args[1] == :exports)
          splats[] = true
          return
        end
      end
      if startswith(spec, "./") || startswith(spec, "../")
        file = first(Kip.complete(normpath(dir, spec)))
        push!(locals, realpath(file))
      else
        push!(externals, spec)
      end
    else
      # Julia package or stdlib import: `@use Pkg`, `@use Pkg: a, b`, `@use Pkg...`
      pkg = _extract_pkg_name(spec)
      pkg === nothing || pkg in BUILTIN_MOD_NAMES || push!(pkgs, pkg)
    end
    return
  end
  for a in ex.args
    _scan_ext_uses!(locals, externals, pkgs, splats, a, dir)
  end
end

_extract_pkg_name(ex) =
  ex isa Symbol ? String(ex) :
  ex isa Expr && ex.head == :... && !isempty(ex.args) ? _extract_pkg_name(ex.args[1]) :
  ex isa Expr && ex.head == :call && length(ex.args) >= 2 && ex.args[1] == :(:) ? _extract_pkg_name(ex.args[2]) :
  ex isa Expr && ex.head == :. && !isempty(ex.args) ? _extract_pkg_name(ex.args[1]) :
  ex isa Expr && ex.head == :tuple && !isempty(ex.args) ? _extract_pkg_name(ex.args[1]) :
  nothing

"True when `dir` is a `.lad` extension safe to precompile into a package cache."
function ext_cache_ready(dir::AbstractString)
  main_jl = joinpath(dir, "main.jl")
  view_jl = joinpath(dir, "view.jl")
  (isfile(main_jl) && isfile(view_jl)) || return false
  view_src = try read(view_jl, String) catch; return false end
  occursin(r"^\s*(?:function\s+)?__init__\s*\(\s*\)"m, view_src) && return true
  # Newer extensions keep `view.jl` free of top-level `ladder[]` reads and register inside `start(L::Module)`.
  occursin(r"\bladder\s*\[\s*\]", view_src) && return false
  main_src = try read(main_jl, String) catch; return false end
  has_start(s) = occursin(r"^\s*(?:function\s+)?start\s*\(\s*[A-Za-z_][A-Za-z0-9_]*\s*::\s*Module\b"m, s)
  has_start(main_src) || has_start(view_src)
end

_hook_table_name(ex) =
  ex isa Symbol ? ex :
  ex isa Expr && ex.head == :. && length(ex.args) == 2 && ex.args[2] isa QuoteNode ? ex.args[2].value :
  nothing

"Collect named hook functions assigned to `EACH_FRAME`, `BAR_PARTS`, `PAGE_TITLES`, `each_frame!`, or `AT_QUIT` in an AST."
function _scan_ext_hooks!(editor_hooks::Vector{Symbol}, quit_hooks::Vector{Symbol}, ex)
  ex isa Expr || return
  ex.head == :quote && return
  if ex.head == :(=) && length(ex.args) == 2 && ex.args[1] isa Expr && ex.args[1].head == :ref && !isempty(ex.args[1].args)
    tbl = _hook_table_name(ex.args[1].args[1])
    rhs = ex.args[2]
    if rhs isa Symbol
      if tbl in (:EACH_FRAME, :BAR_PARTS, :PAGE_TITLES)
        push!(editor_hooks, rhs)
      elseif tbl == :AT_QUIT
        push!(quit_hooks, rhs)
      end
    end
  elseif ex.head == :call && length(ex.args) == 2
    fn = _hook_table_name(ex.args[1])
    arg = ex.args[2]
    if fn == :each_frame! && arg isa Symbol
      push!(editor_hooks, arg)
    end
  end
  for a in ex.args
    _scan_ext_hooks!(editor_hooks, quit_hooks, a)
  end
end

"Collect the topologically sorted local `.jl` files, external GitHub specs, and Julia package deps for `dir`."
function ext_graph(dir::AbstractString)
  rdir = realpath(dir)
  main_jl = realpath(joinpath(rdir, "main.jl"))
  view_jl = realpath(joinpath(rdir, "view.jl"))
  order = String[]
  state = Dict{String,Symbol}()
  externals = Dict{String,String}()  # spec => base_dir
  pkgs = Set{String}()
  splats = Ref(false)

  function visit(file::String)
    s = get(state, file, :new)
    s == :done && return
    s == :visiting && error("Circular @use in extension: $file")
    state[file] = :visiting
    src = read(file, String)
    ast = Meta.parseall(src; filename=file)
    locals = String[]
    exts = String[]
    pks = String[]
    _scan_ext_uses!(locals, exts, pks, splats, ast, dirname(file))
    splats[] && return
    for dep in unique(locals)
      startswith(dep, rstrip(rdir, ('/', '\\')) * Base.Filesystem.path_separator) || (splats[] = true; return)
      visit(dep)
      splats[] && return
    end
    for spec in exts
      get!(externals, spec, dirname(file))
    end
    union!(pkgs, pks)
    state[file] = :done
    push!(order, file)
  end

  # Visit view.jl first so host.jl and all view deps precede view.jl, and view.jl precedes main.jl
  visit(view_jl)
  splats[] && return nothing
  visit(main_jl)
  splats[] && return nothing
  (dir=rdir, order=order, externals=externals, pkgs=sort!(collect(pkgs)))
end

"Parse a TOML file, returning `nothing` if missing, unreadable, or malformed."
parse_toml_safe(path::AbstractString) = begin
  isfile(path) || return nothing
  try
    TOML.parsefile(path)
  catch err
    err isa TOML.ParserError || err isa SystemError || err isa Base.IOError || rethrow()
    nothing
  end
end

"Return the `[deps]` table from `path`, or `nothing`."
project_deps_dict(path::AbstractString) = begin
  parsed = parse_toml_safe(path)
  parsed isa AbstractDict || return nothing
  deps = get(parsed, "deps", nothing)
  deps isa AbstractDict ? deps : nothing
end

"Look up `name`'s UUID in `env_dir/Project.toml` `[deps]`."
project_dep_uuid(env_dir::AbstractString, name::AbstractString) = begin
  deps = project_deps_dict(joinpath(env_dir, "Project.toml"))
  deps === nothing && return nothing
  u = get(deps, name, nothing)
  u isa AbstractString ? String(u) : nothing
end

"Return the `[deps]` table from a `Manifest.toml` (v2.0 or v1.0), or `nothing`."
manifest_deps_dict(path::AbstractString) = begin
  parsed = parse_toml_safe(path)
  parsed isa AbstractDict || return nothing
  deps = get(parsed, "deps", parsed)
  deps isa AbstractDict ? deps : nothing
end

"Look up `name`'s UUID in `env_dir/Manifest.toml` `[deps]`."
manifest_dep_uuid(env_dir::AbstractString, name::AbstractString) = begin
  deps = manifest_deps_dict(joinpath(env_dir, "Manifest.toml"))
  deps === nothing && return nothing
  entries = get(deps, name, nothing)
  entries isa AbstractVector || return nothing
  for entry in entries
    entry isa AbstractDict || continue
    u = get(entry, "uuid", nothing)
    u isa AbstractString && return String(u)
  end
  nothing
end

"Path to an extension's `JuliaProject.toml` or `Project.toml`, or `nothing` if absent."
ext_project_file(dir::AbstractString) = begin
  for candidate in ("JuliaProject.toml", "Project.toml")
    p = joinpath(dir, candidate)
    isfile(p) && return p
  end
  nothing
end

is_stdlib_pkg(name::AbstractString) = begin
  ident = try Base.identify_package(String(name)) catch; nothing end
  ident !== nothing && Base.is_stdlib(ident)
end

"Extract the package name from an external `@use` spec such as `\"github.com/user/Repo.jl\"` or `\"github.com/user/Repo.jl/sub.jl\"`."
external_pkg_name(spec::AbstractString) = begin
  m = match(r"^github\.com/[^/]+/([^/@]+)", spec)
  raw = m !== nothing ? String(m[1]) : split(basename(spec), '@'; limit=2)[1]
  first(splitext(raw))
end

"True when any non-builtin, non-stdlib package used by the extension is supplied by `user_env`."
uses_community_pkgs(pkgs, user_env::AbstractString;
                    dir::Union{Nothing,AbstractString}=nothing,
                    externals=nothing) = begin
  isempty(user_env) && return false
  user_proj_deps = project_deps_dict(joinpath(user_env, "Project.toml"))
  user_manifest_deps = manifest_deps_dict(joinpath(user_env, "Manifest.toml"))
  (user_proj_deps === nothing && user_manifest_deps === nothing) && return false
  in_user_env(p) = begin
    p in BUILTIN_MOD_NAMES && return false
    is_stdlib_pkg(p) && return false
    (user_proj_deps !== nothing && haskey(user_proj_deps, p)) ||
      (user_manifest_deps !== nothing && haskey(user_manifest_deps, p))
  end
  for p in pkgs
    in_user_env(String(p)) && return true
  end
  if externals !== nothing && !isempty(externals)
    specs = externals isa AbstractDict ? keys(externals) : externals
    for spec in specs
      in_user_env(external_pkg_name(String(spec))) && return true
    end
  end
  if dir !== nothing
    ext_proj = ext_project_file(dir)
    if ext_proj !== nothing
      ext_deps = project_deps_dict(ext_proj)
      if ext_deps !== nothing
        for p in keys(ext_deps)
          in_user_env(String(p)) && return true
        end
      end
    end
  end
  false
end

"Deterministic cache identity (name, UUID, hash) for a `.lad` extension directory."
function ext_cache_id(dir::AbstractString, order::Vector{String}, stamp::AbstractString;
                      pkgs::Vector{String}=String[], user_env::AbstractString=Kip.initial_pwd,
                      externals=nothing)
  ctx = SHA.SHA256_CTX()
  SHA.update!(ctx, codeunits("ladext:v4:"))
  SHA.update!(ctx, codeunits(stamp)); SHA.update!(ctx, UInt8[0])
  SHA.update!(ctx, codeunits(dir)); SHA.update!(ctx, UInt8[0])
  for file in order
    SHA.update!(ctx, codeunits(relpath(file, dir))); SHA.update!(ctx, UInt8[0])
    SHA.update!(ctx, read(file)); SHA.update!(ctx, UInt8[0])
  end
  ext_proj = ext_project_file(dir)
  if ext_proj !== nothing
    SHA.update!(ctx, codeunits("project:" * basename(ext_proj))); SHA.update!(ctx, UInt8[0])
    SHA.update!(ctx, read(ext_proj)); SHA.update!(ctx, UInt8[0])
  end
  if !isempty(user_env) && uses_community_pkgs(pkgs, user_env; dir, externals)
    manifest = joinpath(user_env, "Manifest.toml")
    if isfile(manifest)
      SHA.update!(ctx, codeunits("manifest:")); SHA.update!(ctx, UInt8[0])
      SHA.update!(ctx, read(manifest)); SHA.update!(ctx, UInt8[0])
    end
  end
  icons_dir = joinpath(dir, "icons")
  if isdir(icons_dir)
    for f in sort!(readdir(icons_dir))
      p = joinpath(icons_dir, f)
      isfile(p) || continue
      SHA.update!(ctx, codeunits("icon:" * f)); SHA.update!(ctx, UInt8[0])
      SHA.update!(ctx, read(p)); SHA.update!(ctx, UInt8[0])
    end
  end
  h = bytes2hex(SHA.digest!(ctx))
  # Build a valid Julia identifier from the repo folder name (handling refs/<user>/<Repo>.lad/<sha>)
  parts = splitpath(dir)
  raw_name = basename(dir)
  for p in reverse(parts)
    if endswith(p, ".lad")
      raw_name = first(splitext(p))
      break
    end
  end
  clean = replace(raw_name, r"[^A-Za-z0-9_]" => "_")
  isempty(clean) && (clean = "Ext")
  pkg_name = "LadExt_$(clean)_$(h[1:8])"
  # Deterministic UUID v4-shaped from the SHA-256 hex
  uhex = "$(h[1:8])-$(h[9:12])-4$(h[14:16])-8$(h[18:20])-$(h[21:32])"
  Base.PkgId(Base.UUID(uhex), pkg_name)
end

"Look up a package's UUID from loaded modules, LOAD_PATH, user_env, builtin_env, or Kip."
function _ext_pkg_uuid(name::String;
                       user_env::AbstractString=Kip.initial_pwd,
                       builtin_env::Union{Nothing,AbstractString}=nothing)
  for (id, _) in Base.loaded_modules
    id.name == name && id.uuid !== nothing && return string(id.uuid)
  end
  ident = try Base.identify_package(name) catch; nothing end
  ident !== nothing && ident.uuid !== nothing && return string(ident.uuid)
  if !isempty(user_env)
    u = project_dep_uuid(user_env, name)
    u === nothing || return u
    u = manifest_dep_uuid(user_env, name)
    u === nothing || return u
  end
  if builtin_env !== nothing && !isempty(builtin_env)
    u = project_dep_uuid(builtin_env, name)
    u === nothing || return u
  end
  try Kip.find_pkg_uuid(name) catch; nothing end
end

"Generate the synthetic wrapper package in `pkg_dir` for the extension graph `g`."
function write_ext_wrapper(pkg_dir::String, pkg_id::Base.PkgId, g, ladder_mod::Module;
                           user_env::AbstractString=Kip.initial_pwd)
  mkpath(joinpath(pkg_dir, "src"))
  kip_id = Base.PkgId(Kip)
  kip_uuid = string(kip_id.uuid)
  ladder_id = Base.PkgId(ladder_mod)
  ladder_expr = ladder_id.uuid === nothing ?
    "Base.root_module(Base.PkgId(nothing, $(repr(ladder_id.name))))" :
    "Base.require(Base.PkgId(Base.UUID($(repr(string(ladder_id.uuid)))), $(repr(ladder_id.name))))"

  deps = Dict{String,String}("Kip" => kip_uuid)
  ext_lines = String[]
  for (spec, base_dir) in sort!(collect(g.externals), by=first)
    mod = Kip.require(spec, base_dir)
    mid = Base.PkgId(mod)
    if mid.uuid === nothing
      push!(ext_lines, "  $(repr(spec)) => Base.root_module(Base.PkgId(nothing, $(repr(mid.name)))),")
    else
      deps[mid.name] = string(mid.uuid)
      push!(ext_lines, "  $(repr(spec)) => Base.require(Base.PkgId(Base.UUID($(repr(string(mid.uuid)))), $(repr(mid.name)))),")
    end
  end
  for pkg in g.pkgs
    pkg in BUILTIN_MOD_NAMES && continue
    u = _ext_pkg_uuid(pkg; user_env)
    u === nothing && error("Cannot resolve package UUID for $pkg in extension $(g.dir)")
    deps[pkg] = u
  end

  deps_toml = join(["$k = $(repr(v))" for (k, v) in sort!(collect(deps), by=first)], "\n")
  write(joinpath(pkg_dir, "Project.toml"), """
name = $(repr(pkg_id.name))
uuid = $(repr(string(pkg_id.uuid)))

[deps]
$deps_toml
""")

  dest = joinpath(pkg_dir, "Manifest.toml")
  (isfile(dest) || islink(dest)) && rm(dest; force=true)
  if !isempty(user_env) && uses_community_pkgs(g.pkgs, user_env; dir=g.dir, externals=g.externals)
    manifest = joinpath(user_env, "Manifest.toml")
    isfile(manifest) && (Sys.iswindows() ? cp(abspath(manifest), dest; force=true) : symlink(abspath(manifest), dest))
  end

  io = IOBuffer()
  println(io, "module ", pkg_id.name)
  println(io, "const _KIP = Base.require(Base.PkgId(Base.UUID(", repr(kip_uuid), "), \"Kip\"))")
  println(io, "const _LADDER = ", ladder_expr)
  println(io, "const _EXT_MODS = Dict{String,Module}(")
  for line in ext_lines
    println(io, line)
  end
  println(io, ")")
  println(io, "const _LOCAL_MODS = Dict{String,Module}()")
  println(io, """
function _require(spec::AbstractString, base::AbstractString="")
  haskey(_EXT_MODS, spec) && return _EXT_MODS[spec]
  if startswith(spec, "./") || startswith(spec, "../")
    p = normpath(base, spec)
    for cand in (endswith(p, ".jl") ? (p,) : (p * ".jl", joinpath(p, "main.jl"), p))
      ispath(cand) || continue
      rp = realpath(cand)
      haskey(_LOCAL_MODS, rp) && return _LOCAL_MODS[rp]
    end
  end
  _KIP.require(spec, base)
end

function _rewrite_req(ex, req)
  ex isa GlobalRef && ex.mod === _KIP && ex.name === :require && return req
  ex isa Expr || return ex
  Expr(ex.head, (_rewrite_req(a, req) for a in ex.args)...)
end

function _explicit_use_names(rest)
  seen = Set{Symbol}()
  for a in rest
    if a isa Symbol
      push!(seen, a)
    elseif a isa Expr && a.head == :call && length(a.args) == 3 && a.args[1] == :(=>)
      a.args[2] isa Symbol && push!(seen, a.args[2])
      a.args[3] isa Symbol && push!(seen, a.args[3])
    end
  end
  seen
end

function _expand_ext_splats(args, base::AbstractString)
  isempty(args) && return args
  first_arg = args[1]
  rest = args[2:end]
  is_first_splat = first_arg isa Expr && first_arg.head == :... && !isempty(first_arg.args) && first_arg.args[1] isa String
  has_exports_splat = any(a -> a isa Expr && a.head == :... && length(a.args) == 1 && a.args[1] == :exports, rest)
  (is_first_splat || has_exports_splat) || return args
  spec = is_first_splat ? first_arg.args[1] :
         (first_arg isa Expr && first_arg.head == :call && length(first_arg.args) == 3 && first_arg.args[1] == :(=>)) ?
         first_arg.args[2] : first_arg
  spec isa String || return args
  mod = _require(spec, base)
  explicit = _explicit_use_names(rest)
  exported = Symbol[n for n in names(mod) if n != nameof(mod) && !(n in explicit)]
  out = Any[is_first_splat ? spec : first_arg]
  for a in rest
    if a isa Expr && a.head == :... && length(a.args) == 1 && a.args[1] == :exports
      append!(out, exported)
    else
      push!(out, a)
    end
  end
  is_first_splat && append!(out, exported)
  Tuple(out)
end

macro _ext_use(args...)
  base = dirname(String(__source__.file))
  expanded = _expand_ext_splats(args, base)
  ex = macroexpand(__module__, Expr(:macrocall, getfield(_KIP, Symbol("@use")), __source__, expanded...))
  esc(_rewrite_req(ex, GlobalRef(@__MODULE__, :_require)))
end

function _map_ext_expr(ex)
  # `Core.@doc "..." const Ladder = ladder[]` tries to call Base.Docs.initmeta(⭒Ladder) on the closed sysimage module
  if ex isa Expr && ex.head == :macrocall && length(ex.args) == 4 &&
     ex.args[1] == GlobalRef(Core, Symbol("@doc"))
    target = ex.args[4]
    if target isa Expr && target.head == :const && length(target.args) == 1 &&
       target.args[1] isa Expr && target.args[1].head == :(=) && target.args[1].args[1] == :Ladder
      return target
    end
  end
  ex
end
""")

  file_mod_entries = String[]
  precompile_lines = String[]
  for (i, file) in enumerate(g.order)
    mname = Symbol("M_", i)
    println(io, "module ", mname)
    println(io, "  const Kip = parentmodule(@__MODULE__)._KIP")
    println(io, "  const var\"@use\" = getfield(parentmodule(@__MODULE__), Symbol(\"@_ext_use\"))")
    println(io, "  const var\"@dirname\" = getfield(Kip, Symbol(\"@dirname\"))")
    println(io, "  Base.include(parentmodule(@__MODULE__)._map_ext_expr, @__MODULE__, ", repr(file), ")")
    println(io, "end")
    println(io, "_LOCAL_MODS[", repr(file), "] = ", mname)
    if basename(file) == "host.jl"
      println(io, "isdefined(", mname, ", :ladder) && getfield(", mname, ", :ladder) isa Ref && (", mname, ".ladder[] = _LADDER)")
    end
    push!(file_mod_entries, "  $(repr(file)) => $(mname),")
    # Collect startup/frame hooks from this file to precompile into the cache
    ed_hooks = Symbol[]
    q_hooks = Symbol[]
    try
      ast = Meta.parseall(read(file, String); filename=file)
      _scan_ext_hooks!(ed_hooks, q_hooks, ast)
    catch end
    for sym in unique(ed_hooks)
      push!(precompile_lines, "  _ED !== nothing && isdefined($mname, $(QuoteNode(sym))) && push!(_SEEDS, Tuple{typeof(getfield($mname, $(QuoteNode(sym)))), _ED})")
    end
    for sym in unique(q_hooks)
      push!(precompile_lines, "  isdefined($mname, $(QuoteNode(sym))) && push!(_SEEDS, Tuple{typeof(getfield($mname, $(QuoteNode(sym))))})")
    end
    if basename(file) in ("main.jl", "view.jl")
      push!(precompile_lines, "  isdefined($mname, :start) && push!(_SEEDS, Tuple{typeof(getfield($mname, :start)), Module})")
    end
    push!(precompile_lines, "  isdefined($mname, :__init__) && push!(_SEEDS, Tuple{typeof(getfield($mname, :__init__))})")
  end

  println(io, "const _FILE_MODS = Pair{String,Module}[")
  for entry in file_mod_entries
    println(io, entry)
  end
  println(io, "]")
  println(io, """
let _ED = isdefined(_LADDER, :Editor) ? _LADDER.Editor : nothing,
    _PKG = @__MODULE__,
    _SEEDS = DataType[]
""")
  for line in precompile_lines
    println(io, line)
  end
  println(io, """
  _in_pkg(T) = T isa DataType && (m = T.name.module; m === _PKG || parentmodule(m) === _PKG)
  _widen(t) = try Core.Compiler.widenconst(t) catch; t end
  _world = Base.get_world_counter()
  _hasm(sig) = try !isempty(Base._methods_by_ftype(sig, 1, _world)) catch; false end
  # Also seed concrete zero-capture 0-arg closures (@async / Threads.@spawn / register helpers) in each submodule
  for (_, _mod) in _FILE_MODS
    for _nm in names(_mod; all=true)
      isdefined(_mod, _nm) || continue
      _v = getfield(_mod, _nm)
      if _v isa DataType && isconcretetype(_v) && _v <: Function && fieldcount(_v) == 0 && startswith(String(nameof(_v)), "#")
        _sig = Tuple{_v}
        _hasm(_sig) && push!(_SEEDS, _sig)
      end
    end
  end
  _seen = Set{DataType}()
  _queue = DataType[]
  _enq(sig) = (sig isa DataType && !(sig in _seen) && length(_seen) < 256 && (push!(_seen, sig); push!(_queue, sig)); nothing)
  for _s in _SEEDS; _enq(_s); end
  _cands(ci, a) = begin
    if a isa Core.Argument
      t = _widen(ci.slottypes[a.n])
      return isconcretetype(t) ? DataType[t] : DataType[]
    elseif a isa Core.SlotNumber
      t = _widen(ci.slottypes[a.id])
      return isconcretetype(t) ? DataType[t] : DataType[]
    elseif a isa Core.SSAValue
      t = _widen(ci.ssavaluetypes[a.id])
      isconcretetype(t) && return DataType[t]
      st = ci.code[a.id]
      if st isa Core.PhiNode
        out = DataType[]
        for k in 1:length(st.values)
          isassigned(st.values, k) || continue
          v = st.values[k]
          vt = v isa Core.SSAValue ? _widen(ci.ssavaluetypes[v.id]) :
               v isa Core.Argument ? _widen(ci.slottypes[v.n]) :
               v isa Core.SlotNumber ? _widen(ci.slottypes[v.id]) :
               typeof(v)
          isconcretetype(vt) && !(vt in out) && push!(out, vt)
        end
        return out
      end
      return DataType[]
    elseif a isa GlobalRef
      return isdefined(a.mod, a.name) ? DataType[typeof(getfield(a.mod, a.name))] : DataType[]
    else
      t = typeof(a)
      return isconcretetype(t) ? DataType[t] : DataType[]
    end
  end
  _deadline = time() + 8.0
  _idx = 0
  while _idx < length(_queue) && time() < _deadline
    _idx += 1
    _sig = _queue[_idx]
    try
      precompile(_sig)
      _ft = _sig.parameters[1]
      _in_pkg(_ft) || continue
      _fn_name = String(nameof(_ft))
      _is_reg = occursin("start", _fn_name) || occursin("register", _fn_name)
      _typed = Base.code_typed_by_type(_sig)
      (_typed === nothing || isempty(_typed)) && continue
      _ci = _typed[1][1]
      for (_si, _st) in enumerate(_ci.code)
        _st isa Expr || continue
        if _st.head === :invoke && !isempty(_st.args)
          _mi = _st.args[1] isa Core.CodeInstance ? _st.args[1].def : _st.args[1]
          if _mi isa Core.MethodInstance && _mi.specTypes isa DataType && !isempty(_mi.specTypes.parameters) && _in_pkg(_mi.specTypes.parameters[1])
            _enq(_mi.specTypes)
          end
        elseif _st.head === :new && !isempty(_st.args)
          _nt = _widen(_ci.ssavaluetypes[_si])
          if _nt isa DataType && isconcretetype(_nt) && _nt <: Function && _in_pkg(_nt)
            _hasm(Tuple{_nt}) && _enq(Tuple{_nt})
            _is_reg && _ED !== nothing && _hasm(Tuple{_nt, _ED}) && _enq(Tuple{_nt, _ED})
          end
        elseif _st.head === :call && length(_st.args) >= 2
          _cal = _st.args[1]
          if _cal === Base.invokelatest || _cal === Core.invokelatest || (_cal isa GlobalRef && _cal.name === :invokelatest)
            _fts = _cands(_ci, _st.args[2])
            isempty(_fts) && continue
            _gt = _fts[1]
            _in_pkg(_gt) || continue
            _arglists = Vector{DataType}[_cands(_ci, a) for a in _st.args[3:end]]
            any(isempty, _arglists) && continue
            _combos = Vector{DataType}[DataType[_gt]]
            for _al in _arglists
              _next = Vector{DataType}[]
              for _c in _combos, _t in _al
                length(_next) >= 4 && break
                push!(_next, vcat(_c, _t))
              end
              _combos = _next
            end
            for _c in _combos
              _tsig = Tuple{_c...}
              _hasm(_tsig) && _enq(_tsig)
            end
          end
        end
      end
    catch end
  end
end
""")
  println(io, "end")

  src_path = joinpath(pkg_dir, "src", "$(pkg_id.name).jl")
  write(src_path, String(take!(io)))
  src_path
end

"True when a compiled `.ji` cache for `pkg_id` already exists in `depot`."
function _has_ext_cache(depot::String, pkg_id::Base.PkgId)
  dir = joinpath(depot, "compiled", "v$(VERSION.major).$(VERSION.minor)", pkg_id.name)
  isdir(dir) && any(endswith(".ji"), readdir(dir))
end

"Register every submodule in a loaded `LadExt_*` package into `Kip.modules`."
function _register_ext_pkg!(pkg::Module)
  for (file, mod) in Base.invokelatest(getglobal, pkg, :_FILE_MODS)
    Kip.modules[file] = mod
  end
  nothing
end

const EXT_RESOLVED = Dict{Tuple{String,String,String},Tuple{Any,Base.PkgId,Vector{Tuple{String,Float64,Int}}}}()

file_sig(p::AbstractString) = isfile(p) ? (Float64(mtime(p)), Int(filesize(p))) : (-1.0, -1)

"Resolve `(g, pkg_id)` for `dir` once per `(dir, stamp, user_env)` as long as its watched files' mtimes and sizes haven't changed."
function resolve_ext_cache(dir::AbstractString, stamp::AbstractString;
                           user_env::AbstractString=Kip.initial_pwd)
  ad = abspath(dir)
  uenv = isempty(user_env) ? "" : abspath(user_env)
  key = (ad, String(stamp), uenv)
  hit = @lock EXT_RESOLVED_LOCK get(EXT_RESOLVED, key, nothing)
  if hit !== nothing
    g, pkg_id, sigs = hit
    if all(((p, mt, sz),) -> file_sig(p) == (mt, sz), sigs)
      return (g, pkg_id)
    end
    @lock EXT_RESOLVED_LOCK delete!(EXT_RESOLVED, key)
  end
  ext_cache_ready(ad) || return nothing
  g = try ext_graph(ad) catch; return nothing end
  g === nothing && return nothing
  pkg_id = ext_cache_id(g.dir, g.order, stamp; pkgs=g.pkgs, user_env=uenv, externals=g.externals)
  watched = String[p for p in g.order if isfile(p)]
  for candidate in ("JuliaProject.toml", "Project.toml")
    push!(watched, joinpath(g.dir, candidate))
  end
  if !isempty(uenv) && (
      ext_project_file(g.dir) !== nothing ||
      any(p -> !(p in BUILTIN_MOD_NAMES) && !is_stdlib_pkg(p), g.pkgs) ||
      !isempty(g.externals)
    )
    push!(watched, joinpath(uenv, "Project.toml"))
    push!(watched, joinpath(uenv, "Manifest.toml"))
  end
  sigs = Tuple{String,Float64,Int}[(p, file_sig(p)...) for p in watched]
  @lock EXT_RESOLVED_LOCK EXT_RESOLVED[key] = (g, pkg_id, sigs)
  (g, pkg_id)
end

"""
If a precompiled `.ji` cache already exists for the `.lad` extension in `dir`,
load it via `Base.require` and populate `Kip.modules` so `@use` hits it immediately.
Returns `true` on cache hit, `false` otherwise. Never compiles on a miss.
"""
function preload_ext_cache!(cache_root::String, dir::AbstractString, stamp::AbstractString;
                            user_env::AbstractString=Kip.initial_pwd)
  resolved = resolve_ext_cache(dir, stamp; user_env)
  resolved === nothing && return false
  _, pkg_id = resolved
  # Already loaded in this process
  if haskey(Base.loaded_modules, pkg_id)
    _register_ext_pkg!(Base.loaded_modules[pkg_id])
    return true
  end
  depot = joinpath(cache_root, "depot")
  pkg_dir = joinpath(cache_root, "pkgs", pkg_id.name)
  (isdir(pkg_dir) && _has_ext_cache(depot, pkg_id)) || return false
  @lock EXT_CACHE_LOCK begin
    pushfirst!(DEPOT_PATH, depot)
    pushfirst!(LOAD_PATH, pkg_dir)
    try
      pkg = Base.require(pkg_id)
      origin = get(Base.pkgorigins, pkg_id, nothing)
      if origin !== nothing && origin.cachepath !== nothing && startswith(origin.cachepath, depot)
        _register_ext_pkg!(pkg)
        return true
      end
      return false
    catch
      return false
    finally
      filter!(!=(depot), DEPOT_PATH)
      filter!(!=(pkg_dir), LOAD_PATH)
    end
  end
end

"""
Compile a `.ji` + `.dylib` package cache for the `.lad` extension in `dir`
if it is cache-ready and doesn't already have one in `cache_root`.
Returns `true` if a cache now exists, `false` if skipped or compilation failed.
"""
function build_ext_cache!(cache_root::String, dir::AbstractString, stamp::AbstractString, ladder_mod::Module;
                          resolved=nothing, user_env::AbstractString=Kip.initial_pwd)
  ext_cache_ready(dir) || return false
  pkg_lock = isdefined(Kip, :PKG_LOCK) ? Kip.PKG_LOCK :
             isdefined(@__MODULE__, :EXT_PKG_LOCK) ? EXT_PKG_LOCK : EXT_CACHE_LOCK
  synced = false
  if !isempty(user_env) && isdefined(@__MODULE__, :ensure_ext_deps!)
    synced = try
      ensure_ext_deps!(dir; user_env, pkg_lock)
    catch err
      @debug "build_ext_cache!: ensure_ext_deps! failed" dir exception=(err, catch_backtrace())
      return false
    end
    if synced
      @lock EXT_RESOLVED_LOCK delete!(EXT_RESOLVED, (abspath(dir), String(stamp), abspath(user_env)))
    end
  end
  res = (resolved === nothing || synced) ? resolve_ext_cache(dir, stamp; user_env) : resolved
  res === nothing && return false
  g, pkg_id = res
  depot = joinpath(cache_root, "depot")
  pkg_dir = joinpath(cache_root, "pkgs", pkg_id.name)
  (isdir(pkg_dir) && _has_ext_cache(depot, pkg_id)) && return true
  # Pre-load community dependencies outside EXT_CACHE_LOCK and before writing the wrapper
  # so they compile against the sysimage into the normal depot before LadExt_* compiles.
  try
    for pkg in g.pkgs
      pkg in BUILTIN_MOD_NAMES && continue
      u = _ext_pkg_uuid(pkg; user_env)
      u === nothing && continue
      id = Base.PkgId(Base.UUID(u), pkg)
      if !haskey(Base.loaded_modules, id) && Base.locate_package(id) !== nothing
        Base.require(id)
      end
    end
  catch err
    @debug "build_ext_cache!: failed to preload dependency" dir exception=(err, catch_backtrace())
    return false
  end
  @lock EXT_CACHE_LOCK begin
    (isdir(pkg_dir) && _has_ext_cache(depot, pkg_id)) && return true
    mkpath(depot)
    src_path = try
      write_ext_wrapper(pkg_dir, pkg_id, g, ladder_mod; user_env)
    catch err
      @debug "build_ext_cache!: write_ext_wrapper failed" dir exception=(err, catch_backtrace())
      return false
    end
    @lock pkg_lock begin
      pushfirst!(DEPOT_PATH, depot)
      pushfirst!(LOAD_PATH, pkg_dir)
      old_auto = get(ENV, "JULIA_PKG_PRECOMPILE_AUTO", nothing)
      ENV["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
      try
        buf = IOBuffer()
        out = Base.compilecache(pkg_id, src_path, buf)
        if out isa Exception
          @debug "build_ext_cache!: Base.compilecache failed" dir pkg_id exception=out output=String(take!(buf))
          return false
        end
        true
      catch err
        @debug "build_ext_cache!: Base.compilecache threw" dir pkg_id exception=(err, catch_backtrace())
        false
      finally
        if old_auto === nothing
          delete!(ENV, "JULIA_PKG_PRECOMPILE_AUTO")
        else
          ENV["JULIA_PKG_PRECOMPILE_AUTO"] = old_auto
        end
        filter!(!=(depot), DEPOT_PATH)
        filter!(!=(pkg_dir), LOAD_PATH)
      end
    end
  end
end

"Extract `.lad` extension directories referenced by `@use \"github.com/.../<Name>.lad\"` in `code`."
function ext_dirs_in_code(code::AbstractString)
  dirs = String[]
  for m in eachmatch(r"@use\s+\"(github\.com/[^\"@]+\.lad(?:@[^\"]+)?)\"", code)
    spec = String(m[1])
    dir = try
      gm = match(Kip.gh_shorthand, spec)
      gm === nothing && continue
      username, reponame, tag, _ = gm.captures
      repo = Kip.getrepo(username, reponame)
      Kip.checkout(repo, username, reponame, tag)
    catch
      continue
    end
    isdir(dir) && push!(dirs, realpath(dir))
  end
  unique!(dirs)
end

"Remove stale extension wrapper dirs/caches from older `UNPACK_STAMP` builds."
function prune_stale_ext_caches!(cache_root::String, active_names::Set{String})
  pkgs_dir = joinpath(cache_root, "pkgs")
  isdir(pkgs_dir) || return
  for name in readdir(pkgs_dir)
    name in active_names && continue
    rm(joinpath(pkgs_dir, name); recursive=true, force=true)
    comp = joinpath(cache_root, "depot", "compiled")
    if isdir(comp)
      for vdir in readdir(comp; join=true)
        isdir(vdir) && rm(joinpath(vdir, name); recursive=true, force=true)
      end
    end
  end
end
