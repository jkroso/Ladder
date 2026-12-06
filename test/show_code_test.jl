# Tests for Show Code in the command palette: Show Code with a thing as its
# node shows the method of `describe` that draws the thing, in a window beside
# this one. Code that runs in that window runs in the module that the file
# made, so a new method draws the thing at once. Run them with
# `julia -O0 --project=. test/show_code_test.jl`.
# They click in windows that aren't on the screen. Set `LADDER_SHOTS` to a
# folder, and they save a picture of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/draw" _cursor_shape
@use GeometryBasics: Vec2
@use "./drive" drive

# The folder is the test's own each time, so that two test processes that run at once don't write the same files
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "tank.md")
const source = joinpath(dir, "gauge.jl")

# A kind of block with a node of its own, which counts the clicks that it gets
write(source, """
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress onkey
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl/Interface/Geometric"...
@use "github.com/jkroso/UI.jl/Interface/abstract" SemanticUI describe handled

"How full a tank is"
@def mutable struct Gauge <: SemanticUI
  level::Int = 0
  clicks::Int = 0
end

gauge(lines) = Gauge(level=something(tryparse(Int, strip(get(lines, 1, ""))), 0))

"A bar as wide as the tank is full"
describe(g::Gauge) =
  Box(width(200px), height(30px), background("steelblue"))

onkey(g::Gauge, ::KeyPress{Keys.mouse_left}) = (g.clicks += 1; handled)
""")
write(page, "# A tank\n\n```gauge\n3\n```\n\nThe end.\n")

const e = K.build_editor(page)
const w = Window(e, size=(900px, 600px))
# Each frame is drawn with the newest code, as the app's own loop draws it
const (; frames, at, click, shot) = drive(w, latest=true)
frames(w, 4)

node() = e.nodes[(:block, "gauge", page, 1)].value
"The editors of the windows that show the file of code"
code_windows() = filter(o -> o !== e && o.buf.path == realpath(source), K.editors)
const first_line = findfirst(startswith("describe(g::Gauge)"), readlines(source))

@testset "the method that draws a thing" begin
  @test nameof(typeof(node())) == :Gauge
  m = K.drawn_by(node())
  @test m isa Method && K.code_place(m) == (realpath(source), first_line)
  @test K.code_label(m) == "gauge.jl:$first_line"
  @test K.drawn_by(3) === nothing
  # A method of Julia's own is in Julia's folder of code: Base's by its place in Base's folder, the standard library's by the
  # path of the Mac that built Julia. A method that code made with no file has none.
  trig = which(sin, Tuple{Float64})
  @test K.code_place(trig) == (realpath(Base.find_source_file(String(trig.file))), trig.line)
  @test K.code_place(which(K.Dates.year, Tuple{K.Dates.Date}))[1] == realpath(Base.fixup_stdlib_path(String(which(K.Dates.year, Tuple{K.Dates.Date}).file)))
  @test K.code_place(only(methods(Core.eval(Module(), Base.remove_linenums!(:(nofile(x) = x)))))) === nothing
  # Ladder shows Julia's own files and never changes them, as it does an email
  @test K.protected(K.code_place(trig)[1]) && !K.protected(realpath(source))
  # The built app says where it wrote each file that the Mac that built it had
  other = joinpath(dir, "copy.jl")
  write(other, "1\n")
  K.SOURCE_FILES[String(m.file)] = other
  @test K.code_place(m) == (realpath(other), first_line)
  delete!(K.SOURCE_FILES, String(m.file))
  # A file called main.jl has its folder's name before it, which says whose main file it is
  mkpath(joinpath(dir, "Pump"))
  write(joinpath(dir, "Pump", "main.jl"), "# A pump\nstart() = 1\n")
  @test K.code_label(only(methods(Base.include(Module(), joinpath(dir, "Pump", "main.jl"))))) == "Pump/main.jl:2"
end

