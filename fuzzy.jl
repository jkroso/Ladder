# Fuzzy matching: whether a name has the letters that you typed, and how well
#
# The letters typed must all be in the name, in the same order, but not side
# by side: `fpg` matches folder_page.jl. Case doesn't matter, and spaces typed
# are left out. Each match has a score, so the best can come first:
#
#   - letters side by side score more than letters apart
#   - a letter at the start of the name, or of a word in it, scores more: after
#     _ - . / or a space, or a capital after a small letter, as in camelCase
#   - the letters skipped between two that match cost a little
#
# The score is of the best way that the letters fit the name, and the places
# of the letters are of that way, so the letters that show bold are the ones
# that scored. A folder's table uses it when you type on the folder's page.
#
#     fuzzy_match("folder_page.jl", "fpg")   # (score, [1, 8, 10])
#     fuzzy_match("flow.jl", "fpg")          # nothing
#     match_runs("flow.jl", [1, 2])          # [("fl", true), ("ow.jl", false)]

export fuzzy_match, match_runs

const MATCH = 16      # each letter that matches
const WORD = 8        # more for a letter at the start of the name or of a word in it
const CAMEL = 7       # more for a capital after a small letter, or a digit after a letter
const SIDE = 8        # more for a letter right after the one before it
const GAP = -3        # the first letter skipped between two that match
const GAP_MORE = -1   # each letter skipped after that
const FIRST = 2       # the first letter typed counts its start of a word this many times
const NONE = typemin(Int) ÷ 4

"What a letter `c` scores for where it is, after the letter `before`, or after nothing at the start of the name"
word_start(before, c) =
  before === nothing ? WORD :
  !(isletter(before) || isdigit(before)) && (isletter(c) || isdigit(c)) ? WORD :
  islowercase(before) && isuppercase(c) ? CAMEL :
  isletter(before) && isdigit(c) ? CAMEL : 0

"""
How well `name` has the letters of `typed`, as `(score, places)`, where
`places` are the places in `name`'s characters of the letters that matched,
from 1. A higher score is a better match. It's nothing when `name` doesn't
have every letter of `typed` in order. With nothing typed, every name
matches, with a score of 0.
"""
fuzzy_match(name::AbstractString, typed::AbstractString) = begin
  want = [lowercase(c) for c in typed if !isspace(c)]
  m = length(want)
  m == 0 && return (0, Int[])
  chars = collect(name)
  n = length(chars)
  m > n && return nothing
  low = lowercase.(chars)
  # Most names don't match at all, and this finds that quickly
  j = 1
  for c in low
    j <= m && c == want[j] && (j += 1)
  end
  j > m || return nothing
  bonus = [word_start(i == 1 ? nothing : chars[i-1], chars[i]) for i in 1:n]
  # best[i, j]: the best score with the jth letter typed at the ith character, and from[i, j] where the one before it was
  best = fill(NONE, n, m)
  from = zeros(Int, n, m)
  for i in 1:n
    low[i] == want[1] && (best[i, 1] = MATCH + FIRST * bonus[i])
  end
  for j in 2:m
    # The best of the places for the letter before, with what the letters skipped since cost, as i goes on
    gap, gap_at = NONE, 0
    for i in j:n
      if i >= 3
        after = best[i-2, j-1] + GAP
        gap = gap + GAP_MORE >= after ? gap + GAP_MORE : (gap_at = i - 2; after)
      end
      low[i] == want[j] || continue
      side = best[i-1, j-1] == NONE ? NONE : best[i-1, j-1] + SIDE
      before, at = side >= gap ? (side, i - 1) : (gap, gap_at)
      before <= NONE ÷ 2 && continue
      best[i, j] = MATCH + bonus[i] + before
      from[i, j] = at
    end
  end
  score, last = findmax(view(best, :, m))
  score <= NONE ÷ 2 && return nothing
  places = zeros(Int, m)
  i = last
  for j in m:-1:1
    places[j] = i
    i = from[i, j]
  end
  (score, places)
end

"""
The parts of `name`, each with true when its letters are at `places`, the
places that `fuzzy_match` gave: the letters that show bold
"""
match_runs(name::AbstractString, places) = begin
  runs = Tuple{String,Bool}[]
  for (i, c) in enumerate(name)
    hit = i in places
    !isempty(runs) && last(runs)[2] == hit ? (runs[end] = (last(runs)[1] * c, hit)) : push!(runs, (string(c), hit))
  end
  runs
end
