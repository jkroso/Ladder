# Tests for the `render` block: a picture of some of a SolidCraft design's
# bodies, which Ladder's own ray tracer renders. Run them with
# `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/render_block_test.jl`. They draw
# in a window that isn't on the screen. The tests of a real picture need
# SolidCraft.app, and pass over when the Mac lacks it. Set
# `LADDER_SHOTS` to a folder, and they save pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/render" => Renders
@use "../cad/trace" => Tracer
@use "../blocks/render_view" => RV
@use "../cad/engine" => Engines
@use "github.com/jkroso/MiniFB.jl" Window Keys onscroll
@use GeometryBasics: Vec2
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive room_round
@use Skia
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

K.SETTINGS_FILE[] = joinpath(mktempdir(), "settings")
Renders.FOLDER[] = mktempdir()

const dir = mktempdir()
const page = joinpath(dir, "renders.md")

"The `render` block number `n` of the page in the editor `e`"
block(e, n) = e.nodes[(:block, K.RENDER, page, n)]

"Draw frames of `D` until each of the blocks `vs` has its picture, or says why it has none"
settle!(D, vs; limit=300) = begin
  t = time()
  while any(v -> v.job !== nothing || v.made === nothing, vs) && time() - t < limit
    D.frames(1)
    sleep(0.02)
  end
  D.frames()
end

"Draw frames of `D` until `ready()` is true, for a minute at most"
until(ready, D; limit=60) = begin
  t = time()
  while !ready() && time() - t < limit
    D.frames(1)
    sleep(0.005)
  end
  ready()
end

"How see-through the pixel at `(x, y)` of the PNG at `path` is, from 0 for clear to 255 for solid"
alpha_at(path, x, y) = begin
  src = image_source(path)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(src.width), Int32(src.height)))
  pixels = zeros(UInt8, 4 * src.width * src.height)
  GC.@preserve info pixels Skia.sk_image_read_pixels(src.raw, pointer_from_objref(info), pointer(pixels), Csize_t(4 * src.width), Cint(0), Cint(0), Skia.sk_image_caching_hint_t(0))
  pixels[4 * (y * src.width + x) + 4]
end

