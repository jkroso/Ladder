# Tests for pdf/document.jl. Run them with `julia -O0 --project=. test/pdf_model_test.jl`.

@use Test: @test, @testset
@use "../pdf/document" => PDF

@testset "Rect geometry" begin
  r0 = PDF.Rect()
  @test r0 == PDF.Rect(0.0, 0.0, 0.0, 0.0)
  @test isempty(r0)

  r = PDF.Rect(1, 2.5, Int32(10), 20)
  @test r.x === 1.0 && r.y === 2.5 && r.w === 10.0 && r.h === 20.0
  @test !isempty(r)
  @test isempty(PDF.Rect(0, 0, 0, 10))
  @test isempty(PDF.Rect(0, 0, 10, 0))
  @test isempty(PDF.Rect(0, 0, -5, 10))

  # normalize_rect
  @test PDF.normalize_rect(PDF.Rect(10, 20, 30, 40)) == PDF.Rect(10, 20, 30, 40)
  @test PDF.normalize_rect(PDF.Rect(40, 20, -30, 40)) == PDF.Rect(10, 20, 30, 40)
  @test PDF.normalize_rect(PDF.Rect(10, 60, 30, -40)) == PDF.Rect(10, 20, 30, 40)
  @test PDF.normalize_rect(PDF.Rect(40, 60, -30, -40)) == PDF.Rect(10, 20, 30, 40)
  @test PDF.normalize_rect(40, 60, 10, 20) == PDF.Rect(10, 20, 30, 40)

  # contains_point
  box = PDF.Rect(10, 20, 100, 50)
  @test PDF.contains_point(box, 10, 20)
  @test PDF.contains_point(box, 110, 70)
  @test PDF.contains_point(box, 50, 45)
  @test PDF.contains_point(box, (50, 45))
  @test !PDF.contains_point(box, 9.9, 45)
  @test !PDF.contains_point(box, 110.1, 45)
  @test !PDF.contains_point(box, 50, 19.9)
  @test !PDF.contains_point(box, 50, 70.1)
  @test !PDF.contains_point(PDF.Rect(), 0, 0)

  # intersects
  a = PDF.Rect(0, 0, 10, 10)
  @test PDF.intersects(a, PDF.Rect(5, 5, 10, 10))
  @test PDF.intersects(a, PDF.Rect(2, 2, 4, 4))
  @test !PDF.intersects(a, PDF.Rect(10, 0, 10, 10))   # touching edge only
  @test !PDF.intersects(a, PDF.Rect(0, 10, 10, 10))   # touching edge only
  @test !PDF.intersects(a, PDF.Rect(20, 20, 5, 5))
  @test !PDF.intersects(a, PDF.Rect())
  @test !PDF.intersects(PDF.Rect(), a)

  # union_rect
  @test PDF.union_rect(PDF.Rect(0, 0, 10, 10), PDF.Rect(20, 30, 5, 10)) == PDF.Rect(0, 0, 25, 40)
  @test PDF.union_rect(PDF.Rect(), PDF.Rect(5, 6, 7, 8)) == PDF.Rect(5, 6, 7, 8)
  @test PDF.union_rect(PDF.Rect(5, 6, 7, 8), PDF.Rect()) == PDF.Rect(5, 6, 7, 8)
  @test isempty(PDF.union_rect(PDF.Rect(), PDF.Rect()))
  @test PDF.union_rect([PDF.Rect(10, 10, 5, 5), PDF.Rect(0, 20, 3, 10)]) == PDF.Rect(0, 10, 15, 20)

  # isapprox
  @test PDF.Rect(1.0, 2.0, 3.0, 4.0) ≈ PDF.Rect(1.0 + 1e-12, 2.0 - 1e-12, 3.0, 4.0)
  @test !(PDF.Rect(1.0, 2.0, 3.0, 4.0) ≈ PDF.Rect(1.1, 2.0, 3.0, 4.0))
end

