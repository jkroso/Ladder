# Record multi-clip feature demo videos for Ladder, into `demos/<feature>/clips/`.
#
#     julia -O0 --project=. demos/film_features.jl
#     julia -O0 --project=. demos/film_features.jl ladder-of-abstraction live-sums-and-sheets
#
# Runs headless using Ladder's own UI & event loop (same approach as `film.jl`),
# saving crisp 1920x1200 (1280x800 @ 1.5x) 20fps MP4 clips with no burned-in
# captions so each folder's `project.cut` owns all titles, badges, and captions.

@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use Colors: @colorant_str, RGBA
@use Dates: Date

const FPS = 20
const WIDE, TALL = 1280, 800
const SCALE = 1.5
const DEMOS_DIR = @__DIR__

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

glide!(r::Recorder, (x, y); seconds=0.65) = begin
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
click!(r::Recorder, place; seconds=0.6) = (glide!(r, place; seconds); click!(r))
drag!(r::Recorder, from, to; seconds=0.95) = (glide!(r, from; seconds=0.55); press!(r); hold!(r, 0.12); glide!(r, to; seconds); hold!(r, 0.15); release!(r); hold!(r, 0.2))

key!(r::Recorder, k, held...) = begin
  w = r.w
  foreach(h -> w.keys |= h, held)
  onkey(w, KeyPress{k}(0, w))
  foreach(h -> w.keys ⊻= h, held)
  shoot!(r)
end

type!(r::Recorder, text; each=0.06) = begin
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

words_at(r::Recorder, words; along=160) = begin
  e = r.e
  it = K.item(e, line_of(r, words))
  (K.num(e.origin[1]) + along, K.num(e.origin[2] + it.top) + 16)
end

inline_chip(r::Recorder, words, which=1) = begin
  e = r.e
  li = line_of(r, words)
  it = K.item(e, li)
  flow = it.content
  chars = collect(e.buf.lines[li])
  seen = 0
  for vl in flow.lines, seg in vl.segs
    (seg.atomic && seg.node === nothing && seg.col >= 2 && seg.col + seg.n <= length(chars) && chars[seg.col-1] == '!' && chars[seg.col] == '`') || continue
    K.number_at(String(chars[seg.col+1:seg.col+seg.n])) === nothing && continue
    seen += 1
    seen == which && return (K.num(e.origin[1] + seg.x + seg.w / 2), K.num(e.origin[2] + it.top + flow.above + vl.top + vl.high / 2))
  end
  error("Inline chip #$which not found on line matching '$words'")
end

sheet_chip(r::Recorder, row_idx; sheet_index=1) = begin
  e = r.e
  starts = findall(==("```sheet"), e.buf.lines)
  it = K.item(e, starts[sheet_index] + 1)
  s = it.content
  wide = K.chip_w(K.Face(K.SHEET_FONT, K.SHEET_WEIGHT, s.size, K.colours.ink, false), s.results[row_idx])
  (K.num(e.origin[1] + e.width - K.SHEET_X - wide / 2), K.num(e.origin[2] + it.top + K.row_top(s, row_idx) + s.heights[row_idx] / 2))
end

scroll_to!(r::Recorder, words; top=40, seconds=0.8) = begin
  e = r.e
  from = K.num(e.scroll.offset)
  most = max(0.0, K.num(e.scroll.content_height) - (TALL - K.num(K.above_page(e))))
  to = clamp(K.num(K.item(e, line_of(r, words)).top) - top, 0.0, most)
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    e.scroll.offset = px(from + (to - from) * ease(k / n))
    shoot!(r)
  end
  r
end

scroll_by!(r::Recorder, delta; seconds=0.8) = begin
  e = r.e
  from = K.num(e.scroll.offset)
  most = max(0.0, K.num(e.scroll.content_height) - (TALL - K.num(K.above_page(e))))
  to = clamp(from + delta, 0.0, most)
  n = max(1, round(Int, seconds * FPS))
  for k in 1:n
    e.scroll.offset = px(from + (to - from) * ease(k / n))
    shoot!(r)
  end
  r
end

