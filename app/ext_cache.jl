# Precompile `.lad` extensions into Julia package caches (`.ji` + `.dylib`)
# against the app's `ladder.dylib` sysimage so subsequent launches load them
# without parsing, lowering, or compiling their code from source.
#
# Safety rules:
# - Only caches `.lad` repos whose `view.jl` defines `__init__()` so top-level
#   registrations (`EACH_FRAME`, `BAR_PARTS`, `icon_cache`, `COMMANDS`, etc.)
#   run on cache load. Older repos without `__init__()` load from source.
# - Cache keys include `UNPACK_STAMP`, the repo path, every local `.jl` file's
#   contents, and the `icons/` directory contents, so any app upgrade or repo
#   update automatically compiles a fresh cache.
# - Never blocks first launch: if a cache doesn't exist yet, startup loads from
#   source as usual and compiles the cache in the background afterward.

const EXT_CACHE_LOCK = ReentrantLock()

"Extract all `@use` statements from an AST: local string paths, GitHub specs, and Julia package names."
function _scan_ext_uses!(locals::Vector{String}, externals::Vector{String}, pkgs::Vector{String},
                         splats::Ref{Bool}, ex, dir::String)
  ex isa Expr || return
  if ex.head == :macrocall && !isempty(ex.args) && ex.args[1] == Symbol("@use")
    args = [a for a in ex.args[2:end] if !(a isa LineNumberNode)]
    isempty(args) && return
    first_arg = args[1]
    # Unwrap `path => Alias`
    spec = (first_arg isa Expr && first_arg.head == :call && first_arg.args[1] == :(=>) && length(first_arg.args) == 3) ?
           first_arg.args[2] : first_arg
    if spec isa Expr && spec.head == :... && !isempty(spec.args) && spec.args[1] isa String
      splats[] = true
      return
    end
    if spec isa String
      for a in args[2:end]
        if a isa Expr && a.head == :...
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
      pkg === nothing || push!(pkgs, pkg)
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

"True when `dir` is a `.lad` extension whose `view.jl` is precompile-safe (defines `__init__()`)."
function ext_cache_ready(dir::AbstractString)
  main_jl = joinpath(dir, "main.jl")
  view_jl = joinpath(dir, "view.jl")
  (isfile(main_jl) && isfile(view_jl)) || return false
  view_src = try read(view_jl, String) catch; return false end
  occursin(r"^\s*(?:function\s+)?__init__\s*\(\s*\)"m, view_src)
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
      startswith(dep, rdir * "/") || (splats[] = true; return)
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

"Deterministic cache identity (name, UUID, hash) for a `.lad` extension directory."
function ext_cache_id(dir::AbstractString, order::Vector{String}, stamp::AbstractString)
  ctx = SHA.SHA256_CTX()
  SHA.update!(ctx, codeunits("ladext:v1:"))
  SHA.update!(ctx, codeunits(stamp)); SHA.update!(ctx, UInt8[0])
  SHA.update!(ctx, codeunits(dir)); SHA.update!(ctx, UInt8[0])
  for file in order
    SHA.update!(ctx, codeunits(relpath(file, dir))); SHA.update!(ctx, UInt8[0])
    SHA.update!(ctx, read(file)); SHA.update!(ctx, UInt8[0])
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

"Look up a package's UUID from loaded modules, Kip stdlibs, or active environment."
function _ext_pkg_uuid(name::String)
  for (id, _) in Base.loaded_modules
    id.name == name && id.uuid !== nothing && return string(id.uuid)
  end
  u = try Kip.find_pkg_uuid(name) catch; nothing end
  u
end

"Generate the synthetic wrapper package in `pkg_dir` for the extension graph `g`."
function write_ext_wrapper(pkg_dir::String, pkg_id::Base.PkgId, g, ladder_mod::Module)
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
    pkg in ("Kip", "Base", "Core", "Main") && continue
    u = _ext_pkg_uuid(pkg)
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
    endswith(p, ".jl") || (p *= ".jl")
    rp = ispath(p) ? realpath(p) : p
    haskey(_LOCAL_MODS, rp) && return _LOCAL_MODS[rp]
  end
  _KIP.require(spec, base)
end

