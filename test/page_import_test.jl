# Tests for importing variables from another Markdown page via `@use "./other.md"`.
# Run with `julia -O0 --project=. test/page_import_test.jl`.

@use Test: @test, @testset, @test_throws
@use "../main" => K
@use "../blocks/sheet" properties_at
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
# Helper so Kip's static line scanner does not treat test fixture lines as real imports
md_use(rest::AbstractString) = "@" * "use " * rest

@testset "load_page_vars and PageVars API" begin
  K.clear_page_import_caches!()
  src = joinpath(dir, "source.md")
  write(src, """
  # Ship Design

  ```sheet
  Cost per ship = 40000USD
  Speed = 12km/hr
  Double cost = cost per ship * 2
  ```

  Target budget is !`target_budget = 50000USD`.
  """)

  pv = K.load_page_vars("./source.md", dir)
  @test pv isa K.PageVars
  @test :cost_per_ship in propertynames(pv)
  @test :speed in propertynames(pv)
  @test :double_cost in propertynames(pv)
  @test :target_budget in propertynames(pv)
  @test pv.cost_per_ship == 40000 * K.Cash.USD
  @test pv.double_cost == 80000 * K.Cash.USD
  @test pv.target_budget == 50000 * K.Cash.USD
  @test occursin("source.md", string(pv))
  @test occursin("4 values", string(pv))
  @test_throws ErrorException pv.no_such_var
  @test_throws ErrorException K.load_page_vars("./missing.md", dir)
end

@testset "all @use Markdown forms in sheets, inline sums, and check blocks" begin
  K.clear_page_import_caches!()
  base_md = joinpath(dir, "base.md")
  write(base_md, """
  # Base Specs

  ```sheet
  Ship cost = 40000USD
  Cruise speed = 10km/hr
  Ship life = 20yr
  ```
  """)

  consumer = joinpath(dir, "consumer.md")
  write(consumer, """
  # Consumer Analysis

  ```sheet
  Base = $(md_use("\"./base.md\""))
  From dot = base.ship_cost
  Direct dot = $( "@" * "use(\"./base.md\").cruise_speed" )
  $(md_use("\"./base.md\" ship_cost cruise_speed => spd"))
  Annual = ship cost / 20
  Trip hours = 100km / spd
  ```

  Annual cost is !`annual` and cruise speed is !`spd`.

  ```check
  from_dot == 40000USD
  direct_dot == 10km/hr
  annual == 2000USD
  ```
  """)

  e = K.build_editor(consumer)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=3, latest=true)
  frames()

  # Check `check` block passed all three imported-variable checks
  v = e.nodes[(:block, K.CHECK, consumer, 1)]
  @test [r.went for r in v.results] == [:pass, :pass, :pass]

  # Check sheet autocomplete (`properties_at`) lists variables of `Base`
  s_line = findfirst(==("```sheet"), e.buf.lines)
  t_line = findnext(==("```"), e.buf.lines, s_line + 1)
  rows = [K.parts(l) for l in e.buf.lines[s_line+1:t_line-1]]
  props = K.sheet_work(() -> properties_at(rows, 2, ["base"]), e)
  @test "ship_cost" in props
  @test "cruise_speed" in props
  @test "ship_life" in props

  close(w)
end

@testset "splat and alias @use forms in sheets and workspace code" begin
  K.clear_page_import_caches!()
  src = joinpath(dir, "splat_src.md")
  write(src, """
  ```sheet
  Alpha = 3
  Beta = 4
  ```
  """)

  dst = joinpath(dir, "splat_dst.md")
  write(dst, """
  ```sheet
  $(md_use("\"./splat_src.md\"..."))
  Diag = sqrt(alpha^2 + beta^2)
  ```

  ```check
  diag == 5
  alpha == 3
  beta == 4
  ```
  """)

  e = K.build_editor(dst)
  w = Window(e, size=(900px, 700px))
  drive(w, frames=3, latest=true).frames()
  v = e.nodes[(:block, K.CHECK, dst, 1)]
  @test [r.went for r in v.results] == [:pass, :pass, :pass]

  # Also test `@use "./splat_src.md" => S` in the page's Julia workspace (usual_module)
  m = K.workspace(e)
  res = K.run_in(m, md_use("\"./splat_src.md\" => S") * "\nS.alpha + S.beta", dst)
  @test res == 7

  res2 = K.run_in(m, md_use("\"./splat_src.md\" alpha => a1 beta => b1") * "\na1 * b1", dst)
  @test res2 == 12

  close(w)
end

