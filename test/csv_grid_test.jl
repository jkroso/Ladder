# Tests for a table that fills the window: the numbers of its rows, the cells
# you select, what the keys do to them, the toolbar's search field and buttons,
# the row of totals, and the columns you hide and make wider. See
# blocks/csv_grid.jl. Run them with `julia -O0 --project=. test/csv_grid_test.jl`.
# They write CSV files into a temporary folder, and click and type in a window
# that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# pictures of the table there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

"The words of each `Text` in `node`, a node that `describe` made"
texts(node, out=String[]) = begin
  node isa K.Text ? push!(out, node.content) : node isa K.GeometricUI && foreach(n -> texts(n, out), node.children)
  out
end

const dir = mktempdir()
file(name, text) = (path = joinpath(dir, name); write(path, text); path)

const stock = file("stock.csv", """
Item,Price,Qty,Note
Paint,\$12.50,4,Two coats
Timber,\$40,10,Pine
Nails,\$3,100,Box
Glue,\$8.25,2,
Screws,\$5,50,Brass
""")
const page = file("stock.md", "# Stock\n")

const e = K.build_editor(page)
const w = Window(e, size=(1400px, 900px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w)
frames()
K.focus(e)

"Show the file at `path` in the page, and return its FileView"
open_file(path) = begin
  K.open!(e, path)
  e.scroll.offset = 0px
  frames(3)
  only(n for n in values(e.nodes) if n isa K.FileView && n.path == path)
end

v = open_file(stock)
sheet() = v.table::K.FileSheet
picked() = sheet().pick
said() = K.pick_said(sheet())
lines() = e.buf.lines
"The cells of column `c` of the rows that show, in their order"
column(c) = [sheet().table.rows[r][c] for r in sheet().found]
"The left of column `c` in the window"
left_of(c) = (s = sheet(); K.num(s.parts[:frame].rect[1] + K.SHEET_LINE + s.gutter + sum(s.widths[1:c-1], init=0px) - s.across))
"The middle of row `k` of the rows that show, down the window"
row_y(k) = (s = sheet(); K.num(s.parts[:frame].rect[2] + K.SHEET_LINE + K.TABLE_TOP + K.ROW_H * (k - 1) + K.ROW_H / 2))
"A place in the cell in the `k`th row that shows, column `c`"
place(k, c) = (left_of(c) + 8, row_y(k))
"A place on the number of the `k`th row that shows"
number(k) = (K.num(sheet().parts[:frame].rect[1] + K.SHEET_LINE + sheet().gutter / 2), row_y(k))
"The text the window keeps as its copy"
copied() = clipboard(w)

@testset "each row has its number at the left, and a click selects a cell" begin
  s = sheet()
  @test s.gutter == K.gutter_width(s.table.rows) && s.gutter >= 40px
  @test K.TABLE_TOP == K.TOOL_H + K.HEAD_H
  shot("grid")
  click(place(2, 2))
  @test picked() == ((3, 2), (3, 2)) && sheet().editing === nothing && w.focus === e
  @test said() == [("", "Row 2, Price")]
  # ⇧ and a click selects from the cell that was selected to that one
  click(place(4, 3), Keys.shft)
  @test picked() == ((3, 2), (5, 3))
  @test K.pick_cells(sheet()) == ([3, 4, 5], [2, 3])
  # The toolbar says how many cells hold something, and their sum, their average and the smallest and the largest
  @test said() == [("", "3 rows × 2 columns"), ("Count", "6"), ("Sum", "163.25"), ("Average", "27.21"), ("Smallest", "2"), ("Largest", "100")]
  shot("grid-picked")
  # A click on a row's number selects the row, and ⇧ and a click selects the rows between
  click(number(1))
  @test picked() == ((2, 1), (2, 4))
  click(number(3), Keys.shft)
  @test picked() == ((2, 1), (4, 4)) && K.pick_rows(sheet()) == [2, 3, 4]
  # A drag down the cells selects them
  press(place(1, 1)); at(place(3, 2)); release()
  @test picked() == ((2, 1), (4, 2))
  # A click past the rows selects nothing
  click((K.num(sheet().parts[:frame].rect[1]) + 200, 800))
  @test picked() === nothing
end

@testset "the arrow keys move the selection" begin
  click(place(1, 1))
  key(Keys.right); key(Keys.down)
  @test picked() == ((3, 2), (3, 2))
  # ⇧ makes the selection bigger, from where it started
  key(Keys.down, Keys.shft); key(Keys.right, Keys.shft)
  @test picked() == ((3, 2), (4, 3))
  # ⌘ goes to the last row or column, and ⌘⇧ selects to there
  key(Keys.down, HOLD_CMD)
  @test picked() == ((6, 3), (6, 3))
  key(Keys.left, HOLD_CMD, Keys.shft)
  @test picked() == ((6, 3), (6, 1))
  # Home and End go to the ends of the row, and with ⌘ to the ends of the table
  key(Keys._end)
  @test picked() == ((6, 4), (6, 4))
  key(Keys.home, Keys.shft)
  @test picked() == ((6, 4), (6, 1))
  key(Keys.home, HOLD_CMD)
  @test picked() == ((2, 1), (2, 1))
  key(Keys._end, HOLD_CMD, Keys.shft)
  @test picked() == ((2, 1), (6, 4))
  key(Keys.up, HOLD_CMD); key(Keys.left, HOLD_CMD)
  @test picked() == ((2, 1), (2, 1))
  # Up from the first row, it stays
  key(Keys.up)
  @test picked() == ((2, 1), (2, 1))
  # Esc selects the cell the selection ends at, then nothing
  key(Keys.right, Keys.shft)
  key(Keys.escape)
  @test picked() == ((2, 2), (2, 2))
  key(Keys.escape)
  @test picked() === nothing
  # ⌘A selects every cell
  key(Keys.a, Keys.cmd)
  @test picked() == ((2, 1), (6, 4))
  key(Keys.escape); key(Keys.escape)
end

@testset "⌘C copies the cells as a spreadsheet does" begin
  click(place(1, 1)); click(place(2, 2), Keys.shft)
  key(Keys.c, Keys.cmd)
  @test copied() == "Paint\t\$12.50\nTimber\t\$40"
  # A cell with a tab or a quote in it goes in quotes
  @test K.pasted_block("a\t\"b\tc\"\n\"say \"\"hi\"\"\"\td\n") == [["a", "b\tc"], ["say \"hi\"", "d"]]
end

@testset "keys change the cells that are selected, each in one change" begin
  b = e.buf
  # Delete takes the text out of the cells
  click(place(1, 4)); click(place(2, 4), Keys.shft)
  key(Keys.backspace)
  @test lines()[2] == "Paint,\$12.50,4," && lines()[3] == "Timber,\$40,10,"
  key(Keys.z, Keys.cmd)
  @test lines()[2] == "Paint,\$12.50,4,Two coats" && lines()[3] == "Timber,\$40,10,Pine"
  # ⌘D copies the top row of the selection down
  click(place(1, 3)); click(place(3, 3), Keys.shft)
  key(Keys.d, Keys.cmd)
  @test column(3)[1:3] == ["4", "4", "4"]
  key(Keys.z, Keys.cmd)
  @test column(3)[1:3] == ["4", "10", "100"]
  # Paste puts a block of cells from the selected cell on, and selects them
  click(place(4, 1))
  K.paste_cells!(v, "Tape\t\$2\nWire\t\$6\nRope\t\$9\n")
  @test lines()[5] == "Tape,\$2,2," && lines()[6] == "Wire,\$6,50,Brass" && lines()[7] == "Rope,\$9,," && lines()[8] == ""
  @test picked() == ((5, 1), (7, 2))
  # It's one change
  key(Keys.z, Keys.cmd)
  @test lines()[5] == "Glue,\$8.25,2," && lines()[6] == "Screws,\$5,50,Brass" && lines()[7] == ""
  # One value goes in each cell that's selected
  click(place(1, 4)); click(place(2, 4), Keys.shft)
  K.paste_cells!(v, "Done")
  @test column(4)[1:2] == ["Done", "Done"]
  key(Keys.z, Keys.cmd)
  # ⌘X copies the cells, then takes their text out
  click(place(5, 4))
  key(Keys.x, Keys.cmd)
  @test copied() == "Brass" && column(4)[5] == ""
  key(Keys.z, Keys.cmd)
  @test column(4)[5] == "Brass"
  # Several rows go together
  click(number(2)); click(number(3), Keys.shft)
  K.delete_rows!(v, K.pick_rows(sheet())); frames()
  @test column(1) == ["Paint", "Glue", "Screws"]
  key(Keys.z, Keys.cmd)
  @test column(1) == ["Paint", "Timber", "Nails", "Glue", "Screws"]
  @test K.rows_menu(sheet().table.rows, 2) == ["Add Row Above", "Add Row Below", "-", "Delete 2 Rows"]
  # Delete on rows that are empty already takes them away, and selects the row that's then in their place
  click(place(2, 1)); click(place(3, 4), Keys.shft)
  key(Keys.backspace)
  @test lines()[3] == ",,," && lines()[4] == ",,,"
  key(Keys.backspace)
  @test column(1) == ["Paint", "Glue", "Screws"]
  @test picked() == ((3, 4), (3, 4))
  key(Keys.z, Keys.cmd)
  @test lines()[3] == ",,," && lines()[4] == ",,,"
  key(Keys.z, Keys.cmd)
  @test column(1) == ["Paint", "Timber", "Nails", "Glue", "Screws"]
  # A row that has text in a cell that isn't selected stays
  click(place(4, 4))
  key(Keys.backspace)
  @test column(1) == ["Paint", "Timber", "Nails", "Glue", "Screws"]
  K.save!(b)
end

@testset "the search field shows the rows with its words" begin
  s = sheet()
  f = s.finder
  @test f isa K.SearchField && rect(f) !== nothing
  click(f)
  @test w.focus === f.sub
  typed("pine")
  @test column(1) == ["Timber"] && occursin("1 of 5 rows", e.buf.about)
  # Each word must be in a cell of the row, in any column
  foreach(_ -> key(Keys.backspace), 1:4)
  typed("s b")
  @test column(1) == ["Nails", "Screws"]
  shot("grid-search")
  # Reset shows when the table shows less than the file, and takes the search away
  @test K.changed_view(sheet()) && haskey(sheet().parts, (:button, :reset))
  key(Keys.enter)
  @test w.focus === e && sheet().search == "s b"
  click(sheet().parts[(:button, :reset)])
  @test isempty(sheet().search) && length(column(1)) == 5 && K.cell_text(sheet().finder) == ""
  # Esc in the field takes its words away
  click(sheet().finder); typed("glue")
  @test column(1) == ["Glue"]
  key(Keys.escape)
  @test length(column(1)) == 5
  key(Keys.escape)
  @test w.focus === e
end

@testset "a column can be hidden, and Columns shows it again" begin
  s = sheet()
  click(middle(rect(s.parts[(:head, 4)])))
  @test haskey(sheet().parts, (:action, :hide))
  onkey(sheet().parts[(:action, :hide)], KeyPress{Keys.mouse_left}(0, w)); frames()
  K.close_sheet_menu!(v); frames()
  @test 4 in sheet().hidden && sheet().widths[4] == 0px
  # The other columns keep their widths
  @test sheet().widths[1:3] == sheet().natural[1:3]
  # The arrows skip it
  click(place(1, 3)); key(Keys.right)
  @test picked() == ((2, 3), (2, 3))
  click(sheet().parts[(:button, :columns)])
  @test K.columns_open(w)
  shot("grid-columns")
  # Each line of the list says its column's name
  @test [only(texts(K.describe(sheet().parts[(:tick, c)]))) for c in 1:4] == ["Item", "Price", "Qty", "Note"]
  onkey(sheet().parts[(:tick, 4)], KeyPress{Keys.mouse_left}(0, w)); frames()
  @test isempty(sheet().hidden) && sheet().widths[4] > 0px
  click(sheet().parts[(:button, :columns)])
  @test !K.columns_open(w)
end

@testset "a drag of a heading's edge makes its column wider" begin
  s = sheet()
  edge = s.parts[(:edge, 1)]
  was = s.widths[1]
  x, y = middle(rect(edge))
  press((x, y)); at((x + 60, y)); release()
  @test sheet().chosen[1] == was + 60px && sheet().widths[1] == was + 60px
  # Reset puts its width back
  click(sheet().parts[(:button, :reset)])
  @test isempty(sheet().chosen)
end

@testset "the row of totals says the sum of a column of numbers" begin
  s = sheet()
  @test K.total_kind(s, 2) == :sum && K.total_kind(s, 1) == :none
  @test K.total_text(s, 2, :sum) == ("\$68.75", "\$68.75")
  @test K.total_text(s, 3, :mean)[1] == "33.2" && K.total_text(s, 3, :most)[1] == "100" && K.total_text(s, 4, :count)[1] == "4"
  # Money keeps its cents, and a number that isn't money has no zero at its end
  @test K.total_text(s, 2, :least)[1] == "\$3.00" && K.total_text(s, 2, :most)[1] == "\$40.00" && K.total_text(s, 2, :mean)[1] == "\$13.75"
  # A total counts the rows that show
  s.search = "pine"
  K.sheet_rows!(e, s)
  @test K.total_text(s, 3, :sum)[1] == "10"
  s.search = ""
  K.sheet_rows!(e, s)
  @test K.total_text(s, 3, :sum)[1] == "166"
  # A click on a total offers the others
  @test K.total_choices(:number) == [:sum, :mean, :least, :most, :count, :none] && K.total_choices(:text) == [:count, :none]
  @test haskey(sheet().parts, (:total, 3))
  sheet().totals[3] = :mean
  frames()
  @test K.total_kind(sheet(), 3) == :mean
  shot("grid-totals")
end

# A table of 10 columns of long words, which is wider than the window
const wide = file("wide.csv", join(("Column $c" for c in 1:10), ",") * "\n" *
  join((join(("Long words in row $r of column $c" for c in 1:10), ",") for r in 1:3), "\n") * "\n")

@testset "a chevron at an end of the headings moves the table by a column" begin
  u = open_file(wide)
  s = u.table::K.FileSheet
  chevron(side) = s.parts[(:shift, side)]
  # At first only the columns at the right are out of sight, so only the right end has a chevron
  @test !K.more_columns(s, -1) && K.more_columns(s, 1)
  @test haskey(s.parts, (:shift, 1)) && !haskey(s.parts, (:shift, -1))
  # It's at the right end of the headings, over the line under them
  r, f = rect(chevron(1)), s.parts[:frame].rect
  @test isapprox(K.num(r.left + r.width), K.num(f[1] + f[3] - K.SHEET_LINE), atol=0.5)
  @test isapprox(K.num(r.top), K.num(f[2] + K.SHEET_LINE + K.TOOL_H), atol=0.5) && r.height == K.HEAD_H - K.TABLE_LINE
  shot("grid-chevron")
  # A click puts the second column at the left, and the first column's chevron shows
  click(chevron(1)); frames()
  @test s.across == s.widths[1]
  @test K.more_columns(s, -1) && rect(chevron(-1)) !== nothing
  # The left one is in the corner over the row numbers, beside the first heading, which it doesn't cover
  @test isapprox(K.num(rect(chevron(-1)).left + rect(chevron(-1)).width), K.num(f[1] + K.SHEET_LINE + s.gutter - K.TABLE_LINE), atol=0.5)
  # The click was the chevron's, so no heading's menu opened and nothing was sorted
  @test s.asking == 0 && s.sort === nothing
  click(chevron(1)); frames()
  @test s.across == s.widths[1] + s.widths[2]
  shot("grid-chevrons")
  # The left one goes back a column at a time
  click(chevron(-1)); frames()
  @test s.across == s.widths[1]
  click(chevron(-1)); frames()
  @test s.across == 0px && !K.more_columns(s, -1)
  # At the right end, the table goes as far as it can, and the right chevron goes
  for _ in 1:10
    K.more_columns(s, 1) || break
    click(chevron(1)); frames()
  end
  @test s.across == K.most_across(s) > 0px && !K.more_columns(s, 1)
  # Going left from there puts a whole column at the left
  click(chevron(-1)); frames()
  @test s.across in K.column_starts(s)
end

@testset "a sum of money keeps its cents" begin
  written(x, before="\$", after=""; cents=true) = K.marked_figure(x, before, after, cents)
  @test written(67.2) == "\$67.20" && written(1173.5) == "\$1,173.50" && written(9) == "\$9.00" && written(0) == "\$0.00"
  @test written(-67.2) == "−\$67.20"
  @test written(67.2, "€") == "€67.20" && written(67.2, "A\$") == "A\$67.20" && written(67.2, "", " USD") == "67.20 USD" && written(1.5, "", " AUD/kg") == "1.50 AUD/kg"
  # Prices that are all whole have a whole sum, and an average of them has cents when it needs them
  @test written(45; cents=false) == "\$45" && written(22.5; cents=false) == "\$22.50"
  # Part of a cent stays, and so does a number that isn't money
  @test written(0.00123) == "\$0.00123"
  @test written(67.2, "", "") == "67.2" && written(67.2, "", "kg") == "67.2kg" && written(67.2, "", " RPM") == "67.2 RPM"

  # In a table: the row of totals, and what the toolbar says of the cells that are selected
  v = open_file(file("cents.csv", "Item,Price,Kilos\nA,\$37.65,1.5\nB,\$29.55,2\n"))
  s = v.table
  @test K.total_text(s, 2, :sum) == ("\$67.20", "\$67.20") && K.total_text(s, 3, :sum)[1] == "3.5"
  s.pick = ((2, 2), (3, 2))
  @test ("Sum", "\$67.20") in K.pick_said(s) && ("Average", "\$33.60") in K.pick_said(s)
end
