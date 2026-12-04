# Transactional document state, undo/redo history, batching, and typed editing
# commands for Ladder's non-destructive `.art` & raster image editor.
#
# All mutations (UI interactions, keyboard shortcuts, Vision tools, and Agent
# calls) flow through `commit!` or `batch!` so invariants are enforced, locked
# layers are protected, errors roll back cleanly, and undo/redo is unified.

@use "github.com/jkroso/Prospects.jl" @def
@use "./doc" => Docs

const MAX_HISTORY = 500

# --- document & history types --------------------------------------------------------

struct HistoryEntry
  label::String
  before::Docs.Art
  after::Docs.Art
end

@def mutable struct Document
  path::String = ""
  mode::Symbol = :art                          # :art (plain-text recipe) or :raster (direct PNG/JPG/etc.)
  art::Docs.Art = Docs.default_art()
  history::Vector{HistoryEntry} = HistoryEntry[]
  cursor::Int = 0
  saved_cursor::Int = 0
  version::Int = 0
  batch_depth::Int = 0
  batch_before::Union{Nothing,Docs.Art} = nothing
  batch_label::String = ""
  warnings::Vector{String} = String[]
end

Document(art::Docs.Art; path::AbstractString="", mode::Symbol=:art, warnings::Vector{String}=String[]) =
  Document(path=String(path), mode=mode, art=art, warnings=copy(warnings))

"Open an existing `.art` file or create a fresh default `.art` document bound to `path`."
function open_art_document(path::AbstractString)::Document
  p = String(path)
  if isfile(p)
    text = read(p, String)
    art, warnings = Docs.parse_art(text)
    return Document(art; path=p, mode=:art, warnings=warnings)
  end
  Document(Docs.default_art(); path=p, mode=:art)
end

"Wrap an existing raster file of pixel size `w × h` as a live editable `Document`."
function open_raster_document(path::AbstractString, w::Integer, h::Integer)::Document
  p = String(path)
  art = Docs.art_for_raster(basename(p), w, h)
  Document(art; path=p, mode=:raster)
end

# --- transactional undo/redo & batching ----------------------------------------------

function _record_entry!(doc::Document, label::AbstractString, before::Docs.Art, after::Docs.Art)
  if doc.cursor < length(doc.history)
    resize!(doc.history, doc.cursor)
    if doc.saved_cursor > doc.cursor
      doc.saved_cursor = -1
    end
  end
  # Share previous immutable `after` snapshot as this entry's `before` to halve history RAM
  shared_before = (doc.cursor > 0 && doc.cursor == length(doc.history)) ? doc.history[doc.cursor].after : before
  push!(doc.history, HistoryEntry(String(label), shared_before, after))
  doc.cursor = length(doc.history)
  if length(doc.history) > MAX_HISTORY
    drop = length(doc.history) - MAX_HISTORY
    deleteat!(doc.history, 1:drop)
    doc.cursor -= drop
    doc.saved_cursor = doc.saved_cursor >= drop ? doc.saved_cursor - drop : -1
  end
  doc.version += 1
  nothing
end

"Execute `f(art)` on a cloned copy of `doc.art`; commit on success, roll back on error."
function commit!(f::Function, doc::Document, label::AbstractString="Edit")
  working = Docs.clone_art(doc.art)
  res = f(working)
  prev = doc.art
  doc.art = working
  if doc.batch_depth > 0
    doc.version += 1
  else
    _record_entry!(doc, label, prev, Docs.clone_art(working))
  end
  res
end

"Group multiple mutations into a single undoable history entry."
function batch!(f::Function, doc::Document, label::AbstractString="Batch edit")
  if doc.batch_depth == 0
    doc.batch_before = Docs.clone_art(doc.art)
    doc.batch_label = String(label)
  end
  doc.batch_depth += 1
  try
    res = f()
    doc.batch_depth -= 1
    if doc.batch_depth == 0
      before = doc.batch_before::Docs.Art
      doc.batch_before = nothing
      _record_entry!(doc, doc.batch_label, before, Docs.clone_art(doc.art))
    end
    return res
  catch err
    doc.batch_depth -= 1
    if doc.batch_depth == 0 && doc.batch_before !== nothing
      doc.art = doc.batch_before
      doc.batch_before = nothing
      doc.version += 1
    end
    rethrow(err)
  end
