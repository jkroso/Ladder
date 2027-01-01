# The dictionaries of Windows, for dictionary.jl: the spelling checker that
# Windows has had since Windows 8, with a dictionary for each language that the
# person added in Settings. Windows keeps the words that they teach it, for
# every program that uses it.

@use "./com" guid @com ok check release! query create wide wide_at take_text!
@use "./spell_words" words same_script languages Dictionary marks suggestions teach! unteach!

const FACTORY, CHECKERS = guid("7ab36653-1796-484b-bdfa-e74f1db7c1dc"), guid("8e018a9d-2415-4677-bf08-794ea61f94bb")
const FORGETS = guid("e7ed1c71-87f7-4378-a840-c9200dacee47")   # ISpellChecker2, which can take a word out again

"Windows' dictionary for the language `tag`"
struct Checker <: Dictionary
  tag::String
  checker::Ptr{Cvoid}
  taught::Set{String}   # the words that the person taught it since Ladder started. It can take a moment to have them itself.
end

"All the strings that Windows' list of strings `list` gives"
strings(list::Ptr{Cvoid}) = begin
  out = String[]
  while true
    p, n = Ref{Ptr{UInt16}}(C_NULL), Ref{UInt32}(0)
    (@com list[3](1::UInt32, p::Ref{Ptr{UInt16}}, n::Ref{UInt32})) == 0 || break
    push!(out, take_text!(p[]))
  end
  release!(list)
  out
end

"""
The languages that the person reads, the likeliest first, like en-AU. Windows
can show its own words in American English to a person who set Australia as
their region, so the region's language goes before Windows' own when it's the
same language.
"""
wanted() = begin
  n, size = Ref{UInt32}(0), Ref{UInt32}(0)
  @ccall "kernel32".GetUserPreferredUILanguages(8::UInt32, n::Ref{UInt32}, C_NULL::Ptr{UInt16}, size::Ref{UInt32})::Int32
  units = zeros(UInt16, Int(size[]) + 2)
  @ccall "kernel32".GetUserPreferredUILanguages(8::UInt32, n::Ref{UInt32}, units::Ptr{UInt16}, size::Ref{UInt32})::Int32
  shown = filter!(!isempty, String.(split(transcode(String, units), '\0')))
  name = zeros(UInt16, 85)
  @ccall "kernel32".GetUserDefaultLocaleName(name::Ptr{UInt16}, length(name)::Int32)::Int32
  region = GC.@preserve name wide_at(pointer(name))
  isempty(region) && return shown
  isempty(shown) || first(split(region, '-')) == first(split(shown[1], '-')) ? unique!([region; shown]) : shown
end

"The dictionaries that Windows has for the person, or none when it has no spelling checker"
dictionaries() = begin
  out = Checker[]
  factory = create(FACTORY, CHECKERS)
  factory == C_NULL && return out
  list = Ref{Ptr{Cvoid}}(C_NULL)
  have = ok(@com factory[3](list::Ref{Ptr{Cvoid}})) ? strings(list[]) : String[]
  for tag in languages(wanted(), have)
    checker = Ref{Ptr{Cvoid}}(C_NULL)
    ok(@com factory[5](wide(tag)::Ptr{UInt16}, checker::Ref{Ptr{Cvoid}})) && push!(out, Checker(tag, checker[], Set()))
  end
  release!(factory)
  # The first line that it checks is slow
  foreach(d -> marks(d, "A word."), out)
  out
end

"The number that the function at `place` of the COM object `o` gives"
number(o::Ptr{Cvoid}, place) = (n = Ref{UInt32}(0); @com(o[place](n::Ref{UInt32})); Int(n[]))

const TWICE = 3   # what Windows would do with a word that's there twice: delete it. A Mac doesn't mark one.

"Where each word that Windows marks in `text` starts and ends, in 16-bit units"
ranges(d::Checker, text::AbstractString) = begin
  out = Tuple{Int,Int}[]
  list = Ref{Ptr{Cvoid}}(C_NULL)
  ok(@com d.checker[4](wide(text)::Ptr{UInt16}, list::Ref{Ptr{Cvoid}})) || return out
  while true
    wrong = Ref{Ptr{Cvoid}}(C_NULL)
    (@com list[][3](wrong::Ref{Ptr{Cvoid}})) == 0 || break
    start, len = number(wrong[], 3), number(wrong[], 4)
    number(wrong[], 5) == TWICE || push!(out, (start, start + len))
    release!(wrong[])
  end
  release!(list[])
  out
end

marks(d::Checker, text::AbstractString) = begin
  text = replace(text, '\0' => ' ')
  found = ranges(d, text)
  isempty(found) && return found
  # Windows counts 16-bit units. An emoji is two of them, and one column.
  cs = collect(text)
  starts = cumsum([1; [c > '\uffff' ? 2 : 1 for c in cs]]) .- 1
  column(unit) = searchsortedlast(starts, unit) - 1
  asked = words(text)
  filter!([(column(lo), column(hi)) for (lo, hi) in found]) do (lo, hi)
    word = String(cs[lo+1:hi])
    # It marks some words that a Mac leaves alone: see `words`
    any(w -> w[1] <= lo && hi <= w[2], asked) && same_script(d.tag, word) && !(word in d.taught)
  end
end

suggestions(d::Checker, word::String) = begin
  list = Ref{Ptr{Cvoid}}(C_NULL)
  ok(@com d.checker[5](wide(word)::Ptr{UInt16}, list::Ref{Ptr{Cvoid}})) ? strings(list[]) : String[]
end

teach!(d::Checker, word::String) = (push!(d.taught, word); @com(d.checker[6](wide(word)::Ptr{UInt16})); nothing)
"Windows then has `word` in its list of words that are always wrong"
unteach!(d::Checker, word::String) = begin
  delete!(d.taught, word)
  two = query(d.checker, FORGETS)
  two == C_NULL && return
  @com two[17](wide(word)::Ptr{UInt16})
  release!(two)
end
