# A `.art` file describes a non-destructive layered image composition in plain text:
# canvas settings at the top, followed by indented `layer` blocks (bottom to top)
# for images, colour/tone adjustments, localized blur/pixelate/solid effects,
# vector shapes/arrows, text, numbered step badges, freehand pen/highlighter strokes,
# and solid/gradient fills.
#
#     size: 1600x1000
#     bg: #0f172a
#     crop: 0, 0, 1600, 1000
#     rotate: 0
#
#     layer backdrop
#       fill: linear 135deg #1e293b #334155
#
#     layer shot
#       image: screenshot.png
#       pos: 80, 60
#       size: 1440x880
#       radius: 14
#       shadow: 0, 18, 42, #00000055
#
#     layer tone
#       adjust:
#         exposure: 0.12
#         contrast: 1.06
#
# This file holds the data model (`Art`, `Layer`, `Mask`, `DropShadow`, `Adjustments`),
# resilient `.art` parsing and canonical formatting, and geometry/cloning helpers.
# It draws nothing.

@use "github.com/jkroso/Prospects.jl" @def

# --- constants -----------------------------------------------------------------------

const LAYER_KINDS = (:image, :adjust, :effect, :shape, :text, :badge, :stroke, :fill)
const SHAPE_KINDS = ("rect", "oval", "line", "arrow")
const BLEND_MODES = (
  "normal", "multiply", "screen", "overlay",
  "darken", "lighten", "soft-light", "hard-light", "difference",
)
const EFFECT_KINDS = ("blur", "pixelate", "solid")
const MASK_KINDS = (:none, :rect, :oval, :path, :alpha)
const STROKE_KINDS = ("pen", "highlighter")
const FIT_MODES = ("contain", "cover", "fill")

const ADJUSTMENT_PRESETS = Dict{String,Dict{Symbol,Float64}}(
  "none" => Dict{Symbol,Float64}(),
  "auto" => Dict(:exposure => 0.08, :contrast => 1.08, :highlights => -0.10, :shadows => 0.15, :vibrance => 0.12, :sharpen => 0.18),
  "crisp" => Dict(:contrast => 1.14, :highlights => -0.05, :shadows => 0.08, :saturation => 1.06, :sharpen => 0.35),
  "warm" => Dict(:exposure => 0.05, :warmth => 0.22, :tint => 0.04, :saturation => 1.08, :vignette => 0.15),
  "cool" => Dict(:warmth => -0.20, :contrast => 1.06, :saturation => 0.94, :highlights => 0.05),
  "vivid" => Dict(:contrast => 1.12, :saturation => 1.24, :vibrance => 0.20, :sharpen => 0.15),
  "noir" => Dict(:grayscale => 1.0, :contrast => 1.28, :exposure => -0.04, :vignette => 0.35),
  "sepia" => Dict(:sepia => 0.85, :contrast => 1.05, :warmth => 0.12, :vignette => 0.25),
)

# --- data model ----------------------------------------------------------------------

"Drop shadow styling attached to an image, shape, or text layer."
@def struct DropShadow
  dx::Float64 = 0.0
  dy::Float64 = 0.0
  blur::Float64 = 0.0
  color::String = "#00000055"
end

is_default(s::DropShadow) = abs(s.dx) < 1e-6 && abs(s.dy) < 1e-6 && s.blur <= 1e-6

"Mask applied to a layer: `:none`, `:rect`, `:oval`, `:path`, or `:alpha` (image file)."
@def struct Mask
  kind::Symbol = :none
  rect::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)   # (x, y, w, h) for :rect / :oval
  radius::Float64 = 0.0                              # corner radius for :rect
  points::Vector{NTuple{2,Float64}} = NTuple{2,Float64}[]  # vertices for :path
  src::String = ""                                   # alpha matte PNG path for :alpha
  invert::Bool = false
end

is_default(m::Mask) = m.kind === :none

"Non-destructive colour, tone, and finishing adjustments."
@def mutable struct Adjustments
  exposure::Float64 = 0.0        # EV stops, typically [-2, 2]
  brightness::Float64 = 0.0      # additive [-1, 1]
  contrast::Float64 = 1.0        # multiplier [0, 3]
  highlights::Float64 = 0.0      # [-1, 1]
  shadows::Float64 = 0.0         # [-1, 1]
  saturation::Float64 = 1.0      # multiplier [0, 3]
  vibrance::Float64 = 0.0        # [-1, 1]
  warmth::Float64 = 0.0          # [-1, 1] (negative = cooler, positive = warmer)
  tint::Float64 = 0.0            # [-1, 1] (negative = green, positive = magenta)
  hue::Float64 = 0.0             # degrees [-180, 180]
  sharpen::Float64 = 0.0         # [0, 2]
  vignette::Float64 = 0.0        # [0, 1]
  grayscale::Float64 = 0.0       # [0, 1]
  sepia::Float64 = 0.0           # [0, 1]
  invert::Bool = false
  preset::String = ""
end

