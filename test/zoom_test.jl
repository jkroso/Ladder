# Tests for the view that fills the window with a picture, a diagram, a page
# of a PDF file or a model. See "a picture, a diagram or a page that fills the
# window" in main.jl. Run them with `julia -O0 --project=. test/zoom_test.jl`. They
# click, pinch and type in a window that isn't on the screen. Set the
# environment variable LADDER_SHOTS to a folder to keep a picture of each step.

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype onscroll
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2

@use "../main" => K
@use "./drive" drive middle

const dir = mktempdir()
cp(joinpath(@__DIR__, "..", "pages", "plan.pdf"), joinpath(dir, "plan.pdf"))
cp(joinpath(@__DIR__, "..", "pages", "knot.stl"), joinpath(dir, "knot.stl"))
# The picture is the plan, made into a PNG file by macOS
run(pipeline(`sips -s format png $(joinpath(dir, "plan.pdf")) --out $(joinpath(dir, "shot.png"))`, stdout=devnull, stderr=devnull))
const page = joinpath(dir, "zoom.md")
const DIAGRAM = """
flowchart LR
  subgraph Desk[On the desk]
    A[Write the first draft] --> B[Read it aloud]
    N[Add notes and pictures]
  end
  B --> C{{Find what doesn't read well}}
  C --> D[A second draft with a note on each part]
  N --> D
  D --> E[Change the second draft]
  E --> F[Send it to the editor]
  F --> G[(The editor's files)]
  G --> H[The printer]
"""
write(page, """
# Zoom

```mermaid
$(DIAGRAM)```

![a shot](shot.png)

```ui
@use "github.com/jkroso/URI.jl/FSPath" FSPath
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux
FSPath("$(joinpath(dir, "plan.pdf"))")
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 1400px))
const (; frames, at, press, release, click, key, shot) = drive(w, moved=2)
frames()

command(k) = (w.keys |= HOLD_CMD; key(k); w.keys ⊻= HOLD_CMD)
"A place `dx` px in from the right edge of `r` and `dy` px down from its top"
corner(r, dx=22, dy=22) = (K.num(r.left) + K.num(r.width) - dx, K.num(r.top) + dy)
fillable_of(owner) = K.fills(e)[objectid(owner)]
button(owner) = fillable_of(owner).button
"True when the button that makes what `owner` shows fill the window is in the window"
showing(owner) = (b = button(owner); b !== nothing && rect(b) !== nothing)
view() = K.zooming(e)

const diagram = only(n for n in values(e.nodes) if n isa K.Shown && n.value isa K.Mermaid)
const picture = only(n for n in values(e.nodes) if n isa K.Picture)

@testset "the button shows beside a diagram while the mouse is over it" begin
  r = rect(fillable_of(diagram))
  @test r !== nothing
  at((5, 5))
  @test !showing(diagram)
  at(middle(r))
  @test showing(diagram)
  shot("1-hover")
  # It's beside the diagram's top right corner, so it covers none of the diagram
  b = rect(button(diagram))
  @test K.num(b.left) >= K.num(r.left) + K.num(r.width)
  @test K.num(b.top) ≈ K.num(r.top) atol=1
  # It stays while the mouse goes to it, and goes once the mouse leaves both
  at(middle(b))
  @test showing(diagram)
  at((K.num(b.left) + 60, K.num(b.top) + 10))
  @test !showing(diagram)
end

@testset "where the window has no room beside the top right corner, the button goes elsewhere" begin
  box(left, wide) = (left=px(left), top=px(300), width=px(wide), height=px(200))
  W = K.num(K.window_size(e)[1])
  # Room on the right
  @test K.fill_spot(e, box(100, 400)) == (px(516), px(300))
  # None on the right: beside the top left corner
  @test K.fill_spot(e, box(60, W - 70)) == (px(20), px(300))
  # Less room on the right than the marks of a selected part leave: nearer the picture
  @test K.fill_spot(e, box(100, W - 100 - 4 - 24 - 6)) == (px(W - 4 - 24), px(300))
  # None on either side: in the top right corner
  @test K.fill_spot(e, box(10, W - 20)) == (px(W - 10 - 4 - 24), px(304))
  # A picture whose top is under the top bar has its button under the top bar
  @test K.fill_spot(e, (left=px(100), top=px(-50), width=px(400), height=px(300)))[2] == K.TOPBAR_H + K.FILL_GAP
end

@testset "the button makes the diagram fill the window" begin
  at(middle(rect(fillable_of(diagram))))
  click(middle(rect(button(diagram))))
  v = view()
  @test v !== nothing
  @test v.what == (:diagram, rstrip(DIAGRAM))
  @test v.zoom > 0 && v.fits
  # Fitted to the window, the diagram is far wider than it is in the page
  @test K.subject_size(v)[1] * v.zoom > 1.2 * K.num(rect(diagram.value).width)
  shot("2-filled")
end

@testset "pinch, ⌘ and scroll, and the keys make it bigger and smaller" begin
  v = view()
  fit = v.zoom
  m = K.view_middle(v)
  w.mouse = typeof(w.mouse)(px(m[1]), px(m[2]))
  under = (v.at[1] + (m[1] - v.box[1]) / v.zoom, v.at[2] + (m[2] - v.box[2]) / v.zoom)
  onpinch(w, 1.5); frames()
  @test v.zoom ≈ 1.5fit
  @test !v.fits
  # The point of the diagram that was under the mouse is still under it
  @test v.box[1] + (under[1] - v.at[1]) * v.zoom ≈ m[1] atol=1
  @test v.box[2] + (under[2] - v.at[2]) * v.zoom ≈ m[2] atol=1
  shot("3-pinched")
  w.keys |= HOLD_CMD
  onscroll(w, Vec2{px}(px(0), px(2))); frames()
  w.keys ⊻= HOLD_CMD
  @test v.zoom > 1.5fit
  command(getproperty(Keys, Symbol(0)))
  @test v.zoom ≈ fit && v.fits
  command(Keys.equal)
  @test v.zoom ≈ fit * K.ZOOM_STEP
  command(Keys.minus)
  @test v.zoom ≈ fit
  # Never smaller than the whole of it, or than its own size
  foreach(_ -> command(Keys.minus), 1:10)
  @test v.zoom ≈ min(fit, 1.0)
  command(getproperty(Keys, Symbol(0)))
end

@testset "a drag and a scroll move it, as far as its edges" begin
  v = view()
  onpinch(w, 3.0); frames()
  was = v.at
  m = K.view_middle(v)
  press(m)
  at((m[1] - 100, m[2] - 40))
  release()
  @test v.at[1] ≈ was[1] + 100 / v.zoom atol=0.01
  was = v.at
  onscroll(w, Vec2{px}(px(-1), px(0))); frames()
  @test v.at[1] ≈ was[1] + 30 / v.zoom atol=0.01
  # However far it's dragged, its edge stops near the edge of the view. The drag starts under the diagram: the middle
  # of the view is now on the point of a box, and a drag from there draws a line from the box.
  m = (m[1], m[2] + 300)
  @test K.changing(v).joining === nothing
  press(m)
  @test v.grab !== nothing
  at((m[1] + 5000, m[2]))
  release()
  @test v.at[1] ≈ -K.ZOOM_EDGE / v.zoom
end

@testset "typing doesn't change the page under it, and esc puts the page back" begin
  lines = copy(e.buf.lines)
  ontype(w, Typed('x', w)); frames()
  key(Keys.backspace)
  key(Keys.enter)
  @test e.buf.lines == lines
  key(Keys.escape)
  @test view() === nothing
  @test w.focus === e
end

@testset "a pinch outwards on a picture makes it fill the window" begin
  r = rect(fillable_of(picture))
  @test r !== nothing
  at(middle(r))
  onpinch(w, 0.9); frames()
  @test view() === nothing   # inwards does nothing
  onpinch(w, 1.1); frames()
  v = view()
  @test v !== nothing && v.what == (:picture, picture.key)
  @test v.zoom > 0
  shot("4-picture")
  click(middle(rect(v.parts[(:button, :close)])))
  @test view() === nothing
end

@testset "a page of a PDF file under a path fills the window, and its pages turn" begin
  # A click on the path's last name shows the preview. It's under the bottom of the window, and the page only makes what's in the window.
  crumb = only(n.value for n in values(e.nodes) if n isa K.Shown && n.value isa K.Breadcrumb)
  crumb.open = true
  frames()
  at((500, 700))
  onscroll(w, Vec2{px}(px(0), px(-40))); frames(3)
  pages = crumb.viewer
  @test pages isa K.Pages
  r = rect(pages)
  @test r !== nothing
  at(corner(r, 30, 30))
  @test showing(pages)
  click(middle(rect(button(pages))))
  v = view()
  @test v !== nothing && v.what[1] == :pdf && v.page == 1
  frames(3)
  shot("5-pdf")
  # A pinch makes the page sharp again once it stops moving
  onpinch(w, 4.0); frames()
  sleep(K.SETTLED + 0.05); frames()
  @test v.sharp.of !== nothing && v.sharp.of[4] ≈ v.zoom * 2
  shot("6-pdf-near")
  if v.pages > 1
    key(Keys.right)
    @test v.page == 2 && v.fits
    key(Keys.escape)
    @test pages.page == 2   # the page in the document goes on from there
  else
    key(Keys.escape)
  end
  @test view() === nothing
end

@testset "a model's own file covers the page's whole space" begin
  K.open!(e, joinpath(dir, "knot.stl"))
  frames(3)
  m = only(n for n in values(e.nodes) if n isa K.STLViewer && n.path == joinpath(dir, "knot.stl"))
  # The model has all of the window under the top bar, with no room round it and no button that fills the window
  r = rect(m)
  @test (r.left, r.top, r.width, r.height) == (0px, K.TOPBAR_H, 1000px, 1400px - K.TOPBAR_H)
  @test m.fill
  @test view() === nothing
  @test !any(n -> n isa K.FillButton && rect(n) !== nothing, values(e.nodes))
  shot("7-model")
  # A pinch on it makes the model bigger, and so does a scroll, since there's no page to scroll
  z = m.zoom
  at(middle(r))
  onpinch(w, 1.3); frames()
  @test m.zoom ≈ 1.3z
  onscroll(w, Vec2{px}(0px, 2px)); frames()
  @test m.zoom > 1.3z
  # A drag turns it, a quarter of a degree for each px. The mouse is still for a moment before the button comes up,
  # so the model doesn't spin on.
  q0, turn = m.orient, m.turn
  press(middle(r))
  at(middle(r) .+ (40, 0))
  sleep(0.1)
  release()
  @test 2 * acosd(clamp(abs(sum(q0 .* m.orient)), 0.0, 1.0)) ≈ 10 && m.turn > turn
end

@testset "a glTF model shows what it's made of" begin
  cp(joinpath(@__DIR__, "..", "pages", "satellite.glb"), joinpath(dir, "satellite.glb"))
  K.open!(e, joinpath(dir, "satellite.glb"))
  frames(3)
  m = only(n for n in values(e.nodes) if n isa K.STLViewer && n.path == joinpath(dir, "satellite.glb"))
  @test m.model isa K.Mesh && rect(m).top == K.TOPBAR_H
  # The satellite has eleven materials, and the file's first is for a part that names none
  @test m.model.look !== nothing && length(m.model.look.materials) == 12
  # Its file has the sky round it, with the Earth below, and the Sun
  @test m.model.look.sky !== nothing && m.model.look.sky.sunlight[1] > 0
  # Its wings span 70 metres
  @test 69 < m.model.size[1] < 71
  shot("8-satellite")
end

@testset "a picture's own file covers the page's space, with no room round it" begin
  K.open!(e, joinpath(dir, "shot.png"))
  frames(3)
  v = get(e.nodes, (:image, joinpath(dir, "shot.png")), nothing)
  @test v !== nothing && v isa K.Images.ImageView && K.image_shown(e)
  # Nothing fills the window over the page: the page itself is the image editor, with no FillButton
  @test view() === nothing
  @test !any(n -> n isa K.FillButton && rect(n) !== nothing, values(e.nodes))
  r = rect(v)
  @test (r.left, r.top, r.width, r.height) == (0px, 0px, 1000px, 1400px)
  # The picture fits the stage at first
  fit = K.Images._effective_zoom(v)
  @test v.fits && fit > 0
  shot("9-picture")
  # A pinch makes it bigger, and ⌘+/⌘0 zoom and fit
  at((500, 700))
  onpinch(w, 2.0); frames()
  @test K.Images._effective_zoom(v) > fit && !v.fits
  command(getproperty(Keys, Symbol(0)))
  @test v.fits
  command(Keys.equal)
  @test K.Images._effective_zoom(v) > fit && !v.fits
  command(getproperty(Keys, Symbol(0)))
  @test v.fits
  # Esc doesn't take the picture away, since it's the page
  key(Keys.escape)
  @test get(e.nodes, (:image, joinpath(dir, "shot.png")), nothing) === v && e.buf.path == joinpath(dir, "shot.png")
end

"Write a PDF file with `n` empty pages, each 200 by 300 points"
write_pdf(path, n) = begin
  objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [$(join(("$(2 + k) 0 R" for k in 1:n), " "))] /Count $n >>"]
  # Every page draws the one empty stream of drawing, which is the last object
  append!(objects, fill("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents $(n + 3) 0 R >>", n))
  push!(objects, "<< /Length 0 >>\nstream\n\nendstream")
  io = IOBuffer()
  print(io, "%PDF-1.4\n")
  places = Int[]
  for (k, o) in enumerate(objects)
    push!(places, position(io))
    print(io, "$k 0 obj\n$o\nendobj\n")
  end
  table = position(io)
  print(io, "xref\n0 $(length(objects) + 1)\n0000000000 65535 f \n")
  foreach(at -> print(io, lpad(at, 10, '0'), " 00000 n \n"), places)
  print(io, "trailer\n<< /Size $(length(objects) + 1) /Root 1 0 R >>\nstartxref\n$table\n%%EOF\n")
  mkpath(dirname(path))
  write(path, take!(io))
  path
end

@testset "a PDF file's own page covers the page's space, and its pages turn" begin
  write_pdf(joinpath(dir, "three.pdf"), 3)
  K.open!(e, joinpath(dir, "three.pdf"))
  frames(3)
  o = K.page_object(e)
  @test o isa K.PDFFile && K.page_covers(e, o) && K.crumb_in_page(e, o) && K.crumb_in_page(e)
  @test K.file_zoom(e) === nothing
  v = K.page_view(e, o)
  @test v isa K.PDFViews.PDFEditorView && K.PDFViews.page_count(v) == 3 && v.current_page == 1
  r = rect(v)
  @test (r.left, r.top, r.width, r.height) == (0px, 0px, 1000px, 1400px)
  z0 = v.zoom
  K.PDFViews.zoom_in!(v)
  @test v.zoom > z0
  key(Keys.right)
  @test v.current_page == 2
  key(Keys.left)
  @test v.current_page == 1
  # The plan has one page, with drawing on it
  K.open!(e, joinpath(dir, "plan.pdf"))
  frames(3)
  vp = K.page_view(e, K.page_object(e))
  @test vp isa K.PDFViews.PDFEditorView && K.PDFViews.page_count(vp) == 1
  shot("10-pdf")
end

@testset "a video's own file covers the page's space" begin
  cp(joinpath(@__DIR__, "..", "pages", "knot.mp4"), joinpath(dir, "knot.mp4"))
  K.open!(e, joinpath(dir, "knot.mp4"))
  frames(3)
  p = K.video_part(e)
  # It's as it is when it fills a screen: black round its picture, and its controls over the foot of the picture
  @test p !== nothing && p.screen && p.height == 1400px - K.TOPBAR_H
  r = rect(p)
  @test (r.left, r.top, r.width) == (0px, K.TOPBAR_H, 1000px) && r.height >= 1400px - K.TOPBAR_H
  @test view() === nothing
  shot("11-video")
end

@testset "it closes when another document shows" begin
  K.open!(e, page)
  frames(3)
  s = only(n for n in values(e.nodes) if n isa K.Shown && n.value isa K.Mermaid)
  K.zoom_in!(e, (:diagram, s.value.code), s)
  frames()
  @test view() !== nothing
  K.open!(e, joinpath(dir, "shot.png"))
  frames()
  @test view() === nothing
end

@testset "two clicks on a picture open its file in the tab, and the back arrow comes back" begin
  K.open!(e, page)
  frames(3)
  p = only(n for n in values(e.nodes) if n isa K.Picture)
  @test p.path == joinpath(dir, "shot.png")
  r = rect(p)
  @test r !== nothing && K.num(r.top) + K.num(r.height) < 1400
  # One click puts the caret on the picture, and the page stays
  click(middle(r))
  @test e.buf.path == page
  sleep(0.5)   # so that the next click is a first one again
  # Two quick clicks, with no frame between them as on a real Mac, open the file
  quick = drive(w, frames=0, moved=0)
  quick.click(middle(r)); quick.click(middle(r)); frames(3)
  @test e.buf.path == joinpath(dir, "shot.png") && K.image_shown(e)
  shot("12-opened")
  K.go_back!(e); frames(3)
  @test e.buf.path == page
  # Two clicks with ⌥ held show the picture's line, and open nothing
  p = only(n for n in values(e.nodes) if n isa K.Picture)
  sleep(0.5)
  quick.click(middle(rect(p)), Keys.opt); quick.click(middle(rect(p)), Keys.opt); frames(3)
  @test e.buf.path == page
end
