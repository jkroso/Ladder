# Record a single continuous video for the site's `#levels` section showing one survey
# edited across all three levels of abstraction using Ladder's real side-ladder:
#   1. Map          — resize Upper Pad's footprint inside Lot 101
#   2. Floor levels — drag Upper Pad's floor level onto its balanced cut = fill crossing
#   3. Text         — rename "Upper Pad" to "Main House" directly in the GeoJSON
#   4. Map          — climb back up and see all three edits live together
#
# Run:
#     julia -O0 --threads=2,1 --project=. demos/geo-levels/film.jl

@use "../../main" => K
@use "github.com/jkroso/Geo.lad/main" => Geo
@use "github.com/jkroso/Geo.lad/canvas" geo_to_screen zoom_at!
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use Colors: @colorant_str, RGBA
@use Dates: Date

const FPS = 24
const WIDE, TALL = 1120, 700
const SCALE = 1.5
const HERE = @__DIR__
const OUT_DIR = joinpath(HERE, "out")
const SITE_ASSETS = normpath(joinpath(HERE, "..", "..", "site", "assets"))
const EARTHWORKS = normpath(joinpath(HERE, "..", "..", "pages", "usage examples", "earthworks-cutfill"))
const CROP = "crop=1608:930:36:52"
const OUT_SIZE = "1280:740"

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
live!(r::Recorder, seconds) = (foreach(_ -> (sleep(1 / FPS); shoot!(r)), 1:max(1, round(Int, seconds * FPS))); r)

at!(r::Recorder, x, y) = begin
  w = r.w
  w.mouse = typeof(w.mouse)(px(x), px(y))
  onmouse(w, MouseMove(Vec2{px}(px(x), px(y)), w))
end

ease(t) = t < 0.5 ? 2t^2 : 1 - (-2t + 2)^2 / 2

glide!(r::Recorder, (x, y); seconds=0.5, wait=0.0) = begin
  x0, y0 = K.num(r.w.mouse[1]), K.num(r.w.mouse[2])
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    t = ease(k / n)
    at!(r, x0 + (x - x0) * t, y0 + (y - y0) * t)
    shoot!(r)
    wait > 0 && sleep(wait)
  end
  r
end

press!(r::Recorder) = (r.w.keys |= Keys.mouse_left; onkey(r.w, KeyPress{Keys.mouse_left}(0, r.w)); shoot!(r))
release!(r::Recorder) = (r.w.keys ⊻= Keys.mouse_left; onkey(r.w, KeyRelease{Keys.mouse_left}(0, r.w)); shoot!(r))
click!(r::Recorder) = (press!(r); release!(r); hold!(r, 0.14))
click!(r::Recorder, place; seconds=0.45) = (glide!(r, place; seconds); click!(r))

key!(r::Recorder, k, held...) = begin
  w = r.w
  foreach(h -> w.keys |= h, held)
  onkey(w, KeyPress{k}(0, w))
  foreach(h -> w.keys ⊻= h, held)
  shoot!(r)
end

type!(r::Recorder, text; each=0.055) = begin
  for c in text
    ontype(r.w, Typed(c, r.w))
    hold!(r, each)
  end
  r
end

line_of(r::Recorder, words) = findfirst(l -> occursin(words, l), r.e.buf.lines)
block_of(r::Recorder, lang, n=1) = r.e.nodes[(:block, lang, r.page, n)]
middle(box) = (K.num(box.left + box.width / 2), K.num(box.top + box.height / 2))
side_ladder(r::Recorder) = r.e.nodes[:side_ladder]

open_ladder!(r::Recorder; anchor=nothing) = begin
  if anchor !== nothing
    glide!(r, anchor; seconds=0.35)
    hold!(r, 0.12)
  end
  l = side_ladder(r)
  glide!(r, middle(rect(l)); seconds=0.45)
  live!(r, 0.45)
  l
end

rung!(r::Recorder, i) = (click!(r, middle(rect(side_ladder(r).rungs[i])); seconds=0.32); live!(r, 0.25))

scroll_for(r::Recorder, words, y) = begin
  e = r.e
  K.num(e.origin[2]) + K.num(e.scroll.offset) + K.num(K.item(e, line_of(r, words)).top) - y
end

