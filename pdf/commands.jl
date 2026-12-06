# Typed undoable command layer for Ladder's PDF editor.
#
# Every mutation to a PDF document (mouse drags, form edits, annotations,
# page organizer operations, structured `:text` sync, and agent tool calls)
# flows through `EditState` and the commands in this module.

@use "github.com/jkroso/Prospects.jl" @def
@use "./document" => PDFDoc

# ---------------------------------------------------------------------------
# Undo / Redo State & Batching
# ---------------------------------------------------------------------------

"A single reversible edit step storing immutable before/after document snapshots."
struct UndoStep
  label::String
  before::PDFDoc.Document
  after::PDFDoc.Document
  version_before::Int
  version_after::Int
end

function UndoStep(label::AbstractString,
                  before::PDFDoc.Document,
                  after::PDFDoc.Document,
                  version_before::Int=0,
                  version_after::Int=version_before + 1)
  UndoStep(String(label), before, after, version_before, version_after)
end

"Mutable editing session wrapping a `PDFDoc.Document` with undo/redo and batching."
@def mutable struct EditState
  doc::PDFDoc.Document = PDFDoc.Document()
  undo::Vector{UndoStep} = UndoStep[]
  redo::Vector{UndoStep} = UndoStep[]
  version::Int = 0
  saved_version::Int = 0
  next_version::Int = 1
  batch_depth::Int = 0
  batch_label::String = ""
  batch_before::Union{Nothing,PDFDoc.Document} = nothing
  max_undo::Int = 200
end

EditState(doc::PDFDoc.Document; kwargs...) = EditState(; doc=doc, kwargs...)

"True when the current document state differs from the last saved version."
edited(s::EditState)::Bool = s.version != s.saved_version

"Record the current document version as saved."
function mark_saved!(s::EditState)::EditState
  s.saved_version = s.version
  s
end

can_undo(s::EditState)::Bool = !isempty(s.undo)
can_redo(s::EditState)::Bool = !isempty(s.redo)
undo_label(s::EditState)::String = isempty(s.undo) ? "" : s.undo[end].label
redo_label(s::EditState)::String = isempty(s.redo) ? "" : s.redo[end].label

# ---------------------------------------------------------------------------
# Structural Document Equality (for batch no-op detection)
# ---------------------------------------------------------------------------

function _struct_equal(a::PDFDoc.PageInfo, b::PDFDoc.PageInfo)::Bool
  a.index == b.index &&
  a.source_index == b.source_index &&
  a.source_path == b.source_path &&
  a.width == b.width &&
  a.height == b.height &&
  a.rotation == b.rotation &&
  a.crop_box == b.crop_box &&
  a.blank == b.blank
end

function _struct_equal(a::PDFDoc.FormField, b::PDFDoc.FormField)::Bool
  a.id == b.id &&
  a.name == b.name &&
  a.label == b.label &&
  a.kind == b.kind &&
  a.page == b.page &&
  a.rect == b.rect &&
  a.value == b.value &&
  a.checked == b.checked &&
  a.on_state == b.on_state &&
  a.options == b.options &&
  a.multiline == b.multiline &&
  a.comb == b.comb &&
  a.max_len == b.max_len &&
  a.font_size == b.font_size &&
  a.align == b.align &&
  a.read_only == b.read_only &&
  a.synthetic == b.synthetic
end

function _struct_equal(a::PDFDoc.Annot, b::PDFDoc.Annot)::Bool
  a.id == b.id &&
  a.kind == b.kind &&
  a.page == b.page &&
  a.rect == b.rect &&
  a.quads == b.quads &&
  a.text == b.text &&
  a.color == b.color &&
  a.fill_color == b.fill_color &&
  a.stroke_width == b.stroke_width &&
  a.opacity == b.opacity &&
  a.font_name == b.font_name &&
  a.font_size == b.font_size &&
  a.align == b.align &&
  a.strokes == b.strokes &&
  a.line_points == b.line_points &&
  a.stamp_label == b.stamp_label &&
  a.image_path == b.image_path &&
  a.author == b.author &&
  a.created == b.created &&
  a.modified == b.modified
end

function _struct_equal(a::PDFDoc.OutlineNode, b::PDFDoc.OutlineNode)::Bool
  a.title == b.title &&
  a.page == b.page &&
  _vec_equal(a.children, b.children)
end

function _struct_equal(a::PDFDoc.TextEdit, b::PDFDoc.TextEdit)::Bool
  a.id == b.id &&
  a.page == b.page &&
  a.rect == b.rect &&
  a.original == b.original &&
  a.replacement == b.replacement &&
  a.font_name == b.font_name &&
  a.font_size == b.font_size &&
  a.color == b.color
