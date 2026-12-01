# Record a crisp 16:9 demo video showing Ladder feeding live parameters from a
# Markdown document directly into a SolidCraft 3D design (`bracket.sc`).
#
#     julia -O0 --project=. demos/parametric-bracket/film.jl

@use "../../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use Colors: @colorant_str, RGBA

const FPS = 24
const WIDE, TALL = 1280, 720
const SCALE = 1.5
const HERE = @__DIR__

mutable struct Recorder
  e::Any
  w::Any
  page::String
  frames::String
  n::Int
end

paint(ctx, size, r::Recorder) = begin
  w = r.w
  draw(ctx, size, scene(w))
  foreach(p -> draw(ctx, size, p.scene), popups(w))
  t = window_tool(w)
  t === nothing || draw_tool(ctx, w, t, scene(w))
  pointer(ctx, K.num(w.mouse[1]), K.num(w.mouse[2]))
end

pointer(ctx, x, y) = begin
  shape = [(0.0, 0.0), (0.0, 17.0), (4.6, 13.2), (7.6, 19.8), (10.2, 18.6), (7.3, 12.2), (12.6, 12.2)]
  at = [(x + a, y + b) for (a, b) in shape]
  K.trace(ctx, [(a + 1, b + 2) for (a, b) in at], RGBA(0, 0, 0, 0.18), 0.0; fill=RGBA(0, 0, 0, 0.18), closed=true)
  K.trace(ctx, at, colorant"white", 1.6; fill=colorant"rgb(24,22,20)", closed=true)
end

shoot!(r::Recorder) = begin
  Base.invokelatest(frame, r.w)
  r.n += 1
  save_png((ctx, size) -> paint(ctx, size, r), joinpath(r.frames, lpad(r.n, 5, '0') * ".png"), r.w.size; scale=(SCALE, SCALE))
  r
end

hold!(r::Recorder, seconds) = (foreach(_ -> shoot!(r), 1:max(1, round(Int, seconds * FPS))); r)

at!(r::Recorder, x, y) = begin
  w = r.w
  w.mouse = typeof(w.mouse)(px(x), px(y))
  onmouse(w, MouseMove(Vec2{px}(px(x), px(y)), w))
end

ease(t) = t < 0.5 ? 2t^2 : 1 - (-2t + 2)^2 / 2

glide!(r::Recorder, (x, y); seconds=0.5) = begin
  x0, y0 = K.num(r.w.mouse[1]), K.num(r.w.mouse[2])
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    t = ease(k / n)
    at!(r, x0 + (x - x0) * t, y0 + (y - y0) * t)
    shoot!(r)
  end
  r
end

press!(r::Recorder; record=true) = (r.w.keys |= Keys.mouse_left; onkey(r.w, KeyPress{Keys.mouse_left}(0, r.w)); record ? shoot!(r) : Base.invokelatest(frame, r.w))
release!(r::Recorder; record=true) = (r.w.keys ⊻= Keys.mouse_left; onkey(r.w, KeyRelease{Keys.mouse_left}(0, r.w)); record ? shoot!(r) : Base.invokelatest(frame, r.w))

block_of(r::Recorder, lang, n=1) = r.e.nodes[(:block, lang, r.page, n)]

design_view(r::Recorder) = begin
  vb = block_of(r, "view", 1)
  vb.crumb === nothing ? nothing : vb.crumb.viewer
end

design_ready(dv) = begin
  dv === nothing && return false
  m = dv.model
  m === nothing && return false
  isempty(m.doc) && return false
  K.Designs.Designs.busy(m) && return false
  haskey(dv.parts, :next) && return false
  get(dv.parts, :given, K.Designs.NO_CHANGES) == K.Designs.from_page(dv)
end

wait_design!(r::Recorder; timeout=10.0, record=false) = begin
  t0 = time()
  while time() - t0 < timeout
    Base.invokelatest(frame, r.w)
    dv = design_view(r)
    if design_ready(dv)
      Base.invokelatest(frame, r.w)
      record && shoot!(r)
      return true
    end
    record && shoot!(r)
    sleep(0.03)
  end
  println("  warning: design wait timed out")
  false
end

"Exact pixel drag needed to move an inline number by `steps` (inverse of page/drag_number.jl `scrub_steps`)."
dx_for_steps(steps::Real) = sign(steps) * 200.0 * log1p((abs(steps) + 0.15) / 40.0)

chip_named(r::Recorder, varname::AbstractString) = begin
  e = r.e
  needle = varname * " ="
  for li in eachindex(e.buf.lines)
    occursin(needle, e.buf.lines[li]) || continue
    it = K.item(e, li)
    flow = it.content
    chars = collect(e.buf.lines[li])
    for vl in flow.lines, seg in vl.segs
      (seg.atomic && seg.node === nothing && seg.col >= 2 && seg.col + seg.n <= length(chars) && chars[seg.col-1] == '!' && chars[seg.col] == '`') || continue
      expr = String(chars[seg.col+1:seg.col+seg.n])
      startswith(strip(expr), needle) || continue
      return (K.num(e.origin[1] + seg.x + seg.w / 2), K.num(e.origin[2] + it.top + flow.above + vl.top + vl.high / 2))
    end
  end
  error("Inline chip for '$varname' not found")
end

