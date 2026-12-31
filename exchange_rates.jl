# The exchange rates that a sum uses to change one currency into another,
# like convert(AUD, 3.43USD) or 3.43USD in AUD. Units.jl has no rates of its
# own. It asks the function Units.Money.exchange_rate, and this file gives
# that function a method.
#
# The rates are the European Central Bank's. The bank sets them once each
# working day, at about 4 pm in Frankfurt, for about 30 currencies. Ladder
# gets them from frankfurter.dev, a free site that gives the bank's rates and
# needs no key. Ladder keeps the site's answer in
# ~/Library/Caches/Ladder/rates.json, so a sum still converts with no internet.
#
# A sum that converts money waits while Ladder asks the site, for 5 seconds at
# most. Ladder asks again only when its rates are more than 24 hours old. When
# the site doesn't answer, the sum uses the rates that Ladder kept, however
# old they are, and Ladder waits 10 minutes before it asks again. A sum in one
# currency, like 3 * 2.5USD, never asks.
#
# When Ladder has no rates at all, as on its first start with the Mac offline,
# a sum that converts money goes wrong. Ladder then asks the site again every 30
# seconds, in the background, until it answers. Each page then runs again its
# sums that went wrong, so they show their values once the Mac is online.
#
# main.jl loads this file.

@use "github.com/jkroso/Units.jl/Money" => Cash
@use "github.com/jkroso/JSON.jl/read"
@use Dates: Date
@use "github.com/jkroso/UI.jl/Interface/Web/fetch" => Webfetch
@use "./app/facts" caches_dir
@use "./shared" SUMS_AGAIN STARTUP_WAKE

"The address that gives the European Central Bank's latest rates"
const SOURCE = "https://api.frankfurter.dev/v1/latest"
const FRESH = 24 * 3600.0  # seconds that Ladder uses its rates for before it asks again
const RETRY = 600.0        # seconds that Ladder waits to ask again when the site didn't answer
const WAIT = 5             # seconds that a sum waits for the site's answer
"Seconds between the asks in the background while Ladder has no rates at all"
const AGAIN = Ref(30.0)

"The file that keeps the site's last answer, or \"\" for the one in ~/Library/Caches/Ladder"
const FILE = Ref("")
file() = isempty(FILE[]) ? joinpath(caches_dir(), "rates.json") : FILE[]

"How much of each currency one euro buys, on the bank's `day`"
struct Rates
  day::Date
  buys::Dict{Symbol,Rational{Int128}}
end

"""
The rates in the site's answer `text`. Each rate is a fraction, exact as the
bank wrote it, so 1.6583 is 16583//10000 and a conversion has no rounding.
"""
read_rates(text::AbstractString) = begin
  data = parse(MIME("application/json"), text)
  buys = Dict{Symbol,Rational{Int128}}(Symbol(k) => rationalize(Int128, v) for (k, v) in data["rates"])
  buys[Symbol(data["base"])] = 1
  Rates(Date(data["date"]), buys)
end

"Get what's at `address` into `file` with curl, and say whether it came"
curl(address, file) = (job = Webfetch.start(address, file; connect=WAIT, seconds=WAIT); wait(job); success(job))

"What gets the site's answer: a function of the address and a file, as `curl` is. A test gives its own."
const GETTER = Ref{Function}(curl)

const KEPT = Ref{Union{Rates,Nothing}}(nothing)   # the rates in use
const GOT = Ref(0.0)                              # when the site gave them, as time() says
const ASKED = Ref(0.0)                            # when Ladder last asked the site
const LOCK = ReentrantLock()
const TRYING = Threads.Atomic{Bool}(false)        # Ladder asks again in the background: see `try_again!`

# The app's build draws the welcome page, which converts money, and the app keeps
# what these held then. Each start of Ladder begins with none of it.
__init__() = (KEPT[] = nothing; GOT[] = ASKED[] = 0.0; TRYING[] = false; nothing)

"Ask the site for the latest rates, and keep its answer in `file()`. Nothing means it didn't answer, or gave no rates."
ask() = begin
  part = file() * ".part"
  mkpath(dirname(part))
  rates = try
    GETTER[](SOURCE, part) ? read_rates(read(part, String)) : nothing
  catch
    nothing
  end
  rates === nothing ? rm(part, force=true) : mv(part, file(), force=true)
  rates
end

"""
The rates to use now: the kept ones while they're fresh, else new ones from
the site. Ladder doesn't ask in the `RETRY` seconds after the site didn't
answer, and it uses the kept rates while it can't get new ones. Nothing means
Ladder has no rates at all.
"""
rates() = lock(LOCK) do
  if KEPT[] === nothing && isfile(file())
    KEPT[] = try read_rates(read(file(), String)) catch end
    KEPT[] === nothing || (GOT[] = mtime(file()))
  end
  if time() - GOT[] > FRESH && time() - ASKED[] > RETRY
    ASKED[] = time()
    new = ask()
    new === nothing || ((KEPT[], GOT[]) = (new, time()))
  end
  KEPT[] === nothing && try_again!()
  KEPT[]
end

"""
While Ladder has no rates at all, ask the site again every `AGAIN[]` seconds,
in the background, until it answers. Then each page runs again its sums that
went wrong for want of rates, and the window draws them.
"""
try_again!() = begin
  # Not while the app is built: a task that runs then can't go into the app
  Base.generating_output() && return
  # Only one of these at a time
  Threads.atomic_cas!(TRYING, false, true) && return
  Threads.@spawn try
    while true
      sleep(AGAIN[])
      came = lock(LOCK) do
        # A sum could have got them in the meantime
        KEPT[] === nothing || return true
        ASKED[] = time()
        new = ask()
        new === nothing && return false
        (KEPT[], GOT[]) = (new, time())
        true
      end
      came && break
    end
    Threads.atomic_add!(SUMS_AGAIN, 1)
    # The window wakes and draws a frame, in which the pages run again what went wrong
    f = STARTUP_WAKE[]
    f == C_NULL || ccall(f, Cvoid, ())
  finally
    TRYING[] = false
  end
  nothing
end

Cash.exchange_rate(from::Symbol, to::Symbol) = begin
  from === to && return one(Rational{Int128})
  r = rates()
  # Units.jl asks for each currency's rate to USD, so a message that named `from` and `to` could name the wrong pair
  r === nothing && error("Ladder can't convert money from one currency to another yet, because it has no exchange rates. Ladder gets the European Central Bank's rates from frankfurter.dev, and the site didn't answer. Ladder asks again every $(round(Int, AGAIN[])) seconds, and this sum shows its value when the rates come.")
  for c in (from, to)
    haskey(r.buys, c) || error("The European Central Bank gives no exchange rate for $c, so Ladder can't convert $c to another currency.")
  end
  r.buys[to] / r.buys[from]
end
