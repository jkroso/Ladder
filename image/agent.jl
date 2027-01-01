# What Ladder's image editor says to an agent, and the functions it offers
# in the agent's Julia REPL (`for_agents.jl`).
#
# Every mutating tool runs on the main thread via `on_main`, executes through
# `image/commands.jl` (sharing the user's live canvas and `⌘Z` undo stack),
# and returns plain serializable values (Dicts, Vectors, Strings, Numbers).

@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "./doc" => Docs
@use "./commands" => Cmds
@use "./io" => ImageIO
@use "./filters" => Filters
@use "./render" => Render
@use "./vision" => Vision
@use "./view" => Views
@use "./view" ImageView
@use "github.com/jkroso/UI.jl" window_of redraw_in!

function _doc(v::ImageView)
  doc = Views.ensure_loaded!(v)
  doc === nothing && error(isempty(v.problem) ? "No image document is loaded." : v.problem)
  doc
end

function _redraw!(v::ImageView)
  w = window_of(v)
  w === nothing || redraw_in!(v, 0.001)
  nothing
end

function _layer_dict(art::Docs.Art, l::Docs.Layer, idx::Int)
  x, y, w, h = Docs.layer_bounds(art, l)
  d = Dict{String,Any}(
    "index" => idx,
    "id" => l.id,
    "kind" => String(l.kind),
    "on" => l.on,
    "lock" => l.lock,
    "opacity" => l.opacity,
    "blend" => l.blend,
    "bounds" => [x, y, w, h],
  )
  if l.kind === :image
    d["src"] = l.src
    d["fit"] = l.fit
    d["radius"] = l.radius
  elseif l.kind === :text
    d["text"] = l.text
    d["font"] = l.font
    d["size"] = l.font_size
    d["color"] = l.color
    !isempty(l.bg) && (d["bg"] = l.bg)
  elseif l.kind === :badge
    d["badge"] = l.badge
    d["bg"] = l.bg
  elseif l.kind === :shape
    d["shape"] = l.shape_kind
    d["color"] = l.stroke_color
    !isempty(l.fill_color) && (d["fill"] = l.fill_color)
  elseif l.kind === :effect
    d["effect"] = l.effect_kind
    d["amount"] = l.effect_amount
  elseif l.kind === :fill
    d["fill"] = l.fill_spec
  end
  !Docs.is_default(l.mask) && (d["mask"] = String(l.mask.kind))
  d
end

# --- Inspect & perceive --------------------------------------------------------------

function info(v::ImageView)
  on_main() do
    doc = _doc(v)
    ow, oh = Docs.output_size(doc.art)
    Dict{String,Any}(
      "path" => v.path,
      "mode" => String(doc.mode),
      "canvas_size" => [doc.art.width, doc.art.height],
      "output_size" => [ow, oh],
      "bg" => doc.art.bg,
      "crop" => doc.art.crop === nothing ? nothing : collect(doc.art.crop),
      "rotate" => doc.art.rotate,
      "flip" => [doc.art.flip_h, doc.art.flip_v],
      "layers" => length(doc.art.layers),
      "selected" => v.selected_id,
      "tool" => String(v.tool),
      "edited" => Views.edited(v),
      "flat_raster" => Docs.is_flat_raster_doc(doc.art),
    )
  end
end

function layers(v::ImageView)
  on_main() do
    doc = _doc(v)
    [_layer_dict(doc.art, l, i) for (i, l) in enumerate(doc.art.layers)]
  end
end

function histogram(v::ImageView)
  on_main() do
    _doc(v)
    h = Views._ensure_histogram!(v)
    Dict{String,Any}(
      "pixels" => h.pixels,
      "mean_luma" => round(h.mean_luma; digits=4),
      "clipped_shadows" => round(h.clipped_shadows; digits=4),
      "clipped_highlights" => round(h.clipped_highlights; digits=4),
    )
  end
end

function sample_color(v::ImageView, x::Real, y::Real)
  on_main() do
    _doc(v)
    buf, w, h = Views._ensure_rgba_cache!(v)
    isempty(buf) && error("Image buffer is empty.")
    sp = Filters.sample_pixel(buf, w, h, round(Int, x), round(Int, y))
    Dict{String,Any}("r" => Int(sp.r), "g" => Int(sp.g), "b" => Int(sp.b), "a" => Int(sp.a), "hex" => sp.hex)
  end
end

function read_text(v::ImageView)
  on_main() do
    boxes = Views.run_detect_text!(v)
    _redraw!(v)
    [Dict{String,Any}("text" => b.text, "x" => round(b.x; digits=1), "y" => round(b.y; digits=1),
                      "w" => round(b.w; digits=1), "h" => round(b.h; digits=1)) for b in boxes]
  end
end

