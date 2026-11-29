# What Ladder's PDF editor says to an agent, and the functions that it offers
# the agent's Julia REPL (`agent/for_agents.jl`, `agent/repl.jl`).
#
# This module holds ONLY functions that an agent may call. The sandbox in
# `agent/repl.jl` adds `parentmodule(t.f)` to `r.context.also`, so every tool
# here is trusted Ladder code:
#   - Every read or mutation touching `PDFEditorView` runs on the main thread
#     via `on_main`.
#   - All file paths passed by the agent are canonically confined (resolving
#     symlinks and `..`) to the PDF's directory, `tempdir()`, or explicit
#     allowed profile roots, and never overwrite the open PDF in place.
#   - Every return value is a plain Julia value (NamedTuples, Strings, Numbers,
#     Bools, Vectors) — never live `SemanticUI` nodes or mutable `PDFDoc` structs.
#   - Multi-step mutations batch cleanly via `PDFCmd.batch!` so a single ⌘Z
#     undoes the whole operation.
#   - Never opens native `NSOpenPanel`/`NSSavePanel` dialogs.

@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "./document" => PDFDoc
@use "./commands" => PDFCmd
@use "./bridge" => PDFBridge
@use "./forms" => PDFForms
@use "./render" => PDFRender
@use "./content_edit" => ContentEdit
@use "./view" => PDFViews
@use "./view" PDFEditorView
@use "github.com/jkroso/UI.jl" window_of redraw_in!

# ---------------------------------------------------------------------------
# Internal Helpers (Main-Thread Guards, Path Confinement & Plain Serialization)
# ---------------------------------------------------------------------------

function _require_main_thread()
  Threads.threadid() == 1 || error("Internal helper must run on main thread")
  nothing
end

function _redraw!(v::PDFEditorView)
  _require_main_thread()
  window_of(v) === nothing || redraw_in!(v, 0)
  nothing
end

_rect_tuple(r::PDFDoc.Rect)::NTuple{4,Float64} = (Float64(r.x), Float64(r.y), Float64(r.w), Float64(r.h))

function _require_finite(val::Real, name::AbstractString)::Float64
  f = Float64(val)
  isfinite(f) || throw(ArgumentError("$(name) must be finite (got $(val))."))
  f
end

function _require_positive_finite(val::Real, name::AbstractString)::Float64
  f = _require_finite(val, name)
  f > 0.0 || throw(ArgumentError("$(name) must be positive (got $(val))."))
  f
end

function _require_doc(v::PDFEditorView; allow_locked::Bool=false)::PDFDoc.Document
  _require_main_thread()
  if v.state === nothing && !isempty(v.path) && isfile(v.path)
    PDFViews.load!(v)
  end
  v.state === nothing && error(isempty(v.error_message) ? "No PDF document is loaded." : v.error_message)
  doc = v.state.doc
  (!allow_locked && doc.locked) && error("PDF is password-locked. Unlock it before reading or modifying its contents.")
  doc
end

"Resolve `path` canonically, expanding symlinks on the longest existing ancestor (including dangling symlinks)."
function _canonical_path(path::AbstractString, depth::Int=0)::String
  depth > 40 && error("Too many symbolic link levels while resolving path.")
  p = abspath(String(path))
  if ispath(p)
    return realpath(p)
  end

  tail = String[]
  cur = p
  while !ispath(cur) && !islink(cur)
    parent = dirname(cur)
    parent == cur && break
    base = basename(cur)
    !isempty(base) && pushfirst!(tail, base)
    cur = parent
  end

  resolved_base = if islink(cur)
    pdir = dirname(cur)
    canon_pdir = ispath(pdir) ? realpath(pdir) : _canonical_path(pdir, depth + 1)
    link_target = readlink(cur)
    next_p = isabspath(link_target) ? link_target : joinpath(canon_pdir, link_target)
    _canonical_path(next_p, depth + 1)
  elseif ispath(cur)
    realpath(cur)
  else
    abspath(cur)
  end

  out = resolved_base
  for comp in tail
    if comp == ".."
      out = dirname(out)
    elseif comp != "." && !isempty(comp)
      out = joinpath(out, comp)
    end
  end
  normpath(out)
end

function _is_inside_dir(canon_path::String, canon_dir::String)::Bool
  base = rstrip(canon_dir, '/')
  isempty(base) && (base = "/")
  canon_path == base && return true
  prefix = base == "/" ? "/" : base * "/"
  startswith(canon_path, prefix)
end

"""
Resolve `path` relative to `base_dir` and verify its canonical real path stays within
`base_dir`, `tempdir()` (when `allow_temp=true`), or any directory in `extra_roots`.
Rejects empty paths, NUL bytes, `../` traversals, and symlinks pointing outside allowed roots.
"""
function _confined_path(base_dir::AbstractString, path::AbstractString;
                        allow_temp::Bool=true,
                        extra_roots::Vector{String}=String[],
                        must_exist::Bool=false)::String
  raw = String(path)
  occursin('\0', raw) && error("Path cannot contain NUL bytes.")
  s = strip(raw)
  isempty(s) && error("Path cannot be empty.")
  joined = isabspath(s) ? s : joinpath(String(base_dir), s)
  canon = _canonical_path(joined)

  roots = String[_canonical_path(base_dir)]
  allow_temp && push!(roots, _canonical_path(tempdir()))
  for er in extra_roots
    isempty(strip(er)) || push!(roots, _canonical_path(er))
  end

  any(r -> _is_inside_dir(canon, r), roots) ||
    error("Path '$(path)' escapes the PDF directory and allowed roots.")

  if must_exist && !ispath(canon)
    error("File not found: $(path)")
  end
  canon
end

function _confined_output_path(in_path::AbstractString, out_path::AbstractString)::String
  in_canon = _canonical_path(in_path)
  base_dir = dirname(abspath(String(in_path)))
  out_canon = _confined_path(base_dir, out_path; allow_temp=true, must_exist=false)
  out_canon == in_canon && error("Refusing to overwrite the open PDF in place; pass a different output path.")
  isdir(out_canon) && error("Output path cannot be an existing directory: $(out_path)")
  out_canon
end

function _check_page(doc::PDFDoc.Document, page::Integer)::Int
  n = length(doc.pages)
  pg = Int(page)
  (1 <= pg <= n) || throw(ArgumentError("Page $(pg) out of range 1:$(n)."))
  pg
end

