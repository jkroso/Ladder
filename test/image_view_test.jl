# End-to-end Ladder window tests for the Image Editor:
# - Direct raster opening (.png), zoom/pan, tools, smart ⌘S save & promotion
# - `ImageDirectory` (.ladder + OWN_KINDS + `new_image!`)
# - Standalone `.art` files + ⌘E plain-text source mode round-trip
# - Unsaved guard (`unsaved_images`, `page_edited`) and `close_images!`
# - Agent Mode (`Offer.about`, `Offer.status`, `Offer.tools` in `image/agent.jl`)
#
# Run with: `julia -O0 --project=. test/image_view_test.jl`

@use Test: @test, @testset
@use "../main" => K
@use "../image/doc" => Docs
@use "../image/commands" => Cmds
@use "../image/io" => ImageIO
@use "../image/render" => Render
@use "../image/view" => Images
@use "../image/agent" => ImageTools
@use "../agent/for_agents" => Offer
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove onkey onmouse
@use "github.com/jkroso/UI.jl" rect px popups close_popup!
@use "./drive" drive

const TMP = mktempdir()
K.SETTINGS_FILE[] = joinpath(TMP, "settings")

# Create a real 320x200 test PNG with high-contrast text for OCR + editing tests
const TEST_PNG = joinpath(TMP, "shot.png")
let a = Docs.default_art(320, 200; bg="#ffffff")
  push!(a.layers, Docs.Layer(id="bar", kind=:shape, shape_kind="rect",
                             pos=(0.0, 0.0), size=(320.0, 60.0),
                             stroke_color="", fill_color="#1e293b"))
  push!(a.layers, Docs.Layer(id="txt", kind=:text, text="API_TOKEN_99",
                             pos=(30.0, 100.0), font_size=34.0, font_weight=700,
                             color="#000000"))
  Render.export_art(a, TEST_PNG)
end

const e = K.build_editor(TEST_PNG)
const w = Window(e, size=(1100px, 760px))
const (; frames) = drive(w, frames=3, pressed=1, latest=true)
frames()

@testset "direct raster editing, smart save, and promotion to ImageDirectory" begin
  @test K.image_shown(e)
  @test K.page_covers(e, K.page_object(e))
  @test K.crumb_in_page(e, K.page_object(e))

  v = get(e.nodes, (:image, TEST_PNG), nothing)
  @test v isa Images.ImageView
  @test !v.inspector_open            # clean uncluttered canvas on raw raster open
  @test !Images.edited(v)
  @test v.doc.mode === :raster
  @test (v.doc.art.width, v.doc.art.height) == (320, 200)

  # Tool switching & Tab toggles Inspector
  Images.onkey(v, KeyPress{Keys.tab}(0, w))
  @test v.inspector_open
  Images.onkey(v, KeyPress{Keys.c}(0, w))
  @test v.tool === :crop && v.crop_draft == (0.0, 0.0, 320.0, 200.0)
  Images.onkey(v, KeyPress{Keys.escape}(0, w))
  @test v.tool === :select && v.crop_draft === nothing

  # Flat edit (adjustment) saves directly in place without save_prompt
  Cmds.set_adjustments!(v.doc; exposure=0.1)
  @test Images.edited(v)
  @test length(K.unsaved_images(e)) == 1
  @test K.page_edited(e, K.page_object(e))
  # The window asks before it closes
  @test !K.closes!(e, w)
  frames(1)
  asked = only(p for p in popups(w) if p.key == :close_ask).content
  @test K.describe(asked).children[1].children[1].content == "Save the changes to this image?"
  close_popup!(w, :close_ask)
  frames(1)
  @test Images.save!(v)
  @test !v.save_prompt
  @test !Images.edited(v)

  # Layered edit (adding arrow + badge) triggers smart save prompt on ⌘S
  Cmds.add_arrow!(v.doc, 20, 20, 120, 120; id="ptr")
  Cmds.add_badge!(v.doc, 1, 130, 130)
  @test !Docs.is_flat_raster_doc(v.doc.art)
  @test !Images.save!(v)
  @test v.save_prompt

  # Promote to ImageDirectory (.ladder + project.art + copied asset)
  proj_dir = Images.promote_to_project!(v; project_dir=joinpath(TMP, "ShotProject"))
  @test isdir(proj_dir)
  @test isfile(joinpath(proj_dir, ".ladder"))
  @test isfile(joinpath(proj_dir, "project.art"))
  @test isfile(joinpath(proj_dir, "shot.png"))
  @test v.doc.mode === :art
  @test !Images.edited(v)
end

@testset "ImageDirectory (.ladder + OWN_KINDS) and new_image!" begin
  @test K.ImageDirectory in K.OWN_KINDS
  @test any(k -> k.name == "Image" && k.from === K.ImageDirectory, K.choices_for(K.KindChoice, e))

  created = K.new_image!(e)
  frames(3)
  @test isdir(created)
  @test isfile(joinpath(created, ".ladder"))
  @test isfile(joinpath(created, "project.art"))
  @test isdir(joinpath(created, "assets"))
  @test K.page_object(e) isa K.ImageDirectory
  @test K.image_shown(e)
