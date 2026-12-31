# The menu of a file or a folder in the sidebar, the name that a rename types, and the commands of a file and of a folder

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of focus ishovered TextInput
@use "github.com/jkroso/UI.jl/Interface/Semantic/ListTree" => Tree
@use "../files/eml" => Eml
@use "../folders/folders" => Folders
@use "../folders/git" => Git
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use InteractiveUtils: clipboard
@use "github.com/jkroso/UI.jl/Interface/objc" cls msg nsstring with_pool
@use "../base" exports...
@use "../additions" exports...
@use "../folders/desktop_page" exports...
@use "../page/page_extras" exports...
@use "../agent/pane" exports...
@use "./showed_before" exports...
@use "./markdown_app" exports...
@use "../page/renames" exports...
@use "./tabs" exports...
@use "./toasts" toasts_moved!
@use "./commands" exports...
@use "./sidebar" items
@use "../folders/folder_table" FolderTable folder_items! show_row!

export FOLDER_MENU, copy_path, duplicate!, finish_rename!, new_folder!, new_terminal!, repath,
       stop_rename!, NewlyMade, Renaming, link_target, link_name

# --- the menu of a file ---------------------------------------------------------------------
#
# A right-click on a file or a folder in the sidebar, or on the name of the file
# that shows in the top bar, shows a menu that renames it, duplicates it,
# copies its path, shows it in the Finder or moves it to the Trash. A folder's
# menu also makes a new page or a new folder in it, and opens it in a new
# window. A file's menu also opens it in a new window or in the app that the
# Mac uses for it. A right-click under the files
# shows the menu of the sidebar's own folder. menu.jl draws the menu.

"The menu of the sidebar's own folder, for a right-click under the files that it lists"
const FOLDER_MENU = ["New Page", "New Folder", "New Terminal", "New Agent Session", "-", "Copy Path", "Show in Finder"]

"""
Show the menu of the file or the folder at `path`. `at` is where you
right-clicked: its name in the `:sidebar` or in the `:title` of the top bar,
its icon on a `:desktop`, or its row in the `:table` of a folder's page.
Rename puts the text field there.
"""
file_menu!(e, w, path; at=:sidebar, items=file_menu(path)) = begin
  items = with_undo(e, path, items)
  act(i, j=0) = file_act!(e, path, get(items, i, ""), j; at)
  # A new file that isn't saved yet isn't on the disk, so the Finder can't show it, and there's nothing to copy, to open or to ignore
  off = ispath(path) ? Int[] : findall(in(("Open in New Window", "Duplicate", "Show in Finder", "Ignore")), items)
  ticked = menu_ticks(items, path)
  drawn_menu!(w, items, act; off, ticked)
  nothing
end

"""
Do to the file or the folder at `path` what the item `name` of its menu says.
For an item that's a menu in the menu, like Theme, `j` is the place of what
was chosen in it.
"""
file_act!(e, path, name, j=0; at=:sidebar) =
  name isa Pair ? (first(name) == "Theme" ? theme_act!(e, path, j) : nothing) :
  name == "New Page" ? new_page!(e, path) :
  name == "New Folder" ? new_folder!(e, path) :
  name == "New Terminal" ? new_terminal!(e, path) :
  name == "New Agent Session" ? new_agent_session!(e, path) :
  name == "Open in New Window" ? (show_window!(page_window(path, e), window_of(e)); nothing) :
  startswith(name, "Open in ") ? open_outside(path) :
  name == "Rename" ? rename!(e, path; at) :
  name == "Duplicate" ? duplicate!(e, path) :
  name == "Copy Path" ? clipboard(path) :
  name == "Show in Finder" ? show_in_finder(path) :
  name == "Add to Favourites" ? Folders.favourite!(path) :
  name == "Remove from Favourites" ? Folders.unfavourite!(path) :
  name == "Ignore" ? ignore!(e, path) :
  name == "Stop Ignoring" ? ignore!(e, path, false) :
  name == "Undo Changes" ? (changed_in_git(path) ? undo_changes!(e, [path]) : undo_edits!(e, path)) :
  name == "Move to Trash" ? trash!(e, path) : nothing

"True when the page of the file at `path` has changes that aren't saved to it, as \"— edited\" in the top bar says"
unsaved_edits(e, path) = (b = get(e.buffers, path, nothing); b !== nothing && isfile(path) && writes(b) && dirty(b))