function is_default(a::Adjustments)::Bool
  abs(a.exposure) < 1e-6 &&
  abs(a.brightness) < 1e-6 &&
  abs(a.contrast - 1.0) < 1e-6 &&
  abs(a.highlights) < 1e-6 &&
  abs(a.shadows) < 1e-6 &&
  abs(a.saturation - 1.0) < 1e-6 &&
  abs(a.vibrance) < 1e-6 &&
  abs(a.warmth) < 1e-6 &&
  abs(a.tint) < 1e-6 &&
  abs(a.hue) < 1e-6 &&
  abs(a.sharpen) < 1e-6 &&
  abs(a.vignette) < 1e-6 &&
  abs(a.grayscale) < 1e-6 &&
  abs(a.sepia) < 1e-6 &&
  !a.invert &&
  isempty(a.preset)
end

"One layer inside an `Art` composition."
@def mutable struct Layer
  id::String = ""
  kind::Symbol = :image                      # one of LAYER_KINDS
  on::Bool = true
  lock::Bool = false
  opacity::Float64 = 1.0
  blend::String = "normal"

  # placement & transform
  pos::NTuple{2,Float64} = (0.0, 0.0)        # top-left (x, y) or text/badge anchor
  size::NTuple{2,Float64} = (0.0, 0.0)       # (w, h); (0, 0) means natural / canvas size
  rotate::Float64 = 0.0                      # degrees clockwise
  flip_h::Bool = false
  flip_v::Bool = false
  radius::Float64 = 0.0
  shadow::DropShadow = DropShadow()
  mask::Mask = Mask()

  # :image
  src::String = ""
  fit::String = "contain"

  # :adjust
  adjust::Adjustments = Adjustments()

  # :effect (blur / pixelate / solid)
  effect_kind::String = "blur"
  effect_amount::Float64 = 18.0
  effect_color::String = "#000000"

  # :shape (rect / oval / line / arrow)
  shape_kind::String = "rect"
  p1::NTuple{2,Float64} = (0.0, 0.0)         # start point for line/arrow
  p2::NTuple{2,Float64} = (100.0, 100.0)     # end point for line/arrow
  stroke_color::String = "#ef4444"
  fill_color::String = ""
  stroke_width::Float64 = 3.0
  dash::Vector{Float64} = Float64[]

  # :text & :badge
  text::String = ""
  font::String = "Helvetica Neue"
  font_size::Float64 = 28.0
  font_weight::Int = 500
  color::String = "#ffffff"
  bg::String = ""
  align::String = "left"                     # "left", "center", "right"
  pad::NTuple{2,Float64} = (0.0, 0.0)        # (vertical, horizontal) padding around text bg
  badge::String = "1"
  badge_size::Float64 = 28.0

  # :stroke (pen / highlighter)
  stroke_kind::String = "pen"
  points::Vector{NTuple{2,Float64}} = NTuple{2,Float64}[]
  softness::Float64 = 0.0

  # :fill (solid hex or gradient)
  fill_spec::String = "#ffffff"              # e.g. "#1e293b" or "linear 135deg #1e293b #334155" or "radial #fff #000"

  # unknown keys preserved on round-trip
  extra::Vector{Pair{String,String}} = Pair{String,String}[]
end

"Whole non-destructive image composition (`.art` file or in-memory wrapper for a raster image)."
@def mutable struct Art
  width::Int = 1600
  height::Int = 1000
  bg::String = "transparent"
  crop::Union{Nothing,NTuple{4,Float64}} = nothing   # (x, y, w, h) in canvas coordinates
  rotate::Float64 = 0.0                              # canvas rotation / straighten in degrees
  flip_h::Bool = false
  flip_v::Bool = false
  layers::Vector{Layer} = Layer[]
  extra::Vector{Pair{String,String}} = Pair{String,String}[]
end

default_art(w::Integer=1600, h::Integer=1000; bg::AbstractString="transparent") =
  Art(width=max(1, Int(w)), height=max(1, Int(h)), bg=String(bg))

"Build a single-layer `Art` wrapping an existing raster file of pixel size `w × h`."
function art_for_raster(src::AbstractString, w::Integer, h::Integer)::Art
  ww = max(1, Int(w))
  hh = max(1, Int(h))
  base = Layer(
    id="background",
    kind=:image,
    src=String(src),
    pos=(0.0, 0.0),
    size=(Float64(ww), Float64(hh)),
    fit="contain",
  )
  Art(width=ww, height=hh, bg="transparent", layers=[base])
end

# --- deep copy helpers ---------------------------------------------------------------

clone_mask(m::Mask) = Mask(
  kind=m.kind,
  rect=m.rect,
  radius=m.radius,
  points=copy(m.points),
  src=m.src,
  invert=m.invert,
)

clone_adjustments(a::Adjustments) = Adjustments(
  exposure=a.exposure,
  brightness=a.brightness,
  contrast=a.contrast,
  highlights=a.highlights,
  shadows=a.shadows,
  saturation=a.saturation,
  vibrance=a.vibrance,
  warmth=a.warmth,
  tint=a.tint,
  hue=a.hue,
  sharpen=a.sharpen,
  vignette=a.vignette,
  grayscale=a.grayscale,
  sepia=a.sepia,
  invert=a.invert,
  preset=a.preset,
)

