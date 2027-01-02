# Tests for the cad/ files that don't need the rest of Ladder or a window:
# JSON, cad/scene.jl, cad/sketch.jl, cad/commands.jl, cad/expressions.jl,
# cad/gl.jl, cad/design.jl and the browser layout helper in cad/view.jl. Run
# them with `julia -O0 --project=. test/cad_test.jl`. The last set needs
# SolidCraft.app, and is skipped without it.

@use Test: @test, @testset, @test_skip, @test_throws
@use "github.com/jkroso/JSON.jl" => JSON
@use "../cad/scene" => Scenes
@use "../cad/sketch" => Sketching
@use "../cad/pieces" => Pieces
@use "../cad/commands" => Commands
@use "../cad/design" => Models
@use "../cad/engine" => Engines
@use "../cad/view" => V
@use "../cad/right_menu" => RightMenu
@use "../cad/agent" => CadAgent
@use "github.com/jkroso/UI.jl" theme
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use Skia

@testset "JSON" begin
  @test JSON.parse_json("""{"a": [1, 2.5, null, true], "b": "x\\n\\u00e9"}""", JSON.Object) == JSON.Object("a" => Any[1.0, 2.5, nothing, true], "b" => "x\né")
  @test JSON.parse_json(JSON.json(JSON.Object("edges" => [[30, 22.5, 6]], "radius" => "2 mm", "on" => true)), JSON.Object) ==
        JSON.Object("edges" => Any[Any[30.0, 22.5, 6.0]], "radius" => "2 mm", "on" => true)
  @test JSON.json("a\"b\\c\n") == "\"a\\\"b\\\\c\\n\""
  @test_throws JSON.NotJSON JSON.parse_json("{\"a\": }", JSON.Object)
end

"""
The bytes of a .glb file as SolidCraft writes one. Each of `bodies` is a name
and its parts. A part is the name of a look, the look's colour as amounts of
light, corners, the way the surface faces at each corner, and triangles that
name three corners each.
"""
glb(bodies) = begin
  bin = IOBuffer()
  views, accessors, materials, meshes, nodes = Any[], Any[], Any[], Any[], Any[]
  put(rows, T, kind, type) = begin
    at = position(bin)
    foreach(row -> foreach(x -> write(bin, T(x)), row), rows)
    push!(views, JSON.Object("buffer" => 0, "byteOffset" => at, "byteLength" => position(bin) - at))
    write(bin, zeros(UInt8, (4 - position(bin) % 4) % 4))
    push!(accessors, JSON.Object("bufferView" => length(views) - 1, "componentType" => kind, "count" => length(rows), "type" => type))
    length(accessors) - 1
  end
  for (name, parts) in bodies
    primitives = Any[]
    for (look, colour, points, normals, triangles) in parts
      push!(materials, JSON.Object("name" => look, "pbrMetallicRoughness" => JSON.Object("baseColorFactor" => Any[colour..., 1.0])))
      push!(primitives, JSON.Object("attributes" => JSON.Object("POSITION" => put(points, Float32, 5126, "VEC3"), "NORMAL" => put(normals, Float32, 5126, "VEC3")),
                                    "indices" => put([(c - 1,) for t in triangles for c in t], UInt16, 5123, "SCALAR"), "material" => length(materials) - 1))
    end
    push!(meshes, JSON.Object("primitives" => primitives))
    push!(nodes, JSON.Object("name" => name, "mesh" => length(meshes) - 1))
  end
  text = JSON.json(JSON.Object("asset" => JSON.Object("version" => "2.0"), "nodes" => nodes, "meshes" => meshes, "materials" => materials,
                               "accessors" => accessors, "bufferViews" => views, "buffers" => Any[JSON.Object("byteLength" => position(bin))]))
  text *= " "^((4 - sizeof(text) % 4) % 4)
  numbers = take!(bin)
  io = IOBuffer()
  write(io, 0x46546c67, UInt32(2), UInt32(28 + sizeof(text) + length(numbers)), UInt32(sizeof(text)), 0x4e4f534a, text, UInt32(length(numbers)), 0x004e4942, numbers)
  take!(io)
end

@testset "the faces and edges of a body" begin
  # A box of 10 by 10 by 10 as SolidCraft writes it: each of its 6 faces has 4 corners of its own, which all face one way
  corners = [(0, 0, 0), (10, 0, 0), (10, 10, 0), (0, 10, 0), (0, 0, 10), (10, 0, 10), (10, 10, 10), (0, 10, 10)]
  sides = [((1, 4, 3, 2), (0, 0, -1)), ((5, 6, 7, 8), (0, 0, 1)), ((1, 2, 6, 5), (0, -1, 0)), ((2, 3, 7, 6), (1, 0, 0)), ((3, 4, 8, 7), (0, 1, 0)), ((4, 1, 5, 8), (-1, 0, 0))]
  plain = Scenes.PLAIN
  "The box's corners, ways of facing and triangles. With `apart`, the two triangles of the top share no corner."
  box_part(; apart=false) = begin
    points, normals, triangles = [], [], []
    for (k, (around, out)) in enumerate(sides)
      n = length(points)
      if apart && k == 2
        append!(points, corners[collect(around[[1, 2, 3, 1, 3, 4]])]); append!(normals, fill(out, 6)); push!(triangles, (n + 1, n + 2, n + 3), (n + 4, n + 5, n + 6))
      else
        append!(points, corners[collect(around)]); append!(normals, fill(out, 4)); push!(triangles, (n + 1, n + 2, n + 3), (n + 1, n + 3, n + 4))
      end
    end
    points, normals, triangles
  end
  shapes, colours = Scenes.read_glb(glb(["Box" => [("Box", plain, box_part()...)]]))
  @test length(shapes) == 1
  box = shapes[1]
  @test box.name == "Box"
  # The 24 corners of the file are the 8 points of the box
  @test length(box.points) == 8 && length(box.triangles) == 12 && length(box.normals) == 36
  @test length(box.flat) == 6 && all(box.flat)       # six flat faces
  @test length(box.edges) == 12                      # and twelve edges, each between two of them
  @test all(e -> length(e.points) == 2 && !e.closed, box.edges)
  @test (box.low, box.high) == ((0.0, 0.0, 0.0), (10.0, 10.0, 10.0))
  # A look that's named after its body, in SolidCraft's grey, is no colour of the body's own
  @test isempty(colours)
  # The eye sees all of it, and a line of sight through its middle meets its top first when the eye is over it
  eye = Scenes.fit(Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 100.0, 32.0), Scenes.box(shapes), (400, 300))
  hit = Scenes.hit(shapes, Scenes.ray(eye, (400, 300), (200, 150)))
  @test hit !== nothing && isapprox(hit.point[3], 10.0, atol=1e-6)
  x, y, depth = Scenes.at(eye, (400, 300), (5.0, 5.0, 10.0))
  @test isapprox(x, 200, atol=1e-6) && isapprox(y, 150, atol=1e-6) && depth > 0
  # An edge is found near where it shows
  ex, ey, _ = Scenes.at(eye, (400, 300), (5.0, 0.0, 10.0))
  found = Scenes.edge_at(shapes, eye, (400, 300), (ex, ey + 2), hit)
  @test found !== nothing && isapprox(found[3][2], 0.0, atol=1e-6) && isapprox(found[3][3], 10.0, atol=1e-6)
  # A face is the triangles that share corners in the file. Here the two triangles of the top share none, so they're two faces, with an edge between them.
  split_top = Scenes.read_glb(glb(["Box" => [("Box", plain, box_part(apart=true)...)]]))[1][1]
  @test length(split_top.points) == 8 && length(split_top.flat) == 7 && all(split_top.flat) && length(split_top.edges) == 13
  # A body with a look has the look's colour, as a screen's numbers. A face that was painted is a second part of the body, and its colour isn't the body's.
  top = (corners[[5, 6, 7, 8]], fill((0, 0, 1), 4), [(1, 2, 3), (1, 3, 4)])
  rest = begin
    points, normals, triangles = box_part()
    keep = [t for t in triangles if !all(c -> 5 <= c <= 8, t)]
    (points, normals, keep)
  end
  painted, colours = Scenes.read_glb(glb(["Box" => [("Custom", (0.0782, 0.2122, 0.4621), rest...), ("Custom", (0.0, 1.0, 0.0), top...)], "Bar" => [("Bar", plain, box_part()...)]]))
  @test [s.name for s in painted] == ["Box", "Bar"] && length(painted[1].flat) == 6 && length(painted[1].edges) == 12 && length(painted[1].points) == 8
  @test collect(keys(colours)) == ["Box"] && all(isapprox.(colours["Box"], (0.31, 0.498, 0.71), atol=0.002))
  # A curved face: its corners face different ways
  round_top = begin
    points, normals, triangles = box_part()
    normals[5:8] = [(-0.1, -0.1, 0.99), (0.1, -0.1, 0.99), (0.1, 0.1, 0.99), (-0.1, 0.1, 0.99)]
    Scenes.read_glb(glb(["Box" => [("Box", plain, points, normals, triangles)]]))[1][1]
  end
  @test count(round_top.flat) == 5 && length(round_top.flat) == 6
  # Bytes that are no .glb file, and a file that's cut short, give no bodies
  whole = glb(["Box" => [("Box", plain, box_part()...)]])
  @test isempty(Scenes.read_glb(UInt8[1, 2, 3])[1]) && isempty(Scenes.read_glb(whole[1:end-40])[1]) && isempty(Scenes.read_glb(Vector{UInt8}("glTF" * "x"^40))[1])
  # The bodies that SolidCraft should write a second time, finer: thin for their size, with a curved face
  thin(low, high, flat) = Scenes.Shape("", Scenes.Vec3[], Scenes.Vec3[], NTuple{3,Int}[], Int[], flat, Scenes.Edge[], low, high)
  @test Models.finer(thin((0.0, 0.0, 0.0), (70000.0, 21000.0, 30.0), [false])) == "finest"     # a loop of 30 mm tube, 70 m long
  @test Models.finer(thin((0.0, 0.0, 0.0), (1000.0, 1000.0, 5.0), [true, false])) == "fine"    # a plate with a hole
  @test Models.finer(thin((0.0, 0.0, 0.0), (1000.0, 1000.0, 5.0), [true, true])) === nothing   # a plate with none: flat faces are exact at any quality
  @test Models.finer(thin((0.0, 0.0, 0.0), (440.0, 440.0, 7900.0), [true, false])) === nothing # a drum
