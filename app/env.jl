# The project file the app writes so that code on the startup page can name a
# package the app has already loaded. Kip looks for that name in the active
# project, and this file is the active project: see unpack in app.jl.
#
# Two kinds of loaded module must not be written as an ordinary dependency.
# An extension, such as StaticArraysStatisticsExt, has a uuid and it is not a
# package. A package that no registry lists, such as Kip, has a uuid and no
# page in a registry. Either one makes Pkg stop with "expected package to be
# registered" the first time the startup page adds a package, which is what
# X.lad does for SQLite. The view then never finishes loading.
#
# A third kind must not be in any project: the package that holds the compiled
# cache of a `.lad` extension. It lives in a cache folder that the app deletes
# when the cache is stale, and once that folder is gone Pkg stops with
# "expected package `LadExt_…` to exist at path".

"True when `file` is a package extension: it sits in an ext folder of another package"
extension_file(file::AbstractString) = begin
  parts = splitpath(file)
  k = findlast(==("ext"), parts)
  k !== nothing && k >= length(parts) - 2
end
extension_file(::Nothing) = false

"True when `name` is the package that holds the compiled cache of a `.lad` extension: see ext_cache_id"
ext_cache_package(name::AbstractString) = startswith(name, "LadExt_")

"A quote mark or a backslash in `text`, written so a TOML string keeps it"
toml_string(text::AbstractString) = replace(replace(text, "\\" => "\\\\"), "\"" => "\\\"")

import Pkg
import TOML

"A key-value map written as a TOML inline table, like `{path = \"/a/b\"}`"
toml_inline(d::AbstractDict) =
  "{" * join(("$k = \"$(toml_string(string(v)))\"" for (k, v) in sort!(collect(d), by=first)), ", ") * "}"

"""
The text of the app's project. `rows` are `(name, uuid, file, folder)`.
`file` is the package's source file, or nothing. `folder` is the package's
folder, or nothing. `registered` holds the uuid of each package a registry
lists, and `stdlibs` the uuid of each of Julia's own libraries.

An extension is left out. A package that no registry lists, and that isn't
one of Julia's own, names its folder. When `existing` is the text of an
already-written project file, packages that extensions added to it are kept
so `Pkg.add` doesn't run again on the next start.
"""
env_project(rows, registered, stdlibs; existing::Union{Nothing,AbstractString}=nothing) = begin
  deps = Dict{String,String}()
  sources = Dict{String,Any}()
  extras = Dict{String,Any}()
  if existing !== nothing
    parsed = try TOML.parse(existing) catch; nothing end
    if parsed isa AbstractDict
      for (k, v) in get(parsed, "deps", Dict())
        v isa AbstractString && (deps[String(k)] = String(v))
      end
      for (k, v) in get(parsed, "sources", Dict())
        sources[String(k)] = v
      end
      for (k, v) in parsed
        k in ("deps", "sources") || (extras[String(k)] = v)
      end
    end
  end
  seen = Set{String}()
  for (name, uuid, file, folder) in sort!(collect(rows), by=first)
    if extension_file(file)
      delete!(deps, name)
      delete!(sources, name)
      continue
    end
    name in seen && continue
    push!(seen, name)
    deps[name] = uuid
    if folder === nothing || uuid in stdlibs || uuid in registered
      delete!(sources, name)
    else
      sources[name] = Dict("path" => folder)
    end
  end
  filter!(p -> !ext_cache_package(first(p)), deps)
  filter!(p -> !ext_cache_package(first(p)), sources)
  dep_lines = ["$k = \"$(toml_string(v))\"" for (k, v) in sort!(collect(deps), by=first)]
  source_lines = ["$k = $(v isa AbstractDict ? toml_inline(v) : "\"$(toml_string(string(v)))\"")"
                  for (k, v) in sort!(collect(sources), by=first)]
  text = "[deps]\n" * join(dep_lines, "\n") * "\n"
  isempty(source_lines) || (text *= "\n[sources]\n" * join(source_lines, "\n") * "\n")
  isempty(extras) || (text *= "\n" * sprint(TOML.print, extras))
  text
