# Shared visual-extension kit for `.lad` extensions:
#
#   - `LRUCache` / `touch_lru!` — thread-safe bounded caches
#   - `CoalesceQueue` — async background job coalescing (newer edits supersede queued work)
#   - `JsonWorker` — strictly lazy JSON-lines stdio RPC worker with auto-restart and npm/bun installer
#   - `fit_transform` / `zoom_viewport!` / `pan_viewport!` / `fit_viewport!` — 2D pan/zoom camera math
#   - `SvgParseCache` / `parsed_svg_for!` — bounded cache of parsed vector SVGs via `UI.jl/Interface/Web/svg.jl`
#   - `PreviewQueue` — bounded async preview runner for `file_preview` breadcrumbs
#   - `choose_save_path` / `export_svg_png` — macOS save dialog and Skia PNG raster export
#
# Extensions loaded in Ladder access these through `Ladder.<name>` via `host.jl`.
# Standalone extension unit tests can also `@use` this file directly without loading all of Ladder.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/JSON.jl" json parse_json
@use "github.com/jkroso/MiniFB.jl" Keys
@use "github.com/jkroso/MiniFB.jl/skia" sk_color measure_text
@use "github.com/jkroso/UI.jl" px skia_font image_source forget_image!
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use "github.com/jkroso/UI.jl/Interface/Web/svg" => WebSvg
@use Skia
@use SHA: sha256
@use Colors: @colorant_str, RGBA

export FALLBACK_PALETTE, DEFAULT_SANS, DEFAULT_MONO,
       LRUCache, lru_cache, lru_get, lru_put!, lru_clear!, touch_lru!,
       CoalesceSlot, CoalesceQueue, deliver_callback, safe_deliver, enqueue_coalesced!,
       JsonWorker, worker_running, stop_worker!, call_worker,
       find_js_runtime, find_js_package_manager, install_js_deps_async!,
       fit_transform, zoom_viewport!, pan_viewport!, fit_viewport!,
       SvgParseCache, parsed_svg_for!, clear_svg_cache!,
       PreviewQueue, preview_request!, preview_clear!,
       choose_save_path, export_svg_png,
       save_host_page!, toggle_fullscreen!,
       sk_paint, draw_round_rect, draw_pill_badge

# --- fallback appearance constants -------------------------------------------------------

const FALLBACK_PALETTE = (
  bg = colorant"rgb(255,255,255)",
  ink = colorant"rgb(36,36,36)",
  dim = colorant"rgb(120,120,120)",
  faint = colorant"rgb(178,178,178)",
  marker = colorant"rgb(140,140,140)",
  line = colorant"rgb(224,224,224)",
  chip = colorant"rgb(243,243,243)",
  chip_line = colorant"rgb(226,226,226)",
  block = colorant"rgb(246,246,246)",
  head = colorant"rgb(244,244,244)",
  stripe = colorant"rgb(250,250,250)",
  accent = colorant"rgb(22,100,210)",
  select = RGBA(0.26, 0.52, 0.96, 0.28),
  panel = colorant"rgb(246,246,246)",
  hover = colorant"rgb(236,236,236)",
  active = colorant"rgb(226,226,226)",
  float = colorant"rgb(255,255,255)",
  shade = RGBA(0, 0, 0, 0.16),
  added = colorant"rgb(40,128,56)",
  removed = colorant"rgb(186,52,40)",
)

const DEFAULT_SANS = Sys.iswindows() ? "Segoe UI" : isfile("/System/Library/Fonts/SFNS.ttf") ? ".SF NS" : "Helvetica"
const DEFAULT_MONO = Sys.iswindows() ? "Consolas" : isfile("/System/Library/Fonts/SFNSMono.ttf") ? ".SF NS Mono" : "Menlo"

# --- bounded LRU cache -------------------------------------------------------------------

