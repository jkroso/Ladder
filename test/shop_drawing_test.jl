# Tests for the `shopdrawing` block of main.jl: a sheet of a SolidCraft design's
# 2D drawing, shown in a document. Run them with
# `julia -O0 --project=. test/shop_drawing_test.jl`. They draw in a window
# that isn't on the screen. The tests of a real design need SolidCraft.app,
# and pass over when it isn't on this Mac. Set `LADDER_SHOTS` to a folder, and
# they save a picture of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/drawing" => Drawings
@use "../cad/engine" => Engines
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use Colors: @colorant_str
@use Skia
@use "./drive" drive room_round
@use "../cad/sheet_editor" => Sheets

K.SETTINGS_FILE[] = joinpath(mktempdir(), "settings")

# A sheet as SolidCraft writes one: a border, two views, a dimension on the first, the second's name, and a title block
const SVG = """
<svg xmlns="http://www.w3.org/2000/svg" width="420mm" height="297mm" viewBox="0 0 420 297" fill="none" stroke="#000" stroke-linecap="round" stroke-linejoin="round">
<g data-object="1" data-kind="drawing_border"><path d="M10 10L410 10L410 287L10 287Z" stroke-width="0.7"/></g>
<g data-object="20" data-kind="view"><path d="M50 50L150 50L150 100L50 100Z" stroke-width="0.5"/><path d="M60 75L140 75" stroke-width="0.25" stroke-dasharray="4 2" stroke-dashoffset="1"/></g>
<g data-object="30" data-kind="view"><path d="M250 150L300 150L300 200L250 200Z" stroke-width="0.5" stroke="#c00"/></g>
<g data-object="21" data-kind="dimension"><path d="M50 110L150 110" stroke-width="0.25"/><path d="M95 104L105 104L105 108L95 108Z" fill="#000" stroke="none" fill-rule="evenodd"/></g>
<g data-object="30" data-kind="view_label"><path d="M250 140L270 140L270 144L250 144Z" fill="#000" stroke="none"/></g>
<g data-object="2" data-kind="title_block"><path d="M300 240L410 240L410 287L300 287Z" stroke-width="0.35"/></g>
</svg>
"""

const VIEWS = Drawings.View[(name="Front", object="20", with=["21"], parent=""), (name="Right of Front", object="30", with=String[], parent="20")]

@testset "a sheet is read from SolidCraft's SVG" begin
  s = Drawings.read_svg(SVG)
  @test s.size == (420.0, 297.0)
  @test [g.kind for g in s.groups] == ["drawing_border", "view", "view", "dimension", "view_label", "title_block"]
  @test [g.object for g in s.groups] == ["1", "20", "30", "21", "30", "2"]
  line, dashed = s.groups[2].marks
  @test line.wide == 0.5f0 && isempty(line.dash) && line.colour === nothing
  @test dashed.dash == Float32[4, 2] && dashed.offset == 1f0
  # A colour of the drawing's own stays, and black takes the colour that the sheet is drawn in
  @test s.groups[3].marks[1].colour !== nothing
  words = s.groups[4].marks[2]
  @test words.wide == 0 && words.evenodd
  # Text that isn't a sheet gives none
  @test Drawings.read_svg("not a sheet") === nothing
end

@testset "SolidCraft's name for a part of a drawing is the number that the SVG has" begin
  @test Drawings.object_of("0") == "0"
  @test Drawings.object_of("10") == "32"
  # Each character is five bits, and the alphabet has no i, l, o or u
  @test Drawings.object_of("z") == "31" && Drawings.object_of("zz") == "1023" && Drawings.object_of("j") == "18"
end

