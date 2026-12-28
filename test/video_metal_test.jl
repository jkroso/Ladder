# julia --project=. video/build_metal.jl
# KIP_FROZEN=1 julia --project=. test/video_metal_test.jl
@use Test: @test, @testset, @test_throws, @test_skip
@use "../video/metal_surface" => Metal
@use "../video/video_draw" => Drawing
@use "../video/video" Video
@use "../video/plane" Plane RadialGradient Dot
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/Units.jl" s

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