"Move `item` to the most-recent end of `list`, evicting the oldest entries past `max_size`."
touch_lru!(list::Vector{T}, item::T, max_size::Int, on_evict=nothing) where T = begin
  idx = findfirst(==(item), list)
  idx !== nothing && deleteat!(list, idx)
  push!(list, item)
  while length(list) > max_size
    old = popfirst!(list)
    on_evict === nothing || on_evict(old)
  end
  item
end

"Thread-safe bounded LRU cache."
mutable struct LRUCache{K,V}
  items::Dict{K,V}
  order::Vector{K}
  max_size::Int
  lock::ReentrantLock
end
LRUCache{K,V}(max_size::Int=128) where {K,V} = LRUCache{K,V}(Dict{K,V}(), K[], max(1, max_size), ReentrantLock())
lru_cache(max_size::Int=128) = LRUCache{String,Any}(max_size)

lru_get(c::LRUCache{K,V}, key::K) where {K,V} = lock(c.lock) do
  haskey(c.items, key) || return nothing
  touch_lru!(c.order, key, c.max_size)
  c.items[key]
end

lru_put!(c::LRUCache{K,V}, key::K, val::V) where {K,V} = lock(c.lock) do
  c.items[key] = val
  touch_lru!(c.order, key, c.max_size, old -> delete!(c.items, old))
  val
end

lru_clear!(c::LRUCache) = lock(c.lock) do
  empty!(c.items)
  empty!(c.order)
  nothing
end

# --- coalescing async job queue ----------------------------------------------------------

@def mutable struct CoalesceSlot
  payload::Any = nothing
  callback::Any = nothing
  runner::Any = nothing
  active::Bool = false
  dirty::Bool = false
end

"Per-key coalescing background runner: rapid edits replace queued work instead of building a backlog."
@def mutable struct CoalesceQueue
  jobs::Dict{Any,CoalesceSlot} = Dict{Any,CoalesceSlot}()
  lock::ReentrantLock = ReentrantLock()
  label::String = "extension"
end

deliver_callback(cb, val, err) = begin
  cb === nothing && return nothing
  if applicable(cb, val, err)
    cb(val, err)
  elseif applicable(cb, val)
    cb(val)
  end
  nothing
end

safe_deliver(cb, val, err; label::AbstractString="extension") = try
  deliver_callback(cb, val, err)
catch e
  @warn "$label async callback failed" exception=(e, catch_backtrace())
end

"""
Enqueue a background job under `key`. If a job for `key` is already running,
its queued `payload`, `on_done`, and `runner` are replaced so only the latest
input runs next, and superseded intermediate results are dropped.
"""
enqueue_coalesced!(q::CoalesceQueue, key, payload, on_done, runner, fallback_on_err; label::AbstractString=q.label) = begin
  launch = lock(q.lock) do
    slot = get!(q.jobs, key) do; CoalesceSlot() end
    slot.payload = payload
    slot.callback = on_done
    slot.runner = runner
    slot.dirty = true
    if slot.active
      false
    else
      slot.active = true
      true
    end
  end
  launch || return nothing
  Threads.@spawn begin
    released = false
    try
      while true
        arg, cb, run_fn = lock(q.lock) do
          slot = q.jobs[key]
          if !slot.dirty
            slot.active = false
            slot.callback = nothing
            slot.runner = nothing
            slot.payload = nothing
            delete!(q.jobs, key)
            released = true
            return (nothing, nothing, nothing)
          end
          slot.dirty = false
          (slot.payload, slot.callback, slot.runner)
        end
        run_fn === nothing && break
        val = nothing
        err = nothing
        try
          val = run_fn(arg)
        catch e
          err = e
          val = fallback_on_err(e)
        end
        superseded = lock(q.lock) do
          s = get(q.jobs, key, nothing)
          s !== nothing && s.dirty
        end
        superseded || safe_deliver(cb, val, err; label=label)
      end
    finally
      if !released
        lock(q.lock) do
          slot = get(q.jobs, key, nothing)
          if slot !== nothing
            slot.active = false
            if !slot.dirty
              slot.callback = nothing
              slot.runner = nothing
              slot.payload = nothing
              delete!(q.jobs, key)
            end
          end
        end
      end
    end
  end
  nothing