@testset "a view is cut out of its sheet with what's measured on it" begin
  s = Drawings.read_svg(SVG)
  all = Drawings.whole(s)
  @test all.groups == 1:6 && all.box == (0.0, 0.0, 420.0, 297.0)
  front = Drawings.part(s, VIEWS[1:1], VIEWS)
  # The view and its dimension, without the border, the other view and the title block
  @test front.groups == [2, 4]
  @test front.box[1] < 50 && front.box[1] > 40 && front.box[2] < 50
  @test front.box[1] + front.box[3] > 150 && front.box[2] + front.box[4] > 110 && front.box[2] + front.box[4] < 120
  right = Drawings.part(s, VIEWS[2:2], VIEWS)
  # A view's name is beside it, so it shows with it
  @test right.groups == [3, 5]
  @test right.box[2] < 140
  both = Drawings.part(s, VIEWS, VIEWS)
  @test both.groups == [2, 3, 4, 5]
  # A sheet that draws none of the views gives no part
  @test Drawings.part(s, Drawings.View[(name="Gone", object="99", with=String[], parent="")], VIEWS) === nothing
  Drawings.free!(s)
end

@testset "a sheet is drawn in the colour that's asked for" begin
  s = Drawings.read_svg(SVG)
  image = Drawings.picture(s, Drawings.whole(s), 420, 297, colorant"rgb(0,0,255)")
  @test image != C_NULL
  Skia.sk_image_unref(image)
  # As SVG for a web page, black is the colour of the text round it, and the drawing's own colours stay
  out = Drawings.svg(s, Drawings.part(s, VIEWS[2:2], VIEWS))
  @test occursin("stroke=\"currentColor\"", out)
  @test occursin("stroke=\"#cc0000\"", out)
  @test occursin("fill=\"currentColor\"", out)
  @test !occursin("M10 10L410 10", out)
  all = Drawings.svg(s)
  @test occursin("viewBox=\"0 0 420 297\"", all)
  @test occursin("stroke-dasharray=\"4 2\" stroke-dashoffset=\"1\"", all)
  Drawings.free!(s)
end

const dir = mktempdir()
const page = joinpath(dir, "drawings.md")

"The `shopdrawing` block number `n` of the page in the editor `e`"
block(e, n) = e.nodes[(:block, K.SHOPDRAWING, page, n)]

"Draw frames of `D` until each of the blocks `vs` has its sheet, or says why it has none"
settle!(D, vs) = begin
  t = time()
  while any(v -> v.job !== nothing || v.made === nothing, vs) && time() - t < 120
    D.frames(1)
    sleep(0.01)
  end
  D.frames()
end

@testset "a block says what it lacks" begin
  write(joinpath(dir, "notes.txt"), "words")
  write(page, "# Drawings\n\n```shopdrawing\n```\n\n```shopdrawing\nnone.sc\n```\n\n```shopdrawing\nnotes.txt\n```\n")
  e = K.build_editor(page)
  w = Window(e, size=(900px, 700px))
  w.focus = e
  D = drive(w, frames=3, latest=true)
  D.frames()
  a, b, c = block(e, 1), block(e, 2), block(e, 3)
  @test isempty(a.target) && b.target == joinpath(dir, "none.sc")
  # None of them asks SolidCraft for anything
  @test a.job === nothing && b.job === nothing && c.job === nothing
  @test K.block_name(typeof(a)) == "Shop Drawing"
  @test any(x -> x isa Tuple && x[1] == "Shop Drawing", K.INSERTS)
  D.shot("drawing_notes")
end

@testset "the lines under the name choose what shows" begin
  v = K.ShopDrawingView()
  write(page, "# Drawings\n")
  e = K.build_editor(page)
  K.add_child!(e, v)
  K.reread!(v, ["part.sc", "sheet: 2", "view: Front , Detail of Front", "drawing: Welds"])
  @test v.target == joinpath(dir, "part.sc")
  @test v.sheet == "2" && v.drawing == "Welds" && v.views == ["Front", "Detail of Front"]
  K.reread!(v, ["Sheet: Plate", "part.sc"])
  @test v.target == joinpath(dir, "part.sc") && v.sheet == "Plate" && isempty(v.views) && isempty(v.drawing)
end

if !Engines.available()
  @info "SolidCraft.app isn't on this Mac, so the tests of a real design were passed over"
