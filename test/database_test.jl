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
const (; frames, at, press, release, click, typed, key) = drive(w)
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
  # The headings of the table are under the names and the table's toolbar, and the room over the table is theirs
  @test s.above > 0px
  head = s.parts[(:head, 1)]
  @test K.num(rect(head).top) ≈ K.num(K.TOPBAR_H + K.sheet_top(s) + K.TOOL_H)
  @test K.num(rect(head).top) > K.num(rect(tab(shop, "customers")).top + K.TABLE_TAB_H)
  # The top bar says how many rows there are
  @test occursin("120 rows", e.buf.about)
  # A database that the Mac lets Ladder change has no lock: its tables are yours to change
  @test K.sheet_edits(v)
  @test !K.shows_lock(e, K.page_object(e))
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
  # The rows keep the order that the heading's menu chose: the new one is first, with the biggest total
  s = v.table
  @test length(s.table.rows) == 5 && [s.table.rows[r][3] for r in s.found] == ["999.0", "120.5", "80.0", "45.25"]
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

# --- changing a database's tables --------------------------------------------

const store = database("store.db",
  "create table makers (id integer primary key, name text not null unique, town text)",
  "insert into makers values (1, 'Acme', 'Perth'), (2, 'Bolt', 'Hobart'), (3, 'Crane', 'Darwin')",
  "create table items (id integer primary key, name text not null, maker integer references makers(id), qty integer check (qty >= 0), photo blob, colour text)",
  "create index items_maker on items(maker)",
  "insert into items values (1, 'Hammer', 1, 10, x'0102', 'red'), (2, 'Saw', 2, 4, null, 'blue'), (3, 'Drill', 1, 0, null, null)",
  "create trigger items_qty after update of qty on items begin select 1; end")

"Where to click in cell `c` of row `r` of the table of `v`: near the cell's left end"
cell_spot(v, r, c) = begin
  s = v.table
  f = s.parts[:frame]
  k = findfirst(==(r), s.found)
  (K.num(f.rect[1] + K.SHEET_LINE + s.gutter + sum(s.widths[1:c-1], init=0px) - s.across) + 20,
   K.num(f.rect[2] + K.SHEET_LINE + K.TABLE_TOP + K.ROW_H * (k - 1)) + K.num(K.ROW_H) / 2)
end
"What the database at `path` gives for the SQL `sql`, as rows of text with the names of the columns first"
asked(path, sql) = K.Databases.asked(path, sql).rows
"The words of the toasts about a database"
toasted() = [(t.title, t.words) for t in K.TOASTS if t.key == :database]
"Take the toasts about a database away"
untoast() = K.untoast!(:database, in_window=e)
"Give the keys back to the page, out of any cell's field"
leave() = (key(Keys.escape); K.focus(e); frames())

@testset "a cell that you change goes in the database, and ⌘Z takes it back" begin
  v = open_file(store)
  choose(store, "items")
  s = v.table
  @test s.table.rows[1] == ["id", "name", "maker", "qty", "photo", "colour"]
  click(cell_spot(v, 3, 2)); key(Keys.enter)
  @test v.table.editing == (3, 2) && K.cell_text(v.table.input) == "Saw"
  # Esc closes it, and what's typed on the selected cell takes the place of its text
  key(Keys.escape)
  typed("Hand saw")
  key(Keys.enter)
  @test asked(store, "select name from items where id = 2")[2] == ["Hand saw"]
  @test v.table.table.rows[3][2] == "Hand saw"
  # A number goes in as a number
  key(Keys.escape)
  click(cell_spot(v, 3, 4)); typed("7"); key(Keys.enter)
  @test asked(store, "select typeof(qty), qty from items where id = 2")[2] == ["integer", "7"]
  # A cell that you empty has no value
  leave()
  click(cell_spot(v, 2, 6)); key(Keys.delete)
  @test asked(store, "select quote(colour) from items where id = 1")[2] == ["NULL"]
  leave()
  # ⌘Z takes back each change in turn, and ⌘⇧Z makes it again
  key(Keys.z, Keys.cmd)
  @test asked(store, "select colour from items where id = 1")[2] == ["red"] && v.table.table.rows[2][6] == "red"
  key(Keys.z, Keys.cmd)
  @test asked(store, "select qty from items where id = 2")[2] == ["4"]
  key(Keys.z, Keys.cmd)
  @test asked(store, "select name from items where id = 2")[2] == ["Saw"]
  key(Keys.z, Keys.cmd, Keys.shft)
  @test asked(store, "select name from items where id = 2")[2] == ["Hand saw"]
  # ⌘Z shows the table that it changes
  choose(store, "makers")
  key(Keys.z, Keys.cmd)
  @test K.chosen_table(store) == "items" && asked(store, "select name from items where id = 2")[2] == ["Saw"]
