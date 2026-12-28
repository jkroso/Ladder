# A SolidCraft design that's open: what it holds now, and the changes to it.
#
# engine.jl talks to SolidCraft's hidden program. This file keeps what the
# program last said of the design, so that the editor can draw it in each
# frame without asking:
#
#     m = open_design("bracket.sc")
#     change!(m, "solid.fillet", Dict("edges" => [[30, 22.5, 6]], "radius" => 2))
#     settle!(m)                    # a test waits. A window calls `tick!(m)` in each frame.
#     m.doc["timeline"]             # the steps, with the new fillet
#     m.shapes                      # the bodies as triangles, with their faces and edges
#     save!(m)
#
# After each change it asks the program for these again: the design's lists
# (steps, bodies, sketches, parameters), the bodies as triangles with the face
# that each triangle is of, where the construction planes are, and each
# sketch that shows. While a sketch is being edited the bodies can't change,
# so they aren't asked for again until it's finished.
#
# `m.version` goes up each time any of that changes, so the editor knows when
# to draw again.
#
# `try!` runs a command to see what it would make, and takes it back at once:
# the editor shows that while a command's form is filled in. The program has
# no way to try a command, so this runs it, asks for the bodies, and undoes
# it. Until it's undone, everything else that's asked for waits.

@use "./engine" => Engines
@use "./script" => Scripts
@use "github.com/jkroso/JSON.jl" => JSON
@use "./scene" Shape read_glb Vec3
@use "./scene" => Scenes
@use "../folders/zip" => Zips

mutable struct Model
  path::String
  engine::Any                       # the hidden program, or nothing when there's none
  problem::String                   # why there's none, in words
  room::String                      # a folder of its own for the files that the program writes for Ladder
  doc::JSON.Object                  # the design's lists, as `document.inspect` gives them
  shapes::Vector{Shape}
  shapes_of::Any                    # what the shapes are of: they're asked for again when this changes
  colours::Dict{String,Vec3}        # the colour of each body that has one, by the body's name
  opacity::Dict{String,Float64}     # how solid each body shows, where that's under 1
  painted::Vector{Any}              # the faces with a colour of their own: each has the body, a point on the face, the colour and how solid
  planes::Vector{Any}               # the construction planes: each has its name, a point on it and the way it faces
  planes_of::Any                    # what the planes are of
  origin_hidden::Bool               # the origin's point, axes and planes are all hidden, as they are in a new design
  trying::Bool                      # a command is being tried, and isn't taken back yet
  later::Vector{Any}                # what was asked for meanwhile: each a function that asks for it
  ghost::Int                        # how many of the steps that the program can redo are commands that were tried
  trial::Any                        # what the command that was last tried makes: its key, the bodies, their colours, the names of those it changes, and its problem
  sketches::Dict{Int,JSON.Object}   # each sketch that shows, as `sketch.inspect` gives it, by its step's number
  glyphs::Vector{Any}               # the marks of the constraints of the sketch that's being edited
  commands::Dict{String,JSON.Object}   # every command of SolidCraft, by its id
  version::Int
  asked::Int                        # the number of the last time the lists were asked for. An older answer is dropped.
  said::String                      # what went wrong with the last change, or ""
  read::Float64                     # when the file had last changed, as it was opened or saved
  parameters::Vector{Any}           # every parameter, as `parameters.list` gives them: the user's, and the lengths of the steps, like d1
  properties::JSON.Object           # the design's physical properties (`mass_g`, `volume_mm3`, `area_mm2`), as `component.properties` gives them
  materials::Vector{Any}            # every material known to the design, as `material.list` gives them
  joined::Dict{Int,Int}             # where several steps that can be taken back are one change: how many there are, by how many steps could be taken back after them
  rejoined::Dict{Int,Int}           # the same for steps that can be done again, by how many could be done again before them
  props_cache::Any                  # cached `(version, properties, len, materials, len, result)` for `properties(m)`
  readonly::Bool                    # true for display-only `view` blocks: skips editor-only RPCs and hidden bodies
  shapes_got::Any                   # `shapes_of` once at least "standard" shapes have arrived
  looks_got::Any                    # `shapes_of` once `appearance.list` has arrived
  props_got::Int                    # `asked` once `component.properties` has arrived
  mats_got::Int                     # `asked` once `material.list` has arrived
end

Model(path) = Model(path, nothing, "", "", JSON.Object(), Shape[], nothing, Dict{String,Vec3}(), Dict{String,Float64}(), Any[],
                    Any[], nothing, true, false, Any[], 0, nothing,
                    Dict{Int,JSON.Object}(), Any[], Dict{String,JSON.Object}(), 0, 0, "", 0.0, Any[], JSON.Object(), Any[], Dict{Int,Int}(), Dict{Int,Int}(), nothing,
                    false, nothing, nothing, 0, 0)

"True once the model has its shapes and appearances (or an error) ready to draw, without waiting for refinement or physical properties"
visual_ready(m::Model) = !isempty(m.problem) || (m.shapes_of !== nothing && m.shapes_got == m.shapes_of && m.looks_got == m.shapes_of)

"True once the model has its physical properties and materials (or an error) ready for page formulas, without waiting for mesh refinement"
props_ready(m::Model) = !isempty(m.problem) || (!isempty(m.doc) && m.props_got == m.asked && m.mats_got == m.asked)

"CRC-32 of `data` via system zlib"
crc32(data::Vector{UInt8}) = isempty(data) ? UInt32(0) :
  UInt32(ccall((:crc32, Zips.libz), Culong, (Culong, Ptr{UInt8}, Cuint), Culong(0), data, Cuint(length(data))))

