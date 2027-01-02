# The app's windows: the editor of each, the file or the folder that it opens, closing a file, what the whole window shows, and more windows

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "github.com/jkroso/UI.jl" inputs epoch track_world padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe draw add_child! window_of focus with_theme scene redraw_in! set_dark! colour_titlebar! TextInput popups paint_key
@use "github.com/jkroso/UI.jl/Interface/media" silence!
@use "../blocks/sheet" shown
@use "../blocks/spreadsheet" moved
@use "../files/remote" => Remote
@use "../folders/trash" => Trash
@use "../folders/folders" => Folders
@use "../folders/folder_table" table_reader
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use "../base" exports...
@use "../additions" exports...
@use "../code/julia_levels" exports...
@use "./fill_view" exports...
@use "../files/file_view" exports...
@use "../files/webpage_view" html_shown
@use "../files/long_file" file_covers
@use "../blocks/sheet_view" exports...
@use "../blocks/schedule_view" exports...
@use "../blocks/check_view" exports...
@use "../blocks/find_view" exports...
@use "../term/terminal_view" exports...
@use "../folders/blog_page" exports...
@use "../folders/git_page" exports...
@use "../code/run_code" exports...
@use "../code/code_names" exports...
@use "../code/code_nav" exports...
@use "../cad/design_view" exports...
@use "../pdf/pdf_view" exports...
@use "../video/video_view" exports...
@use "../image/image_view" exports...
@use "../files/media_view" exports...
@use "../page/page_extras" exports...
@use "../page/caret_span" leave_caret! keep_caret!
@use "../code/levels_view" exports...
@use "../code/block_ladder" ladder_over lines_back_over
@use "../agent/session" look_starting! look_drawn! look_waits close_looks! part_looks! agent_state AgentWants AgentReply SessionNote YouSaid ASKS_YOU
@use "../agent/kinds" json_field
@use "../agent/window" exports...
@use "../agent/pane" exports...
@use "../code/code_thing" exports...
@use "../agent/ask" exports...
@use "../folders/folder_kinds" exports...
@use "../folders/folder_theme" exports...
@use "../files/remote_page" exports...
@use "../code/sandbox" exports...
@use "../page/table_bar" exports...
@use "../page/wide_table" exports...
@use "../page/corner_buttons" corner_over
@use "../page/kpi_bar" kpi_over
@use "./page_as_app" exports...
@use "./showed_before" exports...
@use "../page/line_history" exports...
@use "../page/copied_blocks" exports...
@use "./markdown_app" exports...
@use "../page/editing" exports...
@use "./right_panel" exports...
@use "../page/caret_glide" exports...
@use "../page/page_layout" exports...
@use "../page/renames" exports...
@use "./bar_row" exports...
@use "./top_bar" bar_inks
@use "./tabs" exports... all_tabs active_tab has_tab
@use "./page_behind" exports...
@use "../page/transclusion" exports...
@use "./startup_page" exports...
@use "./palette" exports...
@use "./finder" exports...
@use "./recent" keep_recent!
@use "./sidebar" exports...
@use "./bar_hides" bar_back bar_shown bar_tick! hides_bar
@use "./last_place" LAST_FRONT quit_place
@use "./toasts" TOASTS
@use "../notices" => Notices
@use "../page/marked_things" point_tick!
@use "./app_updates" update_tick!
@use "../page/page_async" page_async OPEN_INLINE_WAIT PAGE_READER LIST_READER PageLoadState page_load_state page_load_gen! page_load_current page_pending page_loading title_ring_active wake_page!

export WELCOME, STD_FRAME_TICKS, closes_to, current_folder, describe_window, leave_page!, window_body, window_over,
       window_view, OpenedOn, TextObjectKept, listed, page_cover, window_front, caret_blinks, notice!, notice_kind!, notices_tick!, agents_done_tick!

# --- the app -------------------------------------------------------------------------

editor(node) = begin
  while !(node isa Editor)
    node = node.parent
  end
  node
end

"""
A part of the page joins the children of the document, so one part can find
another by a walk of the tree: up to the document, then through its children.
`layout!` empties that list and gives the document each part of the page that
shows, so the children are the parts of this page, in the order of their lines.
The paragraphs, the headings and the other blocks that are made for the lines
on screen follow them.
"""
own!(d::Document, node) = begin
  parent = getfield(node, :parent)
  (parent === nothing || (parent === d && !listed(d, node))) && add_child!(d, node)
  node
end

"True if `node` is in the list of the children of `d`"
listed(d::Document, node) = getfield(node, :prevsibling) !== nothing || getfield(d, :firstchild) === node



"Open the editor on a file, or on the first Markdown file in a folder"
build_editor(path) = begin
  path = Remote.named_place(path)
  # An address on the web is asked for once the window is on the screen: see "a page from a web server".
  Remote.on_web(path) && return navigate!(blank_editor(), path)
  e = blank_editor()
  isdir(path) ? open_on_folder!(e, path) : open!(e, path)
  e
end

"An editor that shows no file yet"
blank_editor() = begin
  e = Editor()
  window_parts(e).input = own!(e, TextInput(placeholder="Find a file", font_family=SANS, font_size=15px,
                                              pure_look=true,
                                              look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text)))
  e
end

"""
Show the folder at `path` in a window that's opened on it: its first Markdown
file, or the folder's own page when it has no Markdown file. A folder of a
kind that shows in the page, like a desktop, shows there: see `show_opened!`.
The sidebar lists the folder, and it stays closed until you open it.
"""
open_on_folder!(e, path) = begin
  e.folder = path
  list_files!(e)
  isempty(e.files) ? show_beside!(e, path) : open!(e, e.files[1])
  state_of(e, OpenedOn).place = (path, e.buf.path)
  show_opened!(e)
  e
end

"The folder that a window was opened on, until the window shows it in the page or shows another file"
@def mutable struct OpenedOn
  place::Union{Nothing,Tuple{String,String}} = nothing   # the folder and the file that showed when the window opened on it, or nothing
end

"""
Show the folder that the window was opened on in the page, when it's of a kind
that shows there, as a desktop is. A folder whose own page says its kind is
plain until that page has run, so the window asks again then. A window that
shows another file by then keeps that file.
"""
show_opened!(e) = begin
  opened = state_of(e, OpenedOn)
  on = opened.place
  on === nothing && return
  path, was = on
  (e.folder == path && e.buf.path == was) || return (opened.place = nothing; nothing)
  d = directory(e)
  (d isa AbstractDirectory && !(d isa FS.Directory) && in_latest(page_first, e, d) && in_latest(page_view, e, d) !== nothing) || return
  opened.place = nothing
  in_tab!(() -> open!(e, d), e)
  nothing
end

"Refresh every open window on thread 1 once background startup has finished registering kinds and hooks"
refresh_after_startup!() = begin
  for ed in copy(editors)
    empty!(ed.flows)
    state_of(ed, FoundObject).found = nothing
    state_of(ed, TextObjectKept).found = nothing
    Base.invokelatest(list_files!, ed)
    Base.invokelatest(show_opened!, ed)
    redraw_in!(ed, 0)
  end
  nothing
end

# The sidebar's folder, and each folder and file in it, is an object of the
# file system (FS.jl): a `File`, a `Directory`, or a kind of directory, which
# is a type under `AbstractDirectory`. Each directory makes the objects of what
# it holds, from the directory at `/` down. The sidebar asks the folder's
# object what to list and how to list it, and asks each object in the list for
# its icon, for what follows its name and for what a click on it does:
# `entries`, `folder_view`, `entry_icon`, `entry_marks` and `open!`. So code
# from the startup page gives a kind of folder its own way in the sidebar with
# a method for the folder's type, as it does for a component of a page. The
# page asks too: `page_view` gives what it shows for a file or a folder of a
# kind, `page_fills` says whether that's as wide as the window,
# `page_covers` says whether it covers the page's whole space, as a desktop does,
# and `crumb_in_page` whether it goes up to the window's top with the file's path in it.
# A tab asks `tab_summary` what the line under its name says, in place of its folder.
# And the window asks: `window_view` makes all of it, `side_menu` a side menu
# in the sidebar's place and `bread_crumb` the middle of the top bar. See "the whole window".
#
#     @def struct NotesDirectory <: Ladder.AbstractDirectory end
#     Ladder.FS.kinds[fs"/Users/jake/Notes"] = NotesDirectory
#     Ladder.entry_icon(::NotesDirectory) = "box"
#
# A folder gets its kind from `FS.kinds`, by its path, or from a page of its
# own, the file `.ladder` in it: see "a folder's own page".

const ENTRIES_HOOK = HookCache(Tuple{Any,AbstractDirectory})

"Build the sidebar and finder lists on the same thread that read the directory."
sidebar_listing(folder, d, found::Vector{FSObject}) = begin
  entries = sizehint!(Dict{String,FSObject}(), length(found) + 1)
  d isa AbstractDirectory && invoke(setindex!, Tuple{Dict{String,FSObject}, Any, String}, entries, d, folder)
  listed = String[joinpath(folder, o.path.name) for o in found]
  files, links = String[], String[]
  for i in eachindex(listed)
    path = listed[i]
    o = found[i]
    invoke(setindex!, Tuple{Dict{String,FSObject}, Any, String}, entries, o, path)
    isfile(o) && ismarkdown(path) && push!(files, path)
    web_link(o) === nothing || push!(links, path)
  end
  (; folder, entries, listed, files, links)
