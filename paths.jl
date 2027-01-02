# Paths of files and folders. A Mac and Linux put / between the names of a
# path. Windows puts \ there, and it takes / as well. A link in a page, a
# pattern, a web address and git have / on every system.
#
#     inside_path("/Users/sam/notes/a.md", "/Users/sam/notes")   # true
#     past_path("/Users/sam/notes/a.md", "/Users/sam/Notes")     # "/a.md"
#     relative("/Users/sam/notes/a.md", "/Users/sam")            # "notes/a.md", on Windows too
#     tilde("/Users/sam/notes")                                  # "~/notes", or "~\\notes" on Windows
#     from_top("~/notes")                                        # true
#     joined("/Users/sam", "notes/a.md")                         # "/Users/sam/notes/a.md"
#     kept_name("localhost:3000")                                # the same, or "localhost%3A3000" on Windows
#     has_scheme("https://julialang.org")                        # true, and false for "C:\\notes\\a.md"

export inside_path, past_path, relative, slashed, from_top, tilde, joined, kept_name, given_name, unended, has_scheme, on_computer, computer_answers, stat_of

"What's between the names of a path on this system"
const BETWEEN = Base.Filesystem.path_separator

"`path` with / between its names, as a link, a pattern and git have it"
slashed(path::AbstractString) = Sys.iswindows() ? replace(path, '\\' => '/') : path

"True when `path` starts at the top of a disk, or at the home folder"
from_top(path::AbstractString) = startswith(path, Sys.iswindows() ? r"~?[/\\]|[A-Za-z]:[/\\]" : r"~?/")

"True when the path `p` goes on from `at` to something in that folder, for two paths that are written the same way"
goes_on(p, at) = (n = ncodeunits(at); ncodeunits(p) > n && startswith(p, at) && (codeunit(p, n + 1) == UInt8('/') || codeunit(p, n) == UInt8('/')))

"""
The name of the computer that shares the file at `path` on Windows, like
server for \\\\server\\plans\\a.png, or "" for a file of this one. Windows signs in
to that computer as soon as a program looks at the file. Windows takes
\\\\?\\UNC\\server\\plans and \\??\\UNC\\server\\plans for it too. The computer of those
is ? and ??, as no page of yours is on a computer with that name.
"""
on_computer(path::AbstractString; windows::Bool=Sys.iswindows()) = begin
  m = windows ? match(r"^\s*(?:file:[\\/]{2}(?:[\\/]{2,})?|[\\/]{2,}|[\\/](?=\?\?[\\/]))([^\\/]+)"i, path) : nothing
  m === nothing ? "" : lowercase(m[1])
end

# Whether each shared folder of another computer answers, and when Ladder last asked: nothing until the first answer comes.
# Julia's `isdir` lets the other threads go on while Windows looks for the computer, and its `ispath` doesn't.
const SHARES = Dict{String,Tuple{Union{Nothing,Bool},Float64,Union{Nothing,Task}}}()
const SHARES_LOCK = ReentrantLock()

"""
True when the computer that shares the file at `path` on Windows answers,
false when it doesn't, and nothing until Ladder knows. Windows looks for a
computer that's off for 20 seconds or more, so another thread asks, and asks
again after some time. With `wait`, it's the answer, however long that takes.
It's true for a file of this computer.
"""
computer_answers(path::AbstractString; wait::Bool=false, ask=isdir) = begin
  on_computer(path) in ("", "?", "??", ".") && return true
  share = join(first(split(replace(strip(path), r"^file:"i => "", '/' => '\\'), '\\'), 4), '\\')   # \\\\server\\plans
  (said, _, job) = lock(SHARES_LOCK) do
    (said, at, job) = get(SHARES, share, (nothing, 0.0, nothing))
    if job === nothing && time() - at > (said === true ? 10 : 30)
      job = Threads.@spawn begin
        there = try ask(share * "\\") catch; false end
        lock(() -> SHARES[share] = (there, time(), nothing), SHARES_LOCK)
        there
      end
      SHARES[share] = (said, at, job)
    end
    SHARES[share]
  end
  wait && said === nothing && job !== nothing ? fetch(job)::Bool : said
end

"""
What the disk says of `path`, as `stat` gives it, for what Ladder asks while it
draws: `isfile(stat_of(path))`. A file of a computer that the network has lost
isn't there. Julia's own `stat`, `isfile` and `mtime` throw for one, and an
error while a page is drawn ends Ladder, with the words that you haven't saved.
"""
stat_of(path::AbstractString) = begin
  computer_answers(path) === false && return Base.Filesystem.StatStruct()
  try stat(path) catch err; err isa Base.IOError || rethrow(); Base.Filesystem.StatStruct() end
end

"True when `p` is the path `at`, or the path of something in the folder at `at`"
inside_path(p, at) = p == at || (Sys.iswindows() ? goes_on(slashed(p), slashed(at)) : goes_on(p, at))

"""
What follows `at` in the path `p`, when `p` is `at` or is in the folder `at`:
"" or "/notes/a.md". Capitals don't count, as on a Mac's disk. It's nothing
for any other path.
"""
past_path(p, at) = begin
  lp, la = lowercase(p), lowercase(at)
  lp == la && return ""
  (inside_path(lp, la) && isvalid(p, ncodeunits(at) + 1)) || return nothing
  p[ncodeunits(at)+1:end]
end

"The path `path` with no / at its end, unless it's the top of a disk"
unended(path::AbstractString) = dirname(path) == path ? String(path) : String(rstrip(path, Sys.iswindows() ? ('/', '\\') : '/'))

"The path from the folder `from` to what's at `path`, with / between its names"
relative(path, from) = slashed(relpath(path, from))

"The path of what `name` says in the folder `dir`. `name` has / between its names, as git and a web address have it."
joined(dir, name) = Sys.iswindows() ? joinpath(dir, replace(name, '/' => '\\')) : joinpath(dir, name)

"""
`name`, a part of a web address, as the name of a file or a folder here. A Mac
and Linux allow any name with no / in it. Windows reads `\\` as / and `C:` as
another disk, allows some characters in no name, drops a dot or a space at the
end, and takes `con.txt` for the keyboard. So there such a character is written
as an address writes it: `a:b` is the file `a%3Ab`. `given_name` gives the
name back.
"""
kept_name(name::AbstractString) = Sys.iswindows() ? windows_name(name) : String(name)
given_name(name::AbstractString) = Sys.iswindows() ? name_of_windows(name) : String(name)

const NOT_IN_WINDOWS = r"[<>:\"/\\|?*\x00-\x1f]|%(?=[0-9a-fA-F]{2})|[. ]$"   # a % that could be one of ours is written so too
const WINDOWS_DEVICE = r"^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$) *(\.|$)"i
percent(c) = "%" * uppercase(string(UInt8(only(c)), base=16, pad=2))
windows_name(name::AbstractString) = begin
  name = replace(name, NOT_IN_WINDOWS => percent)
  occursin(WINDOWS_DEVICE, name) ? percent(name[1:1]) * name[2:end] : name
end
name_of_windows(name::AbstractString) = replace(name, r"%[0-9a-fA-F]{2}" => c -> string(Char(parse(UInt8, c[2:3], base=16))))

"True when `name` starts as an address does, like https: or mailto:, so it isn't a path. A single letter is a drive of Windows: C:\\notes."
has_scheme(name::AbstractString) = occursin(r"^[a-z][a-z0-9+.-]+:"i, name)

"`path` with ~ for the home folder, as the sidebar writes it"
tilde(path::AbstractString) = (home = homedir(); inside_path(path, home) ? "~" * path[ncodeunits(home)+1:end] : String(path))
