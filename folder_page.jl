# The parts that the page of a folder is made of: its title, its rows, its
# notes and its buttons, the icon of each kind of file, and the menu of a file.
# main.jl's pages of folders use them, and so can the page of a kind of folder
# in a file of its own. host.jl names what they ask of the window.
#
#     page_row!(e, (:downloads, path), path, "plan.pdf", "file-earmark-pdf", "2 Nov")
#     page_note(e, :downloads, "Nothing has been downloaded yet.")

@use "github.com/jkroso/Prospects.jl" @def mixin!
@use "github.com/jkroso/MiniFB.jl"...
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI Theme describe window_of handled show_menu! ishovered cursor viewport MouseScroll image_aspect Icon click_starts! click_ends!
@use "github.com/jkroso/UI.jl/Interface/objc" cls msg nsstring jstring with_pool
@use Colors: @colorant_str, RGBA
@use "./files/eml" => Eml
@use "./folders/folders" => Folders
@use "./folders/git" => Git
@use "./markdown" front_matter
@use "./look" exports...
@use "./shared" open! SyncDict STARTUP_LOADING
@use "./host" exports...
@use "./files/pictures" picture
@use "github.com/jkroso/URI.jl/FS" => FS FSObject
@use "./files/remote" => Remote
@use "./files/database" DATABASES
@use "./trace/profile" TRACES
@use "./trace/logs" LOGS

export own!, node!, with_children!, MARKDOWN, window_size, PICTURES, MODELS, SOLIDS, DATABASES, TRACES, LOGS, TERMINALS, CHATS, CUTS, ARTS, SOUNDS, VIDEOS, ZIPS,
       TABLES, MAC_PICTURES, DOCUMENTS, FONTS, CODE, file_icon, SERIES_LIGHT, SERIES_DARK,
       series_colours, trouble, held_keys, only_held, unmodified, HELD, PRIMARY, platform_keys, commas, file_menu, several_menu, FOR_ONE, menu_ticks,
       ignore_item, changed_in_git, menu_theme, drawn_menu!, workspace, url_path, opener, outside_app, app_name, PAGE_TITLES,
       first_answer, email_title, page_title, DESIGNS, PageRow, PAGE_ROW_H, page_row!, page_heading,
       page_note, PageButton, page_button!, git_colour, favourite_item, ishidden, left_out,
       on_screen, behind_of, whole_picture, MEDIA_CACHE, media_dir, tilde, title, held, not_pictures,
       picture_key, SETTINGS_FILE, settings_file, BROWSER_FOLDER, browser_folder, path_of, HOME,
       home_folder, go_home!, KEY_KEEPER, PAGE_GETTER, TRUE_PATHS, truepath, PASSING, show_beside!

"A node that belongs to `e` and is kept for as long as `e` is"
own!(e, node) = (node.parent === nothing && setfield!(node, :parent, e); node)

node!(make, e, key) = get!(() -> own!(e, make()), e.nodes, key)

"Add each child in `items` to `parent` via `mixin!` without splatting a variable-length collection into a container constructor"
with_children!(parent, items::AbstractVector) = (for item in items; mixin!(parent, item); end; parent)
with_children!(parent, @nospecialize(items::Tuple)) = (for item in items; mixin!(parent, item); end; parent)

# A book review, as a blog's site tool reads it, is Markdown with a header that says the book's title
const MARKDOWN = (".md", ".markdown", ".mdx", ".review")

window_size(e) = something(viewport(e), e.size)

const PICTURES = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp")

const MODELS = (".stl", ".3mf", ".glb", ".gltf")   # the files of 3D models that the viewer reads

# The files of solid shapes that CAD programs send each other, STEP and IGES. SolidCraft reads one into a model for the viewer: see files/solids.jl.
const SOLIDS = (".step", ".stp", ".igs", ".iges")

const TERMINALS = (".vt",)   # the files that keep what a terminal shows: see "a terminal's file"

const CHATS = (".chat",)     # the files that keep a session of an agent: see "a session's file"

const CUTS = (".cut",)       # the files that keep a non-destructive video edit timeline

const ARTS = (".art",)       # the files that keep a non-destructive layered image composition

# The sound and the video files that macOS plays
const SOUNDS = (".mp3", ".m4a", ".wav", ".aif", ".aiff", ".aac", ".flac", ".caf")

const VIDEOS = (".mp4", ".mov", ".m4v")

const ZIPS = (".zip", ".jar")

const TABLES = (".csv", ".tsv")

