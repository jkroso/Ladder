# Tests of D2 diagrams in Ladder: a `.d2` file, a `d2` block in a page, changes
# where the diagram is drawn, and exports. See d2/d2_view.jl. They click in a
# window that isn't on the screen. Run them with
# `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/d2_view_test.jl`. Set
# `LADDER_SHOTS` to a folder, and they save pictures of the diagrams there.

@use Test: @test, @testset
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl" px rect
@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid" => MM
@use "../main" => K
@use "./drive" drive

const tmp = mktempdir()
K.SETTINGS_FILE[] = joinpath(tmp, "settings")
const shots = get(ENV, "LADDER_SHOTS", "")

const SERVICES = """
# Checkout services

The orders queue takes !`rps = 120` requests a second at the busiest time of day.

## Services

```d2
direction: right
customer: Customer {shape: person}
cloud: AWS {
  api: API {shape: hexagon}
  queue: Orders {shape: queue}
  worker: Worker {style.multiple: true}
  db: Postgres {shape: cylinder}
  api -> queue: \${rps} req/s
  queue -> worker
  worker -> db: write
  api -> db: read {style.stroke-dash: 3}
}
customer -> cloud.api: HTTPS

```

## What each service connects to

```filter
from: Services
```

## Sizes

```sheet
Workers =   ceil(diagram.connections / 2)
```
"""

@testset "it's built in" begin
  @test K.BLOCKS["d2"] === K.D2View
  @test haskey(MM.KINDS, "d2") && haskey(MM.EDITORS, "d2")
  @test K.isdiagram("a -> b"; language="d2") && !K.isdiagram("a -> {"; language="d2")
  name, lines, _ = K.block_insert(K.D2View)
  @test name == "D2 diagram" && lines[1] == "```d2" && lines[end] == "```"
  # Its names are its own, so none of them is a method of one of Ladder's functions
  for f in (K.d2_diagram, K.d2_values, K.d2_summary, K.d2_part_line, K.read_d2!, K.write_d2!, K.undo_d2!)
    @test parentmodule(f) === parentmodule(K.D2View)
  end
end

