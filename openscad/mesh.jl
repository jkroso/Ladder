# STL & 3MF mesh readers, mesh statistics, and cad/gl.jl buffer builders for OpenSCAD.

@use "github.com/jkroso/Prospects.jl" @def
@use "../folders/zip" => Zips
@use "../xml" => Xml
@use "../cad/scene" Vec3 dot cross len unit

export ScadMesh, ScadStats, DEFAULT_SCAD_COLOR, read_stl, read_3mf, read_mesh,
       mesh_stats, solid_data, edge_lines, wireframe_lines, build_plate_grid

"Classic OpenSCAD warm yellow (#f9d72c) as RGBA Float32, matching cad/gl.jl's Colour."
const DEFAULT_SCAD_COLOR = (0.9765f0, 0.8431f0, 0.1725f0, 1.0f0)

"""
A triangle mesh loaded from STL or 3MF.
`points` stores indexed 3D vertices in mm, `triangles` stores 1-based vertex index triples,
and `normals` stores 1 flat unit normal per triangle (`length(normals) == length(triangles)`).
"""
@def struct ScadMesh
  name::String = ""
  points::Vector{Vec3} = Vec3[]
  triangles::Vector{NTuple{3,Int}} = NTuple{3,Int}[]
  normals::Vector{Vec3} = Vec3[]
  color::NTuple{4,Float32} = DEFAULT_SCAD_COLOR
  low::Vec3 = (0.0, 0.0, 0.0)
  high::Vec3 = (0.0, 0.0, 0.0)
end

"Summary statistics and watertight/manifold diagnostics for a set of meshes."
@def struct ScadStats
  low::Vec3 = (0.0, 0.0, 0.0)
  high::Vec3 = (0.0, 0.0, 0.0)
  size::Vec3 = (0.0, 0.0, 0.0)
  triangles::Int = 0
  volume_cm3::Float64 = 0.0
  manifold::Bool = true
  boundary_edges::Int = 0
  nonmanifold_edges::Int = 0
end

# --- Geometry helpers --------------------------------------------------------

clean_coord(x::Real) = (v = Float64(x); v == 0.0 ? 0.0 : v)
clean_vec(x::Real, y::Real, z::Real) = (clean_coord(x), clean_coord(y), clean_coord(z))

"Compute unit face normal from triangle vertices, falling back to `stored` or (0, 0, 1)."
face_normal(v1::Vec3, v2::Vec3, v3::Vec3, stored::Vec3=(0.0, 0.0, 0.0)) = begin
  n = cross(v2 .- v1, v3 .- v1)
  l = len(n)
  l > 1e-18 && return n ./ l
  ls = len(stored)
  ls > 1e-18 && return stored ./ ls
  (0.0, 0.0, 1.0)
end

"Quantize a 3D point to 1e-5 mm integer coordinates for watertight/edge matching."
quantize(p::Vec3) = (round(Int64, p[1] * 1e5), round(Int64, p[2] * 1e5), round(Int64, p[3] * 1e5))

"Compute `(low, high)` axis-aligned bounding box of `points`."
bounds_of(points::Vector{Vec3}) = begin
  isempty(points) && return ((0.0, 0.0, 0.0), (0.0, 0.0, 0.0))
  lo = hi = points[1]
  @inbounds for i in 2:length(points)
    p = points[i]
    lo = min.(lo, p)
    hi = max.(hi, p)
  end
  lo, hi
end

"Construct a `ScadMesh` with computed bounding box."
make_mesh(name::AbstractString, points::Vector{Vec3}, triangles::Vector{NTuple{3,Int}},
          normals::Vector{Vec3}, color::NTuple{4,Float32}=DEFAULT_SCAD_COLOR) = begin
  lo, hi = bounds_of(points)
  ScadMesh(name=String(name), points=points, triangles=triangles, normals=normals,
           color=color, low=lo, high=hi)
end

"Insert `p` into deduplicated `points`/`index` map and return its 1-based vertex index."
intern_point!(points::Vector{Vec3}, index::Dict{Vec3,Int}, p::Vec3) =
  get!(() -> (push!(points, p); length(points)), index, p)

"Triangle normal lookup supporting both 1 normal/triangle and 3 normals/triangle."
triangle_normal(m::ScadMesh, i::Int) = begin
  nt, nn = length(m.triangles), length(m.normals)
  nn == nt && return @inbounds m.normals[i]
  nn == 3 * nt && return @inbounds m.normals[3i - 2]
  @inbounds t = m.triangles[i]
  @inbounds face_normal(m.points[t[1]], m.points[t[2]], m.points[t[3]])
