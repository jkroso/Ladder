# The view of a `filter` block: the rows of a table that meet its conditions
#
# A code block in the language `filter` shows only the rows of a table that
# meet its conditions: the rows of a CSV file, of a JSON file or of a table of
# the page. filter.jl says how the block is written. The top of the block
# names where the rows come from and says how many show. Its Save button
# writes the rows that show into a new file.
#
# Each condition is a chip with an × that takes it away. The chips are in the
# top, after the count of rows, while they fit, and the rest go on rows under
# it. A chip whose condition the filter can't use is in the accent colour, and
# the line under the chips says why. When the block hides some columns, a chip
# in the top, just after the count of rows, says how many, and its × shows them
# again. A click on the chip lists the hidden columns, and a click on one of
# them shows it again.
#
# The rows show as a table. A click on a heading opens a menu, as it does in a
# CSV file's table. It puts the rows in the order of that column, and ticks the
# values to show. Its field takes a condition on the column: words that the
# cells must have, or a test like `> 100` or `starts with A`. A column of
# numbers has the field too, under its ticks. The menu can also hide the column. Each choice goes into the block's lines, so the
# file holds the whole filter, and ⌘Z takes it back. Esc in the menu puts back
# the lines that the block had when the menu opened.
#
# The table shows its first FILTER_ROWS rows. A line under them says how many
# more there are, and a click on it shows them all. Only the rows in the window
# are made, so a long table costs no more to draw than a short one. A table
# that's wider than the page scrolls sideways: two fingers that move sideways,
# or the wheel with ⇧ held.
#
# A filter reads a table of the page that's above it. A chart can draw the rows
# that a filter shows: they're a table of the page, under the heading that the
# block is under. Save writes the rows that show to a file that you choose: a
# CSV file, or a JSON file that has each thing as the file had it, when the
# rows came from a JSON file. Ladder reads a file once, and again when it
# changes on the disk.
#
# The chevron at the left of the top hides the rows, and the block shows only
# its top. Its lines then have `collapsed: yes`, so the page keeps it that way.
# A load block that went wrong still says why under its top.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe detach! window_of focus with_theme handled draw ui rect popup! close_popup! show_tooltip! hide_tooltip! ishovered cursor redraw_in! MouseScroll TextInput Icon click_starts! click_ends! popups
@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid" problem
@use "../files/pictures" natural
@use "../html" escape
@use "../html_runtime" wrap_live
@use "../markdown" words
@use "./sheet" shown
@use "./csv" => Csvs
@use "../files/database" => Databases
@use "../trace/logs" => Logs
@use "./filter" => Filters
@use "./save" => Saves
@use "github.com/jkroso/JSON.jl" JSONObject JSONNumber json_value write_json
@use Colors: @colorant_str, RGBA
@use "../base" exports...
@use "./csv_view" exports...
@use "./json_view" exports...
@use "./load_view" exports...
@use "./rows_from" exports...
@use "../page/page_extras" save_panel

export CHIP_H, HIDDEN_KEY, KIND_KEY, FilterKind, KindMenu, KindPick, column_kinds, filter_kind, filter_field_to, menu_words!, HiddenMenu, HiddenPick, ChipCross, FILTER_COLUMNS, FILTER_KEY, FILTER_ROWS, FilterChip, FilterFound,
       FilterGrid, FilterHead, FilterMenu, FilterMore, FilterPick, chip_problem, chip_width,
       close_filter_menu!, filter_cell, chip_rows, hidden_columns, filter_field, filter_files,
       filter_found, filter_grid, filter_html, filter_page_table, filter_shown!, filter_subset,
       filter_table, filter_values, filter_widths!, filter_need, has_field, json_cell, json_cells!, json_filter_rows,
       json_first_list, json_line, json_table, json_things, no_rows, page_filter_rows, union_filter_rows, rows_to_show,
       save_name, save_rows, iscollapsed, toggle_collapsed!

const FILTER_ROWS = 30              # the rows that a filter shows until you ask for the rest
const FILTER_COLUMNS = 60           # the most columns that the things of a JSON file make
const FILTER_KEY = :filter_column   # the key of the menu of a filter's column
const HIDDEN_KEY = :filter_hidden   # the key of the list of a filter's hidden columns
const KIND_KEY = :filter_kind       # the key of the list of the kinds of condition, under the drop-down of a column's menu
const CHIP_H = 24px                 # how tall a condition is, at the top of a filter
push!(BLOCK_ICONS, "funnel", "x", "download", "eye-slash", "eye", "plus", "chevron-down", "chevron-right", "check")

"No rows, and why"
no_rows(problem; name="", path="") = FilterRows(Vector{String}[], Bool[], Any[], name, path, false, problem)

# What's known of each file that a filter reads: when it last changed, how big it was then, and its rows, for each `at`
const filter_files = Dict{Tuple{String,String},Tuple{Float64,Int,FilterRows}}()
const filter_file_ticks = Dict{Tuple{String,String},Int}()
const filter_file_tick = Ref(0)
const MOST_FILTER_FILES = 8

"True when the file at `path` is one that a filter reads: a CSV file, a TSV file, a JSON file, a JSONL/NDJSON log file or a SQLite database"
isfilterable(path) = (x = lowercase(splitext(path)[2]); x in TABLES || x in JSONS || x in DATABASES || x in Logs.LOGS)

"""
The rows of the file at `path`, for a filter. `at` says where the list is in
a JSON file, and `name` is what the block calls the file. The file is read
once, and again when it changes on the disk.
"""
filter_file(path, at; name=basename(path)) = begin
  isfile(path) || return no_rows("Ladder can't find the file $name.", name=name, path=path)
  s = stat(path)
  ext = lowercase(splitext(path)[2])
  json, db, log = ext in JSONS, ext in DATABASES, ext in Logs.LOGS
  # A database changes in its log first, so its time of change is the log's when that's later
  when, size = db ? Databases.changed(path) : Float64(s.mtime), Int(s.size)
  key = (path, json || db ? String(strip(at)) : "")
  kept = get(filter_files, key, nothing)
  if kept !== nothing && kept[1] == when && kept[2] == size
    filter_file_ticks[key] = (filter_file_tick[] += 1)
    return kept[3]
  end
  table_reads[] += 1   # what's worked out from the file is worked out again
  # Drop cached filter results pointing at superseded rows for this path
  filter!(kv -> kv.first[1] != path, filter_found)
  rows = json ? json_filter_rows(path, at; name) : db ? db_filter_rows(path, at; name) : log ? log_filter_rows(path; name) : begin
    t = Csvs.load(path, most=FILE_ROWS, upto=FILE_BYTES)
    isempty(t.problem) ? FilterRows(t.rows, t.numbers, Any[], name, path, t.more, "") : no_rows(t.problem, name=name, path=path)
  end
  filter_files[key] = (when, size, rows)
  filter_file_ticks[key] = (filter_file_tick[] += 1)
  while length(filter_files) > MOST_FILTER_FILES
    oldest = argmin(k -> get(filter_file_ticks, k, 0), [k for k in keys(filter_files) if k != key])
    delete!(filter_files, oldest)
    delete!(filter_file_ticks, oldest)
  end
  rows
end

"The rows of the `.jsonl`/`.ndjson` log file at `path`, flattened into columns for a filter."
log_filter_rows(path; name=basename(path)) = begin
  idx = Logs.load_logs(path)
  isempty(idx.problem) || return no_rows(idx.problem, name=name, path=path)
  rows = Logs.logs_table(idx; limit=FILE_ROWS)
  FilterRows(rows, Csvs.numbers(rows), Any[], name, path, length(idx.entries) > FILE_ROWS, "")
end

"""
The rows of the table `at` of the SQLite database at `path`, or of its first
table when `at` is empty. A view's rows come the same way.
"""
db_filter_rows(path, at; name=basename(path)) = begin
  Databases.isdatabase(path) || return no_rows("Ladder can't read $name as a SQLite database.", name=name, path=path)
  things = try Databases.tables(path) catch err; return no_rows("Ladder can't read $name: $(Databases.problem(err))", name=name, path=path) end
  isempty(things) && return no_rows("$name has no tables.", name=name, path=path)
  table = String(strip(at))
  if isempty(table)
    table = things[1].name
  elseif !any(t -> t.name == table, things)
    return no_rows("$name has no table called $table. Its tables are $(join((t.name for t in things), ", ")).", name=name, path=path)
  end
  got = Databases.rows(path, table; most=FILE_ROWS)
  isempty(got.problem) || return no_rows("Ladder can't read $table from $name: $(got.problem)", name=name, path=path)
  FilterRows(got.rows, Csvs.numbers(got.rows), Any[], name, path, got.more, "")
end

# What each query block last got from its database: the time the database had changed, and the rows, for each database and SQL
const query_files = Dict{Tuple{String,String},Tuple{Float64,FilterRows}}()

