# Pure-Julia PDF document model, coordinate transforms, reading-order sorting,
# and structured `:text` abstraction level (`⌘E`).
#
# This module intentionally has no UI.jl, Skia, or platform FFI dependencies so
# it loads and tests instantaneously and can be shared across rendering, form
# filling, annotations, persistence, and CLI tools.

@use "github.com/jkroso/Prospects.jl" @def

# ---------------------------------------------------------------------------
# Geometry
# ---------------------------------------------------------------------------

"Axis-aligned rectangle in PDF points (bottom-left origin) or view points (top-left origin)."
struct Rect
  x::Float64
  y::Float64
  w::Float64
  h::Float64
end

Rect(x::Real, y::Real, w::Real, h::Real) = Rect(Float64(x), Float64(y), Float64(w), Float64(h))
Rect(; x::Real=0.0, y::Real=0.0, w::Real=0.0, h::Real=0.0) = Rect(Float64(x), Float64(y), Float64(w), Float64(h))

Base.isempty(r::Rect) = r.w <= 0.0 || r.h <= 0.0

function Base.isapprox(a::Rect, b::Rect; kwargs...)
  isapprox(a.x, b.x; kwargs...) &&
  isapprox(a.y, b.y; kwargs...) &&
  isapprox(a.w, b.w; kwargs...) &&
  isapprox(a.h, b.h; kwargs...)
end

"Return an equivalent `Rect` with non-negative `w` and `h`."
function normalize_rect(r::Rect)::Rect
  x = r.w < 0.0 ? r.x + r.w : r.x
  y = r.h < 0.0 ? r.y + r.h : r.y
  Rect(x, y, abs(r.w), abs(r.h))
end

"Construct a normalized `Rect` spanning two opposite corner points."
function normalize_rect(x1::Real, y1::Real, x2::Real, y2::Real)::Rect
  fx1, fy1, fx2, fy2 = Float64(x1), Float64(y1), Float64(x2), Float64(y2)
  Rect(min(fx1, fx2), min(fy1, fy2), abs(fx2 - fx1), abs(fy2 - fy1))
end

"True when `(x, y)` lies inside or on the boundary of non-empty rectangle `r`."
function contains_point(r::Rect, x::Real, y::Real)::Bool
  isempty(r) && return false
  fx, fy = Float64(x), Float64(y)
  r.x <= fx <= r.x + r.w && r.y <= fy <= r.y + r.h
end

contains_point(r::Rect, pt::NTuple{2,<:Real})::Bool = contains_point(r, pt[1], pt[2])

"True when non-empty rectangles `a` and `b` have non-zero overlapping area."
function intersects(a::Rect, b::Rect)::Bool
  (isempty(a) || isempty(b)) && return false
  a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
end

"Smallest `Rect` enclosing both `a` and `b`, ignoring empty inputs."
function union_rect(a::Rect, b::Rect)::Rect
  isempty(a) && return b
  isempty(b) && return a
  x1 = min(a.x, b.x)
  y1 = min(a.y, b.y)
  x2 = max(a.x + a.w, b.x + b.w)
  y2 = max(a.y + a.h, b.y + b.h)
  Rect(x1, y1, x2 - x1, y2 - y1)
end

"Smallest `Rect` enclosing all non-empty rectangles in `rects`."
function union_rect(rects::AbstractVector{Rect})::Rect
  acc = Rect()
  for r in rects
    acc = union_rect(acc, r)
  end
  acc
end

# ---------------------------------------------------------------------------
# Document Data Model
# ---------------------------------------------------------------------------

"Metadata and layout properties for a single page in a PDF document."
@def mutable struct PageInfo
  index::Int = 1                         # 1-based current page index in document
  source_index::Int = 1                  # 1-based original page index in source_path (0 for blank page)
  source_path::String = ""               # empty means document's own path; non-empty for merged pages
  width::Float64 = 612.0                 # unrotated cropBox width in PDF points
  height::Float64 = 792.0                # unrotated cropBox height in PDF points
  rotation::Int = 0                      # clockwise rotation normalized to 0, 90, 180, 270
  crop_box::Union{Nothing,Rect} = nothing # optional user crop in unrotated PDF points
  blank::Bool = false
end

