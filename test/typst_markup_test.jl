# The Typst markup of a page of Markdown, typst/markup.jl. Run with:
#   julia -O0 --project=. test/typst_markup_test.jl
# The last part needs typst: brew install typst

@use Test: @test, @testset
@use "../markdown" => MD
@use "../typst/markup" MATHS Drawn Code Gone quoted plain_text guard markup caption
@use "../typst/engine" run_typst find_typst first_error

code(lines; kw...) = markup(MD, lines; kw...).code

@testset "characters that mean something to Typst" begin
  @test plain_text("a #1 \$5 *b* _c_ `d` <e> @f [g] ~h \\") == "a \\#1 \\\$5 \\*b\\* \\_c\\_ \\`d\\` \\<e\\> \\@f \\[g\\] \\~h \\\\"
  @test plain_text("see // and /* and well-?") == "see /\\/ and /\\* and well-\\?"
  @test plain_text("It's a \"quote\" -- and 50% of 3/4") == "It's a \"quote\" -- and 50% of 3/4"
  @test guard("= x") == "\\= x" && guard("- x") == "\\- x" && guard("12. x") == "12\\. x" && guard("a = b") == "a = b" && guard("/ t: d") == "\\/ t: d"
end

@testset "lines of text" begin
  @test code(["Some **bold** and *slanted* text, ~~gone~~ and ==lit==."]) == "Some #strong[bold]; and #emph[slanted]; text, #strike[gone]; and #highlight[lit];."
  @test code(["A [link](https://julialang.org) and `code #1`."]) == "A #link(\"https://julialang.org\")[link]; and #raw(\"code #1\");."
  @test code(["one", "two", "", "three"]) == "one\ntwo\n\nthree"
  @test code(["Text", "= not a heading", "/ nor a term"]) == "Text\n\\= not a heading\n\\/ nor a term"
  # A comment is for whoever writes the page
  @test code(["a %%note%% b", "%%wide%%"]) == "a  b"
  # A sum in a line of text reads as what it made
  @test code(["It costs !`price * 2`."], value=c -> c == "price * 2" ? "\$85" : nothing) == "It costs \\\$85."
  @test code(["It costs !`price`."]) == "It costs #raw(\"price\");."
  @test code(["See [[Other page]] and [[Other#Part|that part]]."]) == "See Other page and that part."
end

@testset "headings and the title" begin
  r = markup(MD, ["# The *title*", "", "## One", "text", "### Two"])
  @test r.title == "The #emph[title];" && r.code == "\n= One\ntext\n== Two" && r.from == [2, 3, 4, 5]
  # Two top headings: neither is the title
  r = markup(MD, ["# One", "# Two", "## Three"])
  @test r.title === nothing && r.code == "= One\n= Two\n== Three"
  @test markup(MD, ["# One", "## Two"], titled=false).code == "= One\n== Two"
end

@testset "lists" begin
  @test code(["- one", "  - two", "  more of two", "- three", "", "1. first", "2. second"]) ==
        "- one\n  - two\n    more of two\n- three\n\n1. first\n2. second"
  @test code(["- [x] done", "- [ ] to do", "  - [ ] under it"]) == "#todo(true, depth: 0)[done]\n#todo(false, depth: 0)[to do]\n#todo(false, depth: 1)[under it]"
end

@testset "quotes and callouts" begin
  @test code(["> A quote", "> of *two* lines"]) == "#quote(block: true)[\nA quote\nof #emph[two]; lines\n]"
  @test code(["> [!WARNING]", "> Mind the step"]) == "#callout(\"warning\", [Warning])[\nMind the step\n]"
  @test code(["> [!NOTE] Read *this*", "> first", "> - not a list"]) == "#callout(\"note\", [Read #emph[this];])[\nfirst\n\\- not a list\n]"
end

@testset "tables" begin
  t = ["| Item | Cost |", "|:--|--:|", "| Paint | \$42 |", "| Nails | \$3 |"]
  @test code(t) == "#align(center, ruled(columns: 2, align: (left, right,), head: ([Item], [Cost],),\n  [Paint], [\\\$42],\n  [Nails], [\\\$3],\n))"
  r = markup(MD, [t; "Table: What it *costs* ^costs"; ""; "See [[#^costs]]."])
  @test startswith(r.code, "#figure(ruled(") && occursin(", kind: table, caption: [What it #emph[costs];]) <costs>", r.code)
  @test endswith(r.code, "\n\nSee #ref(<costs>);.") && r.from[1:4] == [1, 1, 1, 1] && r.from[end] == 7
  @test caption(MD, ["Figure: A plan ^plan"], 1) == (:figure, "A plan", "plan") && caption(MD, ["Figures: no"], 1) === nothing
