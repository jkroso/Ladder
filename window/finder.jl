# The file finder and the project picker

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe focus cursor redraw_in!
@use "../markdown" words
@use "../fuzzy" FuzzyScratch fuzzy_query fuzzy_match match_runs
@use "../files/remote" => Remote
@use "../files/remote_page" typed_path in_browser
@use "../folders/folders" => Folders
@use "../page/page_async" page_async wake_page!
@use Colors: RGBA
@use "../base" exports...
@use "../files/file_view" exports...
@use "../page/page_extras" exports...
@use "./palette" exports...
@use "./showed_before" input
@use "./recent" exports...

export FINDER_MOST, FINDER_NAME, FINDER_TOP, FINDER_WIDE, FinderRecent, PLACE_SHARE, finder, finder_address, finder_files, finder_list, finder_path, finder_place,
       finder_rows, finder_shown, letter_runs, matches, open_picker!, picker_none, picker_open!, project_list, project_place,
       recent_where, row_fit

# --- the file finder and the project picker ------------------------------------------------
#
# ⌘O opens the file finder: a bar near the top of the window, with a list
# under it of the places that you opened last, the newest first, and then
# the folder's pages: see "the places that you opened last" in recent.jl. A
# place is a file, a folder or a web page. The page that shows isn't listed
# among them, so Return goes back to the place before it. A place's row says
# at its right where the place is. When you type, the search looks across
# recent places, files and folders within the current directory, and project
# directories, ranking matches fuzzily and biasing towards project directories
# and anything within the current directory. Open Project opens the project
# picker, which looks the same and lists projects: the folders that you made
# favourites, in your order, then the git repositories in your home folder,
# the one that git last wrote in first. See "the projects" in folders.jl.
# ↑ and ↓ choose a row, Return opens it and Esc closes the list. A project
# opens in the window, as a click on a folder in the top bar's path opens it.
# `e.popup` is `:finder` or `:projects` while one shows.
#
# The folder's links to web pages are listed with its pages, with a globe.
#
# The file finder also takes a web address, like example.com/notes.md, and a
# path of the Mac, like ~/notes.md, /Users/sam/site/index.html or a file://
# address, as Navigate (⌘L) does. Return shows what's there. A name like
# x.com is a file first: a page that the list has, then any file of that name
# in the page's folder, and the site only when there's neither. Web pages
# that you opened, like x.com/someone/status/1, have the letters of x.com
# too, but they don't hide the site: it's the first row, above them.
#
# Both have the command palette's colours, its font and its rows. The list is
# in the same box as the field, so the two are as wide as each other. A row
# starts with the icon of its file, folder or web page. Its name is lighter
# than a command's, so the letters typed stand out in it. The name shows whole
# when it can: a folder at its right that's too long loses folders from its
# start. The page is grey behind the box while it shows.

const FINDER_BIAS = 16       # score bonus for project directories and anything within the current directory
const FINDER_PREFIX = 4      # score bonus when a match starts at the first letter of the name
const FINDER_TREE_DEPTH = 5  # how many folders deep ⌘O searches inside the current directory
const FINDER_TREE_MOST = 4000

"What the file finder searches: recent places, entries within the current directory, and whether projects are included"
@def mutable struct FinderRecent
  places::Vector{String} = String[]
  tree::Vector{String} = String[]
  tree_task::Union{Nothing,Task} = nothing
  listed_only::Bool = false
  from_finder::Bool = false
end

"The current directory that ⌘O searches and biases towards, or \"\" for a web page, root, or empty window"
finder_dir(e) = begin
  f = e.folder
  (isempty(f) || f == "/" || in_browser(f) || !isdir(f)) && return ""
  unended(f)
end

"True when ⌘O searches project directories too: in a real window, or a test that set HOME"
finder_uses_projects(e) = state_of(e, FinderRecent).from_finder && (e.remember || !isempty(HOME[]))

