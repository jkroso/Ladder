# Tests for the menu of a folder's page, for a right-click where no row is:
# under the rows, on the folder's name, or beside the page. See "the menu of
# the folder" in folders/folder_table.jl. A click in the same places chooses
# no rows: see "choosing rows" there. Run them with
# `test/hot test/folder_blank_menu_test.jl`. They right-click, type and press
# keys in a window that isn't on the screen, so the menu is the one that
# Ladder draws, not the Mac's own.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.Folders.FILE[] = joinpath(dir, "home-list")
K.Folders.PAGE[] = () -> joinpath(dir, "ignored-files.md")
const trashed = String[]
K.trasher[] = path -> (push!(trashed, path); rm(path; recursive=true); true)

const folder = mkpath(joinpath(dir, "examples"))
file(name) = joinpath(folder, name)
write(file("deck.md"), "# Deck\n")
write(file("garage.beam"), "beam\n")
write(file("portal.beam"), "beam\n")
write(file(".secret"), "hidden\n")
# The oldest first, so the table, which puts the newest at the top, has portal.beam at the top
for (i, name) in enumerate(["deck.md", "garage.beam", "portal.beam", ".secret"])
  t = time() - 3600 * (10 - i)
  run(`touch -m -t $(Libc.strftime("%Y%m%d%H%M.%S", t)) $(file(name))`)
end

