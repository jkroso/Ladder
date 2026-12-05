# Tests for reactive `check` blocks (wired to sheets, inline sums, units, and block names)
# and multi-table `filter` rollups (`from: Table A, Table B`).
# Run with `julia -O0 --project=. test/engineering_rollup_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

@testset "reactive check blocks evaluate sheet values, units, and currency live" begin
  page = joinpath(dir, "spec.md")
  write(page, """
  # Product Verification

  ```sheet
  Enclosure mass = 160g
  PCB mass = 65g
  Total mass = enclosure mass + pcb mass
  Unit cost = 38USD
  ```

  Target budget is !`budget = 45USD`.

  ```check
  total_mass <= 250g
  unit_cost <= budget
  total_mass <= 200g
  ```
  """)

  e = K.build_editor(page)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=3, latest=true)
  frames()
  v = e.nodes[(:block, K.CHECK, page, 1)]

  # Without running any `julia` block, sheet values and inline sums evaluate reactively
  @test [r.went for r in v.results] == [:pass, :pass, :fail]
  @test occursin("225", v.results[3].said) && occursin("200", v.results[3].said)

  # Editing a sheet number updates the check results live on the next frame
  i = findfirst(==("Enclosure mass = 160g"), e.buf.lines)
  K.edit!(e.buf, (i, 0), (i, length(e.buf.lines[i])), "Enclosure mass = 120g")
  frames()
  @test [r.went for r in v.results] == [:pass, :pass, :pass]

  # Raising cost past budget flips the currency check to :fail
  j = findfirst(==("Unit cost = 38USD"), e.buf.lines)
  K.edit!(e.buf, (j, 0), (j, length(e.buf.lines[j])), "Unit cost = 52USD")
  frames()
  @test [r.went for r in v.results] == [:pass, :fail, :pass]

  # Clearing a sheet row removes its stale value instead of keeping the check green
  K.edit!(e.buf, (j, 0), (j, length(e.buf.lines[j])), "Unit cost = ")
  frames()
  @test v.results[2].went == :stop

  # Restoring a valid value immediately makes the check pass again
  K.edit!(e.buf, (j, 0), (j, length(e.buf.lines[j])), "Unit cost = 30USD")
  frames()
  @test [r.went for r in v.results] == [:pass, :pass, :pass]
  close(w)
end

@testset "reactive checks rerun after closing and reopening a page, and on inline sum edits" begin
  page = joinpath(dir, "reopen.md")
  write(page, """
  # Reopen Reactivity

  ```sheet
  Driveway width = 3.6m
  Driveway length = 50m
  Driveway cost = Driveway width * Driveway length * 135AUD/m^2
  Length = 10m
  ```

  ```check
  driveway_cost <= 35000AUD
  driveway_cost <= limit
  length([1, 2, 3]) == 3
  ```

  Budget cap is !`limit = 35000AUD`.
  """)

  # First window populates the shared PAGE_MODULES workspace
  e1 = K.build_editor(page)
  w1 = Window(e1, size=(900px, 700px))
  drive(w1, frames=2, latest=true).frames()
  close(w1)

  # Second window on the same path reuses PAGE_MODULES[page_key(page)]
  e2 = K.build_editor(page)
  w2 = Window(e2, size=(900px, 700px))
  (; frames) = drive(w2, frames=1, latest=true)
  frames()
  v = e2.nodes[(:block, K.CHECK, page, 1)]
  @test [r.went for r in v.results] == [:pass, :pass, :pass]

  # Editing a sheet variable in the reopened window updates checks on the very next frame
  row = findfirst(l -> startswith(l, "Driveway width"), e2.buf.lines)
  K.edit!(e2.buf, (row, 0), (row, length(e2.buf.lines[row])), "Driveway width = 29.8m")
  frames()
  @test v.results[1].went == :fail
  @test v.results[2].went == :fail
  @test v.results[3].went == :pass

  # Editing back below 35000AUD, then lowering the inline sum below the check block fails on frame 1
  K.edit!(e2.buf, (row, 0), (row, length(e2.buf.lines[row])), "Driveway width = 3.6m")
  frames()
  @test [r.went for r in v.results] == [:pass, :pass, :pass]

  lrow = findfirst(l -> occursin("limit = 35000AUD", l), e2.buf.lines)
  K.edit!(e2.buf, (lrow, 0), (lrow, length(e2.buf.lines[lrow])), "Budget cap is !`limit = 20000AUD`.")
  frames()
  @test v.results[1].went == :pass
  @test v.results[2].went == :fail
  close(w2)
end

@testset "multi-table filter rollups union page tables and CSV files" begin
  csv_path = joinpath(dir, "hardware.csv")
  write(csv_path, "Part,qty,Cost\nM3 Standoff,4,1.20\nRubber Foot,4,0.80\n")

  page = joinpath(dir, "bom.md")
  write(page, """
  # Combined BOM

  ## PCB BOM

  | Part | Qty | Cost | Footprint |
  |---|---|---|---|
  | ESP32-S3 | 1 | 4.50 | QFN |
  | 10k Resistor | 6 | 0.60 | 0402 |

  ## Enclosure Parts

  | Part | Qty | Cost | Material |
  |---|---|---|---|
  | Top Shell | 1 | 8.00 | ABS |
  | Bottom Shell | 1 | 7.50 | ABS |

  ## All Parts

  ```filter
  from: PCB BOM, Enclosure Parts, hardware.csv
  where: Cost >= 1
  sort: Cost, largest first
  ```
  """)

  e = K.build_editor(page)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=3, latest=true)
  frames()
  v = e.nodes[(:block, K.FILTER, page, 1)]
  d, s = K.filter_shown!(v)
  @test isempty(d.problem)
  @test K.source_words(v) == "3 tables"
  tbl = K.filter_table(d, s)
  # Header aligns case-insensitively (`qty` merged with `Qty`) and prepends `Source`
  @test tbl[1] == ["Source", "Part", "Qty", "Cost", "Footprint", "Material"]
  # 4 rows pass `Cost >= 1` (10k Resistor 0.60 and Rubber Foot 0.80 filtered out), sorted descending by Cost
  @test length(tbl) == 5
  @test [r[2] for r in tbl[2:end]] == ["Top Shell", "Bottom Shell", "ESP32-S3", "M3 Standoff"]
  @test [r[1] for r in tbl[2:end]] == ["Enclosure Parts", "Enclosure Parts", "PCB BOM", "hardware.csv"]
  @test tbl[4][5] == "QFN" && tbl[2][6] == "ABS"
end
