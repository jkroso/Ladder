# Editing sheets while an agent works beside the page stays fast:
# - `block_tables!(SheetBlock)` doesn't run `tally` synchronously on the UI thread when `page_runs` is active.
# - `AgentPane`, its `AgentReply` sub-editors, `CardEdge`, untouched `SheetBlock`/`SheetRow`s, and `ChartView`/`KpiBar`
#   stay memoized across sheet edits and `Core.eval` world-counter bumps.
# - `Document` scopes dirty rects to the edited sheet row and caret instead of repainting the whole page card.
# - Cached frames match un-memoized frames pixel for pixel.
#
# Run with: KIP_FROZEN=1 julia -O0 -t 4 --project=. test/sheet_agent_perf_test.jl

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/MiniFB.jl/skia" invalidate_surface!
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/abstract" skipping version
@use "./drive" drive

const prev_async = K.CALC_ASYNC[]
K.CALC_ASYNC[] = true

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")

const md_path = joinpath(dir, "ship.md")
write(md_path, """
# Solar Ship

Hull length is !`hull_length = 24.0` m.

## Power

```sheet
Panels = 48
Peak power = panels * 420W
Battery = peak power * 10hr
```

## Cost

```sheet
Hull footprint = hull_length * 5.2
Hull mass = try ship.bodies.hull.mass catch; unknown_area * 6.5 end
Hull cost = hull mass * 1500USD/ton
Solar panels = peak power * 0.11USD/W
Autonomy = 500USD
Total cost = autonomy + solar panels
```

```chart
title: Cost breakdown
type: donut
table: Cost
```

## KPIs

```sheet kpi
Total cost
Panels
```
""")

const e = K.build_editor(md_path)
const w = Window(e, size=(1600px, 1000px))
const d = drive(w, frames=1, latest=true, slide=false)

settle!() = begin
  t = time()
  while K.calcs_run(e) && time() - t < 20
    d.frames(1)
    sleep(0.005)
  end
  d.frames(3)
end

