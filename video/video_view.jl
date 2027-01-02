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
@use "github.com/jkroso/UI.jl" px window_of focus redraw_in! SemanticUI Row Column Box Text width height padding radius background border Alignment GrowType WrapMode Icon describe handled ishovered cursor
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress MouseMove onkey onmouse
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use "./cut" => Cuts
@use "./view" => Videos
@use "./media" => Media
@use "../base" exports...
@use "../additions" exports...
@use "../agent/window" WINDOW_ROUND agent_shows page_card_round
@use "../code/levels_view" page_levels
@use "../paths" relative

export CutFile, VideoDirectory, PROJECT_FILE, project_path, cut_shown, cut_part, new_video!, MediaRow, VideoFolderRow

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
  state_of(e, VideoTickState).active = true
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

# The toolbar has the top bar's ladder, as tall as its buttons. A click on the ladder goes down to the `.cut` file's text.
Videos.levels_button(v::Videos.VideoView) = (e = _video_editor(v); e === nothing ? nothing : page_levels(e, 26px))

Videos.edge_rounds(v::Videos.VideoView) = begin
  e = _video_editor(v)
  (e !== nothing && crumb_in_page(e)) || return nothing
  agent_shows(e) && return ((l, r) = page_card_round(e); (l, r, r, l))
  e.full_screen ? nothing : ntuple(_ -> WINDOW_ROUND, 4)
end

# --- lifecycle & commands ------------------------------------------------------------

@def mutable struct VideoTickState
  active::Bool = false
end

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

"Release an unmodified, idle video editor when leaving its file, or drop native players/image cache if kept."
leave_video!(e, path) = begin
  isempty(path) && return nothing
  for key in ((:video, path), (:video, isdir(stat_of(path)) ? joinpath(path, PROJECT_FILE) : path))
    v = get(e.nodes, key, nothing)
    v isa Videos.VideoView || continue
    busy = !isempty(v.transcripts.active) || (v.export_job !== nothing && !v.export_job.done)
    if !Videos.edited(v) && !busy
      vpath = v.path
      Videos.close!(v)
      delete!(e.nodes, key)
      delete!(e.nodes, (:media_rows, vpath))
      dir = isempty(vpath) ? "" : dirname(vpath)
      if !isempty(dir)
        for k in collect(keys(e.nodes))
          k isa Tuple && length(k) == 2 && (k[1] === :media_row || k[1] === :video_folder_row) && startswith(String(k[2]), dir) && delete!(e.nodes, k)
        end
      end
    else
      Videos.pause!(v)
      Videos.Playback.close!(v.pool)
      Videos.Compose.clear!(v.image_cache)
    end
  end
  nothing
end

"""
Maintain open video views that are not currently visible: return focus if one still
holds it, pause playback, poll running exports/transcriptions, and drop views whose
`.cut` file has been deleted.
"""
video_tick!(e) = begin
  ts = state_of(e, VideoTickState)
  ts.active || return nothing
  vs = videos(e)
  if isempty(vs)
    ts.active = false
    return nothing
  end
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

# --- the files of a video's folder, in the sidebar ------------------------------------
#
# The sidebar is the video's media pane. It lists the video's folder as the tree
# does, and under each folder, the video, sound and picture files that it holds.
# Each of those shows a picture of itself, its length and how often the video
# uses it. A drag puts it on the timeline where it lands, and a click selects the
# clips that show it. While the mouse is over one, the timeline outlines them.

"A video, sound or picture file of a video's folder, in the sidebar"
@def mutable struct MediaRow <: SemanticUI
  path::String = ""      # the file's full path
  rel::String = ""       # its path from the video's folder, as a clip names it
  project::String = ""   # the path of the video's project.cut
  kind::Symbol = :video
  uses::Int = 0          # how many clips show it
  inset::Bool = false    # it's in a folder of the video's folder, so it sits under that folder's row
end

"Any other folder or file of a video's folder, in the sidebar: a click opens it, as it does in the tree"
@def mutable struct VideoFolderRow <: SemanticUI
  path::String = ""
end

"The video editor of the project of the folder `d`, or `nothing` before the page has made it"
folder_video(e, d::VideoDirectory) = (v = get(e.nodes, (:video, project_path(d)), nothing); v isa Videos.VideoView ? v : nothing)

"""
The sidebar of a video's folder lists the folder with its video, sound and picture
files under the folders that hold them (see `MediaRow`). Until the page has made the
video's editor, it's the tree.
"""
folder_view(e, d::VideoDirectory) = (v = folder_video(e, d); (list=v === nothing ? nothing : media_list(e, d, v), bar=nothing))

"""
The rows of the sidebar of the video folder `d`, whose video is `v`: each folder and
file that the tree lists, and under each folder the video, sound and picture files in
it. A folder of exports lists none.
"""
function media_list(e, d::VideoDirectory, v::Videos.VideoView)
  top = string(d.path)
  files = Videos.refresh_media_bin!(v; force=false)   # the folder's media, read again every 2 seconds
  uses = Videos._media_uses(v)
  shown = String[]
  row(rel, inset) = begin
    path = normpath(joinpath(top, rel))
    r = node!(MediaRow, e, (:media_row, path))
    r.path, r.rel, r.project, r.inset = path, rel, v.path, inset
    r.kind, r.uses = Media.media_kind(path), get(uses, abspath(path), 0)
    push!(shown, path)
    r
  end
  rows = Any[]
  for path in e.listed
    rel = relative(path, top)
    if rel in files
      push!(rows, row(rel, false))
    else
      push!(rows, node!(() -> VideoFolderRow(path=path), e, (:video_folder_row, path)))
      isdir(path) && append!(rows, [row(f, true) for f in files if dirname(f) == rel])
    end
  end
  # The timeline outlines the clips of the file under the mouse: see `Videos.hovered_file`
  e.nodes[(:media_rows, v.path)] = shown
  Column(width(grow=grow), Alignment.Start, padding(0px, 8px, 12px, 8px), rows...,
    Box(width(grow=grow), padding(10px, 4px, 0px, 4px), Alignment.Start,
      Text(isempty(files) ? "Drop video, sound or picture files on the window to add them to the video." :
           "Drag a file onto the timeline to use it. A click on one selects its clips.",
           size=11px, family=SANS, color=colours.faint, wrap=WrapMode.words)))
