# Ladder integration for the non-destructive image editor:
# - `ImageDirectory` folder kind (declared via `.ladder` / `OWN_KINDS`,
#   Show Folder As → Image, and New Image), holding `project.art` + assets
# - Standalone `*.art` plain-text layered image files (with `⌘E` source mode)
# - Direct editing of raster image files (`.png`, `.jpg`, `.heic`, `.webp`,
#   `.tiff`, `.bmp`, `.gif`) with smart `⌘S` save / promotion to `ImageDirectory`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" px window_of focus redraw_in! SemanticUI
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use "./doc" => Docs
@use "./view" => Images
@use "../base" exports...
@use "../additions" exports...
@use "../agent/window" WINDOW_ROUND agent_shows page_card_round
@use "../code/levels_view" page_levels

export ArtFile, RasterFile, ImageDirectory, ART_PROJECT_FILE, art_project_path,
       art_page, art_shown, image_shown, image_part, images, unsaved_images,
       close_images!, image_tick!, new_image!, art_preview

const ArtFile = Union{FS.File{:art},FS.File{:ART}}

const RasterFile = Union{
  FS.File{:png},  FS.File{:PNG},
  FS.File{:jpg},  FS.File{:JPG},
  FS.File{:jpeg}, FS.File{:JPEG},
  FS.File{:webp}, FS.File{:WEBP},
  FS.File{:gif},  FS.File{:GIF},
  FS.File{:bmp},  FS.File{:BMP},
  FS.File{:heic}, FS.File{:HEIC},
  FS.File{:heif}, FS.File{:HEIF},
  FS.File{:tif},  FS.File{:TIF},
  FS.File{:tiff}, FS.File{:TIFF},
}

const EditableImageObject = Union{ArtFile,RasterFile,FSObject}

"A folder that Ladder opens as an image composition project on `project.art` (declared via `.ladder`)."
@def struct ImageDirectory <: AbstractDirectory end

FS.kind(::ImageDirectory, path::FSPath) = folder_kind(path)

entry_icon(::ImageDirectory) = "image"
push!(BLOCK_ICONS, "image", "cursor", "crop", "pencil", "arrow-up-right", "type", "1-circle", "eye-slash", "eyedropper",
      "eye", "lock", "sliders", "layout-split", "arrow-counterclockwise", "arrow-clockwise", "save", "x",
      "plus", "dash", "chevron-up", "chevron-down", "chevron-right", "copy", "trash")

const ART_PROJECT_FILE = "project.art"
art_project_path(d::ImageDirectory) = joinpath(path_of(d), ART_PROJECT_FILE)
folder_preview_path(d::ImageDirectory) = (p = art_project_path(d); isfile(p) ? p : nothing)

"A click on an `ImageDirectory` in the sidebar opens its canvas and lists its assets."
open!(e, d::ImageDirectory; record=true) = (open!(e, string(d.path); record); go_folder!(e, string(d.path)))

"True when `b` shows a `.art` file at one of its levels: editor, text, hex, or bits."
art_page(b::Buffer) = b.view in FILE_VIEWS && lowercase(splitext(b.path)[2]) in ARTS && isfile(b.path)

"True when the page shows a `.art` file directly in the image editor."
art_shown(e) = e.buf.view == :file && hosted(e) === nothing && art_page(e.buf)

"True when the page shows any image editor (`ImageDirectory`, `.art`, or raster image)."
image_shown(e) = e.buf.view == :file && hosted(e) === nothing &&
                 (page_object(e) isa Union{ArtFile,RasterFile,ImageDirectory})

function _shown_image_path(e)
  o = page_object(e)
  o isa Union{ArtFile,RasterFile} ? string(o.path) :
  o isa ImageDirectory ? art_project_path(o) : nothing
end

function _in_img_node(node, target)::Bool
  n = node
  while n !== nothing
    n === target && return true
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  false
end

