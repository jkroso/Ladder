# Ladder's own ray tracer (cad/trace.jl): pictures of a red block, made on the Mac's graphics card.
# No window opens. Run with `julia -O0 --project=. test/trace_test.jl`.

@use Test: @test, @testset, @test_throws
@use "../cad/trace" Part Shot Quat NO_ZOOM orient frame angles turned lamp_turn more! advance! ready! aim! picture settle! pixels save close! camera kelvin material_finish
@use "../cad/metal" card program
@use "github.com/jkroso/UI.jl/Interface/Semantic/GLTF" Model Material Paint model
@use LinearAlgebra: dot
@use Base64: base64encode

const BARE = Paint(0, 0, 0)
stuff(colour; metal=0f0, rough=0.5f0, clear=0f0, glow=(0f0, 0f0, 0f0)) =
  Material(colour, metal, rough, glow, BARE, BARE, BARE, BARE, 1f0, BARE, 1f0, 0, (0f0, 0f0, 0f0), 0f0, clear, 1.5f0)

"A block from `lo` to `hi`, as the triangles of its six faces, each seen from outside"
block(lo, hi) = begin
  c = [(x, y, z) for z in (lo[3], hi[3]), y in (lo[2], hi[2]), x in (lo[1], hi[1])]   # c[z, y, x], each 1 or 2
  at(x, y, z) = Float32.(c[z, y, x])
  faces = (((1, 1, 1), (1, 2, 1), (2, 2, 1), (2, 1, 1)),   # bottom
           ((1, 1, 2), (2, 1, 2), (2, 2, 2), (1, 2, 2)),   # top
           ((1, 1, 1), (2, 1, 1), (2, 1, 2), (1, 1, 2)),   # front
           ((1, 2, 1), (1, 2, 2), (2, 2, 2), (2, 2, 1)),   # back
           ((1, 1, 1), (1, 1, 2), (1, 2, 2), (1, 2, 1)),   # left
           ((2, 1, 1), (2, 2, 1), (2, 2, 2), (2, 1, 2)))   # right
  points = NTuple{3,Float32}[]
  for (a, b, c2, d) in faces, corner in (a, b, c2, a, c2, d)
    push!(points, at(corner...))
  end
  points
end

"A model of one block of one material"
a_block(material; lo=(-0.05, -0.05, 0.0), hi=(0.05, 0.05, 0.1)) = begin
  points = block(lo, hi)
  Model(points, NTuple{3,Float32}[], NTuple{2,Float32}[], NTuple{3,Float32}[], fill(Int32(2), length(points) ÷ 3), [stuff((1f0, 1f0, 1f0)), material], Vector{UInt8}[])
end

"A model of some blocks, each `(lo, hi, material)`"
blocks(them...) = begin
  points, made_of, materials = NTuple{3,Float32}[], Int32[], [stuff((1f0, 1f0, 1f0))]
  for (lo, hi, material) in them
    push!(materials, material)
    append!(points, block(lo, hi))
    append!(made_of, fill(Int32(length(materials)), 12))
  end
  Model(points, NTuple{3,Float32}[], NTuple{2,Float32}[], NTuple{3,Float32}[], made_of, materials, Vector{UInt8}[])
end

"The red, green and blue of the pixel at (x, y), counted from 1 at the top left, and how solid it is"
at(px, w, x, y) = (p = px[(y - 1) * w + x]; (Int(p & 0xff), Int((p >> 8) & 0xff), Int((p >> 16) & 0xff), Int(p >> 24)))

