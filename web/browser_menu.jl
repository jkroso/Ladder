# The items of a page of the web, and of a picture or a model that fills the window, in the menu of a right-click

@use "github.com/jkroso/UI.jl" window_of open_url clipboard!
@use "../base" exports...
@use "../window/fill_view" exports... ZoomView zoom_out! zoom_by! fit_now! view_middle ZOOM_STEP
@use "github.com/jkroso/UI.jl/Interface/Web/browser" => Browsers
@use "github.com/jkroso/UI.jl/Interface/Web/browser" Browser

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