"Drag an inline sum chip by an exact number of integer steps while SolidCraft rebuilds live."
live_drag_steps!(r::Recorder, varname::AbstractString, steps::Real; seconds=1.2, hold_after=0.75) = begin
  from = chip_named(r, varname)
  dx = dx_for_steps(steps)
  glide!(r, from; seconds=0.5)
  press!(r)
  hold!(r, 0.08)
  x0, y0 = from
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    t = ease(k / n)
    at!(r, x0 + dx * t, y0)
    sleep(0.045)
    Base.invokelatest(frame, r.w)
    shoot!(r)
  end
  release!(r)
  wait_design!(r; timeout=6.0, record=true)
  hold!(r, hold_after)
  r
end

"Orbit the 3D view smoothly (silently if `record=false`)."
orbit!(r::Recorder, dx::Real, dy::Real; seconds=1.2, record=true, hold_after=0.6) = begin
  dv = design_view(r)
  box = rect(dv)
  cx = K.num(box.left + box.width / 2)
  cy = K.num(box.top + box.height / 2)
  start = (cx - dx / 2, cy - dy / 2)
  record ? glide!(r, start; seconds=0.45) : at!(r, start...)
  press!(r; record)
  record && hold!(r, 0.06)
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    t = ease(k / n)
    at!(r, start[1] + dx * t, start[2] + dy * t)
    record ? shoot!(r) : Base.invokelatest(frame, r.w)
  end
  release!(r; record)
  record && hold!(r, hold_after)
  r
end

record_demo() = begin
  Sys.which("ffmpeg") === nothing && error("ffmpeg is required")
  dir = realpath(mktempdir(cleanup=true))
  frames = mkpath(joinpath(dir, "frames"))
  work = mkpath(joinpath(dir, "work"))
  page = joinpath(work, "shelf.md")
  cp(joinpath(HERE, "shelf.md"), page; force=true)
  cp(joinpath(HERE, "bracket.sc"), joinpath(work, "bracket.sc"); force=true)

  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  e = Base.invokelatest(K.build_editor, page)
  e.remember = false
  w = Window(e, size=(px(WIDE), px(TALL)))
  r = Recorder(e, w, page, frames, 0)

  try
    for _ in 1:6
      Base.invokelatest(frame, w)
    end
    println("Waiting for SolidCraft to load bracket.sc...")
    wait_design!(r; timeout=20.0, record=false)

    # Set a crisp 3/4 hero camera angle facing the inside L-bend and all bolt holes,
    # zoomed out slightly with headroom so even the enlarged 180x115mm bracket never clips.
    orbit!(r, -175, 18; seconds=0.25, record=false)
    dv = design_view(r)
    eye = dv.eye
    dv.eye = K.Designs.Scenes.Eye((eye.target[1], eye.target[2], eye.target[3] + 12.0), eye.turn, eye.tilt, eye.distance * 1.42, eye.wide)
    for _ in 1:3; Base.invokelatest(frame, w); end

    println("Loaded! Recording...")
    at!(r, 1010, 440)
    hold!(r, 0.9)

    # 1. Widen bracket: 120mm -> 180mm (+60 steps)
    println("  dragging width (120mm -> 180mm)...")
    live_drag_steps!(r, "width", 60; seconds=1.35, hold_after=0.75)

    # 2. Add bolt holes: 3 -> 5 (+2 steps)
    println("  dragging holes (3 -> 5)...")
    live_drag_steps!(r, "holes", 2; seconds=0.8, hold_after=0.8)

    # 3. Raise wall height: 80mm -> 115mm (+35 steps)
    println("  dragging height (80mm -> 115mm)...")
    live_drag_steps!(r, "height", 35; seconds=1.15, hold_after=0.75)

    # 4. Thicken plate: 6mm -> 10mm (+4 steps)
    println("  dragging thick (6mm -> 10mm)...")
    live_drag_steps!(r, "thick", 4; seconds=0.85, hold_after=0.75)

    # 5. Enlarge bolt holes: 8mm -> 13mm (+5 steps)
    println("  dragging hole (8mm -> 13mm)...")
    live_drag_steps!(r, "hole", 5; seconds=0.85, hold_after=0.75)

    # 6. Orbit 3D bracket smoothly so viewer sees depth, fillets & through-holes
    println("  orbiting 3D view...")
    orbit!(r, 95, -18; seconds=1.25, record=true, hold_after=0.75)
  finally
    close(w)
  end

  out_mp4 = joinpath(HERE, "bracket-demo.mp4")
  out_poster = joinpath(HERE, "bracket-demo-poster.jpg")
  run(pipeline(`ffmpeg -y -loglevel error -framerate $FPS -i $(joinpath(frames, "%05d.png")) -vf "scale=1280:720:flags=lanczos" -c:v libx264 -pix_fmt yuv420p -crf 19 -movflags +faststart $out_mp4`))
  run(pipeline(`ffmpeg -y -loglevel error -i $(joinpath(frames, "00010.png")) -vf "scale=1280:720:flags=lanczos" -q:v 2 $out_poster`))

  # Save 6 evenly spaced QA frames
  qa = mkpath(joinpath(HERE, ".qa"))
  for f in readdir(qa; join=true); rm(f; force=true); end
  picks = round.(Int, range(10, r.n, length=6))
  for (idx, fn) in enumerate(picks)
    cp(joinpath(frames, lpad(fn, 5, '0') * ".png"), joinpath(qa, "frame-$idx.png"); force=true)
  end

  dur = round(r.n / FPS, digits=2)
  println("Recorded $out_mp4 ($(r.n) frames, $(dur)s)")
  exit()
end

if abspath(PROGRAM_FILE) == @__FILE__
  record_demo()
end
