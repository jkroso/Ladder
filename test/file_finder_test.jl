# Tests for the file finder that ⌘O opens, a bar near the top of the window
# with the folder's pages in a list under it, and the project picker that ⌘P
# opens, which lists projects the same way. Both have the command palette's
# colours and font, with shorter rows that start with an icon. See "the file finder and the project picker" in finder.jl. Run them with
# `julia -O0 --project=. test/file_finder_test.jl`. They use windows that
# aren't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey Typed ontype MouseMove onmouse
@use GeometryBasics: Vec2
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use "./drive" drive

const dir = mktempdir()
# The settings that these tests keep go to a file of their own, not to the one that Ladder uses
K.SETTINGS_FILE[] = joinpath(dir, "settings")

const NAMES = ["components", "counter", "julia", "schedule", "welcome"]
foreach(n -> write(joinpath(dir, "$n.md"), "# $n\n\nWords.\n"), NAMES)

"A window that isn't on the screen, `wide` by `high`, on welcome.md"
window(wide=1000, high=700) = begin
  e = K.build_editor(joinpath(dir, "welcome.md"))
  w = Window(e, size=(px(wide), px(high)))
  frame(w); frame(w)
  K.focus(e)
  e, w
end
const (; frames, at, typed, key) = drive(moved=2)
"Move the mouse to the middle of `node`"
over(w, node) = at(w, node)
"The rows of the finder's list, in order"
rows(e) = [e.nodes[(:pick, n, p)] for (n, p) in enumerate(K.finder_shown(e))]
names(e) = [splitext(basename(r.path))[1] for r in rows(e)]
"The colour of the window at `(x, y)`, as it draws it now"
colour_at(w, x, y, wide) = begin
  file = joinpath(dir, "shot.png")
  save_png(file, w)
  p = pixels(file)
  s = size(p, 2) / wide   # the picture can have more than one pixel for each point
  p[round(Int, y * s), round(Int, x * s)]
end

@testset "the finder has the palette's font, and its list is as wide as its field" begin
  e, w = window()
  page = colour_at(w, 900, 600, 1000)
  key(w, Keys.o, Keys.cmd)
  @test e.popup == :finder
  @test names(e) == NAMES
  # The page is grey behind it
  @test colour_at(w, 900, 600, 1000) & 0xff < page & 0xff
  # The field has the palette's font
  @test K.input(e).font_family == K.omni_font() && K.input(e).font_size == 15px
  # Each row is shorter than a row of the palette's lists, so that 10 show
  @test all(r -> K.num(rect(r).height) == K.FINDER_ROW, rows(e)) && K.FINDER_ROW < K.OMNI_ROW_ONE && K.FINDER_MOST == 10
  # The list is under the field, in the same box, and its rows go as far left and right as each other
  # inside the field's sides: only the room round the rows is between them
  field = rect(e.nodes[:finder_input])
  first_row = rect(first(rows(e)))
  @test K.num(first_row.left - field.left) == K.FINDER_PAD
  @test K.num((field.left + field.width) - (first_row.left + first_row.width)) == K.FINDER_PAD
  # The folder's pages have a heading over them, which takes its room between the field and the first row
  @test K.finder_heads(e, K.finder_shown(e)) == Dict(1 => "In $(basename(dir))")
  @test K.num(first_row.top) >= K.num(field.top + field.height) + K.FINDER_HEAD
  # The text typed starts where the rows' icons do
  @test K.num(rect(K.input(e)).left) == K.num(first_row.left) + 10
  key(w, Keys.escape)
  @test e.popup == :none
  # The grey goes with the finder
  @test colour_at(w, 900, 600, 1000) == page
end

@testset "a row says the name of its folder, and the chosen row says the whole path" begin
  @test K.last_folder("~/Blog/City") == "City" && K.last_folder("/Users") == "Users"
  # The home folder has a name of its own, and the top of the disk has only its sign
  @test K.last_folder("~") == "Home" && K.last_folder("/") == "/"
end

