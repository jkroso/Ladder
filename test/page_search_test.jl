# KIP_FROZEN=1 julia -O0 --project=. test/page_search_test.jl
@use Test: @test, @testset
@use "../main" => K

"Full search, with independent column counts for each match."
function reference(lines, text)
  q = lowercase(text)
  out = NTuple{3,Int}[]
  isempty(q) && return out
  for (i, line) in enumerate(lines)
    low = lowercase(line)
    for at in findall(q, low)
      col = length(low, 1, first(at)) - 1
      push!(out, (i, col, col + length(q)))
    end
  end
  out
end

@testset "Find agrees with a fresh scan as queries and buffers change" begin
  e = K.Editor()
  e.buf = K.Buffer(path="file.jl", view=:code, lines=["aaaB", "💡aåaÅ", "", "Ä界ä界", "éÉéé", "aabaaba"])
  s = K.state_of(e, K.FindState)
  s.open = true
  input = K.find_input(e)
  search(q) = (input.text = q; K.found(e))
  for q in ("a", "aa", "aab", "aaba", "a", "aÅ", "ä", "Ä界", "é", "ÉÉ", "", "z", "zz", "a")
    @test search(q) == reference(e.buf.lines, q)
  end
  K.edit!(e.buf, (3, 0), (3, 0), "aab")
  @test search("aa") == reference(e.buf.lines, "aa")
  K.undo!(e.buf)
  @test search("aab") == reference(e.buf.lines, "aab")
  e.buf = K.Buffer(path="file.jl", view=:code, lines=["aab"])
  @test search("aab") == [(1, 0, 3)]
  s.open = false
  @test isempty(K.found(e))
end

@testset "Next and previous respect both ends of a selection and wrap" begin
  e = K.Editor()
  e.buf = K.Buffer(path="file.jl", view=:code, lines=["aAaA", "", "💡aa"])
  K.state_of(e, K.FindState).open = true
  K.find_input(e).text = "aa"
  e.buf.caret = e.buf.anchor = (1, 0)
  for pos in ((1, 0), (1, 2), (3, 1), (1, 0))
    K.find_step!(e)
    @test e.buf.anchor == pos
  end
  for pos in ((3, 1), (1, 2), (1, 0), (3, 1))
    K.find_step!(e, -1)
    @test e.buf.anchor == pos
  end
end
