# Tests for the path in the top bar: hold the mouse over the file's name, and
# it grows into the names of the folders on the way to the file. See "the path
# in the top bar" in main.jl. Run them with
# `julia -O0 --project=. test/title_path_test.jl`. They use folders of their
# own, and they click in a window that isn't on the screen, with the sidebar
# hidden. With `LADDER_SHOTS` set to a folder, they save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use GeometryBasics: Vec2
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

# `top` has a page of its own, as Downloads has. `Plain` and `Sub` are plain folders.
const top = mkpath(joinpath(dir, "top"))
const plain = mkpath(joinpath(top, "Plain"))
const sub = mkpath(joinpath(plain, "Sub"))
made(path, text="# A page\n") = (write(path, text); path)
const a = made(joinpath(plain, "a.md"))
const b = made(joinpath(plain, "b.md"))
const c = made(joinpath(sub, "c.md"))
made(joinpath(plain, ".hidden"))
K.PLACE_KINDS[top] = K.DownloadsDirectory
K.HOME[] = dir   # the path starts with ~ for this folder

const e = K.build_editor(a)
e.panel = false   # the sidebar is hidden: the top bar is the way round
const w = Window(e, size=(1100px, 760px))
const (; frames, at, click, typed, key, shot) = drive(w, frames=3, pressed=1, latest=true)
frames()

menu() = (m = K.open_menu(w); m === nothing ? nothing : (items=K.menu_words(m),))
"The lists of folders that show, from the one under the › on"
lists() = K.folder_lists(w)
"The list of a folder at `level`"
list(level=1) = only(l for l in lists() if l.level == level)
"The row of the list `l` that has `name`"
row(l, name) = l.parts[(:row, findfirst(==(name), l.names))]
"Rest the mouse on the row of `l` that has `name` until something happens"
rest!(l, name) = (at(middle(row(l, name))); sleep(K.TT_WAIT + 0.05); frames())
showing() = any(p -> p.key == :title_trail, popups(w))
trail() = K.state_of(e, K.TitlePathState).trail
crumb(path) = trail().crumbs[path]
arrow(path) = trail().arrows[path]
"Hold the mouse over the file's name until the path shows"
hover!() = (at(middle(e.nodes[:title])); sleep(K.TT_WAIT + 0.05); frames())
"Where a part is, and how big"
place(n) = (r = rect(n); (r.left, r.top, r.width, r.height))
"Where each button of the top bar is"
bar_places() = Dict(k => place(n) for (k, n) in e.nodes if n isa K.ToolButton && rect(n) !== nothing)

@testset "holding the mouse over the name shows the path, and nothing in the bar moves" begin
  title_at = place(e.nodes[:title])
  places = bar_places()
  @test !isempty(places)
  at(middle(e.nodes[:title]))
  @test !showing()   # it waits a moment, so a mouse that only passes over the bar shows nothing
  sleep(K.TT_WAIT + 0.05); frames()
  @test showing()
  @test trail().steps == [("~", dir), ("top", top), ("Plain", plain), ("a.md", a)]
  # The file's name stays where the bar had it, and the folders come in to its left. The bar keeps room
  # before the name as wide as the heading after it, so the name stays in the middle.
  @test abs(K.num(rect(crumb(a)).left) + K.num(K.TT_PAD) - K.num(title_at[1]) - K.num(K.state_of(e, K.TitlePathState).lead)) <= 2
  @test K.num(rect(crumb(plain)).left) < K.num(rect(crumb(a)).left)
  # The bar's own parts are where they were
  @test place(e.nodes[:title]) == title_at && bar_places() == places
  shot("title-path")
end

@testset "it goes when the mouse leaves it" begin
  at((550, 400))
  @test !showing()
  hover!()
  @test showing()
end

@testset "a click on a folder that has a page shows the page" begin
  @test e.buf.path == a && a in K.tab_paths(e)
  was = K.tab_paths(e)
  click(middle(crumb(top)))
  @test e.buf.path == top && e.folder == top
  @test e.nodes[(:filelist, top)] isa K.MacPages.FileList
  # The folder takes the place of the file in its tab, as a click in the sidebar's list of files does
  @test K.tab_paths(e) == replace(was, a => top)
  K.open!(e, a); frames()
end