clone_layer(l::Layer) = Layer(
  id=l.id,
  kind=l.kind,
  on=l.on,
  lock=l.lock,
  opacity=l.opacity,
  blend=l.blend,
  pos=l.pos,
  size=l.size,
  rotate=l.rotate,
  flip_h=l.flip_h,
  flip_v=l.flip_v,
  radius=l.radius,
  shadow=l.shadow,
  mask=clone_mask(l.mask),
  src=l.src,
  fit=l.fit,
  adjust=clone_adjustments(l.adjust),
  effect_kind=l.effect_kind,
  effect_amount=l.effect_amount,
  effect_color=l.effect_color,
  shape_kind=l.shape_kind,
  p1=l.p1,
  p2=l.p2,
  stroke_color=l.stroke_color,
  fill_color=l.fill_color,
  stroke_width=l.stroke_width,
  dash=copy(l.dash),
  text=l.text,
  font=l.font,
  font_size=l.font_size,
  font_weight=l.font_weight,
  color=l.color,
  bg=l.bg,
  align=l.align,
  pad=l.pad,
  badge=l.badge,
  badge_size=l.badge_size,
  stroke_kind=l.stroke_kind,
  points=copy(l.points),
  softness=l.softness,
  fill_spec=l.fill_spec,
  extra=copy(l.extra),
)

clone_art(a::Art) = Art(
  width=a.width,
  height=a.height,
  bg=a.bg,
  crop=a.crop,
  rotate=a.rotate,
  flip_h=a.flip_h,
  flip_v=a.flip_v,
  layers=Layer[clone_layer(l) for l in a.layers],
  extra=copy(a.extra),
)

# --- query & geometry helpers --------------------------------------------------------

function layer_index(a::Art, id::AbstractString)::Union{Nothing,Int}
  for (i, l) in enumerate(a.layers)
    l.id == id && return i
  end
  nothing
end

function layer_by_id(a::Art, id::AbstractString)::Union{Nothing,Layer}
  idx = layer_index(a, id)
  idx === nothing ? nothing : a.layers[idx]
end

"Generate a unique layer id with prefix `base`."
function next_layer_id(a::Art, base::AbstractString="layer")::String
  taken = Set(l.id for l in a.layers)
  b = isempty(strip(base)) ? "layer" : replace(strip(String(base)), r"\s+" => "-")
  !(b in taken) && return b
  n = 1
  while true
    cand = "$(b)$(n)"
    !(cand in taken) && return cand
    n += 1
  end
end

"Effective output pixel dimensions `(w, h)` accounting for active crop and 90°/270° rotation."
function output_size(a::Art)::Tuple{Int,Int}
  bw, bh = if a.crop !== nothing
    _, _, cw, ch = a.crop
    (max(1, round(Int, cw)), max(1, round(Int, ch)))
  else
    (max(1, a.width), max(1, a.height))
  end
  rot = mod(a.rotate, 360.0)
  if abs(rot - 90.0) < 1e-4 || abs(rot - 270.0) < 1e-4
    return (bh, bw)
  end
  (bw, bh)
end

"""
True if `art` represents a flat raster edit (a single base `:image` layer without a
non-destructive mask, optionally plus a single global `:adjust` layer) that can be
saved back directly to a raster file without losing complex layered composition.
Returns `false` when multiple content layers, annotations, redaction effects, or
masks exist — triggering the smart `⌘S` prompt ("Save Flattened" vs "Save as `.art` Project").
"""
function is_flat_raster_doc(a::Art)::Bool
  n_img = 0
  for l in a.layers
    if l.kind === :image
      n_img += 1
      !is_default(l.mask) && return false
      !is_default(l.shadow) && return false
      l.radius > 1e-6 && return false
    elseif l.kind === :adjust
      !is_default(l.mask) && return false
    else
      return false
    end
  end
  n_img <= 1
end

"Return an axis-aligned bounding box `(x, y, w, h)` in canvas coordinates for `l`."
function layer_bounds(a::Art, l::Layer)::NTuple{4,Float64}
  if l.kind === :image
    w = l.size[1] > 0 ? l.size[1] : Float64(a.width)
    h = l.size[2] > 0 ? l.size[2] : Float64(a.height)
    return (l.pos[1], l.pos[2], w, h)
  elseif l.kind === :shape
    if l.shape_kind in ("line", "arrow")
      x0 = min(l.p1[1], l.p2[1])
      y0 = min(l.p1[2], l.p2[2])
      return (x0, y0, max(1.0, abs(l.p2[1] - l.p1[1])), max(1.0, abs(l.p2[2] - l.p1[2])))
    else
      return (l.pos[1], l.pos[2], max(1.0, l.size[1]), max(1.0, l.size[2]))
    end
  elseif l.kind === :effect
    if l.mask.kind in (:rect, :oval)
      return l.mask.rect
    elseif l.mask.kind === :path && !isempty(l.mask.points)
      xs = first.(l.mask.points)
      ys = last.(l.mask.points)
      return (minimum(xs), minimum(ys), max(1.0, maximum(xs) - minimum(xs)), max(1.0, maximum(ys) - minimum(ys)))
    else
      return (0.0, 0.0, Float64(a.width), Float64(a.height))
    end
  elseif l.kind === :badge
    s = max(12.0, l.badge_size)
    return (l.pos[1] - s / 2, l.pos[2] - s / 2, s, s)
  elseif l.kind === :text
    if l.size[1] > 0 && l.size[2] > 0
      return (l.pos[1], l.pos[2], l.size[1], l.size[2])
    end
    lines = split(l.text, '\n')
    max_chars = maximum(length, lines; init=1)
    est_w = max(24.0, max_chars * l.font_size * 0.58 + 2 * l.pad[2])
    est_h = max(l.font_size * 1.3, length(lines) * l.font_size * 1.3 + 2 * l.pad[1])
    return (l.pos[1], l.pos[2], est_w, est_h)
  elseif l.kind === :stroke
    isempty(l.points) && return (l.pos[1], l.pos[2], 1.0, 1.0)
    xs = first.(l.points)
    ys = last.(l.points)
    r = max(2.0, l.stroke_width * 0.5)
    return (minimum(xs) - r, minimum(ys) - r, max(1.0, maximum(xs) - minimum(xs) + 2r), max(1.0, maximum(ys) - minimum(ys) + 2r))
  else
    return (0.0, 0.0, Float64(a.width), Float64(a.height))
  end
