# Tests for a folder with a git repository in it: the marks in the sidebar, the
# line over the sidebar's list, and the repository's page. See "a folder with a
# git repository in it" in main.jl, and git.jl. Run them with
# `julia -O0 --project=. test/git_folder_test.jl`. They make a repository in a
# temporary folder with the Mac's own git, and click in a window that isn't on
# the screen. With `LADDER_SHOTS` set to a folder, they save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

const G = K.Git

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const hold = joinpath(dir, "code")
const repo = joinpath(hold, "work")
mkpath(joinpath(repo, "src", "deep"))
mkpath(joinpath(hold, "plain"))
git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                   merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
git("init", "-b", "main")
write(joinpath(repo, "Readme.md"), "# Work\n\nWhat this is.\n")
write(joinpath(repo, "notes.md"), "# Notes\n")
write(joinpath(repo, "src", "a.jl"), "a = 1\n")
write(joinpath(repo, "src", "deep", "b.jl"), "b = 2\n")
git("add", "-A")
# A first line this long has to wrap in git's panel
git("commit", "-m", "The first commit, with a first line that is long enough to need a second line in git's panel")
write(joinpath(repo, "notes.md"), "# Notes\n\nMore.\n")
write(joinpath(repo, "src", "deep", "b.jl"), "b = 3\n")
write(joinpath(repo, "new.md"), "# New\n")

const e = K.build_editor(joinpath(repo, "Readme.md"))
K.state_of(e, K.TabsState).files = true   # the tab of the file that shows holds the folder's files, open: see test/sidebar_test.jl
e.panel = true   # the sidebar is open, with no slide
const w = Window(e, size=(1100px, 760px))
const (; frames, at, click, shot) = drive(w, frames=3, pressed=1, latest=true)
"Draw until git has answered, and then what it said is on the screen"
settle() = (frames(2); G.wait!(); frames(2))
"Ask git again now, as the window does after some seconds"
again() = (G.forget!(); settle())
settle()

"The name in the trail at the top of the sidebar of the folder at `path`"
trail_name(path) = only(n for n in values(e.nodes) if n isa K.TrailName && n.path == path && rect(n) !== nothing)
"The words of every Text in the geometry `g`"
texts(g) = g isa K.Text ? [String(g.content)] : reduce(vcat, map(texts, try collect(g.children) catch; Any[] end), init=String[])
"What a mark draws: a mark of git's says what it means in a tooltip, around what it draws, and a branch draws its name"
look(m) = m isa K.GitBranch ? K.describe(m) : hasproperty(m, :look) ? m.look : m
"The words of what follows the name of the folder or the file at `path` in the sidebar"
marks(path) = [look(m).children[1] isa K.Text ? look(m).children[1].content : "dot" for m in K.entry_marks(e, K.object(e, path))]
"The words of the tooltip that shows, or nothing"
tip() = (ts = [p for p in popups(w) if p.key == :tooltip]; isempty(ts) ? nothing : first(only(ts).content.content.children).content)
flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
"Where the mark of git's that says `words` in its tooltip was drawn, last frame"
mark_at(words) = only(r for r in flat(rect(e)) if hasproperty(r, :from) && hasproperty(r.from, :from) && hasproperty(r.from.from, :tip) &&
                                                   hasproperty(r.from.from, :look) && r.from.from.tip == words)

@testset "a folder with a .git in it is a folder that git keeps, and so is each folder in it" begin
  @test K.directory(e) isa K.GitDirectory
  @test K.object(e, joinpath(repo, "src")) isa K.GitDirectory
  @test K.FS.get(K.FSPath(joinpath(repo, "src", "deep"))) isa K.GitDirectory
  @test K.FS.get(K.FSPath(joinpath(hold, "plain"))) isa K.FS.Directory
  @test K.FS.get(K.FSPath(hold)) isa K.FS.Directory
end