end

function _struct_equal(a::PDFDoc.Redaction, b::PDFDoc.Redaction)::Bool
  a.id == b.id &&
  a.page == b.page &&
  a.rect == b.rect &&
  a.color == b.color &&
  a.label == b.label
end

function _vec_equal(a::AbstractVector, b::AbstractVector)::Bool
  length(a) == length(b) || return false
  for i in eachindex(a, b)
    _struct_equal(a[i], b[i]) || return false
  end
  true
end

function _docs_equal(a::PDFDoc.Document, b::PDFDoc.Document)::Bool
  a.path == b.path &&
  a.title == b.title &&
  a.author == b.author &&
  a.encrypted == b.encrypted &&
  a.locked == b.locked &&
  a.page_texts == b.page_texts &&
  a.next_id == b.next_id &&
  _vec_equal(a.pages, b.pages) &&
  _vec_equal(a.fields, b.fields) &&
  _vec_equal(a.annotations, b.annotations) &&
  _vec_equal(a.outline, b.outline) &&
  _vec_equal(a.text_edits, b.text_edits) &&
  _vec_equal(a.redactions, b.redactions)
end

# ---------------------------------------------------------------------------
# Undo Recording, Batching, Undo/Redo
# ---------------------------------------------------------------------------

function _push_undo!(s::EditState, label::AbstractString, before::PDFDoc.Document)
  vb = s.version
  va = s.next_version
  s.next_version += 1
  s.version = va
  if s.max_undo > 0
    # Reuse the previous step's immutable `after` snapshot when versions align to halve snapshot memory
    shared_before = !isempty(s.undo) && s.undo[end].version_after == vb ? s.undo[end].after : before
    after = PDFDoc.deepcopy_doc(s.doc)
    push!(s.undo, UndoStep(String(label), shared_before, after, vb, va))
    if length(s.undo) > s.max_undo
      deleteat!(s.undo, 1:(length(s.undo) - s.max_undo))
    end
  else
    empty!(s.undo)
  end
  empty!(s.redo)
  nothing
end

function _record!(f::Function, s::EditState, label::AbstractString)
  if s.batch_depth > 0
    _, res = f()
    return res
  end
  # When the previous undo step already holds an immutable snapshot of the current version, avoid a redundant pre-edit deepcopy
  has_prev = s.max_undo > 0 && !isempty(s.undo) && s.undo[end].version_after == s.version
  before = has_prev ? s.undo[end].after : PDFDoc.deepcopy_doc(s.doc)
  changed, res = try
    f()
  catch
    s.doc = has_prev ? PDFDoc.deepcopy_doc(before) : before
    rethrow()
  end
  changed && _push_undo!(s, label, before)
  res
end

"""
Group multiple mutations into a single undoable step labeled `label`.
Supports arbitrary nesting; if `f()` throws, rolls back `s.doc` cleanly and rethrows.
"""
function batch!(f::Function, s::EditState, label::AbstractString="Edit")
  if s.batch_depth == 0
    s.batch_before = PDFDoc.deepcopy_doc(s.doc)
    s.batch_label = String(label)
    s.batch_depth = 1
    res = try
      f()
    catch
      s.doc = s.batch_before
      s.batch_depth = 0
      s.batch_label = ""
      s.batch_before = nothing
      rethrow()
    end
    before = s.batch_before
    lbl = s.batch_label
    s.batch_depth = 0
    s.batch_label = ""
    s.batch_before = nothing
    if !_docs_equal(before, s.doc)
      _push_undo!(s, lbl, before)
    end
    return res
  else
    inner_before = PDFDoc.deepcopy_doc(s.doc)
    s.batch_depth += 1
    res = try
      f()
    catch
      s.doc = inner_before
      s.batch_depth -= 1
      rethrow()
    end
    s.batch_depth -= 1
    return res
  end
end

"Revert the most recent edit step. Returns `true` if a step was undone."
function undo!(s::EditState)::Bool
  s.batch_depth > 0 && error("Cannot undo! while inside an active batch!")
  isempty(s.undo) && return false
  step = pop!(s.undo)
  s.doc = PDFDoc.deepcopy_doc(step.before)
  s.version = step.version_before
  push!(s.redo, step)
  true
end

"Re-apply the most recently undone edit step. Returns `true` if a step was redone."
function redo!(s::EditState)::Bool
  s.batch_depth > 0 && error("Cannot redo! while inside an active batch!")
  isempty(s.redo) && return false
  step = pop!(s.redo)
  s.doc = PDFDoc.deepcopy_doc(step.after)
  s.version = step.version_after
  push!(s.undo, step)
  true
