# Tests for ⌘W: it closes the file, and the window shows the file's folder.
# ⌘W on a folder's page closes it, and the window stays open with no file in it.
# ⌘W in a window with no file closes the window. See "closing a file" in windows.jl.
# Run them with `julia -O0 --project=. test/close_test.jl`. They press keys in
# windows that aren't on the screen.

@use "../main" => K
@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" KeyPress Keys onkey Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const cmd, opt = Keys.cmd, Keys.opt

const dir = mktempdir()
# The settings that these tests keep go to a file of their own, not to the one that Ladder uses
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A folder of its own with the pages `names` in it, and a window that isn't on the screen on the first of them"
window(names...) = begin
  folder = mktempdir(dir)
  foreach(name -> write(joinpath(folder, name), "# $name\n\nThe text of $name.\n"), names)
  e = K.build_editor(joinpath(folder, first(names)))
  w = K.window!(e, size=(900px, 700px))
  frames(w)
  e, w, folder
end
const (; frames, key, shot) = drive()
"Every piece of text that a node shows"
texts(node, out=String[]) = begin
  node isa K.Text ? push!(out, node.content) : node isa K.SemanticUI ? texts(K.describe(node), out) :
  node isa K.GeometricUI && foreach(n -> texts(n, out), node.children)
  out
end

@testset "⌘W closes the file and shows its folder" begin
  e, w, folder = window("a.md", "b.md")
  key(w, Keys.w, cmd)
  @test e in K.editors
  # The page shows the folder, and the sidebar lists it, as a click on the folder in the sidebar's trail does
  @test e.buf.path == folder && !K.nofile(e)
  @test e.folder == folder
  @test basename.(e.back) == ["a.md"]
  shot(w, "close-folder.png")
  close(w)
end

@testset "⌘W on a folder's page closes it, and the window stays open" begin
  e, w, folder = window("a.md", "b.md")
  key(w, Keys.w, cmd)
  @test e.buf.path == folder
  key(w, Keys.w, cmd)
  @test e in K.editors
  @test K.nofile(e) && isempty(e.buf.path)
  shot(w, "close-nofile.png")
  # The page says that no file is open, and which keys find one and close the window. The top bar names no file.
  said = texts(e.nodes[:page])
  @test said == (Sys.isapple() ? ["No file is open", "⌘O finds a file", "⌘W closes the window"] :
                                 ["No file is open", "Ctrl+O finds a file", "Ctrl+W closes the window"])
  @test isempty(texts(e.nodes[:title]))
  # Nothing can be typed in it
  ontype(w, Typed('x', w)); frames(w)
  @test e.buf.lines == [""] && K.nofile(e)
  # A file opens in it as in any window
  K.open!(e, joinpath(folder, "b.md")); frames(w)
  @test basename(e.buf.path) == "b.md" && !K.nofile(e)
  close(w)
end

@testset "⌘W in a window with no file closes the window" begin
  e, w, _ = window("a.md")
  key(w, Keys.w, cmd)
  key(w, Keys.w, cmd)
  @test e in K.editors && K.nofile(e)
  key(w, Keys.w, cmd)
  @test !(e in K.editors)
end

Sys.isapple() && @testset "a page with no folder to show closes to no file" begin
  # A file in a folder that the Finder shows as one file, like an app, doesn't show that folder
  e, w, folder = window("a.md")
  app = joinpath(folder, "Tool.app")
  mkdir(app)
  write(joinpath(app, "read me.md"), "# Read me\n")
  K.open!(e, joinpath(app, "read me.md")); frames(w)
  K.close_tab!(e, joinpath(folder, "a.md"))   # with another tab open, ⌘W would show it
  @test K.closes_to(e) === nothing
  key(w, Keys.w, cmd)
  @test K.nofile(e) && e in K.editors
  close(w)
end

@testset "a file that closes keeps its changes, and ⌘⌥← shows it again" begin
  e, w, _ = window("a.md")
  K.type!(e, "words"); frames(w)
  @test K.dirty(e.buf)
  lines = copy(e.buf.lines)
  key(w, Keys.w, cmd)
  @test e.buf.path == dirname(e.back[end]) && basename.(e.back) == ["a.md"]
  key(w, Keys.left, cmd, opt)
  @test basename(e.buf.path) == "a.md" && e.buf.lines == lines && K.dirty(e.buf)
  close(w)
end

@testset "⌘W closes the settings' tab, and the file shows again" begin
  e, w, _ = window("a.md")
  key(w, Keys.comma, cmd)
  @test K.issettings(e)
  frames(w)
  key(w, Keys.w, cmd)
  @test !K.issettings(e) && basename(e.buf.path) == "a.md"
  @test basename.(K.tab_paths(e)) == ["a.md"]
  @test K.editors == [e]
  close(w)
  @test isempty(K.editors)
end

# --- a window that closes with text that isn't saved ---------------------------------------

"The question that the window `w` shows before it closes, or nothing"
asked(w) = (ps = [p for p in popups(w) if p.key == :close_ask]; isempty(ps) ? nothing : only(ps).content)
"The words at the top of the question, and the ones under them"
question(w) = texts(K.describe(asked(w)))[1:2]
"Type `text` at the start of the heading of the page that shows, after its #"
type!(e, w, text) = (K.move!(e, (1, 0), false); foreach(c -> ontype(w, Typed(c, w)), text); frames(w))
saved(path) = readline(path)
"Press the button `name` of the question of `w`"
answer!(w, name) = (asked(w).parts[name].act(nothing); frames(w))

