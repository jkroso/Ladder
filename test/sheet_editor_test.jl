# Tests of the editor of a SolidCraft design's drawing: cad/sheet_editor.jl.
# It shows on the page of a design at the tag 2D of its ladder. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/sheet_editor_test.jl`. They
# change a copy of pages/bracket.sc, in a window that isn't on the screen, and
# need SolidCraft.app: they pass over when it isn't on this Mac. Set
# `LADDER_SHOTS` to a folder, and they save pictures of the editor there.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/sheet_editor" => E
@use "../cad/design" => Models
@use "../cad/engine" => Engines
@use "../cad/drawing" => Drawings
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive

K.SETTINGS_FILE[] = joinpath(mktempdir(), "settings")

@testset "the words of the editor" begin
  # A place's side of a view's middle, as a projected view takes it
  @test E.side_of((10.0, 1.0)) == "right" && E.side_of((0.5, -8.0)) == "below" && E.side_of((5.0, 5.0)) == "above_right"
  # SolidCraft's 13 letters for a thing, and the number that its SVG has for it, are one name
  @test Drawings.id_of(string(Drawings.object_of("fmkjw8bbqxtrr"))) == "fmkjw8bbqxtrr"
end

if !Engines.available()
  @info "SolidCraft.app isn't on this Mac, so the tests of the editor were passed over"
