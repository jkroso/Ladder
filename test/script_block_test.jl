# Tests for SolidCraft's code mode in Ladder: cad/script.jl (the words of a
# program that went wrong, and the page's numbers as names that a program can
# use), `script!` of cad/design.jl, and the `solidcraft` block of a page
# (cad/script_block.jl). Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/script_block_test.jl`. The checks
# that run a program need SolidCraft.app on this Mac. They draw in a window
# that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/script" => Scripts
@use "../cad/design" => Models
@use "../cad/engine" => Engines
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = realpath(mktempdir())
"The module of the block, for the functions that it doesn't export"
const SB = parentmodule(K.ScriptBlock)

@testset "A program takes the names that it uses from the page: not a field, a key, a string or a comment" begin
  code = """
    // the width of the plate, in a comment
    const T = 6;
    solid.box({length: width, width: 50, height: T, name: "Plate depth"});
    for (let i = 0; i < holes; i++) solid.hole({position: [plate.x + i, 0, T], diameter: d});
    console.log(`\${gap} mm`, 'more depth');
    """
  took = Scripts.takes(code)
  @test issubset(Set(["width", "holes", "plate", "d", "gap", "T"]), took)
  @test isdisjoint(took, Set(["x", "length", "name", "depth", "comment", "solid", "console", "const", "let", "for", "the", "mm"]))
  # The page's numbers go in front of the first line, so each line keeps its number
  @test Scripts.with_values("a", Dict()) == "a"
  said = Scripts.with_values("solid.box({length: width});\nwidth", Dict("width" => 40.0))
  @test count(==('\n'), said) == 1 && endswith(said, "solid.box({length: width});\nwidth") && occursin("{\"width\":40.0}", said)
  # A program gets a number, a list or an object of fields
  @test Scripts.js_value(3) === 3 && Scripts.js_value(2.5) === 2.5 && Scripts.js_value("Left") == "Left" && Scripts.js_value(Inf) === nothing
  @test Scripts.js_value((width=2.0, name="a")) == Dict("width" => 2.0, "name" => "a")
  @test Scripts.js_value([1, 2]) == [1, 2] && Scripts.js_value(sum) === nothing
end

@testset "What went wrong in a program, in words, with its line" begin
  said(text) = Scripts.said(text)
  command = """{"commands": 0, "error": {"column": 6, "line": 1, "message": "script failed: line 1, column 6: solid.box failed: invalid parameters for `solid.box`: unknown key `base`", "type": "command"}, "ok": false, "rolled_back": true}"""
  @test Scripts.failure_line(said(command)) == (1, "solid.box failed: invalid parameters for `solid.box`: unknown key `base`")
  @test Scripts.failure(said(command)) == "script failed: line 1, column 6: solid.box failed: invalid parameters for `solid.box`: unknown key `base` SolidCraft took back every step of the program, so the design is as it was before it."
  parse = """{"error": {"column": 5, "line": 2, "message": "script does not parse: line 2, column 5: Expected `)` but found `EOF`", "type": "compile"}, "rolled_back": true}"""
  @test Scripts.failure_line(said(parse)) == (2, "Expected `)` but found `EOF`")
  checked = """{"error": {"column": 11, "line": 2, "message": "script failed: line 2, column 11: CheckFailed: check failed: one is more than two", "type": "runtime"}, "rolled_back": true}"""
  @test Scripts.failure_line(said(checked)) == (2, "Check failed: one is more than two")
  expected = """{"error": {"kind": "expectation", "line": 1, "message": "step 1 (solid.box, line 1): the expectation does not hold: volume: measured 600, expected 999 (-39.94 %)", "type": "refused"}, "rolled_back": true}"""
  @test Scripts.failure_line(said(expected)) == (1, "solid.box: the expectation does not hold: volume: measured 600, expected 999 (-39.94 %)")
  stopped = """{"error": {"limit": "operations", "message": "script stopped: it ran more than 2000000000 operations (limit operations)", "type": "limit"}, "rolled_back": true}"""
  @test Scripts.failure_line(said(stopped)) == (0, "It ran more than 2000000000 operations (limit operations)")
  # A problem that isn't SolidCraft's answer is its own words
  @test Scripts.failure(said("skill_reference: missing required argument `skill`")) == "skill_reference: missing required argument `skill`"
end

if !Engines.available()
  @info "SolidCraft isn't on this Mac, so the checks that run a program are skipped."
