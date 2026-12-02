# Tests for the tree of commits in git's panel: each commit's line has a dot in
# the lane of its branch, and the lines to the commits that it was made on. See
# `CommitLine` in main.jl, and `tree` in git.jl. Run them with
# `julia -O0 --project=. test/commit_tree_test.jl`. They make a repository with a
# branch, a merge, a tag and a branch of another copy, in a temporary folder with
# the Mac's own git, and draw a window that isn't on the screen. With
# `LADDER_SHOTS` set to a folder, they save a picture there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window MouseMove onmouse
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/draw" onscroll scrollbar_geometry
@use GeometryBasics: Vec2
@use "./drive" drive

const G = K.Git

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const repo = joinpath(dir, "work")
mkpath(repo)
# Each commit is a minute after the one before, so git lists them in a known order
const minute = Ref(0)
git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                   merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null",
                                                   "GIT_AUTHOR_DATE" => "2026-11-01T10:$(lpad(minute[], 2, '0')):00+1100",
                                                   "GIT_COMMITTER_DATE" => "2026-11-01T10:$(lpad(minute[], 2, '0')):00+1100"))),
                           stdout=devnull, stderr=devnull))
commit(message) = (minute[] += 1; git("commit", "--allow-empty", "-m", message))
hash(ref) = strip(read(`git -C $repo rev-parse --short $ref`, String))

git("init", "-b", "main")
write(joinpath(repo, "Readme.md"), "# Work\n")
git("add", "-A")
commit("Start")
git("tag", "v1")
git("checkout", "-b", "side")
commit("Work on the side branch, with a first line long enough to wrap in the panel")
git("checkout", "main")
commit("Work on main")
# A branch of another copy, as `git fetch` leaves one
git("update-ref", "refs/remotes/origin/main", "HEAD")
minute[] += 1
git("merge", "--no-ff", "-m", "Merge the side branch", "side")

const start, side, work, merged = hash("v1"), hash("side"), hash("main~1"), hash("main")

const e = K.build_editor(joinpath(repo, "Readme.md"))
e.panel = true   # the sidebar is open, with no slide
const w = Window(e, size=(1100px, 700px))
const (; frames, shot) = drive(w, frames=3, latest=true)
"Draw until git has answered, and then what it said is on the screen"
settle() = (frames(2); G.wait!(); frames(2); G.wait!(); frames(2))
"The words of every Text in the geometry `g`"
texts(g) = g isa K.Text ? [String(g.content)] : reduce(vcat, map(texts, try collect(g.children) catch; Any[] end), init=String[])
"The line of git's panel for the commit `hash`"
line(hash) = e.nodes[(:commit_line, repo, hash)]
"The scroll of the last commits in the geometry `r`, as the last frame laid it out"
log_of(r) = begin
  r.from isa K.Scroll && r.from.name == "Log" && return r
  for c in (try r.children catch; () end)
    found = log_of(c)
    found === nothing || return found
  end
  nothing
end

"Open git's panel, as a click on the git button in the top bar does: it's shut when the window goes into a repository"
open_panel!() = (frames(1); K.right_on(e) || K.toggle_right!(e); K.state_of(e, K.RightSlide).slid = (1.0, 0.0); settle())

K.show_beside!(e, repo)
settle()
open_panel!()

@testset "git lists the commits of every branch, each before the commits it was made on" begin
  @test [c.hash for c in G.commits(repo, 30)] == [merged, work, side, start]
  @test [c.subject for c in G.commits(repo, 30)][[1, 4]] == ["Merge the side branch", "Start"]
end

@testset "each commit's line has its place in the tree" begin
  ls = line.([merged, work, side, start])
  @test all(l -> rect(l) !== nothing, ls)
  @test all(l -> l.lanes == 2, ls)
  @test all(l -> l.branch == "main", ls)
  # The merge has a line down its own lane and one across to the side branch's lane
  m = ls[1].row
  @test m.lane == 1 && isempty(m.above) && m.below == [(1, 1, 1), (1, 2, 2)]
  @test length(ls[1].commit.parents) == 2 && ls[1].commit.head
  # The side branch's commit is in the second lane, in the second colour
  @test ls[3].row.lane == 2 && ls[3].row.hue == 2
  # The first commit is where the two lanes meet again
  @test ls[4].row.lane == 1 && ls[4].row.above == [(1, 1, 1), (2, 1, 2)] && isempty(ls[4].row.below)
end

@testset "the branches and the tags at a commit are over its first line" begin
  @test "main" in texts(K.describe(line(merged)))
  @test "origin/main" in texts(K.describe(line(work)))
  @test "side" in texts(K.describe(line(side)))
  @test "v1" in texts(K.describe(line(start)))
  @test length(collect(K.describe(line(merged)).children)) == 3
  shot("tree-panel")
