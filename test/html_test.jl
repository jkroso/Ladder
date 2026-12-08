# Tests for the page of HTML that ⌘⇧E saves. Run them with
# `julia -O0 --project=. test/html_test.jl`.

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window

@use "../main" => K
const px = K.px

const page = joinpath(mktempdir(), "diagrams.md")
write(page, """
# Diagrams

```mermaid
flowchart LR
  A[Write] --> B{Is it clear?}
  B -- Yes --> C([Send])
  B -- No --> A
```

```mermaid
nonsense here
```

```mermaid
flowchart LR
  X --> Y
""")
const e = K.build_editor(page)
const w = Window(e, size=(1000px, 1300px))

@testset "a mermaid block is a picture in the page of HTML" begin
  before = deepcopy(K.colours)
  out = K.page_html(e)
  # The diagram is drawn, at its size, with no line that says it's XML
  @test count("<div class=\"diagram\">", out) == 1
  @test occursin(r"<svg viewBox=\"0 0 \d+ \d+\"", out)
  @test !occursin("<?xml", out)
  # Code that can't be drawn, and a block that isn't closed, show as code, as they do in the editor
  @test occursin("<pre><code class=\"language-mermaid\">nonsense here</code></pre>", out)
  @test occursin("<pre><code class=\"language-mermaid\">flowchart LR\n  X --&gt; Y", out)
  # The window keeps its colours
  @test all(n -> getfield(K.colours, n) == getfield(before, n), fieldnames(typeof(before)))
end

@testset "an export that fails says why in a toast" begin
  failed() = filter(t -> t.key == :failed, K.TOASTS)
  # A good export writes the file and says nothing
  good = joinpath(dirname(page), "diagrams.html")
  K.write_html!(e, good)
  @test startswith(read(good, String), "<!DOCTYPE html>") && isempty(failed())
  # A file that Ladder can't write: the toast is in this window, it's an error, and it stays until it's closed
  bad = joinpath(dirname(page), "no such folder", "diagrams.html")
  @test K.write_html!(e, bad) === nothing && !isfile(bad)
  t = only(failed())
  @test t.kind == :error && t.in_window === e && t.until == Inf
  @test t.title == "Ladder couldn't export the page" && occursin("no such folder", t.words) && !occursin('\n', t.words)
  K.untoast!(:failed)
end

@testset "an export saved in another folder still shows the page's pictures" begin
  dir = mktempdir()
  mkpath(joinpath(dir, ".media"))
  png = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
  write(joinpath(dir, ".media", "Shot (1).png"), png)
  doc = joinpath(dir, "shot.md")
  write(doc, """
  # Shot

  ![Shot](.media/Shot%20%281%29.png)

  ![Far](https://example.com/far.png) and ![Gone](.media/gone.png)
  """)
  o = K.build_editor(doc)
  ow = Window(o, size=(800px, 600px))
  K.layout!(o)
  # The page goes to a folder that has no .media folder, as the Desktop has none
  out = joinpath(mktempdir(), "shot.html")
  K.write_html!(o, out)
  made = read(out, String)
  @test occursin("<img src=\"data:image/png;base64,$(K.base64encode(png))\" alt=\"Shot\">", made)
  # A picture from the web, and a file that isn't there, keep their addresses
  @test occursin("<img src=\"https://example.com/far.png\"", made) && occursin("<img src=\".media/gone.png\"", made)
  # The page that a blog makes from the same document keeps its files' addresses, as its pictures are copied beside it
  @test occursin("<img src=\".media/Shot%20%281%29.png\"", K.page_html(o))
  close(ow)
end

exit()
