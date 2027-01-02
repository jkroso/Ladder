# Where a program that you installed is, and how it's started
#
#     find_program("codex", ["~/.local/bin"])   # its path, or nothing
#     program_words(path)                       # the words that start it
#     end_program(process)                      # ends it, with what it started
#
# On Windows, npm installs a program as a .cmd file, which only starts another
# program with the options that it was given. Julia's `Sys.which` finds no such
# file, and Windows cuts what the file is given at the first line end. An
# agent's options have many lines, so Ladder starts what the file names.

export find_program, program_words, unix_shell, end_program, PATH_MARK

"The mark between two folders of the PATH"
const PATH_MARK = Sys.iswindows() ? ';' : ':'

"""
Where the program called `name` is: in a folder of the PATH, or else in one of
the folders `places`, where ~ is the home folder. It's nothing when it's in
none of them.
"""
find_program(name::AbstractString, places=()) = begin
  found = Sys.which(name)
  found === nothing || return found
  # npm's own folder isn't on the PATH of an app that was open when you installed Node
  dirs = Sys.iswindows() ? [split(get(ENV, "PATH", ""), PATH_MARK, keepempty=false); places...; "~/AppData/Roaming/npm"] : places
  for dir in dirs, ending in (Sys.iswindows() ? (".exe", ".cmd") : ("",))
    file = joinpath(expanduser(String(dir)), name * ending)
    isfile(file) && return file
  end
  nothing
end

"""
The shell that runs a script of sh. On Windows it's the one that comes with
Git, and with no Git there it's an error that says so.
"""
unix_shell() = begin
  Sys.iswindows() || return "/bin/sh"
  git = find_program("git")
  shell = git === nothing ? "" : normpath(joinpath(dirname(git), "..", "bin", "sh.exe"))
  isfile(shell) ? shell : error("Windows needs Git's shell to run a script of sh, and Ladder can't find it. Install Git for Windows.")
end

"""
The words that start the program at `path`, before its options: the path
itself, or the program that a .cmd file of npm's names, with Node before it
when that's a file of JavaScript.
"""
program_words(path::AbstractString) = begin
  lowercase(splitext(path)[2]) == ".cmd" || return [String(path)]
  dir = dirname(path)
  named = collect(eachmatch(r"\"%(?:~dp0|dp0%)\\?([^\"%]+)\"\s+%\*", read(path, String)))
  target = isempty(named) ? "" : normpath(joinpath(dir, last(named)[1]))
  isfile(target) || return [String(path)]
  lowercase(splitext(target)[2]) == ".exe" && return [target]
  node = joinpath(dir, "node.exe")
  [isfile(node) ? node : something(Sys.which("node"), "node"), target]
end

"""
End the program `p`. On a Mac and on Linux it's asked to end, and it ends what
it started itself. Windows only ends the program that it's told of, so there
Ladder also ends each program that `p` started, and what those started. npm's
Codex, for one, is a small program that starts the one that does the work.
"""
end_program(p::Base.Process) = begin
  process_running(p) || return nothing
  Sys.iswindows() ? end_tree(getpid(p)) : kill(p)
  nothing
end

const ENTRY_SIZE = 568   # of Windows' PROCESSENTRY32W, which starts with its own size

"Each program that runs on Windows, as its number => the number of the one that started it"
started_by() = begin
  found = Pair{UInt32,UInt32}[]
  list = @ccall "kernel32".CreateToolhelp32Snapshot(0x00000002::UInt32, 0::UInt32)::Ptr{Cvoid}
  list == Ptr{Cvoid}(-1) && return found
  entry = zeros(UInt8, ENTRY_SIZE)
  GC.@preserve entry begin
    at = pointer(entry)
    unsafe_store!(Ptr{UInt32}(at), ENTRY_SIZE)
    more = @ccall "kernel32".Process32FirstW(list::Ptr{Cvoid}, at::Ptr{UInt8})::Cint
    while more != 0
      push!(found, unsafe_load(Ptr{UInt32}(at + 8)) => unsafe_load(Ptr{UInt32}(at + 32)))
      more = @ccall "kernel32".Process32NextW(list::Ptr{Cvoid}, at::Ptr{UInt8})::Cint
    end
  end
  @ccall "kernel32".CloseHandle(list::Ptr{Cvoid})::Cint
  found
end

"When Windows started the program with the handle `h`, in its own unit, or 0 when it doesn't say"
started_at(h) = begin
  times = zeros(UInt64, 4)   # the start, the end, and the time that it used in the system and outside it
  ok = GC.@preserve times begin
    at = pointer(times)
    @ccall "kernel32".GetProcessTimes(h::Ptr{Cvoid}, at::Ptr{UInt64}, (at + 8)::Ptr{UInt64}, (at + 16)::Ptr{UInt64}, (at + 24)::Ptr{UInt64})::Cint
  end
  ok == 0 ? UInt64(0) : times[1]
end

"""
End the program with the number `pid` on Windows, and what it started. Windows
gives the number of a program that ended to a new one. So a program that says
that it was started by `pid` counts only when it's the younger of the two.
"""
end_tree(pid::Integer) = begin
  open_it(n) = @ccall "kernel32".OpenProcess(0x00001001::UInt32, 0::Cint, n::UInt32)::Ptr{Cvoid}   # to end it, and to ask when it started
  first_one = open_it(pid)
  first_one == C_NULL && return
  # An open handle keeps each number from a new program until all of them have ended
  handles = Dict{UInt32,Ptr{Cvoid}}(UInt32(pid) => first_one)
  try
    @ccall "kernel32".TerminateProcess(first_one::Ptr{Cvoid}, 1::UInt32)::Cint
    for _ in 1:20   # one that was starting another is found in the next round
      new = 0
      for (child, parent) in started_by()
        haskey(handles, parent) && !haskey(handles, child) || continue
        h = open_it(child)
        h == C_NULL && continue
        if 0 < started_at(handles[parent]) <= started_at(h)
          handles[child] = h
          @ccall "kernel32".TerminateProcess(h::Ptr{Cvoid}, 1::UInt32)::Cint
          new += 1
        else
          @ccall "kernel32".CloseHandle(h::Ptr{Cvoid})::Cint
        end
      end
      new == 0 && break
    end
  finally
    for h in values(handles); @ccall "kernel32".CloseHandle(h::Ptr{Cvoid})::Cint end
  end
  nothing
end
