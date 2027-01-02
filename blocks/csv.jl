# Reads a CSV file as the rows of a table. A page shows the file as a table
# when a line holds only a link to it, written as a picture is:
#
#     ![Prices](prices.csv)
#
# Each line of the file is a row, and a mark is between two cells of a row. The
# mark is a comma, a tab or a semicolon: the one that the first row has most
# of. A .tsv file has tabs. A cell that holds the mark, a quote or a line break
# is in quotes, and a quote in such a cell is written twice:
#
#     Item,Note
#     Paint,"Two coats, low sheen"
#     Timber,"The ""good"" pine"
#
# The first row has the names of the columns. A line with nothing on it is no
# row. A table keeps the first `MOST_COLUMNS` columns and the first `MOST_ROWS`
# rows under the names, and a file is read as far as `MOST_BYTES`. The page
# that shows a whole CSV file asks for more rows and more of the file.
#
# This file reads the rows, and says what kind of thing each column holds:
# numbers, days, yes or no, or text. It also writes a changed cell back into
# its row, and adds and takes away a column, so that a page can change the file.
# It changes only the cells that it's asked to: the rest of the row stays as the
# file has it, quotes and all. It draws nothing.

@use "../numbers" isnumber sortkey
@use "../paths" stat_of
@use "../dates" when dayfirst

const MOST_COLUMNS = 40
const MOST_ROWS = 5_000         # under the row of names
const MOST_BYTES = 4_000_000    # a longer file is read this far

"The table that a file holds"
struct Table{R<:AbstractVector{Vector{String}}}
  rows::R                        # the text of each cell. The first row has the names of the columns. A database's big table reads its rows as they show.
  numbers::Vector{Bool}          # true for each column that holds numbers
  more::Bool                     # the file has rows after these
  problem::String                # why there's no table to show, or ""
end

"A table with no rows, and why it has none"
nothing_to_show(problem) = Table(Vector{String}[], Bool[], false, problem)

"""
The cells of one row of a CSV file. `mark` is the character between two
cells. A cell that has the mark in it is in quotes, and a quote in such a cell
is written twice.
"""
cells(line, mark::Char) = begin
  # Fast path for the common unquoted row: zero `collect(line)` and zero `IOBuffer`
  occursin('"', line) || return String.(split(line, mark))
  out, cell, quoted = String[], IOBuffer(), false
  i = firstindex(line)
  stop = lastindex(line)
  while i <= stop
    c = line[i]
    if quoted && c == '"'
      ni = nextind(line, i)
      if ni <= stop && line[ni] == '"'
        write(cell, '"')
        i = nextind(line, ni)
        continue
      end
      quoted = false
    elseif c == '"'
      quoted = true
    elseif c == mark && !quoted
      push!(out, String(take!(cell)))
    else
      write(cell, c)
    end
    i = nextind(line, i)
  end
  push!(out, String(take!(cell)))
  out
end

"The mark between the cells of `line`: the one of a comma, a tab and a semicolon that it has most of. A mark in quotes doesn't count."
mark(line) = begin
  marks = (',', '\t', ';')
  counts, quoted = [0, 0, 0], false
  for c in line
    k = findfirst(==(c), marks)
    c == '"' ? (quoted = !quoted) : k === nothing || quoted || (counts[k] += 1)
  end
  marks[argmax(counts)]
end

"""
The rows of `text`, each as the text of its line. A line break between two
quotes is part of a cell, so its row goes on to the next line. A line with
nothing on it is no row. No more than `most` rows are read.
"""
records(text; most=typemax(Int)) = begin
  out, row, quoted = String[], IOBuffer(), false
  add!() = (s = String(take!(row)); isempty(strip(s)) || push!(out, s))
  for c in text
    if c == '\n' && !quoted
      add!()
      length(out) >= most && return out
    else
      c == '"' && (quoted = !quoted)
      write(row, c)
    end
  end
  add!()
  out
end

"""
Which columns of `rows` hold numbers. The first row has the names. A column
holds numbers when most of its cells that hold something are numbers, as a
chart counts them: `\$1,200`, `45%` and `2.4 m` are numbers.
"""
numbers(rows) = begin
  wide = isempty(rows) ? 0 : maximum(length, rows)
  stop = min(length(rows), 2001)   # sample up to 2,000 data rows instead of scanning all 100,000
  map(1:wide) do c
    nfull = 0
    nnum = 0
    for r in 2:stop
      row = rows[r]
      (c <= length(row) && !isempty(strip(row[c]))) || continue
      nfull += 1
      isnumber(row[c]) && (nnum += 1)
    end
    nfull > 0 && 2nnum > nfull
  end