@testset "the lines under the name say what shows" begin
  v = K.RenderView()
  write(page, "# Renders\n")
  e = K.build_editor(page)
  K.add_child!(e, v)
  K.reread!(v, ["light.sc", "Bodies: Housing, \"Strap, top 1\" , Clip*", "body: Coolant manifold, top left", "view: -10°, 30°", "aspect: 16:9"])
  @test v.target == joinpath(dir, "light.sc")
  @test v.bodies == ["Housing", "Strap, top 1", "Clip*", "Coolant manifold, top left"]
  @test v.view == (-10.0, 30.0) && v.aspect ≈ 16 / 9
  K.reread!(v, ["light.sc"])
  @test isempty(v.bodies) && v.view == K.FIRST_VIEW && v.aspect == 1.5
  # A camera can go over the top and carry roll, and turns are written in (-180°, 180°]
  @test RV.view_of("−20, 120°") == (-20.0, 120.0)
  @test RV.view_of("-10°, 30°, 15°") == (-10.0, 30.0, 15.0)
  @test RV.view_of("-10°, 30°, 0°") == (-10.0, 30.0)
  @test RV.view_of("20") === nothing
  @test RV.view_of("1, 2, 3, 4") === nothing
  @test RV.view_line((190.4, 21.6)) == "view: -170°, 22°"
  @test RV.view_line(Tracer.orient(0.0, 90.0)) == "view: 0°, 90°"
  @test RV.view_line(Tracer.orient(0.0, 100.0)) == "view: 180°, 80°, 180°"
  @test RV.view_line(Tracer.orient(120.0, 89.7, 120.0)) == "view: 0°, 90°"
  # Roundtrip of an arbitrary tumbled orientation through view_line / view_of preserves orientation within rounding
  q_over = Tracer.turned(Tracer.orient(-35.0, 80.0), -15.0, 25.0)
  parsed = RV.view_of(RV.view_line(q_over)[6:end])
  @test parsed !== nothing && 2 * acosd(clamp(abs(sum(q_over .* Tracer.orient(parsed))), 0.0, 1.0)) < 1.5
  # A name with * in it is every body whose name it fits
  @test Renders.fits("LED (12)", "led*") && Renders.fits("LED", "LED*") && !Renders.fits("Big LED", "LED*")
  @test Renders.fits("Clip (2)", "clip (2)") && !Renders.fits("Clip (2)", "Clip")
  @test Renders.fits("a.b(c)", "a.b(*") && !Renders.fits("axb(c)", "a.b(*")
  # Light and studio lines parse colour temperature, hex colours, brightness and studio scaling
  K.reread!(v, ["light.sc", "light: *phosphor*, 3000K, 400", "light: \"LED, inner*\", #ff8800, 50", "studio: 50%"])
  @test length(v.lights) == 2 && v.lights[1][1] == "*phosphor*" && v.lights[1][2][1] > v.lights[1][2][3]
  @test v.lights[2][1] == "LED, inner*" && v.lights[2][2][1] > v.lights[2][2][2] > v.lights[2][2][3]
  @test v.studio ≈ 0.5
  @test RV.studio_of("0.4") ≈ 0.4 && RV.studio_of("0") == 0.0 && RV.studio_of("bad") === nothing
  K.reread!(v, ["light.sc"])
  @test isempty(v.lights) && v.studio === nothing
  # A line `zoom:` says how much bigger than the picture that fits all, and where its middle is in that picture
  K.reread!(v, ["light.sc", "zoom: 250% at 12%, -30%"])
  @test v.zoom == (2.5, 0.12, -0.3)
  K.reread!(v, ["light.sc"])
  @test v.zoom == Tracer.NO_ZOOM
  @test RV.zoom_of("300%") == (3.0, 0.0, 0.0)
  # No further out than all of the part, no further in than MOST_RENDER_ZOOM, and no further to a side than the picture that fits all
  @test RV.zoom_of("50%") == Tracer.NO_ZOOM
  @test RV.zoom_of("5000%")[1] == RV.MOST_RENDER_ZOOM
  @test RV.zoom_of("200% at 90%, −90%") == (2.0, 0.5, -0.5)
  @test RV.zoom_of("200%, 10%") === nothing
  @test RV.zoom_line(Tracer.NO_ZOOM) === nothing && RV.zoom_line((1.001, 0.0, 0.0)) === nothing
  @test RV.zoom_line((2.0, 0.0, 0.0)) == "zoom: 200%"
  @test RV.zoom_line((3.456, 0.1234, -0.5)) == "zoom: 346% at 12.3%, -50%"
  @test all(RV.zoom_of(RV.zoom_line((3.456, 0.1234, -0.5))[7:end]) .≈ (3.46, 0.123, -0.5))
end

@testset "a block says what it lacks" begin
  write(joinpath(dir, "notes.txt"), "words")
  write(page, "# Renders\n\n```render\n```\n\n```render\nnone.sc\n```\n\n```render\nnotes.txt\n```\n")
  e = K.build_editor(page)
  w = Window(e, size=(900px, 700px))
  w.focus = e
  D = drive(w, frames=3, latest=true)
  D.frames()
  a, b, c = block(e, 1), block(e, 2), block(e, 3)
  @test isempty(a.target) && b.target == joinpath(dir, "none.sc")
  # None of them asks SolidCraft for anything, and nothing is rendered
  @test a.job === nothing && b.job === nothing && c.job === nothing
  @test K.block_name(typeof(a)) == "Render"
  @test any(x -> x isa Tuple && x[1] == "Render", K.INSERTS)
  # A block that says what it lacks is a card while it's selected, with the frame round its words
  s, _ = K.view_lines(e, b)
  e.buf.caret = e.buf.anchor = (s, 0)
  D.frames()
  card = K.card_round(b)
  @test K.shown_picked(b) && K.pick_look(b, K.num(rect(b).height)) == :shadow
  @test card !== nothing && K.num(card.height) > 0.9K.num(rect(b).height)
  D.shot("render_notes")
