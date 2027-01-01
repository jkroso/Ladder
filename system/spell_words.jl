# Which words of a line a dictionary is asked about, on Windows and on Linux.
# macOS picks them out itself. The dictionaries of the other systems check one
# word at a time, or mark words that a Mac leaves alone, so this picks the same
# ones as a Mac does.
#
#     words("See notes/a.md, it's well-knwon.")   # [(0, 3), (16, 20), (21, 31)]
#
# Columns count characters from 0, as in markdown.jl.

export words, same_script, languages, plain_apostrophes, Dictionary, marks, suggestions, teach!, unteach!, fewest

"What has letters in it and isn't words: a web address, an email address, the path of a file and a name after a dollar sign"
const ADDRESS = r"(?<!\w)(?:\$\w+|[A-Za-z][A-Za-z0-9+.\-]*://\S+|www\.\S+|[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+|(?:~|\.{1,2})?/\S+|[A-Za-z]:\\\S*|\\\\\S+|[\w.\-]+(?:/[\w.\-]+)*/[\w\-]*\.\w+)"

"A word, with the apostrophes and the hyphens inside it. A dot or a digit in it makes it a name, like notes.md."
const WORD = r"[\p{L}\p{M}\p{N}_]+(?:['’.\-‑][\p{L}\p{M}\p{N}_]+)*"

"True when a dictionary could have `word`. A Mac leaves alone a word with a capital inside it, like iPhone, and one of capitals, like NASA."
inside(word::AbstractString) = begin
  first_letter, letters = true, 0
  for c in word
    (c == '_' || c == '.' || isnumeric(c)) && return false
    if c == '-' || c == '‑'
      first_letter = true
      continue
    end
    isuppercase(c) && !first_letter && return false
    isletter(c) && (letters += 1)
    first_letter = false
  end
  letters > 1
end

"Where each word of `text` that a dictionary should be asked about starts and ends"
words(text::AbstractString) = begin
  out = Tuple{Int,Int}[]
  skip = [(m.offset, m.offset + ncodeunits(m.match)) for m in eachmatch(ADDRESS, text)]
  at, col = 1, 0   # a place in `text`, and how many characters come before it
  for m in eachmatch(WORD, text)
    any(((from, to),) -> from <= m.offset < to, skip) && continue
    inside(m.match) || continue
    col += length(text, at, prevind(text, m.offset))
    n = length(m.match)
    push!(out, (col, col + n))
    at, col = m.offset + ncodeunits(m.match), col + n
  end
  out
end

"The kind of letters that `c` is one of"
script(c::Char) = c < 'ɐ' || 'Ḁ' <= c <= 'ỿ' ? :latin : 'Ͱ' <= c <= 'Ͽ' || 'ἀ' <= c <= '῿' ? :greek : 'Ѐ' <= c <= 'ԯ' ? :cyrillic : :other

"The languages that don't write Latin letters, by the letters that they write. Words have no spaces between them in the last ones, so nothing checks them."
const SCRIPTS = Dict("el" => :greek, (x => :cyrillic for x in ("ru", "uk", "be", "bg", "mk", "sr", "kk", "ky", "mn", "tg"))...,
                     (x => :other for x in ("he", "ar", "fa", "ur", "hi", "bn", "gu", "pa", "ta", "te", "kn", "ml", "mr", "ne", "hy", "ka", "am", "ko"))...,
                     (x => :none for x in ("zh", "ja", "th", "lo", "km", "my"))...)

"True when a dictionary of the language `tag`, like en_AU, could have `word`. A word of another alphabet isn't wrong in it."
same_script(tag::AbstractString, word::AbstractString) = begin
  s = get(SCRIPTS, lowercase(first(split(tag, r"[-_]"))), :latin)
  all(c -> !isletter(c) || script(c) == s, word)
end

"`word` as dictionaries write it: with the plain apostrophe and hyphen"
plain_apostrophes(word::AbstractString) = replace(String(word), '’' => '\'', '‑' => '-')

"""
The ones of `have`, the languages that there are dictionaries for, that suit a
person who reads `wanted`, the likeliest first. A language that has none for
its country has the one of another country. English is always one of them, as
much that a person reads is in it, and a line is checked in the language that
it's in: see `fewest`. Any one will do when there's none of these.
"""
languages(wanted, have) = begin
  same(a, b) = replace(lowercase(a), '_' => '-') == replace(lowercase(b), '_' => '-')
  primary(a) = lowercase(first(split(a, r"[-_]")))
  exact(w) = findfirst(h -> same(h, w), have)
  related(w) = something(exact(w), findfirst(h -> primary(h) == primary(w), have), Some(nothing))
  english = something(exact("en_AU"), exact("en_GB"), exact("en_US"), findfirst(h -> primary(h) == "en", have), Some(nothing))
  out = Any[primary(w) == "en" ? something(exact(w), english, Some(nothing)) : related(w) for w in wanted]
  any(i -> i !== nothing && primary(have[i]) == "en", out) || push!(out, english)
  found = unique!(Int[i for i in out if i !== nothing])
  isempty(found) && !isempty(have) ? have[1:1] : have[found]
end

"""
A dictionary of one language, whose tag, like en_AU, is its `tag`. Each
system's file has a kind of its own, with a method of each function below.
"""
abstract type Dictionary end

"Where each word of `text` that a dictionary doesn't have starts and ends, as columns of `text`"
function marks end
"The words that a dictionary thinks a word was meant to be, the likeliest first"
function suggestions end
"Put a word in the person's own words, which a dictionary has from then on"
function teach! end
"Take a word out of the person's own words again"
function unteach! end

"The answer of the one of `dictionaries` that finds the fewest wrong words in a line, and which one that is"
fewest(text, dictionaries) = begin
  best, from = Tuple{Int,Int}[], nothing
  for d in dictionaries
    found = marks(d, text)
    (from === nothing || length(found) < length(best)) && ((best, from) = (found, d))
    isempty(best) && break
  end
  best, from
end
