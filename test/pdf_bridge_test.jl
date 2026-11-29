# Tests for pdf/bridge.swift and pdf/bridge.jl.
# Run with: `julia -O0 --project=. test/pdf_bridge_test.jl`

@use Test: @test, @testset, @test_throws
@use Dates: Date
@use "../pdf/document" => PDFDoc
@use "../pdf/commands" => PDFCmd
@use "../pdf/bridge" => Bridge
@use "../pdf/content_edit" => ContentEdit
@use "../pdf/forms" => PDFForms
@use "../files/pictures" => Pictures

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
        # Rotated page 1 was baked to landscape displayed dimensions (792 x 612)
        @test flat_doc.pages[1].width ≈ 792.0 atol=1.0
        @test flat_doc.pages[1].height ≈ 612.0 atol=1.0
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
          if use_mt
            # MuPDF keeps /Rotate 90 and unrotated PDF coordinates matching rot_inv / rot_pub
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
  end
end