"Write a minimal uncompressed (STORE) ZIP file at `dest` from `(name, bytes)` pairs"
write_store_zip(dest::AbstractString, files::Vector{Tuple{String,Vector{UInt8}}}) = begin
  open(dest, "w") do io
    central = IOBuffer()
    for (name, data) in files
      nb = Vector{UInt8}(codeunits(name))
      c = crc32(data)
      sz = UInt32(length(data))
      offset = UInt32(position(io))
      # Local file header
      write(io, UInt32(0x04034b50), UInt16(20), UInt16(0), UInt16(0), UInt16(0), UInt16(0), c, sz, sz, UInt16(length(nb)), UInt16(0))
      write(io, nb, data)
      # Central directory header
      write(central, UInt32(0x02014b50), UInt16(20), UInt16(20), UInt16(0), UInt16(0), UInt16(0), UInt16(0), c, sz, sz,
            UInt16(length(nb)), UInt16(0), UInt16(0), UInt16(0), UInt16(0), UInt32(0), offset)
      write(central, nb)
    end
    cd_offset = UInt32(position(io))
    cd = take!(central)
    write(io, cd)
    n = UInt16(length(files))
    write(io, UInt32(0x06054b50), UInt16(0), UInt16(0), n, n, UInt32(length(cd)), cd_offset, UInt16(0))
  end
  dest
end

"Parse a simple literal like `0 deg`, `1000 mm`, `7` into a canonical SI number for equality checks, or nothing"
simple_si(expr::AbstractString, default_unit::AbstractString="") = begin
  s = strip(expr)
  m = match(r"^([+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?)\s*([a-zA-Z]*)$", s)
  m === nothing && return nothing
  v = tryparse(Float64, m[1])
  v === nothing && return nothing
  u = lowercase(isempty(m[2]) ? default_unit : m[2])
  u == "" && return (:num, v)
  u == "mm" && return (:len, v * 1e-3)
  u == "cm" && return (:len, v * 1e-2)
  u == "m" && return (:len, v)
  u == "in" && return (:len, v * 0.0254)
  u == "ft" && return (:len, v * 0.3048)
  u == "rad" && return (:ang, v)
  u == "deg" && return (:ang, deg2rad(v))
  nothing
end

"True when `expr_a` and `expr_b` represent the same literal value for a parameter of `unit`"
same_param_expr(expr_a::AbstractString, expr_b::AbstractString, unit::AbstractString) = begin
  strip(expr_a) == strip(expr_b) && return true
  a, b = simple_si(expr_a, unit), simple_si(expr_b, unit)
  a !== nothing && b !== nothing && a[1] == b[1] && isapprox(a[2], b[2]; rtol=1e-6, atol=1e-9)
end

"Subset of `changes` whose values actually differ from the file's own parameter expressions"
effective_changes(path::AbstractString, changes) = begin
  isempty(changes) && return Dict{String,String}()
  by_name = Dict{String,NamedTuple{(:name,:unit,:expr),NTuple{3,String}}}(p.name => p for p in file_params(path))
  out = Dict{String,String}()
  for (k, v) in changes
    p = get(by_name, String(k), nothing)
    (p !== nothing && same_param_expr(String(v), p.expr, p.unit)) || (out[String(k)] = String(v))
  end
  out
end

"""
For a read-only open of an uncached `.sc` file (no `cache/bodies.bin` and no
external `links`) with parameter overrides `eff`, write a patched copy inside
`room` so SolidCraft evaluates the target parameters once instead of twice and
can reuse its `opened-designs` cache. Returns the patched path, or nothing.
"""
patched_design_path(path::AbstractString, room::AbstractString, eff::AbstractDict) = begin
  (isempty(eff) || !isfile(path)) && return nothing
  try
    z = Zips.contents(path)
    # Keep the original file when it has a saved model cache so SolidCraft adopts it directly
    any(en -> en.name == "cache/bodies.bin", z.entries) && return nothing
    i = findfirst(en -> en.name == "document.json", z.entries)
    i === nothing && return nothing
    doc = JSON.parse_json(String(Zips.bytes(path, z.entries[i])), JSON.Object)
    doc isa JSON.Object || return nothing
    links = get(doc, "links", nothing)
    links isa AbstractDict && !isempty(links) && return nothing
    plist = get(doc, "params", nothing)
    plist isa Vector || return nothing
    patched = false
    for p in plist
      p isa JSON.Object || continue
      nm = get(p, "name", nothing)
      if nm isa AbstractString && haskey(eff, nm)
        p["expr"] = String(eff[nm])
        patched = true
      end
    end
    patched || return nothing
    files = Tuple{String,Vector{UInt8}}[]
    for en in z.entries
      Zips.isfolder(en) && continue
      data = en.name == "document.json" ? Vector{UInt8}(codeunits(Engines.line_of(doc))) : Zips.bytes(path, en)
      push!(files, (en.name, data))
    end
    dest = joinpath(room, basename(path))
    write_store_zip(dest, files)
  catch
    nothing
  end
end

"""
Open the design at `path`. With no SolidCraft on this Mac, the model says so
in `problem`. `changes` gives parameters other values before the bodies are
asked for, as `vary!` does. The file keeps its own. When `readonly=true`,
editor-only RPCs (`list_commands`, `parameters.list`) and hidden bodies are
skipped, and uncached files with parameter overrides are evaluated once.
"""
open_design(path::AbstractString; changes=Dict{String,String}(), sandbox::Union{Nothing,AbstractString}=nothing, readonly::Bool=false) = begin
  m = Model(String(path))
  m.readonly = readonly
  m.read = mtime(path)
  m.origin_hidden = origin_hidden(path)
  cli = Engines.program()
  if cli === nothing
    m.problem = "SolidCraft isn't installed on this Mac. Ladder uses the program inside SolidCraft.app to open a design."
    return m
  end
  m.room = sandbox === nothing ? mktempdir() : mktempdir(sandbox)
  eff = effective_changes(path, changes)
  patched = readonly ? patched_design_path(path, m.room, eff) : nothing
  open_path = patched === nothing ? path : patched
  try
    m.engine = Engines.start(open_path; rooms=[m.room], sandbox)
  catch err
    m.problem = sprint(showerror, err)
    return m
  end
  if !readonly
    cached = Engines.cached_commands(cli)
    cached === nothing || merge!(m.commands, cached)
  end
  patched === nothing && vary!(m, eff)
  refresh!(m)
  if !readonly && isempty(m.commands)
    list_commands(args=JSON.Object("fields" => Any["id", "label", "icon"])) =
      Engines.call!(m.engine, "list_commands", args) do answer, problem
        if answer isa Vector
          for c in answer
            c isa JSON.Object && haskey(c, "id") && (m.commands[c["id"]] = c)
          end
          Engines.cache_commands!(cli, m.commands)
          m.version += 1
        elseif !isempty(args)
          list_commands(JSON.Object())
        end
      end
    list_commands()
  end
  finalizer(close!, m)