end

# ---------------------------------------------------------------------------
# Validation Helpers
# ---------------------------------------------------------------------------

function _check_page(doc::PDFDoc.Document, page::Integer)
  n = length(doc.pages)
  (1 <= page <= n) || throw(ArgumentError("Page index $(page) out of range 1:$(n)"))
  Int(page)
end

function _find_annot_index(doc::PDFDoc.Document, id::AbstractString)::Int
  idx = findfirst(a -> a.id == id, doc.annotations)
  idx === nothing && throw(ArgumentError("Annotation not found: $(id)"))
  idx
end

function _find_field_index(doc::PDFDoc.Document, id_or_name::AbstractString; by_id::Bool=false)
  key = String(id_or_name)
  if !isempty(key)
    idx = findfirst(f -> f.id == key, doc.fields)
    idx !== nothing && return (idx, true)
    if !by_id
      idx = findfirst(f -> f.name == key, doc.fields)
      idx !== nothing && return (idx, false)
    end
  end
  (nothing, false)
end

function _parse_checkbox_value(value, on_state::String)::Bool
  if value isa Bool
    return value
  elseif value isa Integer
    return value != 0
  elseif value isa AbstractString
    lv = lowercase(strip(String(value)))
    on_l = lowercase(strip(on_state))
    return lv in ("true", "1", "yes", "on") || (!isempty(on_l) && lv == on_l)
  else
    throw(ArgumentError("Invalid checkbox value: $(repr(value))"))
  end
end

function _find_radio_sibling(siblings::Vector{PDFDoc.FormField}, val_str::String)
  idx = findfirst(g -> g.on_state == val_str, siblings)
  idx !== nothing && return siblings[idx]
  idx = findfirst(g -> g.id == val_str, siblings)
  idx !== nothing && return siblings[idx]
  lv = lowercase(val_str)
  idx = findfirst(g -> lowercase(g.on_state) == lv, siblings)
  idx !== nothing && return siblings[idx]
  nothing
end

function _select_radio_sibling!(siblings::Vector{PDFDoc.FormField},
                                target::PDFDoc.FormField,
                                force::Bool)::Bool
  (target.read_only && !force) && return false
  if !force && any(g -> g !== target && g.checked && g.read_only, siblings)
    return false
  end
  needs_change = !target.checked ||
                 (!isempty(target.value) && target.value != target.on_state) ||
                 any(g -> g !== target && (!g.read_only || force) && (g.checked || !isempty(g.value)), siblings)
  needs_change || return false
  for g in siblings
    if g === target
      g.checked = true
      g.value = g.on_state
    elseif !g.read_only || force
      g.checked = false
      g.value = ""
    end
  end
  true
end

# ---------------------------------------------------------------------------
# Form Commands
# ---------------------------------------------------------------------------