end

"The registries this Julia can read, or nothing when it can't read any"
open_registries() = begin
  regs = try
    Pkg.Registry.reachable_registries()
  catch
    return nothing
  end
  isempty(regs) ? nothing : regs
end

"True when a registry lists `uuid`"
in_registry(regs, uuid::Base.UUID) = regs !== nothing && try any(r -> haskey(r, uuid), regs) catch; false end

"The UUID strings of currently loaded modules that a registry lists. Captured at build time (from APP_REGISTERED if bundle.jl passed it) so startup doesn't scan registries."
app_registered() = begin
  preset = get(ENV, "APP_REGISTERED", "")
  isempty(preset) || return Set{String}(split(preset, ',', keepempty=false))
  regs = open_registries()
  out = Set{String}()
  regs === nothing && return out
  for id in keys(Base.loaded_modules)
    id.uuid === nothing && continue
    in_registry(regs, id.uuid) && push!(out, string(id.uuid))
  end
  out
end

"The folder of the package `m`, or nothing when it has none or this process may not read it.
The app's self-test may not read ~/.julia, and a stat there stops the build."
package_folder(m::Module) = begin
  folder = pkgdir(m)
  folder === nothing && return nothing
  readable = try
    isfile(joinpath(folder, "Project.toml")) || isfile(joinpath(folder, "JuliaProject.toml"))
  catch err
    err isa Base.IOError || rethrow()
    return nothing
  end
  readable ? folder : nothing
end

"The project file for the packages loaded in this Julia, preserving extra packages already in `existing`"
app_env_project(; existing::Union{Nothing,AbstractString}=nothing, registered::Union{Nothing,AbstractSet{String}}=nothing) = begin
  regs = (registered === nothing || isempty(registered)) ? open_registries() : nothing
  rows = Tuple{String,String,Union{Nothing,String},Union{Nothing,String}}[]
  stdlibs = Set{String}()
  known = registered === nothing ? Set{String}() : Set{String}(registered)
  for id in keys(Base.loaded_modules)
    id.uuid === nothing && continue
    uuid = string(id.uuid)
    Base.is_stdlib(id) && push!(stdlibs, uuid)
    regs !== nothing && in_registry(regs, id.uuid) && push!(known, uuid)
    m = Base.loaded_modules[id]
    push!(rows, (id.name, uuid, pathof(m), package_folder(m)))
  end
  env_project(rows, known, stdlibs; existing)
end

"UUID strings of all packages currently loaded in this Julia process"
builtin_package_uuids() = Set{String}(string(id.uuid) for id in keys(Base.loaded_modules) if id.uuid !== nothing)

"Remove `pkg_name` from `deps` in `manifest_path`. Returns true if the manifest was updated."
strip_manifest_package!(manifest_path::AbstractString, pkg_name::AbstractString) = begin
  isfile(manifest_path) || return false
  parsed = try
    TOML.parsefile(manifest_path)
  catch err
    err isa TOML.ParserError || err isa SystemError || err isa Base.IOError || rethrow()
    return false
  end
  deps = get(parsed, "deps", nothing)
  deps isa AbstractDict && haskey(deps, pkg_name) || return false
  delete!(deps, pkg_name)
  text = sprint(io -> TOML.print(io, parsed; sorted=true))
  write(manifest_path, text)
  true
end

"True when `v` serialises as a TOML table or array of tables"
is_toml_table(v) = v isa AbstractDict || (v isa AbstractVector && !isempty(v) && all(x -> x isa AbstractDict, v))

