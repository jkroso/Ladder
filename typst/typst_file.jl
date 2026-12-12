# A file of Typst code, as the pages that it sets.
#
# A `.typ` file opens as its pages, on sheets of paper that scroll. The level
# under the pages is the file's text. The pages are set again when the file
# changes, or a file beside it that it may read, like a picture or a chapter.
#
# The file reads other files from its project's folder: see `root_of`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI Box Column px describe with_theme redraw_in! cursor handled
@use "github.com/jkroso/URI.jl/FS" => FS
@use "./engine" run_typst root_of
@use "./paper" Press press! close! save! filling zoom! ZOOM_STEP typst_editor
@use "./typst_block" EXPORT_TIP
@use "../base" node! block_button! component_theme act! has_file_view file_view_label entry_icon page_view page_fills page_covers leave_file_view!
@use "../ext_kit" choose_save_path

"How many seconds pass before the files beside the file are looked at again"
const LOOK_EVERY = 0.5

"The pages of a file of Typst code"
@def mutable struct TypstPages <: SemanticUI
  path::String = ""
  parts::Dict{Any,Any} = Dict{Any,Any}()
  zoom::Float64 = 1.0              # how big its sheets are
  press::Press = Press()           # its pages
  looked::Float64 = 0.0            # when the files beside it were last looked at
  newest::Float64 = 0.0            # when the newest of them was changed
end

"The kinds of file beside a file of Typst code that its pages may depend on"
const READ_ENDINGS = (".typ", ".bib", ".yml", ".yaml", ".toml", ".json", ".csv", ".png", ".jpg", ".jpeg", ".gif", ".svg", ".pdf", ".webp")

"When the newest file in the folder `dir` that Typst code may read was changed. It doesn't look in the folders inside."
newest_in(dir::AbstractString) = begin
  at = 0.0
  for name in (try readdir(dir) catch; String[] end)
    lowercase(splitext(name)[2]) in READ_ENDINGS || continue
    at = max(at, mtime(joinpath(dir, name)))
  end
  at
end

"Set the pages of `v` again when its file, or a file beside it, has changed since the last run"
run!(v::TypstPages) = begin
  isfile(v.path) || return v
  now = time()
  if now - v.looked > LOOK_EVERY
    v.looked, v.newest = now, newest_in(dirname(v.path))
  end
  path = v.path
  key = hash(path, hash(mtime(path), hash(v.newest)))
  press!(work_of(v), v.press, v, key)
  # A file that another app changes while the window shows it is set again without a click
  redraw_in!(v, 1)
  v
end

"What runs typst for the file of `v`: see `press!`"
work_of(v::TypstPages) = begin
  path, root = v.path, root_of(v.path)
  (job, out) -> run_typst(job, out; file=path, root=root)
end

describe(v::TypstPages) = begin
  e = typst_editor(v)
  run!(v)
  with_theme(component_theme(e === nothing ? 1.0 : e.zoom)) do
    filling(v, v.press, block_button!(v, :export, :export, icon="box-arrow-up", tip=EXPORT_TIP))
  end
end

cursor(::TypstPages) = :arrow

act!(v::TypstPages, action, w) = begin
  if action === :export
    isempty(v.press.sizes) && return handled
    path = choose_save_path(w, splitext(basename(v.path))[1] * ".pdf"; dir=dirname(v.path))
    path === nothing || save!(work_of(v), v.press, v, path)
  elseif action === :bigger
    zoom!(v, ZOOM_STEP)
  elseif action === :smaller
    zoom!(v, 1 / ZOOM_STEP)
  end
  handled
end

"The view of the pages of the file at `path` in the window of `e`. It's made the first time that it's asked for."
pages_of(e, path::AbstractString) = node!(() -> TypstPages(path=String(path)), e, (:typst_file, String(path)))

"Stop typst and let go of the pages of the file at `path`, when the window goes down to the file's text or to another file"
leave!(e, path::AbstractString) = begin
  v = get(e.nodes, (:typst_file, String(path)), nothing)
  v isa TypstPages || return nothing
  close!(v.press)
  nothing
end

# --- into Ladder: the pages are the file's own view ----------------------------------------

const TypFile = Union{FS.File{:typ},FS.File{:TYP}}

has_file_view(::TypFile) = true
file_view_label(::TypFile) = "the pages"
entry_icon(::TypFile) = "file-earmark-richtext"
page_view(e, o::TypFile) = pages_of(e, string(o.path))
page_fills(e, ::TypFile) = true
page_covers(e, ::TypFile) = true
leave_file_view!(e, o::TypFile) = leave!(e, string(o.path))

export TypFile, TypstPages, newest_in, pages_of