end

can_undo(doc::Document)::Bool = doc.cursor > 0
can_redo(doc::Document)::Bool = doc.cursor < length(doc.history)
dirty(doc::Document)::Bool = doc.cursor != doc.saved_cursor
mark_saved!(doc::Document) = (doc.saved_cursor = doc.cursor; doc)

function undo!(doc::Document)::Bool
  can_undo(doc) || return false
  entry = doc.history[doc.cursor]
  doc.cursor -= 1
  doc.art = Docs.clone_art(entry.before)
  doc.version += 1
  true
end

function redo!(doc::Document)::Bool
  can_redo(doc) || return false
  doc.cursor += 1
  entry = doc.history[doc.cursor]
  doc.art = Docs.clone_art(entry.after)
  doc.version += 1
  true
end

"Reload a `.art` document from plain text (e.g. after `⌘E` edit), preserving undo."
function reload_from_text!(doc::Document, text::AbstractString; record::Bool=true)::Vector{String}
  art, warnings = Docs.parse_art(text)
  doc.warnings = warnings
  if record
    commit!(doc, "Reload .art") do a
      a.width = art.width
      a.height = art.height
      a.bg = art.bg
      a.crop = art.crop
      a.rotate = art.rotate
      a.flip_h = art.flip_h
      a.flip_v = art.flip_v
      a.layers = art.layers
      a.extra = art.extra
    end
  else
    doc.art = art
    doc.version += 1
  end
  warnings
end

# --- internal validation helpers -----------------------------------------------------

function _require_layer(a::Docs.Art, id::AbstractString; allow_locked::Bool=false)::Tuple{Int,Docs.Layer}
  idx = Docs.layer_index(a, id)
  idx === nothing && error("Layer '$id' not found.")
  l = a.layers[idx]
  (!allow_locked && l.lock) && error("Layer '$id' is locked.")
  (idx, l)
end

# --- canvas & geometry commands ------------------------------------------------------

function set_canvas!(doc::Document; width=nothing, height=nothing, bg=nothing)
  commit!(doc, "Canvas settings") do a
    width !== nothing && (w = round(Int, Float64(width)); w > 0 || error("Width must be positive"); a.width = w)
    height !== nothing && (h = round(Int, Float64(height)); h > 0 || error("Height must be positive"); a.height = h)
    bg !== nothing && (a.bg = String(bg))
  end
  doc.art
end

function crop!(doc::Document, x::Real, y::Real, w::Real, h::Real)
  wf = Float64(w)
  hf = Float64(h)
  (wf > 0 && hf > 0) || error("Crop width and height must be positive.")
  commit!(doc, "Crop") do a
    cx = clamp(Float64(x), 0.0, max(0.0, Float64(a.width) - 1.0))
    cy = clamp(Float64(y), 0.0, max(0.0, Float64(a.height) - 1.0))
    cw = min(wf, Float64(a.width) - cx)
    ch = min(hf, Float64(a.height) - cy)
    (cw > 0 && ch > 0) || error("Crop rectangle lies outside canvas.")
    a.crop = (cx, cy, cw, ch)
  end
  doc.art.crop
end

function clear_crop!(doc::Document)
  commit!(doc, "Clear crop") do a
    a.crop = nothing
  end
  nothing
end

function rotate_canvas!(doc::Document, degrees::Real; relative::Bool=false)
  commit!(doc, "Rotate canvas") do a
    val = relative ? a.rotate + Float64(degrees) : Float64(degrees)
    # Normalize to (-180, 180]
    val = mod(val + 180.0, 360.0) - 180.0
    a.rotate = abs(val) < 1e-6 ? 0.0 : val
  end
  doc.art.rotate
end

