# The dictionaries of Linux, for dictionary.jl. Most desktops have Enchant, which
# asks the dictionaries that the person installed and keeps the words that they
# teach it for every program that uses it. Without Enchant, this reads
# Hunspell's dictionaries itself, and keeps the person's words in the file that
# the `hunspell` program keeps them in.

@use "./spell_words" words same_script languages plain_apostrophes Dictionary marks suggestions teach! unteach!
using Libdl

"A dictionary that Enchant found, for the language `tag`"
struct Enchant <: Dictionary
  tag::String
  lib::Ptr{Cvoid}
  dict::Ptr{Cvoid}
  known::Dict{String,Bool}   # whether it has each word, so that it's asked once
end

"A dictionary of Hunspell's, for the language `tag`, whose file is in the encoding `encoding`. `own` is the file of the person's words."
struct Hunspell <: Dictionary
  tag::String
  lib::Ptr{Cvoid}
  handle::Ptr{Cvoid}
  encoding::String
  own::String
  known::Dict{String,Bool}
end

fn(lib, name) = Libdl.dlsym(lib, name)
text_at(p::Ptr{UInt8}) = p == C_NULL ? "" : unsafe_string(p)

"The languages that the person reads, the likeliest first, like en_AU"
wanted() = begin
  for name in ("LC_ALL", "LC_MESSAGES", "LANG")
    tag = first(split(get(ENV, name, ""), r"[.@]"))
    isempty(tag) || return tag in ("C", "POSIX") ? String[] : [String(tag)]
  end
  String[]
end

"The first library of `names` that this computer has, or C_NULL"
library(names...) = begin
  for name in names
    lib = Libdl.dlopen(name; throw_error=false)
    lib === nothing || return lib
  end
  C_NULL
end

# --- Enchant ---------------------------------------------------------------------------------------

"Enchant tells of a dictionary that it has: its language, then who made it"
tell(tag::Ptr{UInt8}, name::Ptr{UInt8}, words::Ptr{UInt8}, file::Ptr{UInt8}, list::Ptr{Cvoid}) =
  (push!(unsafe_pointer_to_objref(list)::Vector{String}, unsafe_string(tag)); nothing)

"The dictionaries that Enchant has for the person"
enchant() = begin
  lib = library("libenchant-2.so.2")
  lib == C_NULL && return Enchant[]
  broker = @ccall gc_safe=true $(fn(lib, :enchant_broker_init))()::Ptr{Cvoid}
  broker == C_NULL && return Enchant[]
  tags = String[]
  GC.@preserve tags @ccall $(fn(lib, :enchant_broker_list_dicts))(broker::Ptr{Cvoid},
    @cfunction(tell, Cvoid, (Ptr{UInt8}, Ptr{UInt8}, Ptr{UInt8}, Ptr{UInt8}, Ptr{Cvoid}))::Ptr{Cvoid}, pointer_from_objref(tags)::Ptr{Cvoid})::Cvoid
  out = Enchant[]
  for tag in languages(wanted(), sort!(unique!(tags)))
    dict = @ccall gc_safe=true $(fn(lib, :enchant_broker_request_dict))(broker::Ptr{Cvoid}, tag::Cstring)::Ptr{Cvoid}
    dict == C_NULL || push!(out, Enchant(tag, lib, dict, Dict()))
  end
  out
end

has(d::Enchant, word::String) =
  (@ccall gc_safe=true $(fn(d.lib, :enchant_dict_check))(d.dict::Ptr{Cvoid}, word::Cstring, sizeof(word)::Cssize_t)::Cint) <= 0   # over 0 is wrong, and under 0 is an error

suggestions(d::Enchant, word::String) = begin
  n = Ref{Csize_t}(0)
  list = @ccall gc_safe=true $(fn(d.lib, :enchant_dict_suggest))(d.dict::Ptr{Cvoid}, word::Cstring, sizeof(word)::Cssize_t, n::Ref{Csize_t})::Ptr{Ptr{UInt8}}
  list == C_NULL && return String[]
  out = [text_at(unsafe_load(list, i)) for i in 1:Int(n[])]
  @ccall $(fn(d.lib, :enchant_dict_free_string_list))(d.dict::Ptr{Cvoid}, list::Ptr{Ptr{UInt8}})::Cvoid
  out
end

teach!(d::Enchant, word::String) = (empty!(d.known); @ccall gc_safe=true $(fn(d.lib, :enchant_dict_add))(d.dict::Ptr{Cvoid}, word::Cstring, sizeof(word)::Cssize_t)::Cvoid; nothing)
unteach!(d::Enchant, word::String) = (empty!(d.known); @ccall gc_safe=true $(fn(d.lib, :enchant_dict_remove))(d.dict::Ptr{Cvoid}, word::Cstring, sizeof(word)::Cssize_t)::Cvoid; nothing)

# --- Hunspell -------------------------------------------------------------------------------------

"The folders that Linux keeps Hunspell's dictionaries in"
const DICTIONARIES = ["/usr/share/hunspell", "/usr/share/myspell", "/usr/share/myspell/dicts", "/usr/local/share/hunspell"]