function render_preview(v::ImageView; max_side::Integer=1200)
  on_main() do
    doc = _doc(v)
    out = tempname() * ".png"
    Render.export_art(doc.art, out; format="png", base_dir=Views.base_dir(v),
                      image_cache=v.img_cache, max_side=Int(max_side))
  end
end

# --- Geometry & tone -----------------------------------------------------------------

function crop!(v::ImageView, x::Real, y::Real, w::Real, h::Real)
  on_main() do
    rc = Cmds.crop!(_doc(v), x, y, w, h)
    _redraw!(v)
    collect(rc)
  end
end

function clear_crop!(v::ImageView)
  on_main() do
    Cmds.clear_crop!(_doc(v))
    _redraw!(v)
    true
  end
end

function rotate!(v::ImageView, deg::Real; relative::Bool=false)
  on_main() do
    r = Cmds.rotate_canvas!(_doc(v), deg; relative=relative)
    _redraw!(v)
    r
  end
end

function flip!(v::ImageView, axis::Union{Symbol,AbstractString})
  on_main() do
    fl = Cmds.flip_canvas!(_doc(v), axis)
    _redraw!(v)
    collect(fl)
  end
end

function resize!(v::ImageView, w::Integer, h::Integer; scale_layers::Bool=true)
  on_main() do
    sz = Cmds.resize_canvas!(_doc(v), w, h; scale_layers=scale_layers)
    _redraw!(v)
    collect(sz)
  end
end

function adjust!(v::ImageView; layer_id=nothing, kwargs...)
  on_main() do
    id = Cmds.set_adjustments!(_doc(v); layer_id=layer_id, kwargs...)
    _redraw!(v)
    id
  end
end

function apply_preset!(v::ImageView, preset::AbstractString)
  on_main() do
    id = Cmds.apply_preset!(_doc(v), preset)
    _redraw!(v)
    id
  end
end

# --- Layers & annotations ------------------------------------------------------------

function add_image!(v::ImageView, path::AbstractString; pos=(0.0, 0.0), size=(0.0, 0.0),
                    fit::AbstractString="contain", radius::Real=0.0, opacity::Real=1.0,
                    blend::AbstractString="normal", id::AbstractString="")
  on_main() do
    doc = _doc(v)
    lid = Cmds.add_image!(doc, path; id=id, pos=(pos[1], pos[2]), size=(size[1], size[2]),
                          fit=fit, radius=radius, opacity=opacity, blend=blend)
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function add_shape!(v::ImageView, kind::AbstractString, x::Real, y::Real, w::Real, h::Real;
                    color::AbstractString="#ef4444", fill::AbstractString="", width::Real=3.0,
                    radius::Real=0.0, opacity::Real=1.0, id::AbstractString="")
  on_main() do
    lid = Cmds.add_shape!(_doc(v), kind, x, y, w, h; id=id, color=color, fill=fill,
                          width=width, radius=radius, opacity=opacity)
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function add_arrow!(v::ImageView, x1::Real, y1::Real, x2::Real, y2::Real;
                    color::AbstractString="#ef4444", width::Real=4.0, kind::AbstractString="arrow",
                    id::AbstractString="")
  on_main() do
    lid = Cmds.add_arrow!(_doc(v), x1, y1, x2, y2; id=id, color=color, width=width, kind=kind)
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function add_text!(v::ImageView, text::AbstractString, x::Real, y::Real;
                   font::AbstractString="Helvetica Neue", size::Real=28.0, weight::Integer=600,
                   color::AbstractString="#ffffff", bg::AbstractString="", align::AbstractString="left",
                   radius::Real=8.0, id::AbstractString="")
  on_main() do
    lid = Cmds.add_text!(_doc(v), text, x, y; id=id, font=font, size=size, weight=weight,
                         color=color, bg=bg, align=align, radius=radius)
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function add_badge!(v::ImageView, label_val, x::Real, y::Real;
                    bg::AbstractString="#ef4444", color::AbstractString="#ffffff",
                    size::Real=28.0, id::AbstractString="")
  on_main() do
    lid = Cmds.add_badge!(_doc(v), label_val, x, y; id=id, bg=bg, color=color, size=size)
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function blur_region!(v::ImageView, x::Real, y::Real, w::Real, h::Real;
                      mode::AbstractString="blur", amount::Real=18.0,
                      color::AbstractString="#111827", radius::Real=6.0, id::AbstractString="")
  on_main() do
    lid = Cmds.add_effect!(_doc(v), x, y, w, h; id=id, mode=mode, amount=amount, color=color, radius=radius)
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function add_fill!(v::ImageView, fill_spec::AbstractString; index::Integer=1, id::AbstractString="backdrop")
  on_main() do
    lid = Cmds.add_fill!(_doc(v), fill_spec; id=id, index=Int(index))
    v.selected_id = lid
    _redraw!(v)
    lid
  end
end