function flip_canvas!(doc::Document, axis::Union{Symbol,AbstractString})
  ax = lowercase(String(axis))
  commit!(doc, "Flip canvas") do a
    if ax in ("h", "horizontal", "x")
      a.flip_h = !a.flip_h
    elseif ax in ("v", "vertical", "y")
      a.flip_v = !a.flip_v
    elseif ax == "both"
      a.flip_h = !a.flip_h
      a.flip_v = !a.flip_v
    else
      error("Unknown flip axis '$axis' (expected 'h', 'v', or 'both').")
    end
  end
  (doc.art.flip_h, doc.art.flip_v)
end

"Resize canvas to `(w, h)`, scaling all layer coordinates and sizes proportionally when `scale_layers=true`."
function resize_canvas!(doc::Document, w::Integer, h::Integer; scale_layers::Bool=true)
  nw = Int(w)
  nh = Int(h)
  (nw > 0 && nh > 0) || error("New size must be positive.")
  commit!(doc, "Resize image") do a
    sx = nw / max(1, a.width)
    sy = nh / max(1, a.height)
    savg = (sx + sy) * 0.5
    if scale_layers
      for l in a.layers
        l.pos = (l.pos[1] * sx, l.pos[2] * sy)
        if l.size[1] > 0 || l.size[2] > 0
          l.size = (l.size[1] * sx, l.size[2] * sy)
        end
        l.p1 = (l.p1[1] * sx, l.p1[2] * sy)
        l.p2 = (l.p2[1] * sx, l.p2[2] * sy)
        l.stroke_width *= savg
        l.font_size *= savg
        l.badge_size *= savg
        l.radius *= savg
        l.pad = (l.pad[1] * sy, l.pad[2] * sx)
        if !isempty(l.points)
          l.points = [(p[1] * sx, p[2] * sy) for p in l.points]
        end
        if l.mask.kind in (:rect, :oval)
          rx, ry, rw, rh = l.mask.rect
          l.mask = Docs.Mask(kind=l.mask.kind, rect=(rx * sx, ry * sy, rw * sx, rh * sy),
                             radius=l.mask.radius * savg, invert=l.mask.invert)
        elseif l.mask.kind === :path
          l.mask = Docs.Mask(kind=:path, points=[(p[1] * sx, p[2] * sy) for p in l.mask.points], invert=l.mask.invert)
        end
      end
      if a.crop !== nothing
        cx, cy, cw, ch = a.crop
        a.crop = (cx * sx, cy * sy, cw * sx, ch * sy)
      end
    end
    a.width = nw
    a.height = nh
  end
  (doc.art.width, doc.art.height)
end

# --- layer stack commands ------------------------------------------------------------

function add_layer!(doc::Document, layer::Docs.Layer; index::Union{Nothing,Int}=nothing, label::AbstractString="Add layer")::String
  commit!(doc, label) do a
    l = Docs.clone_layer(layer)
    if isempty(strip(l.id)) || Docs.layer_index(a, l.id) !== nothing
      l.id = Docs.next_layer_id(a, isempty(strip(l.id)) ? String(l.kind) : l.id)
    end
    if index === nothing || index > length(a.layers)
      push!(a.layers, l)
    else
      insert!(a.layers, clamp(index, 1, length(a.layers) + 1), l)
    end
    l.id
  end
end

function delete_layers!(doc::Document, ids::AbstractVector{<:AbstractString})::Int
  idset = Set(String.(ids))
  commit!(doc, "Delete layer") do a
    for id in idset
      idx = Docs.layer_index(a, id)
      idx === nothing && continue
      a.layers[idx].lock && error("Layer '$id' is locked.")
    end
    before_n = length(a.layers)
    filter!(l -> !(l.id in idset), a.layers)
    before_n - length(a.layers)
  end
end

delete_layer!(doc::Document, id::AbstractString) = delete_layers!(doc, [String(id)])