@testset "a changed file has a letter in the sidebar, and a folder with one has a dot" begin
  @test marks(joinpath(repo, "notes.md")) == ["M"]
  @test marks(joinpath(repo, "new.md")) == ["U"]
  @test marks(joinpath(repo, "Readme.md")) == []
  @test marks(joinpath(repo, "src")) == ["dot"]
  shot("git-sidebar")
  # The mouse over a letter shows what it means in a tooltip, and so does the mouse over a dot
  @test tip() === nothing
  at(middle(mark_at("New: git doesn't keep it yet")))
  @test tip() == "New: git doesn't keep it yet"
  shot("git-sidebar-tip")
  at(middle(mark_at("Files in it have changes since the last commit")))
  @test tip() == "Files in it have changes since the last commit"
  at((550, 700))
  @test tip() === nothing
end

@testset "the sidebar has no line of git's over its list, and a saved file gets its letter" begin
  # Git's panel beside the repository's page says what that line said
  @test K.folder_view(e, K.directory(e)).bar === nothing
  @test !haskey(e.nodes, :git_bar)
  @test length(G.state(repo).changes) == 3
  # A file that's saved gets its letter when git is asked again
  write(joinpath(repo, "Readme.md"), "# Work\n\nWhat this is now.\n")
  again()
  @test marks(joinpath(repo, "Readme.md")) == ["M"]
  @test length(G.state(repo).changes) == 4
end

@testset "the repository's page, and the git button shows git's panel at the right" begin
  # The repository's name is the last of the trail at the top of the sidebar, and a click on it closes the list of files
  was = e.buf.path
  t = trail_name(repo)
  @test t.last && K.goes(t)
  click(middle(t))
  @test !K.state_of(e, K.TabsState).files && e.buf.path == was
  K.state_of(e, K.TabsState).files = true
  K.open_folder!(e, repo); settle()
  @test e.buf.path == repo
  @test e.folder == repo
  v = e.nodes[(:repo, repo)]
  @test v isa K.RepoView
  @test rect(v) !== nothing
  # Git's panel doesn't open by itself. The git button at the right end of the top bar opens it.
  frames()
  @test !K.right_on(e) && K.right_opened(e) == 0 && K.right_panel(e) == ()
  b = only(K.right_part(e))
  @test b.icon == "git" && K.tip(b) == (Sys.isapple() ? "Show git's panel  Right ⌘\\" : "Show git's panel  Right Ctrl+\\") && rect(b) !== nothing
  click(middle(b))
  sleep(K.SLIDE_TIME)
  frames()
  @test K.right_on(e) && K.right_opened(e) == 1 && isempty(K.right_part(e))
  @test v.scroll.scrollbar_inset == e.scroll.scrollbar_inset == 0px   # its scrollbar is at the page's right edge, as the editor's is
  # The page has the folder's table, with a row for each folder and file of the top folder that the sidebar lists
  tb = e.nodes[(:folder_table, repo)]
  @test tb isa K.FolderTable && rect(tb) !== nothing
  @test sort!([basename(it.path) for it in tb.items]) == ["Readme.md", "new.md", "notes.md", "src"]
  # The line under its name says how big the repository is, with its .git folder, which the table leaves out.
  # git writes in .git while it's asked things, so the bytes are read until they're the same.
  bytes_in(path) = sum((lstat(joinpath(r, f)).size for (r, _, fs) in walkdir(path) for f in fs), init=0)
  sized() = (tb.read = 0.0; frames(1); tb.bytes == bytes_in(repo))
  t0 = time(); while !sized() && time() - t0 < 10; sleep(0.05) end
  @test sized() && tb.bytes > bytes_in(joinpath(repo, ".git"))
  @test K.holds_words(tb) == "1 folder  ·  3 files  ·  " * K.Zips.size_words(tb.bytes)
  @test sort!([k[2] for k in keys(tb.rows) if k[1] == :item]) == sort!(joinpath.(repo, ["Readme.md", "new.md", "notes.md", "src"]))
  # Each row has git's mark, as the sidebar has
  line(name) = tb.rows[(:item, joinpath(repo, name))]
  words(r) = reduce(vcat, map(texts, collect(r.parts)), init=String[])
  @test "M" in words(line("notes.md"))
  @test "U" in words(line("new.md"))
  # git's panel is at the right of the window, beside the page and not over it, and has what git says
  p = e.nodes[(:git_panel, repo)]
  @test p isa K.GitPanel
  r, q = rect(v), rect(p)
  @test q !== nothing
  @test K.num(q.left) >= K.num(r.left) + K.num(r.width) - 1
  # The page is as wide as the room that the sidebar and the panel leave it
  @test K.page_span(e)[2] == 1100px - K.side_w(e) - K.right_w(e)
  # The panel is a card, 5px from the window's edge, with a line round it
  @test K.num(q.left) + K.num(q.width) ≈ 1100 - 5 - 1 atol=1
  @test sort!([k[2] for k in keys(p.rows) if k[1] == :change]) == ["Readme.md", "new.md", "notes.md", "src/deep/b.jl"]
  # The long first line of the commit wraps, so it doesn't push the lines of the panel past its edge
  @test all(x -> K.num(rect(x).left) + K.num(rect(x).width) <= K.num(q.left) + K.num(q.width) + 0.5, values(p.rows))
  @test K.follow_words(G.state(repo)) == "Follows no other branch"
  # Each change has a tick box, which puts it in the next commit
  @test all(rel -> rect(e.nodes[(:file_tick, repo, rel)]) !== nothing, ["Readme.md", "new.md", "notes.md", "src/deep/b.jl"])
  # The file's name in the top bar is in the middle of the space between the sidebar and the panel
  t = rect(e.nodes[:title])
  @test K.num(t.left) + K.num(t.width) / 2 ≈ (K.num(K.side_w(e)) + K.num(q.left)) / 2 atol=40
  shot("git-page")
