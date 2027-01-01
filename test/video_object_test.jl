# Tests for a Video as a thing that code works with (video/video.jl), for the
# parts for maths in one (video/plane.jl), and for how a page shows a Video and
# a Frame (video/video_show.jl). Run them with
# `julia -O0 --project=. test/video_object_test.jl`. They draw in a window
# that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# pictures there.

@use Test: @test, @testset, @test_throws
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use GeometryBasics: Vec2
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/media" Drawn playing play! pause! seek!
@use "github.com/jkroso/Units.jl" s ms
@use Colors: @colorant_str, red, green, blue
@use "../video/video" Video Frame early over mix smooth frame_count seconds
@use "../video/video_draw" pixels
@use "../video/video_show" Still drawn
@use "../video/plane" Plane Axes Grid Graph Curve Area Bars Line Arrow Dot Circle Polygon Label Maths riemann shade COLOURS
@use "../video/plane" => Planes
@use "../video/video_show" => VideoShow
@use "./drive" drive middle
@use "../video/programs" tool

# Every run has come back when a frame ends
K.RUN_WAIT[] = Inf

const SHOTS = get(ENV, "LADDER_SHOTS", "")
const dir = mktempdir()
"A video that's red at its left for its first half and blue after, on a green stage"
plain_video() = Video((320px, 180px, 4s)) do t
  Row(width(grow=GrowType.Grow), height(grow=GrowType.Grow), background(colorant"#00ff00"), align=Alignment.Start,
    Box(width(160px), height(180px), background(t < 2s ? colorant"#ff0000" : colorant"#0000ff")))
end
near(c, r, g, b) = abs(red(c) - r) < 0.02 && abs(green(c) - g) < 0.02 && abs(blue(c) - b) < 0.02

@testset "a video has a size, and a frame at each time" begin
  v = plain_video()
  @test size(v) == (320px, 180px, 4s) && size(v, 3) == 4s && length(v) == 4s
  @test firstindex(v) == 0s && lastindex(v) == 4s
  f = v[1.2s]
  @test f isa Frame && size(f) == (320px, 180px)
  # The frame is drawn only when code asks for its pixels
  @test near(f[10px, 10px], 1, 0, 0) && near(f[300px, 10px], 0, 1, 0)
  @test near(v[3s][10px, 10px], 0, 0, 1) && near(v[10px, 10px, 3s], 0, 0, 1)
  @test near(v[end][10px, 10px], 0, 0, 1) && near(v[1500ms][10px, 10px], 1, 0, 0)
  shot = pixels(f, scale=2)
  @test size(shot) == (360, 640) && near(shot[1, 1], 1, 0, 0) && near(shot[end, end], 0, 1, 0)
  @test_throws BoundsError v[5s]
  @test_throws BoundsError v[-1s]
  # A frame of a video from a function has no number
  @test_throws ErrorException v[3]
  @test_throws ErrorException collect(v)
end

@testset "a piece of a video, in time and in place" begin
  v = plain_video()
  # A range with no step is a piece, to the end that was written
  @test size(v[1s:3s]) == (320px, 180px, 2s) && size(v[1.5s:3s], 3) == 1.5s && size(v[end-1s:end], 3) == 1s
  @test near(v[1s:3s][0.5s][10px, 10px], 1, 0, 0) && near(v[1s:3s][1.5s][10px, 10px], 0, 0, 1)
  @test_throws BoundsError v[2s:9s]
  # A range with a step is the frames at those times, which have numbers
  steps = v[0s:1s:3s]
  @test frame_count(steps) == 4 && length(collect(steps)) == 4 && steps[1] isa Frame
  @test near(steps[2][10px, 10px], 1, 0, 0) && near(steps[3][10px, 10px], 0, 0, 1)
  @test near(steps[1.9s][10px, 10px], 1, 0, 0)        # the frame at or before that time
  @test_throws BoundsError steps[5]
  @test frame_count(v[0s:1s/30:end]) == 121
  # The picture is indexed the same way
  left, right = v[0px:160px, :, :], v[160px:320px, :, :]
  @test size(left) == (160px, 180px, 4s) && size(right) == (160px, 180px, 4s)
  @test near(left[1s][150px, 90px], 1, 0, 0) && near(right[1s][10px, 90px], 0, 1, 0)
  @test size(v[:, 0px:90px, 1s:2s]) == (320px, 90px, 1s) && v[:, :, 1s] isa Frame
  @test size(v[1s][0px:100px, 0px:50px]) == (100px, 50px)
  @test_throws BoundsError v[0px:400px, :, :]
end

