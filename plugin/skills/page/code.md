# Pages that use code

Read this file before you write a video, a kind of block of your own, a page that uses the values of another page, or a `result` block with more than a few lines of code.

## What can use which value

A page works its values out from the top down. A sum, a row of a sheet and the code of a `result` block can use only the names that a part above them gives. A name that comes only further down shows a red mark, and the error is that the name isn't defined. So put the numbers first, and what uses them under them.

These parts give names to what is under them:

| Part | The names that it gives |
|------|-------------------------|
| A sum in a line of text that starts with a name and `=` | That name. |
| A `sheet` | The name of each row. In a sheet, write it as it is, like `wall length`. In a sum and in Julia code, write `wall_length`. |
| A `result` block | Each name that its code gives a value, like `site = town()`. |
| A `julia` block | Each name of its code, but only after the user runs it with ⌘Return. |
| A `timelog` | Each task and each person, with the hours. |
| A `takeoff` | Each measure, by its name. |
| A `d2` block | `diagram.shapes`, `diagram.connections` and `diagram.containers`, which say how many the diagram has. |
| A `view` block of a SolidCraft design | The name of the file, like `bracket` for `bracket.sc`: `bracket.mass`, `bracket.volume`, `bracket.area` and `bracket.size`. |

- When two parts give the same name, the nearest one above counts.
- A SolidCraft design takes the numbers of the whole page, also those under it. So a picture of the design can be at the top of the page. What uses the design's mass goes under the design.
- A part that needs a value that isn't ready says so, like "Waiting for bracket…". That isn't an error.

## Values from another page

A row of a sheet can load another page, and use the values of its sheets and of its sums that have a name. When the other page changes, this page follows. Use it to keep each number in one place, like the prices that several quotes use.

```sheet
Prices = @use "./prices.md"
Paint = prices.paint_each * 3
```

- `@use "./prices.md" crew paint_each => each` on a row of its own takes the two values `crew` and `paint_each`, and calls the second one `each`.
- `@use "./prices.md"...` on a row of its own takes every value.
- The path starts at the page's folder. A name has a `_` for each space, all in small letters: the row `Paint each` is `paint_each`.
- The code of a `julia` block can load a page in the same way: `@use "./prices.md" => Prices`, then `Prices.paint_each`.
- A page that isn't open gives the values of its sheets and its sums. Its `julia` blocks don't run for this.
- Two pages can't load each other.

A row can also call a function of a Julia file: `Cost = @use("./solar.jl").route(2, 3)`.

## A video that code makes

A `result` block whose code comes to a `Video` shows a player. Ladder draws each frame as the video plays, so there is nothing to render first. Use it to explain something that moves or that is made in steps. The page's sums and sheet rows are in the code by their names, so the video follows a number that the user drags.

```result
Video((960px, 540px), axes=1s, wave=4s, rest=1s) do at
  x = at.wave * 2π * 2
  Column(child_gap=16px,
    Maths(raw"y = \sin x", size=40px, show=at.axes),
    Plane(x=(-0.5, 13), y=(-1.4, 1.4), width=840px, height=380px,
      Axes(draw=at.axes),
      Graph(sin, to=x, colour=:blue),
      Dot((x, sin(x)), show=at.axes)))
end
```

- **Steps.** `axes=1s, wave=4s` names the steps and says how long each is. A step starts when the one before it ends. `at.wave` goes from 0 to 1 during its step, and `at.time` is the time. `wave=early(4s, 0.5s)` starts a step half a second early.
- **No steps.** `Video((960px, 540px, 6s)) do t` gives the function the time. `over(t, 1s, 2s)` goes from 0 to 1 in the 2 seconds after the first second, with a gentle start and end. `ease=bezier(0.38, 0, 0.21, 1)` or `ease=identity` changes how it moves. `mix(a, b, x)` is the part `x` of the way from `a` to `b`, for numbers or points.
- **Parts.** The function gives any node of UI.jl, like a `Row`, a `Column`, a `Text` or a `Plane`. A `Plane` has numbers across and up, and draws these parts by them:
  - `Axes(x_name="Time", step=1)` and `Grid()`
  - `Graph(f)`, `Curve(t -> (cos(t), sin(t)), to=2π)`, `Area(f, from=0, to=2)` and `Bars(f, n=8, from=0, to=2)`
  - `Line((0, 0) => (1, 2))`, `Arrow((0, 0) => (1, 2))`, `Dot((1, 2))`, `Circle(at=(0, 0), r=1)` and `Polygon([(0, 0), (1, 0), (0, 1)], fill=:teal)`
  - `Label((1, 2), text="Speed")`, or `Label((1, 2), tex=raw"x^2")` for a formula