@testset "a window asks before it closes with text that isn't saved" begin
  e, w, folder = window("a.md", "b.md")
  a = joinpath(folder, "a.md")
  @test K.closes!(e, w) && asked(w) === nothing      # with no changes, it closes
  type!(e, w, "New ")
  @test !K.closes!(e, w)
  frames(w)
  @test question(w)[1] == "Save the changes to this page?" && startswith(question(w)[2], "“a.md” has changes that aren't saved.")
  shot(w, "close-ask-page.png")
  # Cancel keeps the window and the changes
  answer!(w, :cancel)
  @test asked(w) === nothing && e in K.editors && K.dirty(e.buf) && saved(a) == "# a.md"
  # Save writes the page, and the window closes
  @test !K.closes!(e, w)
  frames(w)
  answer!(w, :save)
  @test !(e in K.editors) && saved(a) == "# New a.md"
end

@testset "Don't Save closes the window and leaves the file as it was" begin
  e, w, folder = window("a.md")
  type!(e, w, "New ")
  @test !K.closes!(e, w)
  frames(w)
  answer!(w, :lose)
  @test !(e in K.editors) && saved(joinpath(folder, "a.md")) == "# a.md"
end

@testset "Return in the question saves, and types nothing in the page" begin
  e, w, folder = window("a.md")
  type!(e, w, "New ")
  @test !K.closes!(e, w)
  frames(w)
  key(w, Keys.enter)
  @test !(e in K.editors) && readlines(joinpath(folder, "a.md"))[1:2] == ["# New a.md", ""]
end

@testset "it asks about each page of the window, not only the one that shows" begin
  e, w, folder = window("a.md", "b.md", "c.md")
  a, b = joinpath(folder, "a.md"), joinpath(folder, "b.md")
  type!(e, w, "New ")
  K.open!(e, b); frames(w)
  type!(e, w, "Other ")
  K.open!(e, joinpath(folder, "c.md")); frames(w)    # this one has no changes
  @test !K.closes!(e, w)
  frames(w)
  @test question(w)[1] == "Save the changes to these pages?"
  @test occursin("“a.md”", question(w)[2]) && occursin("“b.md”", question(w)[2]) && !occursin("c.md", question(w)[2])
  answer!(w, :save)
  @test !(e in K.editors) && saved(a) == "# New a.md" && saved(b) == "# Other b.md"
end

@testset "a page that can't be written keeps the window open" begin
  e, w, folder = window("a.md")
  a = joinpath(folder, "a.md")
  type!(e, w, "New ")
  chmod(a, 0o444)
  try
    for autosave in (false, true)
      e.autosave = autosave
      @test !K.closes!(e, w)
      frames(w)
      answer!(w, :save)
      @test e in K.editors && K.dirty(e.buf) && asked(w).problem == "a.md wasn't saved: its file is read-only"
      autosave || shot(w, "close-ask-readonly.png")
      answer!(w, :cancel)
    end
  finally
    chmod(a, 0o644)
  end
  e.autosave = false
  close(w)
end

@testset "⌘S says why when a page can't be written, and the page keeps its changes" begin
  e, w, folder = window("a.md")
  said() = [(it.title, it.words) for it in K.TOASTS if it.key == :save]
  for save in (() -> key(w, Keys.s, cmd), () -> (e.autosave = true; K.left!(e); frames(w)))
    type!(e, w, "New ")
    mv(folder, folder * " gone")   # the page's folder goes, so there's nowhere to write it
    save()
    @test K.dirty(e.buf) && length(said()) == 1 && said()[1][1] == "Ladder couldn't save your changes"
    @test occursin("They're still in this window.", said()[1][2])
    save == first && shot(w, "save-failed.png")
    mv(folder * " gone", folder)
    save()
    @test !K.dirty(e.buf) && isempty(said()) && startswith(saved(joinpath(folder, "a.md")), "# New ")
  end
  e.autosave = false
  close(w)
end

@testset "with autosave on, a window saves its pages as it closes, and asks nothing" begin
  e, w, folder = window("a.md", "b.md")
  a, b = joinpath(folder, "a.md"), joinpath(folder, "b.md")
  e.autosave = true
  type!(e, w, "New ")
  K.open!(e, b); frames(w)
  type!(e, w, "Other ")
  @test K.closes!(e, w) && asked(w) === nothing
  @test saved(a) == "# New a.md" && saved(b) == "# Other b.md"
  close(w)
end

@testset "a page that ⌘S has nowhere to write isn't asked about" begin
  e, w, _ = window("a.md")
  K.show_no_file!(e); frames(w)
  @test K.closes!(e, w)
  close(w)
end

@testset "quitting closes each window, and one with changes asks and stays" begin
  e, w, folder = window("a.md")
  e2, w2, _ = window("b.md")
  e.autosave = e2.autosave = false
  type!(e2, w2, "New ")
  # On a Mac, ⌘Q is the app's own menu's, so no command of a window has it
  Sys.isapple() ? K.close_windows!() : key(w, Keys.q, Keys.ctrl)
  @test !(e in K.editors) && e2 in K.editors
  @test asked(w2) !== nothing
  @test Sys.isapple() == !haskey(K.COMMANDS, :quit)
  close(w2)
end
