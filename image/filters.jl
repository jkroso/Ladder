# Pure colour math, Skia color-matrix / blend-mode / gradient builders,
# highlights/shadows/vibrance tone-curve processing, pixelate/mosaic filter,
# RGB+luminance histogram computation, and eyedropper pixel sampling.

@use Skia
@use "./doc" => Docs

# --- colour & gradient parsing -------------------------------------------------------

"Parse `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, or `transparent` into `(r, g, b, a)`."
function parse_hex_rgba(hex::AbstractString,
                        fallback::NTuple{4,UInt8}=(0x00, 0x00, 0x00, 0xff))::NTuple{4,UInt8}
  s = strip(String(hex))
  lowercase(s) == "transparent" && return (0x00, 0x00, 0x00, 0x00)
  (isempty(s) || !isascii(s)) && return fallback
  startswith(s, '#') && (s = s[2:end])
  (isempty(s) || !all(isxdigit, s)) && return fallback
  n = ncodeunits(s)
  if n == 3 || n == 4
    r = tryparse(UInt8, s[1:1]; base=16)
    g = tryparse(UInt8, s[2:2]; base=16)
    b = tryparse(UInt8, s[3:3]; base=16)
    a = n == 4 ? tryparse(UInt8, s[4:4]; base=16) : 0x0f
    (r === nothing || g === nothing || b === nothing || a === nothing) && return fallback
    return (UInt8(r * 0x11), UInt8(g * 0x11), UInt8(b * 0x11), UInt8(a * 0x11))
  elseif n == 6 || n == 8
    r = tryparse(UInt8, s[1:2]; base=16)
    g = tryparse(UInt8, s[3:4]; base=16)
    b = tryparse(UInt8, s[5:6]; base=16)
    a = n == 8 ? tryparse(UInt8, s[7:8]; base=16) : 0xff
    (r === nothing || g === nothing || b === nothing || a === nothing) && return fallback
    return (r, g, b, a)
  end
  fallback
end

@inline rgba_to_skcolor(rgba::NTuple{4,UInt8})::UInt32 =
  (UInt32(rgba[4]) << 24) | (UInt32(rgba[1]) << 16) | (UInt32(rgba[2]) << 8) | UInt32(rgba[3])

function rgba_to_hex(rgba::NTuple{4,UInt8}; include_alpha::Bool=false)::String
  h(b) = lowercase(lpad(string(b; base=16), 2, '0'))
  include_alpha || rgba[4] != 0xff ?
    "#" * h(rgba[1]) * h(rgba[2]) * h(rgba[3]) * h(rgba[4]) :
    "#" * h(rgba[1]) * h(rgba[2]) * h(rgba[3])
end

"""
Parse a `:fill` specification:
- `"#1e293b"` -> `(:solid, (r,g,b,a))`
- `"linear 135deg #1e293b #334155"` -> `(:linear, 135.0, [rgba1, rgba2, ...])`
- `"radial #ffffff #000000"` -> `(:radial, 0.0, [rgba1, rgba2, ...])`
"""
function parse_fill_spec(spec::AbstractString)
  s = strip(String(spec))
  low = lowercase(s)
  if startswith(low, "linear")
    toks = split(s)[2:end]
    angle = 135.0
    cols = NTuple{4,UInt8}[]
    for tok in toks
      m = match(r"^(-?\d+(?:\.\d+)?)(?:deg)?$"i, tok)
      if m !== nothing && isempty(cols)
        angle = parse(Float64, m[1])
      else
        push!(cols, parse_hex_rgba(tok))
      end
    end
    isempty(cols) && (cols = [(0x1e, 0x29, 0x3b, 0xff), (0x33, 0x41, 0x55, 0xff)])
    length(cols) == 1 && push!(cols, cols[1])
    return (:linear, angle, cols)
  elseif startswith(low, "radial")
    toks = split(s)[2:end]
    cols = [parse_hex_rgba(t) for t in toks]
    isempty(cols) && (cols = [(0xff, 0xff, 0xff, 0xff), (0x00, 0x00, 0x00, 0xff)])
    length(cols) == 1 && push!(cols, cols[1])
    return (:radial, 0.0, cols)
  else
    return (:solid, 0.0, [parse_hex_rgba(s)])
  end
end

# --- blend mode mapping --------------------------------------------------------------