"An interactive AcroForm or flat-form-detected field."
@def mutable struct FormField
  id::String = ""
  name::String = ""                      # AcroForm field name (shared across radio siblings)
  label::String = ""                     # human-readable label / tooltip / detected flat-form label
  kind::Symbol = :text                   # :text, :checkbox, :radio, :choice, :signature, :button
  page::Int = 1
  rect::Rect = Rect()                    # unrotated PDF bottom-left coordinates
  value::String = ""
  checked::Bool = false
  on_state::String = "Yes"               # radio/checkbox export value
  options::Vector{String} = String[]
  multiline::Bool = false
  comb::Bool = false
  max_len::Int = 0
  font_size::Float64 = 0.0               # 0 = auto
  align::Symbol = :left                  # :left, :center, :right
  read_only::Bool = false
  synthetic::Bool = false                # true for flat-form detected fields
end

"A markup, drawing, text, stamp, image, signature, or redaction annotation."
@def mutable struct Annot
  id::String = ""
  kind::Symbol = :freetext               # :highlight, :underline, :strikeout, :freetext, :note, :ink,
                                         # :line, :arrow, :rect, :oval, :stamp, :image, :signature,
                                         # :check, :cross, :dot, :redact
  page::Int = 1
  rect::Rect = Rect()                    # unrotated PDF bottom-left coordinates
  quads::Vector{Rect} = Rect[]           # text markup quads (highlights/underlines/strikeouts)
  text::String = ""                      # FreeText body, Note contents, or comment on markup
  color::String = "#ffeb3b"              # hex color #rrggbb or #rrggbbaa
  fill_color::String = ""                # empty = transparent/none
  stroke_width::Float64 = 2.0
  opacity::Float64 = 1.0
  font_name::String = "Helvetica"
  font_size::Float64 = 12.0
  align::Symbol = :left
  strokes::Vector{Vector{NTuple{2,Float64}}} = Vector{NTuple{2,Float64}}[]
  line_points::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0) # (x1, y1, x2, y2) for :line / :arrow
  stamp_label::String = ""
  image_path::String = ""
  author::String = ""
  created::String = ""
  modified::String = ""
end

"A bookmark / table-of-contents node."
@def mutable struct OutlineNode
  title::String = ""
  page::Int = 1
  children::Vector{OutlineNode} = OutlineNode[]
end

"An extracted text span on a page with style and bounding box."
@def mutable struct TextSpan
  page::Int = 1
  rect::Rect = Rect()
  text::String = ""
  font_name::String = ""
  font_size::Float64 = 12.0
  color::String = "#000000"
end

"A text search match on a page."
@def mutable struct SearchHit
  page::Int = 1
  quads::Vector{Rect} = Rect[]
  snippet::String = ""
end

"A direct text replacement edit on a page."
@def mutable struct TextEdit
  id::String = ""
  page::Int = 1
  rect::Rect = Rect()
  original::String = ""
  replacement::String = ""
  font_name::String = "Helvetica"
  font_size::Float64 = 12.0
  color::String = "#000000"
end

"A pending or applied redaction box on a page."
@def mutable struct Redaction
  id::String = ""
  page::Int = 1
  rect::Rect = Rect()
  color::String = "#000000"
  label::String = ""
end

"In-memory representation of an open PDF document and its edits."
@def mutable struct Document
  path::String = ""
  title::String = ""
  author::String = ""
  encrypted::Bool = false
  locked::Bool = false
  pages::Vector{PageInfo} = PageInfo[]
  fields::Vector{FormField} = FormField[]
  annotations::Vector{Annot} = Annot[]
  outline::Vector{OutlineNode} = OutlineNode[]
  page_texts::Vector{String} = String[]
  text_edits::Vector{TextEdit} = TextEdit[]
  redactions::Vector{Redaction} = Redaction[]
  next_id::Int = 1
end

# ---------------------------------------------------------------------------
# Document Helpers
# ---------------------------------------------------------------------------

function _id_exists(doc::Document, candidate::String)::Bool
  any(a -> a.id == candidate, doc.annotations) ||
  any(f -> f.id == candidate, doc.fields) ||
  any(t -> t.id == candidate, doc.text_edits) ||
  any(r -> r.id == candidate, doc.redactions)
end

"Generate a unique identifier with `prefix` (e.g. `\"a1\"`, `\"a2\"`) and advance `doc.next_id`."
function fresh_id!(doc::Document, prefix::AbstractString="a")::String
  while true
    id = string(prefix, doc.next_id)
    doc.next_id += 1
    _id_exists(doc, id) || return id
  end
end

"Normalize any clockwise rotation angle in degrees to `0`, `90`, `180`, or `270`."
normalize_rotation(deg::Integer)::Int = mod(round(Int, deg / 90) * 90, 360)

