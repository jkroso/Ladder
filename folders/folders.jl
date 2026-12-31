# What Ladder knows of folders, apart from the window that shows them: the
# folders that you chose as favourites, the files and folders that you chose to
# ignore, and when anything in each folder of a folder last changed, and how
# big it is. main.jl draws the table of a folder, which shows the times and the
# sizes, and the commands that use the favourites.
#
#     favourites()                       # ["/Users/jake/Desktop/Canon", ...], in the order that you put them
#     favourite!("/Users/jake/Notes")    # puts the folder at the end of the list
#     unfavourite!("/Users/jake/Notes")  # takes it off the list
#     ignore!("/Users/jake/Movies")      # Ladder leaves the folder out of its lists, as it does a hidden one
#     unignore!("/Users/jake/Movies")    # and puts it back
#     isignored("/Users/jake/Movies")
#     newest(homedir(), folders)         # when anything in each folder last changed, at any depth
#     sizes(homedir())                   # how many bytes each of those folders holds, at any depth
#
# Ladder keeps the favourites in a file of its own, in its folder in
# ~/Library/Application Support, one on each line. The Finder's own favourites
# are in a file that only the Finder writes, so Ladder's list is apart from
# them. The paths and the patterns that you ignore are on a page of the
# settings, which you can change as you change any page. Ladder never changes an
# ignored file or folder, so the Finder and the other apps still show it.

@use "github.com/jkroso/Prospects.jl" @def
@use "../app/facts" support_dir
@use "./deep_watch" BETWEEN inside is_under watch_deep also!

"Order names case-insensitively, folding each name only once. Ties keep their original order."
by_name(names) = names[sortperm(lowercase.(names))]

# --- the favourites ---------------------------------------------------------------------

"The file that keeps the favourites. A test names one of its own."
const FILE = Ref("")

"""
The path of the file that keeps the favourites. It's called `home`, since the
home folder's page showed the favourites when the file was first written.
"""
file() = isempty(FILE[]) ? joinpath(support_dir(), "home") : FILE[]

"""
What the file keeps: the favourite folders in their order, and the files and
folders that you chose to ignore before that list was a page. Those are only
read to start the page (see `ignored`), and written back as they were, so
another copy of Ladder can start its own page from them.
"""
@def struct Kept
  favourites::Vector{String} = String[]
  ignored::Set{String} = Set{String}()
end

"What was read from the file, with the time that the file had changed then"
const READ = Ref((-1.0, Kept()))

"""
What the file keeps now. The file is read again when it has changed, as it
does when another window of Ladder writes it. A line of another kind, like
the projects that the home folder's page used to hide, is left out.
"""
kept() = begin
  path = file()
  at = try isfile(path) ? mtime(path) : 0.0 catch; 0.0 end
  READ[][1] == at && return READ[][2]
  k = Kept()
  try
    at > 0 && for line in eachline(path)
      what, where = (split(line, '\t', limit=2)..., "")[1:2]
      isempty(where) && continue
      what == "favourite" && push!(k.favourites, String(where))
      what == "ignored" && push!(k.ignored, String(where))
    end
  catch
  end
  READ[] = (at, k)
  k
end

"Write `k` to the file"
keep!(k::Kept) = begin
  path = file()
  mkpath(dirname(path))
  write(path, join(("favourite\t$p\n" for p in k.favourites)) * join(("ignored\t$p\n" for p in sort!(collect(k.ignored)))))
  READ[] = (mtime(path), k)
  k
end

"The folder of a home folder that holds what the apps keep, by name, which they change all the time. On Linux those are hidden folders."
const APPS_FOLDERS = Sys.isapple() ? ["Library"] : Sys.iswindows() ? ["AppData"] : String[]

"`path` as the list keeps it: from the top of the disk, with no / at its end"
clean(path::AbstractString) = (p = abspath(expanduser(path)); dirname(p) == p ? p : String(rstrip(p, first(BETWEEN))))

"`path` with / between its names, as a pattern has it on Windows too"
slashed(path::AbstractString) = Sys.iswindows() ? replace(path, '\\' => '/') : path

"True when `path` starts at the top of a disk, or at the home folder"
from_top(path::AbstractString) = startswith(path, Sys.iswindows() ? r"~?[/\\]|[A-Za-z]:[/\\]" : r"~?/")

"The folders that you chose as favourites, in the order that you put them"
favourites() = kept().favourites

"True when the folder at `path` is a favourite"
isfavourite(path::AbstractString) = clean(path) in favourites()

"Put the folder at `path` at the end of the favourites. A folder that's a favourite already stays where it is."
favourite!(path::AbstractString) = begin
  p, k = clean(path), kept()
  p in k.favourites || keep!(Kept([k.favourites; p], k.ignored))
  nothing
end