"Files and folders inside `dir`, breadth-first up to `depth` folders and `most` entries"
scan_folder_tree(dir::AbstractString, hidden::Bool, skip; depth::Int=FINDER_TREE_DEPTH, most::Int=FINDER_TREE_MOST) = begin
  out = String[]
  queue = Tuple{String,Int}[(String(dir), 0)]
  head = 1
  while head <= length(queue) && length(out) < most
    at, d = queue[head]
    head += 1
    names = try Folders.by_name(readdir(at)) catch; continue end
    for name in names
      length(out) >= most && break
      (name == ".DS_Store" || name == ".git") && continue
      !hidden && startswith(name, '.') && continue
      name in Folders.NOT_SEARCHED && continue
      path = joinpath(at, name)
      !hidden && path in skip && continue
      s = try lstat(path) catch; continue end
      if isdir(s)
        endswith(name, ".app") && continue
        push!(out, path)
        d + 1 < depth && push!(queue, (path, d + 1))
      elseif isfile(s) || (islink(s) && (ispath(path) || web_link(path) !== nothing))
        push!(out, path)
      end
    end
  end
  out
end

"Show the sidebar's entries immediately while the recursive search runs."
start_finder_tree!(e, s::FinderRecent) = begin
  dir = finder_dir(e)
  if isempty(dir)
    s.tree, s.tree_task = String[], nothing
    return
  end
  home = home_folder()
  if dir == home || dir == dirname(home)
    s.listed_only = true
    return
  end
  hidden, skip = e.hidden, Folders.ignored()
  if page_async(e)
    t = s.tree_task = Threads.@spawn scan_folder_tree(dir, hidden, skip)
    Threads.@spawn (try wait(t) catch end; wake_page!())
  else
    s.tree = try scan_folder_tree(dir, hidden, skip) catch; e.listed end
  end
end

"The files and folders scanned within the current directory, picking up a finished background scan"
finder_tree(e) = begin
  s = state_of(e, FinderRecent)
  s.listed_only && return e.listed
  t = s.tree_task
  if t !== nothing
    istaskdone(t) || return e.listed
    s.tree = try fetch(t) catch; e.listed end
    s.tree_task = nothing
  end
  s.tree
end

"Open the file finder."
open_finder!(e) = begin
  list_files!(e; wait_inline=false)
  open_picker!(e, :finder, "Find a file, or type a path or a web address")
  s = state_of(e, FinderRecent)
  s.places = recent_places(e)
  s.from_finder = true
  start_finder_tree!(e, s)
  finder_uses_projects(e) && project_list(e)
  nothing
end

"Open the project picker. A search for the projects starts on a second thread."
open_projects!(e) = (project_list(e); open_picker!(e, :projects, "Find a project"))

open_picker!(e, kind, words) = begin
  e.popup = kind
  e.picked = 1
  delete!(e.nodes, :project_list_cache)
  delete!(e.nodes, :finder_matches_cache)
  s = state_of(e, FinderRecent)
  s.from_finder = false
  s.tree = String[]
  s.tree_task = nothing
  s.listed_only = false
  i = input(e)
  i.text = ""
  i.cursor = i.anchor = 0
  # The command palette has the same field, with other words in it and smaller text beside a chip
  i.placeholder, i.font_size, i.font_family = words, 15px, omni_font()
  focus(i)
end

"The projects that the picker lists: the favourites that are there, then the git repositories of the home folder that aren't favourites"
project_list(e) = begin
  now = time()
  home = home_folder()
  hit = get(e.nodes, :project_list_cache, nothing)
  if hit isa Tuple && hit[1] == home && now - hit[2] < 1.5 && Folders.searching() === nothing
    return hit[3]::Vector{String}
  end
  busy = Folders.searching() !== nothing
  favourites = filter(isdir, Folders.favourites())
  list = String[favourites; filter(!in(favourites), Folders.projects(home))]
  # A list made while a search runs lacks what the search will find, so it isn't kept. `projects` can start one.
  !busy && Folders.searching() === nothing && (e.nodes[:project_list_cache] = (home, now, list))
  list
end

"Where the project at `path` is, as its row says: the folder that it's in, with ~ for the home folder"
project_place(path) = (d = dirname(path); tilde(d))