end

"The extent `(x, y, z)` in mm of a `bbox` object from `component.properties`, or nothing"
bbox_size(box) = begin
  box isa AbstractDict || return nothing
  lo, hi = get(box, "min", nothing), get(box, "max", nothing)
  (lo isa AbstractVector && hi isa AbstractVector && length(lo) == 3 && length(hi) == 3 &&
   all(x -> x isa Real && isfinite(x), lo) && all(x -> x isa Real && isfinite(x), hi)) || return nothing
  (Float64(hi[1]) - Float64(lo[1]), Float64(hi[2]) - Float64(lo[2]), Float64(hi[3]) - Float64(lo[3]))
end

finite_num(x) = x isa Real && isfinite(x) ? Float64(x) : nothing

"The measured physical properties of each body of `m`, from `component.properties`"
body_properties(m::Model) = begin
  list = get(m.properties, "bodies", nothing)
  list isa AbstractVector || return NamedTuple[]
  out = NamedTuple[]
  for b in list
    b isa AbstractDict || continue
    name = get(b, "name", nothing)
    (name isa AbstractString && !isempty(strip(name))) || continue
    mat = get(b, "material", nothing)
    push!(out, (
      name = String(name),
      mass_g = finite_num(get(b, "mass_g", nothing)),
      volume_mm3 = finite_num(get(b, "volume_mm3", nothing)),
      area_mm2 = finite_num(get(b, "area_mm2", nothing)),
      density_g_cm3 = finite_num(get(b, "density_g_cm3", nothing)),
      material = (mat isa AbstractString && !isempty(strip(mat))) ? String(mat) : nothing,
      size_mm = bbox_size(get(b, "bbox", nothing)),
    ))
  end
  out
end

"Sum of the non-nothing values in `xs`, or nothing when all are nothing"
sum_present(xs) = begin
  found = false
  total = 0.0
  for x in xs
    x === nothing && continue
    found = true
    total += x
  end
  found ? total : nothing
end

"A scalar or directional `(x, y, z)` reading from a material card property"
card_axes(v) = begin
  x = finite_num(v)
  x === nothing || return x
  (v isa AbstractVector && length(v) == 3 && all(a -> finite_num(a) !== nothing, v)) || return nothing
  a, b, c = Float64(v[1]), Float64(v[2]), Float64(v[3])
  (isapprox(a, b; rtol=1e-9, atol=1e-15) && isapprox(a, c; rtol=1e-9, atol=1e-15)) ? a : (a, b, c)
end

"The measured totals and physical-card properties of each material used by the bodies of `m`"
material_properties(m::Model, list=body_properties(m)) = begin
  by_name = Dict{String,AbstractDict}()
  for mat in m.materials
    mat isa AbstractDict || continue
    nm = get(mat, "name", nothing)
    (nm isa AbstractString && !isempty(strip(nm))) && (by_name[String(nm)] = mat)
  end
  seen = String[]
  for b in list
    b.material === nothing && continue
    b.material in seen || push!(seen, b.material)
  end
  out = NamedTuple[]
  for name in seen
    bs = [b for b in list if b.material == name]
    mat = get(by_name, name, nothing)
    rho = mat === nothing ? nothing : finite_num(get(mat, "density_g_cm3", nothing))
    if rho === nothing
      i = findfirst(b -> b.density_g_cm3 !== nothing, bs)
      i === nothing || (rho = bs[i].density_g_cm3)
    end
    look = mat === nothing ? nothing : get(mat, "appearance", nothing)
    col = look isa AbstractDict ? get(look, "color", nothing) : nothing
    color = (col isa AbstractString && !isempty(strip(col))) ? String(col) : nothing
    card = mat === nothing ? nothing : get(mat, "physical_card", nothing)
    des = card isa AbstractDict ? get(card, "designation", nothing) : nothing
    designation = (des isa AbstractString && !isempty(strip(des))) ? String(des) : nothing
    E = nu = fy = fu = fc = k_th = cp = alpha = nothing
    props = card isa AbstractDict ? get(card, "properties", nothing) : nothing
    if props isa AbstractVector
      for p in props
        data = p isa AbstractDict ? get(p, "data", nothing) : nothing
        data isa AbstractDict || continue
        kind = get(data, "kind", "")
        if kind == "elasticity"
          model = get(data, "model", nothing)
          if model isa AbstractDict
            E === nothing && (E = finite_num(get(model, "young_modulus_pa", nothing)))
            nu === nothing && (nu = finite_num(get(model, "poisson_ratio", nothing)))
          end
        elseif kind == "yield_strength"
          fy === nothing && (fy = finite_num(get(data, "pa", nothing)))
        elseif kind == "tensile_strength"
          fu === nothing && (fu = finite_num(get(data, "pa", nothing)))
        elseif kind == "compressive_strength"
          fc === nothing && (fc = finite_num(get(data, "pa", nothing)))
        elseif kind == "thermal_conductivity"
          k_th === nothing && (k_th = card_axes(get(data, "w_m_k", nothing)))
        elseif kind == "specific_heat"
          cp === nothing && (cp = finite_num(get(data, "j_kg_k", nothing)))
        elseif kind == "thermal_expansion"
          alpha === nothing && (alpha = card_axes(get(data, "per_k", nothing)))
        end
      end
    end
    push!(out, (
      name = name,
      mass_g = sum_present(b.mass_g for b in bs),
      volume_mm3 = sum_present(b.volume_mm3 for b in bs),
      area_mm2 = sum_present(b.area_mm2 for b in bs),
      density_g_cm3 = rho,
      young_modulus_pa = E,
      poisson_ratio = nu,
      yield_strength_pa = fy,
      tensile_strength_pa = fu,
      compressive_strength_pa = fc,
      thermal_conductivity_w_m_k = k_th,
      specific_heat_j_kg_k = cp,
      thermal_expansion_per_k = alpha,
      color = color,
      designation = designation,
    ))
  end
  out
end

