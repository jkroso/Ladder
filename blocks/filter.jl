# A filter shows only some of the rows of a table: the rows of a CSV file, of a
# JSON file or of a table of the page that meet its conditions. In a document
# it's a code block in the language `filter`:
#
#     ```filter
#     from: orders.json
#     where: Status is shipped, packed
#     where: Total > 100
#     show: Id, Customer.name, Total
#     sort: Total, largest first
#     ```
#
# `from` names a CSV file, a TSV file or a JSON file beside the page, or the
# heading that a table of the page is under. Without it, the block shows the
# table that's nearest above it.
#
# A JSON file holds a list of things. Each thing in the list is a row, and each
# of its keys is a column. A key of an object inside a thing is a column too,
# named with a dot: `Customer.name`. `at` says where the list is in the file,
# as keys with dots between them, like `at: data.orders`. Without it, the list
# is the file's whole value, or else the first list of objects in it.
#
# Each `where` line is a condition, and a row shows when it meets every one. A
# condition is the name of a column, a test, and what the test looks for:
#
# - `is` and `is not`: the cell is one of the values, or none of them. Commas
#   go between the values. `=` and `!=` are the same tests.
# - `has` and `has no`: the cell has the words in it, or doesn't
# - `starts with` and `ends with`
# - `>`, `<`, `>=` and `<=`: numbers, like $1,200 or 45%. Other cells go in the
#   order of the alphabet, so dates written as 2026-11-21 work too.
# - `before` and `after`: the same as `<` and `>`, in words for dates
# - `between 10 and 20`: from the first value to the second, both kept.
#   `not between` is the opposite. `to` works in place of `and`.
# - `is empty` and `is not empty`
#
# Capitals don't count. A value with a comma or a quote in it goes in quotes.
# A line that has no `where:` in front of it is a condition too.
#
# `show` names the columns to show, in their order. Without it, every column
# shows. `sort` names the column that the rows are in the order of. After a
# comma, `largest first` or `Z to A` puts them the other way round.
#
# A `query` block reads a SQLite database with SQL. Its `from` names the
# database, and each line that has no word and colon in front of it is SQL:
#
#     ```query
#     from: shop.db
#     select city, count(*) as customers
#     from customers group by city
#     sort: customers, largest first
#     ```
#
# The `where`, `show` and `sort` lines then work on the rows that the SQL gives,
# as they do in a filter.
#
# This file reads and writes those lines, and finds the rows that meet the
# conditions. It draws nothing, and reads no file.

@use "../numbers" number

"The language of a code block that is a filter"
const FILTER = "filter"

"What a filter asks for"
mutable struct Filter
  from::String                 # the file or the heading of the table, or ""
  at::String                   # where the list is in a JSON file, or ""
  conditions::Vector{String}   # each `where` line, as it's written
  show::Vector{String}         # the names of the columns to show, or none for every column
  sort::String                 # the column that the rows are in the order of, or ""
  way::String                  # the words after its comma, like "largest first", or ""
  other::Vector{String}        # the lines that this file doesn't know, kept as they are
  sql::Vector{String}          # the lines of SQL of a query block, or none
end

Filter() = Filter("", "", String[], String[], "", "", String[], String[])

"The words after a `sort` line's comma that put the rows the other way round"
const BACKWARDS = ("largest first", "biggest first", "most first", "highest first", "newest first", "latest first",
                   "z to a", "z-a", "z–a", "desc", "descending", "down", "reversed", "backwards")
"And the words that put them the usual way, which a block needn't have"
const FORWARDS = ("smallest first", "least first", "lowest first", "oldest first", "earliest first",
                  "a to z", "a-z", "a–z", "asc", "ascending", "up")

"True when the rows of `f` go the other way round: largest first, or Z to A"
down(f::Filter) = lowercase(strip(f.way)) in BACKWARDS

"""
The values in `text`, with commas between them. A value in quotes can have a
comma in it, and a quote in it is written twice: `"Smith, J", Jones`
"""
values_in(text::AbstractString) = begin
  out, cell, quoted = String[], IOBuffer(), false
  chars = collect(text)
  i = 1
  while i <= length(chars)
    c = chars[i]
    if quoted && c == '"' && i < length(chars) && chars[i+1] == '"'
      write(cell, '"')
      i += 1
    elseif c == '"'
      quoted = !quoted
    elseif c == ',' && !quoted
      push!(out, String(strip(String(take!(cell)))))
    else
      write(cell, c)
    end
    i += 1
  end
  push!(out, String(strip(String(take!(cell)))))
  filter(!isempty, out)