scroll!(r::Recorder, to; seconds=0.85) = begin
  e = r.e
  from = K.num(e.scroll.offset)
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    e.scroll.offset = px(from + (to - from) * ease(k / n))
    shoot!(r)
  end
  r
end

code_spot(r::Recorder, line_match, word, offset=0) = begin
  e = r.e
  i = line_of(r, line_match)
  i === nothing && error("Line matching '$line_match' not found")
  line = e.buf.lines[i]
  rng = findfirst(word, line)
  rng === nothing && error("Word '$word' not found on line matching '$line_match'")
  col = length(line, 1, first(rng)) - 1 + offset
  it = K.item(e, i)
  f = it.content
  k, cx = K.spot(f, col)
  across, _ = K.item_room(e, it)
  (K.num(e.origin[1] + across + cx), K.num(e.origin[2] + it.top + K.line_top(f, k) + f.lines[k].high / 2))
end

chart_at(c, z) = begin
  b = rect(c)
  lo, hi = Geo.span(c.pad)
  (K.num(b.left) + 52 + (z - lo) / (hi - lo) * (K.num(b.width) - 62), K.num(b.top) + K.num(b.height) / 2)
end

prepare_estimate(work) = begin
  page = joinpath(work, "estimate.md")
  text = replace(read(page, String),
                 r"upper_rl = [0-9.]+m" => "upper_rl = 594.2m",
                 r"lower_rl = [0-9.]+m" => "lower_rl = 593.2m",
                 r"\n\*Try it:[^\n]*\*\n" => "\n")
  cut = findfirst("\n### Cut & Fill by Pad Level", text)
  cut === nothing || (text = text[1:first(cut) - 1] * "\n")
  write(page, text)
end

