# Tests for pdf/document.jl, pdf/commands.jl, and pdf/forms.jl.
# Run them with `julia -O0 --project=. test/pdf_model_test.jl`.

@use Test: @test, @testset, @test_throws
@use Dates: Date, DateTime
@use "../blocks/signature" => Signatures
@use "../pdf/document" => PDF
@use "../pdf/commands" => PDFCmd
@use "../pdf/forms" => PDFForms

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


# ---------------------------------------------------------------------------
# Command Layer Tests (pdf/commands.jl)
# ---------------------------------------------------------------------------

function _sample_doc()
  p1 = PDF.PageInfo(index=1, source_index=1, width=612, height=792)
  p2 = PDF.PageInfo(index=2, source_index=2, width=612, height=792)
  p3 = PDF.PageInfo(index=3, source_index=3, width=612, height=792)
  PDF.Document(
    path="/tmp/sample.pdf",
    title="Sample",
    pages=[p1, p2, p3],
    fields=[
      PDF.FormField(id="f1", name="full_name", kind=:text, page=1, rect=PDF.Rect(50, 700, 200, 20), value="Alice"),
      PDF.FormField(id="f2", name="code", kind=:text, page=1, rect=PDF.Rect(50, 660, 100, 20), value="", max_len=5),
      PDF.FormField(id="f3", name="locked", kind=:text, page=1, rect=PDF.Rect(50, 620, 100, 20), value="fixed", read_only=true),
      PDF.FormField(id="f4", name="agree", kind=:checkbox, page=2, rect=PDF.Rect(50, 700, 16, 16), on_state="Agree", checked=false),
      PDF.FormField(id="r1", name="tier", kind=:radio, page=2, rect=PDF.Rect(50, 660, 16, 16), on_state="Basic", checked=true),
      PDF.FormField(id="r2", name="tier", kind=:radio, page=2, rect=PDF.Rect(120, 660, 16, 16), on_state="Pro", checked=false),
      PDF.FormField(id="r3", name="tier", kind=:radio, page=2, rect=PDF.Rect(190, 660, 16, 16), on_state="Max", checked=false),
      PDF.FormField(id="c1", name="country", kind=:choice, page=3, rect=PDF.Rect(50, 700, 150, 20), value="AU", options=["AU", "NZ", "CA"]),
      PDF.FormField(id="sf1", name="detected_date", kind=:text, page=3, rect=PDF.Rect(50, 650, 100, 20), value="2026-01-01", synthetic=true),
    ],
    annotations=[
      PDF.Annot(id="a1", kind=:freetext, page=1, rect=PDF.Rect(100, 500, 120, 30), text="Hello"),
      PDF.Annot(id="a2", kind=:note, page=2, rect=PDF.Rect(200, 400, 24, 24), text="Check this"),
      PDF.Annot(id="a3", kind=:stamp, page=3, rect=PDF.Rect(300, 300, 80, 30), stamp_label="DRAFT"),
    ],
    outline=[
      PDF.OutlineNode(title="Part 1", page=1, children=[
        PDF.OutlineNode(title="Sub 1.1", page=2),
        PDF.OutlineNode(title="Sub 1.2", page=3),
      ]),
      PDF.OutlineNode(title="Part 2", page=2),
      PDF.OutlineNode(title="Appendix", page=3),
    ],
    page_texts=["Page one text", "Page two text", "Page three text"],
    text_edits=[
      PDF.TextEdit(id="t1", page=1, rect=PDF.Rect(10, 10, 50, 12), original="foo", replacement="bar"),
      PDF.TextEdit(id="t2", page=3, rect=PDF.Rect(20, 20, 50, 12), original="baz", replacement="qux"),
    ],
    redactions=[
      PDF.Redaction(id="red1", page=2, rect=PDF.Rect(10, 20, 80, 14), label="PII"),
      PDF.Redaction(id="red2", page=3, rect=PDF.Rect(30, 40, 80, 14), label="SSN"),
    ],
  )
end

@testset "EditState undo/redo, versions, and batch!" begin
  s = PDFCmd.EditState(_sample_doc())
  @test !PDFCmd.edited(s)
  @test !PDFCmd.can_undo(s)
  @test !PDFCmd.can_redo(s)
  @test PDFCmd.undo_label(s) == ""
  @test PDFCmd.redo_label(s) == ""
  @test !PDFCmd.undo!(s)
  @test !PDFCmd.redo!(s)

  # Basic edit + mark_saved! + undo back to saved_version + redo
  @test PDFCmd.set_field!(s, "full_name", "Bob")
  @test s.doc.fields[1].value == "Bob"
  @test PDFCmd.edited(s)
  @test PDFCmd.can_undo(s)
  @test !PDFCmd.can_redo(s)
  @test !isempty(PDFCmd.undo_label(s))

  PDFCmd.mark_saved!(s)
  @test !PDFCmd.edited(s)
  saved_v = s.version

  @test PDFCmd.set_field!(s, "full_name", "Carol")
  @test PDFCmd.edited(s)
  @test s.version != saved_v

  # Undo back to saved_version -> edited(s) becomes false again!
  @test PDFCmd.undo!(s)
  @test s.doc.fields[1].value == "Bob"
  @test s.version == saved_v
  @test !PDFCmd.edited(s)
  @test PDFCmd.can_redo(s)
  @test !isempty(PDFCmd.redo_label(s))

  # Redo -> edited(s) is true again
  @test PDFCmd.redo!(s)
  @test s.doc.fields[1].value == "Carol"
  @test PDFCmd.edited(s)

  # Diverging history: save at Carol, undo to Bob, make new edit Dave -> saved_version unreachable!
  PDFCmd.mark_saved!(s)
  @test !PDFCmd.edited(s)
  @test PDFCmd.undo!(s) # back to Bob
  @test PDFCmd.edited(s)
  @test PDFCmd.set_field!(s, "full_name", "Dave")
  @test !PDFCmd.can_redo(s)
  @test PDFCmd.edited(s) # MUST stay true even though version advanced by 1 step!
  @test PDFCmd.undo!(s) # back to Bob
  @test PDFCmd.edited(s)
  @test PDFCmd.redo!(s) # forward to Dave
  @test s.doc.fields[1].value == "Dave"
  @test PDFCmd.edited(s)

  # Snapshot immutability across repeated undo/redo + edits
  @test PDFCmd.undo!(s) # Bob
  @test s.doc.fields[1].value == "Bob"
  @test PDFCmd.redo!(s) # Dave
  @test s.doc.fields[1].value == "Dave"
  @test PDFCmd.undo!(s) # Bob
  @test s.doc.fields[1].value == "Bob"

  # max_undo cap
  s_cap = PDFCmd.EditState(_sample_doc(); max_undo=3)
  for i in 1:6
    PDFCmd.set_field!(s_cap, "full_name", "Name $i")
  end
  @test length(s_cap.undo) == 3
  @test PDFCmd.undo!(s_cap) && s_cap.doc.fields[1].value == "Name 5"
  @test PDFCmd.undo!(s_cap) && s_cap.doc.fields[1].value == "Name 4"
  @test PDFCmd.undo!(s_cap) && s_cap.doc.fields[1].value == "Name 3"
  @test !PDFCmd.undo!(s_cap)

  # batch!: single UndoStep for multiple commands, nested batch!
  s_b = PDFCmd.EditState(_sample_doc())
  res = PDFCmd.batch!(s_b, "Fill Application") do
    PDFCmd.set_field!(s_b, "full_name", "Eve")
    PDFCmd.batch!(s_b, "Inner Step") do
      PDFCmd.set_field!(s_b, "agree", true)
      PDFCmd.set_field!(s_b, "tier", "Pro")
    end
    :done
  end
  @test res == :done
  @test length(s_b.undo) == 1
  @test PDFCmd.undo_label(s_b) == "Fill Application"
  @test s_b.doc.fields[1].value == "Eve"
  @test s_b.doc.fields[4].checked == true
  @test s_b.doc.fields[6].checked == true
  @test s_b.doc.fields[5].checked == false

  @test PDFCmd.undo!(s_b)
  @test s_b.doc.fields[1].value == "Alice"
  @test s_b.doc.fields[4].checked == false
  @test s_b.doc.fields[5].checked == true
  @test s_b.doc.fields[6].checked == false

  # No-op batch pushes no undo step (including cancelling A -> B -> A edits)
  s_noop = PDFCmd.EditState(_sample_doc())
  PDFCmd.batch!(s_noop, "Empty") do
    PDFCmd.set_field!(s_noop, "locked", "try")
  end
  @test !PDFCmd.can_undo(s_noop)
  @test !PDFCmd.edited(s_noop)

  PDFCmd.batch!(s_noop, "Cancelling") do
    PDFCmd.set_field!(s_noop, "full_name", "Temporary")
    PDFCmd.set_field!(s_noop, "full_name", "Alice")
  end
  @test !PDFCmd.can_undo(s_noop)
  @test !PDFCmd.edited(s_noop)

  # Exception rollback in outermost batch!
  s_err = PDFCmd.EditState(_sample_doc())
  @test_throws ErrorException PDFCmd.batch!(s_err, "Failing Batch") do
    PDFCmd.set_field!(s_err, "full_name", "Mutated")
    error("boom")
  end
  @test s_err.doc.fields[1].value == "Alice"
  @test s_err.batch_depth == 0
  @test s_err.batch_before === nothing
  @test !PDFCmd.can_undo(s_err)
  @test !PDFCmd.edited(s_err)

  # Caught exception rollback in nested batch!
  s_nest = PDFCmd.EditState(_sample_doc())
  PDFCmd.batch!(s_nest, "Outer Resilient") do
    PDFCmd.set_field!(s_nest, "full_name", "Kept")
    try
      PDFCmd.batch!(s_nest, "Inner Fails") do
        PDFCmd.set_field!(s_nest, "agree", true)
        error("inner boom")
      end
    catch
    end
  end
  @test s_nest.doc.fields[1].value == "Kept"
  @test s_nest.doc.fields[4].checked == false
  @test length(s_nest.undo) == 1
  @test PDFCmd.undo_label(s_nest) == "Outer Resilient"

  # Direct document mutation inside batch! is detected; undo!/redo! rejected inside batch!
  s_dir = PDFCmd.EditState(_sample_doc())
  PDFCmd.batch!(s_dir, "Rename") do
    s_dir.doc.title = "Renamed"
  end
  @test length(s_dir.undo) == 1 && s_dir.doc.title == "Renamed"
  @test PDFCmd.undo!(s_dir) && s_dir.doc.title == "Sample"
  @test_throws ErrorException PDFCmd.batch!(s_dir, "Bad") do
    PDFCmd.undo!(s_dir)
  end