function blend_mode_skia(name::AbstractString)::Skia.sk_blend_mode_t
  b = lowercase(strip(String(name)))
  b == "multiply"   && return Skia.SK_BLEND_MODE_MULTIPLY
  b == "screen"     && return Skia.SK_BLEND_MODE_SCREEN
  b == "overlay"    && return Skia.SK_BLEND_MODE_OVERLAY
  b == "darken"     && return Skia.SK_BLEND_MODE_DARKEN
  b == "lighten"    && return Skia.SK_BLEND_MODE_LIGHTEN
  b == "soft-light" && return Skia.SK_BLEND_MODE_SOFTLIGHT
  b == "hard-light" && return Skia.SK_BLEND_MODE_HARDLIGHT
  b == "difference" && return Skia.SK_BLEND_MODE_DIFFERENCE
  Skia.SK_BLEND_MODE_SRCOVER
end

# --- 4×5 Skia color matrix composition -----------------------------------------------

"Multiply two 4×5 row-major color matrices (`B * A`, applying `A` first then `B`)."
function mul_color_matrix(B::Vector{Float32}, A::Vector{Float32})::Vector{Float32}
  out = zeros(Float32, 20)
  for r in 0:3
    for c in 0:3
      s = 0.0f0
      for k in 0:3
        s += B[r * 5 + k + 1] * A[k * 5 + c + 1]
      end
      out[r * 5 + c + 1] = s
    end
    t = B[r * 5 + 5]
    for k in 0:3
      t += B[r * 5 + k + 1] * A[k * 5 + 5]
    end
    out[r * 5 + 5] = t
  end
  out
end

_identity_matrix() = Float32[
  1, 0, 0, 0, 0,
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0,
]