"The design's physical properties (`mass_g`, `volume_mm3`, `area_mm2`, `size_mm`, `bodies`, `materials`), or nothing until SolidCraft has measured it"
properties(m::Model) = begin
  c = m.props_cache
  if c !== nothing && c[1] == m.version && c[2] === m.properties && c[3] == length(m.properties) &&
     c[4] === m.materials && c[5] == length(m.materials)
    return c[6]
  end
  total = get(m.properties, "total", nothing)
  out = if !(total isa AbstractDict)
    nothing
  else
    mass = finite_num(get(total, "mass_g", nothing))
    vol = finite_num(get(total, "volume_mm3", nothing))
    area = finite_num(get(total, "area_mm2", nothing))
    size = bbox_size(get(total, "bbox", nothing))
    list = body_properties(m)
    (mass !== nothing || vol !== nothing || area !== nothing || !isempty(list)) ?
      (mass_g = mass, volume_mm3 = vol, area_mm2 = area, size_mm = size, bodies = list, materials = material_properties(m, list)) :
      nothing
  end
  m.props_cache = (m.version, m.properties, length(m.properties), m.materials, length(m.materials), out)
  out
end

"The design's lists as its file at `path` has them, or nothing when the file can't be read"
file_document(path::AbstractString) = try
  z = Zips.contents(path)
  i = findfirst(en -> en.name == "document.json", z.entries)
  i === nothing ? nothing : JSON.parse_json(String(Zips.bytes(path, z.entries[i])), JSON.Object)
catch
  nothing
end

"Does the design's file say that its origin is hidden? A design that says nothing has it hidden."
origin_hidden(path::AbstractString) = origin_hidden(file_document(path))
origin_hidden(doc) = begin
  seen = doc isa JSON.Object ? get(doc, "visibility", nothing) : nothing
  !(seen isa JSON.Object && get(seen, "origin_hidden", true) === false)
end

"""
Physical material names assigned to bodies in the SolidCraft design at `path`
(excluding `"Default"` and bodies whose visual appearance already specifies
explicit `pbr` properties). Returns `body_name => material_name` pairs sorted
by body name.
"""
file_materials(path::AbstractString) = file_materials(file_document(path))
file_materials(doc) = begin
  out = Dict{String,String}()
  doc isa JSON.Object || return Pair{String,String}[]
  # Inherited bodies from linked sub-assemblies
  links = get(doc, "links", nothing)
  if links isa AbstractDict
    for (_, lv) in links
      lv isa AbstractDict || continue
      for item in get(lv, "inherited", Any[])
        item isa AbstractDict || continue
        nm = string(get(item, "name", ""))
        mat = string(get(item, "material", ""))
        app = get(item, "appearance", nothing)
        has_pbr = app isa AbstractDict && haskey(app, "pbr")
        if !isempty(nm) && !isempty(mat) && lowercase(mat) != "default" && !has_pbr
          out[nm] = mat
        end
      end
    end
  end
  # Top-level body materials and appearances
  app_bodies = get(get(doc, "appearances", JSON.Object()), "bodies", JSON.Object())
  mats = get(doc, "materials", nothing)
  if mats isa AbstractDict
    for (k, v) in mats
      nm, mat = string(k), string(v)
      (isempty(nm) || isempty(mat) || lowercase(mat) == "default") && continue
      app = app_bodies isa AbstractDict ? get(app_bodies, nm, nothing) : nothing
      if app isa AbstractDict && haskey(app, "pbr")
        delete!(out, nm)
      else
        out[nm] = mat
      end
    end
  end
  sort!(collect(out); by=first)
end

"End the program of `m`. What wasn't saved is lost."
close!(m::Model) = begin
  m.engine === nothing || Engines.stop!(m.engine)
  m.engine = nothing
  isempty(m.room) || rm(m.room, recursive=true, force=true)
  m.room = ""
  nothing
end

"True while the program still works on something that was asked"
busy(m::Model) = m.engine !== nothing && Engines.busy(m.engine) > 0

"How many requests to the program wait for their answers to be taken"
requests(m::Model) = m.engine === nothing ? 0 : Engines.busy(m.engine)

"True when the program has stopped by itself"
stopped(m::Model) = m.engine !== nothing && !isempty(m.engine.stopped)

"Take the answers that have come. A window calls this in each frame."
tick!(m::Model) = (m.engine === nothing || Engines.pump!(m.engine); m)

"Wait until the program has answered everything. A test calls this."
settle!(m::Model; limit=120) = (m.engine === nothing || Engines.settle!(m.engine; limit); m)

"The number of the step of the sketch that's being edited, or nothing"
editing(m::Model) = (a = get(m.doc, "active_sketch", nothing); a === nothing ? nothing : Int(a))

get_list(m::Model, key) = (l = get(m.doc, key, nothing); l isa Vector ? l : Any[])
timeline(m::Model) = get_list(m, "timeline")
bodies(m::Model) = get_list(m, "bodies")
sketch_list(m::Model) = get_list(m, "sketches")
params(m::Model) = get_list(m, "params")
edited(m::Model) = get(m.doc, "dirty", false) === true
"How many steps are active: the steps after that are rolled back"
marker(m::Model) = Int(get(m.doc, "marker", length(timeline(m))))

"How many steps the program can take back"
undos(m::Model) = (n = get(m.doc, "undo", 0); n isa Number ? Int(n) : 0)

"How many steps the program can do again. A command that was tried and taken back isn't one of them."
redoable(m::Model) = (n = get(m.doc, "redo", 0); n isa Number ? max(0, Int(n) - m.ghost) : 0)

"Do `f` now, or when the command that's being tried has been taken back"
free(f, m::Model) = (m.trying ? push!(m.later, f) : f(); m)

"Does the point, the axis or the plane `name` of the origin show: O, X, Y, Z, XY, XZ or YZ?"
origin_shown(m::Model, name) = !m.origin_hidden && !(name in get_list(m, "hidden_origin"))

"Does the construction plane `name` show?"
plane_shown(m::Model, name) = !(name in get_list(m, "hidden_origin"))

"Is the body `name` shown?"
shown(m::Model, name) = begin
  i = findfirst(b -> b isa JSON.Object && get(b, "name", "") == name, bodies(m))
  i === nothing ? true : get(bodies(m)[i], "visible", true) === true
end

