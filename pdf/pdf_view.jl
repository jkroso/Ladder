# Interactive PDF editor integration for Ladder (`PDFFile`, host hooks, `⌘E` structured
# `:text` level, inline `small_editor` fields, lifecycle, and command palette actions).
#
# A `.pdf` file opens directly into Ladder's interactive PDF editor (`pdf/view.jl`),
# covering the page's whole space and showing the file path in its top toolbar.
# Pressing ⌘E steps down to the editable structured `:text` representation of the
# PDF's form fields and page text (`PDFDoc.format_structured_text`). Edits made to
# `## Form Fields` in `:text` mode sync cleanly back into `PDFEditorView` on stepping
# back up (`⌘E`) or saving (`⌘S`) — and Ladder's plain-text `save!(b::Buffer)` is
# guarded via `writes(b)` so a binary `.pdf` is NEVER overwritten with plain text.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border radius px Box Row Alignment width height SemanticUI describe window_of focus handled hittest rect cursor redraw_in! with_theme theme
@use "github.com/jkroso/URI.jl/FS" => FS
@use Colors: @colorant_str, RGBA
@use "../files/pictures" pdf_page pdf_part
@use "./document" => PDFDoc
@use "./commands" => PDFCmd
@use "./bridge" => PDFBridge
@use "./forms" => PDFForms
@use "./view" => PDFViews
@use "../base" exports...
@use "../additions" exports...
@use "../agent/window" WINDOW_ROUND agent_shows page_card_round with_colours
@use "../code/levels_view" page_levels

export PDFFile, PDFFieldEditor, PDFFieldStyle, pdf_page, pdf_part,
       flatten_pdf_copy!, run_ocr_on_pdf!, compress_pdf_cmd!,
       fill_pdf_form_from_profile!, detect_flat_form_fields!, open_pdf_autofill_profile!

const PDFFile = Union{FS.File{:pdf},FS.File{:PDF}}

# Register every icon used by `pdf/view.jl` so built `Ladder.app` preloads them cleanly.
const PDF_ICONS = (
  "arrow-clockwise", "arrow-counterclockwise", "arrow-right",
  "check", "check2-square", "chevron-down", "chevron-left", "chevron-right", "chevron-up",
  "circle", "copy", "dash", "download", "exclamation-triangle",
  "file-earmark", "file-earmark-arrow-down", "file-earmark-pdf", "file-earmark-text",
  "image", "input-cursor-text", "layout-sidebar", "lock",
  "pen", "pencil", "person", "plus", "save", "search", "sliders",
  "square", "sticky", "stopwatch", "trash", "type", "ui-checks-grid", "x",
)
for _ic in PDF_ICONS
  _ic in BLOCK_ICONS || push!(BLOCK_ICONS, _ic)
end

const DEFAULT_PROFILE_FIELDS = (
  "Full Name",
  "Email",
  "Phone",
  "Address",
  "City",
  "State",
  "Postal Code",
  "Country",
  "Company",
  "Job Title",
  "Website",
)

const DEFAULT_PROFILE_TEMPLATE = """
# PDF Profile

## Autofill

> Type your details after each colon. **Fill with Profile** uses these values to autofill matching PDF form fields (leave any line blank to skip it).

- Full Name:
- Email:
- Phone:
- Address:
- City:
- State:
- Postal Code:
- Country:
- Company:
- Job Title:
- Website:

## Signatures
"""

"Ensure `path` exists and has starter autofill field prompts if its Autofill section is empty."
function _ensure_profile_template_file!(p::AbstractString)
  if !isfile(p)
    dir = dirname(p)
    isdir(dir) || mkpath(dir)
    write(p, DEFAULT_PROFILE_TEMPLATE)
    return p
  end
  prof = try
    PDFForms.load_profile(p)
  catch
    return p
  end
  if isempty(prof.fields)
    for k in DEFAULT_PROFILE_FIELDS
      prof.fields[k] = ""
      push!(prof.field_order, k)
    end
    PDFForms.save_profile(prof, p)
  end
  p
end

# ---------------------------------------------------------------------------
# Predicates & Tree Helpers
# ---------------------------------------------------------------------------

"True when `b` shows a `.pdf` file at any of its abstraction levels (`:file`, `:text`, `:hex`, `:bits`)."
pdf_page(b::Buffer) = b.view in FILE_VIEWS && lowercase(splitext(b.path)[2]) == ".pdf" && isfile(b.path)