function _coerce_rect(raw)::PDFDoc.Rect
  if raw isa PDFDoc.Rect
    return PDFDoc.normalize_rect(PDFDoc.Rect(
      _require_finite(raw.x, "rect.x"),
      _require_finite(raw.y, "rect.y"),
      _require_finite(raw.w, "rect.w"),
      _require_finite(raw.h, "rect.h"),
    ))
  elseif (raw isa Tuple || raw isa AbstractVector) && length(raw) == 4
    return PDFDoc.normalize_rect(PDFDoc.Rect(
      _require_finite(raw[1], "rect[1]"),
      _require_finite(raw[2], "rect[2]"),
      _require_finite(raw[3], "rect[3]"),
      _require_finite(raw[4], "rect[4]"),
    ))
  else
    throw(ArgumentError("Expected a rectangle (x, y, w, h), got $(repr(raw))."))
  end
end

function _coerce_rects(raw)::Vector{PDFDoc.Rect}
  if raw isa PDFDoc.Rect || (raw isa Tuple && length(raw) == 4 && all(x -> x isa Real, raw))
    r = _coerce_rect(raw)
    return isempty(r) ? PDFDoc.Rect[] : PDFDoc.Rect[r]
  elseif raw isa AbstractVector && length(raw) == 4 && all(x -> x isa Real, raw)
    r = _coerce_rect(raw)
    return isempty(r) ? PDFDoc.Rect[] : PDFDoc.Rect[r]
  elseif raw isa AbstractVector || raw isa Tuple
    out = PDFDoc.Rect[]
    for item in raw
      r = _coerce_rect(item)
      isempty(r) || push!(out, r)
    end
    return out
  else
    throw(ArgumentError("Expected a search query string or a vector of (x, y, w, h) rectangles."))
  end
end

_page_summary(p::PDFDoc.PageInfo) = (
  index = p.index,
  width = p.width,
  height = p.height,
  rotation = p.rotation,
  blank = p.blank,
)

_field_summary(f::PDFDoc.FormField) = (
  id = f.id,
  name = f.name,
  label = f.label,
  kind = f.kind,
  page = f.page,
  rect = _rect_tuple(f.rect),
  value = f.value,
  checked = f.checked,
  on_state = f.on_state,
  options = copy(f.options),
  read_only = f.read_only,
  synthetic = f.synthetic,
)

_annot_summary(a::PDFDoc.Annot) = (
  id = a.id,
  kind = a.kind,
  page = a.page,
  rect = _rect_tuple(a.rect),
  text = a.text,
  color = a.color,
  stamp_label = a.stamp_label,
  author = a.author,
)

_plain_outline(nodes::Vector{PDFDoc.OutlineNode}) =
  [(title = n.title, page = n.page, children = _plain_outline(n.children)) for n in nodes]

function _snapshot_native_fields(doc::PDFDoc.Document)::Dict{String,Tuple{String,Bool}}
  Dict{String,Tuple{String,Bool}}(f.id => (f.value, f.checked) for f in doc.fields if !f.synthetic)
end

function _mark_dirty_fields!(v::PDFEditorView, before::Dict{String,Tuple{String,Bool}})
  _require_main_thread()
  doc = v.state.doc
  for f in doc.fields
    f.synthetic && continue
    prev = get(before, f.id, nothing)
    if prev === nothing || prev != (f.value, f.checked)
      push!(v.dirty_field_ids, f.id)
    end
  end
  nothing
end

function _sync_after_page_change!(v::PDFEditorView)
  _require_main_thread()
  doc = v.state.doc
  empty!(v.page_spans_cache)
  PDFRender.clear_cache!(v.cache)
  v.current_page = clamp(v.current_page, 1, max(1, PDFViews.page_count(v)))
  if !isempty(v.selected_annot_id) && !any(a -> a.id == v.selected_annot_id, doc.annotations)
    v.selected_annot_id = ""
  end
  if !isempty(v.annot_note_id) && !any(a -> a.id == v.annot_note_id, doc.annotations)
    v.annot_note_id = ""
  end
  if !isempty(v.active_field_id) && !any(f -> f.id == v.active_field_id, doc.fields)
    v.active_field_id = ""
  end
  if !isempty(v.selected_redaction_id) && !any(r -> r.id == v.selected_redaction_id, doc.redactions)
    v.selected_redaction_id = ""
  end
  if !isempty(v.selected_text_edit_id) && !any(t -> t.id == v.selected_text_edit_id, doc.text_edits)
    v.selected_text_edit_id = ""
  end
  PDFViews.compute_page_layouts!(v, v.canvas_rect[3], v.canvas_rect[4])
  _redraw!(v)
  nothing
end

function _find_field(doc::PDFDoc.Document, key::AbstractString)
  k = String(key)
  idx = findfirst(f -> f.id == k, doc.fields)
  idx !== nothing && return doc.fields[idx]
  idx = findfirst(f -> f.name == k, doc.fields)
  idx !== nothing && return doc.fields[idx]
  nothing
end

function _field_current_value(doc::PDFDoc.Document, f::PDFDoc.FormField)
  if f.kind == :checkbox
    return f.checked
  elseif f.kind == :radio
    siblings = !isempty(f.name) ? [g for g in doc.fields if g.kind == :radio && g.name == f.name] : [f]
    for g in siblings
      if g.checked
        return isempty(g.on_state) ? g.value : g.on_state
      end
    end
    return ""
  else
    return f.value
  end
end

function _doc_structure_differs_from_disk(doc::PDFDoc.Document)::Bool
  !isempty(doc.text_edits) && return true
  for (i, p) in enumerate(doc.pages)
    (p.blank || !isempty(p.source_path) || p.source_index != i) && return true
  end
  false
end

function _with_staged_pdf(f::Function, in_path::String, doc_copy::PDFDoc.Document, pw::String)
  mktempdir() do tmpdir
    staged = joinpath(tmpdir, "staged.pdf")
    PDFBridge.save_pdf(in_path, staged, doc_copy; password=pw)
    if !isempty(doc_copy.text_edits)
      ContentEdit.apply_text_edits!(staged, staged, doc_copy.text_edits; password=pw)
    end
    f(staged)
  end
end