"Take the folder at `path` off the favourites"
unfavourite!(path::AbstractString) = begin
  p, k = clean(path), kept()
  p in k.favourites && keep!(Kept(filter(!=(p), k.favourites), k.ignored))
  nothing
end

# --- what you ignore ------------------------------------------------------------------------
#
# A file or a folder that you ignore is one that Ladder leaves out, as it
# leaves out one whose name starts with a dot: its lists of a folder don't
# show it, unless they show the hidden files, and its searches don't look in
# it.
#
# The list is a page, `ignored-files.md` in the folder of the settings, with a
# line for each path or pattern:
#
#     - ~/Library                # this folder, and no other one of its name
#     - *.bak                    # each file or folder with a name like this, in any folder
#     - node_modules             # a name with no * is a pattern too
#     - ~/Desktop/Hardware/*.pdf # right in this folder
#     - ~/Desktop/**/*.pdf       # at any depth in this folder
#     - !~/Desktop/plan.pdf      # shows, although a line above leaves it out
#
# The patterns are those of a .gitignore file, as far as `glob` reads them, and
# the last line that matches a path decides, as it does there.
#
# Ignore in the menu of a file adds a line under the last one, and Stop
# Ignoring deletes its line. A file that a pattern leaves out has no line of its
# own, so Stop Ignoring adds one that starts with !. You can type a line or
# delete one, as on any page, and the list changes when the page is saved.
# Ladder leaves the page's other lines as they are, so they can say what the
# page is for.

"When the list of what you ignore last changed, in this window or in another. A list of a folder that was read before then is read again."
const CHANGED = Ref(0.0)

"The page that lists what you ignore, or a function that gives its path. main.jl names a page of the settings. A test names one of its own."
const PAGE = Ref{Any}("")

"""
The path of the page that lists what you ignore. With none named, it's the
page in the folder of the settings beside this file, as main.jl names it when
it runs from its source. A hot reload of this file forgets the name, and that
page is the one it means.
"""
page() = begin
  p = PAGE[] isa AbstractString ? PAGE[] : PAGE[]()
  isempty(p) ? normpath(joinpath(@__DIR__, "..", "pages", "settings", "ignored-files.md")) : String(p)
end

"""
What Ladder writes on the page above the list, when there's no page yet. It
has no list items of its own, because `listed` would read each one as a line
of the list: the examples are in a table.
"""
const PAGE_TEXT = """
  # Ignored files

  Ladder leaves out the files and folders on this list, as it leaves out the files whose names start with a dot. The sidebar, the folder pages and the searches don't show them. Ladder doesn't look in a folder that you ignore, so it doesn't show what's in it either. Ladder doesn't change them, so the Finder still shows them.

  To ignore a file or a folder, right-click it in the sidebar and choose Ignore. Ladder adds its path to the list. You can also type a path or a pattern on a line of the list. To show a file again, delete its line and save the page. To see the files that you ignore, press $(Sys.isapple() ? "⌘⇧." : "Ctrl+Shift+.") as you do for hidden files.

  A line that starts with `~/` or `/` and has no `*` or `?` is the path of one file or folder. Any other line is a pattern. A pattern that starts with `~/` or `/` starts at that folder. Any other pattern can start in any folder.

  | Line | What Ladder leaves out |
  |---|---|
  | `~/Movies` | The folder Movies in your home folder |
  | `node_modules` | Each file or folder called node_modules, in any folder |
  | `*.bak` | Each file or folder whose name ends with .bak, in any folder |
  | `report-??.pdf` | report-01.pdf and report-AB.pdf, but not report-1.pdf |
  | `Desktop/*.pdf` | The PDF files in each folder called Desktop |
  | `~/Desktop/*.pdf` | The PDF files on your desktop, but not those in its folders |
  | `~/Desktop/**/*.pdf` | The PDF files on your desktop and in all its folders |
  | `~/Desktop/**` | All that's in your desktop folder, but not the folder |
  | `!~/Desktop/plan.pdf` | Nothing. It shows plan.pdf again, although a line above it leaves it out. |

  In a pattern, `*` stands for any part of a name, and `?` stands for one character. `**` stands for any number of folders, or none. Capitals don't matter. A `/` at the end of a line changes nothing, so `build/` leaves out files called build too.

  When more than one line matches a file, the lowest line decides. A `!` line can't show a file in a folder that you ignore, because Ladder doesn't look in that folder.

  The other settings are on the [Settings](settings.md) page."""

"""
What a line of the list names: a path, like `- ~/Movies`, from the top of the
disk, or a pattern, like `- *.bak`, as it's written. Each has a ! before it
when the line starts with one. A line of another kind gives nothing, and so
does a pattern with nothing but stars and dots, which would leave out every file.
"""
listed(line::AbstractString) = begin
  m = match(r"^\s*[-*+]\s+`?(!?)([^`!\[][^`]*?)`?\s*$", line)
  (m === nothing || !occursin(r"[^*?/.\s-]", m[2])) && return nothing
  m[1] * (from_top(m[2]) ? clean(m[2]) : rstrip(slashed(m[2]), '/'))
