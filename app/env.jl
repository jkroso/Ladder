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

"True when `file` is a package extension: it sits in an ext folder of another package"
extension_file(file::AbstractString) = begin
  parts = splitpath(file)
  k = findlast(==("ext"), parts)
  k !== nothing && k >= length(parts) - 2
end
extension_file(::Nothing) = false

"A quote mark or a backslash in `text`, written so a TOML string keeps it"
toml_string(text::AbstractString) = replace(replace(text, "\\" => "\\\\"), "\"" => "\\\"")

import Pkg, TOML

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
Migrate a legacy single-tier `user_env` by stripping built-in packages and `Kip`
from its `Project.toml` (and cleaning `Manifest.toml`), keeping user-added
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
    if name == "Kip" || (v isa AbstractString && v in builtin_uuids)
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
    elseif had_kip
      strip_manifest_package!(manifest, "Kip")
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
