# The objects that a PDF file is made of: read, changed and written again.
#
# A PDF file is a list of numbered objects, and a table that says where each
# starts. An object is a number, a name, some text, a list, a dictionary or a
# stream of bytes, and it can point to another by its number.
#
# This reads the clean copy of a file that PDFium writes (see `clean_copy` in
# pdfium.jl), where each object is on its own and nothing is locked. An object
# is read the first time that it's asked for. `write_file` writes only the
# objects that something still points to, so what was taken off a page is gone
# from the file too. It can lock the file with a password.

@use SHA: sha256, sha384, sha512
@use Random: RandomDevice
@use Zlib_jll
@use OpenSSL_jll

"A name, which a PDF file writes with a / before it"
struct Name
  text::String
end
"A pointer to the object with this number"
struct Ref_
  n::Int
end
"Some text or bytes, as the file holds it"
struct Text
  bytes::Vector{UInt8}
end
const Dict_ = Dict{String,Any}
"Bytes with a dictionary that says what they are"
mutable struct Stream
  about::Dict_
  bytes::AbstractVector{UInt8}
end
Base.:(==)(a::Text, b::Text) = a.bytes == b.bytes

"The objects of a file. `places` says where in `bytes` each starts, for those that weren't read yet."
mutable struct File
  bytes::Vector{UInt8}
  places::Dict{Int,Int}
  objects::Dict{Int,Any}
  root::Int
  info::Any
  next::Int
end

"A new file with no pages"
File() = begin
  file = File(UInt8[], Dict(), Dict(), 1, nothing, 3)
  file.objects[1] = Dict_("Type" => Name("Catalog"), "Pages" => Ref_(2))
  file.objects[2] = Dict_("Type" => Name("Pages"), "Kids" => Any[], "Count" => 0)
  file
end

# --- reading ---------------------------------------------------------------------------

const SPACE = UInt8[0x00, 0x09, 0x0a, 0x0c, 0x0d, 0x20]
isspace_(b) = b == 0x20 || b == 0x0a || b == 0x0d || b == 0x09 || b == 0x0c || b == 0x00
isend(b) = isspace_(b) || b in (UInt8('('), UInt8(')'), UInt8('<'), UInt8('>'), UInt8('['), UInt8(']'), UInt8('{'), UInt8('}'), UInt8('/'), UInt8('%'))

mutable struct Reader
  bytes::Vector{UInt8}
  at::Int
end
peek_(r::Reader) = r.at <= length(r.bytes) ? r.bytes[r.at] : 0x00

"Go past spaces and comments"
skip!(r::Reader) = begin
  while r.at <= length(r.bytes)
    b = r.bytes[r.at]
    if isspace_(b)
      r.at += 1
    elseif b == UInt8('%')
      while r.at <= length(r.bytes) && !(r.bytes[r.at] in (0x0a, 0x0d)); r.at += 1; end
    else
      break
    end
  end
end

"The letters up to the next space or mark"
word!(r::Reader) = begin
  from = r.at
  while r.at <= length(r.bytes) && !isend(r.bytes[r.at]); r.at += 1; end
  String(r.bytes[from:r.at-1])
end

hex(b::UInt8) = UInt8('0') <= b <= UInt8('9') ? b - UInt8('0') : UInt8('a') <= b <= UInt8('f') ? b - UInt8('a') + 0x0a :
                UInt8('A') <= b <= UInt8('F') ? b - UInt8('A') + 0x0a : 0xff

read_name!(r::Reader) = begin
  r.at += 1
  raw = codeunits(word!(r))
  UInt8('#') in raw || return Name(String(copy(raw)))
  out = UInt8[]
  i = 1
  while i <= length(raw)
    if raw[i] == UInt8('#') && i + 2 <= length(raw) && hex(raw[i+1]) != 0xff && hex(raw[i+2]) != 0xff
      push!(out, hex(raw[i+1]) << 4 | hex(raw[i+2])); i += 3
    else
      push!(out, raw[i]); i += 1
    end
  end
  Name(String(out))
end

