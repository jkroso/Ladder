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
fuzzy_match(name::AbstractString, typed::AbstractString) = fuzzy_match(name, fuzzy_query(typed))
fuzzy_query(typed) = [lowercase(c) for c in typed if !isspace(c)]

"Working storage shared by the names in one search. Only the returned positions belong to a match."
struct FuzzyScratch
  low::Vector{Char}
  bonus::Vector{Int}
  best::Vector{Int}
  next::Vector{Int}
  from::Vector{Int}
end
FuzzyScratch() = FuzzyScratch(Char[], Int[], Int[], Int[], Int[])

# A caller that consumes the positions immediately can supply a reusable
# vector. The default gives each match its own positions for highlighting.
fuzzy_match(name::AbstractString, want::Vector{Char}, scratch=nothing, positions=nothing) = begin
  m = length(want)
  m == 0 && return (0, Int[])
  # The first keystroke only needs the earliest occurrence with the best bonus.
  if m == 1
    score, at, prev = NONE, 0, nothing
    for (i, c) in enumerate(name)
      if lowercase(c) == want[1]
        value = MATCH + FIRST * word_start(prev, c)
        value > score && ((score, at) = (value, i))
        score == MATCH + FIRST * WORD && break
      end
      prev = c
    end
    at == 0 && return nothing
    positions === nothing && return (score, [at])
    resize!(positions, 1)[1] = at
    return (score, positions)
  end
  # Reject misses before allocating any per-name storage.
  j = 1
  for c in name
    lowercase(c) == want[j] || continue
    j += 1
    j > m && break
  end
  j > m || return nothing

  # Score the earliest match. In any alternative its rightmost changed
  # letter moves into the gap before the next one, or into the tail.
  # Only a repeat there needs the full comparison of paths.
  places = positions === nothing ? Vector{Int}(undef, m) : resize!(positions, m)
  j, score, prev = 1, 0, nothing
  for (i, c) in enumerate(name)
    low = lowercase(c)
    if j <= m && low == want[j]
      places[j] = i
      bonus = word_start(prev, c)
      if j == 1
        score = MATCH + FIRST * bonus
      else
        gap = i - places[j-1] - 1
        score += MATCH + bonus + (gap == 0 ? SIDE : GAP + (gap-1) * GAP_MORE)
      end
      j += 1
    elseif j > 1 && low == want[j-1]
      return best_match!(places, name, want, scratch === nothing ? FuzzyScratch() : scratch)
    end
    prev = c
  end
  (score, places)
end

best_match!(places, name, want, work) = begin
  m = length(want)
  n = length(name)
  low = resize!(work.low, n)
  bonus = resize!(work.bonus, n)
  best = fill!(resize!(work.best, n), NONE)
  before_char = nothing
  for (i, c) in enumerate(name)
    low[i] = lowercase(c)
    low[i] in want && (bonus[i] = word_start(before_char, c))
    before_char = c
    low[i] == want[1] && (best[i] = MATCH + FIRST * bonus[i])
  end
  # Only the preceding column of scores is needed. Keep the path in
  # flat storage, one column of n predecessors for each letter after the first.
  next = resize!(work.next, n)
  from = resize!(work.from, n * (m-1))
  for j in 2:m
    # The best of the places for the letter before, with what the letters skipped since cost, as i goes on
    fill!(next, NONE)
    gap, gap_at = NONE, 0
    for i in j:n
      if i >= 3
        after = best[i-2] + GAP
        gap = gap + GAP_MORE >= after ? gap + GAP_MORE : (gap_at = i - 2; after)
      end
      low[i] == want[j] || continue
      side = best[i-1] == NONE ? NONE : best[i-1] + SIDE
      before, at = side >= gap ? (side, i - 1) : (gap, gap_at)
      before <= NONE ÷ 2 && continue
      next[i] = MATCH + bonus[i] + before
      from[i + n * (j-2)] = at
    end
    best, next = next, best
  end
  score, last = findmax(best)
  score <= NONE ÷ 2 && return nothing
  i = last
  for j in m:-1:1
    places[j] = i
    j > 1 && (i = from[i + n * (j-2)])
  end
  (score, places)
end

"""
The parts of `name`, each with true when its letters are at `places`, the
places that `fuzzy_match` gave: the letters that show bold
"""
match_runs(name::AbstractString, places) = begin
  runs = Tuple{String,Bool}[]
  start, marked = firstindex(name), 1 in places
  for (i, at) in enumerate(eachindex(name))
    hit = i in places
    hit == marked && continue
    push!(runs, (name[start:prevind(name, at)], marked))
    start, marked = at, hit
  end
  isempty(name) || push!(runs, (name[start:end], marked))
  runs
end