@testset "a click on a plain folder opens it in the page, as the tree of what's in it" begin
  hover!()
  click(middle(crumb(plain)))
  @test e.buf.path == plain && e.folder == plain
  @test e.nodes[(:folder_page, plain)] isa K.FolderPage
  @test !e.panel   # the sidebar stays hidden
  shot("title-folder")
  # The folder's name has a › after it, which lists what's in the folder, and a second click takes the list away
  hover!()
  @test haskey(trail().arrows, plain) && K.num(rect(arrow(plain)).left) > K.num(rect(crumb(plain)).left)
  click(middle(arrow(plain)))
  @test list().dir == plain && list().names == ["Sub", "a.md", "b.md"]
  click(middle(arrow(plain)))
  @test isempty(lists())
  K.open!(e, a); frames()
end

@testset "a › shows a list of what's in the folder before it, that Ladder draws" begin
  hover!()
  click(middle(arrow(plain)))
  l = list()
  @test menu() === nothing   # not the Mac's menu
  # Its folders first, then its files. Hidden files stay out. The file that shows is picked, and in bold.
  @test l.names == ["Sub", "a.md", "b.md"] && l.names[l.pick] == "a.md"
  # It hangs under the ›, and the keyboard is in its field
  r, ra = rect(l), rect(arrow(plain))
  @test r.top > ra.top + ra.height && r.left < ra.left && ra.left + ra.width < r.left + r.width
  @test w.focus === l.parts[:field]
  shot("title-list")
  # The path stays while the list shows, with the mouse somewhere else
  at((550, 400))
  @test showing() && list() === l
  # A click on a file shows it, in the tab of the file that showed, and the list, the path and the keyboard go back
  was = K.tab_paths(e)
  click(middle(row(l, "b.md")))
  @test e.buf.path == b && isempty(lists()) && w.focus !== l.parts[:field]
  @test K.tab_paths(e) == replace(was, a => b)
end

@testset "rest the mouse on a folder of the list, and a list of what's in it opens beside it" begin
  hover!()
  click(middle(arrow(plain)))
  l = list()
  rest!(l, "Sub")
  inner = list(2)
  @test inner.names == ["c.md"] && inner.pick == 0
  # It's at the right of the list, with its first row in line with the folder's
  r, ri = rect(l), rect(inner)
  @test K.num(ri.left) >= K.num(r.left + r.width)
  @test abs(K.num(rect(row(inner, "c.md")).top) - K.num(rect(row(l, "Sub")).top)) <= 1
  shot("title-beside")
  # A rest on a file takes it away again
  rest!(l, "a.md")
  @test length(lists()) == 1
  rest!(l, "Sub")
  click(middle(row(list(2), "c.md")))
  @test e.buf.path == c && isempty(lists())
  # A click on a folder opens it in the page, as a click on its name in the path does
  hover!()
  click(middle(arrow(plain)))
  click(middle(row(list(), "Sub")))
  @test e.buf.path == sub && e.folder == sub && !e.panel
  K.open!(e, a); frames()
end

@testset "the keys work the list" begin
  hover!()
  click(middle(arrow(plain)))
  # Words typed in the field keep the names that have them, and pick the first that starts with them
  typed("b")
  @test list().names == ["Sub", "b.md"] && list().names[list().pick] == "b.md"
  typed("zz")
  @test isempty(list().names)
  shot("title-none")
  foreach(_ -> key(Keys.backspace), 1:3)
  @test list().names == ["Sub", "a.md", "b.md"]
  # → opens the picked folder beside, ← takes it away, and Return takes the picked row
  key(Keys.up)
  @test list().names[list().pick] == "Sub"
  key(Keys.right)
  @test length(lists()) == 2 && list(2).pick == 1
  key(Keys.left)
  @test length(lists()) == 1
  key(Keys.right)
  key(Keys.enter)
  @test e.buf.path == c && isempty(lists())
  # Esc takes every list away, and the keyboard goes back to the page
  hover!()
  click(middle(arrow(plain)))
  rest!(list(), "Sub")
  key(Keys.escape)
  @test isempty(lists()) && w.focus === e
  K.open!(e, a); frames()
end

