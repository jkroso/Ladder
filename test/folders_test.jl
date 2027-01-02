# Tests for what Ladder knows of folders and shows of them: the table of a
# folder, with its sizes, its times and the menus of its headings, the home
# folder, which is a folder like any other, and the favourite folders. See "a
# table of what's in a folder" and "the home folder, and favourite folders" in
# main.jl, and folders.jl. Run them with
# `julia -O0 --project=. test/folders_test.jl`. They use a home folder of
# their own, never the Mac's, and they click in a window that isn't on the
# screen. With `LADDER_SHOTS` set to a folder, they save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle

const H = K.Folders
# Only a Mac has a Library, whose folders Ladder doesn't read. Here it stands for AppData on Windows too.
Sys.isapple() || push!(H.UNREAD, "Library")

@testset "the folder subtitle follows the listing and its total size" begin
  t = K.FolderTable()
  @test K.holds_words(t) == "Empty"
  t.pending = () -> nothing
  @test K.holds_words(t) == "Reading…"
  file, folder = K.FolderItem(), K.FolderItem(folder=true)
  t.items = [folder, file]
  t.items_ver += 1
  @test K.holds_words(t) == "1 folder  ·  1 file"
  t.pending = nothing
  t.bytes = 1234
  @test K.holds_words(t) == "1 folder  ·  1 file  ·  " * K.Zips.size_words(1234)
  # A refresh can keep the same number of items and the same total size.
  t.items = [file, file]
  t.items_ver += 1
  @test K.holds_words(t) == "2 files  ·  " * K.Zips.size_words(1234)
  empty!(t.items)
  t.items_ver += 1
  @test K.holds_words(t) == "Empty"
end

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
H.FILE[] = joinpath(dir, "home-list")

# A home folder with a repository, a folder on its Desktop, a folder of email, its Library and a hidden folder
const home = mkpath(joinpath(dir, "sam"))
made(rel, text="some text") = (path = normpath(joinpath(home, rel)); mkpath(dirname(path)); write(path, text); path)
const app = mkpath(joinpath(home, "Code", "app"))
run(pipeline(`git -C $app init -q`, stdout=devnull, stderr=devnull))
made("Code/app/.gitignore", "build/\n")
const main_file = made("Code/app/main.jl", "f(x) = x\n")
const notes = made("Code/app/notes.md", "# Notes\n")
const built = made("Code/app/build/out.bin")
const finder_file = made("Code/.DS_Store", "what the Finder keeps")   # hidden, so the table leaves it out, but it counts in the folder's size
const plan = mkpath(joinpath(home, "Desktop", "Plan"))
run(pipeline(`git -C $plan init -q`, stdout=devnull, stderr=devnull))
const report = made("Desktop/Plan/2026/report.md", "# Report\n")
const mail = made("Mail/Inbox/1.eml", "Subject: hi\n\nhi\n")
const loose = made("list.csv", "a,b\n1,2\n")
const prefs = made("Library/Preferences/x.plist")
const config = made(".config/tool/settings")
const page = made("page.md", "# Sam's page\n")
const favs = [mkpath(joinpath(home, name)) for name in ("Alpha", "Beta", "Gamma")]

const hour = 3600.0

@testset "the list of favourites is kept in its file" begin
  @test H.favourites() == []
  H.favourite!(favs[1]); H.favourite!(favs[2] * "/"); H.favourite!(favs[1])
  @test H.favourites() == favs[1:2]
  H.unfavourite!(favs[1])
  @test H.favourites() == [favs[2]]
  # Another window of Ladder reads the same file
  H.READ[] = (-1.0, H.Kept())
  @test H.favourites() == [favs[2]] && H.isfavourite(favs[2]) && !H.isfavourite(favs[1])
  H.unfavourite!(favs[2])
  @test H.favourites() == []
  # A file from when the home folder's page hid projects keeps its favourites, and loses the rest when it's written
  write(H.file(), "favourite\t$(favs[1])\nhidden\t$(app)\n")
  H.READ[] = (-1.0, H.Kept())   # Windows can give two writes in a row the same time
  @test H.favourites() == [favs[1]]
  H.unfavourite!(favs[1])
  @test read(H.file(), String) == ""
end

"Give the folder or the file at `path` the time `t` as the time that it last changed"
stamp(path, t) = run(`touch -m -t $(Libc.strftime("%Y%m%d%H%M.%S", t)) $path`)
"Give the folder at `path` and everything in it, at any depth, the time `t`"
stamp_all(path, t) = begin
  all = [path]
  isdir(path) && for (at, dirs, files) in walkdir(path); append!(all, joinpath.(at, [dirs; files])); end
  run(`touch -m -t $(Libc.strftime("%Y%m%d%H%M.%S", t)) $all`)
end
"Wait until `f()` is true, for no longer than `s` seconds, and say whether it is"
wait_until(f; s=10) = (t0 = time(); while !f() && time() - t0 < s; sleep(0.05) end; f())
"The bytes of every file in the folder at `path`, at any depth, hidden ones too"
bytes_in(path) = sum((lstat(joinpath(r, f)).size for (r, _, fs) in walkdir(path) for f in fs), init=0)

