# The menu of a right-click on a page of the web, and on a picture or a model that fills the window
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease Keys onkey
@use "github.com/jkroso/UI.jl" px rect
@use "./drive.jl" drive
@use Test: @testset, @test
@use "../web/browser" => Browsers
@use "../main.jl" => K

const dir = realpath(mktempdir())
write(joinpath(dir, "cube.scad"), "cube(10);\n")
write(joinpath(dir, "page.md"), "# T\n\n```web\n<p><a href=\"https://example.com/plan\">The plan of the house</a></p>\n```\n\nThe end.\n\n```mermaid\ngraph LR\nA --> B\n```\n")
const e = K.build_editor(joinpath(dir, "page.md"))
const w = Window(e, size=(1100px, 900px))
const (; frames, at, key) = drive(w, frames=3, latest=true)
frames(5)
right_click(p) = (at(p); w.keys |= Keys.mouse_right; onkey(w, KeyPress{Keys.mouse_right}(0, w)); w.keys ⊻= Keys.mouse_right; onkey(w, KeyRelease{Keys.mouse_right}(0, w)); frames())
words() = K.menu_words(K.open_menu(w))
first_node(T) = first(v for v in values(e.nodes) if v isa T)

@testset "the menu of a page of the web, and of what fills the window" begin
  b = first(v for v in values(e.nodes) if hasproperty(v, :browser) && v.browser isa Browsers.Browser).browser
  for _ in 1:100
    b.view.page === nothing || break
    sleep(0.05); frames()
  end
  r = rect(b)
  spot = first((x, y) for y in 2:4:K.num(r.height), x in 4:8:200 if (at((K.num(r.left) + x, K.num(r.top) + y)); p = Browsers.point(b); p !== nothing && Browsers.link_at(b, p...) !== nothing))
  right_click((K.num(r.left) + spot[1], K.num(r.top) + spot[2]))
  @test words()[1:3] == ["Open Link", "Open Link in Browser", "Copy Link"]
  @test "Reload" in words() && "Delete Block" in words()
  K.close_menu!(w)

  d = first(v for (k, v) in e.nodes if k isa Tuple && k[1] == :diagram)
  K.zoom_in!(e, (:diagram, first(k[2] for k in keys(e.nodes) if k isa Tuple && k[1] == :diagram)), d); frames()
  right_click((550, 450))
  @test words() == ["Back to the Page", "Zoom In", "Zoom Out", "Fit"]
  K.choose_item!(K.open_menu(w), "Back to the Page"); frames()
  @test K.zooming(e) === nothing
end