"True when the page of `e` currently shows a `.pdf` file directly in `PDFEditorView`."
pdf_shown(e) = e.buf.view == :file && hosted(e) === nothing && pdf_page(e.buf)

function _in_node(node, target)::Bool
  n = node
  while n !== nothing
    n === target && return true
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  false
end

function _pdf_editor(node)
  n = node
  while n !== nothing
    n isa Editor && return n
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  nothing
end

"Look up an open `PDFEditorView` for `path` in `e` (matching exact or `abspath`)."
function _find_pdf_view(e, path::AbstractString)
  p = String(path)
  v = get(e.nodes, (:pdf_editor, p), nothing)
  v isa PDFViews.PDFEditorView && return v
  ap = abspath(p)
  v = get(e.nodes, (:pdf_editor, ap), nothing)
  v isa PDFViews.PDFEditorView && return v
  for (key, node) in e.nodes
    if key isa Tuple && length(key) == 2 && key[1] === :pdf_editor && node isa PDFViews.PDFEditorView
      abspath(node.path) == ap && return node
    end
  end
  nothing
end

"""
Return the cached `PDFViews.PDFEditorView` for `path` in `e`.
Loads on first access, automatically reloads if the file changed on disk while unmodified,
and manages keyboard focus between the PDF editor and Ladder popups.
"""
@def mutable struct PDFTickState
  active::Bool = false
end

function pdf_part(e, path::AbstractString)
  p = String(path)
  v = node!(() -> PDFViews.PDFEditorView(path=p), e, (:pdf_editor, p))
  state_of(e, PDFTickState).active = true
  if v.state === nothing && isfile(p)
    PDFViews.load!(v)
  elseif v.state !== nothing && isfile(p) && !PDFViews.edited(v)
    mt = Float64(mtime(p))
    mt != v.disk_mtime && PDFViews.reload!(v)
  end
  w = window_of(e)
  if w !== nothing
    (w.focus === e || w.focus === nothing) && e.popup == :none && focus(v)
    e.popup != :none && _in_node(w.focus, v) && focus(e)
  end
  v
end

function _ensure_pdf_view!(e, path::AbstractString)
  p = String(path)
  v = _find_pdf_view(e, p)
  if v === nothing
    v = node!(() -> PDFViews.PDFEditorView(path=p), e, (:pdf_editor, p))
  end
  state_of(e, PDFTickState).active = true
  if v.state === nothing && isfile(p)
    PDFViews.load!(v)
  end
  v
end

# ---------------------------------------------------------------------------
# Native Ladder Inline Text Editor (`PDFFieldEditor` wrapping `small_editor`)
# ---------------------------------------------------------------------------

"Cached layout key for a `PDFFieldEditor`'s `small_editor`."
@def mutable struct PDFFieldStyle
  key::Union{Nothing,Tuple} = nothing
end

"""
Inline text editor for PDF form fields, FreeText annotations, and direct text edits,
wrapping Ladder's `small_editor` for full multiline support, selection, copy/paste,
and undo/redo inside PDF overlays.
"""
@def mutable struct PDFFieldEditor <: SemanticUI
  sub::Any = nothing
  multiline::Bool = false
  font_size::Float64 = 12.0
  align::Symbol = :left
  last_text::String = ""
  on_change::Any = nothing
  on_commit::Any = nothing
  on_tab::Any = nothing
  on_escape::Any = nothing
  took::Bool = false
end

function PDFFieldEditor(text::AbstractString, multiline::Bool, font_size::Float64, align::Symbol;
                        on_change=nothing, on_commit=nothing, on_tab=nothing, on_escape=nothing)
  s = replace(String(text), "\r\n" => "\n", '\r' => '\n')
  lines = String.(split(s, '\n'))
  buf = Buffer(lines=lines, view=:code, lang=CELL_LANG)
  buf.caret = buf.anchor = line_end(buf, length(lines))
  f = PDFFieldEditor(
    multiline=multiline,
    font_size=max(4.0, Float64(font_size)),
    align=align,
    last_text=join(lines, '\n'),
    on_change=on_change,
    on_commit=on_commit,
    on_tab=on_tab,
    on_escape=on_escape,
  )
  f.sub = small_editor(f, buf)
  f
end