end

@testset "a click on a row of the repository's page shows its file, or opens its folder" begin
  tb = e.nodes[(:folder_table, repo)]
  # The rows are in the order of their times, so a row moves when its folder's time is known. Wait for every time.
  t0 = time()
  while !(tb.read = 0.0; frames(1); all(it -> it.known && it.sized, tb.items)) && time() - t0 < 10
    sleep(0.05)
  end
  @test all(it -> it.known && it.sized, tb.items)
  frames()
  click(middle(tb.rows[(:item, joinpath(repo, "notes.md"))]))
  @test e.buf.path == joinpath(repo, "notes.md")
  # git's panel and its button are only beside the page of the repository. A page of Markdown has its outline there.
  @test K.right_view(e) isa K.OutlinePane
  K.go_back!(e)
  frames()
  @test e.buf.path == repo
  # The panel shows again, and it has the button that hides it, so the bar has none
  @test K.right_view(e) !== nothing && K.right_part(e) == ()
  # A folder opens in the page, as its own table, and the sidebar lists it
  click(middle(tb.rows[(:item, joinpath(repo, "src"))]))
  src = joinpath(repo, "src")
  @test e.folder == src && e.buf.path == src
  @test e.nodes[(:folder_page, src)] isa K.FolderPage
  K.open_folder!(e, repo)
  settle()
  @test e.folder == repo && e.buf.path == repo
end

