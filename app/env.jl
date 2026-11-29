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

"""
The text of the app's project. `rows` are `(name, uuid, file, folder)`.
`file` is the package's source file, or nothing. `folder` is the package's
folder, or nothing. `registered` holds the uuid of each package a registry
lists, and `stdlibs` the uuid of each of Julia's own libraries.

An extension is left out. A package that no registry lists, and that isn't
one of Julia's own, names its folder.
"""
env_project(rows, registered, stdlibs) = begin
  deps = String[]
  sources = String[]
  seen = Set{String}()
  for (name, uuid, file, folder) in sort!(collect(rows), by=first)
    (extension_file(file) || name in seen) && continue
    push!(seen, name)
    push!(deps, "$name = \"$uuid\"")
    (folder === nothing || uuid in stdlibs || uuid in registered) && continue
    push!(sources, "$name = {path = \"$(toml_string(folder))\"}")
  end
  text = "[deps]\n" * join(deps, "\n") * "\n"
  isempty(sources) ? text : text * "\n[sources]\n" * join(sources, "\n") * "\n"
end

import Pkg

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
in_registry(regs, uuid::Base.UUID) = regs !== nothing && any(r -> haskey(r, uuid), regs)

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

"The project file for the packages loaded in this Julia"
app_env_project() = begin
  regs = open_registries()
  rows = Tuple{String,String,Union{Nothing,String},Union{Nothing,String}}[]
  stdlibs = Set{String}()
  registered = Set{String}()
  for id in keys(Base.loaded_modules)
    id.uuid === nothing && continue
    uuid = string(id.uuid)
    Base.is_stdlib(id) && push!(stdlibs, uuid)
    in_registry(regs, id.uuid) && push!(registered, uuid)
    m = Base.loaded_modules[id]
    push!(rows, (id.name, uuid, pathof(m), package_folder(m)))
  end
  env_project(rows, registered, stdlibs)
end