- **Settings of a part.** `colour`, `opacity`, the `width` of a line in pixels, and `dash=(8, 6)`. `draw` is how much of a line, a graph or the axes is drawn, from 0 to 1. `show` does the same for a dot, a label and `Maths`.
- **Colours.** `:white`, `:grey`, `:blue`, `:teal`, `:green`, `:yellow`, `:gold`, `:red`, `:purple`, `:pink`, `:brown`, or text like `"#58C4DD"`. The stage is dark.
- **Pieces.** `v[1.2s]` is one frame, and shows as a picture. `v[1s:5s]` is a shorter video. `[a b]` puts two side by side, `[a; b]` puts one over the other, and `[a;;; b]` plays one after the other. `reverse(v)` and `repeat(v, 3)` work too.
- **Files.** `write("wave.mp4", v)` writes the video, and `write("still.png", v[1.2s])` writes a frame. Do it only if the user asks for a file.

Look at a frame before you say that the video is done. If you can't see the page, ask the user what it shows.

### A 3D scene in a video

`Scene` is a part that Ladder renders with real light, on a Mac whose graphics card can trace rays. Its places are `(right, up, towards the viewer)`. It needs a shape and a light at least.

```result
Video((480px, 270px, 3s)) do t
  eye = mix((-2, 2, 6), (2, 2, 6), over(t, 0s, 3s))
  clay = Material((0.2, 0.4, 0.36), roughness=0.4, coat=0.4)
  slate = Material((0.03, 0.04, 0.06), roughness=0.7)
  Scene(Camera(position=eye, target=(0, 0.6, 0), fov=28),
    Lathe([(0, 0.05), (0.5, 0.05), (1, 1.2), (0.95, 1.2), (0.45, 0.15), (0, 0.15)], material=clay),
    Floor(material=slate, width=30, depth=24, sweep=3.6),
    AreaLight((-3, 4, 2.5), width=3, height=4, target=(0, 0.8, 0), power=(160, 146, 116)),
    samples=8)
end
```

- `Lathe` turns a cross section round the vertical axis. Each pair is a radius and a height, up the outside and down the inside.
- `Floor` with a `sweep` curves up at the back, as a photographer's backdrop does.
- `Fur(guide, count; material, radius, spread)` makes hair. `guide(i)` gives the root, the middle and the tip of one lock.
- `Material` takes a colour as three numbers from 0 to 1, then `roughness`, `metal` and `coat`.
- `Camera` takes `lens` and `focus` to blur what is nearer or further than one point.
- More `samples` give a cleaner picture, and take longer. `exposure` makes the whole picture lighter or darker.

For a 3D scene that the user turns, and not a video, give a `World` or the bytes of a .glb file, as the table in `SKILL.md` says.

## A kind of block of your own

When no block of Ladder shows what the page needs, write one. A code block in a language that Ladder doesn't know, like `stars`, is drawn by the file `stars.jl` in the folder of the page. This is a whole one. It shows a number of stars, and a click changes the number in the page:

```julia
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress onkey
@use "github.com/jkroso/UI.jl"...

"How many of five stars something has"
@def mutable struct Stars <: SemanticUI
  count::Int = 0
end

stars(lines) = Stars(count=something(tryparse(Int, strip(get(lines, 1, ""))), 0))

describe(s::Stars) = Row(child_gap=8px, padding(8px),
  Text("★"^s.count * "☆"^(5 - s.count), size=24px, color=theme(s).accent))

cursor(::Stars) = :hand
onkey(s::Stars, ::KeyPress{Keys.mouse_left}) = (s.count = s.count % 5 + 1; changed!(s); handled)

written(s::Stars) = [string(s.count)]
```

The page then has a block in that language, with the lines that `written` gives:

````
```stars
3
```
````

- The function with the language's name gets the lines of the block, and gives the node that shows.
- `describe` says how the node looks. `theme(s)` has the page's colours: `ink`, `dim`, `accent`, `line`.
- `changed!(s)` asks Ladder to write the block's lines, which `written` gives. ⌘Z takes such a change back.
- `stars ./widgets.jl` on the opening line names another file, so one file can define several kinds.
- When you save the file, Ladder loads it again and the page follows.

The skill `ui-jl`, if you have it, says how nodes, layout and events work. For a node that needs no lines of its own, a `ui` block is enough.

## Examples to read

Ladder keeps its example pages in `~/Library/Application Support/Ladder/Welcome/`. Read them, and don't change them.

- `welcome.md` shows each part of a page, with an example of it.
- `components.md` shows each component that a `ui` block can use, like sliders and progress bars.
- `counter.md` and `progress.jl` define a kind of block.
- `marketing-demo/project.cut` is a video project, and `poster/project.art` is a picture made of layers.