record_all() = begin
  println("Recording geo-levels...")
  dir = realpath(mktempdir(cleanup=true))
  frames = mkpath(joinpath(dir, "frames"))
  work = joinpath(dir, "work")
  cp(EARTHWORKS, work; force=true)
  prepare_estimate(work)
  target = joinpath(work, "estimate.md")

  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  was = K.calendar_day[]
  K.calendar_day[] = Date(2026, 12, 7)

  e = Base.invokelatest(K.build_editor, target)
  e.remember = false
  e.right = false
  e.panel = false
  e.zoom = 1.05
  w = Window(e, size=(px(WIDE), px(TALL)))
  r = Recorder(e, w, target, frames, 0)

  try
    for _ in 1:8; Base.invokelatest(frame, w); end
    sleep(0.6)
    for _ in 1:4; Base.invokelatest(frame, w); end
    K.focus(e)

    # Frame the floor-level sentence above, the survey map in the middle, and the live totals below
    e.scroll.offset = px(scroll_for(r, "upper_rl =", 58))
    for _ in 1:4; Base.invokelatest(frame, w); end
    v = block_of(r, "geo")
    c = v.canvas
    mids = [Geo.feature_centroid(f) for f in c.dataset.features if f.id in ("upper_pad", "lower_pad")]
    zoom_at!(c, 1.9, geo_to_screen(c, sum(p.lon for p in mids) / 2, sum(p.lat for p in mids) / 2)...)
    for _ in 1:6; Base.invokelatest(frame, w); end

    # --- 1. Level 2 (Map): resize Upper Pad cleanly inside Lot 101 ---
    up_feat = first(f for f in c.dataset.features if f.id == "upper_pad")
    center_xy = geo_to_screen(c, Geo.feature_centroid(up_feat))
    br_xy = geo_to_screen(c, up_feat.parts[1][3])
    pick_xy = ((center_xy[1] + br_xy[1]) / 2, (center_xy[2] + br_xy[2]) / 2)

    at!(r, 880, 96)
    hold!(r, 0.7)

    click!(r, pick_xy; seconds=0.45)
    hold!(r, 0.3)

    p1 = geo_to_screen(c, up_feat.parts[1][1])
    p2 = geo_to_screen(c, up_feat.parts[1][2])
    p3 = geo_to_screen(c, up_feat.parts[1][3])
    rl = hypot(p2[1] - p1[1], p2[2] - p1[2])
    ul = hypot(p2[1] - p3[1], p2[2] - p3[2])
    rx, ry = (p2[1] - p1[1]) / rl, (p2[2] - p1[2]) / rl
    ux, uy = (p2[1] - p3[1]) / ul, (p2[2] - p3[2]) / ul
    target_xy = (p2[1] + 14.0 * rx + 34.0 * ux, p2[2] + 14.0 * ry + 34.0 * uy)

    glide!(r, p2; seconds=0.4)
    hold!(r, 0.12)
    press!(r)
    glide!(r, target_xy; seconds=1.2, wait=0.05)
    hold!(r, 0.18)
    release!(r)
    sleep(0.15)
    hold!(r, 0.55)

    # --- 2. Climb UP via the real side-ladder to Level 3 (Floor levels) ---
    open_ladder!(r)
    hold!(r, 0.3)
    rung!(r, 3)
    hold!(r, 0.35)

    # Explore cut/fill curve for the enlarged pad, then drag from 594.2 m right onto its balanced crossing
    up_chart = v.parts[(:pad_chart, "upper_pad")]
    bal = round(Geo.balance(up_chart.pad); digits=1)
    glide!(r, chart_at(up_chart, 594.2); seconds=0.45)
    hold!(r, 0.25)
    press!(r)
    glide!(r, chart_at(up_chart, bal); seconds=1.15, wait=0.06)
    hold!(r, 0.22)
    release!(r)
    sleep(0.12)
    hold!(r, 0.6)

    # --- 3. Climb DOWN via the real side-ladder to Level 1 (Text) ---
    open_ladder!(r)
    hold!(r, 0.3)
    rung!(r, 1)
    hold!(r, 0.45)

    # Scroll cleanly to `upper_pad`'s GeoJSON and rename "Upper Pad" -> "Main House"
    scroll!(r, scroll_for(r, "\"Upper Pad\"", 220); seconds=0.85)
    hold!(r, 0.35)
    click!(r, code_spot(r, "\"Upper Pad\"", "Upper Pad", 9); seconds=0.45)
    hold!(r, 0.15)
    for _ in 1:9
      key!(r, Keys.backspace)
      hold!(r, 0.035)
    end
    type!(r, "Main House"; each=0.06)
    hold!(r, 0.55)

    # --- 4. Climb back UP to Level 2 (Map) to see all three edits live together ---
    open_ladder!(r)
    hold!(r, 0.3)
    rung!(r, 2)
    # Restore top framing & map focus cleanly
    e.scroll.offset = px(scroll_for(r, "upper_rl =", 58))
    for _ in 1:4; Base.invokelatest(frame, w); end
    glide!(r, (880, 96); seconds=0.45)
    hold!(r, 1.5)
  finally
    K.calendar_day[] = was
    close(w)
  end

  mkpath(OUT_DIR)
  out_mp4 = joinpath(OUT_DIR, "geo-levels.mp4")
  out_poster = joinpath(OUT_DIR, "geo-levels-poster.jpg")
  vf = "$(CROP),scale=$(OUT_SIZE):flags=lanczos"
  run(pipeline(`ffmpeg -y -loglevel error -framerate $FPS -i $(joinpath(frames, "%05d.png")) -vf $vf -c:v libx264 -pix_fmt yuv420p -crf 19 -movflags +faststart $out_mp4`))
  pf = lpad(min(10, r.n), 5, '0')
  run(pipeline(`ffmpeg -y -loglevel error -i $(joinpath(frames, "$(pf).png")) -vf $vf -q:v 2 $out_poster`))

  cp(out_mp4, joinpath(SITE_ASSETS, basename(out_mp4)); force=true)
  cp(out_poster, joinpath(SITE_ASSETS, basename(out_poster)); force=true)

  qa = mkpath(joinpath(HERE, ".qa", "levels"))
  for f in readdir(qa; join=true); rm(f; force=true); end
  picks = round.(Int, range(max(1, min(8, r.n)), r.n, length=8))
  for (idx, fn_idx) in enumerate(picks)
    src = joinpath(frames, lpad(fn_idx, 5, '0') * ".png")
    dst = joinpath(qa, "frame-$(idx).png")
    run(pipeline(`ffmpeg -y -loglevel error -i $src -vf $vf $dst`))
  end

  dur = round(r.n / FPS, digits=2)
  println("  -> $out_mp4 ($(r.n) frames, $(dur)s)")
end

Geo.start(K)
Base.invokelatest(record_all)
