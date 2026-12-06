# The file finder and the project picker

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe focus cursor redraw_in!
@use "../markdown" words
@use "../files/remote" => Remote
@use "../files/remote_page" typed_path
@use "../folders/folders" => Folders
@use Colors: RGBA
@use "../base" exports...
@use "../files/file_view" exports...
@use "../page/page_extras" exports...
@use "./palette" exports...
@use "./showed_before" input
@use "./recent" exports...

export FINDER_HEAD, FINDER_MOST, FINDER_PAD, FINDER_ROW, FINDER_TOP, FINDER_WIDE, FinderRecent, finder, finder_address, last_folder,
       finder_heads, finder_list, finder_path, finder_place, finder_recent, finder_shown, letter_runs, matches, open_picker!,
       picker_none, picker_open!, place_fit, project_list, project_place, recent_where

# --- the file finder and the project picker ------------------------------------------------
#
# ⌘O opens the file finder: a bar near the top of the window, with a list
# under it of the places that you opened last, the newest first, and then
# the folder's pages: see "the places that you opened last" in recent.jl. A
# place is a file, a folder or a web page. The page that shows isn't listed
# among them, so Return goes back to the place before it. A place's row says
# at its right where the place is. ⌘P opens the project picker, which looks the
# same and lists projects: the folders that you made favourites, in your
# order, then the git repositories in your home folder, the one that git last
# wrote in first. See "the projects" in folders.jl. Type some letters of a
# name, in order, and the list keeps the rows that have them. ↑ and ↓ choose a
# row, Return opens it and Esc closes the list. A project opens in the window,
# as a click on a folder in the top bar's path opens it. `e.popup` is
# `:finder` or `:projects` while one shows.
#
# The file finder also takes a web address, like example.com/notes.md, and a
# path of the Mac, like ~/notes.md, /Users/sam/site/index.html or a file://
# address, as Navigate (⌘L) does. Return shows what's there. A name like
# x.com is a file first: a page that the list has, then any file of that name
# in the page's folder, and the site only when there's neither.
#
# Both have the command palette's colours and its font. The list is in the
# same box as the field, under a thin line, so the two are as wide as each
# other. A row is shorter than a row of the palette, so that more of them
# show. It starts with the icon of its file or folder, and says the name of
# its folder at its right. Only the chosen row says the whole path of its
# folder, so the list has little to read. The file finder's list has a heading
# over the places that you opened, and another over the folder's other pages.
# The page is grey behind the box while it shows, and the box has a dark line
# round it.

"The places that the file finder lists first, as they were when it opened"
@def mutable struct FinderRecent
  places::Vector{String} = String[]
end

"Open the file finder"
open_finder!(e) = begin
  list_files!(e)
  state_of(e, FinderRecent).places = recent_places(e)
  open_picker!(e, :finder, "Find a file, or type a path or a web address")
end

"Open the project picker. A search for the projects starts on a second thread."
open_projects!(e) = (project_list(e); open_picker!(e, :projects, "Find a project"))

open_picker!(e, kind, words) = begin
  e.popup = kind
  e.picked = 1
  delete!(e.nodes, :project_list_cache)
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
  favourites = filter(isdir, Folders.favourites())
  list = String[favourites; filter(!in(favourites), Folders.projects(home))]
  e.nodes[:project_list_cache] = (home, now, list)
  list
end

"Where the project at `path` is, as its row says: the folder that it's in, with ~ for the home folder"
project_place(path) = (d = dirname(path); inside_path(d, homedir()) ? "~" * d[ncodeunits(homedir())+1:end] : d)

"""
The places that the file finder lists: the places that you opened last, but
the one that shows, then the pages of the folder that aren't among them
"""
finder_list(e) = (recent = finder_recent(e); [recent; filter(!in(recent), e.files)])

"The places that you opened last, as the file finder lists them: all but the one that shows"
finder_recent(e) = begin
  now = (e.buf.path, web_address(e.buf.path))
  filter(p -> !(p in now), state_of(e, FinderRecent).places)
end

"""
The rows of `found`, the file finder's list, that have a heading over them,
each with its heading: "Recent" over the first place that you opened, and the
folder's name over the first of its other pages. The project picker has none.
"""
finder_heads(e, found) = begin
  heads = Dict{Int,String}()
  e.popup == :finder || return heads
  recent = finder_recent(e)
  folder = basename(rstrip(e.folder, '/'))
  for (n, place) in enumerate(found)
    opened = place in recent
    (n == 1 || opened != (found[n-1] in recent)) && (heads[n] = opened ? "Recent" : isempty(folder) ? "In this folder" : "In $folder")
  end
  heads
end

"""
Where the place that the finder's row for `place` opens is, as the row says it
at its right: a file's folder, with ~ for the home folder. A web page's row
says nothing there, since its name has its site in it. A page of the folder
that you haven't opened says nothing too.
"""
recent_where(e, place) =
  isremote(place) || !(place in state_of(e, FinderRecent).places) ? "" : project_place(rstrip(place, '/'))

"Open the row for `path`: a page, a folder or a web page, or a project in the window"
picker_open!(e, path) =
  if e.popup == :projects || isdir(path)
    e.popup = :none
    focus(e)
    open_folder!(e, path)
  elseif isremote(path)
    e.popup = :none
    focus(e)
    get_page!(e, path)
  else
    open!(e, path)
  end

