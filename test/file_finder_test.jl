# Tests for the file finder that ⌘O opens, a bar near the top of the window
# with the folder's pages in a list under it, and the project picker that Open Project
# opens, which lists projects the same way. Both look like the command
# palette, with an icon at the start of each row. See "the file finder and the
# project picker" in finder.jl. Run them with
# `julia -O0 --project=. test/file_finder_test.jl`. They use windows that
# aren't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "../window/finder" candidate_name
@use "../window/recent" recent_name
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

@testset "the finder has the palette's look, and its list is as wide as its field" begin
  e, w = window()
  page = colour_at(w, 900, 600, 1000)
  key(w, Keys.o, Keys.cmd)
  @test e.popup == :finder
  @test names(e) == NAMES
  # The page is grey behind it
  @test colour_at(w, 900, 600, 1000) & 0xff < page & 0xff
  # The field has the palette's font
  @test K.input(e).font_family == K.omni_font() && K.input(e).font_size == 15px
  # Each row is as tall as a row of the palette's lists
  @test all(r -> K.num(rect(r).height) == K.OMNI_ROW_ONE, rows(e))
  # The list is under the field, in the same box, and its rows go as far left and right as each other
  # inside the field's sides: only the 6px round the card and the card's line are between them
  field = rect(e.nodes[:finder_input])
  first_row = rect(first(rows(e)))
  @test K.num(first_row.top) >= K.num(field.top + field.height)
  @test K.num(first_row.left - field.left) == 7
  @test K.num((field.left + field.width) - (first_row.left + first_row.width)) == 7
  # The text typed starts where the rows' icons do
  @test K.num(rect(K.input(e)).left) == K.num(first_row.left) + 14
  key(w, Keys.escape)
  @test e.popup == :none
  # The grey goes with the finder
  @test colour_at(w, 900, 600, 1000) == page
end

@testset "a row's name shows whole, and a folder that's too long loses folders from its start" begin
  long = "~/Library/Application Support/Ladder/Welcome/settings/extensions/jkroso/Beam.lad"
  # A short folder shows whole
  @test K.row_fit("notes.md", "~/Blog", 500) == ("notes.md", "~/Blog")
  # A long one loses folders from its start, and takes no more than its share of the row
  name, short = K.row_fit("examples", long, 500)
  @test name == "examples" && startswith(short, "…/") && endswith(short, "/Beam.lad")
  @test K.omni_wide(short, 12) <= K.PLACE_SHARE * 500
  # A name that's too long for its row ends with …, and keeps its folder's last part
  title = "Russia expands three special economic zones, including Titanium Valley at a former steelworks.md"
  name, short = K.row_fit(title, "~/News/2026-12-07", 500)
  @test endswith(name, "…") && startswith(title, chop(name)) && short == "…/2026-12-07"
  @test K.omni_wide(name, 14, K.FINDER_NAME) + 10 + K.omni_wide(short, 12) <= 500
  # A name cut after a word has no space before its …
  @test !endswith(chop(name), " ")
  @test K.row_fit("one two three four five six", "", K.omni_wide("one two…", 14, K.FINDER_NAME) + 1)[1] == "one two…"
  # With no room for the folder, the row says none
  @test K.row_fit(title, "~/News/2026-12-07", 120)[2] == ""
  # "Not saved" keeps its words
  @test K.row_fit("notes.md", "Not saved", 500) == ("notes.md", "Not saved")
end

@testset "the letters typed are bold where a name has them, in order" begin
  @test K.letter_runs("components.md", "me") == [("co", false), ("m", true), ("pon", false), ("e", true), ("nts.md", false)]
  @test K.letter_runs("Welcome.md", "WE") == [("We", true), ("lcome.md", false)]
  @test K.letter_runs("julia.md", "") == [("julia.md", false)]
  e, w = window()
  key(w, Keys.o, Keys.cmd)
  typed(w, "me")
  # Contiguous "me" in welcome scores higher than split "m…e" in components
  @test names(e) == ["welcome", "components"]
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
  page, table, late = joinpath(dir, "x.company.md"), joinpath(dir, "data.csv"), joinpath(dir, "late.csv")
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
    # Any non-hidden file in the current directory is found in the list too
    key(w, Keys.o, Keys.cmd)
    typed(w, "data.csv")
    @test K.finder_shown(e) == [table]
    key(w, Keys.escape)
    # A file of the folder that isn't in the list yet is still found by exact name via finder_path
    key(w, Keys.o, Keys.cmd)
    write(late, "a,b\n1,2\n")
    typed(w, "late.csv")
    @test isempty(rows(e)) && K.finder_path(e) == late && K.picker_none(e) == "Press Return to open $(K.tilde(late))"
    key(w, Keys.escape)
    # A name that nothing has is a site's
    key(w, Keys.o, Keys.cmd)
    typed(w, "zz.io")
    @test isempty(rows(e)) && K.finder_path(e) === nothing && K.finder_address(e) == "https://zz.io/"
    @test K.picker_none(e) == "Press Return to open zz.io"
    key(w, Keys.escape)
  finally
    rm(page, force=true); rm(table, force=true); rm(late, force=true)
  end