end

"`values` as a line writes them, with commas between them. A value with a comma or a quote in it goes in quotes."
listed(values) = join((occursin(r"[,\"]", v) || v != strip(v) ? "\"" * replace(v, "\"" => "\"\"") * "\"" : v for v in values), ", ")

"The column of the sort line `text`, and the words after its comma"
sort_of(text::AbstractString) = begin
  i = findlast(',', text)
  i !== nothing && return (String(strip(text[1:prevind(text, i)])), String(strip(text[nextind(text, i):end])))
  low = lowercase(text)
  for words in (BACKWARDS..., FORWARDS...)
    endswith(low, " " * words) && return (String(strip(text[1:prevind(text, end, length(words))])), String(text[end-length(words)+1:end]))
  end
  (String(strip(text)), "")
end

"""
Read what a filter asks for from the lines of its block. With `sql`, it's a
query block: a line with no word and colon in front of it is SQL, and not a
condition.
"""
query(lines; sql=false) = begin
  f = Filter()
  for line in lines
    text = String(strip(line))
    isempty(text) && continue
    m = match(r"^(\w+)\s*:\s*(.*)$", text)
    sql && m === nothing && (push!(f.sql, String(rstrip(line))); continue)
    key, value = m === nothing ? ("", "") : (lowercase(m[1]), String(strip(m[2])))
    if key == "from"
      f.from = value
    elseif key == "at"
      f.at = value
    elseif key in ("where", "when", "if", "and")
      isempty(value) || push!(f.conditions, value)
    elseif key in ("show", "columns")
      append!(f.show, values_in(value))
    elseif key in ("sort", "order")
      f.sort, f.way = isempty(value) ? ("", "") : sort_of(value)
    elseif m !== nothing
      push!(f.other, text)
    else
      push!(f.conditions, text)   # a condition by itself, like `Total > 100`
    end
  end
  f
end

"The lines of the block"
written(f::Filter) = begin
  out = String[]
  isempty(f.from) || push!(out, "from: " * f.from)
  isempty(f.at) || push!(out, "at: " * f.at)
  append!(out, f.sql)
  append!(out, ["where: " * c for c in f.conditions])
  isempty(f.show) || push!(out, "show: " * listed(f.show))
  isempty(f.sort) || push!(out, "sort: " * f.sort * (isempty(f.way) ? "" : ", " * f.way))
  append!(out, f.other)
  out
end

# --- conditions ------------------------------------------------------------------------------

"""
The tests that a condition can have: the words of each, and what it is. A
longer one comes before a shorter one that it starts with, like `is not`
before `is`.
"""
const TESTS = (("is not empty", :full), ("isn't empty", :full), ("is empty", :empty),
               ("is not between", :outside), ("isn't between", :outside), ("not between", :outside),
               ("is between", :between), ("between", :between),
               ("is before", :before), ("before", :before), ("is after", :after), ("after", :after),
               ("is not", :isnt), ("isn't", :isnt), ("is", :is),
               ("has no", :lacks), ("doesn't have", :lacks), ("does not have", :lacks), ("lacks", :lacks),
               ("has", :has), ("contains", :has), ("starts with", :starts), ("ends with", :ends),
               ("!=", :isnt), ("≠", :isnt), ("==", :is), (">=", :ge), ("≥", :ge), ("<=", :le), ("≤", :le),
               ("=", :is), (">", :gt), ("<", :lt))

"How each test reads, as a filter writes it"
const TEST_WORDS = Dict(:full => "is not empty", :empty => "is empty", :is => "is", :isnt => "is not", :has => "has",
                        :lacks => "has no", :starts => "starts with", :ends => "ends with",
                        :gt => ">", :lt => "<", :ge => ">=", :le => "<=", :between => "between", :outside => "not between",
                        :before => "before", :after => "after")

"True when `test` looks for two values: the ends of a range"
isrange(test::Symbol) = test in (:between, :outside)

"The two ends of the range `text`: `10 and 20`, `10 to 20` or `10..20`. One or none when it doesn't have two."
ends_of(text::AbstractString) = String[String(strip(x, '"')) for x in strip.(split(text, r"\s+and\s+|\s+to\s+|\.\."i, limit=2)) if !isempty(x)]