@testset "a second click on the ›, or a click somewhere else, takes the list away" begin
  hover!()
  click(middle(arrow(plain)))
  @test length(lists()) == 1
  click(middle(arrow(plain)))
  @test isempty(lists())
  click(middle(arrow(plain)))
  # A click on the page takes it away and does nothing else
  caret = e.buf.caret
  click((550, 400))
  @test isempty(lists()) && e.buf.caret == caret && e.buf.path == a
  # A › of another folder shows that folder
  hover!()
  click(middle(arrow(top)))
  @test list().names == ["Plain"] && list().arrow === arrow(top)
  click(middle(arrow(plain)))
  @test length(lists()) == 1 && list().dir == plain
  key(Keys.escape)
end

@testset "a right-click on a folder shows its menu, with no Rename and no Ignore" begin
  hover!()
  at(middle(crumb(plain)))
  onkey(w, KeyPress{Keys.mouse_right}(0, w)); frames()
  @test menu() !== nothing && "Show in Finder" in menu().items && !("Rename" in menu().items)
  @test !("Ignore" in menu().items) && !("Stop Ignoring" in menu().items) && "Move to Trash" in menu().items
  key(Keys.escape)
end

@testset "in a narrow window the names shrink, and the path stays in the window" begin
  all = [("~", "/h"), ("Desktop", "/h/D"), ("JuliaLang", "/h/D/J"), ("Ladder", "/h/D/J/L"), ("main.jl", "/h/D/J/L/m")]
  @test K.title_steps(all, 10_000px) == all
  room = K.title_wide(all) - 20px
  short = K.title_steps(all, room)
  @test K.title_wide(short) <= room
  @test short[1] == ("~", "/h") && short[end] == ("main.jl", "/h/D/J/L/m") && short[2] == ("D", "/h/D")
  tiny = K.title_steps(all, 150px)
  @test K.title_wide(tiny) <= 150px && any(s -> s[1] == "…", tiny) && tiny[end][2] == "/h/D/J/L/m"
  # In the window, the path never covers the Mac's close, minimise and zoom buttons, and never runs off the right
  hover!()
  r = rect(only(p for p in popups(w) if p.key == :title_trail).content)
  @test K.num(r.left) >= K.num(K.mac_buttons_room(e)) && K.num(r.left + r.width) <= 1100
end

"The words of the tooltip that shows, or nothing"
tip() = (ts = [p for p in popups(w) if p.key == :tooltip]; isempty(ts) ? nothing : first(only(ts).content.content.children).content)

@testset "a name that shrank to fit shows its whole name in a tooltip, and the … shows the folders that it stands for" begin
  # The page is 41 folders down, more than the path has room for, even with each folder's first letter
  deep = mkpath(joinpath(dir, "deep", (string("f", lpad(k, 2, '0')) for k in 1:40)...))
  page = made(joinpath(deep, "deep.md"))
  K.open!(e, page); frames()
  hover!()
  steps = trail().steps
  @test steps[2] == ("…", "") && any(s -> s[1] == "f", steps)
  # A folder that shows only its first letter
  path = first(s[2] for s in steps if s[1] == "f")
  at(middle(crumb(path))); frames()
  @test tip() == basename(path)
  # The … has the names of the folders between ~ and the next name, in order
  all = K.trail_steps(page)
  next = findfirst(s -> s[2] == steps[3][2], all)
  at(middle(trail().gap)); frames()
  @test tip() == join(first.(all[2:next-1]), " › ") && startswith(tip(), "deep › f01 › f02")
  # A name that shows whole has no tooltip
  at(middle(crumb(page))); frames()
  @test tip() === nothing
  K.open!(e, a); at((550, 400)); frames()
  @test !showing()
end

"The path's box in the window"
path_box() = rect(only(p for p in popups(w) if p.key == :title_trail).content)
"How far the middle of the path's folders and file's name is from the middle of the file's name in the bar"
off_middle() = begin
  t, last = rect(e.nodes[:title]), rect(crumb(trail().path))
  abs(K.num((path_box().left + K.TT_EDGE + 1px + last.left + last.width) / 2) - K.num(t.left + t.width / 2))
end
"The colours of the window where the line under the name `c` goes, at the middle of its words, as the window draws it now"
under(c) = begin
  file = joinpath(dir, "under.png")
  save_png(file, w)
  p = pixels(file)
  s = size(p, 2) / 1100   # the picture can have more than one pixel for each point
  words = rect(c).children[1]
  y = K.num(words.top + words.height + 2px)
  x = round(Int, K.num(words.left + words.width / 2) * s)
  [p[row, x] for row in round(Int, (y - 0.5) * s):round(Int, (y + 0.5) * s)]