"Visible page box in unrotated PDF points (`crop_box` if set, otherwise full page)."
function effective_box(p::PageInfo)::Rect
  p.crop_box === nothing ? Rect(0.0, 0.0, p.width, p.height) : normalize_rect(p.crop_box)
end

"Displayed `(width, height)` in points after applying `crop_box` and `rotation`."
function display_size(p::PageInfo)::NTuple{2,Float64}
  box = effective_box(p)
  rot = normalize_rotation(p.rotation)
  rot == 90 || rot == 270 ? (box.h, box.w) : (box.w, box.h)
end

"Return an independent copy of `doc` for undo/redo snapshots, sharing immutable `page_texts` strings."
function deepcopy_doc(doc::Document)::Document
  Document(
    path=doc.path,
    title=doc.title,
    author=doc.author,
    encrypted=doc.encrypted,
    locked=doc.locked,
    pages=deepcopy(doc.pages),
    fields=deepcopy(doc.fields),
    annotations=deepcopy(doc.annotations),
    outline=deepcopy(doc.outline),
    page_texts=copy(doc.page_texts),
    text_edits=deepcopy(doc.text_edits),
    redactions=deepcopy(doc.redactions),
    next_id=doc.next_id,
  )
end

# ---------------------------------------------------------------------------
# Coordinate Transforms (PDF bottom-left unrotated <-> View top-left displayed)
# ---------------------------------------------------------------------------

"""
Convert a point `(x, y)` from unrotated PDF user-space coordinates (bottom-left origin)
into displayed view coordinates (top-left origin), accounting for `crop_box` and
clockwise `rotation`.
"""
function pdf_to_view(p::PageInfo, x::Real, y::Real)::NTuple{2,Float64}
  box = effective_box(p)
  lx = Float64(x) - box.x
  ly = Float64(y) - box.y
  bw, bh = box.w, box.h
  rot = normalize_rotation(p.rotation)
  if rot == 0
    (lx, bh - ly)
  elseif rot == 90
    (ly, lx)
  elseif rot == 180
    (bw - lx, ly)
  else # 270
    (bh - ly, bw - lx)
  end
end

"""
Convert a point `(vx, vy)` from displayed view coordinates (top-left origin)
back into unrotated PDF user-space coordinates (bottom-left origin), accounting
for `crop_box` and clockwise `rotation`.
"""
function view_to_pdf(p::PageInfo, vx::Real, vy::Real)::NTuple{2,Float64}
  box = effective_box(p)
  fvx, fvy = Float64(vx), Float64(vy)
  bw, bh = box.w, box.h
  rot = normalize_rotation(p.rotation)
  lx, ly = if rot == 0
    (fvx, bh - fvy)
  elseif rot == 90
    (fvy, fvx)
  elseif rot == 180
    (bw - fvx, fvy)
  else # 270
    (bw - fvy, bh - fvx)
  end
  (box.x + lx, box.y + ly)
end

"Transform an unrotated PDF `Rect` into a normalized displayed view `Rect`."
function pdf_rect_to_view(p::PageInfo, r::Rect)::Rect
  rn = normalize_rect(r)
  x1, y1 = pdf_to_view(p, rn.x, rn.y)
  x2, y2 = pdf_to_view(p, rn.x + rn.w, rn.y + rn.h)
  normalize_rect(x1, y1, x2, y2)
end

"Transform a displayed view `Rect` back into a normalized unrotated PDF `Rect`."
function view_rect_to_pdf(p::PageInfo, r::Rect)::Rect
  rn = normalize_rect(r)
  x1, y1 = view_to_pdf(p, rn.x, rn.y)
  x2, y2 = view_to_pdf(p, rn.x + rn.w, rn.y + rn.h)
  normalize_rect(x1, y1, x2, y2)
end

# ---------------------------------------------------------------------------
# Reading-Order Field Sorting
# ---------------------------------------------------------------------------

function _page_info_for(pages::AbstractVector{PageInfo}, page_num::Int)::PageInfo
  if 1 <= page_num <= length(pages)
    return pages[page_num]
  end
  PageInfo(index=page_num)
end

