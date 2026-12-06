# What Ladder's OpenSCAD viewer says to an agent, and the functions that it
# offers the agent's Julia REPL (`agent/for_agents.jl`, `agent/repl.jl`).
#
# This module holds only what an agent may call. The sandbox takes this module
# as the agent's own, so each function here runs as it is. Every access to
# `ScadView` runs on the main thread via `on_main`, compilation waits happen on
# the caller's thread, and every return value is a plain JSON/Julia value —
# never a `ScadView`, UI node, or mutable internal structure.

@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "./view" => Scads
@use "./view" ScadView
@use "./engine" => Engines
@use "./customizer" ScadParam
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/UI.jl" window_of redraw_in!

const LIMIT = 180

# --- Main-thread compilation settling & plain JSON serialization -------------

ensure_loaded!(v::ScadView) = (v.loaded || Scads.load!(v); v)

schedule_redraw!(v::ScadView) = (window_of(v) === nothing || redraw_in!(v, 0.001); nothing)

"Advance OpenSCAD compilation for `v` on the main thread; return whether it is still compiling."
waiting!(v::ScadView) = begin
  ensure_loaded!(v)
  Engines.pump!()
  res = Scads.tick!(v; debounce=0.0)
  schedule_redraw!(v)
  res.compiling
end

"Wait on the caller's thread until `v` is loaded and OpenSCAD finishes compiling."
settle(v::ScadView; limit::Real=LIMIT) = begin
  from = time()
  while on_main(() -> waiting!(v))
    time() - from > limit && error("OpenSCAD didn't finish compiling in $(limit) seconds.")
    sleep(0.02)
  end
  nothing
end

plain_value(x::AbstractDict) = JSON.Object(String(string(k)) => plain_value(v) for (k, v) in x)
plain_value(x::AbstractVector) = Any[plain_value(v) for v in x]
plain_value(x::Tuple) = Any[plain_value(v) for v in x]
plain_value(x::Symbol) = String(x)
plain_value(x) = x

param_obj(v::ScadView, p::ScadParam) = JSON.Object(
  "name" => p.name,
  "section" => p.section,
  "kind" => String(p.kind),
  "value_type" => String(p.value_type),
  "default" => plain_value(p.default),
  "value" => plain_value(Scads.param_value(v, p)),
  "modified" => Scads.param_modified(v, p),
  "min" => p.min,
  "max" => p.max,
  "step" => p.step,
  "options" => JSON.Object[JSON.Object("value" => plain_value(val), "label" => lbl) for (val, lbl) in p.options],
  "description" => p.description,
  "line" => p.line,
)

param_list(v::ScadView) = JSON.Object[param_obj(v, p) for p in v.params]

message_obj(m) = JSON.Object(
  "kind" => String(m.kind),
  "text" => m.text,
  "file" => m.file,
  "line" => m.line,
)

bounds_obj(v::ScadView) = begin
  s = v.stats
  JSON.Object(
    "size_mm" => Float64[s.size[1], s.size[2], s.size[3]],
    "min_mm" => Float64[s.low[1], s.low[2], s.low[3]],
    "max_mm" => Float64[s.high[1], s.high[2], s.high[3]],
    "triangles" => s.triangles,
    "volume_cm3" => s.volume_cm3,
    "manifold" => s.manifold,
    "boundary_edges" => s.boundary_edges,
    "nonmanifold_edges" => s.nonmanifold_edges,
    "is2d" => v.is2d,
    "backend" => v.result.backend,
    "duration_s" => v.result.duration,
    "problem" => v.result.problem,
  )
end

change_summary(v::ScadView) = JSON.Object(
  "overrides" => plain_value(Scads.effective_overrides(v)),
  "parameters" => param_list(v),
  "bounds" => bounds_obj(v),
  "problem" => v.result.problem,
  "errors" => JSON.Object[message_obj(m) for m in v.result.messages if m.kind == :error],
)

preset_names(v::ScadView) = begin
  names = String[]
  seen = Set{String}()
  for nm in v.presets.order
    (haskey(v.presets.sets, nm) && !(nm in seen)) || continue
    push!(seen, nm)
    push!(names, nm)
  end
  for nm in sort!(collect(String, keys(v.presets.sets)))
    nm in seen || push!(names, nm)
  end
  names
end

presets_obj(v::ScadView) = begin
  names = preset_names(v)
  sets = JSON.Object(nm => plain_value(v.presets.sets[nm]) for nm in names)
  JSON.Object("active" => v.active_preset, "names" => names, "sets" => sets)
end

