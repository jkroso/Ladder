# Pure-Julia inference engine for PenGPT (`greydanus/pengpt`), a small 6M-param
# handwriting transformer that generates natural pen strokes directly from text.
#
# Zero Python dependencies: reads `.npz` archives via Ladder's own `folders/zip.jl`
# and runs the exact transformer forward pass + grid-walk/Chaikin stroke decoder
# in Float32 BLAS. Weights (`hand.npz`, ~6 MB) download lazily on first use into
# `~/Library/Caches/Ladder/models/pengpt/hand.npz`.

@use "../folders/zip" => Zips
@use "github.com/jkroso/JSON.jl" => JSON
@use Downloads
@use LinearAlgebra: mul!
@use "../app/facts" caches_dir
@use Random: MersenneTwister

export PenModel, load_pen, pen_model_path, writers_list, generate_handwriting,
       read_npy, read_npz, decode_strokes, layout_words, pengpt_available

const DIRECTIONS = ((1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1))
const DOWN = 8
const UP = 9
const N_BASE = 10
const EPS32 = eps(Float32)
const REPO = "greydanus/pengpt"
const RELEASE = "models-2026-11-16"
const MAX_FORMAT = 2

const MODEL_DIR = Ref("")
model_dir() = isempty(MODEL_DIR[]) ? joinpath(caches_dir(), "models", "pengpt") : MODEL_DIR[]
pen_model_path(name::AbstractString="hand.npz") = joinpath(model_dir(), String(name))

# --- Pure-Julia .npy and .npz reader -------------------------------------------------

function _parse_npy_header(hdr::AbstractString)
  md = match(r"'descr'\s*:\s*'([^']+)'", hdr)
  mf = match(r"'fortran_order'\s*:\s*(True|False)", hdr)
  ms = match(r"'shape'\s*:\s*\(([^)]*)\)", hdr)
  (md === nothing || mf === nothing || ms === nothing) && error("Unsupported .npy header: $hdr")
  descr = String(md[1])
  fortran = mf[1] == "True"
  raw_shape = strip(ms[1])
  shape = isempty(raw_shape) ? Int[] : [parse(Int, strip(s)) for s in split(raw_shape, ',') if !isempty(strip(s))]
  (descr, fortran, shape)
end

"Parse raw NumPy `.npy` bytes into a Julia array (or scalar for 0-D arrays)."
function read_npy(data::AbstractVector{UInt8})
  length(data) >= 10 || error("Truncated .npy buffer")
  (data[1] == 0x93 && data[2] == UInt8('N') && data[3] == UInt8('U') &&
   data[4] == UInt8('M') && data[5] == UInt8('P') && data[6] == UInt8('Y')) || error("Invalid .npy magic")
  major = data[7]
  if major == 1
    hlen = Int(data[9]) | (Int(data[10]) << 8)
    offset = 11
  elseif major == 2 || major == 3
    hlen = Int(data[9]) | (Int(data[10]) << 8) | (Int(data[11]) << 16) | (Int(data[12]) << 24)
    offset = 13
  else
    error("Unsupported .npy version $major")
  end
  hdr = String(copy(view(data, offset:(offset + hlen - 1))))
  descr, fortran, shape = _parse_npy_header(hdr)
  payload = view(data, (offset + hlen):length(data))
  total = isempty(shape) ? 1 : prod(shape)

  # String arrays: <U<n> (UTF-32 LE) or |S<n> (ASCII/UTF-8 bytes)
  if (mu = match(r"^[<|]U(\d+)$", descr)) !== nothing
    nchars = parse(Int, mu[1])
    u32 = reinterpret(UInt32, copy(payload))
    strs = Vector{String}(undef, total)
    for i in 1:total
      base = (i - 1) * nchars
      last_nz = nchars
      while last_nz > 0 && u32[base + last_nz] == 0x00000000
        last_nz -= 1
      end
      strs[i] = String([Char(ltoh(u32[base + j])) for j in 1:last_nz])
    end
    return _reshape_npy(strs, shape, fortran)
  elseif (ms = match(r"^[<|]S(\d+)$", descr)) !== nothing
    nbytes = parse(Int, ms[1])
    strs = Vector{String}(undef, total)
    for i in 1:total
      base = (i - 1) * nbytes
      last_nz = nbytes
      while last_nz > 0 && payload[base + last_nz] == 0x00
        last_nz -= 1
      end
      strs[i] = String(copy(view(payload, (base + 1):(base + last_nz))))
    end
    return _reshape_npy(strs, shape, fortran)
  end

  T = descr == "|i1" ? Int8 :
      descr == "|u1" ? UInt8 :
      descr == "|b1" ? Bool :
      descr == "<i2" ? Int16 :
      descr == "<i4" ? Int32 :
      descr == "<i8" ? Int64 :
      descr == "<f4" ? Float32 :
      descr == "<f8" ? Float64 :
      error("Unsupported .npy dtype '$descr'")
  nbytes = total * sizeof(T)
  length(payload) >= nbytes || error("Truncated .npy payload for dtype $descr (need $nbytes, got $(length(payload)))")
  vec = collect(reinterpret(T, copy(view(payload, 1:nbytes))))
  _reshape_npy(vec, shape, fortran)
end