@testset "a folder that's too long for its row loses folders from its start" begin
  long = "~/Library/Application Support/Ladder/Welcome/settings/extensions/jkroso/Beam.lad"
  @test K.place_fit("~/Blog", 200) == "~/Blog"
  short = K.place_fit(long, 300)
  @test startswith(short, "…/") && endswith(short, "/Beam.lad") && K.omni_wide(short, 12) <= 300
  # With no room for even the last folder, the row says no folder
  @test K.place_fit(long, 10) == ""
end

@testset "the letters typed are bold where a name has them, in order" begin
  @test K.letter_runs("components.md", "me") == [("co", false), ("m", true), ("pon", false), ("e", true), ("nts.md", false)]
  @test K.letter_runs("Welcome.md", "WE") == [("We", true), ("lcome.md", false)]
  @test K.letter_runs("julia.md", "") == [("julia.md", false)]
  e, w = window()
  key(w, Keys.o, Keys.cmd)
  typed(w, "me")
  @test names(e) == ["components", "welcome"]
  typed(w, "zzz")
  @test isempty(rows(e)) && isempty(K.finder_shown(e))
  key(w, Keys.escape)
end

@testset "the mouse over a row chooses it, and Return opens that page" begin
  e, w = window()
  key(w, Keys.o, Keys.cmd)
  over(w, rows(e)[3])
  @test e.picked == 3
  key(w, Keys.enter)
  @test e.popup == :none && basename(e.buf.path) == "julia.md"
end

@testset "a path or a file:// address that's typed opens what's there" begin
  site = mkpath(joinpath(dir, "my site"))
  page = joinpath(site, "index.html")
  write(page, "<!DOCTYPE html><title>Site</title><p>Hello</p>")
  e, w = window()
  # A file:// address writes a space as %20
  key(w, Keys.o, Keys.cmd)
  typed(w, "file://" * replace(page, " " => "%20"))
  @test isempty(rows(e)) && K.finder_path(e) == page
  @test K.picker_none(e) == "Press Return to open $(K.tilde(page))"
  key(w, Keys.enter)
  @test e.popup == :none && e.buf.path == page
  # A path where nothing is says so, and Return leaves the finder open to fix it
  key(w, Keys.o, Keys.cmd)
  typed(w, joinpath(site, "none.md"))
  @test K.picker_none(e) == "There's no file or folder at $(K.tilde(joinpath(site, "none.md")))"
  key(w, Keys.enter)
  @test e.popup == :finder && e.buf.path == page
  key(w, Keys.escape)
  # A path from ~ opens too
  if startswith(dir, homedir() * "/")
    key(w, Keys.o, Keys.cmd)
    typed(w, "~" * joinpath(dir, "julia.md")[ncodeunits(homedir())+1:end])
    key(w, Keys.enter)
    @test e.popup == :none && basename(e.buf.path) == "julia.md"
  end
end

@testset "a name like x.com is a file first, and a site when no file has it" begin
  page, table = joinpath(dir, "x.company.md"), joinpath(dir, "data.csv")
  write(page, "# Company\n")
  write(table, "a,b\n1,2\n")
  e, w = window()
  try
    # "x.com" has the letters of this page's name in order, so the page is listed, and Return opens it
    key(w, Keys.o, Keys.cmd)
    typed(w, "x.com")
    @test names(e) == ["x.company"]
    key(w, Keys.enter)
    @test e.popup == :none && e.buf.path == page
    # A file of the folder that the list doesn't have, as it lists only pages, is next
    key(w, Keys.o, Keys.cmd)
    typed(w, "data.csv")
    @test isempty(rows(e)) && K.finder_path(e) == table && K.picker_none(e) == "Press Return to open $(K.tilde(table))"
    key(w, Keys.escape)
    # A name that nothing has is a site's
    key(w, Keys.o, Keys.cmd)
    typed(w, "zz.io")
    @test isempty(rows(e)) && K.finder_path(e) === nothing && K.finder_address(e) == "https://zz.io/"
    @test K.picker_none(e) == "Press Return to open zz.io"
    key(w, Keys.escape)
  finally
    rm(page); rm(table)
  end
