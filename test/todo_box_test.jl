# The tick of a done to-do item is in the middle of its box. UI.jl leaves a
# child at the top left of its box when centring would move it 1px or less,
# and the tick was only about 0.7px smaller than its box on each side.
# Run it with `test/hot test/todo_box_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive num

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "todo.md")
write(page, "# To do\n\n- [x] Done\n- [ ] Not done\n")

const e = K.build_editor(page)
const w = Window(e, size=(800px, 400px))
const (; frames) = drive(w)
frames(4)

"Each rectangle the last frame drew for `test`, with the rectangle of its parent"
drawn(test) = (out = []; walk(x, up) = (test(x.from) && push!(out, (x, up)); hasproperty(x, :children) && foreach(k -> walk(k, x), x.children)); walk(scene(w), nothing); out)
middle(r) = (num(r.left) + num(r.width) / 2, num(r.top) + num(r.height) / 2)

@testset "The tick is in the middle of its box" begin
  # The box of the done item is the only square in the page's accent colour, and the tick is the box's one child
  boxes = drawn(n -> n isa Box && n.background.color == K.colours.accent && n.radius != Radius())
  @test length(boxes) == 1
  box = only(boxes)[1]
  @test num(box.width) ≈ num(box.height)
  tick = box
  while length(tick.children) == 1 && hasproperty(only(tick.children), :children); tick = only(tick.children) end
  @test tick !== box && isempty(tick.children)
  @test num(tick.width) > num(box.width) / 2
  @test all(abs.(middle(tick) .- middle(box)) .< 0.1)
end