@testset "one place with a range gives a row or a column of colours" begin
  R, G, B = colorant"red", colorant"lime", colorant"blue"
  # Red in the left half and blue in the right, and under them red that's green from one second on
  v = Video((200px, 100px, 2s)) do t
    Column(Row(Box(width(100px), height(50px), background(R)), Box(width(100px), height(50px), background(B))),
           Box(width(200px), height(50px), background(t >= 1s ? G : R)))
  end
  near(c, d) = abs(red(c) - red(d)) + abs(green(c) - green(d)) + abs(blue(c) - blue(d)) < 0.05
  f = v[0.5s]
  row = f[:, 15px]
  @test row isa Vector && length(row) == 200 && near(row[10], R) && near(row[190], B)
  @test length(f[0px:100px, 15px]) == 100 && all(c -> near(c, R), f[0px:90px, 15px])
  col = f[150px, :]
  @test length(col) == 100 && near(col[10], B) && near(col[90], R)
  @test all(c -> near(c, B), f[150px, 0px:40px])
  # A video takes the time as its third index
  @test v[:, 75px, 1.5s] == v[1.5s][:, 75px] && near(v[:, 75px, 1.5s][20], G)
  @test v[:, :, 1.5s] isa Frame && near(v[20px, 75px, 1.5s], G)
  # Over a time, a place has a colour for each frame, so the time needs a step
  over_time = v[20px, 75px, 0s:0.5s:2s]
  @test length(over_time) == 5 && near(over_time[1], R) && near(over_time[2], R) && near(over_time[3], G) && near(over_time[5], G)
  @test_throws ErrorException v[20px, 75px, :]
  @test_throws BoundsError f[:, 150px]
  # With no time, a video gives all of its time
  piece = v[100px:200px, 0px:50px]
  @test piece isa Video && size(piece) == (100px, 50px, 2s) && near(piece[1s][50px, 25px], B)
  @test size(v[:, 50px:100px]) == (200px, 50px, 2s)
end

@testset "videos join as arrays do" begin
  v = plain_video()
  beside, over_under, then = [v v[0s:1.5s]], [v; v], [v[0s:1s];;; v[3s:4s]]
  @test size(beside) == (640px, 180px, 4s) && size(over_under) == (320px, 360px, 4s) && size(then) == (320px, 180px, 2s)
  @test cat(v, v, dims=3) isa Video && size(cat(v, v, dims=3), 3) == 8s
  @test near(beside[3s][10px, 10px], 0, 0, 1)
  # The shorter one shows its last frame until the longer one ends
  @test near(beside[3s][330px, 10px], 1, 0, 0)
  @test near(over_under[1s][10px, 190px], 1, 0, 0)
  # The frame at a join comes from the later video
  @test near(then[0.5s][10px, 10px], 1, 0, 0) && near(then[1s][10px, 10px], 0, 0, 1) && near(then[2s][10px, 10px], 0, 0, 1)
  @test near(reverse(v)[1s][10px, 10px], 0, 0, 1) && near(reverse(v)[3s][10px, 10px], 1, 0, 0)
  again = repeat(v, 2)
  @test size(again, 3) == 8s && near(again[5s][10px, 10px], 1, 0, 0) && near(again[7s][10px, 10px], 0, 0, 1)
  hidden = map(part -> Box(width(grow=GrowType.Grow), height(grow=GrowType.Grow), background(colorant"#000000")), v)
  @test near(hidden[1s][10px, 10px], 0, 0, 0)
end

@testset "the steps of a video have names" begin
  seen = Any[]
  v = Video((320px, 180px), rise=1s, turn=early(2s, 0.5s), rest=1s) do at
    push!(seen, (at.rise, at.turn, at.rest, at.time))
    Box()
  end
  # Each step starts when the one before it ends, but for one that starts early, and the video is as long as them all
  @test size(v, 3) == 3.5s
  v[0.5s]; @test seen[end][1] == 0.5 && seen[end][2] == 0 && seen[end][4] == 0.5s
  v[1.5s]; @test seen[end][1] == 1 && seen[end][2] == 0.5 && seen[end][3] == 0
  v[3s]; @test seen[end][2] == 1 && seen[end][3] == 0.5
  # A step starts and ends gently
  v[0.25s]; @test 0 < seen[end][1] < 0.25
  @test smooth(-1) == 0 && smooth(2) == 1 && smooth(0.5) == 0.5
  @test over(1.5s, 1s, 1s) == 0.5 && over(0s, 1s) == 0 && over(1.25s, 1s, 1s, ease=identity) == 0.25
  @test mix(2, 4, 0.5) == 3 && mix((0, 0), (2, 4), 0.5) == (1.0, 2.0)
  nameless = Video((320px, 180px), rise=1s) do at; at.fall; end
  @test_throws ErrorException nameless[0s]
  @test_throws ErrorException Video(at -> Box(), (320px, 180px))