function _image_editor(node)
  n = node
  while n !== nothing
    n isa Editor && return n
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  nothing
end

"""
Return the cached `Images.ImageView` for `path` in `e`.
When `scaffold=true` (opening an `ImageDirectory`), creates a default `project.art`
if absent and the folder is writable. Automatically reloads external disk changes
when there are no unsaved edits, and manages keyboard focus.
"""
function image_part(e, path::AbstractString; scaffold::Bool=false)
  p = String(path)
  if scaffold && !isfile(p)
    dir = dirname(p)
    if isdir(dir) && iswritable(dir)
      try write(p, Docs.format_art(Docs.default_art())) catch end
    end
  end
  v = node!(() -> begin
    iv = Images.ImageView(path=p)
    iv.on_promote = target_dir -> begin
      delete!(e.nodes, (:image, p))
      Images.close!(iv)
      folder_pages!(target_dir)
      Base.invokelatest() do
        list_files!(e)
        find_object_again!(e)
        d = try FS.get(FSPath(target_dir)) catch; nothing end
        d isa AbstractDirectory ? open!(e, d) : open!(e, target_dir)
      end
    end
    iv
  end, e, (:image, p))
  state_of(e, ImageTickState).active = true
  if v.doc !== nothing && isfile(p) && !Images.edited(v)
    mt = Float64(mtime(p))
    mt != v.disk_mtime && Images.reload!(v)
  end
  w = window_of(e)
  if w !== nothing
    (w.focus === e || w.focus === nothing) && e.popup == :none && focus(v)
    e.popup != :none && _in_img_node(w.focus, v) && focus(e)
  end
  v
end

# --- Ladder page & chrome hooks ------------------------------------------------------

page_view(e, o::ArtFile) = image_part(e, string(o.path))
page_view(e, o::RasterFile) = image_part(e, string(o.path))
page_view(e, d::ImageDirectory) = image_part(e, art_project_path(d); scaffold=true)

page_first(e, ::ImageDirectory) = true

page_fills(e, ::ArtFile) = true
page_fills(e, ::RasterFile) = true
page_fills(e, ::ImageDirectory) = true

page_covers(e, ::ArtFile) = true
page_covers(e, ::RasterFile) = true
page_covers(e, ::ImageDirectory) = true

crumb_in_page(e, ::ArtFile) = true
crumb_in_page(e, ::RasterFile) = true
crumb_in_page(e, ::ImageDirectory) = true

page_edited(e, o::Union{ArtFile,RasterFile}) =
  (v = get(e.nodes, (:image, string(o.path)), nothing); v isa Images.ImageView && Images.edited(v))
page_edited(e, d::ImageDirectory) =
  (v = get(e.nodes, (:image, art_project_path(d)), nothing); v isa Images.ImageView && Images.edited(v))

Images.file_part(v::Images.ImageView, room, ground) = begin
  e = _image_editor(v)
  e !== nothing && crumb_in_page(e) ? page_crumb(e, room, ground) :
    invoke(Images.file_part, Tuple{Any,Any,Any}, v, room, ground)
end

Images.corner_room(v::Images.ImageView) =
  (e = _image_editor(v); e !== nothing && crumb_in_page(e) ? bar_corner(e) : 0px)

Images.button_line(v::Images.ImageView) =
  (e = _image_editor(v); e !== nothing && crumb_in_page(e) && under_bar(e) == 0px ? TOPBAR_H / 2 : nothing)

# The toolbar has the top bar's ladder, as tall as its buttons. A click on the ladder goes down to the file's text.
Images.levels_button(v::Images.ImageView) = (e = _image_editor(v); e === nothing ? nothing : page_levels(e, 26px))

Images.edge_rounds(v::Images.ImageView) = begin
  e = _image_editor(v)
  (e !== nothing && crumb_in_page(e)) || return nothing
  agent_shows(e) && return ((l, r) = page_card_round(e); (l, r, r, l))
  e.full_screen ? nothing : ntuple(_ -> WINDOW_ROUND, 4)