expect_bool(val, name::AbstractString) =
  val isa Bool ? val : throw(ArgumentError("$name must be a Bool, got $(typeof(val))."))

parse_cut_axis(ax) = begin
  s = ax isa Symbol ? lowercase(String(ax)) :
      ax isa AbstractString ? lowercase(strip(String(ax))) :
      throw(ArgumentError("Section cut axis must be \"none\", \"x\", \"y\", or \"z\"."))
  sym = Symbol(s)
  sym in (:none, :x, :y, :z) || throw(ArgumentError("Unknown section cut axis \"$ax\". Use \"none\", \"x\", \"y\", or \"z\"."))
  sym
end

parse_cut(cut) = begin
  cut === missing && return nothing
  if cut === nothing || cut === false
    return (:none, nothing)
  elseif cut isa AbstractString || cut isa Symbol
    return (parse_cut_axis(cut), nothing)
  elseif (cut isa Tuple || cut isa AbstractVector) && length(cut) == 2
    ax = parse_cut_axis(cut[1])
    pos = cut[2]
    (pos isa Real && !(pos isa Bool) && isfinite(pos)) ||
      throw(ArgumentError("Section cut position must be a finite number in [0, 1], got $pos."))
    return (ax, Float64(pos))
  end
  throw(ArgumentError("Invalid cut specification: $cut. Use nothing, \"none\", or (axis, pos)."))
end

apply_cut!(v::ScadView, ::Nothing) = nothing
apply_cut!(v::ScadView, spec::Tuple{Symbol,Nothing}) = (Scads.set_cut!(v, spec[1]); nothing)
apply_cut!(v::ScadView, spec::Tuple{Symbol,Float64}) = (Scads.set_cut!(v, spec[1], spec[2]); nothing)

view_state(v::ScadView, side::AbstractString) = JSON.Object(
  "side" => String(side),
  "ortho" => v.ortho,
  "xray" => v.xray,
  "wireframe" => v.wireframe,
  "edges" => v.show_edges,
  "grid" => v.show_grid,
  "cut" => v.cut_axis == :none ? nothing : JSON.Object("axis" => String(v.cut_axis), "pos" => v.cut_pos),
  "turn" => v.eye.turn,
  "tilt" => v.eye.tilt,
)

parse_export_format(::Nothing) = nothing
parse_export_format(fmt::Symbol) = parse_export_format(String(fmt))
parse_export_format(fmt::AbstractString) = begin
  s = lowercase(strip(String(fmt)))
  startswith(s, ".") && (s = s[2:end])
  isempty(s) && return nothing
  sym = s == "3mf" ? :threemf : Symbol(s)
  haskey(Engines.FORMAT_FLAGS, sym) ||
    throw(ArgumentError("Unsupported OpenSCAD export format \"$fmt\"."))
  sym
end
parse_export_format(fmt) =
  throw(ArgumentError("Export format must be a String, Symbol, or nothing, got $(typeof(fmt))."))

# --- Agent tools -------------------------------------------------------------

"Customizer parameters of `v` as plain JSON objects."
parameters(v::ScadView) = on_main(() -> (ensure_loaded!(v); param_list(v)))

"Set a single Customizer parameter override on `v`, recompile, and return updated state and errors."
set!(v::ScadView, name::AbstractString, value) = begin
  on_main() do
    ensure_loaded!(v)
    v.readonly && error("This OpenSCAD view is read-only.")
    Scads.set_override!(v, String(name), value; debounce=0.0)
    schedule_redraw!(v)
  end
  settle(v)
  on_main(() -> change_summary(v))
end

"Set multiple Customizer parameter overrides on `v`, recompile, and return updated state and errors."
set!(v::ScadView, dict::AbstractDict) = begin
  on_main() do
    ensure_loaded!(v)
    v.readonly && error("This OpenSCAD view is read-only.")
    Scads.set_overrides!(v, dict; debounce=0.0)
    schedule_redraw!(v)
  end
  settle(v)
  on_main(() -> change_summary(v))
end

"Reset all Customizer overrides on `v` (or a single parameter when `name` is given), recompile, and return the updated status."
reset!(v::ScadView, name::Union{Nothing,AbstractString}=nothing) = begin
  on_main() do
    ensure_loaded!(v)
    v.readonly && error("This OpenSCAD view is read-only.")
    name === nothing ? Scads.reset_all!(v) : Scads.reset_param!(v, String(name))
    schedule_redraw!(v)
  end
  settle(v)
  Offer.status(v)
end