end

"Publish the completed listing in one step on the window thread."
apply_listed!(e, listing) = begin
  page_load_state(e).listed_folder = listing.folder
  e.entries, e.listed, e.files = listing.entries, listing.listed, listing.files
  e.nodes[:web_links] = listing.links
end

"Pure directory scan for plain directories, safe to execute on a background worker thread."
scan_dir_entries(d::AbstractDirectory, hidden::Bool, ignored, trash::String, reader=nothing) = begin
  dir = string(d.path)
  shows(n) = hidden ? n != ".DS_Store" : !left_out(joinpath(dir, n), ignored) || n == trash
  raw = reader === nothing ? (try readdir(dir) catch; String[] end) : reader(dir, hidden)
  raw isa AbstractVector{<:FSObject} && return FSObject[o for o in raw]
  names = raw === nothing ? (try readdir(dir) catch; String[] end) : String[String(x) for x in raw]
  found = FSObject[]
  for name in Folders.by_name(names)
    shows(name) || continue
    # A link that leads nowhere, a socket, and a file that left since the folder was read have no object to list
    o = try FS.child(d, name) catch; nothing end
    o === nothing || push!(found, o)
  end
  [filter(isdir, found); filter(o -> isfile(o) || web_link(o) !== nothing, found)]
end

# Respect extensions that need the editor to choose their own entries.
table_reader(e, d::AbstractDirectory) = begin
  hook_is_default(ENTRIES_HOOK, entries, typeof(e), typeof(d)) || return nothing
  dir = string(d.path)
  hidden, ignored = e.hidden, Folders.ignored()
  trash = Sys.isapple() && dir == homedir() ? basename(Trash.trash()) : ""
  () -> scan_dir_entries(d, hidden, ignored, trash)
end

"""
Read the sidebar's folder again: what it lists, and the object of each one.
The objects are new each time, so a folder that code gave a kind since the
last time has that kind now.
"""
list_files!(e; wait_inline=true) = begin
  st = page_load_state(e)
  lgen = (st.pending_list_gen += 1)
  st.pending_list_task = nothing
  st.pending_list_folder = ""
  folder = String(e.folder)
  if !isdir(folder)
    return apply_listed!(e, sidebar_listing(folder, nothing, FSObject[]))
  end
  d = FS.get(FSPath(folder))
  reader = LIST_READER[]
  can_async = page_async(e) && d isa AbstractDirectory &&
    (reader !== nothing || d isa FS.Directory || hook_is_default(ENTRIES_HOOK, entries, typeof(e), typeof(d)))
  if can_async
    hidden = e.hidden
    ignored = Folders.ignored()
    trash = Sys.isapple() && folder == homedir() ? basename(Trash.trash()) : ""
    t = working!(Threads.@spawn begin
      found = scan_dir_entries(d, hidden, ignored, trash, reader)
      (sidebar_listing(folder, d, found), lgen)
    end)
    wait_inline && timedwait(() -> istaskdone(t), OPEN_INLINE_WAIT[]; pollint=0.001)
    if istaskdone(t)
      listing = try first(fetch(t)) catch; sidebar_listing(folder, d, FSObject[]) end
      return apply_listed!(e, listing)
    else
      # A child can already be in e.entries while the rows still belong to its parent.
      st.listed_folder == folder || apply_listed!(e, sidebar_listing(folder, d, FSObject[]))
      st.pending_list_folder = folder
      st.pending_list_task = t
      Threads.@spawn (try wait(t) catch end; wake_page!())
      redraw_in!(e, 0.02)
      return e.nodes[:web_links]
    end
  end
  found = d isa AbstractDirectory ? Base.invokelatest(entries, e, d) : FSObject[]
  apply_listed!(e, sidebar_listing(folder, d, found))
end

"""
What the sidebar lists of the directory `d`: its folders, then its files, each
in the order of their names. A name that starts with a dot is hidden, as it is
in the Finder, and so is a file or a folder that you ignore, unless the sidebar
shows those. .DS_Store is the Finder's own file, and never shows. A link to a
web page lists with the files: see `web_link`. Anything else that's neither a
folder nor a file isn't listed. The home folder lists the Mac's
Trash, whose folder is hidden, since the Finder has it in the Dock and Ladder
has no other place for it.
"""
entries(e, d::AbstractDirectory) = begin
  dir = string(d.path)
  trash = Sys.isapple() && dir == homedir() ? basename(Trash.trash()) : ""
  scan_dir_entries(d, e.hidden, Folders.ignored(), trash)
end

"The address of the web page that the link `o` leads to, or nothing when `o` isn't a link to one"
web_link(o::FS.SymLink) = web_link(string(o.path))
web_link(@nospecialize(o::FSObject)) = nothing

"The object of the sidebar's folder, or nothing when no folder is there"
directory(e) = get(e.entries, e.folder, nothing)

"The object of the folder or the file at `path`: the one that the sidebar lists, or else a new one. Nothing when nothing is there."
object(e, path) = get(() -> ispath(path) ? FS.get(FSPath(path)) : nothing, e.entries, path)

"The name that `o` has in the sidebar: its own name, unless its kind has a better one, as the Trash has"
entry_name(@nospecialize(o::FSObject)) = isempty(o.path.path) ? "" : o.path.name

"The icon that `o` has in the sidebar"
entry_icon(@nospecialize(o::AbstractDirectory)) = "folder"
# The extension is in the last path component. Don't join the whole
# directory chain for every file in a table or sidebar frame.
entry_icon(@nospecialize(o::FSObject)) = file_icon(o.path.name)
entry_icon(o::FS.SymLink) = web_link(o) === nothing ? file_icon(o.path.name) : "globe"

"A click on a link to a web page shows the page in the window, as a favourite site does. What isn't a page of Markdown or HTML opens in your browser."
open!(e, o::FS.SymLink; record=true) = begin
  address = web_link(o)
  address === nothing ? open!(e, string(o.path); record) : get_page!(e, address; record, else_browser=true)
end

const PAGE_COVERS_HOOK = HookCache(Tuple{Any,Any})
const PAGE_EDITED_HOOK = HookCache(Tuple{Any,Any})
const PAGE_FOOT_HOOK = HookCache(Tuple{Any,Any,Any})
const WINDOW_VIEW_2 = HookCache(Tuple{Any,Any})
const WINDOW_VIEW_3 = HookCache(Tuple{Any,Any,Any})

"""
What the line under the name of the tab of `o` says in place of the folder
that `o` is in, like how many emails an inbox holds: words, or nothing for the
folder. A kind of folder has a method for its type to say it.
"""
tab_summary(e, @nospecialize(o)) = nothing

"""
How the sidebar lists the directory `d`: `(list=..., bar=...)`. `list` is a
node that shows in place of the tree of what `entries` gives, or nothing to
leave the tree. `bar` is a node for a line over the list, or nothing. `d` is
nothing when the sidebar's folder isn't there. A list of things that aren't
files can also give `name`, what to call them, like "the mailboxes". The
tooltip of the tab's switch that shows the list then says "Show the mailboxes".
"""
folder_view(e, @nospecialize(d)) = (list=nothing, bar=nothing)

"""
What the page shows for `o`, a file or a folder, in place of Ladder's own
viewer: a node, or nothing to leave Ladder's viewer. A kind of folder has a
method of this to show itself in the page, as a folder of films shows their
posters, or to show a file that it holds its own way. A folder shows in the
page after `open!(e, path)` with the folder's path.
"""
page_view(e, @nospecialize(o)) = nothing

"True when what `page_view` gives for `o` is as wide as the window has room for, as a table is, and not as wide as a page's text"
page_fills(e, @nospecialize(o)) = false

"""
True when a window that's opened on the folder `d` shows what `page_view`
gives for it. It's false for a kind of folder whose first page of text is the
better start, as a folder that git keeps is: its Readme shows.
"""
page_first(e, @nospecialize(d)) = true

"""
The object of the file or the folder that the page shows in a viewer, or
nothing when it isn't there. One that the sidebar doesn't list is found again
after a second, and not in each frame.
"""
page_object(e) = begin
  path = e.buf.path
  (e.buf.view == :file && !isempty(path)) || return nothing
  haskey(e.entries, path) && return e.entries[path]
  kept = state_of(e, FoundObject).found
  kept !== nothing && kept[1] == path && (STARTUP_LOADING[] || time() - kept[2] < 1) && return kept[3]
  o = try object(e, path) catch; nothing end
  state_of(e, FoundObject).found = (path, time(), o)
  o
end

"""
True when what `page_view` gives for `o` covers the page's whole space in the
window: from the sidebar to the window's right edge, and from the top bar to
the bottom. It has no space round it, and the page doesn't scroll. A desktop
covers the page so, with its wallpaper.
"""
page_covers(e, @nospecialize(o)) = false

"""
True when what `page_view` gives for `o` runs up to the top of the window, and
shows the file's path itself, as a SolidCraft design does in its toolbar. The
top bar then has only its left end, with its buttons, over the sidebar. The
page has the rest of the bar's room, and shows the path that the bar would
have with `page_crumb`. Only a page that covers the page's space has it: see
`page_covers`.
"""
crumb_in_page(e, @nospecialize(o)) = false

