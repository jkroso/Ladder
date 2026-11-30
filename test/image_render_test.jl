# Headless tests for Ladder's image editor I/O, filter math, Skia compositor,
# multi-format export, and macOS Vision OCR / subject-mask tools.
# Run with: `julia -O0 --project=. test/image_render_test.jl`

@use Test: @test, @testset
@use "../image/doc" => Docs
@use "../image/commands" => Cmds
@use "../image/io" => ImageIO
@use "../image/filters" => Filters
@use "../image/render" => Render
@use "../image/vision" => Vision
@use "../pasteboard" => Pasteboard

const TMP = mktempdir()

@testset "filter math: color matrices, LUTs, histogram, sampling" begin
  @test Filters.parse_hex_rgba("#ef4444") == (0xef, 0x44, 0x44, 0xff)
  @test Filters.parse_hex_rgba("#fff") == (0xff, 0xff, 0xff, 0xff)
  @test Filters.parse_hex_rgba("transparent") == (0x00, 0x00, 0x00, 0x00)
  @test Filters.rgba_to_hex((0xef, 0x44, 0x44, 0xff)) == "#ef4444"

  # Identity adjustment yields nothing
  @test Filters.build_color_matrix(Docs.Adjustments()) === nothing

  # Invert turns white to black and black to white
  m_inv = Filters.build_color_matrix(Docs.Adjustments(invert=true))
  @test m_inv !== nothing
  @test Filters.apply_color_matrix_pixel(m_inv, (0xff, 0x00, 0x80, 0xff)) == (0x00, 0xff, 0x7f, 0xff)

  # Grayscale produces equal RGB channels
  m_gray = Filters.build_color_matrix(Docs.Adjustments(grayscale=1.0))
  gr = Filters.apply_color_matrix_pixel(m_gray, (0xff, 0x00, 0x00, 0xff))
  @test gr[1] == gr[2] == gr[3]
  @test 50 <= gr[1] <= 60

  # Exposure +1 doubles midtone brightness
  m_exp = Filters.build_color_matrix(Docs.Adjustments(exposure=1.0))
  ex = Filters.apply_color_matrix_pixel(m_exp, (0x40, 0x40, 0x40, 0xff))
  @test 125 <= ex[1] <= 131

  # Tone LUT lifts shadows and pulls highlights
  lut_sh = Filters.build_tone_lut(0.0, 0.8)
  @test lut_sh[65] > 64
  lut_hi = Filters.build_tone_lut(-0.8, 0.0)
  @test lut_hi[193] < 192

  # Histogram & sampling on a 2x2 synthetic RGBA buffer
  buf = UInt8[
    255, 0, 0, 255,     0, 255, 0, 255,
    0, 0, 255, 255,     0, 0, 0, 0,
  ]
  hist = Filters.compute_histogram(buf)
  @test hist.pixels == 3
  @test hist.r[256] == 1 && hist.g[256] == 1 && hist.b[256] == 1
  sp = Filters.sample_pixel(buf, 2, 2, 1, 0)
  @test sp.r == 0 && sp.g == 255 && sp.b == 0 && sp.hex == "#00ff00"
end