@testset "a .d2 file" begin
  path = joinpath(tmp, "checkout.d2")
  cp(joinpath(@__DIR__, "..", "pages", "checkout.d2"), path)
  o = FS.File(path)
  @test o isa K.D2File && K.has_file_view(o) && K.entry_icon(o) == "diagram-2"
  b = K.look(path)
  @test b.view == :file && K.file_views(b) == K.FILE_VIEWS
  @test !K.shows_lock(K.build_editor(path), o)

  notes = String[]
  @test K.file_preview(K.Breadcrumb(), o, s -> push!(notes, s)) !== nothing && occursin("shapes", notes[1])

  e = K.build_editor(path)
  w = Window(e, size=(1100px, 760px))
  (; frames, click, key, typed, shot) = drive(w, frames=3, latest=true)
  frames()
  v = K.active_d2(e)
  @test v isa K.D2View && v.path == path
  m = K.d2_diagram(v)
  @test m !== nothing && m.editing && m.made !== nothing && !(m.made[2] isa Exception)
  isempty(shots) || shot("d2-file")

  # A change where it's drawn goes into the file at once, and ⌘Z takes it back
  was = read(path, String)
  MM.change!(m, MM.editor(m).reword(m.code, :box, "web", "Storefront"))
  frames()
  @test occursin("web: Storefront", read(path, String))
  K.focus(m); key(Keys.z, Keys.cmd)
  @test read(path, String) == was && occursin("Web app", v.code)
  key(Keys.z, Keys.cmd, Keys.shft)
  @test occursin("web: Storefront", read(path, String))
  K.undo_d2!(v)
  @test read(path, String) == was
  # A change that another app makes shows
  sleep(0.01); write(path, was * "extra: From an agent\n")
  frames()
  @test occursin("From an agent", v.code)
  write(path, was); frames()

  # ⌘E shows the text, with the caret on the line of what's selected
  m.picked = (:box, "cloud.db")
  K.show_d2_code!(v)
  @test e.buf.view == :text && occursin("db: Postgres", e.buf.lines[e.buf.caret[1]])
  K.file_level!(e, :file)
  @test e.buf.view == :file

  # A change where it's drawn is a step that ⌘Z takes back in the file's text, and a change to the text is one in the diagram
  empty!(v.undo); empty!(v.redo)
  MM.change!(m, MM.editor(m).reword(m.code, :box, "web", "Storefront"))
  frames()
  K.file_level!(e, :text)
  @test length(e.buf.undo) == 1 && any(l -> occursin("web: Storefront", l), e.buf.lines)
  K.undo!(e.buf)
  @test join(e.buf.lines, "\n") == was && occursin("web", e.buf.lines[e.buf.caret[1]])
  K.redo!(e.buf)
  i = findfirst(l -> occursin("web: Storefront", l), e.buf.lines)
  K.edit!(e.buf, (i, 0), (i, 0), " ")
  K.file_level!(e, :file); frames()
  @test length(v.undo) == 2 && w.focus === e
  key(Keys.z, Keys.cmd); key(Keys.z, Keys.cmd); frames()
  @test read(path, String) == was && length(v.redo) == 2
  key(Keys.z, Keys.cmd, Keys.shft); frames()
  @test occursin("web: Storefront", read(path, String))
  K.undo_d2!(v); frames()

  # Exports. A window that isn't on the screen has no panel to ask where, so it writes nothing.
  @test K.export_diagram!(v, :svg, w) === nothing
  svg = K.export_diagram!(v, :svg, w; dest=joinpath(tmp, "out.svg"))
  png = K.export_diagram!(v, :png, w; dest=joinpath(tmp, "out.png"))
  @test occursin("<svg", read(svg, String)) && read(png)[2:4] == b"PNG"
  @test K.works_here(e, Val(:export_d2_svg)) && K.works_here(e, Val(:export_d2_png))
  close(w)
end

@testset "a d2 block in a page" begin
  page = joinpath(tmp, "services.md")
  write(page, SERVICES)
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 900px))
  (; frames, shot) = drive(w, frames=3, latest=true)
  frames(); frames()
  v = e.nodes[(:block, "d2", page, 1)]
  @test v isa K.D2View && occursin("customer", v.code)
  r = rect(v)
  @test r !== nothing && r.width <= e.width + 1px
  # The page's sum gives the line its words
  sleep(1.1); frames()
  @test get(v.given, "rps", "") == "120"
  made = K.d2_diagram(v).made[2]
  @test any(it -> hasproperty(it, :text) && it.text == "120 req/s", made.items)
  isempty(shots) || shot("d2-block")

  # The table of shapes goes to the filter block, and the counts to the sheet
  fv = e.nodes[(:block, K.FILTER, page, 1)]
  d, s = K.filter_shown!(fv)
  @test isempty(d.problem)
  table = K.filter_table(d, s)
  @test table[1] == ["Name", "Label", "Shape", "Container", "Links in", "Links out"] && length(table) == 6
  vals, _ = K.page_values(e)
  @test haskey(vals, "diagram")

  # A change where it's drawn is written into the block's lines
  m = K.d2_diagram(v)
  MM.change!(m, MM.editor(m).reword(m.code, :box, "cloud.db", "Aurora"))
  frames()
  @test any(l -> occursin("db: Aurora", l), e.buf.lines)
  K.undo!(e.buf); frames()
  @test any(l -> occursin("db: Postgres", l), e.buf.lines)

  # The page as HTML has the diagram as SVG
  @test occursin("<svg", K.d2_html(e, v))
  # The button that makes it fill the window is beside its top right corner, as other blocks' are, not in its bar
  @test K.fills(e)[objectid(v)].what == (:block, v) && !haskey(v.parts, (:button, :full))
  # It fills the window and goes back
  K.act!(v, :full, w); frames()
  @test v.full && K.full_block(e) === v
  K.act!(v, :full, w); frames()
  @test !v.full
  close(w)
end
