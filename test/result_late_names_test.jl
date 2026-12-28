# A `view` block of a file that gives the page its value late, as a circuit does
# once tscircuit has compiled it, and a `result` block under it that uses the
# value. The block runs before the value comes, and must run again when it does.
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/result_late_names_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" px SemanticUI describe
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window
@use "./drive" drive

# A file that gives the page the value VALUE, by its name, once READY is true
const LateFile = FS.File{:latecircuit}
const READY = Ref(false)
const VALUE = Ref("")
# While true, the file's view says that it still works until READY, as a board does while its compiler makes it
const SAYS = Ref(false)

@def mutable struct LateEmbed <: SemanticUI
  path::String = ""
end
describe(d::LateEmbed) = K.Box(K.label("a board", 12px))
K.has_file_view(::LateFile) = true
K.file_embed(v, o::LateFile) = LateEmbed(path=string(o.path))
K.embed_names(d::LateEmbed, stem) = READY[] ? [(stem, VALUE[])] : Tuple{String,String}[]
K.embed_names_version(d::LateEmbed) = READY[] ? UInt(2) : UInt(1)
K.embed_waits(d::LateEmbed) = SAYS[] && !READY[]
K.embed_will_give(d::LateEmbed, stem) = [stem]

"Draw frames until the page's run is done, or for `limit` seconds"
settle(e, frames; limit=60) = begin
  t = time()
  while time() - t < limit
    frames(1)
    K.page_busy(e) || return true
    sleep(0.01)
  end
  false
end

"What the sum `code` of the page of `e` shows, or nothing while it has nothing"
shows(e, code) = (x = get(e.nodes, (:inline, e.buf.path, code, 1), nothing); x isa Tuple ? x[1] : x)

"The `result` block of `text`, under a `view` of a board that gives the page `value` once READY is true, before and after it does"
board_page(text, value) = begin
  READY[] = false
  VALUE[] = value
  dir = mktempdir()
  write(joinpath(dir, "board.latecircuit"), "a board\n")
  page = joinpath(dir, "cost.md")
  write(page, "# Cost\n\n```view\nboard.latecircuit\n```\n\n" * text)
  e = K.build_editor(page)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, latest=true)
  settle(e, frames); frames(3)
  before = e.nodes[(:block, "result", page, 1)].fault
  READY[] = true
  K.redraw_in!(e, 0)
  for _ in 1:3
    settle(e, frames); frames(5)
  end
  (e, before, e.nodes[(:block, "result", page, 1)])
end

const was_async = K.CALC_ASYNC[]
K.CALC_ASYNC[] = true
try

@testset "a result block runs again when a view above it gives the name it uses" begin
  e, before, v = board_page("""
  ```result
  total = sum(board.qty)
  total
  ```

  So !`twice = total * 2`.
  """, "(qty = [3, 4],)")
  @test occursin("UndefVarError: `board` not defined", before)
  @test isempty(v.fault) && v.ready
  @test shows(e, "twice = total * 2") == "14"
end

# The value of a circuit has a field `bom`, and LED Downlight (no camera).md made
# its own `bom` from it. The value was left out of the block's names, as a name
# that uses `bom`, and the block said `can_downlight_no_camera` wasn't defined.
@testset "a result block gets a value that has a field of the name the block makes" begin
  e, before, v = board_page("""
  ```result
  total = sum(board.qty)
  total
  ```

  So !`twice = total * 2`.
  """, "(qty = [3, 4], total = 99)")
  @test occursin("UndefVarError: `board` not defined", before)
  @test isempty(v.fault) && v.ready
  @test shows(e, "twice = total * 2") == "14"
end

# A board says that it still works while its compiler makes it, and which name
# it will give. The block waits for it, and so does a sum that uses a name that
# the block gives, so neither shows an error while the page opens.
@testset "a result block and the sums under it wait for a view above that still works" begin
  READY[] = false
  SAYS[] = true
  VALUE[] = "(qty = [3, 4],)"
  try
    dir = mktempdir()
    write(joinpath(dir, "board.latecircuit"), "a board\n")
    page = joinpath(dir, "cost.md")
    write(page, """
    # Cost

    ```view
    board.latecircuit
    ```

    We need !`lights = 3` lights.

    ```result
    total = sum(board.qty)
    total
    ```

    So !`twice = total * 2`.
    """)
    e = K.build_editor(page)
    w = Window(e, size=(900px, 700px))
    (; frames) = drive(w, latest=true)
    key = (:block, "result", page, 1)
    faults, sums = String[], Any[]
    t = time()
    while time() - t < 3
      frames(1)
      v = get(e.nodes, key, nothing)
      v isa K.ResultBlock && !isempty(v.fault) && push!(faults, v.fault)
      push!(sums, shows(e, "twice = total * 2"))
      sleep(0.01)
    end
    v = e.nodes[key]
    # It waits for the board, and says so
    @test isempty(faults)
    @test !v.ready && K.waits_for(e, "result", 1) == :board
    @test K.page_busy(e)
    # The sum under it waits too, and shows no error
    @test !any(x -> x isa AbstractString && occursin("not defined", x), sums)
    @test shows(e, "twice = total * 2") in (nothing, "…")
    # A sum between them that uses neither name doesn't wait
    @test shows(e, "lights = 3") == "3"
    READY[] = true
    K.redraw_in!(e, 0)
    for _ in 1:3
      settle(e, frames); frames(5)
    end
    @test isempty(faults)
    @test isempty(v.fault) && v.ready && K.waits_for(e, "result", 1) === nothing
    @test shows(e, "twice = total * 2") == "14"
  finally
    SAYS[] = false
  end
end

@testset "the names that code uses are not its field names" begin
  uses = parentmodule(K.page_values).code_uses
  @test uses("(width = 81mm, bom = rows)") == Set(["mm", "rows"])
  @test uses("(; bom = rows)") == Set(["rows"])
  @test uses("DataFrame(qty = [3], parts = names)") == Set(["dataframe", "names"])
  @test uses("bom.parts * USD") == Set(["bom", "usd"])
  @test uses("Turns * 2") == Set(["turns"])
  # A row that uses a name with a space is no Julia code: its words are found in its text
  @test uses("Living width * 2") === nothing
end

finally
  K.CALC_ASYNC[] = was_async
end
