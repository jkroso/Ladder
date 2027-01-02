# Tests for the sidebar's list of files, which the tab of the file that shows
# holds, and the dot beside its button. The list has no headings: the outline
# at the right of the page has them, and test/outline_test.jl tests it. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/sidebar_test.jl`. They open files and
# click in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive

const dir = mktempdir()
# The settings that these tests keep go to a file of their own, not to the one that Ladder uses
K.SETTINGS_FILE[] = joinpath(dir, "settings")

for name in ("a.md", "b.md", "c.md")
  write(joinpath(dir, name), "# $name\n\nSome words.\n\n## Part of $name\n\nMore words.\n")
end
write(joinpath(dir, "tool.jl"), "f(x) = x + 1\n")

const e = K.build_editor(joinpath(dir, "a.md"))
const w = Window(e, size=(900px, 700px))
const (; frames, click, key, at) = drive(w, moved=2)
"Wait while the tab's list of files slides open or shut"
slid() = (sleep(K.SLIDE_TIME); frames())
frames()

"Show the sidebar, or hide it, and draw the window until the sidebar has finished its slide"
sidebar!() = begin
  K.toggle_panel!(e)
  to = e.panel ? 1 : 0
  while K.opened(e) != to
    frame(w)
  end
  frames()
end
"The item of the file `name` in the sidebar"
file(name) = only(item for item in K.file_tree(e).children if basename(item.firstchild.path) == name)
"The names that the sidebar lists, from the top"
listed() = [basename(item.firstchild.path) for item in K.items(K.file_tree(e))]
flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
"The parts of the window that were drawn, last frame"
drawn() = flat(rect(e))
"The part of the window called `name` that was drawn, or nothing"
named(name) = (found = [r for r in drawn() if hasproperty(r.from, :name) && r.from.name == name]; isempty(found) ? nothing : only(found))
"True when the rows of the list of files were drawn, last frame"
listing() = any(r -> hasproperty(r.from, :from) && r.from.from isa K.Tree.TreeItem && r.from.from.parent === K.file_tree(e), drawn())
"The name of the folder in the tab of the file that shows, which opens the folder's files"
folder_name() = only(item.firstchild.files for item in K.tab_tree(e).children if item.firstchild.path == e.buf.path)
"A place near the start of the folder's name: the folder of the test has a long name, and the tab shows only its start"
name_at() = (r = rect(folder_name()); (r.left + 10px, r.top + r.height / 2))
"The row of the tab of `name`"
tab(name) = rect(only(item for item in K.tab_tree(e).children if basename(item.firstchild.path) == name))
"A place in the middle of the row of the tab of the file that shows"
row_at() = (r = tab(basename(e.buf.path)); (r.left + r.width / 2, r.top + r.height / 2))
"The name in the row of the tab of the file that shows, as the last frame drew it"
shown_name() = only(r for r in flat(tab(basename(e.buf.path))) if hasproperty(r.from, :name) && r.from.name == "Tab name")
"The middle of the tab's row, under the room over its words and over the room under them, where a name with no line under it is"
words_middle(row) = K.num(row.top + K.TAB_OVER + (row.height - K.TAB_OVER - K.TAB_UNDER) / 2)