read_text!(r::Reader) = begin
  r.at += 1
  out, deep = UInt8[], 1
  while r.at <= length(r.bytes)
    b = r.bytes[r.at]; r.at += 1
    if b == UInt8('\\')
      c = peek_(r); r.at += 1
      if c == UInt8('n') push!(out, 0x0a)
      elseif c == UInt8('r') push!(out, 0x0d)
      elseif c == UInt8('t') push!(out, 0x09)
      elseif c == UInt8('b') push!(out, 0x08)
      elseif c == UInt8('f') push!(out, 0x0c)
      elseif UInt8('0') <= c <= UInt8('7')
        v = Int(c - UInt8('0'))
        for _ in 1:2
          d = peek_(r)
          UInt8('0') <= d <= UInt8('7') || break
          v = 8v + (d - UInt8('0')); r.at += 1
        end
        push!(out, v % UInt8)
      elseif c == 0x0d
        peek_(r) == 0x0a && (r.at += 1)
      elseif c != 0x0a
        push!(out, c)
      end
    elseif b == UInt8('(')
      deep += 1; push!(out, b)
    elseif b == UInt8(')')
      deep -= 1
      deep == 0 && break
      push!(out, b)
    else
      push!(out, b)
    end
  end
  Text(out)
end

read_hex!(r::Reader) = begin
  r.at += 1
  out, half, odd = UInt8[], 0x00, false
  while r.at <= length(r.bytes)
    b = r.bytes[r.at]; r.at += 1
    b == UInt8('>') && break
    v = hex(b)
    v == 0xff && continue
    odd ? push!(out, half << 4 | v) : (half = v)
    odd = !odd
  end
  odd && push!(out, half << 4)
  Text(out)
end

read_number!(r::Reader) = begin
  w = word!(r)
  n = tryparse(Int, w)
  n === nothing || return n
  x = tryparse(Float64, w)
  x === nothing ? (w == "true" ? true : w == "false" ? false : nothing) : x
end

"Two numbers and an R point to an object. This looks past a number for them."
read_ref!(r::Reader, n::Int) = begin
  n > 0 || return n
  from = r.at
  skip!(r)
  b = peek_(r)
  if UInt8('0') <= b <= UInt8('9')
    word!(r)
    skip!(r)
    if peek_(r) == UInt8('R') && (r.at == length(r.bytes) || isend(r.bytes[r.at+1]))
      r.at += 1
      return Ref_(n)
    end
  end
  r.at = from
  n
end

"Read the value that starts here"
read_value!(r::Reader) = begin
  skip!(r)
  b = peek_(r)
  if b == UInt8('/')
    read_name!(r)
  elseif b == UInt8('(')
    read_text!(r)
  elseif b == UInt8('[')
    r.at += 1
    out = Any[]
    while true
      skip!(r)
      r.at > length(r.bytes) && break
      peek_(r) == UInt8(']') && (r.at += 1; break)
      from = r.at
      push!(out, read_value!(r))
      r.at == from && (r.at += 1)
    end
    out
  elseif b == UInt8('<')
    r.at < length(r.bytes) && r.bytes[r.at+1] == UInt8('<') || return read_hex!(r)
    r.at += 2
    out = Dict_()
    while true
      skip!(r)
      r.at > length(r.bytes) && break
      if peek_(r) == UInt8('>')
        r.at += 2
        break
      end
      peek_(r) == UInt8('/') || (word!(r); r.at += 1; continue)
      key = read_name!(r).text
      value = read_value!(r)
      value === nothing || (out[key] = value)
    end
    out
  else
    v = read_number!(r)
    v isa Int ? read_ref!(r, v) : v
  end
end

"The object with number `n`, and nothing when the file has none"
object(file::File, n::Int) = begin
  haskey(file.objects, n) && return file.objects[n]
  at = get(file.places, n, 0)
  at == 0 && return nothing
  r = Reader(file.bytes, at)
  skip!(r); word!(r); skip!(r); word!(r); skip!(r)        # its number, 0 and obj
  word!(r)
  value = read_value!(r)
  if value isa Dict_
    skip!(r)
    if r.at + 5 <= length(r.bytes) && @view(r.bytes[r.at:r.at+5]) == b"stream"
      r.at += 6
      peek_(r) == 0x0d && (r.at += 1)
      peek_(r) == 0x0a && (r.at += 1)
      long = follow(file, get(value, "Length", 0))
      long = long isa Int ? clamp(long, 0, length(r.bytes) - r.at + 1) : 0
      value = Stream(value, @view r.bytes[r.at:r.at+long-1])
    end
  end
  file.objects[n] = value