"""
The places that the file finder lists: the places that you opened last, but
the one that shows, then the pages of the folder that aren't among them
"""
finder_list(e) = finder_list(finder_files(e), state_of(e, FinderRecent).places, (e.buf.path, web_address(e.buf.path)))

"""
What the file finder lists of the sidebar's folder: its pages, and its links
to web pages, in the order of their names. See `web_link`.
"""
finder_files(e) = finder_files(e.files, get(e.nodes, :web_links, String[]))
finder_files(files, links) = begin
  isempty(links) && return files
  paths = [files; links]
  paths[sortperm([lowercase(basename(p)) for p in paths])]
end

finder_list(files, places, now) = begin
  isempty(places) && return copy(files)
  recent = filter(p -> !(p in now), places)
  seen = Set(recent)
  sizehint!(recent, length(recent) + length(files))
  for path in files
    path in seen || push!(recent, path)
  end
  recent
end

"""
Where the place that the finder's row for `place` opens is, as the row says it
at its right: a file's folder, with ~ for the home folder. A web page's row
says nothing there, since its name has its site in it. A direct entry of the
current folder that you haven't opened says nothing too.
"""
recent_where(e, place) = begin
  isremote(place) && return ""
  p = unended(place)
  (place in state_of(e, FinderRecent).places || dirname(p) != finder_dir(e)) ? project_place(p) : ""
end

"Open the row for `path`: a page, a folder, a web page or a link to one, or a project in the window"
picker_open!(e, path) = begin
  if e.popup == :projects || isdir(path)
    e.popup = :none
    focus(e)
    open_folder!(e, path)
  elseif web_link(path) !== nothing
    e.popup = :none
    focus(e)
    show_path!(e, path)
  elseif isremote(path)
    e.popup = :none
    focus(e)
    get_page!(e, path)
  else
    open!(e, path)
  end
end

# Keep the inputs, not just the merged list. Otherwise even a cache hit
# compares each file with every recent place before it can return.
struct FinderMatches
  projects::Bool
  now::Tuple{String,String}
  dir::String
  places::Vector{String}
  files::Vector{String}
  links::Vector{String}
  tree::Vector{String}
  proj::Vector{String}
  query::String
  rows::Vector{String}
  scores::Vector{NTuple{4,Int}}
end

"True when `path` is a project directory: a favourite, a known git repository, or a folder with `.git`"
is_project_dir(path, proj_set) =
  !isremote(path) && (path in proj_set || (isdir(path) && ispath(joinpath(path, ".git"))))

"Unique candidates that ⌘O searches when something is typed: recent places, folder files, current directory tree, and projects"
finder_candidates(places, files, tree, proj, now) = begin
  out = String[]
  seen = Set{String}()
  for p in places
    (p in now || p in seen) && continue
    push!(seen, p); push!(out, p)
  end
  for list in (files, tree)
    for p in list
      p in seen && continue
      push!(seen, p); push!(out, p)
    end
  end
  for p in proj
    (p in now || p in seen) && continue
    push!(seen, p); push!(out, p)
  end
  out
end

# Most candidates are absolute local paths. Score the final component in
# place, leaving URLs, roots and trailing separators to the display helper.
candidate_name(path) = !Sys.iswindows() && startswith(path, '/') && !endswith(path, '/') ?
  SubString(path, findlast('/', path) + 1) : recent_name(path)

"Rank `candidates` matching `query`, biasing towards project directories and anything within `dir`"
finder_rank(candidates, query, dir, proj_set, recent_rank, scored) = begin
  empty!(scored)
  prefix = dir * Base.Filesystem.path_separator
  scratch = FuzzyScratch()
  # The picker needs the first position only until it has scored the name.
  positions = Int[]
  for (i, path) in enumerate(candidates)
    name = candidate_name(path)
    m = fuzzy_match(name, query, scratch, positions)
    m === nothing && continue
    base, at = m
    # Every local descendant already gets the project bonus. Only probe other paths for .git.
    inside = !isempty(dir) && (path == dir || startswith(path, prefix))
    biased = inside || is_project_dir(path, proj_set)
    score = base + (first(at) == 1 ? FINDER_PREFIX : 0) + (biased ? FINDER_BIAS : 0)
    rank = get(recent_rank, path, typemax(Int))
    push!(scored, (-score, rank, length(name), i))
  end
  # The candidate index breaks ties in input order, even with an in-place sort.
  sort!(scored, alg=QuickSort)
  String[candidates[x[4]] for x in scored]
