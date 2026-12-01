# Tests for the swatches of colour in the video editor's Inspector: a swatch widens to show
# an eyedropper while the mouse is on it, and the eyedropper opens a colour picker that
# changes the swatch and the colour of what the row colours.
# Run with:
# `KIP_FROZEN=1 julia -O0 --project=. test/video_swatch_test.jl`

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl" rect popups Bubble
@use "github.com/jkroso/UI.jl/Interface/draw" arrow_point
@use "github.com/jkroso/UI.jl/Interface/Semantic/ColorPicker" ColorPicker areas
@use "./drive" drive
@use "../video/cut" => Cuts
@use "../video/view" => VideoViews

const dir = realpath(mktempdir())
num(l) = Float64(hasproperty(l, :value) ? l.value : l)

const cut_path = joinpath(dir, "swatches.cut")
write(cut_path, """
size: 320x180
fps: 24

clip title
  text: "Hello"
  track: v2
  at: 0:00 for 3s
  color: #ffffff
""")

@testset "a swatch shows an eyedropper, which opens a picker that changes the swatch and the words" begin
  v = VideoViews.VideoView(path=cut_path, side_tab=:inspector)
  w = Window(v, size=(1000px, 1100px))
  (; frames, at, press, release, click, key) = drive(w)
  frames()
  doc = VideoViews.load!(v)
  title() = doc.cut.clips[findfirst(c -> c.id == "title", doc.cut.clips)]
  v.selected = ["title"]
  frames()
  "Draw frames for `seconds`, as the window does while a swatch widens"
  settle(seconds=0.3) = (t = time(); while time() - t < seconds; sleep(1 / 60); frames() end)

  yellow = v.parts[(:insp_tcol, 3)]
  @test yellow.hex == "#facc15"
  @test num(rect(yellow).width) == 20

  # The mouse on it widens it, and shows its eyedropper at its right. While it widens, the
  # colour stays 20px wide, so the eyedropper is never under the mouse that came onto the colour.
  left = num(rect(yellow).left)
  at(yellow)
  @test yellow.dropper === nothing || rect(yellow.dropper) === nothing || num(rect(yellow.dropper).left) >= left + 19
  frames()
  @test 20 < num(rect(yellow).width) < 38
  @test num(rect(yellow.dropper).left) >= left + 19
  settle()
  r = rect(yellow)
  @test num(r.width) ≈ 38 atol=1
  dropper = rect(yellow.dropper)
  @test num(dropper.left) ≈ num(r.left) + 20 atol=1
  # The swatch after it moves along to make room
  @test num(rect(v.parts[(:insp_tcol, 4)]).left) ≈ num(r.left) + 38 + 5 atol=1
  # A click on the colour still picks it
  click((num(r.left) + 8, num(r.top) + 10))
  @test title().color == "#facc15"
  # The mouse off it narrows it again
  at((20, 20)); settle()
  @test num(rect(yellow).width) == 20

  # The swatch for no colour has no eyedropper
  none = v.parts[(:insp_tbg, 1)]
  at(none); settle()
  @test num(rect(none).width) == 20 && none.dropper === nothing

  # A click on the eyedropper opens the picker. It drops down from the swatch, in a card whose
  # arrow points up at the middle of the swatch.
  at(yellow); settle()
  click(yellow.dropper)
  shown = [p for p in popups(w) if p.key == :swatch_picker]
  @test length(shown) == 1
  picker = yellow.picker
  @test picker isa ColorPicker
  # The card draws the one edge round itself and its arrow, so the picker has no card of its own
  @test !picker.card
  card, sr = shown[1], rect(yellow)
  @test card.content isa Bubble && card.content.placement == :bottom
  @test num(card.scene.top) >= num(sr.top + sr.height) + num(VideoViews.PICKER_ARROW)
  @test num(arrow_point(card.content, card.scene)[1]) ≈ num(sr.left + sr.width / 2) atol=1
  # While it shows, the swatch stays wide
  at((20, 20)); settle()
  @test num(rect(yellow).width) ≈ 38 atol=1

  # A drag in its square of shades changes the swatch and the words as it goes, as one step of undo
  steps = doc.cursor
  shade, _ = areas(picker)
  spot(fx, fy) = (num(shade.left + shade.width * fx), num(shade.top + shade.height * fy))
  press(spot(0.9, 0.1)); at(spot(0.5, 0.2)); at(spot(0.2, 0.3)); release()
  @test title().color != "#facc15"
  @test yellow.hex == title().color
  @test Cuts.swatches(doc.cut, "text-colours", VideoViews.TEXT_COLOR_SWATCHES)[3] == title().color
  @test doc.cursor == steps + 1
  # The swatch is the same node, so the picker stays open
  @test v.parts[(:insp_tcol, 3)] === yellow
  @test any(p -> p.key == :swatch_picker, popups(w))
  changed = title().color

  # ⌘Z undoes the drag while the picker shows, and the picker goes back to the colour too
  @test w.focus === v
  key(Keys.z, Keys.cmd)
  @test title().color == "#facc15"
  @test v.parts[(:insp_tcol, 3)].hex == "#facc15"
  @test any(p -> p.key == :swatch_picker, popups(w))
  @test VideoViews.hex_code(convert(VideoViews.RGB, picker.color)) == "#facc15"
  key(Keys.z, Keys.cmd, Keys.shft)
  @test title().color == changed

  # Escape closes it, and the keyboard stays with the video
  key(Keys.escape)
  @test !any(p -> p.key == :swatch_picker, popups(w))
  @test w.focus === v

  # A swatch that's see-through stays as see-through
  dark_bg = v.parts[(:insp_tbg, 2)]
  at(dark_bg); settle()
  click(dark_bg.dropper)
  picker = dark_bg.picker
  shade, _ = areas(picker)
  click((num(shade.left + shade.width * 0.8), num(shade.top + shade.height * 0.2)))
  @test endswith(title().bg, "aa") && length(title().bg) == 9
  @test dark_bg.hex == title().bg
  key(Keys.escape)

  # The file keeps the changed rows, and they come back when it opens again
  VideoViews.save!(v)
  text = read(cut_path, String)
  @test occursin("text-colours: #ffffff #000000 $changed #ef4444", text)
  @test occursin("text-behind: none $(title().bg) #000000ff", text)
  again, _ = Cuts.parse_cut(text)
  @test Cuts.swatches(again, "text-colours", VideoViews.TEXT_COLOR_SWATCHES)[3] == changed

  # A locked clip's swatches don't widen
  click(v.parts[:insp_lock])
  @test title().lock
  frames()
  at(v.parts[(:insp_tcol, 2)]); settle()
  @test num(rect(v.parts[(:insp_tcol, 2)]).width) == 20
  click(v.parts[:insp_lock])

  # With nothing selected, the project's background swatches change the background
  v.selected = String[]
  at((20, 20)); frames()
  navy = v.parts[(:proj_bg_sw, 3)]
  at(navy); settle()
  click(navy.dropper)
  picker = navy.picker
  shade, _ = areas(picker)
  click((num(shade.left + shade.width * 0.6), num(shade.top + shade.height * 0.4)))
  @test doc.cut.bg == navy.hex != "#1e293b"
  key(Keys.escape)
  VideoViews.close!(v)
end

@testset "a row that's back to its first colours leaves the file's header" begin
  cut = Cuts.Cut()
  default = ("#ffffff", "#000000")
  Cuts.set_swatch!(cut, "text-colours", default, 2, "#123456")
  @test cut.extra == ["text-colours" => "#ffffff #123456"]
  @test Cuts.swatches(cut, "text-colours", default) == ["#ffffff", "#123456"]
  Cuts.set_swatch!(cut, "text-colours", default, 2, "#000000")
  @test isempty(cut.extra)
  # No colour is written as none
  Cuts.set_swatch!(cut, "text-behind", ("", "#000000aa"), 2, "#ff0000aa")
  @test cut.extra == ["text-behind" => "none #ff0000aa"]
  @test Cuts.swatches(cut, "text-behind", ("", "#000000aa")) == ["", "#ff0000aa"]
end