end

"What a pointer points to. Anything else is itself."
follow(file::File, x) = (for _ in 1:32; x isa Ref_ || return x; x = object(file, x.n); end; nothing)
"What the dictionary `d` has under `key`, without the pointers on the way"
look(file::File, d, key::String) = (d = follow(file, d); d isa Stream && (d = d.about); d isa Dict_ ? follow(file, get(d, key, nothing)) : nothing)
look(file::File, d, key::String, more::String...) = look(file, look(file, d, key), more...)

"Read the clean copy of a file that PDFium wrote"
read_file(bytes::Vector{UInt8}) = begin
  file = File(bytes, Dict(), Dict(), 0, nothing, 1)
  tail = findlast(codeunits("startxref"), bytes)
  tail === nothing && error("This PDF file has no table of its objects")
  r = Reader(bytes, last(tail) + 1)
  skip!(r)
  at = read_number!(r)
  seen = Set{Int}()
  while at isa Int && 0 <= at < length(bytes) && !(at in seen)
    push!(seen, at)
    r.at = at + 1
    skip!(r)
    word!(r) == "xref" || error("Ladder can't read the table of this PDF file")
    while true
      skip!(r)
      UInt8('0') <= peek_(r) <= UInt8('9') || break
      from = read_number!(r); skip!(r)
      many = read_number!(r); skip!(r)
      for n in from:from+many-1
        place = read_number!(r); skip!(r); word!(r); skip!(r)
        kind = word!(r); skip!(r)
        kind == "n" && place isa Int && place > 0 && !haskey(file.places, n) && (file.places[n] = place + 1)
      end
    end
    word!(r)            # trailer
    about = read_value!(r)
    about isa Dict_ || break
    file.root == 0 && get(about, "Root", nothing) isa Ref_ && (file.root = about["Root"].n)
    file.info === nothing && (file.info = get(about, "Info", nothing))
    at = get(about, "Prev", nothing)
  end
  file.root == 0 && error("This PDF file says nothing of its pages")
  file.next = maximum(keys(file.places); init=0) + 1
  file
end

"Put a new object in the file, and give a pointer to it"
add!(file::File, value) = (n = file.next; file.next += 1; file.objects[n] = value; Ref_(n))
root(file::File)::Dict_ = object(file, file.root)

# --- text ------------------------------------------------------------------------------

# What the letters 0x80 to 0x9f and 0x18 to 0x1f of the two usual alphabets stand for
const WINDOWS_MARKS = Dict(zip(collect("€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ"),
  UInt8[0x80, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x8b, 0x8c, 0x8e, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9e, 0x9f]))
const DOC_MARKS = Dict(zip(UInt8[0x18:0x1f; 0x80:0x9e; 0xa0], collect("˘ˇˆ˙˝˛˚˜•†‡…—–ƒ⁄‹›−‰„“”‘’‚™ﬁﬂŁŒŠŸŽıłœšž€")))

"The words that `t` holds"
words(t::Text) = begin
  b = t.bytes
  if length(b) >= 2 && b[1] == 0xfe && b[2] == 0xff
    units = [UInt16(b[i]) << 8 | b[i+1] for i in 3:2:length(b)-1]
    return transcode(String, units)
  elseif length(b) >= 3 && b[1] == 0xef && b[2] == 0xbb && b[3] == 0xbf
    return String(b[4:end])
  end
  String([get(DOC_MARKS, c, Char(c)) for c in b])
end
words(n::Name) = n.text
words(x) = ""

"`s` as text for a PDF file"
text(s::AbstractString) = begin
  all(c -> ' ' <= c <= '~' || c in "\n\r\t", s) && return Text(Vector{UInt8}(codeunits(String(s))))
  out = UInt8[0xfe, 0xff]
  foreach(u -> push!(out, u >> 8 % UInt8, u % UInt8), transcode(UInt16, String(s)))
  Text(out)