# The pictures that macOS reads and Skia doesn't
const MAC_PICTURES = (".heic", ".heif", ".tif", ".tiff", ".svg", ".ico", ".icns", ".psd")

# The files whose first page the Finder can show
const DOCUMENTS = (".rtf", ".rtfd", ".doc", ".docx", ".pages", ".key", ".numbers", ".xls", ".xlsx", ".ppt", ".pptx", ".odt", ".epub")

const FONTS = (".ttf", ".otf", ".ttc", ".woff", ".woff2")

const CODE = (".jl", ".js", ".mjs", ".cjs", ".ts", ".tsx", ".jsx", ".py", ".rb", ".rs", ".go", ".c", ".h", ".cc", ".cpp", ".hpp", ".swift",
              ".kt", ".java", ".sh", ".zsh", ".css", ".less", ".scss", ".mk", ".html", ".json", ".jsonl", ".toml", ".yml", ".yaml", ".xml", ".sql", ".lua")

"The icon for the file at `path`. It says what kind of file it is, from the end of the file's name."
file_icon(path) = begin
  ext = lowercase(splitext(path)[2])
  ext in MARKDOWN || ext == ".txt" ? "file-earmark-text" :
  ext in PICTURES || ext in MAC_PICTURES ? "file-earmark-image" :
  ext in SOUNDS ? "file-earmark-music" :
  ext in VIDEOS ? "file-earmark-play" :
  ext in MODELS || ext in SOLIDS || ext in DESIGNS ? "box" :
  ext in DATABASES ? "database" :
  ext in TRACES ? "activity" :
  ext in LOGS ? "list-ul" :
  ext in TERMINALS ? "terminal" :
  ext in CHATS ? "chat-text" :
  ext in CUTS ? "film" :
  ext in ARTS ? "image" :
  ext == ".pdf" ? "file-earmark-pdf" :
  ext in ZIPS ? "file-earmark-zip" :
  ext in TABLES ? "file-earmark-spreadsheet" :
  ext in FONTS ? "file-earmark-font" :
  ext in DOCUMENTS ? "file-earmark-richtext" :
  ext in CODE ? "file-earmark-code" : "file-earmark"
end

# The colours of the columns of numbers, in the order that a chart uses them. Each one can be told from
# the one before it by a reader who doesn't see every colour. The first eight are for a light page.
const SERIES_LIGHT = [colorant"#2a78d6", colorant"#eb6834", colorant"#1baf7a", colorant"#eda100",
                      colorant"#e87ba4", colorant"#008300", colorant"#6250d6", colorant"#e34948"]

const SERIES_DARK = [colorant"#3987e5", colorant"#d95926", colorant"#199e70", colorant"#c98500",
                     colorant"#d55181", colorant"#0ca30c", colorant"#9085e9", colorant"#e66767"]

series_colours() = dark_page() ? SERIES_DARK : SERIES_LIGHT

"What went wrong, as a block shows it"
trouble(err) = sprint(showerror, err isa LoadError ? err.error : err)

"The keys of ⌃, ⌘, ⌥ and ⇧ that are down in the window `w`"
held_keys(w::Window) = w.keys & HELD

"The primary command modifier on this OS: Cmd on macOS, Ctrl elsewhere"
const PRIMARY = Sys.isapple() ? Keys.cmd : Keys.ctrl

"Map macOS modifier expectations (`Keys.cmd`) to the platform's primary modifier (`Keys.ctrl` on Windows/Linux)"
platform_keys(keys::Keys) =
  Sys.isapple() || !(Keys.cmd in keys) ? keys : setdiff(keys, Keys.cmd) | PRIMARY

"""
True when the keys of ⌃, ⌘, ⌥ and ⇧ that are down are `keys` and no others,
like `Keys.cmd` for ⌘ alone (or Ctrl on Windows/Linux). It takes a window, the event of a key, a click or
the wheel, or a part of a window. Each key and click that does something else
with ⌃, ⌘, ⌥ or ⇧ held asks this, so each does it only with the keys that it's
for. A key that holds all four, like a hyper key, does none of those things.
"""
only_held(w::Window, keys::Keys) = held_keys(w) == platform_keys(keys)

only_held(@nospecialize(ev::Union{KeyPress,KeyRelease,MouseScroll,Typed}), keys::Keys) = only_held(ev.window, keys)

only_held(@nospecialize(node), keys::Keys) = (w = window_of(node); w === nothing ? keys == Keys(0) : only_held(w, keys))

