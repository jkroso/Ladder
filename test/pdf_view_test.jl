# End-to-end headless Ladder window integration tests for the interactive PDF
# editor (`pdf/pdf_view.jl`, `pdf/view.jl`, `pdf/agent.jl`, and host hooks).
#
# Run with:
#   julia -O0 --project=. test/pdf_view_test.jl
# or in the hot test runner:
#   test/hot test/pdf_view_test.jl
#
# Set `LADDER_SHOTS` to a folder to save screenshots of headless frames.

@use Test: @test, @testset
@use "../main" => K
@use "../pdf/document" => PDFDoc
@use "../pdf/commands" => PDFCmd
@use "../pdf/bridge" => PDFBridge
@use "../pdf/pdfium" => Pdfium
@use "../pdf/engine" => Engine
@use "../pdf/forms" => PDFForms
@use "../pdf/view" => PDFViews
@use "../pdf/render" => PDFRender
@use "../pdf/agent" => PDFTools
@use "../agent/for_agents" => Offer
@use "../agent/repl" => Repls
@use "github.com/jkroso/MiniFB.jl" Window Screen virtual_screen KeyPress KeyRelease MouseMove Typed Keys onkey onmouse ontype onscroll
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

# The key that Windows and Linux have in the place of ⌘
const CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl

const REPO_ROOT = dirname(@__DIR__)
const PLAN_PDF = joinpath(REPO_ROOT, "pages", "plan.pdf")

"Write a minimal 0-widget flat PDF form with Name/Date underlines and an Agree checkbox."
function _write_flat_form_pdf(out_path::AbstractString)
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

"Write a temporary `pdf-profile.md` with autofill fields and a saved drawn vector signature."
function _write_test_profile(path::AbstractString)
  write(path, """
  # PDF Profile

  ## Autofill
  Full Name: Grace Hopper
  Email: grace@example.org
  Country: Australia
  Notes: Profile autofill note

  ## Signatures

  ### Default
  ```signature
  color: #1a237e
  pen 18,86 64,42 112,84 168,38 228,82 284,54
  ```
  """)
  path
end

"Window-space pixel center `(wx, wy)` of PDF rectangle `r` on `page` in `v`."
function _pdf_rect_window_center(v::PDFViews.PDFEditorView, page::Integer, r::PDFDoc.Rect)
  sr = PDFViews.page_pdf_rect_to_screen(v, page, r)
  sr === nothing && error("PDF rect on page $(page) not laid out in viewport")
  cx = v.canvas_rect[1] + sr[1] + sr[3] * 0.5
  cy = v.canvas_rect[2] + sr[2] + sr[4] * 0.5
  (cx, cy)
end

"Window-space pixel point `(wx, wy)` for PDF point `(px_pdf, py_pdf)` on `page` in `v`."
function _pdf_point_window(v::PDFViews.PDFEditorView, page::Integer, px_pdf::Real, py_pdf::Real)
  sp = PDFViews.page_pdf_to_screen(v, page, px_pdf, py_pdf)
  sp === nothing && error("PDF point on page $(page) not laid out in viewport")
  (v.canvas_rect[1] + sp[1], v.canvas_rect[2] + sp[2])
end

"Look up an open `PDFEditorView` for `path` in `e`."
function _pdf_view_for(e, path::AbstractString)
  ap = abspath(String(path))
  for v in K.pdfs(e)
    abspath(v.path) == ap && return v
  end
  error("No PDFEditorView open for $(path)")
end

@testset "the page of your details for PDF forms" begin
  P = Kip.modules[realpath(joinpath(@__DIR__, "..", "pdf", "pdf_view.jl"))]
  mktempdir() do dir
    path = joinpath(dir, "settings", "pdf-profile.md")
    P.profile_page!(path)
    @test occursin("- Full Name:", read(path, String))
    # One that has your details stays as it is, and one with an empty list gets the lines again
    write(path, "# PDF Profile\n\n## Autofill\n\n- Full Name: Ann Example\n")
    was = read(path, String)
    P.profile_page!(path)
    @test read(path, String) == was
    write(path, "# PDF Profile\n\n## Autofill\n")
    P.profile_page!(path)
    @test occursin("Full Name", read(path, String)) && occursin("Website", read(path, String))
  end
end