end

"The name of the file at `path` in a row of the sidebar, or the field that renames it"
row_name(e, path, name) = renaming(e, :sidebar) == path ?
  Box(width(grow=grow), height(22px), padding(5px, 0px), radius(4px), Alignment.Start, background(colours.bg),
      border(1px, :solid, colours.accent), renamer(e)) :
  Box(width(grow=grow), Alignment.Start, clip_x=true, name)

"What the sidebar says of a file of the video `v`: its length, or the size of a picture, and how often the video uses it"
function media_facts(v::Videos.VideoView, r::MediaRow)::String
  info = Videos._probe_nonblocking!(v, r.path)
  size = info === nothing ? "" : r.kind != :image ? Cuts.format_time(info.dur) :
    info.width > 0 && info.height > 0 ? "$(info.width)×$(info.height)" : ""
  join(filter(!isempty, [size, Videos._uses_words(r.uses)]), " · ")
end

describe(r::MediaRow) = begin
  e = editor(r)
  v = get(e.nodes, (:video, r.project), nothing)
  made = v isa Videos.VideoView
  Row(width(grow=grow), height(37px), padding(0px, 8px, 0px, r.inset ? 22px : 0px), child_gap=8px, Alignment.Center,
      radius(3px), name="Media", background(ishovered(r) ? colours.hover : clear),
    made ? Videos._media_thumb(v, r.kind, r.path; w=48, h=27) : Box(width(48px), height(27px)),
    Column(width(grow=grow), child_gap=6px, Alignment.Start,
      row_name(e, r.path, label(basename(r.path), color=colours.ink)),
      Box(label(made ? media_facts(v, r) : "", 11px, color=colours.dim))))
end

cursor(::MediaRow) = :hand

"""
A press on a file starts to drag it to the timeline, or selects its clips if the
button comes up without a move: see `Videos._start_media_drag!`. While the page
shows something else, it shows the video.
"""
onkey(r::MediaRow, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(r)
  v = get(e.nodes, (:video, r.project), nothing)
  if v isa Videos.VideoView && video_shown(e) && _shown_video_path(e) == r.project
    Videos._start_media_drag!(v, r.rel, ev)
  else
    d = object(e, dirname(r.project))
    d === nothing || open!(e, d)
  end
  handled
end

# Each move of a drag comes to the row that was pressed, and goes on to the video
onmouse(r::MediaRow, ev::MouseMove) = begin
  v = get(editor(r).nodes, (:video, r.project), nothing)
  if Keys.mouse_left in ev.window.keys && v isa Videos.VideoView && v.drag !== nothing && v.drag.kind == :media_place
    Videos._update_media_drag!(v, Videos.num(ev.position[1]), Videos.num(ev.position[2]), ev.window)
  end
  handled
end

onkey(r::MediaRow, ev::KeyPress{Keys.mouse_right}) = (file_menu!(editor(r), ev.window, r.path); handled)

describe(r::VideoFolderRow) = begin
  e = editor(r)
  o = object(e, r.path)
  shows = r.path == e.buf.path
  # A file that Ladder only shows is fainter until it's the file that shows, as in the tree
  ink = o isa AbstractDirectory || shows ? colours.ink : colours.dim
  Row(width(grow=grow), height(28px), padding(0px, 8px, 0px, 0px), child_gap=4px, Alignment.Center,
      radius(3px), name="File", background(ishovered(r) ? colours.hover : clear),
    Box(width(18px), height(grow=grow), Alignment.Center, Icon(o === nothing ? "file-earmark" : entry_icon(o), size=13px, color=colours.dim)),
    row_name(e, r.path, label(basename(r.path), color=ink, weight=shows ? "Semibold" : "")))
end

cursor(::VideoFolderRow) = :hand

onkey(r::VideoFolderRow, ::KeyPress{Keys.mouse_left}) = begin
  e = editor(r)
  o = object(e, r.path)
  if o isa AbstractDirectory
    open!(e, o)
  elseif r.path != e.buf.path
    o === nothing ? open!(e, r.path) : open!(e, o)
  end
  handled
end

onkey(r::VideoFolderRow, ev::KeyPress{Keys.mouse_right}) = (file_menu!(editor(r), ev.window, r.path); handled)

# While the sidebar lists the video's folder, its files are there, so the editor has no Media panel
Videos.media_elsewhere(v::Videos.VideoView) = begin
  e = _video_editor(v)
  d = e === nothing ? nothing : directory(e)
  d isa VideoDirectory && project_path(d) == v.path
end

# The timeline outlines the clips of the file that the mouse is over in the sidebar
Videos.hovered_file(v::Videos.VideoView) = begin
  e = _video_editor(v)
  if e !== nothing
    for path in get(e.nodes, (:media_rows, v.path), String[])
      r = get(e.nodes, (:media_row, path), nothing)
      r isa MediaRow && ishovered(r) && return abspath(path)
    end
  end
  invoke(Videos.hovered_file, Tuple{Any}, v)
end