@testset "a folder's time is when anything in it last changed, at any depth" begin
  root = mkpath(joinpath(dir, "times"))
  put(rel) = (p = joinpath(root, rel); mkpath(dirname(p)); write(p, "x"); p)
  put("Deep/a/b/c/new.txt"); put("Deep/old.txt"); put("Deep/a/.git/HEAD"); put("Flat/one.txt"); put("Library/Caches/x")
  now = time()
  stamp_all(root, now - 100hour)
  stamp(joinpath(root, "Deep/a/b/c/new.txt"), now - 3hour)
  # Neither a hidden file nor what's in the Library counts
  stamp(joinpath(root, "Deep/a/.git/HEAD"), now - 0.1hour)
  stamp(joinpath(root, "Library/Caches/x"), now - 1hour)
  deep, flat, library = folders = [joinpath(root, n) for n in ("Deep", "Flat", "Library")]
  # The Library's time is known at once: it's its own. The others are read on a second thread.
  @test haskey(H.newest(root, folders), library)
  @test wait_until(() -> H.times_read(root))
  got = H.newest(root, folders)
  @test isapprox(got[deep], now - 3hour, atol=1)
  @test isapprox(got[flat], now - 100hour, atol=1)
  @test isapprox(got[library], now - 100hour, atol=1)
  # A folder's size is of its files at any depth, hidden ones too. The Library isn't read, so it has none.
  @test H.sizes(root) == Dict(deep => 3, flat => 1)
  # A change that the system tells of moves its folder's time on, at any depth, in the Library too. Linux
  # tells only of the folders that were read, and it has no folder like the Library.
  put("Flat/x/y/z.txt"); put("Library/Caches/y")
  @test wait_until(() -> (g = H.newest(root, folders); g[flat] > now - 60 && (Sys.islinux() || g[library] > now - 60)))
  # A folder that came is read for its size
  @test wait_until(() -> H.sizes(root)[flat] == 2)
  # A change in a hidden folder doesn't move the time on, but its size counts
  put("Deep/a/.git/index")
  sleep(1.5)
  @test isapprox(H.newest(root, folders)[deep], now - 3hour, atol=1)
  @test H.sizes(root)[deep] == 4
  # A file that grows, and a folder that goes, change the size
  write(joinpath(root, "Deep/old.txt"), "xxxxx")
  rm(joinpath(root, "Flat/x"), recursive=true)
  @test wait_until(() -> H.sizes(root) == Dict(deep => 8, flat => 1))
  # The page of the Library, or of a folder in it, doesn't read the folders in it either: each time is its own
  caches = joinpath(library, "Caches")
  @test H.unread(library) && H.unread(caches) && !H.unread(deep)
  @test haskey(H.newest(library, [caches]), caches)
  H.forget_times!()
end

