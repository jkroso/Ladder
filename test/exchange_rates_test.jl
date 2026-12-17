# Tests for the exchange rates that a sum uses to change one currency into
# another (exchange_rates.jl). A fake site gives the rates, so the tests need
# no internet. Run them with `KIP_FROZEN=1 julia -O0 --project=. test/exchange_rates_test.jl`.

@use Test: @test, @testset, @test_throws
@use Dates: Date
@use "../main" => K
@use "../exchange_rates" => X
@use "github.com/jkroso/Units.jl/Money" => Cash USD AUD EUR NZD JPY
@use "github.com/jkroso/Units.jl" kg
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive
@use "../shared" SUMS_AGAIN

const ANSWER = """{"amount":1.0,"base":"EUR","date":"2026-12-14","rates":{"AUD":1.6583,"USD":1.0754,"JPY":174.07}}"""
const answer = Ref{Union{String,Nothing}}(ANSWER)   # what the fake site gives, or nothing when it doesn't answer
const asks = Ref(0)
X.GETTER[] = (address, file) -> begin
  asks[] += 1
  answer[] === nothing && return false
  write(file, answer[])
  true
end
X.FILE[] = joinpath(mktempdir(), "rates.json")
X.AGAIN[] = 0.05   # Ladder asks again in the background this often, not every 30 seconds

"Forget the rates, as a new start of Ladder does"
restart!() = (X.KEPT[] = nothing; X.GOT[] = X.ASKED[] = 0.0)
"Wait up to `seconds` for Ladder to stop asking in the background, and say whether it stopped"
stops_asking(seconds=5) = (t = time(); while X.TRYING[] && time() - t < seconds; sleep(0.01) end; !X.TRYING[])
"Make the time Ladder got its rates, and the time it last asked, `hours` earlier"
older!(hours) = (X.GOT[] -= hours * 3600; X.ASKED[] -= hours * 3600)

@testset "a sum in one currency never asks for rates" begin
  answer[] = nothing
  @test convert(USD, 5USD) == 5USD
  @test 3 * 2.5USD == 7.5USD && 2AUD + 3AUD == 5AUD
  @test convert(AUD/kg, 2AUD/kg) == 2AUD/kg
  @test asks[] == 0
  answer[] = ANSWER
end

@testset "a sum converts at the bank's rate" begin
  @test convert(AUD, 10754USD) == 16583AUD
  @test convert(USD, 16583AUD) == 10754USD
  @test convert(EUR, 17407JPY) == 100EUR
  @test isapprox(Float64(convert(AUD, 3.43USD).value), 3.43 * 16583 / 10754, atol=1e-11)
  @test asks[] == 1
  @test X.rates().day == Date(2026, 12, 14)
  @test read(X.FILE[], String) == ANSWER
end

@testset "Ladder asks again once its rates are 24 hours old" begin
  convert(AUD, 1USD)
  @test asks[] == 1
  older!(23)
  convert(AUD, 1USD)
  @test asks[] == 1
  older!(2)
  answer[] = replace(ANSWER, "1.6583" => "1.7")
  @test convert(AUD, 10754USD) == 17000AUD
  @test asks[] == 2
end

@testset "when the site doesn't answer, a sum uses the kept rates and Ladder waits to ask again" begin
  answer[] = nothing
  older!(25)
  @test convert(AUD, 10754USD) == 17000AUD
  @test asks[] == 3
  @test convert(AUD, 10754USD) == 17000AUD
  @test asks[] == 3
  # The answer that didn't come leaves the kept file as it was
  @test occursin("1.7", read(X.FILE[], String)) && !isfile(X.FILE[] * ".part")
  X.ASKED[] -= 11 * 60
  convert(AUD, 1USD)
  @test asks[] == 4
end

@testset "after a restart Ladder reads its kept rates and doesn't ask while they're fresh" begin
  restart!()
  answer[] = ANSWER
  @test convert(AUD, 10754USD) == 17000AUD
  @test asks[] == 4
end

@testset "with no rates and no answer, a sum says why it can't convert" begin
  restart!()
  rm(X.FILE[])
  answer[] = nothing
  err = try convert(AUD, 1USD); nothing catch e; e end
  @test err isa ErrorException && occursin("frankfurter.dev", err.msg)
  # A broken answer is no answer
  X.ASKED[] = 0.0
  answer[] = "<html>gone</html>"
  @test_throws ErrorException convert(AUD, 1USD)
  @test !isfile(X.FILE[])
end

@testset "with no rates, Ladder asks again in the background until the site answers" begin
  restart!()
  rm(X.FILE[], force=true)
  answer[] = nothing
  before = SUMS_AGAIN[]
  err = try convert(AUD, 1USD); nothing catch e; e end
  @test err isa ErrorException && occursin("asks again every", err.msg)
  n = asks[]
  sleep(0.5)
  @test X.TRYING[] && asks[] > n + 2
  @test X.KEPT[] === nothing && SUMS_AGAIN[] == before
  answer[] = ANSWER
  @test stops_asking()
  # The pages run again what went wrong
  @test SUMS_AGAIN[] == before + 1
  @test read(X.FILE[], String) == ANSWER
  n = asks[]
  @test convert(AUD, 10754USD) == 16583AUD
  @test asks[] == n
end

@testset "a currency the bank has no rate for" begin
  restart!()
  answer[] = ANSWER
  err = try convert(NZD, 1USD); nothing catch e; e end
  @test err isa ErrorException && occursin("no exchange rate for NZD", err.msg)
end

const dir = mktempdir()
const page = joinpath(dir, "cost.md")
write(page, """
# Cost

The parts cost !`parts = 10754USD`, which is !`convert(AUD, parts)`, or !`parts in AUD`.
""")

@testset "a page's sums convert money" begin
  restart!()
  e = K.build_editor(page)
  w = Window(e, size=(1000px, 700px))
  (; frames) = drive(w, pressed=1)
  frames(4)
  @test K.made(e, "convert(AUD, parts)", 1) == ("16,583 AUD", false)
  # A sum like `parts in AUD` becomes convert(AUD, parts) as well
  @test any(l -> occursin("!`convert(AUD, parts)`, or !`convert(AUD, parts)`", l), e.buf.lines)
end

@testset "a sum that went wrong for want of rates shows its value when they come" begin
  restart!()
  rm(X.FILE[], force=true)
  answer[] = nothing
  path = joinpath(dir, "offline.md")
  write(path, """
  # Offline

  The parts cost !`cost = 10754USD`, which is !`convert(AUD, cost)`. A sheet:

  ```sheet
  Price = convert(AUD, cost)
  ```

  And !`2 + 2`.
  """)
  was = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    e = K.build_editor(path)
    w = Window(e, size=(1000px, 700px))
    (; frames) = drive(w, pressed=1)
    @test K.page_runs(e)
    shown(code) = get(e.nodes, (:inline, path, code, 1), nothing)
    sheet() = get(e.nodes, (:sheet_run, path, 1), nothing)
    settle() = (t = time(); while time() - t < 30; frames(1); K.page_busy(e) || return true; sleep(0.01) end; false)
    @test settle()
    @test shown("convert(AUD, cost)") isa Tuple && shown("convert(AUD, cost)")[2] === true
    @test sheet()[2][1].failed
    @test shown("2 + 2") == ("4", false)
    answer[] = ANSWER
    @test stops_asking()
    frames(1)
    @test settle()
    @test shown("convert(AUD, cost)") == ("16,583 AUD", false)
    @test !sheet()[2][1].failed
    @test shown("2 + 2") == ("4", false)
  finally
    K.CALC_ASYNC[] = was
  end
end