"""
Set the value or checked state of a form field matched by `id` (first, or exclusively
when `by_id=true`) or `name`. Returns `true` when the document changed, `false` for
no-ops or read-only fields (unless `force=true`).
"""
function set_field!(s::EditState, id_or_name::AbstractString, value;
                    by_id::Bool=false, force::Bool=false, enforce_maxlen::Bool=false)::Bool
  idx, matched_by_id = _find_field_index(s.doc, id_or_name; by_id=by_id)
  idx === nothing && throw(ArgumentError("Form field not found: $(id_or_name)"))

  f0 = s.doc.fields[idx]
  label_name = isempty(f0.name) ? f0.id : f0.name

  if f0.kind == :button
    return false
  end

  if f0.kind == :radio
    # Pre-validate value before snapshotting
    if !(value isa Bool || value isa AbstractString)
      throw(ArgumentError("Invalid radio value: $(repr(value))"))
    end
    siblings0 = !isempty(f0.name) ? [g for g in s.doc.fields if g.kind == :radio && g.name == f0.name] : [f0]
    if value isa AbstractString
      vs = String(value)
      if !isempty(strip(vs)) && _find_radio_sibling(siblings0, vs) === nothing
        throw(ArgumentError("Radio option '$(vs)' not found for field '$(label_name)'"))
      end
    end

    return _record!(s, "Edit Field $(label_name)") do
      f = s.doc.fields[idx]
      siblings = !isempty(f.name) ? [g for g in s.doc.fields if g.kind == :radio && g.name == f.name] : [f]
      changed = false
      if value isa Bool
        if value
          changed = _select_radio_sibling!(siblings, f, force)
        else
          if f.read_only && !force
            return (false, false)
          end
          if f.checked || !isempty(f.value)
            f.checked = false
            f.value = ""
            changed = true
          end
        end
      else
        vs = String(value)
        if isempty(strip(vs))
          for g in siblings
            if (!g.read_only || force) && (g.checked || !isempty(g.value))
              g.checked = false
              g.value = ""
              changed = true
            end
          end
        else
          target = _find_radio_sibling(siblings, vs)
          changed = _select_radio_sibling!(siblings, target, force)
        end
      end
      (changed, changed)
    end
  elseif f0.kind == :checkbox
    # Pre-validate value type
    _parse_checkbox_value(value, f0.on_state)

    return _record!(s, "Edit Field $(label_name)") do
      f = s.doc.fields[idx]
      targets = (matched_by_id || by_id || isempty(f.name)) ? [f] :
                [g for g in s.doc.fields if g.kind == :checkbox && g.name == f.name]
      changed = false
      for t in targets
        (t.read_only && !force) && continue
        desired = _parse_checkbox_value(value, t.on_state)
        if t.checked != desired
          t.checked = desired
          changed = true
        end
      end
      (changed, changed)
    end
  else # :text, :choice, :signature, etc.
    val_str = value isa AbstractString ? String(value) : string(value)
    return _record!(s, "Edit Field $(label_name)") do
      f = s.doc.fields[idx]
      targets = (matched_by_id || by_id || isempty(f.name)) ? [f] :
                [g for g in s.doc.fields if g.kind == f.kind && g.name == f.name]
      changed = false
      for t in targets
        (t.read_only && !force) && continue
        v = (enforce_maxlen && t.max_len > 0 && length(val_str) > t.max_len) ?
            String(first(val_str, t.max_len)) : val_str
        if t.value != v
          t.value = v
          changed = true
        end
      end
      (changed, changed)
    end
  end
end

"Clear values and checked states of all non-read-only form fields in one undoable step."
function clear_form!(s::EditState; include_synthetic::Bool=true)::Int
  _record!(s, "Clear Form") do
    cleared = 0
    for f in s.doc.fields
      f.read_only && continue
      (!include_synthetic && f.synthetic) && continue
      f.kind == :button && continue
      if !isempty(f.value) || f.checked
        f.value = ""
        f.checked = false
        cleared += 1
      end
    end
    (cleared > 0, cleared)
  end
end

"""
Apply field updates parsed by `PDFDoc.parse_structured_updates` in a single undoable
batch. Keys that do not match any form field in `s.doc` are ignored.
"""
function apply_structured_updates!(s::EditState,
                                   updates::AbstractDict{<:AbstractString,<:AbstractString})::Int
  batch!(s, "Apply Form Text Edits") do
    applied = 0
    for k in sort!(collect(String, keys(updates)))
      idx, _ = _find_field_index(s.doc, k; by_id=false)
      idx === nothing && continue
      f = s.doc.fields[idx]
      v = String(updates[k])
      if f.kind == :radio && !isempty(strip(v))
        siblings = !isempty(f.name) ? [g for g in s.doc.fields if g.kind == :radio && g.name == f.name] : [f]
        _find_radio_sibling(siblings, v) === nothing && continue
      end
      if set_field!(s, k, v)
        applied += 1
      end
    end
    applied
  end
end

"""
Replace synthetic flat-form fields (on `page` when specified, or across all pages when
`page === nothing`) in one undoable step without modifying native AcroForm fields.
"""
function set_synthetic_fields!(s::EditState,
                               new_fields::Vector{PDFDoc.FormField};
                               page::Union{Nothing,Int}=nothing)::Vector{PDFDoc.FormField}
  if page !== nothing
    _check_page(s.doc, page)
  end
  kept_ids = Set{String}(f.id for f in s.doc.fields if !(f.synthetic && (page === nothing || f.page == page)) && !isempty(f.id))
  seen_new_ids = Set{String}()
  for nf in new_fields
    _check_page(s.doc, nf.page)
    if page !== nothing && nf.page != page
      throw(ArgumentError("Synthetic field page ($(nf.page)) does not match target page ($(page))"))
    end
    if !isempty(nf.id)
      (nf.id in kept_ids || nf.id in seen_new_ids) && throw(ArgumentError("Duplicate form field id: $(nf.id)"))
      push!(seen_new_ids, nf.id)
    end
  end

  _record!(s, "Update Detected Fields") do
    old_fields = copy(s.doc.fields)
    kept = PDFDoc.FormField[]
    for f in s.doc.fields
      if !(f.synthetic && (page === nothing || f.page == page))
        push!(kept, f)
      end
    end
    s.doc.fields = kept
    added = PDFDoc.FormField[]
    for nf in new_fields
      c = deepcopy(nf)
      c.synthetic = true
      c.rect = PDFDoc.normalize_rect(c.rect)
      if isempty(c.id)
        c.id = PDFDoc.fresh_id!(s.doc, "sf")
      end
      push!(s.doc.fields, c)
      push!(added, c)
    end
    changed = !_vec_equal(old_fields, s.doc.fields)
    (changed, added)
  end
