# From the repository root, run with
# KIP_FROZEN=1 julia -O0 --project=. test/benchmarks/incremental.jl
@use "../../main" => K
using Statistics

# Keep typing grouped to isolate the buffer, classifier and multiline scanner.
# Each sample inserts a character, analyses the result, deletes it and analyses again.
function measure_edits(lines, view, i)
  path = view == :markdown ? "story.md" : "view.jl"
  b = K.Buffer(; lines, view, path)
  original = lines[i]
  function pair()
    K.edit!(b, (i, 0), (i, 0), "a"; typing=true)
    K.kinds(b)
    K.string_opens(b)
    K.edit!(b, (i, 0), (i, 1), ""; typing=true)
    K.kinds(b)
    K.string_opens(b)
  end
  for _ in 1:10
    pair()
  end
  samples = [@timed pair() for _ in 1:51]
  @assert b.lines[i] == original
  microseconds = round(median(t.time for t in samples) * 1e6, digits=3)
  bytes = Int(median(t.bytes for t in samples))
  println("$view, $(length(lines)) lines, $microseconds μs, $bytes bytes per pair")
end

section = ["## Header", "some text", "> [!note]", "> quote", "", "- [ ] task", "```julia", "x = 1", "```", ""]
measure_edits(repeat(section, 1000), :markdown, 5002)
source = readlines(joinpath(@__DIR__, "..", "..", "pdf", "view.jl"))
measure_edits(source, :code, 10)
measure_edits(repeat(source, 10), :code, 10000)