"""
The rows that the SQL `sql` gives from the SQLite database at `path`. Ladder
asks the database once, and again when it changes. It only reads the
database, so SQL that would change it gets a problem that says so.
"""
query_file(path, sql; name=basename(path)) = begin
  isfile(path) || return no_rows("Ladder can't find the database $name.", name=name, path=path)
  Databases.isdatabase(path) || return no_rows("Ladder can't read $name as a SQLite database.", name=name, path=path)
  when = Databases.changed(path)
  key = (path, sql)
  kept = get(query_files, key, nothing)
  kept !== nothing && kept[1] == when && return kept[2]
  got = Databases.asked(path, sql; most=FILE_ROWS)
  rows = isempty(got.problem) ? FilterRows(got.rows, Csvs.numbers(got.rows), Any[], name, path, got.more, "") :
                                no_rows(query_problem(got.problem, name), name=name, path=path)
  length(query_files) >= MOST_FILTER_FILES && empty!(query_files)
  query_files[key] = (when, rows)
  rows
end

"What a query block says when SQLite refused its SQL, in `problem`"
query_problem(problem, name) =
  occursin("readonly", problem) || occursin("read-only", problem) ? "Ladder only reads $name, so a query can't change it." :
  "SQLite can't run this query on $name: $problem."

"The rows of the JSON file at `path`: a row for each thing in the list that `at` names"
json_filter_rows(path, at; name=basename(path)) = begin
  filesize(path) <= MOST_JSON || return no_rows("The file $name is too big for Ladder to read.", name=name, path=path)
  root = try
    json_value(read(path))
  catch
    return no_rows("Ladder can't read $name as JSON.", name=name, path=path)
  end
  things, problem = json_things(root, at)
  isempty(problem) || return no_rows(problem, name=name, path=path)
  isempty(things) && return no_rows("The list in $name has nothing in it.", name=name, path=path)
  rows = json_table(things)
  FilterRows(rows, Csvs.numbers(rows), things, name, path, false, "")
end

"""
The first list in `root` whose items are mostly objects, looking at the top
level first and then a level further in each time. Without one, it's the first
list, or `root` itself when it holds no list.
"""
json_first_list(root) = begin
  root isa Vector{Any} && return root
  level, first = Any[root], nothing
  while !isempty(level)
    for v in level
      v isa Vector{Any} || continue
      first === nothing && (first = v)
      !isempty(v) && 2count(x -> x isa JSONObject, v) > length(v) && return v
    end
    level = Any[x for v in level if json_holder(v) for (_, x) in json_items(v) if json_holder(x)]
  end
  something(first, root)
end

"""
The things that a filter of a JSON file has a row for, and why there are none
or "". They're the items of the list that `at` names, as keys with dots
between them, like data.orders. A number in `at` is the place of an item in its
list, counting from 0. Without `at`, they're the items of `json_first_list`.
An object whose values are all objects has a row for each of them, with a
column called key for its key. Any other object is one row.
"""
json_things(root, at) = begin
  at = String(strip(at))
  value = isempty(at) ? json_first_list(root) : root
  for step in (isempty(at) ? String[] : strip.(split(at, '.')))
    if value isa JSONObject && (k = findfirst(==(step), value.keys)) !== nothing
      value = value.values[k]
    elseif value isa Vector{Any} && (n = tryparse(Int, step)) !== nothing && 0 <= n < length(value)
      value = value[n+1]
    else
      return Any[], "The file has nothing at “$(at)”."
    end
  end
  value isa Vector{Any} && return value, ""
  if value isa JSONObject && !isempty(value.values) && all(x -> x isa JSONObject, value.values)
    return Any[JSONObject(["key"; o.keys], Any[k; o.values]) for (k, o) in zip(value.keys, value.values)], ""
  end
  Any[value], ""
end

"""
The rows of a table of `things`: the names of the columns, then a row for each
thing. Each key of a thing is a column, and so is each key of an object in it,
with a dot between the keys: customer.name. A thing that isn't an object has a
column called value.
"""
json_table(things) = begin
  names, place = String[], Dict{String,Int}()
  cells = [json_cells!(Dict{Int,String}(), names, place, "", x, 0) for x in things]
  rows = Vector{String}[names]
  append!(rows, [[get(row, c, "") for c in eachindex(names)] for row in cells])
end

"Put the cells of `x` into `row`, with the name of each one's column after `prefix`"
json_cells!(row, names, place, prefix, x, depth) = begin
  if x isa JSONObject && !isempty(x.keys) && depth < 4
    for (k, v) in zip(x.keys, x.values)
      json_cells!(row, names, place, isempty(prefix) ? k : prefix * "." * k, v, depth + 1)
    end
    return row
  end
  name = isempty(prefix) ? "value" : prefix
  c = get(place, name, 0)
  if c == 0
    length(names) >= FILTER_COLUMNS && return row
    push!(names, name)
    c = place[name] = length(names)
  end
  row[c] = json_cell(x)
  row
end

"What a JSON value shows as in a cell: a string as its text, null as nothing, a list of words with commas between them, and anything else as JSON on one line"
json_cell(x::AbstractString) = String(x)
json_cell(x::JSONNumber) = x.text
json_cell(x::Bool) = string(x)
json_cell(::Nothing) = ""
json_cell(x) = x isa Vector{Any} && !any(json_holder, x) ? join((json_cell(y) for y in x), ", ") : json_line(x)

"`x` as JSON on one line"
json_line(x) = replace(sprint(write_json, x, 0), r",\n\s*" => ", ", r"\n\s*" => "")

"Union rows from multiple `(source_name, rows)` tables, aligning matching columns case-insensitively and adding a `Source` column when not already present."
union_filter_rows(sources::Vector{Tuple{String,Vector{Vector{String}}}}) = begin
  has_source = any(s -> !isempty(s[2]) && any(h -> lowercase(strip(h)) == "source", s[2][1]), sources)
  headers = has_source ? String[] : String["Source"]
  col_idx = Dict{String,Int}(lowercase(h) => i for (i, h) in enumerate(headers))
  for (_, rows) in sources
    isempty(rows) && continue
    for h in rows[1]
      k = lowercase(strip(h))
      isempty(k) && continue
      if !haskey(col_idx, k)
        push!(headers, String(strip(h)))
        col_idx[k] = length(headers)
      end
    end
  end
  out = Vector{String}[headers]
  ncols = length(headers)
  for (sname, rows) in sources
    length(rows) <= 1 && continue
    src_map = [get(col_idx, lowercase(strip(h)), 0) for h in rows[1]]
    for r in 2:length(rows)
      merged = fill("", ncols)
      has_source || (merged[1] = sname)
      row = rows[r]
      for (c, dest) in enumerate(src_map)
        (dest > 0 && c <= length(row)) && (merged[dest] = row[c])
      end
      push!(out, merged)
    end
  end
  FilterRows(out, Csvs.numbers(out), Any[], "$(length(sources)) tables", "", false, "")
end

"""
The rows of the table of the page that a filter reads: the one under the
heading that `from` names, a comma-separated union of tables/files (like
`from: PCB BOM, Enclosure Parts`), or the nearest one above line `line`.
`tables` are the page's tables that are above the filter.
"""
page_filter_rows(e, spec::Filters.Filter, tables, line) = begin
  from = String(strip(spec.from))
  k = isempty(from) ? something(findlast(t -> t.last < line, tables), 0) : something(named_table(e, tables, from), 0)
  if k == 0 && !isempty(from) && occursin(',', from)
    parts = Filters.values_in(from)
    if length(parts) > 1
      sources = Tuple{String,Vector{Vector{String}}}[]
      for part in parts
        if isfilterable(part)
          path = abspath(docdir(e), expanduser(part))
          d = filter_file(path, spec.at; name=basename(path))
          isempty(d.problem) || return d
          push!(sources, (basename(path), d.rows))
        else
          j = named_table(e, tables, part)
          j === nothing && return no_rows("There's no file called $part beside this page, and no table called “$(part)” above this block.")
          t = tables[j]
          rows = t.headed ? t.rows : [[["Name", "Value"]]; t.rows]
          wide = maximum(length, rows)
          rows = [[r; fill("", wide - length(r))] for r in rows]
          push!(sources, (part, rows))
        end
      end
      return union_filter_rows(sources)
    end
  end
  k == 0 && return no_rows(isempty(from) ?
    "Name a CSV or JSON file with a line like “from: orders.csv”, or put a table over this block." :
    "There's no file called $from beside this page, and no table called “$(from)” above this block.")
  t = tables[k]
  rows = t.headed ? t.rows : [[["Name", "Value"]]; t.rows]   # a sheet's rows have no names
  wide = maximum(length, rows)
  rows = [[r; fill("", wide - length(r))] for r in rows]
  FilterRows(rows, Csvs.numbers(rows), Any[], isempty(t.under) ? "The table above" : t.under, "", false, "")
