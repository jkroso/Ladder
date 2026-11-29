# Tests for pdf/bridge.swift and pdf/bridge.jl.
# Run with: `julia -O0 --project=. test/pdf_bridge_test.jl`

@use Test: @test, @testset, @test_throws
@use "../pdf/document" => PDFDoc
@use "../pdf/bridge" => Bridge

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

      # Add synthetic flat-form fields (text + checkbox) to verify materialization
      push!(doc.fields, PDFDoc.FormField(
        id="syn_txt", name="flat_city", kind=:text, page=3,
        rect=PDFDoc.Rect(72, 700, 180, 22), value="Melbourne", synthetic=true
      ))
      push!(doc.fields, PDFDoc.FormField(
        id="syn_chk", name="flat_ok", kind=:checkbox, page=3,
        rect=PDFDoc.Rect(72, 660, 16, 16), checked=true, synthetic=true
      ))

      # Add comprehensive annotations on page 2 (the form page) and page 1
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

      # Verify ALL 16 explicit annotations + 2 materialized synthetic flat-form annotations round-tripped cleanly
      @test length(reloaded.annotations) == 18
      by_id = Dict(a.id => a for a in reloaded.annotations)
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
      @test by_id["a_ck"].kind == :check && by_id["a_ck"].page == 1
      @test by_id["a_cr"].kind == :cross && by_id["a_cr"].page == 1
      @test by_id["a_dt"].kind == :dot && by_id["a_dt"].page == 1
      @test by_id["a_rd"].kind == :redact && by_id["a_rd"].page == 1
      @test by_id["syn_txt"].kind == :freetext && by_id["syn_txt"].text == "Melbourne" && by_id["syn_txt"].page == 3
      @test by_id["syn_chk"].kind == :check && by_id["syn_chk"].page == 3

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
    end

    @testset "ocr_pdf on scanned fixture" begin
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
    end

    @testset "password encryption and unlock_pdf" begin
      doc = Bridge.inspect(form_path)
      enc_path = joinpath(dir, "encrypted.pdf")
      Bridge.save_pdf(form_path, enc_path, doc; user_password="secret", owner_password="owner")
      @test isfile(enc_path)

      locked_doc = Bridge.inspect(enc_path)
      @test locked_doc.encrypted == true
      @test locked_doc.locked == true
      @test isempty(locked_doc.pages)

      unlocked_inspect = Bridge.inspect(enc_path; password="secret")
      @test unlocked_inspect.encrypted == true
      @test unlocked_inspect.locked == false
      @test length(unlocked_inspect.pages) == 2
      @test occursin("Ladder Application Form", unlocked_inspect.page_texts[1])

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
  end
end
