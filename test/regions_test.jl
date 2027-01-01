# KIP_FROZEN=1 julia -O0 --project=. test/regions_test.jl
@use Test: @testset, @test
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window MouseMove onmouse
@use "github.com/jkroso/UI.jl" px save_png frame_stats focus rect scene paint_key
@use "github.com/jkroso/UI.jl/Interface/draw" frame
@use "github.com/jkroso/UI.jl/Interface/abstract" skipping version
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use GeometryBasics: Vec2
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")

function report_diff(label, actual, expected; max_lsb_tol::Int=0, max_pixels_tol::Int=0)
  actual == expected && return true
  diffs = findall(actual .!= expected)
  ys = [d[1] for d in diffs]; xs = [d[2] for d in diffs]
  maxd = maximum(diffs) do d
    a, b = reinterpret(UInt32, actual[d]), reinterpret(UInt32, expected[d])
    max(abs(Int((a >> 24) & 0xff) - Int((b >> 24) & 0xff)),
        abs(Int((a >> 16) & 0xff) - Int((b >> 16) & 0xff)),
        abs(Int((a >> 8) & 0xff) - Int((b >> 8) & 0xff)),
        abs(Int(a & 0xff) - Int(b & 0xff)))
  end
  if maxd <= max_lsb_tol && length(diffs) <= max_pixels_tol
    return true
  end
  println("PIXEL DIFF [$label]: $(length(diffs))/$(length(actual)) max_lsb=$maxd bbox y=$(extrema(ys)) x=$(extrema(xs)) sample=$(diffs[1]) actual=$(actual[diffs[1]]) expected=$(expected[diffs[1]])")
  false
end

function compare_buffer(e, w, actual; label="buffer", max_lsb_tol::Int=0, max_pixels_tol::Int=0)
  saved = skipping[]
  try
    skipping[] = false
    empty!(e.flows)
    expected = copy(frame(w))
    @test report_diff(label, actual, expected; max_lsb_tol, max_pixels_tol)
  finally
    skipping[] = saved
  end
end

function compare_redraw(e, w, frames; max_lsb_tol::Int=0, max_pixels_tol::Int=0)
  path = joinpath(dir, "frame.png")
  frames(3)
  buf = copy(frame(w))
  save_png(path, w)
  before = pixels(path)
  saved = skipping[]
  try
    skipping[] = false
    empty!(e.flows)
    expected_buf = copy(frame(w))
    @test report_diff("redraw", buf, expected_buf; max_lsb_tol, max_pixels_tol)
    save_png(path, w)
    @test before == pixels(path)
  finally
    skipping[] = saved
  end
end

@testset "text geometry survives a blink and follows scroll, edits and undo" begin
  path = joinpath(dir, "text.md")
  write(path, join(["## Title $i\n\nA **formatted** paragraph $i.\n" for i in 1:250], "\n"))
  e = K.build_editor(path)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=1)
  try
    e.buf.reading = true
    frames(5)
    block = first(K.shown_parts(e))
    v, items, visible = version(block), e.layout, e.shown
    e.blink = time()
    frames()
    @test first(K.shown_parts(e)) === block && version(block) == v != 0
    @test e.layout === items
    e.scroll.offset = 480px
    frames()
    @test first(K.shown_parts(e)) !== block && e.layout === items && e.shown != visible
    K.edit!(e.buf, (3, 0), (3, 0), "More words ")
    frames()
    @test e.layout !== items
    K.undo!(e.buf)
    frames()
    @test [it.top for it in e.layout] == [it.top for it in items]
    e.buf.reading = true
    e.scroll.offset = 0px
    compare_redraw(e, w, frames)
  finally
    close(w)
  end
end

@testset "source selection and document have separate revisions" begin
  path = joinpath(dir, "code.jl")
  write(path, join(["value$i = $i" for i in 1:800], "\n"))
  e = K.build_editor(path)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=1)
  try
    frames(5)
    block = first(K.shown_parts(e))
    v = version(block)
    e.buf.anchor, e.buf.caret = (2, 1), (4, 2)
    frames(2)
    @test first(K.shown_parts(e)) === block && version(block) == v != 0
    ui = (left=0px, top=0px)
    boxes = K.selection_boxes(nothing, e, ui)
    @test !isempty(boxes) && K.selection_boxes(nothing, e, ui) === boxes
    e.buf.caret = (4, 5)
    @test K.selection_boxes(nothing, e, ui) != boxes
    @test K.selection_boxes(nothing, e, (left=20px, top=0px)) != K.selection_boxes(nothing, e, ui)
    e.buf.reading = true
    compare_redraw(e, w, frames)
  finally
    close(w)
  end
end