"""
Sort `fields` into visual reading order: ascending page, then visual rows grouped
within `band_tol` points of view-space top (`vr.y`), then left-to-right (`vr.x`)
within each row. Set `include_readonly=false` to skip read-only fields.
"""
function sorted_fields(fields::AbstractVector{FormField},
                       pages::AbstractVector{PageInfo};
                       band_tol::Real=10.0,
                       include_readonly::Bool=true)::Vector{FormField}
  tol = Float64(band_tol)
  items = NamedTuple{(:page, :y, :x, :ord, :field),Tuple{Int,Float64,Float64,Int,FormField}}[]
  for (ord, f) in enumerate(fields)
    (!include_readonly && f.read_only) && continue
    p = _page_info_for(pages, f.page)
    vr = pdf_rect_to_view(p, f.rect)
    push!(items, (page=f.page, y=vr.y, x=vr.x, ord=ord, field=f))
  end
  isempty(items) && return FormField[]

  # Sort by page, then view y, then view x, preserving input order on exact ties.
  sort!(items, by = it -> (it.page, it.y, it.x, it.ord))

  out = FormField[]
  sizehint!(out, length(items))
  i = 1
  n = length(items)
  while i <= n
    pg = items[i].page
    band_top = items[i].y
    j = i + 1
    while j <= n && items[j].page == pg && (items[j].y - band_top) <= tol
      j += 1
    end
    row = items[i:j-1]
    sort!(row, by = it -> (it.x, it.y, it.ord))
    for it in row
      push!(out, it.field)
    end
    i = j
  end
  out
end

sorted_fields(doc::Document; kwargs...) = sorted_fields(doc.fields, doc.pages; kwargs...)

# ---------------------------------------------------------------------------
# Structured `:text` Abstraction Level (`⌘E`)
# ---------------------------------------------------------------------------

_field_key(f::FormField)::String = isempty(f.name) ? f.id : f.name

function _write_field_entry(io::IO, key::String, val::String)
  norm = replace(val, "\r\n" => "\n", "\r" => "\n")
  if occursin('\n', norm)
    println(io, key, ":")
    for line in split(norm, '\n')
      println(io, "  ", line)
    end
  elseif isempty(norm)
    println(io, key, ":")
  else
    println(io, key, ": ", norm)
  end
end

function _annot_summary(a::Annot)::String
  if !isempty(a.text)
    single = strip(replace(a.text, "\r\n" => " ", '\r' => ' ', '\n' => ' '))
    return String(single)
  elseif !isempty(a.stamp_label)
    return a.stamp_label
  elseif !isempty(a.image_path)
    return basename(a.image_path)
  end
  ""
end

"""
Format `doc` as a clean, human-editable plain-text document for Ladder's `:text`
abstraction level (`⌘E`). Includes metadata header, editable `## Form Fields`
(with radio deduplication, `# options:` hints, and lossless indented multiline
values), read-only `## Annotations` summary, and `## Page N` text blocks.
"""
function format_structured_text(doc::Document)::String
  io = IOBuffer()
  heading = !isempty(doc.path) ? basename(doc.path) :
            !isempty(doc.title) ? doc.title : "Untitled PDF"
  println(io, "# ", heading)
  if !isempty(doc.title) && doc.title != heading
    println(io, "# Title: ", doc.title)
  end
  if !isempty(doc.author)
    println(io, "# Author: ", doc.author)
  end
  println(io, "# Pages: ", length(doc.pages))

  # ## Form Fields
  ordered = sorted_fields(doc.fields, doc.pages)
  has_emitted_fields = false
  fields_io = IOBuffer()
  seen_radios = Set{String}()

  for f in ordered
    f.kind == :button && continue
    key = _field_key(f)
    isempty(key) && continue

    if f.kind == :radio
      key in seen_radios && continue
      push!(seen_radios, key)
      siblings = [s for s in ordered if s.kind == :radio && _field_key(s) == key]
      opts = String[]
      for s in siblings
        if !isempty(s.on_state) && !(s.on_state in opts)
          push!(opts, s.on_state)
        end
      end
      selected = ""
      for s in siblings
        if s.checked
          selected = isempty(s.on_state) ? s.value : s.on_state
          break
        end
      end
      if isempty(selected)
        for s in siblings
          if !isempty(s.value)
            selected = s.value
            break
          end
        end
      end
      if !isempty(opts)
        println(fields_io, "# options: ", join(opts, " | "))
      end
      _write_field_entry(fields_io, key, selected)
      has_emitted_fields = true
    elseif f.kind == :checkbox
      _write_field_entry(fields_io, key, f.checked ? "true" : "false")
      has_emitted_fields = true
    elseif f.kind == :choice
      if !isempty(f.options)
        println(fields_io, "# options: ", join(f.options, " | "))
      end
      _write_field_entry(fields_io, key, f.value)
      has_emitted_fields = true
    elseif f.kind == :signature
      if !isempty(f.value)
        _write_field_entry(fields_io, key, f.value)
        has_emitted_fields = true
      else
        println(fields_io, "# signature: ", key)
        has_emitted_fields = true
      end
    else # :text (or fallback)
      _write_field_entry(fields_io, key, f.value)
      has_emitted_fields = true
    end
  end

  if has_emitted_fields
    println(io)
    println(io, "## Form Fields")
    print(io, String(take!(fields_io)))
  end

  # ## Annotations (read-only reference comments grouped by page)
  if !isempty(doc.annotations)
    println(io)
    println(io, "## Annotations")
    ann_items = map(enumerate(doc.annotations)) do (ord, a)
      vr = pdf_rect_to_view(_page_info_for(doc.pages, a.page), a.rect)
      (page=a.page, y=vr.y, x=vr.x, ord=ord, annot=a)
    end
    sort!(ann_items, by = it -> (it.page, it.y, it.x, it.ord))
    current_page = 0
    for it in ann_items
      a = it.annot
      if a.page != current_page
        current_page = a.page
        println(io, "# Page ", current_page, ":")
      end
      summary = _annot_summary(a)
      author_part = isempty(a.author) ? "" : " — $(a.author)"
      if isempty(summary)
        println(io, "#   [", a.kind, "]", author_part)
      else
        println(io, "#   [", a.kind, "] ", summary, author_part)
      end
    end
  end

  # ## Page N extracted text blocks
  for (i, page_text) in enumerate(doc.page_texts)
    println(io)
    println(io, "## Page ", i)
    norm_pt = replace(page_text, "\r\n" => "\n", "\r" => "\n")
    if !isempty(norm_pt)
      print(io, norm_pt)
      endswith(norm_pt, '\n') || println(io)
    end
  end

  String(take!(io))
