# Julia bridge to Ladder's native macOS PDFKit + CoreGraphics + Vision helper
# (`pdf/bridge.swift`). Compiles and caches the Swift helper via `Swift.command`
# and exposes typed functions operating on `PDFDoc` data structures. Windows and
# Linux have no such helper, so there `pdf/engine.jl` answers the same commands.

@use "../swift" => Swift
@use "./document" => PDFDoc
@use "./pdfium" => Pdfium
@use "./engine" => Engine
@use "github.com/jkroso/JSON.jl" parse_json write_json

export compile, inspect, page_text, search, select_text,
       save_pdf, flatten_pdf, extract_pages, merge_pdf,
       ocr_pdf, compress_pdf, unlock_pdf,
       redact_fallback, edit_text_fallback,
       make_test_form, make_scanned_fixture

const BRIDGE_SWIFT = joinpath(@__DIR__, "bridge.swift")

"Compile `pdf/bridge.swift` into an executable at `out`. Called by `app/build.jl`."
compile(out::AbstractString) = Swift.compile(BRIDGE_SWIFT, out)

"Build the `Cmd` that invokes the compiled `pdf/bridge.swift` helper with `args`."
command(args::Vector{String}; dir=Swift.programs()) =
  Swift.command(BRIDGE_SWIFT, "pdf-bridge-", args; app="pdf-bridge", dir)

# ---------------------------------------------------------------------------
# Process Runner & JSON Helpers
# ---------------------------------------------------------------------------

function _run_bridge(args::Vector{String})
  Pdfium.used() && return Engine.answer(args)
  cmd = command(args)
  out_io = IOBuffer()
  err_io = IOBuffer()
  proc = run(pipeline(ignorestatus(cmd); stdout=out_io, stderr=err_io))
  out_str = String(take!(out_io))
  err_str = strip(String(take!(err_io)))
  if proc.exitcode != 0
    msg = isempty(err_str) ? "pdf/bridge exited with code $(proc.exitcode)" : err_str
    error(msg)
  end
  stripped = strip(out_str)
  isempty(stripped) && return Dict{String,Any}()
  parse_json(stripped)
end

_str(d, key, default="")::String = begin
  v = get(d, key, nothing)
  v === nothing ? default : String(v)
end

_bool(d, key, default=false)::Bool = begin
  v = get(d, key, nothing)
  v isa Bool ? v : default
end

_int(d, key, default=0)::Int = begin
  v = get(d, key, nothing)
  v isa Real ? round(Int, Float64(v)) : default
end

_float(d, key, default=0.0)::Float64 = begin
  v = get(d, key, nothing)
  v isa Real ? Float64(v) : default
end

_sym(s::AbstractString, default::Symbol)::Symbol =
  isempty(s) ? default : Symbol(lowercase(String(s)))

function _parse_rect(v)::PDFDoc.Rect
  if v isa AbstractVector && length(v) == 4
    return PDFDoc.Rect(Float64(v[1]), Float64(v[2]), Float64(v[3]), Float64(v[4]))
  end
  PDFDoc.Rect()
end

function _parse_quads(v)::Vector{PDFDoc.Rect}
  out = PDFDoc.Rect[]
  v isa AbstractVector || return out
  for q in v
    if q isa AbstractVector && length(q) == 4
      push!(out, _parse_rect(q))
    end
  end
  out
end

function _parse_strokes(v)::Vector{Vector{NTuple{2,Float64}}}
  out = Vector{NTuple{2,Float64}}[]
  v isa AbstractVector || return out
  for s in v
    s isa AbstractVector || continue
    pts = NTuple{2,Float64}[]
    for pt in s
      if pt isa AbstractVector && length(pt) == 2
        push!(pts, (Float64(pt[1]), Float64(pt[2])))
      end
    end
    isempty(pts) || push!(out, pts)
  end
  out
end