end

"The letters of `s` in the alphabet of the fonts that every PDF reader has, or nothing when it lacks one of them"
plain(s::AbstractString) = begin
  out = UInt8[]
  for c in s
    u = UInt32(c)
    b = 0x20 <= u <= 0x7e || 0xa0 <= u <= 0xff ? UInt8(u) : get(WINDOWS_MARKS, c, nothing)
    b === nothing && return nothing
    push!(out, b)
  end
  out
end

# --- squeezing ---------------------------------------------------------------------------

const libz = Zlib_jll.libz

"`bytes` squeezed, as the files write it"
squeeze(bytes::Vector{UInt8}) = begin
  room = ccall((:compressBound, libz), Culong, (Culong,), length(bytes))
  out = Vector{UInt8}(undef, room)
  n = Ref(Culong(room))
  ok = @ccall gc_safe=true libz.compress2(out::Ptr{UInt8}, n::Ref{Culong}, bytes::Ptr{UInt8}, length(bytes)::Culong, 6::Cint)::Cint
  ok == 0 || error("zlib couldn't squeeze $(length(bytes)) bytes")
  resize!(out, n[])
end

"A stream of `bytes`, squeezed"
stream(bytes::Vector{UInt8}, about::Dict_=Dict_()) = begin
  small = squeeze(bytes)
  about["Filter"] = Name("FlateDecode")
  about["Length"] = length(small)
  Stream(about, small)
end
stream(steps::AbstractString, about::Dict_=Dict_()) = stream(Vector{UInt8}(codeunits(String(steps))), about)

# --- writing ----------------------------------------------------------------------------

"A number as a PDF file writes one: no exponent, and no more digits than a page needs"
number(x::Integer) = string(x)
number(x::Real) = begin
  isfinite(x) || return "0"
  r = round(Float64(x); digits=5)
  isinteger(r) && abs(r) < 1e15 && return string(Int(r))
  s = string(r)
  occursin('e', s) || return s
  # Only a very small or a very big number is written with an e
  whole, part = fldmod(round(BigInt, abs(big(r)) * 100000), 100000)
  (r < 0 ? "-" : "") * string(whole) * "." * lpad(string(part), 5, '0')
end

"What locks each object: the file's key"
struct Lock
  key::Vector{UInt8}
end

write_value(io::IO, x::Union{Ref_}, lock) = print(io, x.n, " 0 R")
write_value(io::IO, x::Bool, lock) = print(io, x)
write_value(io::IO, x::Real, lock) = print(io, number(x))
write_value(io::IO, ::Nothing, lock) = print(io, "null")
write_value(io::IO, x::Name, lock) = begin
  print(io, '/')
  for b in codeunits(x.text)
    b > 0x20 && b < 0x7f && !isend(b) && b != UInt8('#') ? write(io, b) : print(io, '#', uppercase(string(b; base=16, pad=2)))
  end
end
write_value(io::IO, x::Text, lock) = begin
  bytes = lock === nothing ? x.bytes : shut(lock, x.bytes)
  if lock === nothing && all(b -> 0x20 <= b < 0x7f || b == 0x0a, bytes)
    print(io, '(')
    for b in bytes
      b in (UInt8('('), UInt8(')'), UInt8('\\')) && print(io, '\\')
      write(io, b)
    end
    print(io, ')')
  else
    print(io, '<', bytes2hex(bytes), '>')
  end
end
write_value(io::IO, x::AbstractVector, lock) = begin
  print(io, '[')
  for (i, v) in enumerate(x)
    i > 1 && print(io, ' ')
    write_value(io, v, lock)
  end
  print(io, ']')
end
write_value(io::IO, x::AbstractDict, lock) = begin
  print(io, "<<")
  for key in sort!(collect(keys(x)))
    write_value(io, Name(key), lock)
    print(io, ' ')
    write_value(io, x[key], lock)
  end
  print(io, ">>")
end
write_value(io::IO, x::Stream, lock) = begin
  bytes = lock === nothing ? x.bytes : shut(lock, Vector{UInt8}(x.bytes))
  about = copy(x.about)
  about["Length"] = length(bytes)
  write_value(io, about, lock)
  print(io, "\nstream\n")
  write(io, bytes)
  print(io, "\nendstream")