function _follow_pdf_field!(f::PDFFieldEditor)
  sub = f.sub
  host = _pdf_editor(f)
  host === nothing || follow_host!(sub, host)
  sub.numbers = sub.shade = false
  sub.guide = 0
  sub.wrap = f.multiline
  # Match the edited PDF span's family/weight when editing baked PDF text
  span = (f.parent isa PDFViews.PDFEditorView) ? f.parent.active_text_edit_span : nothing
  fam = SANS
  wt = 400
  if span !== nothing && !isempty(span.font_name)
    low = lowercase(span.font_name)
    if occursin("courier", low) || occursin("mono", low) || occursin("consol", low)
      fam = MONO
    elseif occursin("times", low) || occursin("serif", low) || occursin("georgia", low) || occursin("garamond", low)
      fam = SERIF
    end
    if occursin("bold", low) || occursin("black", low) || occursin("heavy", low)
      wt = 700
    elseif occursin("medium", low) || occursin("semibold", low)
      wt = 500
    end
  end
  sub.font, sub.look, sub.weight = fam, :own, wt
  cs = sub.code_scale > 0 ? sub.code_scale : CODE_SCALE
  sub.zoom = clamp(f.font_size, 4.0, 96.0) / (num(TEXT_SIZE) * cs)
  key = (sub.zoom, sub.font, sub.weight, sub.wrap, cs)
  style = state_of(sub, PDFFieldStyle)
  style.key == key || (style.key = key; empty!(sub.flows))
  f
end

describe(f::PDFFieldEditor) = begin
  sub = f.sub
  cur = PDFViews.inline_text(f)
  if cur != f.last_text
    f.last_text = cur
    f.on_change === nothing || f.on_change(cur)
  end
  _follow_pdf_field!(f)
  w = window_of(f)
  on = w !== nothing && w.focus === sub
  b = sub.buf
  on || (b.anchor = b.caret)

  r = rect(f)
  parent_w = (f.parent isa PDFViews.PDFEditorView && f.parent.inline_bounds[3] > 0.0) ? px(f.parent.inline_bounds[3]) : 160px
  wide = r !== nothing && r.width > 10px ? r.width : parent_w
  # Single-line PDF text edits must never reflow/wrap when entering edit mode.
  room = max(wide - 6px, 12px)
  layout_w = f.multiline ? room : max(room, 4000px)
  # Render on crisp white PDF paper with dark PAPER ink regardless of dark mode.
  with_colours(PAPER) do
    layout!(sub, layout_w)
    tall = isempty(sub.layout) ? px(clamp(f.font_size, 4.0, 96.0) * 1.25) : lowest(sub, sub.layout)
    with_theme(unscaled(theme(f))) do
      doc_node = Row(fixed(room), height(tall), Alignment.Start, clip_x=true, node!(Document, sub, :document))
      Box(width(grow=grow), height(grow=grow),
          padding(2px, 0px),
          f.multiline ? Alignment.Start : Alignment.Center,
          justify=(f.align == :center ? Alignment.Center : f.align == :right ? Alignment.End : Alignment.Start),
          background(RGBA(1.0, 1.0, 1.0, 1.0)),
          border(1px, :solid, colorant"rgb(26,115,232)"),
          radius(2px),
          clip=true,
          doc_node)
    end
  end
end

cursor(::PDFFieldEditor) = :ibeam
focus(f::PDFFieldEditor) = focus(f.sub)

onkey(f::PDFFieldEditor, ev::KeyPress{Keys.mouse_left}) = begin
  hittest(ev.window) === f && press!(f.sub, ev.window.mouse)
  focus(f.sub)
  handled
end
onkey(::PDFFieldEditor, ::KeyRelease{Keys.mouse_left}) = handled
onkey(f::PDFFieldEditor, ::KeyPress) = f.took ? (f.took = false; handled) : nothing