@testset "Model structs and helpers" begin
  p = PDF.PageInfo()
  @test p.index == 1 && p.source_index == 1 && p.source_path == ""
  @test p.width == 612.0 && p.height == 792.0 && p.rotation == 0
  @test p.crop_box === nothing && p.blank == false

  f = PDF.FormField()
  @test f.id == "" && f.name == "" && f.label == "" && f.kind == :text
  @test f.page == 1 && f.rect == PDF.Rect() && f.value == "" && !f.checked
  @test f.on_state == "Yes" && isempty(f.options) && !f.multiline && !f.comb
  @test f.max_len == 0 && f.font_size == 0.0 && f.align == :left && !f.read_only && !f.synthetic

  a = PDF.Annot()
  @test a.id == "" && a.kind == :freetext && a.page == 1 && a.rect == PDF.Rect()
  @test isempty(a.quads) && a.text == "" && a.color == "#ffeb3b" && a.fill_color == ""
  @test a.stroke_width == 2.0 && a.opacity == 1.0 && a.font_name == "Helvetica"
  @test a.font_size == 12.0 && a.align == :left && isempty(a.strokes)
  @test a.line_points == (0.0, 0.0, 0.0, 0.0) && a.stamp_label == "" && a.image_path == ""
  @test a.author == "" && a.created == "" && a.modified == ""

  child = PDF.OutlineNode(title="Section 1.1", page=2)
  root = PDF.OutlineNode(title="Chapter 1", page=1, children=[child])
  @test root.title == "Chapter 1" && length(root.children) == 1 && root.children[1].page == 2

  span = PDF.TextSpan(page=1, rect=PDF.Rect(10, 20, 50, 12), text="Hello", font_name="Times", font_size=11.0, color="#111111")
  @test span.text == "Hello" && span.font_size == 11.0

  hit = PDF.SearchHit(page=2, quads=[PDF.Rect(1, 2, 30, 10)], snippet="...Hello...")
  @test hit.page == 2 && length(hit.quads) == 1

  te = PDF.TextEdit(id="t1", page=1, rect=PDF.Rect(10, 20, 50, 12), original="old", replacement="new", font_name="Helvetica", font_size=12.0, color="#000000")
  @test te.original == "old" && te.replacement == "new"

  red = PDF.Redaction(id="r1", page=1, rect=PDF.Rect(10, 20, 80, 14))
  @test red.color == "#000000" && red.label == ""

  doc = PDF.Document(path="/tmp/test.pdf", pages=[p])
  @test doc.path == "/tmp/test.pdf" && !doc.encrypted && !doc.locked && doc.next_id == 1
  @test PDF.fresh_id!(doc) == "a1"
  @test PDF.fresh_id!(doc) == "a2"
  @test PDF.fresh_id!(doc, "f") == "f3"
  # Collision avoidance if existing annotation already uses next ID
  push!(doc.annotations, PDF.Annot(id="a4"))
  @test PDF.fresh_id!(doc) == "a5"

  # normalize_rotation
  @test PDF.normalize_rotation(0) == 0
  @test PDF.normalize_rotation(90) == 90
  @test PDF.normalize_rotation(180) == 180
  @test PDF.normalize_rotation(270) == 270
  @test PDF.normalize_rotation(360) == 0
  @test PDF.normalize_rotation(450) == 90
  @test PDF.normalize_rotation(-90) == 270
  @test PDF.normalize_rotation(-180) == 180
  @test PDF.normalize_rotation(-270) == 90
  @test PDF.normalize_rotation(-360) == 0

  # effective_box and display_size
  @test PDF.effective_box(p) == PDF.Rect(0, 0, 612, 792)
  @test PDF.display_size(p) == (612.0, 792.0)
  @test PDF.display_size(PDF.PageInfo(width=612, height=792, rotation=90)) == (792.0, 612.0)
  @test PDF.display_size(PDF.PageInfo(width=612, height=792, rotation=180)) == (612.0, 792.0)
  @test PDF.display_size(PDF.PageInfo(width=612, height=792, rotation=270)) == (792.0, 612.0)
  @test PDF.display_size(PDF.PageInfo(width=612, height=792, rotation=-90)) == (792.0, 612.0)

  cropped = PDF.PageInfo(width=612, height=792, rotation=90, crop_box=PDF.Rect(50, 100, 400, 500))
  @test PDF.effective_box(cropped) == PDF.Rect(50, 100, 400, 500)
  @test PDF.display_size(cropped) == (500.0, 400.0)

  # deepcopy_doc
  push!(doc.fields, PDF.FormField(id="f1", name="first", value="Alice"))
  snap = PDF.deepcopy_doc(doc)
  snap.fields[1].value = "Bob"
  push!(snap.annotations, PDF.Annot(id="a99"))
  @test doc.fields[1].value == "Alice"
  @test length(doc.annotations) == 1
end