@testset "a folder in the repository has git's panel too, and a commit shows in its page" begin
  src = joinpath(repo, "src")
  K.open_folder!(e, src)
  settle()
  @test e.buf.path == src
  # The panel is the repository's own, with every change in the repository
  p = e.nodes[(:git_panel, repo)]
  @test K.right_view(e) === p
  # The button that hides it is at the right end of the panel's top row, as it is beside the repository's page
  @test K.right_part(e) == ()
  b = e.nodes[:right_panel]
  @test rect(b) !== nothing && K.num(rect(b).left) > 1000
  @test K.tip(b) == (Sys.isapple() ? "Hide git's panel  Right ⌘\\" : "Hide git's panel  Right Ctrl+\\")
  # A writable folder in a repository has no "Read only" lock in the top bar; a read-only one does
  has_lock(node) = (hasproperty(node, :from) && node.from isa K.ReadOnly) || (node isa K.GeometricUI && any(has_lock, node.children))
  @test !has_lock(K.describe(e.nodes[:topbar]))
  chmod(src, 0o555)
  try
    @test has_lock(K.describe(e.nodes[:topbar]))
  finally
    chmod(src, 0o755)
  end
  page, q = rect(e.nodes[(:folder_page, src)]), rect(p)
  @test page !== nothing && q !== nothing
  @test K.num(q.left) >= K.num(page.left) + K.num(page.width) - 1   # beside the page, not over it
  # The panel is a card, 5px from the window's edge, with a line round it
  @test K.num(q.left) + K.num(q.width) ≈ 1100 - 5 - 1 atol=1
  @test sort!([k[2] for k in keys(p.rows) if k[1] == :change]) == ["Readme.md", "new.md", "notes.md", "src/deep/b.jl"]
  shot("git-folder-panel")
  # A folder further down has it too
  deep = joinpath(src, "deep")
  K.open_folder!(e, deep)
  settle()
  @test K.right_view(e) === p
  # A click on a commit shows it in place of the folder's files, and the arrow that goes back shows the files again
  hash = only(G.commits(repo, 30)).hash
  click(middle(e.nodes[(:commit_line, repo, hash)]))
  @test K.shown_commit(e, repo) == hash
  @test rect(e.nodes[(:commit, repo)]) !== nothing
  @test e.buf.path == deep
  shot("git-folder-commit")
  K.go_back!(e)
  frames()
  @test K.shown_commit(e, repo) == ""
  @test e.buf.path == deep
  @test rect(e.nodes[(:folder_page, deep)]) !== nothing
  # A commit shows only on the page where it was clicked: a folder that's opened after it shows its files
  K.open_folder!(e, repo)
  settle()
  click(middle(e.nodes[(:commit_line, repo, hash)]))
  @test K.shown_commit(e, repo) == hash && rect(e.nodes[(:commit, repo)]) !== nothing
  K.open_folder!(e, src)
  settle()
  @test K.shown_commit(e, repo) == ""
  @test rect(e.nodes[(:folder_page, src)]) !== nothing && rect(e.nodes[(:commit, repo)]) === nothing
  # The repository's page still shows it, until a click on it again
  K.open_folder!(e, repo)
  settle()
  @test K.shown_commit(e, repo) == hash
  click(middle(e.nodes[(:commit_line, repo, hash)]))
  @test K.shown_commit(e, repo) == ""
  @test e.folder == repo && e.buf.path == repo
end

@testset "a click on a file in git's panel shows the file" begin
  p = e.nodes[(:git_panel, repo)]
  click(middle(p.rows[(:change, "notes.md")]))
  @test e.buf.path == joinpath(repo, "notes.md")
  # What changed in it is marked, as the diff button marks it, and the caret is at its first change
  @test K.diffing(e)
  d = K.diff_now(e)
  @test d !== nothing && length(d.changes) == 1
  @test e.buf.caret == (3, 0)   # "More." is the new line
  # The arrow that goes back shows the repository's page again
  K.go_back!(e)
  settle()
  @test e.buf.path == repo
  # A file that git doesn't keep yet is new from its first line
  click(middle(p.rows[(:change, "new.md")]))
  @test e.buf.path == joinpath(repo, "new.md")
  @test K.diffing(e) && e.buf.caret[1] == 1   # at the start of the heading's words, after its #
  K.go_back!(e)
  settle()
  # A change far down a long file is in sight
  write(joinpath(repo, "story.md"), join(["Line $i." for i in 1:300], "\n\n") * "\n")
  git("add", "story.md")
  git("commit", "-m", "A long page", "--", "story.md")
  write(joinpath(repo, "story.md"), join([i == 200 ? "Line 200, changed." : "Line $i." for i in 1:300], "\n\n") * "\n")
  again()
  click(middle(p.rows[(:change, "story.md")]))
  @test e.buf.path == joinpath(repo, "story.md")
  @test e.buf.caret == (399, 0)   # line 200 of the text is line 399 of the file, with an empty line after each
  frames()
  y = K.num(K.PAGE_TOP + K.item(e, 399).top - e.scroll.offset)
  @test 0 < y < 300   # near the top of the window, so the lines under it show too
  shot("git-file-changes")
  K.go_back!(e)
  git("checkout", "--", "story.md")   # the tests after this count the files with changes
  again()
  @test e.buf.path == repo
  # A file in a folder shows too, and the sidebar lists its folder
  click(middle(p.rows[(:change, "src/deep/b.jl")]))
  @test e.buf.path == joinpath(repo, "src", "deep", "b.jl")
  @test e.folder == joinpath(repo, "src", "deep")
  settle()
  @test K.directory(e) isa K.GitDirectory
  @test K.folder_view(e, K.directory(e)).bar === nothing   # nor over the list of a folder in the repository
  # The repository's name in the trail shows its page from there too, and the sidebar lists the repository
  sleep(K.SLIDE_TIME); frames()   # the folder's files slide to the new tab
  click(middle(trail_name(repo)))
  @test e.buf.path == repo && e.folder == repo
  @test marks(joinpath(repo, "src", "deep", "b.jl")) == ["M"]
