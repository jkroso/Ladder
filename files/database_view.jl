# A SQLite database in the page: the names of its tables, the rows of one,
# what each table is made of, and how the tables link
#
# A database file that the sidebar opens shows the names of its tables in a
# row at the top of the page, and the rows of one of them under it. The rows
# show as a CSV file's do: as wide as the window, with menus on the headings
# that sort them and show fewer of them. See "a CSV file in the page". The
# first table shows first. A click on another name shows that one, from the
# top. A view, which is a query that the database keeps with a name, has an
# eye in place of the table's picture. Names that don't fit on one row go on
# to the next. After the names, Diagram shows how the tables link.
#
# A table can have millions of rows. The page reads only the rows that show,
# and SQLite sorts the whole table and finds the rows that the headings keep.
# While it does that for a table of more than `SYNC_ROWS` rows, the top bar
# says so and the rows that showed stay. When the database changes, as when an
# app writes to it, the table shows its new rows. The top bar says how many
# rows the table has, and how many show.
#
# The panel at the right, which the button at the right of the top bar shows,
# says what the table is made of: see "the structure of a table".

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe handled ishovered cursor redraw_in! Icon click_starts! click_ends! popup! close_popup! window_of reuse! Mermaid
@use "github.com/jkroso/URI.jl/FS" => FS
@use "./database" => Databases
@use "../base" exports...
@use "../blocks/csv_view" exports...
@use "../blocks/csv_grid" exports...
@use "../blocks/math_view" isdiagram

export TableTab, TABLE_TAB_H, TABLE_TAB_GAP, table_tab_width, table_tab_rows, database_view, choose_table!, DatabaseFile,
       DiagramTab, DB_DIAGRAM, er_code, TableChange, DB_UNDO, DB_REDO, SYNC_ROWS, TableSide, LinkButton, LINK_KEY, LINK_WAIT,
       column_link, link_card, go_link!, MARK_TIME

const TABLE_TAB_H = 28px     # how tall the name of a table is
const TABLE_TAB_GAP = 6px    # between two names, and between two rows of them
const TABS_UNDER = 10px   # between the names and the table
push!(BLOCK_ICONS, "database", "table", "eye", "diagram-3", "key-fill", "link-45deg", "box-arrow-up-right", "box-arrow-in-down-left",
      "lightning-charge", "sort-down", "arrow-right-circle", "list-columns-reverse")

"A file whose name ends as a SQLite database's does"
const DatabaseFile = Union{(FS.File{Symbol(x)} for d in Databases.DATABASES for x in (d[2:end], uppercase(d[2:end])))...}

"The name of a table or a view of a database, over its rows. A click shows that table."
@def mutable struct TableTab <: SemanticUI
  of::Any = nothing     # the FileView of the database
  name::String = ""
  view::Bool = false    # it's a view, and not a table
end

"The name after those of a database's tables that shows the diagram of how they link, in place of a table's rows"
@def mutable struct DiagramTab <: SemanticUI
  of::Any = nothing     # the FileView of the database
end

"The databases whose pages show the diagram of their tables, by path"
const DB_DIAGRAM = Set{String}()

"How wide the name `t` is, with its picture and the room round them"
table_tab_width(t::TableTab) = 10px + 13px + 6px + measure(Face(SANS, "", 13px, colours.ink, false), t.name) + 12px
table_tab_width(t::DiagramTab) = 10px + 13px + 6px + measure(Face(SANS, "", 13px, colours.ink, false), "Diagram") + 12px

"True when the table of `t` is the one that shows"
chosen(t::TableTab) = chosen_table(t.of.path) == t.name && !(t.of.path in DB_DIAGRAM)

"A name over a database's rows, with its picture, lit when `on`"
tab_look(icon, name, on, hovered) =
  Row(height(TABLE_TAB_H), padding(0px, 12px, 0px, 10px), radius(TABLE_TAB_H / 2), child_gap=6px, Alignment.Center, name="Table",
      background(on ? colours.chip : hovered ? colours.hover : clear), border(1px, :solid, on ? colours.chip_line : clear),
    Icon(icon, size=13px, color=on ? colours.ink : colours.dim),
    Box(label(name, 13px, color=on ? colours.ink : colours.dim)))

describe(t::TableTab) = tab_look(t.view ? "eye" : "table", t.name, chosen(t), ishovered(t))
describe(t::DiagramTab) = tab_look("diagram-3", "Diagram", t.of.path in DB_DIAGRAM, ishovered(t))

cursor(::Union{TableTab,DiagramTab}) = :hand
onmouse(::Union{TableTab,DiagramTab}, ::MouseMove) = handled
onkey(t::Union{TableTab,DiagramTab}, ev::KeyPress{Keys.mouse_left}) = (click_starts!(t, ev); handled)
onkey(t::TableTab, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> choose_table!(t.of, t.name), t, ev)
onkey(t::DiagramTab, ev::KeyRelease{Keys.mouse_left}) = click_ends!(t, ev) do
  v = t.of
  stop_edit!(v)
  push!(DB_DIAGRAM, v.path)
  editor(v).scroll.offset = 0px
  redraw_in!(v, 0)
end