owner_key!(f::PDFFieldEditor, sub, w, K, command, select) = begin
  if K == Keys.enter
    if (!f.multiline && (unmodified(w) || only_held(w, Keys.shft))) || only_held(w, Keys.cmd)
      f.took = false
      f.on_commit === nothing || f.on_commit(PDFViews.inline_text(f))
      return handled
    end
    f.took = true
    return :text
  elseif K == Keys.tab && (unmodified(w) || only_held(w, Keys.shft))
    f.took = false
    delta = only_held(w, Keys.shft) ? -1 : 1
    f.on_tab === nothing || f.on_tab(delta)
    return handled
  elseif K == Keys.escape && unmodified(w)
    f.took = false
    f.on_escape === nothing || f.on_escape()
    return handled
  end
  if command === nothing
    f.took = true
    return :text
  end
  b = sub.buf
  if command == :undo && isempty(b.undo)
    v = f.parent
    if v isa PDFViews.PDFEditorView
      PDFViews.commit_inline_edit!(v)
      PDFViews.undo!(v)
      focus(v)
      f.took = true
      return handled
    end
    f.took = false
    return nothing
  elseif command == :redo && isempty(b.redo)
    v = f.parent
    if v isa PDFViews.PDFEditorView
      PDFViews.commit_inline_edit!(v)
      PDFViews.redo!(v)
      focus(v)
      f.took = true
      return handled
    end
    f.took = false
    return nothing
  end
  if command_kind(command) == :window || command in (:commands, :find, :find_next, :find_last, :plain, :slides, :forward)
    f.took = false
    return nothing
  end
  f.took = true
  :text
end

PDFViews.inline_text(ed::PDFFieldEditor)::String = join(ed.sub.buf.lines, '\n')
PDFViews.inline_set_text!(ed::PDFFieldEditor, s::AbstractString) = begin
  norm = replace(String(s), "\r\n" => "\n", '\r' => '\n')
  b = ed.sub.buf
  edit!(b, (1, 0), line_end(b, length(b.lines)), norm)
  empty!(b.undo)
  empty!(b.redo)
  b.caret = b.anchor = line_end(b, length(b.lines))
  ed.last_text = join(b.lines, '\n')
  ed
end
PDFViews.inline_focus!(ed::PDFFieldEditor) = focus(ed.sub)
PDFViews.inline_is_focused(ed::PDFFieldEditor, w)::Bool = w !== nothing && (w.focus === ed || w.focus === ed.sub)

function PDFViews.new_inline_editor(v::PDFViews.PDFEditorView, text::AbstractString, multiline::Bool,
                                    font_size::Float64, align::Symbol;
                                    on_change=nothing, on_commit=nothing,
                                    on_tab=nothing, on_escape=nothing)
  # Use PDFInlineInput (exact PDF font family, size, color, and baseline) for baked PDF text edits
  # so switching a PDF text node into edit mode never changes font or shifts pixels.
  if _pdf_editor(v) === nothing || (!multiline && v.active_text_edit_span !== nothing)
    sp = v.active_text_edit_span
    fam = sp === nothing ? SANS : PDFViews._pdf_span_font_family(sp.font_name)
    col = (sp === nothing || isempty(strip(sp.color))) ? colorant"rgb(20,20,24)" : PDFViews._hex_to_rgba(sp.color)
    return PDFViews.PDFInlineInput(text, multiline, font_size, align;
                                   font_family=fam, color=col,
                                   on_change=on_change, on_commit=on_commit,
                                   on_tab=on_tab, on_escape=on_escape)
  end
  PDFFieldEditor(text, multiline, font_size, align;
                 on_change=on_change, on_commit=on_commit,
                 on_tab=on_tab, on_escape=on_escape)
end

# ---------------------------------------------------------------------------
# Ladder Page & Host Chrome Hooks
# ---------------------------------------------------------------------------

page_view(e, o::PDFFile) = pdf_part(e, string(o.path))
page_fills(e, ::PDFFile) = true
page_covers(e, ::PDFFile) = true
crumb_in_page(e, ::PDFFile) = true
page_edited(e, o::PDFFile) = (v = _find_pdf_view(e, string(o.path)); v !== nothing && (PDFViews.edited(v) || _has_dirty_inline_edit(v)))

PDFViews.file_part(v::PDFViews.PDFEditorView, room, ground) = begin
  e = _pdf_editor(v)
  e !== nothing && crumb_in_page(e) ? page_crumb(e, room, ground) :
    invoke(PDFViews.file_part, Tuple{Any,Any,Any}, v, room, ground)
end

PDFViews.corner_room(v::PDFViews.PDFEditorView) = (e = _pdf_editor(v); e !== nothing && crumb_in_page(e) ? bar_corner(e) : 0px)

PDFViews.button_line(v::PDFViews.PDFEditorView) = (e = _pdf_editor(v); e !== nothing && crumb_in_page(e) && under_bar(e) == 0px ? TOPBAR_H / 2 : nothing)

