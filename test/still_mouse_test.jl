# Tests that a window rests while the mouse is still. A block of a page can be
# made anew on each frame, as one with a sum or a tick box in it is on a page
# that also shows a diagram. It's still the block that the mouse was over, so
# the window has no reason to draw again. See `make_block` in page/page_draw.jl
# and `same` in UI.jl. Run them with
# `julia -O0 --project=. test/still_mouse_test.jl`. They use a window that
# isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/draw" => Draw

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

const PAGE = """
# Heading

A paragraph with a sum, `2m + 30cm`, in it.

- [ ] One thing
- [x] Another

> A quote with `1 + 1` in it

| Name | Area |
|------|------|
| Kitchen | 12 |
| Hall | 7.5 |

```mermaid
graph LR
  A[Start] --> B{Choose} --> C[End]
```

```julia
sum(1:10)
```
"""

"The parts under the mouse of the window `w`, from the innermost out"
under(w) = copy(get(Draw._hovered, objectid(w), []))

"True when the parts under the mouse are the same ones after another frame"
rests(w) = begin
  frame(w); frame(w)
  was = under(w)
  frame(w)
  now = under(w)
  !isempty(was) && length(was) == length(now) && all(k -> Draw.same(was[k], now[k]), eachindex(was))
end

@testset "a window rests while the mouse is still over a block of a page that also has a diagram" begin
  path = joinpath(dir, "page.md")
  write(path, PAGE)
  e = K.build_editor(path)
  e.right = false
  w = Window(e, size=(900px, 1100px))
  frame(w); frame(w)
  for start in ("# Heading", "A paragraph", "- [ ] One", "> A quote", "| Kitchen", "```mermaid", "sum(1:10)")
    it = K.item(e, findfirst(startswith(start), e.buf.lines))
    for across in (40px, 200px)
      w.mouse = Draw.Vec2(e.origin[1] + across, e.origin[2] + e.scroll.offset + it.top + it.tall / 2)
      @testset "$start, $across from the left" begin
        @test rests(w)
      end
    end
  end
end
exit(0)