"Format cleaned project sections as TOML, returning \"\" when no sections remain"
format_project(deps, sources, compat, other) = begin
  parts = String[]
  scalars = Dict(k => v for (k, v) in other if !is_toml_table(v))
  tables = Dict(k => v for (k, v) in other if is_toml_table(v))
  isempty(scalars) || push!(parts, sprint(io -> TOML.print(io, scalars; sorted=true)))
  isempty(deps) || push!(parts, sprint(io -> TOML.print(io, Dict("deps" => deps); sorted=true)))
  isempty(sources) || push!(parts, sprint(io -> TOML.print(io, Dict("sources" => sources); sorted=true)))
  isempty(compat) || push!(parts, sprint(io -> TOML.print(io, Dict("compat" => compat); sorted=true)))
  isempty(tables) || push!(parts, sprint(io -> TOML.print(io, tables; sorted=true)))
  join(parts, "\n")
end

"""
Migrate a legacy single-tier `user_env` by stripping built-in packages, `Kip` and
the packages of extension caches from its `Project.toml` (and cleaning
`Manifest.toml`), keeping user-added
packages, their `[sources]`/`[compat]`, `"julia"` compat, and any other
top-level sections. Returns `true` when an existing `Project.toml` was migrated
or reset.
"""
migrate_user_env!(user_env::AbstractString, builtin_uuids::AbstractSet{String}) = begin
  mkpath(user_env)
  proj = joinpath(user_env, "Project.toml")
  manifest = joinpath(user_env, "Manifest.toml")
  if !isfile(proj)
    write(proj, "")
    return false
  end
  parsed = try
    TOML.parsefile(proj)
  catch err
    err isa TOML.ParserError || rethrow()
    write(proj, "")
    rm(manifest; force=true)
    return true
  end
  raw_deps = get(parsed, "deps", nothing)
  raw_deps isa AbstractDict || return false
  had_kip = haskey(raw_deps, "Kip")
  deps = Dict{String,Any}()
  stripped = false
  for (k, v) in raw_deps
    name = String(k)
    if name == "Kip" || ext_cache_package(name) || (v isa AbstractString && v in builtin_uuids)
      stripped = true
    else
      deps[name] = v
    end
  end
  stripped || return false
  sources = Dict{String,Any}()
  raw_sources = get(parsed, "sources", nothing)
  if raw_sources isa AbstractDict
    for (k, v) in raw_sources
      name = String(k)
      haskey(deps, name) && (sources[name] = v)
    end
  end
  compat = Dict{String,Any}()
  raw_compat = get(parsed, "compat", nothing)
  if raw_compat isa AbstractDict
    for (k, v) in raw_compat
      name = String(k)
      (name == "julia" || haskey(deps, name)) && (compat[name] = v)
    end
  end
  other = Dict{String,Any}(String(k) => v for (k, v) in parsed if !(k in ("deps", "sources", "compat")))
  write(proj, format_project(deps, sources, compat, other))
  if isfile(manifest)
    if isempty(deps)
      rm(manifest; force=true)
    else
      had_kip && strip_manifest_package!(manifest, "Kip")
      for name in keys(raw_deps)
        ext_cache_package(String(name)) && strip_manifest_package!(manifest, String(name))
      end
    end
  end
  true
end

"""
Activate a two-tier stacked environment: writable `user_env` on top of read-only
`builtin_env`. Creates `user_env` and an empty `Project.toml` if missing, sets
`LOAD_PATH` and the active project, and updates `kip_mod.initial_pwd` when given.
"""
activate_stacked_env!(user_env::AbstractString, builtin_env::AbstractString;
                      include_global::Bool=false, kip_mod::Union{Nothing,Module}=nothing) = begin
  user_dir = abspath(String(user_env))
  builtin_dir = abspath(String(builtin_env))
  mkpath(user_dir)
  proj = joinpath(user_dir, "Project.toml")
  isfile(proj) || write(proj, "")
  paths = include_global ?
    String[user_dir, builtin_dir, "@v#.#", "@stdlib"] :
    String[user_dir, builtin_dir, "@stdlib"]
  copy!(LOAD_PATH, paths)
  Base.set_active_project(proj)
  kip_mod !== nothing && setglobal!(kip_mod, :initial_pwd, user_dir)
  proj