# The top bar has the ladder of Ladder's top bar, as tall as its buttons. A click on the ladder goes down to the PDF's text.
PDFViews.levels_button(v::PDFViews.PDFEditorView) = (e = _pdf_editor(v); e === nothing ? nothing : page_levels(e, 26px))

PDFViews.edge_rounds(v::PDFViews.PDFEditorView) = begin
  e = _pdf_editor(v)
  (e !== nothing && crumb_in_page(e)) || return nothing
  agent_shows(e) && return ((l, r) = page_card_round(e); (l, r, r, l))
  e.full_screen ? nothing : ntuple(_ -> WINDOW_ROUND, 4)
end

function PDFViews.open_profile_file!(v::PDFViews.PDFEditorView, path::AbstractString)
  p = abspath(String(path))
  _ensure_profile_template_file!(p)
  e = _pdf_editor(v)
  if e !== nothing
    open!(e, p)
  else
    PDFViews.notify_user!(v, "Profile file: $(p)")
  end
  nothing
end

function PDFViews.notify_user!(v::PDFViews.PDFEditorView, msg::AbstractString;
                               duration::Float64=3.0,
                               action_label::AbstractString="",
                               action=nothing)
  PDFViews._set_status_toast!(v, msg; duration=duration, action_label=action_label, action=action)
  nothing
end

# ---------------------------------------------------------------------------
# Ladder of Abstraction (`⌘E`: `:file` ↔ `:text` ↔ `:hex` ↔ `:bits`)
# ---------------------------------------------------------------------------

function _structured_lines_for_doc(doc::PDFDoc.Document)::Vector{String}
  txt = PDFDoc.format_structured_text(doc)
  norm = replace(txt, "\r\n" => "\n", '\r' => '\n')
  String.(split(norm, '\n'))
end

function _apply_structured_updates_to_view!(v::PDFViews.PDFEditorView,
                                            updates::AbstractDict{<:AbstractString,<:AbstractString})::Int
  v.state === nothing && return 0
  isempty(updates) && return 0
  before = Dict{String,Tuple{String,Bool}}(f.id => (f.value, f.checked) for f in v.state.doc.fields)
  n = PDFCmd.apply_structured_updates!(v.state, updates)
  if n > 0
    for f in v.state.doc.fields
      prev = get(before, f.id, nothing)
      if prev === nothing || prev != (f.value, f.checked)
        f.synthetic || push!(v.dirty_field_ids, f.id)
      end
    end
    redraw_in!(v, 0)
  end
  n
end

"Build an editable `:text` Buffer for the PDF at `path`, preferring any open `PDFEditorView`'s live doc."
function pdf_text_look(path::AbstractString)
  p = String(path)
  ap = abspath(p)
  doc = nothing
  for ed in editors
    v = _find_pdf_view(ed, p)
    if v !== nothing && v.state !== nothing
      if !PDFViews.edited(v) && !_has_dirty_inline_edit(v) && isfile(p) && Float64(mtime(p)) != v.disk_mtime
        PDFViews.reload!(v)
      else
        PDFViews.commit_inline_edit!(v)
      end
      if v.state !== nothing
        doc = v.state.doc
        break
      end
    end
  end
  if doc === nothing
    doc = try
      PDFBridge.inspect(ap)
    catch
      return Buffer(path=p, view=:file)
    end
  end
  lines = _structured_lines_for_doc(doc)
  b = Buffer(path=p, lines=lines, disk=copy(lines), told=copy(lines),
             view=:text, fixed=protected(p), about="Form fields & page text")
  b.sent = b.told
  b
end

"Sync edits from a PDF `:text` buffer back into its `PDFEditorView`."
function _sync_text_buffer_to_pdf!(e, b::Buffer)
  p = b.path
  updates = PDFDoc.parse_structured_updates(join(b.lines, '\n'))
  v = _find_pdf_view(e, p)
  if v === nothing && (dirty(b) || !isempty(updates))
    v = _ensure_pdf_view!(e, p)
  end
  if v !== nothing && v.state !== nothing
    _apply_structured_updates_to_view!(v, updates)
  end
  v
end