function _parse_line_points(v)::NTuple{4,Float64}
  if v isa AbstractVector && length(v) == 4
    return (Float64(v[1]), Float64(v[2]), Float64(v[3]), Float64(v[4]))
  end
  (0.0, 0.0, 0.0, 0.0)
end

function _parse_outline(items)::Vector{PDFDoc.OutlineNode}
  out = PDFDoc.OutlineNode[]
  items isa AbstractVector || return out
  for item in items
    item isa AbstractDict || continue
    push!(out, PDFDoc.OutlineNode(
      title=_str(item, "title"),
      page=max(1, _int(item, "page", 1)),
      children=_parse_outline(get(item, "children", Any[]))
    ))
  end
  out
end

function _rect_vec(r::PDFDoc.Rect)::Vector{Float64}
  Float64[r.x, r.y, r.w, r.h]
end

function _pw_flags(password::AbstractString)::Vector{String}
  isempty(password) ? String[] : String["--password", String(password)]
end

# ---------------------------------------------------------------------------
# Inspection, Text Extraction, Search, Selection
# ---------------------------------------------------------------------------

"Inspect `path` and return a populated `PDFDoc.Document`."
function inspect(path::AbstractString; password::AbstractString="")::PDFDoc.Document
  abs_path = abspath(String(path))
  args = String["inspect", _pw_flags(password)..., "--", abs_path]
  raw = _run_bridge(args)

  pages = PDFDoc.PageInfo[]
  for p in get(raw, "pages", Any[])
    idx = _int(p, "index", length(pages) + 1)
    w = _float(p, "width", 612.0)
    h = _float(p, "height", 792.0)
    rot = PDFDoc.normalize_rotation(_int(p, "rotation", 0))
    cb_raw = get(p, "crop_box", nothing)
    mb_raw = get(p, "media_box", nothing)
    crop_box = nothing
    if cb_raw isa AbstractVector && length(cb_raw) == 4
      cb = _parse_rect(cb_raw)
      mb = (mb_raw isa AbstractVector && length(mb_raw) == 4) ? _parse_rect(mb_raw) : PDFDoc.Rect(0.0, 0.0, w, h)
      if !isapprox(cb, mb; atol=1e-3)
        crop_box = cb
      end
    end
    push!(pages, PDFDoc.PageInfo(
      index=idx,
      source_index=idx,
      source_path="",
      width=w,
      height=h,
      rotation=rot,
      crop_box=crop_box,
      blank=false
    ))
  end

  fields = PDFDoc.FormField[]
  for f in get(raw, "fields", Any[])
    opts = String[]
    raw_opts = get(f, "options", Any[])
    if raw_opts isa AbstractVector
      for o in raw_opts
        push!(opts, String(o))
      end
    end
    push!(fields, PDFDoc.FormField(
      id=_str(f, "id"),
      name=_str(f, "name"),
      label=_str(f, "label"),
      kind=_sym(_str(f, "kind", "text"), :text),
      page=max(1, _int(f, "page", 1)),
      rect=_parse_rect(get(f, "rect", nothing)),
      value=_str(f, "value"),
      checked=_bool(f, "checked", false),
      on_state=_str(f, "on_state", "Yes"),
      options=opts,
      multiline=_bool(f, "multiline", false),
      comb=_bool(f, "comb", false),
      max_len=_int(f, "max_len", 0),
      font_size=_float(f, "font_size", 0.0),
      align=_sym(_str(f, "align", "left"), :left),
      read_only=_bool(f, "read_only", false),
      synthetic=false
    ))
  end

  annotations = PDFDoc.Annot[]
  for a in get(raw, "annotations", Any[])
    push!(annotations, PDFDoc.Annot(
      id=_str(a, "id"),
      kind=_sym(_str(a, "kind", "freetext"), :freetext),
      page=max(1, _int(a, "page", 1)),
      rect=_parse_rect(get(a, "rect", nothing)),
      quads=_parse_quads(get(a, "quads", Any[])),
      text=_str(a, "text"),
      color=_str(a, "color", "#ffeb3b"),
      fill_color=_str(a, "fill_color"),
      stroke_width=_float(a, "stroke_width", 2.0),
      opacity=_float(a, "opacity", 1.0),
      font_name=_str(a, "font_name", "Helvetica"),
      font_size=_float(a, "font_size", 12.0),
      align=_sym(_str(a, "align", "left"), :left),
      strokes=_parse_strokes(get(a, "strokes", Any[])),
      line_points=_parse_line_points(get(a, "line_points", nothing)),
      stamp_label=_str(a, "stamp_label"),
      image_path=_str(a, "image_path"),
      author=_str(a, "author"),
      created=_str(a, "created"),
      modified=_str(a, "modified")
    ))
  end

  outline = _parse_outline(get(raw, "outline", Any[]))
  page_texts = String[String(t) for t in get(raw, "page_texts", Any[])]

  PDFDoc.Document(
    path=abs_path,
    title=_str(raw, "title"),
    author=_str(raw, "author"),
    encrypted=_bool(raw, "encrypted", false),
    locked=_bool(raw, "locked", false),
    pages=pages,
    fields=fields,
    annotations=annotations,
    outline=outline,
    page_texts=page_texts,
    next_id=1 + length(fields) + length(annotations)
  )