"Hunspell's dictionaries for the person"
hunspell() = begin
  lib = library("libhunspell-1.7.so.0", "libhunspell-1.8.so.0", "libhunspell-1.6.so.0")
  lib == C_NULL && return Hunspell[]
  files = Dict{String,String}()
  for dir in DICTIONARIES, name in (isdir(dir) ? readdir(dir) : String[])
    stem, ending = splitext(name)
    ending == ".dic" && isfile(joinpath(dir, stem * ".aff")) && !haskey(files, stem) && (files[stem] = joinpath(dir, stem))
  end
  out = Hunspell[]
  for tag in languages(wanted(), sort!(filter!(!startswith("hyph_"), collect(keys(files)))))
    handle = @ccall gc_safe=true $(fn(lib, :Hunspell_create))((files[tag] * ".aff")::Cstring, (files[tag] * ".dic")::Cstring)::Ptr{Cvoid}
    handle == C_NULL && continue
    encoding = text_at(@ccall $(fn(lib, :Hunspell_get_dic_encoding))(handle::Ptr{Cvoid})::Ptr{UInt8})
    d = Hunspell(tag, lib, handle, encoding, joinpath(homedir(), ".hunspell_" * tag), Dict())
    foreach(word -> isempty(word) || tell!(d, word), own_words(d))
    push!(out, d)
  end
  out
end

"The words that the person taught this dictionary"
own_words(d::Hunspell) = isfile(d.own) ? String.(strip.(readlines(d.own))) : String[]

"`text`, which is in the encoding `from`, in the encoding `to`. It's nothing when that has no way to write it."
recode(text, from, to) = begin
  from == to && return Vector{UInt8}(codeunits(text))
  how = @ccall iconv_open(to::Cstring, from::Cstring)::Ptr{Cvoid}
  how == Ptr{Cvoid}(-1) && return nothing
  input = Vector{UInt8}(codeunits(text))
  out = Vector{UInt8}(undef, 4 * length(input) + 4)
  failed = GC.@preserve input out begin
    from_here, from_left, to_here, to_left = Ref(pointer(input)), Ref(Csize_t(length(input))), Ref(pointer(out)), Ref(Csize_t(length(out)))
    n = @ccall iconv(how::Ptr{Cvoid}, from_here::Ref{Ptr{UInt8}}, from_left::Ref{Csize_t}, to_here::Ref{Ptr{UInt8}}, to_left::Ref{Csize_t})::Csize_t
    resize!(out, length(out) - Int(to_left[]))
    n == typemax(Csize_t)
  end
  @ccall iconv_close(how::Ptr{Cvoid})::Cint
  failed ? nothing : out
end

"`word` as Hunspell takes it: in the encoding of its dictionary, with a 0 after it. It's nothing when the dictionary can't write it."
written(d::Hunspell, word) = (b = recode(word, "UTF-8", d.encoding); b === nothing ? nothing : push!(b, 0x00))

has(d::Hunspell, word::String) = begin
  b = written(d, word)
  b === nothing || (@ccall gc_safe=true $(fn(d.lib, :Hunspell_spell))(d.handle::Ptr{Cvoid}, b::Ptr{UInt8})::Cint) != 0
end

suggestions(d::Hunspell, word::String) = begin
  b = written(d, word)
  b === nothing && return String[]
  list = Ref{Ptr{Ptr{UInt8}}}(C_NULL)
  n = @ccall gc_safe=true $(fn(d.lib, :Hunspell_suggest))(d.handle::Ptr{Cvoid}, list::Ref{Ptr{Ptr{UInt8}}}, b::Ptr{UInt8})::Cint
  n > 0 || return String[]
  out = [(t = recode(text_at(unsafe_load(list[], i)), d.encoding, "UTF-8"); t === nothing ? "" : String(t)) for i in 1:n]
  @ccall $(fn(d.lib, :Hunspell_free_list))(d.handle::Ptr{Cvoid}, list::Ref{Ptr{Ptr{UInt8}}}, n::Cint)::Cvoid
  filter!(!isempty, out)
end

"Tell Hunspell of `word`, until Ladder quits"
tell!(d::Hunspell, word) = (b = written(d, word); b === nothing || @ccall($(fn(d.lib, :Hunspell_add))(d.handle::Ptr{Cvoid}, b::Ptr{UInt8})::Cint); nothing)

teach!(d::Hunspell, word::String) = begin
  empty!(d.known)
  tell!(d, word)
  word in own_words(d) || open(io -> println(io, word), d.own, "a")
  nothing
end
unteach!(d::Hunspell, word::String) = begin
  empty!(d.known)
  b = written(d, word)
  b === nothing || @ccall $(fn(d.lib, :Hunspell_remove))(d.handle::Ptr{Cvoid}, b::Ptr{UInt8})::Cint
  isfile(d.own) && write(d.own, join(w * "\n" for w in own_words(d) if w != word))
  nothing
end

# --- a line of text ---------------------------------------------------------------------------------

"True when `d` has `word`, or has each part of a word with hyphens in it, or has the word without the 's at its end"
right(d, word::String) = get!(d.known, word) do
  has(d, word) && return true
  endswith(word, "'s") && return right(d, String(chop(word, tail=2)))
  parts = split(word, '-')
  length(parts) > 1 && all(p -> length(p) < 3 || right(d, String(p)), parts)
end

marks(d::Union{Enchant,Hunspell}, text::AbstractString) = begin
  length(d.known) > 50_000 && empty!(d.known)
  cs = collect(text)
  filter!(words(text)) do (lo, hi)
    word = plain_apostrophes(String(cs[lo+1:hi]))
    # A dictionary has some words only with the dot after them, like etc.
    !(!same_script(d.tag, word) || right(d, word) || (hi < length(cs) && cs[hi+1] == '.' && right(d, word * ".")))
  end
end

"The person's dictionaries, or none when this computer has neither Enchant nor Hunspell"
dictionaries() = (found = enchant(); isempty(found) ? hunspell() : found)