function _search_quads_on_page(v::PDFEditorView, page::Integer, query::AbstractString)::Vector{PDFDoc.Rect}
  q = String(query)
  isempty(strip(q)) && throw(ArgumentError("Search query must not be empty."))
  snap = on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    pinfo = doc.pages[pg]
    if pinfo.blank || pinfo.source_index <= 0
      return (blank=true, pg=pg, needs_stage=false, src="", src_pg=0, pw="", in_path="", doc_copy=nothing)
    end
    has_teds = any(t -> t.page == pg, doc.text_edits)
    if has_teds
      return (blank=false, pg=pg, needs_stage=true, src="", src_pg=pg, pw=v.password,
              in_path=abspath(v.path), doc_copy=PDFDoc.deepcopy_doc(doc))
    end
    src = isempty(pinfo.source_path) ? abspath(v.path) : abspath(pinfo.source_path)
    pw = isempty(pinfo.source_path) ? v.password : ""
    (blank=false, pg=pg, needs_stage=false, src=src, src_pg=pinfo.source_index, pw=pw, in_path="", doc_copy=nothing)
  end
  snap.blank && return PDFDoc.Rect[]
  hits = if snap.needs_stage
    _with_staged_pdf(snap.in_path, snap.doc_copy, snap.pw) do staged
      PDFBridge.search(staged, q; password=snap.pw)
    end
  else
    PDFBridge.search(snap.src, q; password=snap.pw)
  end
  quads = PDFDoc.Rect[]
  for h in hits
    h.page == snap.src_pg || continue
    for r in h.quads
      nr = PDFDoc.normalize_rect(r)
      isempty(nr) || push!(quads, nr)
    end
  end
  quads
end

function _replace_case_insensitive(text::String, needle::String, replacement::String)::String
  if occursin(needle, text)
    return replace(text, needle => replacement; count=1)
  end
  escaped = replace(needle, r"([.+*?^${}()|\[\]\\])" => s"\\\1")
  m = match(Regex(escaped, "i"), text)
  m === nothing && return replacement
  before = m.offset > 1 ? text[1:prevind(text, m.offset)] : ""
  after_start = m.offset + ncodeunits(m.match)
  after = after_start <= ncodeunits(text) ? text[after_start:end] : ""
  before * replacement * after
end

function _normalize_field_pairs(pairs)::Vector{Pair{String,Any}}
  out = Pair{String,Any}[]
  if pairs isa NamedTuple
    for (k, val) in Base.pairs(pairs)
      push!(out, String(k) => val)
    end
  elseif pairs isa AbstractDict
    for k in sort!(collect(keys(pairs)); by=string)
      push!(out, String(string(k)) => pairs[k])
    end
  else
    for item in pairs
      push!(out, String(string(first(item))) => last(item))
    end
  end
  out
end

# ---------------------------------------------------------------------------
# Inspect Tools
# ---------------------------------------------------------------------------

"Return metadata, page geometry, and edit counts for the open PDF."
function info(v::PDFEditorView)
  on_main() do
    doc = _require_doc(v; allow_locked=true)
    (
      path = v.path,
      title = doc.title,
      author = doc.author,
      pages = [_page_summary(p) for p in doc.pages],
      current_page = clamp(v.current_page, 1, max(1, length(doc.pages))),
      locked = doc.locked,
      encrypted = doc.encrypted,
      edited = PDFViews.edited(v),
      field_count = length(doc.fields),
      annot_count = length(doc.annotations),
      pending_text_edits = length(doc.text_edits),
      pending_redactions = length(doc.redactions),
    )
  end
end

"Extract full text and line-level text spans with PDF-point rectangles from 1-based `page`."
function page_text(v::PDFEditorView, page::Integer)
  snap = on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    pinfo = doc.pages[pg]
    if pinfo.blank || pinfo.source_index <= 0
      return (blank=true, pg=pg, src="", src_pg=0, pw="")
    end
    src = isempty(pinfo.source_path) ? abspath(v.path) : abspath(pinfo.source_path)
    pw = isempty(pinfo.source_path) ? v.password : ""
    (blank=false, pg=pg, src=src, src_pg=pinfo.source_index, pw=pw)
  end
  snap.blank && return (page = snap.pg, text = "", spans = NamedTuple[])
  full, spans = PDFBridge.page_text(snap.src, snap.src_pg; password=snap.pw)
  (
    page = snap.pg,
    text = full,
    spans = [(text = s.text, rect = _rect_tuple(s.rect), font = s.font_name, size = s.font_size) for s in spans],
  )
end

"Case-insensitive full-document text search returning matches with page, snippet, and PDF-point quads."
function search(v::PDFEditorView, query::AbstractString)
  q = String(query)
  snap = on_main() do
    doc = _require_doc(v)
    needs_stage = _doc_structure_differs_from_disk(doc)
    (
      in_path = abspath(v.path),
      pw = v.password,
      needs_stage = needs_stage,
      doc_copy = needs_stage ? PDFDoc.deepcopy_doc(doc) : nothing,
    )
  end
  isempty(strip(q)) && return NamedTuple[]
  hits = if snap.needs_stage
    _with_staged_pdf(snap.in_path, snap.doc_copy, snap.pw) do staged
      PDFBridge.search(staged, q; password=snap.pw)
    end
  else
    PDFBridge.search(snap.in_path, q; password=snap.pw)
  end
  [(page = h.page, snippet = h.snippet, quads = [_rect_tuple(r) for r in h.quads]) for h in hits]
end

"List form fields in visual reading order (optionally filtered to 1-based `page`)."
function form_fields(v::PDFEditorView; page::Union{Nothing,Integer}=nothing)
  on_main() do
    doc = _require_doc(v)
    pg = page === nothing ? nothing : _check_page(doc, page)
    ordered = PDFDoc.sorted_fields(doc)
    [_field_summary(f) for f in ordered if pg === nothing || f.page == pg]
  end
end

"List annotations in the document (optionally filtered to 1-based `page`)."
function annotations(v::PDFEditorView; page::Union{Nothing,Integer}=nothing)
  on_main() do
    doc = _require_doc(v)
    pg = page === nothing ? nothing : _check_page(doc, page)
    [_annot_summary(a) for a in doc.annotations if pg === nothing || a.page == pg]
  end
end

"Return the PDF table of contents / bookmarks as nested `(; title, page, children)` tuples."
function outline(v::PDFEditorView)
  on_main() do
    doc = _require_doc(v)
    _plain_outline(doc.outline)
  end
end

# ---------------------------------------------------------------------------
# Form Filling Tools
# ---------------------------------------------------------------------------

"Set a single form field (matched by ID or name) to `value` via the undo stack."
function set_field!(v::PDFEditorView, name_or_id::AbstractString, value)
  on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    key = String(name_or_id)
    before = _snapshot_native_fields(doc)
    changed = PDFCmd.set_field!(v.state, key, value)
    _mark_dirty_fields!(v, before)
    _redraw!(v)
    f = _find_field(v.state.doc, key)
    f === nothing && return (ok = false, field = key, value = nothing)
    ok = !(f.kind == :button || (f.read_only && !changed))
    field_name = isempty(f.name) ? f.id : f.name
    (ok = ok, field = field_name, value = _field_current_value(v.state.doc, f))
  end
end