end

"The line of the list for `path`, or with `out` false, the line that shows it although a pattern leaves it out"
item(path::AbstractString, out::Bool=true) = (out ? "- " : "- !") * Base.Filesystem.contractuser(path)

"""
What matches the paths that `pattern` stands for. `*` is any part of a name,
`?` is one character of it, and `**` is any number of folders. A pattern that
doesn't start at the top of the disk matches the end of a path, so `*.bak` is a
name in any folder. Capitals don't matter, as they don't in the Finder.
"""
glob(pattern::AbstractString) =
  Regex((from_top(pattern) ? "^" : "/") *
        replace(pattern, "**/" => "(?:.*/)?", "**" => ".*", "*" => "[^/]*", "?" => "[^/]", r"[^\w\s/]" => c -> "\\" * c) * "\\z", "is")

"""
What you chose to ignore, as the lines of the page say. `path in ignored` is
true for a path that Ladder leaves out, when the path is written as `clean`
writes it.
"""
struct Ignored
  lines::Vector{String}                              # what each line names, as `listed` gives it
  rules::Vector{Tuple{Union{String,Regex},Bool}}     # the path or the pattern of each line, and whether it leaves out what it matches
end
Ignored(page=String[]) = begin
  lines = String[l for l in map(listed, page) if l !== nothing]
  rule(l) = (what = slashed(lstrip(l, '!')); from_top(what) && !occursin(r"[*?]", what) ? String(what) : glob(what))
  Ignored(lines, [(rule(l), !startswith(l, '!')) for l in lines])
end
matches(rule::String, path) = rule == path
matches(rule::Regex, path) = occursin(rule, path)
Base.in(path::AbstractString, i::Ignored) = (p = slashed(path); n = findlast(r -> matches(r[1], p), i.rules); n !== nothing && i.rules[n][2])
Base.isempty(i::Ignored) = isempty(i.lines)

"When the file at `path` last changed, or 0 when there's no file"
changed_at(path) = try isfile(path) ? mtime(path) : 0.0 catch; 0.0 end

"Write `lines` to the page at `path`"
write_page(path, lines) = (mkpath(dirname(path)); write(path, join(lines, '\n') * '\n'))

"What was read from the page: its path, when it had changed then, and what it lists"
const LISTED = Ref(("", -1.0, Ignored()))

"""
The files and folders that you chose to ignore, as the page lists them. The
page is read again when it has changed. With no page yet, Ladder writes one
with the paths that the file of the favourites kept before the list was a page.
With none of those either, it writes no page.
"""
ignored() = begin
  path = page()
  at = changed_at(path)
  LISTED[][1] == path && LISTED[][2] == at && return LISTED[][3]
  if at == 0.0
    before = kept().ignored
    if !isempty(before)
      write_page(path, [String.(split(PAGE_TEXT, '\n')); ""; [item(p) for p in sort!(collect(before), by=lowercase)]])
      at = changed_at(path)
    end
  end
  found = try at > 0 ? Ignored(readlines(path)) : Ignored() catch; Ignored() end
  found.lines == LISTED[][3].lines || (CHANGED[] = time())
  LISTED[] = (path, at, found)
  found
end

"True when you chose to ignore the file or the folder at `path`, by its path or by a pattern. `among` is what's ignored, for a caller that asks of many paths."
isignored(path::AbstractString, among=ignored()) = !isempty(among) && clean(path) in among

"Write `lines` to the page of the list, and read the list from it again"
relist!(lines) = begin
  write_page(page(), lines)
  LISTED[] = ("", -1.0, LISTED[][3])   # read it, even if the disk gives it the time it had
  ignored()
end

"Leave the file or the folder at `path` out of Ladder's lists from now on"
ignore!(path::AbstractString) = leave_out!(clean(path), true)

"Show the file or the folder at `path` in Ladder's lists again"
unignore!(path::AbstractString) = leave_out!(clean(path), false)

"""
Change the list so that it leaves out the path `p`, or with `out` false, so
that it doesn't. The line of `p` that says the opposite goes from the list. If
another line still decides otherwise, as a pattern can, a new line for `p`
goes under the last line of the list, where it decides.
"""
leave_out!(p::String, out::Bool) = begin
  (p in ignored()) == out && return nothing
  lines = isfile(page()) ? readlines(page()) : String.(split(PAGE_TEXT, '\n'))
  opposite = out ? "!" * p : p
  filter!(l -> listed(l) != opposite, lines)
  if (p in Ignored(lines)) != out
    last = findlast(l -> listed(l) !== nothing, lines)
    if last === nothing
      while !isempty(lines) && isempty(strip(lines[end])) pop!(lines) end
      isempty(lines) || push!(lines, "")
      last = length(lines)
    end
    insert!(lines, last + 1, item(p, out))
  end
  relist!(lines)
  nothing