"""
Build a 20-element 4×5 Skia color matrix combining all linear/affine adjustment fields:
`exposure`, `brightness`, `contrast`, `saturation`, `warmth`, `tint`, `hue`,
`grayscale`, `sepia`, and `invert`. Returns `nothing` when all are at defaults.
"""
function build_color_matrix(adj::Docs.Adjustments)::Union{Nothing,Vector{Float32}}
  has_linear =
    abs(adj.exposure) > 1e-6 ||
    abs(adj.brightness) > 1e-6 ||
    abs(adj.contrast - 1.0) > 1e-6 ||
    abs(adj.saturation - 1.0) > 1e-6 ||
    abs(adj.warmth) > 1e-6 ||
    abs(adj.tint) > 1e-6 ||
    abs(adj.hue) > 1e-6 ||
    abs(adj.grayscale) > 1e-6 ||
    abs(adj.sepia) > 1e-6 ||
    adj.invert

  has_linear || return nothing

  m = _identity_matrix()

  # 1. Exposure (2^ev gain)
  if abs(adj.exposure) > 1e-6
    g = Float32(2.0 ^ adj.exposure)
    m = mul_color_matrix(Float32[
      g, 0, 0, 0, 0,
      0, g, 0, 0, 0,
      0, 0, g, 0, 0,
      0, 0, 0, 1, 0,
    ], m)
  end

  # 2. Warmth (red/blue balance) & Tint (green/magenta balance)
  if abs(adj.warmth) > 1e-6 || abs(adj.tint) > 1e-6
    w = Float32(clamp(adj.warmth, -1.0, 1.0))
    t = Float32(clamp(adj.tint, -1.0, 1.0))
    rr = max(0.2f0, 1.0f0 + 0.18f0 * w + 0.06f0 * t)
    gg = max(0.2f0, 1.0f0 - 0.12f0 * t)
    bb = max(0.2f0, 1.0f0 - 0.18f0 * w + 0.06f0 * t)
    m = mul_color_matrix(Float32[
      rr, 0,  0,  0, 0,
      0,  gg, 0,  0, 0,
      0,  0,  bb, 0, 0,
      0,  0,  0,  1, 0,
    ], m)
  end

  # 3. Contrast & Brightness
  if abs(adj.contrast - 1.0) > 1e-6 || abs(adj.brightness) > 1e-6
    c = Float32(max(0.0, adj.contrast))
    off = Float32(0.5 * (1.0 - c) + adj.brightness)
    m = mul_color_matrix(Float32[
      c, 0, 0, 0, off,
      0, c, 0, 0, off,
      0, 0, c, 0, off,
      0, 0, 0, 1, 0,
    ], m)
  end

  # 4. Saturation (BT.709 luma)
  if abs(adj.saturation - 1.0) > 1e-6
    s = Float32(max(0.0, adj.saturation))
    lr, lg, lb = 0.2126f0, 0.7152f0, 0.0722f0
    is = 1.0f0 - s
    m = mul_color_matrix(Float32[
      is * lr + s, is * lg,     is * lb,     0, 0,
      is * lr,     is * lg + s, is * lb,     0, 0,
      is * lr,     is * lg,     is * lb + s, 0, 0,
      0,           0,           0,           1, 0,
    ], m)
  end

  # 5. Hue rotation (degrees around luma axis)
  if abs(adj.hue) > 1e-6
    rad = Float32(deg2rad(adj.hue))
    cs = cos(rad)
    sn = sin(rad)
    lr, lg, lb = 0.213f0, 0.715f0, 0.072f0
    m = mul_color_matrix(Float32[
      lr + cs * (1 - lr) + sn * (-lr),       lg + cs * (-lg) + sn * (-lg),          lb + cs * (-lb) + sn * (1 - lb),       0, 0,
      lr + cs * (-lr) + sn * (0.143f0),      lg + cs * (1 - lg) + sn * (0.140f0),   lb + cs * (-lb) + sn * (-0.283f0),     0, 0,
      lr + cs * (-lr) + sn * (-(1 - lr)),    lg + cs * (-lg) + sn * (lg),           lb + cs * (1 - lb) + sn * (lb),        0, 0,
      0,                                     0,                                     0,                                     1, 0,
    ], m)
  end

  # 6. Grayscale blend [0, 1]
  if adj.grayscale > 1e-6
    g = Float32(clamp(adj.grayscale, 0.0, 1.0))
    ig = 1.0f0 - g
    lr, lg, lb = 0.2126f0, 0.7152f0, 0.0722f0
    m = mul_color_matrix(Float32[
      ig + g * lr, g * lg,      g * lb,      0, 0,
      g * lr,      ig + g * lg, g * lb,      0, 0,
      g * lr,      g * lg,      ig + g * lb, 0, 0,
      0,           0,           0,           1, 0,
    ], m)
  end

  # 7. Sepia blend [0, 1]
  if adj.sepia > 1e-6
    p = Float32(clamp(adj.sepia, 0.0, 1.0))
    ip = 1.0f0 - p
    m = mul_color_matrix(Float32[
      ip + p * 0.393f0, p * 0.769f0,      p * 0.189f0,      0, 0,
      p * 0.349f0,      ip + p * 0.686f0, p * 0.168f0,      0, 0,
      p * 0.272f0,      p * 0.534f0,      ip + p * 0.131f0, 0, 0,
      0,                0,                0,                1, 0,
    ], m)
  end

  # 8. Invert
  if adj.invert
    m = mul_color_matrix(Float32[
      -1, 0,  0,  0, 1,
      0, -1,  0,  0, 1,
      0,  0, -1,  0, 1,
      0,  0,  0,  1, 0,
    ], m)
  end

  m
end

"Apply a 20-element color matrix to a single `(r, g, b, a)` pixel in `[0, 255]`."
function apply_color_matrix_pixel(m::Vector{Float32}, rgba::NTuple{4,UInt8})::NTuple{4,UInt8}
  r = Float32(rgba[1]) / 255.0f0
  g = Float32(rgba[2]) / 255.0f0
  b = Float32(rgba[3]) / 255.0f0
  a = Float32(rgba[4]) / 255.0f0
  nr = clamp(m[1]*r + m[2]*g + m[3]*b + m[4]*a + m[5], 0.0f0, 1.0f0)
  ng = clamp(m[6]*r + m[7]*g + m[8]*b + m[9]*a + m[10], 0.0f0, 1.0f0)
  nb = clamp(m[11]*r + m[12]*g + m[13]*b + m[14]*a + m[15], 0.0f0, 1.0f0)
  na = clamp(m[16]*r + m[17]*g + m[18]*b + m[19]*a + m[20], 0.0f0, 1.0f0)
  (round(UInt8, nr * 255), round(UInt8, ng * 255), round(UInt8, nb * 255), round(UInt8, na * 255))
end

# --- highlights / shadows / vibrance LUT & pixel ops ---------------------------------

