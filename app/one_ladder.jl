# One Ladder at a time, on Windows and on Linux.
#
# When you double-click a file on a Mac, macOS gives it to the Ladder that's
# open. Windows and Linux start the program again for each file. Two Ladders
# would both write the settings and the tabs, and the last one to close would
# win. So a Ladder that starts asks first whether another one is open:
#
#     first!(names) || return 0      # the Ladder that's open has the files now
#     take!(got; takes=() -> true)   # no other is, so this one takes the files of the next ones
#     stop!()                        # and no more, once its last window has closed
#
# `first!` comes before anything else that Ladder does as it starts, since
# Windows starts three Ladders at once for three files that you open together.
# One of them gets the place, and the others give it their files. It keeps those
# until `take!` says what to do with them.
#
# They talk through a named pipe on Windows, and through a socket in a folder
# of the person's own on Linux. Each person has their own, and so has each
# folder of Ladder's data. The one that's open says its number, then the other
# sends how many bytes its files' names are, and the names with a NUL between
# them. At the end comes "ok", or "no" from a Ladder that's about to close.
#
# A Ladder that gets no answer opens its own window. So does one with an option,
# like `ladder --night`. It takes the place once the other has closed.

@use Sockets
@use SHA: sha256
@use "./facts" PROGRAM support_dir

"Where the Ladder that keeps its data in `dir` listens"
place(dir=support_dir()) = begin
  name = "$PROGRAM-$(bytes2hex(sha256(String(dir)))[1:16])"
  Sys.iswindows() && return "\\\\.\\pipe\\$name"
  room = get(ENV, "XDG_RUNTIME_DIR", "")   # a folder that only the person can read, and that the system empties
  joinpath(startswith(room, '/') && isdir(room) ? room : dir, "$name.sock")
end

"Seconds that a Ladder waits for the one that's open to answer"
const PATIENCE = Ref(3.0)

"""
Is this the Ladder that opens a window? It's false when another one is open and
has taken the files, folders and addresses that `names` has.
"""
first!(names; at=place()) = begin
  for _ in 1:5
    hand_over(names; at) && return false
    listen!(; at) && return true
    sleep(0.05)   # another Ladder took the place since `hand_over` looked, or it's closing
  end
  waits[] += 1
  turn = waits[]
  Threads.@spawn while waits[] == turn && !listen!(; at)
    sleep(1)
  end
  true
end

"Grows each time that Ladder starts or stops waiting for the place of another"
const waits = Threads.Atomic{Int}(0)

"""
Give `names`, the full paths of files and folders and the addresses of pages,
to the Ladder that's open, which then comes to the front. With none, it only
comes to the front. It's false when no other Ladder is open, or when that one
doesn't answer.
"""
hand_over(names; at=place()) = begin
  any(startswith('-'), names) && return false
  other = try Sockets.connect(at) catch; return false end
  late = Timer(_ -> close(other), PATIENCE[])
  try
    number = parse(UInt32, readline(other))
    # Windows lets only the program that the person just used put a window in front, and that's this one
    Sys.iswindows() && @ccall "user32".AllowSetForegroundWindow(number::UInt32)::Cint
    words = join(names, '\0')
    write(other, "$(ncodeunits(words))\n$words")
    readline(other) == "ok"
  catch
    false
  finally
    close(late)
    close(other)
  end
end

"What listens for other Ladders, or nothing"
const ear = Ref{Any}(nothing)
"On Linux, the file that this Ladder has a lock on while it has the place"
const held = Ref{Any}(nothing)
"What takes the files of other Ladders, and what says whether it does now. It's nothing while Ladder starts."
const taker = Ref{Any}(nothing)
"The files that came before that"
const early = Vector{String}[]
const guard = ReentrantLock()
__init__() = (ear[] = held[] = taker[] = nothing; empty!(early); nothing)

"Listen at `at` for the Ladders that start from now on. It's false when another Ladder does."
listen!(; at=place()) = lock(guard) do
  ear[] === nothing || return true
  lock_file = nothing
  try
    if !Sys.iswindows()
      mkpath(dirname(at))
      lock_file = Base.Filesystem.open(at * ".lock", Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_RDWR | Base.Filesystem.JL_O_CLOEXEC, 0o600)
      # The system lets go of the lock when a Ladder ends, whatever way it does. 2 | 4: for this one alone, and don't wait.
      if ccall(:flock, Cint, (Cint, Cint), reinterpret(Cint, lock_file.handle), 2 | 4) != 0
        close(lock_file)
        return false
      end
      rm(at, force=true)   # a Ladder that stopped by a fault leaves its socket behind
    end
    ear[] = Sockets.listen(at)
    Sys.iswindows() || chmod(at, 0o600)
    held[] = lock_file
  catch
    ear[] === nothing || close(ear[])
    lock_file === nothing || close(lock_file)
    ear[] = nothing
    return false
  end
  mine = ear[]
  Threads.@spawn while isopen(mine)
    other = try Sockets.accept(mine) catch; break end
    Threads.@spawn answer(other)
  end
  true
end

"""
Take the files of each Ladder that starts, and of those that did since
`first!`: `got(files)` runs with their names, on any thread, and with none when
the person only started Ladder. It doesn't while `takes()` is false, and then
the other opens its own window.
"""
take!(got; takes=() -> true) = lock(guard) do
  taker[] = (got, takes)
  foreach(got, early)
  empty!(early)
  nothing
end

"Give `files` to what takes them, and say whether it did"
deliver(files) = lock(guard) do
  taker[] === nothing && (push!(early, files); return true)
  got, takes = taker[]
  yes = Base.invokelatest(takes)
  yes && Base.invokelatest(got, files)
  yes
end

"Hear no more of other Ladders, and let the next one have the place"
stop!() = lock(guard) do
  waits[] += 1
  ear[] === nothing || close(ear[])   # this takes the socket away too
  held[] === nothing || close(held[])
  ear[] = held[] = taker[] = nothing
  empty!(early)
  nothing
end

const LONGEST = 1 << 20   # more bytes than any names of files take

answer(other) = begin
  late = Timer(_ -> close(other), PATIENCE[])
  try
    println(other, getpid())
    size = parse(Int, readline(other))
    0 <= size <= LONGEST || return
    names = String(read(other, size))
    ncodeunits(names) == size || return
    println(other, deliver(String.(split(names, '\0'; keepempty=false))) ? "ok" : "no")
  catch
    # The other one closed, and it opens its files itself
  finally
    close(late)
    close(other)
  end
  nothing
end

"Have this Ladder give a file to itself, as two of them do. The app does this as it's built, so that a second Ladder is quick, and in its self-test."
check() = begin
  got, at = Ref{Any}(nothing), place(mktempdir())
  one = first!(String[]; at)
  take!(files -> got[] = files)
  another = first!(["a page.md"]; at)
  stop!()
  one && !another && got[] == ["a page.md"] || error("A second Ladder can't give its files to the one that's open")
  nothing
end