"""
A function that says whether a shape shows, as `shown` does for its name. It
finds the hidden bodies once, so a check of every body doesn't search the
list of bodies for each one.
"""
shows(m::Model) = begin
  hidden = Set{String}(String(get(b, "name", "")) for b in bodies(m) if b isa JSON.Object && get(b, "visible", true) !== true)
  s -> !(s.name in hidden)
end

"""
Ask the program for the design again: its lists, then its bodies and its
sketches. `then` is called when it has all come.
"""
refresh!(m::Model; then=nothing) = free(m) do
  e = m.engine
  e === nothing && return
  n = (m.asked += 1)
  Engines.call!(e, "execute", JSON.Object("command" => "document.inspect",
      "params" => JSON.Object("timeline" => true, "bodies" => true, "sketch_counts" => !m.readonly))) do answer, problem
    # A newer change was asked for since: its answer will come. A design that was closed since wants none.
    (n == m.asked && m.engine === e) || return
    if answer isa JSON.Object
      m.doc = answer
      m.version += 1
      # With nothing to redo, the program has forgotten the command that was tried
      get(answer, "redo", 0) == 0 && (m.ghost = 0)
      shapes!(m)
      planes!(m)
      sketches!(m, n)
      if !m.readonly
        # The parameters of the steps, like d1, and the comments of all of them, are only in this list
        Engines.call!(e, "execute", JSON.Object("command" => "parameters.list", "params" => JSON.Object())) do list, _
          (n == m.asked && m.engine === e) || return
          list isa JSON.Object && get(list, "parameters", nothing) isa Vector && (m.parameters = list["parameters"]; m.version += 1)
        end
      end
      # Physical properties (mass, volume, area) and materials so pages showing this design can read them back
      if isempty(bodies(m))
        isempty(m.properties) || (m.properties = JSON.Object(); m.version += 1)
        isempty(m.materials) || (m.materials = Any[]; m.version += 1)
        m.props_got = m.mats_got = n
      else
        Engines.call!(e, "execute", JSON.Object("command" => "component.properties", "params" => JSON.Object())) do props, _
          (n == m.asked && m.engine === e) || return
          m.props_got = n
          props isa JSON.Object && (m.properties = props; m.version += 1)
        end
        Engines.call!(e, "execute", JSON.Object("command" => "material.list", "params" => JSON.Object())) do list, _
          (n == m.asked && m.engine === e) || return
          m.mats_got = n
          list isa JSON.Object && get(list, "materials", nothing) isa Vector && (m.materials = list["materials"]; m.version += 1)
        end
      end
    else
      msg = something(problem, isempty(e.stopped) ? "" : e.stopped)
      isempty(msg) || (m.said = msg)
      isempty(m.doc) && (m.problem = isempty(msg) ? "SolidCraft couldn't open $(basename(m.path))." : msg)
    end
    # What `then` asks for comes after what was asked for here
    then === nothing || Engines.call!((_, _) -> then(), e, "running")
  end
end

"Ask for the bodies as triangles, when they can have changed"
shapes!(m::Model) = begin
  e = m.engine
  of = editing(m) === nothing ? (get(m.doc, "revision", 0), marker(m), length(bodies(m))) : (:sketch, editing(m), marker(m))
  of == m.shapes_of && return
  m.shapes_of = of
  if isempty(bodies(m))
    m.shapes = Shape[]
    empty!(m.colours); empty!(m.opacity); empty!(m.painted)
    m.shapes_got = m.looks_got = of
    m.version += 1
    return
  end
  export!(m, joinpath(m.room, "bodies"); progressive=true, visible_only=m.readonly) do shapes, colours
    of == m.shapes_of || return
    m.shapes, m.colours = shapes, colours
    m.shapes_got = of
    m.version += 1
  end
  # The file of bodies has each body's colour. How far a body shows through, and the faces with a colour of their own, are asked for.
  Engines.call!(e, "execute", JSON.Object("command" => "appearance.list", "params" => JSON.Object())) do answer, problem
    of == m.shapes_of || return
    empty!(m.opacity)
    empty!(m.painted)
    m.looks_got = of
    answer isa JSON.Object || (m.version += 1; return)
    looks = get(answer, "bodies", nothing)
    looks isa JSON.Object && for (name, look) in looks
      a = look isa JSON.Object ? get(look, "opacity", 1.0) : 1.0
      a isa Number && a < 1 && (m.opacity[name] = Float64(a))
    end
    faces = get(answer, "faces", nothing)
    faces isa Vector && for f in faces
      f isa JSON.Object || continue
      look, point = get(f, "appearance", nothing), get(f, "point", nothing)
      colour = look isa JSON.Object ? rgb(get(look, "color", nothing)) : nothing
      (colour === nothing || !(point isa Vector) || length(point) != 3) && continue
      a = get(look, "opacity", 1.0)
      push!(m.painted, (body=String(get(f, "body", "")), point=(Float64(point[1]), Float64(point[2]), Float64(point[3])), colour=colour, opacity=a isa Number ? Float64(a) : 1.0))
    end
    m.version += 1
  end
end

"""
Ask the program to write its bodies in files whose names start with `stem`,
and give `then` the bodies and their colours when it has. It writes a .glb
file: each body's triangles, with the way they face, the body's colour, and
each face's triangles apart from those of the other faces.

How fine SolidCraft cuts a curve is a share of the size of the whole body. That
is too coarse for a body that's long and thin: a 30 mm tube that goes 70 m
round a satellite comes out with three sides. So the bodies that are thin for
their size, and have a curved face, are written a second time, finer.

When `progressive=true`, `then` is called immediately with the standard shapes
so the viewport draws right away, and called again as finer refinements arrive.
"""
export!(then, m::Model, stem; progressive::Bool=false, visible_only::Bool=false) = begin
  e = m.engine
  e === nothing && return
  write!(e, stem * ".glb", "standard", nothing; visible_only, check_finer=true) do shapes, colours, again
    progressive && then(shapes, colours)
    isempty(again) && return (progressive || then(shapes, colours); nothing)
    current = progressive ? copy(shapes) : shapes
    next() = begin
      isempty(again) && return (progressive || then(current, colours); nothing)
      quality, names = popfirst!(again)
      write!(e, "$stem-$quality.glb", quality, names; visible_only) do better, _, _
        if !isempty(better)
          progressive && (current = copy(current))
          for b in better
            i = findfirst(s -> s.name == b.name, current)
            i === nothing || (current[i] = b)
          end
          progressive && then(current, colours)
        end
        next()
      end
    end
    next()
  end
