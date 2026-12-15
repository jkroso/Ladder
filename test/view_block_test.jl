# Tests for the `view` block of main.jl: another file, a folder or a page of
# the web, shown as it is in a document, with a button that goes to it. Run
# them with `julia -O0 --project=. test/view_block_test.jl`. They draw in a
# window that isn't on the screen, and ask the web for nothing. Set
# `LADDER_SHOTS` to a folder, and they save a picture of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "../blocks/sheet" properties_at
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use GeometryBasics: Vec2
@use "./drive" drive middle

# The files beside the document are on the Mac, so what stands in for `curl` gets nothing
K.WEB_GETTER[] = (address, file, about) -> () -> false

const dir = mktempdir()
const page = joinpath(dir, "views.md")
const html = joinpath(dir, "model.html")
const picture = joinpath(dir, "roof.png")
const table = joinpath(dir, "costs.csv")
const notes = joinpath(dir, "notes.md")
const folder = joinpath(dir, "parts")
cp(joinpath(K.pages_dir[], "photos", "3 roof.png"), picture)
write(html, """
<body style="margin:0"><p id=out style="margin:0;height:40px">no sums</p>
<script>
  window.clicks = 0
  addEventListener('click', () => clicks++)
  addEventListener('sums', () => { document.getElementById('out').textContent = ladder.shown.span + ' wide' })
</script></body>
""")
write(table, "Part,Cost\nWing,200\nBody,450\n")
write(notes, "# Notes\n\nA few words about the wing.\n")
mkpath(folder)
write(joinpath(folder, "wing.txt"), "The wing")
write(joinpath(folder, "body.txt"), "The body")
write(page, """
# Views

The wing spans !`span = 70m`.

```view
model.html
```

```view
roof.png
```

```view
costs.csv
```

```view
notes.md
```

```view
parts
```

```view
gone.pdf
```

```view
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 2600px))
const (; frames, at, press, release, click, shot) = drive(w, frames=3)
frames()
view(n) = e.nodes[(:block, K.VIEW_BLOCK, page, n)]

"The button beside the top right corner of the `n`th view, which shows while the mouse is over the view"
go_button(n) = (at(middle(rect(view(n)))); K.fills(e)[objectid(view(n))].button)
"Go back to the document, as ⌘⌥← does, and let it lay its blocks out again"
back!() = (K.go_back!(e); frames(); @test e.buf.path == page)
"Wait until the page of the browser `b` has come and its scripts have run"
settle(b) = for _ in 1:200
  frames(1)
  b.view.live !== nothing && !K.Browsers.loading(b) && break
  sleep(0.02)
end
live(b, code) = K.Browsers.Live.evaluate(b.view.live, code)

@testset "each kind of file shows as it is" begin
  @test [view(n).target for n in 1:7] == [html, picture, table, notes, folder, joinpath(dir, "gone.pdf"), ""]
  # An HTML file shows its page, and its scripts get the document's sums
  b = view(1).browser
  settle(b)
  frames()
  @test K.view_web(view(1)) && b.shown == "file://" * html && live(b, "ladder.sums.span") == 70
  @test live(b, "document.getElementById('out').textContent") == "70m wide"
  # A picture, a CSV file and a Markdown page show as they do under a path
  @test view(2).crumb.viewer === nothing && rect(view(2)) !== nothing && !K.view_web(view(2))
  @test view(3).crumb.text isa K.FileTable && length(view(3).crumb.text.rows) == 3
  @test view(4).crumb.text isa K.FilePage
  # A folder shows its files
  @test sort(collect(keys(view(5).crumb.entries))) == [joinpath(folder, "body.txt"), joinpath(folder, "wing.txt")]
  # Each view that shows a file has a button that goes to it. A file that isn't there, and an empty block, have none.
  @test [haskey(K.fills(e), objectid(view(n))) for n in 1:7] == [true, true, true, true, true, false, false]
  @test K.fills(e)[objectid(view(2))].what == (:go, picture)
  # A page from a web server shows it as code
  @test K.known_lang(K.VIEW_BLOCK)
  @test !K.dirty(e.buf)
  shot("view-block.png")
end

@testset "the line under a CSV file's headings reaches both sides of its view, with their words in the middle of the row" begin
  file = joinpath(dir, "window.png")
  save_png(file, w)
  ps = pixels(file)
  k = size(ps, 2) / K.num(K.window_size(e)[1])   # the picture's pixels to a px of the window
  rgb(x, y) = (p = ps[round(Int, y * k), round(Int, x * k)]; (Int(p >> 16 & 0xff), Int(p >> 8 & 0xff), Int(p & 0xff)))
  near(a, b) = all(abs.(a .- b) .<= 3)
  line = round.(Int, 255 .* Float64.((K.colours.line.r, K.colours.line.g, K.colours.line.b)))
  r = rect(view(3))
  left, right, top = K.num(r.left), K.num(r.left + r.width), K.num(r.top)
  # The line under the row of names reaches near the right side of the view, past the last column's words
  under = [y for y in top+4:0.5:top+60 if near(rgb(right - 24, y), line)]
  @test !isempty(under)
  # Its word, "Part", is as far from the top of the row as from the line under it. The line is the last px of the row.
  bottom = isempty(under) ? top : first(under)
  row_top = bottom + 1 - K.num(K.ROW_H)
  ink = [y for y in row_top:0.5:bottom-0.5 if any(x -> sum(rgb(x, y)) < 450, left+20:0.5:left+60)]
  @test !isempty(ink) && abs((first(ink) - row_top) - (bottom - last(ink))) <= 1.5
end

@testset "the button beside a view goes to its file" begin
  button = go_button(2)
  @test button !== nothing
  # The picture in the view has no button of its own: the view's button stands for it
  inner = get(K.fills(e), objectid(view(2).crumb), nothing)
  @test inner !== nothing && inner.button === nothing
  click(middle(rect(button)))
  @test e.buf.path == picture
  back!()
  # A click on a file of a folder goes to it
  click(middle(rect(view(5).crumb.entries[joinpath(folder, "wing.txt")])))
  @test e.buf.path == joinpath(folder, "wing.txt")
  back!()
  # A click with ⌘ held on a view opens nothing: the button goes to the file
  click(middle(rect(view(4))), Keys.cmd)
  @test e.buf.path == page
end

@testset "an HTML file that the view goes to keeps the sums" begin
  b = view(1).browser
  settle(b)
  # A click on the page is the page's, and the document stays
  click(middle(rect(b)))
  @test live(b, "clicks") == 1 && e.buf.path == page
  click(middle(rect(go_button(1))))
  @test e.buf.path == html && K.html_shown(e)
  there = K.html_browser(K.html_part(e))
  settle(there)
  frames()
  @test live(there, "ladder.sums.span") == 70 && live(there, "document.getElementById('out').textContent") == "70m wide"
  back!()
  # The file opened another way gets no sums
  K.show_path!(e, html)
  frames()
  again = K.html_browser(K.html_part(e))
  settle(again)
  frames()
  @test again !== there && live(again, "typeof ladder") == "undefined"
  back!()
end

@testset "the first button makes what a view shows fill the window" begin
  # A picture and a page have something to fill the window with. A table, a page of Markdown and a folder have only
  # the button that goes to the file.
  @test K.fills(e)[objectid(view(1))].also == (:node, view(1).browser)
  @test K.fills(e)[objectid(view(2))].also[1] == :picture
  @test all(n -> K.fills(e)[objectid(view(n))].also === nothing, 3:5)
  go_button(2)
  click(middle(rect(K.fills(e)[objectid(view(2))].expand)))
  @test K.zooming(e) !== nothing && K.zooming(e).what[1] == :picture && e.buf.path == page
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test K.zooming(e) === nothing
  # A page of the web has all of the window under the top bar, and the keyboard. The document stays where it is.
  b = view(1).browser
  go_button(1)
  click(middle(rect(K.fills(e)[objectid(view(1))].expand)))
  @test K.zooming(e) !== nothing && K.zooming(e).what == (:node, b) && e.buf.path == page && w.focus === b
  r = rect(b)
  @test (r.left, r.top, r.width, r.height) == (0px, K.TOPBAR_H, 1000px, 2600px - K.TOPBAR_H)
  @test K.page_takes(view(1), nothing)
  @test !any(b -> b isa K.PlanButton && rect(b) !== nothing, values(K.zooming(e).parts))
  haskey(ENV, "LADDER_SHOTS") && save_png(joinpath(ENV["LADDER_SHOTS"], "view-page-full.png"), w)
  # It still has the document's sums there, and Esc puts it back in the document
  @test live(b, "ladder.sums.span") == 70
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test K.zooming(e) === nothing && rect(b).width < 1000px && rect(b).top > K.TOPBAR_H
end

@testset "an empty view shows the file that's written in it" begin
  K.write_block!(view(7), K.VIEW_BLOCK, ["costs.csv"])
  frames()
  @test view(7).target == table && haskey(K.fills(e), objectid(view(7))) && view(7).crumb.text isa K.FileTable
end

@testset "a line `aspect:` sets the shape of a page and of a model" begin
  @test K.aspect_of("16:9") ≈ 16 / 9 && K.aspect_of("16/9") ≈ 16 / 9 && K.aspect_of("2") == 2 && K.aspect_of("1.5") == 1.5
  @test K.aspect_of("wide") == 0 && K.aspect_of("0:1") == 0 && K.aspect_of("2:0") == 0
  # A setting is no name of a file, and a line of a page's HTML is no setting
  @test K.view_parts(["model.glb", "aspect: 2:1"]) == (source=["model.glb"], settings=["aspect: 2:1"])
  @test K.view_parts(["aspect: 3", "<p>", "aspect: 1", "</p>"]) == (source=["<p>", "aspect: 1", "</p>"], settings=["aspect: 3"])
  cp(joinpath(K.pages_dir[], "satellite.glb"), joinpath(dir, "model.glb"))
  write(joinpath(dir, "page.html"), "<p>A page</p>")
  shapes = joinpath(dir, "shapes.md")
  write(shapes, "```view\nmodel.glb\naspect: 2:1\n```\n\n```view\naspect: 16/9\nmodel.glb\n```\n\n```view\npage.html\naspect: 4\n```\n\n```view\nmodel.glb\n```\n")
  e3 = K.build_editor(shapes)
  w3 = Window(e3, size=(900px, 1600px))
  foreach(_ -> frame(w3), 1:3)
  v3(n) = e3.nodes[(:block, K.VIEW_BLOCK, shapes, n)]
  wide, tall, html, plain = v3(1), v3(2), v3(3), v3(4)
  @test wide.aspect == 2 && tall.aspect ≈ 16 / 9 && html.aspect == 4 && plain.aspect == 0
  # The viewer's frame and the rounding to a whole pixel take up to 3 pixels from the shape
  r = rect(wide.crumb.viewer)
  @test abs(r.height - r.width / 2) <= 3px
  r = rect(tall.crumb.viewer)
  @test abs(r.height - r.width * 9 / 16) <= 3px
  # A page is as tall as its shape says, whatever it shows
  b = html.browser
  @test b !== nothing && abs(b.high - b.wide / 4) <= 3px
  # With no such line, a model is as tall as it always was
  @test plain.crumb.viewer.height == K.MODEL_HEIGHT
  # Take the line away, and the model is that tall again
  i = findfirst(==("aspect: 2:1"), e3.buf.lines)
  K.edit!(e3.buf, (i, 0), (i, length(e3.buf.lines[i])), "", typing=true)
  # The caret leaves the block, so the page shows the view again and not its lines
  e3.buf.caret = e3.buf.anchor = (length(e3.buf.lines), 0)
  foreach(_ -> frame(w3), 1:3)
  @test wide.aspect == 0 && wide.crumb.viewer.height == K.MODEL_HEIGHT
end

@testset "a SolidCraft design gives its bodies' properties to sheets" begin
  props = (
    mass_g = 78390.57,
    volume_mm3 = 2.988904e7,
    area_mm2 = 1.564525e6,
    size_mm = (2000.0, 75.0, 200.0),
    bodies = [
      (name = "Concrete Sleeper", mass_g = 73008.6, volume_mm3 = 2.920344e7, area_mm2 = 1.29674e6, density_g_cm3 = 2.5, material = "Concrete (46 MPa)", size_mm = (2000.0, 75.0, 200.0)),
      (name = "Left Mount", mass_g = 506.43, volume_mm3 = 64513.0, area_mm2 = 24595.7, density_g_cm3 = 7.85, material = "Steel (Grade 300)", size_mm = (46.0, 38.0, 150.0)),
      (name = "Left Mount", mass_g = 506.43, volume_mm3 = 64513.0, area_mm2 = 24595.7, density_g_cm3 = 7.85, material = "Steel (Grade 300)", size_mm = (46.0, 38.0, 150.0)),
      (name = "End", mass_g = 12.5, volume_mm3 = 400.0, area_mm2 = 50.0, density_g_cm3 = nothing, material = nothing, size_mm = nothing),
    ],
    materials = [
      (name = "Concrete (46 MPa)", mass_g = 73008.6, volume_mm3 = 2.920344e7, area_mm2 = 1.29674e6, density_g_cm3 = 2.5,
       young_modulus_pa = 3.53e10, poisson_ratio = 0.2, yield_strength_pa = nothing, tensile_strength_pa = 2.44e6,
       compressive_strength_pa = 4.6e7, thermal_conductivity_w_m_k = 1.7, specific_heat_j_kg_k = 880.0,
       thermal_expansion_per_k = 1.0e-5, color = "#b6b3aa", designation = "AS 3600 46 MPa Precast Concrete"),
      (name = "Steel (Grade 300)", mass_g = 1012.86, volume_mm3 = 129026.0, area_mm2 = 49191.4, density_g_cm3 = 7.85,
       young_modulus_pa = 2.0e11, poisson_ratio = 0.3, yield_strength_pa = 3.2e8, tensile_strength_pa = 4.4e8,
       compressive_strength_pa = nothing, thermal_conductivity_w_m_k = 50.0, specific_heat_j_kg_k = 490.0,
       thermal_expansion_per_k = 1.17e-5, color = nothing, designation = nothing),
    ],
  )
  given = K.design_names("sleeper", props)
  rows = [
    ("Total", "sleeper.mass"),
    ("Concrete vol", "sleeper.bodies.concrete_sleeper.volume in litre"),
    ("Concrete mass", "sleeper.bodies.concrete_sleeper.mass"),
    ("Concrete rho", "sleeper.bodies.concrete_sleeper.density"),
    ("Concrete mat", "sleeper.bodies.concrete_sleeper.material"),
    ("Sleeper len", "sleeper.bodies.concrete_sleeper.size.x"),
    ("Mount 1", "sleeper.bodies.left_mount.mass"),
    ("Mount 2", "sleeper.bodies.left_mount_2.volume"),
    ("Keyword body", "sleeper.bodies.body_end.volume"),
    ("Body count", "length(sleeper.bodies)"),
    ("Sum mass", "sum(b.mass for b in sleeper.bodies) in kg"),
    ("Mat concrete E", "sleeper.materials.concrete_46_mpa.young_modulus"),
    ("Mat concrete fc", "sleeper.materials.concrete_46_mpa.compressive_strength"),
    ("Mat concrete k", "sleeper.materials.concrete_46_mpa.thermal_conductivity"),
    ("Mat steel mass", "sleeper.materials.steel_grade_300.mass"),
    ("Mat steel fy", "sleeper.materials.steel_grade_300.yield_strength"),
  ]
  res = K.tally(rows; given)
  @test all(r -> !r.failed, res)
  @test res[1].text == "78.391kg"
  @test res[2].text == "29.203litre"
  @test res[3].text == "73.009kg"
  @test res[4].text == "2,500kg/m³"
  @test res[5].text == "\"Concrete (46 MPa)\""
  @test res[6].text == "2,000mm"
  @test res[7].text == "506.43g"
  @test res[8].text == "64.513ml"
  @test res[9].text == "400μl"
  @test res[10].text == "4"
  @test res[11].text == "74.0344kg"
  @test res[12].text == "35.3GPa"
  @test res[13].text == "46MPa"
  @test res[14].text == "1.7W/m·K"
  @test res[15].text == "1.0129kg"
  @test res[16].text == "320MPa"
  # Dot completion walks through sleeper -> bodies / materials -> item -> its fields
  @test properties_at(rows, 1, ["sleeper"]; given) == ["mass", "volume", "area", "size", "bodies", "materials"]
  @test properties_at(rows, 1, ["sleeper", "bodies"]; given) == ["concrete_sleeper", "left_mount", "left_mount_2", "body_end"]
  @test properties_at(rows, 1, ["sleeper", "bodies", "concrete_sleeper"]; given) == ["name", "mass", "volume", "area", "density", "material", "size"]
  @test properties_at(rows, 1, ["sleeper", "bodies", "concrete_sleeper", "size"]; given) == ["x", "y", "z"]
  @test properties_at(rows, 1, ["sleeper", "materials"]; given) == ["concrete_46_mpa", "steel_grade_300"]
  @test "young_modulus" in properties_at(rows, 1, ["sleeper", "materials", "concrete_46_mpa"]; given)
  @test "yield_strength" in properties_at(rows, 1, ["sleeper", "materials", "steel_grade_300"]; given)
  # A single-body, single-material design still produces valid 1-element NamedTuples
  one = K.design_names("part", (mass_g = 100.0, volume_mm3 = nothing, area_mm2 = nothing, size_mm = nothing,
                                bodies = [(name = "Only", mass_g = 100.0, volume_mm3 = nothing, area_mm2 = nothing, density_g_cm3 = nothing, material = "Steel", size_mm = nothing)],
                                materials = [(name = "Steel", mass_g = 100.0, volume_mm3 = nothing, area_mm2 = nothing, density_g_cm3 = 7.85,
                                              young_modulus_pa = nothing, poisson_ratio = nothing, yield_strength_pa = nothing, tensile_strength_pa = nothing,
                                              compressive_strength_pa = nothing, thermal_conductivity_w_m_k = nothing, specific_heat_j_kg_k = nothing,
                                              thermal_expansion_per_k = nothing, color = nothing, designation = nothing)]))
  one_res = K.tally([("M", "part.bodies.only.mass"), ("Rho", "part.materials.steel.density")]; given=one)
  @test !one_res[1].failed && one_res[1].text == "100g"
  @test !one_res[2].failed && one_res[2].text == "7,850kg/m³"
end

@testset "a SolidCraft design takes the numbers of the page's sheets and of its sums" begin
  sums(text; design="bracket.sc") = begin
    path = joinpath(dir, "numbers-$(hash(text)).md")
    write(path, text)
    e4 = K.build_editor(path)
    w4 = Window(e4, size=(900px, 700px))
    foreach(_ -> frame(w4), 1:3)
    (e4, w4, K.design_sums(e4, joinpath(dir, design)))
  end
  e4, w4, got = sums("# Sizes\n\nIt's !`deep = 30mm` deep.\n\n```sheet\nWire standoff = 2mm\nTwice = 2wire_standoff\nName = \"Left\"\n```\n")
  @test got["wire_standoff"] ≈ 0.002 && got["twice"] ≈ 0.004 && got["deep"] ≈ 0.03 && got["name"] == "Left"
  # Frames with no change give the same numbers, and a row that changes gives others
  @test K.design_sums(e4, joinpath(dir, "bracket.sc")) === got
  i = findfirst(startswith("Wire standoff"), e4.buf.lines)
  K.edit!(e4.buf, (i, 16), (i, 17), "5", typing=true)
  foreach(_ -> frame(w4), 1:3)
  now = K.design_sums(e4, joinpath(dir, "bracket.sc"))
  @test now["wire_standoff"] ≈ 0.005 && now["twice"] ≈ 0.01
  # The lower one of a row and a sum with one name counts
  @test sums("!`high = 1m`\n\n```sheet\nhigh = 2m\n```\n")[3]["high"] == 2
  @test sums("```sheet\nhigh = 2m\n```\n\n!`high = 1m`\n")[3]["high"] == 1
  # A row that goes by what the design itself gives the page would change the design for ever, so that design doesn't get it
  text = "```sheet\nbracket mass = 100g\nwall = bracket_mass / 50g * 1mm\nbracket width = 40mm\n```\n"
  own, other = sums(text)[3], sums(text; design="lid.sc")[3]
  @test !haskey(own, "wall") && !haskey(own, "bracket_mass") && own["bracket_width"] ≈ 0.04
  @test other["wall"] ≈ 0.002
end

@testset "a design's parameter with capital letters takes the row of its name" begin
  changes(sums, names...) = K.Designs.Designs.changes([(name=n, unit="mm", expr="1 mm") for n in names], Dict{String,Any}(sums...))
  # A sheet knows its row `Width` as `width`
  @test changes(("width" => 0.04,), "Width") == Dict("Width" => "40 mm")
  # A sum in a line of text keeps its capitals, and comes first
  @test changes(("width" => 0.04, "Width" => 0.05), "Width") == Dict("Width" => "50 mm")
  # `d` isn't the number of `D` in a design that has both
  @test changes(("d" => 0.04,), "D", "d") == Dict("d" => "40 mm")
end

@testset "view block caches design properties version and closes browser" begin
  path = joinpath(dir, "props-cache.md")
  sc = joinpath(dir, "box.sc")
  write(path, "# Cache\n\n```view\nbox.sc\n```\n")
  e5 = K.build_editor(path)
  v = K.block_view(e5, K.VIEW_BLOCK, 1)
  v.target = sc
  v.source = ["box.sc"]
  dv = K.Designs.DesignView(path=sc, readonly=true)
  m = dv.model = K.Designs.Designs.Model(sc)
  v.crumb = K.Breadcrumb(viewer=dv)
  @test K.block_names_version(K.ViewBlock, e5, 1) == UInt(0)
  m.properties = K.Designs.Designs.JSON.Object(
    "total" => K.Designs.Designs.JSON.Object("mass_g" => 50.0),
    "bodies" => Any[K.Designs.Designs.JSON.Object("name" => "Box", "mass_g" => 50.0)],
  )
  h1 = K.block_names_version(K.ViewBlock, e5, 1)
  @test h1 != UInt(0) && haskey(v.parts, :design_props_ver)
  @test K.block_names_version(K.ViewBlock, e5, 1) == h1
  m.properties = K.Designs.Designs.JSON.Object(
    "total" => K.Designs.Designs.JSON.Object("mass_g" => 99.0),
    "bodies" => Any[K.Designs.Designs.JSON.Object("name" => "Box", "mass_g" => 99.0)],
  )
  h2 = K.block_names_version(K.ViewBlock, e5, 1)
  @test h2 != UInt(0) && h2 != h1
  # block_close! clears v.browser
  v.browser = K.Browsers.Browser()
  K.block_close!(v)
  @test v.browser === nothing && isempty(v.parts)
end
