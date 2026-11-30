# Tests for how the video editor shows a project: the panel at the right, a
# card over the stage. They need ffmpeg.
# Run with:
# `KIP_FROZEN=1 julia -O0 --project=. test/video_look_test.jl`

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl" rect
@use "./drive" drive
@use "../video/media" => Media
@use "../video/view" => VideoViews

const ffmpeg = Media.find_bin("ffmpeg")
const dir = realpath(mktempdir())
num(l) = Float64(hasproperty(l, :value) ? l.value : l)

# A video of 2 seconds with a silent sound
const walk = joinpath(dir, "walk.mp4")
run(pipeline(`$ffmpeg -v error -y -f lavfi -i testsrc=d=2:s=160x90:r=24 -f lavfi -i anullsrc=d=2 -shortest -c:v libx264 -pix_fmt yuv420p -c:a aac $walk`, stdout=devnull, stderr=devnull))

const cut_path = joinpath(dir, "look.cut")
write(cut_path, """
size: 320x180
fps: 24

marker 0:00 "Intro"
marker 0:01 "Close"
marker 0:01.05 "Tight"
marker 0:04 "Ending"

clip opening
  video: walk.mp4
  track: v1
  at: 0:00
  cut: 0:00..0:02

clip title
  text: "Hello"
  track: v2
  at: 0:02 for 3s

clip words
  captions: bottom
  track: v3
  at: 0:00
    0:00.50..0:02.00 | The first line of the captions
    0:03.00..0:05.50 | The second line
""")

@testset "the panel at the right is a card over the stage, and the video fits left of it" begin
  v = VideoViews.VideoView(path=cut_path, side_tab=:transcript)
  w = Window(v, size=(1000px, 640px))
  (; frames, click) = drive(w)
  frames()
  stage = v.viewer_area
  card = rect(v.parts[:side_card])
  left, top = num(card.left), num(card.top)
  right, bottom = left + num(card.width), top + num(card.height)
  gap = VideoViews.PANEL_GAP
  # It lies over the stage, the gap from its top and right edges
  @test top ≈ stage[2] + gap
  @test right ≈ stage[1] + stage[3] - gap
  # With no transcript the panel says only how to make one, so the card is only as tall as that
  @test bottom < stage[2] + stage[4] - gap - 100
  # The video is left of the card
  comp = VideoViews.viewer_comp_rect(v, stage)
  @test comp[1] + comp[3] < left
  # A click on the card goes to it, not to the stage under it, so the video doesn't start
  @test !v.clock.playing
  click((left + 20.0, bottom - 6.0))
  @test !v.clock.playing
  # The inspector of a captions clip is taller than the stage: the card stops the gap above the stage's bottom
  v.side_tab = :inspector
  v.selected = ["words"]
  frames()
  card = rect(v.parts[:side_card])
  @test num(card.top) + num(card.height) <= stage[2] + stage[4] - gap + 0.5
  @test num(card.height) > stage[4] / 2
  # With no panel, the video is in the middle of the whole stage
  v.side_tab = :none
  frames()
  comp = VideoViews.viewer_comp_rect(v, v.viewer_area)
  @test comp[1] + comp[3] / 2 ≈ stage[1] + stage[3] / 2 atol=1
  VideoViews.close!(v)
end
