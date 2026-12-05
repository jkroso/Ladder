# Tests for Undo Changes in the menu of a file that changed since the last
# commit: it puts the file back as the last commit has it, and the changed file
# goes to the Trash. See `undo_changes!` in window/file_menu.jl. Run them with
# `test/hot test/undo_changes_test.jl`. They make a repository in a temporary
# folder with the Mac's own git, and click in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

const G = K.Git

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.Folders.FILE[] = joinpath(dir, "home-list")
const repo = mkpath(joinpath(dir, "work"))
const bin = mkpath(joinpath(dir, "trash"))
git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                   merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
file(name) = joinpath(repo, name)
git("init", "-b", "main")
write(file("Project.toml"), "name = \"Work\"\n")
write(file("notes.md"), "# Notes\n")
write(file("a.jl"), "a = 1\n")
write(file("b.jl"), "b = 2\n")
write(file("run.sh"), "echo hi\n")
chmod(file("run.sh"), 0o755)
git("add", "-A")
git("commit", "-m", "First")
write(file("Project.toml"), "name = \"Work\"\nversion = \"0.2.0\"\n")
write(file("a.jl"), "a = 10\n")
write(file("b.jl"), "b = 20\n")
write(file("run.sh"), "echo bye\n")
write(file("new.md"), "# New\n")

# The Trash is a folder of the test's, so the test doesn't fill the Mac's Trash
const trashed = String[]
K.trasher[] = path -> (push!(trashed, path); mv(path, joinpath(bin, "$(length(trashed)) $(basename(path))")); true)

const e = K.build_editor(repo)
K.open!(e, repo)   # a folder opens on its newest page, and these tests want the folder's own page with its table
const w = Window(e, size=(1100px, 760px))
const (; frames, at, click, key) = drive(w, frames=3, pressed=1, latest=true)
"Draw until git has answered, and then what it said is on the screen"
settle() = (frames(2); G.wait!(); frames(2))
"Ask git again now, as the window does after some seconds"
again() = (G.forget!(); settle())
settle()

"What git says of the file `name` now"
status(name) = (again(); G.mark(G.state(repo), name))
"The menu that shows, or nothing"
menu() = (ps = [p for p in popups(w) if p.key == :menu]; isempty(ps) ? nothing : only(ps).content)
choose(name) = (m = menu(); foreach(_ -> key(Keys.down), 1:findfirst(==(name), m.items)); key(Keys.enter))
right_click(place) = (at(place); onkey(w, KeyPress{Keys.mouse_right}(0, w)); frames())
"The words of the toast of what the window last said"
said() = (s = K.said_result(e); s === nothing ? "" : first(s))

@testset "a file that changed since the last commit has Undo Changes in its menu, and others haven't" begin
  @test status("Project.toml") == :changed
  @test "Undo Changes" in K.file_menu(file("Project.toml"))
  # It's in the group with Ignore and Move to Trash
  items = K.file_menu(file("Project.toml"))
  @test items[end-2:end] == ["Undo Changes", "Ignore", "Move to Trash"]
  @test !("Undo Changes" in K.file_menu(file("notes.md")))   # no change
  @test !("Undo Changes" in K.file_menu(file("new.md")))     # git doesn't keep it yet: Move to Trash takes it away
  @test !("Undo Changes" in K.file_menu(repo))               # a folder
  @test !("Undo Changes" in K.file_menu(joinpath(dir, "settings")))   # outside the repository
end

@testset "Undo Changes in a row's menu puts the file back as the last commit has it, and its changes go to the Trash" begin
  K.open!(e, repo); frames()
  @test e.buf.path == repo
  v = e.nodes[(:folder_table, repo)]
  row(name) = v.rows[(:item, file(name))]
  right_click(middle(row("Project.toml")))
  @test menu() !== nothing && "Undo Changes" in menu().items
  choose("Undo Changes")
  frames()
  @test read(file("Project.toml"), String) == "name = \"Work\"\n"
  @test trashed == [file("Project.toml")]
  @test read(joinpath(bin, "1 Project.toml"), String) == "name = \"Work\"\nversion = \"0.2.0\"\n"
  @test status("Project.toml") === nothing
  @test occursin("Project.toml is back as the last commit has it", said()) && occursin("in the Trash", said())
  # The menu has no Undo Changes now
  @test !("Undo Changes" in K.file_menu(file("Project.toml")))
end

@testset "a page that shows the file shows the last commit's text, with its changes that weren't saved in the Trash" begin
  K.open!(e, file("a.jl")); frames()
  b = e.buf
  @test b.path == file("a.jl") && b.lines == ["a = 10", ""]
  K.edit!(b, (1, 0), (1, 0), "# mine\n")
  @test K.dirty(b)
  K.file_act!(e, file("a.jl"), "Undo Changes")
  frames()
  @test read(file("a.jl"), String) == "a = 1\n"
  @test e.buf === b && b.lines == ["a = 1", ""] && !K.dirty(b)
  @test read(joinpath(bin, "2 a.jl"), String) == "# mine\na = 10\n"
  @test status("a.jl") === nothing
end

@testset "a staged change goes too, and a file that runs as a program still runs" begin
  git("add", "run.sh")
  @test status("run.sh") == :changed && file("run.sh") in Set(joinpath.(repo, collect(G.state(repo).staged)))
  K.file_act!(e, file("run.sh"), "Undo Changes")
  @test read(file("run.sh"), String) == "echo hi\n"
  @test status("run.sh") === nothing && isempty(G.state(repo).staged)
  @test filemode(file("run.sh")) & 0o111 != 0
end

@testset "Undo Changes of several files puts each back and says so once" begin
  write(file("a.jl"), "a = 11\n")
  again()
  paths = [file("a.jl"), file("b.jl")]
  @test "Undo Changes" in K.several_menu(paths)
  # A file with no change leaves it out of the menu of several
  @test !("Undo Changes" in K.several_menu([file("b.jl"), file("notes.md")]))
  n = length(trashed)
  K.several_act!(e, paths, "Undo Changes")
  @test read(file("a.jl"), String) == "a = 1\n" && read(file("b.jl"), String) == "b = 2\n"
  @test trashed[n+1:end] == paths
  @test occursin("2 files are back as the last commit has them", said())
  @test status("a.jl") === nothing && status("b.jl") === nothing
end

@testset "when the file can't go to the Trash, it stays as it is" begin
  write(file("b.jl"), "b = 30\n")
  again()
  was = K.trasher[]
  K.trasher[] = path -> false
  try
    K.file_act!(e, file("b.jl"), "Undo Changes")
  finally
    K.trasher[] = was
  end
  @test read(file("b.jl"), String) == "b = 30\n"
  @test status("b.jl") == :changed
  @test said() == "Ladder couldn't undo the changes to b.jl."
end