"What a condition with `test` says after its test, to look for `values`"
said(test::Symbol, values) = test in (:is, :isnt) ? listed(values) : isrange(test) ? join(values, " and ") : isempty(values) ? "" : values[1]

"A condition of a filter, read against the names of the columns"
struct Condition
  text::String           # as it's written
  column::Int            # the column that it tests, or 0 when it has a problem
  test::Symbol           # like :is or :gt
  values::Vector{String} # what the test looks for
  problem::String        # why the filter can't use it, in words, or ""
end

"True when `c` is a character that a test made of marks, like >=, starts with"
ismark(c::Char) = c in "=!<>≠≥≤"

"The test at the start of `text`, and what's after it, or nothing when `text` doesn't start with a test"
test_at(text::AbstractString) = begin
  low = lowercase(text)
  for (words, test) in TESTS
    startswith(low, words) || continue
    rest = text[nextind(text, 0, length(words) + 1):end]
    # A test in words ends where its word does: `is` isn't the start of `island`
    ismark(words[1]) || isempty(rest) || isspace(rest[1]) || continue
    return (test, String(strip(rest)))
  end
  nothing
end

"The column whose name is `name`, or 0. Capitals don't count."
column_of(name::AbstractString, names) = something(findfirst(n -> lowercase(strip(n)) == lowercase(strip(name)), names), 0)

"The condition `text` as it reads with a test and what's after it, with the column called `name`"
make(text, name, column, test, rest) = begin
  if test in (:empty, :full)
    isempty(rest) || return Condition(text, 0, test, String[], "“$(text)” has more after “$(TEST_WORDS[test])” than it needs.")
    return Condition(text, column, test, String[], "")
  end
  values = test in (:is, :isnt) ? values_in(rest) : isrange(test) ? ends_of(rest) :
    (v = values_in(rest); length(v) == 1 ? v : [String(strip(rest, '"'))])
  isempty(values) && return Condition(text, 0, test, String[], "“$(text)” doesn't say what to look for.")
  isrange(test) && length(values) < 2 && return Condition(text, 0, test, String[], "“$(text)” needs two values, like between 10 and 20.")
  Condition(text, column, test, values, "")
end

"""
The condition `text` read against `names`, the names of the columns. It
starts with the name of a column. Of the names that it starts with, the
longest is the one, so `Total tax > 5` tests the column `Total tax` and not
`Total`.
"""
condition(text::AbstractString, names) = begin
  text = String(strip(text))
  low = lowercase(text)
  # The names that the text starts with, longest first
  starts = sort!([c for c in eachindex(names) if !isempty(strip(names[c])) && startswith(low, lowercase(strip(names[c])))],
                 by=c -> -length(strip(names[c])))
  for c in starts
    rest = text[nextind(text, 0, length(strip(names[c])) + 1):end]
    (isempty(rest) || isspace(rest[1]) || ismark(rest[1])) || continue
    found = test_at(String(strip(rest)))
    found === nothing && continue
    return make(text, names[c], c, found...)
  end
  # The column has no name that the text starts with. The test says where its name ends.
  for (i, _) in pairs(text)
    i == 1 || isspace(text[prevind(text, i)]) || ismark(text[i]) || continue
    found = test_at(text[i:end])
    found === nothing && continue
    name = String(strip(text[1:prevind(text, i)]))
    isempty(name) && return Condition(text, 0, found[1], String[], "“$(text)” doesn't name a column.")
    return Condition(text, 0, found[1], String[], "No column is called “$(name)”.")
  end
  Condition(text, 0, :none, String[], "“$(text)” has no test, like is, has or >.")
end

"True when two cells are the same: the same words, or the same number"
alike(a::AbstractString, b::AbstractString) = begin
  lowercase(strip(a)) == lowercase(strip(b)) && return true
  x = number(a)
  x === nothing && return false
  y = number(b)
  y !== nothing && x[1] == y[1]
end

"""
How the cell `a` compares with `b`: -1 when it comes first, 1 when it comes
after, and 0 when they're the same. Two numbers compare as numbers. Anything
else compares in the order of the alphabet, so dates written as 2026-11-21 go
in the order of their days.
"""
compare(a::AbstractString, b::AbstractString) = begin
  x, y = number(a), number(b)
  x !== nothing && y !== nothing && return cmp(x[1], y[1])
  cmp(lowercase(strip(a)), lowercase(strip(b)))
end