@testset "live reactivity when an imported page is edited in an open window" begin
  K.clear_page_import_caches!()
  src = joinpath(dir, "live_src.md")
  dst = joinpath(dir, "live_dst.md")
  write(src, """
  ```sheet
  Unit price = 100USD
  ```
  """)
  write(dst, """
  ```sheet
  $(md_use("\"./live_src.md\" unit_price"))
  Total = unit price * 5
  ```

  ```check
  total == 500USD
  total == 1000USD
  ```
  """)

  e_src = K.build_editor(src)
  w_src = Window(e_src, size=(800px, 600px))
  f_src = drive(w_src, frames=2, latest=true).frames
  f_src()

  e_dst = K.build_editor(dst)
  w_dst = Window(e_dst, size=(800px, 600px))
  f_dst = drive(w_dst, frames=3, latest=true).frames
  f_dst()

  v = e_dst.nodes[(:block, K.CHECK, dst, 1)]
  @test [r.went for r in v.results] == [:pass, :fail]

  # Edit Unit price in live_src.md WITHOUT saving to disk; live_dst.md should update live
  row = findfirst(==("Unit price = 100USD"), e_src.buf.lines)
  K.edit!(e_src.buf, (row, 0), (row, length(e_src.buf.lines[row])), "Unit price = 200USD")
  f_src()
  f_dst()
  @test [r.went for r in v.results] == [:fail, :pass]

  close(w_dst)
  close(w_src)
end

@testset "chained imports, subdirectories, and cycle detection" begin
  K.clear_page_import_caches!()
  sub = joinpath(dir, "nested")
  mkpath(sub)
  a = joinpath(dir, "chain_a.md")
  b = joinpath(sub, "chain_b.md")
  c = joinpath(sub, "chain_c.md")
  write(a, "```sheet\nBase val = 10\n```\n")
  write(b, "```sheet\n$(md_use("\"../chain_a.md\" base_val"))\nMid val = base val * 3\n```\n")
  write(c, "```sheet\n$(md_use("\"./chain_b.md\" mid_val"))\nFinal val = mid val + 5\n```\n")

  pv = K.load_page_vars("./chain_c.md", sub)
  @test pv.final_val == 35

  # Cyclic import detection
  cyc1 = joinpath(dir, "cyc1.md")
  cyc2 = joinpath(dir, "cyc2.md")
  write(cyc1, "```sheet\n$(md_use("\"./cyc2.md\" y"))\nX = y + 1\n```\n")
  write(cyc2, "```sheet\n$(md_use("\"./cyc1.md\" x"))\nY = x + 1\n```\n")
  # Inside sheets, row errors are caught per-row, while direct load_page_vars on a self-cycle throws cleanly
  # Verify cycle error is reported clearly in the sheet row rather than overflowing the stack
  res = K.sheet_work(() -> K.tally([("Val", "@" * "use(\"./cyc1.md\").x")]), cyc1)
  @test res[1].failed
  @test occursin("Cyclic", res[1].text)
end

# The app works a page out on a worker thread and runs it from the top down: see code/page_run.jl
@testset "with background calculation, importing pages run again only when a page they import changes" begin
  K.clear_page_import_caches!()
  was_async = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    src = joinpath(dir, "bg_src.md")
    write(src, "```sheet\nPrice = 3\n```\n")
    # Each page gives a value that differs on each run, as a `Ref` isn't equal to the one before
    page(name, k) = (p = joinpath(dir, name); write(p, """
      ```sheet
      $(md_use("\"./bg_src.md\" price"))
      Total = price * $k
      ```

      A box: !`box = Ref(total)`.

      ```check
      total == $(3k)
      total == $(5k)
      ```
      """); p)
    a, b = page("bg_a.md", 2), page("bg_b.md", 10)
    e_src = K.build_editor(src); w_src = Window(e_src, size=(800px, 600px))
    e_a = K.build_editor(a); w_a = Window(e_a, size=(800px, 600px))
    e_b = K.build_editor(b); w_b = Window(e_b, size=(800px, 600px))
    fs = [drive(w, frames=3, latest=true).frames for w in (w_src, w_a, w_b)]
    settle() = for _ in 1:20; foreach(f -> f(), fs); sleep(0.05) end
    settle()
    @test K.page_runs(e_a) && K.page_runs(e_b)
    va, vb = e_a.nodes[(:block, K.CHECK, a, 1)].results, e_b.nodes[(:block, K.CHECK, b, 1)].results
    @test [r.went for r in va] == [:pass, :fail]
    @test [r.went for r in vb] == [:pass, :fail]
    before = K.IMPORTS_VERSION[]
    settle()
    # Neither page's own new box, nor the other page's, makes a page run again
    @test K.IMPORTS_VERSION[] == before

    row = findfirst(==("Price = 3"), e_src.buf.lines)
    K.edit!(e_src.buf, (row, 0), (row, length(e_src.buf.lines[row])), "Price = 5")
    settle()
    va, vb = e_a.nodes[(:block, K.CHECK, a, 1)].results, e_b.nodes[(:block, K.CHECK, b, 1)].results
    @test [r.went for r in va] == [:fail, :pass]
    @test [r.went for r in vb] == [:fail, :pass]
    before = K.IMPORTS_VERSION[]
    settle()
    @test K.IMPORTS_VERSION[] == before
    foreach(close, (w_b, w_a, w_src))
  finally
    K.CALC_ASYNC[] = was_async
  end
end