end

@testset "a short window lists only the rows that fit, and ↓ stops at the last of them" begin
  e, w = window(700, 330)
  key(w, Keys.o, Keys.cmd)
  shown = length(rows(e))
  @test 1 <= shown < length(NAMES)
  @test K.num(rect(last(rows(e))).top + rect(last(rows(e))).height) <= 330
  foreach(_ -> key(w, Keys.down), 1:length(NAMES))
  @test e.picked == shown
  key(w, Keys.enter)
  @test basename(e.buf.path) == "$(NAMES[shown]).md"
end

@testset "⌘O lists the files, folders and web pages that you opened last first, the newest at the top" begin
  welcome = joinpath(dir, "welcome.md")
  other = mkpath(joinpath(dir, "other"))
  notes = joinpath(other, "notes.md")
  write(notes, "# Notes\n")
  K.BROWSER_FOLDER[] = mkpath(joinpath(dir, "Browser"))
  guide = joinpath(mkpath(joinpath(K.BROWSER_FOLDER[], "example.com")), "guide.md")
  write(guide, "# Guide\n")
  e, w = window()
  try
    # A window that doesn't write its settings, as a test's doesn't, keeps no places and lists none: only the pages of its folder
    K.open!(e, notes); K.open!(e, welcome); frames(w)
    @test !isfile(K.recent_file())
    key(w, Keys.o, Keys.cmd)
    @test K.finder_shown(e) == [joinpath(dir, "$n.md") for n in NAMES]
    key(w, Keys.escape)
    # This window writes its settings, to this test's own file, so it keeps the places that it shows
    e.remember = true
    K.open!(e, notes); K.open!(e, other); K.open!(e, guide); K.open!(e, notes); K.open!(e, welcome)
    frames(w)
    # A web page is its address. A place is there once, where it was last.
    @test readlines(K.recent_file()) == [welcome, notes, "https://example.com/guide.md", other]
    # The page that shows isn't listed. The places come first, newest first, then the folder's pages that aren't among them.
    key(w, Keys.o, Keys.cmd)
    @test K.finder_shown(e) == [notes, "https://example.com/guide.md", other, (joinpath(dir, "$n.md") for n in NAMES if n != "welcome")..., welcome]
    @test K.recent_name.(K.finder_shown(e)[1:3]) == ["notes.md", "example.com/guide.md", "other"]
    # The places have a heading over them, and the folder's other pages have another. The page that shows is one of those.
    @test K.finder_heads(e, K.finder_shown(e)) == Dict(1 => "Recent", 4 => "In $(basename(dir))")
    # A place says at its right which folder it's in. A web page's name has its site, and a page of the folder that you didn't open says nothing.
    @test K.recent_where(e, notes) == K.project_place(notes) && K.recent_where(e, other) == K.project_place(other)
    @test K.recent_where(e, "https://example.com/guide.md") == "" && K.recent_where(e, joinpath(dir, "julia.md")) == ""
    # Return with nothing typed goes back to the place before
    key(w, Keys.enter)
    @test e.popup == :none && e.buf.path == notes
    # The letters typed find a web page by its address, and Return shows the page that the browser folder has
    key(w, Keys.o, Keys.cmd)
    typed(w, "guide")
    @test K.finder_shown(e) == ["https://example.com/guide.md"]
    key(w, Keys.enter)
    @test e.popup == :none && e.buf.path == guide
    # A folder opens in the page, and the sidebar lists it
    key(w, Keys.o, Keys.cmd)
    typed(w, "other")
    @test K.finder_shown(e) == [other]
    key(w, Keys.enter)
    @test e.popup == :none && e.folder == other
    # A file that has gone isn't listed
    rm(notes)
    key(w, Keys.o, Keys.cmd)
    @test !(notes in K.finder_shown(e)) && first(K.finder_shown(e)) == "https://example.com/guide.md"
    key(w, Keys.escape)
    # The list keeps the newest places, up to RECENT_MOST
    many = mkpath(joinpath(dir, "many"))
    for i in 1:K.RECENT_MOST + 5
      write(joinpath(many, "$i.md"), "# $i\n")
      K.open!(e, joinpath(many, "$i.md"))
    end
    kept = readlines(K.recent_file())
    @test length(kept) == K.RECENT_MOST && first(kept) == joinpath(dir, "many", "$(K.RECENT_MOST + 5).md")
  finally
    e.remember = false
    K.BROWSER_FOLDER[] = ""
    rm(K.recent_file(), force=true)
  end