@testset "a click with ⌘ and ⌥ down does not intercept clicks or show code" begin
  click(node())
  @test node().clicks == 1 && isempty(code_windows())
  click(node(), Keys.cmd)
  @test node().clicks == 2 && isempty(code_windows())
  click(node(), Keys.cmd, Keys.opt)
  @test node().clicks == 3 && isempty(code_windows()) && e.popup == :none
end

@testset "Show Code takes what the caret is on, or what a click chooses" begin
  # The caret on the block: Show Code has the block's thing as A, and Return opens its code beside this window
  K.focus(e)
  e.buf.caret = e.buf.anchor = (3, 0)
  frames()
  (; key) = drive(w, latest=true, slide=false)
  key(Keys.p, Keys.cmd, Keys.shft)
  foreach(c -> ontype(w, Typed(c, w)), "show code"); frames()
  key(Keys.enter)
  p = K.palette(e)
  @test p.command.name == :show_code && K.chip_value(p, K.palette_chips(p), 1).node === node() && e.popup == :commands
  key(Keys.enter)
  @test e.popup == :none
  shown = only(code_windows())
  @test shown.buf.caret[1] == first_line
  @test !shown.panel
  # A click chooses the thing and shows its code at once. The thing doesn't get the click.
  shown.buf.caret = shown.buf.anchor = (1, 0)
  e.buf.caret = e.buf.anchor = (7, 0)
  frames()
  key(Keys.p, Keys.cmd, Keys.shft)
  foreach(c -> ontype(w, Typed(c, w)), "show code"); frames()
  key(Keys.enter)
  # The caret is in a paragraph: the node starts with nothing, so no line goes round the whole page
  @test K.chip_value(p, K.palette_chips(p), 1) === K.UNSAID && p.at == 1 && isempty(K.chip_letters(p, K.palette_chips(p)))
  n = node().clicks
  click(node())
  @test e.popup == :none && node().clicks == n && shown.buf.caret[1] == first_line
  # The click after that is the block's own again, once the bar has slid down
  K.state_of(e, K.PaletteState).palette.moved = 0.0
  frames()
  click(node())
  @test node().clicks == n + 1
end

@testset "code that runs in the file's window changes what's loaded" begin
  shown = only(code_windows())
  m = K.page_module(shown, realpath(source))
  @test m === Kip.modules[realpath(source)]
  @test K.workspace(shown) === m
  @test rect(node()).width == 200px
  value, printed, failed = K.run_code(shown, "describe(g::Gauge) = Box(width(40px * g.level), height(30px), background(\"tomato\"))")
  @test !failed
  frames(w, 3)
  @test rect(node()).width == 120px
  shot("show-code-changed.png")
  # A page's own code still has a module of its own
  @test K.page_module(e, page) !== m
end

# --- a method of a long file -------------------------------------------------------
#
# A file that's longer than `MOST_TEXT` opens whole, as code to change. A kind
# of block whose file is that long has its drawing method far down the file.

const long = joinpath(dir, "dial.jl")
const filler = ["# A line that makes the file long, number $i, with enough words in it to take up some room." for i in 1:6000]
const dial_code = """
\"\"\"
A dial that shows a level,
as a box.
\"\"\"
describe(d::Dial) =
  Box(width(100px), height(30px),
      background("steelblue"))
"""
write(long, """
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl/Interface/Geometric"...
@use "github.com/jkroso/UI.jl/Interface/abstract" SemanticUI describe

@def mutable struct Dial <: SemanticUI
  level::Int = 0
end

dial(lines) = Dial(level=something(tryparse(Int, strip(get(lines, 1, ""))), 0))

$(join(filler, "\n"))

$dial_code
"A line after the method"
after(d::Dial) = d.level
""")
const dials = joinpath(dir, "dials.md")
write(dials, "# Dials\n\n```dial\n2\n```\n")
K.open!(e, dials)
frames(w, 4)
dial_node() = e.nodes[(:block, "dial", dials, 1)].value
"Open Show Code from the omnibar and click the dial"
show_dial() = begin
  K.focus(e)
  e.buf.caret = e.buf.anchor = (1, 0)
  frames()
  (; key) = drive(w, latest=true, slide=false)
  key(Keys.p, Keys.cmd, Keys.shft)
  foreach(c -> ontype(w, Typed(c, w)), "show code"); frames()
  key(Keys.enter)
  click(dial_node())
  K.state_of(e, K.PaletteState).palette.moved = 0.0
  frames()