end

@testset "the button at the right end of git's panel hides it, and the one at the right end of the top bar shows it again" begin
  K.go_folder!(e, repo)
  K.show_beside!(e, repo)
  settle()
  b = e.nodes[:right_panel]
  @test rect(b) !== nothing
  @test K.num(rect(b).left) > 1000   # at the right end
  @test K.tip(b) == (Sys.isapple() ? "Hide git's panel  Right ⌘\\" : "Hide git's panel  Right Ctrl+\\")
  wide = K.num(rect(e.nodes[(:repo, repo)]).width)
  table = K.num(rect(e.nodes[(:folder_table, repo)]).width)
  click(middle(b))
  @test !K.right_on(e)
  sleep(K.SLIDE_TIME)
  frames()
  @test K.right_panel(e) == ()
  @test rect(e.nodes[(:git_panel, repo)]) === nothing
  # The panel took its room from the page, so the page and the list have that room now
  @test K.num(rect(e.nodes[(:repo, repo)]).width) ≈ wide + K.num(K.right_w(e)) atol=1
  @test K.num(rect(e.nodes[(:folder_table, repo)]).width) > table + 200
  @test K.tip(b) == (Sys.isapple() ? "Show git's panel  Right ⌘\\" : "Show git's panel  Right Ctrl+\\")
  # The bar has the button now, with git's icon
  @test only(K.right_part(e)) === b && b.icon == "git"
  shot("git-panel-hidden")
  # The palette has the command too
  @test K.works_here(e, Val(:right_panel))
  click(middle(b))
  @test K.right_on(e)
  sleep(K.SLIDE_TIME)
  frames()
  @test rect(e.nodes[(:git_panel, repo)]) !== nothing
  # ⌘\ with the ⌘ key at the right of the space bar hides it and shows it again. The sidebar stays as it was.
  side = e.panel
  backslash() = (K.CMD_KEYS[] = :right; w.keys |= HOLD_CMD;
                 try onkey(w, KeyPress{Keys.backslash}(0, w)) finally (w.keys ⊻= HOLD_CMD; K.CMD_KEYS[] = :left) end;
                 sleep(K.SLIDE_TIME); frames())
  backslash()
  @test !K.right_on(e) && K.right_panel(e) == () && e.panel == side
  backslash()
  @test K.right_on(e) && rect(e.nodes[(:git_panel, repo)]) !== nothing && e.panel == side
end