end

@testset "SQLite's refusals show in a toast, and change nothing" begin
  v = open_file(store)
  choose(store, "items")
  untoast()
  # A value that the table's rule doesn't allow
  click(cell_spot(v, 2, 4)); typed("-3"); key(Keys.enter)
  @test asked(store, "select qty from items where id = 1")[2] == ["10"]
  @test toasted() == [("Couldn't change qty", "A value breaks the table's rule qty >= 0.")]
  @test v.table.table.rows[2][4] == "10"
  leave()
  # A value that must be different from every other row's
  choose(store, "makers")
  click(cell_spot(v, 3, 2)); typed("Acme"); key(Keys.enter)
  @test toasted() == [("Couldn't change name", "Another row has the same name.")]
  @test asked(store, "select name from makers where id = 2")[2] == ["Bolt"]
  leave()
  # A cell of bytes can't be changed, and nor can its field open
  choose(store, "items")
  untoast()
  click(cell_spot(v, 2, 5)); key(Keys.enter)
  @test v.table.editing === nothing
  @test toasted() == [("Can't change this cell", "This cell holds bytes, which Ladder can't change.")]
  untoast()
end

@testset "a new row goes in the database when the field leaves it" begin
  v = open_file(store)
  choose(store, "items")
  n = length(v.table.table.rows)
  # ↓ from the last row selects a new row after it
  click(cell_spot(v, n, 2)); key(Keys.down)
  @test v.table.pick == ((n + 1, 2), (n + 1, 2)) && v.table.editing === nothing
  # SQLite refuses a row with no name, and the row stays, for you to finish
  key(Keys.tab); key(Keys.tab); typed("5"); key(Keys.enter)
  @test toasted() == [("Couldn't add the row", "name must have a value.")]
  @test v.table.draft == Dict(4 => "5") && v.table.editing !== nothing
  @test asked(store, "select count(*) from items")[2] == ["3"]
  # With a name, it goes in, and SQLite gives it the next rowid
  K.edit_cell!(v, n + 1, 2); frames()
  typed("Level"); key(Keys.enter)
  @test asked(store, "select id, name, qty from items where name = 'Level'")[2] == ["4", "Level", "5"]
  @test v.table.table.rows[end] == ["4", "Level", "", "5", "", ""] && isempty(v.table.draft)
  @test occursin("4 rows", e.buf.about)
  # Esc takes back a new row that isn't in the database yet
  typed("Tape"); key(Keys.escape)
  @test isempty(v.table.draft) && asked(store, "select count(*) from items")[2] == ["4"]
  K.focus(e); frames()
  key(Keys.z, Keys.cmd)
  @test asked(store, "select count(*) from items")[2] == ["3"] && length(v.table.table.rows) == 4
  key(Keys.z, Keys.cmd, Keys.shft)
  @test asked(store, "select name from items where id = 4")[2] == ["Level"]
  # Delete Row takes it away, and ⌘Z puts it back with its rowid
  K.delete_row!(v, 5); frames()
  @test asked(store, "select count(*) from items")[2] == ["3"] && length(v.table.table.rows) == 4
  key(Keys.z, Keys.cmd)
  @test asked(store, "select id, name from items where id = 4")[2] == ["4", "Level"]
  # A database's rows have no place of their own, so the menu of a row adds one after the last
  @test K.row_menu(v.table.table.rows) == ["Add Row", "-", "Delete Row"]
  untoast()
