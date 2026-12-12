# Typst in Ladder (typst/): a `typst` block in a page that a sheet drives, a
# `.typ` file, and a page as a publication. Run with:
#   KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/typst_view_test.jl
# With LADDER_SHOTS set to a folder, it saves a picture of each page there.
# It needs typst: brew install typst

@use Test: @test, @testset
@use Dates
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl" px rect
@use "github.com/jkroso/Units.jl" m mm kg
@use "../main" => K
@use "./drive" drive middle
@use "../markdown" => MD
@use "../typst/typst_view" => View
@use "../typst/engine" find_typst
@use "../typst/paper" NATURAL trouble about save!
@use "../typst/markup" MATHS
@use "../typst/typst_block" => Block
@use "../typst/typst_block" TypstBlock typst_value names_in values_for prelude typst_colour page_rules
@use "../typst/typst_file" TypstPages
@use "../typst/typeset_block" => Publish
@use "../typst/typeset_block" TypesetBlock options setting write! typeset_page!

const PAGES = normpath(joinpath(@__DIR__, "..", "pages"))
const tmp = mktempdir()
K.SETTINGS_FILE[] = joinpath(tmp, "settings")
K.RUN_WAIT[] = Inf
const shots = get(ENV, "LADDER_SHOTS", "")
write(joinpath(tmp, "beam.md"), """
# A beam check

This page sets a short calculation note with Typst. The sheet gives the note its numbers.

```sheet
Span = 6m
Load = 12kN/m
Moment = Load * Span^2 / 8
Checks = 3
```

```typst
#set page(width: 14cm, height: auto, margin: 1.2cm)
#set text(font: "New Computer Modern", size: 11pt)
#set par(justify: true)

= Beam check

The beam spans #span and carries #load along its length. This note makes #checks checks.

\$ M = (w L^2) / 8 \$

The largest bending moment is *#moment*.
```
""")
cp(joinpath(PAGES, "letter.typ"), joinpath(tmp, "letter.typ"))
cp(joinpath(PAGES, "painting-the-hall.md"), joinpath(tmp, "report.md"))

"Write `new` in place of line `i` of the page of `e`"
rewrite!(e, i, new) = (K.edit!(e.buf, (i, 0), (i, length(e.buf.lines[i])), new); K.touch!(e))

@testset "Typst is part of Ladder" begin
  @test K.BLOCKS["typst"] === TypstBlock && K.BLOCKS["typeset"] === TypesetBlock
  @test K.block_insert(TypesetBlock)[1] == "Publication" && K.block_insert(TypstBlock)[1] == "Typst pages"
  @test count(((name, _),) -> name == :typeset_tick!, K.FRAME_TICKS) == 1
  @test any(((group, c),) -> c.name == :typeset_page, K.ADDED_COMMANDS)
  # Each name that main.jl takes from typst_view.jl is the one that it defines, and no other file's
  @test all(n -> n === nameof(View) || getfield(K, n) === getfield(View, n), names(View))
  # The lines of a block have the colours that Kate's definition of Typst gives them
  kinds = [t.text => t.kind for t in K.tokens("#let a = none  // a note", "typst") if !all(isspace, t.text)]
  @test ("#let" => :keyword) in kinds && ("// a note" => :comment) in kinds
end

@testset "a value of the page, as Typst code" begin
  @test typst_value(3) == "3" && typst_value(2.5) == "2.5" && typst_value(true) == "true"
  @test typst_value("a \"b\"\\") == "\"a \\\"b\\\"\\\\\""
  @test typst_value(Any[1, 2.5]) == "(1, 2.5)" && typst_value([1, 2.5]) == "(1.0, 2.5)" && typst_value([7]) == "(7,)" && typst_value(Int[]) == "()"
  @test typst_value((size=3, name="a")) == "(\"name\": \"a\", \"size\": 3)"
  @test typst_value(Inf) === nothing && typst_value(sin) === nothing && typst_value([sin]) === nothing
  # An amount with a unit is the words that the page shows for it
  @test typst_value(6m) == "\"6m\"" || typst_value(6m) == "\"6 m\"" || occursin("6", typst_value(6m))
  # The names that the page may give: not the ones that Typst defines
  @test names_in("#set text(size: 11pt)\nThe span is #span and #unit-price.") ⊇ Set(["span", "unit-price", "The"])
  @test !("text" in names_in("#text(red)[a]")) && !("set" in names_in("#set page()"))
  @test values_for(Set(["span", "unit-price", "other"]), Dict("span" => 6, "unit_price" => 2.5)) == Dict("span" => "6", "unit-price" => "2.5")
  @test prelude(Dict("b" => "2", "a" => "\"x\"")) == "#let a = \"x\";#let b = 2;\n" && prelude(Dict{String,String}()) == ""
