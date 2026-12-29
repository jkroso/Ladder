# julia --project=. video/build_metal.jl
# KIP_FROZEN=1 julia --project=. test/video_metal_test.jl
@use Test: @test, @testset, @test_throws, @test_skip
@use Skia
@use "../video/metal_surface" => Metal
@use "../video/video_draw" => Drawing
@use "../video/video" Video
@use "../video/plane" Plane RadialGradient Dot
@use "../video/plane" => Planes
@use "../video/compose" => Compose
@use "../video/scene" Scene Camera Floor AreaLight Lathe Material
@use "../video/scene" => Scenes
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/Units.jl" s
@use "github.com/jkroso/UI.jl" Box width height background
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg send with_pool
@use "github.com/jkroso/MiniFB.jl/skia" metal_device metal_available
@use Colors: RGB, red, green, blue

@testset "Video export backend selection" begin
  raster = Drawing.with_surface
  check(x) = x isa Metal.Surface
  @test !Metal.with_surface(check, raster, 32, 16, :cpu)
  @test !Metal.with_surface(check, raster, 32, 16, :auto, path=nothing)
  @test !Metal.with_surface(check, raster, 32, 16, :auto, path=joinpath(@__DIR__, "missing.dylib"))
  if Sys.isapple()
    @test !Metal.with_surface(check, raster, 32, 16, :auto, path=Metal.Skia.libskia)
  end
  @test_throws ErrorException Metal.with_surface(check, raster, 32, 16, :metal, path=nothing)
  @test_throws ArgumentError Metal.with_surface(check, raster, 32, 16, :other)
end