end

"When the list of what you ignore last changed"
changed() = (ignored(); CHANGED[])

"""
Write the page of the list, if there's none, so that the link to it on the
Settings page leads to it. Ladder does this when it starts. It gives the
page's path.
"""
page!() = begin
  ignored()   # writes the page with the paths that the file of the favourites kept, if it kept some
  isfile(page()) || write_page(page(), String.(split(PAGE_TEXT, '\n')))
  page()
end

# --- the projects -------------------------------------------------------------------------
#
#     repositories(homedir())   # ["/Users/jake/Desktop/Canon", ...]
#     projects(homedir())       # the same, newest first, as the last search found them
#
# A project is a git repository: a folder with a .git in it. The project
# picker that Open Project opens lists them. The search looks six folders down from the
# home folder, and not in hidden folders, in folders that you ignore, in
# Library, in node_modules or in an app. It doesn't look inside a repository,
# so one inside another isn't a project of its own. In a home folder with 76
# repositories it took 0.4 seconds the first time and 0.05 seconds after that,
# so it runs on a second thread each time the picker opens, and the picker
# shows what the last search found until it ends.
#
# The newest project is the one that git last wrote in: its index, which a
# commit, `git add` and `git status` after a change write, or its HEAD, which a
# commit or a checkout writes. Reading the time of every file in 76
# repositories would take too long.

"The folders that the search for projects doesn't go into, by name. Hidden folders and apps are left out too."
const NOT_SEARCHED = Set([APPS_FOLDERS; "node_modules"])

"The git repositories in the folder `root`, as far down as `depth` folders, apart from those in the folders that `skip` has. `root` itself isn't one."
repositories(root::AbstractString; depth::Integer=6, skip=ignored()) = begin
  found = String[]
  look(dir, d) = begin
    names = try readdir(dir) catch; return end
    d > 0 && ".git" in names && return push!(found, dir)
    d < depth || return
    for name in names
      (startswith(name, ".") || name in NOT_SEARCHED || endswith(name, ".app")) && continue
      path = joinpath(dir, name)
      path in skip && continue
      # A link to a folder isn't followed, so the search can't go round in a circle
      s = try lstat(path) catch; continue end
      isdir(s) && look(path, d + 1)
    end
  end
  look(clean(root), 0)
  found
end

"When git last wrote in the repository at `path`: its index or its HEAD. 0 when it never did."
worked_on(path::AbstractString) =
  maximum(p -> mtime(p), (joinpath(path, ".git"), joinpath(path, ".git", "index"), joinpath(path, ".git", "HEAD"), joinpath(path, ".git", "logs", "HEAD")))

"`paths` with the one that git last wrote in first"
newest_first(paths) = (times = Dict(p => worked_on(p) for p in paths); sort(paths, by=p -> times[p], rev=true))

"What the last search for projects found in the folder `root`, and the search while it runs"
mutable struct Search
  root::String
  found::Vector{String}
  task::Union{Task,Nothing}
  at::Float64
end
const SEARCH = Search("", String[], nothing, 0.0)
const SEARCH_LOCK = ReentrantLock()
"Seconds after a search starts that `projects` starts another"
const SEARCH_AGAIN = 5.0

"""
The projects in the folder `root`, newest first, as the last search found
them. A new search starts on a second thread, unless one is running or the
last one started less than `SEARCH_AGAIN` seconds ago. `searching()` gives it
while it runs.
"""
projects(root::AbstractString) = lock(SEARCH_LOCK) do
  r = clean(root)
  SEARCH.root == r || forget_projects!(r)
  if SEARCH.task === nothing && time() - SEARCH.at > SEARCH_AGAIN
    SEARCH.at = time()
    skip = ignored()   # read here, as the file can't be read on two threads at once
    SEARCH.task = Threads.@spawn begin
      found = try newest_first(repositories(r; skip)) catch; String[] end
      lock(SEARCH_LOCK) do
        SEARCH.root == r && (SEARCH.found = found)
        SEARCH.task = nothing
      end
    end
  end
  SEARCH.found
end

"The search for projects while it runs, or nothing"
searching() = lock(() -> SEARCH.task, SEARCH_LOCK)

"Forget what the searches for projects found, as a test does before it makes projects of its own. The next search is in `root`."
forget_projects!(root="") = lock(SEARCH_LOCK) do
  SEARCH.root = root
  SEARCH.found = String[]
  SEARCH.at = 0.0
end

