# Coalesced background runner for calculations of a page that are no step of its run, like its checks: see code/page_run.jl.
# Keeps the last completed value visible while a newer calculation runs on a worker thread,
# and wakes the window as soon as the worker finishes.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" window_of redraw_in!
@use "../shared" STARTUP_WAKE working!
@use "../editor_type" hosted top_editor
@use "../folder_page" on_screen
@use "../buffer" RUN_WAIT
@use "../host" page_busy settle_page!

export CALC_ASYNC, CALC_GEN, CalcSlot, calc_slot!, async_calc, async_code, calc_run!, calc_reset!, calc_done_count, calc_busy, calcs_run, wait_calcs!, safe_same

"Monotonic counter incremented whenever an async calculation slot finishes a job."
const CALC_GEN = Threads.Atomic{Int}(0)

"""
Whether page calculations run asynchronously on a worker thread.
- `nothing` (default): async in live GUI windows when `RUN_WAIT[]` is finite, synchronous in headless tests, printing, and transclusion.
- `true`: always run asynchronously (for async tests).
- `false`: always run synchronously.
"""
const CALC_ASYNC = Ref{Union{Nothing,Bool}}(nothing)

"Compare two calculation keys without throwing on mixed Units.jl dimensions."
safe_same(a, b) = a === b || try isequal(a, b) catch; false end

"Wake the GUI event loop from a background calculation thread."
wake_ui!() = (f = STARTUP_WAKE[]; f == C_NULL || ccall(f, Cvoid, ()); nothing)

"True when calculations for editor `e` should run asynchronously on a worker thread."
async_calc(e) = async_code(e) && (CALC_ASYNC[] isa Bool || hosted(e) === nothing)

"True when code that can take long, as a `result` block's can, runs on a worker thread for the page of `e`. A page that another page shows runs it so too."
async_code(e) = begin
  mode = CALC_ASYNC[]
  mode isa Bool && return mode && Threads.nthreads(:default) >= 1
  Threads.nthreads(:default) >= 1 && isfinite(RUN_WAIT[]) && on_screen(top_editor(e))
end

"Per-calculation coalescing slot: rapid edits replace queued work and drop intermediate results."
@def mutable struct CalcSlot
  lock::ReentrantLock = ReentrantLock()
  done_key::Any = nothing
  done_val::Any = nothing
  has_done::Bool = false
  done_count::Int = 0
  want_key::Any = nothing
  want_fn::Any = nothing
  running::Bool = false
  dirty::Bool = false
  task::Any = nothing
end

"Get or create the `CalcSlot` under `key` in `e.nodes` (and register it in `:calc_slots` for `wait_calcs!`)."
calc_slot!(e, key) = get!(e.nodes, key) do
  slot = CalcSlot()
  slots = get!(() -> CalcSlot[], e.nodes, :calc_slots)::Vector{CalcSlot}
  push!(slots, slot)
  slot
end

"Number of completed runs on `slot` (0 if none yet)."
calc_done_count(slot::CalcSlot) = lock(slot.lock) do; slot.done_count end

"Invalidate any cached completed result on `slot` so the next `calc_run!` recomputes."
calc_reset!(slot::CalcSlot) = lock(slot.lock) do
  slot.has_done = false
  slot.done_key = nothing
  slot
end

"True while `slot` has a background calculation running or queued."
calc_busy(slot::CalcSlot) = lock(slot.lock) do; slot.running || slot.dirty end

"True while a calculation of the page of `e` runs on a worker thread, or waits to run, or the page's run still has steps to run: see code/page_run.jl"
calcs_run(e) = page_busy(e) || (slots = get(e.nodes, :calc_slots, nothing); slots !== nothing && any(calc_busy, slots))

"""
Run `run_fn()` for `key` on `slot`.
Returns `(value, fresh::Bool)`:
- If `key` already matches the latest completed result, returns `(done_val, true)` immediately.
- If `sync` is true, computes synchronously and returns `(value, true)`.
- Otherwise schedules a coalesced background job on `Threads.@spawn`, asks the window to
  redraw soon, and returns `(previous_or_fallback, false)` without blocking the UI thread.

When the job is done, the page measures its blocks again. `same(was, now)` says
that the new value shows as the last one did, so that the page doesn't need to:
a block that reads a folder again now and then mostly finds what it found
before. Give it only where the block looks the same while the job runs.
"""
calc_run!(slot::CalcSlot, key, run_fn, e; fallback, sync::Bool=false, same=nothing) = begin
  hit, val, prev, launch = lock(slot.lock) do
    if slot.has_done && safe_same(slot.done_key, key)
      return (true, slot.done_val, nothing, false)
    end
    if sync
      return (false, nothing, nothing, false)
    end
    already = slot.running && safe_same(slot.want_key, key)
    if !already
      slot.want_key = key
      slot.want_fn = run_fn
      slot.dirty = true
    end
    start = !slot.running
    start && (slot.running = true)
    (false, nothing, slot.has_done ? Some(slot.done_val) : nothing, start)
  end
  hit && return (val, true)
  if sync
    out = run_fn()
    lock(slot.lock) do
      slot.done_key = key
      slot.done_val = out
      slot.has_done = true
      slot.done_count += 1
    end
    return (out, true)
  end
  if launch
    t = working!(Threads.@spawn begin
      try
        while true
          k, fn = lock(slot.lock) do
            if !slot.dirty
              slot.running = false
              slot.want_fn = nothing
              return (nothing, nothing)
            end
            slot.dirty = false
            (slot.want_key, slot.want_fn)
          end
          fn === nothing && break
          res = try
            Some(fn())
          catch err
            @warn "Async calculation failed" exception=(err, catch_backtrace())
            nothing
          end
          if res !== nothing
            was = lock(slot.lock) do
              had = slot.done_val
              slot.done_key = k
              slot.done_val = something(res)
              slot.has_done = true
              slot.done_count += 1
              had
            end
            alike = same !== nothing && was !== nothing && try same(was, something(res)) === true catch; false end
            alike || Threads.atomic_add!(CALC_GEN, 1)
            wake_ui!()
          end
        end
      finally
        lock(slot.lock) do
          slot.running = false
          slot.want_fn = nothing
        end
      end
    end)
    lock(slot.lock) do
      slot.task = t
    end
  end
  redraw_in!(e, 0.02)
  (prev === nothing ? fallback() : something(prev), false)
end

"Wait until all background calculations registered on editor `e` have finished (for tests)."
wait_calcs!(e; timeout::Real=10.0) = begin
  # The page's run goes first: what the old background jobs work out can use what it gives
  started = time()
  settle_page!(e; timeout) || return false
  timeout -= time() - started
  slots = get(e.nodes, :calc_slots, nothing)
  slots === nothing && return true
  deadline = time() + timeout
  while time() < deadline
    any(calc_busy, slots) || return true
    sleep(0.005)
  end
  !any(calc_busy, slots)
end