"Fill multiple form fields from a `Dict`, `NamedTuple`, or vector of `name_or_id => value` pairs in one undoable batch."
function fill_fields!(v::PDFEditorView, pairs)
  entries = _normalize_field_pairs(pairs)
  on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    before = _snapshot_native_fields(doc)
    filled = String[]
    skipped = String[]
    PDFCmd.batch!(v.state, "Agent: Fill Form Fields") do
      for (k, val) in entries
        f = _find_field(v.state.doc, k)
        if f === nothing || f.read_only || f.kind == :button
          push!(skipped, k)
          continue
        end
        try
          changed = PDFCmd.set_field!(v.state, k, val)
          if changed
            push!(filled, k)
          else
            push!(skipped, k)
          end
        catch
          push!(skipped, k)
        end
      end
    end
    _mark_dirty_fields!(v, before)
    _redraw!(v)
    (filled = filled, skipped = skipped)
  end
end

"Autofill matching form fields from `pdf-profile.md` (or `profile_path`) in one undoable batch."
function fill_from_profile!(v::PDFEditorView;
                            profile_path::Union{Nothing,AbstractString}=nothing,
                            overwrite::Bool=false)
  on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    prof = if profile_path === nothing
      p = PDFForms.load_profile()
      v.profile = p
      p
    else
      base_dir = dirname(abspath(v.path))
      default_prof_dir = dirname(abspath(PDFForms.default_profile_path()))
      resolved = _confined_path(base_dir, profile_path; allow_temp=true, extra_roots=String[default_prof_dir], must_exist=true)
      PDFForms.load_profile(resolved)
    end
    before = _snapshot_native_fields(doc)
    filled_ids = PDFForms.fill_from_profile!(v.state, prof; overwrite=Bool(overwrite))
    _mark_dirty_fields!(v, before)
    for fid in filled_ids
      idx = findfirst(f -> f.id == fid || f.name == fid, v.state.doc.fields)
      if idx !== nothing && !v.state.doc.fields[idx].synthetic
        push!(v.dirty_field_ids, v.state.doc.fields[idx].id)
      end
    end
    _redraw!(v)
    (filled_ids = filled_ids, count = length(filled_ids))
  end
end

"Detect flat-form blank baselines and checkbox squares on `page` (default: current page) and register them as synthetic fields."
function detect_flat_fields!(v::PDFEditorView; page::Union{Nothing,Integer}=nothing)
  on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    pg = page === nothing ? clamp(v.current_page, 1, length(doc.pages)) : _check_page(doc, page)
    pinfo = doc.pages[pg]
    spans = PDFViews.page_spans!(v, pg)
    detected = PDFForms.detect_flat_fields(
      v.path, pinfo, spans;
      lines_fn = PDFViews.Pictures.pdf_lines,
      existing_fields = doc.fields,
    )
    added = PDFCmd.set_synthetic_fields!(v.state, detected; page=pg)
    v.show_form_tint = true
    _redraw!(v)
    [_field_summary(f) for f in added]
  end
end

"Place a FreeText annotation at PDF point `(x, y)` on 1-based `page`."
function place_text!(v::PDFEditorView, page::Integer, x::Real, y::Real, text::AbstractString;
                     width::Real=180.0, height::Real=22.0, size::Real=12.0, color::AbstractString="#111111")
  fx = _require_finite(x, "x")
  fy = _require_finite(y, "y")
  fw = max(4.0, _require_positive_finite(width, "width"))
  fh = max(4.0, _require_positive_finite(height, "height"))
  fs = max(4.0, _require_positive_finite(size, "size"))
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.commit_inline_edit!(v)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind = :freetext,
      page = pg,
      rect = PDFDoc.Rect(fx, fy, fw, fh),
      text = String(text),
      font_size = fs,
      color = String(color),
    ))
    v.selected_annot_id = a.id
    _redraw!(v)
    _annot_summary(a)
  end
end

"Place a `:check`, `:cross`, or `:dot` mark annotation centered at PDF point `(x, y)` on 1-based `page`."
function place_check!(v::PDFEditorView, page::Integer, x::Real, y::Real;
                      kind::Symbol=:check, size::Real=14.0, color::AbstractString="#111111")
  k = Symbol(kind)
  k in (:check, :cross, :dot) || throw(ArgumentError("kind must be :check, :cross, or :dot (got $(repr(kind)))."))
  fx = _require_finite(x, "x")
  fy = _require_finite(y, "y")
  s = max(4.0, _require_positive_finite(size, "size"))
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.commit_inline_edit!(v)
    r = PDFDoc.Rect(fx - s / 2.0, fy - s / 2.0, s, s)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind = k,
      page = pg,
      rect = r,
      color = String(color),
    ))
    v.selected_annot_id = a.id
    _redraw!(v)
    _annot_summary(a)
  end
end

"Place a saved signature from `pdf-profile.md` (or `profile_path`) inside PDF rectangle `(x, y, w, h)` on `page`."
function place_signature!(v::PDFEditorView, page::Integer, x::Real, y::Real, w::Real, h::Real;
                          name::AbstractString="Default",
                          profile_path::Union{Nothing,AbstractString}=nothing)
  fx = _require_finite(x, "x")
  fy = _require_finite(y, "y")
  fw = _require_positive_finite(w, "w")
  fh = _require_positive_finite(h, "h")
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    r = PDFDoc.normalize_rect(PDFDoc.Rect(fx, fy, fw, fh))
    isempty(r) && throw(ArgumentError("Signature rectangle must have positive width and height."))
    PDFViews.commit_inline_edit!(v)
    base_dir = dirname(abspath(v.path))
    default_prof_dir = dirname(abspath(PDFForms.default_profile_path()))
    prof, prof_dir = if profile_path === nothing
      (PDFForms.load_profile(), default_prof_dir)
    else
      resolved = _confined_path(base_dir, profile_path; allow_temp=true, extra_roots=String[default_prof_dir], must_exist=true)
      (PDFForms.load_profile(resolved), dirname(resolved))
    end
    isempty(prof.signatures) && error("No saved signatures found in $(profile_path === nothing ? "pdf-profile.md" : profile_path).")
    low = lowercase(strip(String(name)))
    idx = isempty(low) ? 1 : findfirst(s -> lowercase(strip(s.label)) == low, prof.signatures)
    chosen = if idx !== nothing
      prof.signatures[idx]
    elseif low == "default"
      prof.signatures[1]
    else
      avail = join((s.label for s in prof.signatures), ", ")
      error("Signature \"$(name)\" not found. Available signatures: $(avail).")
    end
    sig_to_place = chosen
    if chosen.kind == :image
      canon_img = _confined_path(base_dir, chosen.image_path; allow_temp=true,
                                 extra_roots=String[default_prof_dir, prof_dir], must_exist=true)
      sig_to_place = deepcopy(chosen)
      sig_to_place.image_path = canon_img
    end
    a = PDFViews.place_signature!(v, pg, r; sig=sig_to_place)
    a === nothing && error("Could not place signature \"$(chosen.label)\" (empty strokes/text or missing image).")
    _redraw!(v)
    _annot_summary(a)
  end