end

# --- lazy JSON-lines stdio worker --------------------------------------------------------

find_js_runtime() = begin
  candidates = (
    Sys.which("node"),
    "/opt/homebrew/bin/node",
    "/usr/local/bin/node",
    Sys.which("bun"),
    joinpath(homedir(), ".bun", "bin", "bun"),
  )
  for c in candidates
    c !== nothing && isfile(c) && return c
  end
  nothing
end

find_js_package_manager(; audit::Bool=false) = begin
  npm_args = audit ? ["install"] : ["install", "--no-audit", "--no-fund"]
  candidates = (
    (Sys.which("npm"), npm_args),
    ("/opt/homebrew/bin/npm", npm_args),
    ("/usr/local/bin/npm", npm_args),
    (Sys.which("bun"), ["install"]),
    (joinpath(homedir(), ".bun", "bin", "bun"), ["install"]),
  )
  for (bin, args) in candidates
    bin !== nothing && isfile(bin) && return (bin, args)
  end
  nothing
end

install_env_path(bin::AbstractString, runtime_finder::Function=find_js_runtime) = begin
  dirs = String[dirname(bin)]
  rt = runtime_finder()
  rt !== nothing && !(dirname(rt) in dirs) && push!(dirs, dirname(rt))
  existing = get(ENV, "PATH", "")
  isempty(existing) ? join(dirs, ":") : join(dirs, ":") * ":" * existing
end

"Install Node/Bun dependencies in `worker_dir` off the UI thread, guarded by `flag`."
install_js_deps_async!(worker_dir::AbstractString, check_deps::Function, on_done;
                       flag::Threads.Atomic{Bool}=Threads.Atomic{Bool}(false),
                       audit::Bool=false, label::AbstractString="extension") = begin
  if Threads.atomic_cas!(flag, false, true) != false
    Threads.@spawn safe_deliver(on_done, false, "Dependency installation is already in progress"; label=label)
    return nothing
  end
  wdir = String(worker_dir)
  Threads.@spawn begin
    ok = false
    msg = ""
    try
      pm = find_js_package_manager(; audit=audit)
      if pm === nothing
        msg = "No npm or bun found in PATH or standard locations"
      else
        bin, args = pm
        io = IOBuffer()
        try
          cmd = addenv(Cmd(`$bin $args`; dir=wdir), "PATH" => install_env_path(bin))
          proc = run(pipeline(ignorestatus(cmd), stdout=io, stderr=io))
          ok = success(proc) && Bool(check_deps())
        catch e
          println(io, sprint(showerror, e))
          ok = false
        end
        msg = String(take!(io))
      end
    finally
      flag[] = false
    end
    safe_deliver(on_done, ok, msg; label=label)
  end
  nothing
end

"""
Strictly lazy persistent JSON-lines stdio worker process with automatic restart.
Spawns nothing on construction; starts on the first `call_worker`.
"""
@def mutable struct JsonWorker
  name::String = "Extension"
  script_path::String = ""
  worker_dir::String = ""
  runtime_finder::Function = find_js_runtime
  check_deps::Any = nothing
  max_restarts::Int = 2
  proc::Any = nothing
  next_id::Int = 0
  lock::ReentrantLock = ReentrantLock()
end

close_worker_proc!(proc) = begin
  proc === nothing && return nothing
  try close(proc.in) catch end
  try process_running(proc) && kill(proc) catch end
  try close(proc) catch end
  nothing
end

worker_running(w::JsonWorker) = begin
  proc = w.proc
  proc !== nothing && try process_running(proc) catch; false end
end

