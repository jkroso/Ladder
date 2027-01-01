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
#     has_scheme("https://julialang.org")                        # true, and false for "C:\\notes\\a.md"

export inside_path, past_path, relative, slashed, from_top, tilde, joined, unended, has_scheme

"What's between the names of a path on this system"
const BETWEEN = Base.Filesystem.path_separator

"`path` with / between its names, as a link, a pattern and git have it"
slashed(path::AbstractString) = Sys.iswindows() ? replace(path, '\\' => '/') : path

"True when `path` starts at the top of a disk, or at the home folder"
from_top(path::AbstractString) = startswith(path, Sys.iswindows() ? r"~?[/\\]|[A-Za-z]:[/\\]" : r"~?/")

"True when the path `p` goes on from `at` to something in that folder, for two paths that are written the same way"
goes_on(p, at) = (n = ncodeunits(at); ncodeunits(p) > n && startswith(p, at) && (codeunit(p, n + 1) == UInt8('/') || codeunit(p, n) == UInt8('/')))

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

"True when `name` starts as an address does, like https: or mailto:, so it isn't a path. A single letter is a drive of Windows: C:\\notes."
has_scheme(name::AbstractString) = occursin(r"^[a-z][a-z0-9+.-]+:"i, name)

"`path` with ~ for the home folder, as the sidebar writes it"
tilde(path::AbstractString) = (home = homedir(); inside_path(path, home) ? "~" * path[ncodeunits(home)+1:end] : String(path))