end

"A folder at `path` in `home` that's a git repository, which git last wrote in at `when`, as `touch -t` writes a time"
repository(home, path, when) = begin
  p = mkpath(joinpath(home, path))
  mkpath(joinpath(p, ".git", "logs"))
  files = (joinpath(p, ".git", "HEAD"), joinpath(p, ".git", "index"), joinpath(p, ".git", "logs", "HEAD"))
  foreach(touch, files)
  foreach(f -> run(`touch -t $when $f`), (joinpath(p, ".git"), files...))
  p
end

@testset "⌘P lists the favourites, then the git repositories of the home folder, newest first, and opens one in the window" begin
  home = mkpath(joinpath(dir, "home"))
  old = repository(home, "Desktop/Old", "202601011200")
  new = repository(home, "Desktop/Code/New", "202611011200")
  mid = repository(home, "work/Mid", "202606011200")
  # None of these is a project: it's hidden, in Library, in node_modules, or in a repository
  repository(home, ".config/Hidden", "202611021200")
  repository(home, "Library/Kept", "202611021200")
  repository(home, "work/node_modules/package", "202611021200")
  repository(home, "Desktop/Code/New/inside", "202611021200")
  @test Set(K.Folders.repositories(home)) == Set([old, new, mid])
  @test K.Folders.newest_first([old, mid, new]) == [new, mid, old]
  # A favourite comes first, in the order of the favourites, whether it's a repository or not
  K.Folders.FILE[] = joinpath(dir, "favourites")
  notes = mkpath(joinpath(home, "Notes"))
  K.Folders.favourite!(notes); K.Folders.favourite!(mid)
  K.HOME[] = home
  K.Folders.forget_projects!()
  try
    e, w = window()
    key(w, Keys.p, Keys.cmd)
    @test e.popup == :projects && K.input(e).placeholder == "Find a project"
    t = K.Folders.searching()
    t === nothing || wait(t)
    frames(w)
    @test names(e) == ["Notes", "Mid", "New", "Old"]
    # The project picker's list has no headings
    @test isempty(K.finder_heads(e, K.finder_shown(e)))
    # The letters typed keep the projects whose names have them, in order
    typed(w, "new")
    @test names(e) == ["New"]
    typed(w, "zzz")
    @test isempty(rows(e)) && K.picker_none(e) == "No project has that name"
    foreach(_ -> key(w, Keys.backspace), 1:3)
    @test K.input(e).text == "new" && names(e) == ["New"]
    # Return opens the project in the window. The sidebar lists its folder, and stays hidden.
    key(w, Keys.enter)
    @test e.popup == :none && e.folder == new
    # ⌘O still finds a page of the folder
    key(w, Keys.o, Keys.cmd)
    @test e.popup == :finder && K.input(e).placeholder == "Find a file, or type a path or a web address"
    key(w, Keys.escape)
  finally
    K.HOME[] = ""
    K.Folders.FILE[] = ""
    K.Folders.forget_projects!()
  end
end

@testset "a project's row says where the project is, with ~ for the home folder" begin
  @test K.project_place(joinpath(homedir(), "Desktop", "Canon")) == "~/Desktop"
  @test K.project_place(joinpath(homedir(), "Notes")) == "~"
  @test K.project_place("/opt/work/thing") == "/opt/work"
end