end

# ---------------------------------------------------------------------------
# Annotate Tools
# ---------------------------------------------------------------------------

"Highlight, underline, or strike out matching text (`query`) or explicit `(x, y, w, h)` rects on `page`."
function highlight!(v::PDFEditorView, page::Integer, query_or_rects;
                    kind::Symbol=:highlight, color::AbstractString="#ffeb3b", note::AbstractString="")
  k = Symbol(kind)
  k in (:highlight, :underline, :strikeout) ||
    throw(ArgumentError("kind must be :highlight, :underline, or :strikeout (got $(repr(kind)))."))
  quads = if query_or_rects isa AbstractString
    found = _search_quads_on_page(v, page, query_or_rects)
    isempty(found) && error("No matches for \"$(query_or_rects)\" on page $(page).")
    found
  else
    rects = _coerce_rects(query_or_rects)
    isempty(rects) && throw(ArgumentError("highlight! requires at least one non-empty (x, y, w, h) rectangle."))
    rects
  end
  bounds = PDFDoc.union_rect(quads)
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.commit_inline_edit!(v)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind = k,
      page = pg,
      rect = bounds,
      quads = quads,
      text = String(note),
      color = String(color),
      opacity = (k == :highlight ? 0.45 : 1.0),
    ))
    v.selected_annot_id = a.id
    _redraw!(v)
    _annot_summary(a)
  end
end

"Place a sticky `:note` annotation at PDF point `(x, y)` on 1-based `page`."
function add_note!(v::PDFEditorView, page::Integer, x::Real, y::Real, text::AbstractString;
                   color::AbstractString="#ffeb3b")
  fx = _require_finite(x, "x")
  fy = _require_finite(y, "y")
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.commit_inline_edit!(v)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind = :note,
      page = pg,
      rect = PDFDoc.Rect(fx, fy, 24.0, 24.0),
      text = String(text),
      color = String(color),
    ))
    v.selected_annot_id = a.id
    _redraw!(v)
    _annot_summary(a)
  end
end

"Place a `:stamp` annotation with text `label` at PDF point `(x, y)` on 1-based `page`."
function add_stamp!(v::PDFEditorView, page::Integer, x::Real, y::Real, label::AbstractString;
                    color::AbstractString="#c62828")
  fx = _require_finite(x, "x")
  fy = _require_finite(y, "y")
  lbl = String(strip(String(label)))
  isempty(lbl) && throw(ArgumentError("Stamp label must not be empty."))
  w = max(110.0, length(lbl) * 10.5 + 24.0)
  h = 34.0
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.commit_inline_edit!(v)
    a = PDFCmd.add_annot!(v.state, PDFDoc.Annot(
      kind = :stamp,
      page = pg,
      rect = PDFDoc.Rect(fx, fy, w, h),
      stamp_label = lbl,
      color = String(color),
    ))
    v.selected_annot_id = a.id
    _redraw!(v)
    _annot_summary(a)
  end
end

"Delete an annotation by its `id`. Returns `true` if deleted."
function delete_annotation!(v::PDFEditorView, id::AbstractString)
  on_main() do
    _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    aid = String(id)
    ok = PDFCmd.delete_annot!(v.state, aid)
    if ok
      v.selected_annot_id == aid && (v.selected_annot_id = "")
      v.annot_note_id == aid && (v.annot_note_id = "")
      _redraw!(v)
    end
    ok
  end
end

# ---------------------------------------------------------------------------
# Pages, Phase 2 & Output Tools
# ---------------------------------------------------------------------------

"Scroll the PDF editor to 1-based `page`."
function go_to_page!(v::PDFEditorView, page::Integer)
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.scroll_to_page!(v, pg)
    _redraw!(v)
    pg
  end
end

"Reorder pages according to permutation `order` (1-based) and invalidate render caches."
function reorder_pages!(v::PDFEditorView, order::AbstractVector{<:Integer})
  ord = Int[Int(p) for p in order]
  on_main() do
    _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    PDFCmd.reorder_pages!(v.state, ord)
    _sync_after_page_change!(v)
    [_page_summary(p) for p in v.state.doc.pages]
  end
end

"Rotate 1-based `page` clockwise by `degrees` (e.g. 90, -90, 180) and invalidate render caches."
function rotate_page!(v::PDFEditorView, page::Integer, degrees::Integer)
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    PDFViews.commit_inline_edit!(v)
    new_rot = PDFCmd.rotate_page!(v.state, pg, Int(degrees))
    _sync_after_page_change!(v)
    (page = pg, rotation = new_rot)
  end
end

"Delete one or more 1-based `pages` from the document."
function delete_pages!(v::PDFEditorView, pages::Union{Integer,AbstractVector{<:Integer}})
  pgs = pages isa Integer ? Int[Int(pages)] : Int[Int(p) for p in pages]
  on_main() do
    _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    n_del = PDFCmd.delete_pages!(v.state, pgs)
    empty!(v.selected_pages)
    _sync_after_page_change!(v)
    (deleted = n_del, remaining = PDFViews.page_count(v))
  end
end

"Insert all pages from the PDF at `path` after 1-based page `after` (default: end of document)."
function merge_pdf!(v::PDFEditorView, path::AbstractString; after::Union{Nothing,Integer}=nothing)
  ap = on_main() do
    _require_doc(v)
    base_dir = dirname(abspath(v.path))
    _confined_path(base_dir, path; allow_temp=true, must_exist=true)
  end
  isfile(ap) || error("PDF file not found: $(path)")
  other = PDFBridge.inspect(ap)
  other.locked && error("Cannot merge password-locked PDF: $(path)")
  isempty(other.pages) && return (inserted = 0, total_pages = on_main(() -> length(_require_doc(v).pages)))
  new_pages = PDFDoc.PageInfo[]
  for p in other.pages
    pc = deepcopy(p)
    pc.source_path = ap
    pc.source_index = p.index
    pc.blank = false
    push!(new_pages, pc)
  end
  on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    n = length(doc.pages)
    insert_after = after === nothing ? n : clamp(Int(after), 0, n)
    pos = insert_after + 1
    PDFCmd.insert_pdf_pages!(v.state, pos, new_pages; new_texts=other.page_texts)
    _sync_after_page_change!(v)
    (inserted = length(new_pages), total_pages = length(v.state.doc.pages))
  end