end

@testset "Form commands" begin
  s = PDFCmd.EditState(_sample_doc())

  # set_field! by id, by name, by_id=true
  @test PDFCmd.set_field!(s, "f1", "Grace"; by_id=true)
  @test s.doc.fields[1].value == "Grace"
  @test_throws ArgumentError PDFCmd.set_field!(s, "full_name", "X"; by_id=true)
  @test_throws ArgumentError PDFCmd.set_field!(s, "nonexistent", "X")

  # No-op when value unchanged
  u_before = length(s.undo)
  @test !PDFCmd.set_field!(s, "full_name", "Grace")
  @test length(s.undo) == u_before

  # max_len: default preserves exact value; enforce_maxlen=true truncates
  @test PDFCmd.set_field!(s, "code", "12345678")
  @test s.doc.fields[2].value == "12345678"
  @test PDFCmd.set_field!(s, "code", "ABCDEFGH"; enforce_maxlen=true)
  @test s.doc.fields[2].value == "ABCDE"

  # read_only respected unless force=true
  @test !PDFCmd.set_field!(s, "locked", "hacked")
  @test s.doc.fields[3].value == "fixed"
  @test PDFCmd.set_field!(s, "locked", "override"; force=true)
  @test s.doc.fields[3].value == "override"

  # Checkbox: Bool and string variants + custom on_state case-insensitively
  @test PDFCmd.set_field!(s, "agree", true) && s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "false") && !s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "1") && s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "0") && !s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "YES") && s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "off") && !s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "on") && s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "") && !s.doc.fields[4].checked
  @test PDFCmd.set_field!(s, "agree", "agree") && s.doc.fields[4].checked # matches on_state="Agree"

  # Radio: Bool true unchecks siblings, Bool false unchecks target
  @test PDFCmd.set_field!(s, "r2", true)
  @test !s.doc.fields[5].checked && s.doc.fields[6].checked && !s.doc.fields[7].checked
  @test PDFCmd.set_field!(s, "r2", false)
  @test !s.doc.fields[5].checked && !s.doc.fields[6].checked && !s.doc.fields[7].checked

  # Radio: AbstractString by on_state, by id, empty string unchecks all, invalid throws
  @test PDFCmd.set_field!(s, "tier", "Max")
  @test !s.doc.fields[5].checked && !s.doc.fields[6].checked && s.doc.fields[7].checked
  @test s.doc.fields[5].value == "" && s.doc.fields[6].value == "" && s.doc.fields[7].value == "Max"
  @test PDFCmd.set_field!(s, "tier", "r1")
  @test s.doc.fields[5].checked && !s.doc.fields[6].checked && !s.doc.fields[7].checked
  @test s.doc.fields[5].value == "Basic" && s.doc.fields[6].value == "" && s.doc.fields[7].value == ""
  @test PDFCmd.set_field!(s, "tier", "")
  @test !s.doc.fields[5].checked && !s.doc.fields[6].checked && !s.doc.fields[7].checked
  @test s.doc.fields[5].value == "" && s.doc.fields[6].value == "" && s.doc.fields[7].value == ""
  # Verify format_structured_text has no stale radio value fallback after unchecking
  @test PDF.parse_structured_updates(PDF.format_structured_text(s.doc))["tier"] == ""
  @test_throws ArgumentError PDFCmd.set_field!(s, "tier", "NoSuchOption")

  # Radio: read-only checked sibling blocks checking another sibling (never two checked at once)
  s_ro_rad = PDFCmd.EditState(PDF.Document(
    pages=[PDF.PageInfo(index=1)],
    fields=[
      PDF.FormField(id="ro1", name="choice_ro", kind=:radio, page=1, on_state="A", checked=true, value="A", read_only=true),
      PDF.FormField(id="ro2", name="choice_ro", kind=:radio, page=1, on_state="B", checked=false, value="", read_only=false),
    ],
  ))
  @test !PDFCmd.set_field!(s_ro_rad, "ro2", true)
  @test s_ro_rad.doc.fields[1].checked && !s_ro_rad.doc.fields[2].checked
  @test !PDFCmd.set_field!(s_ro_rad, "choice_ro", "B")
  @test s_ro_rad.doc.fields[1].checked && !s_ro_rad.doc.fields[2].checked
  @test !PDFCmd.can_undo(s_ro_rad)
  @test PDFCmd.set_field!(s_ro_rad, "choice_ro", "B"; force=true)
  @test !s_ro_rad.doc.fields[1].checked && s_ro_rad.doc.fields[2].checked
  @test s_ro_rad.doc.fields[1].value == "" && s_ro_rad.doc.fields[2].value == "B"

  # Choice
  @test PDFCmd.set_field!(s, "country", "CA")
  @test s.doc.fields[8].value == "CA"

  # clear_form!: include_synthetic=false keeps synthetic fields and read-only fields
  s_cl = PDFCmd.EditState(_sample_doc())
  PDFCmd.set_field!(s_cl, "agree", true)
  u_before = length(s_cl.undo)
  cleared = PDFCmd.clear_form!(s_cl; include_synthetic=false)
  @test cleared > 0
  @test length(s_cl.undo) == u_before + 1
  @test s_cl.doc.fields[1].value == ""       # full_name cleared
  @test s_cl.doc.fields[3].value == "fixed"  # read_only preserved
  @test !s_cl.doc.fields[4].checked          # agree cleared
  @test !s_cl.doc.fields[5].checked          # tier r1 cleared
  @test s_cl.doc.fields[8].value == ""       # country cleared
  @test s_cl.doc.fields[9].value == "2026-01-01" # synthetic preserved
  @test PDFCmd.undo!(s_cl)
  @test s_cl.doc.fields[1].value == "Alice"
  @test s_cl.doc.fields[4].checked == true

  # clear_form! with include_synthetic=true clears synthetic too
  PDFCmd.clear_form!(s_cl; include_synthetic=true)
  @test s_cl.doc.fields[9].value == ""
  @test s_cl.doc.fields[3].value == "fixed"

  # apply_structured_updates! round-trip with format_structured_text + parse_structured_updates
  s_st = PDFCmd.EditState(_sample_doc())
  txt = PDF.format_structured_text(s_st.doc)
  # Unchanged text produces 0 undo steps
  PDFCmd.apply_structured_updates!(s_st, PDF.parse_structured_updates(txt))
  @test !PDFCmd.can_undo(s_st)

  edited_txt = replace(txt,
    "full_name: Alice" => "full_name: Ada Lovelace",
    "agree: false" => "agree: true",
    "tier: Basic" => "tier: Max",
    "country: AU" => "country: NZ",
  ) * "\n"
  updates = PDF.parse_structured_updates(edited_txt)
  updates["unknown_extra"] = "ignored"
  PDFCmd.apply_structured_updates!(s_st, updates)
  @test length(s_st.undo) == 1
  @test PDFCmd.undo_label(s_st) == "Apply Form Text Edits"
  @test s_st.doc.fields[1].value == "Ada Lovelace"
  @test s_st.doc.fields[4].checked == true
  @test !s_st.doc.fields[5].checked && s_st.doc.fields[7].checked
  @test s_st.doc.fields[8].value == "NZ"
  @test PDFCmd.undo!(s_st)
  @test s_st.doc.fields[1].value == "Alice"
  @test s_st.doc.fields[5].checked == true

  # set_synthetic_fields! (per-page and all-pages) without touching native fields
  s_syn = PDFCmd.EditState(_sample_doc())
  native_ids_before = [f.id for f in s_syn.doc.fields if !f.synthetic]
  PDFCmd.set_synthetic_fields!(s_syn, [
    PDF.FormField(name="p1_line", page=1, rect=PDF.Rect(50, 500, 100, 16)),
  ]; page=1)
  @test [f.id for f in s_syn.doc.fields if !f.synthetic] == native_ids_before
  @test any(f -> f.synthetic && f.name == "detected_date" && f.page == 3, s_syn.doc.fields)
  @test any(f -> f.synthetic && f.name == "p1_line" && f.page == 1 && !isempty(f.id), s_syn.doc.fields)

  # Replacing all pages drops page 1 & page 3 synthetic fields, keeps native
  PDFCmd.set_synthetic_fields!(s_syn, [
    PDF.FormField(name="all_new", page=2, rect=PDF.Rect(50, 400, 100, 16)),
  ])
  @test [f.id for f in s_syn.doc.fields if !f.synthetic] == native_ids_before
  syn_only = [f for f in s_syn.doc.fields if f.synthetic]
  @test length(syn_only) == 1 && syn_only[1].name == "all_new"
  @test_throws ArgumentError PDFCmd.set_synthetic_fields!(s_syn, PDF.FormField[]; page=99)
  @test_throws ArgumentError PDFCmd.set_synthetic_fields!(s_syn, [PDF.FormField(name="bad", page=99)])
  @test PDFCmd.undo!(s_syn)
  @test count(f -> f.synthetic, s_syn.doc.fields) == 2
