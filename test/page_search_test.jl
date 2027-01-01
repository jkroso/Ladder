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

@testset "Extending, pasting and shortening a query preserve non-overlapping matches" begin
  e = K.Editor()
  lines = ["aaabAABA", "ababaBaba", "aBaB ABab", "abcabCAB", "AAB 💡aAb", "KKk",
           "[A]_[a]_@[`]", "", repeat("a", 70) * "B", "a", "abab"]
  e.buf = K.Buffer(path="file.jl", view=:code, lines=lines)
  K.state_of(e, K.FindState).open = true
  input = K.find_input(e)
  for q in ("a", "aa", "aab", "a", "ab", "aba", "abab", "ababa", "ab", "abca", "abc",
            "k", "KK", "kkk", "[", "[a]_", "@", "`", "", "AAB", "a", "a"^32, "a"^33, "a"^33 * "b")
    input.text = q
    @test K.found(e) == reference(lines, q)
  end
end

@testset "Backspace reuses only prefixes from this version of this buffer" begin
  e = K.Editor()
  e.buf = K.Buffer(path="small.txt", lines=["alphabet alpha bet", "ALPHA", "αβγ"])
  s = K.state_of(e, K.FindState)
  s.open = true
  input = K.find_input(e)
  search(q) = (input.text = q; K.found(e))
  a = search("a")
  al = search("al")
  search("alpha")
  @test search("AL") === al
  @test search("a") === a
  search("al")
  search("alpha")
  @test search("alp") == reference(e.buf.lines, "alp")
  @test search("a") === a
  search("α")
  search("αβγ")
  K.edit!(e.buf, (3, 0), (3, 0), "α")
  @test search("α") == reference(e.buf.lines, "α")
  search("αβ")
  e.buf = K.Buffer(path="small.txt", lines=["no match"], version=e.buf.version)
  @test isempty(search("α"))
  search("new")
  s.open = false
  @test isempty(K.found(e)) && isempty(s.prefixes)
  s.open = true
  e.buf = K.Buffer(path="many.txt", lines=["a"^100_000])
  search("a")
  search("aa")
  @test isempty(s.prefixes)
  for i in 1:12
    search("z"^i)
  end
  @test length(s.prefixes) == 8
end

@testset "Find updates the edited lines and shifts unchanged results" begin
  e = K.Editor()
  b = e.buf = K.Buffer(path="journal.txt", lines=["aa", "💡aa", "aaa", "blank", "aaa", "aa"])
  K.state_of(e, K.FindState).open = true
  K.find_input(e).text = "aa"
  check() = K.found(e) == reference(b.lines, "aa")
  original = copy(b.lines)
  old = K.found(e)
  K.edit!(b, (2, 1), (2, 1), "aa\nAa\n💡")
  @test check() && old == reference(original, "aa")
  K.edit!(b, (4, 0), (6, 0), "x")
  @test check()
  K.undo!(b)
  @test check()
  K.redo!(b)
  @test check()
  K.edit!(b, (1, 0), (1, 2), "")
  K.edit!(b, (3, 0), (3, 0), "aaaa")
  @test check()
  K.edit!(b, (1, 0), (1, 0), "aA\n")
  empty!(b.changes)
  @test check()
end

@testset "Editing with Find open can leave every position intact" begin
  e = K.Editor()
  b = e.buf = K.Buffer(path="same.txt", lines=["ee", "none", "💡ee", "ahead"])
  K.state_of(e, K.FindState).open = true
  K.find_input(e).text = "e"
  hits = K.found(e)
  K.edit!(b, (3, 3), (3, 3), "!")
  @test K.found(e) === hits
  K.edit!(b, (2, 3), (2, 4), "E")
  @test K.found(e) === hits
  K.edit!(b, (2, 0), (2, 0), "x")
  @test K.found(e) !== hits
  @test K.found(e) == reference(b.lines, "e")
  @test hits == reference(["ee", "none", "💡ee", "ahead"], "e")
  K.edit!(b, (1, 2), (1, 2), "\n")
  @test K.found(e) == reference(b.lines, "e")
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
