# Record six real Ladder hero demo videos (matching `ladder-hero.mp4` framing & quality).
#
#     KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. demos/hero-cases/film.jl
#     KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. demos/hero-cases/film.jl dossier rover solar foil hearing earthworks
#
# With FILM_FRAMES=<folder>, each case's frames are kept in <folder>/<name> to look at.

@use "../../main" => K
@use "github.com/jkroso/Geo.lad/main" => Geo
@use "github.com/jkroso/Geo.lad/canvas" geo_to_screen zoom_at!
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use Colors: @colorant_str, RGBA
@use Dates: Date

const FPS = 24
const WIDE, TALL = 1120, 730
const SCALE = 1.5
const HERE = @__DIR__
const OUT_DIR = joinpath(HERE, "out")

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

glide!(r::Recorder, (x, y); seconds=0.55) = begin
  x0, y0 = K.num(r.w.mouse[1]), K.num(r.w.mouse[2])
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    t = ease(k / n)
    at!(r, x0 + (x - x0) * t, y0 + (y - y0) * t)
    shoot!(r)
  end
  r
end

press!(r::Recorder) = (r.w.keys |= Keys.mouse_left; onkey(r.w, KeyPress{Keys.mouse_left}(0, r.w)); shoot!(r))
release!(r::Recorder) = (r.w.keys ⊻= Keys.mouse_left; onkey(r.w, KeyRelease{Keys.mouse_left}(0, r.w)); shoot!(r))
click!(r::Recorder) = (press!(r); release!(r); hold!(r, 0.15))
click!(r::Recorder, place; seconds=0.55) = (glide!(r, place; seconds); click!(r))
drag!(r::Recorder, from, to; seconds=0.95) = (glide!(r, from; seconds=0.5); press!(r); hold!(r, 0.12); glide!(r, to; seconds); hold!(r, 0.14); release!(r); hold!(r, 0.2))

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

todo_box(r::Recorder, words) = begin
  e = r.e
  it = K.item(e, line_of(r, words))
  flow = it.content
  seg = first(s for s in first(flow.lines).segs if K.isbox(s))
  (K.num(e.origin[1] + seg.x + seg.w / 2), K.num(e.origin[2] + it.top + flow.above + first(flow.lines).high / 2))
end

"The scroll at which the top of the part of the page at the line that holds `words` is `y` px from the window's top"
scroll_for(r::Recorder, words, y) = begin
  e = r.e
  K.num(e.origin[2]) + K.num(e.scroll.offset) + K.num(K.item(e, line_of(r, words)).top) - y
end

"Scroll the page smoothly to `to` px over `seconds`"
scroll!(r::Recorder, to; seconds=1.2) = begin
  e = r.e
  from = K.num(e.scroll.offset)
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    e.scroll.offset = px(from + (to - from) * ease(k / n))
    shoot!(r)
  end
  r
end