function duplicate_layer!(doc::Document, id::AbstractString; offset::NTuple{2,Float64}=(16.0, 16.0))::String
  commit!(doc, "Duplicate layer") do a
    idx, orig = _require_layer(a, id; allow_locked=true)
    dup = Docs.clone_layer(orig)
    dup.lock = false
    dup.id = Docs.next_layer_id(a, orig.id * "-copy")
    dx, dy = offset
    if dup.kind === :shape && dup.shape_kind in ("line", "arrow")
      dup.p1 = (dup.p1[1] + dx, dup.p1[2] + dy)
      dup.p2 = (dup.p2[1] + dx, dup.p2[2] + dy)
    elseif dup.kind === :stroke
      dup.points = [(p[1] + dx, p[2] + dy) for p in dup.points]
    elseif dup.kind === :effect && dup.mask.kind in (:rect, :oval)
      rx, ry, rw, rh = dup.mask.rect
      dup.mask = Docs.Mask(kind=dup.mask.kind, rect=(rx + dx, ry + dy, rw, rh), radius=dup.mask.radius, invert=dup.mask.invert)
    elseif dup.kind in (:image, :shape, :text, :badge)
      dup.pos = (dup.pos[1] + dx, dup.pos[2] + dy)
    end
    insert!(a.layers, idx + 1, dup)
    dup.id
  end
end

function reorder_layer!(doc::Document, id::AbstractString, new_index::Integer)::Int
  commit!(doc, "Reorder layer") do a
    idx, l = _require_layer(a, id; allow_locked=true)
    target = clamp(Int(new_index), 1, length(a.layers))
    idx == target && return target
    deleteat!(a.layers, idx)
    insert!(a.layers, target, l)
    target
  end
end

function move_layer!(doc::Document, id::AbstractString, dx::Real, dy::Real)
  dfx = Float64(dx)
  dfy = Float64(dy)
  commit!(doc, "Move layer") do a
    _, l = _require_layer(a, id)
    if l.kind === :shape && l.shape_kind in ("line", "arrow")
      l.p1 = (l.p1[1] + dfx, l.p1[2] + dfy)
      l.p2 = (l.p2[1] + dfx, l.p2[2] + dfy)
    elseif l.kind === :stroke
      l.points = [(p[1] + dfx, p[2] + dfy) for p in l.points]
    elseif l.kind === :effect && l.mask.kind in (:rect, :oval)
      rx, ry, rw, rh = l.mask.rect
      l.mask = Docs.Mask(kind=l.mask.kind, rect=(rx + dfx, ry + dfy, rw, rh), radius=l.mask.radius, invert=l.mask.invert)
    elseif l.kind === :effect && l.mask.kind === :path
      l.mask = Docs.Mask(kind=:path, points=[(p[1] + dfx, p[2] + dfy) for p in l.mask.points], invert=l.mask.invert)
    else
      l.pos = (l.pos[1] + dfx, l.pos[2] + dfy)
    end
  end
  nothing
end