end

@testset "a heading's menu renames, adds and deletes a column of a database's table" begin
  v = open_file(store)
  choose(store, "items")
  head(c) = v.table.parts[(:head, c)]
  click(head(6))
  press(v.table.parts[(:action, :rename)]); release()
  @test v.table.editing == (1, 6)
  typed("shade"); key(Keys.enter)
  @test asked(store, "select name from pragma_table_info('items') where cid = 5")[2] == ["shade"]
  @test v.table.table.rows[1][6] == "shade"
  leave()
  # A new column goes after the last, as SQLite adds it there, and its heading's field opens for its name
  click(head(1))
  press(v.table.parts[(:action, :add)]); release()
  @test v.table.table.rows[1][end] == "column 7" && v.table.editing == (1, 7)
  typed("price"); key(Keys.enter)
  leave()
  @test v.table.table.rows[1][end] == "price"
  # A column with values goes, and ⌘Z brings it back, with its values, after the last
  click(head(6))
  press(v.table.parts[(:action, :delete)]); release()
  @test !("shade" in v.table.table.rows[1])
  K.focus(e); frames()
  key(Keys.z, Keys.cmd)
  @test v.table.table.rows[1][end] == "shade" && asked(store, "select shade from items where id = 1")[2] == ["red"]
  # SQLite can't delete a column that an index or a link uses, and the toast says why
  untoast()
  click(head(3))
  press(v.table.parts[(:action, :delete)]); release()
  @test toasted() == [("Couldn't delete maker", "maker is in the index items_maker and the link to makers. SQLite can't delete a column that a key, an index or a link uses.")]
  @test "maker" in v.table.table.rows[1]
  untoast()
  # ⌘Z takes back the new column's name, then the column
  key(Keys.z, Keys.cmd); key(Keys.z, Keys.cmd); key(Keys.z, Keys.cmd); key(Keys.z, Keys.cmd)
  @test asked(store, "select group_concat(name) from pragma_table_info('items')")[2] == ["id,name,maker,qty,photo,colour"]
end

@testset "a view, and a database that the Mac won't let Ladder change, are only shown" begin
  v = open_file(shop)
  choose(shop, "big_orders")
  @test !K.sheet_edits(v)
  fixed = joinpath(dir, "fixed.db")
  cp(store, fixed)
  chmod(fixed, 0o444)
  v = open_file(fixed)
  @test !K.sheet_edits(v) && K.shows_lock(e, K.page_object(e))
  click(cell_spot(v, 2, 2))
  @test v.table.editing === nothing
end

@testset "the mouse on a link shows the row that it points at, and its arrow goes there" begin
  v = open_file(store)
  choose(store, "items")
  at((10, 700)); frames()
  at(cell_spot(v, 3, 3)); frames(2)
  @test v.table.hover.at == (3, 3)
  arrow = v.table.parts[:link]
  @test rect(arrow) !== nothing
  # The card shows after a moment, with the row that the cell points at
  sleep(K.LINK_WAIT + 0.05); frames(2)
  @test v.table.hover.shown
  @test K.link_card(v, v.table.table.rows, 3, 3) !== nothing
  # A cell that isn't a link has no arrow
  at(cell_spot(v, 3, 2)); frames(2)
  @test v.table.hover === nothing
  # A click on the arrow shows the table that it points at, with the row lit
  at(cell_spot(v, 3, 3)); frames(2)
  click(v.table.parts[:link]); frames(2)
  @test K.chosen_table(store) == "makers"
  s = v.table
  r = findfirst(r -> s.table.rows[r][1] == "2", s.found)
  @test K.row_lit(s, s.table.rows, s.found[r])
  @test !K.row_lit(s, s.table.rows, s.found[1])