@testset "the tab of the file that shows holds the folder's files, closed at first" begin
  sidebar!()
  @test K.tab_holds_files(e) && !K.state_of(e, K.TabsState).files
  @test !listing() && named("Folder") === nothing && named("Tab files") === nothing
  # The tab names the file's folder under the file's name
  mark = folder_name()
  c, row = rect(mark), tab("a.md")
  @test mark.words == K.tab_place(joinpath(dir, "a.md"))
  @test K.num(c.top) >= K.num(row.top + row.height / 2) - 2 && K.num(c.top + c.height) <= K.num(row.top + row.height)
  @test K.num(row.left) < K.num(c.left) < K.num(row.left) + 60
  @test K.tip(mark) == "Show the folder's files"
  # A click on it opens them in the tab, under the tab's row: the folder's path, then its files
  before = tab("a.md")
  click(name_at()); slid()
  card = named("Tab files")
  @test K.state_of(e, K.TabsState).files && listing() && card !== nothing
  path, list, row = named("Folder"), rect(K.file_tree(e)), tab("a.md")
  # The tab's row stays where it was, and the card is a part of the page with its edge at the row's edge, so the tab
  # has no more room round it than it had
  @test (row.left, row.top, row.width, row.height) == (before.left, before.top, before.width, before.height)
  @test (card.left, card.top, card.width) == (row.left, row.top, row.width)
  # The folder's files have a little room under them
  @test K.num(card.top + card.height - list.top - list.height) ≈ 4
  @test K.num(row.top) >= K.num(card.top) && K.num(row.top + row.height) <= K.num(path.top) < K.num(list.top)
  @test K.num(list.top + list.height) <= K.num(card.top + card.height) && K.num(list.left) >= K.num(card.left)
  @test K.tip(mark) == "Hide the folder's files"
  # The path over the files says where the file is, so the tab doesn't say it too, and its name is in the middle
  name = named("Tab name")
  @test rect(mark) === nothing && abs(K.num(name.top + name.height / 2) - words_middle(row)) <= 1
  # A click on the folder at the end of the path closes them too, and the page stays
  last = only(n for n in values(e.nodes) if n isa K.TrailName && n.last && rect(n) !== nothing)
  @test last.path == dir
  click(last); slid()
  @test !K.state_of(e, K.TabsState).files && !listing() && basename(e.buf.path) == "a.md" && named("Tab files") === nothing
  click(name_at()); slid()
  @test K.state_of(e, K.TabsState).files && listing()
end

@testset "the sidebar lists the folder's files, with no headings under them" begin
  @test ["a.md", "b.md", "c.md", "tool.jl"] ⊆ listed()
  @test all(item -> item.firstchild isa K.FileLabel && !(item isa K.Tree.ItemGroup), K.file_tree(e).children)
  # The tree marks the file that shows
  @test K.file_tree(e).focused === file("a.md")
end

"The names of the files of the tabs, from the top"
tabbed() = basename.(K.tab_paths(e))

@testset "a click on a file's name in the sidebar shows it in the same tab" begin
  @test tabbed() == ["a.md"]
  click(file("b.md").firstchild)
  @test basename(e.buf.path) == "b.md" && K.file_tree(e).focused === file("b.md")
  # b.md took the place of a.md in its tab, and the tab still holds the files, open
  @test tabbed() == ["b.md"] && listing() && K.num(tab("b.md").top) >= K.num(named("Tab files").top)
  # A link opens its file in a new tab, and the folder's files slide to it
  K.follow!(e, "c.md"); frames(); slid()
  @test basename(e.buf.path) == "c.md" && K.file_tree(e).focused === file("c.md") && tabbed() == ["b.md", "c.md"]
  # A file that has a tab already shows in its own tab
  click(file("b.md").firstchild)
  @test basename(e.buf.path) == "b.md" && tabbed() == ["b.md", "c.md"]
  K.choose_tab!(e, joinpath(dir, "c.md")); frames(); slid()
  # In another tab, a click shows its file in that tab
  click(file("a.md").firstchild)
  @test tabbed() == ["b.md", "a.md"]
  # The arrow that goes back shows c.md in the same tab again, and the one that goes forward shows a.md
  @test K.go_back!(e) && basename(e.buf.path) == "c.md" && tabbed() == ["b.md", "c.md"]
  frames()
  @test K.go_forward!(e) && basename(e.buf.path) == "a.md" && tabbed() == ["b.md", "a.md"]
  frames()
  K.go_back!(e); frames()
  @test basename(e.buf.path) == "c.md"
end