@testset "git's panel stays open in the repository's folders and files, and is shut when the window goes into it again" begin
  @test K.right_opened(e) == 1
  K.open_folder!(e, joinpath(repo, "src"))
  settle()
  @test K.right_on(e) && rect(e.nodes[(:git_panel, repo)]) !== nothing
  # Out of the repository there's no panel. Back in, the panel is shut, with no slide, and the top bar has its button.
  K.open_folder!(e, hold)
  settle()
  @test K.right_view(e) === nothing
  K.open_folder!(e, repo)
  settle()
  @test e.buf.path == repo && K.right_view(e) !== nothing
  @test !K.right_on(e) && K.right_opened(e) == 0 && K.right_panel(e) == ()
  @test only(K.right_part(e)).icon == "git"
  # It's the same for each window: another window in the repository has its panel shut too
  K.toggle_right!(e)
  @test K.right_on(e)
  o = K.build_editor(repo)
  K.show_folder!(o, repo)
  K.right_tick!(o)
  @test K.right_view(o) isa K.GitPanel && !K.right_on(o) && K.right_on(e)
end

@testset "the settings keep whether the outline shows" begin
  f = K.Editor()
  write(K.settings_file(), "right=false\n")
  K.load_settings!(f)
  @test !f.right
  write(K.settings_file(), "right=true\n")
  K.load_settings!(f)
  @test f.right
  rm(K.settings_file())
end

@testset "a repository in the list of the folder that it's in has its branch and its changes" begin
  K.go_folder!(e, hold)
  settle()
  @test marks(repo) == ["main", "4"]
  @test marks(joinpath(hold, "plain")) == []
  shot("git-list")
end

@testset "a long branch in the list of folders loses its end, and the folder's name and its count of changes show whole" begin
  long = joinpath(hold, "Smart Home System")
  mkpath(long)
  run_git(args...) = run(pipeline(setenv(`git -C $long -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                         merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  branch = "tidy-folders-and-downlight-and-the-rotary-encoder"
  run_git("init", "-b", branch)
  write(joinpath(long, "idea.md"), "# Idea\n")
  run_git("add", "-A")
  run_git("commit", "-m", "First")
  write(joinpath(long, "idea.md"), "# Idea\n\nMore.\n")
  K.go_folder!(e, hold)
  again()
  @test marks(long) == [branch, "1"]
  drawn = flat(rect(e))
  node(r) = hasproperty(r, :from) && hasproperty(r.from, :from) ? r.from.from : nothing
  row = only(r for r in drawn if hasproperty(r, :from) && hasproperty(r.from, :name) && r.from.name == "File" &&
                                 any(t -> hasproperty(t, :from) && t.from isa K.Text && t.from.content == basename(long), flat(r)))
  name = only(t for t in flat(row) if hasproperty(t, :from) && t.from isa K.Text && t.from.content == basename(long))
  cut = only(r for r in drawn if node(r) isa K.GitBranch && node(r).name == branch)
  count = mark_at("1 file has changes since the last commit")
  right(r) = K.num(r.left + r.width)
  # The name is whole, the branch takes the room between it and the count, and the count is in the row
  @test right(name) <= K.num(cut.left)
  @test right(cut) <= K.num(count.left)
  @test right(count) <= right(row)
  @test cut.width < K.measure(K.Face(K.SANS, "", 11px, K.colours.faint, false), branch)
  # It's the branch's end that's cut off: its words start at the box's left edge
  words = only(t for t in flat(cut) if hasproperty(t, :from) && t.from isa K.Text)
  @test K.num(words.left) ≈ K.num(cut.left) atol=0.5
  shot("git-list-long-branch")
end

@testset "a window that's opened on a repository shows its first page of text" begin
  other = K.build_editor(repo)
  @test other.buf.path == joinpath(repo, "new.md")
  @test K.directory(other) isa K.GitDirectory
end

@testset "a page of its own gives a folder in a repository another kind" begin
  desk = joinpath(repo, "desk")
  mkpath(desk)
  write(joinpath(desk, ".ladder"), "```julia\nLadder.DesktopDirectory\n```\n")
  K.folder_pages!(desk)
  @test Base.invokelatest(K.FS.get, K.FSPath(desk)) isa K.DesktopDirectory
end

close(w)
