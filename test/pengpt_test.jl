# Unit tests for Ladder's pure-Julia PenGPT handwriting engine (`blocks/pengpt.jl`).
# Run with: `julia -O0 --project=. test/pengpt_test.jl`

@use Test: @test, @testset
@use "../blocks/pengpt" => PenGPT
@use "github.com/jkroso/JSON.jl" => JSON
@use Random: MersenneTwister

# --- Minimal pure-Julia .npy & uncompressed .zip (.npz) writer for deterministic offline tests ---

function write_npy_bytes(val)
  io = IOBuffer()
  write(io, UInt8[0x93, UInt8('N'), UInt8('U'), UInt8('M'), UInt8('P'), UInt8('Y'), 0x01, 0x00])
  if val isa AbstractString
    cs = collect(val)
    n = max(1, length(cs))
    hdr = "{'descr': '<U$n', 'fortran_order': False, 'shape': (), }"
    payload = IOBuffer()
    for ch in cs
      write(payload, htol(UInt32(ch)))
    end
    isempty(cs) && write(payload, UInt32(0))
  elseif val isa Vector{String}
    n = max(1, maximum(length, val; init=1))
    hdr = "{'descr': '<U$n', 'fortran_order': False, 'shape': ($(length(val)),), }"
    payload = IOBuffer()
    for s in val
      cs = collect(s)
      for j in 1:n
        write(payload, htol(j <= length(cs) ? UInt32(cs[j]) : UInt32(0)))
      end
    end
  else
    arr = val isa AbstractArray ? val : fill(val)
    T = eltype(arr)
    descr = T === Int8 ? "|i1" : T === UInt8 ? "|u1" : T === Int16 ? "<i2" :
            T === Int32 ? "<i4" : T === Float32 ? "<f4" : T === Float64 ? "<f8" :
            error("unsupported test dtype $T")
    sh = ndims(arr) == 0 ? "()" : ndims(arr) == 1 ? "($(length(arr)),)" :
         "(" * join(size(arr), ", ") * ")"
    hdr = "{'descr': '$descr', 'fortran_order': False, 'shape': $sh, }"
    payload = IOBuffer()
    if ndims(arr) <= 1
      for x in arr
        write(payload, htol(x))
      end
    else
      # C-order: iterate last dimension fastest
      for idx in CartesianIndices(Tuple(reverse(size(arr))))
        rev = Tuple(reverse(Tuple(idx)))
        write(payload, htol(arr[rev...]))
      end
    end
  end
  # Pad header to 64-byte alignment including 10-byte prefix and trailing '\n'
  pad = mod(-(10 + ncodeunits(hdr) + 1), 64)
  hdr_full = hdr * (" "^pad) * "\n"
  write(io, htol(UInt16(ncodeunits(hdr_full))))
  write(io, hdr_full)
  write(io, take!(payload))
  take!(io)
end

function _crc32(data::Vector{UInt8})
  c = 0xffffffff
  for b in data
    c = xor(c, UInt32(b))
    for _ in 1:8
      c = (c & 1) != 0 ? xor(c >> 1, 0xedb88320) : (c >> 1)
    end
  end
  xor(c, 0xffffffff)
end

function write_npz(path::AbstractString, dict::Dict{String,Any})
  open(path, "w") do io
    central = IOBuffer()
    count = 0
    for (k, v) in dict
      name = k * ".npy"
      data = write_npy_bytes(v)
      crc = _crc32(data)
      off = position(io)
      # Local file header
      write(io, htol(UInt32(0x04034b50)), htol(UInt16(20)), htol(UInt16(0)), htol(UInt16(0)),
            htol(UInt16(0)), htol(UInt16(0)), htol(crc), htol(UInt32(length(data))),
            htol(UInt32(length(data))), htol(UInt16(ncodeunits(name))), htol(UInt16(0)))
      write(io, name)
      write(io, data)
      # Central directory header
      write(central, htol(UInt32(0x02014b50)), htol(UInt16(20)), htol(UInt16(20)), htol(UInt16(0)),
            htol(UInt16(0)), htol(UInt16(0)), htol(UInt16(0)), htol(crc), htol(UInt32(length(data))),
            htol(UInt32(length(data))), htol(UInt16(ncodeunits(name))), htol(UInt16(0)),
            htol(UInt16(0)), htol(UInt16(0)), htol(UInt16(0)), htol(UInt32(0)), htol(UInt32(off)))
      write(central, name)
      count += 1
    end
    cdir = take!(central)
    coff = position(io)
    write(io, cdir)
    # End of central directory
    write(io, htol(UInt32(0x06054b50)), htol(UInt16(0)), htol(UInt16(0)),
          htol(UInt16(count)), htol(UInt16(count)), htol(UInt32(length(cdir))),
          htol(UInt32(coff)), htol(UInt16(0)))
  end
  path
end