"""
Record a demo by copying `src_dir` to a temp workspace, opening `entry`, running `fn`, and encoding.
`prepare(work)`, if given, changes the copy in the folder `work` before Ladder opens it.
"""
record_case(name::AbstractString, src_dir::AbstractString, entry::AbstractString, fn::Function;
            zoom=1.05, settle=6, wait_s=0.3, crop="crop=1480:960:100:86", poster_frame=10, prepare=nothing) = begin
  println("Recording $name...")
  dir = realpath(mktempdir(cleanup=true))
  frames = mkpath(joinpath(dir, "frames"))
  work = joinpath(dir, "work")
  cp(src_dir, work; force=true)
  prepare === nothing || prepare(work)
  target = joinpath(work, entry)

  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  was = K.calendar_day[]
  K.calendar_day[] = Date(2026, 12, 7)

  e = Base.invokelatest(K.build_editor, target)
  e.remember = false
  e.right = false
  e.panel = false
  e.zoom = zoom
  w = Window(e, size=(px(WIDE), px(TALL)))
  r = Recorder(e, w, target, frames, 0)

  try
    for _ in 1:settle
      Base.invokelatest(frame, w)
    end
    if wait_s > 0
      sleep(wait_s)
      for _ in 1:4
        Base.invokelatest(frame, w)
      end
    end
    K.focus(e)
    Base.invokelatest(fn, r)
  finally
    K.calendar_day[] = was
    close(w)
    keep = get(ENV, "FILM_FRAMES", "")
    isempty(keep) || cp(frames, joinpath(keep, name); force=true)
  end

  mkpath(OUT_DIR)
  out_mp4 = joinpath(OUT_DIR, "$(name)-hero.mp4")
  out_poster = joinpath(OUT_DIR, "$(name)-hero-poster.jpg")
  vf = "$(crop),scale=1060:688:flags=lanczos"
  run(pipeline(`ffmpeg -y -loglevel error -framerate $FPS -i $(joinpath(frames, "%05d.png")) -vf $vf -c:v libx264 -pix_fmt yuv420p -crf 19 -movflags +faststart $out_mp4`))
  pf = lpad(min(poster_frame, r.n), 5, '0')
  run(pipeline(`ffmpeg -y -loglevel error -i $(joinpath(frames, "$(pf).png")) -vf $vf -q:v 2 $out_poster`))

  # Export 4 QA frames for visual verification
  qa = mkpath(joinpath(HERE, ".qa", name))
  for f in readdir(qa; join=true); rm(f; force=true); end
  picks = round.(Int, range(max(1, min(10, r.n)), r.n, length=4))
  for (idx, fn_idx) in enumerate(picks)
    src = joinpath(frames, lpad(fn_idx, 5, '0') * ".png")
    dst = joinpath(qa, "frame-$(idx).png")
    run(pipeline(`ffmpeg -y -loglevel error -i $src -vf $vf $dst`))
  end

  dur = round(r.n / FPS, digits=2)
  println("  -> $out_mp4 ($(r.n) frames, $(dur)s)")
end

# 1. Investigative journalist — Video timeline (.cut)
film_hearing() = record_case("hearing", joinpath(HERE, "hearing"), "hearing.cut", r -> begin
  v = K.cut_part(r.e, r.page)
  v.side_tab = :none
  bdir = K.Videos.base_dir(v)
  # Sync AVFoundation ClipPool at t=0.5 so the opening video frame is decoded before recording starts
  K.Videos.Playback.seek!(v.clock, 0.5, v.doc.cut)
  K.Videos.Playback.sync!(v.pool, v.doc.cut, v.clock; base_dir=bdir)
  sleep(0.5)
  for _ in 1:6; Base.invokelatest(frame, r.w); end
  at!(r, 340, 520)
  hold!(r, 0.9)
  # Smoothly scrub playhead across the three clips (Chamber -> FOI Exhibit 14B -> Port Aerial)
  for (t_from, t_to, dur, hold_s) in [(0.5, 6.2, 1.1, 1.1), (6.2, 10.2, 0.85, 1.0), (10.2, 14.8, 0.95, 1.1)]
    n = round(Int, dur * FPS)
    for k in 1:n
      t = t_from + (t_to - t_from) * ease(k / n)
      K.Videos.Playback.seek!(v.clock, t, v.doc.cut)
      K.Videos.Playback.sync!(v.pool, v.doc.cut, v.clock; base_dir=bdir)
      sleep(0.03)
      shoot!(r)
    end
    hold!(r, hold_s)
  end
  # Drop down a level to plain-text .cut source and climb back up
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 1.9)
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 0.9)
end; zoom=1.0, settle=10, wait_s=0.9, crop="crop=1680:1010:0:84", poster_frame=55)