end

"Extract full text and line-level `TextSpan`s from 1-based `page` of `path`."
function page_text(path::AbstractString, page::Integer; password::AbstractString="")::Tuple{String,Vector{PDFDoc.TextSpan}}
  args = String["text", _pw_flags(password)..., "--", abspath(String(path)), string(Int(page))]
  raw = _run_bridge(args)
  full = _str(raw, "text")
  spans = PDFDoc.TextSpan[]
  for s in get(raw, "spans", Any[])
    push!(spans, PDFDoc.TextSpan(
      page=_int(s, "page", Int(page)),
      rect=_parse_rect(get(s, "rect", nothing)),
      text=_str(s, "text"),
      font_name=_str(s, "font_name"),
      font_size=_float(s, "font_size", 12.0),
      color=_str(s, "color", "#000000")
    ))
  end
  (full, spans)
end

"Case-insensitive full-document text search returning `Vector{PDFDoc.SearchHit}`."
function search(path::AbstractString, query::AbstractString; password::AbstractString="")::Vector{PDFDoc.SearchHit}
  args = String["search", _pw_flags(password)..., "--", abspath(String(path)), String(query)]
  raw = _run_bridge(args)
  hits = PDFDoc.SearchHit[]
  raw isa AbstractVector || return hits
  for h in raw
    push!(hits, PDFDoc.SearchHit(
      page=max(1, _int(h, "page", 1)),
      quads=_parse_quads(get(h, "quads", Any[])),
      snippet=_str(h, "snippet")
    ))
  end
  hits
end

"Select text between PDF points `(x1, y1)` and `(x2, y2)` on 1-based `page`."
function select_text(path::AbstractString, page::Integer, x1::Real, y1::Real, x2::Real, y2::Real;
                     password::AbstractString="")::Tuple{String,Vector{PDFDoc.Rect}}
  args = String[
    "select", _pw_flags(password)..., "--",
    abspath(String(path)), string(Int(page)),
    string(Float64(x1)), string(Float64(y1)), string(Float64(x2)), string(Float64(y2))
  ]
  raw = _run_bridge(args)
  (_str(raw, "text"), _parse_quads(get(raw, "quads", Any[])))
end

# ---------------------------------------------------------------------------
# Saving, Flattening, Page Ops, OCR, Compression, Password Management
# ---------------------------------------------------------------------------