end

# --- STL reader --------------------------------------------------------------

"True when `bytes` has exact binary STL length `84 + 50 * tri_count`."
is_binary_stl(bytes::Vector{UInt8}) = begin
  length(bytes) >= 84 || return false
  tri_count = GC.@preserve bytes Int(ltoh(unsafe_load(Ptr{UInt32}(pointer(bytes, 81)))))
  84 + 50 * tri_count == length(bytes)
end

parse_binary_stl(bytes::Vector{UInt8}, name::AbstractString) = begin
  tri_count = GC.@preserve bytes Int(ltoh(unsafe_load(Ptr{UInt32}(pointer(bytes, 81)))))
  tri_count == 0 && return ScadMesh[]
  points = Vec3[]
  index = Dict{Vec3,Int}()
  triangles = Vector{NTuple{3,Int}}(undef, tri_count)
  normals = Vector{Vec3}(undef, tri_count)
  sizehint!(points, max(8, tri_count ÷ 2))
  sizehint!(index, max(8, tri_count ÷ 2))
  GC.@preserve bytes begin
    base = pointer(bytes)
    @inbounds for i in 1:tri_count
      off = 84 + 50 * (i - 1)
      p = Ptr{Float32}(base + off)
      sn = clean_vec(ltoh(unsafe_load(p, 1)), ltoh(unsafe_load(p, 2)), ltoh(unsafe_load(p, 3)))
      v1 = clean_vec(ltoh(unsafe_load(p, 4)), ltoh(unsafe_load(p, 5)), ltoh(unsafe_load(p, 6)))
      v2 = clean_vec(ltoh(unsafe_load(p, 7)), ltoh(unsafe_load(p, 8)), ltoh(unsafe_load(p, 9)))
      v3 = clean_vec(ltoh(unsafe_load(p, 10)), ltoh(unsafe_load(p, 11)), ltoh(unsafe_load(p, 12)))
      i1 = intern_point!(points, index, v1)
      i2 = intern_point!(points, index, v2)
      i3 = intern_point!(points, index, v3)
      triangles[i] = (i1, i2, i3)
      normals[i] = face_normal(v1, v2, v3, sn)
    end
  end
  ScadMesh[make_mesh(name, points, triangles, normals)]
end

parse_ascii_stl(bytes::Vector{UInt8}, name::AbstractString) = begin
  isempty(bytes) && return ScadMesh[]
  src = (length(bytes) >= 3 && bytes[1] == 0xef && bytes[2] == 0xbb && bytes[3] == 0xbf) ? @view(bytes[4:end]) : bytes
  points = Vec3[]
  index = Dict{Vec3,Int}()
  triangles = NTuple{3,Int}[]
  normals = Vec3[]
  solid_name = ""
  stored_normal = (0.0, 0.0, 0.0)
  verts = Vec3[]
  for raw_line in eachline(IOBuffer(src))
    line = strip(raw_line)
    isempty(line) && continue
    parts = split(line)
    head = lowercase(parts[1])
    if head == "solid" && isempty(solid_name) && length(parts) >= 2
      solid_name = strip(line[nextind(line, firstindex(line), 5):end])
    elseif head == "facet"
      empty!(verts)
      stored_normal = (0.0, 0.0, 0.0)
      if length(parts) >= 5 && lowercase(parts[2]) == "normal"
        nx = tryparse(Float64, parts[3])
        ny = tryparse(Float64, parts[4])
        nz = tryparse(Float64, parts[5])
        if nx !== nothing && ny !== nothing && nz !== nothing
          stored_normal = clean_vec(nx, ny, nz)
        end
      end
    elseif head == "vertex" && length(parts) >= 4
      vx = tryparse(Float64, parts[2])
      vy = tryparse(Float64, parts[3])
      vz = tryparse(Float64, parts[4])
      if vx !== nothing && vy !== nothing && vz !== nothing
        push!(verts, clean_vec(vx, vy, vz))
        if length(verts) == 3
          v1, v2, v3 = verts[1], verts[2], verts[3]
          i1 = intern_point!(points, index, v1)
          i2 = intern_point!(points, index, v2)
          i3 = intern_point!(points, index, v3)
          push!(triangles, (i1, i2, i3))
          push!(normals, face_normal(v1, v2, v3, stored_normal))
          empty!(verts)
        end
      end
    elseif head == "endfacet"
      empty!(verts)
    end
  end
  isempty(triangles) && return ScadMesh[]
  mesh_name = isempty(name) ? solid_name : String(name)
  ScadMesh[make_mesh(mesh_name, points, triangles, normals)]
