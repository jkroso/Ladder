# Core non-blocking progressive page loading primitives, generation cancellation,
# and shared loading placeholders (LoadRing, LoadingBox).

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" px Box Row Text Alignment WrapMode padding radius border background width height SemanticUI ConcreteRect describe draw redraw_in!
@use Skia
@use Colors: RGBA
@use "../look" colours SANS grow num
@use "../strokes" ink
@use "../shared" STARTUP_WAKE
@use "../editor_type" hosted state_of
@use "../folder_page" on_screen
@use "../buffer" RUN_WAIT load
@use "../blocks/calc_async" calcs_run calc_done_count
@use "../blocks/blocks" blocks_loading

export PAGE_ASYNC, FORCE_SYNC_PAGE, with_sync_page, page_async, LAYOUT_BUDGET, UNSEEN_BUDGET, OPEN_INLINE_WAIT,
       PAGE_READER, LIST_READER,
       PageLoadState, page_load_state, page_load_gen!, page_load_current,
       page_pending, page_pending_view, page_loading, PAGE_LOADING_HOOKS, wake_page!, wait_page_load!,
       TITLE_LOADING_HOOKS, TITLE_RING_DELAY, TITLE_RING_STAYS, TitleLoadState,
       title_loading, title_ring_active, title_ring_showing, title_ring_shown!, reset_title_ring!,
       LoadRing, LoadingBox

"""
Whether page opening, progressive layout, image decoding, and heavy blocks run
asynchronously off the main thread.
- `nothing` (default): active only in live GUI windows (not headless tests, printing, or hosted sub-editors).
- `true`: enable for async tests (still disabled for hosted sub-editors).
- `false`: force synchronous loading.
"""
const PAGE_ASYNC = Ref{Union{Nothing,Bool}}(nothing)

"Frame time budget (seconds) for progressive Markdown layout."
const LAYOUT_BUDGET = Ref(0.012)

"""
How many seconds of a frame go to the parts of an opening page that are out of
sight. The rest of the frame takes about 4 ms, and a screen that draws 120
frames a second has 8.3 ms for one. So a tab that slides while its page fills
in doesn't stutter.
"""
const UNSEEN_BUDGET = Ref(0.004)

"Inline fast-path wait (seconds) in `open!` / `list_files!` before showing a loading state."
const OPEN_INLINE_WAIT = Ref(0.015)

"Testable file reader used by async `open!` to load a local file into a `Buffer`."
const PAGE_READER = Ref{Function}(load)

"Optional testable hook `(folder, hidden) -> names_or_objects` for async `list_files!`."
const LIST_READER = Ref{Any}(nothing)

"Task-local override forcing synchronous page/block evaluation (e.g. HTML export and PDF printing)."
const FORCE_SYNC_PAGE = Base.ScopedValues.ScopedValue(false)

"Run `f()` with async page loading disabled, even when `PAGE_ASYNC[] === true`."
with_sync_page(f) = Base.ScopedValues.with(f, FORCE_SYNC_PAGE => true)

"True when page loading for editor `e` should run asynchronously."
page_async(e) = begin
  (FORCE_SYNC_PAGE[] || e.buf.caret[1] == 0) && return false
  mode = PAGE_ASYNC[]
  mode isa Bool && return mode && Threads.nthreads(:default) >= 1 && hosted(e) === nothing
  Threads.nthreads(:default) >= 1 && isfinite(RUN_WAIT[]) && hosted(e) === nothing && on_screen(e)
end

"Per-editor state for generation-based cancellation and pending async page work."
@def mutable struct PageLoadState
  gen::Int = 0
  pending_path::String = ""
  pending_task::Any = nothing
  pending_gen::Int = 0
  listed_folder::String = ""    # the folder whose entries are currently in the sidebar
  pending_list_folder::String = ""
  pending_list_task::Any = nothing
  pending_list_gen::Int = 0
  layout_incomplete::Bool = false
  first_frame_path::String = ""
  page_frames::Int = 0
  views_started_this_frame::Int = 0
  views_deferred::Bool = false