end

@testset "code, maths and what isn't shown" begin
  @test code(["```julia", "f(x) = \"a\"", "g()", "```"]) == "#raw(block: true, lang: \"julia\", \"f(x) = \\\"a\\\"\\ng()\")"
  r = markup(MD, ["\$\$", "x^2 + \\frac{1}{2}", "\$\$", "and \$a_1\$ here"])
  @test r.maths && r.code == "#mitex(\"x^2 + \\\\frac{1}{2}\")\nand #mi(\"a_1\"); here"
  @test !markup(MD, ["no maths"]).maths
  @test code(["---", "title: A", "---", "text", "%%", "a note", "%%", "more"]) == "text\nmore"
  @test code(["***"]) == "#align(center, line(length: 30%, stroke: 0.4pt))"
end

@testset "footnotes and citations" begin
  @test code(["A fact[^1] and again[^1], and none[^2].", "", "[^1]: From a *book*."]) ==
        "A fact#footnote[From a #emph[book];.]<note-1> and again#footnote(<note-1>);, and none#super[2];.\n"
  @test code(["As shown [@smith_2020; no] and [@doe:21]."], cites=true) == "As shown \\[\\@smith\\_2020; no\\] and #cite(<doe:21>);."
  @test code(["Not one [@doe]."]) == "Not one \\[\\@doe\\]."
end

@testset "parts that aren't text" begin
  lines = ["Text", "```chart", "bars", "```", "Figure: Sales by month ^sales", "```typst", "#v(1cm)", "*raw*", "```", "```typeset", "```", "![A plan](plan.png)", "![No file](gone.png)"]
  parts = Dict{Int,Any}(2 => Drawn(4, "/.typeset/a.pdf"), 6 => Code(9), 10 => Gone(11))
  r = markup(MD, lines; parts, picture=src -> src == "plan.png" ? "/plan.png" : nothing)
  @test split(r.code, '\n') == ["Text", "#figure(drawn(\"/.typeset/a.pdf\"), kind: image, caption: [Sales by month]) <sales>", "#v(1cm)", "*raw*",
                                "#figure(image(\"/plan.png\"), kind: image, caption: [A plan])", "No file"]
  @test r.from == [1, 2, 7, 8, 12, 13]
  delete!(parts, 2)
  @test startswith(markup(MD, lines; parts).code, "Text\n#raw(block: true, lang: \"chart\", \"bars\")\nFigure: Sales by month")
end

if find_typst() === nothing
  @info "No typst on this Mac: the test that sets a page didn't run"
  exit()
end

@testset "typst sets what a page comes to" begin
  dir = mktempdir()
  mkpath(joinpath(dir, ".typeset"))
  cp(joinpath(@__DIR__, "..", "typst", "templates", "kit.typ"), joinpath(dir, ".typeset", "kit.typ"))
  lines = ["# Painting the hall", "", "Some **bold**, a [link](https://a.b/c), `code`, a #tag, 50% & \$5, <b>, a_b, *x*.", "",
           "## The walls ^walls", "- one", "  - two", "1. first", "- [x] done", "- [ ] to do", "",
           "> A quote", "", "> [!TIP] A tip", "> Open a window[^w].", "",
           "| Item | Cost |", "|---|--:|", "| Paint | \$42 |", "Table: What it costs ^costs", "", "See [[#^costs]] and [@nobody].", "",
           "```julia", "f(x) = 2x # a comment", "```", "", "***", "", "[^w]: Or two.", "= not a heading", "// not a comment", "1. A list", "last #strong[literal]"]
  for template in ("article", "report", "paper", "letter")
    r = markup(MD, lines)
    source = "#import \"/.typeset/kit.typ\": *\n#show: $template.with(title: [$(r.title)], authors: ([Jo],))\n" * r.code
    out = joinpath(dir, "$template.pdf")
    made = run_typst(out; code=source, root=dir)
    made.ok || @info template first_error(made.faults) source
    @test made.ok && isfile(out)
  end
end