stop_worker!(w::JsonWorker) = lock(w.lock) do
  close_worker_proc!(w.proc)
  w.proc = nothing
  nothing
end

ensure_worker!(w::JsonWorker) = begin
  worker_running(w) && return w.proc
  close_worker_proc!(w.proc)
  w.proc = nothing
  rt = w.runtime_finder()
  rt === nothing && error("No Node.js or Bun runtime found in PATH or standard locations")
  wdir = isempty(w.worker_dir) ? dirname(w.script_path) : w.worker_dir
  w.check_deps === nothing || Bool(w.check_deps()) || error("$(w.name) worker dependencies are not installed in $wdir")
  isfile(w.script_path) || error("$(w.name) worker script not found at $(w.script_path)")
  proc = open(pipeline(`$rt $(w.script_path)`, stderr=devnull), "r+")
  w.proc = proc
  proc
end

"Send `{id, op, payload...}` as one JSON line to `w` and return its `data` field, auto-restarting on unexpected exit."
call_worker(w::JsonWorker, op::AbstractString, payload::AbstractDict=Dict{String,Any}()) = lock(w.lock) do
  attempts = 0
  while true
    proc = ensure_worker!(w)
    w.next_id += 1
    req_id = w.next_id
    req = Dict{String,Any}("id" => req_id, "op" => String(op))
    for (k, v) in payload
      req[String(k)] = v
    end
    got_response = false
    resp_ok = false
    resp_data = nothing
    resp_err = ""
    try
      write(proc, json(req), '\n')
      flush(proc)
      while !eof(proc)
        raw = readline(proc)
        isempty(raw) && continue
        resp = parse_json(raw)
        resp isa AbstractDict || continue
        rid = get(resp, "id", nothing)
        rid isa Real && round(Int, Float64(rid)) == req_id || continue
        got_response = true
        resp_ok = get(resp, "ok", false) == true
        resp_data = get(resp, "data", nothing)
        resp_err = string(get(resp, "error", "$(w.name) worker error"))
        break
      end
    catch
      got_response = false
    end
    if got_response
      return resp_ok ? resp_data : error(resp_err)
    end
    close_worker_proc!(w.proc)
    w.proc = nothing
    attempts += 1
    attempts > w.max_restarts && error("$(w.name) worker died unexpectedly during '$op' after $(w.max_restarts) restarts")
  end
end

# --- 2D SVG viewport & vector parse cache ------------------------------------------------

"""
Compute `(scale, ox, oy, vx, vy, vw, vh)` mapping SVG viewBox `vb = (vx, vy, vw, vh)`
into screen rectangle `(bx, by, bw, bh)` respecting overlay `insets = (top, right, bottom, left)`.
"""
fit_transform(vb::NTuple{4,Float64}, bx::Float64, by::Float64, bw::Float64, bh::Float64;
              insets::NTuple{4,Float64}=(0.0, 0.0, 0.0, 0.0),
              padding::Float64=16.0,
              fit::Bool=true,
              zoom::Float64=1.0,
              pan_x::Float64=0.0,
              pan_y::Float64=0.0) = begin
  vx, vy, vw, vh = vb
  vw <= 0.0 && (vw = 800.0)
  vh <= 0.0 && (vh = 600.0)
  top_in, right_in, bot_in, left_in = insets
  avail_x = bx + left_in + padding
  avail_y = by + top_in + padding
  avail_w = max(40.0, bw - left_in - right_in - 2.0 * padding)
  avail_h = max(40.0, bh - top_in - bot_in - 2.0 * padding)
  base_scale = min(avail_w / vw, avail_h / vh)
  cx = avail_x + avail_w / 2.0
  cy = avail_y + avail_h / 2.0
  if fit
    scale = base_scale
    ox = cx - (vw * scale) / 2.0
    oy = cy - (vh * scale) / 2.0
    return (scale, ox, oy, vx, vy, vw, vh)
  end
  scale = base_scale * zoom
  ox = cx - (vw * scale) / 2.0 + pan_x
  oy = cy - (vh * scale) / 2.0 + pan_y
  (scale, ox, oy, vx, vy, vw, vh)