"Record a single clip by opening `target` (file or folder), running `fn(r)`, and encoding to `out_mp4`."
record_clip(out_mp4::AbstractString, target::AbstractString, fn::Function; settle=4, wait_s=0.0) = begin
  dir = realpath(mktempdir(cleanup=true))
  frames = mkpath(joinpath(dir, "frames"))
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  was = K.calendar_day[]
  K.calendar_day[] = Date(2026, 11, 18)
  e = Base.invokelatest(K.build_editor, target)
  e.remember = false
  w = Window(e, size=(px(WIDE), px(TALL)))
  r = Recorder(e, w, target, frames, 0)
  try
    for _ in 1:settle
      Base.invokelatest(frame, w)
    end
    if wait_s > 0
      sleep(wait_s)
      for _ in 1:3
        Base.invokelatest(frame, w)
      end
    end
    K.focus(e)
    Base.invokelatest(fn, r)
  finally
    K.calendar_day[] = was
    close(w)
  end
  mkpath(dirname(abspath(out_mp4)))
  run(pipeline(`ffmpeg -y -loglevel error -framerate $FPS -i $(joinpath(frames, "%05d.png")) -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" -c:v libx264 -pix_fmt yuv420p -crf 20 -movflags +faststart $out_mp4`))
  dur = round(r.n / FPS, digits=2)
  println("  recorded $(relpath(out_mp4, DEMOS_DIR)) ($(r.n) frames, $(dur)s)")
  (path=out_mp4, duration=dur)
end

"Record a clip on a fresh temporary workspace populated with `files` (Dict of filename => content) and `copies` (from pages_dir)."
record_doc_clip(out_mp4::AbstractString, main_file::AbstractString, content::AbstractString, fn::Function; copies=String[], settle=5, wait_s=0.0) = begin
  work = realpath(mktempdir(cleanup=true))
  page = joinpath(work, main_file)
  write(page, content)
  for f in copies
    src = joinpath(K.pages_dir[], f)
    dst = joinpath(work, basename(f))
    if isdir(src)
      cp(src, dst; force=true)
    elseif isfile(src)
      cp(src, dst; force=true)
    end
  end
  record_clip(out_mp4, page, fn; settle, wait_s)
end

# ==============================================================================
# Demo Pages
# ==============================================================================

const BATHROOM_MD = """
# The bathroom

This page is a **Markdown** file. Ladder draws each line the way that it [reads](https://github.com/jkroso/Ladder), and every block underneath stays plain text.

- [x] Strip the old tiles
- [ ] Lay the new pipe
- [ ] Tile the walls

```board
Lay the new pipe | Doing
```

```schedule
start: 2026-11-16

Strip the old tiles | 2 days
Lay the new pipe | 3 days | after Strip the old tiles
Tile the walls | 4 days | after Lay the new pipe
```

```day
```

## What it costs

```sheet
Wall area = 14m^2
Tiles each = 11 / m^2
Price = 6.5AUD
Tiles = wall area * tiles each
Cost = tiles * price
```

```progress
done: 0.4
label: The bathroom
```
"""

const INLINE_SUMS_MD = """
# Solar farm model

A utility solar farm of !`farm_size = 2GW` built at !`watt_price = 1.2USD/W` costs !`farm_cost = farm_size * watt_price`.

Because of its scale, !`farm_cost > 2.5e9USD ? "the project exceeds 2.5 billion dollars and needs a multi-bank syndicate." : "the project stays under 2.5 billion dollars and can be financed by a single lead lender."`

Capacity toward our 5 GW target: !`ProgressBar(value = min(1.0, farm_size / 5GW))`

| Option | Capacity | Estimated cost |
|---|---|---|
| Base farm | !`farm_size` | !`farm_cost` |
| Phase 2 expansion | !`farm_size * 1.5` | !`farm_cost * 1.5` |
| Full buildout | !`farm_size * 2` | !`farm_cost * 2` |

```chart
kind: bars
title: Capital cost by phase
```
"""

const SHEETS_MD = """
# Paint & tile estimator

Drag any input on the right and watch every dependent row recalculate with real physical units.

```sheet
Wall length = 12m
Wall height = 2.4m
Area = wall length * wall height
Coats = 2
Coverage = 16m^2 / litre
Litres = area * coats / coverage
Tins = ceil(litres / 4litre)
```

## Solve backwards with ?

Find the wall length that exactly 6 litres of paint will cover:

```sheet
Wall length = ? 12m
Wall height = 2.4m
Area = wall length * wall height
Litres = area * 2 / (16m^2 / litre) = 6litre
```

## Sweep a range into a live chart

```sheet
Side of a tile = 0.2m to 0.6m
Floor area = 36m^2
Tiles = floor area / (side of a tile * side of a tile)
```

```chart
kind: lines
title: Tiles required vs tile size
```
"""