"True when the cell `cell` meets the condition `c`"
meets(c::Condition, cell::AbstractString) = begin
  t = c.test
  t == :empty && return isempty(strip(cell))
  t == :full && return !isempty(strip(cell))
  t == :is && return any(v -> alike(cell, v), c.values)
  t == :isnt && return !any(v -> alike(cell, v), c.values)
  low, v = lowercase(cell), lowercase(c.values[1])
  t == :has && return occursin(v, low)
  t == :lacks && return !occursin(v, low)
  t == :starts && return startswith(lstrip(low), v)
  t == :ends && return endswith(rstrip(low), v)
  isempty(strip(cell)) && return false   # an empty cell is no number, and no date
  if isrange(t)
    lo, hi = compare(c.values[1], c.values[2]) <= 0 ? (c.values[1], c.values[2]) : (c.values[2], c.values[1])
    inside = compare(cell, lo) >= 0 && compare(cell, hi) <= 0
    return t == :between ? inside : !inside
  end
  o = compare(cell, c.values[1])
  t in (:gt, :after) ? o > 0 : t in (:lt, :before) ? o < 0 : t == :ge ? o >= 0 : o <= 0
end

"Pre-parsed condition for fast evaluation across many rows without re-lowercasing or re-parsing bounds."
struct CompiledCondition
  column::Int
  test::Symbol
  low::String
  num::Union{Nothing,Float64}
  lo_low::String
  lo_num::Union{Nothing,Float64}
  hi_low::String
  hi_num::Union{Nothing,Float64}
  words::Set{String}
  nums::Set{Float64}
end

compile_condition(c::Condition) = begin
  t = c.test
  if t == :is || t == :isnt
    words = Set{String}(lowercase(strip(v)) for v in c.values)
    nums = Set{Float64}()
    for v in c.values
      n = number(v)
      n === nothing || push!(nums, n[1])
    end
    return CompiledCondition(c.column, t, "", nothing, "", nothing, "", nothing, words, nums)
  elseif isrange(t)
    lo, hi = compare(c.values[1], c.values[2]) <= 0 ? (c.values[1], c.values[2]) : (c.values[2], c.values[1])
    ln, hn = number(lo), number(hi)
    return CompiledCondition(c.column, t, "", nothing, lowercase(strip(lo)), ln === nothing ? nothing : ln[1],
                             lowercase(strip(hi)), hn === nothing ? nothing : hn[1], Set{String}(), Set{Float64}())
  elseif t in (:has, :lacks, :starts, :ends)
    return CompiledCondition(c.column, t, lowercase(c.values[1]), nothing, "", nothing, "", nothing, Set{String}(), Set{Float64}())
  elseif t in (:gt, :lt, :ge, :le, :after, :before)
    n = number(c.values[1])
    return CompiledCondition(c.column, t, lowercase(strip(c.values[1])), n === nothing ? nothing : n[1],
                             "", nothing, "", nothing, Set{String}(), Set{Float64}())
  end
  CompiledCondition(c.column, t, "", nothing, "", nothing, "", nothing, Set{String}(), Set{Float64}())
end

compare_to(cell::AbstractString, cnum::Union{Nothing,Float64}, target_num::Union{Nothing,Float64}, target_low::String) = begin
  cnum !== nothing && target_num !== nothing && return cmp(cnum, target_num)
  cmp(lowercase(strip(cell)), target_low)
end

meets(c::CompiledCondition, cell::AbstractString) = begin
  t = c.test
  t == :empty && return isempty(strip(cell))
  t == :full && return !isempty(strip(cell))
  if t == :is || t == :isnt
    matched = lowercase(strip(cell)) in c.words
    if !matched && !isempty(c.nums)
      n = number(cell)
      matched = n !== nothing && n[1] in c.nums
    end
    return t == :is ? matched : !matched
  end
  if t == :has || t == :lacks || t == :starts || t == :ends
    low = lowercase(cell)
    t == :has && return occursin(c.low, low)
    t == :lacks && return !occursin(c.low, low)
    t == :starts && return startswith(lstrip(low), c.low)
    return endswith(rstrip(low), c.low)
  end
  isempty(strip(cell)) && return false
  cn = number(cell)
  cnum = cn === nothing ? nothing : cn[1]
  if isrange(t)
    inside = compare_to(cell, cnum, c.lo_num, c.lo_low) >= 0 && compare_to(cell, cnum, c.hi_num, c.hi_low) <= 0
    return t == :between ? inside : !inside
  end
  o = compare_to(cell, cnum, c.num, c.low)
  t in (:gt, :after) ? o > 0 : t in (:lt, :before) ? o < 0 : t == :ge ? o >= 0 : o <= 0