end

@testset "the regions of a sketch" begin
  line(id, a, b) = JSON.Object("id" => id, "type" => "line", "start_at" => Any[a...], "end_at" => Any[b...], "construction" => false)
  sketch = JSON.Object("id" => 1, "plane" => JSON.Object("origin" => Any[0, 0, 5], "x_dir" => Any[1, 0, 0], "y_dir" => Any[0, 1, 0]),
    "points" => Any[JSON.Object("id" => "p1", "at" => Any[0, 0])],
    "curves" => Any[line("l1", (0, 0), (40, 0)), line("l2", (40, 0), (40, 20)), line("l3", (40, 20), (0, 20)), line("l4", (0, 20), (0, 0)),
                    JSON.Object("id" => "c1", "type" => "circle", "center_at" => Any[10, 10], "radius" => 5, "construction" => false)])
  a = Pieces.Arrangement(sketch)
  @test length(a.regions) == 2                               # the circle, and the box round it
  in_circle, around = Pieces.region_at(a, (10.0, 10.0)), Pieces.region_at(a, (30.0, 10.0))
  @test in_circle >= 1 && around >= 1 && in_circle != around
  @test Pieces.region_at(a, (50.0, 10.0)) == 0               # outside the box
  @test Pieces.region_at(a, Pieces.inside(a, around)) == around
  @test Pieces.region_at(a, Pieces.inside(a, in_circle)) == in_circle
  f = Sketching.Frame(sketch["plane"])
  @test Sketching.world(f, (3.0, 4.0)) == (3.0, 4.0, 5.0)
  @test Sketching.on_plane(f, ((3.0, 4.0, 50.0), (0.0, 0.0, -1.0))) == (3.0, 4.0)
  @test Sketching.nearest(sketch, (0.3, 0.2), 1.0)[1:2] == (:point, "p1")
  @test Sketching.nearest(sketch, (20.0, 0.4), 1.0)[1:2] == (:curve, "l1")
  @test Sketching.fixed(45) == "45.00" && Sketching.length_words(7.126) == "7.13 mm"
  # A spline through points goes through each of them, and bends as SolidCraft's does: this place is from a spline that SolidCraft drew
  points = Sketching.Spot[(0.0, 30.0), (10.0, 40.0), (25.0, 32.0), (40.0, 45.0)]
  curve = Sketching.outline(JSON.Object("type" => "spline", "points_at" => Any[Any[p...] for p in points]))
  @test all(p -> any(q -> hypot(q[1] - p[1], q[2] - p[2]) < 1e-9, curve), points)
  @test Sketching.off((3.925408452, 35.862638949), curve)[1] < 0.02
  # A spline with control points starts at the first and ends at the last, and only comes near the others
  pulled = Sketching.outline(JSON.Object("type" => "spline", "control" => true, "points_at" => Any[Any[0, 50], Any[10, 65], Any[25, 45], Any[40, 60]]))
  @test pulled[1] == (0.0, 50.0) && pulled[end] == (40.0, 60.0) && Sketching.off((10.0, 65.0), pulled)[1] > 3
  @test all(isapprox.(pulled[length(pulled)÷2+1], (18.125, 55.0), atol=1e-6))
end

@testset "the parameters of a command" begin
  spec = Commands.SPECS["solid.fillet"]
  @test Commands.params(spec, Dict("edges" => Any[], "radius" => "2 mm")) == "Choose the edges in the design."
  @test Commands.params(spec, Dict("edges" => Any[Any[1, 2, 3]], "radius" => "2 mm", "tangent_chain" => true)) ==
        JSON.Object("edges" => Any[Any[1, 2, 3]], "radius" => "2 mm", "type" => "constant", "tangent_chain" => true)
  # A form's own fields become the parameters that the command takes: Through All has no distance, and Reverse Direction turns the direction round
  cut = Commands.params(Commands.SPECS["solid.extrude"], Dict("profiles" => Any[JSON.Object("point" => Any[1, 2])], "distance" => "10 mm", "extent" => "through_all",
                                                              "direction" => "positive", "reverse" => true, "operation" => "cut"))
  @test cut["through_all"] === true && !haskey(cut, "distance") && !haskey(cut, "extent") && cut["direction"] == "negative" && !haskey(cut, "reverse")
  # Each field is in a part of the form, as in SolidCraft's forms
  @test [Commands.section(f) for f in Commands.SPECS["solid.extrude"].fields] == ["", "", "", "", "", "", "Options", "Advanced"]
  box = Commands.params(Commands.SPECS["solid.box"], Dict("length" => "20", "width" => "w / 2", "height" => "5 mm", "center" => "0, 0, 2.5", "operation" => "new"))
  @test box["length"] == 20.0 && box["width"] == "w / 2" && box["center"] == Any[0.0, 0.0, 2.5]
  # A command with no form of its own gets one from what SolidCraft says of its parameters
  made = Commands.spec(JSON.Object("id" => "solid.rib", "label" => "Rib", "icon" => "rib", "params" => "sketch, curves"),
    JSON.Object("input" => JSON.Object("required" => Any["thickness"], "properties" => JSON.Object(
      "thickness" => JSON.Object("type" => "string"), "flip" => JSON.Object("type" => "boolean"), "direction" => JSON.Object("enum" => Any["in_plane", "normal"])))))
  @test [f.key => f.kind for f in made.fields] == ["thickness" => :text, "direction" => :choice, "flip" => :flag]
  # A number, or a number that can be text, is Julia code in the form
  numbers = Commands.spec(JSON.Object("id" => "solid.thing", "label" => "Thing", "params" => ""),
    JSON.Object("input" => JSON.Object("required" => Any["count", "size"], "properties" => JSON.Object(
      "count" => JSON.Object("type" => "integer"), "size" => JSON.Object("type" => Any["number", "string"])))))
  @test [f.key => f.kind for f in numbers.fields] == ["count" => :number, "size" => :number]
  @test all(Commands.iscode, numbers.fields)
  # With a reader, a field of code gets what the reader gives for its code
  reader(f, text) = text == "oops" ? "The radius is wrong" : Some(f.key * " is " * text)
  @test Commands.params(spec, Dict("edges" => Any[Any[1, 2, 3]], "radius" => "1mm*2"); read=reader)["radius"] == "radius is 1mm*2"
  @test Commands.params(spec, Dict("edges" => Any[Any[1, 2, 3]], "radius" => "oops"); read=reader) == "The radius is wrong"
end

@testset "Julia code in a field of numbers" begin
  X = V.Expressions
  m = X.workspace()
  X.parameters!(m, [JSON.Object("name" => "d1", "value" => 48.0, "unit" => "mm"), JSON.Object("name" => "tilt", "value" => 30.0, "unit" => "deg")])
  value, failed = X.evaluate(m, "4.5cm + 2mm*1.5")
  @test !failed && X.shown(value) == "48mm"
  @test X.reading(value, :length) == (sent="48 mm", kind="length", number=48.0)
  # The design's parameters are names, a length in mm and an angle in degrees
  @test X.reading(first(X.evaluate(m, "d1/2")), :length).number == 24.0
  @test X.reading(first(X.evaluate(m, "tilt + 15deg")), :angle).sent == "45 deg"
  # What isn't the field's kind of value is wrong
  @test X.reading(first(X.evaluate(m, "2mm*3mm")), :length) isa String       # an area
  @test X.reading(2.5, :count) isa String && X.reading(3.0, :count).sent == "3"
  @test X.reading(first(X.evaluate(m, "0, 0, 10mm")), :vector).sent == Any[0, 0, 10.0]
  # A name that code gives a value stays for the next code
  X.evaluate(m, "wall = 3mm")
  @test X.reading(first(X.evaluate(m, "2wall")), :length).sent == "6 mm"
  value, failed = X.evaluate(m, "1 +")
  @test failed && startswith(X.shown(value, true), "ParseError: ")
  # SolidCraft's text as Julia's, and Julia's as SolidCraft reads it
  @test X.julia_code("8 mm") == "8mm" && X.julia_code("16 in + w/2 - 6") == "16inch + w/2 - 6" && X.julia_code("30 deg") == "30deg"
  @test X.solidcraft_code("π*2mm") == "pi*2mm"
  # A comment keeps the code while the parameter is still the number it came to, under the comment's own words
  note = X.with_code("wall thickness", X.comment("π*2mm", "6.283185307179586 mm"))
  @test note == "wall thickness\nJulia: π*2mm = 6.283185307179586 mm"
  @test X.field_code("6.283185307179586 mm", note) == "π*2mm"
  @test X.field_code("7 mm", note) == "7mm"
  @test X.field_code("6.283185307179586 mm", X.comment("x = 2π*1mm", "6.283185307179586 mm")) == "x = 2π*1mm"
  @test X.with_code(note, nothing) == "wall thickness"
  # The pieces of code have the colours of a code block, and every character is in one
  palette = (number=:N, call=:C, string=:S, comment=:M, keyword=:K, type=:T)
  @test X.pieces("sqrt(2)*10mm", palette) == [4 => :C, 1 => nothing, 1 => :N, 2 => nothing, 2 => :N, 2 => nothing]
  @test sum(first, X.pieces("a = 2mm  # wall", palette)) == length("a = 2mm  # wall")