end

"Extract 1-based `pages` (including unsaved edits) to a new standalone PDF at `out_path`."
function extract_pages!(v::PDFEditorView, pages::Union{Integer,AbstractVector{<:Integer}}, out_path::AbstractString)
  pgs = pages isa Integer ? Int[Int(pages)] : Int[Int(p) for p in pages]
  isempty(pgs) && throw(ArgumentError("pages must not be empty."))
  snap = on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    for p in pgs
      _check_page(doc, p)
    end
    in_path = abspath(v.path)
    out_abs = _confined_output_path(in_path, out_path)
    needs_stage = PDFViews.edited(v) || !isempty(doc.text_edits)
    (
      in_path = in_path,
      out_abs = out_abs,
      pw = v.password,
      needs_stage = needs_stage,
      doc_copy = needs_stage ? PDFDoc.deepcopy_doc(doc) : nothing,
    )
  end
  mkpath(dirname(snap.out_abs))
  if snap.needs_stage
    _with_staged_pdf(snap.in_path, snap.doc_copy, snap.pw) do staged
      PDFBridge.extract_pages(staged, snap.out_abs, pgs; password=snap.pw)
    end
  else
    PDFBridge.extract_pages(snap.in_path, snap.out_abs, pgs; password=snap.pw)
  end
  (path = snap.out_abs, pages = pgs)
end

"Record a direct in-place text replacement on `page` matching `old_text_or_rect` (search string or `(x, y, w, h)` rect)."
function edit_text!(v::PDFEditorView, page::Integer, old_text_or_rect, replacement::AbstractString;
                    font_size::Union{Nothing,Real}=nothing,
                    color::Union{Nothing,AbstractString}=nothing)
  fsize_arg = font_size === nothing ? nothing : _require_positive_finite(font_size, "font_size")
  rep_raw = String(replacement)
  resolved = if old_text_or_rect isa AbstractString
    needle = String(old_text_or_rect)
    isempty(strip(needle)) && throw(ArgumentError("old_text must not be empty."))
    snap = on_main() do
      doc = _require_doc(v)
      pg = _check_page(doc, page)
      pinfo = doc.pages[pg]
      (pinfo.blank || pinfo.source_index <= 0) && error("Page $(pg) has no editable text.")
      src = isempty(pinfo.source_path) ? abspath(v.path) : abspath(pinfo.source_path)
      pw = isempty(pinfo.source_path) ? v.password : ""
      (pg=pg, src=src, src_pg=pinfo.source_index, pw=pw)
    end
    spans = ContentEdit.extract_text_blocks(snap.src, snap.src_pg; password=snap.pw)
    n_trim = strip(needle)
    n_low = lowercase(needle)
    hit = let i = findfirst(s -> strip(s.text) == n_trim, spans)
      i !== nothing ? spans[i] :
      let j = findfirst(s -> occursin(needle, s.text), spans)
        j !== nothing ? spans[j] :
        let k = findfirst(s -> occursin(n_low, lowercase(s.text)), spans)
          k !== nothing ? spans[k] : nothing
        end
      end
    end
    hit === nothing && error("Text \"$(needle)\" not found on page $(snap.pg).")
    new_str = lowercase(strip(hit.text)) == lowercase(n_trim) ? rep_raw :
              _replace_case_insensitive(hit.text, needle, rep_raw)
    (
      pg = snap.pg,
      rect = hit.rect,
      original = hit.text,
      replacement = new_str,
      font_name = isempty(hit.font_name) ? "Helvetica" : hit.font_name,
      font_size = fsize_arg === nothing ? (hit.font_size > 0 ? hit.font_size : 12.0) : fsize_arg,
      color = color === nothing ? (isempty(hit.color) ? "#000000" : hit.color) : String(color),
    )
  else
    r = _coerce_rect(old_text_or_rect)
    isempty(r) && throw(ArgumentError("Text edit rectangle must have positive width and height."))
    (
      pg = Int(page),
      rect = r,
      original = "",
      replacement = rep_raw,
      font_name = "Helvetica",
      font_size = fsize_arg === nothing ? 12.0 : fsize_arg,
      color = color === nothing ? "#000000" : String(color),
    )
  end

  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, resolved.pg)
    PDFViews.commit_inline_edit!(v)
    te = PDFCmd.add_text_edit!(v.state, PDFDoc.TextEdit(
      page = pg,
      rect = resolved.rect,
      original = resolved.original,
      replacement = resolved.replacement,
      font_name = resolved.font_name,
      font_size = max(4.0, resolved.font_size),
      color = resolved.color,
    ))
    v.selected_text_edit_id = te.id
    _redraw!(v)
    (
      id = te.id,
      page = te.page,
      rect = _rect_tuple(te.rect),
      original = te.original,
      replacement = te.replacement,
      font_name = te.font_name,
      font_size = te.font_size,
      color = te.color,
    )
  end
end

"Mark redaction boxes (matching text query or explicit `(x, y, w, h)` rects) on `page`. Set `apply=true` to permanently burn and strip underlying content immediately."
function redact!(v::PDFEditorView, page::Integer, query_or_rects;
                 apply::Bool=false, label::AbstractString="", color::AbstractString="#000000")
  rects = if query_or_rects isa AbstractString
    found = _search_quads_on_page(v, page, query_or_rects)
    isempty(found) && error("No matches for \"$(query_or_rects)\" on page $(page).")
    found
  else
    rs = _coerce_rects(query_or_rects)
    isempty(rs) && throw(ArgumentError("redact! requires at least one non-empty (x, y, w, h) rectangle."))
    rs
  end
  on_main() do
    doc = _require_doc(v)
    pg = _check_page(doc, page)
    (apply && v.bg_job !== nothing) && error("A background PDF task is already running; wait for it to finish before applying redactions.")
    PDFViews.commit_inline_edit!(v)
    marked = NamedTuple[]
    PDFCmd.batch!(v.state, "Agent: Mark Redactions") do
      for r in rects
        red = PDFCmd.mark_redaction!(v.state, PDFDoc.Redaction(
          page = pg,
          rect = r,
          color = String(color),
          label = String(label),
        ))
        push!(marked, (id = red.id, page = red.page, rect = _rect_tuple(red.rect), label = red.label, color = red.color))
      end
    end
    applied = false
    if apply
      applied = PDFViews.apply_redactions_now!(v)
      applied || error(isempty(v.error_message) ? "Failed to apply redactions." : v.error_message)
    end
    _redraw!(v)
    (marked = marked, count = length(marked), applied = applied)
  end
end

