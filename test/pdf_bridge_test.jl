# Tests for pdf/bridge.swift and pdf/bridge.jl.
# Run with: `julia -O0 --project=. test/pdf_bridge_test.jl`

@use Test: @test, @testset, @test_throws
@use Dates: Date
@use "../pdf/document" => PDFDoc
@use "../pdf/commands" => PDFCmd
@use "../pdf/bridge" => Bridge
@use "../pdf/pdfium" => Pdfium
@use "../pdf/engine" => Engine
@use "../pdf/content_edit" => ContentEdit
@use "../pdf/forms" => PDFForms
@use "../pdf/render" => PDFRender
@use "../files/pictures" => Pictures
@use Skia
@use "github.com/jkroso/UI.jl" has_image

const REPO_ROOT = dirname(@__DIR__)

@testset "PDF Native Bridge" begin
  mktempdir() do dir
    form_path = joinpath(dir, "form.pdf")
    scanned_path = joinpath(dir, "scanned.pdf")

    @testset "make_test_form + inspect" begin
      Bridge.make_test_form(form_path)
      @test isfile(form_path) && filesize(form_path) > 0

      doc = Bridge.inspect(form_path)
      @test doc.path == abspath(form_path)
      @test doc.title == "Ladder Test Form"
      @test doc.author == "Ladder"
      @test !doc.encrypted
      @test !doc.locked

      # Pages
      @test length(doc.pages) == 2
      @test doc.pages[1].index == 1
      @test doc.pages[1].width ≈ 612.0 atol=1.0
      @test doc.pages[1].height ≈ 792.0 atol=1.0
      @test doc.pages[1].rotation == 0
      @test doc.pages[2].index == 2
      @test doc.pages[2].width ≈ 612.0 atol=1.0
      @test doc.pages[2].height ≈ 792.0 atol=1.0

      # Page texts
      @test length(doc.page_texts) == 2
      @test occursin("Ladder Application Form", doc.page_texts[1])
      @test occursin("CONFIDENTIAL SSN: 123-45-6789", doc.page_texts[1])
      @test occursin("Public Header", doc.page_texts[1])
      @test occursin("Invoice Total: \$100.00", doc.page_texts[1])
      @test occursin("Page Two Terms and Conditions", doc.page_texts[2])

      # Outline
      @test length(doc.outline) == 2
      @test doc.outline[1].title == "Page 1" && doc.outline[1].page == 1
      @test doc.outline[2].title == "Page 2" && doc.outline[2].page == 2

      # AcroForm widgets
      by_name(n) = filter(f -> f.name == n, doc.fields)

      fn = by_name("full_name")
      @test length(fn) == 1
      @test fn[1].kind == :text && !fn[1].multiline && fn[1].page == 1

      notes = by_name("notes")
      @test length(notes) == 1
      @test notes[1].kind == :text && notes[1].multiline && notes[1].page == 1

      agree = by_name("agree")
      @test length(agree) == 1
      @test agree[1].kind == :checkbox && agree[1].on_state == "Yes" && !agree[1].checked

      tiers = by_name("tier")
      @test length(tiers) == 2
      @test all(t -> t.kind == :radio && !t.checked, tiers)
      @test Set(t.on_state for t in tiers) == Set(["Basic", "Pro"])

      country = by_name("country")
      @test length(country) == 1
      @test country[1].kind == :choice
      @test country[1].options == ["Australia", "Canada", "UK", "USA"]

      sig = by_name("signature")
      @test length(sig) == 1
      @test sig[1].kind == :signature
    end

    @testset "page_text, search, select_text" begin
      txt1, spans1 = Bridge.page_text(form_path, 1)
      @test occursin("Ladder Application Form", txt1)
      @test !isempty(spans1)
      header_spans = filter(s -> occursin("Ladder Application Form", s.text), spans1)
      @test !isempty(header_spans)
      hs = header_spans[1]
      @test hs.page == 1
      @test hs.rect.w > 50 && hs.rect.h > 8
      @test hs.font_size >= 14.0

      # Case-insensitive search
      hits = Bridge.search(form_path, "confidential")
      @test length(hits) >= 1
      @test hits[1].page == 1
      @test !isempty(hits[1].quads)
      @test occursin("CONFIDENTIAL", uppercase(hits[1].snippet))

      hits2 = Bridge.search(form_path, "terms and conditions")
      @test length(hits2) >= 1
      @test hits2[1].page == 2

      # Searching for flag-like string "--password" must not break CLI arg parsing
      flag_hits = Bridge.search(form_path, "--password")
      @test flag_hits isa Vector{PDFDoc.SearchHit}
      @test isempty(flag_hits)

      # Selection using bounding rect of the header span
      sel_txt, sel_quads = Bridge.select_text(
        form_path, 1,
        hs.rect.x, hs.rect.y + hs.rect.h / 2,
        hs.rect.x + hs.rect.w, hs.rect.y + hs.rect.h / 2
      )
      @test occursin("Ladder", sel_txt)
      @test !isempty(sel_quads)
    end

    @testset "save_pdf round-trip: fields, all annotation kinds, reorder, rotate, blank page, in-place" begin
      doc = Bridge.inspect(form_path)

      # Fill every AcroForm field
      for f in doc.fields
        if f.name == "full_name"
          f.value = "Ada Lovelace"
        elseif f.name == "notes"
          f.value = "First note line\nSecond note line"
        elseif f.name == "agree"
          f.checked = true
        elseif f.name == "tier"
          f.checked = (f.on_state == "Pro")
        elseif f.name == "country"
          f.value = "Australia"
        elseif f.name == "signature"
          f.value = "Ada Lovelace"
        end
      end

      # Rotate original page 2 by 90 deg, reorder pages to [2, 1], and append a blank page 3
      p1 = deepcopy(doc.pages[1])
      p2 = deepcopy(doc.pages[2])
      p2.rotation = 90
      p2.index = 1
      p1.index = 2
      p_blank = PDFDoc.PageInfo(index=3, source_index=0, source_path="", width=612.0, height=792.0, rotation=0, blank=true)
      doc.pages = [p2, p1, p_blank]

      # Original page 1 is now page 2 -> update field page indices
      for f in doc.fields
        f.page = (f.page == 1) ? 2 : 1
      end

      # Add synthetic flat-form fields (text + checked checkbox + unchecked checkbox with non-empty value)
      push!(doc.fields, PDFDoc.FormField(
        id="syn_txt", name="flat_city", kind=:text, page=3,
        rect=PDFDoc.Rect(72, 700, 180, 22), value="Melbourne", synthetic=true
      ))
      push!(doc.fields, PDFDoc.FormField(
        id="syn_chk", name="flat_ok", kind=:checkbox, page=3,
        rect=PDFDoc.Rect(72, 660, 16, 16), checked=true, synthetic=true
      ))
      push!(doc.fields, PDFDoc.FormField(
        id="syn_unchk", name="flat_no", kind=:checkbox, page=3,
        rect=PDFDoc.Rect(110, 660, 16, 16), value="Yes", checked=false, synthetic=true
      ))

      # Write a tiny valid 1x1 PNG for :image annotation round-trip
      img_path = joinpath(dir, "tiny.png")
      write(img_path, UInt8[
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
        0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xde,
        0x00, 0x00, 0x00, 0x0c, 0x49, 0x44, 0x41, 0x54,
        0x08, 0xd7, 0x63, 0xf8, 0xcf, 0xc0, 0x00, 0x00,
        0x03, 0x01, 0x01, 0x00, 0x18, 0xdd, 0x8d, 0xb0,
        0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44,
        0xae, 0x42, 0x60, 0x82
      ])

      # Add comprehensive annotations (all 17 kinds) on page 2 (the form page) and page 1
      doc.annotations = [
        PDFDoc.Annot(id="a_hl", kind=:highlight, page=2, rect=PDFDoc.Rect(72, 696, 120, 16),
                     quads=[PDFDoc.Rect(72, 696, 120, 16)], color="#ffeb3b", opacity=0.6, author="Jake"),
        PDFDoc.Annot(id="a_ul", kind=:underline, page=2, rect=PDFDoc.Rect(72, 672, 180, 16),
                     quads=[PDFDoc.Rect(72, 672, 180, 16)], color="#2196f3"),
        PDFDoc.Annot(id="a_so", kind=:strikeout, page=2, rect=PDFDoc.Rect(72, 648, 140, 16),
                     quads=[PDFDoc.Rect(72, 648, 140, 16)], color="#f44336"),
        PDFDoc.Annot(id="a_ft", kind=:freetext, page=2, rect=PDFDoc.Rect(420, 650, 140, 30),
                     text="Reviewed OK", color="#112233", fill_color="#fffde7", font_name="Helvetica", font_size=12.0, align=:center),
        PDFDoc.Annot(id="a_nt", kind=:note, page=2, rect=PDFDoc.Rect(420, 600, 24, 24),
                     text="Check invoice amount", color="#fbc02d", author="Reviewer"),
        PDFDoc.Annot(id="a_ink", kind=:ink, page=2, rect=PDFDoc.Rect(70, 200, 80, 40),
                     strokes=[[(72.0, 210.0), (100.0, 230.0), (145.0, 205.0)]], color="#4caf50", stroke_width=2.5),
        PDFDoc.Annot(id="a_ln", kind=:line, page=2, rect=PDFDoc.Rect(200, 200, 100, 30),
                     line_points=(205.0, 205.0, 295.0, 225.0), color="#000000", stroke_width=1.5),
        PDFDoc.Annot(id="a_ar", kind=:arrow, page=2, rect=PDFDoc.Rect(320, 200, 100, 30),
                     line_points=(325.0, 205.0, 415.0, 225.0), color="#e91e63", stroke_width=2.0),
        PDFDoc.Annot(id="a_rc", kind=:rect, page=2, rect=PDFDoc.Rect(72, 130, 90, 50),
                     color="#3f51b5", fill_color="#e8eaf6", stroke_width=2.0),
        PDFDoc.Annot(id="a_ov", kind=:oval, page=2, rect=PDFDoc.Rect(180, 130, 90, 50),
                     color="#009688", stroke_width=2.0),
        PDFDoc.Annot(id="a_st", kind=:stamp, page=2, rect=PDFDoc.Rect(300, 130, 120, 40),
                     stamp_label="APPROVED", color="#2e7d32"),
        PDFDoc.Annot(id="a_sg", kind=:signature, page=2, rect=PDFDoc.Rect(440, 130, 120, 40),
                     strokes=[[(445.0, 140.0), (480.0, 165.0), (550.0, 145.0)]], color="#0d47a1", stroke_width=2.0),
        PDFDoc.Annot(id="a_im", kind=:image, page=2, rect=PDFDoc.Rect(440, 200, 48, 48),
                     image_path=img_path, color="#000000"),
        PDFDoc.Annot(id="a_ck", kind=:check, page=1, rect=PDFDoc.Rect(72, 600, 18, 18), color="#2e7d32"),
        PDFDoc.Annot(id="a_cr", kind=:cross, page=1, rect=PDFDoc.Rect(100, 600, 18, 18), color="#c62828"),
        PDFDoc.Annot(id="a_dt", kind=:dot, page=1, rect=PDFDoc.Rect(130, 600, 12, 12), color="#000000"),
        PDFDoc.Annot(id="a_rd", kind=:redact, page=1, rect=PDFDoc.Rect(160, 600, 80, 16), color="#000000"),
      ]

      saved_path = joinpath(dir, "saved.pdf")
      Bridge.save_pdf(form_path, saved_path, doc)
      @test isfile(saved_path)

      # Test in-place save safety (in_path == out_path)
      reloaded0 = Bridge.inspect(saved_path)
      Bridge.save_pdf(saved_path, saved_path, reloaded0)

      reloaded = Bridge.inspect(saved_path)
      @test length(reloaded.pages) == 3
      @test reloaded.pages[1].rotation == 90
      @test reloaded.pages[2].rotation == 0
      @test reloaded.pages[3].rotation == 0
      @test reloaded.pages[3].width ≈ 612.0 atol=1.0
      @test reloaded.pages[3].height ≈ 792.0 atol=1.0
      @test occursin("Page Two Terms and Conditions", reloaded.page_texts[1])
      @test occursin("Ladder Application Form", reloaded.page_texts[2])
      @test isempty(strip(reloaded.page_texts[3]))

      # Verify all filled fields persisted on page 2
      rfield(n) = filter(f -> f.name == n, reloaded.fields)
      @test rfield("full_name")[1].value == "Ada Lovelace"
      @test rfield("full_name")[1].page == 2
      @test occursin("First note line", rfield("notes")[1].value)
      @test occursin("Second note line", rfield("notes")[1].value)
      @test rfield("agree")[1].checked == true

      rtiers = rfield("tier")
      @test length(rtiers) == 2
      pro_w = only(filter(t -> t.on_state == "Pro", rtiers))
      basic_w = only(filter(t -> t.on_state == "Basic", rtiers))
      @test pro_w.checked == true
      @test basic_w.checked == false

      @test rfield("country")[1].value == "Australia"
      @test rfield("signature")[1].value == "Ada Lovelace"

      # Verify outline survived page reorder with updated page numbers
      @test length(reloaded.outline) == 2
      ol_by_title = Dict(n.title => n.page for n in reloaded.outline)
      @test ol_by_title["Page 2"] == 1
      @test ol_by_title["Page 1"] == 2

      # Verify Link annotation on original page 2 survived save_pdf AND /Subj has no raw ladder:{...} JSON
      raw_saved_bytes = String(read(saved_path))
      @test occursin("https://julialang.org", raw_saved_bytes)
      @test occursin("/Subtype /Link", raw_saved_bytes)
      @test !occursin("ladder:{", raw_saved_bytes)

      # Verify ALL 17 explicit annotations + 2 materialized synthetic flat-form annotations round-tripped cleanly
      # (and unchecked synthetic checkbox syn_unchk was NOT materialized!)
      @test length(reloaded.annotations) == 19
      by_id = Dict(a.id => a for a in reloaded.annotations)
      @test !haskey(by_id, "syn_unchk")
      @test by_id["a_hl"].kind == :highlight && length(by_id["a_hl"].quads) == 1 && by_id["a_hl"].author == "Jake"
      @test by_id["a_ul"].kind == :underline && by_id["a_ul"].color == "#2196f3"
      @test by_id["a_so"].kind == :strikeout && by_id["a_so"].color == "#f44336"
      @test by_id["a_ft"].kind == :freetext && by_id["a_ft"].text == "Reviewed OK" && by_id["a_ft"].align == :center
      @test by_id["a_nt"].kind == :note && by_id["a_nt"].text == "Check invoice amount" && by_id["a_nt"].author == "Reviewer"
      @test by_id["a_ink"].kind == :ink && length(by_id["a_ink"].strokes) == 1 && length(by_id["a_ink"].strokes[1]) == 3
      @test by_id["a_ln"].kind == :line
      @test by_id["a_ln"].line_points[1] ≈ 205.0 atol=1.0
      @test by_id["a_ln"].line_points[3] ≈ 295.0 atol=1.0
      @test by_id["a_ar"].kind == :arrow
      @test by_id["a_ar"].line_points[3] ≈ 415.0 atol=1.0
      @test by_id["a_rc"].kind == :rect && by_id["a_rc"].fill_color == "#e8eaf6"
      @test by_id["a_ov"].kind == :oval && by_id["a_ov"].color == "#009688"
      @test by_id["a_st"].kind == :stamp && by_id["a_st"].stamp_label == "APPROVED"
      @test by_id["a_sg"].kind == :signature && length(by_id["a_sg"].strokes) == 1
      @test by_id["a_im"].kind == :image && by_id["a_im"].image_path == img_path && by_id["a_im"].rect.w ≈ 48.0
      @test by_id["a_ck"].kind == :check && by_id["a_ck"].page == 1
      @test by_id["a_cr"].kind == :cross && by_id["a_cr"].page == 1
      @test by_id["a_dt"].kind == :dot && by_id["a_dt"].page == 1
      @test by_id["a_rd"].kind == :redact && by_id["a_rd"].page == 1
      @test by_id["syn_txt"].kind == :freetext && by_id["syn_txt"].text == "Melbourne" && by_id["syn_txt"].page == 3
      @test by_id["syn_chk"].kind == :check && by_id["syn_chk"].page == 3

      # Verify radio switch ("Pro" -> "Basic") applies .offState before .onState cleanly
      switched_path = joinpath(dir, "radio_switched.pdf")
      for f in reloaded.fields
        if f.name == "tier"
          f.checked = (f.on_state == "Basic")
        end
      end
      Bridge.save_pdf(saved_path, switched_path, reloaded)
      re_sw = Bridge.inspect(switched_path)
      sw_tiers = filter(f -> f.name == "tier", re_sw.fields)
      @test only(filter(t -> t.on_state == "Basic", sw_tiers)).checked == true
      @test only(filter(t -> t.on_state == "Pro", sw_tiers)).checked == false

      # Verify crop_box set + reset and page deletion (with outline pruning)
      @testset "crop_box set/reset and page deletion" begin
        crop_doc = Bridge.inspect(form_path)
        @test crop_doc.pages[1].crop_box === nothing
        crop_doc.pages[1].crop_box = PDFDoc.Rect(50.0, 60.0, 400.0, 600.0)
        cropped_path = joinpath(dir, "cropped.pdf")
        Bridge.save_pdf(form_path, cropped_path, crop_doc)

        c1 = Bridge.inspect(cropped_path)
        @test c1.pages[1].crop_box !== nothing
        @test c1.pages[1].crop_box.x ≈ 50.0 atol=1.0
        @test c1.pages[1].crop_box.y ≈ 60.0 atol=1.0
        @test c1.pages[1].width ≈ 400.0 atol=1.0
        @test c1.pages[1].height ≈ 600.0 atol=1.0

        # Reset crop_box back to nothing -> restores full mediaBox (612 x 792)
        c1.pages[1].crop_box = nothing
        uncropped_path = joinpath(dir, "uncropped.pdf")
        Bridge.save_pdf(cropped_path, uncropped_path, c1)
        c2 = Bridge.inspect(uncropped_path)
        @test c2.pages[1].crop_box === nothing
        @test c2.pages[1].width ≈ 612.0 atol=1.0
        @test c2.pages[1].height ≈ 792.0 atol=1.0

        # Delete page 1 -> only page 2 survives, and outline omits deleted Page 1
        del_doc = Bridge.inspect(form_path)
        del_doc.pages = [del_doc.pages[2]]
        del_doc.pages[1].index = 1
        del_doc.fields = PDFDoc.FormField[]
        deleted_path = joinpath(dir, "deleted_p1.pdf")
        Bridge.save_pdf(form_path, deleted_path, del_doc)
        d_re = Bridge.inspect(deleted_path)
        @test length(d_re.pages) == 1
        @test occursin("Page Two Terms and Conditions", d_re.page_texts[1])
        @test length(d_re.outline) == 1
        @test d_re.outline[1].title == "Page 2" && d_re.outline[1].page == 1
      end

      # Flatten test on this filled & annotated PDF
      @testset "flatten_pdf" begin
        flat_path = joinpath(dir, "flattened.pdf")
        Bridge.flatten_pdf(saved_path, flat_path)
        @test isfile(flat_path)

        flat_doc = Bridge.inspect(flat_path)
        @test length(flat_doc.pages) == 3
        @test isempty(flat_doc.fields)
        @test isempty(flat_doc.annotations)
        # Rotated page 1 was baked to landscape displayed dimensions (792 x 612). PDFium keeps the page turned instead.
        shown = flat_doc.pages[1].rotation % 180 == 0 ? flat_doc.pages[1] : (width=flat_doc.pages[1].height, height=flat_doc.pages[1].width)
        @test shown.width ≈ 792.0 atol=1.0
        @test shown.height ≈ 612.0 atol=1.0
        # Original text AND filled field / freetext text remain embedded in flattened page 2
        @test occursin("Ladder Application Form", flat_doc.page_texts[2])
        @test occursin("Ada Lovelace", flat_doc.page_texts[2])
        @test occursin("Reviewed OK", flat_doc.page_texts[2])
      end
    end

    @testset "extract_pages, merge_pdf, compress_pdf" begin
      # Extract reversed pages [2, 1]
      ext_path = joinpath(dir, "extracted.pdf")
      Bridge.extract_pages(form_path, ext_path, [2, 1])
      ext_doc = Bridge.inspect(ext_path)
      @test length(ext_doc.pages) == 2
      @test occursin("Page Two Terms and Conditions", ext_doc.page_texts[1])
      @test occursin("Ladder Application Form", ext_doc.page_texts[2])

      # Generate scanned fixture for merge + compress + OCR
      Bridge.make_scanned_fixture(scanned_path)
      @test isfile(scanned_path)

      # Merge scanned_path into form_path after page 1
      merged_path = joinpath(dir, "merged.pdf")
      Bridge.merge_pdf(form_path, scanned_path, merged_path; after=1)
      merged_doc = Bridge.inspect(merged_path)
      @test length(merged_doc.pages) == 3
      @test occursin("Ladder Application Form", merged_doc.page_texts[1])
      @test isempty(strip(merged_doc.page_texts[2]))
      @test occursin("Page Two Terms and Conditions", merged_doc.page_texts[3])

      # Compress scanned (raster) PDF and vector PDF
      comp_scan = joinpath(dir, "scanned_compressed.pdf")
      res_scan = Bridge.compress_pdf(scanned_path, comp_scan; dpi=120, quality=0.6)
      @test isfile(comp_scan)
      @test res_scan.original_bytes > 0
      @test res_scan.compressed_bytes > 0
      @test res_scan.compressed_bytes < res_scan.original_bytes

      comp_vec = joinpath(dir, "form_compressed.pdf")
      res_vec = Bridge.compress_pdf(form_path, comp_vec; dpi=150, quality=0.72)
      @test isfile(comp_vec)
      @test res_vec.compressed_bytes > 0
      comp_vec_doc = Bridge.inspect(comp_vec)
      @test length(comp_vec_doc.pages) == 2
      # Vector-only pages kept untouched: AcroForm fields, metadata, and outline preserved!
      @test !isempty(comp_vec_doc.fields)
      @test comp_vec_doc.title == "Ladder Test Form"
      @test length(comp_vec_doc.outline) == 2
    end

    @testset "ocr_pdf on scanned fixture + selective --pages preservation" begin
      pre_txt, pre_spans = Bridge.page_text(scanned_path, 1)
      @test isempty(strip(pre_txt))
      @test isempty(pre_spans)

      # Where the system can't find words in a picture, this says what it would find in the scan
      if Pdfium.used() && Engine.word_finder() === nothing
        Engine.FIND_WORDS[] = (pixels, w, h) -> [("SCANNED RECEIPT", 0.12w, 0.18h, 0.55w, 0.035h), ("TOTAL 42.50", 0.12w, 0.27h, 0.38w, 0.035h)]
      end
      ocr_path = joinpath(dir, "scanned_ocr.pdf")
      stats = Bridge.ocr_pdf(scanned_path, ocr_path)
      @test isfile(ocr_path)
      @test stats.pages_ocr == [1]
      @test stats.words_found >= 3

      post_txt, post_spans = Bridge.page_text(ocr_path, 1)
      @test occursin("SCANNED", uppercase(post_txt))
      @test occursin("RECEIPT", uppercase(post_txt))
      @test !isempty(post_spans)

      hits = Bridge.search(ocr_path, "RECEIPT")
      @test length(hits) >= 1
      @test hits[1].page == 1
      @test !isempty(hits[1].quads)

      # Selective OCR on page 2 of merged PDF (page 1 = AcroForm, page 2 = scanned, page 3 = Page Two)
      # must leave page 1's AcroForm widgets, metadata, and outline completely intact!
      merged_path = joinpath(dir, "merged.pdf")
      sel_ocr_path = joinpath(dir, "merged_ocr_p2.pdf")
      sel_stats = Bridge.ocr_pdf(merged_path, sel_ocr_path; pages=[2])
      @test sel_stats.pages_ocr == [2]
      @test sel_stats.words_found >= 3
      sel_doc = Bridge.inspect(sel_ocr_path)
      @test length(sel_doc.pages) == 3
      @test !isempty(sel_doc.fields)
      @test sel_doc.title == "Ladder Test Form"
      @test occursin("RECEIPT", uppercase(sel_doc.page_texts[2]))
    end

    @testset "password encryption, preservation on save, locked merge error, and unlock_pdf" begin
      doc = Bridge.inspect(form_path)
      enc_path = joinpath(dir, "encrypted.pdf")
      Bridge.save_pdf(form_path, enc_path, doc; user_password="secret", owner_password="owner")
      @test isfile(enc_path)

      locked_doc = Bridge.inspect(enc_path)
      @test locked_doc.encrypted == true
      @test locked_doc.locked == true
      @test isempty(locked_doc.pages)

      # Merging a locked PDF without password must throw clearly
      @test_throws ErrorException Bridge.merge_pdf(enc_path, form_path, joinpath(dir, "bad_merge1.pdf"))
      @test_throws ErrorException Bridge.merge_pdf(form_path, enc_path, joinpath(dir, "bad_merge2.pdf"))

      unlocked_inspect = Bridge.inspect(enc_path; password="secret")
      @test unlocked_inspect.encrypted == true
      @test unlocked_inspect.locked == false
      @test length(unlocked_inspect.pages) == 2
      @test occursin("Ladder Application Form", unlocked_inspect.page_texts[1])

      # Saving an encrypted PDF WITHOUT remove_password=true must PRESERVE encryption
      for f in unlocked_inspect.fields
        if f.name == "full_name"
          f.value = "Encrypted Edit"
        end
      end
      enc_edited = joinpath(dir, "encrypted_edited.pdf")
      Bridge.save_pdf(enc_path, enc_edited, unlocked_inspect; password="secret")
      re_locked = Bridge.inspect(enc_edited)
      @test re_locked.encrypted == true
      @test re_locked.locked == true
      re_unlocked = Bridge.inspect(enc_edited; password="secret")
      @test !re_unlocked.locked
      @test only(filter(f -> f.name == "full_name", re_unlocked.fields)).value == "Encrypted Edit"

      unlocked_path = joinpath(dir, "unlocked.pdf")
      Bridge.unlock_pdf(enc_path, unlocked_path, "secret")
      @test isfile(unlocked_path)
      plain_doc = Bridge.inspect(unlocked_path)
      @test !plain_doc.encrypted
      @test !plain_doc.locked
      @test length(plain_doc.pages) == 2
    end

    @testset "bundled sample pages/plan.pdf + error handling" begin
      plan_path = joinpath(REPO_ROOT, "pages", "plan.pdf")
      @test isfile(plan_path)
      plan_doc = Bridge.inspect(plan_path)
      @test length(plan_doc.pages) >= 1
      @test plan_doc.pages[1].width > 0 && plan_doc.pages[1].height > 0

      @test_throws ErrorException Bridge.inspect(joinpath(dir, "does_not_exist.pdf"))
    end

    @testset "Phase 2 Content Editing & True Stream-Level Redaction" begin
      @test ContentEdit.has_mutool() == (ContentEdit.mutool_path() !== nothing)
      if ContentEdit.has_mutool()
        @test isfile(ContentEdit.mutool_path())
      end

      # Helper to render the center of a PDF bottom-left rect via files/pictures.jl pdf_part
      # and return mean (r, g, b) in 0..255 (BGRA packed UInt32: B=low byte, G, R, A=high byte).
      function sample_rect_center_rgb(pdf_path::AbstractString, page::Integer, rect::PDFDoc.Rect)
        sz = Pictures.pdf_size(pdf_path, page)
        @test sz !== nothing
        pw, ph = sz
        k = 2.0
        cx_pdf = rect.x + rect.w / 2.0
        cy_pdf = rect.y + rect.h / 2.0
        # Convert PDF bottom-left center to top-left pixel coordinates
        cx_px = cx_pdf * k
        cy_px = (ph - cy_pdf) * k
        w_px = 6
        h_px = 6
        px = Pictures.pdf_part(pdf_path, page, k, cx_px - w_px / 2.0, cy_px - h_px / 2.0, w_px, h_px)
        @test px !== nothing && length(px) == w_px * h_px
        rs = [Int((p >> 16) & 0xff) for p in px]
        gs = [Int((p >> 8) & 0xff) for p in px]
        bs = [Int(p & 0xff) for p in px]
        (sum(rs) / length(rs), sum(gs) / length(gs), sum(bs) / length(bs))
      end

      # Helper to verify raw bytes (and decompressed streams when mutool is installed) do not contain secret
      function verify_no_byte_leak(pdf_path::AbstractString, secret::AbstractString, tmpdir::AbstractString)
        raw_bytes = read(pdf_path)
        @test findfirst(codeunits(secret), raw_bytes) === nothing
        if ContentEdit.has_mutool()
          decomp = joinpath(tmpdir, "decomp_$(basename(pdf_path))")
          run(Cmd(String[ContentEdit.mutool_path(), "clean", "-d", pdf_path, decomp]))
          decomp_bytes = read(decomp)
          @test findfirst(codeunits(secret), decomp_bytes) === nothing
        end
      end

      # Locate target rects on form_path
      ssn_hits = Bridge.search(form_path, "123-45-6789")
      @test length(ssn_hits) == 1 && ssn_hits[1].page == 1 && !isempty(ssn_hits[1].quads)
      ssn_rect = PDFDoc.union_rect(ssn_hits[1].quads)

      blocks = ContentEdit.extract_text_blocks(form_path, 1)
      @test !isempty(blocks)
      inv_blocks = filter(b -> occursin("Invoice Total: \$100.00", b.text), blocks)
      @test length(inv_blocks) == 1
      inv_span = inv_blocks[1]
      @test inv_span.page == 1
      @test inv_span.rect.w > 50 && inv_span.rect.h > 8
      @test inv_span.font_size ≈ 12.0 atol=1.0

      backends = ContentEdit.has_mutool() ? [("mutool", true), ("fallback", false)] : [("fallback", false)]

      for (label, use_mt) in backends
        @testset "True Redaction ($(label))" begin
          out_red = joinpath(dir, "redacted_$(label).pdf")
          red = PDFDoc.Redaction(id="r1", page=1, rect=ssn_rect, color="#000000", label="")
          ContentEdit.apply_redactions!(form_path, out_red, [red]; use_mutool=use_mt)
          @test isfile(out_red)

          # 1. page_text must NOT contain redacted digits
          txt1, _ = Bridge.page_text(out_red, 1)
          @test !occursin("123-45-6789", txt1)

          # 2. search must find ZERO matches
          @test isempty(Bridge.search(out_red, "123-45-6789"))

          # 3. Raw & decompressed PDF bytes must NOT leak redacted digits
          verify_no_byte_leak(out_red, "123-45-6789", dir)

          # 4. Page 2, metadata, outline, and (for mutool) untouched Page 1 text remain intact
          red_doc = Bridge.inspect(out_red)
          @test length(red_doc.pages) == 2
          @test red_doc.title == "Ladder Test Form"
          @test red_doc.author == "Ladder"
          @test length(red_doc.outline) == 2
          @test occursin("Page Two Terms and Conditions", red_doc.page_texts[2])
          if use_mt
            @test occursin("Public Header", txt1)
            @test occursin("Invoice Total: \$100.00", txt1)
            @test !isempty(red_doc.fields)
          end

          # 5. Rendering the redacted rect via files/pictures.jl pdf_part shows dark/black pixels!
          r_mean, g_mean, b_mean = sample_rect_center_rgb(out_red, 1, ssn_rect)
          @test r_mean < 20.0 && g_mean < 20.0 && b_mean < 20.0

          # 6. Custom color + overlay label redaction
          out_labeled = joinpath(dir, "redacted_labeled_$(label).pdf")
          red_lbl = PDFDoc.Redaction(id="r2", page=1, rect=ssn_rect, color="#880000", label="REDACTED")
          ContentEdit.apply_redactions!(form_path, out_labeled, [red_lbl]; use_mutool=use_mt)
          @test isempty(Bridge.search(out_labeled, "123-45-6789"))
          verify_no_byte_leak(out_labeled, "123-45-6789", dir)
          if use_mt
            txt_lbl, _ = Bridge.page_text(out_labeled, 1)
            @test occursin("REDACTED", txt_lbl)
          end

          # 7. In-place safety (in_path == out_path)
          inplace_red = joinpath(dir, "inplace_red_$(label).pdf")
          cp(form_path, inplace_red; force=true)
          ContentEdit.apply_redactions!(inplace_red, inplace_red, [red]; use_mutool=use_mt)
          @test isempty(Bridge.search(inplace_red, "123-45-6789"))
          verify_no_byte_leak(inplace_red, "123-45-6789", dir)
        end

        @testset "In-Place Text Edit ($(label))" begin
          out_ed = joinpath(dir, "edited_$(label).pdf")
          edit = PDFDoc.TextEdit(
            id="t1",
            page=1,
            rect=inv_span.rect,
            original=inv_span.text,
            replacement="Invoice Total: \$250.00",
            font_name=inv_span.font_name,
            font_size=inv_span.font_size,
            color=inv_span.color
          )
          ContentEdit.apply_text_edits!(form_path, out_ed, [edit]; use_mutool=use_mt)
          @test isfile(out_ed)

          # 1. page_text contains replacement and does NOT contain old amount
          txt1, spans1 = Bridge.page_text(out_ed, 1)
          @test occursin("250.00", txt1)
          @test !occursin("100.00", txt1)

          # 2. search finds "250.00" on page 1 and does NOT find "100.00"
          hits_new = Bridge.search(out_ed, "250.00")
          @test length(hits_new) >= 1 && hits_new[1].page == 1
          @test isempty(Bridge.search(out_ed, "100.00"))

          # 3. Untouched text on page 1, page 2, metadata, and outline remain intact
          @test occursin("Public Header", txt1)
          ed_doc = Bridge.inspect(out_ed)
          @test length(ed_doc.pages) == 2
          @test ed_doc.title == "Ladder Test Form"
          @test ed_doc.author == "Ladder"
          @test length(ed_doc.outline) == 2
          @test occursin("Page Two Terms and Conditions", ed_doc.page_texts[2])

          # 4. Unicode & tab-normalized replacement text
          out_uni = joinpath(dir, "edited_unicode_$(label).pdf")
          edit_uni = PDFDoc.TextEdit(
            id="t_uni",
            page=1,
            rect=inv_span.rect,
            original=inv_span.text,
            replacement="Invoice\tTotal: €250.00",
            font_name=inv_span.font_name,
            font_size=inv_span.font_size,
            color="#112233"
          )
          ContentEdit.apply_text_edits!(form_path, out_uni, [edit_uni]; use_mutool=use_mt)
          txt_uni, _ = Bridge.page_text(out_uni, 1)
          @test occursin("€250.00", txt_uni)
          @test !occursin("100.00", txt_uni)
          @test !occursin('\t', txt_uni)

          # 5. Partial-line edit ("$100.00" -> "$999.99") + text deletion ("Public Header" -> "")
          amt_rect = PDFDoc.union_rect(Bridge.search(form_path, "\$100.00")[1].quads)
          pub_rect = PDFDoc.union_rect(Bridge.search(form_path, "Public Header")[1].quads)
          out_partial = joinpath(dir, "edited_partial_$(label).pdf")
          ContentEdit.apply_text_edits!(form_path, out_partial, [
            PDFDoc.TextEdit(page=1, rect=amt_rect, original="\$100.00", replacement="\$999.99", font_name="Helvetica", font_size=12.0),
            PDFDoc.TextEdit(page=1, rect=pub_rect, original="Public Header", replacement=""),
          ]; use_mutool=use_mt)
          txt_part, _ = Bridge.page_text(out_partial, 1)
          @test occursin("999.99", txt_part)
          @test !occursin("100.00", txt_part)
          @test occursin("Invoice Total", txt_part)
          @test !occursin("Public Header", txt_part)

          # 6. In-place safety (in_path == out_path)
          inplace_ed = joinpath(dir, "inplace_ed_$(label).pdf")
          cp(form_path, inplace_ed; force=true)
          ContentEdit.apply_text_edits!(inplace_ed, inplace_ed, [edit]; use_mutool=use_mt)
          @test !isempty(Bridge.search(inplace_ed, "250.00"))
          @test isempty(Bridge.search(inplace_ed, "100.00"))
        end
      end

      @testset "Rotated 90° page redaction & text edit" begin
        rot_doc = Bridge.inspect(form_path)
        rot_doc.pages[1].rotation = 90
        rot_path = joinpath(dir, "rot90.pdf")
        Bridge.save_pdf(form_path, rot_path, rot_doc)
        rot_ssn = PDFDoc.union_rect(Bridge.search(rot_path, "123-45-6789")[1].quads)
        rot_inv = PDFDoc.union_rect(Bridge.search(rot_path, "Invoice Total: \$100.00")[1].quads)
        rot_pub = PDFDoc.union_rect(Bridge.search(rot_path, "Public Header")[1].quads)
        for (label, use_mt) in backends
          # 1. Rotated labeled redaction
          rot_red = joinpath(dir, "rot_red_$(label).pdf")
          ContentEdit.apply_redactions!(
            rot_path, rot_red,
            [PDFDoc.Redaction(page=1, rect=rot_ssn, color="#000000", label="REDACTED")];
            use_mutool=use_mt
          )
          @test isempty(Bridge.search(rot_red, "123-45-6789"))
          verify_no_byte_leak(rot_red, "123-45-6789", dir)
          if use_mt
            t_red, _ = Bridge.page_text(rot_red, 1)
            @test occursin("REDACTED", t_red)
            lbl_hits = Bridge.search(rot_red, "REDACTED")
            @test !isempty(lbl_hits)
            qlbl = PDFDoc.union_rect(lbl_hits[1].quads)
            @test qlbl.w > qlbl.h
            @test abs((qlbl.x + qlbl.w / 2.0) - (rot_ssn.x + rot_ssn.w / 2.0)) < 6.0
            @test abs((qlbl.y + qlbl.h / 2.0) - (rot_ssn.y + rot_ssn.h / 2.0)) < 6.0
          elseif Pdfium.used()
            # PDFium keeps the page turned, with the coordinates that it had
            rot_red_doc = Bridge.inspect(rot_red)
            @test rot_red_doc.pages[1].width ≈ 612.0 atol=1.0
            @test rot_red_doc.pages[1].rotation == 90
            rr, gg, bb = sample_rect_center_rgb(rot_red, 1, PDFDoc.Rect(rot_ssn.y, 612.0 - rot_ssn.x - 5.0, rot_ssn.h, 4.0))
            @test rr < 30.0 && gg < 30.0 && bb < 30.0
          else
            # Fallback bakes 90° rotation into landscape 792x612 page;
            # PDF 90° CW maps unrotated (x, y) -> displayed (y, 612 - x).
            rot_red_doc = Bridge.inspect(rot_red)
            @test rot_red_doc.pages[1].width ≈ 792.0 atol=1.0
            @test rot_red_doc.pages[1].height ≈ 612.0 atol=1.0
            baked_ssn = PDFDoc.Rect(rot_ssn.y, 612.0 - (rot_ssn.x + rot_ssn.w), rot_ssn.h, rot_ssn.w)
            # Sample near one end of the redacted bar (away from centered label text) to confirm solid black fill
            edge_box = PDFDoc.Rect(baked_ssn.x, baked_ssn.y + 1.0, baked_ssn.w, 4.0)
            rr, gg, bb = sample_rect_center_rgb(rot_red, 1, edge_box)
            @test rr < 30.0 && gg < 30.0 && bb < 30.0
          end

          # 2. Rotated text edit + bounding-box geometry assertions
          rot_ed = joinpath(dir, "rot_ed_$(label).pdf")
          ContentEdit.apply_text_edits!(
            rot_path, rot_ed,
            [PDFDoc.TextEdit(page=1, rect=rot_inv, original="Invoice Total: \$100.00", replacement="Invoice Total: \$777.00")];
            use_mutool=use_mt
          )
          t_rot, _ = Bridge.page_text(rot_ed, 1)
          @test occursin("777.00", t_rot)
          @test !occursin("100.00", t_rot)
          @test occursin("Public Header", t_rot)

          hits_777 = Bridge.search(rot_ed, "777.00")
          hits_pub = Bridge.search(rot_ed, "Public Header")
          @test length(hits_777) == 1 && !isempty(hits_777[1].quads)
          @test length(hits_pub) == 1 && !isempty(hits_pub[1].quads)
          q777 = PDFDoc.union_rect(hits_777[1].quads)
          qpub = PDFDoc.union_rect(hits_pub[1].quads)
          if use_mt || Pdfium.used()
            # MuPDF and PDFium keep /Rotate 90 and unrotated PDF coordinates matching rot_inv / rot_pub
            @test q777.w > q777.h
            @test abs(q777.y - rot_inv.y) < 4.0
            @test qpub.w > qpub.h
            @test abs(qpub.y - rot_pub.y) < 4.0
          else
            # Fallback bakes 90° CW rotation into landscape 792x612 page: text runs vertically (h > w)
            rot_ed_doc = Bridge.inspect(rot_ed)
            @test rot_ed_doc.pages[1].width ≈ 792.0 atol=1.0
            @test rot_ed_doc.pages[1].height ≈ 612.0 atol=1.0
            @test rot_ed_doc.pages[1].rotation == 0
            @test q777.h > q777.w
            @test abs(q777.x - rot_inv.y) < 6.0
            @test qpub.h > qpub.w
            @test abs(qpub.x - rot_pub.y) < 6.0
          end
        end
      end

      @testset "Empty no-op safety, encrypted PDFs, and error handling" begin
        # Empty redactions/edits in-place & to new path
        noop_copy = joinpath(dir, "noop_copy.pdf")
        ContentEdit.apply_redactions!(form_path, noop_copy, PDFDoc.Redaction[])
        @test isfile(noop_copy) && filesize(noop_copy) == filesize(form_path)
        ContentEdit.apply_redactions!(noop_copy, noop_copy, PDFDoc.Redaction[])
        @test filesize(noop_copy) == filesize(form_path)

        noop_copy2 = joinpath(dir, "noop_copy2.pdf")
        ContentEdit.apply_text_edits!(form_path, noop_copy2, PDFDoc.TextEdit[])
        @test isfile(noop_copy2) && filesize(noop_copy2) == filesize(form_path)
        ContentEdit.apply_text_edits!(noop_copy2, noop_copy2, PDFDoc.TextEdit[])
        @test filesize(noop_copy2) == filesize(form_path)

        # Password-protected PDF redaction & text edit (both backends)
        enc_in = joinpath(dir, "ce_encrypted.pdf")
        Bridge.save_pdf(form_path, enc_in, Bridge.inspect(form_path); user_password="secret", owner_password="owner")
        for (label, use_mt) in backends
          enc_red = joinpath(dir, "ce_enc_red_$(label).pdf")
          ContentEdit.apply_redactions!(
            enc_in, enc_red,
            [PDFDoc.Redaction(page=1, rect=ssn_rect, color="#000000")];
            password="secret", use_mutool=use_mt
          )
          @test Bridge.inspect(enc_red).locked == true
          @test isempty(Bridge.search(enc_red, "123-45-6789"; password="secret"))

          enc_ed = joinpath(dir, "ce_enc_ed_$(label).pdf")
          ContentEdit.apply_text_edits!(
            enc_in, enc_ed,
            [PDFDoc.TextEdit(page=1, rect=inv_span.rect, original=inv_span.text, replacement="Invoice Total: \$399.00", font_name=inv_span.font_name, font_size=inv_span.font_size)];
            password="secret", use_mutool=use_mt
          )
          @test Bridge.inspect(enc_ed).locked == true
          @test !isempty(Bridge.search(enc_ed, "399.00"; password="secret"))
          @test isempty(Bridge.search(enc_ed, "100.00"; password="secret"))
        end

        # Error cases: missing file & out-of-range page
        @test_throws ErrorException ContentEdit.apply_redactions!(
          joinpath(dir, "missing.pdf"), joinpath(dir, "out.pdf"),
          [PDFDoc.Redaction(page=1, rect=ssn_rect)]
        )
        for (_, use_mt) in backends
          @test_throws ErrorException ContentEdit.apply_redactions!(
            form_path, joinpath(dir, "bad_page_r.pdf"),
            [PDFDoc.Redaction(page=99, rect=ssn_rect)];
            use_mutool=use_mt
          )
          @test_throws ErrorException ContentEdit.apply_text_edits!(
            form_path, joinpath(dir, "bad_page_t.pdf"),
            [PDFDoc.TextEdit(page=99, rect=inv_span.rect, replacement="X")];
            use_mutool=use_mt
          )
        end
      end
    end

    @testset "Flat-form blank detection, autofill & save round-trip" begin
      function write_flat_form_pdf(out_path::AbstractString)
        stream = """
        BT /F1 12 Tf 72 700 Td (Name:) Tj ET
        1 w 120 698 m 340 698 l S
        BT /F1 12 Tf 72 650 Td (Date:) Tj ET
        1 w 120 648 m 260 648 l S
        1 w 72 600 12 12 re S
        BT /F1 12 Tf 92 602 Td (Agree) Tj ET
        """
        objs = String[
          "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
          "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
          "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>\nendobj\n",
          "4 0 obj\n<< /Length $(ncodeunits(stream)) >>\nstream\n$(stream)endstream\nendobj\n",
          "5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n",
        ]
        io = IOBuffer()
        write(io, "%PDF-1.4\n")
        offsets = Int[]
        for obj in objs
          push!(offsets, position(io))
          write(io, obj)
        end
        xref_pos = position(io)
        write(io, "xref\n0 $(length(objs) + 1)\n")
        write(io, "0000000000 65535 f \n")
        for off in offsets
          write(io, lpad(string(off), 10, '0'), " 00000 n \n")
        end
        write(io, "trailer\n<< /Size $(length(objs) + 1) /Root 1 0 R >>\nstartxref\n$(xref_pos)\n%%EOF\n")
        write(out_path, take!(io))
        out_path
      end

      flat_form_path = joinpath(dir, "flat_form.pdf")
      write_flat_form_pdf(flat_form_path)
      @test isfile(flat_form_path)

      doc = Bridge.inspect(flat_form_path)
      @test length(doc.pages) == 1
      @test isempty(doc.fields) # zero native AcroForm widgets

      lines_res = Pictures.pdf_lines(flat_form_path, 1)
      @test lines_res !== nothing
      lines, _ = lines_res
      @test length(lines) >= 6 # 2 baselines + 4 checkbox edges

      _, spans = Bridge.page_text(flat_form_path, 1)
      @test !isempty(spans)

      detected = PDFForms.detect_flat_fields_from_lines(lines, doc.pages[1], spans)
      @test length(detected) == 3
      @test all(f -> f.synthetic && f.page == 1, detected)
      @test [f.kind for f in detected] == [:text, :text, :checkbox]
      @test [f.name for f in detected] == ["name", "date", "agree"]

      # Also verify detect_flat_fields auto-discovers Pictures.pdf_lines
      detected_auto = PDFForms.detect_flat_fields(flat_form_path, doc.pages[1], spans)
      @test [f.name for f in detected_auto] == ["name", "date", "agree"]

      # Attach synthetic fields, autofill via profile, tick checkbox, and save
      state = PDFCmd.EditState(doc)
      PDFCmd.set_synthetic_fields!(state, detected; page=1)

      prof = PDFForms.PDFProfile(fields=Dict("name" => "Jake Rosoman"))
      filled_ids = PDFForms.fill_from_profile!(state, prof; today=Date(2026, 11, 30))
      @test length(filled_ids) == 2

      agree_f = only(filter(f -> f.name == "agree", state.doc.fields))
      @test PDFCmd.set_field!(state, agree_f.id, true)

      filled_flat_path = joinpath(dir, "flat_form_filled.pdf")
      Bridge.save_pdf(flat_form_path, filled_flat_path, state.doc)
      @test isfile(filled_flat_path)

      reloaded = Bridge.inspect(filled_flat_path)
      @test length(reloaded.annotations) == 3
      freetexts = filter(a -> a.kind == :freetext, reloaded.annotations)
      checks = filter(a -> a.kind == :check, reloaded.annotations)
      @test length(freetexts) == 2
      @test Set(a.text for a in freetexts) == Set(["Jake Rosoman", "2026-11-30"])
      @test length(checks) == 1
      @test checks[1].rect.x ≈ 72.0 atol=2.0
      @test checks[1].rect.y ≈ 600.0 atol=2.0
    end

    @testset "Retina Tiled Renderer & Live Skia Overlay Engine" begin
      # 1. Color parsing
      @test PDFRender.parse_hex_color("#ffeb3b") == 0xFFFFEB3B
      @test PDFRender.parse_hex_color("2196f3") == 0xFF2196F3
      @test PDFRender.parse_hex_color("#f0a") == 0xFFFF00AA
      @test PDFRender.parse_hex_color("#00ff0080") == 0x8000FF00
      @test PDFRender.parse_hex_color("#ff0000", 0.5) == 0x80FF0000
      @test PDFRender.parse_hex_color("#ff000080", 0.5) == 0x40FF0000
      @test PDFRender.parse_hex_color("") == 0xFF000000
      @test PDFRender.parse_hex_color("not-a-color", 0.25) == 0x40000000

      # 2. hit_resize_handle on all 8 handles + interior/outside
      vr = PDFDoc.Rect(100.0, 200.0, 80.0, 40.0)
      @test PDFRender.hit_resize_handle(vr, 100.0, 200.0) == :nw
      @test PDFRender.hit_resize_handle(vr, 140.0, 200.0) == :n
      @test PDFRender.hit_resize_handle(vr, 180.0, 200.0) == :ne
      @test PDFRender.hit_resize_handle(vr, 180.0, 220.0) == :e
      @test PDFRender.hit_resize_handle(vr, 180.0, 240.0) == :se
      @test PDFRender.hit_resize_handle(vr, 140.0, 240.0) == :s
      @test PDFRender.hit_resize_handle(vr, 100.0, 240.0) == :sw
      @test PDFRender.hit_resize_handle(vr, 100.0, 220.0) == :w
      # Near handle within tolerance
      @test PDFRender.hit_resize_handle(vr, 103.0, 204.0; tol=6.0) == :nw
      @test PDFRender.hit_resize_handle((100.0, 200.0, 80.0, 40.0), 178.0, 238.0; tol=6.0) == :se
      # Interior & outside
      @test PDFRender.hit_resize_handle(vr, 140.0, 220.0) == :none
      @test PDFRender.hit_resize_handle(vr, 50.0, 50.0) == :none
      @test PDFRender.hit_resize_handle(vr, 100.0, 190.0; tol=6.0) == :none

      # Pixel sampling helper for BGRA UInt32 offscreen buffers (0xAARRGGBB)
      function rect_nonwhite_count(W::Int, H::Int, pixels::Vector{UInt32},
                                   x0::Real, y0::Real, rw::Real, rh::Real;
                                   thresh::Int=245)
        ix0 = clamp(floor(Int, x0), 0, W - 1)
        iy0 = clamp(floor(Int, y0), 0, H - 1)
        ix1 = clamp(ceil(Int, x0 + rw) - 1, 0, W - 1)
        iy1 = clamp(ceil(Int, y0 + rh) - 1, 0, H - 1)
        cnt = 0
        for y in iy0:iy1, x in ix0:ix1
          p = pixels[y * W + x + 1]
          r = Int((p >> 16) & 0xff)
          g = Int((p >> 8) & 0xff)
          b = Int(p & 0xff)
          if r < thresh || g < thresh || b < thresh
            cnt += 1
          end
        end
        cnt
      end

      function sample_rgb(W::Int, H::Int, pixels::Vector{UInt32}, x::Real, y::Real)
        ix = clamp(round(Int, x), 0, W - 1)
        iy = clamp(round(Int, y), 0, H - 1)
        p = pixels[iy * W + ix + 1]
        (Int((p >> 16) & 0xff), Int((p >> 8) & 0xff), Int(p & 0xff))
      end

      # 3. TileCache rendering on pages/plan.pdf (normal, zoomed, rotated delta, cropped delta, hit reuse, LRU, invalidation)
      plan_path = joinpath(REPO_ROOT, "pages", "plan.pdf")
      plan_doc = Bridge.inspect(plan_path)
      cache = PDFRender.TileCache(max_tiles=16, max_thumbs=4)

      # Direct tile render + cache hit reuse
      img1 = PDFRender.render_page_bitmap!(cache, plan_path, 1, 1.0, 0, 0, 256, 256)
      @test img1 != C_NULL
      n_tiles_1 = length(cache.tiles)
      tick_1 = cache.tick
      img2 = PDFRender.render_page_bitmap!(cache, plan_path, 1, 1.0, 0, 0, 256, 256)
      @test img2 == img1
      @test length(cache.tiles) == n_tiles_1
      @test cache.tick > tick_1

      # Offscreen render of plan.pdf at scale=0.5, dpr=1.0 and zoomed scale=1.0, dpr=2.0
      pw0, ph0, pix0 = PDFRender.render_page_offscreen(plan_doc, 1; scale=0.5, dpr=1.0, cache=cache)
      @test pw0 == round(Int, plan_doc.pages[1].width * 0.5)
      @test ph0 == round(Int, plan_doc.pages[1].height * 0.5)
      @test rect_nonwhite_count(pw0, ph0, pix0, 0, 0, pw0, ph0) > 100

      # In-memory 90° rotation delta transform (without modifying file on disk!)
      rot_plan = PDFDoc.deepcopy_doc(plan_doc)
      rot_plan.pages[1].rotation = mod(rot_plan.pages[1].rotation + 90, 360)
      rw90, rh90, pix90 = PDFRender.render_page_offscreen(rot_plan, 1; scale=0.5, dpr=1.0, cache=cache)
      @test rw90 == ph0
      @test rh90 == pw0
      @test rect_nonwhite_count(rw90, rh90, pix90, 0, 0, rw90, rh90) > 100

      # In-memory 180° & 270° rotations + crop_box delta transform
      rot_plan.pages[1].rotation = mod(plan_doc.pages[1].rotation + 270, 360)
      rw270, rh270, pix270 = PDFRender.render_page_offscreen(rot_plan, 1; scale=0.5, dpr=1.0, cache=cache)
      @test rw270 == ph0 && rh270 == pw0
      @test rect_nonwhite_count(rw270, rh270, pix270, 0, 0, rw270, rh270) > 100

      crop_plan = PDFDoc.deepcopy_doc(plan_doc)
      crop_plan.pages[1].crop_box = PDFDoc.Rect(40.0, 40.0, 300.0, 220.0)
      cw_c, ch_c, pix_c = PDFRender.render_page_offscreen(crop_plan, 1; scale=1.0, dpr=1.0, cache=cache)
      @test cw_c == 300 && ch_c == 220
      @test length(pix_c) == 300 * 220

      # LRU tile eviction with tight cap
      small_cache = PDFRender.TileCache(max_tiles=2, max_thumbs=2)
      @test PDFRender.render_page_bitmap!(small_cache, plan_path, 1, 1.0, 0, 0, 64, 64) != C_NULL
      @test PDFRender.render_page_bitmap!(small_cache, plan_path, 1, 1.0, 64, 0, 64, 64) != C_NULL
      @test length(small_cache.tiles) == 2
      @test PDFRender.render_page_bitmap!(small_cache, plan_path, 1, 1.0, 128, 0, 64, 64) != C_NULL
      @test length(small_cache.tiles) == 2
      PDFRender.clear_cache!(small_cache)
      @test isempty(small_cache.tiles)

      # invalidate_page! & clear_cache!
      @test !isempty(cache.tiles)
      PDFRender.invalidate_page!(cache, plan_path, 1)
      @test isempty(cache.tiles)

      # 4. thumbnail_key caching & eviction + blank page
      form_doc = Bridge.inspect(form_path)
      push!(form_doc.pages, PDFDoc.PageInfo(index=3, source_index=0, width=612.0, height=792.0, blank=true))
      thumb_cache = PDFRender.TileCache(max_tiles=8, max_thumbs=2)
      @test PDFRender.thumbnail_key(thumb_cache, form_doc, 3; wide=120) === nothing # blank page

      tk1 = PDFRender.thumbnail_key(thumb_cache, form_doc, 1; wide=120)
      @test tk1 !== nothing && has_image(tk1)
      tick_t1 = thumb_cache.tick
      @test PDFRender.thumbnail_key(thumb_cache, form_doc, 1; wide=120) == tk1
      @test thumb_cache.tick > tick_t1

      tk2 = PDFRender.thumbnail_key(thumb_cache, form_doc, 2; wide=120)
      @test tk2 !== nothing && tk2 != tk1 && length(thumb_cache.thumbs) == 2
      # Adding a 3rd distinct thumbnail evicts oldest (tk1) via Pictures.forget_picture
      tk3 = PDFRender.thumbnail_key(thumb_cache, plan_doc, 1; wide=120)
      @test tk3 !== nothing && length(thumb_cache.thumbs) == 2
      @test !has_image(tk1)
      @test has_image(tk2) && has_image(tk3)
      PDFRender.clear_cache!(thumb_cache)
      @test isempty(thumb_cache.thumbs)
      @test !has_image(tk2) && !has_image(tk3)

      # Blank page renders crisp white paper without adding tile entries
      blank_cache = PDFRender.TileCache()
      bw, bh, bpix = PDFRender.render_page_offscreen(form_doc, 3; scale=0.5, dpr=1.0, cache=blank_cache)
      @test bw == 306 && bh == 396
      @test isempty(blank_cache.tiles)
      @test rect_nonwhite_count(bw, bh, bpix, 0, 0, bw, bh) == 0

      # 5. Full live overlay rendering & exact pixel assertions on fixture PDF
      ov_doc = Bridge.inspect(form_path)
      # Clear existing AcroForm fields on page 1 so we control exact coordinates cleanly
      ov_doc.fields = PDFDoc.FormField[
        PDFDoc.FormField(id="f_txt", name="name", kind=:text, page=1,
                         rect=PDFDoc.Rect(40, 520, 140, 22), value="Ada Lovelace"),
        PDFDoc.FormField(id="f_active", name="active_box", kind=:text, page=1,
                         rect=PDFDoc.Rect(200, 520, 100, 22), value="HiddenWhileEditing"),
        PDFDoc.FormField(id="f_comb", name="pin", kind=:text, page=1,
                         rect=PDFDoc.Rect(320, 520, 100, 22), value="1234", comb=true, max_len=4),
        PDFDoc.FormField(id="f_choice", name="country", kind=:choice, page=1,
                         rect=PDFDoc.Rect(440, 520, 110, 22), value="Australia", options=["Australia", "USA"]),
        PDFDoc.FormField(id="f_chk", name="agree", kind=:checkbox, page=1,
                         rect=PDFDoc.Rect(40, 480, 20, 20), checked=true),
        PDFDoc.FormField(id="f_rad", name="tier", kind=:radio, page=1,
                         rect=PDFDoc.Rect(80, 480, 20, 20), checked=true),
        PDFDoc.FormField(id="f_sig", name="sig", kind=:signature, page=1,
                         rect=PDFDoc.Rect(120, 476, 120, 28), value=""),
        PDFDoc.FormField(id="f_syn", name="flat", kind=:text, page=1,
                         rect=PDFDoc.Rect(260, 480, 120, 22), value="Synthetic", synthetic=true),
      ]

      # Tiny 1x1 red PNG for :image annotation
      red_png = joinpath(dir, "red_dot.png")
      write(red_png, UInt8[
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
        0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xde,
        0x00, 0x00, 0x00, 0x0c, 0x49, 0x44, 0x41, 0x54,
        0x08, 0xd7, 0x63, 0xf8, 0xcf, 0xc0, 0x00, 0x00,
        0x03, 0x01, 0x01, 0x00, 0x18, 0xdd, 0x8d, 0xb0,
        0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44,
        0xae, 0x42, 0x60, 0x82
      ])

      ov_doc.annotations = PDFDoc.Annot[
        PDFDoc.Annot(id="ov_hl", kind=:highlight, page=1, rect=PDFDoc.Rect(40, 420, 120, 20),
                     quads=[PDFDoc.Rect(40, 420, 120, 20)], color="#ffeb3b", opacity=1.0),
        PDFDoc.Annot(id="ov_ul", kind=:underline, page=1, rect=PDFDoc.Rect(180, 420, 100, 20),
                     quads=[PDFDoc.Rect(180, 420, 100, 20)], color="#1565c0"),
        PDFDoc.Annot(id="ov_so", kind=:strikeout, page=1, rect=PDFDoc.Rect(300, 420, 100, 20),
                     quads=[PDFDoc.Rect(300, 420, 100, 20)], color="#d32f2f"),
        PDFDoc.Annot(id="ov_ft", kind=:freetext, page=1, rect=PDFDoc.Rect(420, 415, 130, 30),
                     text="Live FreeText", color="#111111", fill_color="#fffde7", font_size=12.0),
        PDFDoc.Annot(id="ov_nt", kind=:note, page=1, rect=PDFDoc.Rect(40, 360, 26, 26),
                     text="Sticky comment", color="#fbc02d"),
        PDFDoc.Annot(id="ov_ink", kind=:ink, page=1, rect=PDFDoc.Rect(90, 355, 80, 35),
                     strokes=[[(95.0, 360.0), (130.0, 385.0), (165.0, 360.0)]], color="#2e7d32", stroke_width=4.0),
        PDFDoc.Annot(id="ov_ln", kind=:line, page=1, rect=PDFDoc.Rect(190, 355, 70, 30),
                     line_points=(195.0, 360.0, 255.0, 380.0), color="#000000", stroke_width=2.0),
        PDFDoc.Annot(id="ov_ar", kind=:arrow, page=1, rect=PDFDoc.Rect(280, 355, 80, 30),
                     line_points=(285.0, 360.0, 355.0, 380.0), color="#e91e63", stroke_width=2.5),
        PDFDoc.Annot(id="ov_rc", kind=:rect, page=1, rect=PDFDoc.Rect(380, 355, 60, 35),
                     color="#3f51b5", fill_color="#c5cae9", stroke_width=2.0),
        PDFDoc.Annot(id="ov_ov", kind=:oval, page=1, rect=PDFDoc.Rect(460, 355, 60, 35),
                     color="#009688", stroke_width=2.0),
        PDFDoc.Annot(id="ov_st", kind=:stamp, page=1, rect=PDFDoc.Rect(40, 280, 130, 40),
                     stamp_label="APPROVED", color="#2e7d32"),
        PDFDoc.Annot(id="ov_sg", kind=:signature, page=1, rect=PDFDoc.Rect(190, 280, 100, 40),
                     strokes=[[(195.0, 290.0), (235.0, 315.0), (285.0, 295.0)]], color="#0d47a1", stroke_width=2.5),
        PDFDoc.Annot(id="ov_im", kind=:image, page=1, rect=PDFDoc.Rect(310, 280, 36, 36),
                     image_path=red_png),
        PDFDoc.Annot(id="ov_im_missing", kind=:image, page=1, rect=PDFDoc.Rect(360, 280, 36, 36),
                     image_path=joinpath(dir, "does_not_exist.png")),
        PDFDoc.Annot(id="ov_ck", kind=:check, page=1, rect=PDFDoc.Rect(410, 285, 22, 22), color="#2e7d32"),
        PDFDoc.Annot(id="ov_cr", kind=:cross, page=1, rect=PDFDoc.Rect(445, 285, 22, 22), color="#c62828"),
        PDFDoc.Annot(id="ov_dt", kind=:dot, page=1, rect=PDFDoc.Rect(480, 285, 18, 18), color="#000000"),
        PDFDoc.Annot(id="ov_rd", kind=:redact, page=1, rect=PDFDoc.Rect(510, 285, 60, 20), color="#000000"),
      ]

      ov_doc.redactions = PDFDoc.Redaction[
        PDFDoc.Redaction(id="pend_red", page=1, rect=PDFDoc.Rect(40, 210, 140, 24),
                         color="#000000", label="REDACTED"),
      ]
      ov_doc.text_edits = PDFDoc.TextEdit[
        PDFDoc.TextEdit(id="pend_te", page=1, rect=PDFDoc.Rect(220, 210, 160, 22),
                        original="Old", replacement="Edited Live", font_size=13.0, color="#111111"),
      ]

      hits = PDFDoc.SearchHit[
        PDFDoc.SearchHit(page=1, quads=[PDFDoc.Rect(40, 150, 80, 18)], snippet="hit 1"),
        PDFDoc.SearchHit(page=1, quads=[PDFDoc.Rect(140, 150, 80, 18)], snippet="hit 2"),
      ]
      sel_quads = PDFDoc.Rect[PDFDoc.Rect(240, 150, 90, 18)]

      ov_cache = PDFRender.TileCache()
      W, H, pix = PDFRender.render_page_offscreen(
        ov_doc, 1;
        scale=1.0, dpr=1.0, cache=ov_cache,
        show_form_tint=true,
        active_field_id="f_active",
        selected_annot_id="ov_rc",
        search_hits=hits,
        active_hit=2,
        selection_quads=sel_quads,
        draft_stroke=[(40.0, 90.0), (80.0, 110.0), (120.0, 90.0)],
        draft_rect=PDFDoc.Rect(150, 85, 70, 30),
        draft_line=(250.0, 90.0, 330.0, 110.0),
        draft_kind=:arrow
      )
      @test W == 612 && H == 792
      @test haskey(ov_cache.loaded_images, abspath(red_png))

      pinfo = ov_doc.pages[1]
      vrect(r) = PDFDoc.pdf_rect_to_view(pinfo, r)

      # Checkbox (checked): non-white pixels inside box (checkmark + border)
      chk_v = vrect(PDFDoc.Rect(40, 480, 20, 20))
      @test rect_nonwhite_count(W, H, pix, chk_v.x, chk_v.y, chk_v.w, chk_v.h; thresh=180) >= 15

      # Radio (checked): dark dot right at center
      rad_v = vrect(PDFDoc.Rect(80, 480, 20, 20))
      rr_c, rg_c, rb_c = sample_rgb(W, H, pix, rad_v.x + rad_v.w / 2, rad_v.y + rad_v.h / 2)
      @test rr_c < 80 && rg_c < 80 && rb_c < 80

      # Highlight (yellowish): red & green bright, blue noticeably lower
      hl_v = vrect(PDFDoc.Rect(40, 420, 120, 20))
      hr, hg, hb = sample_rgb(W, H, pix, hl_v.x + hl_v.w / 2, hl_v.y + hl_v.h / 2)
      @test hr > 230 && hg > 220 && hb < 210

      # Ink stroke (greenish): non-white pixels along stroke path
      ink_v = vrect(PDFDoc.Rect(90, 355, 80, 35))
      @test rect_nonwhite_count(W, H, pix, ink_v.x, ink_v.y, ink_v.w, ink_v.h; thresh=200) >= 30

      # Stamp ("APPROVED" green badge): non-white pixels inside stamp
      st_v = vrect(PDFDoc.Rect(40, 280, 130, 40))
      @test rect_nonwhite_count(W, H, pix, st_v.x, st_v.y, st_v.w, st_v.h; thresh=235) >= 200

      # Image annotation (solid red 1x1 PNG stretched to 36x36): red center pixel
      im_v = vrect(PDFDoc.Rect(310, 280, 36, 36))
      ir, ig, ib = sample_rgb(W, H, pix, im_v.x + im_v.w / 2, im_v.y + im_v.h / 2)
      @test ir > 200 && ig < 40 && ib < 40

      # Pending Redaction box: dark / reddish pixels inside rect
      red_v = vrect(PDFDoc.Rect(40, 210, 140, 24))
      @test rect_nonwhite_count(W, H, pix, red_v.x, red_v.y, red_v.w, red_v.h; thresh=200) >= 1000

      # Pending Text Edit: non-white replacement text glyphs drawn inside rect
      te_v = vrect(PDFDoc.Rect(220, 210, 160, 22))
      @test rect_nonwhite_count(W, H, pix, te_v.x, te_v.y, te_v.w, te_v.h; thresh=180) >= 25

      # Active search hit (amber/orange): red high, green medium, blue lower
      ah_v = vrect(PDFDoc.Rect(140, 150, 80, 18))
      ar, ag, ab = sample_rgb(W, H, pix, ah_v.x + ah_v.w / 2, ah_v.y + ah_v.h / 2)
      @test ar > 220 && ab < 180

      # Selection quad (macOS blue): blue > red
      sq_v = vrect(PDFDoc.Rect(240, 150, 90, 18))
      sr, sg, sb = sample_rgb(W, H, pix, sq_v.x + sq_v.w / 2, sq_v.y + sq_v.h / 2)
      @test sb > sr + 20

      # Selected annotation resize handle (:nw corner of ov_rc): the frame sits outside the
      # object, so the handle's centre is off the object's corner and covers none of it
      rc_v = vrect(PDFDoc.Rect(380, 355, 60, 35))
      fx, fy, fw, fh = PDFRender.selection_frame((rc_v.x, rc_v.y, rc_v.w, rc_v.h))
      @test fx < rc_v.x - PDFRender.HANDLE_HALF && fy < rc_v.y - PDFRender.HANDLE_HALF
      @test fx + fw > rc_v.x + rc_v.w + PDFRender.HANDLE_HALF
      # Handle center at (fx, fy) is white interior, and its left edge (fx - 3.5, fy) is blue
      # stroke. The pixel left of x = fx - 3.5 is the one the 1.25px stroke covers.
      hc_r, hc_g, hc_b = sample_rgb(W, H, pix, fx, fy)
      @test hc_r > 230 && hc_g > 230 && hc_b > 230
      hb_r, hb_g, hb_b = sample_rgb(W, H, pix, floor(fx - PDFRender.HANDLE_HALF), fy)
      @test hb_b > hb_r + 40

      # Clean up cache & confirm zero lingering entries
      PDFRender.clear_cache!(ov_cache)
      @test isempty(ov_cache.tiles)
      @test isempty(ov_cache.thumbs)
      @test isempty(ov_cache.loaded_images)

      # 6. Pixel-exact verification of in-memory delta rotation (0/90/180/270) & crop_box
      #    using a known text span on form_path ("Ladder Application Form")
      _, f_spans = Bridge.page_text(form_path, 1)
      hdr_span = only(filter(s -> occursin("Ladder Application Form", s.text), f_spans))
      rot_cache = PDFRender.TileCache()
      for rot_deg in (0, 90, 180, 270)
        rd = Bridge.inspect(form_path)
        rd.pages[1].rotation = rot_deg
        rw, rh, rpix = PDFRender.render_page_offscreen(rd, 1; scale=1.0, dpr=1.0, cache=rot_cache, show_form_tint=false)
        expected_w, expected_h = PDFDoc.display_size(rd.pages[1])
        @test rw == round(Int, expected_w) && rh == round(Int, expected_h)
        hv = PDFDoc.pdf_rect_to_view(rd.pages[1], hdr_span.rect)
        # Dark text glyphs must land inside the exact transformed span rect
        @test rect_nonwhite_count(rw, rh, rpix, hv.x - 2, hv.y - 2, hv.w + 4, hv.h + 4; thresh=180) >= 80
      end
      # In-memory crop_box centered around hdr_span
      cd = Bridge.inspect(form_path)
      cd.pages[1].crop_box = PDFDoc.Rect(
        max(0.0, hdr_span.rect.x - 20.0),
        max(0.0, hdr_span.rect.y - 20.0),
        hdr_span.rect.w + 40.0,
        hdr_span.rect.h + 40.0
      )
      cw_h, ch_h, cpix_h = PDFRender.render_page_offscreen(cd, 1; scale=1.0, dpr=1.0, cache=rot_cache, show_form_tint=false)
      hv_c = PDFDoc.pdf_rect_to_view(cd.pages[1], hdr_span.rect)
      @test rect_nonwhite_count(cw_h, ch_h, cpix_h, hv_c.x - 2, hv_c.y - 2, hv_c.w + 4, hv_c.h + 4; thresh=180) >= 80

      # Verify active_field_id suppresses Skia text draw for the active field (so inline editor takes over)
      af_v = vrect(PDFDoc.Rect(200, 520, 100, 22))
      # Active field has only light translucent blue tint (no dark text pixels < 120)
      @test rect_nonwhite_count(W, H, pix, af_v.x + 3, af_v.y + 3, af_v.w - 6, af_v.h - 6; thresh=120) == 0

      # Verify offscreen clip culling and fast_preview mode in draw_page_base!
      surf_info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(200), Int32(200)))
      GC.@preserve surf_info begin
        s = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(surf_info), C_NULL)
        try
          cctx = Skia.sk_surface_get_canvas(s)
          # Completely outside clip_rect or zero-sized clip_rect -> culled (returns false)
          @test PDFRender.draw_page_base!(cctx, rot_cache, form_doc, 1, 1000.0, 1000.0, 1.0, 1.0, (0.0, 0.0, 200.0, 200.0)) == false
          @test PDFRender.draw_page_base!(cctx, rot_cache, form_doc, 1, 0.0, 0.0, 1.0, 1.0, (0.0, 0.0, 0.0, 200.0)) == false
          # Visible with fast_preview=true -> draws and returns true
          @test PDFRender.draw_page_base!(cctx, rot_cache, form_doc, 1, 0.0, 0.0, 0.3, 1.0, (0.0, 0.0, 200.0, 200.0); fast_preview=true) == true
        finally
          Skia.sk_surface_unref(s)
        end
      end

      PDFRender.invalidate_cache!(rot_cache)
      @test isempty(rot_cache.tiles) && isempty(rot_cache.thumbs)

      # 7. Rotated-page (90°) :underline & :strikeout follow PDF baseline/midline vertically
      rot_mk_doc = PDFDoc.Document(
        pages=[PDFDoc.PageInfo(index=1, source_index=0, width=612.0, height=792.0, rotation=90, blank=true)],
        annotations=[
          PDFDoc.Annot(id="r_ul", kind=:underline, page=1, rect=PDFDoc.Rect(100, 300, 120, 20),
                       quads=[PDFDoc.Rect(100, 300, 120, 20)], color="#1565c0"),
          PDFDoc.Annot(id="r_so", kind=:strikeout, page=1, rect=PDFDoc.Rect(100, 400, 120, 20),
                       quads=[PDFDoc.Rect(100, 400, 120, 20)], color="#d32f2f"),
          PDFDoc.Annot(id="h_arr", kind=:arrow, page=1, rect=PDFDoc.Rect(),
                       line_points=(100.0, 500.0, 220.0, 500.0), color="#000000", stroke_width=2.0),
        ]
      )
      rmw, rmh, rmpix = PDFRender.render_page_offscreen(
        rot_mk_doc, 1; scale=1.0, dpr=1.0, selected_annot_id="h_arr"
      )
      @test rmw == 792 && rmh == 612
      # Underline at rot=90: PDF baseline y ≈ 300.75, x ∈ [100, 220] -> view x ≈ 301, y ∈ [100, 220]
      ul_r, ul_g, ul_b = sample_rgb(rmw, rmh, rmpix, 301, 160)
      @test ul_b > ul_r + 60
      # Opposite side of quad (view x = 318, y = 160) must remain white
      ul_wr, ul_wg, ul_wb = sample_rgb(rmw, rmh, rmpix, 318, 160)
      @test ul_wr > 245 && ul_wg > 245 && ul_wb > 245
      # Strikeout at rot=90: PDF midline y = 410, x ∈ [100, 220] -> view x = 410, y ∈ [100, 220]
      so_r, so_g, so_b = sample_rgb(rmw, rmh, rmpix, 410, 160)
      @test so_r > so_b + 60
      so_wr, so_wg, so_wb = sample_rgb(rmw, rmh, rmpix, 403, 160)
      @test so_wr > 245 && so_wg > 245 && so_wb > 245
      # Axis-aligned :arrow selection handles (padded bounds around view x=500, y ∈ [100, 220]):
      # Blue selection box/handle pixels appear around the padded top-left corner (498, 100)
      @test rect_nonwhite_count(rmw, rmh, rmpix, 492, 94, 14, 14; thresh=230) >= 10

      # 8. dirty_field_ids opaque masking prevents AcroForm ghosting before save
      filled_disk = joinpath(dir, "acro_filled_disk.pdf")
      fd_save = Bridge.inspect(form_path)
      for f in fd_save.fields
        if f.name == "full_name"
          f.value = "OLD ON DISK VALUE"
        elseif f.name == "agree"
          f.checked = true
        end
      end
      Bridge.save_pdf(form_path, filled_disk, fd_save)
      fd_live = Bridge.inspect(filled_disk)
      fn_field = only(filter(f -> f.name == "full_name", fd_live.fields))
      ag_field = only(filter(f -> f.name == "agree", fd_live.fields))
      # Clear/uncheck in memory without saving to disk
      fn_field.value = ""
      ag_field.checked = false
      mw, mh, mpix = PDFRender.render_page_offscreen(
        fd_live, 1; scale=1.0, dpr=1.0,
        show_form_tint=false,
        dirty_field_ids=Set([fn_field.id, ag_field.id])
      )
      fn_v = PDFDoc.pdf_rect_to_view(fd_live.pages[1], fn_field.rect)
      ag_v = PDFDoc.pdf_rect_to_view(fd_live.pages[1], ag_field.rect)
      # Inside both cleared/unchecked fields there must be ZERO dark ghost pixels from disk!
      @test rect_nonwhite_count(mw, mh, mpix, fn_v.x + 2, fn_v.y + 2, fn_v.w - 4, fn_v.h - 4; thresh=180) == 0
      @test rect_nonwhite_count(mw, mh, mpix, ag_v.x + 3, ag_v.y + 3, ag_v.w - 6, ag_v.h - 6; thresh=180) == 0

      # 9. Multi-tile (> 1024px) Retina rendering on pages/plan.pdf + invalidate_path!
      mt_cache = PDFRender.TileCache(max_tiles=32, max_thumbs=8)
      mtw, mth, mtpix = PDFRender.render_page_offscreen(plan_doc, 1; scale=1.0, dpr=2.0, cache=mt_cache)
      @test mtw > 1024 && mth > 1024
      @test length(mt_cache.tiles) >= 4
      @test rect_nonwhite_count(mtw, mth, mtpix, 0, 0, mtw, mth) > 500
      @test PDFRender.thumbnail_key(mt_cache, plan_doc, 1; wide=120) !== nothing
      # Also populate tiles & thumb for a second PDF (form_path)
      @test PDFRender.render_page_bitmap!(mt_cache, form_path, 1, 1.0, 0, 0, 64, 64) != C_NULL
      tk_form = PDFRender.thumbnail_key(mt_cache, form_doc, 1; wide=120)
      @test tk_form !== nothing
      # invalidate_path!(mt_cache, plan_path) must evict ONLY plan_path tiles & thumbs
      PDFRender.invalidate_path!(mt_cache, plan_path)
      @test all(k -> k[1] == abspath(form_path), keys(mt_cache.tiles))
      @test length(mt_cache.tiles) == 1
      @test all(k -> k[1] == abspath(form_path), keys(mt_cache.thumbs))
      @test has_image(tk_form)
      PDFRender.clear_cache!(mt_cache)

      # 10. loaded_images LRU eviction (max_images=2)
      png_a = joinpath(dir, "lru_a.png")
      png_b = joinpath(dir, "lru_b.png")
      png_c = joinpath(dir, "lru_c.png")
      for p in (png_a, png_b, png_c)
        cp(red_png, p; force=true)
      end
      img_doc = PDFDoc.Document(
        pages=[PDFDoc.PageInfo(index=1, source_index=0, width=300.0, height=200.0, blank=true)],
        annotations=[
          PDFDoc.Annot(id="ia", kind=:image, page=1, rect=PDFDoc.Rect(10, 10, 30, 30), image_path=png_a),
          PDFDoc.Annot(id="ib", kind=:image, page=1, rect=PDFDoc.Rect(60, 10, 30, 30), image_path=png_b),
          PDFDoc.Annot(id="ic", kind=:image, page=1, rect=PDFDoc.Rect(110, 10, 30, 30), image_path=png_c),
        ]
      )
      img_cache = PDFRender.TileCache(max_tiles=4, max_thumbs=4, max_images=2)
      PDFRender.render_page_offscreen(img_doc, 1; scale=1.0, dpr=1.0, cache=img_cache)
      @test length(img_cache.loaded_images) == 2
      @test !haskey(img_cache.loaded_images, abspath(png_a))
      @test haskey(img_cache.loaded_images, abspath(png_b))
      @test haskey(img_cache.loaded_images, abspath(png_c))
      PDFRender.clear_cache!(img_cache)
      @test isempty(img_cache.loaded_images)

      # 11. Non-zero MediaBox origin PDF renders without (bx, -by) shift
      nz_path = joinpath(dir, "nonzero_origin.pdf")
      let
        # MediaBox [100 50 400 350] => origin (100, 50), size 300x300.
        # Solid black rect at PDF (150, 100, 100, 100) sits centered at view (50..150, 150..250)?
        # Wait: in PDF coords y ∈ [100, 200] relative to origin y=50 is local ly ∈ [50, 150],
        # so view vy = 300 - ly ∈ [150, 250], vx = 150 - 100 = 50..150; center at (100, 200).
        stream = "0 0 0 rg 150 100 100 100 re f\n"
        objs = String[
          "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
          "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
          "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [100 50 400 350] /Contents 4 0 R >>\nendobj\n",
          "4 0 obj\n<< /Length $(ncodeunits(stream)) >>\nstream\n$(stream)endstream\nendobj\n",
        ]
        io = IOBuffer()
        write(io, "%PDF-1.4\n")
        offs = Int[]
        for o in objs
          push!(offs, position(io)); write(io, o)
        end
        xp = position(io)
        write(io, "xref\n0 $(length(objs) + 1)\n0000000000 65535 f \n")
        for off in offs
          write(io, lpad(string(off), 10, '0'), " 00000 n \n")
        end
        write(io, "trailer\n<< /Size $(length(objs) + 1) /Root 1 0 R >>\nstartxref\n$(xp)\n%%EOF\n")
        write(nz_path, take!(io))
      end
      nz_doc = Bridge.inspect(nz_path)
      @test nz_doc.pages[1].width ≈ 300.0 atol=1.0
      @test nz_doc.pages[1].height ≈ 300.0 atol=1.0
      nzw, nzh, nzpix = PDFRender.render_page_offscreen(nz_doc, 1; scale=1.0, dpr=1.0)
      @test nzw == 300 && nzh == 300
      # Black square is at view x ∈ [50, 150], y ∈ [150, 250] -> center (100, 200) must be black!
      nr, ng, nb = sample_rgb(nzw, nzh, nzpix, 100, 200)
      @test nr < 20 && ng < 20 && nb < 20
      # Top-right corner (250, 50) must be white (would be black/shifted if origin weren't handled)
      nwr, nwg, nwb = sample_rgb(nzw, nzh, nzpix, 250, 50)
      @test nwr > 245 && nwg > 245 && nwb > 245
    end
  end
end