@testset "popup updates only affected rows and tables keep their layout path" begin
  path = joinpath(dir, "grid.md")
  write(path, "| Name | Count |\n| --- | --- |\n| A | 123 |\n")
  e = K.build_editor(path)
  w = Window(e, size=(900px, 800px))
  (; frames) = drive(w, frames=1, slide=false)
  try
    frames(5)
    @test !K.reusable_text(e) && first(e.layout).content isa K.Grid
    K.open_palette!(e)
    frames(4)
    p = K.palette(e)
    row(k) = e.nodes[(:palette_row, k)]
    frames(2)
    v1, v4 = version(row(1)), version(row(4))
    @test v1 > 0 && v4 > 0 && p.pick == 1
    p.pick = 2
    frames()
    @test p.pick == 2
    @test version(row(1)) != v1
    @test version(row(4)) == v4
    # Cached PaletteFrost blur and PaletteLens shadow must match fresh uncached redraw
    # (allow <=4 LSB on <=32 pixels where Skia's software analytic AA clips PaletteLens's curved flare at the dirty rect edge)
    w.focus = nothing
    compare_redraw(e, w, frames; max_lsb_tol=4, max_pixels_tol=32)
  finally
    close(w)
  end
end

function first_of(parts, T)
  for p in parts
    p isa T && return p
  end
  nothing
end

@testset "rich Markdown reuses static blocks and incremental outline/word counts match fresh" begin
  path = joinpath(dir, "rich.md")
  write(path, join(["""## Section $i

A **paragraph** with a footnote[^n$i].

```python
def f$i(x):
    return x + $i
```

| Col | Val |
| --- | --- |
| A$i | $i |

[^n$i]: Note $i.
""" for i in 1:25], "\n"))
  e = K.build_editor(path)
  w = Window(e, size=(900px, 800px))
  (; frames) = drive(w, frames=1, slide=false)
  try
    e.buf.reading = true
    frames(5)
    @test !K.reusable_text(e)
    shown = K.shown_parts(e)
    h = first_of(shown, K.Heading)
    cb = first_of(shown, K.CodeBlock)
    vh, vc = version(h), version(cb)
    @test vh > 0 && vc > 0
    e.blink = time()
    frames()
    shown2 = K.shown_parts(e)
    @test first_of(shown2, K.Heading) === h && version(h) == vh
    @test first_of(shown2, K.CodeBlock) === cb && version(cb) == vc
    compare_redraw(e, w, frames)
    # Sidebar with cached page_shadow matches uncached redraw pixel-for-pixel
    e.panel || K.toggle_panel!(e)
    while K.opened(e) != 1
      frames(1)
    end
    compare_redraw(e, w, frames)
    # Incremental prose edit keeps outline identity and updates word count accurately
    e.buf.reading = false
    frames(2)
    out_before = K.page_outline(e)
    w_before = K.words_left(e, -Inf)
    K.edit!(e.buf, (3, 0), (3, 0), "Three extra words ")
    frames(2)
    @test K.page_outline(e) === out_before
    @test K.words_left(e, -Inf) == w_before + 3
    # Editing a heading invalidates outline
    K.edit!(e.buf, (1, 0), (1, 0), "#")
    frames(2)
    @test K.page_outline(e) !== out_before
  finally
    close(w)
  end
end

