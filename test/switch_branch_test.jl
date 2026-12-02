# Tests for the list of branches in git's panel. See "switching branches" in
# folders/git_page.jl. Run them with `julia -O0 --project=. test/switch_branch_test.jl`.
# They make a repository that stands in for GitHub (a bare one), two copies of
# it in a temporary folder, with the Mac's own git, and click in a window that
# isn't on the screen. With `LADDER_SHOTS` set to a folder, they save a picture there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle

const G = K.Git

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const hub = joinpath(dir, "hub.git")
const repo = joinpath(dir, "work")
const other = joinpath(dir, "other")
const quiet = Dict("GIT_CONFIG_GLOBAL" => "/dev/null")
git(at, args...) = run(pipeline(setenv(`git -C $at -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                       merge(ENV, quiet)), stdout=devnull, stderr=devnull))
said_by_git(at, args...) = strip(read(setenv(`git -C $at $args`, merge(ENV, quiet)), String))
# Each commit is a minute after the one before, so the list's order doesn't depend on how fast they're made
const minute = Ref(0)
"Write `text` into the file `name` of the copy at `at`, and commit it"
change(at, name, text) = begin
  write(joinpath(at, name), text)
  git(at, "add", "-A")
  when = "2026-11-01T10:$(lpad(minute[] += 1, 2, '0')):00+1100"
  withenv("GIT_AUTHOR_DATE" => when, "GIT_COMMITTER_DATE" => when) do
    git(at, "commit", "-m", "Change $name")
  end
end

run(pipeline(`git init --bare -b main $hub`, stdout=devnull, stderr=devnull))
mkpath(repo)
git(repo, "init", "-b", "main")
change(repo, "Readme.md", "# Work\n")
git(repo, "remote", "add", "origin", hub)
git(repo, "push", "-u", "origin", "main")
# A branch that changes the readme, and one that only adds a file
git(repo, "switch", "-c", "draft"); change(repo, "Readme.md", "# Draft\n")
git(repo, "switch", "main"); git(repo, "switch", "-c", "notes-only"); change(repo, "notes.md", "Notes\n")
git(repo, "switch", "main")
# A branch that's on GitHub, and that this copy has no branch of its own for
run(pipeline(`git clone $hub $other`, stdout=devnull, stderr=devnull))
git(other, "switch", "-c", "theirs"); change(other, "theirs.md", "Theirs\n"); git(other, "push", "-u", "origin", "theirs")
git(repo, "fetch", "origin")

const e = K.build_editor(joinpath(repo, "Readme.md"))
const w = Window(e, size=(1100px, 700px))
const (; frames, click, typed, key, shot) = drive(w, frames=3, pressed=1, latest=true)
"Draw until git has answered, and then what it said is on the screen"
settle() = (frames(2); G.wait!(); frames(2); G.wait!(); frames(2))
again() = (G.forget!(); settle())
"The toast with `key`, or nothing"
toast_for(key) = (i = findfirst(t -> t.key == key, K.TOASTS); i === nothing ? nothing : K.TOASTS[i])
"Draw until git has finished. It gives the words of the toast that says what came of it."
finish() = begin
  t = time()
  while !isempty(K.GIT_RUNS) && time() - t < 30
    frames(1)
    sleep(0.05)
  end
  settle()
  toast = toast_for((:git_send, repo))
  toast === nothing ? "" : toast.words
end
name_button() = e.nodes[(:git_branch, repo)]
chooser() = e.nodes[:branch_chooser]
listed() = [r.name for r in chooser().rows]
"Show the list of branches, with a click on the branch's name"
open_list() = (click(middle(name_button())); frames(1); K.branch_list_open(e))
"Click the row of the list that shows `name`, and draw until git has finished"
take(name) = begin
  k = findfirst(r -> r.name == name, chooser().rows)
  k === nothing && return "the list has no row $name"
  click(middle(chooser().parts[(:choice_row, k)]))
  finish()
end
branch() = G.state(repo).branch

"Open git's panel, as a click on the git button in the top bar does: it's shut when the window goes into a repository"
open_panel!() = (frames(1); K.right_on(e) || K.toggle_right!(e); K.state_of(e, K.RightSlide).slid = (1.0, 0.0); settle())

K.show_beside!(e, repo)
settle()
open_panel!()

@testset "the branch's name is a button, and a click shows the repository's branches under it" begin
  @test rect(name_button()) !== nothing
  @test open_list()
  # The repository's own branches, the one with the newest commit first, then GitHub's branch that it has no branch for.
  # GitHub's main is left out, since the repository has a main.
  @test listed() == ["notes-only", "draft", "main", "origin/theirs"]
  # The branch that's checked out is picked, so Return keeps it, and the keyboard is in the field
  c = chooser()
  @test c.rows[c.pick].name == "main" && K.chosen(c, c.rows[c.pick])
  @test w.focus === K.choice_input(c)
  # The list's left edge is in line with the button's
  @test K.num(rect(K.popups(w)[end].content).left) ≈ K.num(rect(name_button()).left) atol=1
  shot("branch-list")
end

@testset "words in the field keep the branches that have them, and Esc takes the list away" begin
  typed("dra")
  frames(1)
  @test listed() == ["draft", "New branch dra"]
  @test chooser().rows[chooser().pick].name == "draft"
  key(Keys.escape)
  @test !K.branch_list_open(e) && w.focus !== K.choice_input(chooser())
  # A click on the button while the list shows takes it away too
  @test open_list()
  click(middle(name_button()))
  @test !K.branch_list_open(e)
end

@testset "a click on a branch switches to it" begin
  @test open_list()
  @test take("draft") == "Switched to draft."
  @test branch() == "draft" && read(joinpath(repo, "Readme.md"), String) == "# Draft\n"
  # A toast of news says so, in the page's colours, and goes by itself
  t = toast_for((:git_send, repo))
  @test t.kind == :news && t.title == "Switched branch" && isfinite(t.until)
  @test K.describe(e.nodes[:toasts]).firstchild.background.color == K.colours.float
  K.TOASTS[findfirst(t -> t.key == (:git_send, repo), K.TOASTS)] = merge(t, (until=time() - 1,))
  frames(1)
  @test toast_for((:git_send, repo)) === nothing
  @test name_button().room > 0px
  # Return takes the picked branch
  @test open_list()
  typed("main")
  key(Keys.enter)
  @test finish() == "Switched to main." && branch() == "main"
end

@testset "words that aren't a branch's name make a branch of that name, and switch to it" begin
  @test open_list()
  typed("next idea")
  frames(1)
  r = only(chooser().rows)
  @test r.name == "New branch next-idea" && r.short == "from main"
  key(Keys.enter)
  @test finish() == "Made the branch next-idea at main's last commit, and switched to it."
  @test branch() == "next-idea" && said_by_git(repo, "rev-parse", "next-idea") == said_by_git(repo, "rev-parse", "main")
end

@testset "a branch of GitHub gets a branch here that follows it" begin
  @test open_list()
  @test take("origin/theirs") == "Switched to theirs, a new branch that follows origin/theirs."
  s = G.state(repo)
  @test s.branch == "theirs" && s.follows == "origin/theirs" && isfile(joinpath(repo, "theirs.md"))
  # Now that it has one, the list has theirs, and not GitHub's
  @test open_list()
  @test "theirs" in listed() && !("origin/theirs" in listed())
  key(Keys.escape)
end

@testset "changes that aren't saved are saved first, and git keeps them on the other branch" begin
  # Another window has the readme, with a change that isn't saved
  o = K.build_editor(joinpath(repo, "Readme.md"))
  push!(K.editors, o)
  try
    K.type!(o, "Kept ")
    @test K.dirty(o.buf)
    @test open_list()
    @test take("notes-only") == "Switched to notes-only."
    @test !K.dirty(o.buf) && branch() == "notes-only"
    @test read(joinpath(repo, "Readme.md"), String) == "Kept # Work\n"
    @test said_by_git(repo, "status", "--porcelain") == "M Readme.md"
  finally
    filter!(x -> x !== o, K.editors)
  end
end

@testset "git doesn't switch to a branch that changes a file with changes that aren't committed" begin
  @test open_list()
  @test take("draft") == "Readme.md has changes that aren't committed, and draft changes them too, so git didn't switch. Commit those changes first."
  @test branch() == "notes-only" && read(joinpath(repo, "Readme.md"), String) == "Kept # Work\n"
  K.untoast!((:git_send, repo))
end

@testset "a long branch name is cut short, so Pull, Push and the button that hides the panel stay in the panel" begin
  git(repo, "stash")
  git(repo, "switch", "-c", "a-branch-with-a-name-so-long-that-it-would-push-the-buttons-off-the-panel")
  again()
  card, toggle = rect(e.nodes[(:git_panel, repo)]), rect(e.nodes[:right_panel])
  @test toggle.left + toggle.width <= card.left + card.width
  @test rect(name_button()).left + rect(name_button()).width < rect(e.nodes[(:git_button, repo, :pull)]).left
  shot("long-branch-name")
end