else
  @testset "A program changes an open design in one step that ⌘Z takes back, and one that goes wrong leaves nothing" begin
    m = Models.open_design(joinpath(dir, "free.sc"))
    got = Ref{Any}(nothing)
    run(code; dry_run=false) = (got[] = nothing; Models.script!(m, code; dry_run, then=(a, w) -> (got[] = (a, w))); Models.settle!(m); got[])
    try
      said, words = run("solid.box({length: 10, width: 20, height: 3});\nsolid.box({length: 1, width: 1, height: 1, name: \"Small\"});\nconsole.log('two');\n2")
      @test words === nothing && said["value"] == 2 && said["output"] == "two" && length(said["steps"]) == 2
      @test length(Models.timeline(m)) == 2 && length(m.shapes) == 2
      Models.undo!(m); Models.settle!(m)
      @test isempty(Models.timeline(m)) && isempty(m.shapes)
      Models.redo!(m); Models.settle!(m)
      @test length(Models.timeline(m)) == 2
      # A program that goes wrong says where, and the design is as it was
      said, words = run("solid.box({length: 5, width: 5, height: 5});\nfoo(")
      @test said["error"]["line"] == 2 && occursin("line 2", words) && occursin("design is as it was", words) && m.said == words
      @test length(Models.timeline(m)) == 2
      # A trial measures each step, and takes them back
      said, words = run("solid.box({length: 5, width: 5, height: 5, name: \"Trial\"}); 7"; dry_run=true)
      @test words === nothing && said["value"] == 7 && said["steps"][1]["delta"]["added"] == ["Body3"]
      @test length(Models.timeline(m)) == 2
    finally
      Models.close!(m)
    end
  end

  const page = joinpath(dir, "plate.md")
  write(page, """
  # A plate

  It's !`width = 60mm` wide, with !`holes = 3` holes in it.

  ```solidcraft
  solid.box({length: width, width: 40, height: 5, name: "Plate"});
  for (let i = 0; i < holes; i++) solid.hole({position: [10 + 15 * i, 20, 5], diameter: 4});
  ```

  The end.
  """)
  const e = K.build_editor(page)
  const w = Window(e, size=(900px, 1100px))
  const (; frames, shot) = drive(w, frames=3)
  block() = e.nodes[(:block, K.SOLIDCRAFT, page, 1)]
  "The sides of the box round the design that the block shows, in mm"
  sides(v=block()) = (m = v.view.model; Models.bbox_size(get(m.properties, "total", Dict())["bbox"]))
  "Draw frames until `f()` is true, for `limit` seconds at the most"
  until(f; limit=60) = begin
    from = time()
    while time() - from < limit
      frames(1)
      (try f() catch; false end) && return true
      sleep(0.01)
    end
    false
  end
  "Put `new` in place of `old` in the page, where it first is"
  change!(old, new) = begin
    i = findfirst(contains(old), e.buf.lines)
    a = length(e.buf.lines[i][1:prevind(e.buf.lines[i], findfirst(old, e.buf.lines[i])[1])])
    K.edit!(e.buf, (i, a), (i, a + length(old)), new, typing=true)
    # A block shows its lines, and doesn't run, while the caret is in it
    e.buf.caret = e.buf.anchor = (1, 0)
    frames(2)
  end

  try
    @testset "A solidcraft block shows the design that its program makes with the page's numbers" begin
      # The first frames compile much of the page's code, which takes a while at -O0
      @test until(() -> block().view !== nothing && sides() !== nothing; limit=240)
      v = block()
      @test v.values == Dict("width" => 60.0, "holes" => 3) && isempty(v.fault)
      @test all(isapprox.(sides(), (60.0, 40.0, 5.0), atol=1e-6))
      @test length(Models.bodies(v.view.model)) == 1 && length(Models.timeline(v.view.model)) == 4
      # Nothing shows under the design. The button that writes it to a file is beside the block's top right corner,
      # under the one that makes the design fill the window.
      button = only(K.corner_buttons(v))
      @test button.action === :export && button.icon == "box-arrow-up"
      # Its lines have the colours of TypeScript, and the Insert menu has it
      highlight = parentmodule(K.register_language!)
      @test highlight.LANGUAGES["solidcraft"] === highlight.LANGUAGES["typescript"]
      @test K.block_insert("solidcraft")[1] == "SolidCraft design"
      # The block is the design, and its program is the level under it. Program on its ladder puts the caret in the
      # program, and Design selects the block, which then shows the design again.
      @test K.own_levels(v) && K.levels(v) == ("the design's program", "the design") && K.level(v) == 2
      K.level!(v, 1); frames(2)
      @test K.level(v) == 1 && e.buf.caret == (findfirst(startswith("solid.box"), e.buf.lines), 0)
      K.level!(v, 2); frames(2)
      @test K.level(v) == 2 && K.picked(e.buf) == K.block_lines(e.buf, K.SOLIDCRAFT, 1)
      e.buf.caret = e.buf.anchor = (1, 0)
      # A number of the page changes, and the design follows. The view stays, turned as it was.
      shown = v.view
      change!("60mm", "75mm")
      @test until(() -> sides()[1] ≈ 75.0)
      @test block().view === shown && block().values["width"] == 75.0
      # The design as a file to open in the editor, and as a file for a printer
      for name in ("plate.sc", "plate.stl")
        SB.export_design!(block(), joinpath(dir, name))
        @test until(() -> block().saving === nothing)
        @test isfile(joinpath(dir, name)) && filesize(joinpath(dir, name)) > 1000
      end
      saved = Models.open_design(joinpath(dir, "plate.sc"))
      Models.settle!(saved)
      @test length(Models.timeline(saved)) == 4 && all(isapprox.(Models.bbox_size(saved.properties["total"]["bbox"]), (75.0, 40.0, 5.0), atol=1e-6))
      Models.close!(saved)
      # A program that goes wrong leaves the design that showed, and says where and why
      change!("diameter: 4});", "diameter: 4});\ncheck(holes > 5, \"more than five holes\");")
      @test until(() -> !isempty(block().fault))
      @test block().line == 3 && block().fault == "Check failed: more than five holes"
      @test block().view === shown && sides()[1] ≈ 75.0
      # A red toast in the page's tab says it, and it stays until a run works again
      told = [it for it in K.toasts_in(e) if it.key == SB.fault_toast(block())]
      @test length(told) == 1 && told[1].kind === :error && told[1].title == "Line 3 of the design's program went wrong" &&
            told[1].words == "Check failed: more than five holes. The block shows the design that the program made before."
      shot("solidcraft-block")
      change!("holes > 5", "holes < 5")
      @test until(() -> isempty(block().fault))
      @test !any(it -> it.key == SB.fault_toast(block()), K.TOASTS)
      # The block's program ends with the block
      m = block().view.model
      K.block_close!(block())
      @test m.engine === nothing && block().view === nothing && isempty(block().room)
    end
  finally
    K.block_close!(block())
  end
end