"Show the table `name` of the database that `v` shows, from its top"
choose_table!(v, name) = begin
  stop_edit!(v)
  delete!(DB_DIAGRAM, v.path)
  DB_CHOSEN[v.path] = name
  e = editor(v)
  e.scroll.offset = 0px
  redraw_in!(v, 0)
  handled
end

"""
The names in `tabs` on rows that are no wider than `wide`, and how tall the rows
are with the room under them
"""
table_tab_rows(tabs, wide) = begin
  lines, used = Vector{Any}[Any[]], 0px
  for t in tabs
    w = table_tab_width(t)
    !isempty(lines[end]) && used + w > wide && (push!(lines, Any[]); used = 0px)
    push!(lines[end], t)
    used += w + TABLE_TAB_GAP
  end
  rows = [Row(height(TABLE_TAB_H), child_gap=TABLE_TAB_GAP, Alignment.Center, line...) for line in lines]
  rows, length(lines) * TABLE_TAB_H + (length(lines) - 1) * TABLE_TAB_GAP + TABS_UNDER
end

"""
What the page of the database that `v` shows has: the names of its tables
and views, then the rows of the one that's chosen, or the diagram of how its
tables link. Nothing for a file whose name ends as a database's does, but isn't
one. `note(words)` adds to what the top bar says of the file.
"""
database_view(v, e, note) = begin
  Databases.isdatabase(v.path) || return nothing
  things, problem = database_things(v.path)
  s = current_sheet!(v, e)
  tabs = Any[node!(() -> TableTab(of=v, name=t.name), e, (:table_tab, v.path, t.name)) for t in things]
  for (tab, t) in zip(tabs, things)
    tab.of, tab.view = v, t.view
  end
  any(t -> !t.view, things) && push!(tabs, (d = node!(() -> DiagramTab(of=v), e, (:diagram_tab, v.path)); d.of = v; d))
  rows, high = table_tab_rows(tabs, e.width)
  s.above = isempty(tabs) ? 0px : high
  top = isempty(tabs) ? () : (Column(width(grow=grow), height(high), Alignment.Start, child_gap=TABLE_TAB_GAP, rows...),)
  words(why) = Box(width(grow=grow), padding(30px, 0px), Text(why, size=13px, family=SANS, color=colours.dim, wrap=WrapMode.words))
  if v.path in DB_DIAGRAM
    code = er_code(v.path)
    n = count(t -> !t.view, things)
    note("$n table$(n == 1 ? "" : "s")")
    isdiagram(code) || return Column(width(grow=grow), Alignment.Start, top..., words("Ladder can't draw how these tables link."))
    shown = node!(() -> (d = Shown(value=Mermaid(code)); own!(d, d.value); d), e, (:db_diagram, v.path, code))
    return Column(width(grow=grow), Alignment.Start, top..., Box(width(grow=grow), padding(10px, 0px), Alignment.Start, shown))
  end
  isempty(s.table.problem) || return Column(width(grow=grow), Alignment.Start, top..., words(s.table.problem))
  Column(width(grow=grow), Alignment.Start, top..., sheet_view(v, e, note))
end

# --- the diagram of a database's tables --------------------------------------------------------
#
# Diagram, after the names of a database's tables, shows a box for each table
# with its columns and their types, and a line from a table to each table that
# points at it with a foreign key. A key is marked PK, a column that points at
# another table FK, and a column whose values are all different UK. The line has
# a bar at the end of the table that's pointed at, for one row, or a bar and a
# ring when the key can be empty, and a crow's foot at the other end, for none,
# one or many rows. Its words are the columns that point. It's an entity
# relationship diagram, drawn as a Mermaid diagram is: see math_view.jl.

# The code of the diagram of each database, with when the database changed
const ER_CODES = Dict{String,Tuple{Float64,String}}()

"`text` as one word of an entity relationship diagram: its spaces are underscores"
er_word(text) = isempty(text) ? "any" : replace(text, r"\s+" => "_", '"' => "'")