end

# --- parsing helpers -----------------------------------------------------------------

_num(x::Float64) = isinteger(x) && abs(x) < 1e9 ? string(round(Int, x)) : string(round(x; digits=4))

function _unquote(s::AbstractString)::String
  t = strip(String(s))
  if length(t) >= 2 && ((startswith(t, '"') && endswith(t, '"')) || (startswith(t, '\'') && endswith(t, '\'')))
    inner = t[nextind(t, 1):prevind(t, lastindex(t))]
    inner = replace(inner, "\\n" => "\n", "\\t" => "\t", "\\\"" => "\"", "\\\\" => "\\")
    return inner
  end
  t
end

function _quote(s::AbstractString)::String
  esc = replace(String(s), "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n", "\t" => "\\t")
  "\"$esc\""
end

function _parse_bool(s::AbstractString)::Union{Nothing,Bool}
  t = lowercase(strip(String(s)))
  t in ("true", "yes", "on", "1") && return true
  t in ("false", "no", "off", "0") && return false
  nothing
end

function _parse_size(s::AbstractString)::Union{Nothing,NTuple{2,Float64}}
  m = match(r"^\s*(-?\d+(?:\.\d+)?)\s*[xX×,]\s*(-?\d+(?:\.\d+)?)\s*$", String(s))
  m === nothing && return nothing
  (parse(Float64, m[1]), parse(Float64, m[2]))
end

function _parse_pair(s::AbstractString)::Union{Nothing,NTuple{2,Float64}}
  m = match(r"^\s*(-?\d+(?:\.\d+)?)\s*[,\s]\s*(-?\d+(?:\.\d+)?)\s*$", String(s))
  m === nothing && return nothing
  (parse(Float64, m[1]), parse(Float64, m[2]))
end

function _parse_rect(s::AbstractString)::Union{Nothing,NTuple{4,Float64}}
  parts = split(replace(strip(String(s)), ',' => ' '))
  length(parts) == 4 || return nothing
  vals = tryparse.(Float64, parts)
  any(isnothing, vals) && return nothing
  (vals[1]::Float64, vals[2]::Float64, vals[3]::Float64, vals[4]::Float64)
end

function _parse_points(s::AbstractString)::Vector{NTuple{2,Float64}}
  pts = NTuple{2,Float64}[]
  for tok in split(strip(String(s)))
    m = match(r"^(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)$", tok)
    m === nothing && continue
    push!(pts, (parse(Float64, m[1]), parse(Float64, m[2])))
  end
  pts
end

function _parse_arrow_or_line(s::AbstractString)::Union{Nothing,Tuple{NTuple{2,Float64},NTuple{2,Float64}}}
  m = match(r"^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*(?:->|to|\s)\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$", String(s))
  m === nothing && return nothing
  ((parse(Float64, m[1]), parse(Float64, m[2])), (parse(Float64, m[3]), parse(Float64, m[4])))
end

function _parse_shadow(s::AbstractString)::Union{Nothing,DropShadow}
  parts = split(replace(strip(String(s)), ',' => ' '))
  length(parts) in (3, 4) || return nothing
  dx = tryparse(Float64, parts[1])
  dy = tryparse(Float64, parts[2])
  bl = tryparse(Float64, parts[3])
  (dx === nothing || dy === nothing || bl === nothing) && return nothing
  col = length(parts) == 4 ? String(parts[4]) : "#00000055"
  DropShadow(dx, dy, max(0.0, bl), col)
end

function _parse_mask(s::AbstractString)::Union{Nothing,Mask}
  t = strip(String(s))
  isempty(t) && return Mask()
  inv = false
  if endswith(lowercase(t), " invert")
    inv = true
    t = strip(t[1:end-7])
  elseif startswith(lowercase(t), "invert ")
    inv = true
    t = strip(t[8:end])
  end
  low = lowercase(t)
  if low == "none"
    return Mask()
  elseif startswith(low, "rect ")
    rest = strip(t[6:end])
    rad = 0.0
    rm = match(r"^(.*?)\s+radius\s+(-?\d+(?:\.\d+)?)\s*$"i, rest)
    if rm !== nothing
      rest = strip(rm[1])
      rad = max(0.0, parse(Float64, rm[2]))
    end
    rc = _parse_rect(rest)
    rc === nothing && return nothing
    return Mask(kind=:rect, rect=rc, radius=rad, invert=inv)
  elseif startswith(low, "oval ")
    rc = _parse_rect(strip(t[6:end]))
    rc === nothing && return nothing
    return Mask(kind=:oval, rect=rc, invert=inv)
  elseif startswith(low, "path ")
    pts = _parse_points(strip(t[6:end]))
    isempty(pts) && return nothing
    return Mask(kind=:path, points=pts, invert=inv)
  elseif startswith(low, "alpha ")
    src = _unquote(strip(t[7:end]))
    isempty(src) && return nothing
    return Mask(kind=:alpha, src=src, invert=inv)
  end
  nothing