end

"The table that `text` holds, which is the text of a CSV file. Each row has a cell for each column. It keeps `most` rows under the names."
table(text::AbstractString; most=MOST_ROWS) = begin
  text = replace(text, "\r\n" => "\n", '\r' => '\n')
  startswith(text, '﻿') && (text = chop(text, head=1, tail=0))   # the mark that some apps start a file with
  lines = records(text, most=most + 2)
  isempty(lines) && return Table(Vector{String}[], Bool[], false, "")
  more = length(lines) > most + 1
  more && pop!(lines)
  of_records(lines, more)
end

"The table whose rows have the text `lines`, one row to each. `more` says that the file has rows after them."
of_records(lines, more) = begin
  between = mark(lines[1])
  # The spaces around a cell's text aren't part of it
  rows = [String[strip(cell) for cell in first(cells(line, between), MOST_COLUMNS)] for line in lines]
  wide = maximum(length, rows)
  foreach(row -> append!(row, fill("", wide - length(row))), rows)
  Table(rows, numbers(rows), more, "")
end

"""
The table that the lines of a CSV file hold, as `table` reads it, and the lines
that each of its rows is on: see `rows_at`. It keeps `most` rows under the names.
"""
table(lines::Vector{String}; most=MOST_ROWS) = begin
  at = rows_at(lines, most=most + 2)
  isempty(at) && return Table(Vector{String}[], Bool[], false, ""), at
  more = length(at) > most + 1
  more && pop!(at)
  texts = [length(r) == 1 ? lines[first(r)] : join(view(lines, r), "\n") for r in at]
  startswith(texts[1], '﻿') && (texts[1] = chop(texts[1], head=1, tail=0))
  of_records(texts, more), at
end

"""
The lines of `lines`, the text of a CSV file, that each of its rows is on. A
row is one line, or more when a cell in quotes has a line break in it. A line
with nothing on it is no row, as `records` has it. No more than `most` rows.
"""
rows_at(lines; most=typemax(Int)) = begin
  out = UnitRange{Int}[]
  start, quoted, blank = 0, false, true
  for (i, line) in enumerate(lines)
    start == 0 && (start = i; blank = true)
    for c in line
      c == '"' && (quoted = !quoted)
    end
    blank && (blank = isempty(strip(line)))
    quoted && continue
    blank || push!(out, start:i)
    start = 0
    length(out) >= most && return out
  end
  # A quote that's never closed runs to the end of the file
  start > 0 && !blank && push!(out, start:length(lines))
  out
end

# --- what kind of thing a column holds --------------------------------------------------
#
# A column holds numbers when most of its cells that hold something are
# numbers, as `numbers` has it. It holds days when most of them are days or
# times, like 2026-11-25, 25/11/2026, 25 Nov 2026 or 2026-11-25 22:29. It holds
# yes or no when every one of them is yes, no, true, false, y or n. Any other
# column holds text. A page puts each kind in its own order: numbers by their
# size, days by their time, yes before no, and text A to Z with the numbers in
# it by their size, so that "Item 2" comes before "Item 10".

const YES = ("yes", "y", "true", "✓", "✔")
const NO = ("no", "n", "false", "✗", "✘")

"True when `text` says yes, false when it says no, and nothing when it says neither"
yesno(text::AbstractString) = (s = lowercase(strip(text)); s in YES ? true : s in NO ? false : nothing)

const KIND_SAMPLE = 2_000

"Whether the days in each column of `rows` that are written with numbers have the day first, as `dayfirst` says. The first row has the names."
dayfirsts(rows) = begin
  n = length(rows)
  n == 0 && return Bool[]
  wide = maximum(length, @view(rows[1:min(n, KIND_SAMPLE + 1)]))
  n == 1 && return fill(false, wide)
  step = n - 1 > KIND_SAMPLE ? fld(n - 1, KIND_SAMPLE) : 1
  [dayfirst(rows[i][c] for i in 2:step:n if c <= length(rows[i])) for c in 1:wide]
end

