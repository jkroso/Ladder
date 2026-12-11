# Tests for the settings on the line that opens a code block, like `wide` in
# ```sheet wide: how they're read, where the button beside a part writes the
# word, and that a block is still the block that it was. See `fence_settings`
# and `widened` in markdown.jl, and `toggle_wide!` in page/wide_table.jl. Run
# them with `KIP_FROZEN=1 julia -O0 --project=. test/wide_setting_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../markdown" fence_lang fence_settings widened wide_above classify Kind
@use "../html" html
@use "../blocks/signature" sealed

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

said(text) = first.(fence_settings(text))
"The text of each setting on the line `text`, with the room before it, cut out by its columns"
cut(text) = [String(collect(text)[from+1:to]) for (_, from, to) in fence_settings(text)]

@testset "the words after a block's language are its settings" begin
  @test said("```sheet wide") == ["wide"] && fence_lang("```sheet wide") == "sheet"
  @test said("```sheet") == [] && said("```") == [] && said("wide") == [] && said("| wide |") == []
  @test said("  ~~~~ d2   wide  ") == ["wide"] && fence_lang("  ~~~~ d2   wide  ") == "d2"
  @test said("```car ./car.jl wide") == ["./car.jl", "wide"]
  # Words between two " are one, and a " with no other is a character like any other
  @test said("```js title=\"a wide gate\" live") == ["title=\"a wide gate\"", "live"]
  @test said("```js say=\"a wide") == ["say=\"a", "wide"]
  # The columns count characters, and not bytes
  @test cut("```café  größe wide") == ["  größe", " wide"]
  # A block that names no language has no settings: its first word is its language
  @test fence_lang("``` wide") == "wide" && said("``` wide") == []
end

@testset "a wide part is one with the word, or with the line above it" begin
  @test widened(["```sheet wide", "```"], 1) && !widened(["```sheet", "```"], 1)
  @test widened(["%%wide%%", "```sheet", "```"], 2) && wide_above(["%%wide%%", "```sheet", "```"], 2)
  @test !wide_above(["```sheet wide", "```"], 1)
  @test widened(["%%wide%%", "| A |", "|---|"], 2) && !widened(["| A wide |", "|---|"], 1)
  @test !widened(["```js title=\"a wide gate\"", "```"], 1) && !widened(["```js wide=no", "```"], 1) && !widened(["```js wider", "```"], 1)
  @test !widened(["```sheet wide"], 2) && !widened(String[], 1)
end

"The editor on a page with `lines`, with the caret at `caret`"
page(lines; caret=(1, 0)) = begin
  path = joinpath(dir, "page.md")
  write(path, join(lines, "\n"))
  e = K.build_editor(path)
  e.buf.caret = e.buf.anchor = caret
  e
end
"The lines of the page after a click on the button of the part that starts on line `first`, then after another, and where the part starts each time"
clicks(lines, first) = begin
  e = page(lines)
  a = K.toggle_wide!(e, first); now = copy(e.buf.lines)
  b = K.toggle_wide!(e, a)
  (now, a, copy(e.buf.lines), b)
end

@testset "the button writes the word after the language, and takes it out" begin
  @test clicks(["Top.", "", "```sheet", "A = 1", "```"], 3) == (["Top.", "", "```sheet wide", "A = 1", "```"], 3, ["Top.", "", "```sheet", "A = 1", "```"], 3)
  # It goes after the other words, and only it goes out
  @test clicks(["```js live  ", "```"], 1)[1:3] == (["```js live wide  ", "```"], 1, ["```js live  ", "```"])
  @test K.toggle_wide!(page(["```js wide live", "```"]), 1) == 1
  e = page(["```js wide live", "```"]); K.toggle_wide!(e, 1)
  @test e.buf.lines[1] == "```js live"
end

@testset "a part with no language to write it after gets the line above it" begin
  table = ["Top.", "", "| A |", "|---|", "| 1 |"]
  @test clicks(table, 3) == (["Top.", "", "%%wide%%", table[3:end]...], 4, table, 3)
  bare = ["Top.", "", "```", "x", "```"]
  @test clicks(bare, 3) == (["Top.", "", "%%wide%%", bare[3:end]...], 4, bare, 3)
end

@testset "a block with the line from before loses it, and then gets the word" begin
  now, a, then, b = clicks(["Top.", "", "%%wide%%", "```sheet", "A = 1", "```"], 4)
  @test now == ["Top.", "", "```sheet", "A = 1", "```"] && a == 3
  @test then == ["Top.", "", "```sheet wide", "A = 1", "```"] && b == 3
  # One click is enough for a block with both, and so is one ⌘Z
  both = ["Top.", "", "%%wide%%", "```sheet wide", "A = 1", "```"]
  e = page(both; caret=(5, 3))
  @test K.toggle_wide!(e, 4) == 3 && e.buf.lines == now && e.buf.caret == (4, 3)
  K.undo!(e.buf)
  @test e.buf.lines == both
end

@testset "a block that a file defines keeps its file" begin
  write(joinpath(dir, "kinds.jl"), "car(lines) = length(lines)\n")
  for text in ("```car ./kinds.jl", "```car ./kinds.jl wide", "```car wide ./kinds.jl", "```car wide")
    @test K.block_source(text, "car", dir) == ("./kinds.jl" in split(text) ? "./kinds.jl" : nothing)
  end
  @test K.block_source("```car ./kinds.jl other", "car", "") === nothing
  write(joinpath(dir, "car.jl"), "car(lines) = length(lines)\n")
  @test K.block_source("```car wide", "car", dir) == "./car.jl"
end

@testset "what looks for a kind of block still finds one with a setting" begin
  @test sealed(["```signature wide", "name: Sam", "request: 12", "```"]) && !sealed(["```sheet wide", "request: 12", "```"])
  @test K.asks_you("Well?\n\n```ask wide\nWhich?\n```") && K.asks_you("```ask") && !K.asks_you("```asking")
  @test K.requests_in(["```signature wide", "name: Sam", "email: sam@example.com", "request: 12", "```"])[1][1:2] == (1, 5)
end

@testset "a page of HTML" begin
  made(lang, s, t) = lang == "thing" ? "<div class=\"thing\"></div>" : nothing
  wide = html(["```thing wide", "```"], block=made)
  @test occursin("<div class=\"ld-widen\">\n<div class=\"thing\"></div>\n</div>", wide)
  @test wide == html(["%%wide%%", "```thing", "```"], block=made)
  # A block that shows as its code has the language's name alone
  @test occursin("<pre><code class=\"language-js\">", html(["```js wide", "x", "```"]))
  # A block in a column stays in its column
  @test !occursin("class=\"ld-widen\"", html(["```thing wide", "```"], block=made, columns=[[(1, 2, 1.0)]]))
end
