# Tests for the `render` block: a picture of some of a SolidCraft design's
# bodies, which Ladder's own ray tracer renders. Run them with
# `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/render_block_test.jl`. They draw
# in a window that isn't on the screen. The tests of a real picture need
# SolidCraft.app, and pass over when the Mac lacks it. Set
# `LADDER_SHOTS` to a folder, and they save pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/render" => Renders
@use "../blocks/render_view" => RV
@use "../cad/engine" => Engines
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive
@use Skia

K.SETTINGS_FILE[] = joinpath(mktempdir(), "settings")
Renders.FOLDER[] = mktempdir()

const dir = mktempdir()
const page = joinpath(dir, "renders.md")

"The `render` block number `n` of the page in the editor `e`"
block(e, n) = e.nodes[(:block, K.RENDER, page, n)]

"Draw frames of `D` until each of the blocks `vs` has its picture, or says why it has none"
settle!(D, vs; limit=300) = begin
  t = time()
  while any(v -> v.job !== nothing || v.look !== nothing || v.made === nothing, vs) && time() - t < limit
    D.frames(1)
    sleep(0.02)
  end
  D.frames()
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
  # A camera can't go over the top, and a turn is written from -180° to 180°
  @test RV.view_of("−20, 120°") == (-20.0, 89.0)
  @test RV.view_of("20") === nothing
  @test RV.view_line((190.4, 21.6)) == "view: -170°, 22°"
  # A name with * in it is every body whose name it fits
  @test Renders.fits("LED (12)", "led*") && Renders.fits("LED", "LED*") && !Renders.fits("Big LED", "LED*")
  @test Renders.fits("Clip (2)", "clip (2)") && !Renders.fits("Clip (2)", "Clip")
  @test Renders.fits("a.b(c)", "a.b(*") && !Renders.fits("axb(c)", "a.b(*")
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
    # While it's selected, its picture is a card, with square corners
    s, _ = K.view_lines(e, v)
    e.buf.caret = e.buf.anchor = (s, 0)
    D.frames(2)
    card = K.card_round(v)
    @test K.shown_picked(v) && K.pick_look(v, K.num(rect(v).height)) == :shadow
    @test card !== nothing && card.from.from === v.parts[:shot] && K.own_card(v.parts[:shot]) == 0px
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

    # A drag turns the part: quick pictures while it goes on, then the block's line says where the camera is
    D.press(r)
    x, y = K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)
    D.at((x + 60, y + 20))
    @test whole.turning == (K.FIRST_VIEW[1] - 24, K.FIRST_VIEW[2] + 8)
    t = time()
    while whole.quick === nothing && time() - t < 60
      D.frames(1); sleep(0.02)
    end
    @test whole.quick !== nothing && whole.quick[2] == whole.turning
    quick = whole.quick[1]
    @test image_source(quick).width == 800
    D.release()
    @test any(l -> l == "view: -59°, 30°", e.buf.lines)
    @test whole.view == (-59.0, 30.0)
    settle!(D, [whole])
    @test isempty(whole.made.problem) && whole.made.view == (-59.0, 30.0)
    # The quick picture went once the whole one came
    @test whole.quick === nothing && !isfile(quick)
    D.shot("render_turned")
    # Two clicks put the camera back where it starts, and take the line out
    D.click(rect(whole.parts[:shot])); D.click(rect(whole.parts[:shot]))
    @test !any(l -> startswith(l, "view:"), e.buf.lines)
    @test whole.view == K.FIRST_VIEW

    foreach(K.block_close!, [whole, wrong])
    @test isempty(Engines.RUNNING)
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