@testset "dirty-rect repaint and scroll-blit match full redraw bit-for-bit" begin
  code_path = joinpath(dir, "dirty_code.jl")
  write(code_path, join(["value_$i(x) = x + $i" for i in 1:600], "\n"))
  e = K.build_editor(code_path)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=1, slide=false)
  try
    frames(4)
    focus(e); frames(2)
    # 1) Idle frame skips Skia entirely
    e.blink = time()
    p_base = copy(frame(w))
    p_idle = copy(frame(w))
    st_idle = frame_stats(w)
    @test st_idle.dirty_rects == 0 && !st_idle.scroll_blitted
    @test p_idle == p_base

    # 2) Caret blink OFF and ON repaints only a tiny caret dirty rect
    e.blink = time() - 0.65
    p_off = copy(frame(w))
    st_off = frame_stats(w)
    @test st_off.dirty_rects == 1 && st_off.dirty_area < 0.02 && !st_off.scroll_blitted
    compare_buffer(e, w, p_off)
    frame(w) # re-establish retained snapshot

    e.blink = time()
    p_on = copy(frame(w))
    st_on = frame_stats(w)
    @test st_on.dirty_rects == 1 && st_on.dirty_area < 0.02 && !st_on.scroll_blitted
    compare_buffer(e, w, p_on)
    frame(w)

    # Crossing the viewport boundary must not change the type of the
    # document key. Keep the caret lit throughout the redraw comparisons.
    e.blink = time() + 30
    doc = e.nodes[:document]
    visible = paint_key(doc, rect(doc))
    @test visible.caret_bounds.rect !== nothing
    for offset in (480px, 0px)
      e.scroll.offset = offset
      moved = copy(frame(w))
      key = paint_key(doc, rect(doc))
      @test typeof(key) === typeof(visible)
      @test (key.caret_bounds.rect === nothing) == (offset > 0px)
      compare_buffer(e, w, moved)
      frame(w)
    end
    e.blink = time()

    # 3) Vertical scroll down & up uses scroll-blit and matches full redraw bit-for-bit
    e.buf.reading = true
    frame(w); frame(w)
    e.scroll.offset = 160px
    p_down = copy(frame(w))
    st_down = frame_stats(w)
    @test st_down.scroll_blitted && st_down.dirty_area < 0.45
    compare_buffer(e, w, p_down)
    frame(w)

    e.scroll.offset = 60px
    p_up = copy(frame(w))
    st_up = frame_stats(w)
    @test st_up.scroll_blitted && st_up.dirty_area < 0.45
    compare_buffer(e, w, p_up)
    frame(w)

    # 4) Command palette pick move repaints only the two affected rows
    K.open_palette!(e)
    frames(4)
    w.focus = nothing
    frame(w); frame(w)
    K.palette(e).pick = 2
    p_pick = copy(frame(w))
    st_pick = frame_stats(w)
    @test st_pick.dirty_rects >= 1 && st_pick.dirty_area < 0.3 && !st_pick.scroll_blitted
    compare_buffer(e, w, p_pick; label="palette pick", max_lsb_tol=4, max_pixels_tol=32)
  finally
    close(w)
  end
end

@testset "sidebar tab hover shade updates when moving between tabs" begin
  p1 = joinpath(dir, "tab_hover_a.md")
  p2 = joinpath(dir, "tab_hover_b.md")
  p3 = joinpath(dir, "tab_hover_c.md")
  write(p1, "# Alpha\n\nAlpha body.\n")
  write(p2, "# Beta\n\nBeta body.\n")
  write(p3, "# Gamma\n\nGamma body.\n")
  e = K.build_editor(p1)
  w = Window(e, size=(900px, 700px))
  (; frames) = drive(w, frames=1, slide=false)
  try
    K.open!(e, p2)
    K.open!(e, p3)
    e.panel || K.toggle_panel!(e)
    while K.opened(e) != 1
      frames(1)
    end
    frames(4)
    focus(e); frames(2)
    tree = K.tab_tree(e)
    tab(name) = only([it for it in tree.children if basename(it.firstchild.path) == name])
    t1, t2, t3 = tab("tab_hover_a.md"), tab("tab_hover_b.md"), tab("tab_hover_c.md")
    r1, r2, r3 = rect(t1), rect(t2), rect(t3)
    move!(pos) = (p = Vec2{px}(pos[1], pos[2]); onmouse(w, MouseMove(p, w)); w.mouse = p)
    mid(r) = (r.left + r.width / 2, r.top + r.height / 2)
    find_named(ui, name) = begin
      hasproperty(ui, :from) && hasproperty(ui.from, :name) && ui.from.name == name && return ui
      hasproperty(ui, :children) || return nothing
      for c in ui.children
        found = find_named(c, name)
        found === nothing || return found
      end
      nothing
    end
    # Establish memoized sidebar/tab_tree state while pointer is over the page
    move!((px(600), px(300))); frames(3)
    @test version(tree) > 0
    @test find_named(scene(w), "Hover shade") === nothing

    # Move from page onto active tab (t3), then onto non-active tabs (t2 -> t1), then back to t3 and page
    move!(mid(r3)); frame(w)
    @test find_named(scene(w), "Hover shade") === nothing
    move!(mid(r2)); frame(w)
    hs2 = find_named(scene(w), "Hover shade")
    @test hs2 !== nothing && hs2.top == r2.top
    move!(mid(r1)); frame(w)
    hs1 = find_named(scene(w), "Hover shade")
    @test hs1 !== nothing && hs1.top == r1.top
    move!(mid(r3)); frame(w)
    @test find_named(scene(w), "Hover shade") === nothing
    move!(mid(r1)); frame(w)
    hs1_again = find_named(scene(w), "Hover shade")
    @test hs1_again !== nothing && hs1_again.top == r1.top
    # Moving back to the page clears hover shade and restores sidebar memoization
    move!((px(600), px(300))); frame(w)
    @test find_named(scene(w), "Hover shade") === nothing
    @test version(tree) > 0
  finally
    close(w)
  end
end
