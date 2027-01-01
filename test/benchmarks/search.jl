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
  @printf("%-25s median %9.5f ms   p95 %9.5f ms   %9d bytes\n",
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
  sample("Code paste word", find, "", "function")
  sample("Code backspace", find, "func", "fun")
  sample("Code delete after paste", q -> (q == "func" && find(""); find(q)), "func", "fun")
  function shorten(q)
    if q == "function"
      find("")
      for i in 1:length(q)
        find(first(q, i))
      end
    else
      for i in length(q):-1:1
        find(first(q, i))
      end
    end
  end
  sample("Code 7 backspaces", shorten, "function", "functio")
  find("function")
  # Include the edit, keeping Find open. Clear the journal for the
  # comparison run so the search has to read the whole buffer.
  function edit_search(insert, full)
    K.edit!(e.buf, (10000, 0), (10000, insert ? 0 : 9), insert ? "function " : ""; typing=true)
    full && empty!(e.buf.changes)
    K.found(e)
  end
  edit_search(true, false)
  for full in (true, false)
    sample(full ? "Code edit, fresh scan" : "Code edit, journal", insert -> edit_search(insert, full), false, true)
  end
  # A common letter can have many thousands of matches. Appending a
  # different letter at the end of a line leaves every position intact.
  hits = find("e")
  col = length(e.buf.lines[10000])
  function edit_end(insert)
    K.edit!(e.buf, (10000, col), (10000, insert ? col : col + 1), insert ? "!" : ""; typing=true)
    K.found(e)
  end
  edit_end(true)
  sample("Code edit, same matches", edit_end, false, true)
  @assert K.found(e) == hits
  e.buf = K.Buffer(path="long.txt", lines=[repeat("éa", 20000)])
  sample("One long Unicode line", find, "", "a")
  @assert length(find("a")) == 20000
end

mktempdir(searches)
