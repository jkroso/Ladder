# A Ladder that starts gives its files to the one that's open.
@use Test: @test, @testset
@use "../app/one_ladder" => One

dir = mktempdir()
at = One.place(dir)
got = Any[]
until(f, seconds=5) = (t = time() + seconds; while !f() && time() < t; sleep(0.02) end; f())

@testset "each folder of data has a place of its own" begin
  @test at == One.place(dir) != One.place(dir * "2")
  @test ncodeunits(at) < 100   # a socket's name can't be longer
end

@testset "the Ladder that's open gets the files" begin
  @test !One.hand_over(["a.md"]; at)          # none is open
  takes = Ref(true)
  One.listen!(files -> push!(got, files); at, takes=() -> takes[])
  Sys.iswindows() || @test filemode(at) & 0o077 == 0
  @test One.hand_over(["a.md", "Ein Brief – 手紙.md"]; at)
  @test got == [[abspath("a.md"), abspath("Ein Brief – 手紙.md")]]
  # No file: it only comes to the front
  @test One.hand_over(String[]; at) && last(got) == String[]
  # An option is for a window of its own
  @test !One.hand_over(["--night", "a.md"]; at) && length(got) == 2
  # Many at once, as when you open a selection of files
  rest = [Threads.@spawn One.hand_over(["$i.md"]; at) for i in 1:12]
  @test all(fetch, rest) && Set(basename(only(f)) for f in got[3:end]) == Set("$i.md" for i in 1:12)
  # It's about to close, so the other opens its own window
  takes[] = false
  @test !One.hand_over(["b.md"]; at) && length(got) == 14
  takes[] = true
  # A program that says something else, or nothing, holds up no one
  One.PATIENCE[] = 0.5
  s = One.Sockets.connect(at)
  write(s, "nonsense\n")
  @test One.hand_over(["c.md"]; at) && last(got) == [abspath("c.md")]
  left = @async read(s)
  @test until(() -> istaskdone(left))
  One.PATIENCE[] = 3.0
  One.stop!()
  @test !One.hand_over(["d.md"]; at)
  # And the next one listens there again
  One.listen!(files -> push!(got, files); at)
  @test One.hand_over(["e.md"]; at) && last(got) == [abspath("e.md")]
  One.stop!()
end

Sys.iswindows() || @testset "a Ladder that stopped by a fault leaves its socket behind" begin
  code = """using Sockets; listen($(repr(at))); ccall(:_exit, Cvoid, (Cint,), 1)"""
  run(ignorestatus(`$(Base.julia_cmd()) --startup-file=no -e $code`))
  @test ispath(at) && !One.hand_over(["a.md"]; at)
  One.listen!(files -> push!(got, files); at)
  @test One.hand_over(["f.md"]; at) && last(got) == [abspath("f.md")]
  One.stop!()
end

@testset "one that doesn't answer doesn't hold up the next" begin
  deaf = One.Sockets.listen(at)
  One.PATIENCE[] = 0.5
  took = @elapsed answer = One.hand_over(["a.md"]; at)
  @test !answer && took < 2
  One.PATIENCE[] = 3.0
  close(deaf)
end

@test One.check() === nothing && One.ear[] === nothing