function _serialize_doc_ops(doc::PDFDoc.Document;
                            user_password=nothing,
                            owner_password=nothing,
                            remove_password::Bool=false)::Dict{String,Any}
  pages_json = Dict{String,Any}[]
  for p in doc.pages
    pd = Dict{String,Any}(
      "index" => p.index,
      "source_index" => p.source_index,
      "source_path" => p.source_path,
      "width" => p.width,
      "height" => p.height,
      "rotation" => PDFDoc.normalize_rotation(p.rotation),
      "blank" => p.blank
    )
    if p.crop_box !== nothing
      pd["crop_box"] = _rect_vec(p.crop_box)
      pd["reset_crop"] = false
    else
      pd["reset_crop"] = true
    end
    push!(pages_json, pd)
  end

  fields_json = Dict{String,Any}[]
  for f in doc.fields
    push!(fields_json, Dict{String,Any}(
      "id" => f.id,
      "name" => f.name,
      "label" => f.label,
      "kind" => String(f.kind),
      "page" => f.page,
      "rect" => _rect_vec(f.rect),
      "value" => f.value,
      "checked" => f.checked,
      "on_state" => f.on_state,
      "options" => f.options,
      "multiline" => f.multiline,
      "comb" => f.comb,
      "max_len" => f.max_len,
      "font_size" => f.font_size,
      "align" => String(f.align),
      "read_only" => f.read_only,
      "synthetic" => f.synthetic
    ))
  end

  annots_json = Dict{String,Any}[]
  for a in doc.annotations
    quads_json = [_rect_vec(q) for q in a.quads]
    strokes_json = [[Float64[pt[1], pt[2]] for pt in stroke] for stroke in a.strokes]
    lp_json = Float64[a.line_points[1], a.line_points[2], a.line_points[3], a.line_points[4]]
    push!(annots_json, Dict{String,Any}(
      "id" => a.id,
      "kind" => String(a.kind),
      "page" => a.page,
      "rect" => _rect_vec(a.rect),
      "quads" => quads_json,
      "text" => a.text,
      "color" => a.color,
      "fill_color" => a.fill_color,
      "stroke_width" => a.stroke_width,
      "opacity" => a.opacity,
      "font_name" => a.font_name,
      "font_size" => a.font_size,
      "align" => String(a.align),
      "strokes" => strokes_json,
      "line_points" => lp_json,
      "stamp_label" => a.stamp_label,
      "image_path" => a.image_path,
      "author" => a.author,
      "created" => a.created,
      "modified" => a.modified
    ))
  end

  ops = Dict{String,Any}(
    "title" => doc.title,
    "author" => doc.author,
    "pages" => pages_json,
    "fields" => fields_json,
    "annotations" => annots_json,
    "remove_password" => remove_password
  )
  if user_password !== nothing && !isempty(String(user_password))
    ops["user_password"] = String(user_password)
  end
  if owner_password !== nothing && !isempty(String(owner_password))
    ops["owner_password"] = String(owner_password)
  end
  ops
end

"""
Write `doc`'s full state (pages, rotations, crops, blank/merged pages, form field values,
annotations, and optional encryption) from `in_path` atomically to `out_path`.
"""
function save_pdf(in_path::AbstractString, out_path::AbstractString, doc::PDFDoc.Document;
                  password::AbstractString="",
                  user_password=nothing,
                  owner_password=nothing,
                  remove_password::Bool=false)
  ops = _serialize_doc_ops(doc; user_password, owner_password, remove_password)
  mktempdir() do tmpdir
    ops_path = joinpath(tmpdir, "ops.json")
    write(ops_path, write_json(ops))
    args = String["save", _pw_flags(password)..., "--", abspath(String(in_path)), abspath(String(out_path)), ops_path]
    _run_bridge(args)
  end
  abspath(String(out_path))
end

"Bake all form field values and annotations permanently into page content."
function flatten_pdf(in_path::AbstractString, out_path::AbstractString; password::AbstractString="")
  args = String["flatten", _pw_flags(password)..., "--", abspath(String(in_path)), abspath(String(out_path))]
  _run_bridge(args)
  abspath(String(out_path))
end