# 2. Solar engineer — Architectural PDF takeoff with skylight cutout (.pdf / takeoff)
film_solar() = record_case("solar", joinpath(HERE, "solar"), "solar.md", r -> begin
  at!(r, 820, 320)
  hold!(r, 1.2)
  # Scroll smoothly to show both the roof plan (with skylight cutout) and all three measured rows
  e = r.e
  from = K.num(e.scroll.offset)
  most = max(0.0, K.num(e.scroll.content_height) - (TALL - K.num(K.above_page(e))))
  to = min(most, 210.0)
  n_s = round(Int, 1.2 * FPS)
  for k in 1:n_s
    e.scroll.offset = px(from + (to - from) * ease(k / n_s))
    shoot!(r)
  end
  hold!(r, 1.5)
  # Hover over the roof plan & skylight cutout
  glide!(r, (490, 220); seconds=0.75)
  hold!(r, 0.7)
  glide!(r, (640, 270); seconds=0.75)
  hold!(r, 0.9)
  # Drop down to plain text to reveal `cut` skylight coordinates, then back up
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 1.9)
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 1.0)
end; zoom=1.05, settle=8, wait_s=0.6, crop="crop=1520:986:80:78", poster_frame=55)

# 3. Robotics founder — Hardware BOM (.csv)
film_rover() = record_case("rover", joinpath(HERE, "rover"), "rover.csv", r -> begin
  fv = first(n for n in values(r.e.nodes) if hasproperty(n, :table) && n.table isa K.FileSheet)
  sh = fv.table::K.FileSheet
  at!(r, 820, 360)
  hold!(r, 1.1)
  # Click "Unit Cost" column header (col 5) to open sort/filter menu and sort descending
  h5 = sh.parts[(:head, 5)]
  click!(r, middle(rect(h5)); seconds=0.65)
  hold!(r, 0.65)
  if haskey(sh.parts, (:sort, :desc))
    click!(r, middle(rect(sh.parts[(:sort, :desc)])); seconds=0.5)
  else
    key!(r, Keys.escape)
  end
  hold!(r, 1.4)
  # Click Category header (col 2) to show value-filter menu, then close
  h2 = sh.parts[(:head, 2)]
  click!(r, middle(rect(h2)); seconds=0.65)
  hold!(r, 1.1)
  key!(r, Keys.escape)
  hold!(r, 0.6)
  # Drop down to raw CSV with ⌘E and climb back up
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 1.7)
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 1.0)
end; zoom=1.05, settle=6, wait_s=0.2, crop="crop=1680:1010:0:72", poster_frame=12)

# 4. Aero / structural engineer — FEA simulation terminal (.vt)
film_foil() = begin
  # Give the live subshell a clean prompt (`~/foil-lab main $ `) instead of a long temp path
  zdot = mktempdir(cleanup=true)
  write(joinpath(zdot, ".zshrc"), "PROMPT='%B%F{green}~/foil-lab%f%b %F{cyan}main%f \$ '\n")
  old_zdot = get(ENV, "ZDOTDIR", nothing)
  ENV["ZDOTDIR"] = zdot
  try
    record_case("foil", joinpath(HERE, "foil-fea"), "foil-fea.vt", r -> begin
      at!(r, 820, 420)
      hold!(r, 1.4)
      # Start live shell inside the .vt terminal (Return) and run a 30kn check!
      key!(r, Keys.enter)
      hold!(r, 0.9)
      type!(r, "julia fea.jl --speed=30kn"; each=0.05)
      key!(r, Keys.enter)
      # Wait while real Julia prints the FEA result live
      for _ in 1:round(Int, 2.8 * FPS)
        sleep(0.03)
        shoot!(r)
      end
      hold!(r, 1.2)
      # Drop to raw .vt text with ⌘E and return
      key!(r, Keys.e, Keys.cmd)
      hold!(r, 1.6)
      key!(r, Keys.e, Keys.cmd)
      hold!(r, 0.9)
    end; zoom=1.05, settle=6, wait_s=0.2, crop="crop=1680:1010:0:78", poster_frame=12)
  finally
    old_zdot === nothing ? delete!(ENV, "ZDOTDIR") : (ENV["ZDOTDIR"] = old_zdot)
  end
