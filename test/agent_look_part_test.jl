# Tests that an agent sees any part of its page with `look(place)`, while your
# view of the page stays where it is: see "an agent's own view of its page" in
# agent/session.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/agent_look_part_test.jl`. No real
# agent runs: the test calls the code as the agent's tool would, from a thread
# of its own, while the window draws its frames.

@use Test: @test, @testset
@use "../main" => K
@use "../agent/repl" => Repls
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" window_of px SemanticUI ConcreteRect
@use "github.com/jkroso/UI.jl/Interface/draw" index_rects!
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.AGENT_LOOKS[] = joinpath(dir, "looks")
K.trasher[] = p -> (rm(p, recursive=true); true)
K.SESSION_COMMAND[] = `sh -c 'cat > /dev/null'`   # a program that stays and says nothing, like an agent that thinks for long

put(name, text) = (path = joinpath(dir, name); write(path, text); path)

# A page that's many windows long: words, then a part far down with a sketch, then a table that's taller than a window
const words = join(("Paragraph $i of the page, which no window shows whole." for i in 1:70), "\n\n")
const rows = join(("| Part $i | $(i * 3) mm |" for i in 1:90), "\n")
const long = put("long.md", "# Long\n\n$words\n\n## The far part\n\nWords over the drawing.\n\n```sketch\nbox 10,10 80,60\n```\n\n## The table\n\n| Name | Size |\n|---|---|\n$rows\n\n## The end\n\nThe last words of the page.\n")
const other = put("other.md", "# Other\n\nNothing of the agent's is here.\n")
const site = put("site.html", "<!doctype html><title>Counter</title><body><p>A page of HTML.</p></body>")

const lines = split(read(long, String), '\n')
line_of(text) = findfirst(==(text), lines)

const e = K.build_editor(long)
const w = Window(e, size=(1100px, 800px))
push!(K.editors, e)
const (; frames) = drive(w, latest=true)
frames(3)

"Draw frames until `f()` is true, for `limit` seconds at the most"
until(f; limit=20) = begin
  from = time()
  while time() - from < limit
    frames(1)
    f() && return true
    sleep(0.01)
  end
  false
end

"The agent of the tab that shows: its pane, with a session whose agent has a turn"
agent!() = begin
  K.agent_mode(e) || K.agent_mode!(e)
  frames(2)
  p = K.agent_pane(e)
  K.session!(p, e)
  p.session.busy = true
  p
end

"What the code `code` comes to for the agent of the pane `p`, from a thread of its own while the window draws"
run(p, code) = begin
  K.beside!(p.session, p)
  t = Threads.@spawn Repls.run_code($(p.session.repl), $code)
  @test until(() -> istaskdone(t); limit=60)
  fetch(t)
end

"The picture's file and what the agent was told of it, from what `look(place)` came to"
seen(said) = (parts = split(said, '\n'); (String(last(parts)), join(parts[1:end-1], "\n")))

"Keep the picture at `path` under `name`, when the test is asked for its pictures"
keep(path, name) = (haskey(ENV, "LADDER_SHOTS") && cp(path, joinpath(ENV["LADDER_SHOTS"], name), force=true); nothing)

"The components that the last frame of the window has"
shows() = (index = IdDict{SemanticUI,ConcreteRect}(); index_rects!(index, K.scene(w)); collect(keys(index)))

const p = agent!()

@testset "A picture from a place of the agent's own, while your view stays where it is" begin
  offset, shown = e.scroll.offset, e.shown
  @test offset == 0px && first(shown) == 1
  far = line_of("## The far part")
  said, failed = run(p, "look(\"the far part\")")
  @test !failed
  path, told = seen(said)
  @test isfile(path) && startswith(path, K.agent_looks()) && endswith(path, ".png") && filesize(path) > 5_000
  @test startswith(told, "The picture shows lines $far to ") && occursin("`look(", told)
  keep(path, "far.png")
  # Your page is where it was, and the window's last frame is of your view
  @test e.scroll.offset == offset && e.shown == shown
  @test any(x -> x isa K.Heading && x.first == 1, shows())
  @test !any(x -> x isa K.Heading && x.first == far, shows())
  # A line's number names the same place
  was = read(path)
  again, failed = run(p, "look($far)")
  @test !failed && seen(again) == (path, told) && read(path) == was
  # Another place gives another picture, in the same file
  top, failed = run(p, "look(1)")
  @test !failed && first(seen(top)) == path && read(path) != was
  @test startswith(last(seen(top)), "The picture shows lines 1 to ")
  keep(path, "top.png")
  @test e.scroll.offset == offset && e.shown == shown
  # `look()` is still the window, with the page where you have it
  whole, failed = run(p, "look()")
  @test !failed && isfile(whole) && whole != path
end

@testset "The page's end, and a part that's taller than the picture" begin
  said, failed = run(p, "look(\"The end\")")
  @test !failed && occursin("down to the page's end", last(seen(said)))
  keep(first(seen(said)), "end.png")
  table = line_of("| Name | Size |")
  said, failed = run(p, "look($table)")
  path, told = seen(said)
  @test !failed && startswith(told, "The part at lines $table to $(table + 91) is taller than the picture")
  keep(path, "table.png")
  more = match(r"`(look\(\d+, down=\d+\))`", told)
  @test more !== nothing
  was = read(path)
  said, failed = run(p, String(more[1]))
  @test !failed && read(path) != was
  keep(path, "table more.png")
  @test e.scroll.offset == 0px
end

@testset "A place that the page hasn't got" begin
  said, failed = run(p, "look(100000)")
  @test failed && occursin("so it has no line 100000", said)
  said, failed = run(p, "look(\"words that no line has\")")
  @test failed && occursin("No line of the page has the words", said)
  @test e.scroll.offset == 0px
end

@testset "While you scroll or look at another tab, the picture is the same" begin
  far = line_of("## The far part")
  path, _ = seen(first(run(p, "look($far)")))
  was = read(path)
  # You scroll down a little: the agent's picture doesn't follow you
  e.scroll.offset = 300px; frames(2)
  @test first(e.shown) > 1
  shown = e.shown
  said, failed = run(p, "look($far)")
  @test !failed && read(first(seen(said))) == was
  @test e.scroll.offset == 300px && e.shown == shown
  # You go to another tab: the page is behind the window, and the agent still sees its far part
  K.open!(e, other); frames(3)
  h = K.tab_editor(p)
  @test h !== e && h.buf.path == long && e.buf.path == other
  said, failed = run(p, "look($far)")
  behind, told = seen(said)
  @test !failed && isfile(behind) && behind != path && startswith(told, "The picture shows lines $far to ")
  keep(behind, "behind.png")
  @test e.buf.path == other && all(x -> window_of(x) === w, shows())
  K.open!(e, long); frames(3)
  @test K.tab_editor(p) === e
end

@testset "A page that isn't lines of text has no place to look from" begin
  K.open!(e, site); frames(3)
  q = agent!()
  said, failed = run(q, "look(1)")
  @test failed && occursin("isn't lines of text", said)
  whole, failed = run(q, "look()")
  @test !failed && isfile(whole)
end