end

"The places, or the projects, whose names match what's typed, biased towards project directories and the current directory"
matches(e) = begin
  txt = input(e).text
  projects = e.popup == :projects
  files = projects ? project_list(e) : e.files
  links = projects ? String[] : get(e.nodes, :web_links, String[])::Vector{String}
  places = projects ? String[] : state_of(e, FinderRecent).places
  tree = projects ? String[] : finder_tree(e)
  proj = !projects && finder_uses_projects(e) ? project_list(e) : String[]
  dir = projects ? "" : finder_dir(e)
  now = projects ? ("", "") : (e.buf.path, web_address(e.buf.path))
  hit = get(e.nodes, :finder_matches_cache, nothing)
  same = hit isa FinderMatches && hit.projects == projects && hit.now == now && hit.dir == dir &&
    hit.places == places && hit.files == files && hit.links == links && hit.tree == tree && hit.proj == proj
  same && hit.query == txt && return hit.rows
  q = fuzzy_query(txt)
  narrow = same && startswith(txt, hit.query) && !isempty(fuzzy_query(hit.query))
  scores = same ? hit.scores : NTuple{4,Int}[]
  if isempty(q)
    rows = projects ? copy(files) : finder_list(finder_files(files, links), places, now)
  elseif projects
    candidates = narrow ? hit.rows : files
    rows = finder_rank(candidates, q, "", Set{String}(), Dict{String,Int}(), scores)
  else
    candidates = narrow ? hit.rows : finder_candidates(places, finder_files(files, links), tree, proj, now)
    proj_set = isempty(proj) ? Set{String}() : Set(proj)
    recent_rank = Dict{String,Int}(p => i for (i, p) in enumerate(places))
    rows = finder_rank(candidates, q, dir, proj_set, recent_rank, scores)
  end
  e.nodes[:finder_matches_cache] = FinderMatches(projects, now, dir,
    same ? hit.places : copy(places), same ? hit.files : copy(files), same ? hit.links : copy(links),
    same ? hit.tree : copy(tree), same ? hit.proj : copy(proj), txt, rows, scores)
  rows
end

"""
The parts of `name`, each with true when its letters are ones that `typed`
has. They're the letters that `fuzzy_match` scores.
"""
letter_runs(name::AbstractString, typed::AbstractString) = begin
  isempty(name) && return Tuple{String,Bool}[]
  q = fuzzy_query(typed)
  isempty(q) && return [(String(name), false)]
  m = fuzzy_match(name, q)
  m === nothing ? [(String(name), false)] : match_runs(name, m[2])
end

const FINDER_TOP = 90.0     # how far the finder's bar is from the top of the window
const FINDER_WIDE = 720.0   # how wide its bar is, when the window has room for it. Long names, like a news story's, need room.
const FINDER_MOST = 9       # the most rows that its list shows
const PLACE_SHARE = 0.4     # the most of a row that the folder at its right takes
const FINDER_NAME = "Medium" # the weight of a row's name, lighter than the palette's, so that the letters typed stand out in it

"""
The rows that the list can show: the places, or the projects, that `matches`
finds. A web address that's typed, like x.com, is the first row when only web
pages have its letters, so Return goes to the site and ↓ to a page of it that
you opened. A file or a folder with the letters stays first, as a name like
notes.md can be an address too. So does a file of that name in the page's
folder. With no row at all, the list says that Return opens the address.
"""
finder_rows(e) = begin
  found = matches(e)
  address = finder_address(e)
  (address === nothing || isempty(found) || !all(p -> isremote(p) || in_browser(p), found)) && return found
  path = finder_path(e)
  path !== nothing && ispath(path) && return [path; found]
  [address; filter(!=(address), found)]