end

"Reset a canvas viewport (`fit`, `zoom`, `pan_x`, `pan_y`) back to fit-in-frame."
fit_viewport!(v) = begin
  v.fit = true
  v.zoom = 1.0
  v.pan_x = 0.0
  v.pan_y = 0.0
  v
end

"Pan a canvas viewport by `(dx, dy)` screen pixels."
pan_viewport!(v, dx::Real, dy::Real) = begin
  v.fit = false
  v.pan_x += Float64(dx)
  v.pan_y += Float64(dy)
  v
end

"Zoom a canvas viewport around screen point `(sx, sy)` while keeping that SVG point fixed under the cursor."
zoom_viewport!(v, factor::Real, sx::Float64, sy::Float64, vb::NTuple{4,Float64};
               padding::Float64=16.0, min_zoom::Float64=0.2, max_zoom::Float64=16.0) = begin
  bx, by, bw, bh = v.last_box
  (bw > 0.0 && bh > 0.0) || return v
  old_tr = fit_transform(vb, bx, by, bw, bh; insets=v.insets, padding=padding, fit=v.fit, zoom=v.zoom, pan_x=v.pan_x, pan_y=v.pan_y)
  old_scale, old_ox, old_oy, vx, vy, _, _ = old_tr
  svg_x = vx + (sx - old_ox) / max(old_scale, 1e-9)
  svg_y = vy + (sy - old_oy) / max(old_scale, 1e-9)
  cur_zoom = v.fit ? 1.0 : v.zoom
  new_zoom = clamp(cur_zoom * Float64(factor), min_zoom, max_zoom)
  v.fit = false
  v.zoom = new_zoom
  base_tr = fit_transform(vb, bx, by, bw, bh; insets=v.insets, padding=padding, fit=false, zoom=new_zoom, pan_x=0.0, pan_y=0.0)
  new_scale, base_ox, base_oy, _, _, _, _ = base_tr
  v.pan_x = sx - (base_ox + (svg_x - vx) * new_scale)
  v.pan_y = sy - (base_oy + (svg_y - vy) * new_scale)
  v
end

"Bounded LRU cache of parsed vector SVGs (`UI.jl/Interface/Web/svg.jl`)."
@def mutable struct SvgParseCache
  items::Dict{String,Any} = Dict{String,Any}()
  order::Vector{String} = String[]
  max_size::Int = 12
end

"Return a cached parsed vector SVG for `(key, svg)`, parsing via `parser` (`WebSvg.parse_svg` by default)."
parsed_svg_for!(c::SvgParseCache, key::AbstractString, svg::AbstractString; parser=WebSvg.parse_svg) = begin
  isempty(svg) && return nothing
  k = isempty(key) ? bytes2hex(sha256(svg)) : String(key)
  if haskey(c.items, k)
    touch_lru!(c.order, k, c.max_size, old -> delete!(c.items, old))
    return c.items[k]
  end
  parsed = try parser(String(svg)) catch; nothing end
  parsed === nothing && return nothing
  c.items[k] = parsed
  touch_lru!(c.order, k, c.max_size, old -> delete!(c.items, old))
  parsed
end

clear_svg_cache!(c::SvgParseCache) = (empty!(c.items); empty!(c.order); c)

# --- bounded async breadcrumb preview queue ----------------------------------------------

"Bounded async job map for breadcrumb `file_preview` cards."
@def mutable struct PreviewQueue
  jobs::Dict{Any,Any} = Dict{Any,Any}()
  order::Vector{Any} = Any[]
  max_jobs::Int = 64
  lock::ReentrantLock = ReentrantLock()
end