"Run Apple Vision OCR synchronously on `pages` (default: all pages), embedding a searchable text layer and reloading the editor."
function ocr!(v::PDFEditorView; pages::Union{Nothing,Integer,AbstractVector{<:Integer}}=nothing)
  sentinel = (; label = "Agent OCR", task = nothing, on_done = nothing)
  prep = on_main() do
    doc = _require_doc(v)
    v.bg_job !== nothing && error("A background PDF task is already running; wait for it to finish before running OCR.")
    PDFViews.commit_inline_edit!(v)
    pg_arg = if pages === nothing
      nothing
    elseif pages isa Integer
      Int[_check_page(doc, pages)]
    else
      Int[_check_page(doc, p) for p in pages]
    end
    if PDFViews.edited(v)
      PDFViews.save!(v) || error(isempty(v.error_message) ? "Failed to save pending edits before OCR." : v.error_message)
    end
    in_path = abspath(v.path)
    started_mtime = isfile(in_path) ? Float64(mtime(in_path)) : Float64(v.disk_mtime)
    v.bg_job = sentinel
    (in_path = in_path, pw = v.password, pg_arg = pg_arg, started_mtime = started_mtime)
  end

  tmp_out = joinpath(dirname(prep.in_path), ".$(basename(prep.in_path)).ocr.$(getpid()).$(time_ns()).pdf")
  try
    res = PDFBridge.ocr_pdf(prep.in_path, tmp_out; pages=prep.pg_arg, password=prep.pw)
    return on_main() do
      same_doc = v.state !== nothing &&
                 !isempty(v.path) &&
                 abspath(v.path) == prep.in_path &&
                 !PDFViews.edited(v) &&
                 isfile(prep.in_path) &&
                 Float64(mtime(prep.in_path)) == prep.started_mtime
      if !same_doc
        isfile(tmp_out) && rm(tmp_out; force=true)
        error("OCR skipped because the document changed")
      end
      mv(tmp_out, prep.in_path; force=true)
      PDFViews.reload!(v; force=true)
      _redraw!(v)
      (pages_ocr = res.pages_ocr, words_found = res.words_found)
    end
  catch
    isfile(tmp_out) && rm(tmp_out; force=true)
    rethrow()
  finally
    on_main() do
      v.bg_job === sentinel && (v.bg_job = nothing)
      nothing
    end
  end
end

"Write a compressed copy of the PDF (including unsaved edits) to `out_path`."
function compress!(v::PDFEditorView, out_path::AbstractString; dpi::Real=150, quality::Real=0.72)
  fdpi = _require_positive_finite(dpi, "dpi")
  fqual = _require_finite(quality, "quality")
  (0.0 < fqual <= 1.0) || throw(ArgumentError("quality must be in (0, 1] (got $(quality))."))
  snap = on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    in_path = abspath(v.path)
    out_abs = _confined_output_path(in_path, out_path)
    needs_stage = PDFViews.edited(v) || !isempty(doc.text_edits)
    (
      in_path = in_path,
      out_abs = out_abs,
      pw = v.password,
      needs_stage = needs_stage,
      doc_copy = needs_stage ? PDFDoc.deepcopy_doc(doc) : nothing,
    )
  end
  mkpath(dirname(snap.out_abs))
  res = if snap.needs_stage
    _with_staged_pdf(snap.in_path, snap.doc_copy, snap.pw) do staged
      PDFBridge.compress_pdf(staged, snap.out_abs; dpi=fdpi, quality=fqual, password=snap.pw)
    end
  else
    PDFBridge.compress_pdf(snap.in_path, snap.out_abs; dpi=fdpi, quality=fqual, password=snap.pw)
  end
  (path = snap.out_abs, original_bytes = res.original_bytes, compressed_bytes = res.compressed_bytes)
end

"Save a flattened read-only copy to `out_path` with all form fields, annotations, and pending text edits baked into page content."
function flatten_save!(v::PDFEditorView, out_path::AbstractString)
  snap = on_main() do
    doc = _require_doc(v)
    PDFViews.commit_inline_edit!(v)
    in_path = abspath(v.path)
    out_abs = _confined_output_path(in_path, out_path)
    (in_path = in_path, out_abs = out_abs, pw = v.password, doc_copy = PDFDoc.deepcopy_doc(doc))
  end
  mkpath(dirname(snap.out_abs))
  _with_staged_pdf(snap.in_path, snap.doc_copy, snap.pw) do staged
    PDFBridge.flatten_pdf(staged, snap.out_abs; password=snap.pw)
  end
  snap.out_abs
end

"Undo the most recent edit step (as ⌘Z does)."
undo!(v::PDFEditorView) = on_main(() -> (_require_doc(v; allow_locked=true); PDFViews.undo!(v)))

"Redo the most recently undone edit step (as ⌘⇧Z does)."
redo!(v::PDFEditorView) = on_main(() -> (_require_doc(v; allow_locked=true); PDFViews.redo!(v)))

"Save all pending changes to the PDF file on disk (as ⌘S does)."
save!(v::PDFEditorView) = on_main(() -> (_require_doc(v); PDFViews.save!(v)))

# ---------------------------------------------------------------------------
# Offer Integration (`Offer.about`, `Offer.status`, `Offer.tools`)
# ---------------------------------------------------------------------------

function Offer.about(v::PDFEditorView)
  p = on_main(() -> v.path)
  "The window shows a PDF ($(isempty(p) ? "unsaved PDF" : p)) open in Ladder's interactive PDF editor and form filler. " *
  "Read and modify the live document through the functions below rather than editing the file directly: coordinates are in PDF points (bottom-left origin, 1-based page numbers), and every change flows through the shared undo stack (⌘Z). " *
  "Call `save!(shown)` when persisting changes to disk, and call `look()` to capture a screenshot of the visible window so you can visually verify your work."
end