function _reshape_npy(vec::Vector{T}, shape::Vector{Int}, fortran::Bool) where T
  isempty(shape) && return vec[1]
  length(shape) == 1 && return vec
  if fortran
    return reshape(vec, Tuple(shape))
  end
  # C-order: reverse dims when reshaping into column-major, then permute back
  arr = reshape(vec, Tuple(reverse(shape)))
  permutedims(arr, Tuple(reverse(1:length(shape))))
end

"Load all `.npy` arrays from a `.npz` archive at `path` into a `Dict{String,Any}`."
function read_npz(path::AbstractString)::Dict{String,Any}
  z = Zips.contents(path)
  out = Dict{String,Any}()
  for en in z.entries
    Zips.isfolder(en) && continue
    endswith(en.name, ".npy") || continue
    key = en.name[1:end-4]
    raw = Zips.bytes(path, en)
    out[key] = read_npy(raw)
  end
  out
end

# --- Transformer model & weights -----------------------------------------------------

struct PenLayer
  attn_q::Matrix{Float32}
  attn_kv::Matrix{Float32}
  attn_proj::Matrix{Float32}
  attn_q_norm::Vector{Float32}
  attn_k_norm::Vector{Float32}
  cross_q::Matrix{Float32}
  cross_kv::Matrix{Float32}
  cross_proj::Matrix{Float32}
  cross_q_norm::Vector{Float32}
  cross_k_norm::Vector{Float32}
  fc::Matrix{Float32}
  fc_out::Matrix{Float32}
end

mutable struct PenModel
  path::String
  n_layer::Int
  n_head::Int
  hd::Int
  C::Int
  bands::Int
  block_size::Int
  pen_rotary::Bool
  grid::Float64
  max_text_length::Int
  text_end::Bool
  max_seq_length::Int
  label_drop::Float64
  hint::Float64
  writers::Vector{String}
  PAD::Int
  END::Int
  WORD::Int
  BOS::Int
  deltas::Vector{Tuple{Int,Int}}
  paths::Vector{Vector{Tuple{Int,Int}}}
  cos_tbl::Matrix{Float32}          # (hd÷2, block_size)
  sin_tbl::Matrix{Float32}          # (hd÷2, block_size)
  freq::Vector{Float32}             # (bands,)
  seq_freq::Vector{Float32}
  pen_freq::Vector{Float32}
  tok_emb::Matrix{Float32}          # (C, vocab) transposed for fast column access
  writer_emb::Matrix{Float32}       # (C, n_writers)
  ctx_emb::Matrix{Float32}          # (C, n_ctx_vocab)
  ctx_pos_emb::Matrix{Float32}      # (C, n_ctx_pos)
  pen_pos_proj::Union{Nothing,Matrix{Float32}}  # (C, 4*bands)
  resid_scale::Vector{Float32}
  x0_scale::Vector{Float32}
  head::Matrix{Float32}             # (vocab, C)
  layers::Vector{PenLayer}
end

const LOADED_MODELS = Dict{String,PenModel}()
const MODEL_LOCK = ReentrantLock()

function fetch_model!(path::AbstractString=pen_model_path("hand.npz"); name::AbstractString=basename(path))
  isfile(path) && return String(path)
  mkpath(dirname(path))
  url = "https://github.com/$REPO/releases/download/$RELEASE/$name"
  part = path * ".part"
  try
    Downloads.download(url, part)
    mv(part, path; force=true)
  catch err
    isfile(part) && rm(part; force=true)
    error("Failed to download PenGPT weights ($name) from $url: $(sprint(showerror, err))")
  end
  String(path)
end

pengpt_available(path::AbstractString=pen_model_path("hand.npz")) = isfile(path)

function _dequant(raw::Dict{String,Any}, key::String)::Array{Float32}
  v = raw[key]
  if haskey(raw, key * ".scale")
    return Float32.(v) .* Float32.(raw[key * ".scale"])
  end
  Float32.(v)
end

