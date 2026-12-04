# Tests for a SQLite database that the page shows by itself: the names of its
# tables over the rows of one of them. See files/database_view.jl. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/database_test.jl`. They make
# databases in a temporary folder, and click in a window that isn't on the
# screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl" rect
@use SQLite
@use SQLite: DBInterface
@use "./drive" drive
const px = K.px

const dir = mktempdir()

"Make the database `name` in the folder of the tests, with the SQL `statements`"
database(name, statements...) = begin
  path = joinpath(dir, name)
  db = SQLite.DB(path)
  foreach(s -> DBInterface.execute(db, s), statements)
  close(db)
  path
end

const shop = database("shop.db",
  "create table customers (id integer primary key, name text, city text)",
  "insert into customers values " * join(("($i, 'Customer $i', '$(("Perth", "Hobart", "Darwin")[i % 3 + 1])')" for i in 1:120), ", "),
  "create table orders (id integer primary key, customer integer, total real, placed text, scan blob)",
  "insert into orders values (1, 3, 120.5, '2026-11-02', x'010203'), (2, 5, 80, '2026-11-20', null), (3, 3, 45.25, '2026-12-01', null)",
  "create view big_orders as select * from orders where total > 100")
const page = joinpath(dir, "notes.md")
write(page, "# Notes\n\nSome words.\n")

const e = K.build_editor(page)
const w = Window(e, size=(1200px, 800px))
const (; frames, click) = drive(w)
frames()
K.focus(e)

"Show the file at `path` in the page, and return its FileView"
open_file(path) = begin
  K.open!(e, path)
  e.scroll.offset = 0px
  frames(3)
  only(n for n in values(e.nodes) if n isa K.FileView && n.path == path)
end

"The TableTab of the table `name` of the database at `path`"
tab(path, name) = e.nodes[(:table_tab, path, name)]
"Click the name of the table `name` of the database at `path`"
choose(path, name) = (click(tab(path, name)); frames(2))

@testset "a database file shows the names of its tables, and the rows of the first" begin
  @test K.Databases.isdatabase(shop)
  v = open_file(shop)
  s = v.table
  @test s isa K.FileSheet
  # The first table shows first, with its columns' names as headings
  @test s.table.rows[1] == ["id", "name", "city"]
  @test length(s.table.rows) == 121
  @test s.table.rows[2] == ["1", "Customer 1", "Hobart"]
  # Each table and view has its name over the rows, in the order that the database made them
  for name in ("customers", "orders", "big_orders")
    @test rect(tab(shop, name)) !== nothing
  end
  @test !tab(shop, "orders").view && tab(shop, "big_orders").view
  @test K.num(rect(tab(shop, "customers")).left) < K.num(rect(tab(shop, "orders")).left)
  # The headings of the table are under the names, and the room over the table is theirs
  @test s.above > 0px
  head = s.parts[(:head, 1)]
  @test K.num(rect(head).top) ≈ K.num(K.TOPBAR_H + K.sheet_top(s))
  @test K.num(rect(head).top) > K.num(rect(tab(shop, "customers")).top + K.TABLE_TAB_H)
  # The top bar says how many rows there are
  @test occursin("120 rows", e.buf.about)
  # Ladder only reads a database
  @test K.readonly(e.buf)
  @test !K.sheet_edits(v)
end

@testset "a click on a name shows that table, from its top" begin
  v = open_file(shop)
  choose(shop, "orders")
  s = v.table
  @test s.table.rows[1] == ["id", "customer", "total", "placed", "scan"]
  @test length(s.table.rows) == 4
  # A cell with no value is empty, and a cell of bytes says how many it has
  @test s.table.rows[2][5] == "3 bytes" && s.table.rows[3][5] == ""
  # Its numbers are at the right of their cells
  @test s.right[3]
  @test K.chosen_table(shop) == "orders"
  # Another table starts at its top
  choose(shop, "customers")
  e.scroll.offset = 400px
  frames(2)
  K.choose_table!(v, "orders")
  frames(2)
  @test e.scroll.offset == 0px
  # A view shows its rows too
  choose(shop, "big_orders")
  @test v.table.table.rows[2][1] == "1" && length(v.table.table.rows) == 2
  # The heading's menu sorts the rows, as a CSV file's does
  choose(shop, "orders")
  s = v.table
  s.sort = (3, :desc)
  frames(2)
  @test [s.table.rows[r][3] for r in s.found] == ["120.5", "80.0", "45.25"]
end

@testset "the table shows the database's new rows when it changes" begin
  v = open_file(shop)
  choose(shop, "orders")
  @test length(v.table.table.rows) == 4
  sleep(1.1)   # so that the file's time of change is a new one
  db = SQLite.DB(shop)
  DBInterface.execute(db, "insert into orders values (4, 7, 999, '2026-12-05', null)")
  close(db)
  frames(3)
  @test length(v.table.table.rows) == 5 && v.table.table.rows[end][3] == "999.0"