"""
True when the path in a page that shows it itself (see `crumb_in_page`) can be
pinned, as the path in the top bar can: a click on the file's name pins it.
Most such pages have little room for the path, like a SolidCraft design's
toolbar, so there it shows only while the mouse is over the name. A video's
top bar has room, so its path can be pinned.
"""
crumb_pins(e, @nospecialize(o)) = false

"True when what `page_view` gives for `o` has changes that aren't in its file. The name of the file says \"— edited\" then."
page_edited(e, @nospecialize(o)) = false

"""
What shows in a panel at the right of the window, beside what `page_view`
gives for `o`: a node, or nothing for no panel. The page of a repository has
git's panel there. The panel runs from the top of the window to the bottom, as
the sidebar does, and the top bar's button at its right end hides it. A page
that covers the page's space (see `page_covers`) leaves it room, and any other
page gets narrower beside it, as a folder in a repository does.
"""
page_side(e, @nospecialize(o)) = nothing
page_undo!(e, @nospecialize(o), again::Bool) = false

"""
Take a step back in what `page_view` gives for `o`, before the window shows the
file that showed before: true when it took one. The page of a repository goes
from a commit back to the repository's files.
"""
page_back!(e, @nospecialize(o)) = false

"""
What shows under the text of the page `o`, which the directory `d` holds: a
node, or nothing. A kind of folder has a method of this to add to each page
that it holds, as a folder of notes lists the pages that link to the page.
It's as wide as the page's text, `e.width`, and it scrolls with the text.
"""
page_foot(e, @nospecialize(d), @nospecialize(o)) = nothing

"""
What shows in place of the card of the front matter of the page `o`, which the
directory `d` holds, while the caret isn't in it: a node, nothing for the
card, or `false` for nothing at all. A kind of folder has a method of this to
show the front matter of the pages that it holds its own way, as a blog shows
a book review's title and stars, and shows none on a folder's own page.
`rows` are the front matter's keys, each as its line, the key and what it's
set to, as it's written.
"""
matter_view(e, @nospecialize(d), @nospecialize(o), rows) = nothing

"""
What shows in place of the table in lines `from` to `to` of the page `o`,
which the directory `d` holds, while the caret isn't in it: a node, or
nothing for the table. A kind of folder has a method of this to show a table
of its pages its own way, as a blog on a web server shows the table of a
folder's files as the list that the folder has on the Mac.
"""
table_view(e, @nospecialize(d), @nospecialize(o), from, to) = nothing

"The object of the page of text that a window shows, as it was last found"
@def mutable struct TextObjectKept
  found::Union{Nothing,Tuple{String,Float64,Any}} = nothing   # the page's path, when its object was looked for, and the object or nothing
end

"""
The object of the page of text that shows, or nothing. One that the sidebar
doesn't list is found again after a second, and not in each frame. A page
from a web server is a `WebPage`, in the web folders that it's in.
"""
text_object(e) = begin
  path = e.buf.path
  (at = web_address(path); isempty(at)) || return web_page(at)
  haskey(e.entries, path) && return e.entries[path]
  s = state_of(e, TextObjectKept)
  kept = s.found
  kept !== nothing && kept[1] == path && (STARTUP_LOADING[] || time() - kept[2] < 1) && return kept[3]
  o = try object(e, path) catch; nothing end
  s.found = (path, time(), o)
  o
end

"What shows under the text of the page, or nothing: see `page_foot(e, d, o)`. Only a page of Markdown that shows whole has it."
page_foot(e) = begin
  b = e.buf
  (b.view == :markdown && !isempty(b.path) && !filled(e)) || return nothing
  o = text_object(e)
  o === nothing && return nothing
  hook_is_default(PAGE_FOOT_HOOK, page_foot, typeof(e), typeof(o.parent), typeof(o)) && return nothing
  obj = Ref{Any}(o)
  with_theme(() -> in_latest(page_foot, e, obj[].parent, obj[]), component_theme(e.zoom))
end



"True when the folder or the file that shows covers the page's whole space with a view of its own"
page_covered(e) = (o = page_object(e); o !== nothing && !hook_is_default(PAGE_COVERS_HOOK, page_covers, typeof(e), typeof(o)) && in_latest(page_covers, e, o))

"What covers the page's whole space, when the folder or the file that shows is of a kind that covers it, or nothing"
page_cover(e) = begin
  o = page_object(e)
  (o !== nothing && !hook_is_default(PAGE_COVERS_HOOK, page_covers, typeof(e), typeof(o)) && in_latest(page_covers, e, o)) || return nothing
  # The Box is made inside the theme too. A node that `page_view` gives, like a SolidCraft design's
  # editor, is described when it's put in the Box, and it takes the theme of that moment.
  # Wrap `o` in `Ref{Any}` so `with_theme` doesn't specialize a new closure for every `FS.File{ext}`.
  obj = Ref{Any}(o)
  with_theme(component_theme(e.zoom)) do
    own = in_latest(page_view, e, obj[])
    own === nothing ? nothing : Box(width(grow=grow), height(grow=grow), Alignment.Start, own)
  end
end

"True when the page that shows runs up to the top of the window, with the file's path in it: see `crumb_in_page(e, o)`"
crumb_in_page(e) = (o = page_object(e); o !== nothing && !filled(e) && !hook_is_default(PAGE_COVERS_HOOK, page_covers, typeof(e), typeof(o)) && in_latest(page_covers, e, o) && in_latest(crumb_in_page, e, o))

"True when the page that shows has the file's path in it, and that path can be pinned: see `crumb_pins(e, o)`"
crumb_pins(e) = crumb_in_page(e) && in_latest(crumb_pins, e, page_object(e))

"""
How much room the page leaves at its top for the top bar. A page that shows
the file's path itself leaves none: it starts at the top of the window, or in
agent mode at the top of the page's card. So does a web page in agent mode,
whose name is over the agent's pane, while a panel at the right holds the
bar's right end: see `card_high`.
"""
under_bar(e) = crumb_in_page(e) || card_high(e) ? (agent_shows(e) ? PAGE_CARD_GAP : 0px) : above_page(e)

"""
The path of the file, for a page that shows the path itself (see
`crumb_in_page`): what `bread_crumb` gives, which is the file's name that
opens into its path, as the top bar has it. It has `room` at most, and it lies
on the colour `ground`, which a pinned path has under it too.
"""
page_crumb(e, room, ground) = begin
  bar_space(e).title = room
  bar_space(e).ground = ground
  bread_crumb(e, window_object(e))
end

"""
How far past the sidebar's edge the left end of the top bar reaches over the
page: the room of the Mac's close, minimise and zoom buttons and of the bar's
own buttons, while the sidebar is too narrow for them. A page that shows the
path itself leaves this room at its top left. A bar that hides takes none.
"""
bar_corner(e) = hides_bar(e) ? 0px : bar_space(e).past_side

"True when the page that shows has changes that aren't in its file: see `page_edited(e, o)`"
page_edited(e) = (o = page_object(e); o !== nothing && !hook_is_default(PAGE_EDITED_HOOK, page_edited, typeof(e), typeof(o)) && in_latest(page_edited, e, o))

"How wide and how tall the page's space in the window is: beside the sidebar and the outline or git's panel, and under the top bar"
page_room(e) = begin
  w, h = window_size(e)
  # In agent mode, the page is on a card between the two panes
  agent_shows(e) && return (page_span(e)[2], max(h - under_bar(e) - PAGE_CARD_GAP, 1px))
  (max(page_span(e)[2], 1px), max(h - under_bar(e), 1px))
end

"""
Where the page's space is across the window: its left edge, and how wide it
is. It's beside the sidebar, and beside the outline or git's panel at the
right while one shows. In agent mode it's the page's card, between the agent's
pane and the outline.
"""
page_span(e) = begin
  agent_shows(e) && return page_card_span(e)
  w, _ = window_size(e)
  side = lowered(e) === nothing ? side_w(e) : 0px
  (side, w - side - right_room(e) - right_beside(e))
end

"True when `path` can safely be read into a `Buffer` on a background worker thread."
async_openable(path) =
  isfile(path) && !in_browser(path) &&
  (PAGE_READER[] !== load || ismarkdown(path))

"Invalidate any pending async file open for `e` and return the new generation number."
cancel_pending_open!(e) = begin
  gen = page_load_gen!(e)
  st = page_load_state(e)
  st.pending_path = ""
  st.pending_task = nothing
  st.pending_gen = 0
  st.first_frame_path = ""
  st.page_frames = 0
  st.views_started_this_frame = 0
  st.views_deferred = false
  gen
end

"Poll pending async file opens and folder listings for `e` on thread 1."
page_load_tick!(e) = begin
  st = get(e.states, PageLoadState, nothing)
  st isa PageLoadState || return nothing
  t = st.pending_task
  if t !== nothing
    if istaskdone(t)
      path, gen = st.pending_path, st.pending_gen
      st.pending_path = ""
      st.pending_task = nothing
      st.pending_gen = 0
      if page_load_current(e, path, gen)
        b = try fetch(t) catch; Buffer(path=path) end
        e.buffers[path] = b
        e.buf = b
        e.scroll.offset = b.offset
        st.first_frame_path = ""
        st.page_frames = 0
        st.views_started_this_frame = 0
        st.views_deferred = false
        empty!(e.flows)
        redraw_in!(e, 0)
      end
    else
      redraw_in!(e, 0.02)
    end
  end
  lt = st.pending_list_task
  if lt !== nothing && istaskdone(lt)
    folder = st.pending_list_folder
    st.pending_list_task = nothing
    st.pending_list_folder = ""
    res = try fetch(lt) catch; nothing end
    if res !== nothing && res[2] == st.pending_list_gen && !get(e.nodes, :closed, false) && e.folder == folder
      apply_listed!(e, res[1])
      redraw_in!(e, 0)
    end
  elseif lt !== nothing
    redraw_in!(e, 0.02)
  end
  nothing