"Update properties of layer `id`. Unlocking via `lock=false` is always permitted."
function set_layer!(doc::Document, id::AbstractString; kwargs...)
  unlock_only = length(kwargs) == 1 && haskey(kwargs, :lock)
  vis_only = length(kwargs) == 1 && haskey(kwargs, :on)
  commit!(doc, "Update layer") do a
    _, l = _require_layer(a, id; allow_locked=(unlock_only || vis_only))
    for (k, v) in kwargs
      if k === :id
        nid = String(v)
        isempty(strip(nid)) && error("Layer id cannot be empty.")
        existing = Docs.layer_index(a, nid)
        existing !== nothing && a.layers[existing] !== l && error("Layer id '$nid' already exists.")
        l.id = nid
      elseif k === :on
        l.on = Bool(v)
      elseif k === :lock
        l.lock = Bool(v)
      elseif k === :opacity
        l.opacity = clamp(Float64(v), 0.0, 1.0)
      elseif k === :blend
        b = lowercase(String(v))
        b in Docs.BLEND_MODES || error("Unknown blend mode '$v'.")
        l.blend = b
      elseif k === :pos
        l.pos = (Float64(v[1]), Float64(v[2]))
      elseif k === :size
        l.size = (max(0.0, Float64(v[1])), max(0.0, Float64(v[2])))
      elseif k === :rotate
        l.rotate = Float64(v)
      elseif k === :flip_h
        l.flip_h = Bool(v)
      elseif k === :flip_v
        l.flip_v = Bool(v)
      elseif k === :radius
        l.radius = max(0.0, Float64(v))
      elseif k === :shadow
        l.shadow = v isa Docs.DropShadow ? v : Docs.DropShadow(Float64(v[1]), Float64(v[2]), Float64(v[3]), String(v[4]))
      elseif k === :mask
        l.mask = v isa Docs.Mask ? Docs.clone_mask(v) : error("Expected Docs.Mask for mask")
      elseif k === :src
        l.src = String(v)
      elseif k === :fit
        l.fit = String(v)
      elseif k === :effect_kind
        l.effect_kind = lowercase(String(v))
      elseif k === :effect_amount
        l.effect_amount = max(0.0, Float64(v))
      elseif k === :effect_color
        l.effect_color = String(v)
      elseif k === :shape_kind
        l.shape_kind = lowercase(String(v))
      elseif k === :p1
        l.p1 = (Float64(v[1]), Float64(v[2]))
      elseif k === :p2
        l.p2 = (Float64(v[1]), Float64(v[2]))
      elseif k === :stroke_color
        l.stroke_color = String(v)
      elseif k === :fill_color
        l.fill_color = String(v)
      elseif k === :stroke_width
        l.stroke_width = max(0.5, Float64(v))
      elseif k === :dash
        l.dash = Float64[Float64(x) for x in v]
      elseif k === :text
        l.text = String(v)
      elseif k === :font
        l.font = String(v)
      elseif k === :font_size
        l.font_size = max(4.0, Float64(v))
      elseif k === :font_weight
        l.font_weight = clamp(Int(v), 100, 900)
      elseif k === :color
        if l.kind === :shape || l.kind === :stroke
          l.stroke_color = String(v)
        else
          l.color = String(v)
        end
      elseif k === :bg
        l.bg = String(v)
      elseif k === :align
        l.align = lowercase(String(v))
      elseif k === :pad
        l.pad = (Float64(v[1]), Float64(v[2]))
      elseif k === :badge
        l.badge = String(v)
      elseif k === :badge_size
        l.badge_size = max(8.0, Float64(v))
      elseif k === :stroke_kind
        l.stroke_kind = lowercase(String(v))
      elseif k === :points
        l.points = [(Float64(p[1]), Float64(p[2])) for p in v]
      elseif k === :softness
        l.softness = clamp(Float64(v), 0.0, 1.0)
      elseif k === :fill_spec
        l.fill_spec = String(v)
      else
        error("Unknown layer property :$k")
      end
    end
  end
  nothing
end

function set_mask!(doc::Document, id::AbstractString, mask::Docs.Mask)
  set_layer!(doc, id; mask=mask)
end

clear_mask!(doc::Document, id::AbstractString) = set_layer!(doc, id; mask=Docs.Mask())

# --- adjustment commands -------------------------------------------------------------