@testset "Skia compositor, layer kinds, masks, adjustments, and multi-format export" begin
  # Create a 200x100 source PNG: left half red, right half blue
  src_art = Docs.default_art(200, 100; bg="#ff0000")
  push!(src_art.layers, Docs.Layer(id="right", kind=:shape, shape_kind="rect",
                                   pos=(100.0, 0.0), size=(100.0, 100.0),
                                   stroke_color="", fill_color="#0000ff"))
  src_png = joinpath(TMP, "src.png")
  Render.export_art(src_art, src_png)
  @test isfile(src_png)
  @test ImageIO.probe_image(src_png) == (200, 100, "png")

  # Verify pixel values of source
  rgba, w, h = Render.render_art_rgba(src_art)
  @test (w, h) == (200, 100)
  @test Filters.sample_pixel(rgba, w, h, 25, 50).hex == "#ff0000"
  @test Filters.sample_pixel(rgba, w, h, 150, 50).hex == "#0000ff"

  # Multi-layer composition: image + adjust + effect + arrow + badge + text + stroke + fill
  doc = Cmds.open_raster_document(src_png, 200, 100)
  Cmds.add_effect!(doc, 140, 20, 40, 40; mode="solid", color="#00ff00", radius=0)
  Cmds.add_arrow!(doc, 10, 10, 90, 90; color="#ffffff", width=4)
  Cmds.add_badge!(doc, 1, 50, 50; bg="#facc15", color="#000000", size=28)
  Cmds.add_text!(doc, "Hi", 10, 70; color="#ffffff", bg="#000000")
  Cmds.add_stroke!(doc, [(5, 5), (20, 15), (35, 10)]; color="#00ffff", width=3)

  rgba2, w2, h2 = Render.render_art_rgba(doc.art; base_dir=TMP)
  @test (w2, h2) == (200, 100)
  # Solid redaction box covers (155, 35) with green
  @test Filters.sample_pixel(rgba2, w2, h2, 155, 35).hex == "#00ff00"

  # Before/After (skip_edits=true) shows original blue at (155, 35)
  rgba_orig, _, _ = Render.render_art_rgba(doc.art; base_dir=TMP, skip_edits=true)
  @test Filters.sample_pixel(rgba_orig, w2, h2, 155, 35).hex == "#0000ff"

  # Adjustment layer (invert) turns red into cyan
  inv_doc = Cmds.open_raster_document(src_png, 200, 100)
  Cmds.set_adjustments!(inv_doc; invert=true)
  rgba_inv, _, _ = Render.render_art_rgba(inv_doc.art; base_dir=TMP)
  @test Filters.sample_pixel(rgba_inv, 200, 100, 25, 50).hex == "#00ffff"

  # Alpha mask (left opaque, right transparent) masks image cleanly
  mask_art = Docs.default_art(200, 100; bg="transparent")
  push!(mask_art.layers, Docs.Layer(id="m", kind=:shape, shape_kind="rect",
                                    pos=(0.0, 0.0), size=(100.0, 100.0),
                                    stroke_color="", fill_color="#ffffff"))
  mask_png = joinpath(TMP, "mask.png")
  Render.export_art(mask_art, mask_png)

  masked_doc = Cmds.open_raster_document(src_png, 200, 100)
  Cmds.set_mask!(masked_doc, "background", Docs.Mask(kind=:alpha, src="mask.png"))
  rgba_m, _, _ = Render.render_art_rgba(masked_doc.art; base_dir=TMP)
  @test Filters.sample_pixel(rgba_m, 200, 100, 25, 50).a == 0xff
  @test Filters.sample_pixel(rgba_m, 200, 100, 150, 50).a == 0x00

  # Crop & rotate 90° export dimensions
  crop_doc = Cmds.open_raster_document(src_png, 200, 100)
  Cmds.crop!(crop_doc, 50, 10, 100, 60)
  Cmds.rotate_canvas!(crop_doc, 90)
  out_jpg = joinpath(TMP, "out.jpg")
  out_webp = joinpath(TMP, "out.webp")
  Render.export_art(crop_doc.art, out_jpg; base_dir=TMP, quality=88)
  Render.export_art(crop_doc.art, out_webp; base_dir=TMP, quality=85)
  @test ImageIO.probe_image(out_jpg) == (60, 100, "jpg")
  @test ImageIO.probe_image(out_webp) == (60, 100, "webp")

  if Sys.isapple()
    out_heic = joinpath(TMP, "out.heic")
    Render.export_art(crop_doc.art, out_heic; base_dir=TMP, quality=85)
    @test isfile(out_heic) && filesize(out_heic) > 0
    @test ImageIO.probe_image(out_heic) == (60, 100, "heic")

    # Private pasteboard copy/paste round-trip
    pb = Pasteboard.private_board()
    png_bytes = Render.encode_art_bytes(src_art; format="png")
    @test ImageIO.copy_png_to_pasteboard(png_bytes; pb=pb)
    got = ImageIO.read_pasteboard_image(; pb=pb)
    @test got !== nothing && got[1] == "png" && !isempty(got[2])
  end
end

@testset "macOS Vision OCR text boxes & foreground mask" begin
  if Sys.isapple()
    # Render a crisp high-contrast banner containing known text
    ocr_art = Docs.default_art(600, 200; bg="#ffffff")
    push!(ocr_art.layers, Docs.Layer(id="t", kind=:text, text="SECRET KEY 42",
                                     pos=(60.0, 65.0), font_size=56.0, font_weight=700,
                                     color="#000000"))
    ocr_png = joinpath(TMP, "ocr.png")
    Render.export_art(ocr_art, ocr_png)
    boxes = Vision.detect_text_boxes(ocr_png, 600, 200)
    @test !isempty(boxes)
    @test any(b -> occursin("SECRET", uppercase(b.text)), boxes)
    matched = first(filter(b -> occursin("SECRET", uppercase(b.text)), boxes))
    @test 0 <= matched.x <= 200 && 0 <= matched.y <= 150 && matched.w > 80 && matched.h > 20

    # Foreground mask API returns cleanly without crashing
    mask_bytes, reason = Vision.generate_foreground_mask_png(ocr_png)
    @test (mask_bytes isa Vector{UInt8}) || (mask_bytes === nothing && !isempty(reason))
  end
end

@testset "all adjustment presets (including vibrance) and rapid undo/redo render safely" begin
  doc = Cmds.Document(Docs.default_art(240, 160; bg="#1e293b"))
  Cmds.add_shape!(doc, "rect", 20, 20, 200, 120; color="#ef4444", fill="#3b82f6")
  for pr in ("auto", "crisp", "warm", "cool", "vivid", "noir", "sepia", "none")
    Cmds.apply_preset!(doc, pr)
    rgba, w, h = Render.render_art_rgba(doc.art)
    @test (w, h) == (240, 160) && length(rgba) == 4 * 240 * 160
  end
  # Rapidly undo past all preset & vibrance steps (and extra undos at cursor 0)
  for _ in 1:(doc.cursor + 5)
    Cmds.undo!(doc)
    rgba, w, h = Render.render_art_rgba(doc.art)
    @test (w, h) == (240, 160)
  end
end