end

@testset "a click on the file's name pins the path open, in the middle of the bar, and a second click lets it go" begin
  at((550, 400)); @test !showing()
  hover!()
  @test off_middle() > 20   # while it only shows under the mouse, the name stays where the bar has it, and the folders go to its left
  click(middle(crumb(a)))
  @test K.trail_pinned(e)
  @test under(crumb(a)) != under(crumb(plain))   # the name under the mouse has a line under it
  at((550, 400))
  @test showing()   # it stays when the mouse leaves it
  @test off_middle() <= 2
  @test under(crumb(a)) == under(crumb(plain))   # and hasn't when the mouse leaves it, so it doesn't look chosen
  shot("title-pinned")
  # It stays while you go from folder to folder with it
  click(middle(crumb(plain)))
  @test e.buf.path == plain
  at((550, 400))
  @test showing() && trail().steps[end] == ("Plain", plain) && off_middle() <= 2
  K.open!(e, a); frames()
  @test showing() && trail().steps[end] == ("a.md", a) && off_middle() <= 2
  # It follows the file's name when the sidebar opens, and when it closes again
  before = rect(e.nodes[:title])
  K.toggle_panel!(e); sleep(1); frames()
  @test abs(K.num(rect(e.nodes[:title]).left - before.left)) > 50   # the name moved over
  @test showing() && off_middle() <= 2
  K.toggle_panel!(e); sleep(1); frames()
  @test !e.panel && off_middle() <= 2
  # The pin is kept in the settings file, so it's still there the next time the app opens
  e.remember = true
  K.save_settings!(e)
  @test occursin("\npinned=true\n", read(K.settings_file(), String))
  later = K.build_editor(a)
  K.load_settings!(later)
  @test K.trail_pinned(later)
  # A second click on the name lets it go when the mouse leaves it. Until then it stays where it is, under the mouse.
  click(middle(crumb(a)))
  @test !K.trail_pinned(e) && showing() && off_middle() <= 2
  @test occursin("\npinned=false\n", read(K.settings_file(), String))
  e.remember = false
  at((550, 400))
  @test !showing()
  hover!()
  @test off_middle() > 20
end

@testset "the folder dropdown shows special folder types by their icon and name" begin
  flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
  row_icons(r) = [x.from.from.name for x in flat(r) if hasproperty(x.from, :from) && x.from.from isa K.Icon]
  row_texts(r) = [String(x.from.content) for x in flat(r) if x isa K.ConcreteText]
  # `top` is a DownloadsDirectory in `dir`
  at((550, 400)); frames()
  hover!()
  click(middle(arrow(dir)))
  l = list()
  @test "top" in l.names
  @test K.folder_row_icon(l, "top") == "download"
  @test row_icons(rect(row(l, "top"))) == ["download", "chevron-right"]
  key(Keys.escape)

  # Folders with `.ladder` pages (VideoDirectory, ImageDirectory, and a custom kind) show their icons even if never met before
  vid = mkpath(joinpath(sub, "marketing-demo"))
  img = mkpath(joinpath(sub, "poster"))
  write(joinpath(vid, ".ladder"), "Ladder shows this folder as a kind of its own: Video.\n\n```julia\nLadder.VideoDirectory\n```\n")
  write(joinpath(img, ".ladder"), "Ladder shows this folder as a kind of its own: Image.\n\n```julia\nLadder.ImageDirectory\n```\n")
  custom = mkpath(joinpath(sub, "vault"))
  write(joinpath(custom, ".ladder"), """
    ```julia
    Ladder.@def struct VaultDirectory <: Ladder.AbstractDirectory end
    Ladder.entry_icon(::VaultDirectory) = "lock"
    Ladder.entry_name(::VaultDirectory) = "My Vault"
    VaultDirectory
    ```
    """)
  pkg = mkpath(joinpath(sub, "Thing.app"))

  hover!()
  click(middle(arrow(plain)))
  @test row_icons(rect(row(list(), "Sub"))) == ["folder", "chevron-right"]
  @test row_icons(rect(row(list(), "a.md"))) == ["file-earmark-text"]
  # Open `Sub` beside `Plain` — its `.ladder` pages haven't run yet, so they run after the frame and the open list updates
  rest!(list(), "Sub")
  frames()
  inner = list(2)
  @test row_icons(rect(row(inner, "marketing-demo"))) == ["film", "chevron-right"]
  @test row_icons(rect(row(inner, "poster"))) == ["image", "chevron-right"]
  @test row_icons(rect(row(inner, "vault"))) == ["lock", "chevron-right"]
  @test row_texts(rect(row(inner, "vault"))) == ["My Vault"]
  # A macOS bundle (`.app`) is not treated as an expandable folder and gets a file icon, not a folder icon
  @test !("Thing.app" in inner.folders)
  @test row_icons(rect(row(inner, "Thing.app"))) == ["file-earmark"]
  key(Keys.escape)

  # Reopening directly on `sub` shows the icons and filters by display name
  K.open!(e, c); frames()
  hover!()
  click(middle(arrow(sub)))
  l = list()
  @test row_icons(rect(row(l, "marketing-demo"))) == ["film", "chevron-right"]
  @test row_icons(rect(row(l, "poster"))) == ["image", "chevron-right"]
  @test row_icons(rect(row(l, "vault"))) == ["lock", "chevron-right"]
  @test row_texts(rect(row(l, "vault"))) == ["My Vault"]
  typed("my vault")
  @test list().names == ["vault"]
  key(Keys.escape)
  K.open!(e, a); frames()