end

"""
Show the file at `path`. A file that's already open keeps its changes. The
file that leaves goes on the list that `go_back!` reads, unless `record` is false.
A folder shows too, when its kind has a method of `page_view`. The sidebar
then lists the folder itself, as a click on it in the sidebar does, so the
sidebar's path and the top bar's end with the same folder, as going back to it
shows too. For a file, the sidebar lists the folder that it's in. A file that shows
gets a tab in the sidebar, if it hasn't one: see "the files that are open, as tabs".
It goes to the top of the places that the file finder lists first: see "the
places that you opened last".
"""
open!(e, path; record=true) = begin
  # A link in a part of another page opens its page in the window, not in the part
  hosted(e) === nothing || return open!(top_editor(e), path; record)
  # A page from a web server that isn't here yet is asked for, and shows when it has come
  isremote(path) && !haskey(e.buffers, path) && return get_page!(e, path; record)
  Sys.iswindows() && path isa AbstractString && !isremote(path) && occursin('/', path) && (path = replace(path, '/' => '\\'))
  # An agent that works on a page behind the window can open another: the window shows that one
  of = behind_of(e)
  of === nothing || return open!(of, path; record)
  leave_page!(e, path; record)
  gen = cancel_pending_open!(e)
  if page_async(e) && !haskey(e.buffers, path) && async_openable(path)
    reader = PAGE_READER[]
    t = working!(Threads.@spawn begin
      b = reader(path)
      kinds(b)
      b
    end)
    timedwait(() -> istaskdone(t), OPEN_INLINE_WAIT[]; pollint=0.001)
    if istaskdone(t)
      b = try fetch(t) catch; Buffer(path=path) end
      e.buffers[path] = b
      e.buf = b
    else
      st = page_load_state(e)
      st.pending_path = String(path)
      st.pending_task = t
      st.pending_gen = gen
      e.buf = Buffer(path=path, fixed=true, reading=true)
      e.layout = Item[]
      e.shown = 1:0
      Threads.@spawn (try wait(t) catch end; wake_page!())
      redraw_in!(e, 0.02)
    end
  else
    e.buf = page_buffer(e, path)
  end
  add_tab!(e)   # the file stays open as a tab in the sidebar until ⌘W closes it
  no_new_tab!(e)   # a file that shows in a new tab takes the tab's place
  keep_recent!(e, path)
  # The sidebar lists a folder that shows, so its path ends where the top bar's does, and the folder that a file or web page is in.
  at = isdir(stat_of(path)) ? path : dirname(path)
  if e.folder != at && !isremote(path)
    e.folder = at
    list_files!(e; wait_inline=false)
  end
  e.scroll.offset = e.buf.offset
  e.popup = :none
  e.goal = nothing
  w = window_of(e)
  w === nothing || focus(e)
  e
end

"""
Get the window ready to show the page at `path`, or no page when `path` is "".
The page that leaves keeps what its blocks hold and where it was scrolled to.
It goes on the list that `go_back!` reads, unless `record` is false. While the
agent of its tab works on it, the page goes behind the window, with all that it
holds, and it comes back when the tab shows again: see page_behind.jl.
"""
leave_page!(e, path; record=true) = begin
  bring_back!(e, path)   # the page that shows now can be one that an agent works on behind the window
  # A sound that the last page was playing stops. A new window has no last page, and another window's sound plays on.
  isempty(e.buffers) || silence!()
  settle_number!(e) || drop_number!(e)   # a number that's typed goes into the page that leaves
  write_blocks!(e)   # the page that leaves keeps what its blocks hold
  e.buf.offset = e.scroll.offset
  from = e.buf.path
  from == path || keep_preview!(e)   # its tab in the list that ⌥Tab drops down shows it as it looked
  from == path || forget_ticked!(e)   # an item that was ticked in a list of what's found leaves that list
  from == path || page_leaves!(e, from)
  from == path || tab_left!(e)   # ⌘W on the tab that shows next comes back to this one: see `tab_before`
  from == path || empty!(fills(e))                  # drop Fillables from the page that left so fill_over doesn't scan dead pages
  # A new file ends the list of files to go forward to, as a new address does in a web browser
  record && !isempty(from) && from != path && (push!(e.back, from); empty!(e.ahead))
  e
end

# --- closing a file ----------------------------------------------------------------------
#
# ⌘W closes the file that the window shows, and its tab in the sidebar. The
# tab that you were on before it shows, wherever it is in the list: see
# `tab_before`. ⌘W on the last tab shows the folder that its file is in, as a click on that folder in
# the sidebar's trail does, but it opens no file: a blog's folder shows only
# its list, not its Readme. ⌘W on a folder's page shows the tab that showed
# last, and with no tabs open it closes the folder, and the window stays open
# with no file in it. ⌘W in a window that shows no file closes the window, and
# Ladder quits when its last window closes. So three presses of ⌘W close the
# window of a file that's the only tab: the file, its folder, then the window. A
# file that closes keeps its changes, and ⌘⌥← shows it again, in a new tab.

"True when the window shows no file, because ⌘W closed the page that it showed"
nofile(e) = isempty(e.buf.path) && e.buf.fixed

"""
The folder that the window shows when ⌘W closes its file, or nothing. A
folder's own page, a page that isn't a file on the Mac, and a file in a
folder that the Finder shows as one file, like an app, have none. Nor has a
page of the settings, so that ⌘, on their tab, the only one, leaves the
window with no file, as it was before ⌘, and not on Ladder's own folder.
"""
closes_to(e) = begin
  path = e.buf.path
  (isabspath(path) && !isdir(path) && !issettings(path)) || return nothing
  folder = dirname(path)
  isdir(folder) && !ispackage(folder) ? folder : nothing
end

"""
Close the file that the window shows, and its tab, and show the tab that you
were on before it: see `tab_after_close!`. With no other tab open, show the folder that the file is in. A page with no
such folder closes to no file. The page keeps its changes, and goes on the
list that `go_back!` reads.
"""
close_file!(e) = begin
  closed = e.buf.path
  no_new_tab!(e)   # a new tab closes too
  next = tab_after_close!(e)
  if next !== nothing
    show_tab_page!(e, next)
  else
    folder = closes_to(e)
    # The folder shows its list, not a file of its own like a blog's Readme, or ⌘W on that Readme would show it again
    folder === nothing ? show_no_file!(e) : open_folder!(e, folder, own=false)
  end
  evict_closed!(e, closed)
  e
end

"Show no file in the window: an empty page that nothing can be typed in"
show_no_file!(e) = begin
  leave_page!(e, "")
  cancel_pending_open!(e)
  e.buf = Buffer(fixed=true)
  e.scroll.offset = 0px
  e.popup = :none
  e.goal = nothing
  e
end

"""
What ⌘W does: close the file that the window shows, or the window when it
shows no file and no tab is open.
"""
close_file_or_window!(e, w) = (nofile(e) && isempty(tabs(e)) && !new_tab(e)) ? (closes!(e, w) && close(w)) : close_file!(e)

"""
What Ctrl+Q does on Windows and Linux: close each window, after it has asked
about changes that aren't saved. Ladder quits when its last window closes. On a
Mac, ⌘Q is in the menu of the app, and macOS asks MiniFB, which does the same.
"""
close_windows!() =
  for e in copy(editors)
    w = window_of(e)
    w === nothing || closes!(e, w) && close(w)
  end

# --- the whole window ---------------------------------------------------------------------

"Number of built-in FRAME_TICKS registered at startup; extra hooks bypass the stationary Editor fast path."
const STD_FRAME_TICKS = Ref(0)