else
  const dir = mktempdir()
  const design = joinpath(dir, "bracket.sc")
  cp(joinpath(K.pages_dir[], "bracket.sc"), design)
  const out = mkpath(joinpath(dir, "out"))
  # The Mac's panels, as a person answers them
  const SAVED = Ref("")
  const PRINTED = Ref(0)
  E.choose_save(v::E.DesignView, name::String) = (SAVED[] = joinpath(out, name))
  E.choose_file(v::E.DesignView, kinds::Vector{String}) = joinpath(out, "bracket Sheet 1.png")
  E.print_sheets!(v::E.DesignView, window, bytes::Vector{UInt8}, title::String) = (PRINTED[] = length(bytes))

  const e = K.build_editor(design)
  K.top_way!(e, :drawing, design)
  const w = Window(e, size=(1400px, 900px))
  w.focus = e
  const D = drive(w, frames=3, latest=true)
  D.frames()
  const v = e.nodes[(:design, design)]
  const s = E.sheets(v)
  const m = v.model

  "Draw frames until SolidCraft has made the last change and the editor has the sheet that came after it"
  settle() = begin
    t = time()
    D.frames(2)
    while (s.marks === nothing || s.reading || Models.busy(m) || s.seen === nothing || s.seen[1] != get(m.doc, "revision", nothing) ||
           length(s.views) < length(E.view_list(s)) || (s.form !== nothing && s.form.asking)) && time() - t < 120
      D.frames(1)
      sleep(0.01)
    end
    D.frames(3)
  end
  "The place in the window of the point `p` of the sheet, in mm from its top left"
  spot(p) = (s.area[1] + s.at[1] + p[1] * s.zoom, s.area[2] + s.at[2] + p[2] * s.zoom)
  box(id) = E.thing(s, id).box
  mid(b) = ((b[1] + b[3]) / 2, (b[2] + b[4]) / 2)
  kinds() = sort([x.kind for x in s.things])
  count_of(kind) = count(x -> x.kind == kind, s.things)
  field(name) = v.parts[(:dwg_field, s.form.serial, name)]
  problem() = s.form === nothing ? "" : s.form.problem
  # The bracket's views, and where its holes are on the sheet, at 1.5:1
  front, above, right = "cfx8gxxk1vp7g", "4hepkb3qvwvqk", "d4s3rj6y30cvg"
  hole = (121.57, 165.6, 6.75)
  small = ((105.07, 55.33), (138.07, 55.33), 4.5)
  settle()

  @testset "the drawing of the design shows in its editor" begin
    @test v.sheet && s.marks.size == (420.0, 297.0) && s.zoom > 0
    @test E.sheet_name(s) == "Sheet 1" && length(E.view_list(s)) == 4
    @test count_of("view") == 4 && count_of("dimension") == 6 && count_of("title_block") == 1
    # The browser lists each view with what's on it under it
    names = [x[3] for x in E.browser_lines(s)]
    @test "Front" in names && "Above Front" in names && "Title block" in names
    # The toolbar has the button that opens the file in SolidCraft, after Save, as the design's has
    outside, save = v.parts[:dwg_outside], rect(v.parts[:dwg_save])
    @test outside.tip == "Open in SolidCraft" && outside.act !== nothing
    @test K.num(rect(outside).left) >= K.num(save.left + save.width) && abs(K.num(rect(outside).top - save.top)) <= 0.5
    D.shot("sheet_editor")
  end

  @testset "a view is selected, moved and moved back" begin
    b = box(front)
    p = (mid(b)[1], b[4] - 1)
    D.click(spot(p))
    @test s.picked == [front]
    c = E.view_centre(s, front)
    # A press just after a click at the same place is a second click, which opens the view's settings
    sleep(0.5)
    D.press(spot(p)); D.at(spot(p .+ (5, 0))); D.at(spot(p .+ (12, 0))); D.release()
    settle()
    @test all(E.view_centre(s, front) .≈ (c[1] + 12, c[2])) && m.said == ""
    # ⇧↑ moves what's selected 10 mm up, and ⌘Z takes back each move
    D.key(Keys.up, Keys.shft)
    settle()
    @test all(E.view_centre(s, front) .≈ (c[1] + 12, c[2] + 10))
    D.key(Keys.z, Keys.cmd); settle()
    D.key(Keys.z, Keys.cmd); settle()
    @test all(E.view_centre(s, front) .≈ c)
    D.key(Keys.escape)
  end

  @testset "notes, dimensions and symbols go on the views" begin
    # A note: its text, then where it goes
    E.start!(v, s, :note, w); D.frames()
    D.click(field(:text)); D.typed("DEBURR ALL EDGES")
    D.click(spot((60.0, 60.0))); settle()
    @test count_of("note") == 1 && problem() == ""
    D.key(Keys.escape)
    # A dimension between the left and right lines of the Front view, over it
    b = box(front)
    E.start!(v, s, :dimension, w); D.frames()
    D.click(spot((b[1] + 0.2, mid(b)[2]))); settle()
    D.click(spot((b[3] - 0.2, mid(b)[2] + 5))); settle()
    @test [p.kind for p in s.form.picks] == [:line, :line]
    D.click(spot((mid(b)[1], b[2] - 15))); settle()
    @test count_of("dimension") == 7 && problem() == ""
    D.key(Keys.escape); D.key(Keys.escape)
    # Two clicks on it open its settings
    dim = [x for x in s.things if x.kind == "dimension"][end]
    D.click(spot(mid(dim.box))); D.click(spot(mid(dim.box))); settle()
    @test s.form !== nothing && s.form.tool == :edit_dimension && s.form.record !== nothing
    D.key(Keys.escape)
    # A centre mark on the Ø9 hole, and a centre line between the two Ø6 holes
    E.start!(v, s, :centre_mark, w); D.frames()
    D.click(spot((hole[1] + hole[3], hole[2]))); settle()
    @test count_of("centre_mark") == 1
    D.key(Keys.escape)
    E.start!(v, s, :centre_line, w); D.frames()
    D.click(spot((small[1][1] - small[3], small[1][2]))); settle()
    D.click(spot((small[2][1] - small[3], small[2][2]))); settle()
    @test count_of("centre_line") == 1
    D.key(Keys.escape)
    # The Ø9 hole's callout, from the Hole step that made it
    E.start!(v, s, :hole, w); D.frames()
    D.click(spot((hole[1] - hole[3], hole[2]))); settle()
    D.click(spot((95.0, 195.0))); settle()
    @test count_of("note") == 2 && problem() == ""
    D.key(Keys.escape)
    # A datum on the bottom line of Front, then a frame of parallelism to it on the same line
    b = box(front)
    E.start!(v, s, :datum, w); D.frames()
    D.click(spot((mid(b)[1], b[4] - 0.1))); settle()
    D.click(spot((mid(b)[1] - 10, b[4] + 12))); settle()
    @test count_of("datum_feature") == 1
    D.key(Keys.escape)
    E.start!(v, s, :frame, w); D.frames()
    s.form.values[:characteristic] = "parallelism"
    D.click(field(:tolerance)); D.typed("0.05")
    D.click(field(:primary)); D.typed("A")
    D.click(spot((b[1] + 5, b[4] - 0.1))); settle()
    D.click(spot((b[3] + 8, b[4] - 6))); settle()
    @test count_of("feature_frame") == 1
    D.key(Keys.escape)
    D.shot("sheet_editor_notes")
  end

  @testset "a dimension follows the mouse until a click puts its number there" begin
    iso = "76swjdcz8ea8r"
    E.start!(v, s, :dimension, w); D.frames()
    # The iso view's lower left edge, where the tool seemed stuck after a click
    D.at(spot((271.9, 99.75))); D.frames()
    D.click(spot((271.9, 99.75))); settle()
    @test [(p.kind, p.view) for p in s.form.picks] == [(:line, iso)]
    @test s.form.preview !== nothing
    # SolidCraft's dry runs as the mouse moves change nothing, and turn no ring
    undo, revision, worked = Models.undos(m), get(m.doc, "revision", nothing), get(v.parts, :worked, -Inf)
    for y in 104.0:3.0:125.0
      D.at(spot((262.0, y))); D.frames(2)
    end
    settle()
    @test s.form.preview["text"] == "36.74" && s.form.preview["foreshortened"] == true
    @test Models.undos(m) == undo && get(m.doc, "revision", nothing) == revision && get(v.parts, :worked, -Inf) == worked
    @test E.Views.glances(v) == 0
    # The number is where the mouse is
    c = s.form.preview["layout"]["text_boxes"][1]
    middle = E.down(s, (sum(q[1] for q in c) / 4, sum(q[2] for q in c) / 4))
    @test hypot(middle[1] - s.mouse[1], middle[2] - s.mouse[2]) < 5
    # The form offers the true length of a line that the view draws slanted
    @test haskey(v.parts, ((:dwg_menu, s.form.serial, :reading), :menu))
    s.form.values[:reading] = "true"
    D.at(spot((262.0, 126.0))); settle()
    @test s.form.preview["text"] == "45.00"
    D.shot("sheet_editor_dimension_preview")
    dims = count_of("dimension")
    D.click(spot((262.0, 126.0))); settle()
    @test count_of("dimension") == dims + 1 && problem() == "" && s.form.preview === nothing && isempty(s.form.picks)
    D.key(Keys.escape)
    # The end of the L in Right of Front: SolidCraft calls it the outline of the rounded corner, and the edge drawn along it is measured
    b = box(right)
    E.start!(v, s, :dimension, w); D.frames()
    D.click(spot((b[3] - 0.15, b[4] - 3))); settle()
    @test problem() == "" && length(s.form.picks) == 1
    edge = s.form.picks[1].edge
    @test !E.outline(edge) && startswith(edge["name"], "F2:side:l2|F4:blend")
    D.at(spot((b[3] + 12, b[4] - 3))); settle()
    @test s.form.preview["text"] == "6.00"
    D.click(spot((b[3] + 12, b[4] - 3))); settle()
    @test count_of("dimension") == dims + 2 && problem() == ""
    D.key(Keys.escape)
    # The outline of a round face with no edge along it is a cylinder's diameter, or how far it is from another round face
    face(i) = E.JSON.Object("body" => "Body1", "index" => i, "outline" => true, "surface_type" => "cylinder")
    pick(e, at) = E.Pick(:line, right, at, nothing, e)
    @test E.dimension_kind(s, [pick(face(12), (0.0, 0.0))], (5.0, 5.0)) == E.JSON.Object("cylinder" => E.JSON.Object("face" => E.JSON.Object("body" => "Body1", "index" => 12)))
    @test haskey(E.dimension_kind(s, [pick(face(12), (0.0, 0.0)), pick(face(13), (9.0, 0.0))], (5.0, 5.0)), "faces")
    @test E.dimension_kind(s, [pick(face(12), (0.0, 0.0)), pick(edge, (9.0, 0.0))], (5.0, 5.0)) === nothing
  end

  @testset "views come from other views" begin
    b = box(front)
    n = length(E.view_list(s))
    E.start!(v, s, :projected, w); D.frames()
    D.click(spot(mid(b))); settle(); D.click(spot((b[1] - 40, mid(b)[2]))); settle()
    @test length(E.view_list(s)) == n + 1 && "Left of Front" in [E.view_name(s, x["id"]) for x in E.view_list(s)]
    D.key(Keys.escape); D.key(Keys.escape)
    E.start!(v, s, :section, w); D.frames()
    D.click(spot((mid(b)[1], b[2] + 2))); D.click(spot((mid(b)[1], b[4] - 2))); D.click(spot((330.0, 200.0))); settle()
    @test length(E.view_list(s)) == n + 2 && problem() == ""
    D.key(Keys.escape)
    E.start!(v, s, :detail, w); D.frames()
    D.click(spot(hole[1:2])); D.click(spot((hole[1] + hole[3] + 4, hole[2]))); D.click(spot((60.0, 250.0))); settle()
    @test length(E.view_list(s)) == n + 3 && problem() == ""
    D.key(Keys.escape)
    # Only a base view breaks
    E.start!(v, s, :breaks, w); D.frames()
    D.click(spot(mid(box(above))))
    @test startswith(problem(), "SolidCraft breaks only a base view")
    D.key(Keys.escape)
    D.shot("sheet_editor_views")
  end

  @testset "delete takes all that's selected, and one ⌘Z brings it back" begin
    E.start!(v, s, :parts_list, w); settle()
    E.start!(v, s, :add_revision, w); D.frames()
    D.click(field(:description)); D.typed("First issue")
    D.key(Keys.enter); settle()
    @test length(E.revision_rows(s)) == 1
    E.start!(v, s, :rev_tag, w); D.frames()
    D.click(spot((150.0, 140.0))); settle()
    D.key(Keys.escape)
    @test count_of("parts_list") == 1 && count_of("revision_tag") == 1
    before = kinds()
    D.key(Keys.a, Keys.cmd)
    @test length(s.picked) == length(s.things) - 1
    D.key(Keys.backspace); settle()
    @test m.said == ""
    @test kinds() == ["title_block"]
    D.key(Keys.z, Keys.cmd); settle()
    @test kinds() == before
  end

  @testset "the check names what each finding is about" begin
    E.start!(v, s, :check, w); settle()
    words = [E.finding_words(s, x) for x in s.form.record["findings"]]
    @test "Parts list: no balloon points at row 1." in words
    @test "The title block's Approved by is empty." in words
    # A finding names other views by the browser's names, not by SolidCraft's ids
    @test "Section of Front: its boundary overlaps views: Right of Front." in words
    D.shot("sheet_editor_check")
    D.key(Keys.escape)
  end

  @testset "settings: the title block, a view and the drawing" begin
    E.open_settings!(v, s, [x for x in s.things if x.kind == "title_block"][1]); D.frames()
    D.click(field(:cell_created_by)); D.typed("J. Smith")
    D.key(Keys.enter); settle()
    @test any(c -> c["name"] == "created_by" && c["text"] == "J. Smith", E.sheet_doc(s)["title_block_cells"])
    E.open_settings!(v, s, E.thing(s, above)); D.frames()
    s.form.values[:scale] = "1:1"
    D.key(Keys.enter); settle()
    @test E.view_scale(E.view_info(s, above)) == 1.0
    E.start!(v, s, :drawing_settings, w); D.frames()
    s.form.values[:projection] = "first"
    D.key(Keys.enter); settle()
    @test s.doc["projection"] == "first" && s.form === nothing
  end

  @testset "the drawing is written to files, printed, and takes a picture" begin
    for kind in ("pdf", "svg", "png", "dxf")
      E.export_to!(v, s, kind); settle()
      t = time()
      while !isfile(SAVED[]) && time() - t < 30
        D.frames(1); sleep(0.05)
      end
      @test SAVED[] == joinpath(out, kind == "pdf" ? "bracket.pdf" : "bracket Sheet 1.$kind") && filesize(SAVED[]) > 1000
    end
    E.start!(v, s, :print, w); settle()
    t = time()
    while PRINTED[] == 0 && time() - t < 30
      D.frames(1); sleep(0.05)
    end
    @test PRINTED[] > 1000
    E.start!(v, s, :image, w); D.frames()
    D.click(spot((40.0, 30.0))); D.click(spot((80.0, 60.0))); settle()
    @test count_of("sheet_image") == 1
    D.key(Keys.escape)
  end

  @testset "keys, the wheel and two fingers" begin
    D.typed("n")
    @test s.form !== nothing && s.form.tool == :note
    D.key(Keys.escape)
    @test s.form === nothing
    D.typed("d")
    @test s.form.tool == :dimension
    D.key(Keys.escape)
    D.at(spot((200.0, 150.0)))
    z = s.zoom
    K.onscroll(w, Vec2{px}(px(0), px(3)), true); D.frames()
    @test s.zoom > z
    a = s.at
    K.onscroll(w, Vec2{px}(px(1), px(-2)), false); D.frames()
    @test s.at == (a[1] + 30, a[2] - 60)
    # ⌘0 fits the sheet to the window again, and ⌘+ makes it bigger
    K.file_key!(e, nothing, w, :usual_size); D.frames()
    fit = s.zoom
    K.file_key!(e, nothing, w, :bigger)
    @test s.zoom > fit
    K.file_key!(e, nothing, w, :usual_size); D.frames()
  end

  @testset "a second sheet takes a copy of a view, and a base view that breaks" begin
    E.start!(v, s, :new_sheet, w); settle()
    two = s.sheet
    @test length(E.sheet_list(s)) == 2 && E.sheet_name(s) == "Sheet 2"
    s.sheet = String(E.sheet_list(s)[1]["id"]); s.zoom = 0.0; settle()
    E.to_sheet!(v, s, [front], two, true)
    s.sheet = two; s.zoom = 0.0; settle()
    @test "Front" in [E.view_name(s, x["id"]) for x in E.view_list(s)]
    ids = Set(x["id"] for x in E.view_list(s))
    E.start!(v, s, :base, w); D.frames()
    s.form.values[:view] = "front"; s.form.values[:scale] = "1:1"
    D.click(spot((330.0, 230.0))); settle()
    D.key(Keys.escape)
    new = [String(x["id"]) for x in E.view_list(s) if !(x["id"] in ids)]
    @test length(new) == 1
    b = box(new[1])
    c = mid(b)
    # A band 7 mm wide, left of the hole and right of the rounded corner
    E.start!(v, s, :breaks, w); D.frames()
    D.click(spot((c[1] - 13, c[2]))); D.click(spot((c[1] - 6, c[2])))
    @test length(s.form.values[:bands]) == 1
    D.key(Keys.enter); settle()
    @test problem() == "" && box(new[1])[3] - box(new[1])[1] < b[3] - b[1]
    # A smaller paper
    E.sheet_form!(v, s); D.frames()
    s.form.values[:paper] = "a4"
    D.key(Keys.enter); settle()
    @test s.marks.size == (297.0, 210.0)
    D.shot("sheet_editor_sheet_2")
    E.delete_sheet!(v, s, two); settle()
    @test length(E.sheet_list(s)) == 1 && E.sheet_name(s) == "Sheet 1"
  end

  @testset "symbols, revisions, templates, the GD&T standard and drawings" begin
    # A symbol that the drawing has, with a prompt, goes on the sheet with its answer
    @test E.off(v, s, :symbol)
    Models.change!(m, "drawing.symbol.define", E.JSON.Object("name" => "Surface finish", "pieces" => Any[
      E.JSON.Object("stroke" => E.JSON.Object("line" => "thin", "path" => Any[
        E.JSON.Object("type" => "line", "a" => [-3, 5], "b" => [0, 0]), E.JSON.Object("type" => "line", "a" => [0, 0], "b" => [6, 10]),
        E.JSON.Object("type" => "line", "a" => [6, 10], "b" => [14, 10])])),
      E.JSON.Object("text" => E.JSON.Object("at" => [6, 11], "cap_mm" => 2.5,
        "content" => Any[E.JSON.Object("text" => "Ra "), E.JSON.Object("field" => E.JSON.Object("source" => "prompt", "key" => "Ra"))]))]))
    settle()
    @test !E.off(v, s, :symbol)
    E.start!(v, s, :symbol, w); D.frames()
    D.click(field(:answer_Ra)); D.typed("1.6")
    D.click(spot((300.0, 40.0))); settle()
    @test count_of("placed_symbol") == 1 && problem() == ""
    D.key(Keys.escape)
    placed = [x for x in s.things if x.kind == "placed_symbol"][1]
    @test "Surface finish 1" in [x[3] for x in E.browser_lines(s)]
    E.open_settings!(v, s, placed); D.frames()
    E.set_text!(field(:scale), "2")
    D.key(Keys.enter); settle()
    @test E.placed_of(s, placed.id)["scale"] == 2.0 && E.placed_of(s, placed.id)["answers"]["Ra"] == "1.6"
    # A revision tag's text, and a revision's words, change in their settings. The revision table's form deletes a revision.
    tag = [x for x in s.things if x.kind == "revision_tag"][1]
    E.open_settings!(v, s, tag); D.frames()
    E.set_text!(field(:text), "B")
    D.key(Keys.enter); settle()
    @test E.tag_of(s, tag.id)["shows"] == "B"
    E.edit_revision!(v, s, E.revision_rows(s)[1]); D.frames()
    E.set_text!(field(:description), "Holes moved")
    D.key(Keys.enter); settle()
    @test E.revision_rows(s)[1]["description"] == "Holes moved"
    E.start!(v, s, :revision_table, w); settle()
    E.open_settings!(v, s, [x for x in s.things if x.kind == "revision_table"][1]); D.frames()
    row = String(E.revision_rows(s)[1]["row"])
    D.click(v.parts[(:dwg_rev_delete, s.form.serial, row)]); settle()
    @test isempty(E.revision_rows(s))
    D.key(Keys.escape)
    # Automatic centre marks on a view's holes
    marks = count_of("centre_mark")
    E.run!(v, nothing, "drawing.auto_center_mark.set", E.JSON.Object("view" => above, "enabled" => true)); settle()
    @test count_of("centre_mark") > marks
    # The bracket isn't sheet metal, so SolidCraft says it has no flat pattern
    E.start!(v, s, :flat, w); D.frames()
    D.click(spot((300.0, 60.0))); settle()
    @test !isempty(problem())
    D.key(Keys.escape)
    # A logo in the title block
    E.open_settings!(v, s, [x for x in s.things if x.kind == "title_block"][1]); D.frames()
    rev = m.doc["revision"]
    # The form is taller than the window: two fingers over it scroll it down to the logo's button
    D.at(field(:cell_title))
    foreach(_ -> K.onscroll(w, Vec2{px}(px(0), px(-10)), false), 1:3)
    D.frames()
    D.click(v.parts[(:dwg_logo, s.form.serial)]); settle()
    @test problem() == "" && m.doc["revision"] > rev
    D.key(Keys.escape)
    # The GD&T standard
    E.start!(v, s, :drawing_settings, w); settle()
    @test s.form.values[:gdt] == "iso"
    s.form.values[:gdt] = "asme"
    D.key(Keys.enter); settle()
    E.start!(v, s, :drawing_settings, w); settle()
    @test s.form.values[:gdt] == "asme"
    D.key(Keys.escape)
    # A template gives the sheet A2 paper, and the drawing saves as a template
    E.start!(v, s, :template, w); settle()
    @test any(x -> x["name"] == "iso-a2-part", s.form.values[:templates])
    D.click(v.parts[(:dwg_template_save, s.form.serial)]); settle()
    t = time()
    while !isfile(joinpath(out, "bracket.scdwgt")) && time() - t < 30
      D.frames(1); sleep(0.05)
    end
    @test isfile(joinpath(out, "bracket.scdwgt"))
    s.form.values[:template] = "iso-a2-part"
    D.key(Keys.enter); settle()
    @test s.marks.size == (594.0, 420.0)
    D.shot("sheet_editor_template")
    # A second sheet moves to the front
    E.new_sheet!(v, s); settle()
    two = s.sheet
    E.reorder!(v, s, two, -1); settle()
    @test E.sheet_list(s)[1]["id"] == two
    E.delete_sheet!(v, s, two); settle()
    @test length(E.sheet_list(s)) == 1
    # A new drawing shows, and once it's deleted the first shows again
    first_drawing = s.drawing
    E.new_drawing!(v, s); settle()
    @test length(s.drawings) == 2 && s.drawing != first_drawing && length(E.sheet_list(s)) == 1
    E.delete_drawing!(v, s); settle()
    @test length(s.drawings) == 1 && s.drawing == first_drawing
  end

  @testset "⌘S saves the drawing in the design's file, and the tag 3D shows the design" begin
    D.key(Keys.s, Keys.cmd); settle()
    @test !Models.edited(m)
    K.way!(e, 2, 1); D.frames(3)
    @test K.top_way(e) == :model && !v.sheet
    K.close_designs!(e)
    @test isempty(Engines.RUNNING)
  end
end