end

if find_typst() === nothing
  @info "No typst on this Mac: the tests that set pages didn't run"
  exit()
end

@testset "a block that a sheet drives" begin
  page = joinpath(tmp, "beam.md")
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 1300px))
  (; frames, at, click, key, shot) = drive(w, frames=3, latest=true)
  frames(); frames()
  v = e.nodes[(:block, "typst", page, 1)]
  p = v.press
  @test v isa TypstBlock && isempty(p.faults) && p.job === nothing
  @test length(p.sizes) == 1 && isfile(p.pdf)
  # The sheet over it gives the code its values: an amount as the page's words, a number as a number
  @test Set(keys(v.values)) == Set(["span", "load", "moment", "checks"])
  @test v.values["checks"] == "3" && startswith(v.values["span"], "\"6") && p.shift == 1
  # The page is 14 cm wide, and shows at its own size, since the text is wider
  @test abs(p.sizes[1][1] - 14 / 2.54 * 72) < 1
  s = v.parts[:sheets]
  r = rect(s)
  @test r !== nothing && abs(K.num(r.width) - p.sizes[1][1] * NATURAL * e.zoom) <= 2
  @test abs(K.num(r.height) / K.num(r.width) - p.sizes[1][2] / p.sizes[1][1]) < 0.01
  @test haskey(p.shown, 1)
  isempty(shots) || shot("beam")

  # A change in the sheet sets the pages again, into a new file
  first_file = p.pdf
  rewrite!(e, findfirst(==("Span = 6m"), e.buf.lines), "Span = 8m")
  frames(); frames()
  @test startswith(v.values["span"], "\"8") && p.pdf != first_file && isfile(p.pdf) && !isfile(first_file)
  isempty(shots) || shot("beam-8m")

  # Code that typst can't set leaves the pages, and says what's wrong with the line of the block's code
  i = findfirst(==("= Beam check"), e.buf.lines)
  kept = p.pdf
  rewrite!(e, i, "= Beam check #nothing-of-this-name")
  e.buf.caret = e.buf.anchor = (1, 0); K.touch!(e)
  frames(); frames()
  @test p.pdf == kept && occursin("unknown variable", trouble(p)) && startswith(trouble(p), "Line 5: ")
  isempty(shots) || shot("beam-fault")
  rewrite!(e, i, "= Beam check")
  e.buf.caret = e.buf.anchor = (1, 0); K.touch!(e)
  frames(); frames()
  @test isempty(trouble(p)) && p.pdf != kept

  # The block has two levels: its code, and the pages
  @test K.own_levels(v) && length(K.levels(v)) == 2 && K.level(v) == 2
  @test K.side_names(v, 1) == ("Code",) && K.side_names(v, 2) == ("Pages",)
  @test K.side_tip(v, 2) == "This shows the pages"
  K.level!(v, 1); frames()
  @test K.level(v) == 1 && e.buf.caret[1] == v.first + 1
  isempty(shots) || shot("beam-code")
  K.level!(v, 2); frames()
  @test K.level(v) == 2

  # It fills the window, with a bar over its sheets, and Esc puts it back
  K.full!(v, true); frames(); frames()
  @test v.full && K.full_block(e) === v
  isempty(shots) || shot("beam-full")
  @test about(p) == "1 page  ·  140 × $(round(Int, p.sizes[1][2] * 25.4 / 72)) mm"
  z = v.zoom
  K.act!(v, :smaller, w); frames()
  @test v.zoom < z
  K.act!(v, :full, w); frames()
  @test !v.full

  # The pages as files
  for (name, start) in ("beam.pdf" => b"%PDF", "beam.png" => UInt8[0x89, 0x50, 0x4e, 0x47], "beam.svg" => b"<svg")
    path = joinpath(tmp, name)
    save!(Block.work_of(v, v.values, tmp), p, v, path)
    for _ in 1:200
      p.saving === nothing && break
      sleep(0.05); frames(1)
    end
    @test isfile(path) && read(path)[1:length(start)] == start
  end
