# Comprehensive tests for live interactive HTML exports across all Ladder components.
# Run with: KIP_FROZEN=1 julia -O0 --project=. test/live_html_test.jl

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" frame
@use "../html" html
@use "../html_runtime" RawHtml json_safe json_script wrap_live with_html_ctx need! runtime_css runtime_js
@use "../main" => K
const px = K.px

@testset "core HTML runtime & on-demand emission" begin
  plain = html(["# Hello", "", "Just some **text** and a %%hidden%% comment."], title="Plain")
  @test occursin("<h1>Hello</h1>", plain)
  @test occursin("<strong>text</strong>", plain)
  @test !occursin("hidden", plain)
  @test !occursin("<script", plain)

  raw = html(["Check: !`x`"], value=code -> code == "x" ? RawHtml("<span class=\"live-val\">42</span>") : nothing)
  @test occursin("<span class=\"live-val\">42</span>", raw)

  s = json_script(Dict("x" => "</script><!--bad"))
  @test !occursin("</script><!--", s)
  @test occursin("<\\/script>", s)
  @test occursin("<\\!--", s)

  todos = html(["# Tasks", "", "- [ ] First task", "- [x] Done task"])
  @test occursin("data-ladder-todo=\"First task\"", todos)
  @test occursin("data-ladder-todo=\"Done task\"", todos)
  @test !occursin("disabled", todos)
  @test occursin("window.Ladder", todos)
  @test occursin("initTodos", todos)

  fns = html(["See note[^a].", "", "[^a]: Details here."])
  @test occursin("fnref-a", fns)
  @test occursin("ladder-fn-pop", fns)

  cm = html(["Look at {==these words==}{>>Check this<<} and %%secret%%."])
  @test occursin("data-ladder=\"comments\"", cm)
  @test occursin("Check this", cm)
  @test !occursin("secret", cm)

  tbl = html(["## Costs", "", "| Item | Price |", "| --- | ---: |", "| Wood | 50 |"])
  @test occursin("data-ladder-table=\"Costs\"", tbl)
  @test occursin("data-mark-key=\"Wood\"", tbl)
end

# Helper to build an editor, lay out a couple frames, and export page_html
export_page(path::AbstractString; frames_n::Int=3) = begin
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 1200px))
  try
    for _ in 1:frames_n
      frame(w)
    end
    return K.page_html(e)
  finally
    close(w)
  end
end

const out_dir = mktempdir()
const e2e_dir = "/tmp/ladder-html-e2e"
mkpath(e2e_dir)