@testset "a click on the tab closes the files again, and ⌘⇧\\ opens them with the keyboard in the list" begin
  # While they're open, the path over them names the folder, and the tab doesn't
  @test rect(folder_name()) === nothing
  click(row_at()); slid()
  @test !K.state_of(e, K.TabsState).files && !listing()
  # The mouse over the folder's name is over its own tab, though the name was in another tab before
  at(name_at()); frames()
  item(name) = only(i for i in K.tab_tree(e).children if basename(i.firstchild.path) == name)
  @test K.Tree.hovered(item("c.md")) && !K.Tree.hovered(item("b.md"))
  key(Keys.backslash, Keys.cmd, Keys.shft); slid()
  @test K.state_of(e, K.TabsState).files && listing() && w.focus === K.file_tree(e)
  # ↓ moves down the list, and keeps the row in sight
  key(Keys.down)
  @test K.file_tree(e).focused !== file("c.md")
  # Closed, the files give the page the keyboard back
  click(row_at()); slid()
  @test !listing() && w.focus !== K.file_tree(e)
  click(name_at()); slid()
  @test listing()
end

@testset "as the files open, the folder's name under the tab's name moves down and becomes the path over them" begin
  s = K.state_of(e, K.TabsState)
  path, name_open = named("Folder"), shown_name()
  click(row_at()); slid()
  line, name_shut, row = rect(folder_name()), shown_name(), tab(basename(e.buf.path))
  words = folder_name().words
  # Held halfway through the slide open
  K.toggle_tab_files!(e)
  for _ in 1:3
    s.files_from, s.files_at = 0.0, time() - K.SLIDE_TIME / 2
    frames(1)
  end
  # A copy of the folder's name is on its way down to where the path is, and the tab's own one doesn't show
  copies = [r for r in drawn() if r.from isa Text && r.from.content == words]
  @test count(r -> K.num(line.top) + 8 < K.num(r.top) < K.num(path.top), copies) == 1
  @test only(r for r in drawn() if r.from isa Container && r.from.name == "Folder").from.opacity == 0
  # The name is on its way to the middle of the tab
  name = shown_name()
  @test K.num(name_shut.top) + 2 < K.num(name.top) < K.num(name_open.top) - 2
  slid(); frames()
  name = shown_name()
  @test listing() && rect(folder_name()) === nothing && abs(K.num(name.top + name.height / 2) - words_middle(row)) <= 1
end

"The name of the folder at `path` in the path over the list, while it was drawn"
trail(path) = only(n for n in values(e.nodes) if n isa K.TrailName && n.path == path && rect(n) !== nothing)

@testset "a folder that the sidebar shows again lists its files" begin
  inner = mkpath(joinpath(dir, "inner"))
  write(joinpath(inner, "d.md"), "# d\n")
  K.list_files!(e); frames()
  # A click on a folder in the list lists its files, in the tab, and the page stays as it was
  click(file("inner").firstchild)
  @test listed() == ["d.md"] && basename(e.buf.path) == "c.md" && tabbed() == ["b.md", "c.md"] && listing()
  # A click on the folder over it, in the path, shows that folder's page in the same tab
  click(trail(dir))
  @test e.buf.path == dir && tabbed() == ["b.md", basename(dir)] && K.tab_holds_files(e) && named("Tab files") !== nothing
  # A folder's page that shows in another way also gets a tab, so the active tab and its breadcrumb match the page
  K.show_folder!(e, inner); frames()
  @test e.buf.path == inner && tabbed() == ["b.md", basename(dir), "inner"]
  @test K.tab_holds_files(e) && K.tab_tree(e).focused.firstchild.path == inner && named("Tab files") !== nothing
  @test trail(inner).name == "inner"
  # ⌘-click on a folder in the sidebar's breadcrumb opens it in a new tab without replacing the current tab
  K.close_tab!(e, dir); frames()
  @test tabbed() == ["b.md", "inner"]
  sleep(0.6)   # so that it isn't the second press of a double click
  click(trail(dir), Keys.cmd)
  @test e.buf.path == dir && tabbed() == ["b.md", "inner", basename(dir)]
  K.go_folder!(e, dir); frames()
  @test ["a.md", "b.md", "c.md", "inner", "tool.jl"] ⊆ listed()