end

"Read a binary or ASCII STL from raw bytes."
read_stl(bytes::Vector{UInt8}; name::AbstractString="") =
  is_binary_stl(bytes) ? parse_binary_stl(bytes, name) : parse_ascii_stl(bytes, name)

"Read a binary or ASCII STL from `path`."
read_stl(path::AbstractString; name::AbstractString=splitext(basename(path))[1]) =
  read_stl(read(path); name=name)

# --- 3MF reader --------------------------------------------------------------

const UNIT_TO_MM = Dict{String,Float64}(
  "millimeter" => 1.0,
  "centimeter" => 10.0,
  "meter" => 1000.0,
  "inch" => 25.4,
  "foot" => 304.8,
  "micron" => 0.001,
)

const IDENTITY_TRANSFORM = (1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0)

local_name_eq(name::AbstractString, lname::AbstractString) = begin
  name == lname && return true
  n, m = ncodeunits(name), ncodeunits(lname)
  (n > m && codeunit(name, n - m) == UInt8(':')) || return false
  endswith(name, lname)
end

local_name(name::AbstractString) = begin
  k = findlast(':', name)
  k === nothing ? String(name) : String(name[nextind(name, k):end])
end

child_elements(el::Xml.Element, lname::AbstractString) =
  Xml.Element[c for c in el.children if c isa Xml.Element && local_name_eq(c.name, lname)]

first_child(el::Xml.Element, lname::AbstractString) = begin
  for c in el.children
    c isa Xml.Element && local_name_eq(c.name, lname) && return c
  end
  nothing
end

attr_local(el::Xml.Element, lname::AbstractString, default::AbstractString="") = begin
  haskey(el.attrs, lname) && return el.attrs[lname]
  for (k, v) in el.attrs
    local_name_eq(k, lname) && return v
  end
  String(default)
end

"Parse a 3MF `#RRGGBB` or `#RRGGBBAA` color string into RGBA `Float32`."
parse_3mf_color(s::AbstractString) = begin
  t = strip(s)
  startswith(t, '#') && (t = t[2:end])
  (length(t) == 6 || length(t) == 8) || return nothing
  r = tryparse(UInt8, t[1:2], base=16)
  g = tryparse(UInt8, t[3:4], base=16)
  b = tryparse(UInt8, t[5:6], base=16)
  a = length(t) == 8 ? tryparse(UInt8, t[7:8], base=16) : 0xff
  (r === nothing || g === nothing || b === nothing || a === nothing) && return nothing
  (Float32(r) / 255f0, Float32(g) / 255f0, Float32(b) / 255f0, Float32(a) / 255f0)
end

"Parse a 3MF 12-number row-major 4x3 affine transform string."
parse_3mf_transform(s::AbstractString) = begin
  isempty(strip(s)) && return IDENTITY_TRANSFORM
  parts = split(strip(s))
  length(parts) == 12 || return IDENTITY_TRANSFORM
  vals = ntuple(i -> something(tryparse(Float64, parts[i]), i in (1, 5, 9) ? 1.0 : 0.0), 12)
  vals
end

scale_transform(s::Float64) = (s, 0.0, 0.0, 0.0, s, 0.0, 0.0, 0.0, s, 0.0, 0.0, 0.0)

"Compose transforms: apply `a` (inner) first, then `b` (outer)."
compose_transform(a::NTuple{12,Float64}, b::NTuple{12,Float64}) = (
  a[1]*b[1] + a[2]*b[4] + a[3]*b[7],
  a[1]*b[2] + a[2]*b[5] + a[3]*b[8],
  a[1]*b[3] + a[2]*b[6] + a[3]*b[9],
  a[4]*b[1] + a[5]*b[4] + a[6]*b[7],
  a[4]*b[2] + a[5]*b[5] + a[6]*b[8],
  a[4]*b[3] + a[5]*b[6] + a[6]*b[9],
  a[7]*b[1] + a[8]*b[4] + a[9]*b[7],
  a[7]*b[2] + a[8]*b[5] + a[9]*b[8],
  a[7]*b[3] + a[8]*b[6] + a[9]*b[9],
  a[10]*b[1] + a[11]*b[4] + a[12]*b[7] + b[10],
  a[10]*b[2] + a[11]*b[5] + a[12]*b[8] + b[11],
  a[10]*b[3] + a[11]*b[6] + a[12]*b[9] + b[12],
)