"Find the active global `:adjust` layer (or create one named `\"tone\"`) and apply `kwargs`."
function set_adjustments!(doc::Document; layer_id::Union{Nothing,AbstractString}=nothing, kwargs...)::String
  commit!(doc, "Adjustments") do a
    target = if layer_id !== nothing
      _, l = _require_layer(a, layer_id)
      l.kind === :adjust || error("Layer '$layer_id' is not an adjustment layer.")
      l
    else
      idx = findlast(l -> l.kind === :adjust && !l.lock && Docs.is_default(l.mask), a.layers)
      if idx !== nothing
        a.layers[idx]
      else
        nl = Docs.Layer(id=Docs.next_layer_id(a, "tone"), kind=:adjust)
        push!(a.layers, nl)
        nl
      end
    end
    adj = target.adjust
    for (k, v) in kwargs
      if k === :exposure
        adj.exposure = clamp(Float64(v), -3.0, 3.0)
      elseif k === :brightness
        adj.brightness = clamp(Float64(v), -1.0, 1.0)
      elseif k === :contrast
        adj.contrast = clamp(Float64(v), 0.0, 3.0)
      elseif k === :highlights
        adj.highlights = clamp(Float64(v), -1.0, 1.0)
      elseif k === :shadows
        adj.shadows = clamp(Float64(v), -1.0, 1.0)
      elseif k === :saturation
        adj.saturation = clamp(Float64(v), 0.0, 3.0)
      elseif k === :vibrance
        adj.vibrance = clamp(Float64(v), -1.0, 1.0)
      elseif k === :warmth || k === :temperature
        adj.warmth = clamp(Float64(v), -1.0, 1.0)
      elseif k === :tint
        adj.tint = clamp(Float64(v), -1.0, 1.0)
      elseif k === :hue
        adj.hue = clamp(Float64(v), -180.0, 180.0)
      elseif k === :sharpen
        adj.sharpen = clamp(Float64(v), 0.0, 2.0)
      elseif k === :vignette
        adj.vignette = clamp(Float64(v), 0.0, 1.0)
      elseif k === :grayscale
        adj.grayscale = clamp(Float64(v), 0.0, 1.0)
      elseif k === :sepia
        adj.sepia = clamp(Float64(v), 0.0, 1.0)
      elseif k === :invert
        adj.invert = Bool(v)
      elseif k === :preset
        adj.preset = String(v)
      else
        error("Unknown adjustment :$k")
      end
    end
    target.id
  end
end

"Apply a named preset from `Docs.ADJUSTMENT_PRESETS` (resetting other sliders first)."
function apply_preset!(doc::Document, preset_name::AbstractString; layer_id::Union{Nothing,AbstractString}=nothing)::String
  key = lowercase(strip(String(preset_name)))
  haskey(Docs.ADJUSTMENT_PRESETS, key) || error("Unknown preset '$preset_name'. Available: $(join(sort(collect(keys(Docs.ADJUSTMENT_PRESETS))), ", "))")
  vals = Docs.ADJUSTMENT_PRESETS[key]
  commit!(doc, "Preset: $key") do a
    target = if layer_id !== nothing
      _, l = _require_layer(a, layer_id)
      l.kind === :adjust || error("Layer '$layer_id' is not an adjustment layer.")
      l
    else
      idx = findlast(l -> l.kind === :adjust && !l.lock && Docs.is_default(l.mask), a.layers)
      if idx !== nothing
        a.layers[idx]
      else
        nl = Docs.Layer(id=Docs.next_layer_id(a, "tone"), kind=:adjust)
        push!(a.layers, nl)
        nl
      end
    end
    adj = Docs.Adjustments()
    adj.preset = key == "none" ? "" : key
    for (k, v) in vals
      setfield!(adj, k, v)
    end
    target.adjust = adj
    target.id
  end
end

# --- convenience layer constructors --------------------------------------------------

function add_image!(doc::Document, src::AbstractString;
                    id::AbstractString="", pos::NTuple{2,Real}=(0.0, 0.0),
                    size::NTuple{2,Real}=(0.0, 0.0), fit::AbstractString="contain",
                    radius::Real=0.0, shadow::Docs.DropShadow=Docs.DropShadow(),
                    opacity::Real=1.0, blend::AbstractString="normal",
                    index::Union{Nothing,Int}=nothing)::String
  l = Docs.Layer(
    id=String(id),
    kind=:image,
    src=String(src),
    pos=(Float64(pos[1]), Float64(pos[2])),
    size=(Float64(size[1]), Float64(size[2])),
    fit=String(fit),
    radius=max(0.0, Float64(radius)),
    shadow=shadow,
    opacity=clamp(Float64(opacity), 0.0, 1.0),
    blend=String(blend),
  )
  add_layer!(doc, l; index=index, label="Add image")
end