"Load a PenGPT handwriting `.npz` model from `path` (downloading if `download=true`)."
function load_pen(path::AbstractString=pen_model_path("hand.npz"); download::Bool=true)::PenModel
  p = String(path)
  lock(MODEL_LOCK) do
    haskey(LOADED_MODELS, p) && return LOADED_MODELS[p]
    isfile(p) || (download ? fetch_model!(p) : error("PenGPT model not found at $p"))
    raw = read_npz(p)
    meta_str = String(raw["meta"])
    meta = JSON.parse_json(meta_str, JSON.Object)
    fmt = Int(get(meta, "format", 1))
    fmt <= MAX_FORMAT || error("PenGPT model format $fmt exceeds supported format $MAX_FORMAT")
    Int(get(meta, "vector", 0)) == 0 || error("This pure-Julia PenGPT loader currently supports UTF-8 handwriting models (vector=0).")

    n_layer = Int(meta["n_layer"])
    n_head = Int(meta["n_head"])
    bands = Int(meta["bands"])
    block_size = Int(meta["block_size"])
    pen_rotary = Bool(get(meta, "pen_rotary", false))
    grid = Float64(meta["grid"])
    max_text_length = Int(meta["max_text_length"])
    text_end = Bool(get(meta, "text_end", false))
    max_seq_length = Int(meta["max_seq_length"])
    label_drop = Float64(get(meta, "label_drop", 0.0))
    hint = Float64(get(meta, "hint", 0.0))

    writers_raw = raw["writers"]
    writers = writers_raw isa AbstractVector ? String[String(x) for x in writers_raw] : String[String(writers_raw)]
    merges = raw["merges"]
    n_merges = size(merges, 1)
    n = N_BASE + n_merges
    PAD, END, WORD, BOS = n, n + 1, n + 2, n + 3

    step_paths = [i <= 8 ? Tuple{Int,Int}[DIRECTIONS[i]] : Tuple{Int,Int}[] for i in 1:(n + 4)]
    for r in 1:n_merges
      a = Int(merges[r, 1])
      b = Int(merges[r, 2])
      m = Int(merges[r, 3])
      step_paths[m + 1] = vcat(step_paths[a + 1], step_paths[b + 1])
    end
    deltas = [(sum(first, sp; init=0), sum(last, sp; init=0)) for sp in step_paths]
    cum_paths = Vector{Vector{Tuple{Int,Int}}}(undef, length(step_paths))
    for (idx, sp) in enumerate(step_paths)
      cp = Vector{Tuple{Int,Int}}(undef, length(sp))
      cx, cy = 0, 0
      for (j, (dx, dy)) in enumerate(sp)
        cx += dx; cy += dy
        cp[j] = (cx, cy)
      end
      cum_paths[idx] = cp
    end

    tok_emb_raw = _dequant(raw, "tok_emb.weight")
    C = size(tok_emb_raw, 2)
    hd = C ÷ n_head
    half = hd ÷ 2

    # Precompute RoPE tables (shape: half × block_size, column t+1 is step t)
    inv_freq = Float32.(10_000.0 .^ -(collect(0:2:(hd - 1)) ./ hd))
    cos_tbl = Matrix{Float32}(undef, half, block_size)
    sin_tbl = Matrix{Float32}(undef, half, block_size)
    for t in 0:(block_size - 1)
      for j in 1:half
        ang = Float32(t) * inv_freq[j]
        cos_tbl[j, t + 1] = cos(ang)
        sin_tbl[j, t + 1] = sin(ang)
      end
    end
    freq = Float32.(π ./ (2.0 .^ (collect(1:bands))))
    n_seq = hd ÷ 4
    m_pen = (half - n_seq) ÷ 2
    seq_freq = Float32.(10_000.0 .^ -(collect(0:(n_seq - 1)) ./ max(n_seq, 1)))
    pen_freq = Float32.((2π) ./ (4.0 .* (128.0 .^ (collect(0:(m_pen - 1)) ./ max(m_pen - 1, 1)))))

    tok_emb = Matrix{Float32}(transpose(tok_emb_raw))
    writer_emb = Matrix{Float32}(transpose(_dequant(raw, "writer_emb.weight")))
    ctx_emb = Matrix{Float32}(transpose(_dequant(raw, "ctx_emb.weight")))
    ctx_pos_emb = Matrix{Float32}(transpose(_dequant(raw, "ctx_pos_emb.weight")))
    pen_pos_proj = bands > 0 ? Matrix{Float32}(_dequant(raw, "pen_pos_proj.weight")) : nothing
    resid_scale = vec(Float32.(_dequant(raw, "resid_scale")))
    x0_scale = vec(Float32.(_dequant(raw, "x0_scale")))
    head = Matrix{Float32}(_dequant(raw, "head.weight"))

    layers = PenLayer[]
    for i in 0:(n_layer - 1)
      pfx = "blocks.$i."
      push!(layers, PenLayer(
        Matrix{Float32}(_dequant(raw, pfx * "attn.q.weight")),
        Matrix{Float32}(_dequant(raw, pfx * "attn.kv.weight")),
        Matrix{Float32}(_dequant(raw, pfx * "attn.proj.weight")),
        vec(Float32.(_dequant(raw, pfx * "attn.q_norm.weight"))),
        vec(Float32.(_dequant(raw, pfx * "attn.k_norm.weight"))),
        Matrix{Float32}(_dequant(raw, pfx * "cross_attn.q.weight")),
        Matrix{Float32}(_dequant(raw, pfx * "cross_attn.kv.weight")),
        Matrix{Float32}(_dequant(raw, pfx * "cross_attn.proj.weight")),
        vec(Float32.(_dequant(raw, pfx * "cross_attn.q_norm.weight"))),
        vec(Float32.(_dequant(raw, pfx * "cross_attn.k_norm.weight"))),
        Matrix{Float32}(_dequant(raw, pfx * "fc.weight")),
        Matrix{Float32}(_dequant(raw, pfx * "fc_out.weight")),
      ))
    end

    model = PenModel(
      p, n_layer, n_head, hd, C, bands, block_size, pen_rotary, grid,
      max_text_length, text_end, max_seq_length, label_drop, hint,
      writers, PAD, END, WORD, BOS, deltas, cum_paths,
      cos_tbl, sin_tbl, freq, seq_freq, pen_freq,
      tok_emb, writer_emb, ctx_emb, ctx_pos_emb, pen_pos_proj,
      resid_scale, x0_scale, head, layers,
    )
    LOADED_MODELS[p] = model
    model
  end
end