end

@testset "a file whose name ends in .db but isn't a database" begin
  other = joinpath(dir, "cache.db")
  write(other, rand(UInt8, 3000))
  @test !K.Databases.isdatabase(other)
  v = open_file(other)
  @test !(v.table isa K.FileSheet)
  @test v.button isa K.HexButton   # it says that it's a binary file
end

@testset "a database with no tables" begin
  empty = database("empty.db", "create table t (x integer)", "drop table t")
  v = open_file(empty)
  @test v.table isa K.FileSheet && occursin("has no tables", v.table.table.problem)
end

@testset "under a path, a database shows the first rows of its first table" begin
  t, said = K.db_tabled(shop)
  @test t.rows[1] == ["id", "name", "city"] && length(t.rows) == 121
  @test said == "3 tables, the first is customers"
  @test K.file_icon(shop) == "database"
end

# --- blocks that read a database ---------------------------------------------

const notes = joinpath(dir, "shop notes.md")
write(notes, """
# Shop

```query
from: shop.db
select city, count(*) as customers
from customers
where id <= 30
group by city
sort: city, Z to A
```

```filter
from: shop.db
at: orders
where: total > 50
```

```query
from: shop.db
delete from orders
```

```query
```
""")

"The view of block `n` of the language `lang` of the page of notes"
block(lang, n) = e.nodes[(:block, lang, notes, n)]
"The lines of block `n` of the language `lang`, inside its fences"
lines_of(lang, n) = (s = K.block_lines(e.buf, lang, n); e.buf.lines[s[1]+1:s[2]-1])
"What the block `v` shows, as rows with its headings first"
shown(v) = (found = K.filter_shown!(v); found.subset === nothing ? nothing : K.filter_table(found.data, found.subset))

@testset "a query block shows the rows that its SQL gives" begin
  K.open!(e, notes)
  e.scroll.offset = 0px
  frames(3)
  q = block(K.QUERY, 1)
  @test q.spec.sql == ["select city, count(*) as customers", "from customers", "where id <= 30", "group by city"]
  # The sort line works on the rows that the SQL gives, as in a filter
  @test shown(q) == [["city", "customers"], ["Perth", "10"], ["Hobart", "10"], ["Darwin", "10"]]
  # Its SQL shows under its top
  @test rect(q) !== nothing
  # A filter reads a table of the database that its at line names
  @test shown(block(K.FILTER, 1)) == [["id", "customer", "total", "placed", "scan"], ["1", "3", "120.5", "2026-11-02", "3 bytes"],
                                      ["2", "5", "80.0", "2026-11-20", ""], ["4", "7", "999.0", "2026-12-05", ""]]
  # A query can't change the database
  d = K.filter_shown!(block(K.QUERY, 2)).data
  @test d.problem == "Ladder only reads shop.db, so a query can't change it."
  @test K.Databases.count_rows(shop, "orders") == 4
end

@testset "a query that SQLite can't run, or that names no database, says why" begin
  q = block(K.QUERY, 2)
  K.write_block!(q, K.QUERY, ["from: shop.db", "selec * form orders"]); frames(2)
  @test startswith(K.filter_shown!(q).data.problem, "SQLite can't run this query on shop.db: near \"selec\"")
  K.write_block!(q, K.QUERY, ["from: notes.md", "select 1"]); frames(2)
  @test K.filter_shown!(q).data.problem == "A query reads a SQLite database, and notes.md isn't one."
  K.write_block!(q, K.QUERY, ["from: shop.db"]); frames(2)
  @test occursin("Write the SQL", K.filter_shown!(q).data.problem)
end

@testset "a query block with no database picks one, and starts with its first table" begin
  q = block(K.QUERY, 3)
  @test K.picks_file(q) && K.source_words(q) == "Choose a database"
  p = K.load_picker(q)
  @test p.files(shop) && !p.files(page)
  p.at = shop
  frames(3)
  @test lines_of(K.QUERY, 3) == ["from: shop.db", "select * from customers"]
  @test length(shown(q)) == 121
  @test K.Databases.plain("order") == "\"order\"" && K.Databases.plain("big_orders") == "big_orders"
end

@testset "a filter of a database names its tables when its at line names none of them" begin
  f = block(K.FILTER, 1)
  K.write_block!(f, K.FILTER, ["from: shop.db", "at: invoices"]); frames(2)
  @test K.filter_shown!(f).data.problem == "shop.db has no table called invoices. Its tables are customers, orders, big_orders."
  # With no at line, it reads the first table
  K.write_block!(f, K.FILTER, ["from: shop.db"]); frames(2)
  @test shown(f)[1] == ["id", "name", "city"]
  @test K.save_name(f) == "shop (filtered).csv"
end