inputs(e::Editor) = begin
  get(e.nodes, :closed, false) && return nothing
  behind_of(e) === nothing || return nothing
  (page_loading(e) || title_ring_active(e) || folder_pages_busy()) && return nothing
  behind_waits(e) && return nothing
  picture_files_changed!(e) && return nothing
  win = window_of(e)
  (win === nothing || win.animating || !isempty(popups(win))) && return nothing
  pal_key = if e.popup == :none
    nothing
  elseif e.popup == :commands && !palette_moving(e)
    p = state_of(e, PaletteState).palette
    (p isa CommandPalette && p.command === nothing && isempty(p.fault) &&
     p.plan !== nothing && p.shown == p.pick && input(e).text == p.typed &&
     win.focus === input(e)) ? (p.typed, p.pick, p.scroll.offset, p.scroll.viewport, objectid(p.rows)) : return nothing
  else
    return nothing
  end
  (sliding(e) || right_sliding(e) || clearing(e) || gliding(e) ||
   palette_moving(e) || bar_sliding(e) || hides_bar(e)) && return nothing
  (filled(e) || agent_shows(e) || as_app(e) ||
   lowered(e) !== nothing || zooming(e) !== nothing || nofile(e)) && return nothing
  b = e.buf
  isempty(b.others) || return nothing
  reusable_text(e) || return nothing
  page_object(e) === nothing || return nothing
  (length(FRAME_TICKS) == STD_FRAME_TICKS[] && isempty(inbox[]) && folder_pages_empty() &&
   isempty(WEB_PAGES_DUE) && isempty(EACH_FRAME) && isempty(TOASTS) && !Notices.waiting() && isempty(fresh(e)) &&
   isempty(GIT_RUNS) && isempty(state_of(e, CodeRuns).list) && !opened_outcome(e) && isempty(terminals(e)) &&
   isempty(chats(e)) && length(BAR_PARTS) == STD_BAR_PARTS[] && !in_browser(b.path)) || return nothing
  (state_of(e, FindState).open || state_of(e, PageGlide).line != 0 || scrub_deferring(e) ||
   look_waits(e) || STARTUP_LOADING[] || e.reveal || e.applied != look_key(e) ||
   state_of(e, NamesState).async_key !== nothing) && return nothing
  asked = next_frame(e)
  (asked.hold !== nothing || asked.soon) && return nothing
  # A page that's asked for from a web server is asked for and shown by `remote_tick!`, which runs only when the window is described
  state_of(e, PageAsking).asked === nothing || return nothing
  picker = made_picker(e)
  picker isa CodePicker && picker.asked !== nothing && return nothing
  Base.tls_world_age() < Base.get_world_counter() && return nothing
  mode = 0x0   # who may write the file, which the lock in the top bar shows
  if !isempty(b.path)
    s = stat(b.path)
    (!isfile(s) || s.mtime != b.disk_at) && return nothing
    mode = s.mode
  end
  # Keep the caret blink timer paced accurately when describe(e) is skipped
  f = win.focus
  win.wake = f isa Editor && caret_blinks(f, e, win) ? 0.51 - mod(time() - f.blink, 0.5) :
             isempty(get(state_of(e, PagePictures).files, b.path, ())) ? 0.0 : PICTURE_LOOKS[2]
  tscroll = get(e.nodes, :tabs_scroll, nothing)
  opane = get(e.nodes, :outline_pane, nothing)
  # Clearing the flow cache also invalidates the buffer's layout. Rebuild it
  # before reusing the scene, even when the text and dimensions didn't change.
  h = hash((objectid(b), b.path, b.view, b.version, b.saved, b.caret, b.anchor, b.reading, e.flows.gen))
  h = hash((b.plain, b.fixed, block_selection(b), picked(b), objectid(e.layout), e.scroll.offset, e.scroll.viewport, sideways(e), mode), h)
  h = hash((e.width, e.widest, e.zoom, e.font, e.weight, e.theme, theme_shown(e), THEMES_WRITTEN[]), h)
  h = hash((e.look, e.applied, e.panel, e.side, e.right, e.hidden, e.full_screen, e.hide_bar), h)
  h = hash((e.plain, e.spelling, SPELL_EPOCH[], e.wrap, e.numbers, e.shade, e.guide, e.code_font), h)
  h = hash((e.code_weight, e.code_scale, e.indent, e.folder, objectid(e.listed), length(e.listed), length(tabs(e)), objectid(active_tab(e)), state_of(e, TabsState).files), h)
  h = hash((length(e.back), length(e.ahead), e.files_scroll.offset,
            tscroll === nothing ? (0px, 0px) : (tscroll.offset, tscroll.viewport),
            opane === nothing ? (0px, 0px) : (opane.scroll.offset, opane.scroll.viewport)), h)
  hash((pal_key, window_size(e), win.mouse, win.keys, win.focus === e, window_front(win)), h)
end

__init__() = (track_world[] = false; nothing)

describe(e::Editor) = begin
  get(e.nodes, :closed, false) && return Box()
  before_epoch = epoch[]
  behind_tick!(e)   # the pages behind draw first, as each frame sets colours that the next frame sets again
  look_starting!(e)
  scene = describe_window(e)
  behind_of(e) === nothing || return scene   # what follows is the window's, not a page's
  # A folder's page that waits runs when the frame is made, so that no part of a frame meets code that's
  # newer than the frame. The next frame is drawn with what the page loaded.
  if !folder_pages_empty()
    if STARTUP_LOADING[]
      redraw_in!(e, 0.05)
    elseif page_async(e) && Threads.nthreads(:default) >= 2
      start_folder_pages_async!()
      redraw_in!(e, 0.02)
    else
      run_folder_pages!()
      epoch[] += 1
    end
  end
  # A web folder's page runs then too, once its site may run code. See "a web folder's own page".
  isempty(WEB_PAGES_DUE) || (run_web_folder_pages!(); epoch[] += 1)
  # An extension that finished cloning loads after the frame is made, so this frame never meets newer methods.
  finish_installed!()
  ask_sandbox!(e)
  ask_reload!(e)   # when a page came changed from its server over changes of your own
  # If background code defined new UI/extension methods during this frame, redraw once in the new world for draw/cursor/popups.
  epoch[] != before_epoch && redraw_in!(e, 0)
  scene
end

paint_key(e::Editor, ui::ConcreteRect) = begin
  look_waits(e) && return :always
  behind_of(e) === nothing || (state_of(e, Behind).drawn = time())
  page_drawn!(e)
  :none
end

draw(ctx, size, ui::ConcreteRect, e::Editor) = begin
  behind_of(e) === nothing || (state_of(e, Behind).drawn = time())
  page_drawn!(e)
  look_drawn!(e)
end

"""
Keep line `line` of the page of `e` at `top` under the top of the page's space
in the window, when the next frame has laid the page out. So a line that the
window jumps to goes near the top of the window, and text that wraps again
stays where it was. With nothing for `line`, the next frame leaves the page
where it finds it.
"""
hold!(e::Editor, line, top) = (next_frame(e).hold = (Int(line), convert(px, top)); nothing)
hold!(e::Editor, ::Nothing) = (next_frame(e).hold = nothing; nothing)

"True when `win` is the front window on screen (or an off-screen test window)."
window_front(win) = !isopen(win) || is_focused(win)

# --- notifications of the Mac --------------------------------------------------------
#
# Code from the startup page shows a notification of the Mac with `notice!`:
# the banner at the top right of the screen, which then stays in the
# Notification Centre. It gives the notification a kind, like :email, and an
# id. A click on it brings Ladder to the front, and the window in front does
# what `NOTICE_CLICKS` has for its kind, with its id. notices.jl asks the Mac.
#
#     Ladder.notice!(:email, path, "Sam Lee", "Roof quote", "Hi Jake, the quote is attached.")
#     Ladder.NOTICE_CLICKS[:email] = (e, path) -> show_email!(e, path)
#     Ladder.notice_kind!(:email, "New email")   # its line on the settings page, where you turn it off or choose its sound

"""
Show a notification of the Mac that says `title`, `subtitle` and `text`. A
click on it does what `NOTICE_CLICKS` has for `kind`, with `id`. Another
notification with the same kind and id takes its place. The notifications
with the same `group` stack together in the Notification Centre.
"""
notice!(kind::Symbol, id, title, subtitle="", text=""; group="", setting::Symbol=kind) =
  Notices.post!(kind, id, title, subtitle, text; group=group, setting=setting)

"""
Give the kind of notification `kind` a line on the settings page, where you
turn it off or choose the sound that it plays. `label` is the line's words,
like "New email". A notification whose `setting` is `kind` follows that line.
"""
notice_kind!(kind::Symbol, label) = Notices.kind!(kind, label)

"""
Do what the notifications that you clicked ask, in the window in front. When
no window of Ladder is in front, the first window that has its turn does it,
and comes to the front. The notifications that waited for the Mac to say
whether Ladder may show them show, once it has said.
"""
notices_tick!(e) = begin
  Notices.flush!()
  win = window_of(e)
  # A click waits for the code of the startup page, which says what a click on its notifications does
  (win === nothing || STARTUP_LOADING[]) && return nothing
  front = window_front(win)
  # A click that no window has taken waits a moment. macOS brings Ladder to the front for it, which draws a
  # frame. Windows and Linux leave that to Ladder, so it draws the frame that takes the click by itself.
  Sys.isapple() || front || !Notices.waiting() || redraw_in!(e, 0.1)
  for (kind, id) in Notices.clicked!(front)
    # :agent is Ladder's own kind: see "a notification when an agent has finished"
    f = kind == :agent ? show_agent_tab! : get(NOTICE_CLICKS, kind, nothing)
    f === nothing && continue
    # First, so that what the click does can bring another window to the front. Windows can tell a window
    # that opened behind another program's that it has the keyboard, so there it's asked for anyway.
    front && Sys.isapple() || raise!(win)
    Base.invokelatest(f, e, id)
  end
  nothing
end

"Bring the window `win` to the front, out of the Dock if it's there"
raise!(win) = (isopen(win) && front!(win); nothing)

"Bring the window `win` to the front as it shows a file that you opened in another program. macOS does that itself."
come_front!(win) = begin
  (Sys.isapple() || win === nothing) && return nothing
  Sys.islinux() && MiniFB.X11.server[] !== nothing && MiniFB.X11.now!()
  raise!(win)
end

# --- a notification when an agent has finished ---------------------------------------
#
# An agent can work in one tab while you look at another tab, or at another
# app. When it has finished what you said, a notification of the Mac tells
# you, unless you look at its tab: the tab shows, in the window that's in
# front. The notification names the agent and the tab, and starts with what
# the agent said last. A click on it shows the tab. A turn that ends with a
# question for you, or that a fault stopped, tells you too, and so does each
# step that the agent asks you to allow while it works. A turn that you
# stopped tells you nothing.
#
# The settings page has a line for each of two kinds, to turn it off or
# choose its sound: an agent that finished, or stopped, and an agent that asks
# you something, by a question or a step to allow.