"Return active preset, ordered preset names, and parameter sets for `v`."
presets(v::ScadView) = on_main(() -> (ensure_loaded!(v); presets_obj(v)))

"Select Customizer preset `name` (or `\"\"` for design defaults), recompile, and return `bounds(v)`."
use_preset!(v::ScadView, name::AbstractString) = begin
  nm = String(name)
  on_main() do
    ensure_loaded!(v)
    isempty(nm) || haskey(v.presets.sets, nm) || error("Unknown OpenSCAD preset \"$nm\".")
    Scads.select_preset!(v, nm)
    schedule_redraw!(v)
  end
  bounds(v)
end

"Save active overrides to `<stem>.json` under `name` and return updated `presets(v)`."
save_preset!(v::ScadView, name::AbstractString) = on_main() do
  ensure_loaded!(v)
  v.readonly && error("This OpenSCAD view is read-only.")
  nm = String(strip(name))
  isempty(nm) && error("Preset name can't be empty.")
  Scads.save_preset!(v, nm)
  schedule_redraw!(v)
  presets_obj(v)
end

"Surgically write current parameter overrides into the `.scad` file as new defaults and recompile."
apply!(v::ScadView) = begin
  path = on_main() do
    ensure_loaded!(v)
    v.readonly && error("This OpenSCAD view is read-only.")
    Scads.apply_to_scad!(v)
    schedule_redraw!(v)
    v.path
  end
  settle(v)
  JSON.Object("path" => path, "saved" => true)
end

"Compile if needed and return bounding box, mesh/manifold stats, 2D flag, backend, duration, and error."
bounds(v::ScadView) = begin
  settle(v)
  on_main(() -> bounds_obj(v))
end

"Return OpenSCAD ECHO, WARNING, and ERROR diagnostics from the latest compile."
console(v::ScadView) = begin
  settle(v)
  on_main(() -> JSON.Object[message_obj(m) for m in v.result.messages])
end

"Switch camera side, optional inspection flags, and section cut on `v`, schedule redraw, and return view state."
see!(v::ScadView, side::AbstractString="iso";
     ortho=nothing, xray=nothing, wireframe=nothing, edges=nothing, grid=nothing, cut=missing) = begin
  s = lowercase(strip(String(side)))
  side_sym = Symbol(s)
  haskey(Scads.CAMERA_SIDES, side_sym) ||
    throw(ArgumentError("Unknown camera side \"$side\". Choose one of: iso, front, back, left, right, top, bottom."))
  ortho === nothing || expect_bool(ortho, "ortho")
  xray === nothing || expect_bool(xray, "xray")
  wireframe === nothing || expect_bool(wireframe, "wireframe")
  edges === nothing || expect_bool(edges, "edges")
  grid === nothing || expect_bool(grid, "grid")
  cut_spec = parse_cut(cut)
  settle(v)
  on_main() do
    Scads.set_camera!(v, side_sym; ortho=ortho)
    xray === nothing || (v.xray = xray)
    wireframe === nothing || (v.wireframe = wireframe)
    edges === nothing || (v.show_edges = edges)
    grid === nothing || (v.show_grid = grid)
    apply_cut!(v, cut_spec)
    schedule_redraw!(v)
    view_state(v, s)
  end
end

"Export `v` with active parameter overrides to `path` (STL, 3MF, OBJ, OFF, SVG, DXF, or PNG)."
export!(v::ScadView, path::AbstractString; format=nothing) = begin
  fmt = parse_export_format(format)
  snap = on_main() do
    ensure_loaded!(v)
    (src=Scads.compile_source_kwargs(v), overrides=Scads.effective_overrides(v))
  end
  res = Engines.export_model(
    String(path);
    path = snap.src.path,
    code = snap.src.code,
    overrides = snap.overrides,
    cwd = snap.src.cwd,
    format = fmt,
  )
  on_main() do
    v.status_note = res.ok ? "Exported $(basename(res.path))" : "Export failed: $(res.problem)"
    schedule_redraw!(v)
  end
  JSON.Object(
    "ok" => res.ok,
    "path" => res.path,
    "problem" => res.problem,
    "messages" => JSON.Object[message_obj(m) for m in res.messages],
  )
end

# --- Offer protocol ----------------------------------------------------------

count_words(n, one, many) = "$n $(n == 1 ? one : many)"