end

"Per-editor `PageLoadState`."
page_load_state(e) = state_of(e, PageLoadState)

"Advance and return the page load generation for editor `e`."
page_load_gen!(e) = (st = page_load_state(e); st.gen += 1)

"True when `(path, gen)` still matches the active, open buffer of editor `e`."
page_load_current(e, path, gen) =
  !get(e.nodes, :closed, false) && e.buf.path == path && page_load_state(e).gen == gen

"True while editor `e`'s current buffer path is waiting for an async file read."
page_pending(e) = begin
  st = get(e.states, PageLoadState, nothing)
  st isa PageLoadState && !isempty(st.pending_path) && st.pending_path == e.buf.path && st.pending_task !== nothing
end

"Optional predicates `(e) -> Bool` registered by higher modules for additional async loaders."
const PAGE_LOADING_HOOKS = Any[]

"True while editor `e` has any pending async page load, folder listing, progressive layout, or registered loader."
page_loading(e) = begin
  st = get(e.states, PageLoadState, nothing)
  if st isa PageLoadState
    (page_pending(e) || st.layout_incomplete || st.views_deferred || st.pending_list_task !== nothing) && return true
  end
  isempty(PAGE_LOADING_HOOKS) && return false
  for f in PAGE_LOADING_HOOKS
    Base.invokelatest(f, e) && return true
  end
  false
end

"Optional predicates `(e) -> Bool` registered by higher modules for page-level work shown by the titlebar spinner."
const TITLE_LOADING_HOOKS = Any[]

"True while the active page of `e` is still loading or running background work."
title_loading(e) = begin
  (page_loading(e) || calcs_run(e) || blocks_loading(e)) && return true
  isempty(TITLE_LOADING_HOOKS) && return false
  for f in TITLE_LOADING_HOOKS
    Base.invokelatest(f, e) && return true
  end
  false
end

"Delay (seconds) before showing the titlebar loading spinner, so instant loads never flash."
const TITLE_RING_DELAY = Ref(0.2)

"How long (seconds) the titlebar loading spinner stays visible after loading ends, to prevent blinking between phases."
const TITLE_RING_STAYS = Ref(0.4)

"Per-editor debounce and hysteresis state for the titlebar loading spinner."
@def mutable struct TitleLoadState
  path::String = ""
  since::Float64 = Inf
  shown::Bool = false
  last_busy::Float64 = -Inf
end

"Reset the titlebar loading spinner state for editor `e`."
reset_title_ring!(e) = begin
  st = get(e.states, TitleLoadState, nothing)
  st isa TitleLoadState || return nothing
  st.path = e.buf.path
  st.since = Inf
  st.shown = false
  st.last_busy = -Inf
  nothing
end

"True while the titlebar loading spinner is currently shown for `e` (read-only)."
title_ring_showing(e) = begin
  st = get(e.states, TitleLoadState, nothing)
  st isa TitleLoadState && st.shown && st.path == e.buf.path
end

"True while the titlebar loading spinner is visible, waiting for its show delay, or `title_loading(e)` is true."
title_ring_active(e) = begin
  st = get(e.states, TitleLoadState, nothing)
  (st isa TitleLoadState && st.path == e.buf.path && (st.shown || isfinite(st.since))) || title_loading(e)
end

"Update and return whether the titlebar loading spinner should show for `e`."
title_ring_shown!(e; now::Float64=time()) = begin
  st = state_of(e, TitleLoadState)
  path = e.buf.path
  if st.path != path
    st.path = path
    st.since = Inf
    st.shown = false
    st.last_busy = -Inf
  end
  busy = title_loading(e)
  if busy
    isfinite(st.since) || (st.since = now)
    if st.shown
      st.last_busy = now
      redraw_in!(e, 0.25)
      return true
    end
    elapsed = now - st.since
    if elapsed >= TITLE_RING_DELAY[]
      st.shown = true
      st.last_busy = now
      redraw_in!(e, 0.25)
      return true
    end
    redraw_in!(e, max(TITLE_RING_DELAY[] - elapsed, 0.01))
    return false
  end
  st.since = Inf
  if st.shown
    left = TITLE_RING_STAYS[] - (now - st.last_busy)
    if left > 0
      redraw_in!(e, max(left, 0.01))
      return true
    end
    st.shown = false
    st.last_busy = -Inf
  end
  false