"""
Look up or asynchronously start a preview job under `key`.
Returns `(:ready, val)`, `(:loading, nothing)`, or `(:error, msg)`.
When `compute()` completes, `on_ready(val, err)` is called if provided.
"""
preview_request!(q::PreviewQueue, key, compute::Function; on_ready=nothing) = begin
  state = lock(q.lock) do
    get(q.jobs, key, nothing)
  end
  if state !== nothing
    return state
  end
  launch = lock(q.lock) do
    if haskey(q.jobs, key)
      return false
    end
    q.jobs[key] = (:loading, nothing)
    push!(q.order, key)
    while length(q.order) > q.max_jobs
      old = popfirst!(q.order)
      delete!(q.jobs, old)
    end
    true
  end
  if launch
    Threads.@spawn begin
      res = try
        (:ready, compute())
      catch e
        (:error, sprint(showerror, e))
      end
      lock(q.lock) do
        haskey(q.jobs, key) && (q.jobs[key] = res)
      end
      if on_ready !== nothing
        try on_ready(res[1] === :ready ? res[2] : nothing, res[1] === :error ? res[2] : nothing) catch end
      end
    end
  end
  (:loading, nothing)
end

preview_clear!(q::PreviewQueue) = lock(q.lock) do
  empty!(q.jobs)
  empty!(q.order)
  nothing
end

# --- macOS save panel, Skia PNG export, and host helpers ---------------------------------

"Open a macOS `NSSavePanel` with `default_name`; returns `nothing` in headless runs or on cancel."
choose_save_path(w, default_name::AbstractString; dir::AbstractString="") = begin
  (Sys.isapple() && w !== nothing && hasproperty(w, :glfw) && !isempty(w.glfw)) || return nothing
  path = try
    with_pool() do
      panel = msg(cls("NSSavePanel"), "savePanel")
      isempty(default_name) || msg(panel, "setNameFieldStringValue:", nsstring(String(default_name)))
      if !isempty(dir) && isdir(dir)
        msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(abspath(String(dir)))))
      end
      ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
      jstring(msg(msg(panel, "URL"), "path"))
    end
  catch
    nothing
  end
  if hasproperty(w, :keys) && (Keys.mouse_left in w.keys)
    w.keys ⊻= Keys.mouse_left
  end
  path
end

"""
Encode an SVG file at `svg_path` to PNG bytes at `out_path` via Skia using `rasterize(svg_path, side)`.
Calls `forget(key)` (or `forget_image!(key)`) in a `finally` block so the temporary texture isn't leaked.
"""
export_svg_png(svg_path::AbstractString, out_path::AbstractString;
               side::Integer=2400, rasterize::Function, forget=nothing) = begin
  key = rasterize(String(svg_path), Int(side))
  key === nothing && error("PNG export requires macOS SVG rasterization")
  try
    src = image_source(key)
    (src === nothing || src.raw == C_NULL) && error("Could not rasterize SVG for PNG export")
    data = Skia.sk_encode_png(C_NULL, src.raw, Int32(6))
    data == C_NULL && error("Skia failed to encode PNG")
    try
      len = Skia.sk_data_get_size(data)
      ptr = Ptr{UInt8}(Skia.sk_data_get_data(data))
      bytes = copy(unsafe_wrap(Array, ptr, Int(len)))
      mkpath(dirname(abspath(out_path)))
      write(out_path, bytes)
    finally
      Skia.sk_data_unref(data)
    end
  finally
    if forget !== nothing
      try forget(String(key)) catch end
    else
      try forget_image!(String(key)) catch end
    end
  end
  out_path
end

"Save the Ladder page hosting `node`, returning `true` when hosted and saved."
save_host_page!(L::Module, node) = begin
  host = try L.editor(node) catch; nothing end
  host === nothing && return false
  isdefined(L, :save_page!) || return false
  L.save_page!(host)
  true
end

