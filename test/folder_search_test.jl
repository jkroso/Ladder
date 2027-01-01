# Tests for the search of a folder's table: letters typed on a folder's page
# show only the rows whose names have them in order, the best match first. See
# "searching the table" in folders/folder_table.jl, and fuzzy.jl. Run them with
# `test/hot test/folder_search_test.jl`. They type and press keys in a window
# that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "../folders/folder_table" folder_view_items table_reader table_job
@use "../fuzzy" FuzzyScratch fuzzy_query fuzzy_match match_runs
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/Semantic/TextInput" ink
@use "./drive" drive middle

@testset "a name matches the letters typed in order, and the closer ones score more" begin
  @test fuzzy_match("folder_page.jl", "fpg") == (fuzzy_match("folder_page.jl", "fpg")[1], [1, 8, 10])
  @test fuzzy_match("flow.jl", "fpg") === nothing
  @test fuzzy_match("abc", "abcd") === nothing
  @test fuzzy_match("Folder", "FOLD")[2] == [1, 2, 3, 4]
  @test fuzzy_match("anything", "") == (0, Int[])
  # Spaces typed are left out
  @test fuzzy_match("folder_page.jl", "f p")[2] == [1, 8]
  # Letters side by side beat letters apart, and the start of a word beats the middle of one
  @test fuzzy_match("page_draw.jl", "page")[1] > fuzzy_match("p_a_g_e.jl", "page")[1]
  @test fuzzy_match("draw_page.jl", "p")[2] == [6]
  @test fuzzy_match("folderPage", "fp")[1] > fuzzy_match("folderxpage", "fp")[1]
  # The letters that show bold are the ones of the best fit, not the first ones met
  @test fuzzy_match("spaces_page", "page")[2] == [8, 9, 10, 11]
  @test match_runs("flow.jl", [1, 2]) == [("fl", true), ("ow.jl", false)]
  @test match_runs("abc", Int[]) == [("abc", false)]
end

@testset "Unique and competing matches keep their scores and character positions" begin
  scratch = FuzzyScratch()
  score(name, q) = fuzzy_match(name, fuzzy_query(q), scratch)
  kept = score("xA_💡a9", "xA💡9")
  @test score("aaB", "aab") == (87, [1, 2, 3])
  @test score("fooobar", "fbz") === nothing
  # A later letter can win inside a gap, after a complete match, or in a new word.
  @test score("foooBar", "fob") == (75, [1, 4, 5])
  @test score("axxb_B", "ab") == (50, [1, 6])
  @test score("ab aB", "ab") == (63, [4, 5])
  @test score("aaa", "aa") == (56, [1, 2])
  positions = Int[]
  for q in ("a", "ab", "aab", "ab x", "💡x", "xa", "z")
    name = "ab aB 💡xA"
    @test fuzzy_match(name, fuzzy_query(q), scratch, positions) == score(name, q)
  end
  @test kept == (96, [1, 2, 4, 6])
end

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.Folders.FILE[] = joinpath(dir, "home-list")
K.Folders.PAGE[] = () -> joinpath(dir, "ignored-files.md")

const folder = mkpath(joinpath(dir, "code"))
file(names...) = joinpath(folder, names...)
mkpath(file("folders"))
write(file("folders", "inside.md"), "# Inside\n")
for name in ("folder_page.jl", "flow.jl", "page_draw.jl", "notes.md")
  write(file(name), "x = 1\n")
end

const e = K.build_editor(folder)
K.open!(e, folder)   # a folder opens on its newest page, and these tests want the folder's own page with its table
e.panel && K.toggle_panel!(e)
const w = Window(e, size=(1100px, 760px))
focus(e)   # the page has the keyboard, as it has in a window that `window!` makes
const (; frames, at, click, typed, key, shot) = drive(w, frames=3, pressed=1, latest=true)
frames()

const t = e.nodes[(:folder_table, folder)]
"The names of the rows that the table shows, from the top"
shown() = basename.(t.shown)
"The names of the rows that are chosen"
chosen() = sort(basename.(collect(t.chosen)))
"True when the line of the search shows"
line_shows() = K.search_shows(t) && rect(t.search) !== nothing
everything() = ["flow.jl", "folder_page.jl", "folders", "notes.md", "page_draw.jl"]