function writers_list(m::PenModel; filter::AbstractString="")
  all_w = length(m.writers) > 1 ? m.writers[2:end] : m.writers
  isempty(strip(filter)) && return copy(all_w)
  q = lowercase(strip(String(filter)))
  [w for w in all_w if occursin(q, lowercase(w))]
end

# --- Forward pass (exact port of inference/pen.py) -----------------------------------

@inline function _rms!(dst::AbstractVector{Float32}, src::AbstractVector{Float32})
  n = length(src)
  s = 0.0f0
  @inbounds @simd for i in 1:n
    v = src[i]
    s += v * v
  end
  inv = 1.0f0 / sqrt(s / Float32(n) + EPS32)
  @inbounds @simd for i in 1:n
    dst[i] = src[i] * inv
  end
  dst
end

@inline function _rms_copy(src::AbstractVector{Float32})
  dst = similar(src)
  _rms!(dst, src)
end

@inline function _apply_rope!(u::AbstractVector{Float32}, cos_v::AbstractVector{Float32}, sin_v::AbstractVector{Float32})
  half = length(u) ÷ 2
  @inbounds for j in 1:half
    a = u[j]
    b = u[j + half]
    c = cos_v[j]
    s = sin_v[j]
    u[j] = a * c + b * s
    u[j + half] = b * c - a * s
  end
  u
end

function _rotary(m::PenModel, t::Int, pen_x::Int, pen_y::Int)
  if !m.pen_rotary
    return view(m.cos_tbl, :, t + 1), view(m.sin_tbl, :, t + 1)
  end
  half = m.hd ÷ 2
  cos_v = Vector{Float32}(undef, half)
  sin_v = Vector{Float32}(undef, half)
  idx = 1
  for f in m.seq_freq
    ang = Float32(t) * f
    cos_v[idx] = cos(ang); sin_v[idx] = sin(ang); idx += 1
  end
  for coord in (pen_x, pen_y)
    fc = Float32(coord)
    for f in m.pen_freq
      ang = fc * f
      cos_v[idx] = cos(ang); sin_v[idx] = sin(ang); idx += 1
    end
  end
  cos_v, sin_v
end

function _resolve_writer_idx(m::PenModel, writer::AbstractString)::Int
  w = String(writer)
  idx = findfirst(==(w), m.writers)
  idx !== nothing && return idx
  isempty(w) && return 1
  lw = lowercase(w)
  idx = findfirst(x -> lowercase(x) == lw, m.writers)
  idx !== nothing && return idx
  idx = findfirst(x -> occursin(lw, lowercase(x)), m.writers)
  idx !== nothing && return idx
  1
end

function _build_cross_kv(m::PenModel, text::AbstractString, writer_idx::Int)
  bytes = Vector{UInt8}(codeunits(String(text)))
  max_b = m.max_text_length - 4 * (m.hint > 0 ? 1 : 0)
  n_b = min(length(bytes), max_b)
  ids = Int[Int(bytes[i]) + 1 for i in 1:n_b]
  m.text_end && push!(ids, 257)
  L_ctx = 1 + length(ids)
  C, H, hd = m.C, m.n_head, m.hd

  ctx = Matrix{Float32}(undef, C, L_ctx)
  _rms!(view(ctx, :, 1), view(m.writer_emb, :, writer_idx))
  tmp = Vector{Float32}(undef, C)
  for j in 1:length(ids)
    tok_id = ids[j] + 1
    @inbounds for r in 1:C
      tmp[r] = m.ctx_emb[r, tok_id] + m.ctx_pos_emb[r, j]
    end
    _rms!(view(ctx, :, j + 1), tmp)
  end

  cross = Vector{Tuple{Array{Float32,3},Array{Float32,3}}}(undef, m.n_layer)
  for i in 1:m.n_layer
    L = m.layers[i]
    kv = L.cross_kv * ctx   # (2C, L_ctx)
    Kc = Array{Float32,3}(undef, hd, L_ctx, H)
    Vc = Array{Float32,3}(undef, hd, L_ctx, H)
    kn = L.cross_k_norm
    hbuf = Vector{Float32}(undef, hd)
    for h in 1:H
      r0 = (h - 1) * hd
      for c_idx in 1:L_ctx
        @inbounds for r in 1:hd
          hbuf[r] = kv[r0 + r, c_idx]
        end
        _rms!(hbuf, hbuf)
        @inbounds for r in 1:hd
          Kc[r, c_idx, h] = hbuf[r] * kn[r]
          Vc[r, c_idx, h] = kv[C + r0 + r, c_idx]
        end
      end
    end
    cross[i] = (Kc, Vc)
  end
  cross
end

function _attend_single!(out::Vector{Float32}, q::Matrix{Float32}, K::AbstractArray{Float32,3},
                         V::AbstractArray{Float32,3}, T::Int, scores::Vector{Float32}, inv_sqrt_hd::Float32)
  hd, H = size(q)
  @inbounds for h in 1:H
    # scores[1:T] = K[:, 1:T, h]' * q[:, h] * inv_sqrt_hd
    mval = -Inf32
    for t in 1:T
      acc = 0.0f0
      @simd for r in 1:hd
        acc += K[r, t, h] * q[r, h]
      end
      s = acc * inv_sqrt_hd
      scores[t] = s
      s > mval && (mval = s)
    end
    denom = 0.0f0
    for t in 1:T
      e = exp(scores[t] - mval)
      scores[t] = e
      denom += e
    end
    inv_d = 1.0f0 / denom
    r0 = (h - 1) * hd
    for r in 1:hd
      acc = 0.0f0
      @simd for t in 1:T
        acc += V[r, t, h] * scores[t]
      end
      out[r0 + r] = acc * inv_d
    end
  end
  out