end

@testset "a web page tab stays in sync with local folders and shows its own breadcrumb" begin
  was_browser, was_getter = K.BROWSER_FOLDER[], K.PAGE_GETTER[]
  browser = mktempdir(dir)
  K.BROWSER_FOLDER[] = browser
  site = mkpath(joinpath(browser, "uiarc.dev", "docs"))
  root_page = joinpath(browser, "uiarc.dev", "index.html")
  docs_page = joinpath(site, "guide.md")
  write(root_page, "<html><body><h1>UI Arc</h1></body></html>\n")
  write(docs_page, "# Guide\n\nSome words.\n")
  K.mark_copy!(root_page, "https://uiarc.dev/")
  K.mark_copy!(docs_page, "https://uiarc.dev/docs/guide.md")
  K.PAGE_GETTER[] = (url; kw...) -> (200, "text/html", "<html><body><h1>UI Arc</h1></body></html>", url)
  try
    local_dir = mkpath(joinpath(dir, "settings"))
    write(joinpath(local_dir, "settings.md"), "# Settings\n")
    # Open the website tab, then open a local folder: the active tab must match the local folder
    K.open!(e, docs_page); frames(); slid()   # the folder's files slide to the new tab
    @test e.buf.path == docs_page && K.tab_tree(e).focused.firstchild.path == docs_page
    @test e.folder == site
    # The breadcrumb inside the web page tab reflects the website location, not the old local folder
    crumbs = sort([n for n in values(e.nodes) if n isa K.TrailName && rect(n) !== nothing], by=n -> K.num(rect(n).left))
    @test [(c.name, c.path) for c in crumbs] == [("uiarc.dev", "https://uiarc.dev/"), ("docs", "https://uiarc.dev/docs/")]
    # Clicking the site crumb navigates in the same tab to the site root
    click(first(crumbs))
    @test e.buf.path == root_page && K.tab_tree(e).focused.firstchild.path == root_page && e.folder == joinpath(browser, "uiarc.dev")
    crumbs = sort([n for n in values(e.nodes) if n isa K.TrailName && rect(n) !== nothing], by=n -> K.num(rect(n).left))
    @test [(c.name, c.path) for c in crumbs] == [("uiarc.dev", "https://uiarc.dev/")]
    # Opening a local folder makes that folder the active tab, with its own breadcrumb inside the tab
    K.open_folder!(e, local_dir); frames(); slid()
    @test e.buf.path == local_dir && K.tab_tree(e).focused.firstchild.path == local_dir && K.tab_holds_files(e)
    @test trail(local_dir).name == "settings"
    # Switching back to the web tab restores its breadcrumb
    K.choose_tab!(e, root_page); frames(); slid()
    @test e.buf.path == root_page && e.folder == joinpath(browser, "uiarc.dev")
    crumbs = sort([n for n in values(e.nodes) if n isa K.TrailName && rect(n) !== nothing], by=n -> K.num(rect(n).left))
    @test [(c.name, c.path) for c in crumbs] == [("uiarc.dev", "https://uiarc.dev/")]
  finally
    K.BROWSER_FOLDER[], K.PAGE_GETTER[] = was_browser, was_getter
  end
end

