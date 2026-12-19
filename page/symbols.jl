# Characters that you type by their names, as in Julia's REPL
#
# Type \pi and the list under the caret offers π. Return or Tab types it in
# place of \pi, as Tab does in Julia's REPL. The names are Julia's: \alpha for
# α, \le for ≤, \degree for °, \_1 for ₁, \^2 for ², \:smile: for 😄. A run of
# them types a run of small digits or letters too: \_12 types ₁₂, and \^23
# types ²³. After \? the list has each name that has the words after it, like
# \?arrow. The list has the whole name first, then the shorter names.
#
# The list is the one that offers names in a sheet and in code, so ↑ and ↓
# choose and esc hides it: see `offered` in blocks/sheet_view.jl. It shows in a
# sheet, in code and in the words of a page.

@use "../rich" idle_mark
@use "./symbol_names" SYMBOL_NAMES

export symbol_start, symbols_for, SYMBOLS_SHOWN

const SYMBOLS_SHOWN = 8   # the most characters in the list

"Each name, with its \\, and what it types, in the order of the names"
const NAMED = [let (k, v) = split(line, '\t', limit=2); String(k) => String(v) end for line in eachsplit(chomp(SYMBOL_NAMES), '\n')]
const NAMES = first.(NAMED)

"The small digit or letter that each character types after \\_, and after \\^"
const SUBSCRIPTS = Dict(k[3] => v for (k, v) in NAMED if startswith(k, "\\_") && length(k) == 3 && length(v) == 1)
const SUPERSCRIPTS = Dict(k[3] => v for (k, v) in NAMED if startswith(k, "\\^") && length(k) == 3 && length(v) == 1)

"The characters that end a name, as Julia's REPL has them: a space, or a quote mark"
const SEPARATORS = (' ', '\t', '"', '\'', '`')

"""
Where the name of a character starts that ends at column `col` of `chars`: the
column before its \\, or nothing. As Julia's REPL finds it, the name starts at
the last \\ after column `lo`. Nothing is between that \\ and the caret that
ends a name, like a space, and at least one character is. A \\ after another \\
starts no name, as in `"a\\\\b"`. In the words of a page (`prose`), Ladder
writes two \\ for the one that you type before a mark like `:`, and those two
start a name: see `as_typed`.
"""
symbol_start(chars::AbstractVector{Char}, lo::Int, col::Int; prose::Bool=false) = begin
  k = col
  while k > lo && !(chars[k] in SEPARATORS || chars[k] == '\\'); k -= 1 end
  (k > lo && k < col && chars[k] == '\\') || return nothing
  (k - 1 > lo && chars[k-1] == '\\') || return k - 1
  prose && (k - 2 <= lo || chars[k-2] != '\\') && idle_mark(chars[k+1]) ? k - 2 : nothing
end

"""
The characters that `typed`, a name with its \\, could be the start of: each
name and what it types, the best first. A whole name comes first, then the
shorter names. Two names of one character, like \\ne and \\neq for ≠, show
once. It's empty when no name starts with `typed`.
"""
symbols_for(typed::AbstractString) = begin
  found = Tuple{Int,Int,String,String}[]   # whether the name is whole, how long it is, the name, and what it types
  # \_12 is ₁₂, though only each digit has a name
  for (mark, small) in (("\\_", SUBSCRIPTS), ("\\^", SUPERSCRIPTS))
    if length(typed) > 3 && startswith(typed, mark) && all(c -> haskey(small, c), typed[3:end])
      push!(found, (0, 0, typed, join(small[c] for c in typed[3:end])))
    end
  end
  if startswith(typed, "\\?")
    words = typed[3:end]
    isempty(words) || foreach(((k, v),) -> occursin(words, k) && push!(found, (1, length(k), k, v)), NAMED)
  else
    j = searchsortedfirst(NAMES, typed)
    while j <= length(NAMED) && startswith(NAMES[j], typed)
      k, v = NAMED[j]
      push!(found, (k == typed ? 0 : 1, length(k), k, v))
      j += 1
    end
  end
  seen = Set{String}()
  out = Pair{String,String}[]
  for (_, _, k, v) in sort!(found)
    v in seen && continue
    push!(seen, v)
    push!(out, k => v)
    length(out) == SYMBOLS_SHOWN && break
  end
  out
end