end

@testset "the words that show while a picture is made are in the middle of its room" begin
  was = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    cp(joinpath(K.pages_dir[], "bracket.sc"), joinpath(dir, "bracket.sc"), force=true)
    write(page, "# Renders\n\nThe holes are !`hole = 9mm` across.\n\n```render\nbracket.sc\n```\n")
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 900px))
    w.focus = e
    D = drive(w, frames=1, latest=true)
    # In the first frame the page has no numbers yet, so the block waits, and SolidCraft isn't asked for anything
    D.frames()
    v = block(e, 1)
    @test v.made === nothing && v.job === nothing
    room = room_round(w, v)
    @test room !== nothing && room.left > 100
    @test room.left ≈ room.right atol=3
    @test room.top ≈ room.bottom atol=6
    D.shot("render_waiting")
    K.block_close!(v)
  finally
    K.CALC_ASYNC[] = was
  end
end

@testset "a page that opens again shows its picture at once, and asks for one only with the page's numbers" begin
  # The page runs from the top down in the background, as it does in a window on the screen
  was, kept = K.CALC_ASYNC[], Renders.FOLDER[]
  K.CALC_ASYNC[] = true
  # A cache folder of its own, as its pictures are only stand-ins
  Renders.FOLDER[] = mktempdir()
  try
    design = joinpath(dir, "bracket.sc")
    cp(joinpath(K.pages_dir[], "bracket.sc"), design, force=true)
    write(page, """
    # Renders

    The holes are !`hole = 9mm` across.

    ```render
    bracket.sc
    ```
    """)
    # The cache folder has the pictures with the page's numbers, so SolidCraft isn't asked for the bodies, and nothing is rendered
    pictured(hole) = begin
      out = Renders.picture_path(design, String[], Dict("hole" => hole), K.FIRST_VIEW, (1600, 1067), Renders.RAYS)
      mkpath(dirname(out))
      cp(joinpath(@__DIR__, "web_moving.png"), out, force=true)
      out
    end
    nine, ten = pictured("9 mm"), pictured("10 mm")
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 900px))
    w.focus = e
    D = drive(w, frames=1, latest=true)
    D.frames()
    v = block(e, 1)
    @test K.page_runs(e)
    @test "hole" in K.block_takes(K.RenderView, e, 1)
    # Until the page's run gives the block its numbers, it asks for no picture, and has none to show
    @test v.asked === nothing && v.job === nothing && v.made === nothing
    t = time()
    while v.made === nothing && time() - t < 60
      D.frames(); sleep(0.01)
    end
    @test v.asked !== nothing && v.asked[6] == Dict("hole" => "9 mm")
    @test v.made !== nothing && v.made.out == nine
    # While it's selected, its picture is a card, with a block's round corners
    s, _ = K.view_lines(e, v)
    e.buf.caret = e.buf.anchor = (s, 0)
    D.frames(2)
    card = K.card_round(v)
    @test K.shown_picked(v) && K.pick_look(v, K.num(rect(v).height)) == :shadow
    @test card !== nothing && card.from.from === v.parts[:shot] && K.own_card(v.parts[:shot]) == K.BLOCK_ROUND
    @test K.own_line(v.parts[:shot]) === nothing   # a picture has no line to make sharper
    # A changed number gives the block its new numbers, and the picture with them
    lines = copy(e.buf.lines)
    i = findfirst(l -> occursin("hole = 9mm", l), lines)
    K.edit!(e.buf, (i, 0), (i, length(lines[i])), replace(lines[i], "9mm" => "10mm"))
    K.touch!(e)
    t = time()
    while v.made.out != ten && time() - t < 60
      D.frames(); sleep(0.01)
    end
    @test v.asked[6] == Dict("hole" => "10 mm") && v.made.out == ten
    write(page, join(e.buf.lines, "\n"))

    # The page opens again. Its first frame shows the picture that it showed last, before the page has its numbers.
    e2 = K.build_editor(page)
    w2 = Window(e2, size=(1000px, 900px))
    w2.focus = e2
    D2 = drive(w2, frames=1, latest=true)
    D2.frames()
    v2 = block(e2, 1)
    @test v2.asked === nothing && v2.job === nothing
    @test v2.made !== nothing && v2.made.out == ten
    @test haskey(v2.parts, :shot)
    # Once the numbers come, they give the same picture, and nothing is rendered
    t = time()
    while v2.asked === nothing && time() - t < 60
      D2.frames(); sleep(0.01)
    end
    @test v2.asked[6] == Dict("hole" => "10 mm")
    @test v2.job === nothing && v2.made.out == ten
    foreach(K.block_close!, [v, v2])

    # The page's file changed while it was shut. The last picture shows until the numbers give the right one.
    write(page, replace(read(page, String), "10mm" => "9mm"))
    e3 = K.build_editor(page)
    w3 = Window(e3, size=(1000px, 900px))
    w3.focus = e3
    D3 = drive(w3, frames=1, latest=true)
    D3.frames()
    v3 = block(e3, 1)
    @test v3.asked === nothing && v3.made !== nothing && v3.made.out == ten
    t = time()
    while v3.made.out != nine && time() - t < 60
      D3.frames(); sleep(0.01)
    end
    @test v3.asked[6] == Dict("hole" => "9 mm") && v3.made.out == nine
    K.block_close!(v3)
    # A page that doesn't show the bodies from there has no picture to show until its numbers come
    @test Renders.recall(page, design, String[], (10.0, 20.0), (1600, 1067)) === nothing
    @test Renders.recall(joinpath(dir, "other.md"), design, String[], K.FIRST_VIEW, (1600, 1067)) === nothing
  finally
    K.CALC_ASYNC[], Renders.FOLDER[] = was, kept
  end