apply_transform(t::NTuple{12,Float64}, p::Vec3) = clean_vec(
  t[1]*p[1] + t[4]*p[2] + t[7]*p[3] + t[10],
  t[2]*p[1] + t[5]*p[2] + t[8]*p[3] + t[11],
  t[3]*p[1] + t[6]*p[2] + t[9]*p[3] + t[12],
)

transform_det(t::NTuple{12,Float64}) =
  t[1] * (t[5]*t[9] - t[6]*t[8]) -
  t[2] * (t[4]*t[9] - t[6]*t[7]) +
  t[3] * (t[4]*t[8] - t[5]*t[7])

struct ModelComponent
  path::String
  objectid::String
  transform::NTuple{12,Float64}
end

struct ModelObject
  id::String
  name::String
  pid::String
  pindex::Int
  vertices::Vector{Vec3}
  triangles::Vector{Tuple{Int,Int,Int,String,Int}}
  components::Vector{ModelComponent}
end

struct ModelPart
  unit_scale::Float64
  palettes::Dict{String,Vector{NTuple{4,Float32}}}
  objects::Dict{String,ModelObject}
  object_order::Vector{String}
  build_items::Vector{ModelComponent}
end

mutable struct MeshBucket
  name::String
  color::NTuple{4,Float32}
  points::Vector{Vec3}
  index::Dict{Vec3,Int}
  triangles::Vector{NTuple{3,Int}}
  normals::Vector{Vec3}
end

resolve_palette_color(palettes::Dict{String,Vector{NTuple{4,Float32}}}, pid::String,
                      pindex::Int, fallback::NTuple{4,Float32}) = begin
  isempty(pid) && return fallback
  pal = get(palettes, pid, nothing)
  pal === nothing && return fallback
  idx = pindex + 1
  1 <= idx <= length(pal) ? pal[idx] : fallback
end

resolve_color(part::ModelPart, root_part::ModelPart, pid::String, pindex::Int, fallback::NTuple{4,Float32}) = begin
  isempty(pid) && return fallback
  c = resolve_palette_color(part.palettes, pid, pindex, fallback)
  haskey(part.palettes, pid) && return c
  resolve_palette_color(root_part.palettes, pid, pindex, fallback)
end

normalize_zip_path(p::AbstractString) = lowercase(lstrip(replace(String(p), '\\' => '/'), '/'))

find_zip_entry(z::Zips.Zip, target::AbstractString) = begin
  want = normalize_zip_path(target)
  for en in z.entries
    !Zips.isfolder(en) && normalize_zip_path(en.name) == want && return en
  end
  nothing
end

"Locate the primary `.model` entry inside a 3MF zip archive."
find_primary_model(z::Zips.Zip) = begin
  direct = find_zip_entry(z, "3D/3dmodel.model")
  direct !== nothing && return direct
  rels = find_zip_entry(z, "_rels/.rels")
  if rels !== nothing
    root = Xml.parse_xml(String(Zips.bytes(z.path, rels)))
    rel_el = first_child(root, "Relationships")
    if rel_el !== nothing
      for r in child_elements(rel_el, "Relationship")
        rtype = lowercase(attr_local(r, "Type"))
        if occursin("3dmodel", rtype)
          target = attr_local(r, "Target")
          found = find_zip_entry(z, target)
          found !== nothing && return found
        end
      end
    end
  end
  for en in z.entries
    !Zips.isfolder(en) && endswith(lowercase(en.name), ".model") && return en
  end
  nothing
end