notice_kind!(:agent_done, "An agent finished")
notice_kind!(:agent_asks, "An agent asks you")

"What the window saw of its agents in the last frame: see `agents_done_tick!`"
@def mutable struct AgentsWorking
  sessions::Base.IdSet{Any} = Base.IdSet{Any}()   # the sessions that were working
  asks::Base.IdSet{Any} = Base.IdSet{Any}()       # the steps that waited for you to allow or refuse them
  told::Dict{String,Tab} = Dict{String,Tab}()     # the tab that the last notification for each path was about: a folder can have more than one
end

"""
Each agent's pane of the window of `e`, with the place that it shows in: its
`Tab`, the path of its session's file, or nothing for the pane that the
window has while no tab shows.
"""
agent_places(e) = begin
  out = Tuple{AgentPane,Any}[]
  for t in all_tabs(e)
    t.agent isa AgentPane && push!(out, (t.agent, t))
  end
  fallback = state_of(e, AgentMode).pane
  fallback isa AgentPane && push!(out, (fallback, nothing))
  for p in chats(e)
    push!(out, (p, p.file))
  end
  out
end

"The path of the tab of a place that `agent_places` gives, or \"\" for none"
place_path(t::Tab) = tab_path(t)
place_path(path::AbstractString) = String(path)
place_path(::Nothing) = ""

"True when the place `at` that `agent_places` gives is the tab `shown`, which shows in the window"
place_shows(at::Tab, shown) = at === shown
place_shows(at::AbstractString, shown) = shown !== nothing && tab_path(shown) == at
place_shows(::Nothing, shown) = shown === nothing

"The steps that the agent of the session `s` asks to take, which wait for you to allow or refuse them"
asks_waiting(s) = AgentWants[it for it in s.items if it isa AgentWants && it.answer == :none]

"""
In each frame: show a notification for each agent of the window of `e` that
has finished its turn since the last frame, and for each step that an agent
has asked you to allow since then. `front` is true while the window is in
front. An agent whose tab shows there tells you nothing, as you see it. A
step that it asked while you saw it tells you nothing when you leave the tab.
A turn of a `quiet` session tells you nothing.
"""
agents_done_tick!(e, front=(w = window_of(e); w !== nothing && window_front(w))) = begin
  e = top_editor(e)
  kept = state_of(e, AgentsWorking)
  working, asks = Base.IdSet{Any}(), Base.IdSet{Any}()
  shown = active_tab(e)
  for (p, at) in agent_places(e)
    s = p.session
    s === nothing && continue
    seen = front && place_shows(at, shown)
    waiting = asks_waiting(s)
    for it in waiting
      it in kept.asks || seen || s.quiet || (told_of!(kept, at); agent_asks!(s, it, place_path(at)))
      push!(asks, it)
    end
    state = agent_state(s)
    if state == :working || (s in kept.sessions && !isempty(waiting))
      push!(working, s)
    elseif s in kept.sessions && !s.held && !seen && !s.quiet   # `held`: you stopped it
      told_of!(kept, at)
      agent_done!(s, state, place_path(at))
    end
  end
  kept.sessions, kept.asks = working, asks
  nothing
end

"Note the tab that a notification is about, so that a click on it shows that one: see `told_tab`"
told_of!(kept, at) = (at isa Tab && (kept.told[tab_path(at)] = at); nothing)

"The tab of `path` in the window of `e` that the last notification was about, or else any tab of it, or nothing"
told_tab(e, path) = begin
  t = get(state_of(e, AgentsWorking).told, path, nothing)
  t !== nothing && any(o -> o === t, tabs_at(e, path)) ? t : tab_at(e, path)
end

"""
Tell you with a notification that the agent of the session `s` asks to take
the step `it`, and waits for you to allow or refuse it. `path` is its tab's.
A tool that asks you a question gives its question.
"""
agent_asks!(s, it, path) = begin
  name = isempty(s.agent) ? "The agent" : s.agent
  title, text = it.tool in ASKS_YOU ? ("$name has a question", question_of(it.input)) : ("$name asks to do this", asked_step(it))
  notice!(:agent, path, title, isempty(path) ? "" : tab_name(path), text; group="agents", setting=:agent_asks)
end

"What the step `it` that an agent asks to take does, as its pane says it, with the first line of its command under that"
asked_step(it) = begin
  words = uppercasefirst(it.words)
  line = String(strip(first(split(it.detail, '\n'))))
  words_cut(isempty(line) || occursin(line, words) ? words : words * "\n" * line, 180)
end

"The first question that a tool that asks you questions, like Claude Code's AskUserQuestion, is given in `input`, or \"\""
question_of(input) = begin
  qs = json_field(input, "questions")
  q = qs isa AbstractVector && !isempty(qs) ? json_field(first(qs), "question") : nothing
  q isa AbstractString ? plain_start(String(q)) : ""
end

"""
Tell you with a notification that the agent of the session `s` has finished
its turn, as `state` says: `:done`, `:asking` when its last words ask you a
question, or `:none` when a fault stopped its program. `path` is its tab's.
"""
agent_done!(s, state, path) = begin
  name = isempty(s.agent) ? "The agent" : s.agent
  title = state == :asking ? "$name has a question" : state == :none ? "$name stopped" : "$name has finished"
  notice!(:agent, path, title, isempty(path) ? "" : tab_name(path), said_last(s, name); group="agents",
          setting=state == :asking ? :agent_asks : :agent_done)
end

"What the agent of the session `s`, called `name`, said last in its turn, in plain words: its last reply, or the fault that stopped it"
said_last(s, name) = begin
  k = something(findlast(it -> it isa YouSaid, s.items), 0)
  for it in Iterators.reverse(@view s.items[k+1:end])
    it isa SessionNote && it.bad && return uppercasefirst(String(chopprefix(it.words, "$name stopped: ")))
    it isa AgentReply && !isempty(strip(it.text)) && return plain_start(it.text)
  end
  ""
end

"""
The start of the Markdown `text` in plain words, as a notification shows it:
no marks, no code blocks, no tables, and its lines run together, cut at
`most` characters. A heading or an item of a list ends with a full stop when
it has none, so that it reads as a sentence. A question in an `ask` block
keeps its words, but not the answers under them.
"""
plain_start(text; most=180) = begin
  words = String[]
  fence, asks = "", false   # the fence of the code block that a line is in, and whether the block asks you a question
  for line in eachsplit(text, '\n')
    s = strip(line)
    m = match(r"^(`{3,}|~{3,})\s*([^\s`]*)", s)
    if m !== nothing
      isempty(fence) ? ((fence, asks) = (m[1], m[2] == "ask")) : startswith(s, fence) && ((fence, asks) = ("", false))
      continue
    end
    if !isempty(fence)
      asks && occursin(r"^[(\[][ xX]?[)\]]", s) && (asks = false)   # the first answer: ( ) or [ ]
      asks || continue
    end
    (isempty(s) || startswith(s, '|') || occursin(r"^([-*_])(\s*\1){2,}$", s)) && continue   # a table's row, or a rule
    own_line = occursin(r"^(?:#+|[-*+]|\d+[.)])\s", s)   # a heading or an item of a list
    s = replace(s, r"^#+\s+" => "")
    s = replace(s, r"^(?:[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+|>\s*)+" => "")
    s = replace(s, r"!?\[([^\]]*)\]\([^)]*\)" => s"\1")
    s = String(strip(replace(s, r"\*+|`+|(?<!\w)_+|_+(?!\w)" => "")))
    isempty(s) && continue
    own_line && !occursin(r"[.!?:;…]$", s) && (s *= ".")
    push!(words, s)
    sum(length, words) > most && break
  end
  words_cut(join(words, " "), most)
end

"The words `s`, cut at a space before `most` characters, with … after them when they're cut"
words_cut(s, most) = begin
  length(s) <= most && return s
  t = first(s, most)
  k = findlast(' ', t)
  rstrip(k === nothing ? t : t[1:prevind(t, k)], [',', ';', ':', ' ']) * "…"
end

"""
A click on the notification of an agent that has finished shows the tab at
`path`, in the window that has it: the window of `e`, which is in front, or
another, which comes to the front. A tab that has closed opens again in the
window of `e`, while its file is there.
"""
show_agent_tab!(e, path) = begin
  isempty(path) && return nothing
  e = top_editor(e)
  if has_tab(e, path)
    choose_tab!(e, told_tab(e, path))
  elseif (i = findfirst(o -> has_tab(o, path), editors)) !== nothing
    choose_tab!(editors[i], told_tab(editors[i], path))
    w = window_of(editors[i])
    w === nothing || raise!(w)
  elseif isremote(path) || ispath(path)
    show_tab_page!(e, path)
    focus(e)
  end
  nothing
end

"True when focused editor `f` in `win` (whose root editor is `root`) displays a blinking caret."
caret_blinks(f::Editor, root::Editor, win) = begin
  window_front(win) || return false
  b = f.buf
  (caretless(b) || readonly(b) || b.view == :file) && return false
  f === root && (filled(root) || page_covered(root) || html_shown(root) || term_shown(root) || chat_shown(root) || file_covers(root)) && return false
  true