"Extract 1-based `pages` (in the given order) from `in_path` into `out_path`."
function extract_pages(in_path::AbstractString, out_path::AbstractString, pages::AbstractVector{<:Integer};
                       password::AbstractString="")
  isempty(pages) && throw(ArgumentError("pages must not be empty"))
  csv = join((string(Int(p)) for p in pages), ",")
  args = String["extract", _pw_flags(password)..., "--", abspath(String(in_path)), abspath(String(out_path)), csv]
  _run_bridge(args)
  abspath(String(out_path))
end

"""
Merge all pages of `add_path` into `base_path` (after 1-based page `after`, or at the end
if `after === nothing`) and write the combined PDF to `out_path`.
"""
function merge_pdf(base_path::AbstractString, add_path::AbstractString, out_path::AbstractString;
                   after=nothing, password::AbstractString="")
  base_abs = abspath(String(base_path))
  add_abs = abspath(String(add_path))
  base_doc = inspect(base_abs; password=password)
  base_doc.locked && error("Base PDF is password-protected and could not be unlocked: $(base_path)")
  add_doc = inspect(add_abs)
  add_doc.locked && error("PDF to merge is password-protected: $(add_path)")

  n_base = length(base_doc.pages)
  n_add = length(add_doc.pages)
  insert_after = after === nothing ? n_base : clamp(Int(after), 0, n_base)

  combined_pages = PDFDoc.PageInfo[]
  for i in 1:insert_after
    p = deepcopy(base_doc.pages[i])
    p.index = length(combined_pages) + 1
    push!(combined_pages, p)
  end
  for p_add in add_doc.pages
    p = deepcopy(p_add)
    p.source_path = add_abs
    p.source_index = p_add.index
    p.index = length(combined_pages) + 1
    push!(combined_pages, p)
  end
  for i in (insert_after + 1):n_base
    p = deepcopy(base_doc.pages[i])
    p.index = length(combined_pages) + 1
    push!(combined_pages, p)
  end

  combined_fields = PDFDoc.FormField[]
  for f in base_doc.fields
    fc = deepcopy(f)
    if fc.page > insert_after
      fc.page += n_add
    end
    push!(combined_fields, fc)
  end
  for f in add_doc.fields
    fc = deepcopy(f)
    fc.page += insert_after
    push!(combined_fields, fc)
  end

  combined_annots = PDFDoc.Annot[]
  for a in base_doc.annotations
    ac = deepcopy(a)
    if ac.page > insert_after
      ac.page += n_add
    end
    push!(combined_annots, ac)
  end
  for a in add_doc.annotations
    ac = deepcopy(a)
    ac.page += insert_after
    push!(combined_annots, ac)
  end

  merged = PDFDoc.Document(
    path=base_abs,
    title=base_doc.title,
    author=base_doc.author,
    pages=combined_pages,
    fields=combined_fields,
    annotations=combined_annots
  )
  save_pdf(base_abs, out_path, merged; password=password)
end

"Run Apple Vision OCR on `in_path` and embed an invisible selectable text layer into `out_path`."
function ocr_pdf(in_path::AbstractString, out_path::AbstractString;
                 pages=nothing, password::AbstractString="")
  args = String["ocr"]
  if pages !== nothing
    csv = join((string(Int(p)) for p in pages), ",")
    if !isempty(csv)
      push!(args, "--pages", csv)
    end
  end
  append!(args, _pw_flags(password))
  push!(args, "--", abspath(String(in_path)), abspath(String(out_path)))
  raw = _run_bridge(args)
  ocr_pages = Int[round(Int, Float64(x)) for x in get(raw, "pages_ocr", Any[])]
  (pages_ocr=ocr_pages, words_found=_int(raw, "words_found", 0))
end

"Compress `in_path` to `out_path` using JPEG re-encoding at `dpi`/`quality` while preserving small vector pages."
function compress_pdf(in_path::AbstractString, out_path::AbstractString;
                      dpi::Real=150, quality::Real=0.72, password::AbstractString="")
  args = String[
    "compress",
    "--dpi", string(Float64(dpi)),
    "--quality", string(Float64(quality)),
    _pw_flags(password)...,
    "--",
    abspath(String(in_path)), abspath(String(out_path))
  ]
  raw = _run_bridge(args)
  (original_bytes=_int(raw, "original_bytes", 0), compressed_bytes=_int(raw, "compressed_bytes", 0))