end

@testset "a folder with an entry that stat can't read doesn't crash the breadcrumb dropdown" begin
  locked = mkpath(joinpath(plain, "locked"))
  made(joinpath(locked, "secret.md"))
  chmod(locked, 0o444)
  try
    K.open_folder!(e, locked); frames()
    hover!()
    click(middle(arrow(locked)))
    @test length(lists()) == 1 && list().dir == locked && isempty(list().names)
    key(Keys.escape)
    @test K.listing(locked) == String[]
  finally
    chmod(locked, 0o755)
    rm(locked, recursive=true)
    K.open!(e, a); frames()
  end
end

@testset "⌘-click on the breadcrumb opens a new tab at the location clicked" begin
  # Start with only `a` open as a tab
  for p in copy(K.tab_paths(e))
    p == a || K.close_tab!(e, p)
  end
  K.open!(e, a); frames()
  @test K.tab_paths(e) == [a]

  # ⌘-click on a plain folder crumb opens it in a new tab, keeping `a` open
  hover!()
  click(middle(crumb(plain)), Keys.cmd)
  @test e.buf.path == plain && e.folder == plain
  @test K.tab_paths(e) == [a, plain]

  # ⌘-click on a folder with its own page opens it in a new tab too, keeping previous tabs open
  hover!()
  click(middle(crumb(top)), Keys.cmd)
  @test e.buf.path == top && e.folder == top
  @test e.nodes[(:filelist, top)] isa K.MacPages.FileList
  @test K.tab_paths(e) == [a, plain, top]

  # ⌘-click on the current (last) crumb doesn't toggle pinning
  was_pinned = K.trail_pinned(e)
  hover!()
  click(middle(crumb(top)), Keys.cmd)
  @test K.trail_pinned(e) == was_pinned && K.tab_paths(e) == [a, plain, top]

  # ⌘-click on an entry in the breadcrumb's folder dropdown opens it in a new tab
  K.choose_tab!(e, a); frames()
  hover!()
  click(middle(arrow(plain)))
  click(middle(row(list(), "b.md")), Keys.cmd)
  @test e.buf.path == b && isempty(lists())
  @test K.tab_paths(e) == [a, plain, top, b]

  # ⌘Return in the breadcrumb's folder dropdown opens the picked entry in a new tab
  hover!()
  click(middle(arrow(plain)))
  key(Keys.up)
  key(Keys.up)
  @test list().names[list().pick] == "Sub"
  key(Keys.enter, Keys.cmd)
  @test e.buf.path == sub && isempty(lists())
  @test K.tab_paths(e) == [a, plain, top, b, sub]

  # Works when the breadcrumb is pinned too, and keeps the breadcrumb pinned
  K.pin_trail!(e); frames()
  K.close_tab!(e, plain); K.choose_tab!(e, a); frames()
  @test K.trail_pinned(e) && !(plain in K.tab_paths(e))
  click(middle(crumb(plain)), Keys.cmd)
  @test e.buf.path == plain && plain in K.tab_paths(e) && a in K.tab_paths(e)
  @test K.trail_pinned(e)
  K.pin_trail!(e); frames()
  K.open!(e, a); frames()
