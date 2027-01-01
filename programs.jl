# Where a program that you installed is, and how it's started
#
#     find_program("codex", ["~/.local/bin"])   # its path, or nothing
#     program_words(path)                       # the words that start it
#
# On Windows, npm installs a program as a .cmd file, which only starts another
# program with the options that it was given. Julia's `Sys.which` finds no such
# file, and Windows cuts what the file is given at the first line end. An
# agent's options have many lines, so Ladder starts what the file names.

export find_program, program_words, unix_shell, PATH_MARK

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