"Step between `:file`, `:text`, `:hex`, and `:bits` levels on a `.pdf` file."
function pdf_level!(e, view::Symbol)
  b = e.buf
  p = b.path
  prev = b.view
  prev == view && return e

  v = _find_pdf_view(e, p)

  if prev == :file && v !== nothing
    PDFViews.commit_inline_edit!(v)
  elseif prev == :text
    v = _sync_text_buffer_to_pdf!(e, b)
  end

  if view == :text
    doc = (v !== nothing && v.state !== nothing) ? v.state.doc :
          try PDFBridge.inspect(p) catch; nothing end
    if doc === nothing
      return e
    end
    lines = _structured_lines_for_doc(doc)
    b.lines = lines
    b.disk = copy(lines)
    b.told = copy(lines)
    b.sent = b.told
    b.fixed = protected(p)
    b.about = "Form fields & page text"
    b.view = :text
    b.caret = b.anchor = (1, 0)
    empty!(b.undo); empty!(b.redo)
    b.saved = b.version = (stamp[] += 1)
    e.scroll.offset = 0px
    focus(e)
  elseif view == :file
    b.lines = [""]
    b.about = ""
    b.view = :file
    b.caret = b.anchor = (1, 0)
    empty!(b.undo); empty!(b.redo)
    b.saved = b.version = (stamp[] += 1)
    e.scroll.offset = 0px
    v = _ensure_pdf_view!(e, p)
    redraw_in!(v, 0)
    w = window_of(e)
    w === nothing || focus(v)
  else
    # :hex or :bits
    shown = look(p, view)
    b.lines, b.about, b.view = shown.lines, shown.about, shown.view
    b.disk = shown.disk   # so that ⌘S writes only the bytes that you change there: see `save_bytes!`
    b.caret = b.anchor = (1, 0)
    empty!(b.undo); empty!(b.redo)
    b.saved = b.version = (stamp[] += 1)
    e.scroll.offset = 0px
    focus(e)
  end
  e
end

"Handle `⌘S` for an open PDF in either `:text` mode or `:file` mode. Returns `true` when handled."
function pdf_save_page!(e)::Bool
  b = e.buf
  if pdf_text(b)
    v = _ensure_pdf_view!(e, b.path)
    if v !== nothing && v.state !== nothing
      updates = PDFDoc.parse_structured_updates(join(b.lines, '\n'))
      _apply_structured_updates_to_view!(v, updates)
      if PDFViews.save!(v)
        READ[b.path] = isfile(b.path) ? mtime(b.path) : 0.0
        b.disk = copy(b.lines)
        b.saved = b.version
      end
    end
    return true
  elseif pdf_shown(e)
    v = _find_pdf_view(e, b.path)
    v === nothing || PDFViews.save!(v)
    return true
  end
  false
end

# ---------------------------------------------------------------------------
# Lifecycle (`pdfs`, `unsaved_pdfs`, `save_unsaved_pdf!`, `close_pdfs!`, `pdf_tick!`)
# ---------------------------------------------------------------------------

"True when `v` has an active uncommitted inline edit whose text differs from the underlying document."
function _has_dirty_inline_edit(v::PDFViews.PDFEditorView)::Bool
  ed = v.inline_editor
  (ed === nothing || v.state === nothing) && return false
  val = PDFViews.inline_text(ed)
  doc = v.state.doc
  if !isempty(v.active_field_id)
    idx = findfirst(f -> f.id == v.active_field_id, doc.fields)
    idx === nothing && return false
    return val != doc.fields[idx].value
  elseif !isempty(v.active_annot_id)
    idx = findfirst(a -> a.id == v.active_annot_id, doc.annotations)
    idx === nothing && return false
    return val != doc.annotations[idx].text
  elseif v.active_text_edit_span !== nothing
    return val != v.active_text_edit_span.text
  elseif !isempty(v.active_text_edit_id)
    idx = findfirst(t -> t.id == v.active_text_edit_id, doc.text_edits)
    idx === nothing && return false
    return val != doc.text_edits[idx].replacement
  end
  false
end

"Return the dirty `:text` Buffer for `path` in `e`, or `nothing`."
function _dirty_pdf_text_buffer(e, path::AbstractString)
  ap = abspath(String(path))
  for b in values(e.buffers)
    if pdf_text(b) && dirty(b) && abspath(b.path) == ap
      return b
    end
  end
  if pdf_text(e.buf) && dirty(e.buf) && abspath(e.buf.path) == ap
    return e.buf
  end
  nothing
end

