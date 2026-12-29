# Tests that an agent gets the functions of what a `view` block shows of its
# file, like a circuit's board, as it gets those of any block: `offered` in
# agent/session.jl. And that a block that sleeps behind its picture is told of,
# and wakes when the agent's code asks for the page's parts: `wake_parts!`.
# No real agent runs: the test calls the code as the agent's tool would, from a
# thread of its own, while the window draws its frames.
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/embed_agent_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../agent/repl" => Repls
@use "../agent/for_agents" => Offer
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" px SemanticUI describe rect Box width background
@use Colors: RGBA
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.AGENT_LOOKS[] = joinpath(dir, "looks")
K.SLEEP_FOLDER[] = joinpath(dir, "cache")

# A file whose view has functions for an agent and takes long to start, as a board has and does
const LampFile = FS.File{:lampthing}
const STARTS = Ref(0)
const READY = Ref(true)
@def mutable struct LampView <: SemanticUI
  path::String = ""
  on::Bool = false
end
"What an agent calls. It's a module of its own, as the sandbox lets the agent's code use all of it."
module Lamps
  switch!(l) = (l.on = !l.on)
end
describe(::LampView) = Box(K.width(grow=K.grow), K.height(120px), background(RGBA(0.2, 0.5, 0.3, 1.0)), K.label("a lamp", 12px))
K.has_file_view(::LampFile) = true
K.file_embed(v, o::LampFile) = (STARTS[] += 1; LampView(path=string(o.path)))
K.embed_costly(::LampView) = true
K.embed_waits(::LampView) = !READY[]
K.embed_ready(::LampView) = READY[]
Offer.about(::LampView) = "A lamp is on or off."
Offer.status(l::LampView) = "The lamp $(basename(l.path)) is $(l.on ? "on" : "off")."
Offer.tools(::LampView) = [Offer.Tool(Lamps.switch!, "switch!(shown)", "Turn it on or off.")]

put(name, text) = (p = joinpath(dir, name); write(p, text); p)
put("a.lampthing", "a\n"); put("b.lampthing", "b\n"); put("notes.txt", "Only words.\n")
const one = put("one.md", "# One\n\n```view\na.lampthing\n```\n\nWords.\n")
const two = put("two.md", "# Two\n\n```view\na.lampthing\n```\n\nWords.\n\n```view\n\nb.lampthing\n```\n\nMore words.\n")
const low = put("low.md", "# Low\n\n" * join(("Line $i of words." for i in 1:80), "\n\n") * "\n\n```view\nb.lampthing\n```\n")
const plain = put("plain.md", "# Plain\n\n```view\nnotes.txt\n```\n")

const windows = Any[]
open_page(path) = begin
  e = K.build_editor(path)
  w = Window(e, size=(900px, 700px))
  push!(windows, w)
  (e, drive(w, latest=true).frames)
end

"Draw frames until `f()` is true, for `limit` seconds at the most"
until(f, frames; limit=20) = begin
  from = time()
  while time() - from < limit
    frames(1)
    f() && return true
    sleep(0.01)
  end
  false
end

"A session whose page is that of `e`"
session(e) = (s = K.AgentSession(agent="Codex", dir=dir); K.works_on!(s, () -> e); s)

"What `code` comes to for the agent of `s`, from a thread of its own while the window draws"
run(s, frames, code) = begin
  t = Threads.@spawn Repls.run_code($(s.repl), $code)
  @test until(() -> istaskdone(t), frames; limit=40)
  fetch(t)
end

sleeper(e, n=1) = K.sleeper(e, "view", n)

"Draw the page of `e` until each of its `n` blocks has a note in the cache folder, so that it sleeps when it opens again"
noted(e, frames, n) = until(() -> all(k -> isfile(K.note_path(e.buf.path, "view", k, K.picture_look(e))), 1:n), frames)

const was_async = K.CALC_ASYNC[]
K.CALC_ASYNC[] = true
try