end

"""
`items` in the order of their cells, which `cell(item)` gives. With `numbers`,
the cells that are numbers go in the order of their numbers, and come before
the rest. `down` puts them the other way round. Empty cells go last
whichever way. Items whose cells are the same keep their order.
"""
ordered(items, cell, numbers::Bool, down::Bool) = begin
  blank = [x for x in items if isempty(strip(cell(x)))]
  full = [x for x in items if !isempty(strip(cell(x)))]
  if numbers
    found = [(x, number(cell(x))) for x in full]
    counted = sort!([(x, n[1]) for (x, n) in found if n !== nothing], by=last, rev=down)
    words = sort!([(x, lowercase(cell(x))) for (x, n) in found if n === nothing], by=last, rev=down)
    return [first.(counted); first.(words); blank]
  end
  keys = [lowercase(cell(x)) for x in full]
  perm = sortperm(keys, rev=down)
  [full[perm]; blank]
end

"Cell `c` of `row`. A row that's too short for it has an empty one there."
cell_of(row, c::Int) = c <= length(row) ? row[c] : ""

"""
What the filter `f` shows of `rows`. The first row has the names of the
columns, and `numbers` says which columns hold numbers. It has:

- `conditions`: each `where` line, read against the names
- `rows`: the places in `rows` of the rows that meet every condition, in the order that they show in
- `columns`: the columns that show, in their order
- `sorted`: the column that the rows are in the order of, or 0
- `problems`: what the block asks for that it can't do, in words

A condition with a problem leaves the rows as they are.
"""
subset(f::Filter, rows, numbers) = begin
  names = isempty(rows) ? String[] : rows[1]
  conditions = [condition(c, names) for c in f.conditions]
  good = CompiledCondition[compile_condition(c) for c in conditions if isempty(c.problem)]
  keep = isempty(good) ? collect(2:length(rows)) : [r for r in 2:length(rows) if all(c -> meets(c, cell_of(rows[r], c.column)), good)]
  problems = String[c.problem for c in conditions if !isempty(c.problem)]
  sorted = isempty(f.sort) ? 0 : column_of(f.sort, names)
  isempty(f.sort) || sorted > 0 || push!(problems, "No column is called “$(f.sort)”, so the rows aren't sorted.")
  sorted > 0 && (keep = ordered(keep, r -> cell_of(rows[r], sorted), get(numbers, sorted, false), down(f)))
  shown = [column_of(n, names) for n in f.show]
  for (n, c) in zip(f.show, shown)
    c == 0 && push!(problems, "No column is called “$(n)”, so it doesn't show.")
  end
  columns = unique(filter(>(0), shown))
  isempty(columns) && (columns = collect(eachindex(names)))
  (conditions=conditions, rows=keep, columns=columns, sorted=sorted, problems=problems)
end

# --- what a click on a column writes ---------------------------------------------------------

"The place among the conditions of `f` of the first one that tests column `c` of `names` with `test`, or 0"
condition_for(f::Filter, names, c::Int, test::Symbol) = begin
  k = findfirst(t -> (x = condition(t, names); x.column == c && x.test == test), f.conditions)
  something(k, 0)
end

"""
Make the condition of `f` that tests column `c` of `names` with `test` look
for `values`: change it, add it, or take it away when `values` is empty. It
changes the first such condition, and leaves the others as they are.
"""
look_for!(f::Filter, names, c::Int, test::Symbol, values) = begin
  k = condition_for(f, names, c, test)
  values = filter(!isempty, [String(strip(v)) for v in values])
  line = names[c] * " " * TEST_WORDS[test] * " " * said(test, values)
  if isempty(values)
    k > 0 && deleteat!(f.conditions, k)
  elseif k > 0
    f.conditions[k] = line
  else
    push!(f.conditions, line)
  end
  f
end

"The values that the condition of `f` that tests column `c` of `names` with `test` looks for, or none"
looked_for(f::Filter, names, c::Int, test::Symbol) = begin
  k = condition_for(f, names, c, test)
  k == 0 ? String[] : condition(f.conditions[k], names).values
end

