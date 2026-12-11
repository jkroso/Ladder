# Tests for a sheet that's wider than the page's text. A sheet is as wide as
# the text, unless the line that opens it is ```sheet wide. Then its names go in the
# margin at the left of the text, the line between the names and the
# expressions is at the text's left edge, and the expressions get the room that
# the names had. The sheet's right edge stays at the text's right edge, and
# what its rows come to goes in the margin at the right, after that edge. A
# button beside a sheet puts that word in or takes it out. A line `%%wide%%` just
# above a sheet, as pages have it from before, says the same. See `sheetgrid` and page/wide_table.jl. Run them with
# `julia -O0 --project=. test/wide_sheet_test.jl`. They use a window that isn't
# on the screen. Set `LADDER_SHOTS` to a folder, and they save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/draw" _cursor_shape
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a page with `text` in it"
window(text; size=(1800px, 900px), name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end
const (; frames, at, click, key, shot) = drive()

const SHEET = """
# Section

Text above the sheet.

```sheet
Height = 120mm
Thickness = 60mm
Effective depth = thickness / 2
Steel ratio = 0.0377
Cracked k = sqrt((5.67 * steel ratio)^2 + 11.33 * steel ratio) - 5.67 * steel ratio
Cracked inertia = convert(mm^4, height * (cracked k * effective depth)^3 / 3 + 5.67 * 226mm^2 * ((1 - cracked k) * effective depth)^2)
```

Text below the sheet.
"""

"The same page, with a sheet that can be wider than the page's text, and as a page from before says so, with a line just above the sheet"
const WIDE = replace(SHEET, "```sheet" => "```sheet wide"; count=1)
const ABOVE = replace(SHEET, "```sheet" => "%%wide%%\n```sheet"; count=1)

"The first line of the sheet on the page of `e`"
opens(e) = findfirst(startswith("```sheet"), e.buf.lines)

"The sheet on the page of `e`, as it's laid out"
laid(e) = K.item(e, opens(e)).content

"How far the line between the names and the expressions is from the left edge of the page's text"
divider(s) = s.left + 1px + s.name_w + 2K.SHEET_X

"The box of the sheet's block in the window"
sheet_box(e) = rect(only(c for c in K.node!(K.Document, e, :document).children if c isa K.SheetBlock))

"The button beside a table or a sheet, which shows while the mouse is over it"
wide_button(e) = K.node!(() -> K.WideButton(), e, :wide_table)

"The mouse's shape in the window `w`, as the nodes under it say"
shown_cursor(w) = get(_cursor_shape, objectid(w), :arrow)

"A place on what row `r` of the sheet comes to, a little in from the left end of its chip"
on_result(e, r) = begin
  s, it = laid(e), K.item(e, opens(e))
  (K.num(e.origin[1] + s.left + K.result_x(s, r, K.item_room(e, it)[2])) + 4, K.num(e.origin[2] + it.top + K.row_top(s, r)) + 8)
end

@testset "a sheet is as wide as the page's text, though the window has room" begin
  e, w = window(SHEET; name="plain.md")
  @test e.width < K.text_room(e)
  s = laid(e)
  @test s isa K.Sheet && s.left == 0px
  r = sheet_box(e)
  @test isapprox(K.num(r.left), K.num(e.origin[1]), atol=0.5) && isapprox(K.num(r.width), K.num(e.width), atol=0.5)
end

@testset "a wide sheet has its names in the margin, and the line after them at the text's edge" begin
  plain, _ = window(SHEET; name="plain.md")
  e, w = window(WIDE)
  shot(w, "wide sheet")
  s = laid(e)
  @test s isa K.Sheet
  # The names stick out left of the text, as far as the line after them
  @test s.left < 0px
  @test isapprox(K.num(divider(s)), 0, atol=0.01)
  # The block is drawn from there to past the results, which are in the margin at the right of the text
  r = sheet_box(e)
  @test isapprox(K.num(r.left), K.num(e.origin[1] + s.left), atol=0.5)
  @test s.right > 0px && isapprox(K.num(r.left + r.width), K.num(e.origin[1] + e.width + s.right), atol=0.5)
  # The expressions have the room that the names had, so the long ones take fewer lines
  @test sum(f -> length(f.lines), s.exprs) < sum(f -> length(f.lines), laid(plain).exprs)
  # The sheet's top is where it was
  @test K.item(e, opens(e)).top == K.item(plain, opens(plain)).top
  # The text above and below keeps the page's width
  @test K.item(e, findfirst(==("Text above the sheet."), e.buf.lines)).content isa K.Flow
end

@testset "a wide sheet's results are in the margin at the right, after the sheet's right edge" begin
  e, w = window(replace(WIDE, "```\n\nText below" => "Broken = height +\n```\n\nText below"; count=1); name="results.md")
  shot(w, "wide sheet results")
  s = laid(e)
  @test s.right > 0px
  # Each result starts past the text's right edge, which is the sheet's right edge
  wide = K.item_room(e, K.item(e, opens(e)))[2]
  @test all(r -> s.left + K.result_x(s, r, wide) == e.width + K.SHEET_X, eachindex(s.rows))
  # The sheet's block takes in the results, so they take the mouse
  r = sheet_box(e)
  @test isapprox(K.num(r.left + r.width), K.num(e.origin[1] + e.width + s.right), atol=0.5)
  @test e.spill >= s.right
  # A press on a result takes hold of its number, as it does in a sheet that's as wide as the text
  i = findfirst(==("Height = 120mm"), e.buf.lines)
  at(w, on_result(e, 1))
  @test shown_cursor(w) == :resize_x
  found = K.scrub_at(e, w.mouse)
  @test found !== nothing && found[1] == i && e.buf.lines[i][found[2]+1:found[3]] == "120"
  # The ! of a row that went wrong says what went wrong while the mouse is over it
  bad = findfirst(==("Broken = height +"), e.buf.lines) - opens(e)
  @test s.results[bad].failed
  at(w, on_result(e, bad))
  @test hittest(w) isa K.Trouble
  # Over a result, the page has the button that lets the sheet be wider, past the results
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == opens(e)
  b = rect(wide_button(e))
  @test isapprox(K.num(b.left), K.num(e.origin[1] + e.width + s.right + K.FILL_GAP), atol=0.5)
  # A click on a result that has no number to take hold of puts the caret at the end of its row's expression
  at(w, on_result(e, 5))
  @test K.scrub_at(e, w.mouse) === nothing
  click(w, on_result(e, 5))
  @test e.buf.caret == (opens(e) + 5, length(e.buf.lines[opens(e) + 5]))
end

@testset "a click on a name in the margin puts the caret in that name" begin
  e, w = window(WIDE)
  s = laid(e)
  it = K.item(e, opens(e))
  r = findfirst(==("Thickness = 60mm"), e.buf.lines[s.rows])
  spot = (K.num(e.origin[1] + s.left + 1px + K.SHEET_X) + 30, K.num(e.origin[2] + it.top + K.row_top(s, r)) + 8)
  # That point is left of the page's text
  @test spot[1] < K.num(e.origin[1])
  at(w, spot)
  @test shown_cursor(w) == :ibeam
  click(w, spot)
  @test e.buf.caret[1] == s.rows[r] && e.buf.caret[2] < length("Thickness")
  shot(w, "wide sheet caret")
  # The sheet's room, which the selection, the caret and the marks on its rows go by, takes in the names
  s = laid(e)
  @test K.item_room(e, K.item(e, opens(e))) == (s.left, e.width - s.left)
end

@testset "with no room beside the text, a wide sheet keeps the page's width" begin
  e, w = window(WIDE; size=(800px, 700px), name="narrow.md")
  @test e.width == K.text_room(e)
  @test laid(e).left == 0px && laid(e).right == 0px
  # The window grows, and the names go into the margin
  w.size = typeof(w.size)(1800px, 700px)
  frames(w)
  s = laid(e)
  @test s.left < 0px && isapprox(K.num(divider(s)), 0, atol=0.01)
  # A window with a little room beside the text gives the names what room there is
  w.size = typeof(w.size)(K.num(e.width) + 2 * 40 + 2 * K.num(K.page_x(e)), 700px)
  frames(w)
  s = laid(e)
  margin = (K.text_room(e) - e.width) / 2
  @test margin < 1px + s.name_w + 2K.SHEET_X
  @test isapprox(K.num(s.left), K.num(-margin), atol=0.01)
  # The results stay in the sheet while the margin has no room for the widest of them
  @test s.right == 0px
  wide = K.item_room(e, K.item(e, opens(e)))[2]
  @test s.left + K.result_x(s, 1, wide) < e.width
end

"A place over the expression of row `r` of the sheet"
over_row(e, r) = begin
  s, it = laid(e), K.item(e, opens(e))
  (K.num(e.origin[1] + s.left + K.expr_x(s)) + 6, K.num(e.origin[2] + it.top + K.row_top(s, r)) + 8)
end

@testset "a button beside a sheet lets it be wider, and makes it as wide as the page again" begin
  e, w = window(SHEET; name="button.md")
  i, was = opens(e), copy(e.buf.lines)
  at(w, over_row(e, 2))
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == i
  it = K.item(e, i)
  # It's beside the sheet's top right corner
  r = rect(wide_button(e))
  @test isapprox(K.num(r.left), K.num(e.origin[1] + e.width + K.FILL_GAP), atol=0.5)
  @test isapprox(K.num(r.top), K.num(e.origin[2] + it.top + K.SHEET_GAP), atol=0.5)
  @test K.wide_tip(wide_button(e)) == "Let the sheet expand"
  shot(w, "sheet wide button")
  below = findfirst(==("Text below the sheet."), e.buf.lines)
  e.buf.caret = e.buf.anchor = (below, 4)
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```sheet wide" && !any(==("%%wide%%"), e.buf.lines)
  @test laid(e).left < 0px
  @test e.buf.caret == e.buf.anchor == (below, 4)
  at(w, over_row(e, 2))
  @test K.wide_tip(wide_button(e)) == "Force the sheet to fit the page"
  # A second click takes the word out, and the sheet is as wide as the text again
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```sheet"
  @test laid(e).left == 0px
  # Each click is one step for ⌘Z
  K.undo!(e.buf); frame(w); frame(w)
  @test e.buf.lines[i] == "```sheet wide" && laid(e).left < 0px
  K.undo!(e.buf); frame(w); frame(w)
  @test e.buf.lines == was && laid(e).left == 0px
end

@testset "a line %%wide%% above a sheet, as pages have it from before, makes it as wide" begin
  e, w = window(WIDE; name="now.md")
  f, v = window(ABOVE; name="before.md")
  i = opens(f)
  @test f.buf.lines[i-1] == "%%wide%%" && laid(f).left == laid(e).left < 0px && laid(f).right == laid(e).right > 0px
  # The line takes no room in the page
  @test K.item(f, i).top == K.item(e, opens(e)).top
  # A click on the button takes the line out, and the next click writes the word
  at(v, over_row(f, 2))
  @test K.wide_tip(wide_button(f)) == "Force the sheet to fit the page"
  click(v, wide_button(f))
  @test opens(f) == i - 1 && f.buf.lines[i-1] == "```sheet" && laid(f).left == 0px
  at(v, over_row(f, 2))
  click(v, wide_button(f))
  @test opens(f) == i - 1 && f.buf.lines[i-1] == "```sheet wide" && laid(f).left < 0px
  @test !any(==("%%wide%%"), f.buf.lines)
end

@testset "a sheet in a column keeps to the column, and has no button" begin
  e, w = window("""
    # Two columns

    ```columns
    2
    ```

    ```sheet wide
    Height = 120mm
    ```

    The second column.
    """; name="columns.md")
  @test laid(e).left == 0px
  at(w, over_row(e, 1))
  @test K.wide_table(e) === nothing
end
