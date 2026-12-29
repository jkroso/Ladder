# julia --project=. test/video_scene_test.jl
@use Test: @test, @testset, @test_throws
@use Colors: red, green, blue
@use "../video/scene" Scene Camera Floor AreaLight Lathe Material Fur
@use "../video/scene" => Scenes
@use "../video/plane" Plane RadialGradient
@use "../video/video" Video bezier
@use "../video/video_draw" => Drawing
@use "../video/video_draw" pixels
@use "../video/metal_surface" => MetalSurface
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" Row width height GrowType
@use "github.com/jkroso/Units.jl" s

@testset "Radial shading on a plane" begin
  @test_throws ArgumentError RadialGradient((0,0), 1, :blue)
  @test_throws ArgumentError RadialGradient((0,0), 0, :blue, :white)
  v = Video((200px,100px,1s)) do t
    Plane(x=(-2,2), y=(-1,1), width=200px,
      RadialGradient((0,0), 1, "#ff0000", "#0000ff"))
  end
  frame = pixels(v[0s])
  @test red(frame[50,100]) > 0.95
  @test blue(frame[50,10]) > 0.95
  @test blue(frame[50,125]) ≈ 0.5 atol=0.04
  @test blue(frame[25,100]) ≈ 0.5 atol=0.04
  @test_throws ArgumentError RadialGradient((0,0), 1, :blue, :white, grain=-1)
  @test_throws ArgumentError RadialGradient((0,0), 1, :blue, :white, opacity=0.5, grain=0.1)
  # On a flat patch, grain must vary the grey without tinting or shifting it.
  background = Video((128px,128px,1s)) do t
    Plane(width=128px, RadialGradient((0,0), 1, "#202020", "#202020", grain=0.08))
  end
  patch = pixels(background[0s])
  @test patch == pixels(background[1s])
  @test all(c -> red(c) == green(c) == blue(c), patch)
  levels = 255 .* red.(patch)
  @test minimum(levels) < 32 < maximum(levels)
  @test 0.3 < sum(abs, levels .- 32) / length(patch) < 1.5
  @test 255 * sum(red, patch) / length(patch) ≈ 32 atol=0.15
end

@testset "Curved strands and per-frame sampling" begin
  dye = Material((0.23,0.1,0.04))
  guide(i) = ((0,0,0), (0,0.5,0.1), (0,1,0.3))
  hairs(seed) = Fur(guide, 1, material=dye, radius=0.01, spread=0.04, strands=3, seed=seed)
  @test_throws ArgumentError Fur(guide, 0, material=dye, radius=0.01, spread=0.04)
  @test_throws ArgumentError Fur(guide, 1, material=dye, radius=-1, spread=0.04)
  @test_throws ArgumentError Fur(guide, 1, material=dye, radius=0.01, spread=0.04, taper=1.1)
  function mesh(fur)
    positions, directions = Float32[], Float32[]
    Scenes.mesh!(positions,directions,fur)
    positions, directions
  end
  fur = hairs(7)
  points, normals = mesh(fur)
  @test length(points) == length(normals) == 3 * 4 * 4 * 2 * 9
  @test all(isfinite, points)
  @test all(n -> sum(abs2,n) ≈ 1, eachcol(reshape(normals,3,:)))
  @test mesh(hairs(7)) == (points,normals)
  @test first(mesh(hairs(8))) != points
  cam = Camera(position=(0,0.5,2), target=(0,0.5,0))
  light = AreaLight((1,2,-2), width=1)
  @test_throws ArgumentError Scene(cam, fur, light, bounces=-1)
  @test_throws ArgumentError Scene(cam, fur, light, environment=(0,0,-1))
  if Sys.isapple() && Scenes.Trace.traces(Scenes.Trace.card())
    frame(seed) = Scenes.picture(Scene(cam,fur,light, seed=seed, bounces=2, environment=(0.02,0.03,0.04)),96,96,4)
    a = frame(29)
    @test a === frame(29)
    @test a != frame(30)
    @test a == frame(29)
    @test a[1] >> 24 == 0xff
  end
end

