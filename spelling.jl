# The spelling of words, checked by macOS. It has a dictionary for each of the
# Mac's languages, and it keeps the words that you teach it. On Windows and on
# Linux, the system's own dictionaries check it: see system/dictionary.jl.
#
#     misspelt("A sentance.")   # [(2, 10)]: the columns where each wrong word starts and ends
#     guesses("sentance")       # ["sentence", ...]
#     learn!("Ladder")         # the dictionary has the word from now on
#
# Columns count characters from 0, as in markdown.jl.

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use "./system/dictionary" => Dictionary

const AppKit = "/System/Library/Frameworks/AppKit.framework/AppKit"
const Object = Ptr{Cvoid}

const SPELL_PID = Ref{Int32}(0)
const SPELL_CHECKER = Ref{Object}(C_NULL)
const SEL_LENGTH = Ref{Object}(C_NULL)
const SEL_CHECK = Ref{Object}(C_NULL)
const SEL_GUESSES = Ref{Object}(C_NULL)
const SEL_COUNT = Ref{Object}(C_NULL)
const SEL_AT = Ref{Object}(C_NULL)

"macOS's spelling checker"
checker() = begin
  pid = getpid()
  if SPELL_PID[] != pid || SPELL_CHECKER[] == C_NULL
    Base.Libc.Libdl.dlopen(AppKit)
    SPELL_CHECKER[] = msg(cls("NSSpellChecker"), "sharedSpellChecker")
    SEL_LENGTH[] = sel("length")
    SEL_CHECK[] = sel("checkSpellingOfString:startingAt:language:wrap:inSpellDocumentWithTag:wordCount:")
    SEL_GUESSES[] = sel("guessesForWordRange:inString:language:inSpellDocumentWithTag:")
    SEL_COUNT[] = sel("count")
    SEL_AT[] = sel("objectAtIndex:")
    SPELL_PID[] = pid
  end
  SPELL_CHECKER[]
end

# What `misspelt` found in each piece of text, so that a line is only checked when it changes
const checked = Dict{String,Vector{Tuple{Int,Int}}}()

"""
True once `misspelt` can answer at once. On Windows and on Linux the
dictionaries take up to half a second to load, and the first call starts that
on another thread.
"""
dictionary_ready() = Sys.isapple() || Dictionary.ready()

"""
The words of `text` that the system's dictionary doesn't have: the columns
where each one starts and ends.
"""
misspelt(text::AbstractString) = begin
  length(checked) > 20_000 && empty!(checked)
  get!(checked, text) do
    try
      Sys.isapple() ? with_pool(() -> columns(text, ranges(nsstring(text)))) : Dictionary.wrong_words(text)
    catch
      Tuple{Int,Int}[]
    end
  end
end

"Where each wrong word of `text` is, as macOS counts: in the 16-bit units of its strings"
ranges(text::Object) = begin
  out = Tuple{Int,Int}[]
  spell = checker()
  n = Int(ccall((:objc_msgSend, libobjc), UInt, (Object, Object), text, SEL_LENGTH[]))
  at = 0
  while at < n
    start, len = ccall((:objc_msgSend, libobjc), NTuple{2,UInt}, (Object, Object, Object, Int, Object, Bool, Int, Ptr{Int}),
                       spell, SEL_CHECK[],
                       text, at, C_NULL, false, 0, C_NULL)
    # With no more wrong words, macOS gives a length of 0
    (len == 0 || start >= n) && break
    push!(out, (Int(start), Int(start + len)))
    at = Int(start + len)
  end
  out
end

"`found`, which counts in 16-bit units, as columns of `text`. A character like an emoji is two units and one column."
columns(text::AbstractString, found) = begin
  (isempty(found) || isascii(text) || all(c -> c <= '\uffff', text)) && return found
  units = cumsum([c > '\uffff' ? 2 : 1 for c in text])   # how many units there are up to the end of each character
  column(unit) = searchsortedlast(units, unit)
  [(column(lo), column(hi)) for (lo, hi) in found]
end

"The words that the system's dictionary thinks `word` was meant to be, the likeliest first"
guesses(word::AbstractString) = begin
  try
    Sys.isapple() || return Dictionary.guesses(word)
    with_pool() do
      spell = checker()
      text = nsstring(word)
      n = ccall((:objc_msgSend, libobjc), UInt, (Object, Object), text, SEL_LENGTH[])
      list = ccall((:objc_msgSend, libobjc), Object, (Object, Object, NTuple{2,UInt}, Object, Object, Int), spell,
                   SEL_GUESSES[], (UInt(0), n), text, C_NULL, 0)
      list == C_NULL && return String[]
      count = Int(ccall((:objc_msgSend, libobjc), UInt, (Object, Object), list, SEL_COUNT[]))
      [jstring(ccall((:objc_msgSend, libobjc), Object, (Object, Object, UInt), list, SEL_AT[], i)) for i in 0:count-1]
    end
  catch
    String[]
  end
end

"Teach the system's dictionary `word`. Every program that uses it then takes it as a word."
learn!(word::AbstractString) = begin
  Sys.isapple() ? with_pool(() -> msg(checker(), "learnWord:", nsstring(word))) : Dictionary.learn!(word)
  empty!(checked)
  nothing
end

export misspelt, guesses, learn!, dictionary_ready