# --- when anything in a folder last changed, and how big it is ----------------------------------
#
#     newest(homedir(), ["/Users/jake/Desktop", ...])   # Dict("/Users/jake/Desktop" => 1.795e9, ...)
#     sizes(homedir())                                  # Dict("/Users/jake/Desktop" => 48_000_000_000, ...)
#
# The table of a folder says when anything in each of its folders last
# changed: the newest time of the folder itself and of each
# folder and file in it, at any depth. Hidden folders and files don't count.
# Git changes the files in a repository's .git when Ladder only asks it
# something, and the Finder writes .DS_Store when it shows a folder.
#
# Ladder reads each folder once, on a second thread, the first time that a
# table asks for it. Most folders take a part of a second. A folder of half a
# million files took 10 seconds. Before it starts, Ladder asks macOS to tell it
# of each change in the folder of the table, at any depth (FSEvents). Each change
# moves its folder's time on. A change that's newer than the start of a
# folder's reading makes its time known: nothing that the reading could still
# find is newer. A folder's time never goes back, since taking a file out of a
# folder changes the folder's own time.
#
# The same reading adds up the sizes of the files in each folder, hidden ones
# too, as the Finder does. Its size is known when the reading ends. Ladder
# keeps the bytes of the files right in each folder that it read, at any
# depth: about 76,000 folders in a home folder. After a change, it reads again
# only the folder that the change was in, half a second later, so a lot of
# changes at once cost one reading of each folder. A folder that went takes
# its bytes away, and a folder that came is read to the end.
#
# ~/Library isn't read. It holds more than a million files, a read of it took 8
# minutes, and macOS asks you before an app reads the data that other apps
# keep there. Its time is its own until macOS tells of a change in it. Apps
# change files there all the time, so that's about a second. The same goes
# for each folder inside a Library folder, for the page of a folder in
# ~/Library, or of /Library itself.

"The folders that `newest` doesn't read, by name, and doesn't read the folders in: their time is their own, and each change that macOS tells of"
const UNREAD = Set(APPS_FOLDERS)

"True when `newest` doesn't read the folder at `path`: it's one of `UNREAD`, or it's inside one"
unread(path::AbstractString) = any(in(UNREAD), splitpath(path))

"The reading of one folder: the folders in it that are still to read, each with true when it's in a hidden folder, and the newest time found so far"
mutable struct Reading
  stack::Vector{Tuple{String,Bool}}
  best::Float64
end

"What's known of when the folders of one folder last changed, and of how big they are"
mutable struct Times
  root::String
  times::Dict{String,Float64}     # the newest time in each folder, as far as it's known, by its path
  known::Set{String}              # the folders whose time is known: read to the end, or changed after their reading started
  asked::Set{String}              # the folders that were asked for
  queue::Vector{String}           # the folders that wait to be read
  started::Dict{String,Float64}   # when the reading of each folder started
  reading::Bool                   # a second thread reads folders now
  monitor::Any                    # what hears of the changes from macOS, or nothing
  lock::ReentrantLock
  bytes::Dict{String,Int}         # the bytes of the files right in each folder that was read, at any depth, by its path
  sizes::Dict{String,Int}         # the bytes of each folder that was asked for, at any depth, as far as it's read
  sized::Set{String}              # the folders that were asked for whose reading ended, so their size is known
  dirty::Set{String}              # the paths that macOS told of a change at, since the last look
  looking::Bool                   # a look at those changes is to come
  watched_by::String              # ancestor root whose recursive FSEvents monitor dispatches to `t`, or "" if `t` owns `monitor`
  used::Float64                   # last time `newest` or `sizes` accessed `t` (for LRU eviction)
  closed::Bool                    # true once evicted or forgotten so background tasks exit cleanly
end
Times(root) = Times(root, Dict{String,Float64}(), Set{String}(), Set{String}(), String[], Dict{String,Float64}(), false, nothing, ReentrantLock(),
                    Dict{String,Int}(), Dict{String,Int}(), Set{String}(), Set{String}(), false, "", time(), false)

"What's known of the folders of each folder that `newest` was asked about, by that folder's path"
const TIMES = Dict{String,Times}()
const TIMES_LOCK = ReentrantLock()
"Maximum number of directory roots tracked simultaneously in `TIMES`"
const MAX_TIMES = 8

"Stop a `Times` entry's FSEvents monitor and drop its cached maps"
stop_times!(t::Times) = begin
  t.closed = true
  m = lock(t.lock) do
    mon = t.monitor
    t.monitor = nothing
    t.watched_by = ""
    empty!(t.queue)
    empty!(t.dirty)
    empty!(t.bytes)
    empty!(t.times)
    empty!(t.sizes)
    empty!(t.known)
    empty!(t.sized)
    empty!(t.asked)
    mon
  end
  m === nothing || try close(m) catch end
  nothing
end

"Find an active ancestor root in `TIMES` that already owns a recursive FSEvents monitor covering `root`, or \"\"."
find_ancestor_watcher(root::AbstractString) = begin
  for (r, p) in TIMES
    !p.closed && p.monitor !== nothing && is_under(root, r) && return r
  end
  ""
end