const DIAGRAMS_MD = """
# Architecture & data

Every diagram and chart below is rendered natively from plain text in this file.

```mermaid
flowchart LR
  Idea[Explore an idea] --> Live[Living object]
  Live --> AI[Craft with AI]
  AI --> Clear{Clear yet?}
  Clear -- Yes --> Share([Publish])
  Clear -- No --> Live
```

```mermaid
mindmap
  root((Ladder))
    Documents
      Live sums
      Synced boards
      Diagrams
    Editors
      Video .cut
      Images .art
      3D CAD .sc
    Files
      Plain text
      ⌘E source
```

```chart
kind: bars
title: Quarterly build hours

Quarter | Design | Build | Review
Q1 | 42 | 68 | 24
Q2 | 38 | 84 | 30
Q3 | 50 | 92 | 28
Q4 | 44 | 78 | 36
```
"""

const SPREADSHEET_TAKEOFF_MD = """
# Wall framing & floor plan takeoff

Formulas in a `spreadsheet` block calculate with real units right inside the page.

```spreadsheet
| Wall  | Length | Height | Area         |
| North | 12m    | 2.4m   | = B2 * C2    |
| East  | 8m     | 2.4m   | = B3 * C3    |
| South | 12m    | 2.4m   | = B4 * C4    |
| Total |        |        | = sum(D2:D4) |
```

## Architectural PDF takeoff

Snap-measure counts, cable lengths, and room areas directly off a scaled plan:

```takeoff
plan: plan.pdf
page: 1
scale: 1:100

count | Double power point
  164.2,483.5 164.2,268.1 308.7,449.5 235.0,242.6 331.4,494.9 436.3,494.9 382.4,364.5 331.4,245.4 436.3,245.4 459.0,494.9
count | Ceiling light
  235.0,415.5 382.4,475.0 382.4,324.8 521.3,469.4 481.7,307.8 558.2,307.8
length | Cable to the kitchen | +10%
  161.3,500.6 314.4,500.6 314.4,398.5 382.4,398.5
```
"""

const CAD_IN_DOC_MD = """
# Parametric mounting bracket

The two mounting holes in the bracket base are !`hole = 6mm` across. Every 3D model and SolidCraft part embeds live inside the page.

```view
bracket.sc
aspect: 16:9
```

## 3D mesh inspection

Drag directly on any `.stl` or `.glb` model to orbit in place:

```view
knot.stl
aspect: 16:9
```
"""

# ==============================================================================
# Feature Recording Suites
# ==============================================================================

film_ladder_of_abstraction() = begin
  clips = joinpath(DEMOS_DIR, "ladder-of-abstraction", "clips")
  println("Filming ladder-of-abstraction...")
  record_doc_clip(joinpath(clips, "01-markdown-levels.mp4"), "bathroom.md", BATHROOM_MD, r -> begin
    at!(r, 920, 480)
    hold!(r, 1.4)
    click!(r, words_at(r, "This page is a"))
    hold!(r, 0.3)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 2.4)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.2)
  end; copies=["progress.jl"])

  record_doc_clip(joinpath(clips, "02-inspect-live-code.mp4"), "bathroom.md", BATHROOM_MD, r -> begin
    scroll_to!(r, "## What it costs"; top=30, seconds=0.05)
    e, w = r.e, r.w
    bar = block_of(r, "progress").value
    at!(r, 900, 260)
    hold!(r, 0.5)
    w.keys |= Keys.cmd; w.keys |= Keys.opt
    glide!(r, sheet_chip(r, 4); seconds=0.6)
    hold!(r, 0.6)
    glide!(r, middle(rect(bar)); seconds=0.7)
    hold!(r, 0.9)
    w.keys ⊻= Keys.cmd; w.keys ⊻= Keys.opt
    method = K.drawn_by(bar)
    file, at = K.code_place(method)
    K.open!(e, file)
    K.show_line!(e, at)
    K.hold!(e, at, 150px)
    at!(r, 960, 300)
    hold!(r, 1.1)
    b = e.buf
    for i in at:at+4, (old, new) in ("height(10px)" => "height(22px)", "radius(5px)" => "radius(11px)")
      while (m = findfirst(old, b.lines[i])) !== nothing
        from = length(b.lines[i], 1, prevind(b.lines[i], first(m)))
        K.edit!(b, (i, from), (i, from + length(old)), new)
        hold!(r, 0.25)
      end
    end
    b.caret = b.anchor = (at, 0)
    hold!(r, 0.4)
    K.run_here!(e)
    hold!(r, 0.6)
    K.open!(e, r.page)
    K.show_line!(e, line_of(r, "## What it costs"))
    K.hold!(e, line_of(r, "## What it costs"), 30px)
    at!(r, 900, 300)
    hold!(r, 1.8)
  end; copies=["progress.jl"])
