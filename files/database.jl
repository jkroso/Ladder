# A SQLite database: a file that holds tables. Ladder reads one and never
# changes it. It opens the file for reading only, so SQLite itself refuses any
# statement that would change it, and a query that a page runs can't.
#
#     isdatabase("books.db")                    # true for a SQLite file
#     tables("books.db")                        # its tables and views, as `Thing`s
#     rows("books.db", "invoices")              # the rows of a table, as text
#     asked("books.db", "select * from items")  # the rows that a query gives
#     changed("books.db")                       # when it last changed, with its log
#
# Rows come as text, as a CSV file's do: the first row has the names of the
# columns. A cell with no value (SQL's NULL) is empty, and a cell of bytes
# says how many bytes it has. This file draws nothing.

@use SQLite
@use SQLite: DBInterface
@use Tables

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