function _rewrite_req(ex, req)
  ex isa GlobalRef && ex.mod === _KIP && ex.name === :require && return req
  ex isa Expr || return ex
  Expr(ex.head, (_rewrite_req(a, req) for a in ex.args)...)
end

macro _ext_use(args...)
  ex = macroexpand(__module__, Expr(:macrocall, getfield(_KIP, Symbol("@use")), __source__, args...))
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
      println(io, "isdefined(", mname, ", :ladder) && (", mname, ".ladder[] = _LADDER)")
    end
    push!(file_mod_entries, "  $(repr(file)) => $(mname),")
  end

  println(io, "const _FILE_MODS = Pair{String,Module}[")
  for entry in file_mod_entries
    println(io, entry)
  end
  println(io, "]")
  println(io, "end")

  src_path = joinpath(pkg_dir, "src", "$(pkg_id.name).jl")
  write(src_path, String(take!(io)))
  src_path
end

"True when a compiled `.ji` cache for `pkg_id` already exists in `depot`."
function _has_ext_cache(depot::String, pkg_id::Base.PkgId)
  pushfirst!(DEPOT_PATH, depot)
  try
    dir = Base.compilecache_dir(pkg_id)
    isdir(dir) && any(endswith(".ji"), readdir(dir))
  finally
    filter!(!=(depot), DEPOT_PATH)
  end
end

"Register every submodule in a loaded `LadExt_*` package into `Kip.modules`."
function _register_ext_pkg!(pkg::Module)
  for (file, mod) in Base.invokelatest(getglobal, pkg, :_FILE_MODS)
    Kip.modules[file] = mod
  end
  nothing
end

const EXT_RESOLVED = Dict{Tuple{String,String},Tuple{Any,Base.PkgId,Vector{Tuple{String,Float64,Int}}}}()

"Resolve `(g, pkg_id)` for `dir` once per `(dir, stamp)` as long as its `.jl` files' mtimes and sizes haven't changed."
function resolve_ext_cache(dir::AbstractString, stamp::AbstractString)
  ad = abspath(dir)
  key = (ad, String(stamp))
  hit = get(EXT_RESOLVED, key, nothing)
  if hit !== nothing
    g, pkg_id, sigs = hit
    if all(((p, mt, sz),) -> isfile(p) && mtime(p) == mt && filesize(p) == sz, sigs)
      return (g, pkg_id)
    end
    delete!(EXT_RESOLVED, key)
  end
  ext_cache_ready(ad) || return nothing
  g = try ext_graph(ad) catch; return nothing end
  g === nothing && return nothing
  pkg_id = ext_cache_id(g.dir, g.order, stamp)
  sigs = Tuple{String,Float64,Int}[(p, Float64(mtime(p)), Int(filesize(p))) for p in g.order if isfile(p)]
  EXT_RESOLVED[key] = (g, pkg_id, sigs)
  (g, pkg_id)
end

"""
If a precompiled `.ji` cache already exists for the `.lad` extension in `dir`,
load it via `Base.require` and populate `Kip.modules` so `@use` hits it immediately.
Returns `true` on cache hit, `false` otherwise. Never compiles on a miss.
"""
function preload_ext_cache!(cache_root::String, dir::AbstractString, stamp::AbstractString)
  resolved = resolve_ext_cache(dir, stamp)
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
                          resolved=nothing)
  res = resolved === nothing ? resolve_ext_cache(dir, stamp) : resolved
  res === nothing && return false
  g, pkg_id = res
  depot = joinpath(cache_root, "depot")
  pkg_dir = joinpath(cache_root, "pkgs", pkg_id.name)
  (isdir(pkg_dir) && _has_ext_cache(depot, pkg_id)) && return true
  @lock EXT_CACHE_LOCK begin
    mkpath(depot)
    src_path = try
      write_ext_wrapper(pkg_dir, pkg_id, g, ladder_mod)
    catch
      return false
    end
    pushfirst!(DEPOT_PATH, depot)
    pushfirst!(LOAD_PATH, pkg_dir)
    old_auto = get(ENV, "JULIA_PKG_PRECOMPILE_AUTO", nothing)
    ENV["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    try
      buf = IOBuffer()
      res = Base.compilecache(pkg_id, src_path, buf)
      !(res isa Exception)
    catch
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