end

"Ask the program `e` to write the bodies `names`, or all of them with nothing, as the .glb file `file`, parse it off the UI thread, and give `then` `(shapes, colours, again)`"
write!(then, e, file, quality, names; visible_only::Bool=false, check_finer::Bool=false) = begin
  rm(file, force=true)
  params = JSON.Object("path" => file, "format" => "glb", "quality" => quality, "hierarchy" => false)
  names === nothing || (params["bodies"] = names)
  visible_only && names === nothing && (params["visible_only"] = true)
  Engines.call!(e, "execute", JSON.Object("command" => "file.export", "params" => params)) do answer, problem
    Engines.offload!(e, () -> begin
      shapes, colours = isfile(file) ? read_glb(read(file)) : (Shape[], Dict{String,Vec3}())
      again = if check_finer && !isempty(shapes)
        list = Pair{String,Vector{String}}[q => String[s.name for s in shapes if finer(s) == q] for q in ("fine", "finest")]
        filter!(p -> !isempty(p[2]), list)
      else
        Pair{String,Vector{String}}[]
      end
      (shapes, colours, again)
    end) do parsed
      parsed === nothing || then(parsed...)
    end
  end
end

"Mean wall thickness `2 * volume / area` of a closed solid body, or `Inf` when open or empty"
wall_thickness(s::Shape) = begin
  isempty(s.triangles) && return Inf
  o = s.low
  vol6 = 0.0
  area2 = 0.0
  nsum = (0.0, 0.0, 0.0)
  @inbounds for t in s.triangles
    a, b, c = s.points[t[1]] .- o, s.points[t[2]] .- o, s.points[t[3]] .- o
    cr = Scenes.cross(b .- a, c .- a)
    nsum = nsum .+ cr
    area2 += Scenes.len(cr)
    vol6 += Scenes.dot(a, Scenes.cross(b, c))
  end
  # By the divergence theorem, a closed surface's directed triangle areas sum to zero even with GLB T-junctions
  (area2 > 0 && Scenes.len(nsum) <= 0.05 * area2) || return Inf
  vol = abs(vol6) / 6.0
  vol > 0 ? 2.0 * vol / (area2 / 2.0) : Inf
end

"""
The quality that SolidCraft should write the body `s` with, when "standard"
is too coarse for it, or nothing. The three qualities let a flat piece be
2/10,000, 5/100,000 and 1/100,000 of the body's size away from a curve. A
piece should stay within a 40th of the body's thinnest side and a quarter of
its mean wall thickness, so curved thin-walled shells and frames don't cross
adjacent bodies.
"""
finer(s::Shape) = begin
  all(s.flat) && return nothing
  size, thin = Scenes.len(s.high .- s.low), minimum(s.high .- s.low)
  size > 0 || return nothing
  tol = min(thin / 40, wall_thickness(s) / 4)
  tol >= 2e-4 * size ? nothing : tol >= 5e-5 * size ? "fine" : "finest"
end

"""
Ask where each construction plane is. The program says it of what's selected,
so this selects the planes, asks, and selects nothing again. What's selected
in the program is of no use to Ladder, which keeps what's selected itself.
"""
planes!(m::Model) = begin
  e = m.engine
  editing(m) === nothing || return
  names = String[String(f["name"]) for f in timeline(m) if f isa JSON.Object && get(f, "type", "") == "ConstructionPlane" &&
                 get(f, "suppressed", false) !== true && get(f, "rolled_back", false) !== true &&
                 (!m.readonly || plane_shown(m, String(f["name"])))]
  of = (get(m.doc, "revision", 0), names)
  of == m.planes_of && return
  m.planes_of = of
  isempty(names) && return (isempty(m.planes) || (m.planes = Any[]; m.version += 1); nothing)
  run(command, params=JSON.Object()) = Engines.call!((_, _) -> nothing, e, "execute", JSON.Object("command" => command, "params" => params))
  run("select.clear")
  for name in names
    run("select.set", JSON.Object("items" => Any[JSON.Object("type" => "plane", "name" => name)], "add" => true))
  end
  Engines.call!(e, "execute", JSON.Object("command" => "selection.get", "params" => JSON.Object())) do answer, problem
    of == m.planes_of || return
    found = Any[]
    for item in (answer isa JSON.Object && get(answer, "items", nothing) isa Vector ? answer["items"] : Any[])
      (item isa JSON.Object && get(item, "kind", "") == "plane") || continue
      p, n = get(item, "point", nothing), get(item, "normal", nothing)
      (p isa Vector && n isa Vector && length(p) == 3 && length(n) == 3) || continue
      push!(found, (name=String(get(item, "name", "")), point=(Float64(p[1]), Float64(p[2]), Float64(p[3])), normal=(Float64(n[1]), Float64(n[2]), Float64(n[3]))))
    end
    m.planes = found
    m.version += 1
  end
  run("select.clear")
  nothing
end

"A colour that SolidCraft writes as `#rrggbb`, as red, green and blue from 0 to 1, or nothing"
rgb(text) = begin
  text isa AbstractString && length(text) == 7 && text[1] == '#' || return nothing
  n = tryparse(UInt32, text[2:end], base=16)
  n === nothing ? nothing : (((n >> 16) & 0xff) / 255, ((n >> 8) & 0xff) / 255, (n & 0xff) / 255)
end

"Ask for each sketch that shows, and for the marks of the one that's edited"
sketches!(m::Model, n) = begin
  e = m.engine
  active = editing(m)
  wanted = Int[Int(s["id"]) for s in sketch_list(m) if s isa JSON.Object && (get(s, "visible", false) === true || Int(s["id"]) == active)]
  for id in collect(keys(m.sketches))
    id in wanted || (delete!(m.sketches, id); m.version += 1)
  end
  for id in wanted
    Engines.call!(e, "execute", JSON.Object("command" => "sketch.inspect", "params" => JSON.Object("sketch" => id))) do answer, problem
      n == m.asked || return
      answer isa JSON.Object && (m.sketches[id] = answer; m.version += 1)
    end
  end
  if active === nothing
    isempty(m.glyphs) || (m.glyphs = Any[]; m.version += 1)
  else
    Engines.call!(e, "execute", JSON.Object("command" => "sketch.glyphs", "params" => JSON.Object())) do answer, problem
      n == m.asked || return
      m.glyphs = answer isa JSON.Object && get(answer, "glyphs", nothing) isa Vector ? answer["glyphs"] : Any[]
      m.version += 1
    end
  end