end

function _parse_flip(s::AbstractString)::Tuple{Bool,Bool}
  t = lowercase(strip(String(s)))
  t == "both" || t == "hv" || t == "vh" ? (true, true) :
  t in ("h", "horizontal", "x") ? (true, false) :
  t in ("v", "vertical", "y") ? (false, true) :
  (false, false)
end

function _format_flip(fh::Bool, fv::Bool)::String
  fh && fv ? "both" : fh ? "h" : fv ? "v" : ""
end

function _set_adjust_field!(adj::Adjustments, k::AbstractString, v::AbstractString, warnings::Vector{String}, lineno::Int)
  kl = lowercase(strip(String(k)))
  if kl == "preset"
    adj.preset = strip(String(v))
    return
  elseif kl == "invert"
    b = _parse_bool(v)
    b === nothing ? push!(warnings, "Line $lineno: invalid boolean for invert: $v") : (adj.invert = b)
    return
  end
  num = tryparse(Float64, strip(String(v)))
  if num === nothing
    push!(warnings, "Line $lineno: invalid number for adjust.$kl: $v")
    return
  end
  if kl == "exposure"
    adj.exposure = num
  elseif kl == "brightness"
    adj.brightness = num
  elseif kl == "contrast"
    adj.contrast = num
  elseif kl == "highlights"
    adj.highlights = num
  elseif kl == "shadows"
    adj.shadows = num
  elseif kl == "saturation"
    adj.saturation = num
  elseif kl == "vibrance"
    adj.vibrance = num
  elseif kl == "warmth" || kl == "temperature"
    adj.warmth = num
  elseif kl == "tint"
    adj.tint = num
  elseif kl == "hue"
    adj.hue = num
  elseif kl == "sharpen"
    adj.sharpen = max(0.0, num)
  elseif kl == "vignette"
    adj.vignette = clamp(num, 0.0, 1.0)
  elseif kl == "grayscale"
    adj.grayscale = clamp(num, 0.0, 1.0)
  elseif kl == "sepia"
    adj.sepia = clamp(num, 0.0, 1.0)
  else
    push!(warnings, "Line $lineno: unknown adjust key '$kl'")
  end
end

# --- parser --------------------------------------------------------------------------