"All `PDFEditorView` instances currently open in the window of `e`."
pdfs(e) = PDFViews.PDFEditorView[v for (key, v) in e.nodes if key isa Tuple && length(key) == 2 && key[1] === :pdf_editor && v isa PDFViews.PDFEditorView]

"""
Return open PDF editors or dirty PDF `:text` buffers in `e` that have unsaved changes.
Purely side-effect-free (safe to call every frame from `describe(a::CloseAsk)`):
detects committed edits, uncommitted inline `PDFFieldEditor` edits, and dirty `:text` buffers.
"""
unsaved_pdfs(e) = begin
  out = Any[]
  seen = Set{String}()
  for v in pdfs(e)
    if PDFViews.edited(v) || _has_dirty_inline_edit(v) || _dirty_pdf_text_buffer(e, v.path) !== nothing
      push!(out, v)
      isempty(v.path) || push!(seen, abspath(v.path))
    end
  end
  for b in values(e.buffers)
    if pdf_text(b) && dirty(b)
      ap = abspath(b.path)
      if !(ap in seen)
        push!(out, b)
        push!(seen, ap)
      end
    end
  end
  if pdf_text(e.buf) && dirty(e.buf)
    ap = abspath(e.buf.path)
    if !(ap in seen)
      push!(out, e.buf)
      push!(seen, ap)
    end
  end
  out
end

"""
Commit any active inline edit and sync any dirty `:text` buffer for `item`
(a `PDFEditorView` or PDF `:text` `Buffer`), save to disk, and mark matching `:text` buffers clean.
"""
function save_unsaved_pdf!(e, item)::Bool
  p = item.path
  v = item isa PDFViews.PDFEditorView ? item : _ensure_pdf_view!(e, p)
  (v === nothing || v.state === nothing) && return false
  PDFViews.commit_inline_edit!(v)
  tb = _dirty_pdf_text_buffer(e, p)
  if tb !== nothing
    updates = PDFDoc.parse_structured_updates(join(tb.lines, '\n'))
    _apply_structured_updates_to_view!(v, updates)
  end
  ok = PDFViews.save!(v)
  if ok
    mt = isfile(v.path) ? mtime(v.path) : 0.0
    ap = abspath(v.path)
    READ[v.path] = mt
    for b in values(e.buffers)
      if pdf_text(b) && abspath(b.path) == ap
        READ[b.path] = mt
        b.disk = copy(b.lines)
        b.saved = b.version
      end
    end
    if pdf_text(e.buf) && abspath(e.buf.path) == ap
      READ[e.buf.path] = mt
      e.buf.disk = copy(e.buf.lines)
      e.buf.saved = e.buf.version
    end
  end
  ok
end

"Close every `PDFEditorView` in `e` when its window closes (deleting by actual cache key)."
close_pdfs!(e) = begin
  for (key, v) in collect(e.nodes)
    if key isa Tuple && length(key) == 2 && key[1] === :pdf_editor && v isa PDFViews.PDFEditorView
      PDFViews.close!(v)
      delete!(e.nodes, key)
    end
  end
  nothing
end

"Release an unmodified PDF editor (with no running background job) when leaving its file, or clear tile caches if kept."
leave_pdf!(e, path) = begin
  isempty(path) && return nothing
  v = _find_pdf_view(e, path)
  v === nothing && return nothing
  if !PDFViews.edited(v) && v.bg_job === nothing
    PDFViews.close!(v)
    for (k, val) in collect(e.nodes)
      val === v && delete!(e.nodes, k)
    end
  else
    PDFViews.PDFRender.clear_cache!(v.cache)
    empty!(v.page_spans_cache)
  end
  nothing
end

"""
Maintain open PDF views in each frame: poll running background tasks (such as OCR)
and request redraws while active, return focus if a hidden PDF view still holds it,
and drop views whose file was deleted on disk (deleting by actual cache key).
"""
pdf_tick!(e) = begin
  ts = state_of(e, PDFTickState)
  ts.active || return nothing
  entries = Tuple{Any,PDFViews.PDFEditorView}[
    (key, v) for (key, v) in e.nodes
    if key isa Tuple && length(key) == 2 && key[1] === :pdf_editor && v isa PDFViews.PDFEditorView
  ]
  if isempty(entries)
    ts.active = false
    return nothing
  end
  shown_path = pdf_shown(e) ? e.buf.path : nothing
  shown = shown_path === nothing ? nothing : _find_pdf_view(e, shown_path)
  w = window_of(e)
  for (key, v) in entries
    if !isfile(v.path)
      w !== nothing && _in_node(w.focus, v) && focus(e)
      PDFViews.close!(v)
      delete!(e.nodes, key)
      continue
    end
    if v !== shown
      w !== nothing && _in_node(w.focus, v) && focus(e)
    end
    if PDFViews.poll_background!(v) || v.bg_job !== nothing
      redraw_in!(e, 0.05)
    end
  end
  nothing