@testset "all built-in blocks & inline components export alive" begin
  csv_path = joinpath(out_dir, "sales.csv")
  write(csv_path, "Month,Sales,Costs\nJan,120,80\nFeb,180,95\nMar,240,110\n")
  json_path = joinpath(out_dir, "data.json")
  write(json_path, "{\"project\": \"Ladder\", \"items\": [1, 2, 3]}\n")
  folded_path = joinpath(out_dir, "sample.folded")
  write(folded_path, "main;parse;lex 40\nmain;parse;ast 60\nmain;render 100\n")
  log_path = joinpath(out_dir, "app.jsonl")
  write(log_path, "{\"ts\":\"2026-12-08T10:00:00Z\",\"level\":\"info\",\"msg\":\"started\"}\n{\"ts\":\"2026-12-08T10:00:05Z\",\"level\":\"error\",\"msg\":\"disk full\"}\n")

  # Custom file-defined block with optional html(node) hook
  write(joinpath(out_dir, "badge.jl"), """
  struct Badge
    text::String
  end
  badge(lines) = Badge(strip(get(lines, 1, "OK")))
  html(b::Badge) = "<div class=\\"custom-badge\\">" * b.text * "</div>"
  """)

  all_md = joinpath(out_dir, "all.md")
  write(all_md, """
  # All Components Live Export

  Here is a live inline sum: !`price = 25` and double is !`price * 2`.
  Here is an inline sparkline: !`sparkline(10, 20, 15, 35, 28)`.
  Here is an inline toggle: !`Toggle(on=true)`.
  Here is a footnote[^fn1] and a {==commented phrase==}{>>Looks great<<}.

  [^fn1]: Footnote body text.

  ## Budget

  | Item | Cost |
  | --- | ---: |
  | Timber | 400 |
  | Screws | 50 |

  ```form
  to: Budget
  ```

  ```save
  from: Budget
  to: budget_out.csv
  ```

  ```chart
  from: Budget
  kind: bars
  title: Budget Breakdown
  ```

  ```sheet
  Width = 10m
  Height = 2.5m
  Area = Width * Height
  ```

  ```spreadsheet
  | Wall | Length | Height | Area |
  | North | 12m | 2.4m | = B2 * C2 |
  | East | 8m | 2.4m | = B3 * C3 |
  | Total | | | = sum(D2:D3) |
  ```

  ```filter
  from: sales.csv
  ```

  ## Tasks

  - [ ] Dig trench 2026-12-10
  - [x] Order timber 2026-12-09
  - [ ] Pour concrete

  ```board
  ```

  ```calendar
  month: 2026-12
  ```

  ```schedule
  start: 2026-12-09

  Dig trench | 2 days
  Pour concrete | after Dig trench
  ```

  ```day
  2026-12-10
  ```

  ```timelog
  rate: 100
  2026-12-08 09:00-10:30 | Framing
  ```

  ```mermaid
  flowchart LR
    A[Edit] --> B[Export]
  ```

  ```d2
  a: Client
  b: Server
  a -> b: HTTPS
  ```

  ```sketch
  box 10,10 120,60 "Hello"
  ```

  ```signature
  name: Jane Doe
  ```

  ```ask
  Which colour?
  Size: 24px (12px to 64px)
  Colour: #9c5626
  (x) Warm
  ( ) Cool
  > Looks good
  ```

  ```check
  1 + 1 == 2
  2 * 3 == 7
  ```

  ```contact
  Ada Lovelace
  role: Engineer
  email: ada@example.com
  phone: 0400 123 456
  ```

  ```find
  Dig
  ```

  ```ui
  Column(Checkbox(label="Enable feature", checked=true),
         Slider(value=17, min=11, max=40, step=1))
  ```

  ```result
  2 + 2
  ```

  ```view
  data.json
  ```

  ```view
  sample.folded
  ```

  ```view
  app.jsonl
  ```

  ```badge
  Ship It
  ```
  """)

  out = export_page(all_md; frames_n=4)
  write(joinpath(e2e_dir, "all.html"), out)

  # Verify every component exported with live hooks (no raw code fallbacks!)
  @test occursin("data-ladder=\"sheet\"", out)
  @test occursin("data-ladder=\"spreadsheet\"", out)
  @test !occursin("language-spreadsheet", out)
  @test occursin("data-ladder=\"sum\"", out)
  @test occursin("data-ladder=\"sparkline\"", out)
  @test occursin("data-ladder=\"table\"", out)
  @test occursin("data-ladder=\"form\"", out)
  @test occursin("data-ladder=\"save\"", out)
  @test occursin("data-ladder=\"chart\"", out)
  @test occursin("data-ladder=\"board\"", out)
  @test occursin("data-ladder=\"calendar\"", out)
  @test occursin("data-ladder=\"schedule\"", out)
  @test occursin("data-ladder=\"day\"", out)
  @test occursin("data-ladder=\"timelog\"", out)
  @test occursin("data-ladder=\"panzoom\"", out)
  @test occursin("data-ladder=\"signature\"", out)
  @test occursin("data-ladder=\"ask\"", out)
  @test occursin("data-ladder=\"check\"", out)
  @test occursin("data-ladder=\"contact\"", out)
  @test occursin("data-ladder=\"find\"", out)
  @test occursin("data-ladder=\"ui\"", out)
  @test !occursin("language-ui", out)
  @test occursin("<pre>4</pre>", out)
  @test occursin("data-ladder=\"json\"", out)
  @test occursin("data-ladder=\"flame\"", out)
  @test occursin("data-ladder=\"logs\"", out)
  @test occursin("custom-badge", out) && occursin("Ship It", out)
  @test occursin("window.LadderFormula", out)
end

@testset "real Ladder pages export alive" begin
  # components.md: UI.jl widgets, page_theme/font/size bindings, STLViewer 3D, ListTree, Inspector, Audio/Video
  comp_html = export_page(joinpath(K.pages_dir[], "components.md"); frames_n=4)
  write(joinpath(e2e_dir, "components.html"), comp_html)
  @test !occursin("language-ui", comp_html)
  @test occursin("data-page-bind=\"theme\"", comp_html)
  @test occursin("data-page-bind=\"font\"", comp_html)
  @test occursin("data-page-bind=\"size\"", comp_html)
  @test occursin("data-ladder=\"mesh3d\"", comp_html)
  @test occursin("data-ladder=\"tree\"", comp_html)
  @test occursin("data-ladder=\"inspector\"", comp_html)
  @test occursin("data-ladder=\"media\"", comp_html)
  @test occursin("ld-toggle", comp_html)
  @test occursin("ld-fspath", comp_html)

  # schedule.md
  sched_html = export_page(joinpath(K.pages_dir[], "schedule.md"); frames_n=3)
  write(joinpath(e2e_dir, "schedule.html"), sched_html)
  @test occursin("data-ladder=\"schedule\"", sched_html)

  # counter.md (file-defined custom block)
  cnt_html = export_page(joinpath(K.pages_dir[], "counter.md"); frames_n=3)
  write(joinpath(e2e_dir, "counter.html"), cnt_html)
  @test occursin("Clicked", cnt_html) && !occursin("language-counter", cnt_html)

  # welcome.md (full showcase page!)
  wel_html = export_page(joinpath(K.pages_dir[], "welcome.md"); frames_n=3)
  write(joinpath(e2e_dir, "welcome.html"), wel_html)
  @test length(wel_html) > 10_000 && occursin("window.Ladder", wel_html)
end

exit()