end

# ---------------------------------------------------------------------------
# Annotation Commands
# ---------------------------------------------------------------------------

const _UPDATABLE_ANNOT_FIELDS = Set{Symbol}([
  :rect, :quads, :text, :color, :fill_color, :stroke_width, :opacity,
  :font_name, :font_size, :align, :strokes, :line_points, :stamp_label,
  :image_path, :author, :created, :modified,
])

"Add a copy of `annot` to `s.doc`, assigning a fresh ID if empty."
function add_annot!(s::EditState, annot::PDFDoc.Annot)::PDFDoc.Annot
  _check_page(s.doc, annot.page)
  if !isempty(annot.id) && any(a -> a.id == annot.id, s.doc.annotations)
    throw(ArgumentError("Duplicate annotation id: $(annot.id)"))
  end

  _record!(s, "Add Annotation") do
    a = deepcopy(annot)
    a.rect = PDFDoc.normalize_rect(a.rect)
    a.quads = PDFDoc.Rect[PDFDoc.normalize_rect(q) for q in a.quads]
    if isempty(a.id)
      a.id = PDFDoc.fresh_id!(s.doc, "a")
    end
    push!(s.doc.annotations, a)
    (true, a)
  end
end

"Update one or more fields on annotation `id` in a single undoable step."
function update_annot!(s::EditState, id::AbstractString; kw...)::PDFDoc.Annot
  idx = _find_annot_index(s.doc, id)
  isempty(kw) && return s.doc.annotations[idx]

  # Pre-validate and pre-coerce all kwargs before mutating so errors never partially apply.
  updates = Tuple{Symbol,Any}[]
  sizehint!(updates, length(kw))
  for (k, raw) in pairs(kw)
    k in _UPDATABLE_ANNOT_FIELDS || throw(ArgumentError("Unknown annotation field: $(k)"))
    val = if k === :rect
      raw isa PDFDoc.Rect || throw(ArgumentError("rect must be a PDFDoc.Rect"))
      PDFDoc.normalize_rect(raw)
    elseif k === :quads
      PDFDoc.Rect[PDFDoc.normalize_rect(q) for q in raw]
    elseif k in (:text, :color, :fill_color, :font_name, :stamp_label, :image_path, :author, :created, :modified)
      String(raw)
    elseif k in (:stroke_width, :opacity, :font_size)
      Float64(raw)
    elseif k === :align
      Symbol(raw)
    elseif k === :strokes
      Vector{NTuple{2,Float64}}[[(Float64(pt[1]), Float64(pt[2])) for pt in st] for st in raw]
    elseif k === :line_points
      length(raw) == 4 || throw(ArgumentError("line_points must have 4 elements"))
      (Float64(raw[1]), Float64(raw[2]), Float64(raw[3]), Float64(raw[4]))
    else
      raw
    end
    push!(updates, (k, val))
  end

  _record!(s, "Update Annotation") do
    a = s.doc.annotations[idx]
    changed = false
    for (k, val) in updates
      if getfield(a, k) != val
        setfield!(a, k, val)
        changed = true
      end
    end
    (changed, a)
  end
end

"Translate annotation `id` (its `rect`, `quads`, `strokes`, and `line_points`) by `(dx, dy)` in PDF points."
function move_annot!(s::EditState, id::AbstractString, dx::Real, dy::Real)::PDFDoc.Annot
  idx = _find_annot_index(s.doc, id)
  fdx, fdy = Float64(dx), Float64(dy)
  if fdx == 0.0 && fdy == 0.0
    return s.doc.annotations[idx]
  end

  _record!(s, "Move Annotation") do
    a = s.doc.annotations[idx]
    a.rect = PDFDoc.Rect(a.rect.x + fdx, a.rect.y + fdy, a.rect.w, a.rect.h)
    if !isempty(a.quads)
      a.quads = [PDFDoc.Rect(q.x + fdx, q.y + fdy, q.w, q.h) for q in a.quads]
    end
    if !isempty(a.strokes)
      a.strokes = [[(pt[1] + fdx, pt[2] + fdy) for pt in st] for st in a.strokes]
    end
    if a.kind in (:line, :arrow) || a.line_points != (0.0, 0.0, 0.0, 0.0)
      x1, y1, x2, y2 = a.line_points
      a.line_points = (x1 + fdx, y1 + fdy, x2 + fdx, y2 + fdy)
    end
    (true, a)
  end