@testset "letters typed on a folder's page search the names of its rows" begin
  @test e.buf.path == folder && sort(shown()) == everything()
  @test w.focus === e && !line_shows()
  typed("fold")
  @test line_shows() && w.focus === t.search && K.search_text(t) == "fold"
  # Both start with the letters, so the shorter name is first
  @test shown() == ["folders", "folder_page.jl"]
  @test t.hits[file("folders")] == [1, 2, 3, 4]
  # The best row is chosen, so Return opens it
  @test chosen() == ["folders"]
  typed("p")
  @test shown() == ["folder_page.jl"] && chosen() == ["folder_page.jl"]
end

@testset "⌫ takes a letter away, and ⌫ with nothing typed ends the search" begin
  foreach(_ -> key(Keys.backspace), 1:5)
  @test K.search_text(t) == "" && line_shows() && w.focus === t.search
  @test sort(shown()) == everything() && isempty(t.chosen)
  key(Keys.backspace)
  @test !line_shows() && w.focus === e
end

@testset "the letters have the colour of the page's text in every theme" begin
  was = e.theme
  for theme in (:night, :sepia)
    e.theme = theme; K.restyle!(e); frames()
    typed("fold")
    # The caret has this colour too
    @test ink(t.search) == K.colours.ink && t.search.placeholder_color == K.colours.dim
    shot("folder-search-$theme")
    key(Keys.escape)
  end
  e.theme = was; K.restyle!(e); frames()
  @test !line_shows() && w.focus === e
end

@testset "a space starts no search, since it scrolls the page" begin
  typed(" ")
  @test !line_shows() && w.focus === e
end

@testset "esc ends the search, and every row shows again" begin
  typed("pd")
  @test shown() == ["page_draw.jl"]
  typed("q")
  @test isempty(shown()) && line_shows()
  key(Keys.escape)
  @test !line_shows() && w.focus === e && sort(shown()) == everything() && isempty(t.chosen)
end

@testset "↓ and ↑ choose the next row, and Return opens the chosen one" begin
  typed("fl")
  @test shown()[1] == "flow.jl" && chosen() == ["flow.jl"]
  key(Keys.down)
  @test chosen() == [shown()[2]]
  key(Keys.up); key(Keys.up)
  @test chosen() == ["flow.jl"]
  typed("o")
  key(Keys.down)
  choice = only(chosen())
  key(Keys.enter)
  @test e.buf.path == file(choice)
  # The search ended, so the folder's page shows every row when it's back
  @test K.search_text(t) == "" && isempty(t.chosen)
  K.open!(e, folder)
  frames()
  @test !line_shows() && sort(shown()) == everything()
end

@testset "Return on a folder opens the folder" begin
  typed("folders")
  key(Keys.enter)
  @test e.buf.path == file("folders")
  K.open!(e, folder)
  frames()
end

@testset "a click on a row opens it, and ends the search" begin
  typed("note")
  @test shown() == ["notes.md"]
  click(middle(t.rows[(:item, file("notes.md"))]))
  @test e.buf.path == file("notes.md") && K.search_text(t) == ""
  K.open!(e, folder)
  frames()
end

@testset "a search whose page goes gives the keyboard back to the page" begin
  typed("flo")
  @test w.focus === t.search
  K.open!(e, file("notes.md"))
  frames()
  @test w.focus === e && K.search_text(t) == ""
  K.open!(e, folder)
  frames()
end

@testset "letters typed while rows are chosen start a search too" begin
  click(middle(t.rows[(:item, file("flow.jl"))]), Keys.cmd)
  @test w.focus === t && chosen() == ["flow.jl"]
  typed("pa")
  @test w.focus === t.search && shown() == ["page_draw.jl", "folder_page.jl"]
  key(Keys.escape)
end

# A repository's top folder has a page of its own, with the same table and the same search
const repo = mkpath(joinpath(dir, "work"))
run(pipeline(`git -C $repo init -b main`, stdout=devnull, stderr=devnull))
write(joinpath(repo, "Readme.md"), "# Work\n")
write(joinpath(repo, "main.jl"), "x = 1\n")

@testset "a repository's page searches its table too" begin
  K.open!(e, repo)
  frames()
  @test e.nodes[(:repo, repo)] isa K.RepoView
  r = e.nodes[(:folder_table, repo)]
  typed("rd")
  @test w.focus === r.search && basename.(r.shown) == ["Readme.md"]
  key(Keys.escape)
  @test w.focus === e && length(r.shown) == 2