@testset "the ray tracer" begin
  red = Part(a_block(stuff((0.8f0, 0.05f0, 0.04f0))))
  w, h = 300, 200

  @testset "a picture of a red block" begin
    s = Shot(red; size=(w, h))
    more!(s, 64)
    @test s.rays == 64
    px = pixels(s)
    @test length(px) == w * h
    r, g, b, solid = at(px, w, w ÷ 2, h ÷ 2)
    @test solid == 255                # the block is in the middle of the picture
    @test r > 80 && r > 2g && r > 2b  # and it's red
    @test at(px, w, 3, 3)[4] == 0     # the page shows at the corners
    @test at(px, w, w - 2, 3)[4] == 0
    # The ground shows only the block's shadow: black, and partly clear
    shadow = count(i -> (p = at(px, w, i...); p[1:3] == (0, 0, 0) && 20 <= p[4] <= 250), ((x, y) for x in 1:w, y in 1:h))
    @test shadow > 200
    close!(s)
  end

  @testset "the camera sees all of the part" begin
    for view in ((-35.0, 22.0), (120.0, 60.0), (0.0, 0.0), (200.0, 85.0), (0.0, 90.0), (45.0, -90.0))
      cam = camera(red, view[1], view[2], w / h)
      @test all(isfinite, cam.eye) && all(isfinite, cam.ahead) && all(isfinite, cam.right) && all(isfinite, cam.up)
      for x in (-0.05, 0.05), y in (-0.05, 0.05), z in (0.0, 0.1)
        q = [x, y, z] - cam.eye
        deep = dot(q, cam.ahead)
        @test deep > 0
        @test abs(dot(q, cam.right) / dot(cam.right, cam.right) / deep) <= 1
        @test abs(dot(q, cam.up) / dot(cam.up, cam.up) / deep) <= 1
      end
    end
  end

  @testset "a zoomed camera sees a part of the picture that fits all" begin
    # Where a point is in a picture: -1 at its left and bottom edges, and 1 at its right and top edges
    spot(cam, p) = (q = p - cam.eye; d = q / dot(q, cam.ahead) - cam.forward; (dot(d, cam.right) / dot(cam.right, cam.right), dot(d, cam.up) / dot(cam.up, cam.up)))
    whole = camera(red, -35.0, 22.0, w / h)
    @test whole.forward == whole.ahead
    for zoom in ((2.0, 0.0, 0.0), (4.0, 0.5, -0.25), (20.0, -0.9, 0.9)), p in ([0.05, -0.05, 0.1], [-0.05, 0.05, 0.0], [0.0, 0.0, 0.05])
      cam = camera(red, -35.0, 22.0, w / h; zoom)
      # The camera stands where it did, and the place of each point is as far from the middle as the zoom says
      @test cam.eye == whole.eye && cam.ahead == whole.ahead
      x, y = spot(whole, p)
      @test all(spot(cam, p) .≈ ((x - zoom[2]) * zoom[1], (y - zoom[3]) * zoom[1]))
    end
    # Zoomed four times into the middle, the picture is all block. Zoomed into its top right corner, that corner is clear.
    s = Shot(red; size=(w, h), zoom=(4.0, 0.0, 0.0))
    more!(s, 16)
    px = pixels(s)
    @test all(c -> at(px, w, c...)[4] == 255, ((3, 3), (w - 2, 3), (3, h - 2), (w - 2, h - 2)))
    aim!(s, (-35.0, 22.0); zoom=(4.0, 0.75, 0.75))
    more!(s, 16)
    @test at(pixels(s), w, w - 2, 3)[4] == 0
    close!(s)
  end

  @testset "quaternion trackball avoids gimbal lock" begin
    # Level quaternion frame matches spherical trig for arbitrary (turn, tilt), including poles
    for (t, p) in ((0.0, 0.0), (-35.0, 22.0), (120.0, 60.0), (200.0, 85.0), (0.0, 90.0), (-35.0, 90.0), (45.0, -90.0))
      r, a, u = frame(orient(t, p))
      st, ct = sincosd(t)
      sp, cp = sincosd(p)
      @test all(isapprox.(r, (ct, st, 0.0), atol=1e-12))
      @test all(isapprox.(a, (-st * cp, ct * cp, -sp), atol=1e-12))
      @test all(isapprox.(u, (-st * sp, ct * sp, cp), atol=1e-12))
    end

    # Pitching past +90° (north pole) crosses smoothly into the back hemisphere with no clamp or lamp flip
    q_over = turned(orient(0.0, 80.0), 0.0, 20.0)
    r1, a1, u1 = frame(q_over)
    @test all(isapprox.(r1, (1.0, 0.0, 0.0), atol=1e-12))
    @test u1[3] < 0 && a1[2] < 0 && a1[3] < 0
    @test lamp_turn(q_over) ≈ 0.0 atol=1e-12

    # Pitching past -90° (south pole) also crosses smoothly
    q_under = turned(orient(0.0, -80.0), 0.0, -20.0)
    _, a_u, u_u = frame(q_under)
    @test u_u[3] < 0 && a_u[2] < 0 && a_u[3] > 0
    @test lamp_turn(q_under) ≈ 0.0 atol=1e-12

    # Horizontal drag directly AT the north pole (+90°) tilts sideways round camera's current up, not in-plane round world Z
    top = orient(0.0, 90.0)
    r_top, _, u_top = frame(top)
    tilted = turned(top, -20.0, 0.0)
    r_p, a_p, u_p = frame(tilted)
    @test all(isapprox.(u_p, u_top, atol=1e-12))
    @test dot(collect(a_p), collect(r_top)) ≈ sind(20.0) && a_p[3] ≈ -cosd(20.0)
    @test r_p[3] ≈ sind(20.0)

    # Full 360° vertical tumble returns to the starting orientation
    q = orient(-35.0, 22.0)
    q0 = q
    for _ in 1:36
      q = turned(q, 0.0, 10.0)
    end
    @test all(isapprox.(q, q0, atol=1e-12))

    # angles(q) roundtrips back to q for level, rolled, polar, and upside-down orientations
    for sample in (orient(-35.0, 22.0), orient(0.0, 90.0), orient(-35.0, 90.0), orient(45.0, -90.0),
                   q_over, q_under, tilted, turned(orient(-35.0, 22.0), -24.0, 8.0))
      @test all(isapprox.(orient(angles(sample)...), sample, atol=1e-10))
    end

    # Ray tracer renders cleanly straight down at +90° and tumbled upside-down past the pole
    for q_test in (orient(0.0, 90.0), q_over)
      s = Shot(red; view=q_test, size=(w, h))
      more!(s, 16)
      px = pixels(s)
      r, g, b, solid = at(px, w, w ÷ 2, h ÷ 2)
      @test solid == 255 && r > 80 && r > 2g && r > 2b
      close!(s)
    end
  end

  @testset "rays a few at a time, with no wait" begin
    s = Shot(red; size=(w, h))
    turns = 0
    while advance!(s, 40)
      turns += 1
      sleep(0.001)
      turns > 20_000 && break
    end
    @test s.rays == 40
    @test !advance!(s, 40)
    first_look = pixels(s)
    more!(s, 24)
    @test s.rays == 64
    @test pixels(s) != first_look       # more rays change the picture a little
    close!(s)
  end

  @testset "a picture that follows the camera" begin
    # A block that's red but for one green side, to tell where the camera is
    both = Part(blocks(((-0.05, -0.05, 0.0), (0.05, 0.05, 0.1), stuff((0.8f0, 0.05f0, 0.04f0))),
                       ((0.05, -0.05, 0.0), (0.051, 0.05, 0.1), stuff((0.05f0, 0.7f0, 0.05f0)))))
    s = Shot(both; view=(0.0, 10.0), size=(w, h))
    # The card makes the picture after the rays, in the same piece of work, so nothing waits for it
    @test advance!(s, 64; each=8, show=true)
    while !ready!(s) sleep(0.001) end
    @test s.rays == 8 && s.last == 8 && 0 < s.spent < 1
    front = copy(picture(s))
    @test at(front, w, w ÷ 2, h ÷ 2)[4] == 255 && at(front, w, w ÷ 2, h ÷ 2)[1] > 2at(front, w, w ÷ 2, h ÷ 2)[2]
    # It's the picture that `pixels` gives, with each colour multiplied by how solid its pixel is
    whole = pixels(s)
    @test all(i -> front[i] >> 24 == whole[i] >> 24, eachindex(front))
    @test all(i -> front[i] == whole[i], (i for i in eachindex(front) if front[i] >> 24 == 255))
    shadow = findfirst(p -> 60 < p >> 24 < 200 && p & 0xffffff == 0, whole)
    @test shadow !== nothing && front[shadow] == whole[shadow]
    edge = findfirst(i -> 40 < whole[i] >> 24 < 215 && whole[i] & 0xff > 60, eachindex(whole))
    @test edge !== nothing && front[edge] & 0xff < whole[edge] & 0xff
    # The camera turns to the green side, and the picture starts again there: the red of the old one is gone
    @test aim!(s, (90.0, 10.0)) === s && s.rays == 0
    advance!(s, 64; each=8, show=true)
    while !ready!(s) sleep(0.001) end
    @test s.rays == 8
    side = copy(picture(s))
    r, g, b, solid = at(side, w, w ÷ 2, h ÷ 2)
    @test solid == 255 && g > 2r
    # A picture from the same place with other random numbers has other grain, and is the same picture
    aim!(s, (90.0, 10.0); salt=7)
    advance!(s, 64; each=8, show=true)
    while !ready!(s) sleep(0.001) end
    other = copy(picture(s))
    @test other != side
    @test abs(at(other, w, w ÷ 2, h ÷ 2)[2] - g) < 40
    # With no other random numbers, it's the picture that a new one from there is
    fresh = Shot(both; view=(90.0, 10.0), size=(w, h))
    more!(fresh, 8)
    aim!(s, (90.0, 10.0))
    more!(s, 8)
    @test pixels(s) == pixels(fresh)
    close!(s); close!(fresh); close!(both)
  end

  @testset "more rays make a cleaner picture" begin
    # The same picture twice differs only by its speckles, and less so with more rays
    gap(n) = begin
      a, b = Shot(red; size=(w, h)), Shot(red; size=(w, h))
      more!(a, n)
      more!(b, 3)   # so that the two don't use the same rays
      b.rays = 1000
      more!(b, n)
      pa, pb = pixels(a), pixels(b)
      close!(a); close!(b)
      sum(abs(at(pa, w, x, y)[1] - at(pb, w, x, y)[1]) for x in 100:200, y in 60:140) / (101 * 81)
    end
    @test gap(4) > 0
    @test gap(256) < gap(4)
  end

  @testset "a sharp edge is made round, and a flat face is left as it was" begin
    sharp, round = Shot(red; size=(w, h), probes=0), Shot(red; size=(w, h), bevel=0.06, edge=1.0)
    more!(sharp, 256); more!(round, 256)
    a, b = pixels(sharp), pixels(round)
    close!(sharp); close!(round)
    change(x, y) = sum(abs.(at(a, w, x, y)[1:3] .- at(b, w, x, y)[1:3]))
    # The block's nearest upright edge is near the middle of the picture. Its top face is above the middle.
    @test maximum(change(x, y) for x in 100:200, y in 60:150) > 25
    top = [(x, y) for x in 100:200, y in 30:100 if at(a, w, x, y)[4] == 255]
    flat = sort([change(x, y) for (x, y) in top])
    @test flat[length(flat) ÷ 4] < 8   # a quarter of the block's pixels, at the least, didn't change
  end

  @testset "a metal reflects the studio, and doesn't scatter light" begin
    steel = Part(a_block(stuff((0.9f0, 0.9f0, 0.9f0); metal=1f0, rough=0.1f0)))
    chalk = Part(a_block(stuff((0.9f0, 0.9f0, 0.9f0); rough=1f0)))
    a, b = Shot(steel; size=(w, h)), Shot(chalk; size=(w, h))
    more!(a, 128); more!(b, 128)
    pa, pb = pixels(a), pixels(b)
    # The block's top face is lit by the main lamp. Chalk scatters that light to the eye, so its top is pale.
    # A mirror sends it away from the eye, and shows the dim ceiling.
    top(px) = sum(at(px, w, x, y)[1] for x in 140:160, y in 50:65) / (21 * 16)
    @test top(pb) > 200
    @test top(pa) < top(pb) - 50
    close!(a); close!(b); close!(steel); close!(chalk)

    # Physical SolidCraft materials (like Aluminum, Polycarbonate, Glass) map to realistic PBR finishes
    alu = material_finish("Aluminum")
    @test alu !== nothing && alu.metal >= 0.65f0 && alu.rough < 0.45f0
    @test material_finish("Aluminium") == alu
    pc = material_finish("Polycarbonate")
    @test pc !== nothing && pc.metal == 0f0 && pc.bends ≈ 1.585f0 && pc.coat > 0f0
    gl = material_finish("Glass")
    @test gl !== nothing && gl.clear !== nothing && gl.clear > 0.8f0 && gl.bends ≈ 1.52f0
    @test material_finish("Default") === nothing
    @test material_finish("UnknownUnobtainium") === nothing

    # Per-body physical material overrides turn a matte glTF node into metallic aluminum
    m0 = a_block(stuff((0.6f0, 0.6f0, 0.63f0); metal=0f0, rough=0.5f0))
    m_raw = Model(m0.points, m0.normals, m0.places, m0.tints, m0.made_of, m0.materials, m0.pictures,
                  m0.sky, m0.sun, m0.sunlight, m0.eye, m0.gaze, m0.fov,
                  fill(Int32(1), length(m0.made_of)), Any[Dict("name" => "Housing")])
    p_matte = Part(m_raw)
    p_alu = Part(m_raw; materials=["Housing" => "Aluminum"])
    sm, sa = Shot(p_matte; size=(w, h)), Shot(p_alu; size=(w, h))
    more!(sm, 64); more!(sa, 64)
    pm, pa2 = pixels(sm), pixels(sa)
    @test top(pa2) < top(pm) - 20
    close!(sm); close!(sa); close!(p_matte); close!(p_alu)
  end

  @testset "a clear body" begin
    lo, hi = (-0.05, -0.05, 0.0), (0.05, 0.05, 0.1)
    glass = stuff((0.9f0, 0.95f0, 1f0); clear=0.95f0)
    solid = Part(a_block(stuff((0.9f0, 0.95f0, 1f0))))
    clear = Part(blocks((lo, hi, glass)))
    @test clear.glass && !solid.glass
    a, b = Shot(solid; size=(w, h)), Shot(clear; size=(w, h))
    more!(a, 128); more!(b, 128)
    pa, pb = pixels(a), pixels(b)
    # The page shows through the middle of a clear block, and not through a solid one
    @test at(pa, w, w ÷ 2, h ÷ 2)[4] == 255
    @test 3 < at(pb, w, w ÷ 2, h ÷ 2)[4] < 200
    # Its shadow is paler: at the places where the solid block's shadow is dark, the clear block's is less so
    dark = [(x, y) for x in 1:w, y in 1:h if at(pa, w, x, y)[1:3] == (0, 0, 0) && at(pa, w, x, y)[4] >= 60]
    @test length(dark) > 100
    mean(px) = sum(at(px, w, x, y)[4] for (x, y) in dark) / length(dark)
    @test mean(pb) < 0.7mean(pa)
    close!(a); close!(b)

    # A red block inside the clear one shows through it
    inside = Part(blocks((lo, hi, glass), ((-0.025, -0.025, 0.02), (0.025, 0.025, 0.08), stuff((0.8f0, 0.05f0, 0.04f0)))))
    c = Shot(inside; size=(w, h))
    more!(c, 128)
    r, g, b2, solidity = at(pixels(c), w, w ÷ 2, h ÷ 2)
    @test solidity > 240
    @test r > 80 && r > 1.5g && r > 1.5b2
    close!(c); close!(inside); close!(solid); close!(clear)
  end

  @testset "a file says which of its materials are clear" begin
    corners = Float32[0, 0, 0, 1, 0, 0, 0, 1, 0]
    text = """
    {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0, 1, 2, 3]}],
     "nodes": [{"mesh": 0}, {"mesh": 1}, {"mesh": 2}, {"mesh": 3}],
     "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "material": 0}]}, {"primitives": [{"attributes": {"POSITION": 0}, "material": 1}]},
                {"primitives": [{"attributes": {"POSITION": 0}, "material": 2}]}, {"primitives": [{"attributes": {"POSITION": 0}, "material": 3}]}],
     "materials": [{"pbrMetallicRoughness": {"baseColorFactor": [1, 0, 0, 1]}},
                   {"pbrMetallicRoughness": {"baseColorFactor": [1, 0, 0, 0.5]}},
                   {"alphaMode": "BLEND", "pbrMetallicRoughness": {"baseColorFactor": [0, 0, 1, 0.25]}},
                   {"extensions": {"KHR_materials_transmission": {"transmissionFactor": 0.9}, "KHR_materials_ior": {"ior": 1.33}}}],
     "buffers": [{"byteLength": 36, "uri": "data:application/octet-stream;base64,$(base64encode(reinterpret(UInt8, corners)))"}],
     "bufferViews": [{"buffer": 0, "byteLength": 36}],
     "accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]}]}
    """
    path = joinpath(mktempdir(), "clear.gltf")
    write(path, text)
    m = model(path)
    of(i) = m.materials[m.made_of[i]]
    @test of(1).clear == 0
    @test of(2).clear == 0             # a colour that's half solid means nothing unless the material is to be blended
    @test of(3).clear == 0.75f0        # as SolidCraft writes a body that's a quarter solid
    @test of(3).bends == 1.5f0
    @test of(4).clear == 0.9f0 && of(4).bends == 1.33f0
  end

  @testset "a glowing body lights itself and what's near it" begin
    warm, cool = kelvin(3000), kelvin(6500)
    @test warm[1] > warm[2] > warm[3]
    @test abs(0.2126 * warm[1] + 0.7152 * warm[2] + 0.0722 * warm[3] - 1.0) < 1e-4
    @test cool[3] > warm[3]

    # A warm glowing lamp beside a matte white wall in a dark studio lights the wall warm
    lamp_box = ((-0.05, -0.02, 0.02), (-0.03, 0.02, 0.08), stuff((1f0, 0.8f0, 0.5f0); glow=warm .* 15f0))
    wall_box = ((0.0, -0.05, 0.0), (0.05, 0.05, 0.1), stuff((0.9f0, 0.9f0, 0.9f0); rough=0.9f0))
    lit = Part(blocks(lamp_box, wall_box))
    @test lit.emit_count == 12 && lit.emit_power > 0
    s = Shot(lit; view=(-50.0, 15.0), size=(w, h), studio=0.0)
    more!(s, 128)
    px = pixels(s)
    # The glowing lamp itself is bright, and the matte wall beside it picks up warm light even with studio=0
    bright = count(i -> (p = at(px, w, i...); p[4] == 255 && p[1] > 200), ((x, y) for x in 1:w, y in 1:h))
    warm_lit = count(i -> (p = at(px, w, i...); p[4] == 255 && 20 < p[1] < 245 && p[1] > p[3] + 15), ((x, y) for x in 1:w, y in 1:h))
    @test bright > 50
    @test warm_lit > 100
    close!(s); close!(lit)

    # A glowing emitter inside an opal frosted shell lights the shell evenly in a dark studio
    opal = stuff((0.96f0, 0.96f0, 0.95f0); clear=0.55f0)
    core = stuff((1f0, 0.8f0, 0.4f0); glow=warm .* 40f0)
    diffused = Part(blocks(((-0.05, -0.05, 0.0), (0.05, 0.05, 0.1), opal),
                           ((-0.02, -0.02, 0.03), (0.02, 0.02, 0.07), core)))
    sd = Shot(diffused; size=(w, h), studio=0.0)
    more!(sd, 128)
    r, g, b2, solidity = at(pixels(sd), w, w ÷ 2, h ÷ 2)
    @test solidity > 240 && r > 150 && r > b2
    close!(sd); close!(diffused)

    # Many tiny high-power LEDs behind an opal diffuser + nearby matte flange render cleanly without firefly noise
    led_mat = stuff((1f0, 0.7f0, 0.2f0); glow=warm .* 250f0)
    flange_mat = stuff((0.6f0, 0.6f0, 0.62f0); rough=0.5f0)
    led_boxes = Any[((-0.045, -0.045, 0.0), (0.045, 0.045, 0.008), opal),
                    ((-0.065, -0.065, 0.008), (0.065, 0.065, 0.012), flange_mat)]
    for k in 0:11
      ang = 2π * k / 12
      cx, cy = 0.028 * cos(ang), 0.028 * sin(ang)
      push!(led_boxes, ((cx - 0.002, cy - 0.002, 0.007), (cx + 0.002, cy + 0.002, 0.0078), led_mat))
    end
    array_part = Part(blocks(led_boxes...))
    @test array_part.emit_count == 12 * 12
    sa = Shot(array_part; view=(-20.0, -35.0), size=(w, h))
    more!(sa, 128)
    pa = pixels(sa)
    # Check low high-frequency noise across opaque interior pixels
    hf_sum, hf_n = 0.0, 0
    for y in 2:h-1, x in 2:w-1
      p0 = at(pa, w, x, y)
      p0[4] == 255 || continue
      all(at(pa, w, x + dx, y + dy)[4] == 255 for dy in -1:1, dx in -1:1) || continue
      nbr = (at(pa, w, x - 1, y)[1] + at(pa, w, x + 1, y)[1] + at(pa, w, x, y - 1)[1] + at(pa, w, x, y + 1)[1]) / 4
      hf_sum += abs(p0[1] - nbr)
      hf_n += 1
    end
    @test hf_n > 500
    @test hf_sum / hf_n < 3.0
    close!(sa); close!(array_part)
  end

  @testset "a picture as a PNG" begin
    s = Shot(red; size=(w, h))
    more!(s, 16)
    path = joinpath(mktempdir(), "block.png")
    @test save(path, s) == path
    @test read(path)[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    @test filesize(path) > 2000
    close!(s)
  end

  @testset "a shader that's wrong says why" begin
    @test_throws "didn't compile" program(card(), "kernel void broken( {", "broken")
  end

  close!(red)
end