@testset "Coordinate transforms" begin
  w, h = 612.0, 792.0

  # Exact corner mapping for all 4 clockwise rotations (no crop)
  p0 = PDF.PageInfo(width=w, height=h, rotation=0)
  @test PDF.pdf_to_view(p0, 0, h) == (0.0, 0.0)        # PDF top-left -> view top-left
  @test PDF.pdf_to_view(p0, w, h) == (w, 0.0)          # PDF top-right -> view top-right
  @test PDF.pdf_to_view(p0, 0, 0) == (0.0, h)          # PDF bottom-left -> view bottom-left
  @test PDF.pdf_to_view(p0, w, 0) == (w, h)            # PDF bottom-right -> view bottom-right

  p90 = PDF.PageInfo(width=w, height=h, rotation=90)
  @test PDF.pdf_to_view(p90, 0, 0) == (0.0, 0.0)       # old BL -> new TL
  @test PDF.pdf_to_view(p90, 0, h) == (h, 0.0)         # old TL -> new TR
  @test PDF.pdf_to_view(p90, w, 0) == (0.0, w)         # old BR -> new BL
  @test PDF.pdf_to_view(p90, w, h) == (h, w)           # old TR -> new BR

  p180 = PDF.PageInfo(width=w, height=h, rotation=180)
  @test PDF.pdf_to_view(p180, w, 0) == (0.0, 0.0)      # old BR -> new TL
  @test PDF.pdf_to_view(p180, 0, 0) == (w, 0.0)        # old BL -> new TR
  @test PDF.pdf_to_view(p180, w, h) == (0.0, h)        # old TR -> new BL
  @test PDF.pdf_to_view(p180, 0, h) == (w, h)          # old TL -> new BR

  p270 = PDF.PageInfo(width=w, height=h, rotation=270)
  @test PDF.pdf_to_view(p270, w, h) == (0.0, 0.0)      # old TR -> new TL
  @test PDF.pdf_to_view(p270, w, 0) == (h, 0.0)        # old BR -> new TR
  @test PDF.pdf_to_view(p270, 0, h) == (0.0, w)        # old TL -> new BL
  @test PDF.pdf_to_view(p270, 0, 0) == (h, w)          # old BL -> new BR

  # Round-trip points and rects across all rotations and crop boxes
  crops = [nothing, PDF.Rect(50, 100, 400, 500), PDF.Rect(12.5, 33.25, 300.5, 620.75)]
  test_pts = [(0.0, 0.0), (123.4, 567.8), (612.0, 792.0), (50.0, 100.0), (275.25, 412.75)]
  test_rects = [PDF.Rect(10, 20, 100, 50), PDF.Rect(72, 700, 200, 24), PDF.Rect(55.5, 110.25, 80.5, 30.75)]

  for crop in crops, rot in (0, 90, 180, 270, -90, 450)
    page = PDF.PageInfo(width=w, height=h, rotation=rot, crop_box=crop)
    nrot = PDF.normalize_rotation(rot)
    for (x, y) in test_pts
      vx, vy = PDF.pdf_to_view(page, x, y)
      rx, ry = PDF.view_to_pdf(page, vx, vy)
      @test rx ≈ x atol=1e-9
      @test ry ≈ y atol=1e-9
      vx2, vy2 = PDF.pdf_to_view(page, rx, ry)
      @test vx2 ≈ vx atol=1e-9
      @test vy2 ≈ vy atol=1e-9
    end
    for r in test_rects
      vr = PDF.pdf_rect_to_view(page, r)
      @test vr.w >= 0 && vr.h >= 0
      if nrot == 90 || nrot == 270
        @test vr.w ≈ r.h atol=1e-9
        @test vr.h ≈ r.w atol=1e-9
      else
        @test vr.w ≈ r.w atol=1e-9
        @test vr.h ≈ r.h atol=1e-9
      end
      rr = PDF.view_rect_to_pdf(page, vr)
      @test rr ≈ r atol=1e-9
    end
  end

  # Verify crop box origin shifts correctly
  pc = PDF.PageInfo(width=612, height=792, rotation=0, crop_box=PDF.Rect(50, 100, 400, 500))
  @test PDF.pdf_to_view(pc, 50, 600) == (0.0, 0.0)     # top-left of crop box
  @test PDF.pdf_to_view(pc, 450, 100) == (400.0, 500.0) # bottom-right of crop box
end