end

"""
Run the command `command` of SolidCraft on the design, then ask for the design
again. `then(answer, problem)` gets what the command said. A problem also
stays in `m.said`, for the editor to show.
"""
change!(m::Model, command::AbstractString, params=JSON.Object(); then=nothing, quiet=false) = free(m) do
  e = m.engine
  e === nothing && return
  m.said = ""
  # A change takes away what could be done again, and the steps after this one that could be taken back are other ones now
  empty!(m.rejoined)
  filter!(p -> p.first <= undos(m), m.joined)
  Engines.run!(e, command, params) do answer, problem
    problem === nothing || quiet || (m.said = problem)
    m.version += 1
    then === nothing || then(answer, problem)
  end
  refresh!(m)
end

"""
Make the steps that the program can take back since there were `before` of
them one change, after the editor made them for one thing that was asked of
it: ⌘Z takes them all back, and ⇧⌘Z does them all again. Call it when the
design's lists have come since the last of them.
"""
together!(m::Model, before) = begin
  now = undos(m)
  now - before > 1 && (m.joined[now] = now - before)
  m
end

"""
Run `source`, a TypeScript program of SolidCraft's code mode (see
cad/script.jl), on the design, then ask for the design again. Each command of
the program is a step that the program can take back, and ⌘Z takes them all
back together. A program that goes wrong leaves nothing: SolidCraft takes its
steps back. `dry_run` measures each step, and then takes them all back.
`then(answer, problem)` gets SolidCraft's answer, and the problem in words
when the program went wrong: the answer is then what SolidCraft said of the
run, with its line. A problem also stays in `m.said` unless `quiet`.
"""
script!(m::Model, source::AbstractString; dry_run=false, then=nothing, quiet=false) = free(m) do
  e = m.engine
  e === nothing && return
  m.said = ""
  empty!(m.rejoined)
  filter!(p -> p.first <= undos(m), m.joined)
  before = undos(m)
  args = JSON.Object("source" => String(source))
  dry_run && (args["dry_run"] = true)
  Engines.call!(e, "run_script", args) do answer, problem
    said = problem === nothing ? answer : Scripts.said(problem)
    words = problem === nothing ? nothing : Scripts.failure(said)
    words === nothing || quiet || (m.said = words)
    m.version += 1
    # A program that went wrong, and a trial, leave the design as it was
    problem === nothing && !dry_run && refresh!(m; then=() -> together!(m, before))
    then === nothing || then(said, words)
  end
end

"Run a command that changes nothing, and give `then` its answer"
ask!(then, m::Model, command::AbstractString, params=JSON.Object()) = free(() -> m.engine === nothing || Engines.run!(then, m.engine, command, params), m)

"""
Show or hide things of the design: those that `items` names, or everything of
the folder `folder`, which is `bodies`, `sketches`, `construction` or `origin`.
"""
show!(m::Model, visible::Bool; items=nothing, folder=nothing) = begin
  params = JSON.Object("visible" => visible)
  items === nothing || (params["items"] = items)
  folder === nothing || (params["folder"] = folder)
  change!(m, "browser.visibility", params; then=(answer, problem) -> begin
    # The program says that the origin shows only in the answer to this command
    answer isa JSON.Object && get(answer, "visibility", nothing) isa JSON.Object && (m.origin_hidden = origin_hidden(answer))
  end)
end

"""
Run `command` to see what it makes, then take it back. `m.trial` has what it
made when that's done: the bodies as the command leaves them, and the names
of those that it changes or adds. `key` says what was tried, so that the
editor knows what the trial is of.
"""
try!(m::Model, key, command::AbstractString, params) = begin
  e = m.engine
  (e === nothing || m.trying) && return m
  m.trying = true
  before = get(m.doc, "undo", 0)
  finish(shapes, colours, changed, problem) = begin
    m.trial = (key=key, shapes=shapes, colours=colours, changed=changed, problem=problem, made=nothing)
    m.trying = false
    m.version += 1
    waiting = copy(m.later)
    empty!(m.later)
    foreach(f -> f(), waiting)
  end
  none() = (Shape[], Dict{String,Vec3}())
  Engines.call!(e, "execute", JSON.Object("command" => command, "params" => params)) do answer, problem
    problem === nothing || return finish(none()..., String[], problem)
    changed = String[]
    for list in ("changed_bodies", "created_bodies"), name in (answer isa JSON.Object && get(answer, list, nothing) isa Vector ? answer[list] : Any[])
      name isa AbstractString && push!(changed, name)
    end
    # Only a command that made a step for Undo is taken back: an Undo after any other would take back the step before it
    Engines.call!(e, "execute", JSON.Object("command" => "document.inspect", "params" => JSON.Object("timeline" => false, "bodies" => false))) do doc, _
      made = doc isa JSON.Object && before isa Number && get(doc, "undo", 0) isa Number && doc["undo"] > before
      made || return finish(none()..., String[], "")
      export!(m, joinpath(m.room, "trial")) do shapes, colours
        Engines.call!(e, "undo") do _, _
          m.ghost = 1
          # A command that doesn't say which bodies it changes may have changed them all
          finish(shapes, colours, isempty(changed) ? String[s.name for s in shapes] : changed, "")
        end
      end
    end
  end
  m
end

"""
Show what Ladder worked out itself that the command `key` would make, in place
of a trial of SolidCraft's: see preview.jl. `made` has the pieces and how they
show. SolidCraft's program isn't asked anything.
"""
made!(m::Model, key, made) = begin
  m.trial = (key=key, shapes=made.shapes, colours=Dict{String,Vec3}(), changed=String[s.name for s in made.shapes], problem="", made=made)
  m.version += 1
  m