end

@testset "standalone .art file and ⌘E plain-text round-trip" begin
  art_path = joinpath(TMP, "banner.art")
  art0 = Docs.default_art(800, 400; bg="#0f172a")
  push!(art0.layers, Docs.Layer(id="title", kind=:text, text="Hello Ladder", pos=(40.0, 40.0), font_size=36.0))
  write(art_path, Docs.format_art(art0))

  K.open!(e, art_path)
  frames(3)
  @test K.art_shown(e)
  @test K.file_views(e.buf) == K.FILE_VIEWS

  v = get(e.nodes, (:image, art_path), nothing)
  @test v isa Images.ImageView
  # The toolbar has the ladder of Ladder's top bar, after Save, as tall as its buttons
  mode, save = e.nodes[:mode], v.parts[:tb_save]
  mr, sr = rect(mode), rect(save)
  @test mr.height == sr.height == 26px && mr.left > sr.left + sr.width && mr.top == sr.top
  # A picture that isn't a project has no other levels, so it has none, as the top bar would have none
  @test isempty(K.mode_part(K.build_editor(TEST_PNG)))
  @test v.doc.art.width == 800
  @test length(v.doc.art.layers) == 1

  # Make a visual edit, then step down to :text (⌘E) — saves automatically
  Cmds.add_badge!(v.doc, 1, 100, 100; id="step1")
  @test Images.edited(v)
  K.file_level!(e, :text)
  frames(2)
  @test e.buf.view == :text
  @test !K.readonly(e.buf)
  txt = join(e.buf.lines, "\n")
  @test occursin("layer step1", txt)

  # Edit the .art text directly and step back up to :file — reloads live
  push!(e.buf.lines, "", "layer added-in-text", "  rect: 10, 10, 80, 50", "  color: #22c55e")
  e.buf.version += 1
  K.file_level!(e, :file)
  frames(3)
  @test e.buf.view == :file
  v2 = get(e.nodes, (:image, art_path), nothing)
  @test Docs.layer_by_id(v2.doc.art, "added-in-text") !== nothing
end

@testset "Agent Mode tools (image/agent.jl)" begin
  agent_png = joinpath(TMP, "agent_shot.png")
  let a = Docs.default_art(360, 200; bg="#ffffff")
    push!(a.layers, Docs.Layer(id="bar", kind=:shape, shape_kind="rect",
                               pos=(0.0, 0.0), size=(360.0, 60.0),
                               stroke_color="", fill_color="#1e293b"))
    push!(a.layers, Docs.Layer(id="txt", kind=:text, text="API TOKEN 99",
                               pos=(30.0, 110.0), font_size=36.0, font_weight=700,
                               color="#000000"))
    Render.export_art(a, agent_png)
  end

  K.open!(e, agent_png)
  frames(3)
  v = get(e.nodes, (:image, agent_png), nothing)
  @test v isa Images.ImageView

  @test !isempty(Offer.about(v))
  @test occursin("agent_shot.png", Offer.status(v))
  @test length(Offer.tools(v)) >= 25

  inf = ImageTools.info(v)
  @test inf["output_size"] == [360, 200]
  @test inf["layers"] == 1

  h = ImageTools.histogram(v)
  @test h["pixels"] > 0

  px_col = ImageTools.sample_color(v, 10, 10)
  @test px_col["hex"] == "#1e293b"

  # Mutating agent tools share the undo stack (place arrow/text in top bar so OCR text stays clear)
  aid = ImageTools.add_arrow!(v, 10, 10, 80, 40; color="#ef4444", width=4)
  tid = ImageTools.add_text!(v, "Header", 120, 12; bg="#ef4444", size=18)
  bid = ImageTools.add_badge!(v, 1, 250, 25)
  @test length(ImageTools.layers(v)) == 4

  # Smart OCR text redaction on macOS
  if Sys.isapple()
    boxes = ImageTools.read_text(v)
    @test any(b -> occursin("TOKEN", uppercase(b["text"])), boxes)
    redacted_ids = ImageTools.redact_text!(v, "TOKEN"; mode="blur", amount=16)
    @test !isempty(redacted_ids)
    # Single undo removes the entire batched redaction!
    n_after_redact = length(ImageTools.layers(v))
    @test ImageTools.undo!(v)
    @test length(ImageTools.layers(v)) == n_after_redact - length(redacted_ids)
  end

  # Beautify & export via agent
  ImageTools.beautify_screenshot!(v; pad=24, radius=10)
  @test ImageTools.info(v)["canvas_size"] == [408, 248]

  prev_png = ImageTools.render_preview(v; max_side=400)
  @test isfile(prev_png) && filesize(prev_png) > 0
  rm(prev_png; force=true)

  out_webp = joinpath(TMP, "agent-out.webp")
  ImageTools.export_image!(v, out_webp; quality=85)
  @test isfile(out_webp) && ImageIO.probe_image(out_webp) == (408, 248, "webp")

  # Clean close frees all cached views
  K.close_images!(e)
  @test isempty(K.images(e))
end