end

function _sample_token(logits::Vector{Float32}, temperature::Float64, top_k::Union{Nothing,Int}, rng::MersenneTwister)::Int
  if temperature <= 0.0
    return argmax(logits) - 1
  end
  n = length(logits)
  scaled = Float64.(logits) ./ temperature
  if top_k !== nothing && 1 <= top_k < n
    thresh = partialsort(scaled, top_k; rev=true)
    for i in 1:n
      scaled[i] < thresh && (scaled[i] = -Inf)
    end
  end
  mval = maximum(scaled)
  probs = Vector{Float64}(undef, n)
  tot = 0.0
  for i in 1:n
    v = isfinite(scaled[i]) ? exp(scaled[i] - mval) : 0.0
    probs[i] = v
    tot += v
  end
  r = rand(rng) * tot
  acc = 0.0
  for i in 1:n
    acc += probs[i]
    acc >= r && return i - 1
  end
  n - 1
end

function _raw_tokens(m::PenModel, text::AbstractString, writer_idx::Int;
                     prefix::Vector{Vector{Int}}=Vector{Int}[],
                     temperature::Float64=0.0, top_k::Union{Nothing,Int}=nothing,
                     rng::MersenneTwister=MersenneTwister(0))
  C, H, hd = m.C, m.n_head, m.hd
  inv_sqrt_hd = Float32(1.0 / sqrt(Float64(hd)))
  seq = Int[m.BOS]
  prefix_len = 0
  for word in prefix
    append!(seq, word)
    push!(seq, m.WORD, m.WORD)
    prefix_len += length(word) + 2
  end
  n_max = min(m.max_seq_length, m.block_size)
  cross = _build_cross_kv(m, text, writer_idx)
  L_ctx = size(cross[1][1], 2)

  K_cache = [Array{Float32,3}(undef, hd, n_max, H) for _ in 1:m.n_layer]
  V_cache = [Array{Float32,3}(undef, hd, n_max, H) for _ in 1:m.n_layer]

  pen_x, pen_y = 0, 0
  x0 = Vector{Float32}(undef, C)
  x = Vector{Float32}(undef, C)
  a = Vector{Float32}(undef, C)
  q_buf = Vector{Float32}(undef, C)
  kv_buf = Vector{Float32}(undef, 2C)
  attn_out = Vector{Float32}(undef, C)
  proj_buf = Vector{Float32}(undef, C)
  fc_buf = Vector{Float32}(undef, size(m.layers[1].fc, 1))
  logits = Vector{Float32}(undef, size(m.head, 1))
  scores_self = Vector{Float32}(undef, n_max)
  scores_cross = Vector{Float32}(undef, L_ctx)
  fourier = m.bands > 0 ? Vector{Float32}(undef, 4 * m.bands) : Float32[]

  for t in 0:(n_max - 2)
    tok = seq[t + 1]
    dx, dy = m.deltas[tok + 1]
    pen_x += dx
    pen_y += dy

    copyto!(x0, view(m.tok_emb, :, tok + 1))
    if m.bands > 0 && m.pen_pos_proj !== nothing
      nb = m.bands
      px_f, py_f = Float32(pen_x), Float32(pen_y)
      @inbounds for j in 1:nb
        f = m.freq[j]
        ax = px_f * f
        ay = py_f * f
        fourier[j] = sin(ax)
        fourier[nb + j] = cos(ax)
        fourier[2nb + j] = sin(ay)
        fourier[3nb + j] = cos(ay)
      end
      mul!(proj_buf, m.pen_pos_proj, fourier)
      @inbounds @simd for r in 1:C
        x0[r] += proj_buf[r]
      end
    end
    _rms!(x0, x0)
    copyto!(x, x0)

    cos_v, sin_v = _rotary(m, t, pen_x, pen_y)

    for i in 1:m.n_layer
      L = m.layers[i]
      rs = m.resid_scale[i]
      xs = m.x0_scale[i]
      @inbounds @simd for r in 1:C
        x[r] = rs * x[r] + xs * x0[r]
      end

      # Self-attention
      _rms!(a, x)
      mul!(q_buf, L.attn_q, a)
      mul!(kv_buf, L.attn_kv, a)
      q_mat = reshape(q_buf, hd, H)
      k_mat = reshape(view(kv_buf, 1:C), hd, H)
      v_mat = reshape(view(kv_buf, (C + 1):(2C)), hd, H)
      Kc = K_cache[i]
      Vc = V_cache[i]
      qn, kn = L.attn_q_norm, L.attn_k_norm
      for h in 1:H
        qh = view(q_mat, :, h)
        kh = view(k_mat, :, h)
        _rms!(qh, qh)
        _rms!(kh, kh)
        @inbounds @simd for r in 1:hd
          qh[r] *= qn[r]
          kh[r] *= kn[r]
        end
        _apply_rope!(qh, cos_v, sin_v)
        _apply_rope!(kh, cos_v, sin_v)
        @inbounds for r in 1:hd
          Kc[r, t + 1, h] = kh[r]
          Vc[r, t + 1, h] = v_mat[r, h]
        end
      end
      _attend_single!(attn_out, q_mat, Kc, Vc, t + 1, scores_self, inv_sqrt_hd)
      mul!(proj_buf, L.attn_proj, attn_out)
      @inbounds @simd for r in 1:C
        x[r] += proj_buf[r]
      end

      # Cross-attention
      _rms!(a, x)
      mul!(q_buf, L.cross_q, a)
      q_mat = reshape(q_buf, hd, H)
      cqn = L.cross_q_norm
      for h in 1:H
        qh = view(q_mat, :, h)
        _rms!(qh, qh)
        @inbounds @simd for r in 1:hd
          qh[r] *= cqn[r]
        end
      end
      Kc_cross, Vc_cross = cross[i]
      _attend_single!(attn_out, q_mat, Kc_cross, Vc_cross, L_ctx, scores_cross, inv_sqrt_hd)
      mul!(proj_buf, L.cross_proj, attn_out)
      @inbounds @simd for r in 1:C
        x[r] += proj_buf[r]
      end

      # Squared ReLU MLP
      _rms!(a, x)
      mul!(fc_buf, L.fc, a)
      @inbounds @simd for r in 1:length(fc_buf)
        v = fc_buf[r] > 0.0f0 ? fc_buf[r] : 0.0f0
        fc_buf[r] = v * v
      end
      mul!(proj_buf, L.fc_out, fc_buf)
      @inbounds @simd for r in 1:C
        x[r] += proj_buf[r]
      end
    end

    t < length(seq) - 1 && continue
    _rms!(a, x)
    mul!(logits, m.head, a)
    @inbounds for r in 1:length(logits)
      logits[r] = 15.0f0 * tanh(logits[r] / 15.0f0)
    end
    next_tok = _sample_token(logits, temperature, top_k, rng)
    push!(seq, next_tok)
    next_tok == m.END && break
  end

  start_idx = 2 + prefix_len
  new_toks = start_idx <= length(seq) ? seq[start_idx:end] : Int[]
  (new_toks, !isempty(seq) && seq[end] == m.END)