end

"Forget what the command that was last tried makes"
forget!(m::Model) = (m.trial === nothing || (m.trial = nothing; m.version += 1); m)

"Run several commands as one step, stopping at the first that fails. Each is `command => params`."
batch!(m::Model, steps; then=nothing) = free(m) do
  e = m.engine
  e === nothing && return
  m.said = ""
  list = Any[JSON.Object("command" => c, "params" => p) for (c, p) in steps]
  Engines.call!(e, "batch", JSON.Object("commands" => list)) do answer, problem
    problem === nothing || (m.said = problem)
    m.version += 1
    then === nothing || then(answer, problem)
  end
  refresh!(m)
end

undo!(m::Model) = step!(m, "undo")
redo!(m::Model) = step!(m, "redo")
step!(m::Model, tool) = free(m) do
  m.engine === nothing && return
  # A command that was tried and taken back is nothing to redo
  tool == "redo" && redoable(m) == 0 && return
  m.said = ""
  # Steps that the editor made as one change go back together, and come again together: see `together!`
  undo, redo = undos(m), redoable(m)
  n = tool == "undo" ? pop!(m.joined, undo, 1) : pop!(m.rejoined, redo, 1)
  n > 1 && (tool == "undo" ? (m.rejoined[redo + n] = n) : (m.joined[undo + n] = n))
  for _ in 1:n
    Engines.call!(m.engine, tool) do answer, problem
      problem === nothing || (m.said = problem)
    end
  end
  hidden!(m)
  refresh!(m)
end

"""
Ask whether the origin is hidden. An Undo can change that, and the program
says it only in a copy of the whole design, so this asks for one.
"""
hidden!(m::Model) = begin
  file = joinpath(m.room, "design.json")
  rm(file, force=true)
  Engines.call!(m.engine, "execute", JSON.Object("command" => "file.export", "params" => JSON.Object("path" => file, "format" => "json"))) do answer, problem
    isfile(file) || return
    hidden = try origin_hidden(JSON.parse_json(read(file, String), JSON.Object)) catch; return end
    hidden == m.origin_hidden || (m.origin_hidden = hidden; m.version += 1)
  end
end

"Write the design to its file. `then(problem)` gets nothing when it's written."
save!(m::Model; then=nothing) = free(m) do
  m.engine === nothing && return
  Engines.run!(m.engine, "file.save") do answer, problem
    problem === nothing ? (m.read = mtime(m.path)) : (m.said = problem)
    then === nothing || then(problem)
  end
  refresh!(m)
end

# --- numbers from a page ----------------------------------------------------------
#
# A design that a page shows takes the page's numbers: each parameter of the
# design that has the name of a sum on the page gets the sum's value. With
#
#     !`span = 70m`
#
# on the page, a parameter `span` of the design is 70000 mm. The values are
# only in the program. The file keeps its own.

"The parameters that the design's file at `path` names: each one's name, unit and expression. The lengths of the steps, like d1, aren't in it."
file_params(path::AbstractString) = begin
  doc = file_document(path)
  list = doc isa JSON.Object ? get(doc, "params", nothing) : nothing
  list isa Vector || return NamedTuple{(:name, :unit, :expr),NTuple{3,String}}[]
  [(name=String(p["name"]), unit=String(something(get(p, "unit", nothing), "mm")), expr=string(get(p, "expr", "")))
   for p in list if p isa JSON.Object && get(p, "name", nothing) isa AbstractString && get(p, "model", false) !== true]
end

"""
What the numbers `sums` of a page change in a design whose parameters are
`params`, as `parameters.change` takes it: the expression of each parameter
that has the name of a number. A page gives each number in SI units, so a
length is in metres and an angle in radians: 0.03 for a parameter in mm is
30 mm. A parameter that can't take its number keeps its own value.

A sheet of a page knows its row `Width` as `width`, so the parameter `Width`
takes that too, unless the design has a `width` of its own.
"""
changes(params, sums) = begin
  out = Dict{String,String}()
  for p in params
    low = lowercase(p.name)
    x = get(sums, p.name, nothing)
    x === nothing && !any(q -> q.name == low, params) && (x = get(sums, low, nothing))
    text = x === nothing ? nothing : amount(x, p.unit)
    text === nothing || (out[p.name] = text)
  end
  out
end

"The units of a parameter that's a length"
const LENGTHS = ("mm", "cm", "m", "in", "ft")

"What SolidCraft reads for `x`, a number in SI units, in a parameter whose unit is `unit`, or nothing when the parameter can't take it"
amount(x::Bool, unit) = nothing
amount(x::Real, unit) = !isfinite(x) ? nothing :
  unit in LENGTHS ? written(1000x) * " mm" : unit in ("deg", "rad") ? written(x) * " rad" : unit == "" ? written(x) : nothing
amount(x::AbstractString, unit) = unit == "text" ? String(x) : nothing
amount(x, unit) = nothing

"A number as SolidCraft reads it, to a millionth"
written(x) = (r = round(Float64(x), digits=6); isinteger(r) && abs(r) < 1e15 ? string(Int(r)) : string(r))

"""
Give the design's parameters other values in the program: `changes` has each
name with its expression, as `changes` makes them. The file keeps its own,
unless the design is saved. What SolidCraft couldn't make with them is in
`m.said`.
"""
vary!(m::Model, changes) = begin
  (m.engine === nothing || isempty(changes)) && return m
  Engines.run!(m.engine, "parameters.change", JSON.Object("changes" => JSON.Object(changes))) do answer, problem
    m.said = problem === nothing ? unmade(answer) : problem
    m.version += 1
  end
  m
end

"What a change of parameters says of the steps that SolidCraft couldn't make after it, in words, or \"\" when it made them all"
unmade(answer) = begin
  errors = answer isa JSON.Object ? get(answer, "errors", nothing) : nothing
  errors isa Vector || return ""
  steps = unique(String(e["feature"]) for e in errors if e isa JSON.Object && get(e, "feature", nothing) isa AbstractString)
  isempty(steps) && return ""
  named = length(steps) <= 3 ? join(steps, ", ", " and ") : join(steps[1:2], ", ") * " and $(length(steps) - 2) more steps"
  "SolidCraft can't make $named with these numbers."
end