end

const EXT_PKG_LOCK = ReentrantLock()

"Parse a `[compat]` value into a `Pkg.Types.VersionSpec`, or `nothing` when non-string or invalid semver."
parse_compat_spec(val) = val isa AbstractString ? Pkg.Types.semver_spec(String(val); throw=false) : nothing

"""
Read an extension's `JuliaProject.toml` or `Project.toml` inside `ext_dir`.
Returns `nothing` when no project file exists, the TOML is invalid, or `[deps]`
is missing or empty; otherwise returns `(; path, deps, compat, sources)`.
Invalid or non-string `[compat]` entries are omitted.
"""
read_ext_project(ext_dir::AbstractString) = begin
  path = nothing
  for candidate in ("JuliaProject.toml", "Project.toml")
    p = joinpath(ext_dir, candidate)
    if isfile(p)
      path = p
      break
    end
  end
  path === nothing && return nothing
  parsed = try
    TOML.parsefile(path)
  catch err
    err isa TOML.ParserError || rethrow()
    return nothing
  end
  raw_deps = get(parsed, "deps", nothing)
  raw_deps isa AbstractDict || return nothing
  deps = Dict{String,String}()
  for (k, v) in raw_deps
    v isa AbstractString && (deps[String(k)] = String(v))
  end
  isempty(deps) && return nothing
  compat = Dict{String,Any}()
  raw_compat = get(parsed, "compat", nothing)
  if raw_compat isa AbstractDict
    for (k, v) in raw_compat
      parse_compat_spec(v) !== nothing && (compat[String(k)] = String(v))
    end
  end
  raw_sources = get(parsed, "sources", nothing)
  sources = raw_sources isa AbstractDict ?
    Dict{String,Any}(String(k) => v for (k, v) in raw_sources) :
    Dict{String,Any}()
  (; path, deps, compat, sources)
end

"""
True when dependency `(name, uuid_str)` resolves directly on the active
`LOAD_PATH` with matching UUID and is either already loaded, a stdlib, or
locatable on disk. Returns `false` for invalid UUID strings or transitive
loaded modules not directly listed in an active environment.
"""
dep_satisfied(name::AbstractString, uuid_str::AbstractString) = begin
  uuid = try
    Base.UUID(uuid_str)
  catch err
    err isa ArgumentError || rethrow()
    return false
  end
  pkg_name = String(name)
  ident = Base.identify_package(pkg_name)
  (ident !== nothing && ident.uuid == uuid) || return false
  id = Base.PkgId(uuid, pkg_name)
  haskey(Base.loaded_modules, id) || Base.is_stdlib(id) || Base.locate_package(ident) !== nothing
end

"Build a `Pkg.PackageSpec` for an extension dependency, honoring `[sources]` entries."
ext_package_spec(name::AbstractString, uuid_str::AbstractString, sources::AbstractDict, ext_dir::AbstractString) = begin
  pkg_name = String(name)
  uuid = Base.UUID(uuid_str)
  src = get(sources, pkg_name, nothing)
  if src isa AbstractDict
    raw_path = get(src, "path", nothing)
    if raw_path isa AbstractString
      base = isdir(ext_dir) ? realpath(ext_dir) : abspath(String(ext_dir))
      resolved = isabspath(raw_path) ? String(raw_path) : abspath(joinpath(base, raw_path))
      return Pkg.PackageSpec(; name=pkg_name, uuid, path=resolved)
    end
    raw_url = get(src, "url", nothing)
    raw_rev = get(src, "rev", nothing)
    raw_subdir = get(src, "subdir", nothing)
    url = raw_url isa AbstractString ? String(raw_url) : nothing
    rev = raw_rev isa AbstractString ? String(raw_rev) : nothing
    subdir = raw_subdir isa AbstractString ? String(raw_subdir) : nothing
    if url !== nothing || rev !== nothing || subdir !== nothing
      return Pkg.PackageSpec(; name=pkg_name, uuid, url, rev, subdir)
    end
  end
  Pkg.PackageSpec(; name=pkg_name, uuid)