end

@testset "the browser lays out only the lines in sight" begin
  rows = [V.Press() for _ in 1:100]
  line = V.num(V.ROW_H)
  laid = collect(V.in_sight(rows, 40line, 300.0))
  lines = filter(r -> r isa V.Press, laid)
  @test 12 <= length(lines) < 25 && rows[42] in lines && !(rows[1] in lines) && !(rows[100] in lines)
  # Room above and below keeps each line where it was
  @test !(first(laid) isa V.Press) && !(last(laid) isa V.Press) && lines == rows[findfirst(==(lines[1]), rows) .+ (0:length(lines)-1)]
  # At the top there's no room above, and a short list is all laid out
  @test first(V.in_sight(rows, 0.0, 300.0)) === rows[1]
  @test collect(V.in_sight(rows[1:5], 0.0, 300.0)) == rows[1:5]
end

@testset "zero-copy stage and display lifecycle" begin
  if V.GLs === V.MetalGL
    @test MiniFBSkia.metal_available()
    v = V.DesignView()
    gl_gpu = MiniFBSkia.GPU(C_NULL, C_NULL, C_NULL, C_NULL, false, (16, 16), 0.0, :gl, C_NULL)
    # Headless / CPU (nothing) and OpenGL fallback windows on macOS create the Metal stage but return direct=false
    @test !V.stage!(v, nothing)
    @test v.stage isa V.MetalGL.Stage
    kept = v.stage
    @test !V.stage!(v, gl_gpu) && v.stage === kept && v.parts[:direct] === false

    # A Metal GPU context uses the exact same stage with direct=true and zero-copy lent_image wrapping
    MiniFBSkia.with_metal_surface(16, 16; srgb=false) do off
      ctx = MiniFBSkia.metal_offscreen_context()
      metal_gpu = MiniFBSkia.GPU(ctx, C_NULL, off.surface, off.surface, false, (16, 16), 0.0, :metal, C_NULL)
      @test V.stage!(v, metal_gpu) && v.stage === kept && v.parts[:direct] === true
      # Before rendering, colour texture is C_NULL -> lent_image returns C_NULL
      @test V.lent_image(v, metal_gpu, 16, 16) == C_NULL
      # Render directly on GPU (read=false) and wrap zero-copy
      V.GLs.picture!(v.stage, 16, 16, Scenes.Eye(), Any[], (0.25f0, 0.5f0, 0.75f0); read=false)
      @test v.stage.colour != C_NULL && !haskey(v.parts, :over)
      # Size mismatch returns C_NULL
      @test V.lent_image(v, metal_gpu, 32, 32) == C_NULL
      img = V.lent_image(v, metal_gpu, 16, 16)
      @test img != C_NULL
      # Draw wrapped texture into offscreen Skia Metal surface and verify exact pixel values
      from = Ref(Skia.sk_rect_t(0f0, 0f0, 16f0, 16f0))
      to = Ref(Skia.sk_rect_t(0f0, 0f0, 16f0, 16f0))
      sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                               Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))
      paint = Skia.sk_paint_new()
      Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
      try
        Skia.sk_canvas_draw_image_rect(off.canvas, img, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
      finally
        Skia.sk_paint_delete(paint)
        Skia.sk_image_unref(img)
      end
      px = Vector{UInt8}(undef, 4 * 16 * 16)
      @test MiniFBSkia.metal_offscreen_read!(off, px; premul=false)
      @test abs(Int(px[1]) - 64) <= 1 && abs(Int(px[2]) - 128) <= 1 && abs(Int(px[3]) - 191) <= 1 && px[4] == 255

      # Resize reallocates stage.colour cleanly and lent_image wraps the new size
      V.GLs.picture!(v.stage, 32, 24, Scenes.Eye(), Any[], (0.75f0, 0.25f0, 0.5f0); read=false)
      @test v.stage.wide == 32 && v.stage.high == 24
      img2 = V.lent_image(v, metal_gpu, 32, 24)
      @test img2 != C_NULL
      # Store in v.image so close!(v) exercises unreffing the borrowed SkImage before dropping v.stage
      v.image = V.Shot()
      v.image.image = img2
      # Switching back to CPU keeps the same stage
      @test !V.stage!(v, nothing) && v.stage === kept
      # Closing unrefs v.image and drops v.stage cleanly
      V.close!(v)
      @test v.stage === nothing && v.image === nothing && kept.retired[] && kept.colour == C_NULL
    end
  else
    screen = V.GLs.Stage()
    if screen === nothing
      @info "OpenGL context unavailable, so the shared framebuffer isn't checked"
    else
      s = V.GLs.Stage(screen.cgl)
      was = V.GLs.current()
      V.GLs.setcurrent(screen.cgl)
      try
        V.GLs.picture!(s, 16, 16, Scenes.Eye(), Any[], (0f0, 0f0, 0f0); read=false)
        o = V.GLs.over!(s)
        @test o !== nothing && o.fbo != 0 && V.GLs.glIsFramebuffer(o.fbo) == V.GLs.GL_TRUE
        fbo = o.fbo
        V.GLs.drop!(o)
        @test o.fbo == 0 && V.GLs.glIsFramebuffer(fbo) == V.GLs.GL_FALSE
        # A framebuffer that's retired isn't deleted until destroy_gone! runs
        o2 = V.GLs.over!(s)
        @test o2 !== nothing && o2.fbo != 0 && V.GLs.glIsFramebuffer(o2.fbo) == V.GLs.GL_TRUE
        fbo2 = o2.fbo
        V.GLs.retire!(o2)
        @test V.GLs.glIsFramebuffer(fbo2) == V.GLs.GL_TRUE
        V.GLs.destroy_gone!()
        @test V.GLs.glIsFramebuffer(fbo2) == V.GLs.GL_FALSE
      finally
        V.GLs.setcurrent(was)
      end
      # Changing a DesignView's stage or closing it deletes its framebuffer in the context it was made in
      v = V.DesignView()
      V.GLs.setcurrent(screen.cgl)
      @test V.stage!(v, screen.cgl)
      V.GLs.picture!(v.stage, 16, 16, Scenes.Eye(), Any[], (0f0, 0f0, 0f0); read=false)
      v.parts[:over] = V.GLs.over!(v.stage)
      fbo3 = v.parts[:over].fbo
      @test V.GLs.glIsFramebuffer(fbo3) == V.GLs.GL_TRUE
      V.GLs.setcurrent(was)
      # A picture for a file, like the one that an agent looks at, has no context to share. The view keeps its stage and the
      # framebuffer, which the window's next frame uses, and reads the picture's pixels back.
      kept = v.stage
      @test !V.stage!(v, C_NULL) && v.stage === kept && v.parts[:over].fbo == fbo3 && V.GLs.current() == was
      @test (V.GLs.setcurrent(screen.cgl); V.GLs.glIsFramebuffer(fbo3) == V.GLs.GL_TRUE)
      V.GLs.setcurrent(was)
      # A window that's drawn with another context gives the view a new stage, and the old framebuffer goes
      other = V.GLs.Stage()
      @test V.stage!(v, other.cgl) && v.stage !== kept && !haskey(v.parts, :over) && V.GLs.current() == was
      V.GLs.setcurrent(screen.cgl)
      try
        @test V.GLs.glIsFramebuffer(fbo3) == V.GLs.GL_FALSE
        @test V.stage!(v, screen.cgl)
        V.GLs.picture!(v.stage, 16, 16, Scenes.Eye(), Any[], (0f0, 0f0, 0f0); read=false)
        v.parts[:over] = V.GLs.over!(v.stage)
        fbo4 = v.parts[:over].fbo
        @test V.GLs.glIsFramebuffer(fbo4) == V.GLs.GL_TRUE
        V.GLs.setcurrent(was)
        V.close!(v)
        @test !haskey(v.parts, :over) && V.GLs.current() == was
        V.GLs.setcurrent(screen.cgl)
        @test V.GLs.glIsFramebuffer(fbo4) == V.GLs.GL_FALSE
      finally
        V.GLs.setcurrent(was)
      end
    end
  end
end

@testset "physical properties of each body" begin
  m = Models.Model("parts.sc")
  @test Models.properties(m) === nothing
  m.properties = JSON.Object(
    "total" => JSON.Object(
      "mass_g" => 78390.57,
      "volume_mm3" => 2.9889e7,
      "area_mm2" => 1.5645e6,
      "bbox" => JSON.Object("min" => Any[-1000.0, -37.5, 0.0], "max" => Any[1000.0, 37.5, 200.0]),
    ),
    "bodies" => Any[
      JSON.Object(
        "name" => "Concrete Sleeper",
        "mass_g" => 73008.6,
        "volume_mm3" => 2.920344e7,
        "area_mm2" => 1.29674e6,
        "density_g_cm3" => 2.5,
        "material" => "Concrete (46 MPa)",
        "bbox" => JSON.Object("min" => Any[-1000.0, -37.5, 0.0], "max" => Any[1000.0, 37.5, 200.0]),
      ),
      JSON.Object(
        "name" => "Left Mount",
        "mass_g" => 506.43,
        "volume_mm3" => 64513.0,
        "area_mm2" => 24595.7,
        "density_g_cm3" => 7.85,
        "material" => "Steel (Grade 300)",
        "bbox" => JSON.Object("min" => Any[-995.0, -37.5, 25.0], "max" => Any[-949.0, 0.5, 175.0]),
      ),
      JSON.Object(
        "name" => "Right Mount",
        "mass_g" => 506.43,
        "volume_mm3" => 64513.0,
        "area_mm2" => 24595.7,
        "density_g_cm3" => 7.85,
        "material" => "Steel (Grade 300)",
        "bbox" => JSON.Object("min" => Any[949.0, -37.5, 25.0], "max" => Any[995.0, 0.5, 175.0]),
      ),
    ],
  )
  m.materials = Any[
    JSON.Object("name" => "Brass", "density_g_cm3" => 8.5, "user" => false),
    JSON.Object(
      "name" => "Concrete (46 MPa)",
      "density_g_cm3" => 2.5,
      "appearance" => JSON.Object("color" => "#b6b3aa"),
      "physical_card" => JSON.Object(
        "designation" => "AS 3600 46 MPa Precast Concrete",
        "properties" => Any[
          JSON.Object("data" => JSON.Object("kind" => "elasticity", "model" => JSON.Object("young_modulus_pa" => 3.53e10, "poisson_ratio" => 0.2))),
          JSON.Object("data" => JSON.Object("kind" => "compressive_strength", "pa" => 4.6e7)),
          JSON.Object("data" => JSON.Object("kind" => "tensile_strength", "pa" => 2.44e6)),
          JSON.Object("data" => JSON.Object("kind" => "thermal_conductivity", "w_m_k" => Any[1.7, 1.7, 1.7])),
          JSON.Object("data" => JSON.Object("kind" => "specific_heat", "j_kg_k" => 880.0)),
          JSON.Object("data" => JSON.Object("kind" => "thermal_expansion", "per_k" => Any[1.0e-5, 1.0e-5, 1.0e-5])),
        ],
      ),
    ),
    JSON.Object(
      "name" => "Steel (Grade 300)",
      "density_g_cm3" => 7.85,
      "physical_card" => JSON.Object(
        "properties" => Any[
          JSON.Object("data" => JSON.Object("kind" => "elasticity", "model" => JSON.Object("young_modulus_pa" => 2.0e11, "poisson_ratio" => 0.3))),
          JSON.Object("data" => JSON.Object("kind" => "yield_strength", "pa" => 3.2e8)),
        ],
      ),
    ),
  ]
  p = Models.properties(m)
  @test p !== nothing && p.mass_g ≈ 78390.57 && p.volume_mm3 ≈ 2.9889e7 && p.area_mm2 ≈ 1.5645e6
  @test p.size_mm == (2000.0, 75.0, 200.0)
  @test length(p.bodies) == 3
  @test p.bodies[1].name == "Concrete Sleeper" && p.bodies[1].mass_g ≈ 73008.6 && p.bodies[1].density_g_cm3 == 2.5
  @test p.bodies[1].material == "Concrete (46 MPa)" && p.bodies[1].size_mm == (2000.0, 75.0, 200.0)
  @test p.bodies[2].name == "Left Mount" && p.bodies[2].size_mm == (46.0, 38.0, 150.0)
  # Only materials used by bodies are exported, with aggregated mass/volume/area and physical card fields
  @test [mat.name for mat in p.materials] == ["Concrete (46 MPa)", "Steel (Grade 300)"]
  conc, steel = p.materials
  @test conc.mass_g ≈ 73008.6 && conc.young_modulus_pa == 3.53e10 && conc.poisson_ratio == 0.2
  @test conc.compressive_strength_pa == 4.6e7 && conc.tensile_strength_pa == 2.44e6
  @test conc.thermal_conductivity_w_m_k == 1.7 && conc.specific_heat_j_kg_k == 880.0 && conc.thermal_expansion_per_k == 1.0e-5
  @test conc.color == "#b6b3aa" && conc.designation == "AS 3600 46 MPa Precast Concrete"
  @test steel.mass_g ≈ 1012.86 && steel.volume_mm3 ≈ 129026.0 && steel.yield_strength_pa == 3.2e8
end

@testset "orbit and pan coasting momentum" begin
  v = V.DesignView(area=(0.0, 0.0, 800.0, 600.0), eye=Scenes.Eye((0.0, 0.0, 0.0), 35.0, 22.0, 120.0, 35.0))
  pivot = (0.0, 0.0, 0.0)
  t = 1000.0

  # Orbit coast: 8 px right and 4 px down each 10 ms -> 800 px/s right, 400 px/s down
  v.moves = [(t, 0.0, 0.0)]
  foreach(_ -> V.moved_by!(v, t + 0.03, 8.0, 4.0), 1:3)
  foreach(_ -> V.moved_by!(v, t + 0.06, 8.0, 4.0), 1:3)
  V.let_go!(v, :turn, pivot, t + 0.07)
  @test v.coast_kind == :turn && all(isapprox.(v.coast, (800.0, 400.0))) && isempty(v.moves)
  # Frame-rate independent exponential decay: two half-steps match one full COAST_SLOW step
  q0 = v.eye.orient
  V.coast!(v, t + 0.07 + V.COAST_SLOW / 2)
  V.coast!(v, t + 0.07 + V.COAST_SLOW)
  total = 0.4 * hypot(800.0, 400.0) * V.COAST_SLOW * (1 - exp(-1))
  axis = (0.0, -400.0 / hypot(800.0, 400.0), -800.0 / hypot(800.0, 400.0))
  @test all(isapprox.(v.eye.orient, Scenes.qnorm(Scenes.qmul(q0, Scenes.qaxis(axis, total))), atol=1e-10))
  @test all(isapprox.(v.coast, (800.0, 400.0) ./ ℯ))
  # Stops by itself after enough time
  V.coast!(v, t + 10.0)
  @test v.coast == (0.0, 0.0) && v.coast_kind == :none

  # Over the top pole it tumbles smoothly without clamping vertical coast speed
  v.eye = Scenes.Eye((0.0, 0.0, 0.0), 35.0, 80.0, 120.0, 35.0)
  v.moves = [(t, 0.0, 0.0), (t + 0.05, 20.0, 120.0)]
  V.let_go!(v, :turn, pivot, t + 0.05)
  V.coast!(v, t + 0.12)
  _, up_over, _ = Scenes.axes(v.eye)
  @test up_over[3] < 0 && v.coast[2] > 0 && v.coast[1] > 0
  # Code moving v.eye stops the coast immediately
  v.eye = Scenes.Eye((0.0, 0.0, 0.0), 0.0, 22.0, 120.0, 35.0)
  V.coast!(v, t + 0.6)
  @test v.coast == (0.0, 0.0) && v.coast_kind == :none && v.eye.turn == 0.0

  # Flick speed is capped at COAST_FASTEST; still-before-release and too-short drags don't coast
  v.moves = [(t, 0.0, 0.0), (t + 0.03, 200.0, 0.0)]
  V.let_go!(v, :turn, pivot, t + 0.03)
  @test v.coast[1] ≈ V.COAST_FASTEST
  V.stop_coast!(v)
  v.moves = [(t, 0.0, 0.0), (t + 0.05, 20.0, 0.0)]
  V.let_go!(v, :turn, pivot, t + 0.05 + 2V.COAST_STILL)
  @test v.coast == (0.0, 0.0)
  v.moves = [(t, 0.0, 0.0), (t + V.COAST_SHORTEST / 2, 20.0, 0.0)]
  V.let_go!(v, :turn, pivot, t + V.COAST_SHORTEST / 2)
  @test v.coast == (0.0, 0.0)

  # Pan coast moves the pivot across the view without turning
  v.eye = Scenes.Eye((0.0, 0.0, 0.0), 35.0, 22.0, 120.0, 35.0)
  size = (v.area[3], v.area[4])
  v.moves = [(t, 0.0, 0.0)]
  foreach(k -> V.moved_by!(v, t + k / 100, 2.0, -1.0), 1:5)
  V.let_go!(v, :move, pivot, t + 0.05)
  @test v.coast_kind == :move && all(isapprox.(v.coast, (200.0, -100.0)))
  turn_before, was = v.eye.turn, Scenes.at(v.eye, size, pivot)[1:2]
  V.coast!(v, t + 0.05 + V.COAST_SLOW)
  went = Scenes.at(v.eye, size, pivot)[1:2] .- was
  @test v.eye.turn == turn_before
  @test all(isapprox.(went, (200.0, -100.0) .* (V.COAST_SLOW * (1 - exp(-1))), atol=0.05))
  V.stop_coast!(v)
  @test v.coast == (0.0, 0.0) && v.coast_kind == :none
end

@testset "ground grid hides when viewing from underside" begin
  v = V.DesignView(area=(0.0, 0.0, 800.0, 600.0))
  # Perspective: above z = 0 shows grid; at or below z = 0 hides it
  v.eye = Scenes.Eye((0.0, 0.0, 0.0), 35.0, 22.0, 200.0, 32.0)
  @test V.show_grid(v)
  v.eye = Scenes.Eye((0.0, 0.0, 0.0), 35.0, -5.0, 200.0, 32.0)
  @test !V.show_grid(v)
  v.eye = Scenes.Eye((0.0, 0.0, 50.0), 35.0, -30.0, 200.0, 32.0)   # eye z = 50 - 100 = -50 < 0
  @test !V.show_grid(v)
  v.eye = Scenes.Eye((0.0, 0.0, 50.0), 35.0, -5.0, 200.0, 32.0)    # eye z = 50 - 17.4 > 0
  @test V.show_grid(v)
  # Orthographic: positive tilt shows grid; zero or negative tilt hides it
  v.eye = Scenes.Eye((0.0, 0.0, 50.0), 35.0, 10.0, 200.0, 0.0)
  @test V.show_grid(v)
  v.eye = Scenes.Eye((0.0, 0.0, 50.0), 35.0, -10.0, 200.0, 0.0)
  @test !V.show_grid(v)
  v.eye = Scenes.Eye((0.0, 0.0, 0.0), 35.0, 0.0, 200.0, 0.0)
  @test !V.show_grid(v)
  # With no grid, the picture reaches the corner of the design farthest from the eye's target, which
  # can be neither the low corner nor the high one. Seen from below, the near plane cut the design.
  @test V.farthest((0.0, 0.0, 0.0), (100.0, 100.0, 100.0), (0.0, 100.0, 50.0)) ≈ 150.0
  @test V.farthest((0.0, 0.0, 0.0), (100.0, 100.0, 100.0), (50.0, 50.0, 50.0)) ≈ sqrt(3 * 50.0^2)
end

@testset "quaternion trackball avoids gimbal lock" begin
  size = (800.0, 600.0)
  pivot = (10.0, -5.0, 3.0)

  # Level quaternion axes match spherical trig for arbitrary (turn, tilt)
  for (t, p) in ((0.0, 0.0), (-35.0, 28.0), (-90.0, 0.0), (180.0, -45.0), (-90.0, 90.0), (45.0, -90.0))
    r, u, b = Scenes.axes(Scenes.Eye((0.0, 0.0, 0.0), t, p, 200.0, 32.0))
    st, ct = sincosd(t)
    sp, cp = sincosd(p)
    back = (cp * ct, cp * st, sp)
    right = (-st, ct, 0.0)
    up = Scenes.cross(back, right)
    @test all(isapprox.(r, right, atol=1e-12))
    @test all(isapprox.(u, up, atol=1e-12))
    @test all(isapprox.(b, back, atol=1e-12))
  end

  # Pitching past +90° (north pole) crosses smoothly into the back hemisphere with no clamp, keeping pivot pinned
  e0 = Scenes.Eye((0.0, 0.0, 0.0), 0.0, 80.0, 200.0, 32.0)
  was = Scenes.at(e0, size, pivot)[1:2]
  e1 = Scenes.turned(e0, size, 0.0, 20.0, pivot)
  r1, u1, b1 = Scenes.axes(e1)
  @test all(isapprox.(r1, (0.0, 1.0, 0.0), atol=1e-12))
  @test u1[3] < 0 && b1[1] < 0 && b1[3] > 0
  @test all(isapprox.(Scenes.at(e1, size, pivot)[1:2], was, atol=1e-6))

  # Pitching past -90° (south pole) also crosses smoothly
  e_s = Scenes.turned(Scenes.Eye((0.0, 0.0, 0.0), 0.0, -80.0, 200.0, 32.0), size, 0.0, -20.0, (0.0, 0.0, 0.0))
  _, u_s, b_s = Scenes.axes(e_s)
  @test u_s[3] < 0 && b_s[1] < 0 && b_s[3] < 0

  # Horizontal drag directly AT the north pole (+90°) tilts sideways round camera's current up, not in-plane round world Z
  top = Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 200.0, 32.0)
  r_top, u_top, _ = Scenes.axes(top)
  tilted = Scenes.turned(top, size, -20.0, 0.0, (0.0, 0.0, 0.0))
  r_p, u_p, b_p = Scenes.axes(tilted)
  @test all(isapprox.(u_p, u_top, atol=1e-12))
  @test Scenes.dot(b_p, r_top) ≈ -sind(20.0) && b_p[3] ≈ cosd(20.0)
  @test r_p[3] ≈ sind(20.0)

  # Full 360° vertical tumble returns to the starting orientation
  e = Scenes.Eye((0.0, 0.0, 0.0), -35.0, 28.0, 200.0, 32.0)
  q_start = e.orient
  for _ in 1:36
    e = Scenes.turned(e, size, 0.0, 10.0, (0.0, 0.0, 0.0))
  end
  @test all(isapprox.(e.orient, q_start, atol=1e-12))

  # fit, moved, nearer, and perspective/ortho toggle preserve rolled orientation
  rolled = Scenes.turned(Scenes.turned(Scenes.Eye(), size, -30.0, 25.0, (0.0, 0.0, 0.0)), size, 20.0, -15.0, (0.0, 0.0, 0.0))
  @test Scenes.fit(rolled, ((-10.0, -10.0, -10.0), (10.0, 10.0, 10.0)), size).orient == rolled.orient
  @test Scenes.moved(rolled, size, (25.0, -10.0)).orient == rolled.orient
  @test Scenes.nearer(rolled, size, 1.5, (0.0, 0.0, 0.0)).orient == rolled.orient
  @test V.flat_or_deep(rolled, size).orient == rolled.orient