function set_layer!(v::ImageView, id::AbstractString; kwargs...)
  on_main() do
    Cmds.set_layer!(_doc(v), id; kwargs...)
    _redraw!(v)
    true
  end
end

function move_layer!(v::ImageView, id::AbstractString, dx::Real, dy::Real)
  on_main() do
    Cmds.move_layer!(_doc(v), id, dx, dy)
    _redraw!(v)
    true
  end
end

function reorder_layer!(v::ImageView, id::AbstractString, new_index::Integer)
  on_main() do
    idx = Cmds.reorder_layer!(_doc(v), id, Int(new_index))
    _redraw!(v)
    idx
  end
end

function delete_layer!(v::ImageView, id::AbstractString)
  on_main() do
    n = Cmds.delete_layer!(_doc(v), id)
    v.selected_id == id && (v.selected_id = "")
    _redraw!(v)
    n
  end
end

# --- Smart macOS Vision & Screenshot Polish ------------------------------------------

function remove_background!(v::ImageView; layer::Union{Nothing,AbstractString}=nothing)
  on_main() do
    ok = Views.run_remove_background!(v; layer_id=layer)
    _redraw!(v)
    ok
  end
end

"""
Detect all text regions via macOS Vision OCR and redact every box matching `pattern`
(String substring case-insensitive or Regex) in a single undoable batch.
Returns the list of created redaction layer IDs.
"""
function redact_text!(v::ImageView, pattern::Union{AbstractString,Regex};
                      mode::AbstractString="blur", amount::Real=18.0,
                      color::AbstractString="#111827", pad::Real=4.0)
  on_main() do
    doc = _doc(v)
    boxes = Views.run_detect_text!(v)
    rx = pattern isa Regex ? pattern : Regex(replace(String(pattern), r"([.^$|()\[\]{}*+?\\])" => s"\\\1"), "i")
    matched = filter(b -> occursin(rx, b.text), boxes)
    isempty(matched) && return String[]
    ids = String[]
    Cmds.batch!(doc, "Redact text") do
      for b in matched
        lid = Cmds.add_effect!(doc, b.x - pad, b.y - pad, b.w + 2pad, b.h + 2pad;
                               mode=mode, amount=amount, color=color)
        push!(ids, lid)
      end
    end
    _redraw!(v)
    ids
  end
end

function beautify_screenshot!(v::ImageView; pad::Real=64.0, radius::Real=14.0,
                              bg::AbstractString="linear 135deg #1e293b #334155")
  on_main() do
    lid = Cmds.beautify_screenshot!(_doc(v); pad=pad, radius=radius, bg=bg)
    _redraw!(v)
    lid
  end
end

# --- History & I/O -------------------------------------------------------------------

function undo!(v::ImageView)
  on_main() do
    ok = Cmds.undo!(_doc(v))
    _redraw!(v)
    ok
  end
end

function redo!(v::ImageView)
  on_main() do
    ok = Cmds.redo!(_doc(v))
    _redraw!(v)
    ok
  end
end

function save!(v::ImageView; flatten::Bool=false)
  on_main() do
    ok = Views.save!(v; force_flatten=flatten)
    _redraw!(v)
    ok
  end
end

function promote_to_project!(v::ImageView; project_dir=nothing)
  on_main() do
    dir = Views.promote_to_project!(v; project_dir=project_dir)
    _redraw!(v)
    dir
  end
end

function export_image!(v::ImageView, out::AbstractString; format::AbstractString="", quality::Integer=90)
  on_main() do
    doc = _doc(v)
    Render.export_art(doc.art, out; format=format, quality=quality,
                      base_dir=Views.base_dir(v), image_cache=v.img_cache)
  end
end

# --- Offer registration (for_agents.jl) ----------------------------------------------

Offer.about(::ImageView) =
  "Ladder's non-destructive image editor (`.art` layered projects, `ImageDirectory` folders, and direct raster images). " *
  "Every edit runs through the live undo stack (`⌘Z`) and updates the window immediately. Call `look()` or `render_preview(shown)` to see your changes."

function Offer.status(v::ImageView)
  on_main() do
    doc = v.doc
    doc === nothing && return "Image editor loading $(basename(v.path))."
    ow, oh = Docs.output_size(doc.art)
    sel = isempty(v.selected_id) ? "Nothing selected." : "Selected layer: '$(v.selected_id)'."
    ed = Views.edited(v) ? " Has unsaved changes." : ""
    "$(basename(v.path)) ($(ow)×$(oh), $(length(doc.art.layers)) layers, tool: $(v.tool)). $sel$ed"
  end
end