parse_model_part(xml_text::String) = begin
  root = Xml.parse_xml(xml_text)
  model = first_child(root, "model")
  model === nothing && return ModelPart(1.0, Dict(), Dict(), String[], ModelComponent[])
  unit_name = lowercase(strip(attr_local(model, "unit", "millimeter")))
  unit_scale = get(UNIT_TO_MM, unit_name, 1.0)
  palettes = Dict{String,Vector{NTuple{4,Float32}}}()
  objects = Dict{String,ModelObject}()
  object_order = String[]

  res = first_child(model, "resources")
  if res !== nothing
    for el in res.children
      el isa Xml.Element || continue
      tag = local_name(el.name)
      if tag == "basematerials"
        id = attr_local(el, "id")
        cols = NTuple{4,Float32}[]
        for base in child_elements(el, "base")
          c = parse_3mf_color(attr_local(base, "displaycolor"))
          push!(cols, c === nothing ? DEFAULT_SCAD_COLOR : c)
        end
        isempty(id) || (palettes[id] = cols)
      elseif tag == "colorgroup"
        id = attr_local(el, "id")
        cols = NTuple{4,Float32}[]
        for col in child_elements(el, "color")
          c = parse_3mf_color(attr_local(col, "color"))
          push!(cols, c === nothing ? DEFAULT_SCAD_COLOR : c)
        end
        isempty(id) || (palettes[id] = cols)
      elseif tag == "object"
        id = attr_local(el, "id")
        isempty(id) && continue
        name = attr_local(el, "name")
        pid = attr_local(el, "pid")
        pindex = something(tryparse(Int, attr_local(el, "pindex", "0")), 0)
        verts = Vec3[]
        tris = Tuple{Int,Int,Int,String,Int}[]
        comps = ModelComponent[]

        mesh_el = first_child(el, "mesh")
        if mesh_el !== nothing
          verts_el = first_child(mesh_el, "vertices")
          if verts_el !== nothing
            for v in child_elements(verts_el, "vertex")
              x = tryparse(Float64, attr_local(v, "x"))
              y = tryparse(Float64, attr_local(v, "y"))
              z = tryparse(Float64, attr_local(v, "z"))
              if x !== nothing && y !== nothing && z !== nothing
                push!(verts, clean_vec(x, y, z))
              end
            end
          end
          tris_el = first_child(mesh_el, "triangles")
          if tris_el !== nothing
            nv = length(verts)
            for t in child_elements(tris_el, "triangle")
              v1 = tryparse(Int, attr_local(t, "v1"))
              v2 = tryparse(Int, attr_local(t, "v2"))
              v3 = tryparse(Int, attr_local(t, "v3"))
              (v1 === nothing || v2 === nothing || v3 === nothing) && continue
              i1, i2, i3 = v1 + 1, v2 + 1, v3 + 1
              (1 <= i1 <= nv && 1 <= i2 <= nv && 1 <= i3 <= nv) || continue
              tpid = attr_local(t, "pid")
              tp1_str = attr_local(t, "p1")
              tp1 = isempty(tp1_str) ? -1 : something(tryparse(Int, tp1_str), -1)
              push!(tris, (i1, i2, i3, tpid, tp1))
            end
          end
        end

        comps_el = first_child(el, "components")
        if comps_el !== nothing
          for c in child_elements(comps_el, "component")
            oid = attr_local(c, "objectid")
            isempty(oid) && continue
            cpath = attr_local(c, "path")
            tf = parse_3mf_transform(attr_local(c, "transform"))
            push!(comps, ModelComponent(cpath, oid, tf))
          end
        end

        objects[id] = ModelObject(id, name, pid, pindex, verts, tris, comps)
        push!(object_order, id)
      end
    end
  end

  build_items = ModelComponent[]
  build_el = first_child(model, "build")
  if build_el !== nothing
    for item in child_elements(build_el, "item")
      oid = attr_local(item, "objectid")
      isempty(oid) && continue
      ipath = attr_local(item, "path")
      tf = parse_3mf_transform(attr_local(item, "transform"))
      push!(build_items, ModelComponent(ipath, oid, tf))
    end
  end

  ModelPart(unit_scale, palettes, objects, object_order, build_items)
end