end

"""
Tell Windows or Linux what goes in the title bar that it draws over Ladder's own
bar: the name of what the tab shows, which its list of open windows has too, and
the colours of the page. macOS draws no title bar over Ladder.
"""
title_bar_tick!(e, win) = begin
  (Sys.isapple() || win === nothing) && return nothing
  tab = active_tab(e)
  path = tab === nothing ? "" : tab_path(tab)
  title = isempty(path) ? "Ladder" : string(tab_name(path), " – Ladder")
  win.title == title || (win.title = title)
  inks = agent_shows(e) ? PANE_COLOURS : something(bar_inks(e)[2], colours)
  colour_titlebar!(win, inks.bg, inks.dim)
  nothing
end

"What the window shows, and what Ladder does in each frame before it"
describe_window(e::Editor) = begin
  # A page of a blog looks as the blog's site does, whatever the theme. Text laid out in the other look is laid out again.
  look = page_look(e)
  look == :site && load_site_font()
  look == e.look || (e.look = look; restyle!(e))
  colours_over[], pane_dark[] = nothing, false   # the page's colours, whatever the last frame left
  clear_right_view!(e)
  # The theme of the folder that the window is in, or of the settings: see "a folder's own theme". Before all that reads `theme_shown`.
  shown = folder_theme_tick!(e)
  given = given_look(e)
  use!(look == :site ? SITE : given !== nothing ? given.colours : getproperty(THEMES, shown))
  use_code_font!(e)
  # What each part of Ladder does in this frame, before the page is laid out. Each one that's named here has an
  # order, and its line says what it must come before or after. Work with no order has no line here: its own file
  # adds it with `each_frame!`, and `frame_ticks!` does it. See additions.jl.
  side_tick!(e)   # first: the side menu of this frame, and how wide it is. All that asks how wide the page is comes after it.
  leave_caret!(e)   # a scroll of yours since the last frame: before all that scrolls the page or moves the caret
  win = window_of(e)
  if win !== nothing && e.applied != look_key(e)
    set_dark!(win, look_key(e) == :night)
    e.applied = look_key(e)
  end
  behind = behind_of(e) !== nothing   # a page behind a window, which an agent works on: what's the window's own has no turn
  behind || receive!(e) && come_front!(win)   # a file that macOS asked for shows: before all that works on the page that shows
  await_default!(e)
  remote_tick!(e)   # a page from the web that came shows: before `refresh!`, and before all that works on the page that shows
  page_load_tick!(e)   # swap in an async file read or folder listing before `refresh!`
  pictures_tick!(e; not_pictures=not_pictures)   # register completed off-thread image decodes before `layout!`
  moved = page_pending(e) ? nothing : refresh!(e.buf)
  moved === nothing || (stay!(e, moved); fresh!(e, moved))
  # The bars beside the lines that just changed fade, so the window is drawn again while they show
  isempty(fresh(e)) || redraw_in!(e, 1/30)
  caret_back!(e.buf)   # a caret that something placed since the last frame shows: before app_tick!, which keeps its page with none
  find_tick!(e)     # it moves the caret and scrolls to what's found: before blocks_tick! and zoom_tick!, which keep the page where it was, and before confine!
  sound_tick!(e)    # it puts the words of a recording in the text: before inline_tick! and each other tick that looks for a change to the text
  scrub_tick!(e)    # flush/end a number scrub before blocks_tick! and inline_tick!; a click puts the caret there before confine! and line_tick!
  deferring = scrub_deferring(e)
  deferring || blocks_tick!(e)   # each block writes its lines, and one that fills the window keeps the page where it was: after find_tick!, before inline_tick!
  point_tick!(e)    # it reads where the last frame put each line: before layout!
  deferring || inline_tick!(e)   # after all that changes the text here, and before file_checks_tick!, which runs the checks again when a sum has a new value
  confine!(e)   # while the lines of a block fill the window, the caret stays in them: after all that moves the caret
  update_tick!(e)   # the blocks of the settings page that show an update run again: before layout!
  folder_pages_tick!(e)   # it can show a folder in the page: before all from zoom_tick! down that asks which file shows
  behind || startup_tick!(e)  # the toasts: after remote_tick!, whose toast it shows in this frame
  frame_ticks!(e)   # the work with no order, which each file added with `each_frame!`: before bar_tick!, as words of it can hang from the bar
  behind || notices_tick!(e)   # a click on a notification of the Mac does what its kind says, which can show another file: before zoom_tick!
  # On a live window's very first frame (or while startup.md is still loading on
  # a worker thread), paint the page before running startup extensions' EACH_FRAME hooks.
  if !deferring && !STARTUP_LOADING[] && !isempty(EACH_FRAME)
    if win !== nothing && isopen(win) && !haskey(e.nodes, :painted)
      e.nodes[:painted] = true
      redraw_in!(e, 0)
    else
      foreach(f -> Base.invokelatest(f, e), values(EACH_FRAME))   # what code from the startup page does in each frame, like a look for new email
    end
  end
  zoom_tick!(e)     # after all that scrolls or shows another file: the page under what fills the window stays where it was
  screen_tick!(e)   # before bar_tick!: a bar that hides in full screen goes in the frame that the window fills its screen
  behind || right_tick!(e)    # after all that shows another file or folder: git's panel is hidden in a repository that the window just went into
  clear_right_view!(e)
  bar_tick!(e)      # after all whose words hang from the bar, and after screen_tick!
  run_tick!(e)      # it takes what the page's code came to: before file_checks_tick!, which runs the checks again after code ran
  term_tick!(e)     # the terminals that the window doesn't show: after all that can show another file
  pdf_tick!(e)      # the PDF editors: poll background tasks (OCR) and drop deleted files
  video_tick!(e)    # the video editors that the window doesn't show: pause playback and poll background jobs
  image_tick!(e)    # the image editors that the window doesn't show: release focus and drop deleted files
  # These three give the agents' tasks their turn, and what one finds depends on the ones before it. ask_tick! runs the code
  # that an agent changed and can put its answer in the page: before the checks, line_tick! and app_tick!. chat_tick! sees to
  # the sessions that the window doesn't show: after all that can show another file.
  ask_tick!(e)
  session_tick!(e)
  chat_tick!(e)
  behind || agents_done_tick!(e)   # after the agents' tasks have had their turn, and after all that can show another tab
  live_checks_tick!(e)   # before file_checks_tick!: the checks of a function that it ran again run in the same frame. It reads the checks that the last frame found.
  file_checks_tick!(e)   # after all that changes the text or runs code
  line_tick!(e)     # after all that moves the caret, scrolls or changes the text: git's words about a line go when one of those happens
  app_tick!(e)      # after all that changes the text: it writes the page, and keeps the caret and the sidebar away
  layout!(e)
  inline_diff!(e)   # room for the lines that went from the file, while the window shows what changed in it
  # A page whose long lines don't wrap scrolls sideways as far as its longest line goes, and no further when the window grows
  if !wraps(e)
    rf = get(e.flows, :reach_for, nothing)
    if e.layout isa FileLayout
      e.reach = e.layout.reach
    elseif !(rf isa Tuple && rf[1] === e.layout && rf[2] == e.buf.version && rf[3] == e.width)
      e.reach = maximum(it -> it.content isa Flow ? extent(it.content) : 0px, e.layout, init=0px)
      e.flows[:reach_for] = (e.layout, e.buf.version, e.width)
    end
    scroll_sideways!(e, 0px)
  end
  # A live block that changed the size of the text stays where it was in the window
  asked = next_frame(e)
  hold, asked.hold = asked.hold, nothing
  hold === nothing || (e.scroll.offset = max(0px, item(e, hold[1]).top - hold[2]))
  title_bar_tick!(e, win)   # after all that can show another file, or change the page's colours
  e.reveal && (reveal!(e); e.reveal = false)
  reveal_part!(e)   # the caret of a part of another page that has the keyboard
  keep_caret!(e)    # for the next frame's `leave_caret!`: after all that scrolls the page or moves the caret
  # The window is drawn again as soon as a key or the mouse does something, so
  # typing shows without waiting for a frame that was already under way. Between
  # times it only wakes to blink the caret.
  if win !== nothing
    # While the sidebar or the panel at the right slides, the top bar's buttons slide, the command palette slides, or the caret moves to a new place, each frame is drawn as soon as it can be
    win.animating = sliding(e) || right_sliding(e) || clearing(e) || gliding(e) || palette_moving(e) || bar_sliding(e)
    # Only wake between inputs when a focused editor actually shows a blinking caret in a front window.
    # Focused child widgets that blink their own carets (TextInput, Browser, TermView, SketchView, CanvasView, etc.) call `redraw_in!` themselves.
    soon, asked.soon = asked.soon, false
    f = win.focus
    win.wake = soon ? 0.05 :
               f isa Editor && caret_blinks(f, e, win) ? 0.51 - mod(time() - f.blink, 0.5) : 0.0
  end
  # An agent's own picture of the page, from a place that it names: after all that lays the page out, and before the
  # page is built for you, so that what the page notes of the lines that it shows is of your view when the frame ends
  part_looks!(e, () -> page_room(e), () -> page_top(e))
  wo = window_object(e)
  view = if wo === nothing
    window_view(e, nothing, nothing)
  elseif hook_is_default(WINDOW_VIEW_2, window_view, typeof(e), typeof(wo))
    hook_is_default(WINDOW_VIEW_3, window_view, typeof(e), typeof(wo.parent), typeof(wo)) ? window_view(e, wo.parent, wo) : Base.invokelatest(window_view, e, wo.parent, wo)
  else
    Base.invokelatest(window_view, e, wo)
  end
  scrub_measure!(e)
  view
