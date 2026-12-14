# Tests for the `render` block: a picture of some of a SolidCraft design's
# bodies, which Blender renders. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/render_block_test.jl`. They draw in a
# window that isn't on the screen. The tests of a real picture need
# SolidCraft.app and Baku's `ba`, and pass over when the Mac lacks either. Set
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
  # None of them asks SolidCraft or Blender for anything
  @test a.job === nothing && b.job === nothing && c.job === nothing
  @test K.block_name(typeof(a)) == "Render"
  @test any(x -> x isa Tuple && x[1] == "Render", K.INSERTS)
  D.shot("render_notes")
end

if !Engines.available() || Renders.find_ba() === nothing
  @info "SolidCraft.app or Baku's ba isn't on this Mac, so the tests of a real picture were passed over"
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
    # While Blender works, the block keeps the room that the picture will take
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
    @test image_source(quick).width == 400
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
    # Only the bodies that were named went to Blender
    names = Renders.model_names(v.made.model)
    @test "Bus" in names && "Deck" in names && "Coolant manifold, top left" in names
    @test count(n -> startswith(n, "Compute module"), names) >= 6
    @test !any(n -> startswith(n, "Strap"), names)
    D.shot("render_some_bodies")
    K.block_close!(v)
  end
end