end

"Build-time versions of packages baked into Ladder's sysimage, populated in `unpack` so `check_sysimage_drift` works when build-machine paths aren't readable."
const BUILTIN_PACKAGE_VERSIONS = Ref{Dict{Base.UUID,VersionNumber}}(Dict{Base.UUID,VersionNumber}())

"Return `Dict{Base.UUID,VersionNumber}` for non-stdlib loaded modules with a known package version."
loaded_package_versions() = begin
  out = copy(BUILTIN_PACKAGE_VERSIONS[])
  for (id, m) in Base.loaded_modules
    id.uuid === nothing && continue
    Base.is_stdlib(id) && continue
    v = try
      pkgversion(m)
    catch err
      err isa Base.IOError || err isa SystemError || rethrow()
      nothing
    end
    v isa VersionNumber && (out[id.uuid] = v)
  end
  out
end

"""
Compare resolved package versions in `manifest_path` against `loaded_versions`
and return warning messages for any major-version mismatches.
"""
check_sysimage_drift(manifest_path::AbstractString, loaded_versions::AbstractDict{Base.UUID,VersionNumber}) = begin
  warnings = String[]
  (isempty(loaded_versions) || !isfile(manifest_path)) && return warnings
  parsed = try
    TOML.parsefile(manifest_path)
  catch err
    err isa TOML.ParserError || err isa SystemError || err isa Base.IOError || rethrow()
    return warnings
  end
  deps = get(parsed, "deps", nothing)
  deps isa AbstractDict || return warnings
  for name in sort!(collect(String, keys(deps)))
    entries = deps[name]
    entries isa AbstractVector || continue
    for entry in entries
      entry isa AbstractDict || continue
      uuid_str = get(entry, "uuid", nothing)
      ver_str = get(entry, "version", nothing)
      (uuid_str isa AbstractString && ver_str isa AbstractString) || continue
      uuid = try
        Base.UUID(uuid_str)
      catch err
        err isa ArgumentError || rethrow()
        continue
      end
      loaded_v = get(loaded_versions, uuid, nothing)
      loaded_v === nothing && continue
      res_v = try
        VersionNumber(ver_str)
      catch err
        err isa ArgumentError || rethrow()
        continue
      end
      if res_v.major != loaded_v.major
        push!(warnings, "$name: resolved v$res_v in user env, but Ladder's image has v$loaded_v loaded")
      end
    end
  end
  warnings
end

"""
Merge valid semver `[compat]` entries from `ext_compat` for `needed` packages
into `proj_path` without overwriting existing entries.
"""
merge_ext_compat!(proj_path::AbstractString, needed, ext_compat::AbstractDict) = begin
  isempty(ext_compat) && return false
  parsed = TOML.parsefile(proj_path)
  raw_compat = get(parsed, "compat", nothing)
  compat = raw_compat isa AbstractDict ? Dict{String,Any}(String(k) => v for (k, v) in raw_compat) : Dict{String,Any}()
  changed = false
  for (name, _) in needed
    haskey(ext_compat, name) || continue
    haskey(compat, name) && continue
    val = ext_compat[name]
    parse_compat_spec(val) === nothing && continue
    compat[name] = String(val)
    changed = true
  end
  changed || return false
  parsed["compat"] = compat
  write(proj_path, sprint(io -> TOML.print(io, parsed; sorted=true)))
  true
end

