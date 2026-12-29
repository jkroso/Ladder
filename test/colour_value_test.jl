# Tests for a colour that code comes to, which shows as a colour picker that
# changes the colour in the page's text: see code/colour_value.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/colour_value_test.jl`. They drag in
# a window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use Colors: Colors, Colorant, @colorant_str, RGB, RGBA, HSV, HSL, alpha, N0f8
@use "./drive" drive num

K.RUN_WAIT[] = Inf   # each result is there when the key's handler ends

const dir = mktempdir()

"A window that shows `text` as a page or, with another name, as a file"
open_page(text, name) = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false
  w = Window(e, size=(1000px, 900px))
  d = drive(w)
  K.focus(e)
  d.frames(3)
  K.settle_page!(e); d.frames(2)
  uses = findfirst(startswith("@use"), e.buf.lines)
  uses === nothing || (e.buf.caret = e.buf.anchor = (uses, 0); K.run_here!(e); d.frames())
  (; e, b=e.buf, w, d...)
end

# A click in a box takes the caret off the page, and a click on the text would put it back, so each run gives the page its caret

"Select `words` on line `i` and run it with ⌘Return. It gives the box."
run_words!(p, i, words) = begin
  from = length(p.b.lines[i], 1, first(findfirst(words, p.b.lines[i]))) - 1
  p.b.anchor, p.b.caret, p.b.reading = (i, from), (i, from + length(words)), false
  @test K.run_here!(p.e)
  p.frames(3)
  only(filter(o -> o.last == i, K.outcomes(p.e)))
end
"Run the piece of code on line `i` with ⌘Return. It gives the box."
run_line!(p, i) = (p.b.caret = p.b.anchor = (i, 0); p.b.reading = false; K.run_here!(p.e); p.frames(3); only(filter(o -> o.last == i, K.outcomes(p.e))))

"The place in the window of the shade `s`, `v` in the picker `cp`"
shade(cp, s, v) = (r = rect(cp).children[1]; (num(r.left) + s * num(r.width), num(r.top) + (1 - v) * num(r.height)))
hue(cp, h) = (r = rect(cp).children[3]; (num(r.left) + h / 360 * num(r.width), num(r.top + r.height / 2)))
picker(o) = o.node.value.picker

@testset "a pick keeps the way that the code writes the colour" begin
  M = parentmodule(K.colour_text)
  word(old, c) = M.colour_word(old, RGB{Float64}(c))
  @test word("#474b50", colorant"#ff0010") == "#ff0010"
  @test word("#FFAA00", colorant"#ff0010") == "#FF0010"
  @test word("#fff", colorant"#ff0010") == "#ff0010"
  @test word("#ffd59b10", colorant"#ff0010") == "#ff001010"
  @test word("#ffd59b00", colorant"#ff0010") == "#ff001000"
  @test word("#ffd59bff", colorant"#ff0010") == "#ff0010ff"
  @test word("tomato", colorant"#ff0010") == "#ff0010"
  @test word("transparent", colorant"#ff0010") == "#ff0010"
  @test word("rgb(71, 75, 80)", colorant"#ff0010") == "rgb(255, 0, 16)"
  @test word("rgb(71,75,80)", colorant"#ff0010") == "rgb(255,0,16)"
  @test word("rgba(71, 75, 80, 0.5)", colorant"#ff0010") == "rgba(255, 0, 16, 0.5)"
  numbers(old, c, most=1) = M.repainted((kind=:numbers, old, most), c, RGB(1.0, 0.0, 0.2))
  @test numbers("0.1, 0.2, .3", RGB(0.1, 0.2, 0.3)) == ("1.0, 0.0, 0.2", RGB(1.0, 0.0, 0.2))
  @test numbers("10,20,30", RGB(10/255, 20/255, 30/255), 255)[1] == "255,0,51"
  @test numbers("0.1, 0.2, .3", RGBA(0.1, 0.2, 0.3, 0.5))[2] == RGBA(1.0, 0.0, 0.2, 0.5)
  @test numbers("210, 0.5, 0.9", HSV(210, 0.5, 0.9))[1] == "348.0, 1.0, 1.0"
end

# Kip reads each line of a file that starts with @use, also in a string
const TEXT = """
# Colours

```julia
accent = colorant"#474b50"
dull, copper = colorant"#474b50", RGB(1.0, 0.592, 0.298)
half = (accent.r + copper.r) / 2
accent
mixed = RGB(half, half, half)
faint = colorant"#ff974c80"
$("@")use Colors: RGB
```

The colour is !`string(accent)`.
"""
ACCENT, PAIR, NAME, MIXED, FAINT = 4, 5, 7, 8, 9