"Ensure `t` is covered by a recursive FSEvents monitor, reusing an ancestor's monitor if one exists or subsuming any descendant monitors. Caller holds `TIMES_LOCK`."
attach_monitor!(t::Times) = begin
  (t.monitor !== nothing || !isempty(t.watched_by)) && return nothing
  anc = find_ancestor_watcher(t.root)
  if !isempty(anc)
    t.watched_by = anc
    return nothing
  end
  m = listen!(t)
  t.monitor = m
  if m !== nothing
    # Linux has to be asked about each folder that was read before this one watched
    foreach(d -> also!(m, d), lock(() -> collect(keys(t.bytes)), t.lock))
    # Subsume any descendant monitors so nested folders never hold duplicate recursive FSEvents streams
    for (r, child) in TIMES
      if child !== t && !child.closed && is_under(r, t.root)
        old_m = lock(child.lock) do
          om = child.monitor
          child.monitor = nothing
          child.watched_by = t.root
          foreach(d -> also!(m, d), keys(child.bytes))
          om
        end
        old_m === nothing || try close(old_m) catch end
      end
    end
  end
  nothing
end

"Have the folder `dir`, which `t` is about to read, watched too on Linux. Elsewhere it's watched already."
watch_read!(t::Times, dir::AbstractString) = begin
  Sys.islinux() || return nothing
  m = t.monitor
  if m === nothing
    over = lock(() -> get(TIMES, t.watched_by, nothing), TIMES_LOCK)
    over === nothing || (m = over.monitor)
  end
  m === nothing || also!(m, dir)
  nothing
end

"Evict least-recently-used `Times` entries until `length(TIMES) < MAX_TIMES`. Caller holds `TIMES_LOCK`."
evict_times!(keep_root::AbstractString) = begin
  while length(TIMES) >= MAX_TIMES
    victim_key = ""
    oldest = Inf
    for (k, v) in TIMES
      k == keep_root && continue
      if v.used < oldest
        oldest = v.used
        victim_key = k
      end
    end
    isempty(victim_key) && break
    victim = pop!(TIMES, victim_key)
    stop_times!(victim)
    # Re-attach any remaining descendant whose watcher was just evicted
    for child in values(TIMES)
      if !child.closed && child.watched_by == victim_key
        child.watched_by = ""
        attach_monitor!(child)
      end
    end
  end
  nothing
end

"The time that the folder or the file at `path` last changed, or 0 when it's gone or macOS doesn't say. A link has its own time."
own_time(path::AbstractString) = try lstat(path).mtime catch; 0.0 end

"""
When anything in each of the folders `folders` of the folder `root` last
changed, at any depth, by the folder's path. A folder that's still being
read isn't in it. The first time that a folder is asked for, a second
thread starts to read it.
"""
newest(root::AbstractString, folders) = begin
  root_s = String(root)
  t = lock(TIMES_LOCK) do
    existing = get(TIMES, root_s, nothing)
    if existing === nothing
      evict_times!(root_s)
      existing = TIMES[root_s] = Times(root_s)
    end
    existing.used = time()
    attach_monitor!(existing)
    existing
  end
  lock(t.lock) do
    for f in folders
      f in t.asked && continue
      push!(t.asked, f)
      if unread(f)
        t.times[f] = max(get(t.times, f, 0.0), own_time(f))
        push!(t.known, f)
      else
        push!(t.queue, f)
      end
    end
    if !t.reading && !isempty(t.queue)
      t.reading = true
      errormonitor(Threads.@spawn read_all!(t))
    end
    Dict{String,Float64}(f => get(t.times, f, 0.0) for f in t.known)
  end
end

"""
Read the folders that wait in `t`'s queue. Each step reads one folder inside
each of them in turn, so a small folder's time is known soon, even while a
big one is still being read. It runs on Julia's worker thread, apart from
the window's.
"""
read_all!(t::Times) = begin
  open = Dict{String,Reading}()
  while true
    done = lock(t.lock) do
      if t.closed
        t.reading = false
        return true
      end
      while !isempty(t.queue)
        f = popfirst!(t.queue)
        t.started[f] = time()
        # A link to a folder counts with the time of the folder that it leads to. Inside, links aren't followed.
        open[f] = Reading([(f, false)], try stat(f).mtime catch; 0.0 end)
      end
      isempty(open) && (t.reading = false; return true)
      false
    end
    done && return
    done_keys = String[]
    for (f, r) in open
      t.closed && (lock(() -> (t.reading = false), t.lock); return)
      # A change that macOS told of can make its time known first. The reading goes on to the end for its size.
      isempty(r.stack) || read_one!(t, r)
      if isempty(r.stack)
        lock(t.lock) do
          t.closed && return
          t.times[f] = max(get(t.times, f, 0.0), r.best)
          push!(t.known, f)
          push!(t.sized, f)
        end
        push!(done_keys, f)
      end
    end
    for f in done_keys
      delete!(open, f)
    end
    # The thread is the one that runs a page's code too, so that waits no more than a step
    yield()
  end
