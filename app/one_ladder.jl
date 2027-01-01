# One Ladder at a time, on Windows and on Linux.
#
# When you double-click a file on a Mac, macOS gives it to the Ladder that's
# open. Windows and Linux start the program again for each file. Two Ladders
# would both write the settings and the tabs, and the last one to close would
# win. So a Ladder that starts asks first whether another one is open:
#
#     hand_over(args) && return        # the Ladder that's open has the files now
#     listen!(got; takes=() -> true)   # no other is, so this one takes the files of the next ones
#     stop!()                          # and no more, once its last window has closed
#
# They talk through a named pipe on Windows, and through a socket in a folder
# of the person's own on Linux. Each person has their own, and so has each
# folder of Ladder's data. The one that's open says its number, then the other
# sends how many bytes its files' names are, and the names with a NUL between
# them. At the end comes "ok", or "no" from a Ladder that's about to close.
#
# A Ladder that gets no answer opens its own window. So does one with an option,
# like `ladder --night`.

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
Give the files and folders that `args` names to the Ladder that's open, which
then comes to the front. With none, it only comes to the front. It's false when
no other Ladder is open, or when that one doesn't answer.
"""
hand_over(args; at=place()) = begin
  any(startswith('-'), args) && return false
  other = try Sockets.connect(at) catch; return false end
  late = Timer(_ -> close(other), PATIENCE[])
  try
    number = parse(UInt32, readline(other))
    # Windows lets only the program that the person just used put a window in front, and that's this one
    Sys.iswindows() && @ccall "user32".AllowSetForegroundWindow(number::UInt32)::Cint
    names = join(abspath.(args), '\0')
    write(other, "$(ncodeunits(names))\n$names")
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
__init__() = (ear[] = nothing; nothing)

"""
Take the files of each Ladder that starts from now on: `got(files)` runs with
their names, on any thread, and with none when the person only started Ladder.
It doesn't while `takes()` is false, and then the other opens its own window.
"""
listen!(got; at=place(), takes=() -> true) = begin
  ear[] === nothing || return nothing
  try
    # A Ladder that stopped by a fault leaves its socket behind. Nobody listens to it: `hand_over` has asked.
    Sys.iswindows() || (mkpath(dirname(at)); rm(at, force=true))
    ear[] = Sockets.listen(at)
    Sys.iswindows() || chmod(at, 0o600)
  catch e
    @warn "Ladder can't hear of other Ladders, so each file opens its own" exception=(e, catch_backtrace())
    ear[] = nothing
    return nothing
  end
  mine = ear[]
  Threads.@spawn while isopen(mine)
    other = try Sockets.accept(mine) catch; break end
    Threads.@spawn answer(got, takes, other)
  end
  nothing
end

"Hear no more of other Ladders"
stop!() = begin
  ear[] === nothing || close(ear[])
  ear[] = nothing
  nothing
end

const LONGEST = 1 << 20   # more bytes than any names of files take

answer(got, takes, other) = begin
  late = Timer(_ -> close(other), PATIENCE[])
  try
    println(other, getpid())
    size = parse(Int, readline(other))
    0 <= size <= LONGEST || return
    names = String(read(other, size))
    ncodeunits(names) == size || return
    yes = Base.invokelatest(takes)
    yes && Base.invokelatest(got, String.(split(names, '\0'; keepempty=false)))
    println(other, yes ? "ok" : "no")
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
  listen!(files -> got[] = files; at)
  gave = hand_over(["a page.md"]; at)
  stop!()
  gave && got[] == [abspath("a page.md")] || error("A second Ladder can't give its files to the one that's open")
  nothing
end