end

film_live_sums_and_sheets() = begin
  clips = joinpath(DEMOS_DIR, "live-sums-and-sheets", "clips")
  println("Filming live-sums-and-sheets...")
  record_doc_clip(joinpath(clips, "01-inline-sums.mp4"), "solar-farm.md", INLINE_SUMS_MD, r -> begin
    at!(r, 900, 380)
    hold!(r, 1.0)
    c1 = inline_chip(r, "A utility solar farm", 1)
    drag!(r, c1, (c1[1] + 95, c1[2]); seconds=1.6)
    hold!(r, 0.9)
    c2 = inline_chip(r, "A utility solar farm", 1)
    drag!(r, c2, (c2[1] - 70, c2[2]); seconds=1.4)
    hold!(r, 1.1)
  end)

  record_doc_clip(joinpath(clips, "02-live-sheet.mp4"), "estimator.md", SHEETS_MD, r -> begin
    at!(r, 920, 320)
    hold!(r, 0.9)
    c = sheet_chip(r, 1; sheet_index=1)
    drag!(r, c, (c[1] + 85, c[2]); seconds=1.5)
    hold!(r, 0.8)
    scroll_to!(r, "## Solve backwards"; top=30, seconds=1.0)
    hold!(r, 1.0)
    scroll_to!(r, "## Sweep a range"; top=30, seconds=1.0)
    hold!(r, 1.4)
  end)
end

film_connected_views() = begin
  clips = joinpath(DEMOS_DIR, "connected-views", "clips")
  println("Filming connected-views...")
  record_doc_clip(joinpath(clips, "01-tasks-and-board.mp4"), "bathroom.md", BATHROOM_MD, r -> begin
    at!(r, 900, 420)
    hold!(r, 0.9)
    click!(r, todo_box(r, "Lay the new pipe"); seconds=0.65)
    hold!(r, 1.2)
    v = block_of(r, K.BOARD)
    drag!(r, middle(rect(v.parts[(:card, "Tile the walls")])), middle(rect(v.parts[(:column, 2)])); seconds=1.0)
    hold!(r, 1.4)
  end; copies=["progress.jl"])

  record_doc_clip(joinpath(clips, "02-schedule-and-day.mp4"), "bathroom.md", BATHROOM_MD, r -> begin
    scroll_to!(r, "```schedule"; top=30, seconds=0.05)
    v = block_of(r, K.DAY_BLOCK)
    at!(r, 860, 420)
    hold!(r, 0.7)
    y = v.box[2] + 30
    today = findfirst(==(K.calendar_today()), v.days)
    drag!(r, (K.day_spot(v, today), y), (K.day_spot(v, min(today + 7, length(v.days))), y); seconds=2.0)
    hold!(r, 1.0)
    click!(r, middle(rect(v.parts[(:button, :today)])); seconds=0.6)
    hold!(r, 1.0)
  end; copies=["progress.jl"])
end