end

# 5. Investigative journalist — Connected story dossier & board (.md)
film_dossier() = record_case("dossier", joinpath(HERE, "dossier"), "dossier.md", r -> begin
  at!(r, 860, 380)
  hold!(r, 1.0)
  # Tick "Confirm shipping manifest" -> its card jumps live into Cleared!
  click!(r, todo_box(r, "Confirm shipping manifest"); seconds=0.65)
  hold!(r, 1.2)
  # Drag "Cross-check board minutes" from Verify to Right of reply
  v = block_of(r, K.BOARD)
  drag!(r, middle(rect(v.parts[(:card, "Cross-check board minutes")])),
           middle(rect(v.parts[(:column, 2)])); seconds=1.0)
  hold!(r, 1.3)
  # Drop down to plain Markdown with ⌘E and climb back up
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 1.8)
  key!(r, Keys.e, Keys.cmd)
  hold!(r, 0.9)
end; zoom=1.15, settle=6, wait_s=0.2, crop="crop=1480:960:100:86", poster_frame=12)

# 6. Earthworks estimator — up and down the ladder of a survey block, from its map to every floor level and back,
#    and the quote that the survey feeds (.md with Geo.lad's `geo` block)
const EARTHWORKS = normpath(joinpath(HERE, "..", "..", "pages", "usage examples", "earthworks-cutfill"))

"""
Start the copy of the earthworks page at the same floor levels each time, as a drag in Ladder
changes them in the page itself, and say what to drag in words that stay true while they change
"""
earthworks_prepare(work) = begin
  page = joinpath(work, "estimate.md")
  text = replace(read(page, String),
                 r"upper_rl = [0-9.]+m" => "upper_rl = 595.1m",
                 r"lower_rl = [0-9.]+m" => "lower_rl = 593.2m",
                 r"drag `[0-9.]+m` or `[0-9.]+m` above" => "drag either floor level above")
  write(page, text)
end

"Draw `seconds` of frames as the wall clock goes, for what moves by itself, like the ladder beside a block as it opens"
live!(r::Recorder, seconds) = (foreach(_ -> (sleep(1 / FPS); shoot!(r)), 1:max(1, round(Int, seconds * FPS))); r)

"The ladder beside the block that the mouse is over, which the window keeps"
side_ladder(r::Recorder) = r.e.nodes[:side_ladder]

"Take the mouse from the block that it's over onto the small ladder beside it, which opens it"
open_ladder!(r::Recorder) = begin
  l = side_ladder(r)
  glide!(r, middle(rect(l)); seconds=0.5)
  live!(r, 0.5)
  l
end

"Click the row of level `i` of the open ladder beside a block"
rung!(r::Recorder, i) = (click!(r, middle(rect(side_ladder(r).rungs[i])); seconds=0.35); live!(r, 0.2))

"Where the chart `c` of a pad shows the floor level `z` metres, half way down it"
chart_at(c, z) = begin
  b = rect(c)
  lo, hi = Geo.span(c.pad)
  (K.num(b.left) + 52 + (z - lo) / (hi - lo) * (K.num(b.width) - 62), K.num(b.top) + K.num(b.height) / 2)
end

"Where the window shows `word`, `k` characters into it, in the row of a sheet that holds `row`"
sheet_word(r::Recorder, row, word, k=1) = begin
  e = r.e
  i = line_of(r, row)
  line = e.buf.lines[i]
  c = length(line, 1, first(findfirst(word, line))) - 1 + k
  it = K.item(e, i)
  s = it.content
  n = findfirst(==(i), s.rows)
  f, dx = K.cellflow(s, n, findfirst(cell -> cell.lo <= c <= cell.limit, s.cells[n]))
  l, cx = K.spot(f, c)
  (K.num(e.origin[1] + K.item_room(e, it)[1] + dx + cx), K.num(e.origin[2] + it.top + K.row_top(s, n) + K.line_top(f, l) + f.lines[l].high / 2))