end

@testset "a site that's typed is the first row when only web pages that you opened have its letters" begin
  e, w = window()
  post = "https://zz.io/someone/status/1/"
  key(w, Keys.o, Keys.cmd)
  K.state_of(e, K.FinderRecent).places = [post]
  typed(w, "zz.io")
  # The site comes first, so Return goes there, and ↓ chooses the page that you opened on it
  @test K.finder_shown(e) == ["https://zz.io/", post] && e.picked == 1
  @test K.recent_name(first(K.finder_shown(e))) == "zz.io"
  key(w, Keys.escape)
  # The site's own page that you opened is listed once, first
  key(w, Keys.o, Keys.cmd)
  K.state_of(e, K.FinderRecent).places = [post, "https://zz.io/"]
  typed(w, "zz.io")
  @test K.finder_shown(e) == ["https://zz.io/", post]
  key(w, Keys.escape)
  # A page of the folder with the letters stays first, biased over a recent web page
  page = joinpath(dir, "zz.iota.md")
  write(page, "# Iota\n")
  try
    K.list_files!(e)
    key(w, Keys.o, Keys.cmd)
    K.state_of(e, K.FinderRecent).places = [post]
    typed(w, "zz.io")
    @test K.finder_shown(e) == [page, post]
    key(w, Keys.escape)
  finally
    rm(page)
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
  K.HOME[] = mkpath(joinpath(dir, "empty_home"))
  K.Folders.FILE[] = joinpath(dir, "empty_favourites")
  K.Folders.forget_projects!()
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
    K.HOME[] = ""
    K.Folders.FILE[] = ""
    K.Folders.forget_projects!()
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

@testset "Open Project lists the favourites, then the git repositories of the home folder, newest first, and opens one in the window" begin
  home = mkpath(joinpath(dir, "home"))
  old = repository(home, "Desktop/Old", "202601011200")
  new = repository(home, "Desktop/Code/New", "202611011200")
  mid = repository(home, "work/Mid", "202606011200")
  # None of these is a project: it's hidden, in the Library of a Mac, in node_modules, or in a repository
  repository(home, ".config/Hidden", "202611021200")
  Sys.isapple() && repository(home, "Library/Kept", "202611021200")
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
    K.open_projects!(e); frames(w)
    @test e.popup == :projects && K.input(e).placeholder == "Find a project"
    t = K.Folders.searching()
    t === nothing || wait(t)
    frames(w)
    @test names(e) == ["Notes", "Mid", "New", "Old"]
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

@testset "The finder scores the name it displays" begin
  for path in ("/", "/one/two/", "/one/é月.md", "/one/.hidden", "notes.md",
               "https://example.com/notes", "C:\\Notes\\File.md")
    @test candidate_name(path) == recent_name(path)
  end
end

@testset "finder keeps order and notices in-place changes while filtering" begin
  e, w = window()
  try
    K.open_picker!(e, :finder, "Find a file")
    field = K.input(e)
    recent = K.state_of(e, K.FinderRecent)
    a, b, c = [joinpath(dir, name) for name in ("Café.md", "Cycle.md", "Café月.md")]
    e.files = [a, b, c]
    recent.places = [b, e.buf.path]
    @test K.finder_rows(e) == [b, a, c]
    field.text = "c"
    @test K.finder_rows(e) == [b, a, c]
    field.text = "CÉ"
    @test K.finder_rows(e) == [a, c]
    field.text = "CÉ月"
    @test K.finder_rows(e) == [c]
    field.text = "/CÉ"
    @test isempty(K.finder_rows(e))
    field.text = "CÉ月"
    @test K.finder_rows(e) == [c]
    other = joinpath(dir, "Other.md")
    e.files[3] = other
    @test isempty(K.finder_rows(e))
    field.text = "c"
    @test K.finder_rows(e) == [b, a]
    recent.places[1] = a
    @test K.finder_rows(e) == [a, b]
    empty!(recent.places)
    reverse!(e.files)
    # Shorter name wins ties when filtering, and empty query reflects the reversed e.files order
    @test K.finder_rows(e) == [a, b]
    field.text = ""
    @test K.finder_rows(e) == [other, b, a]
    links = e.nodes[:web_links] = [joinpath(dir, "Docs")]
    @test K.finder_rows(e) == [a, b, only(links), other]
    links[1] = joinpath(dir, "Articles")
    @test K.finder_rows(e) == [only(links), a, b, other]
    key(w, Keys.escape)
    @test !haskey(e.nodes, :finder_matches_cache)
  finally
    close(w)
  end
end