"""
Parse plain-text `.art` source into `(art::Art, warnings::Vector{String})`.
Never throws on syntax mistakes: malformed lines record a warning and unknown keys
are kept in `extra` so `⌘E` text-mode edits round-trip safely.
"""
function parse_art(text::AbstractString)::Tuple{Art,Vector{String}}
  art = default_art()
  warnings = String[]
  cur::Union{Nothing,Layer} = nothing
  in_adjust = false

  raw_lines = split(replace(String(text), "\r\n" => "\n", "\r" => "\n"), '\n')
  for (lineno, raw) in enumerate(raw_lines)
    stripped = strip(raw)
    (isempty(stripped) || startswith(stripped, '#')) && continue

    indent = 0
    for c in raw
      if c == ' '
        indent += 1
      elseif c == '\t'
        indent += 2
      else
        break
      end
    end

    # Top-level line
    if indent == 0
      in_adjust = false
      if startswith(stripped, "layer ") || stripped == "layer"
        id = strip(length(stripped) > 5 ? stripped[6:end] : "")
        id = isempty(id) ? next_layer_id(art, "layer") : _unquote(id)
        cur = Layer(id=id)
        push!(art.layers, cur)
        continue
      end
      cur = nothing
      idx = findfirst(':', stripped)
      if idx === nothing
        push!(warnings, "Line $lineno: expected 'key: value' or 'layer <id>'")
        continue
      end
      key = lowercase(strip(stripped[1:prevind(stripped, idx)]))
      val = strip(stripped[nextind(stripped, idx):end])
      if key == "size"
        sz = _parse_size(val)
        if sz === nothing || sz[1] <= 0 || sz[2] <= 0
          push!(warnings, "Line $lineno: invalid canvas size '$val'")
        else
          art.width = round(Int, sz[1])
          art.height = round(Int, sz[2])
        end
      elseif key == "bg"
        art.bg = isempty(val) ? "transparent" : String(val)
      elseif key == "crop"
        if lowercase(val) == "none" || isempty(val)
          art.crop = nothing
        else
          rc = _parse_rect(val)
          rc === nothing ? push!(warnings, "Line $lineno: invalid crop '$val'") : (art.crop = rc)
        end
      elseif key == "rotate"
        r = tryparse(Float64, replace(val, "deg" => ""))
        r === nothing ? push!(warnings, "Line $lineno: invalid rotate '$val'") : (art.rotate = r)
      elseif key == "flip"
        art.flip_h, art.flip_v = _parse_flip(val)
      else
        push!(art.extra, key => String(val))
      end
      continue
    end

    # Indented line inside a layer block
    if cur === nothing
      push!(warnings, "Line $lineno: indented line outside any layer block")
      continue
    end

    idx = findfirst(':', stripped)
    if idx === nothing
      push!(warnings, "Line $lineno: expected 'key: value' inside layer '$(cur.id)'")
      continue
    end
    key = lowercase(strip(stripped[1:prevind(stripped, idx)]))
    val = strip(stripped[nextind(stripped, idx):end])

    if in_adjust && indent >= 4
      _set_adjust_field!(cur.adjust, key, val, warnings, lineno)
      continue
    else
      in_adjust = false
    end

    # Layer-kind setters & properties
    if key == "image"
      cur.kind = :image
      cur.src = _unquote(val)
    elseif key == "adjust"
      cur.kind = :adjust
      if isempty(val)
        in_adjust = true
      else
        for part in split(val, ',')
          ps = strip(part)
          isempty(ps) && continue
          toks = split(ps)
          if length(toks) >= 2
            _set_adjust_field!(cur.adjust, toks[1], join(toks[2:end], " "), warnings, lineno)
          else
            cur.adjust.preset = ps
          end
        end
      end
    elseif key == "effect"
      cur.kind = :effect
      toks = split(val)
      if isempty(toks)
        push!(warnings, "Line $lineno: empty effect")
      else
        ek = lowercase(toks[1])
        cur.effect_kind = ek
        if ek == "solid"
          cur.effect_color = length(toks) >= 2 ? String(toks[2]) : "#000000"
        elseif length(toks) >= 2
          amt = tryparse(Float64, toks[2])
          amt === nothing ? push!(warnings, "Line $lineno: invalid effect amount '$(toks[2])'") : (cur.effect_amount = max(0.0, amt))
        end
      end
    elseif key in ("rect", "oval")
      cur.kind = :shape
      cur.shape_kind = key
      rc = _parse_rect(val)
      if rc === nothing
        push!(warnings, "Line $lineno: invalid $key bounds '$val'")
      else
        cur.pos = (rc[1], rc[2])
        cur.size = (rc[3], rc[4])
      end
    elseif key in ("line", "arrow")
      cur.kind = :shape
      cur.shape_kind = key
      pts = _parse_arrow_or_line(val)
      if pts === nothing
        push!(warnings, "Line $lineno: invalid $key endpoints '$val'")
      else
        cur.p1, cur.p2 = pts
      end
    elseif key == "text"
      cur.kind = :text
      cur.text = _unquote(val)
    elseif key == "badge"
      cur.kind = :badge
      cur.badge = _unquote(val)
    elseif key in ("pen", "highlighter")
      cur.kind = :stroke
      cur.stroke_kind = key
      pts = _parse_points(val)
      if isempty(pts)
        push!(warnings, "Line $lineno: invalid $key points")
      else
        cur.points = pts
      end
    elseif key == "fill"
      if cur.kind === :shape
        cur.fill_color = String(val)
      else
        cur.kind = :fill
        cur.fill_spec = String(val)
      end
    elseif key == "on"
      b = _parse_bool(val)
      b === nothing ? push!(warnings, "Line $lineno: invalid on '$val'") : (cur.on = b)
    elseif key == "lock"
      b = _parse_bool(val)
      b === nothing ? push!(warnings, "Line $lineno: invalid lock '$val'") : (cur.lock = b)
    elseif key == "opacity"
      o = tryparse(Float64, val)
      o === nothing ? push!(warnings, "Line $lineno: invalid opacity '$val'") : (cur.opacity = clamp(o, 0.0, 1.0))
    elseif key == "blend"
      b = lowercase(val)
      if b in BLEND_MODES
        cur.blend = b
      else
        push!(warnings, "Line $lineno: unknown blend mode '$val'")
      end
    elseif key == "pos" || key == "at"
      p = _parse_pair(val)
      p === nothing ? push!(warnings, "Line $lineno: invalid $key '$val'") : (cur.pos = p)
    elseif key == "size"
      if cur.kind === :text
        sz = tryparse(Float64, val)
        if sz !== nothing
          cur.font_size = max(4.0, sz)
        else
          p = _parse_size(val)
          p === nothing ? push!(warnings, "Line $lineno: invalid size '$val'") : (cur.size = p)
        end
      elseif cur.kind === :badge
        sz = tryparse(Float64, val)
        sz === nothing ? push!(warnings, "Line $lineno: invalid badge size '$val'") : (cur.badge_size = max(8.0, sz))
      else
        p = _parse_size(val)
        p === nothing ? push!(warnings, "Line $lineno: invalid size '$val'") : (cur.size = p)
      end
    elseif key == "box"
      p = _parse_size(val)
      p === nothing ? push!(warnings, "Line $lineno: invalid box '$val'") : (cur.size = p)
    elseif key == "rotate"
      r = tryparse(Float64, replace(val, "deg" => ""))
      r === nothing ? push!(warnings, "Line $lineno: invalid rotate '$val'") : (cur.rotate = r)
    elseif key == "flip"
      cur.flip_h, cur.flip_v = _parse_flip(val)
    elseif key == "fit"
      f = lowercase(val)
      f in FIT_MODES ? (cur.fit = f) : push!(warnings, "Line $lineno: unknown fit '$val'")
    elseif key == "radius"
      r = tryparse(Float64, val)
      r === nothing ? push!(warnings, "Line $lineno: invalid radius '$val'") : (cur.radius = max(0.0, r))
    elseif key == "shadow"
      sh = _parse_shadow(val)
      sh === nothing ? push!(warnings, "Line $lineno: invalid shadow '$val'") : (cur.shadow = sh)
    elseif key == "mask"
      mk = _parse_mask(val)
      mk === nothing ? push!(warnings, "Line $lineno: invalid mask '$val'") : (cur.mask = mk)
    elseif key == "color"
      if cur.kind === :shape || cur.kind === :stroke
        cur.stroke_color = String(val)
      else
        cur.color = String(val)
      end
    elseif key == "stroke"
      cur.stroke_color = String(val)
    elseif key == "text-color"
      cur.color = String(val)
    elseif key == "bg"
      cur.bg = String(val)
    elseif key == "width"
      w = tryparse(Float64, val)
      w === nothing ? push!(warnings, "Line $lineno: invalid width '$val'") : (cur.stroke_width = max(0.5, w))
    elseif key == "dash"
      ds = [tryparse(Float64, x) for x in split(replace(val, ',' => ' '))]
      any(isnothing, ds) ? push!(warnings, "Line $lineno: invalid dash '$val'") : (cur.dash = Float64[x::Float64 for x in ds])
    elseif key == "font"
      cur.font = _unquote(val)
    elseif key == "weight"
      w = tryparse(Int, val)
      w === nothing ? push!(warnings, "Line $lineno: invalid weight '$val'") : (cur.font_weight = clamp(w, 100, 900))
    elseif key == "align"
      a = lowercase(val)
      a in ("left", "center", "right") ? (cur.align = a) : push!(warnings, "Line $lineno: invalid align '$val'")
    elseif key == "padding"
      p = _parse_pair(val)
      if p !== nothing
        cur.pad = p
      else
        s1 = tryparse(Float64, val)
        s1 === nothing ? push!(warnings, "Line $lineno: invalid padding '$val'") : (cur.pad = (s1, s1))
      end
    elseif key == "softness"
      sf = tryparse(Float64, val)
      sf === nothing ? push!(warnings, "Line $lineno: invalid softness '$val'") : (cur.softness = clamp(sf, 0.0, 1.0))
    else
      push!(cur.extra, key => String(val))
    end
  end

  (art, warnings)
