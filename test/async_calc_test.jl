# Regression tests for asynchronous, content-keyed page calculations
# (sheets, page_values, inline_given!, and check blocks).
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/async_calc_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../blocks/sheet" => SheetMod
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px frame
@use "./drive" drive

@testset "safe Given equality with mixed Units.jl dimensions" begin
  u = SheetMod.units()
  g1 = SheetMod.Given(1 * u.m)
  g2 = SheetMod.Given(1 * u.kg)
  g3 = SheetMod.Given(1 * u.m)
  @test isequal(g1, g3)
  @test !isequal(g1, g2)
  @test g1 != g2
  d = Dict{Any,Int}(g1 => 1)
  d[g2] = 2
  @test d[g1] == 1 && d[g2] == 2
end

@testset "content-keyed page_values shared across besides and prose edits" begin
  dir = mktempdir()
  page = joinpath(dir, "shared.md")
  write(page, """
  # Shared

  Some prose here.

  ```sheet
  Span = 4m
  Load = 5kN/m
  Total = convert(kN, span * load)
  ```
  """)
  was_async = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = false
  try
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 700px))
    (; frames) = drive(w)
    frames(2)

    v1, t1 = K.page_values(e)
    @test haskey(v1, "total")
    @test isempty(t1)

    # Editing plain prose must reuse the exact cached Dict without recomputing
    K.edit!(e.buf, (3, 0), (3, 0), "More ")
    K.touch!(e)
    frames(1)
    v2, _ = K.page_values(e)
    @test v2 === v1

    # `besides` filters out named and transitively dependent rows while sharing the base evaluation
    v_sub, tied = K.page_values(e; besides=("span",))
    @test !haskey(v_sub, "span")
    @test !haskey(v_sub, "total")
    @test haskey(v_sub, "load")
    @test "total" in tied && !("span" in tied)

    # Repeated `besides` call returns identical cached Dict object
    v_sub2, _ = K.page_values(e; besides=("span",))
    @test v_sub2 === v_sub

    close(w)
  finally
    K.CALC_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "async sheets, page_values, inline_given!, and checks do not block UI frames" begin
  dir = mktempdir()
  page = joinpath(dir, "async.md")
  write(page, """
  # Async calc

  Inline total is !`total`.

  ```sheet
  Price = 10
  Qty = 3
  Total = (sleep(0.08); price * qty)
  ```

  ```check
  (sleep(0.08); total == 30)
  ```
  """)
  was_async = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    e = K.build_editor(page)
    w = Window(e, size=(1000px, 700px))
    (; frames) = drive(w)

    # Warm up JIT once synchronously on a quick frame, then test slow edit asynchronously
    frames(2)
    @test K.wait_calcs!(e; timeout=10.0)
    frames(2)
    @test K.wait_calcs!(e; timeout=10.0)
    frames(2)

    s_line = findfirst(==("```sheet"), e.buf.lines)
    sheet_content() = K.item(e, s_line + 1).content
    check_view() = e.nodes[(:block, K.CHECK, page, 1)]

    @test sheet_content().results[3].text == "30"
    @test length(check_view().results) == 1 && check_view().results[1].went == :pass

    # Edit Qty = 3 -> Qty = 4: frame must return quickly without blocking on sleep(0.08) * 3
    qty_line = findfirst(==("Qty = 3"), e.buf.lines)
    K.edit!(e.buf, (qty_line, 0), K.line_end(e.buf, qty_line), "Qty = 4")
    K.touch!(e)
    dt = @elapsed Base.invokelatest(frame, w)
    @test dt < 0.06
    # Previous sheet results stay visible while worker recomputes (no blank flash)
    @test sheet_content().results[3].text == "30"

    # Once background workers finish, subsequent frames reflect updated sheet, page_values, and check
    @test K.wait_calcs!(e; timeout=10.0)
    frames(2)
    @test K.wait_calcs!(e; timeout=10.0)
    frames(2)
    @test sheet_content().results[3].text == "40"
    @test K.page_values(e)[1]["total"] == 40
    @test length(check_view().results) == 1 && check_view().results[1].went == :fail

    # Clicking "Run again" re-runs async check
    cv = check_view()
    K.act!(cv, :again, w)
    frames(1)
    @test K.wait_calcs!(e; timeout=10.0)
    frames(1)
    @test cv.results[1].went == :fail

    close(w)
  finally
    K.CALC_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "a row of a sheet loads a file of the page's folder with @use" begin
  # Once with the sheet worked out in the frame, and once on a worker thread. Each has a file of its own,
  # so the row loads it for the first time.
  for async in (false, true)
    dir = mktempdir()
    page = joinpath(dir, "idea.md")
    write(joinpath(dir, "solar.jl"), "double(x) = 2x\n")
    write(page, """
    # Idea

    ```sheet
    Panels = 21
    Output = @use("./solar.jl").double(panels)
    ```
    """)
    was_async = K.CALC_ASYNC[]
    K.CALC_ASYNC[] = async
    try
      e = K.build_editor(page)
      w = Window(e, size=(1000px, 700px))
      (; frames) = drive(w)
      frames(2)
      @test K.wait_calcs!(e; timeout=10.0)
      frames(2)
      s_line = findfirst(==("```sheet"), e.buf.lines)
      results = K.item(e, s_line + 1).content.results
      @test results[2].text == "42"
      @test !results[2].failed
      close(w)
    finally
      K.CALC_ASYNC[] = was_async
      rm(dir; recursive=true, force=true)
    end
  end
end
