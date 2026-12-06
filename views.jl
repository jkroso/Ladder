# What the window asks of the object of a folder or a file, to show it: what
# the sidebar lists of it and how, its icon and its name there, and what the
# page shows for it. This file only names these functions. main.jl gives each
# its usual methods, and a kind of folder gives methods for its own type, in
# main.jl or in a file of its own, like the pages of the Mac's own folders.
#
#     page_view(e, d::DownloadsDirectory) = ...   # the page of the Downloads folder
#     entry_icon(o::TrashDirectory) = "trash"     # its icon in the sidebar

export entries, entry_icon, entry_name, entry_marks, folder_view, page_view, page_fills, page_first, page_foot, crumb_in_page,
       crumb_pins, page_edited, tab_summary

"What the sidebar of the editor `e` lists of the directory `d`"
function entries end

"The icon that the object `o` has in the sidebar"
function entry_icon end

"The name that the object `o` has in the sidebar"
function entry_name end

"What follows the name of the object `o` in its row of the sidebar of the editor `e`: nodes, or `()`"
function entry_marks end

"What the line under the name of the tab of the object `o` says in the editor `e`, in place of the folder that `o` is in: words, or nothing"
function tab_summary end

"How the sidebar of the editor `e` lists the directory `d`: `(list=..., bar=...)`"
function folder_view end

"What the page of the editor `e` shows for the object `o`, a file or a folder: a node, or nothing to leave Ladder's own viewer"
function page_view end

"True when what `page_view` gives for the object `o` is as wide as the window has room for"
function page_fills end

"True when what `page_view` gives for the object `o` runs up to the top of the window and shows the file's path itself"
function crumb_in_page end

"True when the path that what `page_view` gives for the object `o` shows itself can be pinned, as a video's top bar has room for"
function crumb_pins end

"True when what `page_view` gives for the object `o` has changes that aren't in its file, as a SolidCraft design can have"
function page_edited end

"True when a window that's opened on the folder `d` shows what `page_view` gives for it first"
function page_first end

"What shows under the text of the page `o`, which the directory `d` holds, in the editor `e`: a node, or nothing"
function page_foot end