"True when no key of ⌃, ⌘, ⌥ and ⇧ is down: in a window, with a key's event, or in the window of a part"
unmodified(@nospecialize(x)) = only_held(x, Keys(0))

const HELD = Keys.ctrl | Keys.cmd | Keys.opt | Keys.shft

commas(n::Int) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ",")

"""
The items of the menu of the file or the folder at `path`, as `system_menu`
takes them. "-" is a line between two groups. A file has an item that opens it
in the app that the Mac uses for it, unless that's Ladder. A folder has Theme,
a menu of the colours that it can have of its own: see `theme_item`.
"""
file_menu(path) = begin
  isdir(path) && return Any["New Page", "New Folder", "New Terminal", "New Agent Session", "-", "Open in New Window", favourite_item(path), theme_item(path), "-", "Rename", "Duplicate", "-",
                            "Copy Path", "Show in Finder", "-", ignore_item(path), "Move to Trash"]
  app = outside_app(path)
  outside = isempty(app) ? String[] : ["Open in $(app_name(app))"]
  undo = changed_in_git(path) ? ["Undo Changes"] : String[]
  ["Open in New Window", outside..., "-", "Rename", "Duplicate", "-", "Copy Path", "Show in Finder", "-", undo..., ignore_item(path), "Move to Trash"]
end

"""
True when git keeps the file at `path` and it changed since the last commit,
as git last said. Its menu then has Undo Changes, which puts it back as the
last commit has it.
"""
changed_in_git(path) = begin
  isfile(path) || return false
  root = Git.top(path)
  isempty(root) && return false
  s = Git.state(root)
  s.known && Git.mark(s, relpath(path, root)) == :changed
end

"The items of the menu of a file or a folder that are for it alone, which the menu of several leaves out"
const FOR_ONE = ("Rename", "New Page", "New Folder", "New Terminal", "New Agent Session")

"""
The items of the menu of the files and folders at `paths`, when several are
chosen: each item of their own menus that every one of them has, apart from
the ones that are for one alone, like Rename, and a menu in the menu, like
Theme. Each item does its work to every one of them: see `several_act!`. "-"
is a line between two groups.
"""
several_menu(paths) = begin
  menus = file_menu.(paths)
  kept = filter(i -> i == "-" || (!(i isa Pair) && i ∉ FOR_ONE && all(m -> i in m, menus)), first(menus))
  # No line at either end, and no two lines together
  items = String[]
  for i in kept
    i == "-" && (isempty(items) || last(items) == "-") && continue
    push!(items, i)
  end
  !isempty(items) && last(items) == "-" && pop!(items)
  items
end

"The ticks of the menu `items` of the folder at `path`, as `system_menu` takes them: the theme that the folder has of its own, in Theme"
menu_ticks(items, path) = Any[(i, theme_ticked(path)) for i in eachindex(items) if items[i] isa Pair && first(items[i]) == "Theme"]

"The item of a file's menu that leaves the file or the folder at `path` out of Ladder's lists, or shows it again"
ignore_item(path) = Folders.isignored(path) ? "Stop Ignoring" : "Ignore"

# A menu's text is 13/12 of its theme's size. This size makes it 13px, the size of a file's name in the sidebar.
"The colours and the text size of a menu that floats over the window"
menu_theme() = Theme(size=12px, surface=colours.float, text=colours.ink, dim=colours.dim, line=colours.line,
                     hover=colours.hover, select=colours.active, family=SANS)

"""
Show `items` as a menu that Ladder draws, for a window that macOS has no menu
for. They're the items that `system_menu` takes. An item that opens a menu
shows that menu in this one's place.
"""
drawn_menu!(w, @nospecialize(items), @nospecialize(act); @nospecialize(off=()), @nospecialize(ticked=()), @nospecialize(path=()), at=(w.mouse[1], w.mouse[2])) = begin
  items_v = items isa Vector{Any} ? items : Any[x for x in items]
  off_v = Any[x for x in off]
  ticked_v = Any[x for x in ticked]
  path_v = Int[x for x in path]
  drawn_menu_impl!(w, items_v, act, off_v, ticked_v, path_v, (convert(px, at[1]), convert(px, at[2])))
end