function add_shape!(doc::Document, shape_kind::AbstractString, x::Real, y::Real, w::Real, h::Real;
                    id::AbstractString="", color::AbstractString="#ef4444",
                    fill::AbstractString="", width::Real=3.0, radius::Real=0.0,
                    opacity::Real=1.0, dash::Vector{Float64}=Float64[])::String
  sk = lowercase(String(shape_kind))
  sk in ("rect", "oval") || error("Use add_arrow! or add_line! for '$sk' (expected 'rect' or 'oval').")
  l = Docs.Layer(
    id=String(id),
    kind=:shape,
    shape_kind=sk,
    pos=(Float64(x), Float64(y)),
    size=(max(1.0, Float64(w)), max(1.0, Float64(h))),
    stroke_color=String(color),
    fill_color=String(fill),
    stroke_width=max(0.5, Float64(width)),
    radius=max(0.0, Float64(radius)),
    opacity=clamp(Float64(opacity), 0.0, 1.0),
    dash=copy(dash),
  )
  add_layer!(doc, l; label="Add $sk")
end

function add_arrow!(doc::Document, x1::Real, y1::Real, x2::Real, y2::Real;
                    id::AbstractString="", color::AbstractString="#ef4444",
                    width::Real=4.0, opacity::Real=1.0, kind::AbstractString="arrow")::String
  sk = lowercase(String(kind))
  sk in ("arrow", "line") || error("Expected kind 'arrow' or 'line', got '$kind'.")
  l = Docs.Layer(
    id=String(id),
    kind=:shape,
    shape_kind=sk,
    p1=(Float64(x1), Float64(y1)),
    p2=(Float64(x2), Float64(y2)),
    stroke_color=String(color),
    stroke_width=max(0.5, Float64(width)),
    opacity=clamp(Float64(opacity), 0.0, 1.0),
  )
  add_layer!(doc, l; label="Add $sk")
end

function add_text!(doc::Document, text::AbstractString, x::Real, y::Real;
                   id::AbstractString="", font::AbstractString="Helvetica Neue",
                   size::Real=28.0, weight::Integer=600, color::AbstractString="#ffffff",
                   bg::AbstractString="", align::AbstractString="left",
                   padding::NTuple{2,Real}=(6.0, 12.0), radius::Real=8.0,
                   shadow::Docs.DropShadow=Docs.DropShadow())::String
  l = Docs.Layer(
    id=String(id),
    kind=:text,
    text=String(text),
    pos=(Float64(x), Float64(y)),
    font=String(font),
    font_size=max(4.0, Float64(size)),
    font_weight=clamp(Int(weight), 100, 900),
    color=String(color),
    bg=String(bg),
    align=lowercase(String(align)),
    pad=isempty(bg) ? (0.0, 0.0) : (Float64(padding[1]), Float64(padding[2])),
    radius=max(0.0, Float64(radius)),
    shadow=shadow,
  )
  add_layer!(doc, l; label="Add text")
end

function add_badge!(doc::Document, label_val::Union{Integer,AbstractString}, x::Real, y::Real;
                    id::AbstractString="", bg::AbstractString="#ef4444",
                    color::AbstractString="#ffffff", size::Real=28.0)::String
  l = Docs.Layer(
    id=String(id),
    kind=:badge,
    badge=string(label_val),
    pos=(Float64(x), Float64(y)),
    bg=String(bg),
    color=String(color),
    badge_size=max(12.0, Float64(size)),
  )
  add_layer!(doc, l; label="Add badge")
end

function add_stroke!(doc::Document, points::AbstractVector{<:Tuple{Real,Real}};
                     id::AbstractString="", kind::AbstractString="pen",
                     color::AbstractString="#ef4444", width::Real=4.0,
                     opacity::Real=(lowercase(String(kind)) == "highlighter" ? 0.35 : 1.0),
                     softness::Real=0.0)::String
  isempty(points) && error("Stroke requires at least one point.")
  sk = lowercase(String(kind))
  sk in Docs.STROKE_KINDS || error("Expected stroke kind 'pen' or 'highlighter'.")
  l = Docs.Layer(
    id=String(id),
    kind=:stroke,
    stroke_kind=sk,
    points=[(Float64(p[1]), Float64(p[2])) for p in points],
    stroke_color=String(color),
    stroke_width=max(0.5, Float64(width)),
    opacity=clamp(Float64(opacity), 0.0, 1.0),
    softness=clamp(Float64(softness), 0.0, 1.0),
  )
  add_layer!(doc, l; label="Add stroke")