@testset "Reading-order field sorting" begin
  p1 = PDF.PageInfo(index=1, width=612, height=792, rotation=0)
  p2 = PDF.PageInfo(index=2, width=612, height=792, rotation=0)
  pages = [p1, p2]

  # Helper: construct a field from view-space (top-left) coords for easy reading
  vf(name, page, vx, vy; read_only=false) = begin
    pi = pages[page]
    r = PDF.view_rect_to_pdf(pi, PDF.Rect(vx, vy, 100, 20))
    PDF.FormField(id=name, name=name, page=page, rect=r, read_only=read_only)
  end

  # Shuffled across pages and slightly misaligned within rows
  fields = [
    vf("p2_top", 2, 50, 100),
    vf("row1_right", 1, 300, 104),     # 4pt below row1_left, 6pt below row1_mid -> same row
    vf("row2_left", 1, 50, 140),
    vf("row1_mid", 1, 180, 98),
    vf("row1_left", 1, 50, 100),
    vf("row2_ro", 1, 200, 142; read_only=true),
    vf("p2_bottom", 2, 50, 200),
  ]

  ordered = PDF.sorted_fields(fields, pages; band_tol=10.0)
  @test [f.name for f in ordered] == [
    "row1_left", "row1_mid", "row1_right",
    "row2_left", "row2_ro",
    "p2_top", "p2_bottom",
  ]

  # Exclude read-only
  editable = PDF.sorted_fields(fields, pages; band_tol=10.0, include_readonly=false)
  @test [f.name for f in editable] == [
    "row1_left", "row1_mid", "row1_right",
    "row2_left",
    "p2_top", "p2_bottom",
  ]

  # Tighter band_tol splits row1_mid (y=98) from row1_right (y=104)
  tight = PDF.sorted_fields([vf("a", 1, 300, 104), vf("b", 1, 180, 98)], pages; band_tol=2.0)
  @test [f.name for f in tight] == ["b", "a"]

  # Rotated page (90° CW): view top-left is PDF bottom-left
  prot = PDF.PageInfo(index=1, width=612, height=792, rotation=90)
  f_top_left = PDF.FormField(id="tl", name="tl", page=1, rect=PDF.view_rect_to_pdf(prot, PDF.Rect(50, 40, 80, 20)))
  f_top_right = PDF.FormField(id="tr", name="tr", page=1, rect=PDF.view_rect_to_pdf(prot, PDF.Rect(250, 42, 80, 20)))
  f_bottom = PDF.FormField(id="bot", name="bot", page=1, rect=PDF.view_rect_to_pdf(prot, PDF.Rect(50, 120, 80, 20)))
  rot_ordered = PDF.sorted_fields([f_bottom, f_top_right, f_top_left], [prot])
  @test [f.name for f in rot_ordered] == ["tl", "tr", "bot"]

  # Graceful fallback when pages list is shorter than field page number
  orphan = [PDF.FormField(id="o1", name="o1", page=3, rect=PDF.Rect(50, 100, 80, 20))]
  @test [f.name for f in PDF.sorted_fields(orphan, PDF.PageInfo[])] == ["o1"]
end