end

"Call `f` with each pointer inside `x`"
pointers(f, x::Ref_) = f(x)
pointers(f, x::AbstractVector) = foreach(v -> pointers(f, v), x)
pointers(f, x::AbstractDict) = foreach(v -> pointers(f, v), values(x))
pointers(f, x::Stream) = pointers(f, x.about)
pointers(f, x) = nothing

"The numbers of the objects that something in the file still points to, in order"
used(file::File) = begin
  seen = Set{Int}((file.root,))
  todo = Int[file.root]
  see(r) = r.n in seen || (push!(seen, r.n); push!(todo, r.n))
  pointers(see, file.info)
  while !isempty(todo)
    pointers(see, object(file, pop!(todo)))
  end
  sort!(collect(seen))
end

"""
The bytes of a PDF file of the objects that are still used. With a `password`,
a person needs it to open the file. `owner` is the password that also lets
them change it, and is the same one when it isn't given.
"""
write_file(file::File; password::AbstractString="", owner::AbstractString="") = begin
  io = IOBuffer()
  write(io, "%PDF-1.7\n%\xe2\xe3\xcf\xd3\n")
  numbers = used(file)
  new = Dict(n => i for (i, n) in enumerate(numbers))
  locks = !isempty(password) || !isempty(owner)
  lock, about = locks ? make_lock(password, isempty(owner) ? password : owner) : (nothing, nothing)
  places = Int[]
  for n in numbers
    push!(places, position(io))
    print(io, new[n], " 0 obj\n")
    write_value(io, renumber(object(file, n), new), lock)
    print(io, "\nendobj\n")
  end
  trailer = Dict_("Root" => Ref_(new[file.root]), "ID" => (id = Text(rand(RandomDevice(), UInt8, 16)); Any[id, id]))
  if file.info isa Ref_ && haskey(new, file.info.n)
    trailer["Info"] = Ref_(new[file.info.n])
  end
  if about !== nothing
    push!(places, position(io))
    print(io, length(places), " 0 obj\n")
    write_value(io, about, nothing)          # what says how it's locked isn't locked
    print(io, "\nendobj\n")
    trailer["Encrypt"] = Ref_(length(places))
  end
  trailer["Size"] = length(places) + 1
  table = position(io)
  print(io, "xref\n0 ", length(places) + 1, "\n0000000000 65535 f \n")
  foreach(p -> print(io, lpad(p, 10, '0'), " 00000 n \n"), places)
  print(io, "trailer\n")
  write_value(io, trailer, nothing)
  print(io, "\nstartxref\n", table, "\n%%EOF\n")
  take!(io)
end

renumber(x::Ref_, new) = haskey(new, x.n) ? Ref_(new[x.n]) : nothing
renumber(x::AbstractVector, new) = x isa AbstractVector{UInt8} ? x : Any[renumber(v, new) for v in x]
renumber(x::AbstractDict, new) = Dict_(k => renumber(v, new) for (k, v) in x)
renumber(x::Stream, new) = Stream(renumber(x.about, new), x.bytes)
renumber(x, new) = x

"Write `bytes` at `path` in one step, so that a reader never meets half a file"
put(path::AbstractString, bytes::Vector{UInt8}) = begin
  path = abspath(path)
  mkpath(dirname(path))
  part = joinpath(dirname(path), ".$(basename(path)).tmp.$(getpid()).$(string(rand(RandomDevice(), UInt64); base=16))")
  try
    write(part, bytes)
    mv(part, path; force=true)
  catch
    rm(part; force=true)
    rethrow()
  end
  path
end

# --- locking -----------------------------------------------------------------------------
#
# The newest way of the PDF standard, which every reader since 2010 or so
# knows: AES with a key of 256 bits (revision 6 of the standard's own lock).

const CRYPTO = OpenSSL_jll.libcrypto

