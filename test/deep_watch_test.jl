# Tests that Ladder hears of the changes in a folder at any depth, and that a
# watch that closes is gone. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/deep_watch_test.jl`.

@use Test: @test, @testset
@use "../folders/deep_watch" => D

const dir = realpath(mktempdir())
put(rel, text="x") = (path = joinpath(dir, split(rel, '/')...); mkpath(dirname(path)); write(path, text); path)
rel(parts...) = joinpath(parts...)
"Wait until `f()` is true, for no longer than 5 seconds, and say whether it is"
wait_until(f) = (t0 = time(); while !f() && time() - t0 < 5; sleep(0.02) end; f())
"How many of libuv's handles are in use, with those that are closing"
handles() = Int(unsafe_load(Ptr{UInt32}(Base.eventloop() + 8)))

@testset "a watch hears of a change at any depth, until it closes" begin
  put("a/b/old.txt")
  w, heard = D.watch_deep(dir), Set{String}()
  D.also!(w, joinpath(dir, "a")); D.also!(w, joinpath(dir, "a", "b"))
  over = Ref(false)
  t = Threads.@spawn try while true; push!(heard, first(wait(w))) end catch; over[] = true end
  sleep(0.2)
  put("top.txt")
  @test wait_until(() -> "top.txt" in heard)
  put("a/b/new.txt")
  @test wait_until(() -> rel("a", "b", "new.txt") in heard)
  rm(joinpath(dir, "a", "b", "old.txt"))
  @test wait_until(() -> rel("a", "b", "old.txt") in heard)
  close(w)
  @test wait_until(() -> over[])
  @test close(w) === nothing
end

# On Windows a watch that stopped and started again never ended when it closed at once, and then Ladder couldn't either
@testset "a watch that closes at once is gone" begin
  sleep(0.2)
  before = handles()
  for i in 1:20
    folder = mkpath(joinpath(dir, "short $i"))
    w = D.watch_deep(folder)
    isodd(i) && rm(folder)
    close(w)
  end
  @test wait_until(() -> handles() <= before)
end

@testset "paths in a folder, and at the top of a disk" begin
  top = Sys.iswindows() ? "C:\\" : "/"
  @test D.is_under(joinpath(dir, "a"), dir) && !D.is_under(dir, dir) && !D.is_under(dir * "2", dir)
  @test D.is_under(dir, top) && !D.is_under(top, top)
  @test D.inside(top) == top && D.inside(dir) == dir * D.BETWEEN
end

Sys.islinux() && @testset "a folder that moved is heard of only at its new place" begin
  put("m/in/one.txt")
  w, heard = D.watch_deep(dir), Set{String}()
  D.also!(w, joinpath(dir, "m")); D.also!(w, joinpath(dir, "m", "in"))
  t = Threads.@spawn try while true; push!(heard, first(wait(w))) end catch end
  sleep(0.2)
  mv(joinpath(dir, "m"), joinpath(dir, "n"))
  @test wait_until(() -> "n" in heard)
  D.also!(w, joinpath(dir, "n")); D.also!(w, joinpath(dir, "n", "in"))
  put("n/in/two.txt")
  @test wait_until(() -> joinpath("n", "in", "two.txt") in heard)
  @test joinpath("m", "in", "two.txt") ∉ heard
  close(w)
end