end
"The windows that show the long file"
shows() = filter(o -> o.buf.path == realpath(long), K.editors)

@testset "the line of a method in a file that changed since it was loaded" begin
  m = K.drawn_by(dial_node())
  lines = ["x = 1", "describe(g::Gauge) = 1", "", "\"Words\"", "describe(d::Dial) =", "  2", "function describe(d::Dial, n::Int)", "end"]
  # Julia has the method's old line. The nearest line that starts a method of that name for that type is its line now.
  @test K.settled_line(m, lines, 5) == 5 && K.settled_line(m, lines, 2) == 5 && K.settled_line(m, lines, 8) == 7
  @test K.settled_line(m, ["nothing here"], 40) == 1
end

@testset "a method of a long file shows in the whole file" begin
  @test filesize(long) > K.MOST_TEXT && K.iscode(long)
  m = K.drawn_by(dial_node())
  at = findfirst(startswith("describe(d::Dial)"), readlines(long))
  @test K.code_place(m) == (realpath(long), at)
  show_dial()
  shown = only(shows())
  # The window has every line of the file, as code to change, with the caret on the method
  @test shown.buf.view == :code && shown.buf.lines == K.text(long) && length(shown.buf.lines) > 6000 && shown.buf.lines[at-4:at+2] == split(rstrip(dial_code), '\n')
  @test shown.buf.caret[1] == at && isempty(shown.buf.about)
  # The method's line is in the lines that the window draws
  win = K.window_of(shown)
  frames(win, 3)
  @test at in first(shown.layout[first(shown.shown)].first:shown.layout[last(shown.shown)].last, 12)
  # A second Show Code shows the same window, with what was changed in it
  K.edit!(shown.buf, (at + 2, 0), (at + 2, 0), " ")
  show_dial()
  @test only(shows()) === shown && shown.buf.lines[at+2] == "       background(\"steelblue\"))"
  K.undo!(shown.buf)
  # Lines that are typed over the method move it, and the next Show Code finds its line as it is in the window
  K.edit!(shown.buf, (1, 0), (1, 0), "# One more line\n")
  show_dial()
  @test shown.buf.caret[1] == at + 1
  K.undo!(shown.buf)
end

@testset "its code runs in the long file's module, and a save writes the file" begin
  shown = only(shows())
  b = shown.buf
  @test K.page_module(shown, b.path) === Kip.modules[realpath(long)]
  @test rect(dial_node()).width == 100px
  at = findfirst(startswith("describe(d::Dial)"), b.lines)
  i = at + 1
  from = length(b.lines[i], 1, prevind(b.lines[i], first(findfirst("100px", b.lines[i]))))
  K.edit!(b, (i, from), (i, from + 5), "60px * d.level")
  value, printed, failed = K.run_code(shown, join(b.lines[at:at+2], "\n"))
  @test !failed
  frames(w, 3)
  @test rect(dial_node()).width == 120px
  # ⌘S writes the whole file, with the new line where the old one was
  K.save!(b)
  now = readlines(long)
  @test now[at+1] == "  Box(width(60px * d.level), height(30px)," && now[at-4] == "\"\"\"" && now[at+3] == ""
  @test now[at+4] == "\"A line after the method\"" && length(now) == 6000 + 22 && now[12] == filler[1] && now[6011] == filler[6000]
end

foreach(o -> (win = K.window_of(o); win === nothing || close(win)), copy(K.editors))