"`bytes` locked by AES in chains, with the key `key` that starts from `start`. Without `fill`, they must already be whole blocks of 16."
aes(key::Vector{UInt8}, start::Vector{UInt8}, bytes::Vector{UInt8}; fill::Bool) = begin
  way = length(key) == 32 ? ccall((:EVP_aes_256_cbc, CRYPTO), Ptr{Cvoid}, ()) : ccall((:EVP_aes_128_cbc, CRYPTO), Ptr{Cvoid}, ())
  state = ccall((:EVP_CIPHER_CTX_new, CRYPTO), Ptr{Cvoid}, ())
  try
    out = Vector{UInt8}(undef, length(bytes) + 32)
    n, last = Ref(Cint(0)), Ref(Cint(0))
    ok = ccall((:EVP_EncryptInit_ex, CRYPTO), Cint, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt8}, Ptr{UInt8}), state, way, C_NULL, key, start)
    ok == 1 && ccall((:EVP_CIPHER_CTX_set_padding, CRYPTO), Cint, (Ptr{Cvoid}, Cint), state, fill)
    ok == 1 && (ok = ccall((:EVP_EncryptUpdate, CRYPTO), Cint, (Ptr{Cvoid}, Ptr{UInt8}, Ref{Cint}, Ptr{UInt8}, Cint), state, out, n, bytes, length(bytes)))
    ok == 1 && (ok = GC.@preserve out ccall((:EVP_EncryptFinal_ex, CRYPTO), Cint, (Ptr{Cvoid}, Ptr{UInt8}, Ref{Cint}), state, pointer(out) + n[], last))
    ok == 1 || error("Ladder couldn't lock the PDF file")
    resize!(out, n[] + last[])
  finally
    ccall((:EVP_CIPHER_CTX_free, CRYPTO), Cvoid, (Ptr{Cvoid},), state)
  end
end

"Lock some bytes of the file. Each has a start of its own, which goes before it."
shut(lock::Lock, bytes::Vector{UInt8}) = (start = rand(RandomDevice(), UInt8, 16); [start; aes(lock.key, start, bytes; fill=true)])

"The standard's own way to turn a password into a key, slow on purpose (algorithm 2.B)"
harden(password::Vector{UInt8}, salt::Vector{UInt8}, more::Vector{UInt8}=UInt8[]) = begin
  k = sha256([password; salt; more])
  i = 0
  while true
    e = aes(k[1:16], k[17:32], repeat([password; k; more], 64); fill=false)
    # The first 16 bytes as one number, and what 3 leaves of it
    k = (sha256, sha384, sha512)[sum(Int, @view e[1:16]) % 3 + 1](e)
    i += 1
    i >= 64 && e[end] <= i - 32 && return k[1:32]
  end
end

"The key that locks a file with these passwords, and the dictionary that lets a reader with one of them find it"
make_lock(password::AbstractString, owner::AbstractString) = begin
  random(n) = rand(RandomDevice(), UInt8, n)
  clip(s) = (b = Vector{UInt8}(codeunits(String(s))); b[1:min(end, 127)])
  user, boss, key, none = clip(password), clip(owner), random(32), zeros(UInt8, 16)
  us, uk, os, ok = random(8), random(8), random(8), random(8)
  u = [harden(user, us); us; uk]
  ue = aes(harden(user, uk), none, key; fill=false)
  o = [harden(boss, os, u); os; ok]
  oe = aes(harden(boss, ok, u), none, key; fill=false)
  allowed = Int32(-4)        # a person who can open it can do anything with it
  sign = [reinterpret(UInt8, [htol(allowed)]); 0xff; 0xff; 0xff; 0xff; UInt8('T'); UInt8('a'); UInt8('d'); UInt8('b'); random(4)]
  # One block on its own: the chain starts from nothing
  perms = aes(key, none, Vector{UInt8}(sign); fill=false)
  way = Dict_("AuthEvent" => Name("DocOpen"), "CFM" => Name("AESV3"), "Length" => 32)
  Lock(key), Dict_("Filter" => Name("Standard"), "V" => 5, "R" => 6, "Length" => 256, "P" => Int(allowed),
                   "U" => Text(u), "UE" => Text(ue), "O" => Text(o), "OE" => Text(oe), "Perms" => Text(perms),
                   "CF" => Dict_("StdCF" => way), "StmF" => Name("StdCF"), "StrF" => Name("StdCF"), "EncryptMetadata" => true)
end
