# KIP_FROZEN=1 julia --project=. test/benchmarks/search.jl
# Search work per keystroke, excluding rendering.
@use "../../main" => K
@use "../../window/title_path" TitleSearch search_rows! search_box
using Statistics, Printf

function sample(label, search, before, after)
  times, bytes = Float64[], Int[]
  for i in 1:23
    search(before)
    run = @timed search(after)
    i <= 2 && continue
    push!(times, 1000run.time)
    push!(bytes, run.bytes)
  end
  @printf("%-25s median %7.3f ms   p95 %7.3f ms   %9d bytes\n",
          label, median(times), quantile(times, 0.95), median(bytes))
  flush(stdout)
end

function searches(dir)
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  path = joinpath(dir, "notes.md")
  write(path, join(("## Heading $i\n\nA **paragraph** of *formatted* text and a [link](https://example.com).\n\n- Item $i\n" for i in 1:1500), "\n"))
  e = K.build_editor(path)
  s = TitleSearch(of=e, page=path)
  field = s.parts[:field] = search_box("")
  title(q) = (field.text = q; search_rows!(s))
  sample("Markdown first letter", title, "", "a")
  sample("Markdown next letter", title, "a", "ar")
  @assert title("ar").total == 1500
  e.buf = K.Buffer(path="source.jl", view=:code, lines=repeat(readlines("pdf/view.jl"), 10))
  K.state_of(e, K.FindState).open = true
  input = K.find_input(e)
  find(q) = (input.text = q; K.found(e))
  sample("Code first letter", find, "", "f")
  sample("Code next letter", find, "f", "fu")
  sample("Code refine query", find, "fun", "func")
  e.buf = K.Buffer(path="long.txt", lines=[repeat("éa", 20000)])
  sample("One long Unicode line", find, "", "a")
  @assert length(find("a")) == 20000
end

mktempdir(searches)
