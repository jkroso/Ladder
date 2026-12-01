# A non-destructive video project in Ladder: `.cut` files and `VideoDirectory` folders
#
# A `.cut` file opens directly into Ladder's interactive video editor (`video/view.jl`),
# covering the page's whole space and showing the file path in its top toolbar.
# Pressing ⌘E steps down to the raw `.cut` text (saving any visual edits first),
# where you can edit the file directly and step back up with ⌘E to reload the
# timeline immediately.
#
# A folder becomes a `VideoDirectory` ONLY when its `.ladder` file declares
# `Ladder.VideoDirectory` (for example via Show Folder As → Video, or New Video):
# plain folders containing a `project.cut` file are never auto-detected.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" px window_of focus redraw_in! SemanticUI
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use "./cut" => Cuts
@use "./view" => Videos
@use "../base" exports...
@use "../additions" exports...
@use "../agent/window" WINDOW_ROUND agent_shows page_card_round
@use "../code/levels_view" page_levels

export CutFile, VideoDirectory, PROJECT_FILE, project_path, cut_shown, cut_part, new_video!

const CutFile = Union{FS.File{:cut},FS.File{:CUT}}

"A folder that Ladder opens as a video project on its `project.cut` timeline (declared via `.ladder`)."
@def struct VideoDirectory <: AbstractDirectory end

# Subfolders inside a video project resolve normally through `folder_kind`
FS.kind(::VideoDirectory, path::FSPath) = folder_kind(path)

entry_icon(::VideoDirectory) = "film"
push!(BLOCK_ICONS, "film", "skip-start-fill", "caret-left-fill", "play-fill", "pause-fill",
      "caret-right-fill", "skip-end-fill", "x-lg", "lock-fill", "slash-circle",
      "collection-play", "card-text", "sliders", "arrow-counterclockwise", "arrow-clockwise", "save", "box-arrow-up")

const PROJECT_FILE = "project.cut"
project_path(d::VideoDirectory) = joinpath(path_of(d), PROJECT_FILE)
# The icons of the video Inspector's buttons, and of the Media panel's files
push!(BLOCK_ICONS, "eye", "eye-slash", "unlock", "volume-up-fill", "volume-mute-fill", "text-left",
      "text-center", "text-right", "chevron-left", "chevron-right", "image", "music-note-beamed")
folder_preview_path(d::VideoDirectory) = (p = project_path(d); isfile(p) ? p : nothing)

"A click on a `VideoDirectory` in the sidebar opens it in the page and lists its folder."
open!(e, d::VideoDirectory; record=true) = (open!(e, string(d.path); record); go_folder!(e, string(d.path)))

"True when the page shows a `.cut` file at one of its levels: editor, text, hex, or bits"
cut_page(b::Buffer) = b.view in FILE_VIEWS && lowercase(splitext(b.path)[2]) in CUTS && isfile(b.path)

"True when the page shows a `.cut` file directly in the video editor"
cut_shown(e) = e.buf.view == :file && hosted(e) === nothing && cut_page(e.buf)

"True when the page shows a video project (either a `.cut` file or a `VideoDirectory`) in the video editor"
video_shown(e) = e.buf.view == :file && hosted(e) === nothing && (page_object(e) isa Union{CutFile,VideoDirectory})

function _shown_video_path(e)
  o = page_object(e)
  o isa CutFile ? string(o.path) : o isa VideoDirectory ? project_path(o) : nothing
end

function _in_node(node, target)::Bool
  n = node
  while n !== nothing
    n === target && return true
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  false
end

function _video_editor(node)
  n = node
  while n !== nothing
    n isa Editor && return n
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  nothing
end

"""
Return the cached `Videos.VideoView` for `path` in `e`.
When `scaffold=true` (opening a `VideoDirectory`), writes a default empty `project.cut`
if it does not yet exist and the directory is writable. Reloads automatically if the
file changed on disk while the editor has no unsaved edits, and manages keyboard focus.
"""
function cut_part(e, path::AbstractString; scaffold::Bool=false)
  p = String(path)
  if scaffold && !isfile(p)
    dir = dirname(p)
    if isdir(dir) && iswritable(dir)
      try write(p, Cuts.format_cut(Cuts.default_cut())) catch end
    end
  end
  v = node!(() -> Videos.VideoView(path=p), e, (:video, p))
  if v.doc !== nothing && isfile(p) && !Videos.edited(v)
    mt = Float64(mtime(p))
    mt != v.disk_mtime && Videos.reload!(v)
  end
  w = window_of(e)
  if w !== nothing
    (w.focus === e || w.focus === nothing) && e.popup == :none && focus(v)
    e.popup != :none && _in_node(w.focus, v) && focus(e)
  end
  v
end

# --- Ladder page & chrome hooks ------------------------------------------------------