Offer.tools(::ImageView) = Tool[
  Tool(info, "info(shown)", "Return canvas/output dimensions, crop, rotation, mode, and layer count."),
  Tool(layers, "layers(shown)", "List all layers bottom-to-top with ids, kinds, bounds, visibility, and masks."),
  Tool(histogram, "histogram(shown)", "Return mean luminance and shadow/highlight clipping ratios."),
  Tool(sample_color, "sample_color(shown, x, y)", "Sample RGBA and hex colour at canvas pixel (x, y)."),
  Tool(read_text, "read_text(shown)", "Run macOS Vision OCR and return recognized text strings with pixel bounding boxes."),
  Tool(render_preview, "render_preview(shown; max_side=1200)", "Render the current composition to a temporary PNG and return its path."),
  Tool(crop!, "crop!(shown, x, y, w, h)", "Set a non-destructive crop rectangle."),
  Tool(clear_crop!, "clear_crop!(shown)", "Remove the active crop rectangle."),
  Tool(rotate!, "rotate!(shown, deg; relative=false)", "Rotate or straighten the canvas by degrees."),
  Tool(flip!, "flip!(shown, axis)", "Flip canvas horizontally ('h'), vertically ('v'), or 'both'."),
  Tool(resize!, "resize!(shown, w, h; scale_layers=true)", "Resize canvas dimensions (optionally scaling layers proportionally)."),
  Tool(adjust!, "adjust!(shown; exposure, contrast, highlights, shadows, saturation, vibrance, warmth, tint, hue, sharpen, vignette, grayscale, sepia, invert)", "Update non-destructive colour and tone adjustments."),
  Tool(apply_preset!, "apply_preset!(shown, preset)", "Apply a named adjustment preset ('auto', 'crisp', 'warm', 'cool', 'vivid', 'noir', 'sepia', 'none')."),
  Tool(add_image!, "add_image!(shown, path; pos=(0,0), size=(0,0), fit=\"contain\", radius=0, opacity=1, blend=\"normal\")", "Add an image layer from a local file path."),
  Tool(add_shape!, "add_shape!(shown, kind, x, y, w, h; color=\"#ef4444\", fill=\"\", width=3, radius=0)", "Add a 'rect' or 'oval' shape layer."),
  Tool(add_arrow!, "add_arrow!(shown, x1, y1, x2, y2; color=\"#ef4444\", width=4, kind=\"arrow\")", "Add an 'arrow' or 'line' annotation layer."),
  Tool(add_text!, "add_text!(shown, text, x, y; font=\"Helvetica Neue\", size=28, weight=600, color=\"#ffffff\", bg=\"\")", "Add a styled text or badge label layer."),
  Tool(add_badge!, "add_badge!(shown, n, x, y; bg=\"#ef4444\", color=\"#ffffff\", size=28)", "Stamp a numbered step badge layer."),
  Tool(blur_region!, "blur_region!(shown, x, y, w, h; mode=\"blur\", amount=18, color=\"#111827\")", "Add a localized blur, pixelate, or solid redaction effect over a rectangle."),
  Tool(add_fill!, "add_fill!(shown, fill_spec; index=1)", "Add a solid or gradient fill layer (e.g. 'linear 135deg #1e293b #334155')."),
  Tool(set_layer!, "set_layer!(shown, id; ...)", "Modify properties of layer `id` (on, lock, opacity, blend, pos, size, rotate, radius, text, color, bg)."),
  Tool(move_layer!, "move_layer!(shown, id, dx, dy)", "Translate layer `id` by `(dx, dy)` canvas pixels."),
  Tool(reorder_layer!, "reorder_layer!(shown, id, new_index)", "Move layer `id` to 1-based stack position `new_index`."),
  Tool(delete_layer!, "delete_layer!(shown, id)", "Delete layer `id`."),
  Tool(remove_background!, "remove_background!(shown; layer=nothing)", "Run macOS Vision foreground isolation and attach a non-destructive alpha mask."),
  Tool(redact_text!, "redact_text!(shown, pattern; mode=\"blur\", amount=18)", "OCR-detect text matching `pattern` (String or Regex) and redact all matches in one undo step."),
  Tool(beautify_screenshot!, "beautify_screenshot!(shown; pad=64, radius=14, bg=\"linear 135deg #1e293b #334155\")", "Frame the image with padding, rounded corners, drop shadow, and gradient backdrop."),
  Tool(undo!, "undo!(shown)", "Undo the last image edit."),
  Tool(redo!, "redo!(shown)", "Redo the last undone image edit."),
  Tool(save!, "save!(shown; flatten=false)", "Save `.art` project or raster file (set `flatten=true` to flatten layered raster)."),
  Tool(promote_to_project!, "promote_to_project!(shown; project_dir=nothing)", "Promote a raster file with edits into a full `ImageDirectory` containing `project.art` and assets."),
  Tool(export_image!, "export_image!(shown, out; format=\"\", quality=90)", "Export the full-resolution composition to PNG, JPG, WebP, $(Sys.isapple() ? "HEIC or TIFF" : "TIFF or BMP")."),
]