end

@testset "Extending a search breaks new ties in the original column order" begin
  paths = [touch(joinpath(dir, file)) for file in ("Babxa.md", "bab_a.md", "other.md")]
  items = [K.FolderItem(path=p, object=FS.File(p), size=i) for (i, p) in enumerate(paths)]
  table = K.FolderTable(items=items, sort=:size, desc=false, search=TextInput())
  search(q) = (table.search.text = q; folder_view_items(table))
  earlier = search("a")
  @test earlier == items[[2, 1]]
  @test search("ab") == items[1:2]
  @test earlier == items[[2, 1]] && isempty(table.hits)
  K.folder_item_row(table, e, items[2])
  @test table.hits[paths[2]] == [2, 3]
  @test isempty(search("abz")) && isempty(search("abzz"))
  @test search("a") == items[[2, 1]]
  table.desc = true
  @test search("ab") == items[[2, 1]]
  @test search(" ") == reverse(items)
  @test search(" o") == items[3:3]
end

@testset "search reuses column order and invalidates it on a changed filter or listing" begin
  table = K.FolderTable(items=copy(t.items), sort=:name, desc=false, search=TextInput())
  search(q) = (table.search.text = q; folder_view_items(table))
  ordered = search("")
  @test search("flow") == [it for it in ordered if basename(it.path) == "flow.jl"]
  @test search("") === ordered
  table.desc = true
  @test search("") == reverse(ordered)
  table.fields[:name] = TextInput(text="page")
  @test Set(basename(it.path) for it in search("p")) == Set(["page_draw.jl", "folder_page.jl"])
  table.items = K.FolderItem[]
  table.items_ver += 1
  @test isempty(search("p")) && isempty(table.hits)
end

@testset "a background refresh keeps selections and discards superseded listings" begin
  big = mkpath(joinpath(dir, "big"))
  paths = [touch(joinpath(big, "note-$i.md")) for i in 1:120]
  hidden = touch(joinpath(big, ".secret.md"))
  ed = K.build_editor(first(paths))
  win = Window(ed, size=(1000px, 700px))
  table = K.FolderTable(path=big)
  read_rows() = K.folder_items!(ed, table; defer=true)
  release = Base.Event()
  was = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    @test isempty(read_rows()) && table.pending !== nothing
    @test K.wait_calcs!(ed)
    first_read = read_rows()
    @test Set(it.path for it in first_read) == Set(paths)
    @test table.pending === nothing && table.bytes == 0
    ed.hidden = true
    @test read_rows() === first_read && table.pending !== nothing
    # Hide dotfiles again before applying the worker's result.
    ed.hidden = false
    table.read = 0.0
    @test read_rows() === first_read && table.pending !== nothing
    push!(table.chosen, paths[10])
    @test K.wait_calcs!(ed)
    @test all(it -> it.path != hidden, read_rows())
    @test table.chosen == Set([paths[10]])
    # A new file must appear at once, even with a scan outstanding.
    table.read = 0.0
    read_rows()
    new_path = touch(joinpath(big, "Another.md"))
    table.read = 0.0
    @test any(it -> it.path == new_path, K.folder_items!(ed, table))
    @test K.wait_calcs!(ed)
    @test table.pending === nothing && any(it -> it.path == new_path, read_rows())
    # Hold the first read across several frames while the user starts searching.
    K.open!(ed, big)
    focus(ed)
    page = K.node!(() -> K.FolderPage(path=big), ed, (:folder_page, big))
    live = K.folder_table!(ed, page, big)
    job = table_job(table_reader(ed, K.directory(ed)), big, copy(table.kindof))
    live.pending = () -> (wait(release); job())
    live.read = time()
    driver = drive(win, latest=true)
    driver.frames()
    driver.typed("another")
    @test isempty(live.shown) && K.search_text(live) == "another"
    @test win.focus === live.search && rect(live.search) !== nothing
    notify(release)
    @test K.wait_calcs!(ed)
    driver.frames()
    @test live.shown == [new_path] && live.chosen == Set([new_path])
  finally
    notify(release)
    K.PAGE_ASYNC[] = was
    close(win)
  end
end