@testset "⌘O search biases towards project directories and anything within the current directory" begin
  home = mkpath(joinpath(dir, "bias_home"))
  proj = repository(home, "Code/Beacon", "202611011200")
  fav = mkpath(joinpath(home, "Workshop"))
  work = mkpath(joinpath(home, "Work"))
  cur_readme = joinpath(work, "README.md")
  nested_dir = mkpath(joinpath(work, "src", "relays"))
  nested_file = joinpath(nested_dir, "Relays.ino")
  scattered = joinpath(work, "send_last_echo_end_pin.h")
  elsewhere = mkpath(joinpath(home, "Elsewhere"))
  other_readme = joinpath(elsewhere, "README.md")
  other_beacon = joinpath(elsewhere, "Beacon.md")
  other_sleep = joinpath(elsewhere, "Sleepers.md")
  foreach(p -> write(p, "# test\n"), (cur_readme, nested_file, scattered, other_readme, other_beacon, other_sleep))

  K.Folders.FILE[] = joinpath(dir, "bias_favourites")
  K.Folders.favourite!(fav)
  K.HOME[] = home
  K.Folders.forget_projects!()
  e = K.build_editor(cur_readme)
  w = Window(e, size=(px(1000), px(700)))
  frame(w); frame(w); K.focus(e)
  try
    # Warm up the project search so `proj` is discovered
    K.project_list(e)
    t = K.Folders.searching()
    t === nothing || wait(t)

    # 1. Project directory (git repo) beats a recently opened file with the same name outside the current dir
    key(w, Keys.o, Keys.cmd)
    K.state_of(e, K.FinderRecent).places = [other_beacon, other_readme, other_sleep]
    typed(w, "beacon")
    @test K.finder_shown(e) == [proj, other_beacon]
    @test K.recent_where(e, proj) == K.project_place(proj)
    key(w, Keys.escape)

    # 2. Favourite project directory is searchable in ⌘O even when not in recent places
    key(w, Keys.o, Keys.cmd)
    typed(w, "workshop")
    @test K.finder_shown(e) == [fav]
    key(w, Keys.escape)

    # 3. File inside the current directory beats a more recent file with the same name in another directory
    key(w, Keys.o, Keys.cmd)
    K.state_of(e, K.FinderRecent).places = [other_readme]
    typed(w, "readme")
    @test K.finder_shown(e) == [cur_readme, other_readme]
    key(w, Keys.escape)

    # 4. Nested folders and non-markdown files inside the current directory are found and biased over external recent files
    key(w, Keys.o, Keys.cmd)
    other_relays = joinpath(elsewhere, "Relays.ino")
    write(other_relays, "// other\n")
    K.state_of(e, K.FinderRecent).places = [other_relays]
    typed(w, "relays")
    shown = K.finder_shown(e)
    @test nested_dir in shown && nested_file in shown
    @test findfirst(==(nested_file), shown) < findfirst(==(other_relays), shown)
    @test K.recent_where(e, nested_file) == K.project_place(nested_file)
    key(w, Keys.escape)

    # 5. A strong exact match outside the current dir still beats a weak scattered match inside the current dir
    key(w, Keys.o, Keys.cmd)
    K.state_of(e, K.FinderRecent).places = [other_sleep]
    typed(w, "sleep")
    @test first(K.finder_shown(e)) == other_sleep
    key(w, Keys.escape)
  finally
    K.HOME[] = ""
    K.Folders.FILE[] = ""
    K.Folders.forget_projects!()
    close(w)
  end
end

@testset "a child folder never shows its parent's rows during a scan" begin
  sub = mkpath(joinpath(dir, "child"))
  child = touch(joinpath(sub, "inside.md"))
  e, w = window()
  was_async, reader = K.PAGE_ASYNC[], K.LIST_READER[]
  release = Base.Event()
  try
    @test sub in e.listed
    K.PAGE_ASYNC[] = true
    K.LIST_READER[] = (folder, hidden) -> (wait(release); readdir(folder))
    K.go_folder!(e, sub)
    pending = K.page_load_state(e).pending_list_task
    @test pending !== nothing && isempty(e.listed) && isempty(e.files)
    notify(release)
    wait(pending)
    frames(w)
    @test e.listed == e.files == [child]
  finally
    notify(release)
    K.PAGE_ASYNC[], K.LIST_READER[] = was_async, reader
    close(w)
  end
end

@testset "⌘O accepts input before the refreshed folder listing arrives" begin
  e, w = window()
  was_async, reader = K.PAGE_ASYNC[], K.LIST_READER[]
  release = Base.Event()
  try
    K.PAGE_ASYNC[] = true
    K.LIST_READER[] = (dir, hidden) -> (wait(release); ["counter.md"])
    K.open_finder!(e)
    pending = K.page_load_state(e).pending_list_task
    @test pending !== nothing && !istaskdone(pending)
    @test w.focus === K.input(e)
    @test K.finder_rows(e) == e.files
    typed(w, "cou")
    @test joinpath(dir, "counter.md") in K.finder_rows(e)
    notify(release)
    wait(pending)
    frames(w)
    @test e.files == [joinpath(dir, "counter.md")]
    @test K.input(e).text == "cou"
  finally
    notify(release)
    K.PAGE_ASYNC[], K.LIST_READER[] = was_async, reader
    close(w)
  end
end