"Read a 3MF archive from `path`, grouping triangles by `(object_name, color)`."
read_3mf(path::AbstractString) = begin
  z = Zips.contents(path)
  primary_en = find_primary_model(z)
  primary_en === nothing && return ScadMesh[]
  primary_key = normalize_zip_path(primary_en.name)
  parts = Dict{String,ModelPart}()
  load_part(entry_path::String) = begin
    key = normalize_zip_path(entry_path)
    haskey(parts, key) && return parts[key]
    en = find_zip_entry(z, key)
    en === nothing && return nothing
    parts[key] = parse_model_part(String(Zips.bytes(z.path, en)))
  end

  root_part = load_part(primary_key)
  root_part === nothing && return ScadMesh[]

  buckets = Dict{Tuple{String,NTuple{4,Float32}},MeshBucket}()
  bucket_order = Tuple{String,NTuple{4,Float32}}[]
  get_bucket(name::String, color::NTuple{4,Float32}) = begin
    key = (name, color)
    get!(buckets, key) do
      push!(bucket_order, key)
      MeshBucket(name, color, Vec3[], Dict{Vec3,Int}(), NTuple{3,Int}[], Vec3[])
    end
  end

  emit_object(part_key::String, obj_id::String, xform::NTuple{12,Float64},
              parent_name::String, parent_color::NTuple{4,Float32},
              visited::Set{Tuple{String,String}}) = begin
    visit_key = (part_key, obj_id)
    visit_key in visited && return
    part = load_part(part_key)
    part === nothing && return
    obj = get(part.objects, obj_id, nothing)
    obj === nothing && return

    push!(visited, visit_key)
    obj_name = isempty(obj.name) ? parent_name : obj.name
    obj_color = resolve_color(part, root_part, obj.pid, obj.pindex, parent_color)

    if !isempty(obj.triangles)
      flip = transform_det(xform) < 0.0
      transformed = Vec3[apply_transform(xform, p) for p in obj.vertices]
      for (i1, i2, i3, tpid, tp1) in obj.triangles
        tri_color = if !isempty(tpid)
          resolve_color(part, root_part, tpid, tp1 >= 0 ? tp1 : 0, obj_color)
        elseif tp1 >= 0
          resolve_color(part, root_part, obj.pid, tp1, obj_color)
        else
          obj_color
        end
        v1 = transformed[i1]
        v2, v3 = flip ? (transformed[i3], transformed[i2]) : (transformed[i2], transformed[i3])
        b = get_bucket(obj_name, tri_color)
        p1 = intern_point!(b.points, b.index, v1)
        p2 = intern_point!(b.points, b.index, v2)
        p3 = intern_point!(b.points, b.index, v3)
        push!(b.triangles, (p1, p2, p3))
        push!(b.normals, face_normal(v1, v2, v3))
      end
    end

    for comp in obj.components
      target_part = isempty(comp.path) ? part_key : normalize_zip_path(comp.path)
      next_xform = compose_transform(comp.transform, xform)
      emit_object(target_part, comp.objectid, next_xform, obj_name, obj_color, visited)
    end
    delete!(visited, visit_key)
  end

  root_scale = scale_transform(root_part.unit_scale)
  visited = Set{Tuple{String,String}}()
  if !isempty(root_part.build_items)
    for item in root_part.build_items
      target_part = isempty(item.path) ? primary_key : normalize_zip_path(item.path)
      xform = compose_transform(item.transform, root_scale)
      emit_object(target_part, item.objectid, xform, "", DEFAULT_SCAD_COLOR, visited)
    end
  else
    for oid in root_part.object_order
      obj = root_part.objects[oid]
      isempty(obj.triangles) && continue
      emit_object(primary_key, oid, root_scale, "", DEFAULT_SCAD_COLOR, visited)
    end
  end

  ScadMesh[make_mesh(buckets[k].name, buckets[k].points, buckets[k].triangles,
                     buckets[k].normals, buckets[k].color) for k in bucket_order]
end

"Read a 3MF archive from raw bytes."
read_3mf(bytes::Vector{UInt8}) = begin
  tmp, io = mktemp()
  try
    write(io, bytes)
    close(io)
    return read_3mf(tmp)
  finally
    isopen(io) && close(io)
    rm(tmp; force=true)
  end
end

"Read a `.stl` or `.3mf` mesh file, dispatching by extension."
read_mesh(path::AbstractString) = begin
  ext = lowercase(splitext(path)[2])
  ext == ".3mf" && return read_3mf(path)
  ext == ".stl" && return read_stl(path)
  error("Unsupported mesh format: $ext (expected .stl or .3mf)")
end

# --- Mesh statistics & manifold check ---------------------------------------

const QPt = NTuple{3,Int64}

"Accumulate directed half-edge counts of `m` into `edges`, skipping degenerate triangles."
accumulate_half_edges!(edges::Dict{NTuple{2,QPt},NTuple{2,Int}}, m::ScadMesh) = begin
  pts = m.points
  qpts = QPt[quantize(p) for p in pts]
  @inbounds for (i1, i2, i3) in m.triangles
    qa, qb, qc = qpts[i1], qpts[i2], qpts[i3]
    (qa == qb || qb == qc || qc == qa) && continue
    v1, v2, v3 = pts[i1], pts[i2], pts[i3]
    len(cross(v2 .- v1, v3 .- v1)) < 1e-18 && continue
    for (a, b) in ((qa, qb), (qb, qc), (qc, qa))
      if a < b
        c = get(edges, (a, b), (0, 0))
        edges[(a, b)] = (c[1] + 1, c[2])
      else
        c = get(edges, (b, a), (0, 0))
        edges[(b, a)] = (c[1], c[2] + 1)
      end
    end
  end
  edges
