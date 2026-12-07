# A stand-in for the catalogue that code from the startup page gives Ladder,
# for takeoff_view_test.jl: see CATALOGUE in editor_type.jl. Its program is
# called Tally, and its books are those of the company sample-co. It has two
# items, one contact and one supplier's catalogue:
#
#   - A search of the catalogue "own" gives the business's own item, a search
#     of the catalogue "acme" gives Acme's product, and any other gives both.
#   - A look up of items gives both.
#   - A quote is Q-0007, for $123.45. A quote for the customer Nobody fails.
#
# A request has its answer at the first `check` that's at least `DELAY`
# seconds after it was asked, so a test sees it wait as it would for a
# program of its own.
#
#     @use "./catalogue_fake" => Fake
#     K.CATALOGUE[] = Fake.CATALOGUE

"How many seconds a request waits for its answer"
const DELAY = 0.15

"Something that the takeoff asked for, as CATALOGUE says it has to be"
mutable struct Request
  tool::String
  done::Bool
  value::Any
  problem::String
  args::Dict{String,Any}
  at::Float64
end

const OWN = Dict{String,Any}("ref" => "item 1", "name" => "20mm conduit", "description" => "Grey, 4 m lengths", "unit" => "m",
                             "price" => 4.2, "source" => "Your items")
const ACME = Dict{String,Any}("ref" => "acme 77", "name" => "Double power point", "unit" => "each", "price" => 12.5,
                              "source" => "Acme Electrical")

"The requests that wait for their answers"
const waiting = Request[]

ask(tool, args) = begin
  r = Request(String(tool), false, nothing, "", Dict{String,Any}(string(k) => v for (k, v) in args), time())
  push!(waiting, r)
  r
end

"The answer to `r`: a Dict, or the sentence that says why there's none"
answer(r::Request) = begin
  a = r.args
  r.tool == "search_catalogue" ? Dict{String,Any}("items" => get(a, "catalogue", "") == "own" ? Any[OWN] :
                                                             get(a, "catalogue", "") == "acme" ? Any[ACME] : Any[OWN, ACME]) :
  r.tool == "lookup_items" ? Dict{String,Any}("items" => Any[OWN, ACME]) :
  r.tool == "list_catalogues" ? Dict{String,Any}("catalogues" => Any[Dict{String,Any}("slug" => "acme", "name" => "Acme Electrical", "products" => 1)]) :
  r.tool == "find_contacts" ? Dict{String,Any}("contacts" => Any[Dict{String,Any}("id" => 5, "name" => "J Smith")]) :
  r.tool == "create_quote" && get(a, "customer", "") == "Nobody" ? "Tally has no contact called Nobody" :
  r.tool == "create_quote" ? Dict{String,Any}("number" => "Q-0007", "id" => 7, "total" => 123.45) :
  "Tally can't answer $(r.tool)"
end

check() = filter!(waiting) do r
  time() - r.at < DELAY && return true
  a = answer(r)
  a isa String ? (r.problem = a) : (r.value = a)
  r.done = true
  false
end

const CATALOGUE = (name="Tally", ask=ask, check=check, place=() -> "sample-co")