@testset "Metal draws a video" begin
  path = Metal.library()
  if path === nothing || !isfile(path)
    @test_skip "Build the Metal bridge on a Mac for GPU coverage"
  else
    film = Video((160px,90px,1s)) do t
      Plane(width=160px, x=(0,160), y=(0,90),
        RadialGradient((80,45), 80, "#394366", "#101529", grain=0.08),
        Dot((t < 0.5s ? 25 : 135,65), r=9, colour="#ff5500", glow=false))
    end
    function frames(backend)
      Metal.with_surface(Drawing.with_surface, 160,90,backend) do surface
        @test (surface isa Metal.Surface) == (backend != :cpu)
        [Drawing.bytes!(zeros(UInt8,160*90*4),surface,film[t],160,90) for t in (0s,0.5s,0s)]
      end
    end
    cpu, gpu = frames(:cpu), frames(:metal)
    @test gpu == frames(:auto)
    @test gpu[1] == gpu[3] != gpu[2]
    @test all(==(0xff),gpu[1][4:4:end])
    # Check orientation, colour order and the moving dot on a reused surface.
    for (i,x) in enumerate((25,135))
      k = 4*(25*160+x)
      @test gpu[i][k+1:k+4] == [0xff,0x55,0x00,0xff]
      @test sum(abs, Int.(gpu[i]) .- cpu[i]) / length(cpu[i]) < 2
    end
    # Don't retry on the CPU after a page error, even in automatic mode.
    calls = Ref(0)
    @test_throws ErrorException Metal.with_surface(Drawing.with_surface,32,16,:auto) do surface
      calls[] += 1
      error("bad page")
    end
    @test calls[] == 1
    mktempdir() do dir
      movie = joinpath(dir,"metal.mp4")
      progress = Float64[]
      write(movie,film,fps=4,scale=1,encoder=:avfoundation,told=x -> push!(progress,x))
      @test progress == [0.25,0.5,0.75,1.]
      @test filesize(movie) > 0

      # No retries or partially overwritten output after a callback fails.
      original = read(movie)
      empty!(progress)
      @test_throws ErrorException write(movie,film,fps=4,scale=1,told=x -> begin
        push!(progress,x)
        error("stop")
      end)
      @test progress == [0.25]
      @test read(movie) == original
      @test readdir(dir) == ["metal.mp4"]

      single = write(joinpath(dir,"one.mov"),film,fps=1,scale=1,encoder=:avfoundation)
      ntsc = write(joinpath(dir,"ntsc.m4v"),film,fps=30000/1001,scale=1,encoder=:avfoundation)
      @test filesize(single) > 0 && filesize(ntsc) > 0
      if Sys.which("ffprobe") !== nothing
        probe(file,field) = strip(read(`ffprobe -v error -select_streams v:0
          -show_entries stream=$field -of default=nw=1:nk=1 $file`,String))
        @test probe(movie,"codec_name") == "h264"
        @test probe(movie,"nb_frames") == "4"
        @test parse(Float64,probe(movie,"duration")) == 1.0
        @test parse(Float64,probe(single,"duration")) == 1.0
        @test probe(ntsc,"avg_frame_rate") == "30000/1001"
      end
      if Sys.which("ffmpeg") !== nothing
        raw = read(`ffmpeg -v error -i $movie -pix_fmt rgb24 -f rawvideo -`)
        @test length(raw) == 4*160*90*3
        for (i,x) in enumerate((25,25,135,135))
          k = 3*((i-1)*160*90+25*160+x)
          @test maximum(abs,Int.(raw[k+1:k+3]) .- [255,85,0]) < 12
        end
        write(movie,film,fps=4,scale=1,backend=:metal,encoder=:ffmpeg)
        @test filesize(movie) > 0
      end
    end

    @testset "Cached context reuse and active_context" begin
      @test Metal.active_context[] == C_NULL
      ctx1 = Metal.with_surface(Drawing.with_surface, 32, 16, :metal) do surface
        @test surface.context != C_NULL
        @test Metal.active_context[] == surface.context
        surface.context
      end
      @test Metal.active_context[] == C_NULL
      ctx2 = Metal.with_surface(Drawing.with_surface, 64, 32, :metal) do surface
        @test Metal.active_context[] == surface.context
        surface.context
      end
      @test ctx1 != C_NULL
      @test ctx1 == ctx2
      @test Metal.context() == ctx1

      mktempdir() do dir
        seen_movie_ctxs = Ptr{Skia.gr_direct_context_t}[]
        for k in 1:2
          ok = Metal.write_movie(joinpath(dir, "ctx_$k.mp4"), 32, 16, 2, 2, false, nothing, true) do canvas, i
            push!(seen_movie_ctxs, Metal.active_context[])
            Skia.sk_canvas_clear(canvas, 0xff224466)
          end
          @test ok
        end
        @test length(seen_movie_ctxs) == 4
        @test all(==(ctx1), seen_movie_ctxs)
        @test Metal.active_context[] == C_NULL
      end
    end

    @testset "2-slot pipelined AVFoundation export (1, 2, and 6 frames)" begin
      palette = [
        (0xe0, 0x20, 0x20),
        (0x20, 0xd0, 0x20),
        (0x20, 0x40, 0xe0),
        (0xe0, 0xd0, 0x20),
        (0x20, 0xd0, 0xd0),
        (0xd0, 0x20, 0xd0),
      ]
      mktempdir() do dir
        for n in (1, 2, 6)
          out = joinpath(dir, "pipe_$n.mp4")
          ok = Metal.write_movie(out, 64, 64, 2, n, false, nothing, true) do canvas, i
            r, g, b = palette[i + 1]
            color = (UInt32(0xff) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b)
            Skia.sk_canvas_clear(canvas, color)
          end
          @test ok && filesize(out) > 0
          if Sys.which("ffprobe") !== nothing
            probe(file, field) = strip(read(`ffprobe -v error -select_streams v:0
              -show_entries stream=$field -of default=nw=1:nk=1 $file`, String))
            @test probe(out, "nb_frames") == string(n)
            @test isapprox(parse(Float64, probe(out, "duration")), n / 2; atol=1e-3)
          end
          if Sys.which("ffmpeg") !== nothing
            raw = read(`ffmpeg -v error -i $out -pix_fmt rgb24 -f rawvideo -`)
            @test length(raw) == n * 64 * 64 * 3
            for i in 1:n
              r, g, b = palette[i]
              k = 3 * ((i - 1) * 64 * 64 + 32 * 64 + 32)
              @test maximum(abs, Int.(raw[k+1:k+3]) .- [r, g, b]) < 20
            end
          end
        end
      end
    end

    @testset "Mid-export callback error cleanup (frame 1 and frame 2 in-flight)" begin
      mktempdir() do dir
        target = joinpath(dir, "keep.mp4")
        sentinel = Vector{UInt8}(codeunits("original-movie-bytes"))
        write(target, sentinel)

        # Throw on frame 0 (before first append)
        @test_throws ErrorException Metal.write_movie(target, 64, 64, 4, 4, false, nothing, true) do canvas, i
          Skia.sk_canvas_clear(canvas, 0xffff0000)
          error("fail on frame 0")
        end
        @test read(target) == sentinel
        @test readdir(dir) == ["keep.mp4"]
        @test Metal.active_context[] == C_NULL

        # Throw on frame 1 (while slot 0 is in flight on the GPU)
        @test_throws ErrorException Metal.write_movie(target, 64, 64, 4, 4, false, nothing, true) do canvas, i
          Skia.sk_canvas_clear(canvas, i == 0 ? 0xffff0000 : 0xff00ff00)
          i == 1 && error("fail on frame 1 while slot 0 in flight")
        end
        @test read(target) == sentinel
        @test readdir(dir) == ["keep.mp4"]
        @test Metal.active_context[] == C_NULL

        # Throw inside progress callback after frame 0 (slot 0 in flight, slot 1 not yet prepared)
        @test_throws ErrorException Metal.write_movie(target, 64, 64, 4, 4, false, _ -> error("fail in told"), true) do canvas, i
          Skia.sk_canvas_clear(canvas, 0xff0000ff)
        end
        @test read(target) == sentinel
        @test readdir(dir) == ["keep.mp4"]
        @test Metal.active_context[] == C_NULL

        # Verify a subsequent export works cleanly right after mid-flight errors
        ok = Metal.write_movie(target, 64, 64, 4, 3, false, nothing, true) do canvas, i
          Skia.sk_canvas_clear(canvas, 0xff10a0f0)
        end
        @test ok && filesize(target) > length(sentinel)
      end
    end

    @testset "3D Scene moving-camera AVFoundation + Metal export (backend=:auto, encoder=:auto)" begin
      if Sys.isapple() && Scenes.Trace.traces(Scenes.Trace.card())
        red_mat = Material((0.9, 0.08, 0.05), coat=0.2)
        slate = Material((0.05, 0.06, 0.08), roughness=0.7)
        pillar = Lathe([(0, 0), (0.65, 0), (0.65, 2.2), (0, 2.2)], material=red_mat, segments=24)
        floor_s = Floor(material=slate, width=24, depth=24)
        lamp = AreaLight((0, 4.5, 4.5), width=3.5, target=(0, 1.0, 0), power=(160, 150, 140))
        w, h, nframes, fps = 160, 96, 6, 6
        # Slide camera horizontally from left to right so the red pillar sweeps across the frame
        film = Video((160px, 96px, 1s)) do t
          u = Float64(t / 1s)
          cx = -2.2 + 4.4 * u
          Scene(Camera(position=(cx, 1.2, 5.2), target=(cx, 1.1, 0), fov=36),
                pillar, floor_s, lamp, samples=8, environment=(0.04, 0.05, 0.06), seed=17)
        end
        # Collect CPU reference frames first
        cpu_frames = [
          Drawing.with_surface(w, h) do surf
            Drawing.bytes!(zeros(UInt8, 4 * w * h), surf, film[i / fps * s], w, h)
          end for i in 0:nframes-1
        ]
        # Verify the camera actually moves the red pillar horizontally across CPU frames
        centroid_x(buf, stride) = begin
          num_x = 0.0; den = 0.0
          for y in 0:h-1, x in 0:w-1
            k = stride * (y * w + x)
            r, g, b = Int(buf[k+1]), Int(buf[k+2]), Int(buf[k+3])
            if r > 90 && r > 2 * g && r > 2 * b
              num_x += x
              den += 1
            end
          end
          den > 0 ? num_x / den : NaN
        end
        cpu_cx = [centroid_x(f, 4) for f in cpu_frames]
        @test all(isfinite, cpu_cx)
        @test issorted(cpu_cx; rev=true)  # camera moves right -> pillar shifts left in image
        @test cpu_cx[1] - cpu_cx[end] > 40

        mktempdir() do dir
          movie = joinpath(dir, "scene3d.mp4")
          # Default backend=:auto, encoder=:auto must take the Metal + AVFoundation path
          progress = Float64[]
          @test write(movie, film, fps=fps, scale=1, told=p -> push!(progress, p)) == movie
          @test length(progress) == nframes && progress[end] == 1.0
          @test filesize(movie) > 0
          @test Scenes.previous_shot[] !== nothing && Scenes.previous_shot[][4].texture != C_NULL

          if Sys.which("ffprobe") !== nothing
            probe(file, field) = strip(read(`ffprobe -v error -select_streams v:0
              -show_entries stream=$field -of default=nw=1:nk=1 $file`, String))
            @test probe(movie, "codec_name") == "h264"
            @test probe(movie, "nb_frames") == string(nframes)
            @test isapprox(parse(Float64, probe(movie, "duration")), nframes / fps; atol=1e-2)
          end
          if Sys.which("ffmpeg") !== nothing
            raw = read(`ffmpeg -v error -i $movie -pix_fmt rgb24 -f rawvideo -`)
            @test length(raw) == nframes * w * h * 3
            decoded_frames = [raw[(i-1)*w*h*3 + 1 : i*w*h*3] for i in 1:nframes]
            # Distinct frames: no stale texture reuse or 2-slot pipelining tear
            for i in 1:nframes-1
              @test decoded_frames[i] != decoded_frames[i+1]
            end
            dec_cx = [centroid_x(f, 3) for f in decoded_frames]
            @test all(isfinite, dec_cx)
            @test issorted(dec_cx; rev=true)
            for i in 1:nframes
              @test abs(dec_cx[i] - cpu_cx[i]) < 2.0
              # Mean absolute RGB error vs CPU reference (within H.264 compression tolerance)
              err = 0.0
              for p in 0:w*h-1
                err += abs(Int(decoded_frames[i][3p+1]) - Int(cpu_frames[i][4p+1])) +
                       abs(Int(decoded_frames[i][3p+2]) - Int(cpu_frames[i][4p+2])) +
                       abs(Int(decoded_frames[i][3p+3]) - Int(cpu_frames[i][4p+3]))
              end
              @test err / (3 * w * h) < 8.0
            end
          end
        end
      end
    end

    @testset "wrap_texture zero-copy MTLTexture on active Metal context" begin
      dev = metal_device()
      if dev == C_NULL
        dev = ccall((:MTLCreateSystemDefaultDevice, "/System/Library/Frameworks/Metal.framework/Metal"), Ptr{Cvoid}, ())
      end
      @test dev != C_NULL
      w, h = 16, 16
      tex = with_pool() do
        # MTLPixelFormatRGBA8Unorm = 70
        desc = ccall((:objc_msgSend, libobjc), Ptr{Cvoid},
                     (Ptr{Cvoid}, Ptr{Cvoid}, UInt, UInt, UInt, Bool),
                     cls("MTLTextureDescriptor"),
                     sel("texture2DDescriptorWithPixelFormat:width:height:mipmapped:"),
                     UInt(70), UInt(w), UInt(h), false)
        send(desc, "setUsage:", UInt(1))        # MTLTextureUsageShaderRead
        send(desc, "setStorageMode:", UInt(0))  # MTLStorageModeShared
        t = msg(dev, "newTextureWithDescriptor:", desc)
        t == C_NULL && error("Failed to allocate test MTLTexture")
        rgba = Vector{UInt8}(undef, 4 * w * h)
        for p in 0:(w*h - 1)
          rgba[4p + 1] = 0x20
          rgba[4p + 2] = 0xd0
          rgba[4p + 3] = 0x90
          rgba[4p + 4] = 0xff
        end
        region = (UInt(0), UInt(0), UInt(0), UInt(w), UInt(h), UInt(1))
        GC.@preserve rgba ccall((:objc_msgSend, libobjc), Cvoid,
                                (Ptr{Cvoid}, Ptr{Cvoid}, NTuple{6,UInt}, UInt, Ptr{UInt8}, UInt),
                                t, sel("replaceRegion:mipmapLevel:withBytes:bytesPerRow:"),
                                region, UInt(0), pointer(rgba), UInt(4w))
        t
      end
      try
        # Wrap inside with_surface and read back exact pixels
        out_bytes = Metal.with_surface(Drawing.with_surface, w, h, :metal) do surface
          img = Metal.wrap_texture(Metal.active_context[], tex, w, h; srgb=false, is_bgra=false)
          @test img != C_NULL
          try
            Metal.draw!(surface, zeros(UInt8, 4 * w * h)) do canvas
              from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
              to = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
              sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                       Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))
              paint = Skia.sk_paint_new()
              Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
              try
                Skia.sk_canvas_draw_image_rect(canvas, img, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
              finally
                Skia.sk_paint_delete(paint)
              end
            end
          finally
            Skia.sk_image_unref(img)
          end
        end
        mid = 4 * (8 * w + 8)
        @test out_bytes[mid+1:mid+4] == UInt8[0x20, 0xd0, 0x90, 0xff]

        # Wrap inside write_movie (2 frames) and verify encoded video pixels
        mktempdir() do dir
          out = joinpath(dir, "wrapped.mp4")
          ok = Metal.write_movie(out, w, h, 2, 2, false, nothing, true) do canvas, i
            img = Metal.wrap_texture(Metal.active_context[], tex, w, h; srgb=false, is_bgra=false)
            @test img != C_NULL
            try
              from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
              to = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
              sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                       Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))
              paint = Skia.sk_paint_new()
              Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
              try
                Skia.sk_canvas_draw_image_rect(canvas, img, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
              finally
                Skia.sk_paint_delete(paint)
              end
            finally
              Skia.sk_image_unref(img)
            end
          end
          @test ok && filesize(out) > 0
          if Sys.which("ffmpeg") !== nothing
            raw = read(`ffmpeg -v error -i $out -pix_fmt rgb24 -f rawvideo -`)
            @test length(raw) == 2 * w * h * 3
            for i in 1:2
              k = 3 * ((i - 1) * w * h + 8 * w + 8)
              @test maximum(abs, Int.(raw[k+1:k+3]) .- [0x20, 0xd0, 0x90]) < 20
            end
          end
        end

        @testset "Multi-threaded Threads.@spawn migration with write_movie and wrap_texture" begin
          mktempdir() do dir
            tasks = map(1:4) do t
              Threads.@spawn begin
                out = joinpath(dir, "spawn_$t.mp4")
                ok = Metal.write_movie(out, w, h, 2, 3, false, _ -> yield(), true) do canvas, i
                  yield()
                  img = Metal.wrap_texture(Metal.active_context[], tex, w, h; srgb=false, is_bgra=false)
                  img != C_NULL || error("wrap_texture returned NULL on spawned task $t frame $i")
                  try
                    from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
                    to = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
                    sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                             Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))
                    paint = Skia.sk_paint_new()
                    Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
                    try
                      Skia.sk_canvas_draw_image_rect(canvas, img, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
                    finally
                      Skia.sk_paint_delete(paint)
                    end
                  finally
                    Skia.sk_image_unref(img)
                  end
                  yield()
                end
                ok && filesize(out) > 0
              end
            end
            @test all(fetch, tasks)
            surf_task = Threads.@spawn begin
              Metal.with_surface(Drawing.with_surface, w, h, :metal) do surface
                yield()
                img = Metal.wrap_texture(Metal.active_context[], tex, w, h; srgb=false, is_bgra=false)
                img != C_NULL || error("wrap_texture returned NULL in spawned with_surface")
                try
                  bytes = Metal.draw!(surface, zeros(UInt8, 4 * w * h)) do canvas
                    yield()
                    Skia.sk_canvas_clear(canvas, 0xff20d090)
                  end
                  yield()
                  bytes[1:4] == UInt8[0x20, 0xd0, 0x90, 0xff]
                finally
                  Skia.sk_image_unref(img)
                end
              end
            end
            @test fetch(surf_task)
            @test Metal.active_context[] == C_NULL
          end
        end
      finally
        msg(tex, "release")
      end
    end
  end
end

@testset "RadialGradient grain caching, Metal pixels, and still PNG export" begin
  Planes.clear_grain_cache!()
  @test isempty(Planes.GRAIN_IMAGES)

  # Separate RadialGradient instances and repeated frames share one cached sk_image_t per grain level
  g1 = RadialGradient((0, 0), 1, "#202020", "#202020", grain=0.08)
  g2 = RadialGradient((0, 0), 1, "#394366", "#101529", grain=0.08)
  g3 = RadialGradient((0, 0), 1, "#394366", "#101529", grain=0.16)
  @test g1.grain == 0.08 && g2.grain == 0.08 && g3.grain == 0.16

  film = Video((160px, 90px, 1s)) do t
    Plane(width=160px, x=(0, 160), y=(0, 90),
      RadialGradient((80, 45), 80, "#394366", "#101529", grain=0.08),
      Dot((t < 0.5s ? 30 : 130, 45), r=12, colour="#ff5500", glow=false))
  end

  p_cpu = Drawing.pixels(film[0s]; backend=:cpu)
  img_after_f0 = Planes.grain_image(0.08)
  @test img_after_f0 != C_NULL
  p_auto = Drawing.pixels(film[0s])
  @test Planes.grain_image(0.08) == img_after_f0
  _ = Drawing.pixels(film[0.6s])
  @test Planes.grain_image(0.08) == img_after_f0
  img_other = Planes.grain_image(0.16)
  @test img_other != C_NULL && img_other != img_after_f0

  # Metal pixels(frame) matches CPU raster output (exact interior colour + tiny AA mean diff)
  @test size(p_auto) == size(p_cpu)
  @test p_auto[46, 31] == p_cpu[46, 31]
  mean_ch_diff = sum(abs(red(a) - red(b)) + abs(green(a) - green(b)) + abs(blue(a) - blue(b))
                     for (a, b) in zip(p_auto, p_cpu)) / (3 * length(p_auto))
  @test mean_ch_diff < 1 / 255

  # Still PNG export via warm Metal offscreen surface matches CPU PNG export
  if metal_available()
    mktempdir() do dir
      cpu_png = write(joinpath(dir, "still_cpu.png"), film[0s]; scale=1, backend=:cpu)
      metal_png = write(joinpath(dir, "still_metal.png"), film[0s]; scale=1, backend=:metal)
      auto_png = write(joinpath(dir, "still_auto.png"), film[0s]; scale=1)
      @test read(metal_png, 4) == UInt8[0x89, 0x50, 0x4e, 0x47]
      @test read(auto_png, 4) == UInt8[0x89, 0x50, 0x4e, 0x47]
      wc, hc, bc = Compose.read_png_rgba(cpu_png)
      wm, hm, bm = Compose.read_png_rgba(metal_png)
      wa, ha, ba = Compose.read_png_rgba(auto_png)
      @test (wc, hc) == (wm, hm) == (wa, ha) == (160, 90)
      @test bm == ba
      @test Compose.read_png_pixel(metal_png, 30, 45) == (0xff, 0x55, 0x00, 0xff)
      diffs = abs.(Int.(bm) .- Int.(bc))
      @test sum(diffs) / length(diffs) < 0.5
      @test all(==(0xff), bm[4:4:end])
    end
  end
end

@testset "Encoder selection and unavailable bridge" begin
  film = Video((160px,90px,1s)) do t
    error("invalid combinations must be rejected before drawing")
  end
  @test_throws ArgumentError write("test.mp4",film,encoder=:other)
  @test_throws ArgumentError write("test.mp4",film,encoder=:avfoundation,backend=:cpu)
  @test_throws ArgumentError write("test.gif",film,encoder=:avfoundation)
  @test_throws ArgumentError write("test.mp4",film,backend=:other)
  @test_throws ArgumentError write("test.mp4",film,fps=0)
  attempt(strict) = Metal.write_movie(error,"test.mp4",160,90,30,1,false,nothing,strict,path=nothing)
  @test !attempt(false)
  @test_throws ErrorException attempt(true)
end
