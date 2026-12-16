# The items of a page of the web, and of a picture or a model that fills the window, in the menu of a right-click

@use "github.com/jkroso/UI.jl" window_of open_url clipboard!
@use "../base" exports...
@use "../window/fill_view" exports... ZoomView zoom_out! zoom_by! fit_now! view_middle ZOOM_STEP
@use "../openscad/view" => Scads
@use "./browser" => Browsers
@use "./browser" Browser

menu_items(b::Browser) = begin
  w = window_of(b)
  at = Browsers.point(b)
  l = at === nothing ? nothing : Browsers.link_at(b, at...)
  out = Any[]
  if l !== nothing
    to = String(l.url)
    push!(out, MenuItem("Open Link", () -> Browsers.follow!(b, to), icon="open"),
               MenuItem("Open Link in Browser", () -> open_url(to), icon="globe"),
               MenuItem("Copy Link", () -> clipboard!(w, to), icon="link"), "-")
  end
  lo, hi = Browsers.selection(b)
  hi > lo && push!(out, MenuItem("Copy Selected Words", () -> Browsers.copy_words!(b, w), icon="copy"))
  push!(out, MenuItem("Back", () -> Browsers.back!(b), icon="chevron-left", off=!Browsers.can_back(b)),
             MenuItem("Forward", () -> Browsers.forward!(b), icon="chevron-right", off=!Browsers.can_forward(b)),
             MenuItem("Reload", () -> Browsers.reload!(b), icon="again"))
  startswith(b.address, "http") && push!(out, "-", MenuItem("Open Page in Browser", () -> open_url(b.address), icon="globe"),
                                              MenuItem("Copy Address", () -> clipboard!(w, b.address), icon="copy"))
  out
end

# The area of a picture, a diagram or a model that fills the window
menu_items(v::ZoomView) = begin
  out = Any[MenuItem("Back to the Page", () -> zoom_out!(v), icon="fill", keys="Esc")]
  v.what === nothing || v.what[1] == :node ||
    push!(out, "-", MenuItem("Zoom In", () -> zoom_by!(v, ZOOM_STEP, view_middle(v)...), icon="zoom-in"),
               MenuItem("Zoom Out", () -> zoom_by!(v, 1 / ZOOM_STEP, view_middle(v)...), icon="zoom-out"), MenuItem("Fit", () -> fit_now!(v), icon="fit"))
  out
end

# A design written in OpenSCAD
menu_items(v::Scads.ScadView) = begin
  side(name, to) = MenuItem(name, () -> Scads.set_camera!(v, to))
  out = Any[MenuItem("Show All of It", () -> Scads.fit_camera!(v), icon="fit", keys=v.readonly ? "" : "F"),
            MenuItem("View", icon="eye", items=[side("Isometric", :iso), "-", side("Front", :front), side("Back", :back), side("Left", :left), side("Right", :right),
                                                side("Top", :top), side("Bottom", :bottom), "-",
                                                MenuItem("Orthographic", () -> Scads.toggle_ortho!(v), ticked=v.ortho)])]
  stem = isempty(v.path) ? "model" : splitext(basename(v.path))[1]
  push!(out, MenuItem("Export", icon="export", items=[MenuItem(String(name), () -> begin
    to = Scads.choose_export_path(v, ext, "$stem.$ext")
    to === nothing || isempty(to) || Scads.export_scad!(v, to)
  end) for (ext, name) in Scads.EXPORT_ITEMS]))
  out
end
