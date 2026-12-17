# Tests for what a page of text gives an agent's Julia code: the parts of the
# page that have functions (`Offer.Page` in agent/for_agents.jl, `page_parts`
# in agent/session.jl), and the SolidCraft design of a `view` block, which the
# agent works on with no window (`Held` in cad/agent.jl). Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/page_parts_test.jl`. No real agent
# runs: the test calls the code as the agent's tool would. The design's checks
# need SolidCraft.app on this Mac.

@use Test: @test, @testset
@use "../main" => K
@use "../agent/repl" => Repls
@use "../agent/for_agents" => Offer
@use "../cad/engine" => Engines
@use "../cad/agent" => DesignTools
@use "github.com/jkroso/JSON.jl" => JSON

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.AGENT_LOOKS[] = joinpath(dir, "looks")

"Two kinds of thing that a page could hold, each with a function called `switch!`"
module Lamps
  mutable struct Lamp
    on::Bool
  end
  switch!(l::Lamp) = (l.on = !l.on)
end
module Bells
  mutable struct Bell
    rung::Int
  end
  switch!(b::Bell) = (b.rung += 1)
  ring!(b::Bell) = (b.rung += 10)
end
Offer.title(::Lamps.Lamp) = "a lamp"
Offer.about(::Lamps.Lamp) = "A lamp is on or off."
Offer.tools(::Lamps.Lamp) = [Offer.Tool(Lamps.switch!, "switch!(shown)", "Turn it on or off.")]
Offer.about(::Bells.Bell) = "A bell counts its rings."
Offer.tools(::Bells.Bell) = [Offer.Tool(Bells.switch!, "switch!(shown)", "Ring it once."), Offer.Tool(Bells.ring!, "ring!(shown)", "Ring it ten times.")]

@testset "A page lists its parts, says what each kind is once, and gives the code every part's functions" begin
  lamp, bell, other = Lamps.Lamp(false), Bells.Bell(0), Lamps.Lamp(true)
  page = Offer.Page("/a/page.md", Any[lamp, bell, other])
  said = Offer.guide(page)
  @test occursin("The window shows the page /a/page.md, which is text", said)
  @test occursin("1. `parts(shown)[1]`: a lamp\n2. `parts(shown)[2]`: a Bell\n3. `parts(shown)[3]`: a lamp", said)
  @test occursin("Parts 1 and 3:\n\nA lamp is on or off.", said) && occursin("Part 2:\n\nA bell counts its rings.", said)
  @test count("A lamp is on or off.", said) == 1
  @test occursin("These parts of the page have functions", Offer.status(page)) && occursin("2. `parts(shown)[2]`: a Bell", Offer.status(page))
  # The page's own function, then each function of its parts once
  @test [nameof(t.f) for t in Offer.tools(page)] == [:parts, :switch!, :switch!, :ring!]
  # In the code, a name that two kinds have goes to the function that takes the part
  r = Repls.Repl("Test", dir; shown=() -> page)
  @test Repls.run_code(r, "switch!(parts(shown)[1]); switch!(parts(shown)[2]); ring!(parts(shown)[2]); length(parts(shown))") == ("3", false)
  @test lamp.on && bell.rung == 11 && other.on
  said, failed = Repls.run_code(r, "switch!(3)")
  @test failed && occursin("MethodError", said)
  Repls.close!(r)
end

const page = joinpath(dir, "page.md")
const file = joinpath(dir, "block.sc")
write(page, "# A page\n\nWords of the page.\n\n```view\n\nblock.sc\naspect: 16:9\n```\n\nMore words.\n\n```view\nnotes.pdf\n```\n")
const e = K.build_editor(page)
part() = K.agent_shown(e).parts[1]