@testset "Camera, timing and turned surfaces" begin
  move = bezier(0.38, 0, 0.21, 1)
  @test move(0) == 0 && move(1) == 1
  @test move(0.34625) ≈ 0.5 atol=1e-7
  @test_throws ArgumentError bezier(-1,0,0,1)
  @test_throws ArgumentError Camera(position=(0,0,0))
  @test_throws ArgumentError Camera(position=(0,0,2), focus=(0,0,3))
  camera = Camera(position=(0,1,4), target=(0,1,0), lens=0.02, focus=(0,1,1))
  @test camera.focus == 3
  material = Material((0.85,0.02,0.01), coat=0.2)
  @test_throws ArgumentError Lathe([(0,0),(0,1)], material=material)
  cylinder = Lathe([(0,0),(1,0),(1,2),(0,2)], material=material, segments=16)
  points, normals = Float32[], Float32[]
  Scenes.mesh!(points, normals, cylinder)
  @test length(points) == length(normals) == 16 * 4 * 9
  @test all(isfinite, normals)
  @test all(n -> sum(abs2,n) ≈ 1, eachcol(reshape(normals,3,:)))
  @test_throws ArgumentError Scene(camera, cylinder)
  lamp = AreaLight((0,4,3), width=3)
  @test_throws ArgumentError Scene(camera, lamp)
  @test_throws ArgumentError Scene(camera, cylinder, lamp, samples=0)
  if Sys.isapple() && Scenes.Trace.traces(Scenes.Trace.card())
    film = Video((160px,90px,1s)) do t
      Scene(camera, cylinder, Floor(material=material), lamp, samples=4)
    end
    frame = pixels(film[0s])
    @test red(frame[45,80]) > 2green(frame[45,80])
    # Replace the cached picture. Rendering the same pose again must not
    # introduce fresh grain, even after drawing at a different resolution.
    @test size(pixels(film[0s], scale=2)) == (180,320)
    @test frame == pixels(film[1s])
  end
end

