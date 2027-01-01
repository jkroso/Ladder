# The words in a picture, as Windows finds them: Windows.Media.Ocr, which each
# Windows 10 and 11 has for the languages of its person

@use "./com"...

const ENGINES = guid("5bffa85a-3384-3540-9940-699120d428a8")   # what makes an engine
const BITMAPS = guid("df0385db-672f-4a9d-806e-c2442f343e86")   # what makes a picture of bytes
const BUFFERS = guid("320b7e22-3cb0-4cdf-8663-1d28910065eb")   # what makes a buffer of bytes
const WAITING = guid("00000036-0000-0000-c000-000000000046")   # work that isn't done yet
const GREY = Int32(62)                                         # a picture with a byte for each pixel

const can, side = Ref{Union{Nothing,Bool}}(nothing), Ref(0)
__init__() = (can[] = nothing; side[] = 0; nothing)

"Call `f` with a list for the objects that it gets, and give each back to Windows at the end"
holding(f) = (held = Ptr{Cvoid}[]; try f(held) finally foreach(release!, reverse!(held)) end)
"The object that the call `f` gives, which goes in the list `held`"
object(f, held) = begin
  out = Ref{Ptr{Cvoid}}(C_NULL)
  check(f(out), "Windows.Media.Ocr")
  out[] == C_NULL || push!(held, out[])
  out[]
end
makes(held, name, iid) = (o = factory(name, iid); o == C_NULL || push!(held, o); o)

"What finds words in the person's languages, or in the first language that this Windows can read. It's C_NULL when there's none."
engine(held) = begin
  engines = makes(held, "Windows.Media.Ocr.OcrEngine", ENGINES)
  engines == C_NULL && return C_NULL
  own = object(out -> (@com engines[10](out::Ref{Ptr{Cvoid}})), held)
  own == C_NULL || return own
  languages = object(out -> (@com engines[7](out::Ref{Ptr{Cvoid}})), held)
  isempty(items(held, languages)) && return C_NULL
  object(out -> (@com engines[9](first(items(held, languages))::Ptr{Cvoid}, out::Ref{Ptr{Cvoid}})), held)
end

"The objects in a list of the Windows Runtime"
items(held, list) = begin
  n = Ref{UInt32}(0)
  check(@com list[7](n::Ref{UInt32}))
  [object(out -> (@com list[6](i::UInt32, out::Ref{Ptr{Cvoid}})), held) for i in 0:Int(n[])-1]
end

"True when this Windows can find words in a picture"
able() = begin
  can[] === nothing && (can[] = try holding(held -> engine(held) != C_NULL) catch; false end)
  can[]
end

"The most pixels that a side of a picture can have"
most() = begin
  side[] == 0 || return side[]
  n = Ref{UInt32}(0)
  holding() do held
    engines = makes(held, "Windows.Media.Ocr.OcrEngine", ENGINES)
    engines == C_NULL || @com engines[6](n::Ref{UInt32})
  end
  side[] = n[] == 0 ? 2600 : Int(n[])
end

text_at(o, place) = begin
  h = Ref{Ptr{Cvoid}}(C_NULL)
  ok(@com o[place](h::Ref{Ptr{Cvoid}})) || return ""
  s = string_of(h[])
  free_hstring(h[])
  s
end

"The words of a grey picture, a list for each line: `(text, left, top, wide, tall)`, in pixels"
lines(grey::Vector{UInt8}, wide, tall) = holding() do held
  out = Vector{Tuple{String,Float64,Float64,Float64,Float64}}[]
  reader = engine(held)
  reader == C_NULL && return out
  buffers = makes(held, "Windows.Security.Cryptography.CryptographicBuffer", BUFFERS)
  bitmaps = makes(held, "Windows.Graphics.Imaging.SoftwareBitmap", BITMAPS)
  bytes = object(o -> (@com buffers[9](length(grey)::UInt32, grey::Ptr{UInt8}, o::Ref{Ptr{Cvoid}})), held)
  picture = object(o -> (@com bitmaps[9](bytes::Ptr{Cvoid}, GREY::Int32, wide::Int32, tall::Int32, o::Ref{Ptr{Cvoid}})), held)
  work = object(o -> (@com reader[6](picture::Ptr{Cvoid}, o::Ref{Ptr{Cvoid}})), held)
  state = query(work, WAITING)
  push!(held, state)
  now = Ref{Int32}(0)
  # Julia's own sleep needs the window's thread, which can wait for a key
  while ok(@com state[7](now::Ref{Int32})) && now[] == 0; @ccall gc_safe=true "kernel32".Sleep(3::UInt32)::Cvoid end
  now[] == 1 || error("Windows couldn't look for words in the picture")
  result = object(o -> (@com work[8](o::Ref{Ptr{Cvoid}})), held)
  for line in items(held, object(o -> (@com result[6](o::Ref{Ptr{Cvoid}})), held))
    words = map(items(held, object(o -> (@com line[6](o::Ref{Ptr{Cvoid}})), held))) do word
      r = Ref{NTuple{4,Float32}}((0, 0, 0, 0))
      check(@com word[6](r::Ref{NTuple{4,Float32}}))
      (text_at(word, 7), Float64.(r[])...)
    end
    isempty(words) || push!(out, words)
  end
  out
end