end

"""
Parse edited `## Form Fields` entries from a structured `:text` representation
back into a `Dict{String,String}` mapping field name to value string.
Ignores `#` comments, headers, and all sections outside `## Form Fields`, and
reconstructs indented multiline continuation lines losslessly.
"""
function parse_structured_updates(text::AbstractString)::Dict{String,String}
  updates = Dict{String,String}()
  norm = replace(String(text), "\r\n" => "\n", "\r" => "\n")
  lines = split(norm, '\n')

  in_fields = false
  current_key::Union{Nothing,String} = nothing
  current_lines = String[]
  has_inline = false
  pending_blanks = 0

  function flush!()
    if current_key !== nothing
      updates[current_key] = join(current_lines, "\n")
      current_key = nothing
      empty!(current_lines)
      has_inline = false
      pending_blanks = 0
    end
  end

  for line in lines
    trimmed = strip(line)
    if !in_fields
      if lowercase(trimmed) == "## form fields"
        in_fields = true
      end
      continue
    end

    # Any next `## ` section header ends the Form Fields section.
    if startswith(line, "## ") || lowercase(trimmed) == "##"
      flush!()
      break
    end

    # Indented continuation line for the current field (2 spaces or 1 tab).
    if current_key !== nothing && (startswith(line, "  ") || startswith(line, "\t"))
      content = startswith(line, "  ") ? line[3:end] : line[2:end]
      if !has_inline && length(current_lines) == 1 && isempty(current_lines[1])
        empty!(current_lines)
      end
      for _ in 1:pending_blanks
        push!(current_lines, "")
      end
      pending_blanks = 0
      push!(current_lines, String(content))
      has_inline = true
      continue
    end

    # Blank line: might be an empty line inside a multiline block (if editor trimmed spaces),
    # or a separator before the next entry. Buffer until we see whether continuation follows.
    if isempty(trimmed)
      if current_key !== nothing
        pending_blanks += 1
      end
      continue
    end

    # Top-level comment line ends any pending field and is ignored.
    if startswith(lstrip(line), "#")
      flush!()
      continue
    end

    # `key: value` entry.
    colon_idx = findfirst(':', line)
    if colon_idx !== nothing
      flush!()
      key = strip(line[1:prevind(line, colon_idx)])
      if !isempty(key)
        rest = line[nextind(line, colon_idx):end]
        val = startswith(rest, ' ') ? rest[2:end] : rest
        current_key = String(key)
        push!(current_lines, String(val))
        has_inline = !isempty(val)
        pending_blanks = 0
      end
    end
  end

  flush!()
  updates
end