page_view(e, o::CutFile) = cut_part(e, string(o.path))
page_view(e, d::VideoDirectory) = cut_part(e, project_path(d); scaffold=true)
page_first(e, ::VideoDirectory) = true
page_fills(e, ::CutFile) = true
page_fills(e, ::VideoDirectory) = true
page_covers(e, ::CutFile) = true
page_covers(e, ::VideoDirectory) = true
crumb_in_page(e, ::CutFile) = true
crumb_in_page(e, ::VideoDirectory) = true
# The video's top bar has room for the whole path, so a click on the file's name pins it there
crumb_pins(e, ::CutFile) = true
crumb_pins(e, ::VideoDirectory) = true

page_edited(e, o::CutFile) = (v = get(e.nodes, (:video, string(o.path)), nothing); v isa Videos.VideoView && Videos.edited(v))
page_edited(e, d::VideoDirectory) = (v = get(e.nodes, (:video, project_path(d)), nothing); v isa Videos.VideoView && Videos.edited(v))

Videos.file_part(v::Videos.VideoView, room, ground) = begin
  e = _video_editor(v)
  e !== nothing && crumb_in_page(e) ? page_crumb(e, room, ground) :
    invoke(Videos.file_part, Tuple{Any,Any,Any}, v, room, ground)
end

Videos.corner_room(v::Videos.VideoView) = (e = _video_editor(v); e !== nothing && crumb_in_page(e) ? bar_corner(e) : 0px)

Videos.button_line(v::Videos.VideoView) = (e = _video_editor(v); e !== nothing && crumb_in_page(e) && under_bar(e) == 0px ? TOPBAR_H / 2 : nothing)

# The toolbar has the top bar's snake or ladder, as tall as its buttons. A click on the ladder goes down to the `.cut` file's text.
Videos.levels_button(v::Videos.VideoView) = (e = _video_editor(v); e === nothing ? nothing : page_levels(e, 26px))

Videos.edge_rounds(v::Videos.VideoView) = begin
  e = _video_editor(v)
  (e !== nothing && crumb_in_page(e)) || return nothing
  agent_shows(e) && return ((l, r) = page_card_round(e); (l, r, r, l))
  e.full_screen ? nothing : ntuple(_ -> WINDOW_ROUND, 4)
end

# --- lifecycle & commands ------------------------------------------------------------

"The video editors that are open in the window of `e`"
videos(e) = Videos.VideoView[v for (key, v) in e.nodes if key isa Tuple && length(key) == 2 && key[1] === :video && v isa Videos.VideoView]

"The video editors of the window of `e` that have unsaved changes"
unsaved_videos(e) = filter(Videos.edited, videos(e))

"Close every video editor of the window of `e`: the window has closed"
close_videos!(e) = begin
  for v in videos(e)
    Videos.close!(v)
    delete!(e.nodes, (:video, v.path))
  end
  nothing
end

"""
Maintain open video views that are not currently visible: return focus if one still
holds it, pause playback, poll running exports/transcriptions, and drop views whose
`.cut` file has been deleted.
"""
video_tick!(e) = begin
  vs = videos(e)
  isempty(vs) && return nothing
  shown_path = video_shown(e) ? _shown_video_path(e) : nothing
  shown = shown_path === nothing ? nothing : get(e.nodes, (:video, shown_path), nothing)
  w = window_of(e)
  for v in vs
    v === shown && continue
    w !== nothing && _in_node(w.focus, v) && focus(e)
    if !isfile(v.path)
      Videos.close!(v)
      delete!(e.nodes, (:video, v.path))
      continue
    end
    Videos.pause!(v)
    Videos.poll_background!(v) && redraw_in!(e, 0.05)
  end
  nothing
end

function _create_video_project!(e, dir::AbstractString)
  path = free_path(e, dir, "Video")
  mkpath(path)
  write(joinpath(path, FOLDER_PAGE),
        "Ladder shows this folder as a kind of its own: Video.\n\n```julia\nLadder.VideoDirectory\n```\n")
  proj = joinpath(path, PROJECT_FILE)
  isfile(proj) || write(proj, Cuts.format_cut(Cuts.default_cut()))
  folder_pages!(path)
  Base.invokelatest() do
    list_files!(e)
    find_object_again!(e)
    d = try FS.get(FSPath(path)) catch; nothing end
    d isa AbstractDirectory ? open!(e, d) : open!(e, path)
  end
  path
end

"Create a new video project folder with `.ladder` and starter `project.cut`, and open it."
new_video!(e, d::AbstractDirectory) = _create_video_project!(e, path_of(d))
new_video!(e) = begin
  p = e.buf.path
  dir = isdir(p) ? p : (!isempty(p) && isdir(dirname(p))) ? dirname(p) : isdir(e.folder) ? e.folder : homedir()
  _create_video_project!(e, dir)
end
add_command!(new_video!, title="New Video: create a new video project folder")