@testset "A page of text is its parts for an agent: the design of each view block, and nothing for plain text" begin
  shown = K.agent_shown(e)
  @test shown isa Offer.Page && shown.path == page && length(shown.parts) == 1
  d = shown.parts[1]
  @test d isa DesignTools.Held && d.path == file && d.engine === nothing
  # The same design each time, so that what isn't saved stays
  @test part() === d
  # A design whose file isn't there yet is a part too: the agent makes it
  @test occursin("the SolidCraft design block.sc", Offer.status(shown)) && occursin("isn't made yet", Offer.status(shown))
  plain = joinpath(dir, "plain.md")
  write(plain, "# Plain\n\nOnly words, and a block that shows no design.\n\n```view\nnotes.pdf\n```\n")
  @test K.agent_shown(K.build_editor(plain)) === nothing
  # A session is told of the page's parts once, and each message lists them
  s = K.AgentSession(agent="Claude", dir=dir)
  K.repl!(s)
  told = K.guide_once!(s, e)
  @test occursin("<ladder-guide>\nThe window shows the page $page", told)
  @test occursin("`save!(d)`", told) && occursin("`picture(d, view=\"iso\")`", told) && occursin("To make a new design", told)
  @test K.guide_once!(s, e) == ""
  # The agent is told to do sums with the tool, and that a number of a computation is a Number in the page, not text
  @test occursin("Do your sums with this tool", K.session_brief(s)) && occursin("make it a real number and not text: a `Number`", K.session_brief(s))
  @test occursin("A number that no computation uses can be text.", K.session_brief(s))
  @test occursin("`parts(shown)` gives those parts", K.session_brief(s))
  @test occursin("`guide(shown)` lists it", Offer.guide(nothing))
  K.close!(s)
end

if !Engines.available()
  @info "SolidCraft isn't on this Mac, so the checks of a design are skipped."