end

function _word_tokens(m::PenModel, text::AbstractString, writer_idx::Int;
                      prefix::Vector{Vector{Int}}=Vector{Int}[],
                      temperature::Float64=0.0, top_k::Union{Nothing,Int}=nothing,
                      rng::MersenneTwister=MersenneTwister(0))
  new_toks, done = _raw_tokens(m, text, writer_idx; prefix=prefix, temperature=temperature, top_k=top_k, rng=rng)
  trimmed = done && !isempty(new_toks) ? new_toks[1:end-1] : new_toks
  words = Vector{Vector{Int}}()
  cur = Int[]
  for tok in trimmed
    if tok == m.WORD
      isempty(cur) || (push!(words, cur); cur = Int[])
    else
      push!(cur, tok)
    end
  end
  isempty(cur) || push!(words, cur)
  if !done && length(words) > 1
    pop!(words)
  end
  words
end

# --- Grid-walk decoding & Chaikin curve smoothing ------------------------------------

function _corners(pts::Vector{NTuple{2,Float64}}, tol::Float64)
  n = length(pts)
  keep = Set{Int}((1, n))
  todo = Tuple{Int,Int}[(1, n)]
  while !isempty(todo)
    i, j = pop!(todo)
    j - i < 2 && continue
    dx = pts[j][1] - pts[i][1]
    dy = pts[j][2] - pts[i][2]
    L2 = dx * dx + dy * dy
    far = -1.0
    best = i + 1
    for k in (i + 1):(j - 1)
      px = pts[k][1] - pts[i][1]
      py = pts[k][2] - pts[i][2]
      t = L2 > 0 ? clamp((px * dx + py * dy) / L2, 0.0, 1.0) : 0.0
      d = hypot(px - t * dx, py - t * dy)
      if d > far
        far = d
        best = k
      end
    end
    if far > tol
      push!(keep, best)
      push!(todo, (i, best), (best, j))
    end
  end
  sort!(collect(keep))
end

function _chaikin(c::Vector{NTuple{2,Float64}}; closed::Bool=false, times::Int=4)
  pts = copy(c)
  for _ in 1:times
    length(pts) < 3 && break
    m = length(pts)
    n_seg = closed ? m : m - 1
    cut = Vector{NTuple{2,Float64}}(undef, 2 * n_seg)
    for i in 1:n_seg
      a = pts[i]
      b = pts[i == m ? 1 : i + 1]
      cut[2i - 1] = (0.75 * a[1] + 0.25 * b[1], 0.75 * a[2] + 0.25 * b[2])
      cut[2i] = (0.25 * a[1] + 0.75 * b[1], 0.25 * a[2] + 0.75 * b[2])
    end
    if !closed
      cut[1] = pts[1]
      cut[end] = pts[end]
    end
    pts = cut
  end
  closed && !isempty(pts) ? vcat(pts, [pts[1]]) : pts
end