end

@testset "a video is written to a file" begin
  v = plain_video()
  still = write(joinpath(dir, "still.png"), v[1s])
  @test filesize(still) > 100 && read(still, 4) == UInt8[0x89, 0x50, 0x4e, 0x47]
  @test_throws ErrorException write(joinpath(dir, "still.jpg"), v[1s])
  @test_throws ErrorException write(joinpath(dir, "film.avi"), v)
  ffprobe = try tool("ffprobe") catch; nothing end
  if ffprobe !== nothing
    told = Float64[]
    film = write(joinpath(dir, "film.mp4"), v[0s:2s], fps=10, scale=1, told=x -> push!(told, x))
    about = read(`$ffprobe -v error -select_streams v:0 -count_frames -show_entries stream=width,height,nb_read_frames -of csv=p=0 $film`, String)
    @test strip(about) == "320,180,20" && length(told) == 20 && told[end] == 1
    # A video with its frames at steps is written at its own rate
    film = write(joinpath(dir, "steps.mp4"), v[0s:0.5s:1.5s], scale=1, preserve_grain=true)
    about = read(`$ffprobe -v error -select_streams v:0 -count_frames -show_entries stream=nb_read_frames,r_frame_rate -of csv=p=0 $film`, String)
    @test strip(about) == "2/1,4"
  end
end

@testset "the parts for maths" begin
  spin(k) = Plane(x=(-2, 2), y=(-1, 1), width=400px,
    Grid(matrix=(1, k, 0, 1), draw=1),
    Axes(x_name=raw"\theta", draw=1),
    Area(sin, from=0, to=1.5),
    Bars(sin, from=-1.5, to=0, n=6),
    Graph(sin, colour=:red, width=6),
    Curve(t -> (cos(2π * t), sin(2π * t) / 2), colour=:teal),
    Circle(r=0.5, colour=:green, from=0, to=π),
    Polygon([(1, 0.2), (1.5, 0.2), (1.5, 0.8)], fill=:gold),
    Line((-2, -0.8) => (2, -0.8), colour=:grey, dash=(5, 5)),
    Arrow((1, 0.5)),
    Dot((1, 0.5), colour=:blue),
    Label((-1, 0.7), tex=raw"\frac{x^2}{2}", size=24),
    Label((1.2, -0.5), text="a point"))
  v = Video((480px, 320px, 2s)) do t
    Column(child_gap=12px, Maths(raw"y = \sin\theta", size=32px), spin(t / 2s))
  end
  # A plane with a width is as tall as makes 1 as long up as across
  @test Planes.extent(Plane(Axes(), x=(-2, 2), y=(-1, 1), width=400px)) == (400.0, 200.0)
  @test Planes.extent(Plane(Axes(), width=300px, height=100px)) == (300.0, 100.0)
  shot = pixels(v[1s])
  isempty(SHOTS) || write(joinpath(SHOTS, "plane.png"), v[1s])
  # The graph of sin goes through the middle of the plane, in red. The plane is under the formula, in the middle of the frame.
  red_at = [(r, c) for r in 1:size(shot, 1), c in 1:size(shot, 2) if red(shot[r, c]) > 0.9 && green(shot[r, c]) < 0.5 && blue(shot[r, c]) < 0.5]
  @test length(red_at) > 400
  rows, columns = first.(red_at), last.(red_at)
  @test 35 <= minimum(columns) <= 45 && 435 <= maximum(columns) <= 445      # from one edge of the plane to the other
  @test abs((minimum(rows) + maximum(rows)) / 2 - (320 + 32 + 12) / 2 - 10) < 30
  # A part that a plane can't draw is said when the plane is made, where the page's code runs
  @test_throws ErrorException Plane(Axes(), "words")
  @test_throws ErrorException shade(:mauve)
  @test riemann(x -> x, 0, 2, 4) == 2 && abs(riemann(x -> x^2, 0, 3, 300) - 9) < 0.001
  @test Planes.marks(-2.0, 2.0, 1.0, 100.0) == [-1.0 => "−1", 1.0 => "1"]
  @test Planes.first_part([(0.0, 0.0), (10.0, 0.0), (10.0, 10.0)], 0.75) == [(0.0, 0.0), (10.0, 0.0), (10.0, 5.0)]
end