"""
What kind of thing each column of `rows` holds: :number, :day, :yesno or
:text. The first row has the names. A column with nothing in it holds text.
"""
kinds(rows) = begin
  n = length(rows)
  n == 0 && return Symbol[]
  wide = maximum(length, @view(rows[1:min(n, KIND_SAMPLE + 1)]))
  n == 1 && return fill(:text, wide)
  step = n - 1 > KIND_SAMPLE ? fld(n - 1, KIND_SAMPLE) : 1
  map(1:wide) do c
    full = [rows[i][c] for i in 2:step:n if c <= length(rows[i]) && !isempty(strip(rows[i][c]))]
    isempty(full) && return :text
    all(x -> yesno(x) !== nothing, full) && return :yesno
    2count(isnumber, full) > length(full) && return :number
    first = dayfirst(full)
    2count(x -> when(x, dayfirst=first) !== nothing, full) > length(full) ? :day : :text
  end
end

# --- changing the file ------------------------------------------------------------------

"""
Where each cell of the row `text` is in it, as the characters of each, counted
from 1, with its quotes. An empty cell is a range with no characters in it,
just after the mark before it. A mark in quotes is part of its cell.
"""
spans(text::AbstractString, mark::Char) = begin
  chars = collect(text)
  out = UnitRange{Int}[]
  start = !isempty(chars) && chars[1] == '﻿' ? 2 : 1   # the mark that some apps start a file with
  quoted = false
  for i in start:length(chars)
    c = chars[i]
    if c == '"'
      quoted = !quoted   # a quote written twice, in quotes, turns it off and on again
    elseif c == mark && !quoted
      push!(out, start:i-1)
      start = i + 1
    end
  end
  push!(out, start:length(chars))
  out
end

"The text of a cell as a CSV file writes it: in quotes when it has the mark, a quote or a line break in it, with each quote written twice"
written(cell::AbstractString, mark::Char) =
  any(c -> c == mark || c == '"' || c == '\n' || c == '\r', cell) ? "\"" * replace(cell, "\"" => "\"\"") * "\"" : String(cell)

"The row `text` with `new` in its cell `c`. A row with fewer cells gets empty ones up to it. The other cells stay as they're written."
with_cell(text::AbstractString, mark::Char, c::Int, new::AbstractString) = begin
  at = spans(text, mark)
  cell = written(new, mark)
  c > length(at) && return text * string(mark)^(c - length(at)) * cell
  chars = collect(text)
  String(chars[1:first(at[c])-1]) * cell * String(chars[last(at[c])+1:end])
end

"The row `text` with a new cell after its cell `c`, or at its start when `c` is 0. A row with fewer cells gets empty ones up to it."
with_new_cell(text::AbstractString, mark::Char, c::Int, new::AbstractString) = begin
  at = spans(text, mark)
  cell = written(new, mark)
  c == 0 && return cell * string(mark) * text
  c >= length(at) && return text * string(mark)^(c - length(at) + 1) * cell
  chars = collect(text)
  String(chars[1:last(at[c])]) * string(mark) * cell * String(chars[last(at[c])+1:end])
end

"The row `text` without its cell `c`, and the mark beside it"
without_cell(text::AbstractString, mark::Char, c::Int) = begin
  at = spans(text, mark)
  c > length(at) && return String(text)
  length(at) == 1 && return ""
  chars = collect(text)
  c == 1 ? String(chars[first(at[2]):end]) : String(chars[1:last(at[c-1])]) * String(chars[last(at[c])+1:end])
end

"""
The table in the file at `path`, with no more than `most` rows under the names
and from no more than `upto` bytes of the file. When the file isn't there,
isn't text or has no rows, the table has no rows, and its `problem` says why in
words for the page. It never throws.
"""
load(path; most=MOST_ROWS, upto=MOST_BYTES) = begin
  name = basename(path)
  isfile(stat_of(path)) || return nothing_to_show("Ladder can't find the file $name.")
  try
    bytes = open(io -> read(io, upto + 1), path)
    more = length(bytes) > upto
    if more
      # A file that was cut short can stop part way through a row, so it ends at its last whole line
      stop = findlast(==(0x0a), @view bytes[1:upto])
      stop === nothing && return nothing_to_show("Ladder can't read $name as a table.")
      resize!(bytes, stop)
    end
    0x00 in view(bytes, 1:min(length(bytes), 4000)) && return nothing_to_show("Ladder can't read $name as a table. It isn't a file of text.")
    text = String(bytes)
    isvalid(text) || return nothing_to_show("Ladder can't read $name as a table. It isn't a file of text.")
    t = table(text, most=most)
    isempty(t.rows) && return nothing_to_show("The file $name has no rows yet.")
    Table(t.rows, t.numbers, t.more || more, "")
  catch
    nothing_to_show("Ladder can't read the file $name.")
  end
end
