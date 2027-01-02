# A copy of a picture in another size, for tests that need one. A Mac makes it with `sips`, and Windows and
# Linux with the FFmpeg that comes with Ladder.
#
#     @use "./resized" resized
#     resized("roof.png", joinpath(dir, "small.png"), 200, 300)   # 200 high, 300 wide

@use "../video/programs" tool

resized(from, to, high, wide) = begin
  cmd = Sys.isapple() ? `sips -z $high $wide $from --out $to` :
        `$(tool("ffmpeg", ours=true)) -nostdin -v error -y -i file:$from -vf scale=$wide:$high -frames:v 1 file:$to`
  run(pipeline(cmd, stdout=devnull, stderr=devnull))
  to
end