end

"""
Two clicks where the mouse is, which select a word. A frame of the recording takes longer than a
person's two clicks, so the second click is dated as soon after the first as a person's would be.
"""
double_click!(r::Recorder) = (click!(r); r.e.clicked = (time(), r.e.clicked[2], r.e.clicked[3]); click!(r))

film_earthworks() = begin
  Geo.start(K)
  record_case("earthworks", EARTHWORKS, "estimate.md", r -> begin
    e = r.e
    # The floor levels at the top, the survey's map in the middle, and the volumes under it
    e.scroll.offset = px(scroll_for(r, "upper_rl =", 60))
    for _ in 1:4; Base.invokelatest(frame, r.w); end
    # Zoom the map in on the two house pads
    v = block_of(r, "geo")
    c = v.canvas
    mids = [Geo.feature_centroid(f) for f in c.dataset.features if f.id in ("upper_pad", "lower_pad")]
    zoom_at!(c, 2.0, geo_to_screen(c, sum(p.lon for p in mids) / 2, sum(p.lat for p in mids) / 2)...)
    for _ in 1:4; Base.invokelatest(frame, r.w); end
    at!(r, 720, 165)
    hold!(r, 0.6)
    # Over the survey, its ladder shows beside it. Up a level: from the map at one floor level to every floor level.
    glide!(r, (860, 330); seconds=0.6)
    hold!(r, 0.2)
    open_ladder!(r)
    hold!(r, 0.4)
    rung!(r, 3)
    # Each pad's chart: the cut and the fill at every floor level. A drag on the Upper Pad's chart
    # keeps each level it goes over, in the line at the top of the page.
    chart = v.parts[(:pad_chart, "upper_pad")]
    from, to = chart_at(chart, 595.1), chart_at(chart, 593.7)
    glide!(r, from; seconds=0.6)
    hold!(r, 0.5)
    press!(r)
    # Each step waits in wall time, so that Ladder writes the level and works out the volumes before the
    # next frame, as it does for a hand that moves at a person's speed
    n = 24
    for k in 1:n
      at!(r, from[1] + (to[1] - from[1]) * ease(k / n), from[2])
      shoot!(r)
      sleep(0.2)
    end
    hold!(r, 0.3)
    release!(r)
    hold!(r, 0.6)
    # Down to the map: the pads at their new floor level, cut in blue
    open_ladder!(r)
    rung!(r, 2)
    glide!(r, (860, 330); seconds=0.5)
    hold!(r, 0.6)
    # The survey's output feeds the quote. Its cut and fill are the first rows of the haulage sheet,
    # and the truck loads, the costs and the total follow from them.
    glide!(r, (1040, 470); seconds=0.4)
    scroll!(r, scroll_for(r, "Soil cut =", 60); seconds=1.4)
    hold!(r, 0.4)
    # Two clicks on `hillside_parcel` select it, and the sheet outlines each other row that reads the survey
    glide!(r, sheet_word(r, "Soil cut =", "hillside_parcel", 4); seconds=0.6)
    double_click!(r)
    hold!(r, 0.3)
    glide!(r, (1050, 300); seconds=0.5)
    hold!(r, 1.6)
  end; zoom=1.05, settle=8, wait_s=0.8, crop="crop=1608:1044:36:51", poster_frame=61, prepare=earthworks_prepare)
end

const CASES = [
  "dossier"    => film_dossier,
  "rover"      => film_rover,
  "solar"      => film_solar,
  "foil"       => film_foil,
  "hearing"    => film_hearing,
  "earthworks" => film_earthworks,
]

if abspath(PROGRAM_FILE) == @__FILE__
  Sys.which("ffmpeg") === nothing && error("ffmpeg is required")
  wanted = isempty(ARGS) ? first.(CASES) : ARGS
  for (name, fn) in CASES
    name in wanted || continue
    fn()
  end
  println("Done.")
  exit()
end