end

"Wake the GUI event loop from a background page-loading thread."
wake_page!() = (f = STARTUP_WAKE[]; f == C_NULL || ccall(f, Cvoid, ()); nothing)

completed_calcs(e) = sum(calc_done_count, get(e.nodes, :calc_slots, ()); init=0)

"Pump `step_fn()` until async page loading and calculations for `e` settle, or `timeout` seconds elapse."
wait_page_load!(e, step_fn; timeout::Real=10.0) = begin
  deadline = time() + timeout
  while true
    before = completed_calcs(e)
    step_fn()
    busy = page_loading(e) || calcs_run(e)
    # A worker can finish after this frame has already chosen a placeholder.
    # Give the next frame its result, which may itself trigger a new job.
    !busy && completed_calcs(e) == before && return true
    time() >= deadline && return false
    busy && sleep(0.005)
  end
end

# --- shared loading UI ----------------------------------------------------------------------------

"How long a `LoadRing` takes to complete one full turn, in seconds."
const RING_TURN = 0.9

"Subtle spinning ring matching `blocks/sleep.jl`'s `LoadingRing` aesthetic."
@def mutable struct LoadRing <: SemanticUI
  size::px = 14px
end

describe(r::LoadRing) = Box(width(r.size), height(r.size))

draw(ctx, size, ui::ConcreteRect, ring_ui::LoadRing) = begin
  redraw_in!(ring_ui, 1 / 30)
  wide = 2.0
  r = Float32((min(num(ui.width), num(ui.height)) - wide) / 2)
  r > 0f0 || return
  x, y = Float32(num(ui.left) + num(ui.width) / 2), Float32(num(ui.top) + num(ui.height) / 2)
  ring = ink(RGBA(colours.dim, 0.3), wide)
  Skia.sk_canvas_draw_circle(ctx, x, y, r, ring)
  Skia.sk_paint_delete(ring)
  oval = Ref(Skia.sk_rect_t(x - r, y - r, x + r, y + r))
  arc = ink(colours.accent, wide)
  Skia.sk_canvas_draw_arc(ctx, oval, Float32(360 * mod(time(), RING_TURN) / RING_TURN), 90f0, false, arc)
  Skia.sk_paint_delete(arc)
end

"Subtle rounded card placeholder with a centered `LoadRing` and optional dim label."
@def mutable struct LoadingBox <: SemanticUI
  label::String = ""
  tall::px = 64px
  wide::Union{Nothing,px} = nothing
end

LoadingBox(label::AbstractString, tall::px=64px, wide::Union{Nothing,px}=nothing) =
  LoadingBox(label=String(label), tall=tall, wide=wide)

describe(b::LoadingBox) = begin
  w = b.wide === nothing ? width(grow=grow) : width(b.wide)
  inner = isempty(b.label) ? LoadRing() :
    Row(Alignment.Center, child_gap=8px, LoadRing(),
        Box(Text(b.label, size=13px, family=SANS, color=colours.dim, wrap=WrapMode.none)))
  Box(w, height(b.tall), Alignment.Center, padding(12px, 8px), radius(6px),
      border(1px, :solid, colours.line), background(colours.block), inner)
end

"Centered loading card shown while `e`'s active file is being read off the main thread."
page_pending_view(e) = begin
  label = isempty(e.buf.path) ? "Opening…" : "Opening $(basename(e.buf.path))…"
  Box(width(grow=grow), height(grow=grow), Alignment.Center,
      LoadingBox(label=label, tall=48px, wide=280px))
end