end

@testset "a repository whose commits are one after another has a tree of one lane" begin
  plain = joinpath(dir, "plain")
  mkpath(plain)
  run(pipeline(`git -C $plain init -b main`, stdout=devnull, stderr=devnull))
  for m in ("One", "Two")
    run(pipeline(setenv(`git -C $plain -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit --allow-empty -m $m`,
                        merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  end
  K.show_beside!(e, plain)
  settle()
  open_panel!()
  ls = [n for n in values(e.nodes) if n isa K.CommitLine && n.root == plain]
  @test length(ls) == 2
  @test all(l -> l.lanes == 1 && l.row.lane == 1, ls)
  # A commit with no branch or tag at it has only its first line and the line under it
  one = only(l for l in ls if l.commit.subject == "One")
  @test isempty(one.commit.refs) && length(collect(K.describe(one).children)) == 2
  shot("tree-one-lane")
end

@testset "the last commits have a scroll of their own, so the panel needs none" begin
  long = joinpath(dir, "long")
  mkpath(long)
  run(pipeline(`git -C $long init -b main`, stdout=devnull, stderr=devnull))
  for k in 1:40
    run(pipeline(setenv(`git -C $long -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit --allow-empty -m "Commit number $k, with words enough to wrap onto a second line in the panel"`,
                        merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  end
  K.show_beside!(e, long)
  settle()
  open_panel!()
  p = e.nodes[(:git_panel, long)]
  newest = e.nodes[(:commit_line, long, strip(read(`git -C $long rev-parse --short HEAD`, String)))]
  oldest = e.nodes[(:commit_line, long, last(G.commits(long, 30)).hash)]
  # The panel has nothing to scroll: the commits fill the rest of its height, and go on past the window's foot
  @test p.scroll.content_height <= p.scroll.viewport + 0.5px
  # It goes down to the foot of the window, less the card's gap and line and the panel's padding
  @test K.num(log_of(rect(p)).top) + K.num(log_of(rect(p)).height) ≈ 700 - 5 - 1 - 6 atol=2
  @test K.num(rect(newest).top) < 400 && K.num(rect(oldest).top) > 700
  shot("tree-long")
  # The wheel over the commits scrolls them, and the parts over them stay
  top = K.num(rect(newest).top)
  x, y = K.num(rect(newest).left) + 40, K.num(rect(newest).top) + 10
  w.mouse = typeof(w.mouse)(px(x), px(y)); onmouse(w, MouseMove(Vec2{px}(px(x), px(y)), w)); frames(1)
  onscroll(w, Vec2{px}(0px, -4px), false)
  frames(2)
  @test K.num(rect(newest).top) < top - 50
  @test p.scroll.offset == 0px
  # With so many changes that the commits would have less than their least room, the panel scrolls too
  foreach(k -> write(joinpath(long, "new-$k.md"), "New\n"), 1:20)
  G.forget!()
  settle()
  @test p.scroll.content_height > p.scroll.viewport
  # The commits keep their least room, under the changes
  @test log_of(rect(p)).height == K.LOG_LEAST
end

"The repository at `path`, with `n` commits one after another, and the last made by `who`"
repository(path, n; who="Test") = begin
  mkpath(path)
  run(pipeline(`git -C $path init -b main`, stdout=devnull, stderr=devnull))
  for k in 1:n
    run(pipeline(setenv(`git -C $path -c user.name=$(k == n ? who : "Test") -c user.email=test@example.com -c commit.gpgsign=false commit --allow-empty -m "Commit number $k, with words enough to fill one line of the panel"`,
                        merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  end
  path
end

"How far the window's right edge is from the right edge of the inside of git's panel"
const CARD_EDGE = 5 + 1

@testset "a commit's line is never wider than the panel, even with a long name under it" begin
  named = repository(joinpath(dir, "named"), 3, who="Somebody With A Name Far Too Long To Fit Under The Commit In The Panel")
  K.show_beside!(e, named)
  settle()
  open_panel!()
  ls = [e.nodes[(:commit_line, named, c.hash)] for c in G.commits(named, 30)]
  @test all(l -> l.room == 0, ls)   # the window is too narrow for a commit on one line
  inside = 1100 - CARD_EDGE - 10
  @test all(l -> K.num(rect(l).left) + K.num(rect(l).width) <= inside + 0.5, ls)
  shot("tree-long-name")
end

@testset "a word too long for its line ends with …, and the commits' scrollbar is right of them, in the card's margin" begin
  far = repository(joinpath(dir, "far"), 30)
  quiet(cmd) = run(pipeline(setenv(cmd, merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  # Two branches with long names at one commit, and a merge whose first line has a branch's long name in it
  long_name = "a-branch-with-a-name-too-long-for-its-line"
  quiet(`git -C $far branch $long_name`)
  quiet(`git -C $far update-ref refs/remotes/fork/$long_name HEAD`)
  merge_line = "Merge remote-tracking branch 'origin/main' into claude/a-branch-whose-name-is-far-too-long-for-a-line"
  quiet(`git -C $far -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit --allow-empty -m $merge_line`)
  K.show_beside!(e, far)
  settle()
  open_panel!()
  p = e.nodes[(:git_panel, far)]
  cs = G.commits(far, p.wanted)
  ls = [e.nodes[(:commit_line, far, c.hash)] for c in cs]
  # No commit's line is wider than the list, so none of their words go past the panel's edge
  inside = 1100 - CARD_EDGE - 10
  @test all(l -> K.num(rect(l).left) + K.num(rect(l).width) <= inside + 0.5, ls)
  # The merge's long word ends with … where its line does
  @test any(t -> occursin("claude/a-branch", t) && endswith(t, "…"), texts(K.describe(ls[1])))
  # The first branch's name is cut short, with room after it for the count of the other
  words = texts(K.describe(ls[2]))
  @test "+1" in words && any(t -> endswith(t, "…") && !occursin(" ", t), words)
  # The scrollbar of the commits is at the card's right edge, clear of the commits, where the panel's own is
  lr = log_of(rect(p))
  g = scrollbar_geometry(lr, lr.from)
  @test g !== nothing
  @test K.num(lr.left) + K.num(lr.width) ≈ 1100 - CARD_EDGE atol=0.5
  @test K.num(g.x) >= inside + 1 && K.num(g.x + g.width) <= 1100 - CARD_EDGE - 1
  @test p.scroll.scrollbar_inset == p.log.scrollbar_inset
  shot("tree-long-word")
end

@testset "in a wide window the panel is wider, and each commit is on one line" begin
  wide = repository(joinpath(dir, "wide"), 120)
  run(pipeline(`git -C $wide tag a-tag-with-a-name-long-enough-to-crowd-the-line`, stdout=devnull, stderr=devnull))
  run(pipeline(`git -C $wide tag another-tag-of-the-same-length-as-the-first`, stdout=devnull, stderr=devnull))
  w.size = Vec2{px}(1800px, 900px)
  e.panel = false
  K.show_beside!(e, wide)
  settle()
  open_panel!()
  @test K.right_w(e) == K.RIGHT_WIDEST
  p = e.nodes[(:git_panel, wide)]
  ls = [e.nodes[(:commit_line, wide, c.hash)] for c in G.commits(wide, p.wanted)[1:6]]
  @test all(l -> l.room > 0, ls)
  @test all(l -> rect(l).height == K.ONE_LINE_H, ls)
  # The hash is the last part of each row, and it's at the same place in every row, inside the card
  hash_at(l) = (h = last(collect(rect(l).children)); (K.num(h.left), K.num(h.left) + K.num(h.width)))
  @test length(unique(first.(hash_at.(ls)))) == 1
  @test all(l -> last(hash_at(l)) <= 1800 - CARD_EDGE - 10, ls)
  # The newest commit has two tags that don't both fit: the first shows, the other is a count
  @test any(t -> startswith(t, "+"), texts(K.describe(ls[1])))
  shot("tree-wide")
end

@testset "the list of commits asks git for older ones when it's scrolled near its end" begin
  wide = joinpath(dir, "wide")
  p = e.nodes[(:git_panel, wide)]
  n = p.wanted
  @test length(G.commits(wide, n)) == n
  p.log.offset = p.log.content_height - p.log.viewport
  settle(); settle()
  @test p.wanted == n + K.LOG_STEP
  @test length(G.commits(wide, p.wanted)) == min(p.wanted, 120)
  oldest = last(G.commits(wide, p.wanted))
  @test rect(e.nodes[(:commit_line, wide, oldest.hash)]) !== nothing
  # With every commit listed, git gave fewer than it was asked for, so the end of the list asks for no more
  while length(G.commits(wide, p.wanted)) == p.wanted
    p.log.offset = p.log.content_height - p.log.viewport
    settle(); settle()
  end
  @test length(G.commits(wide, p.wanted)) == 120
  asked = p.wanted
  p.log.offset = p.log.content_height - p.log.viewport
  settle(); settle()
  @test p.wanted == asked
  shot("tree-all")
end

@testset "the button that hides git's panel has git's icon, and is in the panel while the panel shows" begin
  b = e.nodes[:right_panel]
  @test b.icon == "git"
  # The bar has no button of its own while the panel shows: the panel's top row has it, at the bar's place for it
  @test isempty(K.right_part(e))
  at = (K.num(rect(b).left), K.num(rect(b).top))
  @test at[1] + K.num(rect(b).width) <= 1800 - CARD_EDGE
  @test K.num(rect(b).top) + K.num(rect(b).height) / 2 ≈ K.num(K.TOPBAR_H) / 2 atol=1
  K.toggle_right!(e)
  K.state_of(e, K.RightSlide).slid = (0.0, 0.0)
  frames(3)
  @test !K.right_on(e) && only(K.right_part(e)) === b && b.icon == "git"
  @test (K.num(rect(b).left), K.num(rect(b).top)) == at
  shot("tree-hidden")
  K.toggle_right!(e)
  K.state_of(e, K.RightSlide).slid = (1.0, 0.0)
  frames(3)
  @test K.right_on(e) && isempty(K.right_part(e))
end

"A commit for a tree of commits made up here: its whole hash is `id`"
made(id, subject, parents...; refs=String[], head=false) =
  G.Commit(hash=id, subject=subject, id=id, parents=collect(String, parents), refs=refs, head=head)

@testset "a branch that GitHub squashed into main has its line drawn into the commit that brought it in" begin
  log = [made("m4", "Restore the sessions (#414)", "m3"; refs=["refs/heads/main"], head=true),
         made("m3", "Keep a Mac awake, if asked (#408)", "m2"),
         made("b2", "Remove the lid helper", "b1"; refs=["refs/heads/lid"]),
         made("b1", "Keep a Mac awake, if asked", "m1"),
         made("m2", "Let a divider be dragged (#394) (#398)", "m1"),
         made("o1", "Open work", "m1"; refs=["refs/heads/open"]),
         made("x1", "Start", "m1"; refs=["refs/heads/again"]),
         made("m1", "Start")]
  joined = G.landed(log)
  # The commit of main with the line of one of the branch's commits, less its pull request's number, gets the
  # branch's last commit as one more parent. A branch whose work isn't on main stays as it is, and so does one
  # whose line is only on a commit of main older than it.
  @test joined[2].parents == ["m2", "b2"]
  @test [c.parents for c in joined[[1; 3:8]]] == [c.parents for c in log[[1; 3:8]]]
  @test log[2].parents == ["m2"]   # the list that git gave is as it was
  @test G.plain_subject("Let a divider be dragged (#394) (#398)") == "Let a divider be dragged"
  # The tree draws the branch's line from that commit down to the branch's last commit, and its dot is a ring
  rows = G.tree(joined)
  @test count(((a, _, _),) -> a == rows[2].lane, rows[2].below) == 2
  @test rows[3].lane != rows[1].lane && any(((a, b, _),) -> a == b == rows[3].lane, rows[3].above)
  # With no branch called main or master, the branch that's checked out is the main one
  @test G.landed([made("h2", "Fix it (#2)", "h1"; head=true), made("f1", "Fix it", "h1"), made("h1", "Start")])[1].parents == ["h1", "f1"]
end

@testset "each commit's words start right of the lanes of its own part of the tree, so they follow its shape" begin
  log = [made("t3", "Newest", "t2"; refs=["refs/heads/main"], head=true),
         made("t2", "Merge the side branch", "t1", "s1"),
         made("s1", "Side work", "t0"; refs=["refs/heads/side"]),
         made("t1", "Main work", "t0"),
         made("t0", "Start")]
  rows = G.tree(log)
  @test K.row_lanes.(rows) == [1, 2, 2, 2, 2]
  # Over lines, in a narrow panel: the newest commit, which only main's line is beside, starts a lane further left
  ls = K.tree_of_commits(e, "shape", (branch="main",), log, rows=rows, room=300px)
  @test [l.lanes for l in ls] == [1, 2, 2, 2, 2] && all(l -> l.room == 0, ls)
  @test K.commit_left(1) == K.commit_left(2) - K.LANE_W * px
  @test K.describe(ls[1]).padding.left == K.commit_left(1) && K.describe(ls[2]).padding.left == K.commit_left(2)
  # On one line each, in a wide panel: the newest commit's words have one lane's more room
  ls = K.tree_of_commits(e, "shape", (branch="main",), log, rows=rows, room=500px)
  @test ls[1].room - ls[2].room ≈ K.LANE_W && ls[2].room == ls[5].room > 0
  # The commits are on one line only if the commit beside the most lanes has room for it
  wide = K.ONE_LINE_LEAST + K.commit_left(2) + 8px   # and 8px at its right end
  @test all(l -> l.room > 0, K.tree_of_commits(e, "shape", (branch="main",), log, rows=rows, room=wide))
  @test all(l -> l.room == 0, K.tree_of_commits(e, "shape", (branch="main",), log, rows=rows, room=wide - 1px))
end

@testset "Pull and Push have no background until the mouse is over them" begin
  K.show_beside!(e, repo)
  settle()
  for what in (:pull, :push)
    b = e.nodes[(:git_button, repo, what)]
    @test b.bare && K.describe(b).background.color.alpha == 0
  end
end