end

# The window is made by `window_view`, for the object of the file or the folder
# that the window shows. So a kind of folder, or a kind of file, can have a
# window of its own, as it can have a page of its own with `page_view`. Two
# parts of Ladder's own window are functions of the object too, for a kind that
# wants only that part its own way: `side_menu` is the side menu, which takes
# the sidebar's place, and `bread_crumb` is what the middle of the top bar shows.
#
#     @def struct ShopDirectory <: Ladder.AbstractDirectory end
#     Ladder.side_menu(e, d::ShopDirectory) = shop_menu(e, d)        # while the window shows the folder
#     Ladder.side_menu(e, d::ShopDirectory, o) = shop_menu(e, d)     # while it shows a thing that the folder holds
#
# Each of the three has a method with three arguments, as `entry_marks` has:
# `d` is the directory that holds `o`. The folders in a folder of a kind have
# the kind that `FS.kind` gives them, so a kind can keep its window all the way down.

"""
The object that the window is about: the file or the folder that it shows. A
window that shows no file is about the folder that its sidebar lists. Nothing
when there's no such object.
"""
window_object(e) = begin
  o = e.buf.view == :file ? page_object(e) : text_object(e)
  o === nothing && isempty(e.buf.path) ? directory(e) : o
end

"""
All that the window shows while it's about `o`: a node as big as the window.
Ladder's own is `window_body(e)` with `window_over(e)` over it. A kind of
folder has a method of this to make the whole window itself: `window_view(e, d)`
for the folder, and `window_view(e, d, o)` for each thing `o` that it holds.
Such a window needs `window_over(e)...` at its end to keep the top bar, the
file finder and the command palette.
"""
window_view(e, @nospecialize(o)) =
  hook_is_default(WINDOW_VIEW_3, window_view, typeof(e), typeof(o.parent), typeof(o)) ? window_view(e, o.parent, o) : Base.invokelatest(window_view, e, o.parent, o)
window_view(e, ::Nothing) = window_view(e, nothing, nothing)
window_view(e, @nospecialize(d), @nospecialize(o)) = Stack(width(grow=grow), height(grow=grow), Alignment.Start, name="Editor", window_body(e), window_over(e)...)

"""
The sidebar, the page and a panel at the right like git's, side by side, so
the page is as wide as the room that the panels leave it. The outline at the
right lies over the right end of the page instead, which leaves the outline
room at its right: see `right_room`. The sidebar runs from the top of the
window to the bottom, and the top bar lies over the top of the sidebar and the
page.
"""
window_body(e) = agent_shows(e) ? agent_body(e) : begin
  panel = right_panel(e)
  over = outline_side(e)
  Row(width(grow=grow), height(grow=grow), Alignment.Start, background(colours.bg),
    # The lines of a block that fill the window take the sidebar's room too
    (side_w(e) > 0px && lowered(e) === nothing && !as_app(e) ? (side_part(e),) : ())...,
    # Where the outline isn't, the mouse and the wheel go through to the page
    Stack(width(grow=grow), height(grow=grow), Alignment.Start,
      Column(width(grow=grow), height(grow=grow), Alignment.Start,
        Box(width(grow=grow), height(under_bar(e))),   # under the top bar
        node!(Page, e, :page)),
      (over && !isempty(panel) ? (Row(width(grow=grow), height(grow=grow), justify=Alignment.End, panel...),) : ())...),
    # A panel like git's takes its room from the page, which gets narrower as it slides in
    (over ? () : panel)...)
end

"""
What lies over the sidebar and the page, from the lowest to the highest: the
edge of the sidebar that you drag, what floats over the page, the top bar,
and last the file finder or the command palette.
"""
window_over(e) = begin
  # Drop the list of paths and search results once the picker closes.
  e.popup in (:finder, :projects) || delete!(e.nodes, :finder_matches_cache)
  # The command palette has nothing behind it that dims the page, and it shows while it slides down after it closes
  popup = palette_shows(e) ? (palette(e),) : e.popup == :none ? () : (node!(Backdrop, e, :backdrop), finder(e))
  (panel_edge(e)..., tablebar(e)..., wide_over(e)..., corner_over(e)..., put_back_over(e)..., outcome_over(e)..., callbox(e)..., suggestbox(e)..., findbar(e)..., kpi_over(e)..., sound_over(e)..., fill_over(e)..., ladder_over(e)..., lines_back_over(e)..., task_over(e)..., takeoff_over(e)..., zoom_over(e)...,
   (screening(e) || bar_shown(e) == 0 ? () : (bar_back(e)..., node!(TopBar, e, :topbar), bar_end(e)...))...,   # a video that fills the screen is all that the window shows
   popup...)
end

# --- windows ------------------------------------------------------------------------------
#
# Ladder can have more than one window open, each with an editor of its own.
# The settings page opens in a tab of the window, so the page you were working
# on stays as it was in its own tab. ⌘W closes the file that a window shows, and then the
# window. Ladder quits when its last window closes. See "closing a file".

const WELCOME = normpath(joinpath(@__DIR__, "..", "pages", "welcome.md"))

"""
Make a window for the editor `e`. `show_window!` puts it on the screen. Until
it closes, `e` gets each setting that changes in another window.
"""
window!(e; kw...) = begin
  w = off_screen(e; kw...)
  push!(editors, e)
  focus(e)
  w
end

"""
Put the window `w` on the screen, if the window `by` that asked for it is on
the screen. A test's window isn't, so the windows that it opens aren't either.
"""
show_window!(w, by) = (by !== nothing && isopen(by) && open(w); w)

onclose(e::Editor, ::Window) = begin
  # Where it is, for the next time Ladder opens, before it lets go of its tabs and its scroll: see "where Ladder opens"
  place = quit_place(e)
  # It counts as closed from here on. The steps below can wait, as for a program to end, and an agent's code that asks
  # for its page or a picture meanwhile is told that the window is closed
  e.nodes[:closed], e.nodes[:place] = true, place
  page_load_gen!(e)
  st = get(e.states, PageLoadState, nothing)
  if st isa PageLoadState
    st.pending_path = ""
    st.pending_task = nothing
    st.pending_gen = 0
    st.pending_list_task = nothing
    st.pending_list_folder = ""
    st.pending_list_gen += 1
  end
  bring_all_back!(e)   # the pages that agents work on behind it close with it
  close_looks!(e)
  Base.filter!(o -> o !== e, editors)
  filter!(kv -> kv.second !== e, PAGE_WINDOWS)
  FRONT_WINDOW[] === e && (FRONT_WINDOW[] = nothing)
  RUNNING_WINDOW[] === e && (RUNNING_WINDOW[] = nothing)
  LAST_FRONT[] === e && (LAST_FRONT[] = nothing)
  filter!(it -> it.in_window !== e, TOASTS)
  close_designs!(e)
  close_pdfs!(e)
  close_videos!(e)
  close_images!(e)
  close_terminals!(e)
  close_agent!(e)
  close_chats!(e)
  close_asks!(e)
  close_fills!(e)
  close_previews!(e)
  close_blocks!(e)
  for (k, v) in e.nodes
    k isa Tuple && length(k) == 2 && k[1] === :html && close_html_node!(v)
  end
  empty!(e.buffers)
  empty!(e.nodes)
  e.nodes[:closed] = true
  e.nodes[:place] = place
  empty!(e.flows)
  e.layout = Item[]
  nothing
end

"""
A window that shows the Markdown file or the folder at `path`, with the
settings of the editor `like`. `show_window!` puts it on the screen.
"""
page_window(path, like) = begin
  e = build_editor(path)
  same_settings!(e, like)
  e.remember = like.remember
  keep_recent!(e, e.buf.path)   # it showed its page before it could keep it
  e.size = paper_window(screen_room(), e.side)
  window!(e, title="Ladder", size=e.size)
end

"""
The folder that the window of `e` is in: the folder that its page shows, or
the folder of the file that it shows. A window with no file is in the folder
that its sidebar lists.
"""
current_folder(e) = begin
  path = e.buf.path
  isdir(path) && return path
  !isempty(path) && isdir(dirname(path)) && return dirname(path)
  isdir(e.folder) ? e.folder : homedir()
end

"""
⌘N: open a new window on the folder that the window of `e` is in. Its page
shows the folder, as a click on the folder in the top bar's path does, and its
sidebar is closed. It's as big as the window of `e`, and a little lower and to
the right, as the Mac puts a new window. It gives the new window's editor.
"""
new_window!(e) = begin
  e = top_editor(e)
  folder = current_folder(e)
  shown = blank_editor()
  same_settings!(shown, e)
  shown.remember = e.remember
  show_path!(shown, folder)
  by = window_of(e)
  size, at = by === nothing ? (paper_window(screen_room(), e.side), (0px, 0px)) :
                              ((by.size[1], by.size[2]), (by.position[1] + 30px, by.position[2] + 30px))
  shown.size = size
  show_window!(window!(shown, title="Ladder", size=size, position=at), by)
  shown
end