else
  # The Mac's print panel, as a person answers it: the PDF that it was given, and its title
  const PRINTED = Ref{Any}(nothing)
  Sheets.print_sheets!(v::Sheets.DesignView, window, bytes::Vector{UInt8}, title::String) = (PRINTED[] = (bytes, title))

  @testset "a design's sheet shows in the page" begin
    design = joinpath(dir, "bracket.sc")
    cp(joinpath(K.pages_dir[], "bracket.sc"), design)
    before = read(design)
    write(page, """
    # Drawings

    The holes are !`hole = 11mm` across.

    ```shopdrawing
    bracket.sc
    ```

    ```shopdrawing
    bracket.sc
    view: Front, nope
    ```

    ```shopdrawing
    bracket.sc
    view: front
    sheet: 3
    ```
    """)
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 1300px))
    w.focus = e
    D = drive(w, frames=3, latest=true)
    D.frames()
    vs = [block(e, n) for n in 1:3]
    # While SolidCraft draws the sheet, the words that say so are in the middle of its room
    @test vs[1].made === nothing
    room = room_round(w, vs[1])
    @test room !== nothing && room.left > 100
    @test room.left ≈ room.right atol=3
    @test room.top ≈ room.bottom atol=6
    D.shot("drawing_waiting")
    settle!(D, vs)
    whole, wrong, missing_sheet = vs
    s = K.drawing_sheet(whole)
    @test s !== nothing && s.size == (420.0, 297.0)
    @test isempty(whole.made.problem)
    # The sample has a drawing of its own, with dimensions
    @test whole.made.own
    @test sort([v.name for v in whole.made.views]) == ["Above Front", "Front", "Iso front right", "Right of Front"]
    @test sum(length(v.with) for v in whole.made.views) >= 6
    # The design took the page's number, and the file kept its own
    @test whole.asked[5] == Dict("hole" => "11 mm")
    @test read(design) == before
    # The sheet is as wide as the text, in the sheet's shape, and has ink in the colour of the text
    r = rect(whole.parts[:area])
    @test K.num(r.width) ≈ K.num(e.width) atol=1
    @test K.num(r.height) ≈ K.num(r.width) * 297 / 420 atol=1
    @test whole.shot !== nothing && whole.shot[2] != C_NULL
    # A name that the sheet has no view for shows the whole sheet, and says so
    @test wrong.parts[:unknown] == ["nope"]
    @test K.drawing_part(wrong).box == (0.0, 0.0, 420.0, 297.0)
    # A sheet that the drawing lacks shows none
    @test K.drawing_sheet(missing_sheet) === nothing
    @test occursin("no sheet", missing_sheet.made.problem)
    D.shot("drawing_page")

    # One view shows without the border, and is smaller than the sheet
    write(page, "# Drawings\n\n```shopdrawing\nbracket.sc\nview: front\n```\n")
    e2 = K.build_editor(page)
    w2 = Window(e2, size=(1000px, 900px))
    w2.focus = e2
    D2 = drive(w2, frames=3, latest=true)
    D2.frames()
    one = block(e2, 1)
    settle!(D2, [one])
    p = K.drawing_part(one)
    @test p.box[3] < 200 && p.box[4] < 200
    @test !(1 in p.groups)
    @test isempty(one.parts[:unknown])
    html = K.block_html(e2, one)
    @test startswith(html, "<div class=\"ladder-widget\"") && occursin("<svg", html) && occursin("currentColor", html)
    D2.shot("drawing_view")

    # Its buttons: the sheet fills the window, where it draws itself, and the other goes to the file
    f = K.fills(e2)[objectid(one)]
    @test f.what == (:go, design) && f.also == (:drawn, one)
    @test parentmodule(K.wide_tip).part_name(f) == "shop drawing"
    size = K.drawn_size(one)
    @test size[1] ≈ p.box[3] * 96 / 25.4
    K.fill_window!(e2, f.also, f)
    D2.frames(4)
    z = K.zoom_view(e2)
    @test z.what == (:drawn, one)
    @test K.subject_size(z) == (Float64(size[1]), Float64(size[2]))
    D2.shot("drawing_filled")
    K.zoom_out!(z)
    D2.frames()

    # A closed block gives back its sheet, and leaves none of SolidCraft's programs running
    foreach(K.block_close!, [vs; one])
    @test K.drawing_sheet(one) === nothing && one.shot === nothing
    @test isempty(Engines.RUNNING)
  end

  @testset "the block's second button goes to the sheet in the design's file" begin
    design = joinpath(dir, "bracket.sc")
    isfile(design) || cp(joinpath(K.pages_dir[], "bracket.sc"), design)
    write(page, "# Drawings\n\n```shopdrawing\nbracket.sc\nview: front\n```\n")
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 800px))
    w.focus = e
    D = drive(w, frames=3, latest=true)
    D.frames()
    one = block(e, 1)
    settle!(D, [one])
    f = K.fills(e)[objectid(one)]
    @test K.go_tip(one, f.what[2]) == "Go to the drawing in bracket.sc"
    K.go_view!(one)
    @test e.buf.path == design
    # The file has its bytes under the design, and the design shows in two ways: its model and its drawing. The drawing shows.
    @test K.levels(e) == ("the file's bytes", "the design") && K.level(e) == 2
    @test K.tag_names(e, 2) == ("3D", "2D") && K.way(e, 2) == 2
    # The design's editor shows its drawing, with the file's path and the ladder in its toolbar
    @test K.crumb_in_page(e)
    t = time()
    shown() = (v = get(e.nodes, (:design, design), nothing); v !== nothing && (s = Sheets.sheets(v); s.marks !== nothing && !s.reading && s.zoom > 0))
    while !shown() && time() - t < 120
      D.frames(1)
      sleep(0.01)
    end
    D.frames()
    v = e.nodes[(:design, design)]
    s = Sheets.sheets(v)
    @test v.sheet
    # It's the whole sheet, though the block showed one view, and it fits the page
    @test s.marks.size == (420.0, 297.0) && Sheets.sheet_name(s) == "Sheet 1"
    D.shot("drawing_of_file")
    # The palette's Print prints every sheet of the drawing, as the Print button of its toolbar does
    @test K.works_here(e, Val(:print))
    K.print!(e, w)
    t = time()
    while PRINTED[] === nothing && time() - t < 30
      D.frames(1)
      sleep(0.05)
    end
    @test PRINTED[] !== nothing && startswith(String(PRINTED[][1][1:5]), "%PDF") && PRINTED[][2] == "bracket"
    # ⌘+ makes the sheet bigger, and ⌘0 fits it to the page again
    fit = s.zoom
    K.file_key!(e, nothing, w, :bigger)
    @test s.zoom > fit
    K.file_key!(e, nothing, w, :usual_size)
    @test s.zoom ≈ fit
    # The tag 3D shows the design in its editor, which has the file's path and the ladder in its toolbar
    K.way!(e, 2, 1)
    @test K.top_way(e) == :model && K.crumb_in_page(e) && K.way(e, 2) == 1
    @test K.page_view(e, K.page_object(e)) === v && !v.sheet
    # The design in 3D has no sheets, so the palette doesn't offer Print
    @test !K.works_here(e, Val(:print))
    # The file's own page opens at the model until a block goes to its drawing
    @test K.top_way(K.build_editor(page), design) == :model
    K.close_designs!(e)
    K.block_close!(one)
    @test isempty(Engines.RUNNING)
  end

  @testset "a design with no drawing shows the standard views" begin
    # The satellite has no drawing
    design = joinpath(dir, "satellite.sc")
    cp(joinpath(K.pages_dir[], "satellite.sc"), design)
    before = read(design)
    j = Drawings.settle!(Drawings.start(design))
    @test j.sheet !== nothing && !j.own
    @test length(j.views) == 4
    @test read(design) == before
    Drawings.free!(j.sheet)
    j = Drawings.settle!(Drawings.start(design, drawing="Welds"))
    @test j.sheet === nothing && occursin("no drawing called Welds", j.problem)
    @test isempty(Engines.RUNNING)
  end
end