"Build a 256-entry tone-curve LUT (`0..255 -> 0..255`) for `highlights` and `shadows`."
function build_tone_lut(highlights::Real, shadows::Real)::Vector{UInt8}
  hi = clamp(Float64(highlights), -1.0, 1.0)
  sh = clamp(Float64(shadows), -1.0, 1.0)
  lut = Vector{UInt8}(undef, 256)
  @inbounds for i in 0:255
    x = i / 255.0
    # Smoothly weighted shadow toe and highlight shoulder
    w_sh = (1.0 - x) ^ 2 * x * 4.0
    w_hi = x ^ 2 * (1.0 - x) * 4.0
    y = clamp(x + 0.45 * sh * w_sh + 0.45 * hi * w_hi, 0.0, 1.0)
    lut[i + 1] = round(UInt8, y * 255.0)
  end
  lut
end

"True when `adj` requires per-pixel non-linear tone processing (highlights/shadows/vibrance)."
needs_tone_pass(adj::Docs.Adjustments)::Bool =
  abs(adj.highlights) > 1e-6 || abs(adj.shadows) > 1e-6 || abs(adj.vibrance) > 1e-6

function _apply_tone_lut!(buf::Vector{UInt8}, lut::Vector{UInt8}, n::Int)
  @inbounds for p in 0:n-1
    idx = 4 * p + 1
    buf[idx]     = lut[Int(buf[idx]) + 1]
    buf[idx + 1] = lut[Int(buf[idx + 1]) + 1]
    buf[idx + 2] = lut[Int(buf[idx + 2]) + 1]
  end
  buf
end

function _apply_tone_vib!(buf::Vector{UInt8}, vib::Float32, n::Int)
  inv255 = 1.0f0 / 255.0f0
  third = 1.0f0 / 3.0f0
  k_vib = vib * 0.9f0
  @inbounds for p in 0:n-1
    idx = 4 * p + 1
    rf = Float32(buf[idx]) * inv255
    gf = Float32(buf[idx + 1]) * inv255
    bf = Float32(buf[idx + 2]) * inv255
    mx = max(rf, max(gf, bf))
    mn = min(rf, min(gf, bf))
    sat = mx > 1.0f-5 ? (mx - mn) / mx : 0.0f0
    avg = (rf + gf + bf) * third
    amt = k_vib * (1.0f0 - sat)
    buf[idx]     = unsafe_trunc(UInt8, muladd(clamp(muladd(rf - avg, amt, rf), 0.0f0, 1.0f0), 255.0f0, 0.5f0))
    buf[idx + 1] = unsafe_trunc(UInt8, muladd(clamp(muladd(gf - avg, amt, gf), 0.0f0, 1.0f0), 255.0f0, 0.5f0))
    buf[idx + 2] = unsafe_trunc(UInt8, muladd(clamp(muladd(bf - avg, amt, bf), 0.0f0, 1.0f0), 255.0f0, 0.5f0))
  end
  buf
end

function _apply_tone_both!(buf::Vector{UInt8}, lut::Vector{UInt8}, vib::Float32, n::Int)
  inv255 = 1.0f0 / 255.0f0
  third = 1.0f0 / 3.0f0
  k_vib = vib * 0.9f0
  @inbounds for p in 0:n-1
    idx = 4 * p + 1
    rf = Float32(lut[Int(buf[idx]) + 1]) * inv255
    gf = Float32(lut[Int(buf[idx + 1]) + 1]) * inv255
    bf = Float32(lut[Int(buf[idx + 2]) + 1]) * inv255
    mx = max(rf, max(gf, bf))
    mn = min(rf, min(gf, bf))
    sat = mx > 1.0f-5 ? (mx - mn) / mx : 0.0f0
    avg = (rf + gf + bf) * third
    amt = k_vib * (1.0f0 - sat)
    buf[idx]     = unsafe_trunc(UInt8, muladd(clamp(muladd(rf - avg, amt, rf), 0.0f0, 1.0f0), 255.0f0, 0.5f0))
    buf[idx + 1] = unsafe_trunc(UInt8, muladd(clamp(muladd(gf - avg, amt, gf), 0.0f0, 1.0f0), 255.0f0, 0.5f0))
    buf[idx + 2] = unsafe_trunc(UInt8, muladd(clamp(muladd(bf - avg, amt, bf), 0.0f0, 1.0f0), 255.0f0, 0.5f0))
  end
  buf
end