end

function _strokes_bbox(strokes::Vector{Vector{NTuple{2,Float64}}})::PDFDoc.Rect
  minx, miny = Inf, Inf
  maxx, maxy = -Inf, -Inf
  any_pt = false
  for st in strokes
    for (x, y) in st
      any_pt = true
      x < minx && (minx = x)
      x > maxx && (maxx = x)
      y < miny && (miny = y)
      y > maxy && (maxy = y)
    end
  end
  any_pt ? PDFDoc.Rect(minx, miny, maxx - minx, maxy - miny) : PDFDoc.Rect()
end

"Resize annotation `id` to `new_rect`, proportionally scaling `strokes` for `:ink` and `:signature`."
function resize_annot!(s::EditState, id::AbstractString, new_rect::PDFDoc.Rect)::PDFDoc.Annot
  idx = _find_annot_index(s.doc, id)
  nr = PDFDoc.normalize_rect(new_rect)
  old = PDFDoc.normalize_rect(s.doc.annotations[idx].rect)
  if old == nr
    return s.doc.annotations[idx]
  end

  _record!(s, "Resize Annotation") do
    a = s.doc.annotations[idx]
    if a.kind in (:ink, :signature) && !isempty(a.strokes)
      src = isempty(old) ? _strokes_bbox(a.strokes) : old
      a.strokes = [
        [
          (
            src.w > 0.0 ? nr.x + (pt[1] - src.x) * (nr.w / src.w) : nr.x + 0.5 * nr.w,
            src.h > 0.0 ? nr.y + (pt[2] - src.y) * (nr.h / src.h) : nr.y + 0.5 * nr.h,
          )
          for pt in st
        ]
        for st in a.strokes
      ]
    end
    a.rect = nr
    (true, a)
  end
end

"Remove annotation `id`. Returns `true` if removed, `false` if not found."
function delete_annot!(s::EditState, id::AbstractString)::Bool
  idx = findfirst(a -> a.id == id, s.doc.annotations)
  idx === nothing && return false
  _record!(s, "Delete Annotation") do
    deleteat!(s.doc.annotations, idx)
    (true, true)
  end
end

# ---------------------------------------------------------------------------
# Page Remapping Helpers & Page Commands
# ---------------------------------------------------------------------------

function _remap_outline!(nodes::Vector{PDFDoc.OutlineNode}, old_to_new::Dict{Int,Int})::Vector{PDFDoc.OutlineNode}
  out = PDFDoc.OutlineNode[]
  for node in nodes
    node.children = _remap_outline!(node.children, old_to_new)
    if haskey(old_to_new, node.page)
      node.page = old_to_new[node.page]
      push!(out, node)
    elseif !isempty(node.children)
      node.page = node.children[1].page
      push!(out, node)
    end
  end
  out
end

function _remap_doc_pages!(doc::PDFDoc.Document, old_to_new::Dict{Int,Int})
  for (i, p) in enumerate(doc.pages)
    p.index = i
  end

  new_fields = PDFDoc.FormField[]
  for f in doc.fields
    if haskey(old_to_new, f.page)
      f.page = old_to_new[f.page]
      push!(new_fields, f)
    end
  end
  doc.fields = new_fields

  new_annots = PDFDoc.Annot[]
  for a in doc.annotations
    if haskey(old_to_new, a.page)
      a.page = old_to_new[a.page]
      push!(new_annots, a)
    end
  end
  doc.annotations = new_annots

  doc.outline = _remap_outline!(doc.outline, old_to_new)

  new_edits = PDFDoc.TextEdit[]
  for t in doc.text_edits
    if haskey(old_to_new, t.page)
      t.page = old_to_new[t.page]
      push!(new_edits, t)
    end
  end
  doc.text_edits = new_edits

  new_reds = PDFDoc.Redaction[]
  for r in doc.redactions
    if haskey(old_to_new, r.page)
      r.page = old_to_new[r.page]
      push!(new_reds, r)
    end
  end
  doc.redactions = new_reds
  nothing
end