K.HOME[] = home
const e = K.build_editor(page)
K.state_of(e, K.TabsState).files = true   # the tab of the file that shows holds the folder's files, open: see test/sidebar_test.jl
e.panel = true   # the sidebar is open
const w = Window(e, size=(1100px, 760px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w, frames=3, pressed=1, latest=true)
frames()

menu() = (m = K.open_menu(w); m === nothing ? nothing : (items=K.menu_words(m),))
choose(name) = (K.choose_item!(K.open_menu(w), name); frames())
right_click(place) = (at(place); onkey(w, KeyPress{Keys.mouse_right}(0, w)); frames())
"Sort the folder table `t` by the column `k` from its heading's menu, Z, the largest or the newest first when `desc` is true"
sort_by(t, k, desc) = (click(middle(t.heads[k])); click(middle(t.parts[(:order, desc)])); K.close_folder_menu!(t); frames())
"True when the menu of a column of a folder's table shows"
column_menu() = any(p -> p.key == K.FOLDER_KEY, popups(w))
"What's typed in the field `k` of the menus of the folder table `t`"
field(t, k) = K.field_text(t, k)

"The name in the trail at the top of the sidebar of the folder at `path`"
trail_name(path) = only(n for n in values(e.nodes) if n isa K.TrailName && n.path == path && rect(n) !== nothing)

@testset "the home folder is a folder like any other, and its name at the end of the trail closes the list of files" begin
  @test e.folder == home
  d = K.object(e, home)
  # It has the icon of a folder, and no page of its own
  @test K.entry_icon(d) == "folder" && K.page_view(e, d) === nothing
  @test K.folder_view(e, d).bar === nothing
  frames()
  # The sidebar's own folder is the last name of the trail. A click on it closes the list of files, and the page stays.
  was = e.buf.path
  t = trail_name(home)
  @test t.last && K.goes(t)
  click(middle(t))
  @test !K.state_of(e, K.TabsState).files && e.buf.path == was
  K.state_of(e, K.TabsState).files = true
  # Its page is the folder's table
  K.open_folder!(e, home); frames()
  @test e.buf.path == home && e.folder == home
  @test e.nodes[(:folder_page, home)] isa K.FolderPage && rect(e.nodes[(:folder_table, home)]) !== nothing
  shot("folders-home")
  K.open!(e, page)
  frames()
end

@testset "⌘⇧H opens the home folder" begin
  @test e.buf.path == page
  e.panel = false; frames()
  key(Keys.h, Keys.cmd, Keys.shft)
  @test e.buf.path == home && e.folder == home && e.nodes[(:folder_page, home)] isa K.FolderPage
  @test !e.panel   # a hidden sidebar stays hidden
  e.panel = true; frames()
end

@testset "a folder's menu makes it a favourite, and Go To Favourite opens it" begin
  @test "Add to Favourites" in K.file_menu(favs[1])
  foreach(f -> K.file_act!(e, f, "Add to Favourites"), favs)
  @test H.favourites() == favs
  @test "Remove from Favourites" in K.file_menu(favs[1]) && !("Add to Favourites" in K.file_menu(favs[1]))
  # A file's menu has neither
  @test !any(i -> occursin("Favourites", i), K.file_menu(page))
  K.file_act!(e, favs[3], "Remove from Favourites")
  @test H.favourites() == favs[1:2]
  # The palette's Go To Favourite lists them in their order, and opens one in the page
  @test [f.path for f in K.choices_for(K.Favourite, e)] == favs[1:2]
  @test K.worded(K.Favourite(favs[2])) == "Beta"
  K.go_to_favourite!(e, K.Favourite(favs[2]))
  frames()
  @test e.folder == favs[2] && e.buf.path == favs[2] && e.nodes[(:folder_page, favs[2])] isa K.FolderPage
  # The commands of the folder in focus do the same as its menu
  K.add_to_favourites!(e, K.object(e, favs[3]))
  @test H.favourites() == favs
  K.remove_from_favourites!(e, K.object(e, favs[3]))
  @test H.favourites() == favs[1:2]
  K.go_home!(e); frames()
end

@testset "the home folder's page is the table of what's in it, the newest first" begin
  v = e.nodes[(:folder_table, home)]
  @test v isa K.FolderTable
  H.forget_times!()
  now = time()
  ages = ["page.md" => 0.02, "Desktop" => 2, "Code" => 26, "list.csv" => 50, "Mail" => 80,
          "Alpha" => 100, "Beta" => 120, "Gamma" => 140, "Library" => 400]
  foreach(((name, h),) -> stamp_all(joinpath(home, name), now - h * hour), ages)
  # A folder's time is when anything in it changed, apart from hidden things
  stamp(main_file, now - 0.5hour)
  stamp(joinpath(app, ".git", "HEAD"), now)
  order = ["page.md", "Code", "Desktop", "list.csv", "Mail", "Alpha", "Beta", "Gamma", "Library"]
  # Until a folder is read, its time says so
  all_read() = (v.read = 0.0; frames(1); all(it -> it.known && (it.sized || basename(it.path) == "Library"), v.items))
  @test wait_until(all_read)
  frames()
  names() = [K.entry_name(it.object) for it in K.folder_sorted(v)]
  row(name) = v.rows[(:item, joinpath(home, name))]
  # The sidebar's folders and files, with no hidden folder, the one that changed last first
  @test v.sort == :when && v.desc
  @test names() == order
  @test isapprox(only(it.when for it in v.items if basename(it.path) == "Code"), now - 0.5hour, atol=1)
  # The rows show in that order, from the top
  tops = [K.num(rect(row(n)).top) for n in order]
  @test issorted(tops) && allunique(tops)
  shot("folders-table")
  # A click on a heading sorts the table by its column, and a second click sorts it the other way
  by_name = ["Alpha", "Beta", "Code", "Desktop", "Gamma", "Library", "list.csv", "Mail", "page.md"]
  sort_by(v, :name, false)
  @test v.sort == :name && !v.desc && names() == by_name
  @test issorted([K.num(rect(row(n)).top) for n in by_name])
  sort_by(v, :name, true)
  @test v.desc && names() == reverse(by_name)
  # The largest first. A folder's size is of everything in it, and the two repositories have the most, in their .git folders.
  # Empty folders keep the sidebar's order, and the Library, which isn't read, comes last.
  sort_by(v, :size, true)
  @test v.sort == :size && v.desc
  @test sort(names()[1:2]) == ["Code", "Desktop"]
  @test names()[3:end] == ["Mail", "page.md", "list.csv", "Alpha", "Beta", "Gamma", "Library"]
  sizes = Dict(basename(it.path) => K.size_cell(it) for it in v.items)
  @test sizes["Mail"] == "16 bytes" && sizes["Alpha"] == "0 bytes" && sizes["Library"] == "" && sizes["page.md"] == "13 bytes"
  # The Library isn't read, so the line under the home folder's name can't say how big the home folder is
  @test v.bytes == -1 && K.holds_words(v) == "7 folders  ·  2 files"
  # A new column starts with the newest first, and a second click puts the oldest first
  sort_by(v, :when, true)
  @test v.sort == :when && v.desc && names() == order
  sort_by(v, :when, false)
  @test !v.desc && names() == reverse(order)
  shot("folders-table-oldest")
  sort_by(v, :when, true)
  @test v.desc
  # A new file deep in a folder puts the folder first, as soon as macOS tells of it
  made("Mail/Inbox/2.eml", "Subject: hello\n\nhello\n")
  @test wait_until(() -> (v.read = 0.0; frames(1); names()[1] == "Mail"))
  shot("folders-table-change")
  # A right-click shows the row's menu, with Rename: see "Rename in a row's menu puts a text field in the row"
  right_click(middle(row("Code")))
  @test menu() !== nothing && "Show in Finder" in menu().items && "Rename" in menu().items
  key(Keys.escape)
  # A click on a folder opens it in the page, as a table of its own, the newest first. It takes the place of the
  # home folder in its tab, as a click in the sidebar's list of files does.
  @test e.buf.path == home && home in K.tab_paths(e)
  was = K.tab_paths(e)
  click(middle(row("Code")))
  code = joinpath(home, "Code")
  @test e.buf.path == code && e.nodes[(:folder_page, code)] isa K.FolderPage
  @test K.tab_paths(e) == replace(was, home => code)
  t = e.nodes[(:folder_table, code)]
  @test [basename(it.path) for it in t.items] == ["app"]
  # Under its name is what it holds, and how big that is once its folders are read, with the hidden file that
  # the table leaves out. Its path is in the top bar, not there.
  @test wait_until(() -> (t.read = 0.0; frames(1); t.bytes >= 0))
  @test t.bytes == bytes_in(code) > bytes_in(app)
  @test K.holds_words(t) == "1 folder  ·  " * K.Zips.size_words(bytes_in(code))
  @test t.sort == :when && t.desc
  @test rect(t.rows[(:item, app)]) !== nothing && rect(t.heads[:when]) !== nothing
  shot("folders-folder-table")
  # Its folder's time is when anything in it changed: the newest file in app is main.jl
  @test wait_until(() -> (t.read = 0.0; frames(1); only(t.items).known))
  @test isapprox(only(t.items).when, now - 0.5hour, atol=1)
  # Its own order, apart from the home folder's
  sort_by(t, :name, false)
  @test t.sort == :name && v.sort == :when
  # A click on a file shows it
  K.go_home!(e); frames()
  click(middle(row("page.md")))
  @test e.buf.path == page
  K.go_home!(e); frames()
end

@testset "a click on a heading opens its menu, which sorts the table and shows fewer rows" begin
  K.go_home!(e); frames()
  v = e.nodes[(:folder_table, home)]
  v.read = 0.0; frames()
  names() = Set(K.entry_name(it.object) for it in K.folder_filtered(v, v.items))
  everything = Set(["page.md", "Code", "Desktop", "list.csv", "Mail", "Alpha", "Beta", "Gamma", "Library"])
  @test names() == everything
  # Each thing has the Finder's kind, which its icon shows. The heading over the icons opens the menu of the kinds.
  @test all(it -> (it.kind == "Folder") == it.folder, v.items) && all(it -> !isempty(it.kind), v.items)
  @test rect(v.heads[:kind]) !== nothing
  # The name's menu has a field for words that a name holds, and it has the keyboard
  click(middle(v.heads[:name]))
  @test column_menu() && v.asking == :name && w.focus === v.fields[:name]
  shot("folders-name-menu")
  typed("a")
  @test names() == Set(["page.md", "Mail", "Alpha", "Beta", "Gamma", "Library"])
  @test K.narrowed(v, :name) && K.narrowed(v)
  # esc puts back what the column had, and closes the menu
  key(Keys.escape)
  @test !column_menu() && v.asking == :none && field(v, :name) == "" && names() == everything
  # Return keeps what's typed, and a line over the rows has a button that shows every row again
  click(middle(v.heads[:name])); typed("a"); key(Keys.enter)
  @test !column_menu() && names() == Set(["page.md", "Mail", "Alpha", "Beta", "Gamma", "Library"])
  shot("folders-name-filtered")
  click(middle(v.buttons[:clear]))
  @test !K.narrowed(v) && names() == everything
  # The size has two ends. A folder's size counts, and a folder that isn't read has none.
  click(middle(v.heads[:size]))
  @test w.focus === v.fields[:size_lo]
  typed("10")
  @test names() == Set(["page.md", "Mail", "Code", "Desktop"])
  key(Keys.tab)
  @test w.focus === v.fields[:size_hi]
  typed("1 KB")
  @test names() == Set(["page.md", "Mail"])
  shot("folders-size-menu")
  # Words that aren't a size don't count, and the field says so
  v.fields[:size_lo].text = "ten"
  frames()
  @test K.unread_field(v, :size_lo) && names() == Set(["page.md", "Mail", "list.csv", "Alpha", "Beta", "Gamma"])
  key(Keys.escape)
  @test !K.narrowed(v)
  # The time has two ends, written as the column writes times, or as days
  click(middle(v.heads[:when]))
  typed("1 day ago")
  @test names() == Set(["page.md", "Mail", "Code", "Desktop"])
  key(Keys.tab); typed("1 h ago")
  @test names() == Set(["Desktop"])
  shot("folders-when-menu")
  key(Keys.enter)
  K.clear_filters!(v); frames()
  # The menu of the kinds has a tick for each kind, with its icon and how many there are
  click(middle(v.heads[:kind]))
  @test v.parts[(:kind, "Folder")].count == 7
  click(middle(v.parts[(:kind, "Folder")]))
  @test v.kinds == Set(["Folder"]) && names() == Set(["Code", "Desktop", "Mail", "Alpha", "Beta", "Gamma", "Library"])
  shot("folders-kind-menu")
  # The menu's orders sort by its column
  click(middle(v.parts[(:order, false)]))
  @test v.sort == :kind && !v.desc
  key(Keys.enter)
  K.clear_filters!(v)
  sort_by(v, :when, true)
end

@testset "the ends of a size or a time can be written in many ways" begin
  @test K.read_size("10 MB") == 10_000_000 && K.read_size("1.5gb") == 1_500_000_000 && K.read_size("500k") == 500_000
  @test K.read_size("300") == 300 && K.read_size("300 bytes") == 300 && K.read_size(" 2 GB ") == 2_000_000_000
  @test K.read_size("ten") === nothing && K.read_size("5 parsecs") === nothing && K.read_size("") === nothing
  noon = K.day_edge(K.Date(2026, 11, 23), false) + 12hour
  start(y, m, d) = K.day_edge(K.Date(y, m, d), false)
  @test K.read_when("3 days ago", false; now=noon) == noon - 72hour == K.read_when("3d", false; now=noon)
  @test K.read_when("2 h ago", false; now=noon) == noon - 2hour == K.read_when("2 hours", true; now=noon)
  @test K.read_when("5 min ago", false; now=noon) == noon - 300 && K.read_when("just now", true; now=noon) == noon
  @test K.read_when("today", false; now=noon) == start(2026, 11, 23)
  @test K.read_when("yesterday", false; now=noon) == start(2026, 11, 22)
  @test K.read_when("yesterday", true; now=noon) ≈ start(2026, 11, 23) - 0.001
  @test K.read_when("1 Nov 2026", false; now=noon) == start(2026, 11, 1) == K.read_when("1 nov", false; now=noon)
  @test K.read_when("2026-11-01", false; now=noon) == start(2026, 11, 1) == K.read_when("1/11/2026", false; now=noon)
  @test K.read_when("Nov 1", false; now=noon) == start(2026, 11, 1) == K.read_when("1 November", false; now=noon)
  # A day with no year that's still to come this year is last year's
  @test K.read_when("25 Dec", false; now=noon) == start(2025, 12, 25)
  @test K.read_when("soon", false; now=noon) === nothing && K.read_when("", false) === nothing
end

@testset "a click on a folder in the trail opens it in the page at once" begin
  K.open!(e, notes)
  frames(); sleep(K.SLIDE_TIME); frames()   # the folder's files slide to the new tab
  @test e.folder == app && e.buf.path == notes
  code = joinpath(home, "Code")
  click(middle(trail_name(code)))
  @test e.folder == code && e.buf.path == code && e.nodes[(:folder_page, code)] isa K.FolderPage
  sleep(K.SLIDE_TIME); frames()   # Code had a tab of its own, so the folder's files slide to it
  click(middle(trail_name(home)))
  @test e.folder == home && e.buf.path == home && e.nodes[(:folder_page, home)] isa K.FolderPage
  # ⌘⌥← goes back to the page that showed before
  K.go_back!(e)
  frames()
  @test e.buf.path == code
end

@testset "Rename in a row's menu puts a text field in the row" begin
  K.go_home!(e); frames()
  v = e.nodes[(:folder_table, home)]
  row(name) = v.rows[(:item, joinpath(home, name))]
  listed(name) = (v.read = 0.0; frames(1); any(it -> basename(it.path) == name, v.items))
  inside(a, b) = K.num(a.top) >= K.num(b.top) && K.num(a.top) + K.num(a.height) <= K.num(b.top) + K.num(b.height)
  right_click(middle(row("Alpha")))
  choose("Rename")
  i = K.renamer(e)
  @test K.renaming(e, :table) == favs[1] && w.focus === i
  # A folder has no ending, so all of its name is chosen
  @test i.text == "Alpha" && (i.anchor, i.cursor) == (0, 5)
  frames()
  # The field is where the name was, in the row
  @test rect(i) !== nothing && inside(rect(i), rect(row("Alpha")))
  # A click in the field puts the caret there, and doesn't open the folder
  click(middle(i))
  @test e.buf.path == home && w.focus === i && K.renaming(e, :table) == favs[1]
  i.anchor, i.cursor = 0, length(i.text)
  typed("Omega")
  key(Keys.enter)
  @test K.renaming(e, :table) == "" && w.focus === e
  @test !ispath(favs[1]) && isdir(joinpath(home, "Omega"))
  # The row has the new name at once, not a second later
  frames()
  @test any(it -> basename(it.path) == "Omega", v.items) && rect(row("Omega")) !== nothing
  # A file's name keeps its ending, and esc leaves the name it has
  right_click(middle(row("list.csv")))
  choose("Rename")
  @test (K.renamer(e).anchor, K.renamer(e).cursor) == (0, 4)
  typed("other")
  key(Keys.escape)
  @test K.renaming(e, :table) == "" && isfile(loose) && w.focus === e
  # A click on another row gives the name that's typed, and then opens that row
  right_click(middle(row("Omega")))
  choose("Rename")
  typed("Alpha")
  click(middle(row("Beta")))
  @test K.renaming(e, :table) == "" && isdir(favs[1]) && !ispath(joinpath(home, "Omega"))
  @test e.buf.path == favs[2]
  K.go_home!(e); frames()
  @test listed("Alpha") && !listed("Omega")
end

@testset "⌘, ⇧ and a drag choose several rows, and a right-click shows a menu for them all" begin
  K.go_home!(e); frames()
  v = e.nodes[(:folder_table, home)]
  row(name) = v.rows[(:item, joinpath(home, name))]
  chosen() = Set(basename.(v.chosen))
  # The names of the rows from `a` to `b`, as they show
  span(a, b) = (i = findfirst(==(joinpath(home, a)), v.shown); j = findfirst(==(joinpath(home, b)), v.shown);
                Set(basename.(v.shown[min(i, j):max(i, j)])))
  # A click with ⌘ chooses a row and opens nothing, and a second takes it out
  click(middle(row("Alpha")), Keys.cmd)
  click(middle(row("Gamma")), Keys.cmd)
  @test chosen() == Set(["Alpha", "Gamma"]) && e.buf.path == home && w.focus === v
  click(middle(row("Alpha")), Keys.cmd)
  @test chosen() == Set(["Gamma"])
  shot("folders-table-chosen")
  # A click with ⇧ chooses every row from the one that a click with ⌘ was on last
  click(middle(row("Mail")), Keys.shft)
  @test chosen() == union(Set(["Gamma"]), span("Alpha", "Mail")) && length(chosen()) > 2
  @test !("Library" in chosen())
  # A right-click on one of them shows a menu for them all: each item that the menu of every one of them has,
  # apart from the ones for one alone, like Rename. Files and folders are chosen, so Add to Favourites isn't there.
  right_click(middle(row("Gamma")))
  @test menu().items == ["Open", "Open in New Window", "Duplicate", "Copy Path", "Show in Finder", "Ignore", "Move to Trash"]
  key(Keys.escape)
  @test length(chosen()) > 2
  # A right-click on a row that isn't chosen chooses none, and shows that row's own menu
  right_click(middle(row("Library")))
  @test isempty(chosen()) && "Rename" in menu().items
  key(Keys.escape)
  # A drag draws a box, and the rows that it touches are chosen. The button coming up opens nothing.
  press(middle(row("Alpha")) .- (300, 0))
  at(middle(row("Gamma")))
  @test v.band && K.table_band(v) !== nothing
  shot("folders-table-box")
  @test chosen() == span("Alpha", "Gamma") && w.focus === v
  release()
  @test chosen() == span("Alpha", "Gamma") && e.buf.path == home && K.table_band(v) === nothing
  shot("folders-table-box-dragged")
  # A drag with ⌘ keeps the rows that were chosen
  press(middle(row("page.md")), Keys.cmd)
  at(middle(row("page.md")) .+ (0, 6))
  release(Keys.cmd)
  @test chosen() == union(span("Alpha", "Gamma"), Set(["page.md"]))
  # Esc chooses none, and the page has the keyboard again
  key(Keys.escape)
  @test isempty(chosen()) && w.focus === e
  # ⌘A chooses every row, and ⌘⌫ moves the chosen ones to the Trash
  click(middle(row("Beta")), Keys.cmd)
  key(Keys.a, Keys.cmd)
  @test chosen() == Set(basename.(v.shown))
  key(Keys.escape)
  made("old.txt"); made("older.txt")
  @test wait_until(() -> (v.read = 0.0; frames(1); joinpath(home, "older.txt") in v.shown))
  trashed = String[]
  was = K.trasher[]
  K.trasher[] = path -> (push!(trashed, path); rm(path; recursive=true); true)
  try
    click(middle(row("old.txt")), Keys.cmd)
    click(middle(row("older.txt")), Keys.cmd)
    key(Keys.backspace, Keys.cmd)
    @test Set(trashed) == Set(joinpath.(home, ["old.txt", "older.txt"])) && isempty(chosen()) && w.focus === e
  finally
    K.trasher[] = was
  end
  frames()
  @test !(joinpath(home, "old.txt") in v.shown)
  # A click under the rows chooses none, and a drag from there up draws a box that chooses the rows it reaches
  below = (middle(row("Library"))[1], K.num(rect(v).top) + K.num(rect(v).height) + 60)
  click(middle(row("Beta")), Keys.cmd)
  click(below)
  @test isempty(chosen()) && e.buf.path == home
  press(below)
  at(middle(row("Gamma")))
  @test chosen() == span("Gamma", "Library")
  shot("folders-table-box-from-below")
  release()
  key(Keys.escape)
  # ⌘⌫ in the field of a column's menu isn't the table's, so the rows that are chosen stay
  click(middle(row("Beta")), Keys.cmd)
  click(middle(v.heads[:name]))
  @test column_menu()
  typed("a")
  key(Keys.backspace, Keys.cmd)
  @test isdir(favs[2]) && chosen() == Set(["Beta"])
  key(Keys.escape)
  K.clear_filters!(v); frames()
  key(Keys.escape)
  # A plain click on a row still opens it, and chooses none
  click(middle(row("Beta")), Keys.cmd)
  click(middle(row("page.md")))
  @test e.buf.path == page && isempty(chosen())
  K.go_home!(e); frames()
end

@testset "a drag from a row's name moves the row into the folder that it's dropped on" begin
  K.go_home!(e); frames()
  v = e.nodes[(:folder_table, home)]
  row(name) = v.rows[(:item, joinpath(home, name))]
  chosen() = Set(basename.(v.chosen))
  drag() = K.state_of(e, K.RowDrag)
  # A place on the name of the row of `name`
  on_name(name) = (K.num(rect(row(name)).left) + 40, middle(row(name))[2])
  box = mkpath(joinpath(home, "Box"))
  foreach(n -> made(n), ("one.txt", "two.txt", "three.txt"))
  @test wait_until(() -> (v.read = 0.0; frames(1); all(n -> joinpath(home, n) in v.shown, ("Box", "one.txt", "two.txt", "three.txt"))))
  @test K.on_name(v, joinpath(home, "one.txt"), on_name("one.txt"))
  @test !K.on_name(v, joinpath(home, "one.txt"), middle(row("one.txt")))
  # A drag from the name of a row that isn't chosen moves that row alone. A card follows the mouse.
  press(on_name("one.txt"))
  at(middle(row("Box")))
  @test drag().paths == [joinpath(home, "one.txt")] && K.drag_over(e) == box && !v.band
  shot("folders-table-move")
  release()
  @test isfile(joinpath(box, "one.txt")) && !ispath(joinpath(home, "one.txt"))
  @test !K.rows_dragged(e) && K.drag_over(e) == "" && e.buf.path == home
  frames()
  @test !(joinpath(home, "one.txt") in v.shown)
  # A drag from the name of one of the chosen rows moves them all
  click(middle(row("two.txt")), Keys.cmd)
  click(middle(row("three.txt")), Keys.cmd)
  press(on_name("three.txt"))
  at(middle(row("Box")))
  @test Set(drag().paths) == Set(joinpath.(home, ["two.txt", "three.txt"]))
  shot("folders-table-move-two")
  release()
  @test isfile(joinpath(box, "two.txt")) && isfile(joinpath(box, "three.txt")) && isempty(chosen())
  # A row that's a file, or a row that moves, takes nothing
  made("four.txt"); made("five.txt")
  @test wait_until(() -> (v.read = 0.0; frames(1); joinpath(home, "five.txt") in v.shown))
  press(on_name("four.txt"))
  at(middle(row("five.txt")))
  @test K.drag_over(e) == ""
  at(middle(row("four.txt")) .+ (0, 2))
  @test K.drag_over(e) == ""
  release()
  @test isfile(joinpath(home, "four.txt")) && isfile(joinpath(home, "five.txt"))
  # Esc while it's dragged leaves it where it was
  press(on_name("four.txt"))
  at(middle(row("Box")))
  @test K.drag_over(e) == box
  key(Keys.escape)
  release()
  @test isfile(joinpath(home, "four.txt")) && !ispath(joinpath(box, "four.txt"))
  # A name that the folder has already stays where it is, and a note says so
  made("Box/five.txt", "the one in Box")
  press(on_name("five.txt"))
  at(middle(row("Box")))
  release()
  @test isfile(joinpath(home, "five.txt")) && read(joinpath(box, "five.txt"), String) == "the one in Box"
  @test occursin("Box already has five.txt", K.said_result(e)[1])
  # A drag from past the name still draws a box
  press(middle(row("four.txt")))
  at(middle(row("five.txt")))
  @test v.band && !K.rows_dragged(e)
  release()
  @test chosen() == Set(["four.txt", "five.txt"])
  key(Keys.escape)
end

@testset "the menu of several rows has the items of their own menus that are for all of them" begin
  K.go_home!(e); frames()
  v = e.nodes[(:folder_table, home)]
  row(name) = v.rows[(:item, joinpath(home, name))]
  chosen() = Set(basename.(v.chosen))
  a, b = made("m1.txt"), made("m2.txt")
  @test wait_until(() -> (v.read = 0.0; frames(1); joinpath(home, "m2.txt") in v.shown))
  # Two folders have Add to Favourites, a file and a folder haven't, and none has what's for one alone
  f1, f2 = mkpath(joinpath(home, "F1")), mkpath(joinpath(home, "F2"))
  files, folders = K.several_menu([a, b]), K.several_menu([f1, f2])
  @test "Duplicate" in files && !("Rename" in files) && last(files) == "Move to Trash"
  @test "Add to Favourites" in folders && !any(in(K.FOR_ONE), folders)
  both = K.several_menu([a, favs[1]])
  @test !("Add to Favourites" in both) && "Copy Path" in both
  # A folder that's a favourite and one that isn't have neither Add to Favourites nor Remove from Favourites
  H.favourite!(f1)
  @test !any(i -> occursin("Favourites", i), K.several_menu([f1, f2]))
  H.unfavourite!(f1)
  # No line at either end, and no two lines together
  for m in (files, folders, both)
    @test first(m) != "-" && last(m) != "-" && !any(i -> m[i] == m[i+1] == "-", 1:length(m)-1)
  end
  # Duplicate in the menu of two rows makes a copy of each
  click(middle(row("m1.txt")), Keys.cmd)
  click(middle(row("m2.txt")), Keys.cmd)
  right_click(middle(row("m2.txt")))
  @test "Duplicate" in menu().items && !("Rename" in menu().items)
  choose("Duplicate")
  @test isfile(joinpath(home, "m1 copy.txt")) && isfile(joinpath(home, "m2 copy.txt"))
  key(Keys.escape)
  # A drag from beside the table draws a box too, and a click there chooses none
  frames()
  side = K.num(rect(v).left) - 12
  press((side, middle(row("m1.txt"))[2]))
  at(middle(row("m2.txt")))
  @test v.band && chosen() == Set(["m1.txt", "m2.txt"])
  release()
  @test chosen() == Set(["m1.txt", "m2.txt"]) && e.buf.path == home
  click((K.num(rect(v).left) + K.num(rect(v).width) + 12, middle(row("m1.txt"))[2]))
  @test isempty(chosen()) && e.buf.path == home
end

@testset "a row that rests on a folder opens it, and a row goes up on the path or into the list under a ›" begin
  K.go_home!(e); frames()
  v = e.nodes[(:folder_table, home)]
  row(t, name) = t.rows[(:item, joinpath(t.path, name))]
  on_name(t, name) = (K.num(rect(row(t, name)).left) + 40, middle(row(t, name))[2])
  "Rest the mouse where it is for as long as it takes something to open"
  rest() = (sleep(K.SPRING_WAIT + 0.15); frames(2))
  box = joinpath(home, "Box")
  made("six.txt")
  @test wait_until(() -> (v.read = 0.0; frames(1); joinpath(home, "six.txt") in v.shown))
  # A row that rests on a folder's row opens that folder in the page, and the drag goes on there. Beside the
  # table of that folder, the row goes into it.
  press(on_name(v, "six.txt"))
  at(middle(row(v, "Box")))
  @test K.drag_over(e) == box
  rest()
  @test e.buf.path == box && K.rows_dragged(e)
  inner = e.nodes[(:folder_table, box)]
  @test wait_until(() -> (frames(1); rect(inner) !== nothing))
  # The table where the drag started isn't drawn now, and the drag still follows the mouse: the card shows
  # beside it, and what's under it is where the row goes. The sidebar's files take nothing.
  card() = (ps = [p for p in popups(w) if p.key == :row_drag]; isempty(ps) ? nothing : only(ps))
  @test rect(v) === nothing
  at((100, 600))
  @test K.drag_over(e) == "" && card() !== nothing && K.num(card().anchor[1]) == 114
  beside = (K.num(rect(inner).left) - 12, K.num(rect(inner).top) + 40)
  at(beside)
  @test K.drag_over(e) == box && card() !== nothing && K.num(card().anchor[1]) == beside[1] + 14
  shot("folders-table-move-sprung")
  release()
  @test isfile(joinpath(box, "six.txt")) && !ispath(joinpath(home, "six.txt"))
  @test e.buf.path == box && !K.rows_dragged(e)
  # The path in the top bar takes a row up: a folder's name there is where it goes
  was = e.pinned
  e.pinned = true
  @test wait_until(() -> (frames(1); trail = K.state_of(e, K.TitlePathState).trail; trail !== nothing && haskey(trail.crumbs, home) && rect(trail.crumbs[home]) !== nothing))
  trail = K.state_of(e, K.TitlePathState).trail
  @test wait_until(() -> (inner.read = 0.0; frames(1); joinpath(box, "six.txt") in inner.shown))
  press(on_name(inner, "six.txt"))
  at(middle(row(inner, "six.txt")) .+ (0, 8))
  at(middle(trail.crumbs[home]))
  @test K.drag_over(e) == home
  shot("folders-table-move-up")
  release()
  @test isfile(joinpath(home, "six.txt")) && !ispath(joinpath(box, "six.txt"))
  # A row that rests on the › after the folder's name opens the list of what's in it, and a folder in the list takes it
  deep = mkpath(joinpath(box, "Deep"))
  @test wait_until(() -> (inner.read = 0.0; frames(1); deep in inner.shown && joinpath(box, "two.txt") in inner.shown))
  arrow = trail.arrows[box]
  press(on_name(inner, "two.txt"))
  at(middle(row(inner, "two.txt")) .+ (0, 8))
  at(middle(arrow))
  rest()
  lists = K.folder_lists(w)
  @test length(lists) == 1 && only(lists).drag && only(lists).dir == box
  l = only(lists)
  k = findfirst(==("Deep"), l.names)
  frames()
  at(middle(l.parts[(:row, k)]))
  @test K.drag_over(e) == deep
  shot("folders-table-move-list")
  # The rest of the window still hears the mouse: back over the table, the list's folder isn't where it goes
  at(middle(row(inner, "three.txt")))
  @test K.drag_over(e) == ""
  at(middle(l.parts[(:row, k)]))
  release()
  @test isfile(joinpath(deep, "two.txt")) && !ispath(joinpath(box, "two.txt"))
  frames(2)
  @test isempty(K.folder_lists(w))
  e.pinned = was
  K.go_home!(e); frames()
end