const page = joinpath(dir, "sine.md")
write(page, raw"""
# The sine of an angle

```sheet
Turns = 1
```

```result
Video((640px, 360px), axes=1s, turn=3s) do at
  θ = at.turn * 2π * turns
  Plane(x=(-0.5, 2π * turns + 0.5), y=(-1.4, 1.4), width=560px, height=300px,
    Axes(draw=at.axes), Graph(sin, to=θ), Dot((θ, sin(θ)), show=at.axes))
end
```

```result
Video((640px, 360px, 2s)) do t
  t > 1s && error("no picture after a second")
  Text("fine so far")
end
```

```result
Video((640px, 360px, 4s)) do t
  Text("A still")
end[1.2s]
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 1800px))
const (; frames, at, click, shot) = drive(w, frames=3)
frames()
block(n) = e.nodes[(:block, K.RESULT, page, n)]

@testset "a page plays a video that its code makes" begin
  v = block(1)
  @test v.ready && isempty(v.fault)
  player = v.node.value
  @test player isa VideoPlayer && player.source isa Drawn && player.source.long == 4.0
  # The player has the shape of the video, and it's as wide as the page's text
  body = rect(player).children[1]
  @test abs(body.width / body.height - 16 / 9) < 0.02 && body.width > 600px
  isempty(SHOTS) || shot(joinpath(SHOTS, "video_page.png"))
  # A click on the picture plays it, and the video's own code draws each frame
  seek!(player.source, 2.5)
  click(middle(body) .- (0px, 40px))
  @test playing(player.source)
  pause!(player.source)
  frames()
  # A new number in the sheet makes the video again, and the player carries on at the time where it was
  line = findfirst(==("Turns = 1"), e.buf.lines)
  K.edit!(e.buf, (line, 8), (line, 9), "2")
  frames()
  again = block(1).node.value
  @test again !== player && again.source isa Drawn && abs(position(again.source) - 2.5) < 0.3
  isempty(SHOTS) || shot(joinpath(SHOTS, "video_page_2.png"))
  # The picture is drawn anew for the new number: its graph now has two turns
  @test again.source.width == 640 && !playing(again.source)
end

@testset "code that goes wrong at one time says so in that frame" begin
  player = block(2).node.value
  @test player isa VideoPlayer
  seek!(player.source, 1.5)
  frames()           # the window draws the frame, and it's still there
  @test block(2).node.value === player
  shown = VideoShow.failed(ErrorException("no picture after a second"))
  @test occursin("no picture after a second", shown.children[1].content)
end

@testset "the box of code that ran shows a video in its player" begin
  v = Video(t -> Text("now"), (320px, 180px, 2s))
  @test K.present_outcome(v) isa VideoPlayer && K.present_outcome(v[1s]) isa Still && K.present_outcome(2s) === nothing
end

@testset "a click on the video in the box of code that ran leaves the code and the box there" begin
  v = block(1)
  K.focus(e)
  K.level!(v, 1); frames()
  first_line = findfirst(l -> startswith(l, "Video((640px, 360px), axes=1s"), e.buf.lines)
  K.move!(e, (first_line + 1, 0), false); frames()
  @test K.level(v) == 1 && K.run_here!(e)
  frames(); frames()
  o = only(K.outcomes(e))
  player = o.node.value
  @test player isa VideoPlayer && !playing(player.source)
  shot("video_in_box.png")
  click(middle(rect(player))); frames()
  # The video plays, the caret is where it was, and the page still shows the code and the box
  @test playing(player.source) && e.buf.caret == (first_line + 1, 0) && !K.caretless(e.buf)
  @test K.level(v) == 1 && only(K.outcomes(e)) === o && rect(player) !== nothing
  pause!(player.source)
  K.forget_outcomes!(e)
  K.level!(v, 2); frames()
end

@testset "a page shows a frame as a picture" begin
  still = block(3).node.value
  @test still isa Still && size(still.frame) == (640px, 360px)
  r = rect(still)
  @test abs(r.width / r.height - 16 / 9) < 0.02 && r.width == 640px
end

@testset "$name runs with the names available to a page" for name in ("copper_relay", "fur_detail")
  path = joinpath(dir, "$name.md")
  cp(joinpath(@__DIR__, "../demos/bloodshot/$name.md"), path)
  editor = K.build_editor(path)
  driver = drive(Window(editor, size=(1100px, 900px)), frames=3)
  driver.frames()
  result = editor.nodes[(:block, K.RESULT, path, 1)]
  @test result.ready && isempty(result.fault)
  isempty(result.fault) || @error result.fault
  @test result.node.value isa VideoPlayer
  isempty(SHOTS) || driver.shot(joinpath(SHOTS, "$name.png"))
end