end

"""
Read the last folder of `r`'s list, for `t`: the times of what's in it, apart
from what's hidden, and the bytes of its files, hidden ones too. Its folders go
on the list. A folder that was read already, after a change, isn't read again.
"""
read_one!(t::Times, r::Reading) = begin
  dir, hid = pop!(r.stack)
  claim!(t, dir) || return
  watch_read!(t, dir)
  bytes, kids, newest = files_in(dir)
  for (path, st) in kids
    seen = hid || startswith(basename(path), '.')
    seen || (r.best = max(r.best, st.mtime))
    push!(r.stack, (path, seen))
  end
  hid || (r.best = max(r.best, newest))
  lock(() -> set_bytes!(t, dir, bytes), t.lock)
end

"""
What's right in the folder `dir`: the bytes of its files, its folders, each
with what `lstat` says of it, and the newest time of its files that aren't
hidden. A folder that macOS doesn't let Ladder read has nothing.
"""
files_in(dir::AbstractString) = begin
  bytes, kids, newest = 0, Tuple{String,Base.Filesystem.StatStruct}[], 0.0
  # macOS doesn't let Ladder read some folders, like the Trash before Ladder has Full Disk Access
  names = try readdir(dir) catch; return bytes, kids, newest end
  for name in names
    path = joinpath(dir, name)
    st = try lstat(path) catch; continue end
    if isdir(st)
      push!(kids, (path, st))
    else
      bytes += st.size
      startswith(name, '.') || (newest = max(newest, st.mtime))
    end
  end
  bytes, kids, newest
end

"""
Hear of each change from macOS in the folder of `t`, at any depth. It's
nothing when macOS can't be asked.
"""
listen!(t::Times) = begin
  m = try watch_deep(t.root) catch err
    @warn "Ladder can't hear of changes in $(t.root)" exception=err
    return nothing
  end
  errormonitor(Threads.@spawn while true
    name = try first(wait(m)) catch; break end
    t.closed && break
    try
      changed!(t, name)
      # Forward event to any nested `Times` entries piggybacking on this ancestor monitor
      abs_path = joinpath(t.root, name)
      targets = lock(TIMES_LOCK) do
        out = Tuple{Times,String}[]
        for (r, child) in TIMES
          if child !== t && !child.closed && child.watched_by == t.root && is_under(abs_path, r)
            rel = abs_path[ncodeunits(inside(r))+1:end]
            push!(out, (child, rel))
          end
        end
        out
      end
      for (child, rel) in targets
        child.closed || changed!(child, rel)
      end
    catch err
      @warn "Ladder couldn't take in a change" exception=err
    end
  end)
  m
end

"Take in the change that macOS told of at `name`, the path of a folder or a file from the folder of `t`"
changed!(t::Times, name::AbstractString) = begin
  parts = split(name, BETWEEN, keepempty=false)
  isempty(parts) && return
  path = joinpath(t.root, name)
  # Each change counts for the sizes, hidden ones too
  note!(t, path)
  # A change inside a hidden folder, or to a hidden file, doesn't count for the time
  any(p -> startswith(p, '.'), parts[2:end]) && return
  folder = joinpath(t.root, parts[1])
  # The thing's own time. A thing that went has none, but the folder that held it changed when it went.
  when = length(parts) == 1 ? own_time(path) : max(own_time(path), own_time(dirname(path)))
  lock(t.lock) do
    t.times[folder] = max(get(t.times, folder, 0.0), when)
    started = get(t.started, folder, Inf)
    when >= started && push!(t.known, folder)
  end
  nothing
end

# --- the sizes ---

"How long after a change Ladder looks at the sizes, so that a lot of changes at once cost one look"
const LOOK_WAIT = 0.5

"""
How many bytes each folder that `newest` was asked about in the folder `root`
holds, at any depth, hidden files too, by its path. A folder that's still
being read, or that isn't read, like ~/Library, isn't in it.
"""
sizes(root::AbstractString) = begin
  t = lock(TIMES_LOCK) do
    v = get(TIMES, root, nothing)
    v === nothing || (v.used = time())
    v
  end
  t === nothing && return Dict{String,Int}()
  lock(() -> Dict{String,Int}(f => get(t.sizes, f, 0) for f in t.sized), t.lock)
end

"The folder that was asked for that `path`, a folder in the folder of `t` at any depth, is in"
top_of(t::Times, path::AbstractString) = begin
  root = t.root
  if startswith(path, root)
    n = ncodeunits(root)
    top = endswith(root, BETWEEN)
    if ncodeunits(path) > n && (top || codeunit(path, n + 1) == codeunit(BETWEEN, 1))
      slash = findnext(first(BETWEEN), path, top ? n + 1 : n + 2)
      return slash === nothing ? String(path) : String(SubString(path, 1, prevind(path, slash)))
    end
  end
  joinpath(root, first(splitpath(relpath(path, root))))
