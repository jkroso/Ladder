# Windowless tests for Ladder's `.art` image document model, parser/formatter,
# and transactional command engine with undo/redo & batching.
# Run with: `julia -O0 --project=. test/image_doc_test.jl`

@use Test: @test, @testset, @test_throws
@use "../image/doc" => Docs
@use "../image/commands" => Cmds

@testset "parse and format .art round-trip" begin
  src = """
  size: 1600x1000
  bg: #0f172a
  crop: 10, 20, 1500, 900
  rotate: 2.5
  flip: h
  author: jake

  layer backdrop
    fill: linear 135deg #1e293b #334155

  layer shot
    image: screenshot.png
    pos: 80, 60
    size: 1440x880
    radius: 14
    shadow: 0, 18, 42, #00000055
    mask: alpha masks/subject.png
    blend: multiply
    opacity: 0.92
    note: hero

  layer tone
    adjust:
      exposure: 0.12
      contrast: 1.06
      highlights: -0.1
      shadows: 0.15
      saturation: 1.05
      warmth: 0.08
      sharpen: 0.25
      vignette: 0.2
      invert: true

  layer hide-token
    effect: blur 20
    mask: rect 412, 188, 290, 28 radius 6

  layer pixel-box
    effect: pixelate 12
    mask: oval 50, 60, 100, 80 invert

  layer solid-bar
    effect: solid #111111
    mask: rect 10, 10, 50, 20

  layer frame
    rect: 100, 120, 300, 200
    color: #22c55e
    fill: #22c55e22
    width: 4
    radius: 10
    dash: 8, 4

  layer pointer
    arrow: 1080, 320 -> 890, 255
    color: #ef4444
    width: 4

  layer step1
    badge: 1
    at: 1098, 320
    bg: #ef4444
    size: 32

  layer caption
    text: "Enable auto-save\\nhere"
    at: 1126, 306
    font: Inter
    size: 22
    weight: 600
    color: #fafafa
    bg: #ef4444
    align: center
    padding: 6, 12
    radius: 8

  layer doodle
    highlighter: 10,20 30,40 55,42
    color: #facc15
    width: 14
    softness: 0.3
    opacity: 0.4
    on: false
    lock: true
  """

  art, warnings = Docs.parse_art(src)
  @test isempty(warnings)
  @test art.width == 1600
  @test art.height == 1000
  @test art.bg == "#0f172a"
  @test art.crop == (10.0, 20.0, 1500.0, 900.0)
  @test art.rotate == 2.5
  @test art.flip_h && !art.flip_v
  @test art.extra == ["author" => "jake"]
  @test length(art.layers) == 11

  shot = Docs.layer_by_id(art, "shot")
  @test shot !== nothing
  @test shot.kind === :image
  @test shot.src == "screenshot.png"
  @test shot.radius == 14.0
  @test shot.shadow == Docs.DropShadow(0.0, 18.0, 42.0, "#00000055")
  @test shot.mask.kind === :alpha && shot.mask.src == "masks/subject.png" && !shot.mask.invert
  @test shot.blend == "multiply"
  @test shot.opacity ≈ 0.92
  @test shot.extra == ["note" => "hero"]

  tone = Docs.layer_by_id(art, "tone")
  @test tone.kind === :adjust
  @test tone.adjust.exposure ≈ 0.12
  @test tone.adjust.contrast ≈ 1.06
  @test tone.adjust.invert == true

  cap = Docs.layer_by_id(art, "caption")
  @test cap.text == "Enable auto-save\nhere"
  @test cap.font == "Inter" && cap.font_size == 22.0 && cap.font_weight == 600
  @test cap.pad == (6.0, 12.0)

  doodle = Docs.layer_by_id(art, "doodle")
  @test doodle.kind === :stroke && doodle.stroke_kind == "highlighter"
  @test length(doodle.points) == 3 && doodle.points[2] == (30.0, 40.0)
  @test !doodle.on && doodle.lock

  # Canonical format -> re-parse round-trip
  formatted = Docs.format_art(art)
  art2, warnings2 = Docs.parse_art(formatted)
  @test isempty(warnings2)
  @test Docs.format_art(art2) == formatted
end

@testset "resilient warning recovery on malformed .art" begin
  bad = """
  size: not-a-size
  bogus line without colon
    orphan: key
  layer broken
    image: ok.png
    opacity: nope
    blend: plasma
    mask: mystery 1 2 3
  """
  art, warnings = Docs.parse_art(bad)
  @test length(warnings) >= 5
  @test length(art.layers) == 1
  @test art.layers[1].src == "ok.png"
end