film_diagrams_and_data() = begin
  clips = joinpath(DEMOS_DIR, "diagrams-and-data", "clips")
  println("Filming diagrams-and-data...")
  record_doc_clip(joinpath(clips, "01-diagrams-and-charts.mp4"), "architecture.md", DIAGRAMS_MD, r -> begin
    at!(r, 920, 320)
    hold!(r, 1.1)
    scroll_by!(r, 340; seconds=1.0)
    hold!(r, 1.0)
    scroll_by!(r, 360; seconds=1.0)
    hold!(r, 1.0)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.4)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 0.8)
  end)

  record_doc_clip(joinpath(clips, "02-spreadsheets-and-takeoffs.mp4"), "takeoff.md", SPREADSHEET_TAKEOFF_MD, r -> begin
    at!(r, 920, 300)
    hold!(r, 1.1)
    scroll_to!(r, "## Architectural PDF takeoff"; top=24, seconds=1.0)
    hold!(r, 1.6)
    K.open!(r.e, joinpath(K.pages_dir[], "costs.csv"))
    hold!(r, 1.3)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.2)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 0.8)
  end; copies=["plan.pdf"])
end

film_cad_and_3d() = begin
  clips = joinpath(DEMOS_DIR, "cad-and-3d", "clips")
  println("Filming cad-and-3d...")
  record_clip(joinpath(clips, "01-solidcraft-editor.mp4"), joinpath(K.pages_dir[], "bracket.sc"), r -> begin
    at!(r, 640, 420)
    hold!(r, 1.0)
    drag!(r, (640, 420), (820, 360); seconds=1.4)
    hold!(r, 0.6)
    drag!(r, (820, 360), (540, 470); seconds=1.4)
    hold!(r, 1.0)
  end; settle=8, wait_s=1.0)

  record_doc_clip(joinpath(clips, "02-cad-in-document.mp4"), "bracket-doc.md", CAD_IN_DOC_MD, r -> begin
    at!(r, 640, 430)
    hold!(r, 1.0)
    drag!(r, (580, 430), (760, 380); seconds=1.3)
    hold!(r, 0.7)
    scroll_to!(r, "## 3D mesh inspection"; top=24, seconds=0.9)
    hold!(r, 0.6)
    drag!(r, (580, 450), (780, 410); seconds=1.3)
    hold!(r, 0.8)
  end; copies=["bracket.sc", "knot.stl"], settle=8, wait_s=1.0)
end

film_studio_editors() = begin
  clips = joinpath(DEMOS_DIR, "studio-editors", "clips")
  println("Filming studio-editors...")
  record_clip(joinpath(clips, "01-image-editor.mp4"), joinpath(K.pages_dir[], "poster"), r -> begin
    at!(r, 640, 400)
    hold!(r, 1.2)
    key!(r, Keys.tab)
    hold!(r, 1.4)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.6)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.0)
  end; settle=8, wait_s=0.6)

  record_clip(joinpath(clips, "02-video-editor.mp4"), joinpath(K.pages_dir[], "marketing-demo"), r -> begin
    at!(r, 520, 620)
    hold!(r, 1.3)
    glide!(r, (760, 620); seconds=1.0)
    hold!(r, 0.7)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.6)
    key!(r, Keys.e, Keys.cmd)
    hold!(r, 1.0)
  end; settle=8, wait_s=0.8)

  record_clip(joinpath(clips, "03-terminal-and-palette.mp4"), joinpath(K.pages_dir[], "session.vt"), r -> begin
    at!(r, 820, 420)
    hold!(r, 1.4)
    key!(r, Keys.p, Keys.cmd, Keys.shft)
    hold!(r, 0.6)
    type!(r, "theme")
    hold!(r, 0.4)
    key!(r, Keys.enter)
    hold!(r, 0.5)
    type!(r, "night")
    hold!(r, 0.4)
    key!(r, Keys.enter)
    hold!(r, 0.3)
    r.e.theme == :night || (r.e.popup = :none; K.theme!(r.e, :night))
    hold!(r, 1.4)
  end; settle=6, wait_s=0.3)
end

const SUITES = [
  "ladder-of-abstraction" => film_ladder_of_abstraction,
  "live-sums-and-sheets"  => film_live_sums_and_sheets,
  "connected-views"       => film_connected_views,
  "diagrams-and-data"     => film_diagrams_and_data,
  "cad-and-3d"            => film_cad_and_3d,
  "studio-editors"        => film_studio_editors,
]

if abspath(PROGRAM_FILE) == @__FILE__
  Sys.which("ffmpeg") === nothing && error("ffmpeg is required (brew install ffmpeg)")
  wanted = isempty(ARGS) ? first.(SUITES) : ARGS
  for (name, fn) in SUITES
    name in wanted || continue
    fn()
  end
  println("All requested feature clips recorded.")
  exit()
end
