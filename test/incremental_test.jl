# Compare the incremental consumers with a fresh parse after every group of
# edits. Run with KIP_FROZEN=1 julia -O0 --project=. test/incremental_test.jl
@use Test: @test, @testset
@use Random: MersenneTwister
@use "../main" => K
@use "../buffer" => Buffers

function fresh_analysis(b)
  fresh = K.Buffer(path=b.path, view=b.view, lines=copy(b.lines))
  K.kinds(b) == K.kinds(fresh) && K.string_opens(b) == K.string_opens(fresh)
end

@testset "consumer revisions, batched edits and journal gaps" begin
  b = K.Buffer(lines=string.(1:10))
  v = b.version
  K.edit!(b, (4, 0), (4, 0), "x\n")
  w = b.version
  K.edit!(b, (8, 0), (9, 0), "")
  c = K.change_since(b, v, 10)
  @test (c.head, c.tail, c.old_length, c.new_length) == (3, 2, 10, 10)
  @test K.change_since(b, w, 11).head == 7
  @test K.change_since(b, w, 10) === nothing
  @test fresh_analysis(b)
  K.undo!(b)
  @test b.version == w && fresh_analysis(b)
  K.redo!(b)
  @test K.change_since(b, w, 11) === nothing && fresh_analysis(b)
  K.undo!(b)
  K.edit!(b, (3, 0), (3, 0), "new branch")
  @test isempty(b.redo) && fresh_analysis(b)
  v = b.version
  for i in 1:Buffers.CHANGE_LIMIT+1
    K.edit!(b, (1, 0), (1, 0), "a"; typing=true)
  end
  @test length(b.changes) == Buffers.CHANGE_LIMIT
  @test K.change_since(b, v, length(b.lines)) === nothing && fresh_analysis(b)
  b.lines = ["```julia", "\"\"\"", "line", "```"]
  b.version = (K.stamp[] += 1)
  @test fresh_analysis(b)
end

@testset "an edit preserves old syntax snapshots and propagates through a block" begin
  b = K.Buffer(lines=["heading", "```julia", "x", "y", "z", "```", "tail"])
  ks, at = K.kinds(b), K.string_opens(b)
  K.edit!(b, (3, 1), (3, 1), " = 1")
  @test K.kinds(b) === ks && K.string_opens(b) === at
  K.edit!(b, (3, 0), (3, 0), "\"\"\"")
  @test fresh_analysis(b)
  @test K.string_opens(b)[4] == '"' && at[4] == '\0'
  K.edit!(b, (2, 0), (2, 0), "`")
  @test fresh_analysis(b)
  @test ks[7] != K.kinds(b)[7]
  K.edit!(b, (6, 0), (6, 0), "`")
  @test fresh_analysis(b)
end

@testset "backward dependencies and quote continuation" begin
  for lines in (["---","title: Test","end","body"], ["+++","title = 2","end","body"],
                ["%% start","hidden","end","body"], ["\$\$","x","end","body"],
                ["> [!note]","> middle","> last","body"])
    b = K.Buffer(lines=copy(lines))
    K.string_opens(b)
    close = startswith(lines[1], "%%") ? "%%" : startswith(lines[1], ">") ? "plain" : lines[1]
    K.edit!(b, (3, 0), (3, length(lines[3])), close)
    @test fresh_analysis(b)
    K.edit!(b, (3, 0), (3, length(close)), "end")
    @test fresh_analysis(b)
  end
end

@testset "incremental analysis agrees with a fresh buffer" begin
  rng = MersenneTwister(92)
  pool = ["", "ü", "# H", "> [!tip]", "> quote", "```julia", "````", "~~~", "~~~lua",
          "```", "%%", "%% a", "b %%", "\$\$", "\"\"\"", "a = \"x\"", "---", "+++", "a: 2",
          # Code that's indented, and the lists, notes and HTML that decide which lines are
          "", "", "    x", "    y", "\tz", "      - w", "  ", "     ", "- a", "  - b", "  c", "[^1]: n", "text"]
  raw = ["<pre>", "</pre>", "<!--", "-->"]
  for (view, pool) in ((:markdown, pool), (:markdown, [pool; raw]), (:code, pool))
    b = K.Buffer(path=view == :code ? "test.jl" : "test.md", view=view, lines=rand(rng, pool, 40))
    for step in 1:300
      previous, version = copy(b.lines), b.version
      for _ in 1:rand(rng, 1:3)
        i = rand(rng, eachindex(b.lines))
        j = min(i + rand(rng, 0:2), length(b.lines))
        K.edit!(b, (i, 0), (j, length(b.lines[j])), join(rand(rng, pool, rand(rng, 1:3)), "\n"))
        rand(rng, Bool) && K.kinds(b)
      end
      @test K.unchanged(b, version, previous) == K.unchanged(b.lines, previous)
      @test fresh_analysis(b)
    end
  end
end

@testset "adding, editing and removing a tree-sitter block after a plain edit" begin
  b = K.Buffer(path="example.md", lines=["Prose", "```julia", "int n = 1;", "```"])
  @test fresh_analysis(b)
  K.edit!(b, (1, 0), (1, 0), "More ")
  @test fresh_analysis(b)
  K.edit!(b, (2, 3), (2, 8), "cpp")
  K.string_opens(b)
  @test length(K.OPENS[b].blocks) == 1
  K.edit!(b, (3, 0), (3, 0), "// ")
  K.string_opens(b)
  @test length(K.OPENS[b].blocks) == 1
  @test K.OPENS[b].blocks[1][2].text == "// int n = 1;"
  K.edit!(b, (2, 3), (2, 6), "julia")
  @test fresh_analysis(b) && isempty(K.OPENS[b].blocks)
end