"Restore `path` to its exact pre-call bytes, or remove it if it did not exist."
restore_file!(path::AbstractString, existed::Bool, bytes) =
  existed ? write(path, bytes) : rm(path; force=true)

"Read existing `[compat]` map from `proj_path`, or an empty dict if absent or unparseable."
read_project_compat(proj_path::AbstractString) = begin
  isfile(proj_path) || return Dict{String,Any}()
  parsed = try
    TOML.parsefile(proj_path)
  catch err
    err isa TOML.ParserError || rethrow()
    return Dict{String,Any}()
  end
  raw = get(parsed, "compat", nothing)
  raw isa AbstractDict ? Dict{String,Any}(String(k) => v for (k, v) in raw) : Dict{String,Any}()
end

"Active project directory, or \"\" when no project is active."
default_user_env() = (p = Base.active_project(); p === nothing ? "" : dirname(p))

"""
Batch-install any missing dependencies declared in an extension's `Project.toml`
into `user_env` (which is expected to be on `LOAD_PATH`), with transactional
rollback on failure and a sysimage major-version drift check. Returns `true` if
packages were installed, `false` when no installation was needed.
"""
ensure_ext_deps!(ext_dir::AbstractString;
                 user_env::AbstractString=default_user_env(),
                 pkg_lock::ReentrantLock=EXT_PKG_LOCK,
                 on_status=nothing) = begin
  isempty(user_env) && return false
  info = read_ext_project(ext_dir)
  info === nothing && return false
  user_dir = abspath(String(user_env))
  ext_name = basename(rstrip(abspath(String(ext_dir)), Sys.iswindows() ? ('/', '\\') : '/'))
  lock(pkg_lock) do
    needed = [(name, uuid) for (name, uuid) in sort!(collect(info.deps), by=first)
              if !dep_satisfied(name, uuid)]
    isempty(needed) && return false
    on_status !== nothing && on_status(ext_name)
    proj_path = joinpath(user_dir, "Project.toml")
    manifest_path = joinpath(user_dir, "Manifest.toml")
    had_proj = isfile(proj_path)
    proj_bytes = had_proj ? read(proj_path) : nothing
    had_manifest = isfile(manifest_path)
    manifest_bytes = had_manifest ? read(manifest_path) : nothing
    saved_active = Base.ACTIVE_PROJECT[]
    buf = IOBuffer()
    try
      mkpath(user_dir)
      isfile(proj_path) || write(proj_path, "")
      existing_compat = read_project_compat(proj_path)
      Base.ACTIVE_PROJECT[] = proj_path
      specs = Pkg.PackageSpec[]
      for (name, uuid_str) in needed
        spec = ext_package_spec(name, uuid_str, info.sources, ext_dir)
        if spec.path === nothing && spec.url === nothing && spec.rev === nothing && !haskey(existing_compat, name)
          vspec = parse_compat_spec(get(info.compat, name, nothing))
          vspec !== nothing && (spec.version = vspec)
        end
        push!(specs, spec)
      end
      dev_specs = [s for s in specs if s.path !== nothing]
      add_specs = [s for s in specs if s.path === nothing]
      isempty(dev_specs) || Pkg.develop(dev_specs; io=buf)
      isempty(add_specs) || Pkg.add(add_specs; io=buf)
      merge_ext_compat!(proj_path, needed, info.compat)
    catch err
      restore_file!(proj_path, had_proj, proj_bytes)
      restore_file!(manifest_path, had_manifest, manifest_bytes)
      detail = sprint(showerror, err)
      log_lines = filter(!isempty, strip.(split(String(take!(buf)), '\n')))
      isempty(log_lines) || (detail *= " (" * last(log_lines) * ")")
      throw(ErrorException("Failed to install dependencies for extension $ext_dir: $detail"))
    finally
      Base.ACTIVE_PROJECT[] = saved_active
    end
    for msg in check_sysimage_drift(manifest_path, loaded_package_versions())
      @warn msg
    end
    true
  end
end