end

@testset "the titlebar shows a subtle loading spinner while the page loads" begin
  flat_nodes(r, out=Any[]) = (push!(out, r); try foreach(c -> flat_nodes(c, out), r.children) catch end; out)
  has_spinner(r) = any(x -> hasproperty(x, :from) && hasproperty(x.from, :from) && x.from.from isa K.Spinner, flat_nodes(r))
  name_left(r) = first(x.left for x in flat_nodes(r) if x isa K.ConcreteText && String(x.from.content) == "a.md")

  busy = Ref(false)
  hook(ed) = ed === e && busy[]
  old_delay, old_stays = K.TITLE_RING_DELAY[], K.TITLE_RING_STAYS[]
  push!(K.TITLE_LOADING_HOOKS, hook)
  try
    K.TITLE_RING_DELAY[] = 0.06
    K.TITLE_RING_STAYS[] = 0.08
    K.open!(e, a); at((550, 400)); frames()
    @test !K.title_loading(e) && !K.title_ring_showing(e) && !K.title_ring_active(e)
    @test !has_spinner(rect(e.nodes[:title]))
    idle_x = K.num(name_left(rect(e.nodes[:title])))

    # Brief load shorter than TITLE_RING_DELAY never flashes the spinner
    busy[] = true
    frames()
    @test K.title_loading(e) && !K.title_ring_showing(e) && !has_spinner(rect(e.nodes[:title]))
    busy[] = false
    frames()
    @test !K.title_loading(e) && !K.title_ring_showing(e) && !K.title_ring_active(e)

    # Sustained load shows the spinner after TITLE_RING_DELAY without shifting the centered filename
    busy[] = true
    frames()
    sleep(0.08); frames()
    @test K.title_ring_showing(e)
    tr = rect(e.nodes[:title])
    @test has_spinner(tr)
    sr = rect(e.nodes[:title_ring])
    @test sr !== nothing && K.num(sr.left) > K.num(name_left(tr))
    @test abs(K.num(name_left(tr)) - idle_x) <= 2

    # Pinned path shows the spinner at the end of the path and stays centered
    K.pin_trail!(e); frames()
    @test K.trail_pinned(e) && showing()
    pb_loading = path_box()
    @test has_spinner(pb_loading)
    pr = rect(trail().ring)
    @test pr !== nothing && K.num(pr.left) > K.num(rect(crumb(a)).left + rect(crumb(a)).width)
    @test K.num(pr.left + pr.width) <= K.num(pb_loading.left + pb_loading.width)
    @test off_middle() <= 2

    # Hysteresis keeps the spinner visible for TITLE_RING_STAYS after loading finishes, then clears it
    busy[] = false
    frames()
    @test K.title_ring_showing(e) && has_spinner(path_box())
    sleep(0.10); frames()
    @test !K.title_ring_showing(e) && !K.title_ring_active(e)
    pb_idle = path_box()
    @test !has_spinner(pb_idle)
    @test K.num(pb_loading.width - pb_idle.width) >= K.num(K.TT_RING)

    # Switching to another page resets spinner state immediately
    busy[] = true
    frames(); sleep(0.08); frames()
    @test K.title_ring_showing(e)
    busy[] = false
    K.open!(e, b); frames()
    @test !K.title_ring_showing(e) && !has_spinner(path_box())

    # Block-level loading (`ViewBlock`) and remote page fetches trigger `title_loading`
    K.open!(e, a); frames()
    vb = K.ViewBlock(n=99, target=b)
    vb.parts[:view_deferred] = true
    reg = get!(() -> Any[], e.nodes, :block_registry)
    push!(reg, ("view", a, vb))
    @test K.blocks_loading(e) && K.title_loading(e)
    delete!(vb.parts, :view_deferred)
    @test !K.blocks_loading(e) && !K.title_loading(e)
    pop!(reg)

    # Clean up pinned state
    K.pin_trail!(e); at((550, 400)); frames()
    @test !K.trail_pinned(e) && !showing()
  finally
    busy[] = false
    filter!(f -> f !== hook, K.TITLE_LOADING_HOOKS)
    K.TITLE_RING_DELAY[] = old_delay
    K.TITLE_RING_STAYS[] = old_stays
    K.reset_title_ring!(e)
    K.open!(e, a); frames()
  end
end

K.HOME[] = ""