drawn_menu_impl!(w::Window, items::Vector{Any}, @nospecialize(act), off::Vector{Any}, ticked::Vector{Any}, path::Vector{Int}, at::Tuple{px,px}) = begin
  has_path(list, i) = begin
    isempty(path) && i in list && return true
    for x in list
      if x isa Tuple && length(x) == length(path) + 1 && x[end] == i
        same = true
        for j in eachindex(path)
          x[j] == path[j] || (same = false; break)
        end
        same && return true
      end
    end
    false
  end
  shown = Tuple{Int,Any}[]
  names = String[]
  for (i, entry) in enumerate(items)
    (entry == "-" || has_path(off, i)) && continue
    push!(shown, (i, entry))
    push!(names, entry isa Pair ? first(entry) * "  ›" : has_path(ticked, i) ? "✓ " * string(entry) : string(entry))
  end
  show_menu!(w, names, at[1], at[2], 170px, theme=menu_theme(), item_height=28px, lift=3.0, onselect=k -> begin
    k in eachindex(shown) || return
    i, entry = shown[k]
    if entry isa Pair
      sub = last(entry)
      sub_v = sub isa Vector{Any} ? sub : Any[x for x in sub]
      drawn_menu_impl!(w, sub_v, act, off, ticked, [path; i], at)
    else
      isempty(path) ? act(i) : act(path..., i)
    end
  end)
end

workspace() = msg(cls("NSWorkspace"), "sharedWorkspace")

"The file path of an NSURL, or an empty string for none"
url_path(url::Ptr{Cvoid}) = url == C_NULL ? "" : jstring(msg(url, "path"))