"""
Reorder pages according to `order`, a permutation of `1:length(s.doc.pages)` where
`order[new_idx] == old_idx`. Remaps page indices across fields, annotations,
outline nodes, page_texts, text_edits, and redactions.
"""
function reorder_pages!(s::EditState, order::AbstractVector{<:Integer})::Vector{PDFDoc.PageInfo}
  n = length(s.doc.pages)
  ord = Int[Int(i) for i in order]
  if length(ord) != n || sort(ord) != collect(1:n)
    throw(ArgumentError("Invalid page order: must be a permutation of 1:$(n)"))
  end
  if ord == collect(1:n)
    return s.doc.pages
  end

  _record!(s, "Reorder Pages") do
    old_to_new = Dict{Int,Int}(old_p => new_p for (new_p, old_p) in enumerate(ord))
    s.doc.pages = [s.doc.pages[i] for i in ord]
    if !isempty(s.doc.page_texts)
      while length(s.doc.page_texts) < n
        push!(s.doc.page_texts, "")
      end
      s.doc.page_texts = [s.doc.page_texts[i] for i in ord]
    end
    _remap_doc_pages!(s.doc, old_to_new)
    (true, s.doc.pages)
  end
end

"Rotate `page` clockwise by `delta_degrees` (normalized to 0, 90, 180, 270). Returns new rotation."
function rotate_page!(s::EditState, page::Integer, delta_degrees::Integer)::Int
  pg = _check_page(s.doc, page)
  old_rot = s.doc.pages[pg].rotation
  new_rot = PDFDoc.normalize_rotation(old_rot + Int(delta_degrees))
  new_rot == old_rot && return new_rot

  _record!(s, "Rotate Page $(pg)") do
    s.doc.pages[pg].rotation = new_rot
    (true, new_rot)
  end
end

"Insert a blank page at 1-based position `at` (`1 <= at <= length(pages) + 1`) and shift subsequent page indices."
function insert_blank_page!(s::EditState, at::Integer;
                            width::Real=612.0, height::Real=792.0)::PDFDoc.PageInfo
  n = length(s.doc.pages)
  pos = Int(at)
  (1 <= pos <= n + 1) || throw(ArgumentError("Insert position $(pos) out of range 1:$(n + 1)"))
  (width > 0 && height > 0) || throw(ArgumentError("Page width and height must be positive"))

  _record!(s, "Insert Blank Page") do
    new_page = PDFDoc.PageInfo(
      index=pos,
      source_index=0,
      source_path="",
      width=Float64(width),
      height=Float64(height),
      rotation=0,
      crop_box=nothing,
      blank=true,
    )
    insert!(s.doc.pages, pos, new_page)
    if !isempty(s.doc.page_texts)
      while length(s.doc.page_texts) < n
        push!(s.doc.page_texts, "")
      end
      insert!(s.doc.page_texts, pos, "")
    end
    old_to_new = Dict{Int,Int}(p => (p >= pos ? p + 1 : p) for p in 1:n)
    _remap_doc_pages!(s.doc, old_to_new)
    (true, new_page)
  end
end

"Insert external/merged `new_pages` at 1-based position `at` and shift subsequent page indices."
function insert_pdf_pages!(s::EditState, at::Integer,
                           new_pages::Vector{PDFDoc.PageInfo};
                           new_texts::Vector{String}=String[])::Vector{PDFDoc.PageInfo}
  n = length(s.doc.pages)
  pos = Int(at)
  (1 <= pos <= n + 1) || throw(ArgumentError("Insert position $(pos) out of range 1:$(n + 1)"))
  if !isempty(new_texts) && length(new_texts) != length(new_pages)
    throw(ArgumentError("new_texts length ($(length(new_texts))) must match new_pages length ($(length(new_pages))) or be empty"))
  end
  isempty(new_pages) && return PDFDoc.PageInfo[]

  _record!(s, "Insert Pages") do
    k = length(new_pages)
    inserted = PDFDoc.PageInfo[deepcopy(p) for p in new_pages]
    splice!(s.doc.pages, pos:(pos - 1), inserted)
    if !isempty(s.doc.page_texts) || !isempty(new_texts)
      while length(s.doc.page_texts) < n
        push!(s.doc.page_texts, "")
      end
      texts_to_add = isempty(new_texts) ? fill("", k) : copy(new_texts)
      splice!(s.doc.page_texts, pos:(pos - 1), texts_to_add)
    end
    old_to_new = Dict{Int,Int}(p => (p >= pos ? p + k : p) for p in 1:n)
    _remap_doc_pages!(s.doc, old_to_new)
    (true, inserted)
  end
end

