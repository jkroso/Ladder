# A Ladder that starts gives its files to the one that's open.
@use Test: @test, @testset
@use "../app/one_ladder" => One
@use "../files/remote" => Remote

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
  @test One.first!(["mine.md"]; at)
  # One that starts while this one still opens its window: its files wait
  @test One.hand_over(["early.md"]; at) && isempty(got)
  One.take!(files -> push!(got, files), takes=() -> takes[])
  @test got == [["early.md"]] && isempty(One.early)
  empty!(got)
  Sys.iswindows() || @test filemode(at) & 0o077 == 0
  @test One.hand_over(["a.md", "Ein Brief – 手紙.md"]; at)
  @test got == [["a.md", "Ein Brief – 手紙.md"]]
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
  @test One.hand_over(["c.md"]; at) && last(got) == ["c.md"]
  left = @async read(s)
  @test until(() -> istaskdone(left))
  One.PATIENCE[] = 3.0
  One.stop!()
  @test !One.hand_over(["d.md"]; at)
  # And the next one listens there again
  @test One.first!(String[]; at)
  One.take!(files -> push!(got, files))
  @test One.hand_over(["e.md"]; at) && last(got) == ["e.md"]
  One.stop!()
end

Sys.iswindows() || @testset "a Ladder that stopped by a fault leaves its socket behind" begin
  code = """using Sockets; listen($(repr(at))); ccall(:_exit, Cvoid, (Cint,), 1)"""
  run(ignorestatus(`$(Base.julia_cmd()) --startup-file=no -e $code`))
  @test ispath(at) && !One.hand_over(["a.md"]; at)
  @test One.first!(String[]; at)
  One.take!(files -> push!(got, files))
  @test One.hand_over(["f.md"]; at) && last(got) == ["f.md"]
  One.stop!()
end

# Each of these is a Ladder of its own, as far as the place can tell
const LADDER = """
using Kip
@eval Main @use $(repr(normpath(@__DIR__, "..", "app", "one_ladder"))) => One
at, name = ARGS
println("ready"); flush(stdout)
readline()
mine = One.first!([name]; at)
mine && One.take!(files -> foreach(f -> (println(f); flush(stdout)), files))
println(mine ? "opens" : "gave"); flush(stdout)
mine && readline()
One.stop!()
"""
start(name) = (p = open(`$(Base.julia_cmd()) --startup-file=no -t 2 -e $LADDER $at $name`, "r+"); p)

@testset "of Ladders that start at once, one opens and gets the files of the others" begin
  all = [start("$i.md") for i in 1:4]
  foreach(p -> @assert(readline(p) == "ready"), all)
  foreach(p -> (println(p); flush(p)), all)
  said = [Threads.@spawn(readline(p)) for p in all] .|> fetch
  # The one that opens can hear of the others before it says that it opens
  ones = findall(s -> s != "gave", said)
  @test length(ones) == 1
  one = all[only(ones)]
  rest = [said[only(ones)]; [readline(one) for _ in 1:3]]
  @test Set(rest) == Set([["$i.md" for i in 1:4 if i != only(ones)]; "opens"])
  # A Ladder with an option opens beside it, and takes nothing from it
  @test One.first!(["--night"]; at) && One.ear[] === nothing
  @test Sys.iswindows() || ispath(at)
  @test One.hand_over(["more.md"]; at) && readline(one) == "more.md"
  # Once the first has closed, the second has the place
  println(one); flush(one)
  @test until(() -> One.ear[] !== nothing, 10)
  One.take!(files -> push!(got, files))
  @test One.hand_over(["last.md"]; at) && last(got) == ["last.md"]
  One.stop!()
  @test !One.hand_over(["none.md"]; at)
  foreach(close, all)
end

# A window that waits for a key holds the main thread, which does all of Julia's reading and writing
const IDLE = """
using Kip
@eval Main @use $(repr(normpath(@__DIR__, "..", "app", "one_ladder"))) => One
@eval Main @use $(repr(normpath(@__DIR__, "..", "io_thread"))) => IO_
at = ARGS[1]
One.first!(String[]; at) || exit(1)
One.take!(files -> write(at * ".txt", join(files, ' ')))
IO_.own_io!()
println("waits"); flush(stdout)
Sys.iswindows() ? (@ccall gc_safe=true "kernel32".Sleep(20000::UInt32)::Cvoid) : (@ccall gc_safe=true sleep(20::Cuint)::Cuint)
"""

@testset "a Ladder whose window waits for a key takes files too" begin
  place = One.place(mktempdir())
  note = Sys.iswindows() ? joinpath(mktempdir(), "got") : place
  code = replace(IDLE, "at * \".txt\"" => repr(note * ".txt"))
  p = open(pipeline(`$(Base.julia_cmd()) --startup-file=no -t 2 -e $code $place`, stderr=devnull), "r")
  @test readline(p) == "waits"
  sleep(0.3)   # the thread is asleep by now
  took = @elapsed answer = One.hand_over(["a.md", "b.md"]; at=place)
  @test answer && took < 1
  @test until(() -> isfile(note * ".txt")) && read(note * ".txt", String) == "a.md b.md"
  kill(p)
end

@testset "a Ladder that was told to have one thread makes no second one" begin
  code = """
  using Kip
  @eval Main @use $(repr(normpath(@__DIR__, "..", "io_thread"))) => IO_
  before = Threads.maxthreadid()
  IO_.own_io!(); sleep(0.5)
  print(Threads.maxthreadid() - before)
  """
  more(threads) = readchomp(pipeline(`$(Base.julia_cmd()) --startup-file=no -t $threads -e $code`, stderr=devnull))
  @test more("1,0") == "0"
  @test more("2") == "1"
end

@testset "what a person names when they start Ladder" begin
  here = cd(() -> Remote.named_place("new page.md"), dir)
  @test basename(here) == "new page.md" && isabspath(here) && !Remote.on_web(here)
  @test Remote.named_place("~/a.md") == joinpath(homedir(), "a.md")
  # A folder can have a name like that of a site
  mkpath(joinpath(dir, "my.notes"))
  @test cd(() -> basename(dirname(Remote.named_place("my.notes/new.md"))), dir) == "my.notes"
  @test Remote.named_place("example.com/notes.md") == Remote.named_place("https://example.com/notes.md") == "https://example.com/notes.md"
  @test Remote.on_web("https://example.com/notes.md")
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