"""
The items of a file's menu, with Undo Changes in them when the page of the
file at `path` has changes that aren't saved. It goes where the menu of a file
that changed since the last commit has it: before Ignore and Move to Trash.
"""
with_undo(e, path, items) = begin
  ("Undo Changes" in items || !unsaved_edits(e, path)) && return items
  i = something(findfirst(in(("Ignore", "Stop Ignoring", "Move to Trash")), items), length(items) + 1)
  Any[items[1:i-1]; "Undo Changes"; items[i:end]]
end

"""
Throw away the changes that aren't saved to the page of the file at `path`,
so it shows what its file has. ⌘Z brings them back. A change that something
else made to the file shows too, since the file is read again first. A toast
says what happened.
"""
undo_edits!(e, path) = begin
  b = get(e.buffers, path, nothing)
  (b === nothing || !writes(b)) && return nothing
  refresh!(b)
  caret = b.caret
  b.lines == b.disk || replace_text!(b, (1, 0), (length(b.lines), length(b.lines[end])), join(b.disk, "\n"))
  b.saved = b.version
  # The caret stays where it was, as near as the saved text lets it
  i = clamp(caret[1], 1, length(b.lines))
  b.caret = b.anchor = (i, min(caret[2], length(b.lines[i])))
  empty!(b.others)
  say_result!(e, "$(basename(path)) is back as it was last saved. Press ⌘Z to bring your changes back.")
  nothing
end

"""
Put each file at `paths` back as the last commit has it, as git's `checkout
HEAD` does: the next commit then has no change to it. The changed file goes to
the Trash first, so the Finder's Put Back can bring its changes back. Changes
that aren't saved are written to it before it goes. A page that shows the file
shows the last commit's text. A toast says how it went.
"""
undo_changes!(e, paths::AbstractVector) = begin
  undone = filter(p -> undo_changes!(e, p), paths)
  Git.forget!()   # git is asked again, so the file's letter goes
  failed = setdiff(paths, undone)
  say_result!(e, !isempty(failed) ? "Ladder couldn't undo the changes to " * join(basename.(failed), ", ", " and ") * "." :
                 length(undone) == 1 ? "$(basename(only(undone))) is back as the last commit has it. " * key_tip("Your changed copy is in the Trash.") :
                 "$(length(undone)) files are back as the last commit has them. " * key_tip("Your changed copies are in the Trash."))
  nothing
end

"Put the file at `path` back as the last commit has it, and move the changed file to the Trash. It's true when the file is back."
undo_changes!(e, path::AbstractString) = begin
  root = Git.top(path)
  isempty(root) && return false
  rel = relpath(path, root)
  # Without the last commit's copy, the changed file stays where it is
  was = Git.committed(root, rel)
  was === nothing && return false
  b = get(e.buffers, path, nothing)
  b !== nothing && dirty(b) && save!(b)
  ispath(path) && !trasher[](path) && return false
  done, _ = Git.act(root, `checkout HEAD -- $rel`)
  # When git couldn't, the file still gets the last commit's text
  done || write(path, was)
  b === nothing || refresh!(b)
  true
end

"Open a Finder (or Explorer) window on the folder of the file at `path`, with the file selected"
show_in_finder(path) = begin
  ispath(path) || return nothing
  if Sys.isapple()
    run(pipeline(`open -R $path`, stdout=devnull, stderr=devnull), wait=false)
  elseif Sys.iswindows()
    run(pipeline(`explorer.exe /select,$(abspath(path))`, stdout=devnull, stderr=devnull), wait=false)
  else
    show_in_files([path])
  end
  nothing
end

"""
Have the file manager of a Linux desktop show the files and folders at `paths`
selected in their folder. Most of them listen for that on the session's message
bus. When none answers, the folder opens in whatever opens folders.
"""
show_in_files(paths) = begin
  urls = "[" * join(("'file://$(address_path(abspath(p)))'" for p in paths), ", ") * "]"
  asked = `gdbus call --session --dest org.freedesktop.FileManager1 --object-path /org/freedesktop/FileManager1 --method org.freedesktop.FileManager1.ShowItems $urls ""`
  folder = dirname(abspath(first(paths)))
  @async try
    done = try success(pipeline(asked, stdout=devnull, stderr=devnull)) catch; false end
    done || run(pipeline(`xdg-open $folder`, stdout=devnull, stderr=devnull), wait=false)
  catch
  end
  nothing