end

@testset "Annotation commands" begin
  s = PDFCmd.EditState(_sample_doc())

  # add_annot! with auto ID and deep copy isolation
  orig = PDF.Annot(kind=:highlight, page=1, rect=PDF.Rect(10, 20, 100, 15),
    quads=[PDF.Rect(10, 20, 50, 15), PDF.Rect(60, 20, 50, 15)], text="important")
  added = PDFCmd.add_annot!(s, orig)
  @test !isempty(added.id)
  @test length(s.doc.annotations) == 4
  orig.text = "mutated externally"
  @test s.doc.annotations[end].text == "important"

  # Reject invalid page and duplicate ID
  @test_throws ArgumentError PDFCmd.add_annot!(s, PDF.Annot(page=0))
  @test_throws ArgumentError PDFCmd.add_annot!(s, PDF.Annot(page=99))
  @test_throws ArgumentError PDFCmd.add_annot!(s, PDF.Annot(id="a1", page=1))

  # update_annot!
  PDFCmd.update_annot!(s, added.id; text="updated", color="#00ff00", opacity=0.5, stroke_width=3)
  a_ref = s.doc.annotations[end]
  @test a_ref.text == "updated" && a_ref.color == "#00ff00" && a_ref.opacity == 0.5 && a_ref.stroke_width == 3.0
  @test_throws ArgumentError PDFCmd.update_annot!(s, "missing"; text="x")
  @test_throws ArgumentError PDFCmd.update_annot!(s, added.id; nonexistent_prop=123)

  # update_annot! pre-coerces all kwargs before mutating (no partial mutation in caught batch!)
  u_before_bad = length(s.undo)
  PDFCmd.batch!(s, "Catch Bad Update") do
    try
      PDFCmd.update_annot!(s, added.id; text="should_not_stick", line_points=(1.0, 2.0))
    catch
    end
  end
  @test a_ref.text == "updated"
  @test length(s.undo) == u_before_bad

  # move_annot!: translates rect, quads, strokes, line_points
  PDFCmd.move_annot!(s, added.id, 15, -5)
  @test a_ref.rect == PDF.Rect(25, 15, 100, 15)
  @test a_ref.quads == [PDF.Rect(25, 15, 50, 15), PDF.Rect(75, 15, 50, 15)]
  @test a_ref.line_points == (0.0, 0.0, 0.0, 0.0) # not polluted on non-line annot

  line = PDFCmd.add_annot!(s, PDF.Annot(kind=:arrow, page=1, rect=PDF.Rect(10, 10, 40, 20),
    line_points=(10.0, 10.0, 50.0, 30.0)))
  PDFCmd.move_annot!(s, line.id, 5, 10)
  @test line.rect == PDF.Rect(15, 20, 40, 20)
  @test line.line_points == (15.0, 20.0, 55.0, 40.0)

  # No-op move
  u_cnt = length(s.undo)
  PDFCmd.move_annot!(s, line.id, 0, 0)
  @test length(s.undo) == u_cnt
  @test_throws ArgumentError PDFCmd.move_annot!(s, "missing", 1, 1)

  # resize_annot!: scales strokes proportionally on :ink and :signature
  sig = PDFCmd.add_annot!(s, PDF.Annot(
    kind=:signature, page=1, rect=PDF.Rect(100, 100, 100, 50),
    strokes=[[(100.0, 100.0), (150.0, 125.0), (200.0, 150.0)]],
  ))
  PDFCmd.resize_annot!(s, sig.id, PDF.Rect(200, 300, 200, 100))
  @test sig.rect == PDF.Rect(200, 300, 200, 100)
  @test sig.strokes == [[(200.0, 300.0), (300.0, 350.0), (400.0, 400.0)]]

  # Move ink strokes too
  PDFCmd.move_annot!(s, sig.id, 10, -20)
  @test sig.strokes == [[(210.0, 280.0), (310.0, 330.0), (410.0, 380.0)]]

  # Undo move and resize
  @test PDFCmd.undo!(s)
  sig_now = only(filter(a -> a.id == sig.id, s.doc.annotations))
  @test sig_now.strokes == [[(200.0, 300.0), (300.0, 350.0), (400.0, 400.0)]]
  @test PDFCmd.undo!(s)
  sig_orig = only(filter(a -> a.id == sig.id, s.doc.annotations))
  @test sig_orig.rect == PDF.Rect(100, 100, 100, 50)
  @test sig_orig.strokes == [[(100.0, 100.0), (150.0, 125.0), (200.0, 150.0)]]

  # Degenerate vertical :ink stroke resizes cleanly without NaN
  vline = PDFCmd.add_annot!(s, PDF.Annot(
    kind=:ink, page=1, rect=PDF.Rect(50, 100, 0, 40),
    strokes=[[(50.0, 100.0), (50.0, 140.0)]],
  ))
  PDFCmd.resize_annot!(s, vline.id, PDF.Rect(20, 200, 10, 80))
  @test vline.rect == PDF.Rect(20, 200, 10, 80)
  @test vline.strokes == [[(25.0, 200.0), (25.0, 280.0)]]

  # delete_annot!
  @test !PDFCmd.delete_annot!(s, "missing")
  @test PDFCmd.delete_annot!(s, "a2")
  @test !any(a -> a.id == "a2", s.doc.annotations)
  @test PDFCmd.undo!(s)
  @test any(a -> a.id == "a2", s.doc.annotations)
end