end

# --- lifecycle & commands ------------------------------------------------------------

@def mutable struct ImageTickState
  active::Bool = false
end

"The image editors open in the window of `e`."
images(e) = Images.ImageView[v for (key, v) in e.nodes
                             if key isa Tuple && length(key) == 2 && key[1] === :image && v isa Images.ImageView]

"The image editors of the window of `e` that have unsaved changes."
unsaved_images(e) = filter(Images.edited, images(e))

"Close every image editor of the window of `e`: the window has closed."
close_images!(e) = begin
  for (key, v) in collect(e.nodes)
    if key isa Tuple && length(key) == 2 && key[1] === :image && v isa Images.ImageView
      Images.close!(v)
      delete!(e.nodes, key)
    end
  end
  nothing
end

"Release an unmodified image editor when leaving its file, or clear its regenerable Skia/RGBA caches if kept."
leave_image!(e, path) = begin
  isempty(path) && return nothing
  for key in ((:image, path), (:image, isdir(stat_of(path)) ? joinpath(path, ART_PROJECT_FILE) : path))
    v = get(e.nodes, key, nothing)
    v isa Images.ImageView || continue
    if !Images.edited(v)
      Images.close!(v)
      delete!(e.nodes, key)
    else
      Images._free_cached_images!(v)
      Images.ImageIO.clear!(v.img_cache)
    end
  end
  nothing
end

"Maintain hidden image views: return focus if one holds it and drop views whose file was deleted."
image_tick!(e) = begin
  ts = state_of(e, ImageTickState)
  ts.active || return nothing
  vs = images(e)
  if isempty(vs)
    ts.active = false
    return nothing
  end
  shown_path = image_shown(e) ? _shown_image_path(e) : nothing
  shown = shown_path === nothing ? nothing : get(e.nodes, (:image, shown_path), nothing)
  w = window_of(e)
  for v in vs
    v === shown && continue
    w !== nothing && _in_img_node(w.focus, v) && focus(e)
    if !isfile(v.path)
      Images.close!(v)
      delete!(e.nodes, (:image, v.path))
    end
  end
  nothing
end

"Create a clean canvas preview node for a `.art` file in a `view` block or breadcrumb peek."
art_preview(l::Breadcrumb, path) = begin
  v = l.viewer
  (v isa Images.ImageView && v.path == path) && return v
  v isa Images.ImageView && Images.close!(v)
  hush!(l)
  l.viewer = own!(l, Images.ImageView(path=String(path), preview_only=true, height=260px))
end

function _create_image_project!(e, dir::AbstractString)
  path = free_path(e, dir, "Image")
  mkpath(path)
  mkpath(joinpath(path, "assets"))
  write(joinpath(path, FOLDER_PAGE),
        "Ladder shows this folder as a kind of its own: Image.\n\n```julia\nLadder.ImageDirectory\n```\n")
  proj = joinpath(path, ART_PROJECT_FILE)
  isfile(proj) || write(proj, Docs.format_art(Docs.default_art()))
  folder_pages!(path)
  Base.invokelatest() do
    list_files!(e)
    find_object_again!(e)
    d = try FS.get(FSPath(path)) catch; nothing end
    d isa AbstractDirectory ? open!(e, d) : open!(e, path)
  end
  path
end

"Create a new `ImageDirectory` project folder with `.ladder`, `assets/`, and `project.art`, and open it."
new_image!(e, d::AbstractDirectory) = _create_image_project!(e, path_of(d))
new_image!(e) = begin
  p = e.buf.path
  dir = isdir(p) ? p : (!isempty(p) && isdir(dirname(p))) ? dirname(p) : isdir(e.folder) ? e.folder : homedir()
  _create_image_project!(e, dir)
end
add_command!(new_image!, title="New Image: create a new image project folder")