end

"Keep the bytes of the files right in the folder `dir`, and add the difference to the size of the folder that it's in. The caller holds `t`'s lock."
set_bytes!(t::Times, dir::AbstractString, bytes::Integer) = begin
  old = get(t.bytes, dir, 0)
  t.bytes[dir] = bytes
  top = top_of(t, dir)
  t.sizes[top] = get(t.sizes, top, 0) + bytes - old
  nothing
end

"True when no reading of `t` has had the folder `dir` yet, which this one now has. So two readings never count a folder twice."
claim!(t::Times, dir::AbstractString) = lock(t.lock) do
  haskey(t.bytes, dir) && return false
  t.bytes[dir] = 0
  true
end

"Take away from `t` each folder in `gone`, and each folder in those, at any depth. The caller holds `t`'s lock."
forget_under!(t::Times, gone) = begin
  prefixes = Tuple{String,String}[(g, inside(g)) for g in gone]
  dead = String[]
  for dir in keys(t.bytes)
    for (g, pre) in prefixes
      if dir == g || startswith(dir, pre)
        push!(dead, dir)
        break
      end
    end
  end
  for dir in dead
    set_bytes!(t, dir, 0)
    delete!(t.bytes, dir)
  end
end

"Keep the change at `path` for a look at the sizes of `t`, `LOOK_WAIT` after the first change that's kept"
note!(t::Times, path::AbstractString) = lock(t.lock) do
  push!(t.dirty, path)
  t.looking && return
  t.looking = true
  errormonitor(Threads.@spawn (sleep(LOOK_WAIT); look!(t)))
  nothing
end

"""
Take in the changes that `t` kept: read again each folder that a change was
in, take away the folders that went, and read the folders that came to the
end. Only folders that a reading had are read again. The others are still to
be read.
"""
look!(t::Times) = begin
  t.closed && return
  paths = lock(t.lock) do
    t.looking = false
    p = collect(t.dirty)
    empty!(t.dirty)
    p
  end
  gone, again, came = Set{String}(), Set{String}(), String[]
  for path in paths
    st = try lstat(path) catch; nothing end
    folder = st !== nothing && isdir(st)
    had = lock(() -> haskey(t.bytes, path), t.lock)
    had && !folder && push!(gone, path)   # a folder that went, or that a file took the place of
    folder && (had ? push!(again, path) : push!(came, path))
    # The nearest folder over it that a reading had. macOS can tell only of a file in a folder that came, at any depth.
    up = lock(() -> read_over(t, path), t.lock)
    up === nothing || push!(again, up)
  end
  isempty(gone) || lock(() -> forget_under!(t, gone), t.lock)
  for dir in again
    lock(() -> haskey(t.bytes, dir), t.lock) || continue
    bytes, kids, _ = files_in(dir)
    lock(() -> set_bytes!(t, dir, bytes), t.lock)
    # macOS can tell of a folder that came only as a change in the folder that holds it
    foreach(k -> push!(came, k[1]), kids)
  end
  foreach(path -> walk!(t, path), came)
end

"The nearest folder over `path` that a reading of `t` had, or nothing. The caller holds `t`'s lock."
read_over(t::Times, path::AbstractString) = begin
  d = dirname(path)
  while length(d) > length(t.root)
    haskey(t.bytes, d) && return d
    up = dirname(d)
    up == d && break
    d = up
  end
  nothing
end

"Read the folder at `path` to the end for its size, when it came after the folder that holds it was read. A folder that a reading will still get to is left to it."
walk!(t::Times, path::AbstractString) = begin
  t.closed && return
  lock(() -> !t.closed && haskey(t.bytes, dirname(path)) && !haskey(t.bytes, path), t.lock) || return
  stack = [path]
  while !isempty(stack) && !t.closed
    dir = pop!(stack)
    claim!(t, dir) || continue
    watch_read!(t, dir)
    bytes, kids, _ = files_in(dir)
    foreach(k -> push!(stack, k[1]), kids)
    lock(() -> set_bytes!(t, dir, bytes), t.lock)
    yield()
  end
end

"Forget what's known of when folders changed, and stop hearing of changes, for a test"
forget_times!() = lock(TIMES_LOCK) do
  for t in values(TIMES)
    stop_times!(t)
  end
  empty!(TIMES)
  nothing
end

"True when no folder of `root` is being read or waits to be, for a test"
times_read(root::AbstractString) = (t = get(TIMES, root, nothing); t === nothing || lock(() -> !t.reading && isempty(t.queue), t.lock))

# The app that's built keeps what these hold when it's made. A reading that ran then never ends in
# the app, so the app starts with nothing read, and reads its file again.
__init__() = begin
  READ[] = (-1.0, Kept())
  LISTED[] = ("", -1.0, Ignored())
  # What was read, and what heard of changes, when the app was made, are gone
  empty!(TIMES)
  nothing
end