@testset "Page commands and cross-document index remapping" begin
  # reorder_pages!: [3, 1, 2] means old 3 -> 1, old 1 -> 2, old 2 -> 3
  s = PDFCmd.EditState(_sample_doc())
  @test_throws ArgumentError PDFCmd.reorder_pages!(s, [1, 2])
  @test_throws ArgumentError PDFCmd.reorder_pages!(s, [1, 1, 2])
  @test_throws ArgumentError PDFCmd.reorder_pages!(s, [1, 2, 4])

  PDFCmd.reorder_pages!(s, [3, 1, 2])
  @test [p.index for p in s.doc.pages] == [1, 2, 3]
  @test [p.source_index for p in s.doc.pages] == [3, 1, 2]
  @test s.doc.page_texts == ["Page three text", "Page one text", "Page two text"]
  # Fields remapped: f1 (1->2), f4 (2->3), c1 (3->1)
  @test only(filter(f -> f.id == "f1", s.doc.fields)).page == 2
  @test only(filter(f -> f.id == "f4", s.doc.fields)).page == 3
  @test only(filter(f -> f.id == "c1", s.doc.fields)).page == 1
  # Annotations remapped: a1 (1->2), a2 (2->3), a3 (3->1)
  @test only(filter(a -> a.id == "a1", s.doc.annotations)).page == 2
  @test only(filter(a -> a.id == "a2", s.doc.annotations)).page == 3
  @test only(filter(a -> a.id == "a3", s.doc.annotations)).page == 1
  # Recursive outline remapped!
  @test s.doc.outline[1].page == 2
  @test s.doc.outline[1].children[1].page == 3
  @test s.doc.outline[1].children[2].page == 1
  @test s.doc.outline[2].page == 3
  @test s.doc.outline[3].page == 1
  # Text edits & redactions remapped!
  @test only(filter(t -> t.id == "t1", s.doc.text_edits)).page == 2
  @test only(filter(t -> t.id == "t2", s.doc.text_edits)).page == 1
  @test only(filter(r -> r.id == "red1", s.doc.redactions)).page == 3
  @test only(filter(r -> r.id == "red2", s.doc.redactions)).page == 1

  # Undo reorder restores everything
  @test PDFCmd.undo!(s)
  @test [p.source_index for p in s.doc.pages] == [1, 2, 3]
  @test s.doc.outline[1].children[2].page == 3
  @test only(filter(f -> f.id == "c1", s.doc.fields)).page == 3

  # rotate_page!
  @test PDFCmd.rotate_page!(s, 2, 90) == 90
  @test s.doc.pages[2].rotation == 90
  @test PDFCmd.rotate_page!(s, 2, -180) == 270
  @test s.doc.pages[2].rotation == 270
  @test_throws ArgumentError PDFCmd.rotate_page!(s, 0, 90)
  @test_throws ArgumentError PDFCmd.rotate_page!(s, 4, 90)
  u_before = length(s.undo)
  @test PDFCmd.rotate_page!(s, 2, 360) == 270 # no-op
  @test length(s.undo) == u_before

  # crop_page!
  crop = PDF.Rect(50, 50, 400, 600)
  PDFCmd.crop_page!(s, 1, crop)
  @test s.doc.pages[1].crop_box == crop
  PDFCmd.crop_page!(s, 1, nothing)
  @test s.doc.pages[1].crop_box === nothing
  @test_throws ArgumentError PDFCmd.crop_page!(s, 1, PDF.Rect(0, 0, 0, 100))
  @test_throws ArgumentError PDFCmd.crop_page!(s, 9, crop)

  # insert_blank_page! at position 2 (between old 1 and old 2)
  s_ins = PDFCmd.EditState(_sample_doc())
  bp = PDFCmd.insert_blank_page!(s_ins, 2; width=595, height=842)
  @test bp.blank && bp.source_index == 0 && bp.index == 2 && bp.width == 595.0 && bp.height == 842.0
  @test length(s_ins.doc.pages) == 4
  @test [p.index for p in s_ins.doc.pages] == [1, 2, 3, 4]
  @test s_ins.doc.page_texts == ["Page one text", "", "Page two text", "Page three text"]
  # Page 1 items stay at 1; pages 2, 3 shift to 3, 4
  @test only(filter(f -> f.id == "f1", s_ins.doc.fields)).page == 1
  @test only(filter(f -> f.id == "f4", s_ins.doc.fields)).page == 3
  @test only(filter(f -> f.id == "c1", s_ins.doc.fields)).page == 4
  @test only(filter(a -> a.id == "a2", s_ins.doc.annotations)).page == 3
  @test s_ins.doc.outline[1].page == 1
  @test s_ins.doc.outline[1].children[1].page == 3
  @test s_ins.doc.outline[1].children[2].page == 4
  @test only(filter(t -> t.id == "t2", s_ins.doc.text_edits)).page == 4
  @test only(filter(r -> r.id == "red1", s_ins.doc.redactions)).page == 3
  # Insert at end (n+1)
  PDFCmd.insert_blank_page!(s_ins, 5)
  @test length(s_ins.doc.pages) == 5 && s_ins.doc.pages[5].blank
  @test_throws ArgumentError PDFCmd.insert_blank_page!(s_ins, 0)
  @test_throws ArgumentError PDFCmd.insert_blank_page!(s_ins, 7)
  @test_throws ArgumentError PDFCmd.insert_blank_page!(s_ins, 1; width=0)

  # insert_blank_page! preserves empty page_texts when document has no extracted page_texts
  s_notxt = PDFCmd.EditState(PDF.Document(pages=[PDF.PageInfo(index=1)]))
  PDFCmd.insert_blank_page!(s_notxt, 2)
  @test length(s_notxt.doc.pages) == 2
  @test isempty(s_notxt.doc.page_texts)

  # insert_pdf_pages!
  s_merge = PDFCmd.EditState(_sample_doc())
  ext_pages = [
    PDF.PageInfo(source_index=1, source_path="/tmp/other.pdf", width=500, height=700),
    PDF.PageInfo(source_index=2, source_path="/tmp/other.pdf", width=500, height=700),
  ]
  PDFCmd.insert_pdf_pages!(s_merge, 2, ext_pages; new_texts=["Ext 1", "Ext 2"])
  @test length(s_merge.doc.pages) == 5
  @test [p.index for p in s_merge.doc.pages] == [1, 2, 3, 4, 5]
  @test s_merge.doc.pages[2].source_path == "/tmp/other.pdf"
  @test s_merge.doc.page_texts == ["Page one text", "Ext 1", "Ext 2", "Page two text", "Page three text"]
  @test only(filter(f -> f.id == "f1", s_merge.doc.fields)).page == 1
  @test only(filter(f -> f.id == "f4", s_merge.doc.fields)).page == 4
  @test only(filter(f -> f.id == "c1", s_merge.doc.fields)).page == 5
  @test s_merge.doc.outline[1].children[2].page == 5
  @test_throws ArgumentError PDFCmd.insert_pdf_pages!(s_merge, 2, ext_pages; new_texts=["only one"])
  @test_throws ArgumentError PDFCmd.insert_pdf_pages!(s_merge, 2, PDF.PageInfo[]; new_texts=["stray"])
  @test_throws ArgumentError PDFCmd.insert_pdf_pages!(s_merge, 99, ext_pages)

  # delete_pages!: delete page 2 -> old 1 stays 1, old 3 becomes 2
  s_del = PDFCmd.EditState(_sample_doc())
  @test_throws ArgumentError PDFCmd.delete_pages!(s_del, [1, 2, 3]) # cannot delete all
  @test_throws ArgumentError PDFCmd.delete_pages!(s_del, [0])
  @test_throws ArgumentError PDFCmd.delete_pages!(s_del, [4])

  PDFCmd.delete_pages!(s_del, [2])
  @test length(s_del.doc.pages) == 2
  @test [p.index for p in s_del.doc.pages] == [1, 2]
  @test [p.source_index for p in s_del.doc.pages] == [1, 3]
  @test s_del.doc.page_texts == ["Page one text", "Page three text"]
  # Items on deleted page 2 removed; items on page 3 remapped to 2
  @test !any(f -> f.id == "f4", s_del.doc.fields)
  @test !any(f -> f.name == "tier", s_del.doc.fields)
  @test only(filter(f -> f.id == "c1", s_del.doc.fields)).page == 2
  @test !any(a -> a.id == "a2", s_del.doc.annotations)
  @test only(filter(a -> a.id == "a3", s_del.doc.annotations)).page == 2
  @test !any(r -> r.id == "red1", s_del.doc.redactions)
  @test only(filter(r -> r.id == "red2", s_del.doc.redactions)).page == 2
  @test only(filter(t -> t.id == "t2", s_del.doc.text_edits)).page == 2
  # Outline: Part 1 (p1) keeps Sub 1.2 (now p2), drops Sub 1.1 (p2); drops Part 2 (p2); Appendix -> p2
  @test length(s_del.doc.outline) == 2
  @test s_del.doc.outline[1].title == "Part 1" && s_del.doc.outline[1].page == 1
  @test length(s_del.doc.outline[1].children) == 1
  @test s_del.doc.outline[1].children[1].title == "Sub 1.2" && s_del.doc.outline[1].children[1].page == 2
  @test s_del.doc.outline[2].title == "Appendix" && s_del.doc.outline[2].page == 2

  # Deleting page 1 where parent outline "Part 1" pointed to p1 but has child "Sub 1.2" on p2:
  # Parent survives with page retargeted to child's surviving page (1)
  PDFCmd.delete_pages!(s_del, [1])
  @test length(s_del.doc.pages) == 1
  @test s_del.doc.outline[1].title == "Part 1" && s_del.doc.outline[1].page == 1
  @test s_del.doc.outline[1].children[1].page == 1

  # Undo both deletions restores full 3-page document
  @test PDFCmd.undo!(s_del)
  @test PDFCmd.undo!(s_del)
  @test length(s_del.doc.pages) == 3
  @test any(a -> a.id == "a2", s_del.doc.annotations)
  @test length(s_del.doc.outline) == 3