const e = K.build_editor(folder)
K.open!(e, folder)   # a folder opens on its newest page, and these tests want the folder's own page with its table
e.panel && K.toggle_panel!(e)
const w = Window(e, size=(1100px, 760px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w, frames=3, pressed=1, latest=true)
frames()

const t = e.nodes[(:folder_table, folder)]
"The menu that Ladder drew, or nothing"
menu() = (m = K.open_menu(w); m === nothing ? nothing : (items=K.menu_words(m),))
"Choose the item called `name` in the menu that Ladder drew"
choose(name) = (K.choose_item!(K.open_menu(w), name); frames())
right_click(place) = (at(place); onkey(w, KeyPress{Keys.mouse_right}(0, w)); frames())
"The row of the table for the file `name`"
row(name) = t.rows[(:item, file(name))]
"A place under the rows of the table, where nothing is"
under_rows() = (r = rect(t); (K.num(r.left) + 200, K.num(r.top) + K.num(r.height) + 120))
"The names of the rows that the table shows, from the top"
shown() = basename.(t.shown)
renaming() = K.renaming(e, :table)

const ITEMS = ["New Page", "New Folder", "New File", "New Symlink", "New Terminal", "New Agent Session",
               "Sort By  ›", "Show Hidden Files", "Copy Path", "Show in Finder", "Add to Favourites", "Theme  ›"]

@testset "a right-click under the rows shows the menu of the folder" begin
  @test e.buf.path == folder && shown() == ["portal.beam", "garage.beam", "deck.md"]
  right_click(under_rows())
  @test menu() !== nothing
  @test menu().items == ITEMS
  key(Keys.escape)
  @test menu() === nothing
end

@testset "so does a right-click on the folder's name, or beside the page" begin
  page = e.nodes[(:folder_page, folder)]
  right_click((K.num(rect(page).left) + 60, K.num(rect(page).top) + 20))
  @test menu() !== nothing && menu().items == ITEMS
  key(Keys.escape)
  right_click((40, 400))
  @test menu() !== nothing && menu().items == ITEMS
  key(Keys.escape)
end

@testset "a right-click on a row still shows the menu of its file" begin
  right_click(middle(row("deck.md")))
  @test menu() !== nothing && menu().items[1] == "Open in New Window"
  key(Keys.escape)
end

@testset "a right-click under the rows lets go of the rows that are chosen" begin
  click(middle(row("deck.md")), Keys.cmd)
  @test t.chosen == Set([file("deck.md")])
  right_click(under_rows())
  @test isempty(t.chosen)
  key(Keys.escape)
end

@testset "New Folder makes a folder, with a text field on its name in its row" begin
  right_click(under_rows())
  choose("New Folder")
  @test isdir(file("Untitled"))
  @test renaming() == file("Untitled") && w.focus === K.renamer(e)
  # The new folder is the newest, so its row is at the top
  @test first(shown()) == "Untitled"
  typed("Plans")
  key(Keys.enter)
  @test renaming() == ""
  @test isdir(file("Plans")) && !ispath(file("Untitled"))
  # The folder's page still shows, with the keyboard
  @test e.buf.path == folder && w.focus === e
  frames()
  @test "Plans" in shown()
end

@testset "New Page makes a page, with a text field on its name, and the folder's page stays" begin
  right_click(under_rows())
  choose("New Page")
  @test isfile(file("Untitled.md"))
  @test renaming() == file("Untitled.md")
  # Only the name is selected, not its ending
  @test (K.renamer(e).anchor, K.renamer(e).cursor) == (0, length("Untitled"))
  typed("Ideas")
  key(Keys.enter)
  @test isfile(file("Ideas.md")) && !ispath(file("Untitled.md"))
  @test e.buf.path == folder
end

@testset "New File makes a file with no ending, so the name that's typed is the whole name" begin
  right_click(under_rows())
  choose("New File")
  @test isfile(file("Untitled"))
  @test renaming() == file("Untitled")
  typed("data.csv")
  key(Keys.enter)
  @test isfile(file("data.csv")) && !ispath(file("Untitled")) && !ispath(file("data.csv.md"))
  @test e.buf.path == folder
end

@testset "esc leaves a new folder with the name Untitled, and the next new one is Untitled 2" begin
  right_click(under_rows())
  choose("New Folder")
  key(Keys.escape)
  @test renaming() == "" && isdir(file("Untitled"))
  right_click(under_rows())
  choose("New Folder")
  @test renaming() == file("Untitled 2")
  key(Keys.escape)
end

# A folder outside, for a link to lead to
const elsewhere = mkpath(joinpath(dir, "elsewhere"))
"The row of the link that's being made, under the other rows"
link_row() = t.rows[(:item, K.making_link(e, :table))]
"Delete the link called `name`, and read the folder again, so the table no longer shows it"
unlink(name) = (rm(file(name)); t.read = 0.0; frames())

@testset "New Symlink shows a row under the rows, with a field to type what the link leads to" begin
  right_click(under_rows())
  choose("New Symlink")
  link = K.making_link(e, :table)
  @test dirname(link) == folder && renaming() == link && w.focus === K.renamer(e)
  # Nothing is on the disk yet, and the field is empty, with words that say what to type
  @test !ispath(link) && !islink(link)
  @test K.renamer(e).text == "" && occursin("web address", K.renamer(e).placeholder)
  frames()
  @test K.num(rect(link_row()).top) > maximum(K.num(rect(row(basename(p))).top) for p in t.shown)
  # A click in its field leaves the field there
  click(middle(link_row()))
  @test renaming() == link
  # A site's name is its address with https:// in front, and the link has the site's name
  typed("julialang.org")
  key(Keys.enter)
  @test readlink(file("julialang.org")) == "https://julialang.org"
  @test K.web_link(file("julialang.org")) == "https://julialang.org"
  @test K.making_link(e, :table) == ""
  # Then its name is selected in its row, all of it, since a link to a site has no ending
  @test renaming() == file("julialang.org") && w.focus === K.renamer(e)
  @test (K.renamer(e).anchor, K.renamer(e).cursor) == (0, length("julialang.org"))
  frames()
  @test "julialang.org" in shown()
  typed("Julia")
  key(Keys.enter)
  @test renaming() == ""
  @test readlink(file("Julia")) == "https://julialang.org"
  @test !islink(file("julialang.org")) && !islink(file("Julia.org"))
  @test e.buf.path == folder && w.focus === e
  unlink("Julia")
end

@testset "New Symlink makes a link to a folder from its path, named as the folder" begin
  right_click(under_rows())
  choose("New Symlink")
  typed(elsewhere * "/")
  key(Keys.enter)
  @test readlink(file("elsewhere")) == elsewhere
  # Esc keeps the name that it has
  @test renaming() == file("elsewhere")
  key(Keys.escape)
  @test renaming() == "" && isdir(file("elsewhere"))
  frames()
  @test "elsewhere" in shown()
  unlink("elsewhere")
  # A path that doesn't start with / or ~ is from the folder
  right_click(under_rows())
  choose("New Symlink")
  typed("deck.md")
  key(Keys.enter)
  @test readlink(file("deck.md 2")) == file("deck.md")
  key(Keys.escape)
  unlink("deck.md 2")
end

@testset "esc makes no link, and nor does what leads nowhere" begin
  right_click(under_rows())
  choose("New Symlink")
  link = K.making_link(e, :table)
  key(Keys.escape)
  @test renaming() == "" && K.making_link(e, :table) == "" && !islink(link)
  right_click(under_rows())
  choose("New Symlink")
  link = K.making_link(e, :table)
  typed("no such thing")
  key(Keys.enter)
  # A toast says why, and the field stays, to type it again
  @test occursin("no such thing", first(something(K.said_result(e), ("", 0))))
  @test K.making_link(e, :table) == link && !islink(link)
  key(Keys.escape)
  @test renaming() == "" && !islink(link)
end

@testset "Sort By sorts the rows, and has a tick by the way they're sorted now" begin
  right_click(under_rows())
  choose("Sort By  ›")
  # The table puts the newest first when it opens
  @test menu().items == ["Name", "Kind", "Size", "✓ Date Modified"]
  choose("Name")
  frames()
  @test (t.sort, t.desc) == (:name, false)
  @test shown() == ["data.csv", "deck.md", "garage.beam", "Ideas.md", "Plans", "portal.beam", "Untitled", "Untitled 2"]
  right_click(under_rows())
  choose("Sort By  ›")
  @test menu().items == ["✓ Name", "Kind", "Size", "Date Modified"]
  # The largest first, as the Finder sorts by size
  choose("Size")
  @test (t.sort, t.desc) == (:size, true)
  right_click(under_rows())
  choose("Sort By  ›")
  choose("Date Modified")
  @test (t.sort, t.desc) == (:when, true)
end

@testset "Show Hidden Files shows the hidden files, with a tick, and hides them again" begin
  @test !e.hidden && !(".secret" in shown())
  right_click(under_rows())
  choose("Show Hidden Files")
  frames()
  @test e.hidden && ".secret" in shown()
  right_click(under_rows())
  @test "✓ Show Hidden Files" in menu().items
  choose("✓ Show Hidden Files")
  frames()
  @test !e.hidden && !(".secret" in shown())
end

@testset "Add to Favourites makes the folder a favourite, and the menu then takes it off" begin
  right_click(under_rows())
  choose("Add to Favourites")
  @test K.Folders.isfavourite(folder)
  right_click(under_rows())
  @test "Remove from Favourites" in menu().items
  choose("Remove from Favourites")
  @test !K.Folders.isfavourite(folder)
end

@testset "a new folder shows when the table shows fewer rows" begin
  # Only the rows whose names have "deck" show
  K.folder_field!(t, :name).text = "deck"
  frames()
  @test shown() == ["deck.md"]
  right_click(under_rows())
  choose("New Folder")
  @test renaming() == file("Untitled 3")
  @test "Untitled 3" in shown()
  key(Keys.escape)
end

# A repository's top folder has a page of its own, with the same table, so it has the same menu
const repo = mkpath(joinpath(dir, "work"))
run(pipeline(`git -C $repo init -b main`, stdout=devnull, stderr=devnull))
write(joinpath(repo, "Readme.md"), "# Work\n")

@testset "a right-click anywhere on a repository's page but on a row shows the menu of its folder" begin
  K.open!(e, repo)
  frames()
  page, table = e.nodes[(:repo, repo)], e.nodes[(:folder_table, repo)]
  @test page isa K.RepoView
  p, r = rect(page), rect(table)
  left, top, right, bottom = K.num(p.left), K.num(p.top), K.num(p.left + p.width), K.num(p.top + p.height)
  under = K.num(r.top) + K.num(r.height)
  # On the folder's name, under the rows, at the foot of the page, and beside the table at its left and its right
  for place in [(K.num(r.left) + 60, K.num(r.top) - 40), (K.num(r.left) + 200, under + 120), (K.num(r.left) + 200, bottom - 10),
                (left + 10, K.num(r.top) + 10), (right - 20, K.num(r.top) + 10), (left + 10, bottom - 10), (right - 20, bottom - 10)]
    right_click(place)
    @test menu() !== nothing && menu().items == ITEMS
    key(Keys.escape)
    @test menu() === nothing
  end
  # A row still has the menu of its file
  right_click(middle(table.rows[(:item, joinpath(repo, "Readme.md"))]))
  @test menu() !== nothing && menu().items[1] == "Open in New Window"
  key(Keys.escape)
end

@testset "New Folder from beside a repository's table makes the folder in the repository" begin
  page = rect(e.nodes[(:repo, repo)])
  right_click((K.num(page.left) + 10, K.num(page.top + page.height) - 10))
  choose("New Folder")
  @test isdir(joinpath(repo, "Untitled")) && renaming() == joinpath(repo, "Untitled")
  typed("Plans")
  key(Keys.enter)
  @test isdir(joinpath(repo, "Plans")) && e.buf.path == repo
end

"The places on a folder's own page that aren't on a row of its table `table`: its name, under the rows, and beside the table at its left and its right"
blank_places(table) = begin
  r = rect(table)
  left, top, right, under = K.num(r.left), K.num(r.top), K.num(r.left) + K.num(r.width), K.num(r.top) + K.num(r.height)
  [(left + 60, top - 40), (left + 200, under + 60), (left - 15, top + 40), (right + 15, top + 40), (left - 15, under + 60)]
end

@testset "a click anywhere on a folder's page but on a row chooses none: $(basename(at_path))" for (at_path, kind) in [(folder, :folder_page), (repo, :repo)]
  K.open!(e, at_path)
  frames()
  @test rect(e.nodes[(kind, at_path)]) !== nothing
  table = e.nodes[(:folder_table, at_path)]
  K.clear_filters!(table)
  frames()
  a, b = table.shown[1:2]
  for place in blank_places(table)
    click(middle(table.rows[(:item, a)]), Keys.cmd)
    click(middle(table.rows[(:item, b)]), Keys.cmd)
    @test table.chosen == Set([a, b]) && w.focus === table
    click(place)
    @test isempty(table.chosen) && w.focus === e
    @test e.buf.path == at_path
  end
end

@testset "a drag from under a repository's rows draws a box, and chooses the rows that it touches" begin
  page, table = e.nodes[(:repo, repo)], e.nodes[(:folder_table, repo)]
  r = rect(table)
  left, under = K.num(r.left), K.num(r.top) + K.num(r.height)
  last_row = table.rows[(:item, last(table.shown))]
  press((left + 300, under + 80))
  at((left + 200, under + 200))
  @test table.band && isempty(table.chosen)
  # The box goes under the rows, with the mouse, and the page doesn't get longer for it
  @test K.table_band(table)[4] ≈ K.num(r.height) + 200 atol=1
  @test K.num(page.scroll.content_height) <= K.num(page.scroll.viewport) + 1
  at(middle(last_row))
  @test table.chosen == Set([last(table.shown)])
  shot("repo-box")
  release()
  @test K.table_band(table) === nothing && table.chosen == Set([last(table.shown)]) && e.buf.path == repo
  key(Keys.escape)
  @test isempty(table.chosen)
end

@testset "chosen rows that are next to each other make one shape" begin
  for name in ["a.md", "b.md", "c.md", "d.md", "e.md"]
    write(joinpath(repo, name), "# $name\n")
  end
  table = e.nodes[(:folder_table, repo)]
  table.sort, table.desc, table.read = :name, false, 0.0
  frames()
  row(name) = table.rows[(:item, joinpath(repo, name))]
  "Every box that the last frame drew in `r`, and in what it holds"
  drawn(r, out=Any[]) = (push!(out, r); hasproperty(r, :children) && foreach(c -> drawn(c, out), r.children); out)
  "The names of the rows in each shape that has the colour of chosen rows, from the top"
  shapes() = begin
    boxes = [r for r in drawn(rect(table)) if hasproperty(r, :from) && hasproperty(r.from, :name) && r.from.name == "Chosen"]
    holds(b, path) = b.top <= middle(table.rows[(:item, path)])[2] * px <= b.top + b.height
    [[basename(p) for p in table.shown if holds(b, p)] for b in boxes]
  end
  choose_rows(names...) = (key(Keys.escape); foreach(n -> click(middle(row(n)), Keys.cmd), names))
  choose_rows("a.md", "b.md", "c.md", "e.md")
  @test shapes() == [["a.md", "b.md", "c.md"], ["e.md"]]
  # The colour is the shape's alone: one on a row too would be darker, and would show a line where two rows meet
  @test all(n -> K.describe(row(n)).background.color == K.clear, ["a.md", "b.md", "c.md", "e.md"])
  shot("repo-rows-joined")
  # The one in the middle goes, so the rows beside it are shapes of their own
  click(middle(row("b.md")), Keys.cmd)
  @test shapes() == [["a.md"], ["c.md"], ["e.md"]]
  key(Keys.escape)
  @test isempty(shapes())
end