@testset "the box of a colour opens on a picker, which writes the colour in the text" begin
  p = open_page(TEXT, "colours.md")
  b = p.b
  o = run_words!(p, PAIR, "colorant\"#474b50\"")
  @test o.open && o.node.value isa K.ColourValue && o.given == colorant"#474b50"
  cp = picker(o)
  @test rect(cp) !== nothing
  p.shot("colour-picker.png")
  # A drag writes each colour that it goes over, and the box stays, with its picker
  caret = b.caret
  p.press(shade(cp, 0.5, 0.5)); p.at(shade(cp, 0.8, 0.9)); p.frames()
  @test picker(o) === cp && o in K.outcomes(p.e)
  first_colour = o.given
  @test b.lines[PAIR] == "dull, copper = colorant\"$(K.colour_code(first_colour))\", RGB(1.0, 0.592, 0.298)"
  p.at(shade(cp, 1.0, 1.0)); p.frames(); p.release(); p.frames()
  @test o.given != first_colour && o in K.outcomes(p.e)
  @test b.lines[PAIR] == "dull, copper = colorant\"$(K.colour_code(o.given))\", RGB(1.0, 0.592, 0.298)"
  @test o.brief == K.value_text(o.given, K.workspace(p.e))
  @test b.caret == caret && !o.node.value.picking
  p.shot("colour-picked.png")
  # The bar of hues too
  p.click(hue(cp, 120)); p.frames()
  @test Colors.green(o.given) > Colors.red(o.given) && occursin(K.colour_code(o.given), b.lines[PAIR])
  # ⌘Z takes the picks back
  while b.lines[PAIR] != split(TEXT, '\n')[PAIR]
    before = b.version
    p.key(Keys.z, Keys.cmd)
    b.version == before && break
  end
  @test b.lines[PAIR] == split(TEXT, '\n')[PAIR]
  # The second colour of the line, written as three numbers
  o = run_words!(p, PAIR, "RGB(1.0, 0.592, 0.298)")
  p.click(shade(picker(o), 1.0, 0.5)); p.frames()
  c = o.given
  @test startswith(b.lines[PAIR], "dull, copper = colorant\"#474b50\", RGB(0.5, ") && isapprox(c.r, 0.5, atol=0.01)
  @test Base.invokelatest(eval, Meta.parse(split(b.lines[PAIR], ", ", limit=3)[3])) ≈ c atol=0.01
end

@testset "a name follows its colour, and a name on its own changes where it's given" begin
  p = open_page(TEXT, "names.md")
  b = p.b
  value(n) = Base.invokelatest(getglobal, K.workspace(p.e), n)
  o = run_line!(p, ACCENT)
  p.click(shade(picker(o), 1.0, 1.0)); p.frames(3)
  @test b.lines[ACCENT] == "accent = colorant\"$(K.colour_code(o.given))\"" && o.given != colorant"#474b50"
  @test value(:accent) == o.given
  K.settle_page!(p.e); p.frames(3)
  # A name of its own: the text that gives it the colour changes
  n = run_line!(p, NAME)
  @test n.given == value(:accent) && n.node !== nothing
  p.click(shade(picker(n), 0.5, 1.0)); p.frames(3)
  @test b.lines[NAME] == "accent" && b.lines[ACCENT] == "accent = colorant\"$(K.colour_code(n.given))\""
  @test value(:accent) == n.given && n in K.outcomes(p.e)
  # One of two names that one line gives
  run_line!(p, PAIR)
  b.lines[NAME] = "copper"; b.version = (K.stamp[] += 1); p.frames()
  n = run_line!(p, NAME)
  p.click(shade(picker(n), 1.0, 1.0)); p.frames(3)
  @test startswith(b.lines[PAIR], "dull, copper = colorant\"#474b50\", RGB(1.0, ") && isapprox(value(:copper), n.given, atol=0.01)
  @test value(:dull) == colorant"#474b50"
end

@testset "a line that fails when it runs again says so, and the text keeps the colour" begin
  p = open_page("# Once\n\n```julia\nruns = Ref(0)\ntint, n = colorant\"#474b50\", (runs[] += 1) > 1 ? error(\"only once\") : 1\ntint\n```\n", "once.md")
  foreach(i -> run_line!(p, i), (4, 5))
  empty!(K.TOASTS)
  o = run_line!(p, 6)
  p.click(shade(picker(o), 1.0, 1.0)); p.frames(3)
  @test startswith(p.b.lines[5], "tint, n = colorant\"$(K.colour_code(o.given))\", ") && o.given != colorant"#474b50"
  @test occursin("only once", only(K.TOASTS).words)
  # A pick that works takes the message away
  p.b.lines[4] = "runs = Ref(-9)"; p.b.version = (K.stamp[] += 1); p.frames()
  run_line!(p, 4)
  @test run_line!(p, 6).node === nothing   # the name still has its old colour, which isn't the one in the text
  run_line!(p, 5)
  p.click(shade(picker(run_line!(p, 6)), 0.5, 1.0)); p.frames(3)
  @test isempty(K.TOASTS)
