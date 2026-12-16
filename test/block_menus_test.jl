# The menu of a right-click on each kind of block has what that block can do
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" window_of px SemanticUI ConcreteRect
@use "github.com/jkroso/UI.jl/Interface/draw" index_rects!
@use "./drive.jl" drive
@use Test: @testset, @test
@use Dates: Dates, Date, Month, today

@use "../main.jl" => K

const dir = realpath(mktempdir())
write(joinpath(dir, "other.md"), "# Other\n\nCall the plumber about the drain\n")   # what the `find` block finds
"A window that shows a page with `words`, and what a test does to it"
page(words) = begin
  path = joinpath(dir, "page$(rand(UInt32)).md")
  write(path, words)
  e = K.build_editor(path)
  w = Window(e, size=(1100px, 1000px))
  (; e, w, drive(w, frames=3, pressed=1, latest=true)...)
end
"The nodes that the window drew"
shows(p) = (index = IdDict{SemanticUI,ConcreteRect}(); index_rects!(index, K.scene(p.w)); collect(keys(index)))
"The first node of the type `T` that the window drew, for which `ok` is true"
shown(p, T, ok=_ -> true) = first(x for x in shows(p) if x isa T && ok(x))
"The items of the node `n`, as a right-click on it gives them"
items(n) = K.menu_items(n)
named(n, name) = only(i for i in K.menu_list(items(n)) if i.name == name)
names(n) = [i.name for i in K.menu_list(items(n))]
choose(p, n, name) = (Base.invokelatest(named(n, name).act); p.frames())

@testset "the menu of each kind of block" begin

@testset "a chart changes its kind" begin
  p = page("# T\n\n```chart\nbars\n```\n\n| a | b |\n|---|---|\n| x | 2 |\n| y | 4 |\n\n```chart\nkind: bars\n```\n")
  p.frames(5)
  v = shown(p, K.ChartView)
  kinds = only(K.menu_list(items(v)))
  @test kinds.name == "Chart Kind" && length(kinds.items) == length(K.CHART_KINDS)
  @test only(i for i in kinds.items if i.ticked).name == "Bars"
  Base.invokelatest(only(i for i in kinds.items if i.name == "Lines").act); p.frames()
  @test v.spec.kind == :lines && occursin("lines", join(p.e.buf.lines, "\n"))
end

@testset "a card of a board moves to another column, and the last one ticks it" begin
  p = page("# T\n\n- [ ] Pour slab\n- [ ] Frame walls\n\n```board\nTo do\nDoing\nDone\n```\n")
  p.frames(5)
  card = shown(p, K.BoardCard, c -> occursin("Pour", c.key) || K.card_todo(c.of, c.key).name == "Pour slab")
  @test names(card) == ["Go to the Item", "Copy Text", "Move to"]
  to = named(card, "Move to")
  @test [i.name for i in to.items] == ["To do", "Doing", "Done"] && first(to.items).ticked
  Base.invokelatest(last(to.items).act); p.frames()
  @test p.e.buf.lines[3] == "- [x] Pour slab"
end

@testset "a calendar's month, its days and its things" begin
  day = Dates.format(today(), "yyyy-mm-dd")
  p = page("# T\n\n```calendar\n$day | Visit the site\n```\n")
  p.frames(5)
  v = shown(p, K.CalendarView)
  was = K.month_shown(v)
  choose(p, v, "Month After")
  @test K.month_shown(v) == was + Month(1)
  choose(p, v, "This Month")
  @test K.month_shown(v) == was
  d = shown(p, K.CalendarDay, d -> d.day == today())
  choose(p, d, "Add an Event")
  @test v.adding == today()
  @test names(shown(p, K.CalendarThing)) == ["Go to the Line"]
end

@testset "a contact's card and each of its lines" begin
  p = page("# T\n\n```contact\nAnn Smith\nann@example.com\n```\n")
  p.frames(5)
  card = shown(p, K.ContactCard)
  @test names(card) == ["Add", "Rename", "Delete Contact"]
  row = shown(p, K.ContactRow)
  @test names(row) == ["Copy ann@example.com", "Change"]
  choose(p, card, "Delete Contact")
  @test !occursin("Ann", join(p.e.buf.lines, "\n"))
end

@testset "the other blocks" begin
  p = page("# T\n\n```schedule\nstart: 2026-12-01\nDig, 2 days\nPour, 3 days\n```\n")
  p.frames(5)
  v = shown(p, K.ScheduleView)
  was = v.data.weekends
  choose(p, v, "Work on Weekends")
  @test v.data.weekends != was && named(v, "Work on Weekends").ticked == v.data.weekends
  p = page("# T\n\n```timelog\n```\n")
  p.frames(5)
  v = shown(p, K.TimelogView)
  @test names(v)[1] == "Start the Clock"
  choose(p, v, "Start the Clock")
  @test names(v)[1] == "Stop the Clock"
  p = page("# T\n\n```find\nplumber\n```\n")
  p.frames(8)
  fv = p.e.nodes[(:block, K.FIND, p.e.buf.path, 1)]
  @test names(fv.parts[(:row, 1)]) == ["Go to the Line"]
  heads = [x for x in values(fv.parts) if x isa K.SearchPage]
  @test names(first(heads))[1:2] == ["Open Page", "-"]
end

end
