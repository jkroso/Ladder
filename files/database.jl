# A SQLite database: a file that holds tables. Ladder reads one with the file
# open for reading only, so SQLite itself refuses any statement that would
# change it, and a query that a page runs can't. Only the statements at the
# end of this file change a database: each is one change to a table that you
# make in its page.
#
#     isdatabase("books.db")                    # true for a SQLite file
#     tables("books.db")                        # its tables and views, as `Thing`s
#     rows("books.db", "invoices")              # the rows of a table, as text
#     asked("books.db", "select * from items")  # the rows that a query gives
#     changed("books.db")                       # when it last changed, with its log
#     shape("books.db", "invoices")             # its columns, keys, indexes and triggers
#
# Rows come as text, as a CSV file's do: the first row has the names of the
# columns. A cell with no value (SQL's NULL) is empty, and a cell of bytes
# says how many bytes it has. This file draws nothing.

@use SQLite
@use SQLite: DBInterface
@use Tables
@use Dates

"The endings of the names of the files that are SQLite databases, when they start as one does"
const DATABASES = (".db", ".sqlite", ".sqlite3", ".db3")

"The first bytes of every SQLite file"
const MAGIC = b"SQLite format 3\0"

"""
True when the file at `path` is a SQLite database: its name ends with one of
`DATABASES`, and its first bytes are a SQLite file's. A file with such a name
and other bytes, like a cache of another app, isn't one.
"""
isdatabase(path) = begin
  lowercase(splitext(path)[2]) in DATABASES || return false
  at = mtime(path)
  kept = get(SEEN, path, nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  yes = isfile(path) && filesize(path) >= length(MAGIC) && try open(io -> read(io, length(MAGIC)), path) == MAGIC catch; false end
  length(SEEN) > 200 && empty!(SEEN)
  SEEN[path] = (at, yes)
  yes
end

# What `isdatabase` found of each file, with when the file had changed, so a page asks each frame for nothing
const SEEN = Dict{String,Tuple{Float64,Bool}}()

"""
When the database at `path` last changed. A database that keeps a log of its
changes beside it, in a file that ends in -wal, changes there first, so that
counts too.
"""
changed(path) = max(mtime(path), mtime(path * "-wal"))

"`path` as a SQLite address that opens the file for reading only. A ? or a # in the path would end it, so they're written as codes."
address(path) = "file:" * replace(abspath(path), "%" => "%25", "?" => "%3f", "#" => "%23") * "?mode=ro"

"Open the database at `path` for reading only, give it to `f`, and close it again"
reading(f, path) = begin
  db = SQLite.DB(address(path))
  try f(db) finally close(db) end
end

"A table or a view of a database"
struct Thing
  name::String
  view::Bool   # true for a view, which is a query with a name, and false for a table
end

"The tables and the views of the database at `path`, in the order that they were made. SQLite's own tables aren't among them."
tables(path) = reading(path) do db
  q = "select name, type from sqlite_schema where type in ('table', 'view') and name not like 'sqlite_%' order by rowid"
  [Thing(String(r.name), r.type == "view") for r in DBInterface.execute(db, q)]
end

"""
How the SQL that made the table or the view `name` of the database at `path`
reads, or "" when it has none
"""
schema(path, name) = reading(path) do db
  for r in DBInterface.execute(db, "select sql from sqlite_schema where name = ?", (name,))
    return r.sql isa AbstractString ? String(r.sql) : ""
  end
  ""
end

"`name` as SQL writes the name of a table: in double quotes, with each quote in it written twice"
quoted(name) = "\"" * replace(name, "\"" => "\"\"") * "\""

"`name` as a person would write it in SQL: as it is when SQL can read it so, and in quotes when it can't"
plain(name) = occursin(r"^[A-Za-z_][A-Za-z0-9_]*$", name) && !(lowercase(name) in WORDS) ? name : quoted(name)

"The words of SQL that a table's name can't be without quotes"
const WORDS = Set(split("""
  abort action add after all alter analyze and as asc attach autoincrement before begin between by cascade case cast
  check collate column commit conflict constraint create cross current default deferrable deferred delete desc detach
  distinct drop each else end escape except exclusive exists explain fail for foreign from full glob group having if
  ignore immediate in index indexed initially inner insert instead intersect into is isnull join key left like limit
  match natural no not notnull null of offset on or order outer plan pragma primary query raise recursive references
  regexp reindex release rename replace restrict right rollback row rows savepoint select set table temp temporary then
  to transaction trigger union unique update using vacuum values view virtual when where window with without"""))

"How a value of a database shows in a cell: a number as its digits, text as it is, nothing as an empty cell, and bytes by how many there are"
cell(::Missing) = ""
cell(::Nothing) = ""
cell(x::AbstractString) = String(x)
cell(x::Integer) = string(x)
cell(x::AbstractFloat) = isinteger(x) && abs(x) < 1e15 ? string(Int64(x)) * ".0" : string(x)
cell(x::AbstractVector{UInt8}) = length(x) == 1 ? "1 byte" : "$(length(x)) bytes"
cell(x) = string(x)

"What a read gives: its rows as text, whether it stopped before the last row, and why it has no rows, or \"\""
const Read = @NamedTuple{rows::Vector{Vector{String}}, more::Bool, problem::String}

"Why SQLite refused, in its own words"
problem(err) = err isa SQLite.SQLiteException ? err.msg : sprint(showerror, err)

"Why SQLite refused a change, in plain words for the refusals that Ladder knows, and in SQLite's for the rest"
refusal(err) = begin
  words = problem(err)
  column(name) = last(split(name, '.'))
  m = match(r"^NOT NULL constraint failed: (.+)$", words)
  m === nothing || return "$(column(m[1])) must have a value."
  m = match(r"^UNIQUE constraint failed: (.+)$", words)
  m === nothing || return "Another row has the same $(join(column.(split(m[1], ", ")), " and "))."
  m = match(r"^CHECK constraint failed: (.+)$", words)
  m === nothing || return "A value breaks the table's rule $(m[1])."
  occursin("FOREIGN KEY constraint failed", words) && return "The row that it points at isn't in the database."
  occursin("datatype mismatch", words) && return "A value isn't of the column's type."
  occursin("database is locked", words) && return "Another app is changing the database. Try again in a moment."
  words
end

"""
The rows that the SQL `sql` gives from the database at `path`: the names of
its columns, then `most` rows at most. With `args`, they take the places of
the ?s in the SQL.
"""
asked(path, sql::AbstractString, args=(); most=100_000) = begin
  isfile(path) || return Read((Vector{String}[], false, "There's no file at $path."))
  try
    reading(path) do db
      q = DBInterface.execute(db, sql, args)
      out = [String.(string.(Tables.columnnames(q)))]
      more = false
      for r in q
        length(out) > most && (more = true; break)
        push!(out, [cell(Tables.getcolumn(r, i)) for i in 1:length(out[1])])
      end
      Read((out, more, ""))
    end
  catch err
    Read((Vector{String}[], false, problem(err)))
  end
end

"The rows of the table or the view `name` of the database at `path`: the names of its columns, then `most` rows at most"
rows(path, name::AbstractString; most=100_000) = asked(path, "select * from " * quoted(name); most)

"How many rows the table or the view `name` of the database at `path` has, or nothing when SQLite won't say"
count_rows(path, name::AbstractString) = begin
  got = asked(path, "select count(*) from " * quoted(name))
  isempty(got.problem) && length(got.rows) == 2 ? tryparse(Int, got.rows[2][1]) : nothing
end

"`f` of each row that the SQL `sql` gives from the open database `db`, with `args` in the places of its ?s"
each(f, db, sql, args=()) = [f(r) for r in DBInterface.execute(db, sql, args)]

"The first value of the first row that the SQL `sql` gives from the open database `db`, or `missing` when it gives no row"
first_value(db, sql, args=()) = (for r in DBInterface.execute(db, sql, args); return Tables.getcolumn(r, 1); end; missing)

"`x` as text, or \"\" when it's no text, like SQL's NULL"
text(x) = x isa AbstractString ? String(x) : ""

# --- what a table is made of -----------------------------------------------------------------
#
# The database says what each table is made of: its columns, with their types
# and the rules that their values keep, the keys that link it to other tables,
# its indexes and its triggers. The page of a database shows them beside the
# table's rows, and uses them to change the rows.

"A column of a table, as the database describes it"
struct Column
  name::String
  type::String       # its type as the table declares it, like INTEGER or VARCHAR(40), or ""
  notnull::Bool      # every row must have a value in it
  default::String    # the SQL of its value in a row that's added without one, or ""
  key::Int           # its place in the table's primary key, from 1, or 0 when it isn't in the key
  made::Bool         # SQLite works its value out from the rest of the row: it's a generated column
end

"""
A foreign key of a table: the values in its `columns` are the values of the
columns `to` of a row of the table `table`, so a row points at that row
"""
struct Link
  columns::Vector{String}
  table::String
  to::Vector{String}     # the columns of the other table. When the table doesn't name them, they're its primary key.
  on_delete::String      # what SQLite does to the row when the row that it points at goes, like CASCADE or NO ACTION
  on_update::String
end

"An index of a table: the columns that it keeps in order, so that SQLite finds a row by them at once"
struct Index
  name::String
  columns::Vector{String}
  unique::Bool
  own::Bool    # the table made it for its primary key or a unique column, and not a `create index`
end

"What the database says of a table or a view"
struct Shape
  name::String
  view::Bool
  rowid::String             # what SQL calls the rowid of a row, or "" for a view and a table without rowids
  strict::Bool              # each column takes only values of its type
  columns::Vector{Column}   # as `select *` gives them
  links::Vector{Link}       # its foreign keys
  indexes::Vector{Index}
  triggers::Vector{Tuple{String,String}}   # the name and the SQL of each trigger on it
  sql::String               # the SQL that made it
end

# What `shape` found of each table, with when its database had changed, so a page asks for it once
const SHAPES = Dict{Tuple{String,String},Tuple{Float64,Union{Nothing,Shape}}}()

"""
What the database at `path` says of its table or view `name`, or nothing when
it has none of that name. It's read again when the database changes.
"""
shape(path, name) = begin
  at = changed(path)
  kept = get(SHAPES, (path, name), nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  s = reading(db -> shape_of(db, name), path)
  length(SHAPES) > 200 && empty!(SHAPES)
  SHAPES[(path, name)] = (at, s)
  s
end

"What the open database `db` says of its table or view `name`, or nothing"
shape_of(db, name) = begin
  kind = each(r -> (String(r.type), r.wr == 1, r.strict == 1), db,
              "select type, wr, strict from pragma_table_list where schema = 'main' and name = ?", (name,))
  isempty(kind) && return nothing
  type, without, strict = kind[1]
  # A hidden column of a virtual table isn't among those that `select *` gives
  columns = [c for (c, hidden) in each(db, "select * from pragma_table_xinfo(?)", (name,)) do r
               (Column(String(r.name), text(r.type), r.notnull == 1, text(r.dflt_value), r.pk, r.hidden in (2, 3)), r.hidden)
             end if hidden != 1]
  # SQL calls a row's rowid by any of three names, and a column of one of those names takes it
  free = [n for n in ("rowid", "_rowid_", "oid") if !any(c -> lowercase(c.name) == n, columns)]
  rowid = type == "view" || without || isempty(free) ? "" : free[1]
  keys = each(r -> (r.id, String(r.table), String(r.from), text(r.to), String(r.on_delete), String(r.on_update)), db,
              "select * from pragma_foreign_key_list(?) order by id, seq", (name,))
  links = Link[]
  for id in unique(first.(keys))
    parts = [k for k in keys if k[1] == id]
    to = [k[4] for k in parts]
    # A key that names no columns of the other table points at its primary key
    any(isempty, to) && (to = each(r -> String(r.name), db, "select name from pragma_table_info(?) where pk > 0 order by pk", (parts[1][2],)))
    push!(links, Link([k[3] for k in parts], parts[1][2], to, parts[1][5], parts[1][6]))
  end
  indexes = [Index(n, each(r -> r.name isa AbstractString ? String(r.name) : "(an expression)", db,
                           "select * from pragma_index_info(?) order by seqno", (n,)), u, o != "c")
             for (n, u, o) in each(r -> (String(r.name), r.unique == 1, String(r.origin)), db, "select * from pragma_index_list(?)", (name,))]
  triggers = each(r -> (String(r.name), text(r.sql)), db, "select name, sql from sqlite_schema where type = 'trigger' and tbl_name = ? order by name", (name,))
  sql = text(first_value(db, "select sql from sqlite_schema where name = ?", (name,)))
  Shape(name, type == "view", rowid, strict, columns, links, sort(indexes, by=i -> (i.own, i.name)), triggers, sql)
end

"The foreign keys of the other tables and views of the database at `path` that point at its table `name`, each with the name of its table"
pointers(path, name) = [(t.name, l) for t in tables(path) if !t.view for s in (shape(path, t.name),) if s !== nothing
                        for l in s.links if lowercase(l.table) == lowercase(name)]

"True when the column `c` of the table of `s` is its rowid by another name: SQLite gives a new row the next one"
rowid_alias(s::Shape, c::Column) = c.key == 1 && count(x -> x.key > 0, s.columns) == 1 && uppercase(c.type) == "INTEGER"

"The biggest rowid of the table of `s` in the database at `path`, or 0 for a table with no rows"
last_rowid(path, s::Shape) = reading(path) do db
  something(tryparse(Int, string(coalesce(first_value(db, "select max($(s.rowid)) from $(quoted(s.name))"), 0))), 0)
end

"""
The kind of value that a column of the type `type` keeps, by SQLite's rules:
:integer, :real, :numeric, :text, or :blob for a column with no type
"""
affinity(type) = begin
  t = uppercase(type)
  occursin("INT", t) ? :integer :
  occursin("CHAR", t) || occursin("CLOB", t) || occursin("TEXT", t) ? :text :
  isempty(t) || occursin("BLOB", t) ? :blob :
  occursin("REAL", t) || occursin("FLOA", t) || occursin("DOUB", t) ? :real : :numeric
end

# --- the rows of a big table -----------------------------------------------------------------
#
# A table can have millions of rows, too many for a page to read at once. The
# page reads the rowids of the rows that show, in the order that they show,
# and the text of a row only when it's on the screen. SQLite keeps the rows
# that show and puts them in order, for the whole table.

"How many rows of a table say what kind of thing each column holds, and are read first"
const SAMPLE = 2000
"The most rows of a table that are kept as text at once"
const MOST_KEPT = 20_000

"""
The rows of a table with rowids, as text, read from the database only when
they're asked for. The first row has the names of the columns, and the row
after it is the row whose rowid is `ids[1]`, so the rows are in the order of
`ids`. It's an AbstractVector, as the rows of a CSV file are, so a table shows
it as it shows those.
"""
mutable struct Fetched <: AbstractVector{Vector{String}}
  path::String
  shape::Shape
  heads::Vector{String}               # the names of the columns
  ids::Vector{Int}                    # the rowids of the rows, in the order that they show
  total::Int                          # how many rows the table has
  kept::Dict{Int,Vector{String}}      # the text of each row that was read, by its rowid
  bytes::Set{Tuple{Int,Int}}          # the cells of those rows that hold bytes, by rowid and column
end

Base.size(f::Fetched) = (length(f.ids) + 1,)
Base.getindex(f::Fetched, i::Int) = i == 1 ? f.heads : (id = f.ids[i-1]; haskey(f.kept, id) || fetch!(f, (id,)); f.kept[id])

"""
The rows of the table of `shape` in the database at `path`, in the order of
their rowids. The first `SAMPLE` are read at once. With `ids`, the rows are
those, in that order, as they were before the database changed.
"""
Fetched(path, shape::Shape; ids=nothing) = begin
  f = Fetched(path, shape, [c.name for c in shape.columns], Int[], 0, Dict{Int,Vector{String}}(), Set{Tuple{Int,Int}}())
  f.total = something(count_rows(path, shape.name), 0)
  f.ids = ids !== nothing ? ids :
          reading(db -> each(r -> Int(Tables.getcolumn(r, 1)), db, "select $(shape.rowid) from $(quoted(shape.name)) order by $(shape.rowid) limit ?", (SAMPLE,)), path)
  fetch!(f, @view f.ids[1:min(end, SAMPLE)])
end

"""
Read the rows of `f` whose rowids are `ids`, those that it hasn't read. A row
that's no longer in the database is empty. When SQLite can't read them, they're
empty too.
"""
fetch!(f::Fetched, ids) = begin
  want = unique(id for id in ids if !haskey(f.kept, id))
  isempty(want) && return f
  length(f.kept) + length(want) > MOST_KEPT && (empty!(f.kept); empty!(f.bytes))
  n, s = length(f.heads), f.shape
  try
    reading(f.path) do db
      for part in Iterators.partition(want, 500)
        sql = "select $(s.rowid), * from $(quoted(s.name)) where $(s.rowid) in (" * join(fill("?", length(part)), ", ") * ")"
        for r in DBInterface.execute(db, sql, collect(part))
          id = Int(Tables.getcolumn(r, 1))
          f.kept[id] = [(v = Tables.getcolumn(r, i + 1); v isa AbstractVector{UInt8} && push!(f.bytes, (id, i)); cell(v)) for i in 1:n]
        end
      end
    end
  catch err
    err isa SQLite.SQLiteException || rethrow()
  end
  for id in want
    haskey(f.kept, id) || (f.kept[id] = fill("", n))
  end
  f
end

"Read the row with the rowid `id` of `f` again, after it changed"
refetch!(f::Fetched, id) = (delete!(f.kept, id); filter!(b -> b[1] != id, f.bytes); fetch!(f, (id,)))

"The rowids of the rows of the table of `shape` in the database at `path` that the SQL `sql` keeps, in its order: see `narrowing`"
ids(path, shape::Shape, sql, args) = reading(path) do db
  each(r -> Int(Tables.getcolumn(r, 1)), db, "select $(shape.rowid) from $(quoted(shape.name)) $sql", args)
end

"""
The SQL `x` as a number: a cell's number, or the number that its text is, or
nothing (SQL's NULL) when it holds no number. `12 kg` is 12, and `twelve`
is nothing.
"""
numeric(x) = "(case when typeof($x) in ('integer', 'real') then $x when typeof($x) = 'text' and trim($x) glob '*[0-9]*' then cast(trim($x) as real) end)"

"How a value that a row's value is compared with goes in SQL: a time as SQLite writes one, and a number as a number"
sql_value(x::Dates.DateTime) = Dates.format(x, "yyyy-mm-dd HH:MM:SS.sss")
sql_value(x::Real) = Float64(x)
sql_value(x) = x

"""
The SQL that keeps the rows of the table of `shape` that show, and puts them in
order, with the values of its ?s: a `where` and an `order by`. `kinds` says
what each column holds, as csv.jl does: :number, :day, :yesno or :text.

  - `sort` is the column that the rows are in the order of, and :asc or :desc,
    or nothing for the order of their rowids. Empty cells go last whichever
    way, and so do cells that aren't of their column's kind. Text goes A to Z
    with capitals and small letters the same, numbers by their size, days by
    their time, and yes before no.
  - `words` has the words that a column's cells must have, by column.
  - `picks` has the values that a column's cells must be one of, by column.
  - `ranges` has a column, and the least and the greatest value that its
    cells can have, a number or a time, either of them nothing.
"""
narrowing(shape::Shape, kinds, sort, words, picks, ranges) = begin
  names = [quoted(c.name) for c in shape.columns]
  keep, args = String[], Any[]
  for (c, w) in words
    push!(keep, "instr(lower(cast($(names[c]) as text)), ?) > 0")
    push!(args, lowercase(w))
  end
  for (c, p) in picks
    push!(keep, "coalesce(cast($(names[c]) as text), '') in (" * join(fill("?", length(p)), ", ") * ")")
    append!(args, collect(p))
  end
  for (c, lo, hi) in ranges
    day = kinds[c] == :day
    x = day ? "julianday($(names[c]))" : numeric(names[c])
    for (bound, sign) in ((lo, ">="), (hi, "<="))
      bound === nothing && continue
      push!(keep, "$x $sign " * (day ? "julianday(?)" : "?"))
      push!(args, sql_value(bound))
    end
  end
  where = isempty(keep) ? "" : "where " * join(keep, " and ") * " "
  sort === nothing && return where * "order by $(shape.rowid)", args
  c, way = sort
  x, kind = names[c], kinds[c]
  dir = way == :desc ? "desc" : "asc"
  value = kind == :number ? (v = numeric(x); "$v is null, $v $dir, ") : kind == :day ? "julianday($x) is null, julianday($x) $dir, " : ""
  # Yes comes after no in SQL's order, as yes, true and 1 come after no, false and 0
  kind == :yesno && (dir = way == :desc ? "asc" : "desc")
  where * "order by ($x is null or $x = ''), $(value)$x collate nocase $dir, $(shape.rowid)", args
end

"""
The values of column `c` of the table `name` of the database at `path`, as
text, each with how many rows have it, or nothing when it has more than `most`.
An empty cell and a cell with no value are the same.
"""
values_in(path, name, column, most) = reading(path) do db
  x, t = quoted(column), quoted(name)
  # A column with many values says so after `most` + 1 of them, without a count of the whole table
  first_value(db, "select count(*) from (select distinct coalesce(cast($x as text), '') from $t limit ?)", (most + 1,)) > most && return nothing
  each(r -> (String(Tables.getcolumn(r, 1)), Int(Tables.getcolumn(r, 2))), db, "select coalesce(cast($x as text), '') v, count(*) from $t group by v")
end

"The least and the greatest value of column `column` of the table `name` of the database at `path`, as text, for a column of `kind` :number or :day, or \"\""
extent_in(path, name, column, kind) = reading(path) do db
  x, t = quoted(column), quoted(name)
  lo, hi = kind == :number ? each(r -> (Tables.getcolumn(r, 1), Tables.getcolumn(r, 2)), db, "select min($x), max($x) from $t where typeof($x) in ('integer', 'real')")[1] :
           kind == :day ? each(r -> (Tables.getcolumn(r, 1), Tables.getcolumn(r, 2)), db, "select min($x), max($x) from $t where julianday($x) is not null")[1] : ("", "")
  (cell(lo), cell(hi))
end

# --- changing a table ------------------------------------------------------------------------
#
# Each change opens the database to change it, does what it does in one
# transaction, and closes the database again. A change that SQLite refuses,
# like a value that a column's rules don't allow, or a database that another
# app is changing, changes nothing: it throws SQLite's words. Each gives what
# was there before, so that the change can be taken back.

"""
Open the database at `path` to change it, give it to `f` in a transaction, and
close it again. When `f` throws, nothing changes. SQLite waits up to 3 seconds
while another app changes the database.
"""
changing(f, path) = begin
  db = SQLite.DB(replace(address(path), r"\?mode=ro$" => "?mode=rw"))
  try
    DBInterface.execute(db, "pragma busy_timeout = 3000")
    DBInterface.execute(db, "begin immediate")
    try
      out = f(db)
      DBInterface.execute(db, "commit")
      out
    catch
      try DBInterface.execute(db, "rollback") catch end
      rethrow()
    end
  finally
    close(db)
  end
end

"""
What goes in `column` for the text `text`, typed in one of its cells: nothing
(SQL's NULL) for no text, or empty text in a column of text that must have a
value, and else the text. SQLite makes text a number in a column of numbers. In
a column with no type, text that's written as a number goes in as a number.
"""
value(text, column::Column) = begin
  isempty(text) && return column.notnull && affinity(column.type) == :text ? "" : missing
  affinity(column.type) == :blob || return text
  i = tryparse(Int64, text)
  i !== nothing && string(i) == text && return i
  f = tryparse(Float64, text)
  f !== nothing && isfinite(f) && cell(f) == text ? f : text
end

"The values of the row with the rowid `id` of the table of `s`, in the open database `db`, by column: all but those that SQLite works out"
row_values(db, s::Shape, id) = begin
  names = [c.name for c in s.columns if !c.made]
  out = Pair{String,Any}[]
  for r in DBInterface.execute(db, "select " * join(quoted.(names), ", ") * " from $(quoted(s.name)) where $(s.rowid) = ?", (id,))
    out = [n => Tables.getcolumn(r, i) for (i, n) in enumerate(names)]
  end
  out
end

"Put the value `v` in `column` of the row with the rowid `id` of the table of `s` in the database at `path`. It gives the value that was there."
set_cell!(path, s::Shape, id, column, v) = changing(path) do db
  old = first_value(db, "select $(quoted(column)) from $(quoted(s.name)) where $(s.rowid) = ?", (id,))
  DBInterface.execute(db, "update $(quoted(s.name)) set $(quoted(column)) = ? where $(s.rowid) = ?", (v, id))
  old
end

"""
Add a row to the table of `s` in the database at `path`, with `values`, pairs
of a column and its value. The other columns get their defaults. With `id`, the
row has that rowid. It gives the new row's rowid.
"""
add_row!(path, s::Shape, values; id=nothing) = changing(path) do db
  names = [quoted(k) for (k, _) in values]
  args = Any[v for (_, v) in values]
  id === nothing || (pushfirst!(names, s.rowid); pushfirst!(args, id))
  t = quoted(s.name)
  DBInterface.execute(db, isempty(names) ? "insert into $t default values" :
                          "insert into $t (" * join(names, ", ") * ") values (" * join(fill("?", length(names)), ", ") * ")", args)
  id === nothing ? Int(SQLite.last_insert_rowid(db)) : id
end

"Take the row with the rowid `id` away from the table of `s` in the database at `path`. It gives the row's values, by column."
delete_row!(path, s::Shape, id) = changing(path) do db
  old = row_values(db, s, id)
  DBInterface.execute(db, "delete from $(quoted(s.name)) where $(s.rowid) = ?", (id,))
  old
end

"Give the column `from` of the table `name` in the database at `path` the name `to`"
rename_column!(path, name, from, to) = changing(db -> DBInterface.execute(db, "alter table $(quoted(name)) rename column $(quoted(from)) to $(quoted(to))"), path)

"Add the column `column`, SQL that names it and can give its type and its rules, after the last column of the table `name` in the database at `path`"
add_column!(path, name, column) = changing(db -> DBInterface.execute(db, "alter table $(quoted(name)) add column $column"), path)

"""
The SQL that adds `c` to a table again after it went: its name, its type and
its default. A column that must have a value keeps that rule only with a default.
"""
column_sql(c::Column) = join(filter(!isempty, [quoted(c.name), c.type, isempty(c.default) ? "" : "default " * c.default,
                                               c.notnull && !isempty(c.default) ? "not null" : ""]), " ")

"""
Take the column `c` away from the table of `s` in the database at `path`. It
gives the column's value in each row, by rowid, so that `put_column!` can put
them back.
"""
drop_column!(path, s::Shape, c::Column) = changing(path) do db
  old = each(r -> Int(Tables.getcolumn(r, 1)) => Tables.getcolumn(r, 2), db, "select $(s.rowid), $(quoted(c.name)) from $(quoted(s.name))")
  DBInterface.execute(db, "alter table $(quoted(s.name)) drop column $(quoted(c.name))")
  old
end

"Add the column `c` that went from the table of `s` in the database at `path` again, after its last column, with its value in each row from `values`"
put_column!(path, s::Shape, c::Column, values) = changing(path) do db
  DBInterface.execute(db, "alter table $(quoted(s.name)) add column $(column_sql(c))")
  st = DBInterface.prepare(db, "update $(quoted(s.name)) set $(quoted(c.name)) = ? where $(s.rowid) = ?")
  for (id, v) in values
    ismissing(v) || DBInterface.execute(st, (v, id))
  end
  nothing
end