@testset "Structured :text format and parsing" begin
  p1 = PDF.PageInfo(index=1, width=612, height=792)
  p2 = PDF.PageInfo(index=2, width=612, height=792)

  # Build a rich document
  doc = PDF.Document(
    path="/docs/application.pdf",
    title="Rental Application",
    pages=[p1, p2],
    fields=[
      PDF.FormField(id="f1", name="full_name", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 50, 200, 20)), value="Jane Doe"),
      PDF.FormField(id="f2", name="address", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 80, 200, 20)), value="123 Main St, Apt #4B"),
      PDF.FormField(id="f3", name="empty_field", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 110, 200, 20)), value=""),
      PDF.FormField(id="f4", name="notes", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 140, 300, 60)), multiline=true,
        value="Line 1\n\n# Important: check lease\nLine 4"),
      PDF.FormField(id="f5", name="agree", kind=:checkbox, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 220, 16, 16)), checked=true),
      PDF.FormField(id="f6", name="newsletter", kind=:checkbox, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 250, 16, 16)), checked=false),
      # Radio group with 3 siblings (should appear ONCE in formatted text)
      PDF.FormField(id="r1", name="plan", kind=:radio, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 280, 16, 16)), on_state="Basic", checked=false),
      PDF.FormField(id="r2", name="plan", kind=:radio, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(150, 280, 16, 16)), on_state="Pro", checked=true),
      PDF.FormField(id="r3", name="plan", kind=:radio, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(250, 280, 16, 16)), on_state="Enterprise", checked=false),
      # Unselected radio group
      PDF.FormField(id="r4", name="contact", kind=:radio, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 310, 16, 16)), on_state="Email", checked=false),
      PDF.FormField(id="r5", name="contact", kind=:radio, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(150, 310, 16, 16)), on_state="Phone", checked=false),
      # Choice field
      PDF.FormField(id="c1", name="country", kind=:choice, page=2,
        rect=PDF.view_rect_to_pdf(p2, PDF.Rect(50, 50, 150, 20)),
        value="Australia", options=["Australia", "Canada", "New Zealand"]),
    ],
    annotations=[
      PDF.Annot(id="a1", kind=:highlight, page=1, text="key clause"),
      PDF.Annot(id="a2", kind=:stamp, page=2, stamp_label="APPROVED"),
    ],
    page_texts=[
      "Application Form\nDate: 2026-01-01\nPlease fill out all fields.",
      "Terms and Conditions\nSignature required below.",
    ],
  )

  txt = PDF.format_structured_text(doc)
  @test occursin("# application.pdf", txt)
  @test occursin("Pages: 2", txt)
  @test occursin("## Form Fields", txt)
  @test occursin("## Annotations", txt)
  @test occursin("## Page 1", txt)
  @test occursin("## Page 2", txt)
  @test occursin("key clause", txt)
  @test occursin("APPROVED", txt)
  @test occursin("# options: Basic | Pro | Enterprise", txt)
  @test occursin("# options: Australia | Canada | New Zealand", txt)

  # Radio group `plan` must appear only once as a field line
  plan_lines = [l for l in split(txt, '\n') if startswith(l, "plan:")]
  @test length(plan_lines) == 1
  @test plan_lines[1] == "plan: Pro"

  # Lossless round-trip via parse_structured_updates
  parsed = PDF.parse_structured_updates(txt)
  @test parsed["full_name"] == "Jane Doe"
  @test parsed["address"] == "123 Main St, Apt #4B"
  @test parsed["empty_field"] == ""
  @test parsed["notes"] == "Line 1\n\n# Important: check lease\nLine 4"
  @test parsed["agree"] == "true"
  @test parsed["newsletter"] == "false"
  @test parsed["plan"] == "Pro"
  @test parsed["contact"] == ""
  @test parsed["country"] == "Australia"
  # Page text `Date: 2026-01-01` must NOT leak into form field updates
  @test !haskey(parsed, "Date")

  # Simulate user edits in :text view (including CRLF, blank line with trimmed spaces, tab indent)
  edited = """
  # application.pdf
  # Pages: 2

  ## Form Fields
  # A comment to ignore
  full_name: John Smith
  notes:
    First line

  \tThird line after blank
  agree: false
  # options: Basic | Pro | Enterprise
  plan: Enterprise
  time: 10:30 AM

  ## Page 1
  ignored_key: ignored_value
  """
  edited_crlf = replace(edited, "\n" => "\r\n")
  updates = PDF.parse_structured_updates(edited_crlf)
  @test updates["full_name"] == "John Smith"
  @test updates["notes"] == "First line\n\nThird line after blank"
  @test updates["agree"] == "false"
  @test updates["plan"] == "Enterprise"
  @test updates["time"] == "10:30 AM"
  @test !haskey(updates, "ignored_key")

  # Document with no fields and no annotations omits those sections
  bare = PDF.Document(path="", title="Notes", pages=[p1], page_texts=["Just text."])
  bare_txt = PDF.format_structured_text(bare)
  @test occursin("# Notes", bare_txt)
  @test !occursin("## Form Fields", bare_txt)
  @test !occursin("## Annotations", bare_txt)
  @test occursin("## Page 1", bare_txt)
  @test isempty(PDF.parse_structured_updates(bare_txt))

  # Unicode field names/values and leading/trailing newline multiline values
  edge_doc = PDF.Document(
    path="/tmp/unicode.pdf",
    pages=[p1],
    fields=[
      PDF.FormField(id="u1", name="prénom", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 50, 100, 20)), value="José — 日本語"),
      PDF.FormField(id="u2", name="lead_nl", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 90, 100, 20)), value="\nSecond line"),
      PDF.FormField(id="u3", name="trail_nl", kind=:text, page=1,
        rect=PDF.view_rect_to_pdf(p1, PDF.Rect(50, 130, 100, 20)), value="First line\n"),
    ],
  )
  edge_parsed = PDF.parse_structured_updates(PDF.format_structured_text(edge_doc))
  @test edge_parsed["prénom"] == "José — 日本語"
  @test edge_parsed["lead_nl"] == "\nSecond line"
  @test edge_parsed["trail_nl"] == "First line\n"
end