end

"The rows that the list shows: as many as fit in the window, up to `FINDER_MOST`"
finder_shown(e) = begin
  # Besides the rows, the box has the field, 4 lines and 6px under the card. The window keeps 24px under the box.
  room = num(window_size(e)[2]) - FINDER_TOP - OMNI_FIELD_H - 4 - 6 - 24
  first(finder_rows(e), clamp(floor(Int, room / OMNI_ROW_ONE), 1, FINDER_MOST))
end

"""
The name and the folder that a row shows in `room` pixels, as `(name, where)`.
The name shows whole when it can: a folder that's too long, or that would take
more than `PLACE_SHARE` of the row, loses folders from its start, and … is in
their place, down to its last folder. The end of a folder's path is what tells
two rows of the same name apart. A name that's still too long loses letters
from its end, and ends with …. The letters of the name that `typed` has are
bold, so they're measured bold.
"""
row_fit(name::AbstractString, where::AbstractString, room::Real, typed::AbstractString="") = begin
  wide(s) = sum((omni_wide(t, 14, hit ? OMNI_MATCH : FINDER_NAME) for (t, hit) in letter_runs(s, typed)), init=0.0)
  named = wide(name)
  # The name and the folder have 10px between them
  fits(w) = isempty(w) ? named <= room : (ww = omni_wide(w, 12); named + 10 + ww <= room && ww <= PLACE_SHARE * room)
  fits(where) && return String(name), String(where)
  # "Not saved" and a folder with no / keep their words
  between = Sys.iswindows() && '\\' in where ? '\\' : '/'
  parts = split(where, between)
  for i in 2:length(parts)
    short = "…$between" * join(parts[i:end], between)
    fits(short) && return String(name), short
  end
  short = length(parts) > 1 ? "…$between" * parts[end] : String(where)
  keep = room - (isempty(short) ? 0.0 : 10 + omni_wide(short, 12))
  named <= keep && return String(name), short
  # With less than half the row left for the name, the row says no folder
  keep < room / 2 && ((short, keep) = ("", room))
  # The most letters of the name that fit with … after them. No space is left before the ….
  letters = collect(name)
  cut(n) = rstrip(String(letters[1:n])) * "…"
  lo, hi = 0, length(letters)
  while lo < hi
    mid = cld(lo + hi, 2)
    wide(cut(mid)) <= keep ? (lo = mid) : (hi = mid - 1)
  end
  cut(lo), short
end

finder_key!(e, K) = begin
  found = finder_shown(e)
  # Esc, Return, ↓ and ↑ do what they do here only by themselves
  stepping = K in (Keys.escape, Keys.enter, Keys.down, Keys.up)
  stepping && !unmodified(e) && return nothing
  if K == Keys.escape
    e.popup = :none
    focus(e)
  elseif K == Keys.enter
    # A page that the list has comes first. Then a path that's typed shows what's there, as a link to it does.
    # Where nothing is, the finder stays, and its list says so.
    path = finder_path(e)
    # Then an address on the web that's typed in the file finder is asked for: see "a page from a web server"
    address = finder_address(e)
    !isempty(found) ? picker_open!(e, found[clamp(e.picked, 1, length(found))]) :
    path !== nothing ? (ispath(path) && (e.popup = :none; focus(e); show_path!(e, path))) :
    address !== nothing ? (e.popup = :none; focus(e); get_page!(e, address)) :
    (e.popup = :none; focus(e))
  elseif K == Keys.down
    e.picked = min(e.picked + 1, max(1, length(found)))
  elseif K == Keys.up
    e.picked = max(e.picked - 1, 1)
  else
    e.picked = 1
  end
  nothing
end