"The places, or the projects, whose names have the letters typed, in order"
matches(e) = begin
  q = lowercase(input(e).text)
  filter(e.popup == :projects ? project_list(e) : finder_list(e)) do path
    name = lowercase(recent_name(path))
    at = firstindex(name)
    all(q) do c
      found = findnext(c, name, at)
      found === nothing ? false : (at = nextind(name, found); true)
    end
  end
end

"""
The parts of `name`, each with true when its letters are ones that `typed`
has. They're the letters that `matches` finds: the first of each, in order.
"""
letter_runs(name::AbstractString, typed::AbstractString) = begin
  want = collect(lowercase(typed))
  runs = Tuple{String,Bool}[]
  j = 1
  for c in name
    hit = j <= length(want) && lowercase(c) == want[j]
    hit && (j += 1)
    !isempty(runs) && last(runs)[2] == hit ? (runs[end] = (last(runs)[1] * c, hit)) : push!(runs, (string(c), hit))
  end
  runs
end

const FINDER_TOP = 90.0     # how far the finder's bar is from the top of the window
const FINDER_WIDE = 600.0   # how wide its bar is, when the window has room for it
const FINDER_MOST = 10      # the most rows that its list shows
const FINDER_ROW = 32.0     # how tall a row of its list is
const FINDER_HEAD = 26.0    # how tall a heading over some of its rows is
const FINDER_PAD = 6.0      # the room between the box and its rows

"The name of the last folder of `place`, the folder that a row says. The home folder is Home."
last_folder(place::AbstractString) = place == "~" ? "Home" : (name = basename(rstrip(place, '/')); isempty(name) ? String(place) : String(name))

"The rows that the list shows: as many as fit in the window, up to `FINDER_MOST`"
finder_shown(e) = begin
  # Besides the rows, the box has the field, 3 lines, the room round the rows, and in the file finder
  # two headings at most. The window keeps 24px under the box.
  heads = e.popup == :finder ? 2FINDER_HEAD : 0.0
  room = num(window_size(e)[2]) - FINDER_TOP - OMNI_FIELD_H - 3 - 2FINDER_PAD - heads - 24
  first(matches(e), clamp(floor(Int, room / FINDER_ROW), 1, FINDER_MOST))
end

"""
`place`, the folder that a row says, when the row has `room` pixels for it. A
folder that's too long loses folders from its start, and … is in their place.
It's nothing when not even its last folder fits.
"""
place_fit(place::AbstractString, room::Real) = begin
  omni_wide(place, 12) <= room && return String(place)
  parts = split(place, '/')
  for i in 2:length(parts)
    short = "…/" * join(parts[i:end], '/')
    omni_wide(short, 12) <= room && return short
  end
  ""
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

# The text typed starts where the icons of the rows under it do: the room round the rows, and 10px in the row
describe(f::FinderInput) = Row(width(grow=grow), height(grow=grow), padding(0px, px(OMNI_BAR_X), 0px, px(FINDER_PAD + 10)), name="File field", input(editor(f)))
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
  # While the projects are searched for, the window looks again soon for what the search found
  e.popup == :projects && Folders.searching() !== nothing && redraw_in!(e, 0.1)
  found = finder_shown(e)
  keep_picks = Set((:pick, n, p) for (n, p) in enumerate(found))
  for k in collect(keys(e.nodes))
    k isa Tuple && length(k) == 3 && k[1] === :pick && !(k in keep_picks) && delete!(e.nodes, k)
  end
  heads = finder_heads(e, found)
  list = Any[]
  for (n, p) in enumerate(found)
    # A heading's words are at its bottom, near the rows that they name
    haskey(heads, n) && push!(list, Row(width(grow=grow), height(px(FINDER_HEAD)), padding(10px, 0px), Alignment.End, name="Group",
                                        Box(padding(0px, 0px, 5px, 0px), omni_label(heads[n], 11, c.muted, weight=OMNI_NAME)), Box(width(grow=grow))))
    push!(list, node!(() -> FileRow(path=p, finder=n), e, (:pick, n, p)))
  end
  rows = isempty(found) ?
    Row(width(grow=grow), height(px(FINDER_ROW)), padding(10px, 0px), clip=true, Box(omni_label(picker_none(e), 13.5, c.ink, weight="Medium")), Box(width(grow=grow))) :
    Column(width(grow=grow), Alignment.Start, list...)
  at = finder_place(e)
  # The line round the box is the dark line of the palette's lists, so the box stands out from the grey page
  line = c.drop_line
  # The field is at the top of the box. A thin line is under it, and then the rows, with room round them.
  # A heading has room over its words, so the list that starts with one needs less room at its top.
  omni_at(at.x, at.y, Column(fixed(px(at.w)), Alignment.Start, radius(10px), background(c.drop), border(1px, :solid, line),
                             shadow(0, 8, 28, RGBA(0, 0, 0, theme_shown(e) == :night ? 0.5 : 0.16)), name=e.popup == :projects ? "Project picker" : "File finder",
    Box(width(grow=grow), height(px(OMNI_FIELD_H)), node!(FinderInput, e, :finder_input)),
    Box(width(grow=grow), height(1px), background(c.rule)),
    Box(width(grow=grow), padding(px(haskey(heads, 1) ? 2 : FINDER_PAD), px(FINDER_PAD), px(FINDER_PAD), px(FINDER_PAD)), rows)))
end