end

@testset "stage evicts stale GPU buffers and DesignView drops CPU duplicates" begin
  s = V.GLs.Stage()
  if s === nothing
    @info "This computer gave no OpenGL context, so stage eviction isn't checked"
  else
    try
      tri = Float32[0, 0, 0, 0, 0, 1, 1,  10, 0, 0, 0, 0, 1, 1,  0, 10, 0, 0, 0, 1, 1]
      a = V.GLs.Solid((:solid, 1), tri, (0.7f0, 0.7f0, 0.7f0, 1f0))
      b = V.GLs.Solid((:solid, 2), tri, (0.7f0, 0.7f0, 0.7f0, 1f0))
      eye = Scenes.Eye()
      # Frame 1 draws `a` with read=true; `s.pixels` is populated and `a` is cached on GPU
      V.GLs.picture!(s, 16, 16, eye, Any[a], (0f0, 0f0, 0f0); read=true)
      @test haskey(s.kept, (:solid, 1)) && !isempty(s.pixels)
      buf1 = s.kept[(:solid, 1)].buffer
      vao1 = hasproperty(s.kept[(:solid, 1)], :vao) ? s.kept[(:solid, 1)].vao : nothing
      # Frame 2 keeps `a` and adds `b` with read=false; `a` reuses its GPU handles and `s.pixels` is released
      V.GLs.picture!(s, 16, 16, eye, Any[a, b], (0f0, 0f0, 0f0); read=false)
      @test s.kept[(:solid, 1)].buffer == buf1 && (vao1 === nothing || s.kept[(:solid, 1)].vao == vao1)
      @test haskey(s.kept, (:solid, 2)) && isempty(s.pixels)
      # Frame 3 drops `a` (e.g. replaced body or changed zoom axis); `a` is evicted immediately instead of waiting 120 frames
      V.GLs.picture!(s, 16, 16, eye, Any[b], (0f0, 0f0, 0f0); read=false)
      @test !haskey(s.kept, (:solid, 1)) && haskey(s.kept, (:solid, 2))
      # DesignView.shape_data avoids CPU copies once a shape's solid and edges are on the stage
      pts = [(0.0, 0.0, 0.0), (10.0, 0.0, 0.0), (0.0, 10.0, 0.0)]
      nrms = [(0.0, 0.0, 1.0), (0.0, 0.0, 1.0), (0.0, 0.0, 1.0)]
      sh = Scenes.Shape("Box", pts, [(1, 2, 3)], nrms, [1])
      v = V.DesignView()
      v.stage = s
      arr = V.shape_data(v, sh, true)
      @test !isempty(arr.solid) && haskey(v.data, sh)
      V.GLs.picture!(s, 16, 16, eye, Any[
        V.GLs.Solid((:solid, objectid(sh)), arr.solid, (0.7f0, 0.7f0, 0.7f0, 1f0)),
        V.GLs.Lines((:edges, objectid(sh)), arr.lines, (0.1f0, 0.1f0, 0.1f0, 1f0), 1f0),
      ], (0f0, 0f0, 0f0); read=false)
      empty!(v.data)
      cached = V.shape_data(v, sh, true)
      @test cached.solid === V.EMPTY_F32 && cached.lines === V.EMPTY_F32 && isempty(v.data)
      v.stage = nothing
    finally
      V.GLs.drop!(s)
    end
  end