end

@testset "a colour that's worked out has no picker, and an alpha stays" begin
  p = open_page(TEXT, "mixed.md")
  foreach(i -> run_line!(p, i), (ACCENT, PAIR, 6))
  o = run_line!(p, MIXED)
  @test o.given isa RGB && o.node === nothing && !o.open
  p.shot("colour-worked-out.png")
  o = run_line!(p, FAINT)
  p.click(shade(picker(o), 1.0, 1.0)); p.frames()
  @test endswith(p.b.lines[FAINT], "80\"") && alpha(o.given) == alpha(colorant"#ff974c80")
end

@testset "a result block that comes to a colour" begin
  p = open_page("""
  # Paint

  ```result
  # The wall
  wall = colorant"#474b50"
  ```

  Its red is !`Float64(wall.r)`.

  ```result
  rgb(127wall.r, 255wall.g, 255wall.b)
  ```
  """, "paint.md")
  b = p.b
  v, u = p.e.nodes[(:block, K.RESULT, b.path, 1)], p.e.nodes[(:block, K.RESULT, b.path, 2)]
  @test isempty(v.fault) && v.node.value isa K.ColourValue && v.node.value.picker !== nothing
  @test u.node.value isa K.ColourValue && u.node.value.owner === nothing
  p.shot("colour-result.png")
  cp = v.node.value.picker
  settle() = (K.settle_page!(p.e); p.frames(3))
  p.press(shade(cp, 0.5, 0.5)); settle()
  @test rect(cp) !== nothing && v.node.value.picker === cp
  p.at(shade(cp, 1.0, 1.0)); p.frames()
  @test rect(cp) !== nothing
  p.release(); settle()
  @test v.node.value.picker === cp && !v.node.value.picking
  @test b.lines[5] == "wall = colorant\"$(K.colour_code(v.value))\"" && v.value != colorant"#474b50"
  @test u.value.g ≈ v.value.g
  p.shot("colour-result-picked.png")
  # ⌘Z shows the old colour in the picker again
  while b.lines[5] != "wall = colorant\"#474b50\"" && !isempty(b.undo)
    p.key(Keys.z, Keys.cmd)
  end
  settle()
  @test v.value == colorant"#474b50" && K.colour_code(RGB{N0f8}(RGB(v.node.value.picker.color))) == "#474b50"
  @test occursin("#474b50", K.result_html(p.e, v))
end

@testset "rgb\"…\" is a shorter word for colorant\"…\"" begin
  p = open_page("# Short\n\n```julia\nwall = rgb\"#474b50\"\nfaint, see = rgb\"#ff974c80\", rgb(71, 75, 80)\n```\n\n```result\nrgb\"tomato\"\n```\n", "short.md")
  o = run_line!(p, 4)
  @test o.given === colorant"#474b50"
  p.click(shade(picker(o), 1.0, 1.0)); p.frames(3)
  @test p.b.lines[4] == "wall = rgb\"$(K.colour_code(o.given))\"" && o.given != colorant"#474b50"
  # The function with the same name still works beside it
  o = run_words!(p, 5, "rgb(71, 75, 80)")
  @test K.colour_code(o.given) == "#474b50" && o.node !== nothing
  o = run_words!(p, 5, "rgb\"#ff974c80\"")
  p.click(shade(picker(o), 1.0, 1.0)); p.frames(3)
  @test startswith(p.b.lines[5], "faint, see = rgb\"#") && endswith(p.b.lines[5], "80\", rgb(71, 75, 80)")
  v = p.e.nodes[(:block, K.RESULT, p.b.path, 1)]
  @test v.value === colorant"tomato" && v.node.value.owner === v
end

@testset "a file of Julia code, and a sum" begin
  p = open_page("sky = colorant\"skyblue\"\nsky\n", "paint.jl")
  o = run_line!(p, 1)
  p.click(shade(picker(o), 1.0, 1.0)); p.frames()
  @test p.b.lines[1] == "sky = colorant\"$(K.colour_code(o.given))\""
  p = open_page("# Sum\n\nThe roof is !`roof = colorant\"#474b50\"` here.\n", "sum.md")
  p.e.plain = true; p.frames()
  p.b.caret = p.b.anchor = (3, 20); p.frames()
  @test K.run_here!(p.e)
  p.frames(2)
  o = only(K.outcomes(p.e))
  p.click(shade(picker(o), 1.0, 1.0)); p.frames(2)
  @test p.b.lines[3] == "The roof is !`roof = colorant\"$(K.colour_code(o.given))\"` here." && o in K.outcomes(p.e)
end