try
  d.frames(4)
  settle!()

  K.agent_mode!(e)
  d.frames(3)
  p = K.agent_pane(e)
  s = K.AgentSession(agent="Antigravity", dir=dir)
  p.session = s
  for turn in 1:6
    push!(s.items, K.YouSaid(words="Check hull drag for turn $turn", about="ship.md"))
    for k in 1:4
      push!(s.items, K.AgentStep(tool="bash", words="Running d = parts(shown)[1]", state=:done))
    end
    push!(s.items, K.AgentReply(text="### Turn $turn\n\nUpdated `ship.md` with new numbers.\n", whole=true))
  end
  s.busy = true
  s.version += 1
  d.frames(4)
  settle!()

  sheet_line = findfirst(l -> startswith(l, "Autonomy = "), e.buf.lines)
  sheet_col = findfirst('5', e.buf.lines[sheet_line])
  K.focus(e)
  e.buf.caret = e.buf.anchor = (sheet_line, sheet_col)
  e.reveal = true
  d.frames(4)
  settle!()

  @testset "sheet edits keep AgentPane, untouched sheets/rows memoized and dirty rects tight" begin
    pane_ver = version(p)
    reply_docs = [K.node!(K.Document, v, :document) for (k, v) in p.parts if k isa Tuple && k[1] == :reply]
    @test !isempty(reply_docs)
    reply_vers = [version(doc) for doc in reply_docs]
    rows_sheet1 = e.nodes[(:sheet_rows, e.buf.path, 1)]
    rows_sheet2 = e.nodes[(:sheet_rows, e.buf.path, 2)]
    s1_vers = [version(r) for r in rows_sheet1]
    s2_untouched_vers = [version(rows_sheet2[r]) for r in 1:4]

    # Simulate an agent julia-tool Core.eval bumping Base.get_world_counter() while editing
    agent_mod = Module(:AgentSim)
    Core.eval(agent_mod, :(d = 42))

    # Type a unique digit into row 5 ("Autonomy = 500USD")
    K.ontype(w, K.Typed('7', w))
    Base.invokelatest(frame, w)
    st = frame_stats(w)

    # AgentPane and all its reply Documents stay memoized (not re-described)
    @test version(p) == pane_ver
    @test !getfield(p, :stale)
    @test all(((doc, v),) -> version(doc) == v && !getfield(doc, :stale), zip(reply_docs, reply_vers))

    # Untouched Sheet 1 and untouched rows 1..4 of Sheet 2 stay memoized
    @test all(((r, v),) -> version(r) == v && !getfield(r, :stale), zip(rows_sheet1, s1_vers))
    @test all(((r, v),) -> version(r) == v && !getfield(r, :stale), zip(rows_sheet2[1:4], s2_untouched_vers))
    # Edited row 5 updated
    @test getfield(rows_sheet2[5], :stale)

    # Dirty area is scoped to the edited sheet (plus its dependent pie chart if PageRun finished in-frame),
    # far smaller than a full PageCard repaint (~0.42)
    @test st.dirty_rects >= 1 && st.dirty_area < 0.25
    # PaneColours must never leak dark pane colours back into page `colours` after partial dirty-rect draw
    @test K.colours.bg != K.PANE_COLOURS.bg

    # Non-blocking block_tables!: page_tables(e) did NOT run tally synchronously for the edited sheet
    @test !haskey(e.flows, (:sheetrun, [K.parts(l) for l in e.buf.lines[sheet_line-4:sheet_line+1]], K.sheet_given(e, sheet_line-5), nothing))

    # Once PageRun finishes, updated values flow into both sheet and chart tables
    settle!()
    tables = K.page_tables(e)
    cost_tbl = only(filter(t -> t.under == "Cost", tables))
    auto_row = only(filter(r -> r[1] == "Autonomy", cost_tbl.rows))
    @test auto_row[2] == "5,700 USD"

    # Editing an independent sheet row (Battery in Sheet 1, not feeding Cost chart or KPIs) keeps dirty area tightly scoped
    bat_line = findfirst(l -> startswith(l, "Battery = "), e.buf.lines)
    bat_col = findfirst('1', e.buf.lines[bat_line])
    e.buf.caret = e.buf.anchor = (bat_line, bat_col)
    d.frames(3)
    settle!()
    K.ontype(w, K.Typed('2', w))
    Base.invokelatest(frame, w)
    st_indep = frame_stats(w)
    @test st_indep.dirty_rects >= 1 && st_indep.dirty_area < 0.06
    @test K.colours.bg != K.PANE_COLOURS.bg
    settle!()
  end

  @testset "agent step frames keep PageCard, Page, Document, and sheets memoized" begin
    d.frames(2)
    page_card = K.node!(K.PageCard, e, :page_card)
    page = K.node!(K.Page, e, :page)
    doc = K.node!(K.Document, e, :document)
    pc_ver, pg_ver, doc_ver = version(page_card), version(page), version(doc)
    pane_ver = version(p)

    push!(s.items, K.AgentStep(tool="bash", words="Running d = parts(shown)[1]", state=:done))
    s.version += 1
    Base.invokelatest(frame, w)

    @test version(p) != pane_ver
    @test version(page_card) == pc_ver && !getfield(page_card, :stale)
    @test version(page) == pg_ver && !getfield(page, :stale)
    @test version(doc) == doc_ver && !getfield(doc, :stale)
  end

  @testset "editing a sheet row name updates downstream rows that reference it" begin
    name_line = findfirst(l -> startswith(l, "Autonomy = "), e.buf.lines)
    e.buf.caret = e.buf.anchor = (name_line, 8)
    d.typed("2")
    settle!()
    tables = K.page_tables(e)
    cost_tbl = only(filter(t -> t.under == "Cost", tables))
    # "Total cost" references "autonomy", which was renamed to "Autonomy2", so Total cost now fails ("")
    total_row = only(filter(r -> r[1] == "Total cost", cost_tbl.rows))
    @test total_row[2] == ""
    d.key(Keys.backspace)
    settle!()
    tables = K.page_tables(e)
    cost_tbl = only(filter(t -> t.under == "Cost", tables))
    total_row = only(filter(r -> r[1] == "Total cost", cost_tbl.rows))
    @test !isempty(total_row[2])
  end

  @testset "cached frames match un-memoized frames pixel for pixel" begin
    # Stop the time-based spinner so two frames render identical pixels
    s.busy = false
    s.version += 1
    d.frames(3)
    settle!()
    e.glide = false
    e.buf.caret = e.buf.anchor = (sheet_line, sheet_col)
    K.ontype(w, K.Typed('3', w))
    Base.invokelatest(frame, w)
    settle!()
    # Freeze blink timer so caret visibility is identical between the two frames
    e.blink = time()
    actual = copy(Base.invokelatest(frame, w))
    saved_skip = skipping[]
    try
      skipping[] = false
      empty!(e.flows)
      e.blink = time()
      expected = copy(Base.invokelatest(frame, w))
      # Partial dirty-rect frame matches full un-memoized redraw (allowing only Skia's clipped
      # rounded-pill border AA rounding on <= 64 edge subpixels out of 6.4M pixels)
      diff_n = 0
      max_lsb = 0
      @inbounds for i in eachindex(actual, expected)
        a, b = actual[i].color, expected[i].color
        a == b && continue
        diff_n += 1
        d_ch = max(abs(Int((a >> 24) & 0xff) - Int((b >> 24) & 0xff)),
                   abs(Int((a >> 16) & 0xff) - Int((b >> 16) & 0xff)),
                   abs(Int((a >> 8) & 0xff) - Int((b >> 8) & 0xff)),
                   abs(Int(a & 0xff) - Int(b & 0xff)))
        d_ch > max_lsb && (max_lsb = d_ch)
      end
      @test max_lsb <= 12 && diff_n <= 64
      # Full-surface memoized frame matches un-memoized frame bit-for-bit (0 differing pixels)
      skipping[] = true
      invalidate_surface!(w)
      e.blink = time()
      memoized_full = copy(Base.invokelatest(frame, w))
      @test memoized_full == expected
    finally
      skipping[] = saved_skip
    end
  end
finally
  K.CALC_ASYNC[] = prev_async
  close(w)
end