end

@testset "Phase 2 text edits and redactions" begin
  s = PDFCmd.EditState(_sample_doc())

  # add_text_edit! & delete_text_edit!
  te = PDFCmd.add_text_edit!(s, PDF.TextEdit(page=2, rect=PDF.Rect(50, 50, 80, 12), original="old", replacement="new"))
  @test !isempty(te.id)
  @test length(s.doc.text_edits) == 3
  @test_throws ArgumentError PDFCmd.add_text_edit!(s, PDF.TextEdit(page=99))
  @test_throws ArgumentError PDFCmd.add_text_edit!(s, PDF.TextEdit(id="t1", page=1))

  @test !PDFCmd.delete_text_edit!(s, "missing")
  @test PDFCmd.delete_text_edit!(s, te.id)
  @test length(s.doc.text_edits) == 2
  @test PDFCmd.undo!(s)
  @test any(t -> t.id == te.id, s.doc.text_edits)

  # mark_redaction!, delete_redaction!, clear_redactions!
  r = PDFCmd.mark_redaction!(s, PDF.Redaction(page=1, rect=PDF.Rect(10, 10, 60, 14), label="SECRET"))
  @test !isempty(r.id)
  @test length(s.doc.redactions) == 3
  @test_throws ArgumentError PDFCmd.mark_redaction!(s, PDF.Redaction(page=0))
  @test_throws ArgumentError PDFCmd.mark_redaction!(s, PDF.Redaction(id="red1", page=1))

  @test !PDFCmd.delete_redaction!(s, "missing")
  @test PDFCmd.delete_redaction!(s, r.id)
  @test length(s.doc.redactions) == 2

  # clear_redactions! per page
  @test_throws ArgumentError PDFCmd.clear_redactions!(s; page=99)
  @test PDFCmd.clear_redactions!(s; page=2) == 1
  @test length(s.doc.redactions) == 1 && s.doc.redactions[1].page == 3
  @test PDFCmd.clear_redactions!(s; page=2) == 0 # no-op

  # clear_redactions! all pages
  @test PDFCmd.clear_redactions!(s) == 1
  @test isempty(s.doc.redactions)
  @test PDFCmd.undo!(s)
  @test length(s.doc.redactions) == 1
  @test PDFCmd.undo!(s)
  @test length(s.doc.redactions) == 2
end

# ---------------------------------------------------------------------------
# Form Intelligence, Autofill Profile & Flat-Form Detection (pdf/forms.jl)
# ---------------------------------------------------------------------------

@testset "pdf-profile.md parse, format, save/load, and signature management" begin
  sample_md = """
  # PDF Profile

  ## Autofill
  name: Jake Rosoman
  first_name: Jake
  last_name: Rosoman
  initials: JR
  email: jake@example.com
  phone: +61 400 000 000
  address: 12 Wattle Street
  city: Sydney
  state: NSW
  postcode: 2000
  country: Australia
  company: Ladder
  abn: 12 345 678 901

  ## Signatures

  ### Default
  ```signature
  name: Jake Rosoman
  signed: 2026-11-30 09:00
  pen 52,80 60,71.5 74,90
  pen 90,62 96,88
  custom_meta: kept
  ```

  ### Typed
  ```pdf-signature
  kind: typed
  text: Jake Rosoman
  font: Snell Roundhand
  color: #1a237e
  ```

  ### Stamp Image
  ```pdf-signature
  kind: image
  path: /Users/jake/sigs/stamp.png
  ```

  ## Notes
  Keep passport details offline.

  ## Custom Checklist
  - Verify dates
  - Check ABN
  """

  # Parse with CRLF normalization
  prof = PDFForms.parse_profile(replace(sample_md, "\n" => "\r\n"))
  @test prof.fields["name"] == "Jake Rosoman"
  @test prof.fields["email"] == "jake@example.com"
  @test prof.fields["abn"] == "12 345 678 901"
  @test prof.field_order[1:3] == ["name", "first_name", "last_name"]
  @test prof.field_order[end] == "abn"

  @test length(prof.signatures) == 3
  s1, s2, s3 = prof.signatures
  @test s1.label == "Default" && s1.kind == :drawn
  @test s1.signature.name == "Jake Rosoman"
  @test s1.signature.when == DateTime(2026, 11, 30, 9, 0)
  @test length(s1.signature.strokes) == 2
  @test s1.signature.strokes[1] == [(52.0, 80.0), (60.0, 71.5), (74.0, 90.0)]
  @test s1.signature.other == ["custom_meta: kept"]

  @test s2.label == "Typed" && s2.kind == :typed
  @test s2.text == "Jake Rosoman" && s2.font == "Snell Roundhand" && s2.color == "#1a237e"

  @test s3.label == "Stamp Image" && s3.kind == :image
  @test s3.image_path == "/Users/jake/sigs/stamp.png"

  @test any(l -> l == "## Notes", prof.extra)
  @test any(l -> l == "Keep passport details offline.", prof.extra)
  @test any(l -> l == "## Custom Checklist", prof.extra)
  @test any(l -> l == "- Check ABN", prof.extra)

  # Format -> parse -> format idempotence
  formatted1 = PDFForms.format_profile(prof)
  prof2 = PDFForms.parse_profile(formatted1)
  formatted2 = PDFForms.format_profile(prof2)
  @test formatted1 == formatted2
  @test prof2.fields == prof.fields
  @test prof2.field_order == prof.field_order
  @test length(prof2.signatures) == 3
  @test prof2.signatures[1].signature.strokes == s1.signature.strokes
  @test prof2.signatures[1].signature.other == ["custom_meta: kept"]
  @test prof2.signatures[2].font == "Snell Roundhand"
  @test prof2.signatures[3].image_path == "/Users/jake/sigs/stamp.png"
  @test prof2.extra == prof.extra

  # add_signature! (append & replace) and delete_signature!
  extra_sig = PDFForms.SavedSignature(label="Initials", kind=:typed, text="JR", font="Zapfino", color="#000000")
  PDFForms.add_signature!(prof2, extra_sig)
  @test length(prof2.signatures) == 4
  @test prof2.signatures[4].label == "Initials"
  # Replace case-insensitively
  PDFForms.add_signature!(prof2, PDFForms.SavedSignature(label="initials", kind=:typed, text="J.R.", font="Helvetica", color="#111111"))
  @test length(prof2.signatures) == 4
  @test prof2.signatures[4].text == "J.R."
  @test PDFForms.delete_signature!(prof2, "INITIALS")
  @test length(prof2.signatures) == 3
  @test !PDFForms.delete_signature!(prof2, "DoesNotExist")

  # Drawn signature custom color persists inside ```signature``` without polluting sig.other
  colored_drawn = PDFForms.SavedSignature(
    label="Red Ink",
    kind=:drawn,
    signature=Signatures.Signature("Jake Rosoman", DateTime(2026, 11, 30, 10, 15), [[(10.0, 20.0), (80.0, 40.0)]], ["note: kept"]),
    color="#b71c1c"
  )
  black_drawn = PDFForms.SavedSignature(
    label="Black Ink",
    kind=:drawn,
    signature=Signatures.Signature("Jake Rosoman", nothing, [[(5.0, 10.0), (50.0, 25.0)]], String[]),
    color="#000000"
  )
  color_prof = PDFForms.PDFProfile(signatures=[s1, colored_drawn, black_drawn])
  color_md1 = PDFForms.format_profile(color_prof)
  @test occursin("color: #b71c1c", color_md1)
  @test occursin("color: #000000", color_md1)
  # Default #1a237e drawn signature does not emit a redundant color line
  @test !occursin("color: #1a237e", color_md1)
  color_prof2 = PDFForms.parse_profile(color_md1)
  @test length(color_prof2.signatures) == 3
  @test color_prof2.signatures[1].color == "#1a237e"
  @test color_prof2.signatures[2].color == "#b71c1c"
  @test color_prof2.signatures[2].signature.other == ["note: kept"]
  @test color_prof2.signatures[3].color == "#000000"
  @test isempty(color_prof2.signatures[3].signature.other)
  @test PDFForms.format_profile(color_prof2) == color_md1

  # Blank-label add_signature! picks first unused "Signature N" without colliding after deletion
  seq_prof = PDFForms.PDFProfile()
  a0 = PDFForms.add_signature!(seq_prof, PDFForms.SavedSignature(label="", kind=:typed, text="zero"))
  a1 = PDFForms.add_signature!(seq_prof, PDFForms.SavedSignature(label="", kind=:typed, text="one"))
  a2 = PDFForms.add_signature!(seq_prof, PDFForms.SavedSignature(label="", kind=:typed, text="two"))
  @test [s.label for s in seq_prof.signatures] == ["Default", "Signature 1", "Signature 2"]
  @test PDFForms.delete_signature!(seq_prof, "Signature 1")
  a3 = PDFForms.add_signature!(seq_prof, PDFForms.SavedSignature(label="", kind=:typed, text="replacement"))
  @test a3.label == "Signature 1"
  @test length(seq_prof.signatures) == 3
  @test only(filter(s -> s.label == "Signature 2", seq_prof.signatures)).text == "two"
  @test only(filter(s -> s.label == "Signature 1", seq_prof.signatures)).text == "replacement"

  # save_profile creates parent dirs, load_profile reads back; missing file returns empty profile
  mktempdir() do dir
    missing_path = joinpath(dir, "nope", "pdf-profile.md")
    empty_prof = PDFForms.load_profile(missing_path)
    @test isempty(empty_prof.fields) && isempty(empty_prof.signatures)

    nested_path = joinpath(dir, "nested", "settings", "pdf-profile.md")
    PDFForms.save_profile(nested_path, prof)
    @test isfile(nested_path)
    loaded = PDFForms.load_profile(nested_path)
    @test PDFForms.format_profile(loaded) == formatted1

    # default_profile_path with dir kwarg and PROFILE_PATH override
    @test PDFForms.default_profile_path(dir=dir) == joinpath(dir, "pdf-profile.md")
    prev = PDFForms.PROFILE_PATH[]
    try
      PDFForms.PROFILE_PATH[] = nested_path
      @test PDFForms.default_profile_path() == nested_path
    finally
      PDFForms.PROFILE_PATH[] = prev
    end
    @test endswith(PDFForms.default_profile_path(), joinpath("pages", "settings", "pdf-profile.md"))
  end