"Apply highlights, shadows, and vibrance in-place to an unpremultiplied RGBA8888 buffer."
function apply_tone_pass!(buf::Vector{UInt8}, adj::Docs.Adjustments)
  needs_tone_pass(adj) || return buf
  has_lut = abs(adj.highlights) > 1e-6 || abs(adj.shadows) > 1e-6
  vib = Float32(clamp(adj.vibrance, -1.0, 1.0))
  has_vib = abs(vib) > 1e-6
  n = length(buf) ÷ 4
  if has_lut && has_vib
    _apply_tone_both!(buf, build_tone_lut(adj.highlights, adj.shadows), vib, n)
  elseif has_lut
    _apply_tone_lut!(buf, build_tone_lut(adj.highlights, adj.shadows), n)
  elseif has_vib
    _apply_tone_vib!(buf, vib, n)
  end
  buf
end

"In-place block-average mosaic/pixelate on an RGBA8888 buffer."
function pixelate_rgba!(buf::Vector{UInt8}, w::Int, h::Int, block::Int)
  bs = max(2, block)
  @inbounds for by in 0:bs:h-1
    y1 = min(h - 1, by + bs - 1)
    for bx in 0:bs:w-1
      x1 = min(w - 1, bx + bs - 1)
      sr = 0; sg = 0; sb = 0; sa = 0; cnt = 0
      for y in by:y1
        row = y * w
        for x in bx:x1
          idx = 4 * (row + x) + 1
          sr += buf[idx]; sg += buf[idx + 1]; sb += buf[idx + 2]; sa += buf[idx + 3]
          cnt += 1
        end
      end
      cnt == 0 && continue
      ar = UInt8(sr ÷ cnt); ag = UInt8(sg ÷ cnt); ab = UInt8(sb ÷ cnt); aa = UInt8(sa ÷ cnt)
      for y in by:y1
        row = y * w
        for x in bx:x1
          idx = 4 * (row + x) + 1
          buf[idx] = ar; buf[idx + 1] = ag; buf[idx + 2] = ab; buf[idx + 3] = aa
        end
      end
    end
  end
  buf
end

# --- histogram & eyedropper sampling -------------------------------------------------

"""
Compute 256-bin R, G, B, and BT.709 luminance histograms plus summary statistics
from an unpremultiplied RGBA8888 buffer (ignoring fully transparent pixels).
"""
function compute_histogram(buf::Vector{UInt8})
  r_bins = zeros(Int, 256)
  g_bins = zeros(Int, 256)
  b_bins = zeros(Int, 256)
  y_bins = zeros(Int, 256)
  n = length(buf) ÷ 4
  opaque = 0
  sum_y = 0
  @inbounds for p in 0:n-1
    idx = 4 * p + 1
    a = buf[idx + 3]
    a == 0 && continue
    r = Int(buf[idx])
    g = Int(buf[idx + 1])
    b = Int(buf[idx + 2])
    y = (54 * r + 183 * g + 19 * b + 128) >> 8
    r_bins[r + 1] += 1
    g_bins[g + 1] += 1
    b_bins[b + 1] += 1
    y_bins[y + 1] += 1
    sum_y += y
    opaque += 1
  end
  mean_luma = opaque > 0 ? (Float64(sum_y) / opaque) / 255.0 : 0.0
  clipped_lo = opaque > 0 ? (y_bins[1] + y_bins[2]) / opaque : 0.0
  clipped_hi = opaque > 0 ? (y_bins[255] + y_bins[256]) / opaque : 0.0
  (r=r_bins, g=g_bins, b=b_bins, luma=y_bins,
   pixels=opaque, mean_luma=mean_luma,
   clipped_shadows=clipped_lo, clipped_highlights=clipped_hi)
end

"Sample 0-based pixel `(x, y)` from an RGBA8888 buffer; returns `(r, g, b, a, hex)`."
function sample_pixel(buf::Vector{UInt8}, w::Int, h::Int, x::Integer, y::Integer)
  (w > 0 && h > 0) || error("Empty image buffer.")
  cx = clamp(Int(x), 0, w - 1)
  cy = clamp(Int(y), 0, h - 1)
  idx = 4 * (cy * w + cx) + 1
  rgba = (buf[idx], buf[idx + 1], buf[idx + 2], buf[idx + 3])
  (r=rgba[1], g=rgba[2], b=rgba[3], a=rgba[4], hex=rgba_to_hex(rgba))
end