end

@testset "thin 2 mm sheet hides ribs and inner edges behind it at grazing angles" begin
  s = V.GLs.Stage()
  if s === nothing
    @info "This computer gave no OpenGL context, so thin-sheet edge occlusion isn't checked"
  else
    try
      quad(x0, x1, y0, y1, z, nx, ny, nz, face) = Float32[
        x0, y0, z, nx, ny, nz, face,  x1, y0, z, nx, ny, nz, face,  x1, y1, z, nx, ny, nz, face,
        x0, y0, z, nx, ny, nz, face,  x1, y1, z, nx, ny, nz, face,  x0, y1, z, nx, ny, nz, face,
      ]
      # A 10 m x 4 m x 2 mm bright plate at z = 0 (face 1) with an inner face at z = -2 mm (face 2)
      plate_tris = vcat(
        quad(-5000, 5000, -2000, 2000, 0, 0, 0, 1, 1),
        quad(-5000, 5000, -2000, 2000, -2, 0, 0, -1, 2),
      )
      # One rib sitting flush 2 mm behind the outer skin (at z = -2 mm), including a perpendicular web
      # extending back to z = -300 mm: in orthographic mode, pixel-center depth extrapolation on the steep
      # web would beat the 2 mm plate on partial-coverage MSAA samples unless solid depth is per-sample.
      vquad(x, y0, y1, z0, z1, nx, ny, nz, face) = Float32[
        x, y0, z0, nx, ny, nz, face,  x, y1, z0, nx, ny, nz, face,  x, y1, z1, nx, ny, nz, face,
        x, y0, z0, nx, ny, nz, face,  x, y1, z1, nx, ny, nz, face,  x, y0, z1, nx, ny, nz, face,
      ]
      rib_tris = vcat(
        quad(-50, 50, -2000, 2000, -2, 0, 0, 1, 1),
        vquad(-50, -2000, 2000, -300, -2, -1, 0, 0, 2),
        vquad(50, -2000, 2000, -300, -2, 1, 0, 0, 3),
        vquad(-400, -2000, 2000, -300, -2, 1, 0, 0, 4),
      )
      rib_edges = Float32[
        -50, -1800, -2, -50, 1800, -2,
         50, -1800, -2,  50, 1800, -2,
       -400, -1800, -2, -400, 1800, -2,
      ]
      rib_faces = Float32[1, 2, 1, 3, 4, 4]
      # Plate's own inner edge 2 mm behind its outer face (same owner, different face ids 2 and 3)
      plate_inner_edge = Float32[-1000, -1800, -2, -1000, 1800, -2]
      plate_inner_faces = Float32[2, 3]
      # Plate's own visible front seam edge at z = 0 (face 1 and face 4)
      plate_front_edge = Float32[1500, -1800, 0, 1500, 1800, 0]
      plate_front_faces = Float32[1, 4]

      plate_solid = V.GLs.Solid((:solid, :plate), plate_tris, (0.9f0, 0.2f0, 0.2f0, 1f0))
      rib_solid = V.GLs.Solid((:solid, :rib), rib_tris, (0.5f0, 0.5f0, 0.5f0, 1f0))
      black = (0.02f0, 0.02f0, 0.02f0, 1f0)
      green = (0.05f0, 0.95f0, 0.05f0, 1f0)
      things = Any[
        plate_solid,
        rib_solid,
        V.GLs.Lines((:edges, :rib), rib_edges, black, 3f0; owner=(:solid, :rib), faces=rib_faces),
        V.GLs.Lines((:edges, :plate_inner), plate_inner_edge, black, 3f0; owner=(:solid, :plate), faces=plate_inner_faces),
        V.GLs.Lines((:edges, :plate_front), plate_front_edge, green, 3f0; owner=(:solid, :plate), faces=plate_front_faces),
      ]

      # What draws it, when that's OpenGL. A Mac has Metal.
      renderer = Sys.isapple() ? "" : begin
        was = V.GLs.current()
        V.GLs.setcurrent(s.cgl)
        name = unsafe_string(V.GLs.glGetString(V.GLs.GL_RENDERER))
        V.GLs.setcurrent(was)
        name
      end
      # Shallow 30 deg grazing angle from 25 m away (like viewing the 21 m ship hull from below)
      w, h = 256, 256
      for wide in (35.0, 0.0)
        eye = Scenes.Eye((0.0, 0.0, 0.0), 0.0, 30.0, wide > 0 ? 25000.0 : 12000.0, wide)
        px = V.GLs.picture!(s, w, h, eye, things, (0.2f0, 0.4f0, 0.9f0); reach=15000.0, read=true)
        # Count pixels on the plate that turned black (bleeding hidden rib or inner edge) vs green (visible front edge)
        black_on_plate = 0
        green_on_plate = 0
        red_on_plate = 0
        for y in 1:h, x in 1:w
          idx = 4 * ((y - 1) * w + (x - 1))
          r, g, b = px[idx+1], px[idx+2], px[idx+3]
          if r > 120 && g < 80 && b < 80
            red_on_plate += 1
          elseif g > 150 && r < 100
            green_on_plate += 1
          elseif r < 40 && g < 40 && b < 40
            black_on_plate += 1
          end
        end
        @test red_on_plate > 500
        # Mesa 22's renderer for a computer with no graphics card gives each sample of a pixel the depth of one of them,
        # where a shader writes the depth. So an edge just behind a thin sheet shows there when far things look smaller.
        if wide > 0 && occursin("llvmpipe", renderer)
          @test_skip black_on_plate == 0
        else
          @test black_on_plate == 0
        end
        @test green_on_plate > 15
      end
    finally
      V.GLs.drop!(s)
    end
  end