end

"Count `(boundary_edges, nonmanifold_edges)` from a half-edge table."
classify_edges(edges::Dict{NTuple{2,QPt},NTuple{2,Int}}) = begin
  boundary = 0
  nonmanifold = 0
  for (_, (fwd, rev)) in edges
    if fwd == 1 && rev == 1
      continue
    elseif fwd + rev == 1
      boundary += 1
    else
      nonmanifold += 1
    end
  end
  boundary, nonmanifold
end

"Compute bounding box, triangle count, volume in cm³, and watertight/manifold diagnostics."
mesh_stats(meshes::AbstractVector{ScadMesh}) = begin
  total_tris = sum(m -> length(m.triangles), meshes; init=0)
  total_tris == 0 && return ScadStats(manifold=true)

  lo = (Inf, Inf, Inf)
  hi = (-Inf, -Inf, -Inf)
  signed_vol_mm3 = 0.0
  boundary = 0
  nonmanifold = 0

  for m in meshes
    isempty(m.triangles) && continue
    if !isempty(m.points)
      mlo, mhi = bounds_of(m.points)
      lo = min.(lo, mlo)
      hi = max.(hi, mhi)
    end
    pts = m.points
    @inbounds for (i1, i2, i3) in m.triangles
      signed_vol_mm3 += dot(pts[i1], cross(pts[i2], pts[i3])) / 6.0
    end
    edges = Dict{NTuple{2,QPt},NTuple{2,Int}}()
    sizehint!(edges, max(16, (3 * length(m.triangles)) ÷ 2))
    accumulate_half_edges!(edges, m)
    b, nm = classify_edges(edges)
    boundary += b
    nonmanifold += nm
  end

  # Handle a single watertight solid whose faces were split across color buckets
  if length(meshes) > 1 && boundary > 0
    combined = Dict{NTuple{2,QPt},NTuple{2,Int}}()
    sizehint!(combined, max(16, (3 * total_tris) ÷ 2))
    for m in meshes
      isempty(m.triangles) && continue
      accumulate_half_edges!(combined, m)
    end
    cb, cnm = classify_edges(combined)
    if cb + cnm < boundary + nonmanifold
      boundary, nonmanifold = cb, cnm
    end
  end

  sz = hi .- lo
  vol_cm3 = abs(signed_vol_mm3) / 1000.0
  is_manifold = total_tris > 0 && boundary == 0 && nonmanifold == 0
  ScadStats(low=lo, high=hi, size=sz, triangles=total_tris, volume_cm3=vol_cm3,
            manifold=is_manifold, boundary_edges=boundary, nonmanifold_edges=nonmanifold)
end

# --- cad/gl.jl buffer builders -----------------------------------------------

"Build a flat `Float32` vertex buffer (`x, y, z, nx, ny, nz, 1.0f0` per corner) for `GL.Solid`."
solid_data(m::ScadMesh) = begin
  nt = length(m.triangles)
  out = Vector{Float32}(undef, 21 * nt)
  nt == 0 && return out
  pts = m.points
  norms = m.normals
  nn = length(norms)
  per_corner = nn == 3 * nt
  per_tri = nn == nt
  idx = 1
  @inbounds for i in 1:nt
    i1, i2, i3 = m.triangles[i]
    p1, p2, p3 = pts[i1], pts[i2], pts[i3]
    fn = per_tri ? norms[i] : per_corner ? (0.0, 0.0, 0.0) : face_normal(p1, p2, p3)
    for (k, p) in enumerate((p1, p2, p3))
      n = per_corner ? norms[3i - 3 + k] : fn
      out[idx]     = Float32(p[1])
      out[idx + 1] = Float32(p[2])
      out[idx + 2] = Float32(p[3])
      out[idx + 3] = Float32(n[1])
      out[idx + 4] = Float32(n[2])
      out[idx + 5] = Float32(n[3])
      out[idx + 6] = 1.0f0
      idx += 7
    end
  end
  out
end