end

# --- canonical formatter -------------------------------------------------------------

function _format_mask(m::Mask)::String
  m.kind === :none && return ""
  body = if m.kind === :rect
    rc = join(_num.(m.rect), ", ")
    m.radius > 1e-6 ? "rect $rc radius $(_num(m.radius))" : "rect $rc"
  elseif m.kind === :oval
    "oval " * join(_num.(m.rect), ", ")
  elseif m.kind === :path
    "path " * join(["$(_num(p[1])),$(_num(p[2]))" for p in m.points], " ")
  elseif m.kind === :alpha
    "alpha " * (occursin(' ', m.src) ? _quote(m.src) : m.src)
  else
    ""
  end
  m.invert ? body * " invert" : body
end

function _format_layer(io::IO, l::Layer)
  id_str = occursin(' ', l.id) ? _quote(l.id) : l.id
  println(io, "layer ", id_str)

  if l.kind === :image
    src_str = occursin(' ', l.src) ? _quote(l.src) : l.src
    println(io, "  image: ", src_str)
    l.fit != "contain" && println(io, "  fit: ", l.fit)
    (abs(l.pos[1]) > 1e-6 || abs(l.pos[2]) > 1e-6) && println(io, "  pos: ", _num(l.pos[1]), ", ", _num(l.pos[2]))
    (l.size[1] > 0 || l.size[2] > 0) && println(io, "  size: ", _num(l.size[1]), "x", _num(l.size[2]))
    abs(l.rotate) > 1e-6 && println(io, "  rotate: ", _num(l.rotate))
    fl = _format_flip(l.flip_h, l.flip_v)
    !isempty(fl) && println(io, "  flip: ", fl)
    l.radius > 1e-6 && println(io, "  radius: ", _num(l.radius))
  elseif l.kind === :adjust
    println(io, "  adjust:")
    a = l.adjust
    !isempty(a.preset) && println(io, "    preset: ", a.preset)
    abs(a.exposure) > 1e-6 && println(io, "    exposure: ", _num(a.exposure))
    abs(a.brightness) > 1e-6 && println(io, "    brightness: ", _num(a.brightness))
    abs(a.contrast - 1.0) > 1e-6 && println(io, "    contrast: ", _num(a.contrast))
    abs(a.highlights) > 1e-6 && println(io, "    highlights: ", _num(a.highlights))
    abs(a.shadows) > 1e-6 && println(io, "    shadows: ", _num(a.shadows))
    abs(a.saturation - 1.0) > 1e-6 && println(io, "    saturation: ", _num(a.saturation))
    abs(a.vibrance) > 1e-6 && println(io, "    vibrance: ", _num(a.vibrance))
    abs(a.warmth) > 1e-6 && println(io, "    warmth: ", _num(a.warmth))
    abs(a.tint) > 1e-6 && println(io, "    tint: ", _num(a.tint))
    abs(a.hue) > 1e-6 && println(io, "    hue: ", _num(a.hue))
    abs(a.sharpen) > 1e-6 && println(io, "    sharpen: ", _num(a.sharpen))
    abs(a.vignette) > 1e-6 && println(io, "    vignette: ", _num(a.vignette))
    abs(a.grayscale) > 1e-6 && println(io, "    grayscale: ", _num(a.grayscale))
    abs(a.sepia) > 1e-6 && println(io, "    sepia: ", _num(a.sepia))
    a.invert && println(io, "    invert: true")
  elseif l.kind === :effect
    if l.effect_kind == "solid"
      println(io, "  effect: solid ", l.effect_color)
    else
      println(io, "  effect: ", l.effect_kind, " ", _num(l.effect_amount))
    end
  elseif l.kind === :shape
    if l.shape_kind in ("line", "arrow")
      println(io, "  ", l.shape_kind, ": ", _num(l.p1[1]), ", ", _num(l.p1[2]), " -> ", _num(l.p2[1]), ", ", _num(l.p2[2]))
    else
      println(io, "  ", l.shape_kind, ": ", _num(l.pos[1]), ", ", _num(l.pos[2]), ", ", _num(l.size[1]), ", ", _num(l.size[2]))
    end
    !isempty(l.stroke_color) && println(io, "  color: ", l.stroke_color)
    !isempty(l.fill_color) && println(io, "  fill: ", l.fill_color)
    abs(l.stroke_width - 3.0) > 1e-6 && println(io, "  width: ", _num(l.stroke_width))
    l.radius > 1e-6 && println(io, "  radius: ", _num(l.radius))
    !isempty(l.dash) && println(io, "  dash: ", join(_num.(l.dash), ", "))
    abs(l.rotate) > 1e-6 && println(io, "  rotate: ", _num(l.rotate))
  elseif l.kind === :text
    println(io, "  text: ", _quote(l.text))
    println(io, "  at: ", _num(l.pos[1]), ", ", _num(l.pos[2]))
    (l.size[1] > 0 || l.size[2] > 0) && println(io, "  box: ", _num(l.size[1]), "x", _num(l.size[2]))
    l.font != "Helvetica Neue" && println(io, "  font: ", l.font)
    abs(l.font_size - 28.0) > 1e-6 && println(io, "  size: ", _num(l.font_size))
    l.font_weight != 500 && println(io, "  weight: ", l.font_weight)
    l.color != "#ffffff" && println(io, "  color: ", l.color)
    !isempty(l.bg) && println(io, "  bg: ", l.bg)
    l.align != "left" && println(io, "  align: ", l.align)
    (l.pad[1] > 0 || l.pad[2] > 0) && println(io, "  padding: ", _num(l.pad[1]), ", ", _num(l.pad[2]))
    l.radius > 1e-6 && println(io, "  radius: ", _num(l.radius))
    abs(l.rotate) > 1e-6 && println(io, "  rotate: ", _num(l.rotate))
  elseif l.kind === :badge
    println(io, "  badge: ", occursin(' ', l.badge) ? _quote(l.badge) : l.badge)
    println(io, "  at: ", _num(l.pos[1]), ", ", _num(l.pos[2]))
    !isempty(l.bg) && println(io, "  bg: ", l.bg)
    l.color != "#ffffff" && println(io, "  text-color: ", l.color)
    abs(l.badge_size - 28.0) > 1e-6 && println(io, "  size: ", _num(l.badge_size))
  elseif l.kind === :stroke
    pts = join(["$(_num(p[1])),$(_num(p[2]))" for p in l.points], " ")
    println(io, "  ", l.stroke_kind, ": ", pts)
    !isempty(l.stroke_color) && println(io, "  color: ", l.stroke_color)
    abs(l.stroke_width - 3.0) > 1e-6 && println(io, "  width: ", _num(l.stroke_width))
    l.softness > 1e-6 && println(io, "  softness: ", _num(l.softness))
  elseif l.kind === :fill
    println(io, "  fill: ", l.fill_spec)
  end

  !is_default(l.shadow) && println(io, "  shadow: ", _num(l.shadow.dx), ", ", _num(l.shadow.dy), ", ", _num(l.shadow.blur), ", ", l.shadow.color)
  !is_default(l.mask) && println(io, "  mask: ", _format_mask(l.mask))
  !l.on && println(io, "  on: false")
  l.lock && println(io, "  lock: true")
  abs(l.opacity - 1.0) > 1e-6 && println(io, "  opacity: ", _num(l.opacity))
  l.blend != "normal" && println(io, "  blend: ", l.blend)
  for (k, v) in l.extra
    println(io, "  ", k, ": ", v)
  end
end

"Serialize `art` into canonical plain-text `.art` syntax."
function format_art(a::Art)::String
  io = IOBuffer()
  println(io, "size: ", a.width, "x", a.height)
  a.bg != "transparent" && println(io, "bg: ", a.bg)
  if a.crop !== nothing
    println(io, "crop: ", join(_num.(a.crop), ", "))
  end
  abs(a.rotate) > 1e-6 && println(io, "rotate: ", _num(a.rotate))
  fl = _format_flip(a.flip_h, a.flip_v)
  !isempty(fl) && println(io, "flip: ", fl)
  for (k, v) in a.extra
    println(io, k, ": ", v)
  end
  for l in a.layers
    println(io)
    _format_layer(io, l)
  end
  String(take!(io))
end