"The code of the Mermaid diagram of how the tables of the database at `path` link"
er_code(path) = begin
  at = Databases.changed(path)
  kept = get(ER_CODES, path, nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  shapes = [s for t in first(database_things(path)) if !t.view for s in (Databases.shape(path, t.name),) if s !== nothing]
  ids = Dict(lowercase(s.name) => "t$i" for (i, s) in enumerate(shapes))
  lines = ["erDiagram"]
  for (i, s) in enumerate(shapes)
    pointing = Set(c for l in s.links for c in l.columns)
    unique = Set(only(x.columns) for x in s.indexes if x.unique && length(x.columns) == 1)
    push!(lines, "  t$i[$(replace(s.name, ']' => ')'))] {")
    for c in s.columns
      keys = join(filter(!isempty, [c.key > 0 ? "PK" : "", c.name in pointing ? "FK" : "", c.key == 0 && c.name in unique ? "UK" : ""]), ", ")
      push!(lines, "    $(er_word(lowercase(c.type))) $(er_word(c.name))" * (isempty(keys) ? "" : " " * keys))
    end
    push!(lines, "  }")
  end
  for (i, s) in enumerate(shapes), l in s.links
    to = get(ids, lowercase(l.table), nothing)
    (to === nothing || to == "t$i") && continue
    # A key that can be empty points at none or one row
    one = all(n -> any(c -> c.name == n && (c.notnull || c.key > 0), s.columns), l.columns) ? "||" : "|o"
    push!(lines, "  $to $one--o{ t$i : \"$(join(l.columns, ", "))\"")
  end
  code = join(lines, "\n")
  length(ER_CODES) > 20 && empty!(ER_CODES)
  ER_CODES[path] = (at, code)
  code
end

# --- the rows of a big table -----------------------------------------------------------------
#
# The rows of a table with rowids are a `Databases.Fetched`, and these methods
# are what a table of rows does with them, in place of what it does with the
# rows of a CSV file, which it has in memory. See "a table of a database" in
# csv_view.jl.

"A table with more rows than this is sorted, and its rows found, in the background, so the window doesn't wait"
const SYNC_ROWS = 300_000

"The rows of the table that `v` shows, when the database reads them as they show, or nothing"
fetched(v) = (s = v.table; s isa FileSheet && s.table.rows isa Databases.Fetched ? s.table.rows : nothing)

"""
The rows of `s` that show, which SQLite finds in the whole table: the rows that
the headings keep, in the order that's chosen. In a big table, the rows that
showed stay while SQLite finds them.
"""
sheet_rows!(e, s::FileSheet, f::Databases.Fetched) = begin
  if s.seeking !== nothing
    key, task = s.seeking
    istaskdone(task) || (redraw_in!(e, 0.1); return s.found)
    s.seeking = nothing
    got = try fetch(task) catch err; err end
    if got isa Vector{Int}
      # What it found counts only when it's what the headings keep now
      key[1] == s.sort && key[2] == s.filters && key[3] == s.picks && key[4] == s.bounds && rows_found!(e, s, f, key, got)
    else
      toast!(:database, "Couldn't find the rows", Databases.problem(got isa TaskFailedException ? got.task.exception : got), in_window=e)
      s.sought = sought_key(s)
    end
  end
  sought(s) && return s.found
  key = sought_key(s)
  ranges = [(c, typed_worth(s, c, a), typed_worth(s, c, z, last=true)) for (c, (a, z)) in s.bounds]
  sql, args = Databases.narrowing(f.shape, s.kinds, s.sort, s.filters, s.picks, ranges)
  if f.total <= SYNC_ROWS
    ids = try Databases.ids(f.path, f.shape, sql, args) catch err
      err isa Databases.SQLite.SQLiteException || rethrow()
      toast!(:database, "Couldn't find the rows", Databases.problem(err), in_window=e)
      f.ids
    end
    rows_found!(e, s, f, key, ids)
  else
    s.seeking = (key, Threads.@spawn Databases.ids(f.path, f.shape, sql, args))
    redraw_in!(e, 0.1)
  end
  s.found
end

"""
Show the rows of `f` with the rowids `ids`, found for `key`. When the order or
what the headings keep changed, the page goes back to the top of the table. The
row that a link went to shows.
"""
rows_found!(e, s::FileSheet, f::Databases.Fetched, key, ids) = begin
  s.sought === nothing || (e.scroll.offset = min(e.scroll.offset, sheet_top(s)))
  f.ids = ids
  s.sought, s.found = key, 2:length(ids)+1
  empty!(s.cut)
  if s.marked !== nothing && !s.marked[3]
    k = findfirst(==(s.marked[1]), ids)
    k === nothing || (s.marked = (s.marked[1], time(), true); show_marked!(e, s, k + 1))
  end
  s
end

values_of(s::FileSheet, f::Databases.Fetched, c::Int) = begin
  got = try Databases.values_in(f.path, f.shape.name, f.heads[c], FEW_VALUES) catch err
    err isa Databases.SQLite.SQLiteException || rethrow()
    nothing
  end
  got === nothing && return nothing
  counts = Dict(got)
  [(value, counts[value]) for value in in_order(s, first.(got), c, :asc, value -> value)]
end

extent(s::FileSheet, f::Databases.Fetched, c::Int) =
  try Databases.extent_in(f.path, f.shape.name, f.heads[c], s.kinds[c]) catch err
    err isa Databases.SQLite.SQLiteException || rethrow()
    ("", "")
  end

row_total(f::Databases.Fetched) = f.total
rows_note(s::FileSheet, f::Databases.Fetched, n) = begin
  held = "$(commas(f.total)) row$(f.total == 1 ? "" : "s")"
  s.seeking === nothing || return s.sort === nothing && !narrowed(s) ? "Reading $held…" : "Finding rows of $held…"
  n < f.total || narrowed(s) ? "$(commas(n)) of $held" : held
end
show_rows!(f::Databases.Fetched, shown) = (Databases.fetch!(f, (f.ids[r-1] for r in shown if 2 <= r <= length(f))); nothing)

# --- changing a table ------------------------------------------------------------------------
#
# A table of a database that your Mac lets you change is yours to change, as a
# CSV file's table is: see "changing a CSV file". A view isn't, as it's a query,
# and neither is a table without rowids, nor a database that's only shown, which
# has the lock in the top bar. Each change goes in the database at once.
#
#   - What you type in a cell goes in the database when the field closes.
#     SQLite makes text a number in a column of numbers. A cell that you empty
#     has no value (SQL's NULL), except in a column of text that must have one.
#     A cell of bytes can't be changed, and nor can a column that SQLite works
#     out from the rest of the row.
#   - Return in the last row, or Add Row in a row's menu, opens a new row after
#     the last. It goes in the database when the field leaves the row, with
#     what you typed. Its other columns get their defaults, and SQLite gives a
#     new rowid. Esc takes the new row back.
#   - Delete Row takes the row away. The heading's menu renames a column, adds
#     one after the last, or takes one away with its values.
#   - When SQLite refuses a change, as for a value that the column's rules
#     don't allow, a toast says why in SQLite's words, and nothing changes. A
#     new row that it refuses stays, for you to finish.
#   - ⌘Z takes the last change back, and ⌘⇧Z makes it again, from the
#     database's page, even after another table shows. The table that it
#     changes shows. A column that went comes back after the last column. What
#     SQLite did by itself, like a trigger, isn't taken back.

"A change that Ladder made to a table of a database, which ⌘Z takes back: see `page_undo!`"
struct TableChange
  table::String
  what::Symbol    # :set, :add_row, :delete_row, :rename, :add_column or :drop_column
  id::Int         # the rowid of the row that changed, or 0
  column::Any     # the name of the column that changed, or for :drop_column the Column that went
  old::Any        # what was there: a value, a row's values by column, a column's name, or a column's values by rowid
  new::Any        # what's there now: a value, a row's values by column, or a column's name
end

"The changes to each database that ⌘Z takes back, by its path, the last last"
const DB_UNDO = Dict{String,Vector{TableChange}}()
"The changes to each database that ⌘Z took back, which ⌘⇧Z makes again"
const DB_REDO = Dict{String,Vector{TableChange}}()

"Keep `c` as the last change to the database of `v`, for ⌘Z"
done!(v, c::TableChange) = begin
  stack = get!(Vector{TableChange}, DB_UNDO, v.path)
  length(stack) >= 200 && popfirst!(stack)
  push!(stack, c)
  empty!(get!(Vector{TableChange}, DB_REDO, v.path))
  untoast!(:database, in_window=editor(v))
  v
end

"Do `f`. When SQLite refuses, say why in a toast, which says that Ladder couldn't `what`, and give nothing."
attempt(f, v, what) =
  try f() catch err
    err isa Databases.SQLite.SQLiteException || rethrow()
    toast!(:database, "Couldn't $what", Databases.refusal(err), in_window=editor(v))
    nothing
  end

"Note that the table of `v` has what the database holds now, after Ladder changed it, so that it isn't read again"
caught_up!(v) = (s = v.table::FileSheet; s.at = (:database, Databases.changed(v.path), s.at[3]); v)

"Read the table of `v` again from the database, keeping its order and what it shows, as after a change to its columns"
read_table_again!(v) = begin
  s = v.table
  s isa FileSheet && s.at isa Tuple && length(s.at) == 3 && (s.at = (:database, 0.0, s.at[3]))
  current_sheet!(v, editor(v))
end

"Read the row with the rowid `id` of the table of `v` again, after a change to it"
row_changed!(v, f::Databases.Fetched, id) = begin
  s = v.table::FileSheet
  Databases.refetch!(f, id)
  k = findfirst(==(id), f.ids)
  k === nothing || filter!(((at, _),) -> at[1] != k + 1, s.cut)
  empty!(s.values)
  caught_up!(v)
end

sheet_edits(v, f::Databases.Fetched) = !f.shape.view && iswritable(v.path)
row_menu(::Databases.Fetched) = ["Add Row", "-", "Delete Row"]

fixed_cell(v, f::Databases.Fetched, r, c) = begin
  r == 1 && return false
  column = f.shape.columns[c]
  why = column.made ? "SQLite works out $(column.name) from the rest of the row." :
        r <= length(f) && (f.ids[r-1], c) in f.bytes ? "This cell holds bytes, which Ladder can't change." : ""
  isempty(why) && return false
  news!(:database, "Can't change this cell", why, in_window=editor(v))
  true
end

put_cell!(v, f::Databases.Fetched, r, c, text) = begin
  s = v.table::FileSheet
  if r == 1
    from = f.heads[c]
    (isempty(text) || text == from) && return v
    attempt(v, "rename $from") do
      Databases.rename_column!(v.path, f.shape.name, from, text)
      done!(v, TableChange(f.shape.name, :rename, 0, text, from, text))
      read_table_again!(v)
    end
  elseif r <= length(f)
    text == f[r][c] && return v
    column, id = f.shape.columns[c], f.ids[r-1]
    new = Databases.value(text, column)
    attempt(v, "change $(column.name)") do
      old = Databases.set_cell!(v.path, f.shape, id, column.name, new)
      done!(v, TableChange(f.shape.name, :set, id, column.name, old, new))
    end
    row_changed!(v, f, id)
  else
    # A new row goes in the database when the field leaves it
    isempty(text) ? delete!(s.draft, c) : (s.draft[c] = text)
  end
  v
end

leave_row!(v, f::Databases.Fetched) = begin
  s = v.table::FileSheet
  isempty(s.draft) && return true
  values = Pair{String,Any}[f.shape.columns[c].name => Databases.value(text, f.shape.columns[c]) for (c, text) in sort!(collect(s.draft))]
  id = attempt(() -> Databases.add_row!(v.path, f.shape, values), v, "add the row")
  id === nothing && return false
  done!(v, TableChange(f.shape.name, :add_row, id, "", nothing, values))
  empty!(s.draft)
  # The new row stays after the last, where it was typed, until the rows are found again
  push!(f.ids, id)
  f.total += 1
  s.found = 2:length(f)
  row_changed!(v, f, id)
  true
end

add_row!(v, f::Databases.Fetched, r, below) = begin
  c = something(findfirst(c -> !c.made && !Databases.rowid_alias(f.shape, c), f.shape.columns), 1)
  edit_cell!(v, length(f) + 1, c)
end

delete_row!(v, f::Databases.Fetched, r) = begin
  s = v.table::FileSheet
  2 <= r <= length(f) || return v
  id = f.ids[r-1]
  old = attempt(() -> Databases.delete_row!(v.path, f.shape, id), v, "delete the row")
  old === nothing && return v
  done!(v, TableChange(f.shape.name, :delete_row, id, "", old, nothing))
  deleteat!(f.ids, r - 1)
  delete!(f.kept, id)
  f.total -= 1
  s.found = 2:length(f)
  empty!(s.cut)
  empty!(s.values)
  caught_up!(v)
end

add_column!(v, f::Databases.Fetched, c) = begin
  taken = Set(lowercase.(f.heads))
  name = first(n for n in ("column $i" for i in length(f.heads)+1:typemax(Int)) if !(n in taken))
  attempt(v, "add a column") do
    Databases.add_column!(v.path, f.shape.name, Databases.quoted(name))
    done!(v, TableChange(f.shape.name, :add_column, 0, name, nothing, name))
  end === nothing && return v
  s = read_table_again!(v)
  # Its heading's field opens, for its name
  edit_cell!(v, 1, length(s.widths))
end

delete_column!(v, f::Databases.Fetched, c) = begin
  column = f.shape.columns[c]
  # SQLite can't take away a column that a key, an index or a link uses
  uses = [[x.own ? "a key of the table" : "the index $(x.name)" for x in f.shape.indexes if column.name in x.columns];
          ["the link to $(l.table)" for l in f.shape.links if column.name in l.columns]]
  column.key > 0 && pushfirst!(uses, "a key of the table")
  isempty(uses) || return (toast!(:database, "Couldn't delete $(column.name)",
                                  "$(column.name) is in $(join(unique(uses), ", ", " and ")). SQLite can't delete a column that a key, an index or a link uses.", in_window=editor(v)); v)
  attempt(v, "delete $(column.name)") do
    old = Databases.drop_column!(v.path, f.shape, column)
    done!(v, TableChange(f.shape.name, :drop_column, 0, column, old, nothing))
  end === nothing && return v
  read_table_again!(v)
  v
end

page_undo!(e, o::DatabaseFile, again::Bool) = begin
  path = string(o.path)
  list = get(again ? DB_REDO : DB_UNDO, path, TableChange[])
  isempty(list) && return false
  v = get(e.nodes, (:fileview, path), nothing)
  v isa FileView && stop_edit!(v, keep=false)
  c = pop!(list)
  done = try
    change_back!(path, c, again)
    true
  catch err
    err isa InterruptException && rethrow()
    toast!(:database, again ? "Couldn't make the change again" : "Couldn't take the change back", Databases.refusal(err), in_window=e)
    false
  end
  done ? push!(get!(Vector{TableChange}, again ? DB_UNDO : DB_REDO, path), c) : push!(list, c)
  # The table that it changes shows, as the database has it now
  if done && v isa FileView
    untoast!(:database, in_window=e)
    chosen_table(path) == c.table && !(path in DB_DIAGRAM) ? read_table_again!(v) : choose_table!(v, c.table)
  end
  true
end

"Make the change `c` to the database at `path` again, with `again`, or take it back"
change_back!(path, c::TableChange, again) = begin
  s = Databases.shape(path, c.table)
  s === nothing && error("The database has no table $(c.table) now.")
  if c.what == :set
    Databases.set_cell!(path, s, c.id, c.column, again ? c.new : c.old)
  elseif c.what in (:add_row, :delete_row)
    (c.what == :add_row) == again ? Databases.add_row!(path, s, again ? c.new : c.old; id=c.id) : Databases.delete_row!(path, s, c.id)
  elseif c.what == :rename
    Databases.rename_column!(path, c.table, again ? c.old : c.new, again ? c.new : c.old)
  elseif c.what == :add_column
    column = findfirst(x -> x.name == c.column, s.columns)
    again ? Databases.add_column!(path, c.table, Databases.quoted(c.column)) :
            column === nothing ? error("$(c.table) has no column $(c.column) now.") : Databases.drop_column!(path, s, s.columns[column])
  elseif c.what == :drop_column
    again ? Databases.drop_column!(path, s, c.column) : Databases.put_column!(path, s, c.column, c.old)
  end
  nothing
end

# A database that Ladder can change has no lock
shows_lock(e, o::DatabaseFile) = (path = string(o.path); !(Databases.isdatabase(path) && iswritable(path)))

# --- links between tables --------------------------------------------------------------------
#
# A column of a foreign key points at a row of another table. The mouse on one
# of its cells shows an arrow at the cell's right, and after `LINK_WAIT`, a
# card with the row that it points at: its table, and the name and the value of
# each column. A click on the arrow shows that table, with the row lit in the
# middle of the window for `MARK_TIME` seconds. The card goes when the mouse
# leaves the cell, while a key like ⌘ is held, and while the mouse button is
# down.

const LINK_KEY = :table_link   # the key of the popup with a card of a row
const LINK_WAIT = 0.25         # seconds that the mouse rests on a cell before its card shows
const LINK_CARD_W = 320px
const MARK_TIME = 2.0          # seconds that the row that a link went to is lit

"The arrow at the right of a cell that points at a row of another table. A click goes to that row."
@def mutable struct LinkButton <: SemanticUI
  of::Any = nothing           # the FileView
  at::Tuple{Int,Int} = (0, 0) # the row and the column of its cell
end

describe(b::LinkButton) = Box(fixed(16px), Alignment.Center, radius(4px), background(ishovered(b) ? colours.hover : clear),
                              Icon("arrow-right-circle", size=11px, color=ishovered(b) ? colours.ink : colours.dim))
cursor(::LinkButton) = :hand
onkey(b::LinkButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::LinkButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> go_link!(b.of, b.at...), b, ev)

"The foreign key of the table of `f` that column `c` is in, or nothing. A key of that column alone comes first."
column_link(f::Databases.Fetched, c) = begin
  name = f.heads[c]
  keys = [l for l in f.shape.links if name in l.columns]
  isempty(keys) ? nothing : keys[argmin([length(l.columns) for l in keys])]
end

"The cell of a column of links under the mouse in the window `w`, in the table of `v`, which has a value, or nothing"
link_cell(v, f::Databases.Fetched, w) = begin
  s = v.table::FileSheet
  (unmodified(w) && s.editing === nothing) || return nothing
  at = cell_at(v, w.mouse[1], w.mouse[2])
  (at !== nothing && 2 <= at[1] <= length(f) && column_link(f, at[2]) !== nothing && !isempty(f[at[1]][at[2]])) ? at : nothing
end

hover_cell!(v, f::Databases.Fetched, w) = begin
  h = (v.table::FileSheet).hover
  (h === nothing ? nothing : h.at) == link_cell(v, f, w) || redraw_in!(v, 0)
  nothing
end

cell_end(v, f::Databases.Fetched, r, c) = begin
  s = v.table::FileSheet
  h = s.hover
  (h === nothing || h.at != (r, c)) && return ()
  b = sheet_part!(() -> LinkButton(of=v), v, :link)
  b.of, b.at = v, (r, c)
  ((get(s.right, c, false) ? () : (Box(width(grow=grow)),))..., b)
end

row_lit(s::FileSheet, f::Databases.Fetched, r) = s.marked !== nothing && 2 <= r <= length(f) && f.ids[r-1] == s.marked[1] && time() - s.marked[2] < MARK_TIME

peek_link!(v, f::Databases.Fetched) = begin
  s = v.table::FileSheet
  w = window_of(v)
  w === nothing && return nothing
  # The lit row goes dark when its time is up
  s.marked !== nothing && (left = MARK_TIME - (time() - s.marked[2])) > 0 && redraw_in!(v, left)
  frame = get(s.parts, :frame, nothing)
  # The arrow is the FileView's, and not the frame's, so the mouse on it is on the table too
  arrow = get(s.parts, :link, nothing)
  at = frame !== nothing && (ishovered(frame) || arrow !== nothing && ishovered(arrow)) ? link_cell(v, f, w) : nothing
  was = s.hover
  if at === nothing
    was === nothing && return nothing
    s.hover = nothing
    close_popup!(w, LINK_KEY)
    return redraw_in!(v, 0)
  end
  # While the mouse button is down, as on the arrow, the card hides
  if Keys.mouse_left in w.keys && was !== nothing && was.at == at
    was.shown && (close_popup!(w, LINK_KEY); s.hover = (at=at, since=time(), shown=false))
    return nothing
  end
  if was === nothing || was.at != at
    was === nothing || close_popup!(w, LINK_KEY)
    s.hover = (at=at, since=time(), shown=false)
    redraw_in!(v, 0)
    return redraw_in!(v, LINK_WAIT)
  end
  was.shown && return nothing
  wait = LINK_WAIT - (time() - was.since)
  wait > 0 && return redraw_in!(v, wait)
  s.hover = (at=at, since=was.since, shown=true)
  r, c = at
  k = findfirst(==(r), s.found)
  k === nothing && return nothing
  x = frame.rect[1] + SHEET_LINE + sum(s.widths[1:c-1], init=0px) - s.across
  y = frame.rect[2] + SHEET_LINE + HEAD_H + ROW_H * (k - 1)
  popup!(w, link_card(v, f, r, c), anchor=(x, y, s.widths[c], ROW_H), placement=:below, gap=4px, key=LINK_KEY, input=false)
  nothing
end

"The values that row `r` of `f` has in the columns of the foreign key `l`, as text"
link_values(f::Databases.Fetched, l::Databases.Link, r) = [f[r][something(findfirst(==(n), f.heads), 1)] for n in l.columns]

"The SQL that finds the row that the values of the foreign key `l` point at, in its table: what goes after `select`"
link_sql(l::Databases.Link, what) = "select $what from $(Databases.quoted(l.table)) where " * join(["$(Databases.quoted(t)) = ?" for t in l.to], " and ") * " limit 1"

"The card of the row that the cell in row `r`, column `c` of the table of `v` points at"
link_card(v, f::Databases.Fetched, r, c) = begin
  l = column_link(f, c)
  values = link_values(f, l, r)
  got = Databases.asked(v.path, link_sql(l, "*"), values)
  k = found_colours()
  head = Row(width(grow=grow), child_gap=6px, Alignment.Center, Icon("table", size=12px, color=k.dim),
             Box(label(l.table, 13px, color=k.ink, weight="Semibold")))
  lines = if !isempty(got.problem)
    (Box(width(grow=grow), Text(got.problem, size=12px, family=SANS, color=k.dim, wrap=WrapMode.words)),)
  elseif length(got.rows) < 2
    (label("$(l.table) has no row with $(join(l.to, ", ")) $(join(values, ", ")).", 12px, color=k.dim),)
  else
    names, row = got.rows
    shown = min(length(names), 12)
    ([Row(width(grow=grow), child_gap=10px, Alignment.Center,
          Box(width(110px), clip_x=true, Alignment.Start, label(names[i], 12px, color=k.dim)),
          Box(width(grow=grow), clip_x=true, Alignment.Start, label(isempty(row[i]) ? "–" : first(row[i], 200), 12px, color=k.ink)))
      for i in 1:shown]...,
     (length(names) > shown ? (label("and $(length(names) - shown) more columns", 11px, color=k.dim),) : ())...,
     label("Click the arrow to go to this row.", 11px, color=k.dim))
  end
  Column(width(LINK_CARD_W), padding(10px, 12px), radius(8px), child_gap=5px, Alignment.Start,
         background(k.frame), border(1px, :solid, k.line), shadow(0, 6, 16, k.shade), name="Linked row", head, lines...)
end

"""
Show the row that the cell in row `r`, column `c` of the table of `v` points
at: its table, with the row lit in the middle of the window
"""
go_link!(v, r, c) = begin
  f = fetched(v)
  e = editor(v)
  f === nothing && return handled
  l = column_link(f, c)
  l === nothing && return handled
  values = link_values(f, l, r)
  target = Databases.shape(v.path, l.table)
  close_popup!(window_of(v), LINK_KEY)
  target === nothing && return (news!(:database, "Can't go to the row", "The database has no table $(l.table).", in_window=e); handled)
  id = isempty(target.rowid) ? missing : Databases.asked(v.path, link_sql(l, target.rowid), values)
  id = id isa Databases.Read && length(id.rows) == 2 ? tryparse(Int, id.rows[2][1]) : nothing
  id === nothing && !isempty(target.rowid) &&
    return (news!(:database, "Can't go to the row", "$(l.table) has no row with $(join(l.to, ", ")) $(join(values, ", ")).", in_window=e); handled)
  choose_table!(v, l.table)
  s = current_sheet!(v, e)
  id === nothing && return handled
  # The row is lit once SQLite has found the rows, and shows in the middle of the window
  s.marked = (id, time(), false)
  sheet_rows!(e, s)
  handled
end

"Scroll the page so that row `r` of the table of `s`, which the page of `e` shows, is in the middle of the window"
show_marked!(e, s::FileSheet, r) = begin
  k = findfirst(==(r), s.found)
  k === nothing && return nothing
  _, h = window_size(e)
  top = sheet_top(s) + HEAD_H + ROW_H * (k - 1)
  e.scroll.offset = max(0px, top - (h - TOPBAR_H) / 2)
  nothing
end

# --- the structure of a table ----------------------------------------------------------------
#
# The panel at the right of a database's page says what the table that shows
# is made of. The button at the right end of the top bar shows it and hides it.
#
#   - Its columns, in their order: a key for each column of the primary key, a
#     link for a column that points at another table, its type, and its rules:
#     not null, unique, its default, and whether SQLite works it out. A click
#     scrolls the table sideways to the column.
#   - Links to: each foreign key, the columns that point and the table and the
#     columns that they point at, with what SQLite does when that row goes. A
#     click shows that table.
#   - Linked from: the foreign keys of other tables that point at this one. A
#     click shows that table.
#   - Its indexes and its triggers, and the SQL that made it.

"The panel at the right of the page of a database: what the table that shows is made of"
@def mutable struct TableSide <: SemanticUI
  path::String = ""
  rows::Dict{Any,Any} = Dict{Any,Any}()   # its lines, kept between frames: see `page_row!`
  scroll::Scroll = Scroll(width(grow=grow), height(grow=grow), scrollbar_inset=0px)
end

page_side(e, o::DatabaseFile) = (path = string(o.path); Databases.isdatabase(path) ? node!(() -> TableSide(path=path), e, (:table_side, path)) : nothing)
side_name(e, ::DatabaseFile) = "the table's structure"
side_icon(e, ::DatabaseFile) = "list-columns-reverse"

"How much room the panel of a table leaves at each side of what it shows"
const SIDE_EDGE = 10px

describe(p::TableSide) = begin
  e = editor(p)
  name = chosen_table(p.path)
  s = isempty(name) ? nothing : try Databases.shape(p.path, name) catch; nothing end
  v = get(e.nodes, (:fileview, p.path), nothing)
  band = side_band(e)
  toggle = button(e, :right_panel, "list-columns-reverse")
  toggle.icon = "list-columns-reverse"
  title = Row(width(grow=grow), (band > 0px ? (height(band), padding(0px, 4px, 0px, 12px)) : (padding(4px, 4px, 0px, 12px),))...,
              Alignment.Center, child_gap=8px, Icon(s !== nothing && s.view ? "eye" : "table", size=13px, color=colours.dim),
              Box(width(grow=grow), clip_x=true, Alignment.Start, label(name, 13px, weight="Semibold")), toggle)
  body = s === nothing ? (page_note("This database has no tables."),) : structure_lines(p, v isa FileView ? v : nothing, s)
  Column(width(grow=grow), height(grow=grow), Alignment.Start, title,
    reuse!(p.scroll, Column(width(grow=grow), height(grow=grow), Alignment.Start, padding(0px, SIDE_EDGE, 10px, SIDE_EDGE), clip_x=true,
                            name="Structure", body...)))
end

"A line of the panel of a table, with an icon, words, and fainter words after them. A click on it does `act` with the window."
side_line(p, key, act, icon, words, more="") = page_row!(p, key, act,
  Box(fixed(14px), Alignment.Center, (isempty(icon) ? () : (Icon(icon, size=11px, color=colours.dim),))...),
  Box(label(words, 13px)), Box(width(grow=grow)), (isempty(more) ? () : (Box(label(more, 12px, color=colours.faint)),))...)

"What the panel of a table says of the table of `s`, in the database that `v` shows"
structure_lines(p, v, s::Databases.Shape) = begin
  path = p.path
  go(name) = v === nothing ? nothing : (_ -> choose_table!(v, name))
  f = v === nothing ? nothing : fetched(v)
  about = s.view ? "A view: a query that the database keeps by its name. Its rows are only shown." :
          f !== nothing && f.shape.name == s.name ? "$(commas(f.total)) row$(f.total == 1 ? "" : "s")" * (s.strict ? ". Each column takes only values of its type." : "") :
          isempty(s.rowid) ? "A table without rowids. Its rows are only shown." : ""
  pointing = Dict(n => l for l in s.links for n in l.columns)
  uniques = Set(only(x.columns) for x in s.indexes if x.unique && length(x.columns) == 1)
  column_words(c) = join(filter(!isempty, [isempty(c.type) ? "any type" : lowercase(c.type), c.notnull ? "not null" : "",
                                           c.key == 0 && c.name in uniques ? "unique" : "", isempty(c.default) ? "" : "default $(c.default)",
                                           c.made ? "generated" : ""]), " · ")
  columns = [side_line(p, (:column, s.name, i), v === nothing ? nothing : (_ -> show_cell!(v, 1, i)),
                       c.key > 0 ? "key-fill" : haskey(pointing, c.name) ? "link-45deg" : "", c.name, column_words(c))
             for (i, c) in enumerate(s.columns)]
  action(a) = a == "NO ACTION" ? "" : "on delete " * lowercase(a)
  links = [side_line(p, (:link, s.name, i), go(l.table), "box-arrow-up-right", "$(join(l.columns, ", ")) → $(l.table)",
                     join(filter(!isempty, [join(l.to, ", "), action(l.on_delete)]), " · "))
           for (i, l) in enumerate(s.links)]
  from = try Databases.pointers(path, s.name) catch; Tuple{String,Databases.Link}[] end
  pointers = [side_line(p, (:pointer, s.name, i), go(t), "box-arrow-in-down-left", "$t.$(join(l.columns, ", "))", join(l.to, ", "))
              for (i, (t, l)) in enumerate(from)]
  indexes = [side_line(p, (:index, s.name, i), nothing, "sort-down", x.name, join(filter(!isempty, [join(x.columns, ", "), x.unique ? "unique" : ""]), " · "))
             for (i, x) in enumerate(s.indexes)]
  triggers = [side_line(p, (:trigger, s.name, i), nothing, "lightning-charge", t[1]) for (i, t) in enumerate(s.triggers)]
  section(name, lines) = isempty(lines) ? () : (Box(height(10px)), page_heading("$name  ·  $(length(lines))"), lines...)
  sql = isempty(s.sql) ? () : (Box(height(10px)), page_heading("SQL"),
    [Box(width(grow=grow), padding(2px, 8px, 1px, 8px), Text(isempty(strip(l)) ? " " : String(l), size=12px, family=CODE_FONT, subfamily=CODE_STYLE, color=colours.dim, wrap=WrapMode.words))
     for l in split(s.sql, '\n')]...)
  ((isempty(about) ? () : (Box(width(grow=grow), padding(0px, 8px, 6px, 8px), Text(about, size=12px, family=SANS, color=colours.dim, wrap=WrapMode.words)),))...,
   section("Columns", columns)..., section("Links to", links)..., section("Linked from", pointers)...,
   section("Indexes", indexes)..., section("Triggers", triggers)..., sql...)
end
