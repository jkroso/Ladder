# Checks that the Windows and Linux apps play sound and video with the
# libraries that come with them: see ffmpeg.jl. A Mac plays both itself.
#
# The build runs this while it makes the app's image, so that Julia has
# compiled what plays a file, and the first video in the app starts at once.
# The finished app runs it in its self-test, where it finds the libraries in
# its own folder. It makes no sound.

@use "github.com/jkroso/UI.jl/Interface/media" => Media
@use "github.com/jkroso/UI.jl/Interface/media_libs" => Libs
@use "github.com/jkroso/UI.jl/Interface/media_ffmpeg" => Engine
@use "../files/video_picture" video_picture
@use Skia

"""
Write a second of sound and video with the app's own `ffmpeg`, and play it with
its libraries: a picture of it, how loud it is, and both together. An error
says what didn't work. `folder` has the libraries when the app isn't built yet.
"""
check_media(folder="") = begin
  Sys.isapple() && return
  isempty(folder) || (ENV["UI_FFMPEG"] = folder)
  withenv("UI_SOUND" => "none") do
    Libs.open!() || error("The app didn't find FFmpeg's libraries")
    dir = mktempdir()
    film = joinpath(dir, "film.mp4")
    run(pipeline(`$(Libs.program("ffmpeg")) -nostdin -v error -y -f lavfi -i testsrc=d=1:s=320x180:r=30 -f lavfi -i sine=d=1 -c:v mpeg4 -c:a aac $film`, stdout=devnull))
    found = read(`$(Libs.program("ffprobe")) -v error -show_entries stream=codec_name -of csv=p=0 $film`, String)
    split(found) == ["mpeg4", "aac"] || error("The app's ffprobe found this in a video: ", found)
    picture = video_picture(film, 160)
    picture !== nothing && picture[2:3] == (160, 90) || error("The app can't take a picture from a video")
    loud = Media.Levels(film, 4)
    wait_for(() -> read!(loud)) && Media.level(loud, 0, 1) > 0.05 || error("The app can't read the sound of a video")
    p = Media.Playback(film)
    wait_for(() -> Media.ready(p)) || error("The app can't play a video: ", p.film.problem)
    Media.watch!(p)
    Media.play!(p)
    seen = 0
    wait_for() do
      image = Media.picture(p)
      image == C_NULL || (Skia.sk_image_unref(image); seen += 1)
      seen > 3 && position(p) > 0.2
    end || error("A video shows no pictures in the app")
    Media.speed!(p, 1.5)
    wait_for(() -> position(p) > 0.5) || error("The sound of a video doesn't play on")
    Media.seek!(p, 0.1)
    Media.pause!(p)
    Media.close!(p)
    # Nothing is left running when the build saves the image
    wait_for(() -> istaskdone(p.film.task) && !Engine.guarding[]) || error("A video that was closed plays on")
    rm(dir; recursive=true, force=true)
  end
  isempty(folder) || delete!(ENV, "UI_FFMPEG")
  nothing
end

wait_for(done) = timedwait(done, 20; pollint=0.005) == :ok

export check_media