else
  @testset "An agent makes the design of a view block with no window, looks at it and saves it" begin
    r = Repls.Repl("Test", dir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)
    run(code) = Repls.run_code(r, code)
    try
      @test run("d = parts(shown)[1]; bodies(d)") == ("String[]", false)
      @test part().engine !== nothing
      said, failed = run("run!(d, \"parameters.add\"; name=\"tall\", expression=\"10 mm\"); run!(d, \"solid.box\"; length=\"40 mm\", width=\"20 mm\", height=\"tall\", name=\"Block\"); bodies(d)")
      @test !failed && occursin("1-element Vector{String}", said)
      @test run("b = body(d, only(bodies(d))); (isapprox(b[\"volume_mm3\"], 8000, rtol=1e-4), b[\"mass_g\"] > 0)") == ("(true, true)", false)
      @test run("[s[\"name\"] for s in steps(d)]") == ("1-element Vector{String}:\n \"Block\"", false)
      @test run("only(p[\"name\"] for p in parameters(d) if p[\"name\"] == \"tall\")") == ("tall", false)
      # One of SolidCraft's commands, found by a word, and what it takes
      found, failed = run("fillets = commands(d, \"fillet\"); length(fillets)")
      @test !failed && parse(Int, found) >= 1
      @test first(run("any(startswith(\"solid.fillet\"), fillets)")) == "true"
      @test !last(run("about = command(d, \"solid.fillet\"); nothing"))
      # A command that SolidCraft can't do says why
      said, failed = run("run!(d, \"solid.fillet\"; edges=[[500, 500, 500]], radius=\"2 mm\")")
      @test failed && !isempty(said)
      # A picture of the design as the program has it, where an agent's program may read it
      shot, failed = run("picture(d)")
      @test !failed && isfile(shot) && startswith(shot, K.agent_looks()) && endswith(shot, ".png") && filesize(shot) > 5_000
      haskey(ENV, "LADDER_SHOTS") && cp(shot, joinpath(ENV["LADDER_SHOTS"], "held-design.png"), force=true)
      # Nothing is in the file until the agent saves
      @test !isfile(file)
      said, failed = run("save!(d)")
      @test !failed && isfile(file) && occursin(file, said)
      @test !occursin("isn't made yet", Offer.status(K.agent_shown(e)))
      # A change, taken back, and a change that's forgotten
      @test run("set!(d, \"tall\", \"25 mm\"); run!(d, \"solid.box\"; length=\"5 mm\", width=\"5 mm\", height=\"5 mm\", name=\"Small\"); length(steps(d))") == ("2", false)
      @test run("undo!(d); length(steps(d))") == ("1", false)
      @test run("redo!(d); length(steps(d))") == ("2", false)
      @test run("revert!(d); length(steps(d))") == ("1", false)
      @test first(run("only(p[\"expression\"] for p in parameters(d) if p[\"name\"] == \"tall\")")) == "10 mm"
      # Another program changes the file: the agent's design is read again, since it held nothing of its own
      let other = Engines.start(file)
        Engines.ask(other, "solid.box", JSON.Object("length" => "8 mm", "width" => "8 mm", "height" => "8 mm", "name" => "Outside"))
        sleep(1.1)   # so that the file's time changes
        Engines.ask(other, "file.save", JSON.Object("path" => file))
        Engines.stop!(other)
      end
      @test run("[s[\"name\"] for s in steps(d)]") == ("2-element Vector{String}:\n \"Block\"\n \"Outside\"", false)
      # The design again from nothing, saved over the file
      @test run("clear!(d); (length(steps(d)), length(bodies(d)))") == ("(0, 0)", false)
      said, failed = run("run!(d, \"solid.box\"; length=\"3 mm\", width=\"3 mm\", height=\"3 mm\", name=\"Again\"); save!(d); revert!(d); [s[\"name\"] for s in steps(d)]")
      @test (said, failed) == ("1-element Vector{String}:\n \"Again\"", false)
    finally
      DesignTools.stop!(part())
      Repls.close!(r)
    end
  end

  @testset "An agent builds the design of a view block with one TypeScript program, and reads SolidCraft's guides" begin
    r = Repls.Repl("Test", dir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)
    run(code) = Repls.run_code(r, code)
    try
      @test !last(run("d = parts(shown)[1]; clear!(d); nothing"))
      program = """
        const L = 80, W = 50, T = 6;
        solid.box({length: L, width: W, height: T, name: "Plate"}, {expect: {bodies: 1, volume_mm3: L * W * T}});
        for (let i = 0; i < 3; i++) solid.hole({position: [20 + 20 * i, 25, T], diameter: 4, name: `Hole\${i + 1}`});
        console.log("holes", inspect.holes({}).holes.length);
        inspect.measure({}).total.volume_mm3
        """
      said, failed = run("r = script!(d, $(repr(program))); (round(Int, r[\"value\"]), r[\"output\"], length(r[\"steps\"]))")
      @test !failed && said == "($(round(Int, 80 * 50 * 6 - 3 * π * 2^2 * 6)), \"holes 3\", 4)"
      @test run("[s[\"name\"] for s in steps(d)]") == ("4-element Vector{String}:\n \"Plate\"\n \"Hole1\"\n \"Hole2\"\n \"Hole3\"", false)
      # A program that goes wrong says where, and leaves nothing of itself
      said, failed = run("script!(d, \"solid.box({length: 5, width: 5, height: 5});\\nsolid.box({length: 5, width: 5, height: 5}, {expect: {bodies: 7}});\")")
      @test failed && occursin("line 2", said) && occursin("bodies: measured", said) && occursin("the design is as it was", said)
      @test run("length(steps(d))") == ("4", false)
      # A trial measures, and takes its steps back
      said, failed = run("r = script!(d, \"solid.cylinder({diameter: 5, height: 5, base: [100, 0, 0]}); 1\"; dry_run=true); (r[\"value\"], length(steps(d)))")
      @test (said, failed) == ("(1.0, 4)", false)
      # The types of a command, and SolidCraft's guide to programs
      said, failed = run("t = script_types(d, \"solid.box\"); (occursin(\"box(\", t), length(t) < 100_000)")
      @test (said, failed) == ("(true, true)", false)
      said, failed = run("occursin(\"run_script\", reference(d, \"code-mode.md\"))")
      @test (said, failed) == ("true", false)
      said, failed = run("length(reference(d)) > 1000")
      @test (said, failed) == ("true", false)
      @test occursin("script!(d, source; dry_run=false)", Offer.guide(K.agent_shown(e)))
    finally
      DesignTools.stop!(part())
      Repls.close!(r)
    end
  end

  @testset "The program of a design that isn't used ends, unless it holds changes that aren't saved" begin
    r = Repls.Repl("Test", dir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)
    d = part()
    was = DesignTools.REST[]
    DesignTools.REST[] = 0.6
    "Wait until `f()` is true, for `limit` seconds at the most"
    until(f; limit=20) = begin
      from = time()
      while time() - from < limit
        f() && return true
        sleep(0.05)
      end
      false
    end
    try
      @test !last(Repls.run_code(r, "d = parts(shown)[1]; bodies(d)")) && d.engine !== nothing
      @test until(() -> d.engine === nothing)
      # With a change that isn't saved, it stays
      @test !last(Repls.run_code(r, "run!(d, \"solid.box\"; length=\"2 mm\", width=\"2 mm\", height=\"2 mm\"); nothing"))
      sleep(2)
      @test d.engine !== nothing && isempty(d.engine.stopped)
      # And ends once the change is saved
      @test !last(Repls.run_code(r, "save!(d)"))
      @test until(() -> d.engine === nothing)
    finally
      DesignTools.REST[] = was
      DesignTools.stop!(d)
      Repls.close!(r)
    end
  end
end