end

@testset "signature_strokes_in_rect geometry & aspect preservation" begin
  drawn = PDFForms.SavedSignature(
    label="Default",
    kind=:drawn,
    signature=Signatures.Signature("Jake", nothing, [
      [(0.0, 0.0), (420.0, 0.0), (420.0, 130.0), (0.0, 130.0)],
      [(210.0, 65.0), (210.0, 100.0)],
    ], String[])
  )

  # 1. Exact aspect match (210 x 65 = 0.5x scale of 420 x 130)
  r_exact = PDF.Rect(100.0, 200.0, 210.0, 65.0)
  st = PDFForms.signature_strokes_in_rect(drawn, r_exact)
  @test length(st) == 2
  # Top-left (0, 0) in signature box -> PDF top-left (100, 265)
  @test st[1][1][1] ≈ 100.0 && st[1][1][2] ≈ 265.0
  # Top-right (420, 0) -> PDF top-right (310, 265)
  @test st[1][2][1] ≈ 310.0 && st[1][2][2] ≈ 265.0
  # Bottom-right (420, 130) -> PDF bottom-right (310, 200)
  @test st[1][3][1] ≈ 310.0 && st[1][3][2] ≈ 200.0
  # Bottom-left (0, 130) -> PDF bottom-left (100, 200)
  @test st[1][4][1] ≈ 100.0 && st[1][4][2] ≈ 200.0
  # Center (210, 65) -> PDF center (205, 232.5)
  @test st[2][1][1] ≈ 205.0 && st[2][1][2] ≈ 232.5

  # 2. Wider rect (420 x 65): scale limited by height (0.5), horizontally centered with 105pt margins
  r_wide = PDF.Rect(50.0, 100.0, 420.0, 65.0)
  st_w = PDFForms.signature_strokes_in_rect(drawn, r_wide)
  @test st_w[1][1][1] ≈ 155.0 && st_w[1][1][2] ≈ 165.0
  @test st_w[1][3][1] ≈ 365.0 && st_w[1][3][2] ≈ 100.0
  @test (st_w[1][2][1] - st_w[1][1][1]) / (st_w[1][1][2] - st_w[1][4][2]) ≈ (420.0 / 130.0) atol=1e-9

  # 3. Taller rect (210 x 200): scale limited by width (0.5), vertically centered
  r_tall = PDF.Rect(0.0, 0.0, 210.0, 200.0)
  st_t = PDFForms.signature_strokes_in_rect(drawn, r_tall)
  @test st_t[1][4][1] ≈ 0.0 && st_t[1][4][2] ≈ 67.5
  @test st_t[1][2][1] ≈ 210.0 && st_t[1][2][2] ≈ 132.5

  # 4. Non-drawn or empty rect returns empty
  typed = PDFForms.SavedSignature(label="Typed", kind=:typed, text="Jake")
  @test isempty(PDFForms.signature_strokes_in_rect(typed, r_exact))
  @test isempty(PDFForms.signature_strokes_in_rect(drawn, PDF.Rect()))
end