end

"Open a Finder window with the files and folders at `paths` selected in it"
show_in_finder(paths::AbstractVector) = begin
  there = filter(ispath, paths)
  isempty(there) && return nothing
  if Sys.iswindows()
    return show_in_finder(first(there))
  end
  Sys.isapple() || return show_in_files(there)
  with_pool() do
    urls = msg(cls("NSMutableArray"), "array")
    foreach(p -> msg(urls, "addObject:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(p))), there)
    msg(msg(cls("NSWorkspace"), "sharedWorkspace"), "activateFileViewerSelectingURLs:", urls)
  end
  nothing
end

"""
Do what the item `name` of the menu of several files says to each of the
files and folders at `paths`, as `several_menu` lists them. Copy Path
copies all of them, a line for each, Show in Finder shows them all in one
Finder window, and Undo Changes says how it went in one toast.
"""
several_act!(e, paths, name) =
  name == "Copy Path" ? clipboard(join(paths, "\n")) :
  name == "Show in Finder" ? show_in_finder(paths) :
  name == "Undo Changes" ? undo_changes!(e, paths) :
  (foreach(p -> file_act!(e, p, name), paths); nothing)

"""
Show the menu of the file or the folder in the sidebar that the mouse is over,
if it's over one, or of the file of a tab. Under the files, it's the menu of
the sidebar's own folder, unless a kind of folder lists what it holds its own way.
"""
file_menu!(e, w) = begin
  e.panel || return
  # The mouse finds the item of the row that it's over, in either tree
  tab = Tree.item_under(tab_tree(e), w)
  tab !== nothing && tab.parent === tab_tree(e) && return tab_menu!(e, w, tab.firstchild.path)
  tree = file_tree(e)
  item = Tree.item_under(tree, w)
  if item === nothing
    (w.mouse[2] > bar_bottom(e) && isdir(e.folder) && ishovered(node!(Sidebar, e, :sidebar)) && files_listed(e)) || return
    return file_menu!(e, w, e.folder, items=Any[FOLDER_MENU; "-"; favourite_item(e.folder); theme_item(e.folder)])
  end
  item.firstchild isa FileLabel || return
  path = item.firstchild.path
  # The tree takes the keyboard, so the file that the menu is for stays marked
  focus(tree)
  tree.focused = item
  file_menu!(e, w, path)
end

"""
A path in the folder `dir` for something new called `base`, with the ending
`ending`, that nothing has yet: `base` itself, or else `base` with 2, 3 and so
on after it, as the Finder does. A page that's open and not saved yet has its path.
"""
free_path(e, dir, base, ending="") = begin
  # A link to a web page leads to no file, so `ispath` doesn't see it
  taken(p) = ispath(p) || islink(p) || haskey(e.buffers, p)
  path = joinpath(dir, base * ending)
  n = 2
  while taken(path)
    path = joinpath(dir, "$base $n$ending")
    n += 1
  end
  path
end

"Make a new empty page in the folder `dir` and show it. Its name is a text field in the sidebar, to type the name it should have."
new_page!(e, dir) = begin
  path = free_path(e, dir, "Untitled", ".md")
  try touch(path) catch; return end   # the disk said no
  open!(e, path)
  list_files!(e)
  rename!(e, path, new=:page)
  nothing
end

"""
Make a new terminal in the folder `dir` and show it: an empty file called
Terminal.vt, which gets a shell in that folder as soon as it shows. The file
keeps what the terminal shows: see "a terminal's file".
"""
new_terminal!(e, dir) = begin
  path = free_path(e, dir, "Terminal", ".vt")
  try touch(path) catch; return end   # the disk said no
  open!(e, path)
  list_files!(e)
  nothing
end

"Make a new empty folder in the folder `dir`, and show `dir` in the sidebar. The new folder's name is a text field, to type the name it should have."
new_folder!(e, dir) = begin
  path = free_path(e, dir, "Untitled")
  try mkdir(path) catch; return end
  dir == e.folder ? list_files!(e) : go_folder!(e, dir)
  rename!(e, path, new=:folder)
  nothing
end

"""
Make a copy of the file or the folder at `path` beside it, with a name like
"notes copy.md", as the Finder does. A page with changes that aren't saved is
copied with them.
"""
duplicate!(e, path) = begin
  ispath(path) || return
  folder = isdir(path)
  dup = free_path(e, dirname(path), (folder ? basename(path) : title(path)) * " copy", folder ? "" : splitext(path)[2])
  try cp(path, dup) catch; return end
  b = get(e.buffers, path, nothing)
  b !== nothing && dirty(b) && writes(b) && write(dup, join(b.lines, "\n"))
  list_files!(e)
  nothing
end

"The text field that a file's new name is typed in"
renamer(e) = node!(e, :renamer) do
  TextInput(placeholder="", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"What kind of new thing the file that's being renamed is, when it was made a moment ago to be given its name: see `rename!`"
@def mutable struct NewlyMade
  kind::Union{Nothing,Symbol} = nothing   # :page, :folder, :file or :link, or nothing for a file that was there already
end

"The file or the folder that's being renamed in a window"
@def mutable struct Renaming
  path::Union{Nothing,String} = nothing   # its path, or nothing when none is being renamed
  at::Symbol = :sidebar                   # where its name is a text field: :sidebar, :title, :desktop or :table
end

"""
Start to rename the file or the folder at `path`. Its name becomes a text
field, in the sidebar, the top bar, a desktop or a folder's table, as `at` says. Each shows the whole
name, so the field has the whole name. The part of a file's name before its
ending is selected, and all of a folder's name, since a folder has no ending.
`new` is the kind of thing that it is when it was made a moment ago to be
given its name, like :page. A :link isn't made yet: its field is empty, to
type what it leads to. See "a new link".
"""
rename!(e, path; at=:sidebar, new=nothing) = begin
  i = renamer(e)
  i.color = colours.ink
  link = new == :link
  i.text = link ? "" : basename(path)
  i.placeholder = link ? "A web address, or the path of a file or a folder" : ""
  i.anchor, i.cursor = 0, length(link || no_ending(path) ? i.text : title(path))
  r = state_of(e, Renaming)
  r.path = path
  r.at = at
  got = focus(i)
  new === nothing || (state_of(e, NewlyMade).kind = new)
  got
end

"The path of the file that's being renamed in `at`: the `:sidebar`, the `:title`, a `:desktop` or a folder's `:table`. It's \"\" when none is."
renaming(e, at) = (r = state_of(e, Renaming); r.at == at ? something(r.path, "") : "")

making_link(e, at) = state_of(e, NewlyMade).kind == :link ? renaming(e, at) : ""

"True when the name of the file or the folder at `path` has no ending: a folder's, or a link's to a web page, like x.com"
no_ending(path) = isdir(path) || web_link(path) !== nothing

"""
Take the text field away. The keyboard goes back to the sidebar, or to the
page when the field was in the top bar or a folder's table, or was the name of a new page.
"""
stop_rename!(e) = begin
  r = state_of(e, Renaming)
  r.path = nothing
  made = state_of(e, NewlyMade)
  new, made.kind = made.kind, nothing
  at, r.at = r.at, :sidebar
  at == :desktop ? focus_desktop!(e) : at in (:title, :table) || new == :page ? focus(e) : focus(file_tree(e))
end

"Return gives the file the name that's typed, and esc leaves it with the name it has"
rename_key!(e, K) = begin
  unmodified(e) || return nothing
  if K == Keys.escape
    stop_rename!(e)
  elseif K == Keys.enter && state_of(e, NewlyMade).kind == :link
    link_typed!(e)
  elseif K == Keys.enter && finish_rename!(e)
    stop_rename!(e)
  end
  nothing
end

"A click somewhere else while a file is renamed gives the file the name that's typed"
ended_rename!(e) = begin
  w = window_of(e)
  r = state_of(e, Renaming)
  (w === nothing || r.path === nothing || w.focus === renamer(e)) && return
  finish_rename!(e)
  r.path = nothing
  r.at = :sidebar
  state_of(e, NewlyMade).kind = nothing
  nothing
end

"""
Give the file or the folder that's being renamed the name in the text field.
A file keeps its ending, like .md, unless the name is typed with one: a
Markdown ending, or the ending it has. A folder has no ending, so a dot in its
name is only part of the name. It's false when another file or folder has
that name already, and then nothing changes.
"""
finish_rename!(e) = begin
  state_of(e, NewlyMade).kind == :link && return make_link!(e) !== false
  old = something(state_of(e, Renaming).path, "")
  name = String(strip(renamer(e).text))
  (isempty(old) || isempty(name) || occursin('/', name)) && return true
  ending = no_ending(old) ? "" : splitext(old)[2]
  typed = ismarkdown(name) || lowercase(splitext(name)[2]) == lowercase(ending)
  new = joinpath(dirname(old), typed ? name : name * ending)
  new == old && return true
  # A Mac's disk takes Notes.md and notes.md to be one file, so a change of capitals isn't a clash
  (ispath(new) || islink(new)) && lowercase(new) != lowercase(old) && return false
  # A page that was made a moment ago has no links to it yet, though pages can link to its name, Untitled
  move!(e, old, new, links=state_of(e, NewlyMade).kind === nothing)
  true
end

# --- a new link ---
#
# New Symlink, in the menu of a folder's page, shows a row under the rows of
# its table, with a field to type what the link leads to: a web address, or the
# path of a file or a folder. A path is from the folder, unless it starts at /
# or ~. A site's name, like github.com, is the address https://github.com.
# Return makes the link, and its name is selected, to type the name it should
# have, as a new folder's is. Its name is the site's, like github.com, or the
# name of the file or the folder. Esc makes no link. Neither does what's typed
# when it's none of these: a toast says so, and the field stays.

"""
Return in the field of a new link makes the link, and then its name is
selected in its row, to type the name it should have. When what's typed leads
nowhere, the field stays.
"""
link_typed!(e) = begin
  at = state_of(e, Renaming).at
  made = make_link!(e)
  made === false && return nothing
  stop_rename!(e)
  made isa String && rename!(e, made; at, new=:file)
  nothing
end

"""
Make the link that the field of a new link says it leads to, in the folder
that it's made in. It's the path of the link, or nothing when nothing's typed,
or false when what's typed leads nowhere, and then a toast says why.
"""
make_link!(e) = begin
  at = something(state_of(e, Renaming).path, "")
  typed = String(strip(renamer(e).text))
  (isempty(at) || isempty(typed)) && return nothing
  dir = dirname(at)
  to = link_target(typed, dir)
  if to === nothing
    say_result!(e, "$typed isn't a web address, and no file or folder has that path.", title="No link made")
    return false
  end
  path = free_path(e, dir, link_name(to))
  try
    symlink(to, path)
  catch err
    say_result!(e, sprint(showerror, err), title="No link made")
    return false
  end
  # The table of its folder reads it at once, so the field of its name has a row to show in
  t = get(e.nodes, (:folder_table, dir), nothing)
  t isa FolderTable && (t.read = 0.0; folder_items!(e, t); show_row!(t, path))
  list_files!(e)
  path
end

"""
What a link in the folder `dir` leads to when `typed` says so: a web address
as it is, the path of a file or a folder that's there, or https:// and a site's
name like github.com. It's nothing when `typed` is none of these.
"""
link_target(typed::AbstractString, dir) = begin
  isremote(typed) && return String(typed)
  path = normpath(joinpath(dir, expanduser(typed)))
  if ispath(path)
    path = rstrip(path, '/')
    return isempty(path) ? "/" : String(path)
  end
  occursin(r"^[\w-]+(\.[\w-]+)*\.[a-z]{2,}(:\d+)?([/?#]\S*)?$"i, typed) ? "https://" * typed : nothing
end

"The name that a new link to `to` has: the name of the site, without www., or the name of the file or the folder"
link_name(to::AbstractString) = begin
  m = isremote(to) ? match(r"^https?://(?:www\.)?([^/?#:@]+)"i, to) : nothing
  name = m === nothing ? basename(to) : m[1]
  isempty(name) ? "Untitled" : String(name)
end

"True when `p` is the path `at`, or the path of something in the folder at `at`"
inside_path(p, at) = p == at || startswith(p, at * "/")

"The path that `p` gets when what's at `old` gets the path `new`. What's in a folder moves with it."
repath(p, old, new) = inside_path(p, old) ? new * p[ncodeunits(old)+1:end] : p





"""
Give the file or the folder at `old` the path `new`: on the disk, and in
everything the editor keeps by path. The files in a folder go with it, so a
file of the folder that shows, or that's open with changes, keeps showing.
The links to it in the pages of its project change to match, unless `links`
is false. See "links that follow a rename".
"""
move!(e, old, new; links=true) = begin
  bring_all_back!(e, inside=old)   # a page that an agent works on behind the window goes there again under its new name
  found = links && ispath(old) ? links_into(e, old, new) : nothing
  # A link to a web page leads to no file, so `ispath` doesn't see it, but it's on the disk
  if ispath(old) || islink(old)
    try
      Base.Filesystem.rename(old, new)
    catch
      return   # the disk said no, so it keeps its name
    end
  end
  to(p) = repath(p, old, new)
  for p in paths_inside(e.buffers, old)
    b = e.buffers[to(p)] = pop!(e.buffers, p)
    b.path = to(p)
  end
  # Going back to the file still finds it, and its tab stays open
  map!(to, e.back, e.back)
  map!(to, e.ahead, e.ahead)
  for t in tabs(e)
    t.path = tab_target(to(tab_path(t)))
  end
  toasts_moved!(to)   # a toast of the page still shows in its tab
  foreach(k -> e.nodes[(k[1], to(k[2]))] = pop!(e.nodes, k), nodes_inside(e, old, kinds=(:read, :outline)))
  for item in items(file_tree(e), hidden=true)
    item.firstchild.path = to(item.firstchild.path)
  end
  e.folder = to(e.folder)
  desktop_moved!(e, old, new)   # an icon of a desktop keeps its place under its new name
  # The table of its folder is read again at once, so its row has the new name now, not a second later
  t = get(e.nodes, (:folder_table, dirname(old)), nothing)
  t isa FolderTable && (t.read = 0.0)
  found === nothing || relink!(e, found, old, new)
  list_files!(e)
end

# --- the commands of a file and of a folder --------------------------------------------------
#
# Each takes a file or a folder by its type, so it shows in the palette while
# one is in focus, and works on the nearest: the row of the sidebar that the
# arrows are on, or else the file that shows. A command of a folder works on
# the folder that holds that file.

# The name is typed where it shows: in the sidebar, or in the top bar when the sidebar doesn't list it
rename!(e, @nospecialize(o::FSObject)) = (path = path_of(o); rename!(e, path, at=e.panel && path in e.listed ? :sidebar : :title); nothing)
duplicate!(e, @nospecialize(o::FSObject)) = (duplicate!(e, path_of(o)); nothing)
trash!(e, @nospecialize(o::FSObject)) = (trash!(e, path_of(o)); nothing)
show_in_finder(@nospecialize(o::FSObject)) = show_in_finder(path_of(o))
"Copy the path of the file or the folder `o`, to paste it somewhere"
copy_path(@nospecialize(o::FSObject)) = (clipboard(path_of(o)); nothing)
new_page!(e, d::AbstractDirectory) = new_page!(e, path_of(d))
new_folder!(e, d::AbstractDirectory) = new_folder!(e, path_of(d))
new_terminal!(e, d::AbstractDirectory) = new_terminal!(e, path_of(d))

let group = "The file or the folder in focus"
  add_command!(rename!; group, title="Give the file or the folder another name")
  add_command!(duplicate!; group, title="Make a copy of the file or the folder beside it")
  add_command!(trash!; group, name=:move_to_trash, title="Move the file or the folder to the Trash")
  add_command!(show_in_finder; group, title="Show the file or the folder in the Finder")
  add_command!(copy_path; group, title="Copy the path of the file or the folder")
  add_command!(new_page!; group, title="Make a new page in the folder")
  add_command!(new_folder!; group, title="Make a new folder in the folder")
  # ⌘⇧T makes a terminal at once, in the folder of the file that shows
  add_command!(new_terminal!; group, title="Make a new terminal in the folder", keys="cmd+shift+t")
end

"""
True when the page that shows is an email that came or went, so that its
front matter shows as the top of an email: an .eml file, or a page whose front
matter `said` has who it's from, a date and a subject.
"""
email_shows(e, said) = begin
  b = e.buf
  b.view == :markdown && haskey(said, "date") && (Eml.isemail(b.path) || (haskey(said, "from") && haskey(said, "subject")))
end