@testset "a page whose one part is a file in a view block gives the agent what the block shows" begin
  e, frames = open_page(one)
  @test until(() -> K.agent_shown(e) isa LampView, frames)
  l = K.agent_shown(e)
  @test l === e.nodes[(:block, "view", one, 1)].parts[:embed][2]
  s = session(e)
  @test occursin("<ladder-guide>\nA lamp is on or off.", K.guide_once!(s, e))
  @test occursin("The lamp a.lampthing is off.", K.page_context(e)[2]) && !occursin("saved picture", K.page_context(e)[2])
  @test run(s, frames, "switch!(shown); shown.on") == ("true", false)
  @test l.on
  @test noted(e, frames, 1)
  K.close!(s)
end

@testset "a page with two such blocks gives both, by the names of their files, and the one with the caret in it" begin
  e, frames = open_page(two)
  @test until(() -> (x = K.agent_shown(e); x isa Offer.Page && length(x.parts) == 2), frames)
  page = K.agent_shown(e)
  @test [basename(x.path) for x in page.parts] == ["a.lampthing", "b.lampthing"]
  @test occursin("1. `parts(shown)[1]`: a LampView of a.lampthing\n2. `parts(shown)[2]`: a LampView of b.lampthing", Offer.status(page))
  s = session(e)
  @test run(s, frames, "switch!(parts(shown)[2]); [p.on for p in parts(shown)]") == ("2-element Vector{Bool}:\n 0\n 1", false)
  e.buf.caret = (11, 0)     # on the second block's own line
  @test K.agent_shown(e) === page.parts[2]
  e.buf.caret = (1, 0)
  @test K.agent_shown(e) isa Offer.Page
  @test noted(e, frames, 2)
  K.close!(s)
end

@testset "a file with no functions is the agent's to change, and what it's told says so" begin
  e, frames = open_page(plain)
  frames(5)
  @test K.agent_shown(e) === nothing && K.asleep_told(e) == ""
  @test occursin("change that file too with your own tools", Offer.guide(K.agent_shown(e)))
  s = session(e)
  brief = K.session_brief(s)
  @test occursin("change it with your own tools, and the page shows the change", brief) && !occursin("never by reading or changing its file", brief)
  K.close!(s)
end

@testset "a block that sleeps is told of, and wakes when the agent's code asks for the page's parts" begin
  before = STARTS[]
  e, frames = open_page(two)
  @test until(() -> sleeper(e, 1) !== nothing && sleeper(e, 2) !== nothing, frames)
  @test K.agent_shown(e) === nothing
  told = K.page_context(e)[2]
  @test occursin("- line 3: a.lampthing\n- line 9: b.lampthing", told) && occursin("`guide(shown)` starts them", told)
  s = session(e)
  # Code that asks for nothing of the page wakes nothing
  @test run(s, frames, "1 + 1") == ("2", false)
  @test sleeper(e, 1).wake == :none && STARTS[] == before
  said, failed = run(s, frames, "guide(shown)")
  @test !failed && occursin("A lamp is on or off.", said) && occursin("a LampView of b.lampthing", said)
  @test STARTS[] == before + 2
  @test K.asleep_told(e) == ""
  @test run(s, frames, "switch!(parts(shown)[1]); parts(shown)[1].on") == ("true", false)
  K.close!(s)
end

@testset "a block below the window wakes for the agent too" begin
  e0, frames0 = open_page(low)
  @test until(() -> K.agent_shown(e0) isa LampView, frames0)
  @test noted(e0, frames0, 1)
  e, frames = open_page(low)
  @test until(() -> sleeper(e) !== nothing, frames)
  s = session(e)
  @test run(s, frames, "switch!(shown); shown.on") == ("true", false)
  K.close!(s)
end

@testset "the agent's code doesn't wait for ever for a block that never gets ready" begin
  READY[] = false
  K.WAKE_MOST[] = 0.5
  e, frames = open_page(one)
  @test until(() -> sleeper(e) !== nothing, frames)
  s = session(e)
  from = time()
  @test run(s, frames, "switch!(shown); shown.on") == ("true", false)
  @test 0.4 < time() - from < 10
  # It waited once. The next piece of code runs at once.
  from = time()
  @test run(s, frames, "shown.on") == ("true", false)
  @test time() - from < 0.4
  K.close!(s)
end

finally
  K.CALC_ASYNC[] = was_async
  rm(dir; recursive=true, force=true)
end