@testset "Smart autofill match_profile & fill_from_profile!" begin
  # Profile with `name` only (first_name, last_name, initials derived automatically!)
  prof = PDFForms.PDFProfile(
    fields=Dict(
      "name" => "Ada Augusta Lovelace",
      "email" => "ada@analytical.org",
      "phone" => "+44 20 7946 0958",
      "address" => "10 Downing St",
      "city" => "London",
      "state" => "NSW",
      "postcode" => "SW1A 2AA",
      "country" => "australia",
      "company" => "Engine Works",
      "abn" => "99 888 777 666",
    )
  )

  p1 = PDF.PageInfo(index=1, width=612, height=792)
  doc = PDF.Document(
    pages=[p1],
    fields=[
      PDF.FormField(id="f_full", name="topmostSubform[0].Page1[0].f1_01", label="Printed Name:", kind=:text, page=1),
      PDF.FormField(id="f_first", name="firstName", kind=:text, page=1),
      PDF.FormField(id="f_last", name="family_name", kind=:text, page=1),
      PDF.FormField(id="f_init", name="Initials", kind=:text, page=1),
      PDF.FormField(id="f_email", name="topmostSubform[0].Page1[0].EmailAddress[0]", kind=:text, page=1),
      PDF.FormField(id="f_phone", name="mobile", kind=:text, page=1),
      PDF.FormField(id="f_addr", name="street_address", kind=:text, page=1),
      PDF.FormField(id="f_city", name="suburb", kind=:text, page=1),
      PDF.FormField(id="f_state", name="province", kind=:text, page=1),
      PDF.FormField(id="f_post", name="Post Code / ZIP", kind=:text, page=1),
      PDF.FormField(id="f_comp", name="organisation", kind=:text, page=1),
      PDF.FormField(id="f_abn", name="ABN", kind=:text, page=1),
      PDF.FormField(id="f_date", name="date_signed", kind=:text, page=1),
      PDF.FormField(id="f_dob", name="date_of_birth", label="Date of Birth (DD/MM/YYYY)", kind=:text, page=1),
      PDF.FormField(id="f_dob2", name="DOB", kind=:text, page=1),
      PDF.FormField(id="f_exp", name="expiry_date", kind=:text, page=1),
      PDF.FormField(id="f_start", name="start_date", kind=:text, page=1),
      PDF.FormField(id="f_witness", name="witness_name", kind=:text, page=1),
      PDF.FormField(id="f_choice_ok", name="country", kind=:choice, page=1, options=["Australia", "Canada", "UK"]),
      PDF.FormField(id="f_choice_miss", name="nation", kind=:choice, page=1, options=["Canada", "UK"]),
      PDF.FormField(id="f_ro", name="full_name", kind=:text, page=1, read_only=true),
      PDF.FormField(id="f_prefilled", name="applicant_name", kind=:text, page=1, value="Already Filled"),
      PDF.FormField(id="f_chk", name="name", kind=:checkbox, page=1),
      PDF.FormField(id="f_rad", name="country", kind=:radio, page=1, on_state="Australia"),
      PDF.FormField(id="f_sig", name="signature", kind=:signature, page=1),
      PDF.FormField(id="f_btn", name="name", kind=:button, page=1),
    ]
  )

  day = Date(2026, 11, 30)
  matches = Dict(PDFForms.match_profile(doc.fields, prof; today=day, overwrite=false))
  @test matches["f_full"] == "Ada Augusta Lovelace"
  @test matches["f_first"] == "Ada"
  @test matches["f_last"] == "Lovelace"
  @test matches["f_init"] == "AAL"
  @test matches["f_email"] == "ada@analytical.org"
  @test matches["f_phone"] == "+44 20 7946 0958"
  @test matches["f_addr"] == "10 Downing St"
  @test matches["f_city"] == "London"
  @test matches["f_state"] == "NSW"
  @test matches["f_post"] == "SW1A 2AA"
  @test matches["f_comp"] == "Engine Works"
  @test matches["f_abn"] == "99 888 777 666"
  @test matches["f_date"] == "2026-11-30"
  @test matches["f_choice_ok"] == "Australia" # case-insensitive match preserving option casing!

  # Must NOT fill DOB, expiry_date, start_date, witness_name, unmatched choice, read_only, prefilled, or non-text/choice
  @test !haskey(matches, "f_dob")
  @test !haskey(matches, "f_dob2")
  @test !haskey(matches, "f_exp")
  @test !haskey(matches, "f_start")
  @test !haskey(matches, "f_witness")
  @test !haskey(matches, "f_choice_miss")
  @test !haskey(matches, "f_ro")
  @test !haskey(matches, "f_prefilled")
  @test !haskey(matches, "f_chk")
  @test !haskey(matches, "f_rad")
  @test !haskey(matches, "f_sig")
  @test !haskey(matches, "f_btn")

  # Explicit dob + custom date_format + overwrite=true
  prof2 = deepcopy(prof)
  prof2.fields["dob"] = "1815-12-10"
  prof2.fields["date_format"] = "dd/mm/yyyy"
  prof2.fields["first_name"] = "Augusta"
  matches2 = Dict(PDFForms.match_profile(doc.fields, prof2; today=day, overwrite=true))
  @test matches2["f_first"] == "Augusta"
  @test matches2["f_date"] == "30/11/2026"
  @test matches2["f_dob"] == "1815-12-10"
  @test matches2["f_dob2"] == "1815-12-10"
  @test matches2["f_prefilled"] == "Ada Augusta Lovelace"
  @test !haskey(matches2, "f_ro") # read_only still respected

  # fill_from_profile! executes in a single undoable batch!
  st = PDFCmd.EditState(doc)
  filled = PDFForms.fill_from_profile!(st, prof; today=day, overwrite=false)
  @test length(filled) == 14
  @test length(st.undo) == 1
  @test PDFCmd.undo_label(st) == "Fill from Profile"
  @test only(filter(f -> f.id == "f_full", st.doc.fields)).value == "Ada Augusta Lovelace"
  @test only(filter(f -> f.id == "f_date", st.doc.fields)).value == "2026-11-30"
  @test only(filter(f -> f.id == "f_dob", st.doc.fields)).value == ""
  @test only(filter(f -> f.id == "f_prefilled", st.doc.fields)).value == "Already Filled"

  # Single undo reverts ALL 14 fields at once
  @test PDFCmd.undo!(st)
  @test only(filter(f -> f.id == "f_full", st.doc.fields)).value == ""
  @test only(filter(f -> f.id == "f_date", st.doc.fields)).value == ""
  @test only(filter(f -> f.id == "f_choice_ok", st.doc.fields)).value == ""
  @test !PDFCmd.edited(st)

  # Negative guards preserved across hierarchy, slashes, and name -> label fallback
  guard_fields = [
    PDF.FormField(id="g_wit_lbl", name="witness_name", label="Full Name", kind=:text, page=1),
    PDF.FormField(id="g_dob_lbl", name="dob", label="Date", kind=:text, page=1),
    PDF.FormField(id="g_exp_lbl", name="expiry_date", label="Date", kind=:text, page=1),
    PDF.FormField(id="g_start_lbl", name="start_date", label="Date", kind=:text, page=1),
    PDF.FormField(id="g_hier_wit", name="witness.name", label="Full Name", kind=:text, page=1),
    PDF.FormField(id="g_xfa_wit", name="topmostSubform[0].Witness[0].Name[0]", label="Full Name", kind=:text, page=1),
    PDF.FormField(id="g_hier_spouse", name="spouse.email", label="Email", kind=:text, page=1),
    PDF.FormField(id="g_hier_exp", name="expiry.date", label="Date", kind=:text, page=1),
    PDF.FormField(id="g_xfa_emg", name="topmostSubform[0].Page1[0].EmergencyContact[0].Phone[0]", label="Phone", kind=:text, page=1),
    PDF.FormField(id="g_slash_emg", name="f_emg", label="Emergency Contact / Phone", kind=:text, page=1),
    PDF.FormField(id="g_slash_wit", name="f_wit", label="Witness / Date", kind=:text, page=1),
    PDF.FormField(id="g_slash_exp", name="f_exp_slash", label="Expiry / Date", kind=:text, page=1),
    PDF.FormField(id="g_ok_hier", name="topmostSubform[0].Page1[0].Applicant[0].Email[0]", kind=:text, page=1),
  ]
  guard_matches = Dict(PDFForms.match_profile(guard_fields, prof; today=day))
  @test collect(keys(guard_matches)) == ["g_ok_hier"]
  @test guard_matches["g_ok_hier"] == "ada@analytical.org"

  # Synonymous profile keys canonicalize without overwriting explicit canonical keys
  syn_prof = PDFForms.PDFProfile(
    fields=Dict("full_name" => "Grace Hopper", "zip" => "02138"),
    field_order=["full_name", "zip"]
  )
  syn_fields = [
    PDF.FormField(id="s_name", name="name", kind=:text, page=1),
    PDF.FormField(id="s_first", name="first_name", kind=:text, page=1),
    PDF.FormField(id="s_last", name="last_name", kind=:text, page=1),
    PDF.FormField(id="s_init", name="initials", kind=:text, page=1),
    PDF.FormField(id="s_pc", name="postcode", kind=:text, page=1),
  ]
  syn_matches = Dict(PDFForms.match_profile(syn_fields, syn_prof; today=day))
  @test syn_matches["s_name"] == "Grace Hopper"
  @test syn_matches["s_first"] == "Grace"
  @test syn_matches["s_last"] == "Hopper"
  @test syn_matches["s_init"] == "GH"
  @test syn_matches["s_pc"] == "02138"

  # Explicit canonical `name` takes precedence over synonymous `full_name`
  explicit_prof = PDFForms.PDFProfile(
    fields=Dict("name" => "Ada Lovelace", "full_name" => "Other Name"),
    field_order=["full_name", "name"]
  )
  exp_matches = Dict(PDFForms.match_profile(syn_fields[1:2], explicit_prof; today=day))
  @test exp_matches["s_name"] == "Ada Lovelace"
  @test exp_matches["s_first"] == "Ada"