end

"Unlock password-protected `in_path` with `password` and write an unencrypted copy to `out_path`."
function unlock_pdf(in_path::AbstractString, out_path::AbstractString, password::AbstractString)
  doc = inspect(in_path; password=password)
  doc.locked && error("Could not unlock PDF with provided password")
  save_pdf(in_path, out_path, doc; password=password, remove_password=true)
end

"""
Zero-dependency macOS fallback redaction: rasterizes only pages containing `redactions`
at 300 DPI with solid fill + optional overlay label baked into pixels, leaving untouched
pages as crisp original vector pages. Guarantees zero hidden text leaks.
"""
function redact_fallback(in_path::AbstractString, out_path::AbstractString,
                         redactions::AbstractVector{PDFDoc.Redaction};
                         password::AbstractString="")
  reds_json = Dict{String,Any}[]
  for r in redactions
    nr = PDFDoc.normalize_rect(r.rect)
    isempty(nr) && continue
    push!(reds_json, Dict{String,Any}(
      "page" => r.page,
      "rect" => _rect_vec(nr),
      "color" => isempty(r.color) ? "#000000" : r.color,
      "label" => r.label
    ))
  end
  ops = Dict{String,Any}("redactions" => reds_json)
  if !isempty(password)
    ops["password"] = String(password)
  end
  mktempdir() do tmpdir
    ops_path = joinpath(tmpdir, "redact_ops.json")
    write(ops_path, write_json(ops))
    args = String["redact-fallback", "--", abspath(String(in_path)), abspath(String(out_path)), ops_path]
    _run_bridge(args)
  end
  abspath(String(out_path))
end

"""
Zero-dependency macOS fallback in-place text editing: erases original glyphs inside each
`edit.rect` on affected pages (preserving non-overlapping text as searchable and untouched
pages as crisp original vectors) and draws `edit.replacement` as crisp CoreText PDF text.
"""
function edit_text_fallback(in_path::AbstractString, out_path::AbstractString,
                            edits::AbstractVector{PDFDoc.TextEdit};
                            password::AbstractString="")
  edits_json = Dict{String,Any}[]
  for e in edits
    nr = PDFDoc.normalize_rect(e.rect)
    isempty(nr) && continue
    push!(edits_json, Dict{String,Any}(
      "page" => e.page,
      "rect" => _rect_vec(nr),
      "original" => e.original,
      "replacement" => e.replacement,
      "font_name" => isempty(e.font_name) ? "Helvetica" : e.font_name,
      "font_size" => e.font_size > 0 ? e.font_size : 12.0,
      "color" => isempty(e.color) ? "#000000" : e.color
    ))
  end
  ops = Dict{String,Any}("edits" => edits_json)
  if !isempty(password)
    ops["password"] = String(password)
  end
  mktempdir() do tmpdir
    ops_path = joinpath(tmpdir, "edit_text_ops.json")
    write(ops_path, write_json(ops))
    args = String["edit-text-fallback", "--", abspath(String(in_path)), abspath(String(out_path)), ops_path]
    _run_bridge(args)
  end
  abspath(String(out_path))
end

# ---------------------------------------------------------------------------
# Test Fixture Generators
# ---------------------------------------------------------------------------

"Generate a 2-page AcroForm test PDF fixture at `out_path`."
function make_test_form(out_path::AbstractString)
  abs_out = abspath(String(out_path))
  _run_bridge(String["make-fixture", abs_out])
  abs_out
end

"Generate a raster-only (no text layer) scanned test PDF fixture at `out_path`."
function make_scanned_fixture(out_path::AbstractString)
  abs_out = abspath(String(out_path))
  _run_bridge(String["make-scanned-fixture", abs_out])
  abs_out
end