end

"What a filter shows of `d`, its rows: the names of the columns that show, then each row that shows"
filter_table(d::FilterRows, s) = [[Filters.cell_of(d.rows[r], c) for c in s.columns] for r in [1; s.rows]]

"What a filter shows: the rows that it reads, and what it shows of them"
mutable struct FilterFound
  data::FilterRows
  subset::Any   # what Filters.subset gives, or nothing when there are no rows
  table::Any    # the rows that show, as a table of the page. It's made when a chart first asks for it.
end

# A FilterFound comes apart into its rows and what it shows of them: `d, s = filter_shown!(v)`
Base.iterate(x::FilterFound, i=1) = i == 1 ? (x.data, 2) : i == 2 ? (x.subset, 3) : nothing

# What each filter of a file showed last: the rows of the file then, and what showed. By the file and the block's lines.
const filter_found = Dict{Tuple{String,Vector{String}},Tuple{FilterRows,FilterFound}}()

"""
What the filter in `lines`, on line `line`, shows. `tables` are the page's
tables. A filter of a file is worked out again only when its lines or the file
change, so typing in another part of the page costs it nothing. A file of
100,000 rows takes about a tenth of a second. With `load`, it's a load block,
whose `from` can be a web address. Its rows are then the copy of what that
address last gave.
"""
filter_subset(e, lines, tables, line; load=false, sql=false) = begin
  spec = Filters.query(lines; sql)
  from = String(strip(spec.from))
  found(data) = FilterFound(data, isempty(data.problem) ? Filters.subset(spec, data.rows, data.numbers) : nothing, nothing)
  if sql
    isempty(from) && return found(no_rows("Name a database with a line like “from: shop.db”."))
    path = abspath(docdir(e), expanduser(from))
    name = basename(path)
    lowercase(splitext(path)[2]) in DATABASES || return found(no_rows("A query reads a SQLite database, and $name isn't one.", name=name, path=path))
    isempty(spec.sql) && return found(no_rows("Write the SQL under the from line, like “select * from orders”.", name=name, path=path))
    data = query_file(path, join(spec.sql, "\n"); name)
    key = (path, String.(lines))
    kept = get(filter_found, key, nothing)
    kept !== nothing && kept[1] === data && return kept[2]
    length(filter_found) > 32 && empty!(filter_found)
    return (filter_found[key] = (data, found(data)))[2]
  elseif Saves.isurl(from)
    load || return found(no_rows("A filter reads a file or a table of the page. To get rows from a server, write load in place of filter at the top of the block."))
    path, name = load_copy(from), Saves.host(from)
    isempty(path) && return found(no_rows("Ladder hasn't loaded the rows from $name yet.", name=name))
  elseif load && isempty(from)
    return found(no_rows("Name a file or a web address with a line like “from: orders.json” or “from: https://example.com/orders”."))
  else
    single_file = isfilterable(from) && (!occursin(',', from) || isfile(abspath(docdir(e), expanduser(from))))
    single_file || return found(page_filter_rows(e, spec, [t for t in tables if t.last < line], line))
    path = abspath(docdir(e), expanduser(from))
    name = basename(path)
  end
  key = (path, String.(lines))
  data = filter_file(path, spec.at; name)
  kept = get(filter_found, key, nothing)
  kept !== nothing && kept[1] === data && return kept[2]
  length(filter_found) > 32 && empty!(filter_found)
  (filter_found[key] = (data, found(data)))[2]
end

"The rows that the filter in `lines`, on line `line`, shows as a table of the page, or nothing when it has none"
filter_page_table(e, lines, tables, line; load=false, sql=false) = begin
  x = filter_subset(e, lines, tables, line; load, sql)
  x.subset === nothing && return nothing
  x.table === nothing && (x.table = filter_table(x.data, x.subset))
  x.table
end

"A condition at the top of a filter. Its × takes it away. With `k` 0, it's the chip that says how many columns are hidden."
@def mutable struct FilterChip <: SemanticUI
  of::Any = nothing
  k::Int = 0
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)   # where it was last drawn, to put its tooltip under it
end
"The × of a chip"
@def mutable struct ChipCross <: SemanticUI
  of::Any = nothing   # the chip
end
"The table of a filter. It scrolls sideways when it's wider than the page."
@def mutable struct FilterGrid <: SemanticUI
  of::Any = nothing
  inside::Any = nothing   # what's in it in this frame: the table, as far to the left as it's scrolled
end
"The heading of a column of a filter's table. A click on it opens the column's menu."
@def mutable struct FilterHead <: SemanticUI
  of::Any = nothing
  column::Int = 1    # the column of the rows that the filter reads
  wide::px = 0px
end
"The menu of a column of a filter's table"
@def mutable struct FilterMenu <: SemanticUI
  of::Any = nothing
end
"A line of that menu: one of the two orders, a value to tick, or the line that hides the column"
@def mutable struct FilterPick <: SemanticUI
  of::Any = nothing
  what::Symbol = :asc   # :asc, :desc, :value or :hide
  value::String = ""
  count::Int = 0
end
"The list that a click on the chip of a filter's hidden columns opens"
@def mutable struct HiddenMenu <: SemanticUI
  of::Any = nothing
end
"A line of that list: a hidden column. A click on it shows the column again."
@def mutable struct HiddenPick <: SemanticUI
  of::Any = nothing
  column::Int = 0   # the column of the rows that the filter reads
end
"The line under a filter's table that says how many rows don't show. A click shows them, or hides them again."
@def mutable struct FilterMore <: SemanticUI
  of::Any = nothing
end