@testset "flat raster detection & output_size" begin
  a = Docs.art_for_raster("photo.png", 800, 600)
  @test Docs.is_flat_raster_doc(a)
  @test Docs.output_size(a) == (800, 600)

  a.rotate = 90.0
  @test Docs.output_size(a) == (600, 800)

  a.crop = (100.0, 50.0, 400.0, 300.0)
  @test Docs.output_size(a) == (300, 400)

  push!(a.layers, Docs.Layer(id="tone", kind=:adjust))
  @test Docs.is_flat_raster_doc(a)

  push!(a.layers, Docs.Layer(id="arrow1", kind=:shape, shape_kind="arrow"))
  @test !Docs.is_flat_raster_doc(a)
end

@testset "commands, undo/redo, batching, and locked layers" begin
  doc = Cmds.open_raster_document("/tmp/test.png", 1000, 800)
  @test !Cmds.dirty(doc)
  @test !Cmds.can_undo(doc)

  # Crop & undo
  Cmds.crop!(doc, 100, 50, 500, 400)
  @test doc.art.crop == (100.0, 50.0, 500.0, 400.0)
  @test Cmds.dirty(doc)
  @test Cmds.undo!(doc)
  @test doc.art.crop === nothing
  @test !Cmds.dirty(doc)
  @test Cmds.redo!(doc)
  @test doc.art.crop == (100.0, 50.0, 500.0, 400.0)

  # Clear crop, rotate, flip, resize
  Cmds.clear_crop!(doc)
  @test doc.art.crop === nothing
  Cmds.rotate_canvas!(doc, 90; relative=true)
  @test doc.art.rotate == 90.0
  Cmds.flip_canvas!(doc, :h)
  @test doc.art.flip_h
  Cmds.resize_canvas!(doc, 500, 400)
  @test (doc.art.width, doc.art.height) == (500, 400)
  @test doc.art.layers[1].size == (500.0, 400.0)

  # Add layers, duplicate, reorder, move, lock enforcement
  arr_id = Cmds.add_arrow!(doc, 10, 20, 110, 120; id="ptr", color="#ff0000", width=5)
  @test arr_id == "ptr"
  Cmds.move_layer!(doc, "ptr", 15, -5)
  @test Docs.layer_by_id(doc.art, "ptr").p1 == (25.0, 15.0)
  @test Docs.layer_by_id(doc.art, "ptr").p2 == (125.0, 115.0)

  dup_id = Cmds.duplicate_layer!(doc, "ptr")
  @test dup_id == "ptr-copy"
  @test length(doc.art.layers) == 3

  Cmds.reorder_layer!(doc, "ptr-copy", 1)
  @test doc.art.layers[1].id == "ptr-copy"

  # Lock prevents editing & deleting, allows unlocking
  Cmds.set_layer!(doc, "ptr"; lock=true)
  @test_throws ErrorException Cmds.move_layer!(doc, "ptr", 1, 1)
  @test_throws ErrorException Cmds.delete_layer!(doc, "ptr")
  Cmds.set_layer!(doc, "ptr"; lock=false)
  @test Cmds.delete_layer!(doc, "ptr") == 1

  # Adjustments & presets
  adj_id = Cmds.set_adjustments!(doc; exposure=0.25, contrast=1.15, warmth=0.1)
  @test Docs.layer_by_id(doc.art, adj_id).adjust.exposure == 0.25
  Cmds.apply_preset!(doc, "noir")
  @test Docs.layer_by_id(doc.art, adj_id).adjust.grayscale == 1.0
  @test Docs.layer_by_id(doc.art, adj_id).adjust.preset == "noir"

  # Batching rolls back on error and undoes as one step
  n_before = length(doc.art.layers)
  c_before = doc.cursor
  @test_throws ErrorException Cmds.batch!(doc, "Failing batch") do
    Cmds.add_badge!(doc, 1, 50, 50)
    error("boom")
  end
  @test length(doc.art.layers) == n_before
  @test doc.cursor == c_before

  Cmds.batch!(doc, "Annotate batch") do
    Cmds.add_badge!(doc, 1, 50, 50)
    Cmds.add_text!(doc, "Hello", 80, 40; bg="#000000")
    Cmds.add_effect!(doc, 20, 20, 100, 30; mode="blur", amount=15)
  end
  @test doc.cursor == c_before + 1
  @test length(doc.art.layers) == n_before + 3
  @test Cmds.next_badge_number(doc.art) == 2
  Cmds.undo!(doc)
  @test length(doc.art.layers) == n_before

  # Beautify screenshot undoes in one step
  w0, h0 = doc.art.width, doc.art.height
  Cmds.beautify_screenshot!(doc; pad=40, radius=12)
  @test doc.art.width == w0 + 80
  @test doc.art.height == h0 + 80
  @test doc.art.layers[1].kind === :fill
  Cmds.undo!(doc)
  @test (doc.art.width, doc.art.height) == (w0, h0)

  # Mark saved tracks dirty accurately
  Cmds.mark_saved!(doc)
  @test !Cmds.dirty(doc)
  Cmds.add_shape!(doc, "rect", 10, 10, 40, 40)
  @test Cmds.dirty(doc)
  Cmds.undo!(doc)
  @test !Cmds.dirty(doc)
end