"Push a 3D line segment (`x1, y1, z1, x2, y2, z2`) into a `GL.Lines` buffer."
push_segment!(buf::Vector{Float32}, a::Vec3, b::Vec3) =
  push!(buf, Float32(a[1]), Float32(a[2]), Float32(a[3]),
        Float32(b[1]), Float32(b[2]), Float32(b[3]))

"Build `GL.Lines` segment data for boundary edges and crease edges sharper than `angle_deg`."
edge_lines(m::ScadMesh; angle_deg::Float64=25.0) = begin
  nt = length(m.triangles)
  nt == 0 && return Float32[]
  thresh = cosd(angle_deg)
  pts = m.points
  qpts = QPt[quantize(p) for p in pts]
  # Map undirected edge -> (p1, p2, first_normal, count, sharp)
  edges = Dict{NTuple{2,QPt},Tuple{Vec3,Vec3,Vec3,Int,Bool}}()
  sizehint!(edges, max(16, (3 * nt) ÷ 2))
  @inbounds for i in 1:nt
    i1, i2, i3 = m.triangles[i]
    n = triangle_normal(m, i)
    for (u, v) in ((i1, i2), (i2, i3), (i3, i1))
      qa, qb = qpts[u], qpts[v]
      qa == qb && continue
      key = qa < qb ? (qa, qb) : (qb, qa)
      cur = get(edges, key, nothing)
      if cur === nothing
        edges[key] = (pts[u], pts[v], n, 1, false)
      elseif cur[4] == 1
        edges[key] = (cur[1], cur[2], cur[3], 2, dot(cur[3], n) < thresh)
      else
        edges[key] = (cur[1], cur[2], cur[3], cur[4] + 1, true)
      end
    end
  end
  out = Float32[]
  for (_, (p1, p2, _, cnt, sharp)) in edges
    (cnt == 1 || sharp) && push_segment!(out, p1, p2)
  end
  out
end

"Build `GL.Lines` segment data for all deduplicated triangle edges."
wireframe_lines(m::ScadMesh) = begin
  nt = length(m.triangles)
  nt == 0 && return Float32[]
  pts = m.points
  qpts = QPt[quantize(p) for p in pts]
  seen = Set{NTuple{2,QPt}}()
  sizehint!(seen, max(16, (3 * nt) ÷ 2))
  out = Float32[]
  sizehint!(out, 9 * nt)
  @inbounds for (i1, i2, i3) in m.triangles
    for (u, v) in ((i1, i2), (i2, i3), (i3, i1))
      qa, qb = qpts[u], qpts[v]
      qa == qb && continue
      key = qa < qb ? (qa, qb) : (qb, qa)
      if !(key in seen)
        push!(seen, key)
        push_segment!(out, pts[u], pts[v])
      end
    end
  end
  out
end

"""
Build Z = 0 build-plate grid lines and XYZ axis lines for `GL.Lines`.
Returns `(minor, major, x, y, z)` where each field is a `Vector{Float32}` of 6-float segments.
"""
build_plate_grid(; half_extent::Float64=100.0, minor::Float64=10.0, major::Float64=50.0) = begin
  H = Float32(half_extent)
  minor_buf = Float32[]
  major_buf = Float32[]
  if half_extent > 0 && minor > 0
    n = floor(Int, half_extent / minor)
    tol = 1e-6 * max(1.0, major)
    for i in -n:n
      i == 0 && continue
      coord = i * minor
      c = Float32(coord)
      is_maj = major > 0 && abs(coord - round(coord / major) * major) <= tol
      buf = is_maj ? major_buf : minor_buf
      # Line parallel to Y (at X = c) and line parallel to X (at Y = c) on Z = 0
      push!(buf, c, -H, 0.0f0, c, H, 0.0f0)
      push!(buf, -H, c, 0.0f0, H, c, 0.0f0)
    end
    # Negative X and Y half-axes in major grid so they don't overlap positive axis lines
    push!(major_buf, -H, 0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0)
    push!(major_buf, 0.0f0, -H, 0.0f0, 0.0f0, 0.0f0, 0.0f0)
  end
  x = Float32[0.0f0, 0.0f0, 0.0f0, H, 0.0f0, 0.0f0]
  y = Float32[0.0f0, 0.0f0, 0.0f0, 0.0f0, H, 0.0f0]
  z = Float32[0.0f0, 0.0f0, 0.0f0, 0.0f0, 0.0f0, H]
  (minor=minor_buf, major=major_buf, x=x, y=y, z=z)
end