"Where the finder's box is in the window: its left side, its top and its width. It's centred beside the sidebar."
finder_place(e) = begin
  left, room = num.(page_span(e))
  wide = min(FINDER_WIDE, room - OMNI_LEFT - OMNI_RIGHT)
  (x=left + round((room - wide) / 2), y=FINDER_TOP, w=wide)
end

# The text typed starts where the icons of the rows under it do: 6px to the card, its line, and 14px in the row
describe(f::FinderInput) = Row(width(grow=grow), height(grow=grow), padding(0px, px(OMNI_BAR_X), 0px, 21px), name="File field", input(editor(f)))
onkey(f::FinderInput, ::KeyPress{Keys.mouse_left}) = focus(input(editor(f)))
cursor(::FinderInput) = :ibeam

"""
The web address that's typed in the file finder, or nothing when what's typed
isn't one. An address can be the name of a computer, like x.com. Return goes
there only when no page and no file has that name.
"""
finder_address(e) = e.popup == :finder ? Remote.typed(input(e).text) : nothing

"""
The file or the folder that's typed in the file finder as a path, or nothing
when what's typed isn't one. A path starts with /, ~ or file://, as Navigate's
does, and it needn't be there. A name like `data.csv` is the file of that
name in the page's folder, when it's there. See `typed_path`.
"""
finder_path(e) = e.popup == :finder ? typed_path(e, input(e).text, near=false) : nothing

"What the list says when it has no row"
picker_none(e) =
  finder_path(e) !== nothing ?
    (ispath(finder_path(e)) ? "Press Return to open $(tilde(finder_path(e)))" : "There's no file or folder at $(tilde(finder_path(e)))") :
  finder_address(e) !== nothing ? "Press Return to open $(Remote.label(finder_address(e)))" :
  e.popup == :finder ? "No file has that name" :
  Folders.searching() !== nothing && isempty(project_list(e)) ? "Looking for projects…" :
  isempty(strip(input(e).text)) ? "Your home folder has no git repository" : "No project has that name"

finder(e) = begin
  c = omni(e)
  i = input(e)
  i.color, i.placeholder_color, i.font_size, i.font_family = c.ink, c.muted, 15px, omni_font()
  # While the projects or current folder are searched, the window looks again soon for what the search found
  searching = (e.popup == :projects && Folders.searching() !== nothing) ||
              (e.popup == :finder && ((finder_uses_projects(e) && Folders.searching() !== nothing) || state_of(e, FinderRecent).tree_task !== nothing))
  searching && redraw_in!(e, 0.1)
  found = finder_shown(e)
  prev_picks = get!(Vector{Tuple{Symbol,Int,String}}, e.nodes, :finder_picks)
  new_picks = Tuple{Symbol,Int,String}[(:pick, n, p) for (n, p) in enumerate(found)]
  for k in prev_picks
    k in new_picks || delete!(e.nodes, k)
  end
  e.nodes[:finder_picks] = new_picks
  rows = isempty(found) ?
    Row(width(grow=grow), height(px(OMNI_ROW_ONE)), padding(14px, 0px), Box(omni_label(picker_none(e), 14, c.ink, weight=OMNI_NAME))) :
    Column(width(grow=grow), Alignment.Start, [node!(() -> FileRow(path=p, finder=n), e, (:pick, n, p)) for (n, p) in enumerate(found)]...)
  at = finder_place(e)
  # The field is at the top of the box, and the rows are under it on a card with a line round it, 6px inside the box
  omni_at(at.x, at.y, Column(fixed(px(at.w)), Alignment.Start, radius(6px), background(c.drop), border(1px, :solid, c.drop_line),
                             shadow(0, 4, 18, RGBA(0, 0, 0, theme_shown(e) == :night ? 0.5 : 0.14)), name=e.popup == :projects ? "Project picker" : "File finder",
    Box(width(grow=grow), height(px(OMNI_FIELD_H)), node!(FinderInput, e, :finder_input)),
    Box(width(grow=grow), padding(0px, 6px, 6px, 6px),
      Column(width(grow=grow), Alignment.Start, radius(4px), clip=true, background(c.drop), border(1px, :solid, c.drop_line), rows))))
end