function make_synthetic_pengpt(path::AbstractString)
  rng = MersenneTwister(42)
  C = 16
  H = 2
  hd = C ÷ H
  bands = 2
  n_merges = 2
  n_base = 10
  n = n_base + n_merges
  vocab = n + 4    # PAD, END, WORD, BOS
  merges = Int16[0 0 10; 2 2 11]  # token 10 = right twice, token 11 = down twice
  meta = Dict(
    "format" => 1,
    "vector" => 0,
    "vectors" => "",
    "n_layer" => 1,
    "n_head" => H,
    "bands" => bands,
    "block_size" => 32,
    "pen_rotary" => false,
    "grid" => 0.05,
    "max_text_length" => 32,
    "text_end" => true,
    "max_seq_length" => 24,
    "step" => 1,
    "label_drop" => 0.0,
    "hint" => 0.0,
  )
  q2(r, c) = begin
    w = randn(rng, Float32, r, c) .* 0.1f0
    sc = reshape(max.(vec(maximum(abs.(w); dims=2)), 1f-6) ./ 127.0f0, r, 1)
    (round.(Int8, clamp.(w ./ sc, -127, 127)), Float32.(sc))
  end
  d = Dict{String,Any}(
    "meta" => JSON.json(meta),
    "merges" => merges,
    "writers" => String["", "sam", "alice"],
    "resid_scale" => Float32[1.0],
    "x0_scale" => Float32[0.1],
  )
  add_q!(name, r, c) = ((q, s) = q2(r, c); d[name] = q; d[name * ".scale"] = s)
  add_q!("tok_emb.weight", vocab, C)
  add_q!("writer_emb.weight", 3, C)
  add_q!("ctx_emb.weight", 260, C)
  add_q!("ctx_pos_emb.weight", 40, C)
  add_q!("pen_pos_proj.weight", C, 4 * bands)
  # Bias head so it produces DOWN, moves, then END cleanly
  head_w = zeros(Float32, vocab, C)
  head_w[PenGPT.DOWN + 1, 1] = 2.0f0
  head_w[1, 2] = 2.0f0
  head_w[n + 2, 3] = 2.0f0
  d["head.weight"] = head_w
  pfx = "blocks.0."
  add_q!(pfx * "attn.q.weight", C, C)
  add_q!(pfx * "attn.kv.weight", 2C, C)
  add_q!(pfx * "attn.proj.weight", C, C)
  d[pfx * "attn.q_norm.weight"] = ones(Float32, hd)
  d[pfx * "attn.k_norm.weight"] = ones(Float32, hd)
  add_q!(pfx * "cross_attn.q.weight", C, C)
  add_q!(pfx * "cross_attn.kv.weight", 2C, C)
  add_q!(pfx * "cross_attn.proj.weight", C, C)
  d[pfx * "cross_attn.q_norm.weight"] = ones(Float32, hd)
  d[pfx * "cross_attn.k_norm.weight"] = ones(Float32, hd)
  add_q!(pfx * "fc.weight", 4C, C)
  add_q!(pfx * "fc_out.weight", C, 4C)
  write_npz(path, d)
end

@testset "Pure-Julia .npy and .npz reader" begin
  a = Float32[1 2 3; 4 5 6]
  @test PenGPT.read_npy(write_npy_bytes(a)) == a
  b = Int16[0 1 10; 2 3 11]
  @test PenGPT.read_npy(write_npy_bytes(b)) == b
  @test PenGPT.read_npy(write_npy_bytes("hello world")) == "hello world"
  @test PenGPT.read_npy(write_npy_bytes(["", "sam", "alice"])) == ["", "sam", "alice"]
end

@testset "Synthetic PenGPT model loading, decoding & generation" begin
  dir = mktempdir()
  npz = make_synthetic_pengpt(joinpath(dir, "tiny_hand.npz"))
  m = PenGPT.load_pen(npz; download=false)
  @test m.n_layer == 1 && m.n_head == 2 && m.C == 16 && m.hd == 8
  @test PenGPT.writers_list(m) == ["sam", "alice"]
  @test PenGPT.writers_list(m; filter="AL") == ["alice"]

  # Grid-walk + Chaikin curve decoding: pen down -> right, right (merged token 10), down, down (merged token 11) -> pen up
  toks = Int[PenGPT.DOWN, 10, 11, 0, 0, PenGPT.UP, 0, PenGPT.DOWN, 2, 2, PenGPT.UP]
  st = PenGPT.decode_strokes(m, toks)
  @test length(st) == 2
  @test length(st[1]) >= 4
  @test all(p -> isfinite(p[1]) && isfinite(p[2]), st[1])

  # Full forward-pass execution on synthetic model
  strokes, bounds, wname = PenGPT.generate_handwriting("hi", 100.0, 50.0; model=m, writer="sam", height=28.0, temperature=0.8, seed=1)
  @test wname == "sam"
  @test length(bounds) == 4 && all(isfinite, bounds)
end