"Toggle fullscreen for an extension block view `v`, delegating to `L.full!` when hosted."
toggle_fullscreen!(L::Module, v, on::Bool) = begin
  host = try L.editor(v) catch; nothing end
  host === nothing ? (v.full = on; nothing) : L.full!(v, on)
end

# --- Skia canvas drawing helpers ---------------------------------------------------------

"Create a Skia paint with antialiasing: fill when `wide <= 0`, rounded stroke when `wide > 0`."
sk_paint(colour, wide::Real=0.0) = begin
  p = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(p, true)
  Skia.sk_paint_set_color(p, sk_color(colour))
  Skia.sk_paint_set_style(p, wide > 0 ? Skia.SK_PAINT_STYLE_STROKE : Skia.SK_PAINT_STYLE_FILL)
  if wide > 0
    Skia.sk_paint_set_stroke_width(p, Float32(wide))
    Skia.sk_paint_set_stroke_join(p, Skia.SK_STROKE_JOIN_ROUND)
    Skia.sk_paint_set_stroke_cap(p, Skia.SK_STROKE_CAP_ROUND)
  end
  p
end

"Draw a rounded rectangle onto Skia canvas `ctx` with optional fill, stroke, and dashed stroke."
draw_round_rect(ctx, x, y, w, h, r; fill=nothing, stroke=nothing, wide=1.0, dashed=false) = begin
  path = Skia.sk_path_new()
  rect = Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  Skia.sk_path_add_rounded_rect(path, rect, Float32(r), Float32(r), Skia.SK_PATH_DIRECTION_CW)
  if fill !== nothing
    p = sk_paint(fill)
    Skia.sk_canvas_draw_path(ctx, path, p)
    Skia.sk_paint_delete(p)
  end
  if stroke !== nothing
    p = sk_paint(stroke, wide)
    if dashed
      dashes = Float32[6, 4]
      eff = Skia.sk_path_effect_create_dash(dashes, Cint(2), 0f0)
      Skia.sk_paint_set_path_effect(p, eff)
      Skia.sk_path_effect_unref(eff)
    end
    Skia.sk_canvas_draw_path(ctx, path, p)
    Skia.sk_paint_delete(p)
  end
  Skia.sk_path_delete(path)
end

"Draw a floating pill badge near `(ax, ay)`, clamped inside `bounds = (bx, by, bw, bh)`."
draw_pill_badge(ctx, text::AbstractString, ax::Real, ay::Real, bounds::NTuple{4,Float64};
                bg=RGBA(0.11, 0.12, 0.14, 0.90), fg=colorant"white",
                font_family::AbstractString=DEFAULT_SANS, font_size::Real=11.0, radius::Real=6.0) = begin
  isempty(text) && return nothing
  sf = skia_font(String(font_family), px(font_size), "Semibold")
  tw = Float64(measure_text(sf, String(text))[1])
  pw = tw + 14.0
  ph = 21.0
  bx = clamp(Float64(ax) + 12.0, bounds[1] + 8.0, max(bounds[1] + 8.0, bounds[1] + bounds[3] - pw - 8.0))
  by = clamp(Float64(ay) - ph - 8.0, bounds[2] + 8.0, max(bounds[2] + 8.0, bounds[2] + bounds[4] - ph - 8.0))
  draw_round_rect(ctx, bx, by, pw, ph, radius; fill=bg)
  paint = sk_paint(fg)
  s = String(text)
  blob = GC.@preserve s Skia.sk_textblob_make_from_text(pointer(s), Csize_t(ncodeunits(s)), sf.raw, Skia.SK_TEXT_ENCODING_UTF8)
  if blob != C_NULL
    Skia.sk_canvas_draw_text_blob(ctx, blob, Float32(bx + 7.0), Float32(by + 14.5), paint)
    Skia.sk_textblob_unref(blob)
  end
  Skia.sk_paint_delete(paint)
  nothing
end
