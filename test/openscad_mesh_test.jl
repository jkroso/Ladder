# Tests for openscad/mesh.jl: STL & 3MF readers, mesh statistics, and cad/gl.jl buffer builders.
# Run with `julia -O0 --project=. test/openscad_mesh_test.jl`.

@use Test: @test, @testset, @test_throws
@use "../openscad/mesh" => M
@use "../cad/scene" Vec3 dot cross len
@use "../cad/gl" => GL

# --- Test geometry helpers ---------------------------------------------------

"12 outward-facing (CCW) triangles of an axis-aligned box from `lo` to `hi`"
box_triangles(lo::Vec3=(0.0, 0.0, 0.0), hi::Vec3=(10.0, 10.0, 10.0)) = begin
  x0, y0, z0 = lo
  x1, y1, z1 = hi
  c = Vec3[
    (x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
    (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1),
  ]
  tris = NTuple{3,Int}[
    (1, 3, 2), (1, 4, 3), # -Z
    (5, 6, 7), (5, 7, 8), # +Z
    (1, 2, 6), (1, 6, 5), # -Y
    (2, 3, 7), (2, 7, 6), # +X
    (3, 4, 8), (3, 8, 7), # +Y
    (4, 1, 5), (4, 5, 8), # -X
  ]
  c, tris
end

"Encode triangles as a binary STL byte vector"
make_binary_stl(pts::Vector{Vec3}, tris::Vector{NTuple{3,Int}};
                header::AbstractString="Binary STL test",
                normals::Union{Nothing,Vector{Vec3}}=nothing) = begin
  io = IOBuffer()
  hdr = zeros(UInt8, 80)
  hbytes = codeunits(String(header))
  copyto!(hdr, 1, hbytes, 1, min(80, length(hbytes)))
  write(io, hdr)
  write(io, htol(UInt32(length(tris))))
  for (i, (a, b, c)) in enumerate(tris)
    v1, v2, v3 = pts[a], pts[b], pts[c]
    n = normals === nothing ? cross(v2 .- v1, v3 .- v1) : normals[i]
    ln = len(n)
    if normals === nothing && ln > 0
      n = n ./ ln
    end
    for v in (n, v1, v2, v3), x in v
      write(io, htol(Float32(x)))
    end
    write(io, htol(UInt16(0)))
  end
  take!(io)
end

"Encode triangles as an ASCII STL string"
make_ascii_stl(pts::Vector{Vec3}, tris::Vector{NTuple{3,Int}}; name::AbstractString="box", crlf::Bool=false) = begin
  nl = crlf ? "\r\n" : "\n"
  io = IOBuffer()
  print(io, "solid ", name, nl)
  for (a, b, c) in tris
    v1, v2, v3 = pts[a], pts[b], pts[c]
    n = cross(v2 .- v1, v3 .- v1)
    ln = len(n)
    n = ln > 0 ? n ./ ln : (0.0, 0.0, 0.0)
    print(io, "  facet normal $(n[1]) $(n[2]) $(n[3])", nl)
    print(io, "    outer loop", nl)
    print(io, "      vertex $(v1[1]) $(v1[2]) $(v1[3])", nl)
    print(io, "      vertex $(v2[1]) $(v2[2]) $(v2[3])", nl)
    print(io, "      vertex $(v3[1]) $(v3[2]) $(v3[3])", nl)
    print(io, "    endloop", nl)
    print(io, "  endfacet", nl)
  end
  print(io, "endsolid ", name, nl)
  String(take!(io))
end

"Build a real .3mf zip archive in `dir` containing the given relative `path => content` pairs"
make_3mf(dir::AbstractString, filename::AbstractString, files::Vector{Pair{String,String}}) = begin
  stage = mktempdir(dir)
  relpaths = String[]
  for (rel, body) in files
    full = joinpath(stage, split(rel, '/')...)
    mkpath(dirname(full))
    write(full, body)
    push!(relpaths, rel)
  end
  out = joinpath(dir, filename)
  cd(() -> run(pipeline(`zip -q $out $relpaths`, stdout=devnull, stderr=devnull)), stage)
  out
end

"XML snippet for a box mesh object with optional attributes and per-triangle attributes"
box_mesh_xml(lo::Vec3=(0.0, 0.0, 0.0), hi::Vec3=(10.0, 10.0, 10.0); tri_attrs=i -> "") = begin
  pts, tris = box_triangles(lo, hi)
  io = IOBuffer()
  print(io, "<mesh><vertices>")
  for (x, y, z) in pts
    print(io, "<vertex x=\"$x\" y=\"$y\" z=\"$z\"/>")
  end
  print(io, "</vertices><triangles>")
  for (i, (a, b, c)) in enumerate(tris)
    extra = tri_attrs(i)
    print(io, "<triangle v1=\"$(a-1)\" v2=\"$(b-1)\" v3=\"$(c-1)\"", isempty(extra) ? "" : " " * extra, "/>")
  end
  print(io, "</triangles></mesh>")
  String(take!(io))
end

const TMPDIR = mktempdir()

# --- Tests -------------------------------------------------------------------

@testset "constants and defaults" begin
  @test M.DEFAULT_SCAD_COLOR === (0.9765f0, 0.8431f0, 0.1725f0, 1.0f0)
  m = M.ScadMesh()
  @test m.name == ""
  @test isempty(m.points) && isempty(m.triangles) && isempty(m.normals)
  @test m.color === M.DEFAULT_SCAD_COLOR
  @test m.low == (0.0, 0.0, 0.0) && m.high == (0.0, 0.0, 0.0)
  s = M.ScadStats()
  @test s.triangles == 0 && s.volume_cm3 == 0.0 && s.manifold
  @test s.boundary_edges == 0 && s.nonmanifold_edges == 0
end

@testset "binary STL" begin
  pts, tris = box_triangles()
  raw = make_binary_stl(pts, tris)
  meshes = M.read_stl(raw; name="cube")
  @test length(meshes) == 1
  m = meshes[1]
  @test m.name == "cube"
  @test length(m.points) == 8
  @test length(m.triangles) == 12
  @test length(m.normals) == 12
  @test all(n -> isapprox(len(n), 1.0; atol=1e-6), m.normals)
  @test m.color === M.DEFAULT_SCAD_COLOR
  @test m.low == (0.0, 0.0, 0.0)
  @test m.high == (10.0, 10.0, 10.0)

  # Binary STL whose 80-byte header starts with "solid" must still parse as binary
  tricky = make_binary_stl(pts, tris; header="solid looks_like_ascii_but_is_binary")
  tricky_meshes = M.read_stl(tricky)
  @test length(tricky_meshes) == 1
  @test length(tricky_meshes[1].triangles) == 12
  @test tricky_meshes[1].high == (10.0, 10.0, 10.0)

  # Binary STL with 0 triangles
  empty_bin = make_binary_stl(Vec3[], NTuple{3,Int}[]; header="solid empty_bin")
  @test isempty(M.read_stl(empty_bin))

  # Normal fallback: zero stored normal computes from vertices; degenerate falls back to stored or (0,0,1)
  deg_pts = Vec3[(0.0, 0.0, 0.0), (1.0, 0.0, 0.0), (0.0, 1.0, 0.0)]
  deg_tris = NTuple{3,Int}[(1, 2, 3), (1, 1, 1), (2, 2, 2)]
  stored = Vec3[(0.0, 0.0, 0.0), (0.0, 2.0, 0.0), (0.0, 0.0, 0.0)]
  deg_bin = make_binary_stl(deg_pts, deg_tris; normals=stored)
  dm = only(M.read_stl(deg_bin))
  @test dm.normals[1] == (0.0, 0.0, 1.0)
  @test dm.normals[2] == (0.0, 1.0, 0.0)
  @test dm.normals[3] == (0.0, 0.0, 1.0)

  # File path reader
  p = joinpath(TMPDIR, "part_bin.stl")
  write(p, raw)
  fm = M.read_stl(p)
  @test length(fm) == 1
  @test fm[1].name == "part_bin"
  @test length(fm[1].triangles) == 12
end

@testset "ASCII STL" begin
  pts, tris = box_triangles((-5.0, -5.0, 0.0), (5.0, 5.0, 10.0))
  txt = make_ascii_stl(pts, tris; name="my_block", crlf=true)
  meshes = M.read_stl(Vector{UInt8}(codeunits(txt)))
  @test length(meshes) == 1
  m = meshes[1]
  @test m.name == "my_block"
  @test length(m.points) == 8
  @test length(m.triangles) == 12
  @test length(m.normals) == 12
  @test m.low == (-5.0, -5.0, 0.0)
  @test m.high == (5.0, 5.0, 10.0)

  # Scientific notation and -0.0 normalization
  sci = """
  solid sci_tri
    facet normal 0 0 0
      outer loop
        vertex -0.0 0.0 0.0
        vertex 1.0e+1 0.0 0.0
        vertex 0.0 1.0e1 0.0
      endloop
    endfacet
    facet normal 0 0 0
      outer loop
        vertex 0.0 0.0 0.0
        vertex 0.0 10.0 0.0
        vertex -1.0e1 0.0 0.0
      endloop
    endfacet
  endsolid sci_tri
  """
  sm = only(M.read_stl(Vector{UInt8}(codeunits(sci))))
  @test length(sm.triangles) == 2
  @test length(sm.points) == 4  # (-0.0, 0.0, 0.0) merged with (0.0, 0.0, 0.0)
  @test sm.normals[1] == (0.0, 0.0, 1.0)

  # UTF-8 BOM on ASCII STL
  bom_bytes = vcat(UInt8[0xef, 0xbb, 0xbf], Vector{UInt8}(codeunits(txt)))
  bm = only(M.read_stl(bom_bytes))
  @test bm.name == "my_block"
  @test length(bm.triangles) == 12

  # Empty ASCII STL and empty bytes
  @test isempty(M.read_stl(Vector{UInt8}(codeunits("solid empty\nendsolid empty\n"))))
  @test isempty(M.read_stl(UInt8[]))

  # File path reader
  p = joinpath(TMPDIR, "part_ascii.stl")
  write(p, txt)
  @test length(only(M.read_stl(p)).triangles) == 12
end

@testset "3MF basematerials and colorgroup" begin
  model_xml = """
  <?xml version="1.0" encoding="UTF-8"?>
  <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
         xmlns:m="http://schemas.microsoft.com/3dmanufacturing/material/2015/02">
    <resources>
      <basematerials id="1">
        <base name="Red" displaycolor="#FF0000"/>
        <base name="GhostBlue" displaycolor="#0000FF80"/>
      </basematerials>
      <m:colorgroup id="2">
        <m:color color="#00FF00"/>
        <m:color color="#FF8000CC"/>
      </m:colorgroup>
      <object id="10" name="red_box" pid="1" pindex="0">
        $(box_mesh_xml((0.0, 0.0, 0.0), (10.0, 10.0, 10.0)))
      </object>
      <object id="11" name="mixed_box" pid="1" pindex="1">
        $(box_mesh_xml((20.0, 0.0, 0.0), (30.0, 10.0, 10.0);
                       tri_attrs = i -> i <= 2 ? "pid=\"2\" p1=\"0\"" : i <= 4 ? "pid=\"2\" p1=\"1\"" : ""))
      </object>
    </resources>
    <build>
      <item objectid="10"/>
      <item objectid="11"/>
    </build>
  </model>
  """
  path = make_3mf(TMPDIR, "colors.3mf", ["3D/3dmodel.model" => model_xml])
  meshes = M.read_3mf(path)
  @test length(meshes) == 4  # red_box + 3 color groups on mixed_box

  red = only(filter(m -> m.name == "red_box", meshes))
  @test red.color == (1.0f0, 0.0f0, 0.0f0, 1.0f0)
  @test length(red.triangles) == 12

  mixed = filter(m -> m.name == "mixed_box", meshes)
  @test length(mixed) == 3
  @test sum(m -> length(m.triangles), mixed) == 12
  green = only(filter(m -> m.color == (0.0f0, 1.0f0, 0.0f0, 1.0f0), mixed))
  @test length(green.triangles) == 2
  orange = only(filter(m -> isapprox(m.color[1], 1.0f0) && isapprox(m.color[2], 128f0/255f0; atol=1e-4) && isapprox(m.color[4], 204f0/255f0; atol=1e-4), mixed))
  @test length(orange.triangles) == 2
  ghost = only(filter(m -> m.color[3] == 1.0f0 && isapprox(m.color[4], 128f0/255f0; atol=1e-4), mixed))
  @test length(ghost.triangles) == 8

  # Also works from raw bytes
  meshes_bytes = M.read_3mf(read(path))
  @test length(meshes_bytes) == 4
end

@testset "3MF transforms, components, mirror winding, units, and build fallback" begin
  # Nested components: inner translates +5 in X, outer scales 2x and translates +10 in Y
  # Point (x,y,z) -> inner (x+5, y, z) -> outer (2*(x+5), 2*y+10, 2*z)
  # Box [0,10]^3 -> [10,30] x [10,30] x [0,20]
  # Plus a mirrored build item: scale X by -1 -> [-15, -5] x [0, 10] x [0, 10]
  model_xml = """
  <?xml version="1.0" encoding="UTF-8"?>
  <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
    <resources>
      <object id="1" name="unit_cube">
        $(box_mesh_xml((0.0, 0.0, 0.0), (10.0, 10.0, 10.0)))
      </object>
      <object id="2" name="shifted">
        <components>
          <component objectid="1" transform="1 0 0 0 1 0 0 0 1 5 0 0"/>
        </components>
      </object>
      <object id="3" name="mirrored_holder">
        <components>
          <component objectid="1" transform="-1 0 0 0 1 0 0 0 1 0 0 0"/>
        </components>
      </object>
    </resources>
    <build>
      <item objectid="2" transform="2 0 0 0 2 0 0 0 2 0 10 0"/>
      <item objectid="3" transform="1 0 0 0 1 0 0 0 1 -5 0 0"/>
    </build>
  </model>
  """
  path = make_3mf(TMPDIR, "transforms.3mf", ["3D/3dmodel.model" => model_xml])
  meshes = M.read_3mf(path)
  # Both items resolve to object name "unit_cube" with default color -> combined into 1 mesh
  @test length(meshes) == 1
  m = meshes[1]
  @test m.low == (-15.0, 0.0, 0.0)
  @test m.high == (30.0, 30.0, 20.0)
  st = M.mesh_stats(meshes)
  # Scaled cube volume = 20*20*20 = 8000 mm^3 = 8 cm^3; mirrored cube volume = 1000 mm^3 = 1 cm^3
  # Because mirror flips triangle winding, signed volumes ADD (not cancel!) -> 9.0 cm^3
  @test isapprox(st.volume_cm3, 9.0; atol=1e-6)
  @test st.manifold

  # Verify mirrored cube alone has outward normals (positive signed volume)
  mirror_only_xml = """
  <?xml version="1.0" encoding="UTF-8"?>
  <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
    <resources>
      <object id="1" name="mirrored">
        $(box_mesh_xml((0.0, 0.0, 0.0), (10.0, 10.0, 10.0)))
      </object>
    </resources>
    <build>
      <item objectid="1" transform="-1 0 0 0 1 0 0 0 1 0 0 0"/>
    </build>
  </model>
  """
  mp = make_3mf(TMPDIR, "mirror.3mf", ["3D/3dmodel.model" => mirror_only_xml])
  mm = only(M.read_3mf(mp))
  signed_v = sum(dot(mm.points[t[1]], cross(mm.points[t[2]], mm.points[t[3]])) / 6.0 for t in mm.triangles)
  @test signed_v > 0
  @test isapprox(signed_v, 1000.0; atol=1e-6)

  # Unit scaling: inch -> mm (* 25.4) and missing <build> fallback + alternate .model path
  inch_xml = """
  <?xml version="1.0" encoding="UTF-8"?>
  <model unit="inch" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
    <resources>
      <object id="1" name="inch_cube">
        $(box_mesh_xml((0.0, 0.0, 0.0), (1.0, 1.0, 1.0)))
      </object>
    </resources>
  </model>
  """
  ip = make_3mf(TMPDIR, "inch.3mf", ["models/custom.model" => inch_xml])
  im = only(M.read_3mf(ip))
  @test isapprox(im.high[1], 25.4; atol=1e-6)
  @test isapprox(im.high[2], 25.4; atol=1e-6)
  @test isapprox(im.high[3], 25.4; atol=1e-6)

  # Non-commutative rotation + translation: inner translates (+10,0,0), outer rotates +90 deg around Z
  # Point (0,0,0) -> (10,0,0) -> (0,10,0); box [0,1]x[0,2]x[0,3] -> [10,11]x[0,2]x[0,3] -> [-2,0]x[10,11]x[0,3]
  rot_xml = """
  <?xml version="1.0" encoding="UTF-8"?>
  <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
    <resources>
      <object id="1" name="rect">
        $(box_mesh_xml((0.0, 0.0, 0.0), (1.0, 2.0, 3.0)))
      </object>
      <object id="2">
        <components>
          <component objectid="1" transform="1 0 0 0 1 0 0 0 1 10 0 0"/>
        </components>
      </object>
    </resources>
    <build>
      <item objectid="2" transform="0 1 0 -1 0 0 0 0 1 0 0 0"/>
    </build>
  </model>
  """
  rp = make_3mf(TMPDIR, "rot.3mf", ["3D/3dmodel.model" => rot_xml])
  rm = only(M.read_3mf(rp))
  @test rm.low == (-2.0, 10.0, 0.0)
  @test rm.high == (0.0, 11.0, 3.0)

  # External model part via p:path + triangle p1 inheriting object pid + _rels/.rels discovery
  ext_part_xml = """
  <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
    <resources>
      <object id="5" name="ext_cube" pid="1" pindex="0">
        $(box_mesh_xml((0.0, 0.0, 0.0), (10.0, 10.0, 10.0); tri_attrs = i -> i == 1 ? "p1=\"1\"" : ""))
      </object>
    </resources>
  </model>
  """
  root_ext_xml = """
  <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
         xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06">
    <resources>
      <basematerials id="1">
        <base name="Cyan" displaycolor="#00FFFF"/>
        <base name="Magenta" displaycolor="#FF00FF"/>
      </basematerials>
      <object id="10">
        <components>
          <component p:path="/3D/Objects/ext.model" objectid="5"/>
        </components>
      </object>
    </resources>
    <build><item objectid="10"/></build>
  </model>
  """
  rels_xml = """
  <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Target="/3D/main.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
  </Relationships>
  """
  ep = make_3mf(TMPDIR, "ext.3mf", [
    "_rels/.rels" => rels_xml,
    "3D/main.model" => root_ext_xml,
    "3D/Objects/ext.model" => ext_part_xml,
  ])
  em = M.read_3mf(ep)
  @test length(em) == 2
  @test any(m -> m.color == (0.0f0, 1.0f0, 1.0f0, 1.0f0) && length(m.triangles) == 11, em)
  @test any(m -> m.color == (1.0f0, 0.0f0, 1.0f0, 1.0f0) && length(m.triangles) == 1, em)
end

@testset "read_mesh dispatch" begin
  pts, tris = box_triangles()
  stl_path = joinpath(TMPDIR, "DISPATCH.STL")
  write(stl_path, make_binary_stl(pts, tris))
  @test length(M.read_mesh(stl_path)) == 1

  tmf_path = make_3mf(TMPDIR, "DISPATCH.3MF", [
    "3D/3dmodel.model" => """<model><resources><object id="1">$(box_mesh_xml())</object></resources><build><item objectid="1"/></build></model>"""
  ])
  @test length(M.read_mesh(tmf_path)) == 1

  @test_throws ErrorException M.read_mesh(joinpath(TMPDIR, "foo.obj"))
end

@testset "mesh_stats" begin
  # Empty
  es = M.mesh_stats(M.ScadMesh[])
  @test es.triangles == 0 && es.volume_cm3 == 0.0 && es.manifold
  @test es.boundary_edges == 0 && es.nonmanifold_edges == 0

  # Watertight 10x10x10 cube -> 1.0 cm^3
  pts, tris = box_triangles((0.0, 0.0, 0.0), (10.0, 10.0, 10.0))
  cube = only(M.read_stl(make_binary_stl(pts, tris)))
  st = M.mesh_stats([cube])
  @test st.low == (0.0, 0.0, 0.0)
  @test st.high == (10.0, 10.0, 10.0)
  @test st.size == (10.0, 10.0, 10.0)
  @test st.triangles == 12
  @test isapprox(st.volume_cm3, 1.0; atol=1e-6)
  @test st.manifold
  @test st.boundary_edges == 0 && st.nonmanifold_edges == 0

  # Open box (missing +Z face = 2 triangles removed -> 4 boundary edges)
  open_tris = [tris[1:2]; tris[5:12]]
  open_box = only(M.read_stl(make_binary_stl(pts, open_tris)))
  ost = M.mesh_stats([open_box])
  @test !ost.manifold
  @test ost.boundary_edges == 4
  @test ost.nonmanifold_edges == 0

  # Non-manifold: add a fin triangle attached to an interior edge of the cube
  fin_pts = [pts; (5.0, 5.0, 20.0)]
  fin_tris = [tris; (5, 6, 9)]
  fin_mesh = only(M.read_stl(make_binary_stl(fin_pts, fin_tris)))
  fst = M.mesh_stats([fin_mesh])
  @test !fst.manifold
  @test fst.nonmanifold_edges == 1
  @test fst.boundary_edges == 2

  # Same-orientation shared edge (fwd == 2, rev == 0) is non-manifold
  same_orient = M.ScadMesh(
    points=Vec3[(0, 0, 0), (10, 0, 0), (0, 10, 0), (0, -10, 0)],
    triangles=NTuple{3,Int}[(1, 2, 3), (1, 2, 4)],
  )
  sost = M.mesh_stats([same_orient])
  @test !sost.manifold
  @test sost.nonmanifold_edges == 1
  @test sost.boundary_edges == 4

  # Degenerate zero-area triangle ignored in manifold check
  deg_tris = [tris; (1, 1, 2)]
  deg_mesh = only(M.read_stl(make_binary_stl(pts, deg_tris)))
  dst = M.mesh_stats([deg_mesh])
  @test dst.manifold
  @test dst.boundary_edges == 0 && dst.nonmanifold_edges == 0

  # Multi-part 3MF assembly: two separate watertight cubes touching along an edge!
  pts2, tris2 = box_triangles((10.0, 10.0, 0.0), (20.0, 20.0, 10.0))
  cube2 = only(M.read_stl(make_binary_stl(pts2, tris2)))
  mst = M.mesh_stats([cube, cube2])
  @test mst.manifold
  @test mst.boundary_edges == 0 && mst.nonmanifold_edges == 0
  @test isapprox(mst.volume_cm3, 2.0; atol=1e-6)
  @test mst.size == (20.0, 20.0, 10.0)

  # Single closed cube split by color across faces into 2 ScadMeshes
  top_mesh = only(M.read_stl(make_binary_stl(pts, tris[3:4])))
  rest_mesh = only(M.read_stl(make_binary_stl(pts, [tris[1:2]; tris[5:12]])))
  split_st = M.mesh_stats([top_mesh, rest_mesh])
  @test split_st.manifold
  @test split_st.boundary_edges == 0 && split_st.nonmanifold_edges == 0
  @test isapprox(split_st.volume_cm3, 1.0; atol=1e-6)
end

@testset "GL buffer builders" begin
  pts, tris = box_triangles((0.0, 0.0, 0.0), (10.0, 10.0, 10.0))
  cube = only(M.read_stl(make_binary_stl(pts, tris)))

  # solid_data
  sd = M.solid_data(cube)
  @test sd isa Vector{Float32}
  @test length(sd) == 21 * length(cube.triangles)
  for k in 7:7:length(sd)
    @test sd[k] == 1.0f0
  end
  # Compatible with GL.Solid
  s = GL.Solid(:cube, sd, cube.color)
  @test s.colour === M.DEFAULT_SCAD_COLOR
  @test length(s.data) == 252

  # solid_data also supports empty normals (computed) and 3 normals/triangle
  tri_no_n = M.ScadMesh(points=Vec3[(0, 0, 0), (1, 0, 0), (0, 1, 0)], triangles=[(1, 2, 3)])
  sd_no_n = M.solid_data(tri_no_n)
  @test length(sd_no_n) == 21
  @test sd_no_n[4:6] == Float32[0, 0, 1]
  tri_3n = M.ScadMesh(points=Vec3[(0, 0, 0), (1, 0, 0), (0, 1, 0)], triangles=[(1, 2, 3)],
                      normals=Vec3[(1, 0, 0), (0, 1, 0), (0, 0, 1)])
  sd_3n = M.solid_data(tri_3n)
  @test sd_3n[4:6] == Float32[1, 0, 0]
  @test sd_3n[11:13] == Float32[0, 1, 0]
  @test sd_3n[18:20] == Float32[0, 0, 1]

  # edge_lines: 12 sharp 90-degree edges on a cube (6 face diagonals excluded)
  el = M.edge_lines(cube)
  @test el isa Vector{Float32}
  @test length(el) == 12 * 6
  # At angle_deg = 95.0, 90-degree edges are no longer sharper than threshold -> 0 segments
  @test isempty(M.edge_lines(cube; angle_deg=95.0))
  # Open single triangle -> 3 boundary edges
  tri_mesh = only(M.read_stl(make_binary_stl(Vec3[(0, 0, 0), (10, 0, 0), (0, 10, 0)], [(1, 2, 3)])))
  @test length(M.edge_lines(tri_mesh)) == 3 * 6

  # wireframe_lines: 18 unique edges on a cube (12 outer + 6 face diagonals)
  wl = M.wireframe_lines(cube)
  @test wl isa Vector{Float32}
  @test length(wl) == 18 * 6
  @test GL.Lines(:wire, wl, (0f0, 0f0, 0f0, 1f0), 1.0).data === wl

  # build_plate_grid
  g = M.build_plate_grid()
  @test g isa NamedTuple{(:minor,:major,:x,:y,:z), NTuple{5,Vector{Float32}}}
  for k in (:minor, :major, :x, :y, :z)
    @test length(g[k]) % 6 == 0
    @test !isempty(g[k])
  end
  # All minor and major grid lines lie in Z = 0
  for buf in (g.minor, g.major)
    for i in 1:6:length(buf)
      @test buf[i+2] == 0.0f0 && buf[i+5] == 0.0f0
    end
  end
  # Axis lines
  @test g.x == Float32[0, 0, 0, 100, 0, 0]
  @test g.y == Float32[0, 0, 0, 0, 100, 0]
  @test g.z == Float32[0, 0, 0, 0, 0, 100]
  # Custom extent/spacing
  g2 = M.build_plate_grid(; half_extent=40.0, minor=10.0, major=20.0)
  @test g2.x == Float32[0, 0, 0, 40, 0, 0]
  @test length(g2.major) > 0 && length(g2.minor) > 0
end