end

@testset "a block in the page's colours" begin
  page = joinpath(tmp, "notes.md")
  write(page, "# Notes\n\n```typst\n= Hello\nSome *words* and #link(\"https://typst.app\")[a link].\n#table(columns: 2, [a], [b])\n```\n\nA line under it.\n")
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 900px))
  (; frames, shot) = drive(w, frames=3, latest=true)
  frames(); frames()
  v = e.nodes[(:block, "typst", page, 1)]
  p = v.press
  @test p.clear && isempty(trouble(p)) && length(p.sizes) == 1
  # The page is as wide as the page's text, as tall as what's on it, and has the page's colours
  @test startswith(v.head, "#set page(width: ") && occursin("fill: none", v.head) && v.head == page_rules(e)
  @test occursin("#set text(fill: $(typst_colour(K.colours.ink)))", v.head) && occursin(typst_colour(K.colours.accent), v.head)
  @test abs(p.sizes[1][1] * NATURAL * e.zoom - K.num(e.width)) < 1 && p.sizes[1][2] < 200
  s = v.parts[:sheets]
  r = rect(s)
  @test s.look == :bare && abs(K.num(r.width) - K.num(e.width)) < 2 && haskey(p.shown, 1) && endswith(p.shown[1], ":clear")
  # A line of the code that typst can't set has its own number, after the line that Ladder puts first
  @test typst_colour(K.RGB(1, 0, 0.5)) == "rgb(\"#ff0080\")" && p.shift == 1
  isempty(shots) || shot("notes")
  # Another theme gives the pages its colours
  e.theme = :night; frames(); frames()
  @test occursin(typst_colour(K.NIGHT.ink), v.head) && isempty(trouble(p))
  isempty(shots) || shot("notes-night")
  # While it fills the window, each page is a sheet of the page's colour
  K.full!(v, true); frames(); frames()
  @test s.look == :page
  isempty(shots) || shot("notes-full")
  K.full!(v, false); frames()
  @test s.look == :bare
  # A page that's drawn for paper, as for the printer, has its caret on no line. It waits for typst, not for a frame.
  K.RUN_WAIT[] = 5.0
  caret = e.buf.caret
  e.buf.caret = e.buf.anchor = (0, 0)
  K.use!(K.PAPER)
  Block.run!(v, e)
  @test p.job === nothing && p.made == p.asked && occursin(typst_colour(K.PAPER.ink), v.head) && isempty(trouble(p))
  K.use!(K.NIGHT)
  e.buf.caret = e.buf.anchor = caret
  bytes = K.print_pdf(e)
  K.RUN_WAIT[] = Inf
  @test bytes[1:4] == b"%PDF"
  frames(); frames()
  @test occursin(typst_colour(K.NIGHT.ink), v.head)
  # The file that the export button writes is what typst makes of the code alone: a sheet of A4, black on white
  path = joinpath(tmp, "notes.pdf")
  save!(Block.work_of(v, v.values, tmp), p, v, path)
  for _ in 1:200
    p.saving === nothing && break
    sleep(0.05); frames(1)
  end
  @test isfile(path) && K.pdf_pages(path) == 1 && all(abs.(K.pdf_size(path, 1) .- (595.28, 841.89)) .< 1)
  pictures = joinpath(tmp, "notes.png")
  save!(Block.work_of(v, v.values, tmp), p, v, pictures)
  for _ in 1:200
    p.saving === nothing && break
    sleep(0.05); frames(1)
  end
  @test isfile(pictures)
  e.theme = :sepia
end

