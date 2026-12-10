# The ways of the highest level of a JSON file and of a CSV file
#
# A JSON file's values and a CSV file's rows are the same kind of thing: a
# list of things, each with a value for each name. So the highest level of
# each shows in three ways, and the menu of the levels has a tag for each on
# its top rung: Tree, Table and Chart. See "the ways of a level" in
# code/levels_view.jl, and `top_way` in file_view.jl. A JSON file starts as
# its tree and a CSV file as its table, and long_file.jl shows those. This
# file shows the others:
#
# - A CSV file as a tree: a list with a thing for each row under the
#   headings, which has the name of each column as a key.
# - A JSON file as a table: a row for each thing of its list, with a column
#   for each key, as a filter of the file has them.
# - Either as a chart of that table, which has the buttons of a `chart` block.
#   It keeps its kind and its columns while the window is open.
#
# A table of a JSON file's values is only shown. A CSV file is changed in its
# table, and its tree and its chart show the change.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/JSON.jl" JSONObject json_value
@use "../blocks/csv" => Csvs
@use "../blocks/chart" => Charts
@use "../base" exports...
@use "../blocks/csv_view" exports...
@use "../blocks/csv_grid" exports...
@use "../blocks/json_view" exports...
@use "../blocks/filter_view" json_things json_table
@use "../trace/logs" is_log_file load_logs logs_table logs_summary
@use "../trace/profile" is_trace_file trace_summary format_trace_value
@use "../trace/flame_view" flame_view_for flame_data
@use "../trace/logs_view" logs_view_for
@use "./file_view" exports...

export WaysMade, file_rows, value_rows, rows_value, cell_value, MANY_BARS

const MANY_BARS = 40   # a chart of a table with more rows than this starts as lines, as that many bars are too thin to read

"What a window keeps of what it made to show files in the ways that their kinds don't start in"
@def mutable struct WaysMade
  rows::Any = nothing                      # the whole value of a JSON file, and the rows of its table
  tree::Any = nothing                      # the rows of a CSV file, and the value that its tree shows
  parts::Dict{Any,Any} = Dict{Any,Any}()   # the tree and the chart of each file, kept between frames
end

"""
The rows of the table of a JSON file's whole value `root`, with the names of
the columns first. They're the rows that a filter of the file has: a row for
each thing in its list, or one row for a file that holds no list.
"""
value_rows(root) = json_table(first(json_things(root, "")))

"What the cell `text` of a table is in a tree: a number when it's written as JSON writes one, or else its text"
cell_value(text::AbstractString) =
  occursin(r"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$", text) ? json_value(Vector{UInt8}(text)) : String(text)

"""
The value that the tree of a table's rows shows: a list with a thing for each
row under the headings. A thing has the name of each column as a key. A column
with no name is called by its place, like Column 3.
"""
rows_value(rows) = begin
  isempty(rows) && return Any[]
  wide = maximum(length, rows)
  names = String[k <= length(rows[1]) && !isempty(rows[1][k]) ? rows[1][k] : "Column $k" for k in 1:wide]
  Any[JSONObject(names[1:length(row)], Any[cell_value(c) for c in row]) for row in @view rows[2:end]]
end

"The rows that the file of `v` holds, with the names of their columns first: a CSV file's table as the page has it now, a JSONL log file's flattened rows, or the table of a JSON or TOML file's values"
file_rows(v, e) = begin
  if is_log_file(v.path)
    idx = load_logs(v.path)
    key = (:logs, v.path, idx.indexed_bytes, idx.mtime)
    made = state_of(e, WaysMade)
    (made.rows !== nothing && made.rows[1] == key) || (made.rows = (key, logs_table(idx; limit=20_000)))
    return made.rows[2]
  end
  lowercase(splitext(v.path)[2]) in TREES || return current_sheet!(v, e).table.rows
  root = json_of(v.path)
  made = state_of(e, WaysMade)
  (made.rows !== nothing && made.rows[1] === root) || (made.rows = (root, value_rows(root)))
  made.rows[2]
end

way_view(v::FileView, e, note, way::Symbol) = begin
  if way == :trace
    fv = get!(() -> own!(v, flame_view_for(v.path)), state_of(e, WaysMade).parts, (:trace, v.path))
    s = trace_summary(flame_data(fv))
    s.total > 0 && note(format_trace_value(s.total, s.unit))
    return fv
  elseif way == :logs
    lv = get!(() -> own!(v, logs_view_for(v.path)), state_of(e, WaysMade).parts, (:logs, v.path))
    s = logs_summary(lv.index)
    note("$(commas(s.lines)) lines")
    return lv
  end
  way == :tree ? rows_tree(v, e, note) : way == :table ? values_table(v, e, note) : rows_chart(v, e, note)
end

"The tree of the rows of the CSV file that `v` shows. A change to the file's table makes the tree afresh."
rows_tree(v, e, note) = begin
  rows = file_rows(v, e)
  made = state_of(e, WaysMade)
  (made.tree !== nothing && made.tree[1] === rows) || (made.tree = (rows, rows_value(rows)))
  root = made.tree[2]
  t = get!(() -> own!(v, JSONTree(path=v.path)), made.parts, (:tree, v.path))
  t.root === root || plant!(t, root)
  note(json_count(root))
  t
end

"The table of the values of the JSON file that `v` shows. It's made again when the file changes, and keeps its order and what it shows, as a CSV file's table does."
values_table(v, e, note) = begin
  rows = file_rows(v, e)
  at = (:values, objectid(rows))
  (v.table isa FileSheet && v.table.at == at) || (v.table = sheet_of(Csvs.Table(rows, Csvs.numbers(rows), false, ""), at, v.table))
  sheet_view(v, e, note)
end

"The chart of the rows of the file that `v` shows, with the buttons of a `chart` block. It draws bars, or lines when the table has more than `MANY_BARS` rows."
rows_chart(v, e, note) = begin
  rows = file_rows(v, e)
  n = max(length(rows) - 1, 0)
  c = get!(state_of(e, WaysMade).parts, (:chart, v.path)) do
    made = ChartView()
    n > MANY_BARS && (made.spec.kind = :lines)
    own!(v, made)
  end
  c.table = rows
  note("$(commas(n)) row$(n == 1 ? "" : "s")")
  c
end