Offer.about(v::ScadView) = on_main() do
  where = isempty(v.path) ? "an inline OpenSCAD block" : "the OpenSCAD model $(v.path)"
  "The window shows $where in Ladder's OpenSCAD viewer. " *
  "Inspect Customizer parameters with `parameters(shown)` and test live overrides with `set!(shown, ...)` without modifying the `.scad` file. " *
  "Call `apply!(shown)` only when you want to surgically write active overrides into the `.scad` file as new defaults, or manage preset sets with `presets(shown)`, `use_preset!(shown, name)`, and `save_preset!(shown, name)`. " *
  "Inspect geometry with `bounds(shown)` and diagnostics with `console(shown)`, frame or cut the viewport with `see!(shown, side; ...)` before `look()`, and export meshes or drawings with `export!(shown, path)`."
end

Offer.tools(v::ScadView) = Tool[
  Tool(parameters, "parameters(shown)", "Customizer parameters with name, section, kind, value_type, default, active value, modified flag, range/options, description, and line."),
  Tool(set!, "set!(shown, name, value) or set!(shown, Dict(...))", "Set live Customizer parameter override(s), wait for OpenSCAD to recompile, and return updated parameters, bounds, and errors."),
  Tool(reset!, "reset!(shown) or reset!(shown, name)", "Reset one parameter or all Customizer overrides to defaults, recompile, and return the updated status."),
  Tool(presets, "presets(shown)", "Return the active preset name, ordered preset names, and parameter sets from the sidecar JSON file."),
  Tool(use_preset!, "use_preset!(shown, name)", "Select a named Customizer preset (or \"\" for design defaults), recompile, and return updated bounds."),
  Tool(save_preset!, "save_preset!(shown, name)", "Save active parameter overrides to `<stem>.json` under `name` and return updated presets."),
  Tool(apply!, "apply!(shown)", "Surgically write current overrides into the `.scad` file as new defaults and recompile."),
  Tool(bounds, "bounds(shown)", "Compile if needed and return size/min/max in mm, triangle count, volume in cm³, manifold/edge diagnostics, 2D flag, backend, duration, and error."),
  Tool(console, "console(shown)", "Return OpenSCAD ECHO, WARNING, and ERROR messages with file and line numbers."),
  Tool(see!, "see!(shown, side=\"iso\"; ortho=nothing, xray=nothing, wireframe=nothing, edges=nothing, grid=nothing, cut=missing)", "Switch camera side (iso/front/back/left/right/top/bottom), inspection flags, or section cut before look()."),
  Tool(export!, "export!(shown, path; format=nothing)", "Export the model with active overrides to STL, 3MF, OBJ, OFF, SVG, DXF, or PNG."),
]

Offer.status(v::ScadView) = on_main() do
  label = isempty(v.path) ? (v.in_page ? "inline OpenSCAD block" : "OpenSCAD model") : basename(v.path)
  !v.loaded && return "The window shows $label, which isn't loaded yet."
  parts = String["The window shows $label"]
  isempty(v.active_preset) || push!(parts, "preset \"$(v.active_preset)\"")
  n_params = length(v.params)
  n_mod = count(p -> Scads.param_modified(v, p), v.params)
  if n_params > 0
    mod_str = n_mod > 0 ? " ($n_mod modified)" : ""
    push!(parts, "$(count_words(n_params, "parameter", "parameters"))$mod_str")
  elseif !isempty(v.overrides)
    push!(parts, "$(count_words(length(v.overrides), "override", "overrides"))")
  end
  lines = String[join(parts, ", ") * "."]
  if v.result.compiling
    push!(lines, "Compiling with $(isempty(v.result.backend) ? "OpenSCAD" : v.result.backend)...")
  elseif !isempty(v.result.problem)
    push!(lines, "Compile error: $(v.result.problem)")
  elseif v.is2d
    push!(lines, "2D model (SVG).")
  elseif v.stats.triangles > 0
    s = v.stats.size
    dims = "$(round(s[1], digits=1))×$(round(s[2], digits=1))×$(round(s[3], digits=1)) mm"
    topo = v.stats.manifold ? "manifold" : "non-manifold ($(v.stats.boundary_edges) boundary, $(v.stats.nonmanifold_edges) non-manifold edges)"
    push!(lines, "$dims, $(count_words(v.stats.triangles, "triangle", "triangles")), $topo.")
  end
  n_err = count(m -> m.kind == :error, v.result.messages)
  n_warn = count(m -> m.kind == :warning, v.result.messages)
  if n_err > 0 || n_warn > 0
    diag = String[]
    n_err > 0 && push!(diag, count_words(n_err, "error", "errors"))
    n_warn > 0 && push!(diag, count_words(n_warn, "warning", "warnings"))
    push!(lines, "Console: " * join(diag, ", ") * ".")
  end
  join(lines, "\n")
end