@testset "the example on the welcome page" begin
  text = read(joinpath(PAGES, "welcome.md"), String)
  part = text[findfirst("## Typst\n", text)[1]:findfirst("## A cover picture", text)[1]-1]
  page = joinpath(tmp, "typst-part.md")
  write(page, part)
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 1300px))
  (; frames, shot) = drive(w, frames=3, latest=true)
  frames(); frames()
  v = e.nodes[(:block, "typst", page, 1)]
  isempty(trouble(v.press)) || @info "typst said" trouble(v.press)
  @test v.values["sines"] == "4" && isempty(trouble(v.press)) && length(v.press.sizes) == 1
  isempty(shots) || shot("welcome-typst")
end

@testset "a file of Typst code" begin
  path = joinpath(tmp, "letter.typ")
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 900px))
  (; frames, at, click, key, shot) = drive(w, frames=3, latest=true)
  frames(); frames()
  o = K.page_object(e)
  @test e.buf.view == :file && K.has_file_view(o) && K.page_covers(e, o)
  v = e.nodes[(:typst_file, path)]
  p = v.press
  @test v isa TypstPages && length(p.sizes) == 2 && isempty(p.faults)
  @test about(p) == "2 pages  ·  A5"
  frames()
  # Only the sheets near the part that shows are drawn
  @test haskey(p.shown, 1)
  isempty(shots) || shot("letter")
  # The level under the pages is the file's text. A change there is set when the window comes back up.
  K.file_level!(e, :text); frames()
  @test e.buf.view == :text
  i = findfirst(==("Dear reader,"), e.buf.lines)
  rewrite!(e, i, "Dear reader, #pagebreak()")
  K.file_level!(e, :file); frames(); frames()
  v = e.nodes[(:typst_file, path)]
  @test length(v.press.sizes) == 3
  isempty(shots) || shot("letter-3")
end

@testset "what a typeset block asks for" begin
  asked, odd = options(["template: Report", "", "Authors: Jo Bloggs, Sam Smith and Al Jones", "colour: red", "paper : Letter", "nothing"])
  @test asked == Dict("template" => "Report", "author" => "Jo Bloggs, Sam Smith and Al Jones", "paper" => "Letter") && odd == ["colour: red", "nothing"]
  s = setting(MD, asked, Dict("title" => "From the *matter*", "date" => "today"), odd, today=Dates.Date(2026, 12, 10))
  @test s.template == "report" && s.titled && s.odd == odd && s.size == 10.5
  @test s.args == "title: [From the #emph[matter];], authors: ([Jo Bloggs],[Sam Smith],[Al Jones],), date: [10 December 2026], paper: \"us-letter\", columns: 1, size: 10.5pt"
  @test abs(s.room - (612 - 2 * 2.8 * 72 / 2.54)) < 0.01
  # The block's own line comes before the front matter, and a paper has two columns
  s = setting(MD, Dict("template" => "paper", "title" => "Mine", "size" => "9", "contents" => "yes", "to" => "nobody"), Dict("title" => "Not this"))
  @test startswith(s.args, "title: [Mine], paper: \"a4\", columns: 2, size: 9.0pt, contents: true") && !occursin("to:", s.args)
  @test abs(s.room - ((595.28 - 2 * 1.9 * 72 / 2.54) - 1.6 * 9) / 2) < 0.01
  s = setting(MD, Dict("template" => "letter", "to" => "Al Jones; 1 High St; Town", "closing" => "Regards,"))
  @test occursin("to: ([Al Jones],[1 High St],[Town],), closing: [Regards,]", s.args) && !s.titled
  s = setting(MD, Dict("template" => "poster", "paper" => "a9", "columns" => "9", "size" => "big"))
  @test s.template == "article" && s.odd == ["template: poster", "paper: a9", "columns: 9", "size: big"]
  @test Publish.matter(MD, ["---", "Title: \"A *b*\"", "author: Jo", "---", "text"]) == Dict("title" => "A *b*", "author" => "Jo")
  @test Publish.matter(MD, ["+++", "title = 'A'", "+++"]) == Dict("title" => "A") && isempty(Publish.matter(MD, ["text"]))
  @test Publish.day("none") === nothing && Publish.day("") === nothing && Publish.day("1 May") == "1 May"