end

function add_effect!(doc::Document, x::Real, y::Real, w::Real, h::Real;
                     id::AbstractString="", mode::AbstractString="blur",
                     amount::Real=18.0, color::AbstractString="#000000",
                     radius::Real=6.0)::String
  mk = lowercase(String(mode))
  mk in Docs.EFFECT_KINDS || error("Unknown effect mode '$mode' (expected 'blur', 'pixelate', or 'solid').")
  l = Docs.Layer(
    id=String(id),
    kind=:effect,
    effect_kind=mk,
    effect_amount=max(1.0, Float64(amount)),
    effect_color=String(color),
    mask=Docs.Mask(kind=:rect, rect=(Float64(x), Float64(y), max(1.0, Float64(w)), max(1.0, Float64(h))), radius=max(0.0, Float64(radius))),
  )
  add_layer!(doc, l; label="Add $mk redaction")
end

function add_fill!(doc::Document, fill_spec::AbstractString;
                   id::AbstractString="backdrop", index::Union{Nothing,Int}=1,
                   opacity::Real=1.0)::String
  l = Docs.Layer(
    id=String(id),
    kind=:fill,
    fill_spec=String(fill_spec),
    opacity=clamp(Float64(opacity), 0.0, 1.0),
  )
  add_layer!(doc, l; index=index, label="Add fill")
end

"""
Frame the current image nicely like a polished product screenshot: expands the canvas
by `pad` pixels on all sides, shifts existing layers into the padded frame, rounds
the bottom image layer's corners, adds a soft drop shadow, and inserts a gradient
backdrop layer at the bottom. Undoes in a single step.
"""
function beautify_screenshot!(doc::Document; pad::Real=64.0, radius::Real=14.0,
                              bg::AbstractString="linear 135deg #1e293b #334155",
                              shadow::Docs.DropShadow=Docs.DropShadow(0.0, 18.0, 40.0, "#00000055"))::String
  p = max(0.0, Float64(pad))
  pi = round(Int, p)
  batch!(doc, "Beautify screenshot") do
    commit!(doc, "Expand & frame") do a
      a.width += 2 * pi
      a.height += 2 * pi
      if a.crop !== nothing
        cx, cy, cw, ch = a.crop
        a.crop = (cx + p, cy + p, cw, ch)
      end
      styled_first = false
      for l in a.layers
        if l.kind === :image
          l.pos = (l.pos[1] + p, l.pos[2] + p)
          if !styled_first
            l.radius = max(0.0, Float64(radius))
            l.shadow = shadow
            styled_first = true
          end
        elseif l.kind === :shape
          if l.shape_kind in ("line", "arrow")
            l.p1 = (l.p1[1] + p, l.p1[2] + p)
            l.p2 = (l.p2[1] + p, l.p2[2] + p)
          else
            l.pos = (l.pos[1] + p, l.pos[2] + p)
          end
        elseif l.kind in (:text, :badge)
          l.pos = (l.pos[1] + p, l.pos[2] + p)
        elseif l.kind === :stroke
          l.points = [(pt[1] + p, pt[2] + p) for pt in l.points]
        elseif l.kind === :effect && l.mask.kind in (:rect, :oval)
          rx, ry, rw, rh = l.mask.rect
          l.mask = Docs.Mask(kind=l.mask.kind, rect=(rx + p, ry + p, rw, rh), radius=l.mask.radius, invert=l.mask.invert)
        end
      end
    end
    add_fill!(doc, bg; id="backdrop", index=1)
  end
end

"Next unused integer step number for numbered step badges."
function next_badge_number(a::Docs.Art)::Int
  best = 0
  for l in a.layers
    l.kind === :badge || continue
    n = tryparse(Int, strip(l.badge))
    n !== nothing && n > best && (best = n)
  end
  best + 1
end