end

@testset "Flat-form blank & checkbox detection (detect_flat_fields_from_lines)" begin
  p1 = PDF.PageInfo(index=1, source_index=1, width=612.0, height=792.0, rotation=0)

  # Helper to build a TextSpan from top-left view coords
  vspan(txt, vx, vy, vw, vh; page_info=p1) =
    PDF.TextSpan(page=page_info.index, rect=PDF.view_rect_to_pdf(page_info, PDF.Rect(vx, vy, vw, vh)), text=txt)

  # Helper to emit 4 lines of a rectangle in view coords (matching files/pictures.jl step_re)
  rect_lines(x, y, w, h) = [
    (x, y, x + w, y),
    (x + w, y, x + w, y + h),
    (x + w, y + h, x, y + h),
    (x, y + h, x, y),
  ]

  lines = NTuple{4,Float64}[
    # Full-page header rule (580pt > 92% of 612) -> MUST BE IGNORED
    (16.0, 50.0, 596.0, 50.0),
    # Underlined heading text -> MUST BE IGNORED
    (72.0, 82.0, 220.0, 82.0),
    # Collinear segmented baseline for "Full Name:" (2 pieces with 2pt gap and 0.5pt dy) -> MERGED into 1 text field
    (150.0, 120.0, 250.0, 120.0),
    (252.0, 120.5, 360.0, 120.5),
    # Baseline with label ABOVE ("Email Address")
    (72.0, 180.0, 280.0, 180.0),
    # Baseline overlapping existing native field -> MUST BE IGNORED
    (150.0, 220.0, 350.0, 220.0),
    # Short decorative tick (20pt < 40pt) -> MUST BE IGNORED
    (72.0, 250.0, 92.0, 250.0),
    # Closed rectangular text box (no duplicate field above top border!)
    rect_lines(150.0, 270.0, 200.0, 20.0)...,
    # Dense 4-column table horizontal rule with 3 interior vertical dividers -> MUST BE IGNORED
    (72.0, 340.0, 472.0, 340.0),
    (172.0, 320.0, 172.0, 360.0),
    (272.0, 320.0, 272.0, 360.0),
    (372.0, 320.0, 372.0, 360.0),
    # Empty 12x12 checkbox square (drawn twice to test deduplication) beside "Agree to terms"
    rect_lines(72.0, 400.0, 12.0, 12.0)...,
    rect_lines(72.2, 400.2, 12.0, 12.0)...,
    # 12x12 square WITH text inside it ("[1]") -> MUST BE IGNORED
    rect_lines(260.0, 400.0, 12.0, 12.0)...,
    # Non-square small box (20x8, aspect 2.5) -> MUST BE IGNORED
    rect_lines(340.0, 400.0, 20.0, 8.0)...,
    # Checkbox with label on the LEFT ("Opt in:")
    rect_lines(150.0, 440.0, 14.0, 14.0)...,
  ]

  spans = PDF.TextSpan[
    vspan("Application Title", 72.0, 68.0, 140.0, 13.0), # sits directly on y=82 underline
    vspan("Full", 72.0, 106.0, 24.0, 13.0),
    vspan("Name:", 100.0, 106.0, 40.0, 13.0),
    vspan("Email Address", 72.0, 146.0, 95.0, 12.0),   # sits 16pt above field top (162) -> above-label
    vspan("Native:", 72.0, 206.0, 50.0, 13.0),
    vspan("Phone:", 72.0, 274.0, 55.0, 13.0),
    vspan("Agree to terms", 92.0, 400.0, 100.0, 12.0),
    vspan("1", 262.0, 401.0, 8.0, 10.0),               # inside square at (260, 400)
    vspan("Opt in:", 95.0, 441.0, 45.0, 12.0),
  ]

  native_existing = [
    PDF.FormField(id="native_1", name="native_field", kind=:text, page=1,
      rect=PDF.view_rect_to_pdf(p1, PDF.Rect(150.0, 202.0, 200.0, 20.0)), synthetic=false),
  ]

  detected = PDFForms.detect_flat_fields_from_lines(lines, p1, spans; existing_fields=native_existing)
  @test length(detected) == 5
  @test all(f -> f.synthetic && f.page == 1, detected)
  @test [f.id for f in detected] == ["flat_p1_1", "flat_p1_2", "flat_p1_3", "flat_p1_4", "flat_p1_5"]

  # 1. Merged Full Name baseline
  f1 = detected[1]
  @test f1.kind == :text
  @test f1.label == "Full Name" && f1.name == "full_name"
  vr1 = PDF.pdf_rect_to_view(p1, f1.rect)
  @test vr1.x ≈ 150.0 atol=1.0
  @test vr1.w ≈ 210.0 atol=1.0
  @test vr1.h ≈ 18.0 atol=1.0

  # 2. Email Address (above-label)
  f2 = detected[2]
  @test f2.kind == :text
  @test f2.label == "Email Address" && f2.name == "email_address"

  # 3. Phone closed rectangular text box (only 1 field, inside the 20pt box)
  f3 = detected[3]
  @test f3.kind == :text
  @test f3.label == "Phone" && f3.name == "phone"
  vr3 = PDF.pdf_rect_to_view(p1, f3.rect)
  @test vr3.x ≈ 150.0 atol=1.0
  @test vr3.y ≈ 272.0 atol=2.5
  @test vr3.w ≈ 200.0 atol=1.0

  # 4. Checkbox "Agree to terms" (label to right, deduplicated)
  f4 = detected[4]
  @test f4.kind == :checkbox
  @test f4.label == "Agree to terms" && f4.name == "agree_to_terms"
  vr4 = PDF.pdf_rect_to_view(p1, f4.rect)
  @test vr4.x ≈ 72.0 atol=1.0
  @test vr4.y ≈ 400.0 atol=1.0
  @test vr4.w ≈ 12.0 atol=1.0
  @test vr4.h ≈ 12.0 atol=1.0

  # 5. Checkbox "Opt in" (label to left fallback)
  f5 = detected[5]
  @test f5.kind == :checkbox
  @test f5.label == "Opt in" && f5.name == "opt_in"

  # Rotated 90° page on page index 2: view coords convert cleanly to unrotated PDF points & sort in reading order
  p2_rot = PDF.PageInfo(index=2, source_index=2, width=612.0, height=792.0, rotation=90)
  rot_lines = NTuple{4,Float64}[
    (160.0, 200.0, 360.0, 200.0),  # second row in view
    (160.0, 100.0, 360.0, 100.0),  # first row in view
  ]
  rot_spans = PDF.TextSpan[
    vspan("Date:", 90.0, 186.0, 50.0, 13.0; page_info=p2_rot),
    vspan("Name:", 90.0, 86.0, 50.0, 13.0; page_info=p2_rot),
  ]
  rot_det = PDFForms.detect_flat_fields_from_lines(rot_lines, p2_rot, rot_spans)
  @test length(rot_det) == 2
  @test [f.id for f in rot_det] == ["flat_p2_1", "flat_p2_2"]
  @test [f.name for f in rot_det] == ["name", "date"]
  # Verify PDF rect round-trips back to view rect accurately
  rvr1 = PDF.pdf_rect_to_view(p2_rot, rot_det[1].rect)
  @test rvr1.x ≈ 160.0 atol=1.0
  @test rvr1.y ≈ 82.0 atol=1.0
  @test rvr1.w ≈ 200.0 atol=1.0
  @test rvr1.h ≈ 18.0 atol=1.0
  # Unrotated PDF rect on a 90° CW rotated page has swapped dimensions (w ≈ 18, h ≈ 200)
  @test rot_det[1].rect.w ≈ 18.0 atol=1.0
  @test rot_det[1].rect.h ≈ 200.0 atol=1.0

  # detect_flat_fields wrapper with lines_fn returning (lines, ends) tuple & blank page no-op
  wrapped = PDFForms.detect_flat_fields("/tmp/fake.pdf", p2_rot, rot_spans;
    lines_fn=(path, pg) -> (pg == 2 ? (rot_lines, fill(0x03, length(rot_lines))) : nothing))
  @test [f.name for f in wrapped] == ["name", "date"]
  blank_p = PDF.PageInfo(index=3, source_index=0, blank=true)
  @test isempty(PDFForms.detect_flat_fields("/tmp/fake.pdf", blank_p, PDF.TextSpan[]; lines_fn=(p, n) -> rot_lines))
end