# --- the field of a column's menu ------------------------------------------------------------
#
# The menu of a column has a field for a condition on that column, and a
# drop-down beside it that chooses the test. The view puts the two together as
# words, like `> 100`, `is not red`, `starts with A` or `is empty`, and the
# functions here read them. Words by themselves keep the rows whose cell has
# them. The field shows and changes one condition: the first that tests the
# column. When the menu also ticks values, the field leaves the `is` condition
# of the ticks alone, until the field itself asks for `is`: then its values
# are the ones ticked.

"The place among the conditions of `f` of the one that the field of column `c` of `names` shows, or 0. `ticks` is true when the column's menu ticks values."
field_condition(f::Filter, names, c::Int, ticks::Bool) =
  something(findfirst(t -> (x = condition(t, names); x.column == c && !(ticks && x.test == :is)), f.conditions), 0)

"The words that the field shows for the condition `text`: its test and what the test looks for, or the words alone for `has`"
field_words(text::AbstractString, names) = begin
  x = condition(text, names)
  x.test == :has && return join(x.values, ", ")
  x.test in (:empty, :full) && return TEST_WORDS[x.test]
  TEST_WORDS[x.test] * " " * said(x.test, x.values)
end

"The condition that the words `words` in the field of the column called `name` make, or \"\" when they don't make one yet"
field_line(name::AbstractString, words::AbstractString) = begin
  words = String(strip(words))
  isempty(words) && return ""
  found = test_at(words)
  found === nothing && return "$name has $words"
  test, rest = found
  test in (:empty, :full) ? (isempty(rest) ? "$name $(TEST_WORDS[test])" : "$name has $words") :
    isempty(rest) ? "" : "$name $(TEST_WORDS[test]) $rest"
end

"""
Make the condition of `f` that the field of column `c` of `names` shows be the
one that `words` make. An empty field takes it away. `f` stays as it is when
the condition says the same already, though it's written another way. When
the menu ticks values, the ticks make the `is` condition: words like `= 1041`
tick those values only. `was` are the words that the field had before, so
that the field takes back the `is` condition that it made.
"""
ask_for!(f::Filter, names, c::Int, words::AbstractString, ticks::Bool; was::AbstractString="") = begin
  isis(words) = (l = field_line(names[c], words); !isempty(l) && condition(l, names).test == :is)
  k = ticks && isis(was) ? condition_for(f, names, c, :is) : field_condition(f, names, c, ticks)
  line = field_line(names[c], words)
  if ticks && isis(words)
    k > 0 && condition(f.conditions[k], names).test != :is && deleteat!(f.conditions, k)
    return look_for!(f, names, c, :is, condition(line, names).values)
  end
  if isempty(line)
    k > 0 && deleteat!(f.conditions, k)
  elseif k == 0
    push!(f.conditions, line)
  else
    was, now = condition(f.conditions[k], names), condition(line, names)
    (was.column, was.test, was.values) == (now.column, now.test, now.values) || (f.conditions[k] = line)
  end
  f
end

"""
Put the rows of `f` in the order of column `c` of `names`, or the other way
round with `down`. `numbers` says whether the column holds numbers, which
chooses the words. With `c` 0, the rows go back to the table's order.
"""
sort_by!(f::Filter, names, c::Int, down::Bool, numbers::Bool) = begin
  f.sort = c == 0 ? "" : names[c]
  f.way = c == 0 || !down ? "" : numbers ? "largest first" : "Z to A"
  f
end

"Show every column of `names` that shows now but column `c`"
hide!(f::Filter, names, c::Int, shown) = (f.show = [names[k] for k in shown if k != c]; f)

"""
Show column `c` of `names` again. `shown` are the columns that show now, in
their order. It goes before the first of them that comes after it in the
table. When every column then shows in the table's order, `f` needs no `show` line.
"""
unhide!(f::Filter, names, c::Int, shown) = begin
  cols = collect(Int, shown)
  c in cols && return f
  insert!(cols, something(findfirst(>(c), cols), length(cols) + 1), c)
  f.show = cols == collect(eachindex(names)) ? String[] : [names[k] for k in cols]
  f
end

"""
What the filter shows, in words, for `n` rows of `total`: `12 of 340 rows`, or
`340 rows` when every row shows
"""
summary(n::Int, total::Int; more::Bool=false) = begin
  commas(n) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ",")
  every = more ? "the first $(commas(total)) rows" : "$(commas(total)) row$(total == 1 ? "" : "s")"
  n == total ? every : "$(commas(n)) of $every"
end