@testset "PDF Editor Headless Ladder Integration" begin
  saved_profile_path = PDFForms.PROFILE_PATH[]
  tmpdir = mktempdir()
  open_windows = Any[]
  open_editors = Any[]

  function _test_screen()
    try
      Screen()
    catch
      virtual_screen(size=(1440px, 900px), scale=(1f0, 1f0), name="Headless")
    end
  end

  function open_window(path::AbstractString; size=(1200px, 860px))
    ed = K.build_editor(String(path))
    win = Window(ed; size=size, screen=_test_screen())
    push!(open_editors, ed)
    push!(open_windows, win)
    drv = drive(win, frames=2)
    drv.frames()
    ed, win, drv
  end

  try
    profile_path = _write_test_profile(joinpath(tmpdir, "pdf-profile.md"))
    PDFForms.PROFILE_PATH[] = profile_path

    # -------------------------------------------------------------------------
    # 1. Opening pages/plan.pdf & Quiet Default Chrome
    # -------------------------------------------------------------------------
    e, w, drv = open_window(PLAN_PDF)
    (; frames, at, press, release, click, typed, key, shot) = drv

    @testset "1. Opening pages/plan.pdf & quiet default chrome" begin
      o = K.page_object(e)
      @test o isa K.PDFFile
      v = K.page_view(e, o)
      @test v isa PDFViews.PDFEditorView
      @test K.page_covers(e, o) == true
      @test K.page_covered(e) == true
      @test K.crumb_in_page(e) == true
      @test K.file_zoom(e) === nothing

      # Quiet-by-default chrome
      @test v.sidebar_open == false
      @test v.inspector_open == false
      @test v.mode == :view
      @test v.toolbar_open == false
      @test v.state !== nothing
      @test PDFViews.page_count(v) >= 1
      @test !PDFViews.edited(v)

      # Full frame render succeeds cleanly with laid-out pages
      frames()
      @test !isempty(v.page_layouts)
      @test v.canvas_rect[3] > 200.0 && v.canvas_rect[4] > 200.0
      shot("pdf-1-plan-open")

      # The top bar has the ladder of Ladder's top bar, at its right end, as tall as its buttons
      mode, find_btn = e.nodes[:mode], v.parts[:tb_find]
      mr, fr = rect(mode), rect(find_btn)
      @test mr.height == fr.height == 26px && mr.left > fr.left + fr.width && mr.top == fr.top
      @test mr.left + mr.width <= w.size[1]
      # A click on the ladder goes down to the PDF's text, and ⌘E comes back up
      click(mode)
      @test e.buf.view == :text && K.level(e) == 2
      key(Keys.e, CMD)
      @test e.buf.view == :file && K.level(e) == 3

      # G picks the signature, as its tooltip says, and leaves the pages panel shut
      typed("g")
      @test v.mode == :sign && v.tool == :signature && v.sidebar_open == false
      # S picks a shape from any tab, and the next shape each time after that
      typed("s")
      @test v.mode == :annotate && v.tool == :rect
      typed("s")
      @test v.tool == :oval
      typed("v")
      @test v.mode == :view && v.tool == :select && v.toolbar_open == false
    end

    # -------------------------------------------------------------------------
    # 2. Interactive AcroForm Filling, Reading-Order Tabbing, Inline PDFFieldEditor & Autofill
    # -------------------------------------------------------------------------
    @testset "2. AcroForm filling, reading-order tabbing, PDFFieldEditor, autofill & flat forms" begin
      form_path = joinpath(tmpdir, "acro_interactive.pdf")
      PDFBridge.make_test_form(form_path)
      K.open!(e, form_path)
      frames()

      v = _pdf_view_for(e, form_path)
      @test v.state !== nothing
      doc = v.state.doc
      @test length(doc.pages) == 2

      # The form bar is under the toolbar, at the right, so the toolbar keeps its room: its ladder is in the window
      frames()
      tb, fb, lr = rect(v.parts[:ribbon_card]), rect(v.parts[:form_banner_card]), rect(e.nodes[:mode])
      @test fb.top >= tb.top + tb.height && fb.left + fb.width == tb.left + tb.width
      @test lr.left + lr.width <= w.size[1]

      # Visual reading order discovery
      ordered = [f for f in PDFDoc.sorted_fields(doc; include_readonly=false) if f.kind != :button]
      @test length(ordered) == 7
      @test [f.name for f in ordered] == ["full_name", "notes", "agree", "tier", "tier", "country", "signature"]
      for i in 1:(length(ordered) - 1)
        a, b = ordered[i], ordered[i + 1]
        if a.page == b.page
          @test a.rect.y >= b.rect.y - 6.0
        else
          @test a.page < b.page
        end
      end

      # Tab focuses the first interactive field (full_name) and mounts native PDFFieldEditor
      field_named(view, name) = only(filter(f -> f.name == name, view.state.doc.fields))
      radio_opt(view, name, opt) = only(filter(f -> f.name == name && f.on_state == opt, view.state.doc.fields))

      key(Keys.tab)
      fn_field = field_named(v, "full_name")

      @test v.active_field_id == fn_field.id
      @test v.inline_editor isa K.PDFFieldEditor
      @test w.focus === v.inline_editor.sub

      # Typing into single-line PDFFieldEditor updates buffer & marks dirty_field_ids
      typed("Ada Lovelace")
      @test PDFViews.inline_text(v.inline_editor) == "Ada Lovelace"
      @test fn_field.id in v.dirty_field_ids

      # Shift+Enter on single-line field commits cleanly with NO newline inserted
      key(Keys.enter, Keys.shft)
      @test v.inline_editor === nothing
      @test field_named(v, "full_name").value == "Ada Lovelace"
      @test !occursin('\n', field_named(v, "full_name").value)
      @test PDFViews.edited(v)

      # Re-activate full_name, append text, and verify Enter commits cleanly
      PDFViews.activate_field!(v, field_named(v, "full_name"))
      frames()
      @test v.inline_editor isa K.PDFFieldEditor
      typed(" PhD")
      key(Keys.enter)
      @test v.inline_editor === nothing
      @test field_named(v, "full_name").value == "Ada Lovelace PhD"

      # Re-activate full_name with empty inline buffer undo stack -> ⌘Z delegates to document undo!
      PDFViews.activate_field!(v, field_named(v, "full_name"))
      frames()
      @test v.inline_editor isa K.PDFFieldEditor
      @test isempty(v.inline_editor.sub.buf.undo)
      key(Keys.z, CMD)
      @test field_named(v, "full_name").value == "Ada Lovelace"
      @test v.inline_editor === nothing

      # Redo via ⇧⌘Z restores "Ada Lovelace PhD"
      key(Keys.z, CMD, Keys.shft)
      @test field_named(v, "full_name").value == "Ada Lovelace PhD"

      # Tab from inline editor commits current edit and advances to next field in reading order (`notes`)
      PDFViews.activate_field!(v, field_named(v, "full_name"))
      frames()
      PDFViews.inline_set_text!(v.inline_editor, "Ada Byron")
      key(Keys.tab)
      @test field_named(v, "full_name").value == "Ada Byron"
      @test v.active_field_id == field_named(v, "notes").id
      @test v.inline_editor isa K.PDFFieldEditor
      typed("Line one")
      key(Keys.enter) # multiline notes allows newline on plain Enter
      typed("Line two")
      key(Keys.tab)   # Tab commits multiline notes and moves to `agree`
      @test occursin("Line one", field_named(v, "notes").value) && occursin("Line two", field_named(v, "notes").value)
      @test v.active_field_id == field_named(v, "agree").id
      @test v.inline_editor === nothing

      # Clicking checkbox (`agree`) & radio group (`tier`) on the headless canvas
      agree_f = field_named(v, "agree")
      PDFViews.scroll_to_rect!(v, agree_f.page, agree_f.rect)
      frames()
      click(_pdf_rect_window_center(v, agree_f.page, agree_f.rect))
      @test field_named(v, "agree").checked == true
      @test field_named(v, "agree").id in v.dirty_field_ids

      tier_pro = radio_opt(v, "tier", "Pro")
      PDFViews.scroll_to_rect!(v, tier_pro.page, tier_pro.rect)
      frames()
      click(_pdf_rect_window_center(v, tier_pro.page, tier_pro.rect))
      @test radio_opt(v, "tier", "Pro").checked == true
      @test radio_opt(v, "tier", "Basic").checked == false
      @test radio_opt(v, "tier", "Pro").id in v.dirty_field_ids
      @test radio_opt(v, "tier", "Basic").id in v.dirty_field_ids

      tier_basic = radio_opt(v, "tier", "Basic")
      click(_pdf_rect_window_center(v, tier_basic.page, tier_basic.rect))
      @test radio_opt(v, "tier", "Basic").checked == true
      @test radio_opt(v, "tier", "Pro").checked == false

      # Autofill from temporary pdf-profile.md in one undoable batch; single ⌘Z restores prior state
      auto_path = joinpath(tmpdir, "acro_autofill.pdf")
      PDFBridge.make_test_form(auto_path)
      K.open!(e, auto_path)
      frames()
      v_auto = _pdf_view_for(e, auto_path)
      v_auto.profile = nothing
      n_filled = PDFViews.fill_from_profile!(v_auto)
      frames()
      @test n_filled >= 2
      @test field_named(v_auto, "full_name").value == "Grace Hopper"
      @test field_named(v_auto, "country").value == "Australia"
      @test field_named(v_auto, "full_name").id in v_auto.dirty_field_ids
      @test field_named(v_auto, "country").id in v_auto.dirty_field_ids

      # Single ⌘Z restores ALL fields filled in that batch
      key(Keys.z, CMD)
      @test field_named(v_auto, "full_name").value == ""
      @test field_named(v_auto, "country").value == ""
      @test !PDFViews.edited(v_auto)

      # Flat-form blank detection on a 0-widget flat PDF form inside PDFEditorView
      flat_path = joinpath(tmpdir, "flat_form.pdf")
      _write_flat_form_pdf(flat_path)
      K.open!(e, flat_path)
      frames()
      v_flat = _pdf_view_for(e, flat_path)
      @test isempty(v_flat.state.doc.fields)
      n_det = PDFViews.detect_flat_fields!(v_flat)
      frames()
      @test n_det == 3
      @test length(v_flat.state.doc.fields) == 3
      @test all(f -> f.synthetic, v_flat.state.doc.fields)
      @test [f.name for f in v_flat.state.doc.fields] == ["name", "date", "agree"]
      @test [f.kind for f in v_flat.state.doc.fields] == [:text, :text, :checkbox]
      PDFCmd.mark_saved!(v_flat.state)
    end

    # -------------------------------------------------------------------------
    # 3. Signatures, Annotations, Page Organizer & Direct Save (⌘S) Round-Trip
    # -------------------------------------------------------------------------
    @testset "3. Signatures, annotations, page organizer & ⌘S save round-trip" begin
      rt_path = joinpath(tmpdir, "roundtrip.pdf")
      PDFBridge.make_test_form(rt_path)
      K.open!(e, rt_path)
      frames()

      v = _pdf_view_for(e, rt_path)
      v.profile = nothing
      doc = v.state.doc

      # Fill AcroForm fields
      PDFCmd.set_field!(v.state, "full_name", "Katherine Johnson")
      PDFCmd.set_field!(v.state, "notes", "Trajectory verified")
      PDFCmd.set_field!(v.state, "agree", true)
      PDFCmd.set_field!(v.state, "tier", "Pro")
      PDFCmd.set_field!(v.state, "country", "USA")

      # Place saved drawn vector signature from pdf-profile.md
      sig_field = only(filter(f -> f.name == "signature", doc.fields))
      sig_a = PDFViews.place_signature!(v, 1, sig_field.rect; label="Default")
      @test sig_a !== nothing
      @test sig_a.kind == :signature
      @test !isempty(sig_a.strokes)

      # Add Highlight, FreeText, Sticky Note
      pub_hits = PDFBridge.search(rt_path, "Public Header")
      @test !isempty(pub_hits)
      hl_quads = pub_hits[1].quads
      hl_a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
        kind=:highlight, page=1, rect=PDFDoc.union_rect(hl_quads),
        quads=hl_quads, color="#ffeb3b", opacity=0.45, text="Header highlight"
      ))
      ft_a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
        kind=:freetext, page=1, rect=PDFDoc.Rect(340, 680, 180, 28),
        text="Reviewed in Ladder", color="#111111", font_size=12.0
      ))
      note_a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
        kind=:note, page=1, rect=PDFDoc.Rect(520, 700, 24, 24),
        text="Verify totals", color="#ffeb3b"
      ))

      # Draw Arrow & Pen stroke interactively using canvas tools
      PDFViews.scroll_to_page!(v, 1)
      frames()
      PDFViews.set_tool!(v, :arrow; mode=:annotate)
      p_start = _pdf_point_window(v, 1, 320.0, 500.0)
      p_end = _pdf_point_window(v, 1, 460.0, 540.0)
      press(p_start); at(p_end); release()
      @test any(a -> a.kind == :arrow && a.page == 1, v.state.doc.annotations)

      PDFViews.set_tool!(v, :ink; mode=:annotate)
      i1 = _pdf_point_window(v, 1, 320.0, 440.0)
      i2 = _pdf_point_window(v, 1, 370.0, 470.0)
      i3 = _pdf_point_window(v, 1, 430.0, 445.0)
      press(i1); at(i2); at(i3); release()
      @test any(a -> a.kind == :ink && a.page == 1 && !isempty(a.strokes), v.state.doc.annotations)
      PDFViews.set_tool!(v, :select; mode=:view)

      # Single-clicking an annotation automatically opens the Inspector panel
      v.inspector_open = false
      v.selected_annot_id = ""
      frames()
      click(_pdf_point_window(v, 1, 430.0, 694.0))
      frames()
      @test v.selected_annot_id == ft_a.id
      @test v.inspector_open == true
      # The panel slides open for a quarter of a second, and the page moves over beside it. The handle is where the
      # test looks for it once the page is still. A drag that started sooner missed it, on a quick Mac.
      for _ in 1:300
        PDFViews._viewport_insets_animating(v) || break
        sleep(0.01); frames(1)
      end
      frames()

      # The handles sit a few pixels outside the object. A drag on the :se handle moves the
      # right edge as far as the pointer moves, with no jump out to where the press was.
      se = _pdf_point_window(v, 1, 520.0, 680.0)
      g = PDFRender.HANDLE_GAP
      grab = (se[1] + g, se[2] + g)
      press(grab); at((grab[1] + 20, grab[2])); release()
      frames()
      ft_now = only(filter(a -> a.id == ft_a.id, v.state.doc.annotations))
      @test ft_now.rect.x ≈ 340.0 atol=0.5
      @test ft_now.rect.w ≈ 180.0 + 20 / v.effective_scale atol=0.5
      @test ft_now.rect.h ≈ 28.0 atol=0.5

      # Switching to an irrelevant tool/mode automatically deselects the selected object,
      # while switching to :select or a relevant tool keeps it selected.
      PDFViews.set_tool!(v, :freetext)
      @test v.selected_annot_id == ft_a.id
      PDFViews.set_tool!(v, :select)
      @test v.selected_annot_id == ft_a.id
      PDFViews.set_mode!(v, :edit)
      @test isempty(v.selected_annot_id)
      PDFViews.set_mode!(v, :view)

      # Rotate page 2 by 90° and reorder pages [2, 1]
      empty!(v.selected_pages)
      push!(v.selected_pages, 2)
      @test PDFViews.rotate_selected_pages!(v, 90) == 1
      @test v.state.doc.pages[2].rotation == 90
      @test PDFViews.reorder_page!(v, 2, 1) == true
      frames()

      @test v.state.doc.pages[1].rotation == 90
      @test v.state.doc.pages[2].rotation == 0
      # All annotations from original page 1 were remapped to page 2
      @test all(a -> a.page == 2, v.state.doc.annotations)

      # Direct save via ⌘S
      @test PDFViews.edited(v)
      key(Keys.s, CMD)
      @test !PDFViews.edited(v)

      # Reopen from disk via PDFBridge.inspect and verify every change persisted
      re = PDFBridge.inspect(rt_path)
      @test length(re.pages) == 2
      @test re.pages[1].rotation == 90
      @test occursin("Page Two Terms and Conditions", re.page_texts[1])
      @test occursin("Ladder Application Form", re.page_texts[2])

      rfield(n) = filter(f -> f.name == n, re.fields)
      @test only(rfield("full_name")).value == "Katherine Johnson"
      @test only(rfield("notes")).value == "Trajectory verified"
      @test only(rfield("agree")).checked == true
      rtiers = rfield("tier")
      @test only(filter(t -> t.on_state == "Pro", rtiers)).checked == true
      @test only(filter(t -> t.on_state == "Basic", rtiers)).checked == false
      @test only(rfield("country")).value == "USA"

      kinds = Set(a.kind for a in re.annotations)
      @test :signature in kinds
      @test :highlight in kinds
      @test :freetext in kinds
      @test :note in kinds
      @test :arrow in kinds
      @test :ink in kinds
      @test any(a -> a.kind == :freetext && a.text == "Reviewed in Ladder" && a.page == 2, re.annotations)
      @test any(a -> a.kind == :note && a.text == "Verify totals" && a.page == 2, re.annotations)
      @test any(a -> a.kind == :signature && !isempty(a.strokes) && a.page == 2, re.annotations)
      @test any(a -> a.kind == :ink && !isempty(a.strokes) && a.page == 2, re.annotations)
      @test any(a -> a.kind == :arrow && a.page == 2, re.annotations)
      @test any(a -> a.kind == :highlight && !isempty(a.quads) && a.page == 2, re.annotations)
      @test hl_a.id != "" && ft_a.id != "" && note_a.id != ""
    end

    # -------------------------------------------------------------------------
    # 4. Search (⌘F) & Navigation
    # -------------------------------------------------------------------------
    @testset "4. Search (⌘F) & cross-page navigation" begin
      find_path = joinpath(tmpdir, "search_doc.pdf")
      PDFBridge.make_test_form(find_path)
      K.open!(e, find_path)
      frames()
      v = _pdf_view_for(e, find_path)

      key(Keys.f, CMD)
      @test v.find_open == true
      @test v.find_input !== nothing
      @test w.focus === v.find_input

      # "for" matches "Form" on page 1 and "for testing" on page 2
      hits = PDFViews.run_find!(v, "for")
      frames()
      @test length(hits) >= 2
      hit_pages = Set(h.page for h in hits)
      @test 1 in hit_pages && 2 in hit_pages
      @test v.active_hit_idx == 1

      first_idx = v.active_hit_idx
      PDFViews.next_find_hit!(v, 1)
      frames()
      @test v.active_hit_idx == mod1(first_idx + 1, length(hits))
      # Step through all hits to verify wrapping and page sync
      seen_pages = Set{Int}([hits[v.active_hit_idx].page])
      for _ in 1:length(hits)
        PDFViews.next_find_hit!(v, 1)
        push!(seen_pages, hits[v.active_hit_idx].page)
      end
      @test 1 in seen_pages && 2 in seen_pages

      # Step backward
      before_back = v.active_hit_idx
      PDFViews.next_find_hit!(v, -1)
      @test v.active_hit_idx == mod1(before_back - 1, length(hits))

      # Escape closes the find bar cleanly
      key(Keys.escape)
      @test v.find_open == false
      @test isempty(v.search_hits)
    end

    # -------------------------------------------------------------------------
    # 5. Ladder of Abstraction (⌘E: :file ↔ :text ↔ :hex ↔ :bits) & Binary Safety
    # -------------------------------------------------------------------------
    @testset "5. Ladder of abstraction (⌘E) & binary overwrite safety" begin
      lvl_path = joinpath(tmpdir, "levels_doc.pdf")
      PDFBridge.make_test_form(lvl_path)
      K.open!(e, lvl_path)
      frames()
      v = _pdf_view_for(e, lvl_path)
      @test e.buf.view == :file
      @test K.level(e) == 3

      # ⌘E steps down from :file -> :text with structured AcroForm fields & page text
      key(Keys.e, CMD)
      @test e.buf.view == :text
      @test K.pdf_text(e.buf) == true
      @test !K.readonly(e.buf)
      text_body = join(e.buf.lines, '\n')
      @test occursin("## Form Fields", text_body)
      @test occursin("full_name:", text_body)
      @test occursin("agree:", text_body)
      @test occursin("Ladder Application Form", text_body)

      # Edit full_name and agree in :text buffer
      fn_line = findfirst(l -> startswith(l, "full_name:"), e.buf.lines)
      ag_line = findfirst(l -> startswith(l, "agree:"), e.buf.lines)
      @test fn_line !== nothing && ag_line !== nothing
      K.edit!(e.buf, (fn_line, 0), K.line_end(e.buf, fn_line), "full_name: Alan Turing")
      K.edit!(e.buf, (ag_line, 0), K.line_end(e.buf, ag_line), "agree: true")
      @test K.dirty(e.buf)

      # Binary overwrite safety: writes(e.buf) is false and plain save!(e.buf) NEVER corrupts %PDF-
      @test K.writes(e.buf) == false
      raw_before = read(lvl_path)
      @test raw_before[1:5] == Vector{UInt8}("%PDF-")
      K.save!(e.buf)
      @test read(lvl_path, 5) == Vector{UInt8}("%PDF-")
      @test read(lvl_path) == raw_before

      # Step back up to :file via ⌘E -> syncs edits into PDFEditorView + dirty_field_ids
      key(Keys.e, CMD)
      @test e.buf.view == :file
      fn_f = only(filter(f -> f.name == "full_name", v.state.doc.fields))
      ag_f = only(filter(f -> f.name == "agree", v.state.doc.fields))
      @test fn_f.value == "Alan Turing"
      @test ag_f.checked == true
      @test fn_f.id in v.dirty_field_ids
      @test ag_f.id in v.dirty_field_ids
      @test PDFViews.edited(v)

      # Save via Ladder's save_page!(e) -> persists valid binary PDF cleanly
      K.save_page!(e)
      frames()
      @test !PDFViews.edited(v)
      @test read(lvl_path, 5) == Vector{UInt8}("%PDF-")
      re = PDFBridge.inspect(lvl_path)
      @test only(filter(f -> f.name == "full_name", re.fields)).value == "Alan Turing"
      @test only(filter(f -> f.name == "agree", re.fields)).checked == true

      # Step to :hex and :bits cleanly, then return to :file
      K.file_level!(e, :hex)
      frames()
      @test e.buf.view == :hex
      @test K.readonly(e.buf)
      @test occursin("25 50 44 46", join(e.buf.lines[1:min(5, length(e.buf.lines))], '\n'))

      K.file_level!(e, :bits)
      frames()
      @test e.buf.view == :bits
      @test K.readonly(e.buf)
      @test !isempty(e.buf.lines)

      key(Keys.e, CMD)
      @test e.buf.view == :file
    end

    # -------------------------------------------------------------------------
    # 6. Phase 2 Direct Content Edit, Permanent Redaction, Flatten & Vision OCR
    # -------------------------------------------------------------------------
    @testset "6. Direct content edit, permanent redaction, flatten & Vision OCR" begin
      p2_path = joinpath(tmpdir, "phase2.pdf")
      PDFBridge.make_test_form(p2_path)
      K.open!(e, p2_path)
      frames()
      v = _pdf_view_for(e, p2_path)

      # Direct in-place text edit: "$100.00" -> "$250.00"
      spans1 = PDFViews.page_spans!(v, 1)
      inv_span = only(filter(s -> occursin("100.00", s.text), spans1))
      PDFViews.activate_text_edit!(v, 1, inv_span)
      frames()
      @test v.inline_editor isa PDFViews.PDFInlineInput
      PDFViews.inline_set_text!(v.inline_editor, replace(inv_span.text, "100.00" => "250.00"))
      PDFViews.commit_inline_edit!(v)
      @test length(v.state.doc.text_edits) == 1
      @test PDFViews.save!(v) == true
      frames()

      txt_after_edit, _ = PDFBridge.page_text(p2_path, 1)
      @test occursin("250.00", txt_after_edit)
      @test !occursin("100.00", txt_after_edit)

      # Permanent redaction over "123-45-6789"
      ssn_hits = PDFBridge.search(p2_path, "123-45-6789")
      @test !isempty(ssn_hits)
      ssn_rect = PDFDoc.union_rect(ssn_hits[1].quads)
      PDFCmd.mark_redaction!(v.state, PDFDoc.Redaction(page=1, rect=ssn_rect, color="#000000", label="REDACTED"))
      @test length(v.state.doc.redactions) == 1
      @test PDFViews.apply_redactions_now!(v) == true
      frames()

      txt_after_red, _ = PDFBridge.page_text(p2_path, 1)
      @test !occursin("123-45-6789", txt_after_red)
      @test isempty(PDFBridge.search(p2_path, "123-45-6789"))
      @test isempty(v.state.doc.redactions)

      # Flatten copy: 0 widgets & 0 annotations, filled text stays visible
      PDFCmd.set_field!(v.state, "full_name", "Flattened Reader")
      PDFCmd.add_annot!(v.state, PDFDoc.Annot(
        kind=:freetext, page=1, rect=PDFDoc.Rect(340, 620, 160, 26),
        text="Baked Banner", color="#111111"
      ))
      flat_out = joinpath(tmpdir, "phase2_flattened.pdf")
      res_flat = PDFViews.flatten_copy!(v; out_path=flat_out)
      @test res_flat == abspath(flat_out)
      @test isfile(flat_out)
      fdoc = PDFBridge.inspect(flat_out)
      @test isempty(fdoc.fields)
      @test isempty(fdoc.annotations)
      @test occursin("Flattened Reader", fdoc.page_texts[1])
      @test occursin("Baked Banner", fdoc.page_texts[1])
      PDFViews.save!(v)

      # Apple Vision OCR async job via run_ocr_async! + poll_background!
      scan_path = joinpath(tmpdir, "scanned_ocr.pdf")
      # Where the system can't find words in a picture, this says what it would find in the scan
      if Pdfium.used() && Engine.word_finder() === nothing
        Engine.FIND_WORDS[] = (pixels, w, h) -> [("SCANNED RECEIPT", 0.12w, 0.18h, 0.55w, 0.035h), ("TOTAL 42.50", 0.12w, 0.27h, 0.38w, 0.035h)]
      end
      PDFBridge.make_scanned_fixture(scan_path)
      @test isempty(strip(PDFBridge.page_text(scan_path, 1)[1]))
      K.open!(e, scan_path)
      frames()
      v_scan = _pdf_view_for(e, scan_path)

      @test PDFViews.run_ocr_async!(v_scan) == true
      @test v_scan.bg_job !== nothing
      deadline = time() + 60.0
      while v_scan.bg_job !== nothing && time() < deadline
        PDFViews.poll_background!(v_scan)
        frame(w)
        sleep(0.05)
      end
      @test v_scan.bg_job === nothing
      ocr_txt, ocr_spans = PDFBridge.page_text(scan_path, 1)
      @test occursin("RECEIPT", uppercase(ocr_txt))
      @test !isempty(ocr_spans)
      @test !isempty(PDFBridge.search(scan_path, "RECEIPT"))
    end

    # -------------------------------------------------------------------------
    # 7. Unsaved Close Guard (CloseAsk) & Cleanup
    # -------------------------------------------------------------------------
    @testset "7. Unsaved close guard (CloseAsk) & close_pdfs! cleanup" begin
      guard_path = joinpath(tmpdir, "close_guard.pdf")
      PDFBridge.make_test_form(guard_path)
      e_g, w_g, drv_g = open_window(guard_path)
      v_g = _pdf_view_for(e_g, guard_path)

      # Clean PDF closes freely
      @test isempty(K.unsaved_pdfs(e_g))
      @test K.closes!(e_g, w_g) == true

      # Case A: committed visual edit blocks close without mutating v_g.state
      PDFCmd.set_field!(v_g.state, "full_name", "Dirty Visual")
      undo_len_before = length(v_g.state.undo)
      @test K.closes!(e_g, w_g) == false
      drv_g.frames()
      @test !isempty([p for p in popups(w_g) if p.key == :close_ask])
      @test length(v_g.state.undo) == undo_len_before
      close_popup!(w_g, :close_ask)
      PDFViews.save!(v_g)
      @test K.closes!(e_g, w_g) == true

      # Case B: uncommitted inline edit blocks close WITHOUT prematurely committing it
      fn_g = only(filter(f -> f.name == "full_name", v_g.state.doc.fields))
      PDFViews.activate_field!(v_g, fn_g)
      drv_g.frames()
      PDFViews.inline_set_text!(v_g.inline_editor, "Uncommitted Typing")
      @test !PDFViews.edited(v_g)
      @test v_g.inline_editor !== nothing
      @test K.closes!(e_g, w_g) == false
      # Check that closes! + CloseAsk inspection didn't side-effect v_g.state or clear inline_editor
      @test !PDFViews.edited(v_g)
      @test fn_g.value == "Dirty Visual"
      @test v_g.inline_editor !== nothing
      close_popup!(w_g, :close_ask)
      PDFViews.cancel_inline_edit!(v_g)
      @test K.closes!(e_g, w_g) == true

      # Case C: dirty :text buffer blocks close, and save_and_close! saves & closes cleanly
      K.file_level!(e_g, :text)
      drv_g.frames()
      fn_l = findfirst(l -> startswith(l, "full_name:"), e_g.buf.lines)
      @test fn_l !== nothing
      K.edit!(e_g.buf, (fn_l, 0), K.line_end(e_g.buf, fn_l), "full_name: Saved On Close")
      @test K.dirty(e_g.buf)
      @test K.closes!(e_g, w_g) == false
      drv_g.frames()
      asked = only(p for p in popups(w_g) if p.key == :close_ask).content
      K.save_and_close!(asked)
      @test isempty(asked.problem)
      @test isempty(K.unsaved_pdfs(e_g))
      @test isempty(K.pdfs(e_g))
      @test read(guard_path, 5) == Vector{UInt8}("%PDF-")
      re_g = PDFBridge.inspect(guard_path)
      @test only(filter(f -> f.name == "full_name", re_g.fields)).value == "Saved On Close"

      # Explicit close_pdfs!(e) frees caches and removes all (:pdf_editor, ...) nodes
      e_c, w_c, drv_c = open_window(guard_path)
      v_c = _pdf_view_for(e_c, guard_path)
      @test !isempty(K.pdfs(e_c))
      K.close_pdfs!(e_c)
      @test isempty(K.pdfs(e_c))
      @test !any(k -> k isa Tuple && length(k) == 2 && k[1] === :pdf_editor, keys(e_c.nodes))
      @test isempty(v_c.cache.tiles)
      @test isempty(v_c.cache.thumbs)
      @test isempty(v_c.cache.loaded_images)
      close(w_c)
    end

    # -------------------------------------------------------------------------
    # 8. Built-in Agent Tools (pdf/agent.jl via Offer & Repls.run_code)
    # -------------------------------------------------------------------------
    @testset "8. Built-in agent tools via Offer & Repls.run_code" begin
      ag_path = joinpath(tmpdir, "agent_doc.pdf")
      PDFBridge.make_test_form(ag_path)
      K.open!(e, ag_path)
      frames()

      shown = K.agent_shown(e)
      @test shown isa PDFViews.PDFEditorView
      @test abspath(shown.path) == abspath(ag_path)

      g = Offer.guide(shown)
      @test occursin("info(shown)", g)
      @test occursin("form_fields(shown", g)
      @test occursin("fill_fields!(shown", g)
      @test occursin("highlight!(shown", g)
      @test occursin("place_signature!(shown", g)
      @test occursin("rotate_page!(shown", g)
      @test occursin("flatten_save!(shown", g)
      @test occursin("undo!(shown)", g)
      @test occursin("save!(shown)", g)

      st0 = Offer.status(shown)
      @test occursin(basename(ag_path), st0)
      @test occursin("page 1 of 2", st0)
      @test occursin("0/7 form fields filled", st0)
      @test occursin("saved", st0)

      # Repl with ask -> false proves all offered PDF tools run cleanly without sandbox prompts
      r = Repls.Repl("TestPDF", tmpdir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)
      try
        out, failed = Repls.run_code(r, "meta = info(shown); (length(meta.pages), meta.field_count, meta.edited)")
        @test !failed && out == "(2, 7, false)"

        out, failed = Repls.run_code(r, "fs = form_fields(shown); [f.name for f in fs]")
        @test !failed && occursin("full_name", out) && occursin("country", out)

        # fill_fields! batches multiple field updates into one undo step
        out, failed = Repls.run_code(r, """
          res = fill_fields!(shown, Dict("full_name" => "Agent Ada", "agree" => true, "country" => "Canada"))
          (length(res.filled), isempty(res.skipped))
        """)
        @test !failed && out == "(3, true)"
        @test occursin("unsaved changes", Offer.status(shown))

        # Single undo! reverses ALL 3 fields from fill_fields!
        out, failed = Repls.run_code(r, """
          u = undo!(shown)
          fs = Dict(f.name => (f.value, f.checked) for f in form_fields(shown))
          (u, fs["full_name"][1], fs["agree"][2], fs["country"][1])
        """)
        @test !failed && out == "(true, \"\", false, \"\")"

        # Redo restores all 3 fields cleanly
        out, failed = Repls.run_code(r, "redo!(shown)")
        @test !failed && out == "true"

        # highlight!, place_signature!, rotate_page!
        out, failed = Repls.run_code(r, """
          h = highlight!(shown, 1, "Public Header"; note="Agent review")
          s = place_signature!(shown, 1, 145, 290, 180, 36; profile_path=$(repr(profile_path)))
          rot = rotate_page!(shown, 2, 90)
          (h.kind, s.kind, rot.rotation)
        """)
        @test !failed && out == "(:highlight, :signature, 90)"

        # flatten_save! writes a read-only flattened PDF with 0 widgets & 0 annotations
        ag_flat = joinpath(tmpdir, "agent_flat.pdf")
        out, failed = Repls.run_code(r, "flatten_save!(shown, $(repr(ag_flat)))")
        @test !failed && isfile(ag_flat)
        ag_fdoc = PDFBridge.inspect(ag_flat)
        @test isempty(ag_fdoc.fields)
        @test isempty(ag_fdoc.annotations)
        @test occursin("Agent Ada", ag_fdoc.page_texts[1])

        # save! persists everything to disk
        out, failed = Repls.run_code(r, "save!(shown)")
        @test !failed && out == "true"
        @test occursin("saved", Offer.status(shown))
        @test !occursin("unsaved", Offer.status(shown))

        re_ag = PDFBridge.inspect(ag_path)
        @test only(filter(f -> f.name == "full_name", re_ag.fields)).value == "Agent Ada"
        @test only(filter(f -> f.name == "agree", re_ag.fields)).checked == true
        @test only(filter(f -> f.name == "country", re_ag.fields)).value == "Canada"
        @test re_ag.pages[2].rotation == 90
        @test any(a -> a.kind == :highlight, re_ag.annotations)
        @test any(a -> a.kind == :signature && !isempty(a.strokes), re_ag.annotations)

        # Path confinement & sandbox-escape negative tests
        outside_abs = joinpath(homedir(), ".ladder_pdf_agent_escape_probe.pdf")
        outside_rel = joinpath(fill("..", 12)..., "etc", "hosts")
        sym_file_escape = joinpath(tmpdir, "sym_escape_file.pdf")
        sym_dir_escape = joinpath(tmpdir, "sym_escape_dir")
        sym_dangling_escape = joinpath(tmpdir, "sym_dangling_escape.pdf")
        sym_self = joinpath(tmpdir, "sym_self.pdf")
        symlink("/etc/hosts", sym_file_escape)
        symlink("/etc", sym_dir_escape)
        symlink(outside_abs, sym_dangling_escape)
        symlink(ag_path, sym_self)

        # Reject escapes outside PDF dir & tempdir() via absolute path, ../ traversal, and symlinks
        for bad_out in (outside_abs, outside_rel, sym_dangling_escape, joinpath(sym_dir_escape, "escaped.pdf"), "bad\0name.pdf", "")
          _, f1 = Repls.run_code(r, "extract_pages!(shown, [1], $(repr(bad_out)))")
          @test f1
          _, f2 = Repls.run_code(r, "compress!(shown, $(repr(bad_out)))")
          @test f2
          _, f3 = Repls.run_code(r, "flatten_save!(shown, $(repr(bad_out)))")
          @test f3
        end
        @test !isfile(outside_abs)

        for bad_in in ("/etc/hosts", outside_rel, sym_file_escape, joinpath(sym_dir_escape, "hosts"))
          _, fm = Repls.run_code(r, "merge_pdf!(shown, $(repr(bad_in)))")
          @test fm
          _, fp = Repls.run_code(r, "fill_from_profile!(shown; profile_path=$(repr(bad_in)))")
          @test fp
          _, fs = Repls.run_code(r, "place_signature!(shown, 1, 100, 100, 120, 40; profile_path=$(repr(bad_in)))")
          @test fs
        end

        # Reject :image signature whose image_path escapes allowed roots
        bad_img_prof = joinpath(tmpdir, "bad_img_profile.md")
        write(bad_img_prof, """
        # PDF Profile

        ## Signatures

        ### EvilImg
        ```pdf-signature
        kind: image
        path: /etc/hosts
        ```
        """)
        _, fimg = Repls.run_code(r, "place_signature!(shown, 1, 100, 100, 120, 40; name=\"EvilImg\", profile_path=$(repr(bad_img_prof)))")
        @test fimg

        # Reject overwriting the open PDF in place (directly or via symlink)
        for self_target in (ag_path, basename(ag_path), sym_self)
          out_e, fe = Repls.run_code(r, "extract_pages!(shown, [1], $(repr(self_target)))")
          @test fe && occursin("overwrite", lowercase(out_e))
          out_c, fc = Repls.run_code(r, "compress!(shown, $(repr(self_target)))")
          @test fc && occursin("overwrite", lowercase(out_c))
          out_f, ff = Repls.run_code(r, "flatten_save!(shown, $(repr(self_target)))")
          @test ff && occursin("overwrite", lowercase(out_f))
        end

        # Reject non-finite (NaN / Inf) numeric inputs cleanly
        for bad_call in (
          "place_text!(shown, 1, NaN, 100, \"hi\")",
          "place_text!(shown, 1, 100, 100, \"hi\"; width=Inf)",
          "place_check!(shown, 1, Inf, 100)",
          "place_signature!(shown, 1, 100, 100, NaN, 40; profile_path=$(repr(profile_path)))",
          "add_note!(shown, 1, -Inf, 100, \"hi\")",
          "add_stamp!(shown, 1, 100, NaN, \"APPROVED\")",
          "highlight!(shown, 1, [(NaN, 100, 50, 12)])",
          "edit_text!(shown, 1, (100, 100, Inf, 12), \"x\")",
          "redact!(shown, 1, [(100, NaN, 50, 12)])",
          "compress!(shown, $(repr(joinpath(tmpdir, "bad_comp.pdf"))); dpi=NaN)",
          "compress!(shown, $(repr(joinpath(tmpdir, "bad_comp.pdf"))); quality=Inf)",
        )
          _, fbad = Repls.run_code(r, bad_call)
          @test fbad
        end
      finally
        Repls.close!(r)
      end
    end
  finally
    PDFForms.PROFILE_PATH[] = saved_profile_path
    for ed in open_editors
      try K.close_pdfs!(ed) catch end
    end
    for win in open_windows
      try close(win) catch end
    end
    rm(tmpdir; recursive=true, force=true)
  end
end