@testset "the dot beside the sidebar's button has room of its own, so the button keeps its size" begin
  e.panel && sidebar!()
  # The agents of this test are in a folder of its own. With none there, the button has no dot.
  K.Agent.place[] = mktempdir()
  K.forget_waiters!(e); frames()
  button = e.nodes[:panel]
  plain = rect(button)
  @test isempty(K.elsewhere(e)) && K.num(plain.width) == 30
  # This process stands in for an agent that waits for a page that isn't showing
  write(joinpath(dir, "waiting.md"), "# A page that an agent waits for\n")
  write(joinpath(K.Agent.folder(), "$(getpid()).wait"), realpath(joinpath(dir, "waiting.md")) * "\nClaude\n")
  K.forget_waiters!(e); frames()
  @test length(K.elsewhere(e)) == 1
  # The button is whole, and so is the dot: 30px, 4px between them, and 7px
  r = rect(button)
  @test K.num(r.width) == 41 && K.num(r.left) == K.num(plain.left)
  # The dot is a node of its own. Its tooltip says which agent waits, for which page, and in which project.
  # The button's own tooltip is about the sidebar only.
  dot = e.nodes[:wait_dot]
  @test K.tip(dot) == "Claude, in $(basename(dir)), waits for your reply on waiting.md  ·  Click to show it"
  @test K.tip(button) == "Show sidebar" * K.hint(e, :sidebar)
  # The mouse over the dot shows its tooltip, and the button doesn't light up under it
  move(p) = (w.mouse = typeof(w.mouse)(p...); onmouse(w, MouseMove(Vec2{px}(p...), w)); frames())
  d = rect(dot)
  move((d.left + d.width / 2, d.top + d.height / 2))
  @test K.ishovered(dot) && any(p -> p.key == :tooltip, popups(w))
  @test K.num(d.left) == K.num(r.left) + 30 && K.num(d.width) == 11 && K.num(d.height) == 28
  # A click on the dot shows the page that the agent waits for. The sidebar stays closed, and the dot goes.
  click(dot)
  @test e.buf.path == realpath(joinpath(dir, "waiting.md")) && !e.panel
  @test K.num(rect(button).width) == 30
  # Another page brings the dot back
  K.open!(e, joinpath(dir, "a.md")); frames()
  @test K.num(rect(button).width) == 41
  # The dot goes when the agent stops waiting
  rm(joinpath(K.Agent.folder(), "$(getpid()).wait"))
  K.forget_waiters!(e); frames()
  @test K.num(rect(button).width) == 30
  K.Agent.place[] = ""
end

@testset "a large folder draws only the visible rows and keeps every keyboard target" begin
  large = mkpath(joinpath(dir, "many"))
  paths = [touch(joinpath(large, "note-$(lpad(i, 3, '0')).md")) for i in 1:250]
  ed = K.build_editor(first(paths))
  win = Window(ed, size=(1000px, 700px))
  d = drive(win)
  try
    d.frames()
    K.focus_panel!(ed)
    sleep(K.SLIDE_TIME)
    d.frames()
    tree = K.file_tree(ed)
    rows = K.items(tree)
    @test length(rows) == length(paths)
    @test rect(first(rows)) !== nothing && rect(last(rows)) === nothing
    @test K.num(rect(tree).height) ≈ length(rows) * K.num(K.Tree.ROW_HEIGHT)
    current, nearby = rows[1].firstchild, rows[4].firstchild
    previous = version(nearby)
    @test previous > 0
    d.key(Keys.down)
    @test version(nearby) == previous
    saved = version(current)
    K.edit!(ed.buf, (1, 0), (1, 0), "edit")
    d.frames()
    @test version(current) != saved && version(nearby) == previous
    K.undo!(ed.buf)
    d.frames()
    K.rename!(ed, paths[120])
    d.frames()
    @test win.focus === K.renamer(ed) && rect(K.renamer(ed)) !== nothing
    @test 0 < K.num(rect(rows[120]).top) < 700
    d.key(Keys.escape)
    tree.focused = rows[end-1]
    d.key(Keys.down)
    @test tree.focused === last(rows)
    @test rect(first(rows)) === nothing && rect(last(rows)) !== nothing
    @test K.num(rect(last(rows)).top) < 700
    d.key(Keys.up)
    @test tree.focused === rows[end-1]
    d.key(Keys.enter)
    @test ed.buf.path == paths[end-1]
    # A changed listing keeps the existing items linked in the new order.
    new = touch(joinpath(large, "first.md"))
    K.list_files!(ed)
    K.focus_panel!(ed)
    d.frames()
    @test first(K.items(tree)).firstchild.path == new
    @test rows[1].prevsibling === tree.firstchild && tree.firstchild.nextsibling === rows[1]
  finally
    close(win)
  end
end