end

@testset "the panel at the right says what the table is made of" begin
  v = open_file(store)
  choose(store, "items")
  K.BUTTONS[:right_panel].run(e); frames(3)
  p = e.nodes[(:table_side, store)]
  @test rect(p) !== nothing
  for key in [(:column, "items", 1), (:column, "items", 3), (:link, "items", 1), (:index, "items", 1), (:trigger, "items", 1)]
    @test haskey(p.rows, key)
  end
  # A click on a link shows the table that it points at, and that table's panel says what points at it
  for _ in 1:100   # the panel slides in from the right edge of the window
    K.num(rect(p).left + rect(p).width) <= K.num(w.size[1]) && break
    sleep(0.02); frames(1)
  end
  click(p.rows[(:link, "items", 1)]); frames(2)
  @test K.chosen_table(store) == "makers"
  frames(2)
  @test haskey(p.rows, (:pointer, "makers", 1))
  K.BUTTONS[:right_panel].run(e); frames(2)
end

@testset "Diagram shows how the tables link" begin
  v = open_file(store)
  click(e.nodes[(:diagram_tab, store)]); frames(3)
  @test store in K.DB_DIAGRAM
  code = K.er_code(store)
  @test startswith(code, "erDiagram")
  @test occursin("t1[makers]", code) && occursin("integer maker FK", code) && occursin("text name UK", code)
  # A key that can be empty points at none or one row
  @test occursin("t1 |o--o{ t2 : \"maker\"", code)
  @test rect(e.nodes[(:db_diagram, store, code)]) !== nothing
  # A click on a table's name shows its rows again
  choose(store, "items")
  @test !(store in K.DB_DIAGRAM) && v.table.table.rows[1][1] == "id"
end

@testset "a big table reads the rows that show, and SQLite sorts and finds its rows" begin
  big = database("big.db",
    "create table people (id integer primary key, name text, city text, age integer)",
    "with recursive n(i) as (select 1 union all select i + 1 from n where i < 400000) " *
    "insert into people select i, 'Person ' || i, case i % 4 when 0 then 'Perth' when 1 then 'Hobart' when 2 then 'Darwin' else 'Broome' end, i % 90 from n")
  v = open_file(big)
  s = v.table
  f = s.table.rows
  @test f isa K.Databases.Fetched && f.total == 400_000
  # It reads only the first rows to start with, and finds the rest in the background
  @test length(f.kept) <= 5000
  "Wait while SQLite finds the rows"
  found() = (t = time(); while v.table.seeking !== nothing && time() - t < 60; sleep(0.05); frames(1); end; v.table)
  s = found()
  @test length(s.found) == 400_000 && occursin("400,000 rows", e.buf.about)
  # The row of totals doesn't show under a database's table, so no frame reads each row for it
  @test length(f.kept) <= 5000 && !haskey(s.parts, (:total, 4))
  # The key column is as wide as its biggest number
  @test s.natural[1] >= K.measure(K.cell_face(), "400000")
  # The order and the values that show cover the whole table, not the rows that were read
  s.sort = (4, :desc); s.picks[3] = Set(["Perth"])
  frames(1)
  @test v.table.seeking !== nothing && occursin("Finding rows of 400,000 rows", e.buf.about)
  s = found()
  @test length(s.found) == 100_000 && occursin("100,000 of 400,000 rows", e.buf.about)
  @test s.table.rows[s.found[1]][4] == "88" && s.table.rows[s.found[1]][3] == "Perth"
  # The rows far down read as they show
  e.scroll.offset = K.sheet_top(s) + K.ROW_H * 90_000
  frames(2)
  k = 90_000
  @test s.table.rows[s.found[k]][3] == "Perth" && length(f.kept) < 10_000
  # A column's menu lists the values of the whole table
  @test [x[1] for x in K.values_of(s, 3)] == ["Broome", "Darwin", "Hobart", "Perth"]
end