function _cum_lengths(pts::Vector{NTuple{2,Float64}})
  L = Vector{Float64}(undef, length(pts))
  isempty(pts) && return L
  L[1] = 0.0
  for i in 2:length(pts)
    L[i] = L[i - 1] + hypot(pts[i][1] - pts[i - 1][1], pts[i][2] - pts[i - 1][2])
  end
  L
end

function _resample(pts::Vector{NTuple{2,Float64}}, n::Int)
  L = _cum_lengths(pts)
  total = isempty(L) ? 0.0 : L[end]
  out = Vector{NTuple{2,Float64}}(undef, n + 1)
  n <= 0 && return [pts[1]]
  for k in 0:n
    target = total * (k / n)
    idx = searchsortedfirst(L, target) - 1
    idx = clamp(idx, 1, max(1, length(pts) - 1))
    span = L[idx + 1] - L[idx]
    f = span > 0 ? clamp((target - L[idx]) / span, 0.0, 1.0) : 0.0
    a, b = pts[idx], pts[idx + 1]
    out[k + 1] = (a[1] + f * (b[1] - a[1]), a[2] + f * (b[2] - a[2]))
  end
  out
end

@inline function _is_sharp(ax::Float64, ay::Float64, bx::Float64, by::Float64)
  dot = ax * bx + ay * by
  dot <= -0.5 * sqrt((ax * ax + ay * ay) * (bx * bx + by * by))
end

function _smooth_curve(s::Vector{NTuple{2,Float64}}, grid::Float64)
  # Deduplicate consecutive identical points
  u = NTuple{2,Float64}[]
  for p in s
    (isempty(u) || u[end] != p) && push!(u, p)
  end
  (grid <= 0 || length(u) < 3) && return s
  c = u[_corners(u, grid / 2)]
  m = length(c)
  m < 3 && return s
  cuts = Int[1]
  for i in 2:(m - 1)
    ax, ay = c[i][1] - c[i - 1][1], c[i][2] - c[i - 1][2]
    bx, by = c[i + 1][1] - c[i][1], c[i + 1][2] - c[i][2]
    _is_sharp(ax, ay, bx, by) && push!(cuts, i)
  end
  push!(cuts, m)

  gap = hypot(c[end][1] - c[1][1], c[end][2] - c[1][2])
  pieces = Vector{Vector{NTuple{2,Float64}}}()
  if m > 4 && length(cuts) == 2 && gap < grid &&
     !_is_sharp(c[1][1] - c[m - 1][1], c[1][2] - c[m - 1][2], c[2][1] - c[1][1], c[2][2] - c[1][2])
    push!(pieces, _chaikin(c[1:(m - 1)]; closed=true))
  else
    for idx in 1:(length(cuts) - 1)
      push!(pieces, _chaikin(c[cuts[idx]:cuts[idx + 1]]; closed=false))
    end
  end

  ends = cumsum([_cum_lengths(q)[end] for q in pieces])
  ends[end] <= 0 && return s
  n_pts = length(s) - 1
  scaled = [0; [floor(Int, e / ends[end] * n_pts + 0.5) for e in ends]]
  counts = [max(scaled[i + 1] - scaled[i], 1) for i in 1:length(pieces)]
  while sum(counts) > n_pts && maximum(counts) > 1
    counts[argmax(counts)] -= 1
  end
  out = NTuple{2,Float64}[]
  for (i, (q, k)) in enumerate(zip(pieces, counts))
    rs = _resample(q, k)
    append!(out, i == 1 ? rs : rs[2:end])
  end
  out
end

"Decode a 0-based PenGPT token sequence into a list of smooth `(x, y)` polylines."
function decode_strokes(m::PenModel, tokens::AbstractVector{Int})::Vector{Vector{NTuple{2,Float64}}}
  raw_strokes = Vector{Vector{NTuple{2,Float64}}}()
  cur = NTuple{2,Float64}[]
  x, y = 0, 0
  down = false
  g = m.grid
  for tok in tokens
    if tok == DOWN
      down = true
      isempty(cur) || (push!(raw_strokes, cur); cur = NTuple{2,Float64}[])
      push!(cur, (x * g, y * g))
    elseif tok == UP
      if down && !isempty(cur)
        push!(raw_strokes, cur)
        cur = NTuple{2,Float64}[]
      end
      down = false
    elseif 0 <= tok < length(m.paths)
      sp = m.paths[tok + 1]
      if !isempty(sp)
        if down
          for (dx, dy) in sp
            push!(cur, ((x + dx) * g, (y + dy) * g))
          end
        end
        x += sp[end][1]
        y += sp[end][2]
      end
    end
  end
  down && !isempty(cur) && push!(raw_strokes, cur)

  # 3-point moving average on interior points + Chaikin curve smoothing
  out = Vector{Vector{NTuple{2,Float64}}}()
  for s in raw_strokes
    isempty(s) && continue
    if length(s) == 1
      # Keep single dot (like i-dot / full stop) as a tiny 2-point stroke
      push!(out, [s[1], (s[1][1] + 0.01 * max(g, 0.1), s[1][2])])
      continue
    end
    sm = copy(s)
    if length(s) >= 3
      for i in 2:(length(s) - 1)
        sm[i] = ((s[i - 1][1] + s[i][1] + s[i + 1][1]) / 3,
                 (s[i - 1][2] + s[i][2] + s[i + 1][2]) / 3)
      end
    end
    push!(out, _smooth_curve(sm, g))
  end
  out