end

"Put the caret on a line near the end of the page of `e`, out of every block, and show the page's end"
leave!(e) = begin
  e.buf.caret = e.buf.anchor = (findfirst(startswith("[^coats]"), e.buf.lines), 0)
  K.touch!(e)
  e.scroll.offset = 100000px
end

@testset "a page as a publication" begin
  page = joinpath(tmp, "report.md")
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 1300px))
  (; frames, at, click, key, shot) = drive(w, frames=3, latest=true)
  frames()
  v = e.nodes[(:block, "typeset", page, 1)]
  p = v.press
  # The block is at the page's end. Until the window shows it, nothing is set.
  @test v isa TypesetBlock && isempty(v.source) && isempty(p.sizes)
  e.scroll.offset = 100000px
  frames(); frames(); frames()
  @test isempty(v.note)
  isempty(trouble(p)) || @info "typst said" trouble(p) v.source
  @test isempty(trouble(p)) && length(p.sizes) >= 1 && isfile(p.pdf)
  @test about(p) == "$(length(p.sizes)) page$(length(p.sizes) == 1 ? "" : "s")  ·  A4"
  src = v.source
  isempty(shots) || write(joinpath(shots, "report.typ"), src)
  lines = split(src, '\n')
  # Three lines of Ladder's own, then the page's text. The page's only top heading is the title.
  @test lines[1] == "#import \"/.typeset/kit.typ\": *" && lines[2] == MATHS
  @test lines[3] == "#show: article.with(title: [Painting the hall], authors: ([Jo Bloggs],), date: [10 December 2026], paper: \"a4\", columns: 1, size: 10.0pt)"
  @test "= What we need" in lines && !any(startswith("= Painting"), lines)
  # The sheet and the chart go in as drawings that Ladder made. The chart has its caption, and the table is Typst's own.
  @test length(v.figures) == 2 && all(name -> isfile(joinpath(v.root, ".typeset", name)), v.figures)
  @test read(joinpath(v.root, ".typeset", v.figures[1]))[1:4] == b"%PDF"
  @test count(startswith("#align(center, drawn(\"/.typeset/fig-"), lines) == 1
  @test count(l -> startswith(l, "#figure(drawn(\"/.typeset/fig-") && endswith(l, "caption: [Where the money goes]) <shares>"), lines) == 1
  @test any(startswith("#figure(ruled(columns: 4, align: (left, right, right, right,)"), lines) && any(endswith("caption: [The price of each thing]) <prices>"), lines)
  @test "The paint is most of the cost, as #ref(<prices>); and #ref(<shares>); show." in lines
  # A sum in the text reads as its value, and the block itself isn't in its own publication
  @test any(l -> startswith(l, "The paint covers 28.8") && occursin("We need 3.6", l), lines)
  @test !occursin("```", src) && !occursin("template:", src)
  @test any(startswith("#callout(\"tip\", [Buy one tin more])["), lines) && "#todo(true, depth: 0)[Measure the hall]" in lines
  @test any(l -> occursin("#footnote[One coat shows the old colour through it.]<note-coats>", l), lines)
  @test "#mitex(\"A = l \\\\times h\")" in lines
  # The page is as it was: its own colours, the caret where it was, and laid out for the window
  @test e.buf.caret[1] >= 1 && K.colours.bg != K.PAPER.bg
  # In the page, the block shows its first sheet
  s = v.parts[:sheets]
  @test s.most == 1 && haskey(p.shown, 1) && !haskey(p.shown, 2)
  isempty(shots) || (shot("report"); cp(p.pdf, joinpath(shots, "article.pdf"), force=true))

  # The same page gives the same drawings, so typst has nothing to do
  runs, figures = p.runs, copy(v.figures)
  took = @elapsed write!(v, e)
  @info "Writing the publication's code again took $(round(Int, 1000took)) ms"
  frames()
  @test p.runs == runs && v.figures == figures && v.source == src

  # A change in the page's text is in the pages, and a change in the sheet makes a new drawing of it
  rewrite!(e, findfirst(==("## What we need"), e.buf.lines), "## What the hall needs")
  rewrite!(e, findfirst(==("Coats = 2"), e.buf.lines), "Coats = 3")
  leave!(e)
  frames(); frames(); frames()
  @test occursin("= What the hall needs", v.source) && p.runs > runs && isempty(trouble(p))
  @test v.figures[1] != figures[1] && v.figures[2] == figures[2] && occursin("We need 5.4", v.source)
  @test !isfile(joinpath(v.root, ".typeset", "nothing")) && length(filter(startswith("fig-"), readdir(joinpath(v.root, ".typeset")))) <= 4

  # The block's lines choose the template. What Ladder doesn't know, it says.
  i = findfirst(==("template: article"), e.buf.lines)
  rewrite!(e, i, "template: report")
  leave!(e)
  frames(); frames(); frames()
  @test occursin("#show: report.with(", v.source) && isempty(trouble(p)) && length(p.sizes) >= 3
  isempty(shots) || (shot("report-report"); cp(p.pdf, joinpath(shots, "report.pdf"), force=true))
  rewrite!(e, i, "template: poster")
  leave!(e)
  frames(); frames()
  @test v.note == "Ladder doesn't know `template: poster`." && occursin("#show: article.with(", v.source)
  rewrite!(e, i, "template: paper")
  leave!(e)
  frames(); frames(); frames()
  @test isempty(v.note) && occursin("#show: paper.with(", v.source) && occursin("columns: 2", v.source) && isempty(trouble(p))
  isempty(shots) || cp(p.pdf, joinpath(shots, "paper.pdf"), force=true)

  # A fault in a typst block of the page has the page's line
  n = length(e.buf.lines)
  K.edit!(e.buf, (n, length(e.buf.lines[n])), (n, length(e.buf.lines[n])), "\n\n```typst\n#no-such-thing\n```")
  leave!(e)
  frames(); frames(); frames()
  bad = findfirst(==("#no-such-thing"), e.buf.lines)
  @test trouble(p) == "Line $bad of the page: unknown variable: no-such-thing"
  isempty(shots) || shot("report-fault")
  rewrite!(e, bad, "#v(1cm)")
  leave!(e)
  frames(); frames(); frames()
  @test isempty(trouble(p))

  # Two levels: the options, and the pages
  @test K.own_levels(v) && K.side_names(v, 1) == ("Options",) && K.side_names(v, 2) == ("Pages",) && K.level(v) == 2
  # It fills the window with all its sheets
  K.full!(v, true); frames(); frames()
  @test v.full && K.full_block(e) === v && s.most > 1
  isempty(shots) || shot("report-full")
  K.act!(v, :again, w); frames(); frames()
  @test v.written == Publish.stamp_of(v, e)
  K.act!(v, :full, w); frames()
  @test !v.full
  path = joinpath(tmp, "out.pdf")
  save!(Publish.work_of(v), p, v, path)
  @test isfile(path) && read(path)[1:4] == b"%PDF"
  # Closing the block takes its folder away
  root = v.root
  K.block_close!(v)
  @test !isdir(root)
end

@testset "the command that shows a page as a publication" begin
  page = joinpath(tmp, "plain.md")
  write(page, "# A plain page\n\nSome words of *text*.\n\n## A part\n\nMore words.\n")
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 1000px))
  (; frames, at, click, key, shot) = drive(w, frames=3, latest=true)
  frames()
  @test any(((group, c),) -> c.name == :typeset_page, K.ADDED_COMMANDS)
  typeset_page!(e)
  @test e.buf.lines[end-2:end] == ["```typeset", "template: article", "```"]
  frames(); frames(); frames(); frames()
  v = e.nodes[(:block, "typeset", page, 1)]
  @test v.full && isempty(trouble(v.press)) && length(v.press.sizes) == 1
  @test occursin("title: [A plain page]", v.source) && occursin("\n= A part\n", v.source)
  isempty(shots) || shot("plain-full")
  # A second time adds nothing
  count = length(e.buf.lines)
  typeset_page!(e); frames()
  @test length(e.buf.lines) == count
end