end

@testset "Lines depth modes and GPU polyline dashing" begin
  @test V.GLs.Lines(:a, Float32[0, 0, 0, 1, 0, 0], (1f0, 1f0, 1f0, 1f0), 1f0; hidden=true).depth == :less
  @test V.GLs.Lines(:b, Float32[0, 0, 0, 1, 0, 0], (1f0, 1f0, 1f0, 1f0), 1f0; hidden=false).depth == :none
  s = V.GLs.Stage()
  if s === nothing
    @info "This computer gave no OpenGL context, so Lines depth/dash modes aren't checked"
  else
    try
      quad(x0, x1, y0, y1, z, face) = Float32[
        x0, y0, z, 0, 0, 1, face,  x1, y0, z, 0, 0, 1, face,  x1, y1, z, 0, 0, 1, face,
        x0, y0, z, 0, 0, 1, face,  x1, y1, z, 0, 0, 1, face,  x0, y1, z, 0, 0, 1, face,
      ]
      plate = V.GLs.Solid((:solid, :front), quad(-20, 20, -20, 20, 0, 1), (0.85f0, 0.2f0, 0.2f0, 1f0))
      # A multi-segment connected polyline behind the plate at z = -5 (40 segments of 0.5 mm each = 20 mm)
      poly = Float32[]
      for i in 0:39
        append!(poly, (-10f0 + 0.5f0 * i, 0f0, -5f0, -10f0 + 0.5f0 * (i + 1), 0f0, -5f0))
      end
      poly_faces = fill(2f0, 80)
      eye = Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 40.0, 0.0)
      w, h = 200, 200
      count_green(px) = count(1:w) do x
        idx = 4 * ((h ÷ 2) * w + (x - 1))
        px[idx+2] > 170 && px[idx+1] < 100
      end
      green = (0.05f0, 0.95f0, 0.05f0, 1f0)
      # depth=:less hides the occluded polyline completely
      px_less = V.GLs.picture!(s, w, h, eye, Any[plate, V.GLs.Lines(:poly, poly, green, 3f0; depth=:less, owner=(:solid, :front), faces=poly_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
      @test count_green(px_less) == 0
      # depth=:none draws the full solid polyline unoccluded
      px_none = V.GLs.picture!(s, w, h, eye, Any[plate, V.GLs.Lines(:poly, poly, green, 3f0; depth=:none, owner=(:solid, :front), faces=poly_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
      n_solid = count_green(px_none)
      @test n_solid > 80
      # depth=:greater with dash draws the occluded polyline dashed continuously across its 40 tiny segments
      px_dash = V.GLs.picture!(s, w, h, eye, Any[plate, V.GLs.Lines(:poly, poly, green, 3f0; depth=:greater, dash=(6f0, 6f0), owner=(:solid, :front), faces=poly_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
      n_dash = count_green(px_dash)
      @test 0.30 * n_solid < n_dash < 0.70 * n_solid
      # A front visible edge on face 1 is drawn by :less and NOT double-drawn by :greater
      front_edge = Float32[-10, 5, 0, 10, 5, 0]
      front_faces = Float32[1, 3]
      px_front_greater = V.GLs.picture!(s, w, h, eye, Any[plate, V.GLs.Lines(:fedge, front_edge, green, 3f0; depth=:greater, dash=(6f0, 6f0), owner=(:solid, :front), faces=front_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
      n_front_greater = count(1:w) do x
        # y corresponding to y_world = 5
        idx = 4 * ((h ÷ 2 - 25) * w + (x - 1))
        px_front_greater[idx+2] > 170 && px_front_greater[idx+1] < 100
      end
      @test n_front_greater == 0
    finally
      V.GLs.drop!(s)
    end
  end
end

@testset "visual styles rendering, picking, right-click menu, and agent API" begin
  @test [s[1] for s in V.VISUAL_STYLES] == [:shaded_edges, :shaded, :wireframe, :shaded_hidden, :translucent]
  @test [s[3] for s in V.VISUAL_STYLES] == ["Shaded with edges", "Shaded", "Wireframe", "Shaded with hidden edges", "Translucent"]
  @test all(s -> V.Ink.own(s[2]) !== nothing, V.VISUAL_STYLES)

  # Build a simple 10x10x10 box shape
  corners = [(0, 0, 0), (10, 0, 0), (10, 10, 0), (0, 10, 0), (0, 0, 10), (10, 0, 10), (10, 10, 10), (0, 10, 10)]
  sides = [((1, 4, 3, 2), (0, 0, -1)), ((5, 6, 7, 8), (0, 0, 1)), ((1, 2, 6, 5), (0, -1, 0)),
           ((2, 3, 7, 6), (1, 0, 0)), ((3, 4, 8, 7), (0, 1, 0)), ((4, 1, 5, 8), (-1, 0, 0))]
  points, normals, tris = [], [], []
  for (around, out) in sides
    n = length(points)
    append!(points, corners[collect(around)])
    append!(normals, fill(out, 4))
    push!(tris, (n + 1, n + 2, n + 3), (n + 1, n + 3, n + 4))
  end
  box = Scenes.read_glb(glb(["Box" => [("Box", Scenes.PLAIN, points, normals, tris)]]))[1][1]
  m = Models.Model("styles.sc")
  m.shapes = [box]
  v = V.DesignView(model=m, area=(0.0, 0.0, 400.0, 300.0))
  v.eye = Scenes.fit(Scenes.Eye((5.0, 5.0, 5.0), -35.0, 28.0, 100.0, 32.0), Scenes.box(m.shapes), (400.0, 300.0))
  t = theme()

  was_default = V.VISUAL_STYLE[]
  try
    @test V.visual_style(v) == :shaded_edges

    body_solids(list) = [x for x in list if x isa V.GLs.Solid]
    body_edges(list) = [x for x in list if x isa V.GLs.Lines && x.key == (:edges, objectid(box))]

    # Shaded with edges: opaque solid + 1 visible depth-tested edge pass
    V.visual_style!(v, :shaded_edges)
    l_se = V.things(v, (400.0, 300.0), 1.0, t)
    @test length(body_solids(l_se)) == 1 && !only(body_solids(l_se)).bare && !only(body_solids(l_se)).through
    @test length(body_edges(l_se)) == 1 && only(body_edges(l_se)).depth == :less && only(body_edges(l_se)).dash == (0f0, 0f0)

    # Shaded: opaque solid + no body edge pass
    V.visual_style!(v, :shaded)
    l_s = V.things(v, (400.0, 300.0), 1.0, t)
    @test length(body_solids(l_s)) == 1 && !only(body_solids(l_s)).bare && !only(body_solids(l_s)).through
    @test isempty(body_edges(l_s))

    # Wireframe: bare solid + unoccluded edges (tinted on body pick)
    V.visual_style!(v, :wireframe)
    @test V.VISUAL_STYLE[] == :wireframe
    l_w = V.things(v, (400.0, 300.0), 1.0, t)
    @test length(body_solids(l_w)) == 1 && only(body_solids(l_w)).bare && !only(body_solids(l_w)).through
    @test length(body_edges(l_w)) == 1 && only(body_edges(l_w)).depth == :none
    wire_idle = only(body_edges(l_w)).colour
    v.picked = Any[(kind=:body, of="Box", n=0, at=(5.0, 5.0, 5.0))]
    wire_picked = only(body_edges(V.things(v, (400.0, 300.0), 1.0, t))).colour
    @test wire_picked != wire_idle
    empty!(v.picked)

    # Shaded with hidden edges: opaque solid + visible (:less solid) + hidden (:greater dashed) sharing the same key
    V.visual_style!(v, :shaded_hidden)
    l_sh = V.things(v, (400.0, 300.0), 1.0, t)
    @test length(body_solids(l_sh)) == 1 && !only(body_solids(l_sh)).bare && !only(body_solids(l_sh)).through
    es = body_edges(l_sh)
    @test length(es) == 2
    @test es[1].depth == :less && es[1].dash == (0f0, 0f0)
    @test es[2].depth == :greater && es[2].dash[1] > 0 && es[2].dash[2] > 0
    @test es[1].key == es[2].key

    # Translucent: semi-transparent through solid + body edges
    V.visual_style!(v, :translucent)
    l_tr = V.things(v, (400.0, 300.0), 1.0, t)
    @test length(body_solids(l_tr)) == 1 && !only(body_solids(l_tr)).bare && only(body_solids(l_tr)).through
    @test isapprox(only(body_solids(l_tr)).colour[4], Float32(V.TRANSLUCENT), atol=1e-4)
    @test length(body_edges(l_tr)) == 1 && only(body_edges(l_tr)).depth == :less

    # Wireframe picking: an occluded back edge (0, 10, 5) is pickable in wireframe, occluded by front face in shaded_edges
    back_pt = Scenes.at(v.eye, (400.0, 300.0), (0.0, 10.0, 5.0))[1:2]
    V.visual_style!(v, :shaded_edges)
    u_shaded = V.under(v, back_pt)
    @test u_shaded !== nothing && u_shaded.kind == :face
    V.visual_style!(v, :wireframe)
    u_wire = V.under(v, back_pt)
    @test u_wire !== nothing && u_wire.kind == :edge && isapprox(u_wire.at[1], 0.0, atol=0.5) && isapprox(u_wire.at[2], 10.0, atol=0.5)

    # Right-click menu exposes Visual Style submenu with all 5 styles and ticks the active one
    items = RightMenu.seen_items(v)
    vs_menu = only(it for it in items if it.name == "Visual Style")
    @test [it.name for it in vs_menu.items] == ["Shaded with edges", "Shaded", "Wireframe", "Shaded with hidden edges", "Translucent"]
    @test [it.ticked for it in vs_menu.items] == [false, false, true, false, false]
    vs_menu.items[4].act()
    @test V.visual_style(v) == :shaded_hidden

    # Agent style parser resolves canonical keys and display labels
    @test CadAgent.parse_style("shaded_edges") == :shaded_edges
    @test CadAgent.parse_style("Shaded with edges") == :shaded_edges
    @test CadAgent.parse_style("shaded") == :shaded
    @test CadAgent.parse_style("Wireframe") == :wireframe
    @test CadAgent.parse_style("shaded_hidden") == :shaded_hidden
    @test CadAgent.parse_style("Shaded with hidden edges") == :shaded_hidden
    @test CadAgent.parse_style("translucent") == :translucent
    @test CadAgent.parse_style("nonexistent") === nothing
  finally
    V.VISUAL_STYLE[] = was_default
  end
end

@testset "Model.properties caches per version/data and invalidates on change" begin
  m = Models.Model("cached.sc")
  @test Models.properties(m) === nothing
  m.properties = JSON.Object(
    "total" => JSON.Object("mass_g" => 42.0, "volume_mm3" => 1000.0, "area_mm2" => 600.0),
    "bodies" => Any[JSON.Object("name" => "Body1", "mass_g" => 42.0, "volume_mm3" => 1000.0, "area_mm2" => 600.0)],
  )
  p1 = Models.properties(m)
  p2 = Models.properties(m)
  @test p1 !== nothing && p1 === p2 && p1.mass_g == 42.0
  # Replacing properties invalidates the cache even without bumping m.version
  m.properties = JSON.Object(
    "total" => JSON.Object("mass_g" => 84.0, "volume_mm3" => 2000.0, "area_mm2" => 1200.0),
    "bodies" => Any[JSON.Object("name" => "Body1", "mass_g" => 84.0, "volume_mm3" => 2000.0, "area_mm2" => 1200.0)],
  )
  p3 = Models.properties(m)
  @test p3 !== p1 && p3.mass_g == 84.0
end

@testset "command labels and forms handle id-only catalog entries" begin
  m = Models.Model("bare.sc")
  m.commands["solid.fillet"] = JSON.Object("id" => "solid.fillet")
  m.commands["sketch.create"] = JSON.Object("id" => "sketch.create")
  v = V.DesignView(model=m)
  @test V.command_label(v, "solid.fillet") == "Fillet"
  @test V.command_tip(v, "solid.fillet") == "Fillet (F)"
  @test V.command_icon(v, "solid.fillet") == "fillet"
  @test V.command_tip(v, "sketch.create") == "New Sketch"
  @test RightMenu.command(v, "solid.fillet").name == "Fillet"
  # A form spec falls back to `described` for its help text and label when the catalog entry omits them
  s = Commands.spec(JSON.Object("id" => "solid.thread"),
    JSON.Object("label" => "Thread", "params" => "face: cylindrical",
      "input" => JSON.Object("required" => Any["face"], "properties" => JSON.Object(
        "face" => JSON.Object("type" => "array")))))
  @test s.title == "Thread" && s.help == "face: cylindrical"
  @test any(f -> f.key == "face" && f.kind == :face, s.fields)
end

@testset "thin-walled curved shells are cut finer even with a large bounding box" begin
  # Build a closed curved trough shell (length L along X, radius R in YZ, wall thickness t)
  curved_shell(L, R, t; n=16) = begin
    pts = Scenes.Vec3[]
    tris = NTuple{3,Int}[]
    nrms = Scenes.Vec3[]
    faces = Int[]
    add_tri!(a, b, c, na, nb, nc, f) = begin
      ia = (push!(pts, a); length(pts))
      ib = (push!(pts, b); length(pts))
      ic = (push!(pts, c); length(pts))
      push!(tris, (ia, ib, ic))
      push!(nrms, na, nb, nc)
      push!(faces, f)
    end
    add_quad!(a, b, c, d, na, nb, nc, nd, f) = (add_tri!(a, b, c, na, nb, nc, f); add_tri!(a, c, d, na, nc, nd, f))
    p_ring(r, x, θ) = (x, r * sin(θ), -r * cos(θ))
    n_out(θ) = (0.0, sin(θ), -cos(θ))
    for i in 1:n
      θ0 = -π/2 + π * (i - 1) / n
      θ1 = -π/2 + π * i / n
      no0, no1 = n_out(θ0), n_out(θ1)
      ni0, ni1 = .-no0, .-no1
      # Outer curved wall (face 1)
      add_quad!(p_ring(R, 0.0, θ0), p_ring(R, L, θ0), p_ring(R, L, θ1), p_ring(R, 0.0, θ1), no0, no0, no1, no1, 1)
      # Inner curved wall (face 2)
      add_quad!(p_ring(R - t, 0.0, θ1), p_ring(R - t, L, θ1), p_ring(R - t, L, θ0), p_ring(R - t, 0.0, θ0), ni1, ni1, ni0, ni0, 2)
      # End caps at x = 0 (face 3) and x = L (face 4)
      add_quad!(p_ring(R, 0.0, θ1), p_ring(R - t, 0.0, θ1), p_ring(R - t, 0.0, θ0), p_ring(R, 0.0, θ0),
                (-1.0, 0.0, 0.0), (-1.0, 0.0, 0.0), (-1.0, 0.0, 0.0), (-1.0, 0.0, 0.0), 3)
      add_quad!(p_ring(R, L, θ0), p_ring(R - t, L, θ0), p_ring(R - t, L, θ1), p_ring(R, L, θ1),
                (1.0, 0.0, 0.0), (1.0, 0.0, 0.0), (1.0, 0.0, 0.0), (1.0, 0.0, 0.0), 4)
    end
    # Top rims closing the shell at θ = -π/2 (face 5) and θ = +π/2 (face 6)
    add_quad!(p_ring(R, 0.0, -π/2), p_ring(R - t, 0.0, -π/2), p_ring(R - t, L, -π/2), p_ring(R, L, -π/2),
              (0.0, 0.0, 1.0), (0.0, 0.0, 1.0), (0.0, 0.0, 1.0), (0.0, 0.0, 1.0), 5)
    add_quad!(p_ring(R, L, π/2), p_ring(R - t, L, π/2), p_ring(R - t, 0.0, π/2), p_ring(R, 0.0, π/2),
              (0.0, 0.0, 1.0), (0.0, 0.0, 1.0), (0.0, 0.0, 1.0), (0.0, 0.0, 1.0), 6)
    Scenes.Shape("Shell", pts, tris, nrms, faces)
  end

  # A 20 m x 4 m x 2 m curved ship-hull shell with a 2 mm wall has a huge bounding box (min side 2 m),
  # yet its wall thickness is only 2 mm while standard chord error is ~4.1 mm: it must be cut at "finest".
  hull = curved_shell(20000.0, 2000.0, 2.0)
  @test minimum(hull.high .- hull.low) > 1900.0
  @test Models.finer(hull) == "finest"

  # A 20 m curved shell with a 6 mm wall (wall/4 = 1.5 mm < standard 4.1 mm, >= fine 1.02 mm) gets "fine".
  mid_shell = curved_shell(20000.0, 2000.0, 6.0)
  @test Models.finer(mid_shell) == "fine"

  # A thick curved shell (200 mm wall on a 20 m body) needs no refinement beyond standard.
  thick_shell = curved_shell(20000.0, 2000.0, 200.0)
  @test Models.finer(thick_shell) === nothing

  # An open single-sided curved sheet (zero enclosed volume) isn't mistaken for a zero-thickness closed wall.
  pts = Scenes.Vec3[]
  tris = NTuple{3,Int}[]
  nrms = Scenes.Vec3[]
  faces = Int[]
  for i in 1:8
    θ0, θ1 = -π/2 + π * (i - 1) / 8, -π/2 + π * i / 8
    p00, p10 = (0.0, 2000.0 * sin(θ0), -2000.0 * cos(θ0)), (20000.0, 2000.0 * sin(θ0), -2000.0 * cos(θ0))
    p11, p01 = (20000.0, 2000.0 * sin(θ1), -2000.0 * cos(θ1)), (0.0, 2000.0 * sin(θ1), -2000.0 * cos(θ1))
    n0, n1 = (0.0, sin(θ0), -cos(θ0)), (0.0, sin(θ1), -cos(θ1))
    k = length(pts)
    append!(pts, (p00, p10, p11, p01))
    push!(tris, (k+1, k+2, k+3), (k+1, k+3, k+4))
    append!(nrms, (n0, n0, n1, n0, n1, n1))
    push!(faces, 1, 1)
  end
  open_sheet = Scenes.Shape("OpenSheet", pts, tris, nrms, faces)
  @test Models.finer(open_sheet) === nothing
end

if !Engines.available()
  @info "SolidCraft isn't on this Mac, so the finer-body check is skipped."
else
  @testset "a body that's thin for its size is cut finer" begin
    # A design of its own: a rod 4 mm across and 4 m long, and a block. At SolidCraft's usual quality the rod would have three sides.
    m = Models.open_design(joinpath(mktempdir(), "rod.sc"))
    try
      Models.change!(m, "solid.cylinder", JSON.Object("radius" => 2, "height" => 4000, "operation" => "new", "body_name" => "Rod"))
      Models.change!(m, "solid.box", JSON.Object("length" => 20, "width" => 20, "height" => 20, "corner" => Any[50, 0, 0], "body_name" => "Block"))
      Models.settle!(m)
      @test [s.name for s in m.shapes] == ["Rod", "Block"]
      p = Models.properties(m)
      @test p !== nothing && [b.name for b in p.bodies] == ["Rod", "Block"]
      @test !isempty(p.materials) && isapprox(p.materials[1].volume_mm3, p.volume_mm3, rtol=1e-4)
      @test isapprox(p.bodies[2].volume_mm3, 8000.0, rtol=1e-4)
      @test p.bodies[2].size_mm !== nothing && all(isapprox.(p.bodies[2].size_mm, (20.0, 20.0, 20.0), atol=1e-4))
      rod, block = m.shapes
      @test Models.finer(rod) == "finest" && Models.finer(block) === nothing
      # A side of a triangle that slants along the rod's wall stays near the wall: its middle is within a 20th of the
      # radius of it. With three or four sides round the rod, that middle would be 0.6 mm inside.
      from_axis(p) = hypot(p[1], p[2])
      slanting = [(rod.points[t[k]], rod.points[t[mod1(k + 1, 3)]]) for t in rod.triangles for k in 1:3 if rod.points[t[k]][3] != rod.points[t[mod1(k + 1, 3)]][3]]
      @test !isempty(slanting) && all(((a, b),) -> from_axis((a .+ b) ./ 2) > 1.9, slanting)
      @test length(rod.flat) == 3 && count(rod.flat) == 2 && length(rod.edges) == 2 && all(e -> e.closed, rod.edges)
      @test length(block.triangles) == 12 && length(block.flat) == 6 && length(block.edges) == 12
      # SolidCraft's command catalog carries labels and icons, and describe_command returns parameter schemas
      @test haskey(m.commands, "sketch.create") && get(m.commands["sketch.create"], "label", "") == "Create Sketch"
      @test haskey(m.commands["sketch.create"], "icon")
      v = V.DesignView(model=m)
      @test V.command_tip(v, "sketch.create") == "Create Sketch"
      @test V.command_tip(v, "solid.fillet") == "Fillet (F)"
      @test RightMenu.command(v, "sketch.create").name == "Create Sketch"
      V.open_form!(v, "solid.thread")
      Models.settle!(m)
      @test v.form !== nothing && v.form.spec.title == "Thread"
      @test any(f -> f.key == "face" && f.kind == :face, v.form.spec.fields)
      @test !isempty(v.form.spec.help)
    finally
      Models.close!(m)
    end
  end

  @testset "readonly open skips editor RPCs, caches commands, and patches uncached param overrides" begin
    dir = mktempdir()
    try
      # Build an uncached .sc design with one parameter `L = 20 mm` and an angle `A = 0 deg`
      sc_path = joinpath(dir, "param_box.sc")
      e = Engines.start(sc_path)
      Engines.ask(e, "parameters.add", JSON.Object("name" => "L", "expression" => "20 mm"))
      Engines.ask(e, "parameters.add", JSON.Object("name" => "A", "expression" => "0 deg"))
      Engines.ask(e, "solid.box", JSON.Object("length" => "L", "width" => 10, "height" => 10, "name" => "Block"))
      Engines.ask(e, "file.save", JSON.Object("path" => sc_path))
      Engines.stop!(e)

      # Strip cache/bodies.bin to simulate an uncached design file
      uncached = joinpath(dir, "uncached.sc")
      z = Models.Zips.contents(sc_path)
      keep = Tuple{String,Vector{UInt8}}[(en.name, Models.Zips.bytes(sc_path, en)) for en in z.entries if !Models.Zips.isfolder(en) && !startswith(en.name, "cache/")]
      Models.write_store_zip(uncached, keep)

      # effective_changes drops unchanged values including equivalent angle/length units
      @test isempty(Models.effective_changes(uncached, Dict("L" => "0.02 m", "A" => "0 rad")))
      @test Models.effective_changes(uncached, Dict("L" => "50 mm", "A" => "0 rad")) == Dict("L" => "50 mm")
      # patched_design_path patches uncached files and skips cached files
      p_uncached = Models.patched_design_path(uncached, dir, Dict("L" => "50 mm"))
      @test p_uncached !== nothing && isfile(p_uncached)
      @test Models.file_params(p_uncached)[1].expr == "50 mm"
      @test Models.patched_design_path(sc_path, dir, Dict("L" => "50 mm")) === nothing
      # Readonly open with override evaluates directly to L = 50 mm (volume = 50*10*10 = 5000 mm^3) and skips list_commands
      m = Models.open_design(uncached; changes=Dict("L" => "50 mm", "A" => "0 rad"), readonly=true)
      try
        Models.settle!(m)
        @test isempty(m.commands)
        @test Models.visual_ready(m) && Models.props_ready(m)
        p = Models.properties(m)
        @test p !== nothing && isapprox(p.volume_mm3, 5000.0, rtol=1e-4)
      finally
        Models.close!(m)
      end
      # Editor open populates and caches the command catalog across subsequent opens
      m1 = Models.open_design(uncached; readonly=false)
      try
        Models.settle!(m1)
        @test !isempty(m1.commands)
      finally
        Models.close!(m1)
      end
      m2 = Models.open_design(uncached; readonly=false)
      try
        @test !isempty(m2.commands)
        Models.settle!(m2)
      finally
        Models.close!(m2)
      end
    finally
      rm(dir, recursive=true, force=true)
    end
  end
end