"""
The app that opens the file at `path` when you double-click the file in the
Finder: where that app is, or an empty string when macOS has no app for the file.
"""
opener(path) = begin
  (Sys.isapple() && isfile(path)) || return ""
  # The top bar asks in each frame, and macOS looks through its list of apps each time
  got = get(OPENERS, path, nothing)
  got !== nothing && time() - got[2] < 5 && return got[1]
  app = with_pool(() -> url_path(msg(workspace(), "URLForApplicationToOpenURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(path)))))
  OPENERS[path] = (app, time())
  app
end

"""
The app that opens the file at `path` for a button or a menu item that opens
it outside Ladder: where that app is, or an empty string when macOS has no app
for the file, or when the app is Ladder, which shows the file already.
"""
outside_app(path) = (app = opener(path); app_name(app) == "Ladder" ? "" : app)

"The app that `opener` last found for each file, and when it asked macOS"
const OPENERS = Dict{String,Tuple{String,Float64}}()

"The name of the app at `path`, like Ladder for /Applications/Ladder.app"
app_name(path) = splitext(basename(path))[1]

"What the top bar calls the page that shows: `f(e)` gives the words, or nothing to leave the file's name"
const PAGE_TITLES = SyncDict{Symbol,Any}()

"What the first function of `table` that has an answer gives for `args`, or nothing when none has one"
first_answer(table, args...) = begin
  STARTUP_LOADING[] && return nothing
  for f in values(table)
    found = Base.invokelatest(f, args...)
    found === nothing || return found
  end
  nothing
end

"What the top bar calls an email file: its subject. It's nothing for any other page."
email_title(e) = begin
  b = e.buf
  (b.view == :markdown && Eml.isemail(b.path) && front_matter(b.lines) > 0) || return nothing
  said, _ = Eml.fields(b.lines)
  haskey(said, "subject") || return nothing
  isempty(said["subject"]) ? "No subject" : said["subject"]
end

"What the top bar calls the page that shows, when that isn't its file's name: what code from the startup page calls it, or an email's subject"
page_title(e) = something(first_answer(PAGE_TITLES, e), email_title(e), Some(nothing))

const DESIGNS = (".sc", ".solidcraft")

"""
A line of a folder's own page that a click acts on, like the name of a file
that has changes. It's darker while the mouse is over it. The view that it
belongs to gives it what it shows and does, in each frame.
"""
@def mutable struct PageRow <: SemanticUI
  act::Any = nothing   # what a click does, a function of the window, or nothing for a line that only shows
  parts::Any = ()      # what the line shows, from the left
end

const PAGE_ROW_H = 28px

describe(r::PageRow) =
  Row(width(grow=grow), height(PAGE_ROW_H), padding(8px, 0px), radius(6px), child_gap=8px, clip=true, name="Line",
      background(r.act !== nothing && ishovered(r) ? colours.hover : clear), r.parts...)

cursor(r::PageRow) = r.act === nothing ? :arrow : :hand

onkey(r::PageRow, ev::KeyPress{Keys.mouse_left}) = r.act === nothing ? nothing : (click_starts!(r, ev); handled)
onkey(r::PageRow, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> r.act === nothing || r.act(ev.window), r, ev)

"The line of the view `v` that's kept under `key`, with what a click on it does and what it shows now"
page_row!(v, key, act, parts...) = begin
  length(v.rows) > 4000 && empty!(v.rows)
  r = get!(() -> own!(v, PageRow()), v.rows, key)
  r.act, r.parts = act, parts
  r
end

"The words over a part of a folder's own page"
page_heading(s) = Box(width(grow=grow), height(30px), padding(8px, 0px), Alignment.Start,
                      Row(height(grow=grow), Box(label(s, 12px, color=colours.dim, weight="Semibold"))))

"A line of a folder's own page that only says something, like that a list is empty"
page_note(s) = Box(width(grow=grow), height(PAGE_ROW_H), padding(8px, 0px), Alignment.Start,
                   Row(height(grow=grow), Box(label(s, 13px, color=colours.faint))))

"""
A button of a folder's own page, like the one that unpacks a zip file. The
view that it belongs to gives it what it shows and does, in each frame.
"""
@def mutable struct PageButton <: SemanticUI
  act::Any = nothing   # what a click does, a function of the window
  icon::String = ""
  words::String = ""
  off::Bool = false    # it does nothing now, and shows that
  bare::Bool = false   # it has no background until the mouse is over it, like git's Pull and Push
end

describe(b::PageButton) =
  Box(height(28px), padding(11px, 0px), radius(6px), name="Button",
      background(b.off ? clear : ishovered(b) ? (b.bare ? colours.hover : colours.active) : b.bare ? clear : colours.hover),
    Row(child_gap=6px,
      (isempty(b.icon) ? () : (Icon(b.icon, size=13px, color=b.off ? colours.faint : colours.dim),))...,
      Box(label(b.words, 12px, color=b.off ? colours.faint : colours.ink, weight="Medium"))))

cursor(b::PageButton) = b.off ? :arrow : :hand

# A click acts when the mouse button comes up over the button: see UI.jl's `click_starts!`
onkey(b::PageButton, ev::KeyPress{Keys.mouse_left}) = (b.off || b.act === nothing || click_starts!(b, ev); handled)
onkey(b::PageButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> b.off || b.act === nothing || b.act(ev.window), b, ev)

"The button of the view `v` that's kept under `key`, with what a click on it does and what it shows now"
page_button!(v, key, act; icon="", words="", off=false) = begin
  b = get!(() -> own!(v, PageButton()), v.buttons, key)
  b.act, b.icon, b.words, b.off = act, icon, words, off
  b
end

"""
The name of a folder at the top of its own page, with an icon before it and a
line of words under it, like what it holds. The path to the folder is in the
top bar, so it isn't under the name. With no words, there's no line.
"""
page_title(icon, name, about) =
  Column(width(grow=grow), Alignment.Start, padding(8px, 0px, 14px, 8px), child_gap=13px,   # the name's box ends at its baseline, so its p, g and y use about 5px of this
    Row(child_gap=10px, Icon(icon, size=22px, color=colours.dim), Box(label(name, 24px, weight="Bold"))),
    (isempty(about) ? () : (Box(label(about, 13px, color=colours.dim)),))...)

"The colour of a change: green for a file that's new, red for one that's gone or in two forms, and the colour of a number for any other"
git_colour(kind) = kind in (:new, :added) ? colours.string : kind in (:deleted, :clash) ? series_colours()[8] : colours.number

"The item of a folder's menu that makes it a favourite, or takes it off the favourites"
favourite_item(path) = Folders.isfavourite(path) ? "Remove from Favourites" : "Add to Favourites"

# --- the files that a page of a folder lists -----------------------------------------

"True when the file or folder at `path` is a hidden one: its name starts with a dot"
ishidden(path) = startswith(basename(path), '.')

"""
True when Ladder's lists leave out the file or the folder at `path`, unless
they show the hidden files: its name starts with a dot, or you chose to ignore
it. `ignored` is what you ignore, for a caller that asks of many paths.
"""
left_out(path, ignored=Folders.ignored()) = ishidden(path) || Folders.isignored(path, ignored)

"The editor of the window that `ui`, what another window shows, is a page behind of, or nothing: see `Behind` in editor_type.jl"
behind_of(ui) = nothing

"""
True in a window that's on the screen, and on a page behind one, which an
agent works on while the window shows another tab. A window that a test makes
isn't on the screen.
"""
on_screen(node) = begin
  w = window_of(node)
  w === nothing && return false
  isempty(w.glfw) || return true
  of = behind_of(w.ui)
  of !== nothing && on_screen(of)
end

"True when `file` holds a picture that Ladder can draw"
whole_picture(file) = try image_aspect(file) > 0 catch; false end

const MEDIA_CACHE = Ref("")   # the folder a test keeps the copies in, in place of the one in the Mac's caches

"The folder that keeps the copies of the videos and the sounds from the web"
media_dir() = isempty(MEDIA_CACHE[]) ? joinpath(homedir(), "Library", "Caches", "Ladder", "media") : MEDIA_CACHE[]

"`path` with ~ for the home folder, as the sidebar writes it"
tilde(path::AbstractString) = (home = homedir(); path == home ? "~" : startswith(path, home * "/") ? "~" * path[length(home)+1:end] : String(path))

"The name of the file at `path` without its ending"
title(path) = splitext(basename(path))[1]

# --- the folders and the files of Ladder and of a test ----------------------------------

held(node, key) = (w = window_of(node); w !== nothing && key in w.keys)

# The files that turned out not to be pictures, and when each last changed, so that each is tried once
const not_pictures = Dict{String,Float64}()

"The key, for an Image, of the picture in the file at `path`, or nothing if the file isn't a picture"
picture_key(path) = begin
  isfile(path) || return nothing
  get(not_pictures, path, -1.0) == mtime(path) && return nothing
  key = lowercase(splitext(path)[2]) in PICTURES ? path : picture(path)
  ok = key !== nothing && try image_aspect(key) > 0 catch; false end
  ok ? key : (length(not_pictures) > 1024 && empty!(not_pictures); not_pictures[path] = mtime(path); nothing)
end

"The file of Ladder's settings that a test gives, so that it doesn't change yours, or \"\" for the usual one"
const SETTINGS_FILE = Ref("")

settings_file() = isempty(SETTINGS_FILE[]) ? joinpath(homedir(), "Library", "Application Support", "Ladder", "settings") : SETTINGS_FILE[]

"The browser folder of a test, or \"\" for ~/web"
const BROWSER_FOLDER = Ref("")

"The folder that keeps each page and file that Ladder gets from the web, at its place on its site"
browser_folder() = isempty(BROWSER_FOLDER[]) ? joinpath(home_folder(), "web") : BROWSER_FOLDER[]

"The path of the file or the folder `o` as text, with no / at its end"
path_of(@nospecialize(o::FSObject)) = begin
  path = string(o.path)
  Sys.iswindows() && (path = replace(path, '/' => '\\'))
  length(path) > 1 && !(Sys.iswindows() && length(path) == 3 && path[2] == ':') ? String(rstrip(path, ('/', '\\'))) : path
end

"The home folder that ⌘⇧H opens: the Mac's, unless a test names one of its own"
const HOME = Ref("")
const HOMEDIR_CACHE = Ref("")

home_folder() = begin
  h = HOME[]
  isempty(h) || return h
  c = HOMEDIR_CACHE[]
  if isempty(c)
    c = homedir()
    HOMEDIR_CACHE[] = c
  end
  c
end

__init__() = (HOMEDIR_CACHE[] = "")

"Open the home folder in the page. The sidebar lists the home folder, and a sidebar that's hidden stays hidden."
go_home!(e) = open_folder!(e, home_folder())

"What keeps a key in the Keychain. A test puts its own function here, so that it leaves the Keychain alone."
const KEY_KEEPER = Ref{Function}(keep_key)

"What gets a page from a web server: `Remote.curl`. A test puts its own function here, so that it uses no network."
const PAGE_GETTER = Ref{Function}(Remote.curl)

# An agent names its page by the path that has no links in it. Each file's path of that kind is found once.
const TRUE_PATHS = Dict{String,String}()

truepath(path) = (length(TRUE_PATHS) > 2048 && empty!(TRUE_PATHS); get!(() -> ispath(path) ? realpath(path) : abspath(path), TRUE_PATHS, path))

# The folders that macOS keeps temporary files in, and empties by itself
const PASSING = ("/private/var/folders/", "/var/folders/", "/private/tmp/", "/tmp/")

"Show the folder or the file at `path` in the page, like the page of a repository. The sidebar goes on with the folder that it lists."
show_beside!(e, path) = begin
  folder = e.folder
  open!(e, path)
  !isempty(folder) && e.folder != folder && go_folder!(e, folder)
  e
end
