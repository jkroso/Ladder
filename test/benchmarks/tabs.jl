# KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/tabs.jl [width height]
# Going from tab to tab, in ms: the press, the first frame of the page, then the frames while the tab slides.
# It draws with the CPU in a window that isn't on the screen. The share of the window that a frame paints
# says how much the graphics card would have to do.
@use "../../main" => K
@use "../../blocks/calc_async" CALC_ASYNC
@use "../../code/page_run" page_run
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove onkey onmouse
@use "github.com/jkroso/UI.jl" px rect frame frame_stats
@use GeometryBasics: Vec2
using Statistics, Printf

const REPO = normpath(joinpath(@__DIR__, "../.."))
const SLIDE = 0.35    # seconds: the slide, and a few frames after it

"A page of `n` parts, each with some text, a sheet, sums that use it, and a table"
sums_page(n) = join(("""
  ## Part $i

  $(repeat("The panel holds the parts of circuit $i, and **each one** has a label. ", 6))

  ```sheet
  load$i = $(i)kW * 1.25
  volts$i = 400V
  ```

  The load is !`load$i`, so the current is !`load$i / volts$i`.

  | part | count |
  | --- | --- |
  | fuse | $i |
  | relay | $(2i) |
  """ for i in 1:n), "\n")

tabs(dir) = begin
  add(name, text) = (path = joinpath(dir, name); write(path, text); path)
  cp(joinpath(REPO, "pages/welcome.md"), joinpath(dir, "welcome.md"))
  [add("sums.md", "# Sums\n\n" * sums_page(12)),
   add("words.md", "# Words\n\n" * join((repeat("A line of plain words, with *some* of them marked. ", 8) for _ in 1:120), "\n\n")),
   add("costs.csv", "part,cost\n" * join(("part $i,$(3i)" for i in 1:400), "\n")),
   add("code.jl", read(joinpath(REPO, "window/tabs.jl"), String)),
   joinpath(dir, "welcome.md"), dir]
end

draw(w) = Base.invokelatest(frame, w)
ms(f) = 1000 * @elapsed f()
"Draw frames until the page's sums have run and nothing loads"
rest(e, w; limit=6) = begin
  t = time()
  while time() < t + limit
    draw(w); sleep(0.004)
    run = K.page_runs(e) ? page_run(e) : nothing
    time() > t + 0.8 && (run === nothing || !run.busy) && !K.page_loading(e) && return
  end
end

"Click tab `n`, and give what each part of the switch took, and the share of the window that each frame of the slide painted"
switch(e, w, n) = begin
  r = rect(K.tab_tree(e).children[n])
  at = Vec2{px}(r.left + 40px, r.top + r.height / 2)
  w.mouse = at
  Base.invokelatest(onmouse, w, MouseMove(at, w)); draw(w)
  press = ms(() -> (w.keys |= Keys.mouse_left; Base.invokelatest(onkey, w, KeyPress{Keys.mouse_left}(0, w))))
  first = ms(() -> draw(w))
  w.keys ⊻= Keys.mouse_left
  Base.invokelatest(onkey, w, KeyRelease{Keys.mouse_left}(0, w))
  slide, areas, t = Float64[], Float64[], time()
  while time() < t + SLIDE
    push!(slide, ms(() -> draw(w))); push!(areas, frame_stats(w).dirty_area)
    sleep(max(0.001, 0.0083 - slide[end] / 1000))
  end
  (; press, first, slide, areas)
end

run_tabs(dir, W, H) = begin
  K.SETTINGS_FILE[], K.PLACE_FILE[] = joinpath(dir, "settings"), joinpath(dir, "place")
  K.PAGE_ASYNC[] = CALC_ASYNC[] = true
  paths = tabs(mkdir(joinpath(dir, "tabs")))
  e = K.build_editor(paths[1])
  w = Window(e, size=(W*px, H*px))
  foreach(p -> (Base.invokelatest(K.show_tab_page!, e, p); rest(e, w)), paths[2:end])
  e.panel || K.toggle_panel!(e)
  rest(e, w)
  foreach(n -> (switch(e, w, n); rest(e, w)), eachindex(paths))   # the first round compiles
  got = [[switch(e, w, n) for n in eachindex(paths)] for _ in 1:4][2:end]
  @printf("%d × %d\n%-12s %7s %12s %14s %13s %14s\n", W, H, "to", "press", "first frame", "slide, median", "slide, worst", "painted, median")
  for (n, p) in enumerate(paths)
    g = getindex.(got, n)
    @printf("%-12s %7.2f %12.2f %14.2f %13.2f %13.1f%%\n", isdir(p) ? "a folder" : basename(p), median(x.press for x in g), median(x.first for x in g),
            median(median(x.slide) for x in g), median(maximum(x.slide) for x in g), 100median(median(x.areas) for x in g))
  end
  close(w)
end

mktempdir() do dir
  W, H = isempty(ARGS) ? (1600, 1000) : parse.(Int, ARGS)
  run_tabs(realpath(dir), W, H)
end