@testset "Shot buffer reuse and zero-copy Metal Scene display" begin
  if Sys.isapple() && Scenes.Trace.traces(Scenes.Trace.card())
    red_mat = Material((0.85, 0.08, 0.05), coat=0.2)
    blue_mat = Material((0.06, 0.12, 0.85), roughness=0.35)
    cyl = Lathe([(0,0),(0.8,0),(0.8,1.8),(0,1.8)], material=red_mat, segments=24)
    floor_s = Floor(material=blue_mat, width=16, depth=16)
    cam1 = Camera(position=(0, 1.2, 4.5), target=(0, 0.9, 0))
    cam2 = Camera(position=(2.5, 2.0, 3.8), target=(0, 0.9, 0))
    lamp1 = AreaLight((-2, 4, 3), width=3, power=(120, 110, 100))
    lamp2 = AreaLight((2, 3, -2), width=2, power=(80, 90, 110))
    part = Scenes.model((cyl, floor_s))
    w, h = 128, 96
    try
      s1 = Scene(cam1, cyl, floor_s, lamp1, samples=8, environment=(0.04, 0.05, 0.06), seed=11)
      s2 = Scene(cam2, cyl, floor_s, lamp2, samples=8, environment=(0.04, 0.05, 0.06), seed=23)
      s3 = Scene(cam2, cyl, floor_s, lamp1, lamp2, samples=8, environment=(0.04, 0.05, 0.06), seed=37)

      shot = Scenes.Trace.Shot(part, Scenes.scene_settings(s1, w, h), collect(s1.lights), 0.0)
      light_ptr = shot.light.buffer
      lamps_ptr = shot.lamps.buffer
      try
        Scenes.Trace.more!(shot, 8)
        px1 = Scenes.Trace.pixels(shot)

        # Same lamp count: reset! reuses both light and lamps Metal buffers in place.
        @test Scenes.Trace.reset!(shot, Scenes.scene_settings(s2, w, h), collect(s2.lights)) === shot
        @test shot.light.buffer == light_ptr
        @test shot.lamps.buffer == lamps_ptr
        @test shot.rays == 0
        Scenes.Trace.more!(shot, 8)
        px2 = Scenes.Trace.pixels(shot)
        @test px2 != px1

        fresh2 = Scenes.Trace.Shot(part, Scenes.scene_settings(s2, w, h), collect(s2.lights), 0.0)
        try
          Scenes.Trace.more!(fresh2, 8)
          @test px2 == Scenes.Trace.pixels(fresh2)
        finally
          Scenes.Trace.close!(fresh2)
        end

        # Different lamp count: reset! reallocates lamps buffer while keeping light buffer.
        Scenes.Trace.reset!(shot, Scenes.scene_settings(s3, w, h), collect(s3.lights))
        @test shot.light.buffer == light_ptr
        @test shot.lamps.length == 2
        Scenes.Trace.more!(shot, 8)
        px3 = Scenes.Trace.pixels(shot)

        fresh3 = Scenes.Trace.Shot(part, Scenes.scene_settings(s3, w, h), collect(s3.lights), 0.0)
        try
          Scenes.Trace.more!(fresh3, 8)
          @test px3 == Scenes.Trace.pixels(fresh3)
        finally
          Scenes.Trace.close!(fresh3)
        end
      finally
        Scenes.Trace.close!(shot)
      end
    finally
      Scenes.Trace.close!(part)
    end

    # Zero-copy Metal Scene draw matches CPU raster draw for both opaque and transparent backgrounds.
    path = MetalSurface.library()
    if path !== nothing && isfile(path)
      for env in ((0.04, 0.05, 0.06), nothing)
        film = Video((128px, 96px, 1s)) do t
          Scene(cam1, cyl, lamp1, samples=8, environment=env, seed=42)
        end
        cpu_bytes = Drawing.with_surface(128, 96) do surf
          Drawing.bytes!(zeros(UInt8, 4 * 128 * 96), surf, film[0s], 128, 96)
        end
        metal_bytes, tex1, tex2 = MetalSurface.with_surface(Drawing.with_surface, 128, 96, :metal) do surf
          b1 = Drawing.bytes!(zeros(UInt8, 4 * 128 * 96), surf, film[0s], 128, 96)
          t1 = Scenes.previous_shot[][4].texture
          b2 = Drawing.bytes!(zeros(UInt8, 4 * 128 * 96), surf, film[0s], 128, 96)
          t2 = Scenes.previous_shot[][4].texture
          @test b1 == b2
          (b1, t1, t2)
        end
        @test tex1 != C_NULL && tex1 == tex2
        diffs = abs.(Int.(metal_bytes) .- Int.(cpu_bytes))
        @test maximum(diffs) <= 2
        @test sum(diffs) / length(diffs) < 0.05
      end

      # Multi-scene frame: two Scenes sharing the same shapes and (w, h) side-by-side on Metal
      # must not overwrite the first scene's borrowed shot.texture before Skia flushes its draw.
      cam_left = Camera(position=(-1.8, 1.0, 4.5), target=(0, 0.9, 0))
      cam_right = Camera(position=(1.8, 2.2, 4.5), target=(0, 0.9, 0))
      warm_lamp = AreaLight((-2, 4, 3), width=3, power=(180, 40, 20))
      cool_lamp = AreaLight((2, 4, 3), width=3, power=(20, 60, 180))
      side_by_side = Video((256px, 96px, 1s)) do t
        Row(width(grow=GrowType.Grow), height(grow=GrowType.Grow),
            Scene(cam_left, cyl, floor_s, warm_lamp, samples=8, environment=(0.04, 0.05, 0.06), seed=51),
            Scene(cam_right, cyl, floor_s, cool_lamp, samples=8, environment=(0.04, 0.05, 0.06), seed=51))
      end
      cpu_pair = Drawing.with_surface(256, 96) do surf
        Drawing.bytes!(zeros(UInt8, 4 * 256 * 96), surf, side_by_side[0s], 256, 96)
      end
      metal_pair = MetalSurface.with_surface(Drawing.with_surface, 256, 96, :metal) do surf
        Drawing.bytes!(zeros(UInt8, 4 * 256 * 96), surf, side_by_side[0s], 256, 96)
      end
      left_half(buf) = [buf[4 * (y * 256 + x) + c] for y in 0:95, x in 0:127, c in 1:4]
      right_half(buf) = [buf[4 * (y * 256 + x) + c] for y in 0:95, x in 128:255, c in 1:4]
      @test left_half(metal_pair) != right_half(metal_pair)
      pair_diffs = abs.(Int.(metal_pair) .- Int.(cpu_pair))
      @test maximum(pair_diffs) <= 2
      @test sum(pair_diffs) / length(pair_diffs) < 0.05

      # Calling pixels(frame) (both Metal and CPU fallback) inside an active MetalSurface.with_surface
      # callback must work cleanly, and CPU raster inside Metal must detect the canvas mismatch.
      solo = Video((128px, 96px, 1s)) do t
        Scene(cam1, cyl, lamp1, samples=8, environment=(0.04, 0.05, 0.06), seed=77)
      end
      expected_px = pixels(solo[0s])
      expected_cpu_px = pixels(solo[0s]; backend=:cpu)
      nested_px, nested_cpu_px = MetalSurface.with_surface(Drawing.with_surface, 128, 96, :metal) do surf
        @test MetalSurface.active_context[] != C_NULL
        @test MetalSurface.active_canvas[] == surf.canvas
        (pixels(solo[0s]), pixels(solo[0s]; backend=:cpu))
      end
      @test nested_px == expected_px
      @test nested_cpu_px == expected_cpu_px
    end
  end
end