end

# ---------------------------------------------------------------------------
# Command Palette Commands
# ---------------------------------------------------------------------------

function _current_pdf_view(e)
  pdf_page(e.buf) || return nothing
  _ensure_pdf_view!(e, e.buf.path)
end

"Save a flattened copy of the open PDF with all form fields and annotations baked into page content."
function flatten_pdf_copy!(e)
  v = _current_pdf_view(e)
  v === nothing && return nothing
  w = window_of(e)
  if w !== nothing && hasproperty(w, :glfw) && !isempty(w.glfw)
    dir0 = isempty(v.path) ? "" : dirname(v.path)
    stem0 = isempty(v.path) ? "document" : splitext(basename(v.path))[1]
    dest = PDFViews.choose_save_file(w, stem0 * "-flattened.pdf"; dir=dir0)
    dest === nothing && return nothing
    return PDFViews.flatten_copy!(v; out_path=dest)
  end
  PDFViews.flatten_copy!(v)
end

"Run Apple Vision OCR in the background on the open PDF to embed a searchable text layer."
function run_ocr_on_pdf!(e)
  v = _current_pdf_view(e)
  v === nothing && return false
  PDFViews.run_ocr_async!(v)
end

"Save a compressed copy of the open PDF while preserving crisp vector pages."
function compress_pdf_cmd!(e)
  v = _current_pdf_view(e)
  v === nothing && return nothing
  w = window_of(e)
  if w !== nothing && hasproperty(w, :glfw) && !isempty(w.glfw)
    dir0 = isempty(v.path) ? "" : dirname(v.path)
    stem0 = isempty(v.path) ? "document" : splitext(basename(v.path))[1]
    dest = PDFViews.choose_save_file(w, stem0 * "-compressed.pdf"; dir=dir0)
    dest === nothing && return nothing
    return PDFViews.compress_copy!(v; out_path=dest)
  end
  PDFViews.compress_copy!(v)
end

"Autofill empty form fields in the open PDF from `pdf-profile.md`."
function fill_pdf_form_from_profile!(e)
  v = _current_pdf_view(e)
  v === nothing && return 0
  PDFViews.fill_from_profile!(v)
end

"Detect blank lines and checkboxes on the current page of a flat (non-AcroForm) PDF."
function detect_flat_form_fields!(e)
  v = _current_pdf_view(e)
  v === nothing && return 0
  PDFViews.detect_flat_fields!(v)
end

"Open `pdf-profile.md` (creating a starter template if missing) to edit PDF autofill values and signatures."
function open_pdf_autofill_profile!(e)
  p = abspath(PDFForms.default_profile_path())
  _ensure_profile_template_file!(p)
  open!(e, p)
  p
end

add_command!(flatten_pdf_copy!, name=:flatten_pdf_copy,
             title="Flatten PDF Copy: bake form fields and annotations into page content")
add_command!(run_ocr_on_pdf!, name=:run_ocr_on_pdf,
             title="Run OCR on PDF: recognize scanned text via Apple Vision")
add_command!(compress_pdf_cmd!, name=:compress_pdf,
             title="Compress PDF: save a smaller copy while preserving vector pages")
add_command!(fill_pdf_form_from_profile!, name=:fill_pdf_form_from_profile,
             title="Fill PDF Form from Profile: autofill fields from pdf-profile.md")
add_command!(detect_flat_form_fields!, name=:detect_flat_form_fields,
             title="Detect Flat Form Fields: find blank lines and checkboxes on this page")
add_command!(open_pdf_autofill_profile!, name=:open_pdf_autofill_profile,
             title="Open PDF Autofill Profile: edit pdf-profile.md")

works_here(e, ::Union{Val{:flatten_pdf_copy},Val{:run_ocr_on_pdf},Val{:compress_pdf},
                      Val{:fill_pdf_form_from_profile},Val{:detect_flat_form_fields}}) = pdf_page(e.buf)