function Offer.status(v::PDFEditorView)
  on_main() do
    fname = isempty(v.path) ? "Untitled PDF" : basename(v.path)
    if v.state === nothing
      return isempty(v.error_message) ? "$(fname) — not loaded yet." : "$(fname) — failed to open: $(v.error_message)"
    end
    doc = v.state.doc
    if doc.locked
      return "$(fname) — password-locked (unlock required before reading or editing)."
    end

    npages = length(doc.pages)
    cur = clamp(v.current_page, 1, max(1, npages))
    parts = String[npages > 0 ? "$(fname) — page $(cur) of $(npages)" : "$(fname) — 0 pages"]

    fillable = [f for f in doc.fields if f.kind != :button]
    if !isempty(fillable)
      filled = count(f -> f.kind in (:checkbox, :radio) ? f.checked : !isempty(strip(f.value)), fillable)
      push!(parts, "$(filled)/$(length(fillable)) form fields filled")
    else
      push!(parts, "0 form fields")
    end

    na = length(doc.annotations)
    push!(parts, "$(na) $(na == 1 ? "annotation" : "annotations")")

    nr = length(doc.redactions)
    nr > 0 && push!(parts, "$(nr) pending $(nr == 1 ? "redaction" : "redactions")")

    nt = length(doc.text_edits)
    nt > 0 && push!(parts, "$(nt) pending $(nt == 1 ? "text edit" : "text edits")")

    if !isempty(v.selection_text)
      preview = replace(strip(v.selection_text), r"\s+" => " ")
      length(preview) > 60 && (preview = first(preview, 59) * "…")
      push!(parts, "selected text on page $(v.selection_page): \"$(preview)\"")
    elseif !isempty(v.selected_annot_id)
      push!(parts, "selected annotation $(v.selected_annot_id)")
    elseif !isempty(v.active_field_id)
      push!(parts, "active field $(v.active_field_id)")
    elseif !isempty(v.selected_redaction_id)
      push!(parts, "selected redaction $(v.selected_redaction_id)")
    elseif !isempty(v.selected_text_edit_id)
      push!(parts, "selected text edit $(v.selected_text_edit_id)")
    end

    v.bg_job !== nothing && push!(parts, "background task running")
    push!(parts, PDFViews.edited(v) ? "unsaved changes" : "saved")
    join(parts, "; ") * "."
  end
end

Offer.tools(v::PDFEditorView) = Tool[
  # Inspect
  Tool(info, "info(shown)", "Metadata, page dimensions/rotations, lock/save state, and counts of fields, annotations, and pending edits."),
  Tool(page_text, "page_text(shown, page)", "Extract full text and line-level spans (text, PDF-point rect, font, size) from 1-based `page`."),
  Tool(search, "search(shown, query)", "Case-insensitive full-document text search returning `(; page, snippet, quads)` hits."),
  Tool(form_fields, "form_fields(shown; page=nothing)", "List form fields in reading order with ID, name, label, kind, page, rect, value, checked, options, and flags."),
  Tool(annotations, "annotations(shown; page=nothing)", "List annotations with ID, kind, page, rect, text, color, stamp label, and author."),
  Tool(outline, "outline(shown)", "Table of contents / bookmarks as nested `(; title, page, children)` tuples."),

  # Form Filling
  Tool(set_field!, "set_field!(shown, name_or_id, value)", "Set a single form field (text, checkbox, radio, or choice) by ID or name."),
  Tool(fill_fields!, "fill_fields!(shown, pairs)", "Fill multiple form fields from a Dict, NamedTuple, or Vector of pairs in a single undoable batch."),
  Tool(fill_from_profile!, "fill_from_profile!(shown; profile_path=nothing, overwrite=false)", "Autofill matching form fields from `pdf-profile.md` (or `profile_path`) in one undoable batch."),
  Tool(detect_flat_fields!, "detect_flat_fields!(shown; page=nothing)", "Detect blank underlines and checkbox squares on a flat PDF page and register synthetic fillable fields."),
  Tool(place_text!, "place_text!(shown, page, x, y, text; width=180.0, height=22.0, size=12.0, color=\"#111111\")", "Add a FreeText annotation at PDF point `(x, y)`."),
  Tool(place_check!, "place_check!(shown, page, x, y; kind=:check, size=14.0, color=\"#111111\")", "Place a `:check`, `:cross`, or `:dot` mark centered at PDF point `(x, y)`."),
  Tool(place_signature!, "place_signature!(shown, page, x, y, w, h; name=\"Default\", profile_path=nothing)", "Place a saved signature from `pdf-profile.md` (or `profile_path`) inside PDF rectangle `(x, y, w, h)`."),

  # Annotate
  Tool(highlight!, "highlight!(shown, page, query_or_rects; kind=:highlight, color=\"#ffeb3b\", note=\"\")", "Create a `:highlight`, `:underline`, or `:strikeout` annotation from a search string or `(x, y, w, h)` rects on `page`."),
  Tool(add_note!, "add_note!(shown, page, x, y, text; color=\"#ffeb3b\")", "Place a sticky note annotation at PDF point `(x, y)`."),
  Tool(add_stamp!, "add_stamp!(shown, page, x, y, label; color=\"#c62828\")", "Place a stamp annotation (e.g. \"APPROVED\", \"DRAFT\") at PDF point `(x, y)`."),
  Tool(delete_annotation!, "delete_annotation!(shown, id)", "Delete an annotation by its ID."),

  # Pages, Phase 2 & Output
  Tool(go_to_page!, "go_to_page!(shown, page)", "Scroll the editor to 1-based `page`."),
  Tool(reorder_pages!, "reorder_pages!(shown, order)", "Reorder document pages according to 1-based permutation `order`."),
  Tool(rotate_page!, "rotate_page!(shown, page, degrees)", "Rotate 1-based `page` clockwise by `degrees` (e.g. 90, -90, 180)."),
  Tool(delete_pages!, "delete_pages!(shown, pages)", "Delete one or more 1-based page indices."),
  Tool(merge_pdf!, "merge_pdf!(shown, path; after=nothing)", "Insert all pages from another PDF at `path` after `after` (default: end of document)."),
  Tool(extract_pages!, "extract_pages!(shown, pages, out_path)", "Extract 1-based `pages` (with current edits) into a standalone PDF at `out_path`."),
  Tool(edit_text!, "edit_text!(shown, page, old_text_or_rect, replacement; font_size=nothing, color=nothing)", "Record an in-place text replacement for a matching text span or explicit `(x, y, w, h)` rect (applied on save)."),
  Tool(redact!, "redact!(shown, page, query_or_rects; apply=false, label=\"\", color=\"#000000\")", "Mark redactions by text query or `(x, y, w, h)` rects; pass `apply=true` to permanently burn and strip underlying content now."),
  Tool(ocr!, "ocr!(shown; pages=nothing)", "Run Apple Vision OCR synchronously on scanned pages, embed a searchable text layer, and reload the editor."),
  Tool(compress!, "compress!(shown, out_path; dpi=150, quality=0.72)", "Write a compressed copy of the PDF to `out_path`."),
  Tool(flatten_save!, "flatten_save!(shown, out_path)", "Write a flattened read-only copy to `out_path` baking all form values, annotations, and text edits into page content."),
  Tool(undo!, "undo!(shown)", "Undo the last edit (⌘Z)."),
  Tool(redo!, "redo!(shown)", "Redo the last undone edit (⌘⇧Z)."),
  Tool(save!, "save!(shown)", "Save pending changes to the PDF file on disk (⌘S)."),
]