end

"""
Lay out a list of word-stroke lists left-to-right, wrapping onto new lines when
`x + word_width > line_width`. Returns all positioned strokes in model units.
"""
function layout_words(words::Vector{Vector{Vector{NTuple{2,Float64}}}};
                      line_width::Float64=8.0, line_height::Float64=0.55, space::Float64=0.16)
  placed = Vector{Vector{NTuple{2,Float64}}}()
  x, y = 0.0, 0.0
  for w in words
    isempty(w) && continue
    xmin = minimum(p[1] for s in w for p in s)
    xmax = maximum(p[1] for s in w for p in s)
    ww = xmax - xmin
    if x > 0.0 && x + ww > line_width
      x = 0.0
      y += line_height
    end
    for s in w
      push!(placed, [(p[1] - xmin + x, p[2] + y) for p in s])
    end
    x += ww + space
  end
  placed
end

"""
Generate natural handwritten strokes for `text` using PenGPT, scaled to `height`
canvas units per line and positioned with top-left at `(x, y)`.
Supports explicit newlines (`\\n`) and optional word-wrapping at `max_width`.
Returns `(strokes, bounds, writer_name)`.
"""
function generate_handwriting(text::AbstractString, x::Real, y::Real;
                              model::Union{Nothing,PenModel}=nothing,
                              writer::AbstractString="",
                              height::Real=28.0,
                              max_width::Union{Nothing,Real}=nothing,
                              temperature::Real=0.0,
                              top_k::Union{Nothing,Int}=nothing,
                              seed::Integer=0)
  m = model === nothing ? load_pen() : model
  widx = _resolve_writer_idx(m, writer)
  wname = m.writers[widx]
  rng = MersenneTwister(Int(seed))
  h_scale = Float64(height) / 0.34   # typical PenGPT cap/x-height in model units ≈ 0.34
  line_w = max_width === nothing ? 1.0e9 : max(Float64(max_width) / h_scale, 0.5)
  line_h = 0.55

  all_model_strokes = Vector{Vector{NTuple{2,Float64}}}()
  y_cursor = 0.0
  raw_lines = split(String(text), '\n')
  for (li, line) in enumerate(raw_lines)
    words_txt = split(strip(line))
    if isempty(words_txt)
      y_cursor += line_h
      continue
    end
    words_strokes = Vector{Vector{Vector{NTuple{2,Float64}}}}()
    prior_txt = String[]
    prior_toks = Vector{Int}[]
    n_at_a_time = 2
    i = 1
    while i <= length(words_txt)
      chunk = String[String(w) for w in words_txt[i:min(i + n_at_a_time - 1, length(words_txt))]]
      if ncodeunits(join(vcat(prior_txt, chunk), " ")) > m.max_text_length
        empty!(prior_txt)
        empty!(prior_toks)
      end
      prompt = join(vcat(prior_txt, chunk), " ")
      toks = _word_tokens(m, prompt, widx; prefix=prior_toks, temperature=Float64(temperature), top_k=top_k, rng=rng)
      for extra_word in chunk[(length(toks) + 1):end]
        got = _word_tokens(m, extra_word, widx; temperature=Float64(temperature), top_k=top_k, rng=rng)
        push!(toks, isempty(got) ? Int[] : got[1])
      end
      expected_words = sum(w -> count(c -> c == '-' || c == '/', w) + 1, chunk)
      taken = toks[1:min(length(toks), expected_words)]
      for wt in taken
        push!(words_strokes, decode_strokes(m, wt))
      end
      if length(taken) == length(chunk) && all(!isempty, taken) && expected_words == length(chunk)
        prior_txt = [chunk[end]]
        prior_toks = [taken[end]]
      else
        empty!(prior_txt)
        empty!(prior_toks)
      end
      i += n_at_a_time
    end

    placed = layout_words(words_strokes; line_width=line_w, line_height=line_h, space=0.16)
    for s in placed
      push!(all_model_strokes, [(p[1], p[2] + y_cursor) for p in s])
    end
    if !isempty(placed)
      max_y = maximum(p[2] for s in placed for p in s)
      y_cursor += max(line_h, max_y + line_h * 0.65)
    else
      y_cursor += line_h
    end
  end

  isempty(all_model_strokes) && return (Vector{NTuple{2,Float64}}[], (Float64(x), Float64(y), Float64(x), Float64(y)), wname)
  min_x = minimum(p[1] for s in all_model_strokes for p in s)
  min_y = minimum(p[2] for s in all_model_strokes for p in s)
  ox, oy = Float64(x), Float64(y)
  scaled = [NTuple{2,Float64}[(ox + (p[1] - min_x) * h_scale, oy + (p[2] - min_y) * h_scale) for p in s] for s in all_model_strokes]
  bx1 = minimum(p[1] for s in scaled for p in s)
  by1 = minimum(p[2] for s in scaled for p in s)
  bx2 = maximum(p[1] for s in scaled for p in s)
  by2 = maximum(p[2] for s in scaled for p in s)
  (scaled, (bx1, by1, bx2, by2), wname)
end