end

if !Engines.available()
  @info "SolidCraft.app isn't on this Mac, so the tests of a real picture were passed over"
else
  @testset "a design's bodies show as a picture in the page" begin
    design = joinpath(dir, "bracket.sc")
    cp(joinpath(K.pages_dir[], "bracket.sc"), design, force=true)
    before = read(design)
    write(page, """
    # Renders

    The holes are !`hole = 9mm` across.

    ```render
    bracket.sc
    ```

    ```render
    bracket.sc
    bodies: Body1, Nope
    ```
    """)
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 1400px))
    w.focus = e
    D = drive(w, frames=3, latest=true)
    D.frames()
    whole, wrong = block(e, 1), block(e, 2)
    # While the picture is made, the block keeps the room that it will take
    @test whole.job !== nothing
    settle!(D, [whole, wrong])
    @test isempty(whole.made.problem) && isfile(whole.made.out)
    # The design took the page's number, and the file kept its own
    @test whole.asked[6] == Dict("hole" => "9 mm")
    @test read(design) == before
    # The picture is as wide as the text, in the picture's shape, with the page behind the part
    r = rect(whole.parts[:shot])
    @test K.num(r.width) ≈ K.num(e.width) atol=1
    @test K.num(r.height) ≈ K.num(r.width) / 1.5 atol=1
    src = image_source(whole.made.out)
    @test (src.width, src.height) == (1600, 1067)
    @test alpha_at(whole.made.out, 3, 3) == 0
    @test alpha_at(whole.made.out, 800, 533) == 255
    # A name that the design has no body for says which bodies it has
    @test wrong.made !== nothing && occursin("no body called Nope", wrong.made.problem) && occursin("Body1", wrong.made.problem)
    D.shot("render_page")

    # Its buttons: the first shows the picture in the whole window, and the second goes to the file
    f = K.fills(e)[objectid(whole)]
    @test f.what == (:go, design) && f.also == (:picture, whole.made.out)
    @test occursin("data:image/png;base64,", K.block_html(e, whole))

    # The same picture again comes from the cache folder at once
    j = Renders.start(design; changes=Dict("hole" => "9 mm"), size=(1600, 1067))
    @test j.done && j.out == whole.made.out

    # A drag turns the part. The picture follows the camera while it goes on, straight from the card.
    D.press(r)
    x, y = K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)
    D.at((x + 60, y + 20))
    q_drag = Tracer.turned(Tracer.orient(K.FIRST_VIEW), -24, 8)
    @test whole.turning == q_drag
    @test until(() -> whole.followed !== nothing && whole.followed.view == whole.turning, D)
    @test whole.live !== nothing && whole.live.model == whole.made.model
    # It has the whole picture's pixels, and the few rays that the card sends in one frame
    @test whole.followed.size == (1600, 1067) && 1 <= whole.followed.rays <= 64
    @test whole.job === nothing && Renders.following()
    D.shot("render_following")
    # A camera that stands still gets more rays in each frame
    had = whole.followed.rays
    @test until(() -> whole.followed.rays > had + 8, D)
    @test whole.followed.view == whole.turning
    # The mouse lets go: the block's line says where the camera is, and Ladder renders the whole picture from there
    expected_line = RV.view_line(q_drag)
    expected_view = RV.view_of(expected_line[6:end])
    D.release()
    @test any(l -> l == expected_line, e.buf.lines)
    @test whole.view == expected_view && whole.turning === nothing
    D.frames(2)
    # The picture that followed the camera shows until the whole one comes, and the card works no more for it
    @test whole.live === nothing && (whole.followed !== nothing || whole.made.view == expected_view)
    # While Ladder renders it, a spinner turns in the picture's top right corner, and no words say so under it
    @test whole.job === nothing || RV.rendering(whole)
    whole.job === nothing || D.shot("render_spinner")
    settle!(D, [whole])
    @test isempty(whole.made.problem) && whole.made.view == expected_view
    @test whole.followed === nothing
    D.shot("render_turned")
    # Two clicks put the camera back where it starts, and take the line out
    D.click(rect(whole.parts[:shot])); D.click(rect(whole.parts[:shot]))
    @test !any(l -> startswith(l, "view:"), e.buf.lines)
    @test whole.view == K.FIRST_VIEW
    settle!(D, [whole])
    @test whole.made.view == K.FIRST_VIEW && whole.followed === nothing

    # Scrolling with no key held scrolls the page, and doesn't zoom
    r = rect(whole.parts[:shot])
    D.at((K.num(r.left + r.width / 4), K.num(r.top + r.height / 4)))
    @test onscroll(whole.parts[:shot], MouseScroll(Vec2{px}(0px, 5px), w)) === nothing
    @test whole.zooming === nothing
    # With ⌘ held, it zooms round the mouse, and the picture follows the camera from the card
    w.keys |= HOLD_CMD
    onscroll(w, Vec2{px}(0px, 5px))
    w.keys ⊻= HOLD_CMD
    z = exp(0.5)
    @test whole.zooming !== nothing && whole.zooming[1] ≈ z
    # The place under the mouse is half way to the left edge and half way to the top: it stays there
    @test whole.zooming[2] ≈ -0.5 + 0.5 / z && whole.zooming[3] ≈ 0.5 - 0.5 / z
    @test until(() -> whole.followed !== nothing && whole.followed.zoom == whole.zooming, D)
    @test whole.job === nothing
    # Once the wheel rests, the block's line says where it zoomed, and Ladder renders the whole picture from there
    @test !any(l -> startswith(l, "zoom:"), e.buf.lines)
    zoomed = whole.zooming
    @test until(() -> whole.zooming === nothing, D)
    line = only(filter(l -> startswith(l, "zoom:"), e.buf.lines))
    @test line == RV.zoom_line(zoomed) && whole.zoom == RV.zoom_of(line[7:end])
    @test !any(l -> startswith(l, "view:"), e.buf.lines)
    settle!(D, [whole])
    @test isempty(whole.made.problem) && whole.made.zoom == whole.zoom && whole.made.view == K.FIRST_VIEW
    @test whole.followed === nothing && whole.live === nothing
    D.shot("render_zoomed")
    # ⌘Z takes the zoom back
    D.key(Keys.z, Keys.cmd)
    @test !any(l -> startswith(l, "zoom:"), e.buf.lines) && whole.zoom == Tracer.NO_ZOOM
    # A drag after a zoom keeps the zoom, and both lines are written when the mouse lets go
    D.key(Keys.z, Keys.cmd, Keys.shft)
    @test whole.zoom == RV.zoom_of(line[7:end])
    D.press(r)
    D.at((K.num(r.left + r.width / 2) + 30, K.num(r.top + r.height / 2)))
    D.release()
    @test any(l -> startswith(l, "view:"), e.buf.lines) && any(l -> l == line, e.buf.lines)
    settle!(D, [whole])
    @test whole.made.zoom == whole.zoom
    # Two clicks put the camera back where it starts, with the picture that fits all of the part
    D.click(rect(whole.parts[:shot])); D.click(rect(whole.parts[:shot]))
    @test !any(l -> startswith(l, "view:") || startswith(l, "zoom:"), e.buf.lines)
    @test whole.view == K.FIRST_VIEW && whole.zoom == Tracer.NO_ZOOM
    settle!(D, [whole])
    @test whole.made.view == K.FIRST_VIEW && whole.made.zoom == Tracer.NO_ZOOM

    # Motion mode: the button beside the block's corner turns it on, and the picture then follows the camera all the time
    button = only(K.corner_buttons(whole))
    @test button.icon == "camera-video" && !button.on && startswith(button.tip, "Motion mode")
    r = rect(whole.parts[:shot])
    D.at((K.num(r.left) + 40, K.num(r.top) + 40)); D.frames()
    column = K.corner_column(e)
    @test column !== nothing && button in column[3]
    D.click(rect(button))
    @test whole.moving && whole.job === nothing
    button = only(K.corner_buttons(whole))
    @test button.on && button.tip == "Render in full detail"
    @test until(() -> whole.followed !== nothing && whole.followed.view == Tracer.orient(K.FIRST_VIEW), D)
    # A drag turns the part, and when the mouse lets go the camera stays there: no line, and no whole picture
    x, y = K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)
    D.press(r)
    D.at((x - 50, y - 10))
    D.release()
    there = Tracer.turned(Tracer.orient(K.FIRST_VIEW), 20, -4)
    @test whole.turning == there && whole.moving
    @test !any(l -> startswith(l, "view:"), e.buf.lines)
    @test until(() -> whole.followed.view == there, D)
    @test whole.job === nothing && whole.live !== nothing
    # The camera stands still, so the picture gets as many rays as a whole one, and then the card rests
    @test until(() -> whole.followed.rays == Renders.RAYS && !Renders.busy(whole.live), D; limit=120)
    # Once full rays finish at scale 1, Live releases its GPU Shot buffers until the camera moves again
    @test whole.live.done && isempty(whole.live.shots)
    D.shot("render_motion")
    # A second drag goes on from there — and tumbling past the top pole works with no gimbal lock
    D.press(r)
    D.at((x - 25, y + 250))
    D.release()
    over_top = Tracer.turned(there, 10, 100)
    @test whole.turning == over_top
    @test Tracer.frame(over_top)[3][3] < 0
    @test until(() -> whole.followed.view == whole.turning && length(whole.live.shots) <= 1, D)
    # The button turns motion mode off: the block's line gets where the camera is, and Ladder renders the whole picture
    expected_motion_line = RV.view_line(over_top)
    expected_motion_view = RV.view_of(expected_motion_line[6:end])
    D.at((K.num(r.left) + 40, K.num(r.top) + 40)); D.frames()
    D.click(rect(only(K.corner_buttons(whole))))
    @test !whole.moving && whole.turning === nothing
    @test any(l -> l == expected_motion_line, e.buf.lines) && whole.view == expected_motion_view
    settle!(D, [whole])
    @test isempty(whole.made.problem) && whole.made.view == expected_motion_view && whole.made.samples == Renders.RAYS
    @test whole.live === nothing && whole.followed === nothing
    # Motion mode that's turned off with the camera where the line says changes no line, and shows the whole picture again
    lines = copy(e.buf.lines)
    RV.motion!(whole, true)
    @test until(() -> whole.followed !== nothing, D)
    RV.motion!(whole, false)
    settle!(D, [whole])
    @test e.buf.lines == lines && whole.followed === nothing && whole.made.view == expected_motion_view
    # The card keeps the bodies of no picture that's made no more, and idle parts can be expired off the card
    @test isempty(Renders.HELD)
    @test length(Renders.PARTS) <= Renders.MOST_PARTS
    Renders.expire_parts!(0.0)
    @test isempty(Renders.PARTS)

    foreach(K.block_close!, [whole, wrong])
    @test isempty(Engines.RUNNING)
  end

  @testset "a picture that's on its way when the camera moves again never shows" begin
    design = joinpath(dir, "bracket.sc")
    cp(joinpath(K.pages_dir[], "bracket.sc"), design, force=true)
    write(page, "# Renders\n\n```render\nbracket.sc\n```\n")
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 900px))
    w.focus = e
    D = drive(w, frames=3, latest=true)
    D.frames()
    v = block(e, 1)
    settle!(D, [v])
    @test isempty(v.made.problem)
    r = rect(v.parts[:shot])
    x, y = K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)
    # The line `view:` for the place that the picture which shows now was made from
    seen() = RV.view_line(v.followed !== nothing ? v.followed.view : v.made.view)
    here() = RV.view_line(v.turning !== nothing ? v.turning : v.view)
    follows() = until(() -> v.followed !== nothing && v.followed.view == v.turning, D)
    # A drag that ends, so that Ladder starts the whole picture from there
    turn!(dx) = begin
      D.press(r); D.at((x + dx, y))
      @test follows()
      D.release(); D.frames(2)
      @test v.job !== nothing && v.job.stage == :render
      v.job
    end

    # The mouse lets go of a second drag while the picture of the first is on its way
    first = turn!(40)
    turn!(90)
    wrong = String[]
    @test until(D) do
      seen() == here() || push!(wrong, seen())
      v.job === nothing
    end
    @test isempty(wrong)
    @test first.done && v.made !== first && RV.view_line(v.made.view) == here() && v.followed === nothing

    # The camera stands still in the middle of a drag for as long as a whole picture takes
    turn!(-60)
    D.press(r); D.at((x - 100, y))
    @test follows()
    from = time()
    until(D) do
      seen() == here() || push!(wrong, seen())
      v.live !== nothing && v.live.done && time() - from > 6
    end
    @test isempty(wrong) && v.job === nothing
    D.release()
    settle!(D, [v])
    @test isempty(v.made.problem) && RV.view_line(v.made.view) == here()
    # A job that was stopped leaves no half-made picture behind
    @test !any(f -> occursin(".part.", f), readdir(Renders.folder())) && !isfile(".part.png")
    K.block_close!(v)
    @test isempty(Renders.HELD)
  end

  @testset "some bodies of a design with many show together" begin
    design = joinpath(dir, "satellite.sc")
    cp(joinpath(K.pages_dir[], "satellite.sc"), design, force=true)
    write(page, """
    # Renders

    ```render
    satellite.sc
    bodies: Bus, Deck, Compute module*
    body: Coolant manifold, top left
    aspect: 2
    ```
    """)
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 900px))
    w.focus = e
    D = drive(w, frames=3, latest=true)
    D.frames()
    v = block(e, 1)
    settle!(D, [v])
    @test isempty(v.made.problem) && isfile(v.made.out)
    src = image_source(v.made.out)
    @test (src.width, src.height) == (1600, 800)
    # Only the bodies that were named were rendered
    names = Renders.model_names(v.made.model)
    @test "Bus" in names && "Deck" in names && "Coolant manifold, top left" in names
    @test count(n -> startswith(n, "Compute module"), names) >= 6
    @test !any(n -> startswith(n, "Strap"), names)
    D.shot("render_some_bodies")
    K.block_close!(v)
  end
end