reread!(v::FilterView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  v.spec = spec_of(v)
  v.changed = time()
  v
end

"""
What the filter `v` shows: a FilterFound, with `data`, the rows that it reads,
and `subset`, what it shows of them, or nothing when there are no rows. It's
worked out again when the block, the page or the file changes.
"""
filter_shown!(v::FilterView) = begin
  e = editor(v)
  key = (v.lines, e.buf.version, v.first, table_reads[], sums_run[], page_day(e))
  v.shown !== nothing && v.shown[1] == key && return v.shown[2]
  found = filter_subset(e, v.lines, page_tables(e), v.first; load=v.lang == LOAD, sql=v.lang == QUERY)
  # What's kept of the rows is kept while they're the same
  v.shown !== nothing && v.shown[2] === found || (empty!(v.values); empty!(v.cut))
  v.shown = (key, found)
  found
end

"What the block `v` asks for, from its lines. A query block's lines of SQL go in its `sql`."
spec_of(v::FilterView) = Filters.query(v.lines; sql=v.lang == QUERY)

"Write `f` as the lines of the filter `v`. ⌘Z takes it back."
filter_write!(v::FilterView, f::Filters.Filter; typing=false) = write_block!(v, v.lang, Filters.written(f); typing)

"The text field of a column's menu, for a condition on the column: words that its cells must have, or a test like `> 100`"
filter_field(v::FilterView) = block_part!(v, :field) do
  TextInput(placeholder="Contains…", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"True when the menu of column `c` of `v` has a field, and the drop-down of the kinds of condition: every column of rows that `v` can read"
has_field(v::FilterView, c::Int) = begin
  d = filter_shown!(v).data
  isempty(d.problem) && 1 <= c <= length(d.rows[1])
end

"The second field of a column's menu: the end of a range, after `between 10 and`"
filter_field_to(v::FilterView) = block_part!(v, :field_to) do
  TextInput(placeholder="", font_family=SANS, font_size=13px, look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"The drop-down before the field of a column's menu. It says what kind of condition the field makes, and a click lists the others."
@def mutable struct FilterKind <: SemanticUI
  of::Any = nothing
  test::Symbol = :has   # the test, as Filters reads it: :is, :gt, :between …
end
"The list of the kinds of condition, under the drop-down"
@def mutable struct KindMenu <: SemanticUI
  of::Any = nothing
end
"A kind of condition in that list"
@def mutable struct KindPick <: SemanticUI
  of::Any = nothing
  test::Symbol = :has
  words::String = ""
end

filter_kind(v::FilterView) = block_part!(() -> FilterKind(of=v), v, :kind)

"The kinds of condition for a column of numbers, of dates, or of words: each its test and what the drop-down calls it"
const NUMBER_KINDS = [(:is, "equals"), (:isnt, "is not"), (:gt, "more than"), (:lt, "less than"), (:ge, "at least"), (:le, "at most"),
                      (:between, "between"), (:outside, "not between"), (:empty, "is empty"), (:full, "is not empty")]
const DATE_KINDS = [(:is, "is"), (:isnt, "is not"), (:before, "before"), (:after, "after"), (:le, "on or before"), (:ge, "on or after"),
                    (:between, "between"), (:outside, "not between"), (:empty, "is empty"), (:full, "is not empty")]
const WORD_KINDS = [(:has, "contains"), (:lacks, "doesn't contain"), (:is, "is"), (:isnt, "is not"), (:starts, "starts with"),
                    (:ends, "ends with"), (:empty, "is empty"), (:full, "is not empty")]

"True when the cells of column `c` of `v` are dates, like 2026-11-21: the first 50 that aren't empty are"
date_column(v::FilterView, c::Int) = begin
  d = filter_shown!(v).data
  cells = Iterators.take((x for x in (strip(Filters.cell_of(d.rows[r], c)) for r in 2:length(d.rows)) if !isempty(x)), 50)
  n = 0
  for x in cells
    occursin(r"^\d{4}-\d{2}-\d{2}", x) || return false
    n += 1
  end
  n > 0
end

"The kinds of condition that the drop-down of column `c` of `v` lists"
column_kinds(v::FilterView, c::Int) = begin
  d = filter_shown!(v).data
  get(d.numbers, c, false) ? NUMBER_KINDS : date_column(v, c) ? DATE_KINDS : WORD_KINDS
end

"What the drop-down of column `c` of `v` calls `test`. A test that the column doesn't list keeps its words from another kind of column."
kind_words(v::FilterView, c::Int, test::Symbol) = begin
  for kinds in (column_kinds(v, c), NUMBER_KINDS, WORD_KINDS, DATE_KINDS)
    k = findfirst(x -> x[1] == test, kinds)
    k === nothing || return kinds[k][2]
  end
  Filters.TEST_WORDS[test]
end

"True when the test of the drop-down looks for something, which the field says: all but `is empty` and `is not empty`"
valued(k::FilterKind) = !(k.test in (:empty, :full))

"The marks at the start of a field that choose the kind, as typing `=1041` or `> 100` does"
const KIND_MARKS = r"^\s*(!=|==|>=|<=|[=≠≥≤<>])\s*([^=!<>≠≥≤\s].*)$"

"""
The words of the condition that the menu of `v` makes now: the test of its
drop-down, then what's in its field, or in both its fields for a range. Marks
typed at the start of the field, like `=1041` or `> 100`, choose the kind,
and the field keeps what's after them.
"""
menu_words!(v::FilterView) = begin
  kind, field, to = filter_kind(v), filter_field(v), filter_field_to(v)
  m = match(KIND_MARKS, field.text)
  if m !== nothing
    test = Filters.test_at(m[1])[1]
    date_column(v, v.asking) && (test = get(Dict(:gt => :after, :lt => :before), test, test))
    kind.test = test
    field.text = String(m[2])
    field.cursor = field.anchor = length(field.text)
  end
  valued(kind) || return Filters.TEST_WORDS[kind.test]
  words = String(strip(field.text))
  # Marks with nothing after them yet ask for nothing
  !isempty(words) && Filters.ismark(words[1]) && return words
  isempty(words) && return ""
  if Filters.isrange(kind.test)
    to = String(strip(to.text))
    return isempty(to) ? "" : Filters.TEST_WORDS[kind.test] * " " * words * " and " * to
  end
  Filters.TEST_WORDS[kind.test] * " " * words
end

"How wide the drop-down of `v` is, so that the word `and` under it ends where it ends"
kind_width(v::FilterView) = measure(Face(SANS, "", 13px, colours.ink, false), kind_words(v, v.asking, filter_kind(v).test)) + 16px + 6px + 9px + 2px   # and its line

describe(k::FilterKind) = begin
  v, c = k.of, found_colours()
  w = window_of(k)
  open = w !== nothing && any(p -> p.key == KIND_KEY, popups(w))
  Row(height(28px), (valued(k) ? () : (width(grow=grow),))..., padding(8px, 0px), child_gap=6px, radius(6px), Alignment.Center, name="Kind",
      border(1px, :solid, open ? colours.accent : c.line), background(ishovered(k) || open ? c.pick : c.frame),
    Box(label(kind_words(v, v.asking, k.test), 13px, color=c.ink)), (valued(k) ? () : (Box(width(grow=grow)),))...,
    Icon("chevron-down", size=9px, color=c.dim))
end

cursor(::FilterKind) = :hand
onmouse(::FilterKind, ::MouseMove) = handled
onkey(k::FilterKind, ev::KeyPress{Keys.mouse_left}) = (click_starts!(k, ev); handled)
onkey(k::FilterKind, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> open_kinds!(k, ev.window), k, ev)

"List the kinds of condition under the drop-down `k`, or close the list when it's open"
open_kinds!(k::FilterKind, w) = begin
  v = k.of
  any(p -> p.key == KIND_KEY, popups(w)) && return (close_popup!(w, KIND_KEY); handled)
  menu = block_part!(() -> KindMenu(of=v), v, :kinds)
  # Under the drop-down's rectangle, and not the node: UI.jl closes a popup whose node is in another popup, as out of sight
  r = rect(k)
  r === nothing && return handled
  popup!(w, menu, anchor=r, placement=:below, gap=4px, width=150px, key=KIND_KEY, theme=component_theme(editor(v).zoom))
  handled
end

describe(m::KindMenu) = begin
  v, c = m.of, found_colours()
  picks = map(column_kinds(v, v.asking)) do (test, words)
    p = block_part!(() -> KindPick(of=v), v, (:kindpick, test))
    p.test, p.words = test, words
    p
  end
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line), shadow(0, 6, 16, c.shade),
      name="Kinds of condition",
    Column(width(grow=grow), Alignment.Start, picks...))
end

describe(p::KindPick) = begin
  v, c = p.of, found_colours()
  on = filter_kind(v).test == p.test
  Row(width(grow=grow), height(26px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(ishovered(p) ? c.pick : c.frame),
    Box(fixed(10px), (on ? (Icon("check", size=10px, color=c.ink),) : ())...),
    label(p.words, 13px, color=c.ink, weight=on ? "Semibold" : ""))
end

cursor(::KindPick) = :hand
onmouse(::KindPick, ::MouseMove) = handled

"A click on a kind makes it the drop-down's, and closes the list. The keyboard goes to the field, for what the condition looks for."
onkey(p::KindPick, ev::KeyPress{Keys.mouse_left}) = begin
  v = p.of
  filter_kind(v).test = p.test
  close_popup!(ev.window, KIND_KEY)
  valued(filter_kind(v)) && focus(filter_field(v))
  handled
end

"""
The values of column `c` of what `v` reads, each with how many rows have it,
in the order of the column. Capitals don't count, so Sydney and sydney are
one value. It's nothing when the column has more than FEW_VALUES values.
"""
filter_values(v::FilterView, c::Int) = get!(v.values, c) do
  d = filter_shown!(v).data
  counts, shown = Dict{String,Int}(), Dict{String,String}()
  for r in 2:length(d.rows)
    cell = strip(Filters.cell_of(d.rows[r], c))
    key = lowercase(cell)
    haskey(counts, key) || (shown[key] = cell)
    counts[key] = get(counts, key, 0) + 1
    length(counts) > FEW_VALUES && return nothing
  end
  [(shown[k], counts[k]) for k in Filters.ordered(collect(keys(counts)), k -> shown[k], d.numbers[c], false)]
end

"""
What happens to a filter in each frame, before the page is laid out. It looks
at its file, so it shows the new rows when the file changes. While a column's
menu is open, the condition in its field goes into the block's lines as it's
typed. Only a change to the field writes, so a condition that the field can't
make, like `is` in a column that ticks values, doesn't go in again each frame.
A load block looks for the rows that it asked its server for.
"""
block_tick!(v::FilterView) = begin
  v.lang == LOAD && load_tick!(v)
  pick_tick!(v)
  sources_tick!(v)
  from = String(strip(v.spec.from))
  v.lang != QUERY && isfilterable(from) && filter_file(abspath(docdir(editor(v)), expanduser(from)), v.spec.at)
  (v.asking > 0 && has_field(v, v.asking)) || return v
  words = menu_words!(v)
  # The words that the field had when they last went into the lines: words, and not a node, under that key
  was = get(v.parts, :field_words, "")
  words == was && return v
  v.parts[:field_words] = words
  names = filter_shown!(v).data.rows[1]
  f = spec_of(v)
  had = copy(f.conditions)
  Filters.ask_for!(f, names, v.asking, words, filter_values(v, v.asking) !== nothing; was)
  f.conditions == had || filter_write!(v, f, typing=true)
  v
end

"""
The width of each column of the table that `v` shows: as wide as its first rows
need. The last column takes the room that's left. It also works out which
columns have their text at the right: see `filter_right`.
"""
filter_widths!(v::FilterView, d, s, wide) = begin
  key = (objectid(v.shown[2]), wide, s.columns)
  v.widths !== nothing && v.widths[1] == key && return v.widths[2]
  # What the columns need stays the same while the rows and the columns that show do
  same = v.widths !== nothing && v.widths[1][1] == key[1]
  needs = same && v.widths[1][3] == key[3] ? v.widths[4] : begin
    head, plain = cell_face(true), cell_face()
    sample = first(s.rows, 200)
    need(c) = max(measure(head, celltext(d.rows[1][c])) + 14px,
                  maximum(r -> measure(plain, first(celltext(Filters.cell_of(d.rows[r], c)), 300)), sample, init=0px))
    [clamp(need(c), 24px, WIDEST_CELL) + 2CELL_PAD for c in s.columns]
  end
  widths = copy(needs)
  total = sum(widths, init=0px)
  total < wide && !isempty(widths) && (widths[end] += wide - total)
  right = same ? v.widths[3] : rightward(d.rows)
  v.widths = (key, widths, right, needs)
  widths
end

"""
How wide the block `v` is when each column of its table is as wide as its
first rows need, with the line round the block. It's 0 when it has no rows to
show, or shows only its top.
"""
filter_need(v::FilterView) = begin
  iscollapsed(v) && return 0px
  d, s = filter_shown!(v)
  (s === nothing || isempty(s.columns)) && return 0px
  # The widths that the block was last drawn with have what its columns need, when they're for these rows
  v.widths !== nothing && v.widths[1][1] == objectid(v.shown[2]) && v.widths[1][3] == s.columns ||
    filter_widths!(v, d, s, editor(v).width - 2px)
  sum(v.widths[4], init=0px) + 2px
end

"True when column `c` of what `v` reads has its text at the right of its cells: every cell of it that holds something is a number"
filter_right(v::FilterView, c) = v.widths !== nothing && get(v.widths[3], c, false)

"The text of `text` as a cell `room` wide shows it: on one line, and cut short with an … when it's too long"
filter_cell(v::FilterView, text, room, face) = get!(v.cut, (text, room, face.style)) do
  length(v.cut) > 20_000 && empty!(v.cut)
  shown = first(celltext(text), 300)
  while measure(face, shown) > room && length(shown) > 1
    shown = first(shown, max(1, floor(Int, (length(shown) - 1) * num(room) / num(measure(face, shown))) - 1)) * "…"
  end
  shown
end

"""
The row of buttons at the top of a filter or a load block. It has the colour of
the block, as the table under it has, and no line under it: the top and the
table look like one thing.
"""
filter_bar(parts...) = Row(width(grow=grow), height(38px), padding(6px, 0px), child_gap=2px, Alignment.Center, parts...)

"True when the block `v` shows only its top: its lines have `collapsed: yes`"
iscollapsed(v::FilterView) = lowercase(line_value(v.lines, "collapsed")) in ("yes", "true", "on")

"Show only the top of the block `v`, or its rows again. The `collapsed` line goes into its lines, or out of them."
toggle_collapsed!(v::FilterView) = begin
  f = spec_of(v)
  shut = iscollapsed(v)
  filter!(l -> (x = Saves.named(l); x === nothing || x[1] != "collapsed"), f.other)
  shut || push!(f.other, "collapsed: yes")
  filter_write!(v, f)
  v
end

"How many rows the table of `v` shows, of the `n` that meet its conditions"
rows_to_show(v::FilterView, n) = v.whole ? n : min(n, FILTER_ROWS)

describe(v::FilterView) = begin
  e = editor(v)
  d, s = filter_shown!(v)
  load, url, query = v.lang == LOAD, load_url(v), v.lang == QUERY
  v.job === nothing || redraw_in!(v, 0.2)   # so that a frame comes soon to see if the rows have come
  with_theme(component_theme(e.zoom)) do
    count = s === nothing ? "" : Filters.summary(length(s.rows), length(d.rows) - 1, more=d.more)
    hidden = s !== nothing && !isempty(v.spec.show) && length(s.columns) < length(d.rows[1]) ?
      (Box(width(6px)), block_part!(() -> FilterChip(of=v, k=0), v, (:chip, 0))) : ()
    icon = query ? "database" : !load ? "funnel" : isempty(url) ? "file-earmark-arrow-down" : "cloud-arrow-down"
    shut = iscollapsed(v)
    fold = block_button!(v, :collapse, :collapse, icon=shut ? "chevron-right" : "chevron-down", tip=shut ? "Show the rows" : "Hide the rows")
    kept = isempty(url) ? "" : load_copy(url)
    came = isempty(kept) ? "" : "The rows came at $(when_words(mtime(kept))). "
    refresh = isempty(url) ? () : (block_button!(v, :refresh, :refresh, icon="arrow-clockwise", words=v.job === nothing ? "Refresh" : "Loading…",
                                                 tip="$(came)Ask $(Saves.host(url)) for the rows again", off=v.job !== nothing || !isempty(load_problem(v))),)
    save = block_button!(v, :save, :save, icon="download", words="Save", tip="Save the rows that show as a new file", off=s === nothing || isempty(s.rows))
    left = (Box(width(2px)), fold, Icon(icon, size=14px, color=colours.dim), Box(width(4px)),
      source_button(v),
      (isempty(count) ? () : (rule(), Box(label(count, 12px, color=colours.dim))))...,
      hidden...)
    right = ((isempty(v.saved) ? () : (Box(label(v.saved, 12px, color=colours.dim)), Box(width(6px))))...,
      refresh..., save)
    # The conditions go in the top, after the chip of the hidden columns, while they fit. The rest go on rows under it.
    conds = Any[block_part!(() -> FilterChip(of=v, k=k), v, (:chip, k)) for k in eachindex(v.spec.conditions)]
    room = isempty(conds) ? 0px : e.width - 2px - 12px - 2px * (length(left) + length(right)) - top_width(v, count, hidden) -
      (isempty(v.saved) ? 0px : 6px + words_width(v.saved)) - sum(button_width, (fold, refresh..., save))
    used, fit = 0px, 0
    for c in conds
      used + 10px + chip_width(c) > room && break   # 6px before it, and 2px each side of that
      used += 10px + chip_width(c)
      fit += 1
    end
    bar = filter_bar(left..., Iterators.flatten((Box(width(6px)), c) for c in conds[1:fit])..., Box(width(grow=grow)), right...)
    picker = picks_file(v) ? picker_section(v) : ()
    # With no `from`, the picker says what to do, so there's nothing else to say
    (load || query) && isempty(strip(v.spec.from)) && return Column(block_look()..., clip=true, name="Filter", bar, picker...)
    said = load ? load_line(v) : query ? sql_lines(v) : ()
    # A collapsed block keeps the line under its top only when that says what went wrong
    shut && (said = load && (v.failed || !isempty(load_problem(v))) ? said : ())
    chips = shut ? Any[] : chip_rows(e, conds[fit+1:end])
    # While the first rows from a server are on their way, or when it can't be asked, the line under the top says why
    s === nothing && return Column(block_look()..., clip=true, name="Filter", bar, picker..., said..., chips...,
                                   (v.job !== nothing && isempty(load_copy(url)) || !isempty(url) && !isempty(load_problem(v)) ? () :
                                    (block_note(d.problem),))...)
    shut && return Column(block_look()..., clip=true, name="Filter", bar, picker..., said...)
    problems = isempty(s.problems) ? () : (Row(width(grow=grow), padding(0px, 12px, 8px, 12px), Alignment.Start,
      Box(width(grow=grow), Text(join(s.problems, " "), size=12px, family=SANS, color=colours.accent, wrap=WrapMode.words))),)
    Column(block_look()..., clip=true, name="Filter", bar, picker..., said..., chips..., problems..., filter_grid(v, d, s)...)
  end
end

"""
The SQL of the query block `v`, under its top, in the font of code. It's
there to read: to change it, go down a level and type in the block's lines.
"""
sql_lines(v::FilterView) = begin
  isempty(v.spec.sql) && return ()
  lines = [Box(width(grow=grow), Text(isempty(strip(l)) ? " " : l, size=12px, family=CODE_FONT, subfamily=CODE_STYLE, color=colours.dim, wrap=WrapMode.words))
           for l in v.spec.sql]
  (Column(width(grow=grow), padding(2px, 14px, 10px, 14px), Alignment.Start, child_gap=4px, lines...),)
end

"How wide `words` are in the 12px text of the top of a filter"
words_width(words) = measure(Face(SANS, "", 12px, colours.ink, false), words)

"How wide a button of a block is, as describe(::BlockButton) makes it"
button_width(b::BlockButton) = begin
  filled = b.bold && !b.off
  2 * (filled ? 10px : 7px) + (isempty(b.icon) ? 0px : 14px) + (isempty(b.icon) || isempty(b.words) ? 0px : 5px) +
    (isempty(b.words) ? 0px : measure(Face(SANS, filled ? "Semibold" : "", 12px, colours.ink, false), b.words))
end

"""
How wide the parts at the left of the top of the filter `v` are, without the
gaps between them and the chevron: the funnel, the source button, the count of
rows and the chip of the hidden columns
"""
top_width(v::FilterView, count, hidden) =
  20px + 46px + measure(Face(SANS, "Semibold", 12px, colours.ink, false), source_words(v)) +
    (isempty(count) ? 0px : 9px + words_width(count)) + (isempty(hidden) ? 0px : 6px + chip_width(hidden[2]))

"""
The conditions of a filter that don't fit in its top, on rows under it. The
chips go onto as many rows as they need. With all of them in the top, there
are no rows.
"""
chip_rows(e, chips) = begin
  isempty(chips) && return Any[]
  # Each row of chips takes chips while they fit
  room = e.width - 24px
  lines, used = Vector{Any}[Any[]], 0px
  for (chip, wide) in [(chip, chip_width(chip)) for chip in chips]
    !isempty(lines[end]) && used + wide > room && (push!(lines, Any[]); used = 0px)
    push!(lines[end], chip)
    used += wide + 6px
  end
  [Row(width(grow=grow), padding(0px, 12px, k == length(lines) ? 10px : 6px, 12px), child_gap=6px, Alignment.Center, line...)
   for (k, line) in enumerate(lines)]
end

"What a chip says: its condition, or how many columns are hidden"
chip_words(c::FilterChip) = begin
  v = c.of
  c.k == 0 || return get(v.spec.conditions, c.k, "")
  d, s = filter_shown!(v)
  n = s === nothing ? 0 : length(d.rows[1]) - length(s.columns)
  n == 1 ? "1 column hidden" : "$n columns hidden"
end

"Why the filter can't use the condition of chip `c`, or \"\""
chip_problem(c::FilterChip) = begin
  d, s = filter_shown!(c.of)
  s === nothing || c.k == 0 || c.k > length(s.conditions) ? "" : s.conditions[c.k].problem
end

chip_width(c::FilterChip) = measure(Face(SANS, "", 12px, colours.ink, false), chip_words(c)) + 10px + 8px + 16px

describe(c::FilterChip) = begin
  bad = !isempty(chip_problem(c))
  cross = block_part!(() -> ChipCross(of=c), c.of, (:cross, c.k))
  # The chip of the hidden columns opens their list. It's lit while the mouse is over it, or while the list is open.
  lit = c.k == 0 && (ishovered(c) || (w = window_of(c); w !== nothing && any(p -> p.key == HIDDEN_KEY, popups(w))))
  Row(height(CHIP_H), padding(0px, 4px, 0px, 10px), child_gap=4px, radius(CHIP_H / 2), Alignment.Center, name="Condition",
      background(c.k != 0 ? colours.chip : lit ? colours.hover : clear), border(1px, :solid, bad ? colours.accent : colours.chip_line),
    Box(label(chip_words(c), 12px, color=bad ? colours.accent : c.k == 0 && !lit ? colours.dim : colours.ink)), cross)
end

cursor(c::FilterChip) = c.k == 0 ? :hand : :arrow
draw(ctx, size, ui::ConcreteRect, c::FilterChip) = (c.rect = (ui.left, ui.top, ui.width, ui.height); nothing)
# The mouse over a chip whose condition can't be used says why
onmouse(c::FilterChip, ev::MouseMove) = begin
  why = chip_problem(c)
  isempty(why) && return nothing
  show_tooltip!(ev.window, tip_label(why), c.rect..., placement=:bottom, gap=6px)
  handled
end

describe(x::ChipCross) = Box(fixed(16px), radius(8px), Alignment.Center, background(ishovered(x) ? colours.hover : clear),
  Icon("x", size=12px, color=ishovered(x) ? colours.ink : colours.dim))
cursor(::ChipCross) = :hand
onmouse(::ChipCross, ::MouseMove) = handled

# A click on the chip of the hidden columns lists them, under it. It opens when the button comes up over the chip.
onkey(c::FilterChip, ev::KeyPress{Keys.mouse_left}) = c.k == 0 ? (click_starts!(c, ev); handled) : nothing
onkey(c::FilterChip, ev::KeyRelease{Keys.mouse_left}) = c.k == 0 ? click_ends!(() -> open_hidden!(c, ev.window), c, ev) : nothing

"Open the list of the hidden columns of the filter of the chip `c`, under it"
open_hidden!(c::FilterChip, w) = begin
  v = c.of
  e = editor(v)
  menu = block_part!(() -> HiddenMenu(of=v), v, :hidden)
  popup!(w, menu, anchor=c, placement=:below, gap=4px, width=SHEET_MENU_W, key=HIDDEN_KEY,
         onclose=() -> focus(e), theme=component_theme(e.zoom))
  focus(menu)   # so that esc closes it
  nothing
end

"The columns that the filter `v` reads and hides, in the table's order"
hidden_columns(v::FilterView) = begin
  d, s = filter_shown!(v)
  s === nothing ? Int[] : [k for k in eachindex(d.rows[1]) if !(k in s.columns)]
end

describe(m::HiddenMenu) = begin
  v, c = m.of, found_colours()
  picks = [block_part!(() -> HiddenPick(of=v, column=k), v, (:unhide, k)) for k in hidden_columns(v)]
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
      shadow(0, 6, 16, c.shade), name="Hidden columns",
    Column(width(grow=grow), Alignment.Start,
      Row(width(grow=grow), height(22px), padding(8px, 0px), Alignment.Center, label("HIDDEN COLUMNS", 10px, color=c.dim, weight="Semibold")),
      picks...))
end

onkey(m::HiddenMenu, ev::KeyPress{Keys.escape}) = unmodified(ev) ? (close_popup!(ev.window, HIDDEN_KEY); focus(editor(m.of)); handled) : nothing
onkey(m::HiddenMenu, ev::KeyPress{Keys.enter}) = unmodified(ev) ? (close_popup!(ev.window, HIDDEN_KEY); focus(editor(m.of)); handled) : nothing

describe(p::HiddenPick) = begin
  v, c = p.of, found_colours()
  names = filter_shown!(v).data.rows[1]
  lit = ishovered(p)
  Row(width(grow=grow), height(28px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(lit ? c.pick : c.frame), name="Hidden column",
    Icon(lit ? "eye" : "eye-slash", size=11px, color=lit ? c.ink : c.dim),
    Box(width(grow=grow), Alignment.Start, clip_x=true, label(get(names, p.column, ""), 13px, color=c.ink)),
    (lit ? (Box(label("Show", 11px, color=c.dim)),) : ())...)
end

cursor(::HiddenPick) = :hand
onmouse(::HiddenPick, ::MouseMove) = handled

# A click on a hidden column shows it again. The list closes when no column is hidden.
onkey(p::HiddenPick, ev::KeyPress{Keys.mouse_left}) = begin
  v = p.of
  d, s = filter_shown!(v)
  s === nothing && return handled
  f = Filters.unhide!(spec_of(v), d.rows[1], p.column, s.columns)
  filter_write!(v, f)
  isempty(hidden_columns(v)) && (close_popup!(ev.window, HIDDEN_KEY); focus(editor(v)))
  handled
end

# A click on the × takes the condition away, or shows every column again
onkey(x::ChipCross, ev::KeyPress{Keys.mouse_left}) = begin
  c = x.of
  v = c.of
  hide_tooltip!(ev.window)
  f = spec_of(v)
  c.k == 0 ? empty!(f.show) : c.k <= length(f.conditions) && deleteat!(f.conditions, c.k)
  filter_write!(v, f)
  handled
end

"""
The table of the filter `v`, and the line under it that says how many more
rows there are. Only the rows that are in the window are made.
"""
filter_grid(v::FilterView, d, s) = begin
  e = editor(v)
  wide = e.width - 2px   # the room inside the line round the block
  widths = filter_widths!(v, d, s, wide)
  room = sum(widths, init=0px)
  v.across = clamp(v.across, 0px, max(0px, room - wide))
  n = rows_to_show(v, length(s.rows))
  _, h = window_size(e)
  # The rows that the window shows, with a few each side. The table's top is where it was drawn last.
  lo = clamp(floor(Int, -num(v.top + HEAD_H) / num(ROW_H)) - 8, 0, n)
  hi = clamp(lo + ceil(Int, num(h) / num(ROW_H)) + 16, lo, n)
  plain = cell_face()
  line = border(TABLE_LINE, :solid, colours.line)
  # A number is at the right of its cell
  row(k) = (r = s.rows[k];
    Row(fixed(room), height(ROW_H), Alignment.Start,
      [Row(fixed(w), height(ROW_H), padding(CELL_PAD, 0px), Alignment.Center, clip=true,
           (filter_right(v, c) ? (Box(width(grow=grow)),) : ())...,
           Box(cell_label(filter_cell(v, Filters.cell_of(d.rows[r], c), w - 2CELL_PAD, plain), plain)))
       for (c, w) in zip(s.columns, widths)]...))
  heads = [block_part!(() -> FilterHead(of=v, column=c), v, (:head, c)) for c in s.columns]
  foreach(((h, w),) -> h.wide = w, zip(heads, widths))
  # With no rows, a line under the headings says so. Its words start where the first column's words start.
  none = isempty(s.rows) ? (Box(fixed(min(room, wide)), height(2ROW_H), padding(CELL_PAD, 0px), label("No row meets the conditions.", 12px, color=colours.dim)),) : ()
  table = Column(fixed(room), Alignment.Start,
    Row(fixed(room), height(HEAD_H), Alignment.Start, line[:bottom], heads...),
    spacer(ROW_H * lo), [row(k) for k in lo+1:hi]..., spacer(ROW_H * (n - hi)), none...)
  grid = block_part!(() -> FilterGrid(of=v), v, :grid)
  grid.inside = Box(Alignment.Start, offset_x=-v.across, table)
  more = length(s.rows) > FILTER_ROWS ? (block_part!(() -> FilterMore(of=v), v, :more),) : ()
  (grid, more...)
end

describe(g::FilterGrid) = Row(width(grow=grow), Alignment.Start, clip_x=true, name="Rows", detach!(g.inside))
cursor(::FilterGrid) = :arrow
draw(ctx, size, ui::ConcreteRect, g::FilterGrid) = (g.of.top = ui.top; nothing)

# Two fingers that move sideways, or the wheel with ⇧ held, scroll a wide table sideways. They do that anywhere on the
# block, as on a schedule. Their move up or down scrolls the page.
onscroll(v::FilterView, ev::MouseScroll) = begin
  ev.delta[1] == 0px && return nothing
  v.across = max(0px, v.across - 30ev.delta[1])
  ev.delta[2] == 0px ? handled : nothing
end

describe(h::FilterHead) = begin
  v = h.of
  d, s = filter_shown!(v)
  c = h.column
  way = s !== nothing && s.sorted == c ? (Filters.down(v.spec) ? :desc : :asc) : nothing
  lit = ishovered(h) || v.asking == c
  names = d.rows[1]
  fewer = s !== nothing && any(x -> x.column == c && isempty(x.problem), s.conditions)
  marks = ((fewer ? (Icon("funnel-fill", size=9px, color=colours.accent),) : ())...,
           (way !== nothing ? (Icon(way == :asc ? "chevron-up" : "chevron-down", size=9px, color=colours.ink),) :
            lit && !fewer ? (Icon("chevron-down", size=9px, color=colours.faint),) : ())...)
  room = h.wide - 2CELL_PAD - 13px * length(marks)
  face = cell_face(true)
  # The heading of a column of numbers is at the right, over its numbers
  Row(fixed(h.wide), height(HEAD_H), padding(CELL_PAD, 0px), child_gap=4px, Alignment.Center, clip=true,
      background(lit ? colours.hover : clear),
    (filter_right(v, c) ? (Box(width(grow=grow)),) : ())...,
    Box(cell_label(filter_cell(v, names[c], max(room, 12px), face), Face(face, color=fewer ? colours.accent : colours.dim))), marks...)
end

cursor(::FilterHead) = :hand
onmouse(::FilterHead, ::MouseMove) = handled

onkey(h::FilterHead, ev::KeyPress{Keys.mouse_left}) = begin
  v, c = h.of, h.column
  e = editor(v)
  v.asking = c
  v.was = copy(v.lines)
  d = filter_shown!(v).data
  names = d.rows[1]
  asks = has_field(v, c)
  # The menu's drop-down and field start with the condition that the column has now, or the first kind of the column
  if asks
    field, to, kind = filter_field(v), filter_field_to(v), filter_kind(v)
    k = Filters.field_condition(v.spec, names, c, filter_values(v, c) !== nothing)
    x = k == 0 ? nothing : Filters.condition(v.spec.conditions[k], names)
    kind.test = x === nothing ? column_kinds(v, c)[1][1] : x.test
    field.text = x === nothing || isempty(x.values) ? "" : Filters.isrange(x.test) ? x.values[1] : Filters.said(x.test, x.values)
    to.text = x !== nothing && Filters.isrange(x.test) ? x.values[2] : ""
    field.cursor = field.anchor = length(field.text)
    to.cursor = to.anchor = length(to.text)
    numbers, dates = get(d.numbers, c, false), date_column(v, c)
    field.placeholder = numbers ? "100" : dates ? "2026-11-01" : "Words"
    to.placeholder = numbers ? "200" : dates ? "2026-11-30" : "Words"
    v.parts[:field_words] = menu_words!(v)
  end
  menu = block_part!(() -> FilterMenu(of=v), v, :menu)
  # A click outside the menu closes it and keeps what's chosen
  popup!(ev.window, menu, anchor=h, placement=:below, gap=4px, width=SHEET_MENU_W, key=FILTER_KEY,
         onclose=() -> (v.asking = 0; focus(e)), theme=component_theme(e.zoom))
  asks && focus(filter_field(v))
  handled
end

"Close the menu of the filter `v`, and the list of its drop-down, and give the keyboard back to the page"
close_filter_menu!(v::FilterView) = begin
  v.asking = 0
  w = window_of(v)
  w === nothing || (close_popup!(w, KIND_KEY); close_popup!(w, FILTER_KEY))
  focus(editor(v))
  handled
end

describe(m::FilterMenu) = begin
  v, c = m.of, found_colours()
  d, s = filter_shown!(v)
  section(words) = Row(width(grow=grow), height(22px), padding(8px, 0px), Alignment.Center, label(words, 10px, color=c.dim, weight="Semibold"))
  pick(what; value="", count=0) = (p = block_part!(() -> FilterPick(of=v, what=what, value=value), v, (:pick, what, value)); p.count = count; p)
  between() = Box(width(grow=grow), height(13px), Alignment.Center, Box(width(grow=grow), height(1px), background(c.rule)))
  values = v.asking > 0 ? filter_values(v, v.asking) : nothing
  # The drop-down of the kind of condition, and the field beside it. A range has a second field under the first.
  field_box(f) = Box(width(grow=grow), height(28px), padding(8px, 0px), radius(6px), border(1px, :solid, c.line), background(c.frame), f)
  kind = filter_kind(v)
  field = v.asking > 0 && has_field(v, v.asking) ?
    (section("FILTER FOR"),
     Row(width(grow=grow), padding(4px, 2px), child_gap=6px, Alignment.Center, kind, (valued(kind) ? (field_box(filter_field(v)),) : ())...),
     (Filters.isrange(kind.test) ?
      (Row(width(grow=grow), padding(0px, 4px, 2px, 4px), child_gap=6px, Alignment.Center,
         Row(width(kind_width(v)), height(28px), Alignment.Center, Box(width(grow=grow)), label("and", 13px, color=c.dim), Box(width(8px))),
         field_box(filter_field_to(v))),) : ())...) : ()
  ticks = values === nothing ? () : (section("SHOW"), [pick(:value, value=text, count=n) for (text, n) in values]...)
  hide = s !== nothing && length(s.columns) > 1 ? (between(), pick(:hide)) : ()
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
      shadow(0, 6, 16, c.shade), name="Column menu",
    Column(width(grow=grow), Alignment.Start, section("SORT"), pick(:asc), pick(:desc), between(), field..., ticks..., hide...))
end

# The menu sees a key before its text field does. Return keeps what's chosen, and esc puts back the lines that the block had.
onkey(m::FilterMenu, ev::KeyPress{Keys.enter}) = unmodified(ev) ? close_filter_menu!(m.of) : nothing
# Tab goes from one field of a range to the other
onkey(m::FilterMenu, ev::KeyPress{Keys.tab}) = begin
  v = m.of
  (unmodified(ev) || only_held(ev, Keys.shift)) && v.asking > 0 && Filters.isrange(filter_kind(v).test) || return nothing
  w = window_of(m)
  w === nothing && return nothing
  focus(w.focus === filter_field_to(v) ? filter_field(v) : filter_field_to(v))
  handled
end
onkey(m::FilterMenu, ev::KeyPress{Keys.escape}) = begin
  unmodified(ev) || return nothing
  v = m.of
  was = v.was
  close_filter_menu!(v)
  write_block!(v, v.lang, was)
  handled
end

"True when the line `p` of a menu is on: the order that the rows have, or a value that's ticked"
picked(p::FilterPick) = begin
  v = p.of
  p.what == :value || return p.what in (:asc, :desc) && (s = filter_shown!(v).subset; s !== nothing && s.sorted == v.asking) &&
                             Filters.down(v.spec) == (p.what == :desc)
  ticked = Filters.looked_for(v.spec, filter_shown!(v).data.rows[1], v.asking, :is)
  any(t -> Filters.alike(p.value, t), ticked)
end

describe(p::FilterPick) = begin
  v, c = p.of, found_colours()
  d = filter_shown!(v).data
  on = picked(p)
  back = background(ishovered(p) ? c.pick : c.frame)
  if p.what == :value
    ticked = !isempty(Filters.looked_for(v.spec, d.rows[1], v.asking, :is))
    return Row(width(grow=grow), height(26px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center, back,
      Box(fixed(10px), (on ? (Icon("check", size=10px, color=c.ink),) : ())...),
      Box(width(grow=grow), Alignment.Start, clip_x=true,
        label(isempty(p.value) ? "Empty" : p.value, 13px, color=isempty(p.value) || !(on || !ticked) ? c.dim : c.ink, weight=on ? "Semibold" : "")),
      Box(label(commas(p.count), 11px, color=c.dim)))
  end
  numbers = v.asking > 0 && get(d.numbers, v.asking, false)
  icon, words = p.what == :hide ? ("eye-slash", "Hide this column") :
                p.what == :asc ? ("chevron-up", numbers ? "Smallest first" : "A–Z") : ("chevron-down", numbers ? "Largest first" : "Z–A")
  Row(width(grow=grow), height(28px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      on ? background(c.pick) : back,
    Icon(icon, size=10px, color=on ? c.ink : c.dim), label(words, 13px, color=on ? c.ink : c.dim, weight=on ? "Semibold" : ""))
end

cursor(::FilterPick) = :hand
onmouse(::FilterPick, ::MouseMove) = handled

"""
A click on an order puts the rows in that order, or back in the table's order
when they're in it already. A click on a value ticks it, or takes the tick
away, and only the rows with a ticked value show. With every value ticked, or
none, every row shows. A click on the last line hides the column.
"""
onkey(p::FilterPick, ::KeyPress{Keys.mouse_left}) = begin
  v = p.of
  c = v.asking
  d, s = filter_shown!(v)
  (c > 0 && s !== nothing) || return handled
  names = d.rows[1]
  f = spec_of(v)
  if p.what == :hide
    close_filter_menu!(v)
    return (filter_write!(v, Filters.hide!(f, names, c, s.columns)); handled)
  elseif p.what == :value
    ticked = Filters.looked_for(f, names, c, :is)
    k = findfirst(t -> Filters.alike(p.value, t), ticked)
    k === nothing ? push!(ticked, p.value) : deleteat!(ticked, k)
    length(ticked) == length(filter_values(v, c)) && empty!(ticked)
    Filters.look_for!(f, names, c, :is, ticked)
  else
    Filters.sort_by!(f, names, picked(p) ? 0 : c, p.what == :desc, d.numbers[c])
  end
  filter_write!(v, f)
  handled
end

"What the line under the table says"
more_words(v::FilterView) = begin
  s = filter_shown!(v).subset
  rest = length(s.rows) - FILTER_ROWS
  v.whole ? "Show the first $FILTER_ROWS rows only" : "and $(commas(rest)) more row$(rest == 1 ? "" : "s")"
end

describe(m::FilterMore) = Row(width(grow=grow), height(30px), padding(12px, 0px), Alignment.Center, clip=true,
  Box(label(more_words(m.of), 12px, color=ishovered(m) ? colours.accent : colours.dim)), Box(width(grow=grow)))
cursor(::FilterMore) = :hand
onmouse(::FilterMore, ::MouseMove) = handled

# A click on the line under the table shows every row, or only the first ones again. When rows go, the line stays under the mouse.
onkey(m::FilterMore, ::KeyPress{Keys.mouse_left}) = begin
  v = m.of
  e = editor(v)
  s = filter_shown!(v).subset
  hidden = ROW_H * (length(s.rows) - FILTER_ROWS)
  v.whole = !v.whole
  v.whole || (e.scroll.offset = max(0px, e.scroll.offset - hidden))
  handled
end

"""
Write the rows that the filter `v` shows into the file at `path`. A JSON file
gets the things that the rows came from, as the file that the filter reads
had them, when it's a JSON file. Any other file gets the rows as CSV, with the
columns that show.
"""
save_rows(v::FilterView, path) = begin
  d, s = filter_shown!(v)
  s === nothing && return 0
  if lowercase(splitext(path)[2]) in JSONS && !isempty(d.things)
    write(path, sprint(write_json, Any[d.things[r-1] for r in s.rows], 0) * "\n")
  else
    mark = lowercase(splitext(path)[2]) == ".tsv" ? '\t' : ','
    quoted(cell) = occursin(mark, cell) || occursin('"', cell) || occursin('\n', cell) ? "\"" * replace(cell, "\"" => "\"\"") * "\"" : cell
    write(path, join((join(quoted.(row), mark) for row in filter_table(d, s)), "\n") * "\n")
  end
  length(s.rows)
end

"The name that the Save panel starts with: the name of the file that the rows came from, with (filtered) after it"
save_name(v::FilterView) = begin
  d = filter_shown!(v).data
  isempty(d.path) && return "$(isempty(d.name) ? "Rows" : d.name).csv"
  # A copy of what a server sent has a name that means nothing, so the server's name takes its place
  isload_copy(d.path) && return d.name * splitext(d.path)[2]
  stem, ext = splitext(basename(d.path))
  # Rows from a database are saved as a CSV file
  lowercase(ext) in DATABASES ? "$stem ($(v.lang == QUERY ? "query" : "filtered")).csv" : "$stem (filtered)$ext"
end

act!(v::FilterView, action, w) = begin
  action == :refresh && return (load_rows!(v); handled)
  action == :collapse && return (toggle_collapsed!(v); handled)
  action == :choose && return (toggle_picker!(v); handled)
  action == :close_picker && return (v.choosing = false; handled)
  action == :key && return (ask_load_key!(v, w); handled)
  action == :save || return handled
  # A window that isn't on the screen, like one a test makes, has no panel to ask with
  (Sys.isapple() && !isempty(w.glfw)) || return handled
  path = save_panel(editor(v), save_name(v))
  # The panel took the keyboard, so the window never heard the keys that opened it come up
  w.keys = Keys(0)
  path === nothing && return handled
  v.saved = try
    n = save_rows(v, path)
    "Saved $(commas(n)) row$(n == 1 ? "" : "s") to $(basename(path))"
  catch
    "Ladder couldn't save $(basename(path))"
  end
  handled
end

"The filter as HTML: where its rows come from, its conditions, and the rows that show"
filter_html(e, v::FilterView) = begin
  d, s = filter_shown!(v)
  s === nothing && return "<p><em>$(escape(d.problem))</em></p>"
  table = filter_table(d, s)
  numbers = [get(d.numbers, c, false) for c in s.columns]
  side(c) = numbers[c] ? " style=\"text-align: right\"" : ""
  row(tag, cells, mark=false) = begin
    mk = mark && !isempty(cells) ? " data-mark-key=\"$(escape(cells[1]))\"" : ""
    "<tr$mk>" * join("<$tag$(side(c))>$(replace(escape(cell), "\n" => "<br>"))</$tag>" for (c, cell) in enumerate(cells)) * "</tr>"
  end
  good = [x.text for x in s.conditions if isempty(x.problem)]
  caption = escape(d.name) * ": " * Filters.summary(length(s.rows), length(d.rows) - 1, more=d.more) *
            (isempty(good) ? "" : ", where " * join(escape.(good), " and "))
  tbl = "<table>\n<caption>$caption</caption>\n<thead>" * row("th", table[1]) * "</thead>\n<tbody>\n" *
        join((row("td", cells, true) for cells in table[2:end]), "\n") * "\n</tbody>\n</table>"
  wrap_live("table", tbl, Dict("name" => d.name, "headers" => table[1], "rows" => table[2:end], "numbers" => numbers))
end

BLOCKS[FILTER] = FilterView
block_name(::Type{FilterView}) = "Filter"
block_icon(::Type{FilterView}) = "funnel"
block_insert(::Type{FilterView}) = ("Filter", ["```$FILTER", "from: ", "```", "", ""], (2, 6))
block_table_kind(::Type{FilterView}) = "filter"
block_html(e, v::FilterView) = filter_html(e, v)
block_tables!(::Type{FilterView}, e, i::Int, t::Int, under::AbstractString, out; load=false, sql=false) = begin
  rows = filter_page_table(e, e.buf.lines[i+1:t-1], out, i; load, sql)
  rows === nothing || push!(out, (first=i, last=t, under=under, rows=rows, headed=true, ranged=false))
end
