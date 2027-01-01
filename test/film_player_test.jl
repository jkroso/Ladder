# Tests of the video editor's players on Windows and Linux, and of the choice
# of ffmpeg and its codecs. FFmpeg's libraries play the clips, in silence. On a
# Mac, run them with UI_MEDIA=ffmpeg, which takes the same players there:
# `UI_MEDIA=ffmpeg julia -O0 --threads=4 --project=. test/film_player_test.jl`

@use Test: @test, @testset
@use "./media_tools" ffmpeg
@use "../video/playback" => Playback
@use "../video/cut" => Cuts
@use "../video/media" => Media
@use "../video/export" => Export
@use "../video/programs" best_encoder encoder_options encoders mp4_encoder
@use "github.com/jkroso/UI.jl/Interface/media" by_ffmpeg

@testset "the codec of an .mp4 file is H.264 where ffmpeg can write it" begin
  @test best_encoder(("libx264", "h264_mf", "libvpx-vp9"), windows=true) == "libx264"
  @test best_encoder(("h264_mf", "libvpx-vp9"), windows=true) == "h264_mf"
  @test best_encoder(("h264_mf", "libvpx-vp9"), windows=false) == "libvpx-vp9"
  @test best_encoder(("libopenh264", "libvpx-vp9"), windows=false) == "libopenh264"
  @test encoder_options("libvpx-vp9", fps=25)[end] == "50"
end

if !by_ffmpeg() || ffmpeg === nothing
  println("The tests of the editor's players are skipped: FFmpeg's libraries don't play here")
else
  dir = mktempdir()
  video, music = joinpath(dir, "v.mp4"), joinpath(dir, "m.m4a")
  run(`$ffmpeg -nostdin -v error -y -f lavfi -i testsrc=d=8:s=640x360:r=30 -f lavfi -i sine=d=8 -c:v mpeg4 -q:v 3 -c:a aac $video`)
  run(`$ffmpeg -nostdin -v error -y -f lavfi -i sine=f=300:d=8 -c:a aac $music`)
  cut = Cuts.Cut(fps=30.0, width=640, height=360, clips=[
    Cuts.Clip(id="a", kind=:video, track="v1", src="v.mp4", at=0.0, dur=1.5, in_pt=1.0),
    Cuts.Clip(id="b", kind=:video, track="v1", src="v.mp4", at=1.5, dur=1.5, in_pt=4.0, speed=1.5),
    Cuts.Clip(id="m", kind=:audio, track="a1", src="m.m4a", at=0.5, dur=2.0)])
  pool, clock = Playback.ClipPool(), Playback.TimelineClock()
  frame() = (Playback.tick!(clock, cut); Playback.sync!(pool, cut, clock; base_dir=dir); sleep(0.01))
  until(done, most=15) = (start = time(); while !done() && time() - start < most; frame(); end; done())
  where_in(id) = Playback.source_time(only(c for c in cut.clips if c.id == id), clock.playhead)
  shown(id) = (cp = pool.players[id]; !isnan(cp.still_t) && cp.still_t - 1e-3 <= where_in(id) < cp.still_t + 1/30 + 1e-3)

  @testset "a stopped timeline shows the exact picture of each place" begin
    for t in (0.0, 1.2, 0.4, 0.42, 2.3, 1.5)
      Playback.seek!(clock, t, cut)
      id = t < 1.5 ? "a" : "b"
      @test until(() -> haskey(pool.players, id) && shown(id))
      @test !pool.players[id].playing
    end
  end

  play(rate=1.0) = begin
    # The first time compiles the code, which takes longer than a clip may be late
    Playback.seek!(clock, rate > 0 ? 0.0 : 1.4, cut)
    foreach(_ -> frame(), 1:20)
    Playback.play!(clock, cut; rate)
    began, off, stills = time(), Dict(c.id => Float64[] for c in cut.clips), Set{Float64}()
    while clock.playing && time() - began < 10
      frame()
      for c in cut.clips
        at, cp = where_in(c.id), get(pool.players, c.id, nothing)
        (at === nothing || cp === nothing) && continue
        push!(off[c.id], abs(position(cp) - at))
        c.id == "a" && push!(stills, cp.still_t)
      end
    end
    time() - began, off, stills
  end

  @testset "the clips play along with the timeline, two at the same time" begin
    play()
    took, off, stills = play()
    @test 2.9 < took < 4.0
    # A clip can start late on a slow computer, so this is about most of its time
    for id in ("a", "b", "m")
      @test length(off[id]) > 20 && sort(off[id])[end÷2+1] < 0.1
    end
    @test length(stills) > 20
    # A clip whose time is over is silent
    @test until(() -> !any(cp -> cp.playing, values(pool.players)))
  end

  @testset "it plays backwards as pictures with no sound" begin
    took, off, stills = play(-1.0)
    @test length(stills) > 8
    @test !pool.players["a"].playing
  end

  @testset "a clip's volume follows its gain" begin
    cut.clips[1].gain_db = -20.0
    Playback.seek!(clock, 0.5, cut)
    frame()
    @test pool.players["a"].film.film.volume ≈ 0.1
    cut.clips[1].muted = true
    frame()
    @test pool.players["a"].film.film.volume == 0
  end

  @testset "the frame that the editor draws comes from the players" begin
    Playback.seek!(clock, 0.7, cut)
    @test until(() -> shown("a"))
    image = Playback.frame_provider(pool, cut, clock; base_dir=dir)(cut.clips[1], where_in("a"))
    @test image != C_NULL
  end

  Playback.close!(pool)
  @test isempty(pool.players)

  @testset "the program that comes with Ladder reads and writes the files" begin
    info = Media.probe(video)
    @test (info.width, info.height, info.has_audio) == (640, 360, true) && isapprox(info.dur, 8; atol=0.1)
    @test maximum(Media.waveform(music; bins=20)) > 0.05
    job = Export.start_export(cut, joinpath(dir, "out.mp4"); base_dir=dir, preset="mp4")
    Export.wait_export!(job; timeout=60.0)
    @test job.ok && job.problem == ""
    out = Media.probe(joinpath(dir, "out.mp4"))
    @test (out.width, out.height, out.has_audio) == (640, 360, true) && isapprox(out.dur, 3; atol=0.1)
    # What the person is told is so of the file
    @test Sys.isapple() || isempty(job.note) == (mp4_encoder() != "libvpx-vp9")
    println("An .mp4 file is written with ", Sys.isapple() ? "the Mac's encoder" : mp4_encoder())
  end
end