"""
Delete pages in `pages_to_delete` (refusing to delete all pages), removing items on
deleted pages and remapping surviving page indices across the entire document.
"""
function delete_pages!(s::EditState, pages_to_delete::AbstractVector{<:Integer})::Int
  n = length(s.doc.pages)
  del_set = Set{Int}()
  for pg in pages_to_delete
    ipg = _check_page(s.doc, pg)
    push!(del_set, ipg)
  end
  isempty(del_set) && return 0
  if length(del_set) >= n
    throw(ArgumentError("Cannot delete all pages from document"))
  end

  _record!(s, "Delete Pages") do
    surviving = [i for i in 1:n if !(i in del_set)]
    old_to_new = Dict{Int,Int}(old_p => new_p for (new_p, old_p) in enumerate(surviving))
    s.doc.pages = [s.doc.pages[i] for i in surviving]
    if !isempty(s.doc.page_texts)
      while length(s.doc.page_texts) < n
        push!(s.doc.page_texts, "")
      end
      s.doc.page_texts = [s.doc.page_texts[i] for i in surviving]
    end
    _remap_doc_pages!(s.doc, old_to_new)
    (true, length(del_set))
  end
end

"Set or clear (`box = nothing`) the user crop box on `page`."
function crop_page!(s::EditState, page::Integer, box::Union{Nothing,PDFDoc.Rect})::Union{Nothing,PDFDoc.Rect}
  pg = _check_page(s.doc, page)
  new_box = box === nothing ? nothing : PDFDoc.normalize_rect(box)
  if new_box !== nothing && isempty(new_box)
    throw(ArgumentError("Crop box must have positive width and height"))
  end
  if s.doc.pages[pg].crop_box == new_box
    return new_box
  end

  _record!(s, "Crop Page $(pg)") do
    s.doc.pages[pg].crop_box = new_box
    (true, new_box)
  end
end

# ---------------------------------------------------------------------------
# Phase 2 Content Edits & Redactions
# ---------------------------------------------------------------------------

"Add a direct text replacement edit to `s.doc`, assigning a fresh ID if empty."
function add_text_edit!(s::EditState, edit::PDFDoc.TextEdit)::PDFDoc.TextEdit
  _check_page(s.doc, edit.page)
  if !isempty(edit.id) && any(t -> t.id == edit.id, s.doc.text_edits)
    throw(ArgumentError("Duplicate text edit id: $(edit.id)"))
  end

  _record!(s, "Edit Text") do
    te = deepcopy(edit)
    te.rect = PDFDoc.normalize_rect(te.rect)
    if isempty(te.id)
      te.id = PDFDoc.fresh_id!(s.doc, "t")
    end
    push!(s.doc.text_edits, te)
    (true, te)
  end
end

"Delete a text edit by ID. Returns `true` if removed, `false` if not found."
function delete_text_edit!(s::EditState, id::AbstractString)::Bool
  idx = findfirst(t -> t.id == id, s.doc.text_edits)
  idx === nothing && return false
  _record!(s, "Delete Text Edit") do
    deleteat!(s.doc.text_edits, idx)
    (true, true)
  end
end

"Mark a redaction box on `s.doc`, assigning a fresh ID if empty."
function mark_redaction!(s::EditState, redaction::PDFDoc.Redaction)::PDFDoc.Redaction
  _check_page(s.doc, redaction.page)
  if !isempty(redaction.id) && any(r -> r.id == redaction.id, s.doc.redactions)
    throw(ArgumentError("Duplicate redaction id: $(redaction.id)"))
  end

  _record!(s, "Mark Redaction") do
    r = deepcopy(redaction)
    r.rect = PDFDoc.normalize_rect(r.rect)
    if isempty(r.id)
      r.id = PDFDoc.fresh_id!(s.doc, "r")
    end
    push!(s.doc.redactions, r)
    (true, r)
  end
end

"Delete a marked redaction by ID. Returns `true` if removed, `false` if not found."
function delete_redaction!(s::EditState, id::AbstractString)::Bool
  idx = findfirst(r -> r.id == id, s.doc.redactions)
  idx === nothing && return false
  _record!(s, "Delete Redaction") do
    deleteat!(s.doc.redactions, idx)
    (true, true)
  end
end

"Clear all marked redactions (or only those on `page`) in a single undoable step."
function clear_redactions!(s::EditState; page::Union{Nothing,Int}=nothing)::Int
  if page !== nothing
    _check_page(s.doc, page)
  end
  cnt = page === nothing ? length(s.doc.redactions) : count(r -> r.page == page, s.doc.redactions)
  cnt == 0 && return 0

  _record!(s, "Clear Redactions") do
    if page === nothing
      empty!(s.doc.redactions)
    else
      filter!(r -> r.page != page, s.doc.redactions)
    end
    (true, cnt)
  end
end
