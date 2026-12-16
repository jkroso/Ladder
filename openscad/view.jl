# Interactive OpenSCAD viewer & Customizer widget: 3D/2D viewport, camera &
# section-cut controls, Customizer parameter sidebar, presets, surgical .scad
# saving, console diagnostics, and model export.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove Typed onkey onmouse ontype onscroll flt
@use "github.com/jkroso/MiniFB.jl/skia" gpus
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode Image Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe window_of focus theme handled draw hittest rect popup! close_popup! show_tooltip! hide_tooltip! ishovered cursor redraw_in! MouseScroll Pinch drag_window! onpinch TextInput click_starts! click_ends!
@use Colors: Colorant, RGBA, RGB, @colorant_str, red, green, blue
@use Skia
@use "../cad/scene" => Scenes
@use "../cad/gl" => GLs
@use "../cad/ink" => Ink
@use "../cad/ink" Glyph Spinner
@use "../web/svg" => WebSvg
@use "../look" key_tip
@use "../menu" right_click!
@use "./customizer" ScadParam ScadPresets parse_customizer scad_literal coerce_param apply_params presets_path load_presets save_presets! preset_values active_values param_sections
@use "./mesh" ScadMesh ScadStats DEFAULT_SCAD_COLOR read_mesh mesh_stats solid_data edge_lines wireframe_lines build_plate_grid
@use "./engine" => Engines
@use "./engine" ScadMessage CompileResult

export ScadView, ScadCanvas, RIBBON_ROW, load!, close!, tick!, edited,
       set_override!, set_overrides!, reset_param!, reset_all!, undo!, redo!,
       save!, apply_to_scad!, select_preset!, save_preset!, delete_preset!,
       set_camera!, fit_camera!, set_cut!, refresh_if_changed!,
       effective_overrides, export_scad!, scad_snapshot,
       file_part, corner_room, button_line, levels_button, edge_rounds,
       jump_to_line!, choose_export_path

const GROW = GrowType.Grow
const CLEAR = RGBA(0.0, 0.0, 0.0, 0.0)
const RIBBON_ROW = 38px
const SIDEBAR_W = 270px
const DEFAULT_FOV = 32.0
const MENU_KEY = :scad_menu
const MAX_UNDO = 200

const CAMERA_SIDES = Dict{Symbol,NTuple{2,Float64}}(
  :iso => (-35.0, 28.0),
  :front => (-90.0, 0.0),
  :back => (90.0, 0.0),
  :left => (180.0, 0.0),
  :right => (0.0, 0.0),
  :top => (-90.0, 90.0),
  :bottom => (-90.0, -90.0),
)

const EXPORT_ITEMS = Pair{String,String}[
  "stl" => "STL (.stl)",
  "3mf" => "3MF (.3mf)",
  "obj" => "OBJ (.obj)",
  "off" => "OFF (.off)",
  "png" => "PNG Image (.png)",
  "svg" => "SVG 2D (.svg)",
  "dxf" => "DXF 2D (.dxf)",
]

num(x) = Float64(hasproperty(x, :value) ? x.value : x)
default_eye() = Scenes.Eye((0.0, 0.0, 0.0), -35.0, 28.0, 200.0, DEFAULT_FOV)
dark(t) = Ink.bright(t.surface) < 0.5
words(s, sz=12px; color=theme().text, weight="") =
  Text(String(s), size=sz, subfamily=weight, color=color, wrap=WrapMode.none)
rgba(c::Colorant, a=1.0) = (Float32(red(c)), Float32(green(c)), Float32(blue(c)), Float32(a))

# --- Main view & canvas structs ----------------------------------------------

@def mutable struct ScadView <: SemanticUI
  # Source & mode
  path::String = ""
  code::String = ""
  cwd::String = ""
  in_page::Bool = false
  readonly::Bool = false
  fill::Bool = true
  height::px = 360px
  stamp::Float64 = 0.0
  dep_stamps::Dict{String,Tuple{Float64,Int64}} = Dict{String,Tuple{Float64,Int64}}()
  last_check::Float64 = 0.0
  slot::String = ""
  loaded::Bool = false

  # Customizer & presets
  params::Vector{ScadParam} = ScadParam[]
  presets::ScadPresets = ScadPresets()
  active_preset::String = ""
  overrides::Dict{String,Any} = Dict{String,Any}()
  page_given::Dict{String,Any} = Dict{String,Any}()
  undo::Vector{Tuple{String,Dict{String,Any}}} = Tuple{String,Dict{String,Any}}[]
  redo::Vector{Tuple{String,Dict{String,Any}}} = Tuple{String,Dict{String,Any}}[]
  saved_overrides::Dict{String,Any} = Dict{String,Any}()
  saved_preset::String = ""
  sidebar_open::Union{Nothing,Bool} = nothing
  sidebar_tab::Symbol = :params
  collapsed_sections::Set{String} = Set{String}()

  # Compiled geometry & diagnostics
  result::CompileResult = CompileResult()
  meshes::Vector{ScadMesh} = ScadMesh[]
  stats::ScadStats = ScadStats()
  loaded_output::String = ""
  svg_doc::Any = nothing
  is2d::Bool = false
  mesh_version::Int = 0

  # 3D/2D camera & inspection state
  eye::Scenes.Eye = default_eye()
  fitted::Bool = false
  ortho::Bool = false
  show_edges::Bool = true
  wireframe::Bool = false
  xray::Bool = false
  show_grid::Bool = true
  cut_axis::Symbol = :none
  cut_pos::Float64 = 0.5
  pan2d::NTuple{2,Float64} = (0.0, 0.0)
  zoom2d::Float64 = 1.0
  stage::Any = nothing
  drag::Any = nothing
  parts::Dict{Any,Any} = Dict{Any,Any}()
  status_note::String = ""
end

"Interactive 3D/2D canvas surface inside a `ScadView`."
@def mutable struct ScadCanvas <: SemanticUI
  of::Any = nothing
end

describe(::ScadCanvas) = Box(width(grow=GROW), height(grow=GROW))

"Cached Skia image of the last rendered 3D frame."
mutable struct ScadShot
  image::Ptr{Skia.sk_image_t}
  of::Any
  ScadShot() = finalizer(s -> (s.image == C_NULL || Skia.sk_image_unref(s.image); s.image = C_NULL), new(C_NULL, nothing))
end

"Active viewport drag interaction."
mutable struct ScadDrag
  kind::Symbol             # :orbit, :pan, :pan2d
  at::NTuple{2,Float64}
  pivot::Scenes.Vec3
end

# --- Extension hooks (overridden by host integration) ------------------------

file_part(v, room, ground) = begin
  t = theme(v)
  name = isempty(v.path) ? "OpenSCAD" : basename(v.path)
  words(edited(v) ? name * " — edited" : name, 12.5px, color=t.dim, weight="Medium")
end
corner_room(v) = 0px
button_line(v) = nothing
levels_button(v) = nothing
edge_rounds(v) = (0px, 0px, 0px, 0px)
jump_to_line!(v, file::AbstractString, line::Int) = nothing
choose_export_path(v, ext::AbstractString, name::AbstractString) = nothing

# --- Value & parameter helpers -----------------------------------------------

"Assign or return the unique engine compile slot ID for `v`."
view_slot(v::ScadView)::String = begin
  isempty(v.slot) && (v.slot = "scad_$(string(objectid(v), base=16))")
  v.slot
end

"Find the `ScadParam` named `name` in `v.params`, or `nothing`."
find_param(v::ScadView, name::AbstractString) = begin
  i = findfirst(p -> p.name == name, v.params)
  i === nothing ? nothing : v.params[i]
end

"Type-safe equality for Customizer parameter values (`1 != true`)."
same_val(a, b)::Bool = begin
  (a isa Bool) != (b isa Bool) && return false
  if a isa AbstractVector && b isa AbstractVector
    length(a) == length(b) && all(xy -> same_val(xy[1], xy[2]), zip(a, b))
  else
    a == b
  end
end

"Current value of parameter `p` (considering user overrides, page bindings, and default)."
param_value(v::ScadView, p::ScadParam) = begin
  haskey(v.overrides, p.name) && return coerce_param(p, v.overrides[p.name])
  haskey(v.page_given, p.name) && return coerce_param(p, v.page_given[p.name])
  p.default
end

"True when parameter `p` has a user override differing from its default."
param_modified(v::ScadView, p::ScadParam)::Bool =
  haskey(v.overrides, p.name) && !same_val(coerce_param(p, v.overrides[p.name]), p.default)

"Canonical parameter map for `dict` against `v.params`."
canonical_map(v::ScadView, dict::AbstractDict)::Dict{String,Any} = begin
  out = Dict{String,Any}()
  for p in v.params
    out[p.name] = haskey(dict, p.name) ? coerce_param(p, dict[p.name]) : p.default
  end
  for (k, val) in dict
    ks = String(k)
    haskey(out, ks) || (out[ks] = val)
  end
  out
end

"Return `true` if `v` has unsaved parameter edits."
edited(v::ScadView)::Bool = begin
  v.readonly && return false
  cur = canonical_map(v, v.overrides)
  sav = canonical_map(v, v.saved_overrides)
  length(cur) == length(sav) || return true
  for (k, val) in cur
    (haskey(sav, k) && same_val(val, sav[k])) || return true
  end
  false
end

"Merge `v.page_given` and `v.overrides` (user overrides take precedence), coerced to `v.params`."
effective_overrides(v::ScadView)::Dict{String,Any} = begin
  out = Dict{String,Any}()
  for (k, val) in v.page_given
    ks = String(k)
    p = find_param(v, ks)
    out[ks] = p === nothing ? val : coerce_param(p, val)
  end
  for (k, val) in v.overrides
    ks = String(k)
    p = find_param(v, ks)
    out[ks] = p === nothing ? val : coerce_param(p, val)
  end
  out
end

"Source kwargs for `Engines.compile_state` and `Engines.export_model`."
compile_source_kwargs(v::ScadView) = begin
  use_file = !v.in_page && !isempty(v.path) && isfile(v.path)
  work_dir = !isempty(v.cwd) ? v.cwd : (isempty(v.path) ? "" : dirname(abspath(v.path)))
  (path=v.path, code=use_file ? nothing : v.code, cwd=work_dir)
end

"Snapshot mtime & byte size for each dependency path."
update_dep_stamps!(v::ScadView, deps::Vector{String}) = begin
  empty!(v.dep_stamps)
  for d in deps
    if isfile(d)
      st = stat(d)
      v.dep_stamps[d] = (Float64(st.mtime), Int64(st.size))
    else
      v.dep_stamps[d] = (0.0, Int64(-1))
    end
  end
  v
end

"Invalidate cached GPU mesh buffers and last raster shot."
invalidate_view_cache!(v::ScadView) = begin
  delete!(v.parts, :mesh_bufs)
  shot = get(v.parts, :shot, nothing)
  shot isa ScadShot && (shot.of = nothing)
  v
end

# --- Lifecycle: load!, tick!, refresh_if_changed!, close! --------------------

"Load source, Customizer parameters, and presets for `v`, and start compiling."
load!(v::ScadView; force::Bool=false) = begin
  (v.loaded && !force) && return v
  if !v.in_page && !isempty(v.path) && isfile(v.path)
    v.code = read(v.path, String)
    v.stamp = mtime(v.path)
    v.params = parse_customizer(v.code)
    v.presets = load_presets(v.path)
    isempty(v.cwd) && (v.cwd = dirname(abspath(v.path)))
  else
    v.params = parse_customizer(v.code)
    v.presets = isempty(v.path) ? ScadPresets() : load_presets(v.path)
  end
  v.saved_overrides = deepcopy(v.overrides)
  v.saved_preset = v.active_preset
  v.loaded = true
  v.last_check = time()
  tick!(v; debounce=0.0)
  v
end

"Poll/advance OpenSCAD compilation for `v` and load newly compiled 3D/2D geometry."
tick!(v::ScadView; debounce::Float64=0.0) = begin
  src_kw = compile_source_kwargs(v)
  res = Engines.compile_state(
    view_slot(v);
    path = src_kw.path,
    code = src_kw.code,
    overrides = effective_overrides(v),
    cwd = src_kw.cwd,
    debounce = debounce,
  )
  v.result = res
  if !isempty(res.output) && res.output != v.loaded_output && isfile(res.output)
    if res.is2d
      v.svg_doc = try WebSvg.parse_svg(read(res.output, String)) catch; nothing end
      v.meshes = ScadMesh[]
      v.stats = ScadStats()
      v.is2d = true
      v.loaded_output = res.output
      v.mesh_version += 1
      v.stage === nothing || GLs.drop_keys!(v.stage, k -> k isa Tuple && length(k) == 3 && k[1] in (:solid, :edge, :wire) && k[2] < v.mesh_version)
      invalidate_view_cache!(v)
    else
      loaded_meshes = try read_mesh(res.output) catch; ScadMesh[] end
      v.meshes = loaded_meshes
      v.stats = mesh_stats(loaded_meshes)
      v.svg_doc = nothing
      v.is2d = false
      v.loaded_output = res.output
      v.mesh_version += 1
      v.stage === nothing || GLs.drop_keys!(v.stage, k -> k isa Tuple && length(k) == 3 && k[1] in (:solid, :edge, :wire) && k[2] < v.mesh_version)
      invalidate_view_cache!(v)
      if !v.fitted && !isempty(v.meshes)
        fit_camera!(v)
      end
    end
    update_dep_stamps!(v, res.deps)
  elseif !isempty(res.deps) && isempty(v.dep_stamps)
    update_dep_stamps!(v, res.deps)
  end
  if res.compiling && window_of(v) !== nothing
    redraw_in!(v, 0.1)
  end
  res
end

"Check whether `v.path` or any `-d` dependency changed on disk; reload/recompile if so."
refresh_if_changed!(v::ScadView; force::Bool=false)::Bool = begin
  now = time()
  (!force && now - v.last_check < 0.5) && return false
  v.last_check = now

  if !v.in_page && !isempty(v.path) && isfile(v.path)
    mt = mtime(v.path)
    disk_changed = mt != v.stamp
    new_code = nothing
    if disk_changed
      new_code = read(v.path, String)
    elseif force
      candidate = read(v.path, String)
      if candidate != v.code
        disk_changed = true
        new_code = candidate
      end
    end
    if disk_changed && new_code !== nothing
      v.code = new_code
      v.stamp = mt
      v.params = parse_customizer(v.code)
      valid = Dict{String,ScadParam}(p.name => p for p in v.params)
      new_ov = Dict{String,Any}()
      for (k, val) in v.overrides
        haskey(valid, k) && (new_ov[k] = coerce_param(valid[k], val))
      end
      v.overrides = new_ov
      new_sav = Dict{String,Any}()
      for (k, val) in v.saved_overrides
        haskey(valid, k) && (new_sav[k] = coerce_param(valid[k], val))
      end
      v.saved_overrides = new_sav
      v.presets = load_presets(v.path)
      tick!(v; debounce=0.0)
      return true
    end
  end

  dep_changed = false
  for (d, old_stamp) in v.dep_stamps
    cur = isfile(d) ? (st = stat(d); (Float64(st.mtime), Int64(st.size))) : (0.0, Int64(-1))
    if cur != old_stamp
      v.dep_stamps[d] = cur
      dep_changed = true
    end
  end
  if dep_changed
    tick!(v; debounce=0.0)
    return true
  end
  false
end

"Cancel active compile job and release OpenGL/Skia resources for `v`."
close!(v::ScadView) = begin
  isempty(v.slot) || Engines.cancel!(v.slot)
  over = pop!(v.parts, :over, nothing)
  over === nothing || GLs.drop!(over)
  v.stage isa GLs.Stage && GLs.drop!(v.stage)
  v.stage = nothing
  delete!(v.parts, :stage_for)
  delete!(v.parts, :direct)
  delete!(v.parts, :direct_gpu)
  delete!(v.parts, :mesh_bufs)
  delete!(v.parts, :grid_bufs)
  shot = pop!(v.parts, :shot, nothing)
  if shot isa ScadShot
    shot.image == C_NULL || (Skia.sk_image_unref(shot.image); shot.image = C_NULL)
    shot.of = nothing
  end
  nothing
end

# --- Customizer overrides, undo/redo, presets, saving ------------------------

push_undo!(v::ScadView) = begin
  push!(v.undo, (v.active_preset, deepcopy(v.overrides)))
  length(v.undo) > MAX_UNDO && popfirst!(v.undo)
  empty!(v.redo)
  v
end

apply_override_entry!(v::ScadView, name::AbstractString, value) = begin
  ks = String(name)
  p = find_param(v, ks)
  if p !== nothing
    coerced = coerce_param(p, value)
    if same_val(coerced, p.default) && !haskey(v.page_given, ks) && isempty(v.active_preset)
      delete!(v.overrides, ks)
    else
      v.overrides[ks] = coerced
    end
  else
    v.overrides[ks] = value
  end
  v
end

"Set a single Customizer parameter override with undo tracking and debounced recompile."
set_override!(v::ScadView, name::AbstractString, value; debounce::Float64=0.15, record_undo::Bool=true) = begin
  v.readonly && return v
  ks = String(name)
  p = find_param(v, ks)
  next_val = p === nothing ? value : coerce_param(p, value)
  cur_val = p === nothing ? get(v.overrides, ks, nothing) : param_value(v, p)
  if haskey(v.overrides, ks) && same_val(cur_val, next_val)
    return v
  elseif !haskey(v.overrides, ks) && p !== nothing && same_val(next_val, p.default) && !haskey(v.page_given, ks)
    return v
  end
  record_undo && push_undo!(v)
  apply_override_entry!(v, ks, next_val)
  v.status_note = ""
  tick!(v; debounce=debounce)
  v
end

"Set multiple Customizer parameter overrides as one undo step."
set_overrides!(v::ScadView, dict::AbstractDict; debounce::Float64=0.15) = begin
  v.readonly && return v
  isempty(dict) && return v
  push_undo!(v)
  for (k, val) in dict
    apply_override_entry!(v, string(k), val)
  end
  v.status_note = ""
  tick!(v; debounce=debounce)
  v
end

"Reset a single Customizer parameter back to its default."
reset_param!(v::ScadView, name::AbstractString) = begin
  v.readonly && return v
  ks = String(name)
  haskey(v.overrides, ks) || return v
  push_undo!(v)
  delete!(v.overrides, ks)
  v.status_note = ""
  tick!(v; debounce=0.0)
  v
end

"Reset all Customizer overrides and clear any active preset."
reset_all!(v::ScadView) = begin
  v.readonly && return v
  (isempty(v.overrides) && isempty(v.active_preset)) && return v
  push_undo!(v)
  empty!(v.overrides)
  v.active_preset = ""
  v.status_note = ""
  tick!(v; debounce=0.0)
  v
end

"Undo the last parameter/preset edit."
undo!(v::ScadView) = begin
  (v.readonly || isempty(v.undo)) && return v
  push!(v.redo, (v.active_preset, deepcopy(v.overrides)))
  preset, ov = pop!(v.undo)
  v.active_preset = preset
  v.overrides = ov
  v.status_note = ""
  tick!(v; debounce=0.0)
  v
end

"Redo a previously undone parameter/preset edit."
redo!(v::ScadView) = begin
  (v.readonly || isempty(v.redo)) && return v
  push!(v.undo, (v.active_preset, deepcopy(v.overrides)))
  preset, ov = pop!(v.redo)
  v.active_preset = preset
  v.overrides = ov
  v.status_note = ""
  tick!(v; debounce=0.0)
  v
end

"Select a named preset from `v.presets` (or `\"\"` for design defaults)."
select_preset!(v::ScadView, name::AbstractString) = begin
  nm = String(name)
  push_undo!(v)
  if isempty(nm)
    v.active_preset = ""
    v.overrides = Dict{String,Any}()
  else
    v.active_preset = nm
    v.overrides = preset_values(v.presets, nm, v.params)
  end
  v.saved_overrides = deepcopy(v.overrides)
  v.saved_preset = v.active_preset
  v.status_note = ""
  tick!(v; debounce=0.0)
  v
end

"Save current parameter values as preset `name` and persist `<stem>.json`."
save_preset!(v::ScadView, name::AbstractString) = begin
  v.readonly && return v
  nm = String(strip(name))
  isempty(nm) && return v
  v.presets.sets[nm] = active_values(v.params, v.overrides)
  nm in v.presets.order || push!(v.presets.order, nm)
  isempty(v.path) || save_presets!(v.path, v.presets)
  v.active_preset = nm
  v.saved_overrides = deepcopy(v.overrides)
  v.saved_preset = nm
  v.status_note = "Saved preset \"$nm\""
  v
end

"Delete preset `name` from `v.presets` and persist `<stem>.json`."
delete_preset!(v::ScadView, name::AbstractString) = begin
  v.readonly && return v
  nm = String(name)
  delete!(v.presets.sets, nm)
  filter!(!=(nm), v.presets.order)
  isempty(v.path) || save_presets!(v.path, v.presets)
  if v.active_preset == nm
    v.active_preset = ""
    v.saved_preset = ""
  end
  v.status_note = "Deleted preset \"$nm\""
  v
end

"Surgically patch current overrides into `v.code` (and `v.path` on disk) as new defaults."
apply_to_scad!(v::ScadView) = begin
  v.readonly && return v
  v.code = apply_params(v.code, v.params, v.overrides)
  if !isempty(v.path)
    write(v.path, v.code)
    v.stamp = mtime(v.path)
  end
  v.params = parse_customizer(v.code)
  empty!(v.overrides)
  v.active_preset = ""
  v.saved_overrides = Dict{String,Any}()
  v.saved_preset = ""
  v.status_note = isempty(v.path) ? "Updated defaults" : "Saved $(basename(v.path))"
  tick!(v; debounce=0.0)
  v
end

"Save active preset if one is selected, otherwise patch defaults into the `.scad` file."
save!(v::ScadView) = begin
  v.readonly && return v
  isempty(v.active_preset) ? apply_to_scad!(v) : save_preset!(v, v.active_preset)
end

# --- Camera & section cut ----------------------------------------------------

"Bounding box `(low, high)` of loaded meshes, or a 100mm default cube when empty."
bounds_box(v::ScadView) =
  v.stats.triangles > 0 ? (v.stats.low, v.stats.high) : ((-50.0, -50.0, -50.0), (50.0, 50.0, 50.0))

"Current canvas pixel size `(w, h)` with a sensible fallback before first layout."
canvas_size(v::ScadView) = begin
  a = get(v.parts, :area, (0.0, 0.0, 640.0, 480.0))
  (max(Float64(a[3]), 1.0), max(Float64(a[4]), 1.0))
end

"Fit camera (3D) or pan/zoom (2D) to frame the loaded model."
fit_camera!(v::ScadView) = begin
  if v.is2d
    v.pan2d = (0.0, 0.0)
    v.zoom2d = 1.0
    return v
  end
  wide = v.ortho ? 0.0 : DEFAULT_FOV
  base = Scenes.Eye(v.eye.target, v.eye.turn, v.eye.tilt, v.eye.distance, wide, v.eye.orient)
  v.eye = Scenes.fit(base, bounds_box(v), canvas_size(v))
  v.fitted = true
  v
end

"Orient camera to one of `:iso`, `:front`, `:back`, `:left`, `:right`, `:top`, `:bottom`."
set_camera!(v::ScadView, side::Symbol; ortho::Union{Nothing,Bool}=nothing) = begin
  haskey(CAMERA_SIDES, side) || throw(ArgumentError("Unknown camera side: $side"))
  ortho === nothing || (v.ortho = ortho)
  turn, tilt = CAMERA_SIDES[side]
  wide = v.ortho ? 0.0 : DEFAULT_FOV
  base = Scenes.Eye(v.eye.target, turn, tilt, v.eye.distance, wide)
  v.eye = Scenes.fit(base, bounds_box(v), canvas_size(v))
  v.fitted = true
  v
end

"Toggle orthographic vs perspective projection while keeping apparent model scale."
toggle_ortho!(v::ScadView) = begin
  v.ortho = !v.ortho
  k = 2.0 * tand(DEFAULT_FOV / 2.0)
  if v.ortho
    v.eye = Scenes.Eye(v.eye.target, v.eye.turn, v.eye.tilt, v.eye.distance * k, 0.0, v.eye.orient)
  else
    v.eye = Scenes.Eye(v.eye.target, v.eye.turn, v.eye.tilt, v.eye.distance / k, DEFAULT_FOV, v.eye.orient)
  end
  v
end

"Set section-cut axis (`:none`, `:x`, `:y`, `:z`) and normalized position in `[0.0, 1.0]`."
set_cut!(v::ScadView, axis::Symbol, pos::Float64=v.cut_pos) = begin
  axis in (:none, :x, :y, :z) || throw(ArgumentError("Unknown section cut axis: $axis"))
  v.cut_axis = axis
  v.cut_pos = clamp(Float64(pos), 0.0, 1.0)
  v
end

"Active section cut plane `(origin, normal)` for `GLs.picture!`, or `nothing`."
cut_plane(v::ScadView) = begin
  v.cut_axis == :none && return nothing
  lo, hi = bounds_box(v)
  mid = (lo .+ hi) .* 0.5
  t = v.cut_pos
  if v.cut_axis == :x
    ((lo[1] + t * (hi[1] - lo[1]), mid[2], mid[3]), (1.0, 0.0, 0.0))
  elseif v.cut_axis == :y
    ((mid[1], lo[2] + t * (hi[2] - lo[2]), mid[3]), (0.0, 1.0, 0.0))
  else
    ((mid[1], mid[2], lo[3] + t * (hi[3] - lo[3])), (0.0, 0.0, 1.0))
  end
end

# --- Export & offscreen snapshot ---------------------------------------------

"Synchronously export the current model (with effective overrides) to `out_path`."
export_scad!(v::ScadView, out_path::AbstractString; format::Union{Nothing,Symbol}=nothing) = begin
  src_kw = compile_source_kwargs(v)
  res = Engines.export_model(
    out_path;
    path = src_kw.path,
    code = src_kw.code,
    overrides = effective_overrides(v),
    cwd = src_kw.cwd,
    format = format,
  )
  v.status_note = res.ok ? "Exported $(basename(res.path))" : "Export failed: $(res.problem)"
  res
end

skdata_to_bytes(data::Ptr{Skia.sk_data_t})::Vector{UInt8} = begin
  data == C_NULL && return UInt8[]
  try
    ptr = Ptr{UInt8}(Skia.sk_data_get_data(data))
    sz = Int(Skia.sk_data_get_size(data))
    sz == 0 && return UInt8[]
    copy(unsafe_wrap(Array, ptr, sz))
  finally
    Skia.sk_data_unref(data)
  end
end

"Render an offscreen PNG snapshot of `v`, or `nothing` if unavailable."
scad_snapshot(v::ScadView; width::Int=640, height::Int=480)::Union{Nothing,Vector{UInt8}} = begin
  (width > 0 && height > 0) || return nothing
  try
    if v.is2d && v.svg_doc !== nothing
      info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, width, height))
      return GC.@preserve info begin
        surf = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
        surf == C_NULL && return nothing
        try
          canvas = Skia.sk_surface_get_canvas(surf)
          Skia.sk_canvas_clear(canvas, 0xfff6f6f7)
          pad = 24.0
          sw, sh = max(v.svg_doc.wide, 1.0), max(v.svg_doc.high, 1.0)
          sc = min((width - 2pad) / sw, (height - 2pad) / sh)
          dw, dh = sw * sc, sh * sc
          WebSvg.draw_svg(canvas, v.svg_doc, (width - dw) / 2, (height - dh) / 2, dw, dh)
          img = Skia.sk_surface_make_image_snapshot(surf)
          img == C_NULL && return nothing
          try
            bytes = skdata_to_bytes(Skia.sk_encode_png(C_NULL, img, Int32(6)))
            isempty(bytes) ? nothing : bytes
          finally
            Skia.sk_image_unref(img)
          end
        finally
          Skia.sk_surface_unref(surf)
        end
      end
    end

    isempty(v.meshes) && return nothing
    st = GLs.Stage()
    st === nothing && return nothing
    try
      t = theme()
      pal = view_palette(t)
      list = scene_things(v, pal, 1.0)
      eye = Scenes.fit(v.eye, bounds_box(v), (Float64(width), Float64(height)))
      plane = cut_plane(v)
      capped = (plane !== nothing && !v.wireframe && !v.xray) ? plane : nothing
      pixels = GLs.picture!(st, width, height, eye, list, pal.back;
                            reach=view_reach(v), cut=plane, capped=capped, hatch=capped === nothing ? 0.0 : 7.0)
      info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_OPAQUE, width, height))
      GC.@preserve info pixels begin
        data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4 * width * height))
        img = Skia.sk_image_new_raster_data(info, data, Csize_t(4 * width))
        Skia.sk_data_unref(data)
        img == C_NULL && return nothing
        try
          bytes = skdata_to_bytes(Skia.sk_encode_png(C_NULL, img, Int32(6)))
          isempty(bytes) ? nothing : bytes
        finally
          Skia.sk_image_unref(img)
        end
      end
    finally
      GLs.drop!(st)
    end
  catch
    nothing
  end
end

# --- Small UI building blocks ------------------------------------------------

"Clickable button node with hover, tooltip, and click/double-click callbacks."
@def mutable struct ScadPress <: SemanticUI
  look::Any = nothing
  act::Any = nothing
  tip::String = ""
  quiet::Bool = false
end

describe(p::ScadPress) = (ishovered(p) || (p.quiet = false); p.look(ishovered(p)))
cursor(::ScadPress) = :hand

const TIP_INK = colorant"rgb(236,236,238)"
tip_box(msg, t=theme()) =
  Box(padding(10px, 7px), Text(key_tip(msg), size=12px, family=t.family, color=TIP_INK, wrap=WrapMode.none))

onkey(p::ScadPress, e::KeyPress{Keys.mouse_left}) = begin
  p.quiet = true
  hide_tooltip!(e.window)
  click_starts!(p, e)
  handled
end
onkey(p::ScadPress, e::KeyRelease{Keys.mouse_left}) = begin
  click_ends!(p, e) do
    p.act === nothing || p.act(e)
  end
  handled
end
onmouse(p::ScadPress, e::MouseMove) = begin
  (p.quiet || isempty(p.tip) || rect(p) === nothing) ||
    show_tooltip!(e.window, tip_box(p.tip, theme(p)), p, placement=:bottom, gap=6px)
  handled
end

"Panel container that absorbs pointer, scroll, and pinch events so the 3D canvas underneath doesn't drag."
@def mutable struct ScadCard <: SemanticUI
  look::Any = nothing
end
describe(c::ScadCard) = c.look()
onkey(::ScadCard, ::KeyPress{Keys.mouse_left}) = handled
onkey(::ScadCard, ::KeyRelease{Keys.mouse_left}) = handled
onkey(::ScadCard, ::KeyPress{Keys.mouse_right}) = handled
onkey(::ScadCard, ::KeyRelease{Keys.mouse_right}) = handled
onkey(::ScadCard, ::KeyPress{Keys.mouse_middle}) = handled
onkey(::ScadCard, ::KeyRelease{Keys.mouse_middle}) = handled
onmouse(::ScadCard, ::MouseMove) = handled
onscroll(::ScadCard, ::MouseScroll) = handled
onpinch(::ScadCard, ::Pinch) = handled

"Draggable titlebar region for moving the host window."
@def mutable struct ScadGrip <: SemanticUI
  inside::Any = nothing
end
describe(g::ScadGrip) = Box(width(grow=GROW), height(28px), g.inside)
onkey(g::ScadGrip, ::KeyPress{Keys.mouse_left}) = (w = window_of(g); w === nothing || drag_window!(w); handled)
onkey(::ScadGrip, ::KeyRelease{Keys.mouse_left}) = handled

# --- Popup dropdown menu -----------------------------------------------------

menu_colours(t) = dark(t) ?
  (frame=t.surface, pick=t.select, ink=t.text, dim=t.dim, line=colorant"rgb(86,86,94)", rule=t.line,
   shade=RGBA(0, 0, 0, 0.4)) :
  (frame=colorant"rgb(245,245,245)", pick=colorant"rgb(233,233,233)", ink=colorant"rgb(23,23,23)", dim=colorant"rgb(104,104,104)",
   line=colorant"rgb(174,174,174)", rule=colorant"rgb(222,222,222)", shade=RGBA(0, 0, 0, 0.14))

@def mutable struct ScadMenu <: SemanticUI
  items::Vector{Any} = Any[]
  title::String = ""
  now::Int = 0
  pick::Any = nothing
  active::Int = 0
  lines::Vector{Any} = Any[]
end

@def mutable struct ScadMenuLine <: SemanticUI
  of::Any = nothing
  i::Int = 0
end

show_scad_menu!(window, items, pick; anchor=window.mouse, placement=:below, gap=4px, w=190px, title="", now=0, t=theme()) = begin
  m = ScadMenu(items=collect(Any, items), pick=pick, title=title, now=now)
  m.lines = Any[it isa Pair ? ScadMenuLine(of=m, i=i) : nothing for (i, it) in enumerate(m.items)]
  hide_tooltip!(window)
  popup!(window, m; anchor, placement, gap, width=w, key=MENU_KEY, theme=t)
  nothing
end

describe(m::ScadMenu) = begin
  c = menu_colours(theme(m))
  hdr = isempty(m.title) ? () :
    (Row(width(grow=GROW), height(22px), padding(8px, 0px), Alignment.Center,
         Box(words(m.title, 10px, color=c.dim, weight="Semibold"))),)
  rule() = Box(width(grow=GROW), height(9px), Alignment.Center, Box(width(grow=GROW), height(1px), background(c.rule)))
  Box(width(grow=GROW), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
      shadow(0, 6, 16, c.shade),
    Column(width(grow=GROW), Alignment.Start, hdr..., (l === nothing ? rule() : l for l in m.lines)...))
end

describe(l::ScadMenuLine) = begin
  m = l.of
  c = menu_colours(theme(m))
  icon, label = m.items[l.i]
  on = l.i == m.now
  Row(width(grow=GROW), height(26px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(on || l.i == m.active || ishovered(l) ? c.pick : c.frame),
    (isempty(icon) ? () : (Glyph(icon, size=13px, color=on ? c.ink : c.dim, accent=c.dim),))...,
    Box(width(grow=GROW), Alignment.Start, clip_x=true, words(label, 12.5px, color=c.ink, weight=on ? "Semibold" : "")))
end

cursor(::ScadMenuLine) = :hand
onmouse(l::ScadMenuLine, ::MouseMove) = (l.of.active = 0; handled)
onkey(l::ScadMenuLine, e::KeyPress{Keys.mouse_left}) = (close_popup!(e.window, MENU_KEY); l.of.pick(l.i); handled)
onkey(::ScadMenuLine, ::KeyPress{Keys.mouse_right}) = handled

# --- Native draggable slider widget ------------------------------------------

@def mutable struct ScadSlider <: SemanticUI
  value::Float64 = 0.0
  min_val::Float64 = 0.0
  max_val::Float64 = 100.0
  step::Float64 = 1.0
  is_int::Bool = false
  dragging::Bool = false
  disabled::Bool = false
  on_start::Any = nothing
  on_change::Any = nothing
  on_commit::Any = nothing
end

describe(::ScadSlider) = Box(width(grow=GROW), height(20px))
cursor(s::ScadSlider) = s.disabled ? nothing : :hand

slider_snap(s::ScadSlider, raw::Float64) = begin
  clamped = clamp(raw, s.min_val, s.max_val)
  st = s.step > 0.0 ? s.step : 0.0
  snapped = st > 0.0 ? clamp(s.min_val + round((clamped - s.min_val) / st) * st, s.min_val, s.max_val) : clamped
  s.is_int ? Float64(round(Int, snapped)) : round(snapped; digits=6)
end

slider_from_x(s::ScadSlider, mx::Float64) = begin
  r = rect(s)
  r === nothing && return s.value
  left = num(r.left) + 6.0
  span = max(num(r.width) - 12.0, 1.0)
  frac = clamp((mx - left) / span, 0.0, 1.0)
  slider_snap(s, s.min_val + frac * (s.max_val - s.min_val))
end

draw(ctx, size, ui::ConcreteRect, s::ScadSlider) = begin
  t = theme(s)
  x, y, w, h = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  pad = 6.0
  track_w = max(w - 2pad, 1.0)
  cy = y + h / 2.0
  span = max(s.max_val - s.min_val, 1e-12)
  frac = clamp((s.value - s.min_val) / span, 0.0, 1.0)
  knob_x = x + pad + frac * track_w
  track_col = Ink.faded(t.line, dark(t) ? 0.9 : 0.85)
  fill_col = s.disabled ? Ink.faded(t.dim, 0.5) : t.accent
  Ink.box(ctx, x + pad, cy - 2.0, track_w, 4.0, track_col; radius=2.0)
  frac > 0.0 && Ink.box(ctx, x + pad, cy - 2.0, max(frac * track_w, 4.0), 4.0, fill_col; radius=2.0)
  r = (s.dragging || ishovered(s)) && !s.disabled ? 6.5 : 5.5
  Ink.circle(ctx, (knob_x, cy), r, t.surface)
  Ink.circle(ctx, (knob_x, cy), r, fill_col, 1.8)
  nothing
end

onkey(s::ScadSlider, e::KeyPress{Keys.mouse_left}) = begin
  s.disabled && return handled
  s.dragging = true
  focus(s)
  s.on_start === nothing || s.on_start()
  val = slider_from_x(s, num(e.window.mouse[1]))
  s.value = val
  s.on_change === nothing || s.on_change(s.is_int ? round(Int, val) : val)
  handled
end

onmouse(s::ScadSlider, e::MouseMove) = begin
  s.dragging || return nothing
  if !(Keys.mouse_left in e.window.keys)
    s.dragging = false
    s.on_commit === nothing || s.on_commit(s.is_int ? round(Int, s.value) : s.value)
    return handled
  end
  val = slider_from_x(s, num(e.position[1]))
  if val != s.value
    s.value = val
    s.on_change === nothing || s.on_change(s.is_int ? round(Int, val) : val)
  end
  handled
end

onkey(s::ScadSlider, e::KeyRelease{Keys.mouse_left}) = begin
  s.dragging || return nothing
  s.dragging = false
  s.on_commit === nothing || s.on_commit(s.is_int ? round(Int, s.value) : s.value)
  handled
end

# --- View part caching & palette helpers -------------------------------------

part!(make, v::ScadView, key) = get!(v.parts, key) do
  n = make()
  n.parent === nothing && setfield!(n, :parent, v)
  n
end

press!(look, v::ScadView, key; act=nothing, tip="") = begin
  p = part!(ScadPress, v, key)
  p.look, p.act, p.tip = look, act, tip
  p
end

card!(look, v::ScadView, key) = (c = part!(ScadCard, v, key); c.look = look; c)

panel_colour(t) = Ink.faded(t.surface, 0.97)
panel_gap(v::ScadView) = button_line(v) === nothing ? 8px : 5px

corner_round(v::ScadView, i::Int) = begin
  r = edge_rounds(v)
  (r === nothing || r == (0px, 0px, 0px, 0px)) ? 9px : max(r[i] - panel_gap(v), 0px)
end

panel_round(v::ScadView) = begin
  r = edge_rounds(v)
  (r === nothing || r == (0px, 0px, 0px, 0px)) ? 9px : maximum(i -> corner_round(v, i), 1:4)
end

panel_look(t, rnd=9px) = (
  background(panel_colour(t)),
  rnd isa Tuple ? radius(rnd...) : radius(rnd),
  border(1px, :solid, t.line),
  shadow(0, 3, 14, RGBA(0, 0, 0, dark(t) ? 0.35 : 0.12)),
)

view_palette(t) = begin
  back = rgba(Ink.mixed(t.surface, colorant"black", dark(t) ? 0.28 : 0.035))[1:3]
  grid = rgba(t.text)[1:3]
  dark(t) ?
    (; back, edge=(0.06f0, 0.07f0, 0.09f0, 0.85f0), wire=(0.94f0, 0.84f0, 0.30f0, 0.95f0), grid) :
    (; back, edge=(0.14f0, 0.16f0, 0.20f0, 0.85f0), wire=(0.20f0, 0.24f0, 0.32f0, 0.92f0), grid)
end

# --- 3D GL scene assembly & Skia rendering -----------------------------------

"Cached GL float buffers for `v.meshes` keyed by `v.mesh_version`."
mesh_buffers(v::ScadView) = begin
  entry = get(v.parts, :mesh_bufs, nothing)
  if entry !== nothing && entry.version == v.mesh_version
    return entry.items
  end
  items = [
    (
      solid = solid_data(m),
      edges = Ref{Union{Nothing,Vector{Float32}}}(nothing),
      wire = Ref{Union{Nothing,Vector{Float32}}}(nothing),
    )
    for m in v.meshes
  ]
  v.parts[:mesh_bufs] = (version=v.mesh_version, items=items)
  items
end

"Cached build-plate grid and XYZ axes buffers."
grid_buffers(v::ScadView) = begin
  lo, hi = bounds_box(v)
  span = max(abs(lo[1]), abs(hi[1]), abs(lo[2]), abs(hi[2]), 100.0)
  half_ext = max(100.0, ceil(span / 50.0) * 50.0)
  minor = half_ext <= 150.0 ? 10.0 : half_ext <= 500.0 ? 25.0 : 50.0
  major = 5.0 * minor
  key = (half_ext, minor, major)
  entry = get(v.parts, :grid_bufs, nothing)
  if entry !== nothing && entry.key == key
    return entry
  end
  g = build_plate_grid(half_extent=half_ext, minor=minor, major=major)
  v.parts[:grid_bufs] = (key=key, half_ext=half_ext, minor=g.minor, major=g.major, x=g.x, y=g.y, z=g.z)
end

"Maximum reach distance from camera target to model and grid."
view_reach(v::ScadView) = begin
  lo, hi = bounds_box(v)
  g = get(v.parts, :grid_bufs, nothing)
  g_far = g === nothing ? 150.0 : 1.5 * g.half_ext
  max(Scenes.len(hi .- v.eye.target), Scenes.len(lo .- v.eye.target), g_far, 10.0) * 1.1
end

"Assemble `GLs.Solid` and `GLs.Lines` draw list for `v`."
scene_things(v::ScadView, pal, dense::Float64) = begin
  list = Any[]
  if v.show_grid
    g = grid_buffers(v)
    fade = (0f0, 0f0, 0f0, Float32(0.75 * g.half_ext), Float32(1.15 * g.half_ext))
    gc = pal.grid
    isempty(g.minor) || push!(list, GLs.Lines((:grid_minor, g.key), g.minor, (gc..., 0.14f0), 1.0 * dense; fade=fade))
    isempty(g.major) || push!(list, GLs.Lines((:grid_major, g.key), g.major, (gc..., 0.28f0), 1.2 * dense; fade=fade))
    push!(list, GLs.Lines((:axis_x, g.key), g.x, (0.88f0, 0.28f0, 0.28f0, 0.85f0), 1.6 * dense; fade=fade))
    push!(list, GLs.Lines((:axis_y, g.key), g.y, (0.24f0, 0.72f0, 0.34f0, 0.85f0), 1.6 * dense; fade=fade))
    push!(list, GLs.Lines((:axis_z, g.key), g.z, (0.28f0, 0.54f0, 0.92f0, 0.85f0), 1.6 * dense; fade=fade))
  end

  bufs = mesh_buffers(v)
  ver = v.mesh_version
  for (i, m) in enumerate(v.meshes)
    b = bufs[i]
    if !v.wireframe && !isempty(b.solid)
      col = v.xray ? (m.color[1], m.color[2], m.color[3], 0.35f0) : m.color
      push!(list, GLs.Solid((:solid, ver, i), b.solid, col; through=v.xray || col[4] < 1f0))
    end
    if v.wireframe
      wbuf = b.wire[]
      if wbuf === nothing
        wbuf = wireframe_lines(m)
        b.wire[] = wbuf
      end
      isempty(wbuf) || push!(list, GLs.Lines((:wire, ver, i), wbuf, pal.wire, 1.0 * dense; cut=true))
    elseif v.show_edges
      ebuf = b.edges[]
      if ebuf === nothing
        ebuf = edge_lines(m)
        b.edges[] = ebuf
      end
      isempty(ebuf) || push!(list, GLs.Lines((:edge, ver, i), ebuf, pal.edge, 1.15 * dense; cut=true))
    end
  end
  list
end

density(ctx) = begin
  m = Ref(Skia.sk_matrix_t(1f0, 0f0, 0f0, 0f0, 1f0, 0f0, 0f0, 0f0, 1f0))
  Skia.sk_canvas_get_total_matrix(ctx, m)
  sqrt(abs(m[].scaleX * m[].scaleY - m[].skewX * m[].skewY))
end

skia_gpu(v::ScadView, ctx) = begin
  w = window_of(v)
  w === nothing && return nothing
  g = get(gpus, objectid(w), nothing)
  g !== nothing && g.surface != C_NULL && Skia.sk_surface_get_canvas(g.surface) == ctx ? g : nothing
end

stage!(v::ScadView, share) = begin
  had = get(v.parts, :stage_for, nothing)
  if v.stage === nothing || (v.stage !== false && had != share && share != C_NULL)
    v.stage isa GLs.Stage && GLs.drop!(v.stage)
    st = share == C_NULL ? nothing : GLs.Stage(share)
    v.parts[:direct] = st !== nothing
    v.stage = st !== nothing ? st : something(GLs.Stage(), false)
    v.parts[:stage_for] = share
    over = pop!(v.parts, :over, nothing)
    over === nothing || GLs.drop!(over)
    delete!(v.parts, :direct_gpu)
    shot = get(v.parts, :shot, nothing)
    if shot isa ScadShot
      shot.image == C_NULL || (Skia.sk_image_unref(shot.image); shot.image = C_NULL)
      shot.of = nothing
    end
  end
  v.stage !== false && share != C_NULL && get(v.parts, :direct, false) === true
end

lent_image(v::ScadView, g, w::Int, h::Int) = begin
  over = get(v.parts, :over, nothing)
  if over === nothing || over.size != (w, h)
    over = GLs.over!(v.stage, over)
    if over === nothing
      delete!(v.parts, :over)
      return C_NULL
    end
    v.parts[:over] = over
  end
  info = Ref(Skia.gr_gl_framebufferinfo_t(over.fbo, 0x8058, false))
  target = Skia.gr_backendrendertarget_new_gl(Cint(w), Cint(h), Cint(0), Cint(0), info)
  target == C_NULL && return C_NULL
  surface = Skia.sk_surface_new_backend_render_target(
    g.context, target, Skia.GR_SURFACE_ORIGIN_TOP_LEFT, Skia.SK_COLOR_TYPE_RGBA_8888, C_NULL, C_NULL)
  image = surface == C_NULL ? C_NULL : Skia.sk_surface_make_image_snapshot(surface)
  surface == C_NULL || Skia.sk_surface_unref(surface)
  Skia.gr_backendrendertarget_delete(target)
  image
end

fmt1(x::Real) = string(round(Float64(x); digits=1))
fmt2(x::Real) = string(round(Float64(x); digits=2))

"Build the bottom HUD status text for `v`."
hud_text(v::ScadView)::Tuple{String,Symbol} = begin
  if v.result.compiling
    b = isempty(v.result.backend) ? "OpenSCAD" : v.result.backend
    return ("Compiling ($b)…", :info)
  elseif !isempty(v.result.problem)
    return (v.result.problem, :error)
  elseif !isempty(v.status_note)
    return (v.status_note, :info)
  elseif v.is2d && v.svg_doc !== nothing
    dur = v.result.duration > 0 ? "  •  $(fmt2(v.result.duration))s" : ""
    return ("2D SVG  •  $(fmt1(v.svg_doc.wide)) × $(fmt1(v.svg_doc.high))$dur", :ok)
  elseif v.stats.triangles > 0
    sx, sy, sz = v.stats.size
    mtag = v.stats.manifold ? "Manifold" : "Non-manifold"
    backend = isempty(v.result.backend) ? "" : " $(v.result.backend)"
    dur = v.result.duration > 0 ? "  •  $(fmt2(v.result.duration))s$backend" : ""
    return ("$(fmt1(sx)) × $(fmt1(sy)) × $(fmt1(sz)) mm  •  $(v.stats.triangles) tris  •  $(fmt2(v.stats.volume_cm3)) cm³  •  $mtag$dur",
            v.stats.manifold ? :ok : :warn)
  end
  ("", :none)
end

"Draw subtle bottom HUD pill onto the Skia canvas."
draw_hud(ctx, area::NTuple{4,Float64}, v::ScadView, t) = begin
  msg, kind = hud_text(v)
  isempty(msg) && return
  max_w = max(area[3] - 32.0, 80.0)
  label = length(msg) > 120 ? first(msg, 117) * "…" : msg
  tw = Ink.wide(label, 11.5; family=t.family)
  pw = min(tw + 22.0, max_w)
  ph = 24.0
  px0 = area[1] + (area[3] - pw) / 2.0
  py0 = area[2] + area[4] - ph - 10.0
  bg = kind == :error ?
    Ink.faded(dark(t) ? colorant"rgb(110,42,42)" : colorant"rgb(252,228,226)", 0.94) :
    Ink.faded(t.surface, 0.90)
  bd = kind == :error ? colorant"rgb(215,92,82)" :
       kind == :warn ? colorant"rgb(218,162,48)" : Ink.faded(t.line, 0.9)
  ink_col = kind == :error ? (dark(t) ? colorant"rgb(255,210,205)" : colorant"rgb(150,36,28)") : t.text
  Ink.box(ctx, px0, py0, pw, ph, bg; radius=12.0)
  Ink.box(ctx, px0, py0, pw, ph, bd; radius=12.0, width=1.0)
  Ink.words(ctx, label, px0 + pw / 2.0, py0 + ph / 2.0, 11.5, ink_col; at=:middle, family=t.family)
  nothing
end

"Draw 2D SVG preview with pan/zoom onto the Skia canvas."
draw_2d_canvas(ctx, area::NTuple{4,Float64}, v::ScadView, pal, t) = begin
  x, y, w, h = area
  Ink.box(ctx, x, y, w, h, RGB(pal.back...))
  doc = v.svg_doc
  doc === nothing && return
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_rect_with_operation(ctx, Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h))), Skia.SK_CLIP_OP_INTERSECT, true)
  pad = 24.0
  sw, sh = max(doc.wide, 1.0), max(doc.high, 1.0)
  base_scale = min(max(w - 2pad, 1.0) / sw, max(h - 2pad, 1.0) / sh)
  sc = base_scale * v.zoom2d
  dw, dh = sw * sc, sh * sc
  dx = x + (w - dw) / 2.0 + v.pan2d[1]
  dy = y + (h - dh) / 2.0 + v.pan2d[2]
  WebSvg.draw_svg(ctx, doc, dx, dy, dw, dh)
  Skia.sk_canvas_restore(ctx)
  nothing
end

draw(ctx, size, ui::ConcreteRect, canvas::ScadCanvas) = begin
  v = canvas.of
  t = theme(canvas)
  area = (num(ui.left), num(ui.top), max(num(ui.width), 1.0), max(num(ui.height), 1.0))
  v.parts[:area] = area
  pal = view_palette(t)

  framed = !v.fill
  clip = C_NULL
  if framed
    edge = Ref(Skia.sk_rect_t(Float32(area[1] + 1), Float32(area[2] + 1),
                              Float32(area[1] + area[3] - 1), Float32(area[2] + area[4] - 1)))
    clip = Skia.sk_path_new()
    Skia.sk_path_add_rounded_rect(clip, edge, 7f0, 7f0, Skia.SK_PATH_DIRECTION_CW)
    Skia.sk_canvas_save(ctx)
    Skia.sk_canvas_clip_path_with_operation(ctx, clip, Skia.SK_CLIP_OP_INTERSECT, true)
  end

  if v.is2d && v.svg_doc !== nothing
    draw_2d_canvas(ctx, area, v, pal, t)
  else
    dense = clamp(density(ctx), 1.0, 3.0)
    dense = min(dense, sqrt(9e6 / (area[3] * area[4])))
    w = max(round(Int, area[3] * dense), 1)
    h = max(round(Int, area[4] * dense), 1)
    shot = get!(ScadShot, v.parts, :shot)
    gpu = skia_gpu(v, ctx)
    direct = stage!(v, gpu === nothing ? C_NULL : GLs.current())
    if v.stage !== false
      plane = cut_plane(v)
      capped = (plane !== nothing && !v.wireframe && !v.xray) ? plane : nothing
      hatch = capped === nothing ? 0.0 : 7.0 * dense
      of = (v.mesh_version, v.eye, w, h, v.show_edges, v.wireframe, v.xray, v.show_grid,
            v.cut_axis, v.cut_pos, pal, v.stage, direct)
      if shot.of != of || (direct && (shot.image == C_NULL || get(v.parts, :direct_gpu, nothing) !== gpu))
        if shot.of != of
          list = scene_things(v, pal, dense)
          if direct
            GLs.picture!(v.stage, w, h, v.eye, list, pal.back;
                         reach=view_reach(v), cut=plane, capped=capped, hatch=hatch, read=false)
            shot.image == C_NULL || (Skia.sk_image_unref(shot.image); shot.image = C_NULL)
            shot.image = lent_image(v, gpu, w, h)
            v.parts[:direct_gpu] = gpu
          else
            pixels = GLs.picture!(v.stage, w, h, v.eye, list, pal.back;
                                  reach=view_reach(v), cut=plane, capped=capped, hatch=hatch)
            shot.image == C_NULL || Skia.sk_image_unref(shot.image)
            info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_OPAQUE, w, h))
            GC.@preserve info pixels begin
              data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4 * w * h))
              shot.image = Skia.sk_image_new_raster_data(info, data, Csize_t(4 * w))
              Skia.sk_data_unref(data)
            end
            delete!(v.parts, :direct_gpu)
          end
          shot.of = of
        else
          shot.image == C_NULL || (Skia.sk_image_unref(shot.image); shot.image = C_NULL)
          shot.image = lent_image(v, gpu, w, h)
          v.parts[:direct_gpu] = gpu
        end
      end
    end
    if shot.image == C_NULL
      Ink.box(ctx, area..., RGB(pal.back...))
    else
      from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
      to = Ref(Skia.sk_rect_t(Float32(area[1]), Float32(area[2]),
                               Float32(area[1] + area[3]), Float32(area[2] + area[4])))
      sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                 Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_NONE))
      Ink.painted(p -> Skia.sk_canvas_draw_image_rect(ctx, shot.image, from, to, sampling, p, Skia.SRC_RECT_CONSTRAINT_FAST), colorant"white")
    end
  end

  draw_hud(ctx, area, v, t)
  framed && (Skia.sk_canvas_restore(ctx); Skia.sk_path_delete(clip))
  nothing
end

# --- UI layout: top bar, floating section bar, collapsible sidebar -----------

is_sidebar_open(v::ScadView)::Bool =
  v.sidebar_open === nothing ? (v.fill && !isempty(v.params)) : v.sidebar_open

diag_badge_count(v::ScadView)::Int =
  count(m -> m.kind == :warning || m.kind == :error, v.result.messages) +
  (!isempty(v.result.problem) && !any(m -> m.kind == :error, v.result.messages) ? 1 : 0)

modified_count(v::ScadView)::Int = count(p -> param_modified(v, p), v.params)

toolbar_btn(v::ScadView, key, label; icon="", act, on=false, tip="", badge::Int=0, badge_err::Bool=false) = begin
  t = theme(v)
  press!(v, key; act=act, tip=tip) do hovered
    Row(height(26px), padding(isempty(label) ? 6px : 8px, 0px), radius(6px), child_gap=5px, Alignment.Center,
        background(on ? t.select : hovered ? t.hover : CLEAR),
      (isempty(icon) ? () : (Glyph(icon, size=14px, color=on ? t.accent : t.dim),))...,
      (isempty(label) ? () : (Box(words(label, 12px, color=on ? t.text : t.dim, weight=on ? "Semibold" : "Medium")),))...,
      (badge > 0 ? (Box(height(16px), padding(5px, 0px), radius(8px),
                        background(badge_err ? colorant"rgb(215,78,70)" : t.accent),
                        words(string(badge), 10px, color=colorant"white", weight="Semibold")),) : ())...)
  end
end

open_camera_menu!(v::ScadView, window, anchor) = begin
  items = Any[
    "" => "Isometric",
    "" => "Front",
    "" => "Back",
    "" => "Left",
    "" => "Right",
    "" => "Top",
    "" => "Bottom",
    "-",
    "" => "Fit to View (F)",
    "" => (v.ortho ? "✓ Orthographic" : "Orthographic"),
  ]
  sides = (:iso, :front, :back, :left, :right, :top, :bottom)
  show_scad_menu!(window, items, i -> begin
    if 1 <= i <= 7
      set_camera!(v, sides[i])
    elseif i == 9
      fit_camera!(v)
    elseif i == 10
      toggle_ortho!(v)
    end
  end; anchor=anchor, title="CAMERA", w=170px, t=theme(v))
end

open_export_menu!(v::ScadView, window, anchor) = begin
  items = Any["" => lbl for (_, lbl) in EXPORT_ITEMS]
  stem = isempty(v.path) ? "model" : splitext(basename(v.path))[1]
  show_scad_menu!(window, items, i -> begin
    ext = EXPORT_ITEMS[i].first
    chosen = choose_export_path(v, ext, "$(stem).$(ext)")
    chosen === nothing || isempty(chosen) || export_scad!(v, chosen)
  end; anchor=anchor, title="EXPORT", w=180px, t=theme(v))
end

cycle_cut_axis!(v::ScadView) = begin
  next = v.cut_axis == :none ? :z : v.cut_axis == :z ? :x : v.cut_axis == :x ? :y : :none
  set_cut!(v, next)
end

top_bar(v::ScadView) = begin
  t = theme(v)
  gap = panel_gap(v)
  corner = max(corner_room(v) - gap - 4px, 0px)
  line = button_line(v)
  over = line === nothing ? 4px : max(line - gap - 1px - RIBBON_ROW / 2, 0px)
  diag_n = diag_badge_count(v)
  has_err = !isempty(v.result.problem) || any(m -> m.kind == :error, v.result.messages)
  sb_open = is_sidebar_open(v)

  g = part!(ScadGrip, v, :grip)
  r = rect(g)
  room = r === nothing ? 400px : max(r.width - 28px, 40px)
  g.inside = Row(Alignment.Center, child_gap=6px,
    file_part(v, room, panel_colour(t)),
    (v.result.compiling ? (Spinner(size=12px, color=t.dim),) : ())...)

  card!(v, :topbar) do
    Row(width(grow=GROW), height(RIBBON_ROW), padding(over, 8px, 4px, 8px), child_gap=4px, Alignment.Center,
        panel_look(t, (corner_round(v, 1), corner_round(v, 2), panel_round(v), panel_round(v)))...,
      (corner > 0px ? (Box(width(corner), height(26px)),) : ())...,
      g,
      ((lv = levels_button(v)) === nothing ? () : (lv,))...,
      toolbar_btn(v, :cam_btn, "Camera"; icon="perspective", tip="Camera views & projection",
                  act=e -> open_camera_menu!(v, e.window, get(v.parts, :cam_btn, e.window.mouse))),
      toolbar_btn(v, :edges_btn, "Edges"; tip="Toggle edge lines", on=v.show_edges && !v.wireframe,
                  act=e -> (v.show_edges = !v.show_edges)),
      toolbar_btn(v, :wire_btn, "Wire"; tip="Toggle wireframe mode", on=v.wireframe,
                  act=e -> (v.wireframe = !v.wireframe)),
      toolbar_btn(v, :xray_btn, "X-Ray"; tip="Toggle X-Ray transparency", on=v.xray,
                  act=e -> (v.xray = !v.xray)),
      toolbar_btn(v, :grid_btn, "Grid"; tip="Toggle build plate grid", on=v.show_grid,
                  act=e -> (v.show_grid = !v.show_grid)),
      toolbar_btn(v, :cut_btn, "Cut"; icon="section", tip="Toggle section cut plane", on=v.cut_axis != :none,
                  act=e -> cycle_cut_axis!(v)),
      toolbar_btn(v, :export_btn, "Export"; tip="Export model (STL, 3MF, OBJ, SVG, PNG…)",
                  act=e -> open_export_menu!(v, e.window, get(v.parts, :export_btn, e.window.mouse))),
      toolbar_btn(v, :sb_btn, ""; icon="params", tip="Toggle Customizer & Console sidebar",
                  on=sb_open, badge=diag_n, badge_err=has_err,
                  act=e -> (v.sidebar_open = !is_sidebar_open(v))))
  end
end

compact_bar(v::ScadView) = begin
  t = theme(v)
  diag_n = diag_badge_count(v)
  has_err = !isempty(v.result.problem) || any(m -> m.kind == :error, v.result.messages)
  sb_open = is_sidebar_open(v)
  card!(v, :compact_bar) do
    Row(padding(4px, 4px), child_gap=2px, Alignment.Center, panel_look(t, 7px)...,
      toolbar_btn(v, :c_fit, ""; icon="fit", tip="Fit to View (F)", act=e -> fit_camera!(v)),
      toolbar_btn(v, :c_ortho, v.ortho ? "Ortho" : "Persp"; tip="Toggle Orthographic projection",
                  on=v.ortho, act=e -> toggle_ortho!(v)),
      toolbar_btn(v, :c_edges, "Edges"; tip="Toggle edge lines", on=v.show_edges,
                  act=e -> (v.show_edges = !v.show_edges)),
      ((!isempty(v.params) || diag_n > 0) ?
        (toolbar_btn(v, :c_sb, ""; icon="params", tip="Toggle Parameters & Console",
                     on=sb_open, badge=diag_n, badge_err=has_err,
                     act=e -> (v.sidebar_open = !is_sidebar_open(v))),) : ())...)
  end
end

section_cut_bar(v::ScadView) = begin
  v.cut_axis == :none && return ()
  t = theme(v)
  sl = part!(ScadSlider, v, :cut_slider)
  sl.min_val, sl.max_val, sl.step, sl.is_int, sl.disabled = 0.0, 1.0, 0.01, false, false
  sl.dragging || (sl.value = v.cut_pos)
  sl.on_change = val -> set_cut!(v, v.cut_axis, Float64(val))
  sl.on_commit = val -> set_cut!(v, v.cut_axis, Float64(val))
  axis_btn(ax, lbl) = toolbar_btn(v, (:cut_ax, ax), lbl; on=v.cut_axis == ax, act=e -> set_cut!(v, ax, v.cut_pos))
  bar = card!(v, :cut_bar) do
    Row(width(300px), height(34px), padding(8px, 0px), child_gap=6px, Alignment.Center, panel_look(t, 8px)...,
      words("Cut", 11.5px, color=t.dim, weight="Semibold"),
      axis_btn(:x, "X"),
      axis_btn(:y, "Y"),
      axis_btn(:z, "Z"),
      Box(width(grow=GROW), sl),
      words("$(round(Int, v.cut_pos * 100))%", 11px, color=t.dim),
      toolbar_btn(v, :cut_close, "×"; tip="Disable section cut", act=e -> set_cut!(v, :none)))
  end
  (Row(width(grow=GROW), justify=Alignment.Center, bar),)
end

# --- Customizer parameter controls -------------------------------------------

format_param_val(val) =
  val isa AbstractFloat ? string(round(val; digits=4)) : string(val)

"Commit any previously focused `TextInput` that lost focus since the last frame."
flush_blurred_input!(v::ScadView) = begin
  prev = get(v.parts, :last_focused_input, nothing)
  prev === nothing && return nothing
  win = window_of(v)
  if win === nothing || win.focus !== prev
    delete!(v.parts, :last_focused_input)
    commits = get(v.parts, :input_commits, nothing)
    if commits !== nothing && haskey(commits, prev)
      commits[prev](prev.text)
    end
  end
  nothing
end

"Retrieve or create a tracked `TextInput` synchronized with `text` when unfocused."
param_input!(v::ScadView, key, text::String, commit; placeholder="", w=nothing) = begin
  ti = part!(v, key) do
    TextInput(text=text, cursor=length(text), anchor=length(text), placeholder=placeholder, font_size=12px)
  end
  commits = get!(Dict{Any,Any}, v.parts, :input_commits)
  commits[ti] = commit
  win = window_of(v)
  is_focused = win !== nothing && win.focus === ti
  if is_focused
    v.parts[:last_focused_input] = ti
  elseif ti.text != text
    ti.text = text
    ti.cursor = ti.anchor = length(text)
  end
  ti
end

styled_input_box(t, ti; w=nothing) = begin
  sz = w === nothing ? (width(grow=GROW),) : (width(w),)
  Box(sz..., height(26px), padding(6px, 0px), radius(5px), Alignment.Start,
      background(Ink.mixed(t.surface, colorant"black", dark(t) ? 0.22 : 0.03)),
      border(1px, :solid, t.line), ti)
end

param_control(v::ScadView, p::ScadParam) = begin
  t = theme(v)
  val = param_value(v, p)

  if p.kind == :slider
    mn = something(p.min, 0.0)
    mx = something(p.max, 100.0)
    st = something(p.step, p.value_type == :int ? 1.0 : (mx - mn) / 100.0)
    sl = part!(ScadSlider, v, (:slider, p.name))
    sl.min_val, sl.max_val, sl.step = mn, mx, st
    sl.is_int = p.value_type == :int
    sl.disabled = v.readonly
    sl.dragging || (sl.value = Float64(val))
    sl.on_start = () -> (v.parts[(:slider_undo, p.name)] = false)
    sl.on_change = nv -> begin
      first_step = !get(v.parts, (:slider_undo, p.name), false)
      if first_step
        before_len = length(v.undo)
        set_override!(v, p.name, nv; debounce=0.12, record_undo=true)
        length(v.undo) > before_len && (v.parts[(:slider_undo, p.name)] = true)
      else
        set_override!(v, p.name, nv; debounce=0.12, record_undo=false)
      end
    end
    sl.on_commit = nv -> begin
      first_step = !get(v.parts, (:slider_undo, p.name), false)
      delete!(v.parts, (:slider_undo, p.name))
      set_override!(v, p.name, nv; debounce=0.0, record_undo=first_step)
      tick!(v; debounce=0.0)
    end
    ti = param_input!(v, (:slider_txt, p.name), format_param_val(val), txt -> begin
      parsed = tryparse(Float64, strip(txt))
      parsed === nothing || set_override!(v, p.name, parsed; debounce=0.0)
    end)
    return Row(width(grow=GROW), child_gap=8px, Alignment.Center,
      Box(width(grow=GROW), sl),
      styled_input_box(t, ti; w=56px))

  elseif p.kind == :spinbox
    st = something(p.step, 1.0)
    ti = param_input!(v, (:spin_txt, p.name), format_param_val(val), txt -> begin
      parsed = tryparse(Float64, strip(txt))
      parsed === nothing || set_override!(v, p.name, parsed; debounce=0.0)
    end)
    step_btn(tag, delta, lbl) = press!(v, (:spin, p.name, tag); act=e -> set_override!(v, p.name, Float64(val) + delta; debounce=0.0)) do hov
      Box(width(26px), height(26px), radius(5px), background(hov ? t.hover : CLEAR), border(1px, :solid, t.line),
        words(lbl, 13px, color=t.text, weight="Semibold"))
    end
    return Row(width(grow=GROW), child_gap=4px, Alignment.Center,
      step_btn(:dec, -st, "−"),
      styled_input_box(t, ti),
      step_btn(:inc, st, "+"))

  elseif p.kind == :dropdown
    cur_idx = findfirst(opt -> same_val(opt.first, val), p.options)
    cur_lbl = cur_idx === nothing ? string(val) : p.options[cur_idx].second
    return press!(v, (:drop, p.name); act=e -> begin
      v.readonly && return
      items = Any["" => opt.second for opt in p.options]
      anchor = get(v.parts, (:drop, p.name), e.window.mouse)
      show_scad_menu!(e.window, items, i -> set_override!(v, p.name, p.options[i].first; debounce=0.0);
                      anchor=anchor, now=something(cur_idx, 0), w=210px, t=t)
    end) do hov
      Row(width(grow=GROW), height(26px), padding(8px, 0px), radius(5px), child_gap=6px, Alignment.Center,
          background(hov ? t.hover : Ink.mixed(t.surface, colorant"black", dark(t) ? 0.22 : 0.03)),
          border(1px, :solid, t.line),
        Box(width(grow=GROW), Alignment.Start, clip_x=true, words(cur_lbl, 12px, color=t.text)),
        Glyph("chevron-down", size=10px, color=t.dim))
    end

  elseif p.kind == :checkbox
    on = val === true
    return press!(v, (:chk, p.name); act=e -> set_override!(v, p.name, !on; debounce=0.0)) do hov
      Row(width(grow=GROW), height(24px), child_gap=8px, Alignment.Center,
        Box(width(32px), height(18px), radius(9px), padding(2px),
            background(on ? t.accent : Ink.faded(t.line, 0.9)),
          Row(width(grow=GROW), justify=on ? Alignment.End : Alignment.Start,
            Box(width(14px), height(14px), radius(7px), background(colorant"white")))),
        words(on ? "On" : "Off", 11.5px, color=t.dim))
    end

  elseif p.kind == :text
    ti = param_input!(v, (:text_in, p.name), String(val), txt -> set_override!(v, p.name, txt; debounce=0.0))
    return styled_input_box(t, ti)

  elseif p.kind == :vector
    vec = val isa AbstractVector ? val : Any[val]
    axes_lbl = ("X", "Y", "Z", "W")
    if p.value_type == :vec_bool
      cells = [
        press!(v, (:vbool, p.name, i); act=e -> begin
          nxt = copy(Bool[x === true for x in vec])
          nxt[i] = !nxt[i]
          set_override!(v, p.name, nxt; debounce=0.0)
        end) do hov
          on = vec[i] === true
          Box(height(24px), padding(8px, 0px), radius(5px),
              background(on ? t.accent : hov ? t.hover : CLEAR), border(1px, :solid, on ? t.accent : t.line),
            words(get(axes_lbl, i, string(i)), 11px, color=on ? colorant"white" : t.dim, weight="Medium"))
        end
        for i in eachindex(vec)
      ]
      return Row(width(grow=GROW), child_gap=4px, cells...)
    else
      cells = [
        begin
          ti = param_input!(v, (:vnum, p.name, i), format_param_val(vec[i]), txt -> begin
            parsed = tryparse(Float64, strip(txt))
            parsed === nothing && return
            nxt = Float64[Float64(x) for x in vec]
            nxt[i] = parsed
            set_override!(v, p.name, nxt; debounce=0.0)
          end; placeholder=get(axes_lbl, i, string(i)))
          styled_input_box(t, ti)
        end
        for i in eachindex(vec)
      ]
      return Row(width(grow=GROW), child_gap=4px, cells...)
    end
  end

  # Default :number
  ti = param_input!(v, (:num_in, p.name), format_param_val(val), txt -> begin
    parsed = tryparse(Float64, strip(txt))
    parsed === nothing || set_override!(v, p.name, parsed; debounce=0.0)
  end)
  styled_input_box(t, ti)
end

param_row(v::ScadView, p::ScadParam) = begin
  t = theme(v)
  mod = param_modified(v, p)
  Column(width(grow=GROW), child_gap=4px, Alignment.Start,
    Row(width(grow=GROW), child_gap=5px, Alignment.Center,
      (mod ? (Box(width(6px), height(6px), radius(3px), background(t.accent)),) : ())...,
      Box(width(grow=GROW), Alignment.Start, clip_x=true,
          words(p.name, 11.5px, color=mod ? t.text : t.dim, weight=mod ? "Semibold" : "Medium")),
      (mod && !v.readonly ? (press!(v, (:rst, p.name); tip="Reset $(p.name)", act=e -> reset_param!(v, p.name)) do hov
        Box(width(20px), height(20px), radius(4px), background(hov ? t.hover : CLEAR),
            words("↺", 11.5px, color=t.dim))
      end,) : ())...),
    (isempty(p.description) ? () : (Text(p.description, size=10.5px, color=t.dim),))...,
    param_control(v, p))
end

preset_bar(v::ScadView) = begin
  t = theme(v)
  adding = !v.readonly && get(v.parts, :adding_preset, false) === true
  cur_lbl = isempty(v.active_preset) ? "Design defaults" : v.active_preset

  drop = press!(v, :preset_drop; tip="Select parameter preset", act=e -> begin
    items = Any["" => "Design defaults"]
    for nm in v.presets.order
      haskey(v.presets.sets, nm) && push!(items, "" => nm)
    end
    for nm in sort!(collect(keys(v.presets.sets)))
      nm in v.presets.order || push!(items, "" => nm)
    end
    cur_idx = isempty(v.active_preset) ? 1 : something(findfirst(it -> it.second == v.active_preset, items), 1)
    show_scad_menu!(e.window, items, i -> select_preset!(v, i == 1 ? "" : items[i].second);
                    anchor=get(v.parts, :preset_drop, e.window.mouse), now=cur_idx, w=210px, title="PRESETS", t=t)
  end) do hov
    Row(width(grow=GROW), height(26px), padding(8px, 0px), radius(5px), child_gap=6px, Alignment.Center,
        background(hov ? t.hover : Ink.mixed(t.surface, colorant"black", dark(t) ? 0.22 : 0.03)),
        border(1px, :solid, t.line),
      Box(width(grow=GROW), Alignment.Start, clip_x=true, words(cur_lbl, 12px, color=t.text)),
      Glyph("chevron-down", size=10px, color=t.dim))
  end

  v.readonly && return Row(width(grow=GROW), child_gap=4px, drop)

  add_btn = toolbar_btn(v, :preset_add, "+"; tip="Save new preset",
                        act=e -> (v.parts[:adding_preset] = !adding))
  rst_btn = toolbar_btn(v, :preset_rst, "↺"; tip="Reset all parameters",
                        act=e -> reset_all!(v))

  if adding
    ti = param_input!(v, :preset_name_in, "", txt -> begin
      nm = strip(txt)
      isempty(nm) || save_preset!(v, nm)
      v.parts[:adding_preset] = false
    end; placeholder="Preset name…")
    save_btn = toolbar_btn(v, :preset_commit, "Save"; on=true, act=e -> begin
      nm = strip(ti.text)
      isempty(nm) || save_preset!(v, nm)
      v.parts[:adding_preset] = false
    end)
    return Column(width(grow=GROW), child_gap=6px,
      Row(width(grow=GROW), child_gap=4px, drop, add_btn, rst_btn),
      Row(width(grow=GROW), child_gap=4px, styled_input_box(t, ti), save_btn))
  end

  del_btn = isempty(v.active_preset) ? () :
    (toolbar_btn(v, :preset_del, "×"; tip="Delete preset \"$(v.active_preset)\"",
                 act=e -> delete_preset!(v, v.active_preset)),)
  Row(width(grow=GROW), child_gap=4px, drop, add_btn, del_btn..., rst_btn)
end

params_tab_body(v::ScadView) = begin
  t = theme(v)
  sections = param_sections(v.params)
  rows = Any[]
  isempty(v.params) && push!(rows,
    Box(width(grow=GROW), padding(8px, 16px), Alignment.Center,
        words("No Customizer parameters", 12px, color=t.dim)))

  for (sec, list) in sections
    collapsed = sec in v.collapsed_sections
    hdr = press!(v, (:sec_hdr, sec); act=e -> begin
      collapsed ? delete!(v.collapsed_sections, sec) : push!(v.collapsed_sections, sec)
    end) do hov
      Row(width(grow=GROW), height(24px), padding(4px, 0px), radius(5px), child_gap=5px, Alignment.Center,
          background(hov ? t.hover : CLEAR),
        Glyph(collapsed ? "chevron-right" : "chevron-down", size=10px, color=t.dim),
        words(sec, 11.5px, color=t.text, weight="Semibold"))
    end
    push!(rows, hdr)
    if !collapsed
      for p in list
        push!(rows, param_row(v, p))
      end
    end
  end

  footer = (!v.readonly && !isempty(v.overrides)) ?
    (Box(width(grow=GROW), height(1px), background(Ink.faded(t.line, 0.7))),
     press!(v, :write_scad_btn; tip="Patch current values into .scad defaults", act=e -> apply_to_scad!(v)) do hov
       Row(width(grow=GROW), height(28px), radius(6px), justify=Alignment.Center, Alignment.Center,
           background(hov ? Ink.mixed(t.accent, t.text, 0.12) : t.accent),
         words("Write defaults to .scad", 12px, color=t.on_accent, weight="Medium"))
     end) : ()

  Column(width(grow=GROW), height(grow=GROW), child_gap=8px, Alignment.Start,
    preset_bar(v),
    Scroll(width(grow=GROW), height(grow=GROW), key=:params_scroll, scrollbar=ScrollbarMode.hover,
      Column(width(grow=GROW), child_gap=10px, padding(0px, 2px), Alignment.Start, rows...)),
    footer...)
end

console_tab_body(v::ScadView) = begin
  t = theme(v)
  msgs = copy(v.result.messages)
  if !isempty(v.result.problem) && !any(m -> m.kind == :error, msgs)
    push!(msgs, ScadMessage(kind=:error, text=v.result.problem))
  end
  rows = Any[]
  if isempty(msgs)
    push!(rows, Box(width(grow=GROW), padding(8px, 16px), Alignment.Center,
                    words("No console messages", 12px, color=t.dim)))
  else
    for (i, m) in enumerate(msgs)
      col = m.kind == :error ? colorant"rgb(220,82,74)" :
            m.kind == :warning ? colorant"rgb(218,162,48)" : t.dim
      tag = m.kind == :error ? "ERR" : m.kind == :warning ? "WARN" : "ECHO"
      loc = m.line > 0 ? "$(isempty(m.file) ? "" : basename(m.file)):$(m.line)" : ""
      row_ui = press!(v, (:msg, i); tip=m.line > 0 ? "Jump to $loc" : "",
                      act=e -> m.line > 0 && jump_to_line!(v, m.file, m.line)) do hov
        Column(width(grow=GROW), padding(7px, 6px), radius(6px), child_gap=3px, Alignment.Start,
               background(hov && m.line > 0 ? t.hover : Ink.mixed(t.surface, colorant"black", dark(t) ? 0.16 : 0.025)),
               border(1px, :solid, Ink.faded(col, 0.35)),
          Row(width(grow=GROW), child_gap=6px, Alignment.Center,
            words(tag, 10px, color=col, weight="Semibold"),
            Box(width(grow=GROW)),
            (isempty(loc) ? () : (words(loc, 10px, color=t.dim),))...),
          Text(m.text, size=11.5px, color=t.text))
      end
      push!(rows, row_ui)
    end
  end
  Scroll(width(grow=GROW), height(grow=GROW), key=:console_scroll, scrollbar=ScrollbarMode.hover,
    Column(width(grow=GROW), child_gap=6px, padding(0px, 2px), Alignment.Start, rows...))
end

sidebar_panel(v::ScadView) = begin
  is_sidebar_open(v) || return ()
  t = theme(v)
  mod_n = modified_count(v)
  diag_n = diag_badge_count(v)
  has_err = !isempty(v.result.problem) || any(m -> m.kind == :error, v.result.messages)

  tab_btn(sym, lbl, badge, err) = press!(v, (:sb_tab, sym); act=e -> (v.sidebar_tab = sym)) do hov
    on = v.sidebar_tab == sym
    Row(width(grow=GROW), height(26px), radius(6px), child_gap=5px, justify=Alignment.Center, Alignment.Center,
        background(on ? t.select : hov ? t.hover : CLEAR),
      words(lbl, 12px, color=on ? t.text : t.dim, weight=on ? "Semibold" : "Medium"),
      (badge > 0 ? (Box(height(15px), padding(5px, 0px), radius(8px),
                        background(err ? colorant"rgb(215,78,70)" : t.accent),
                        words(string(badge), 10px, color=colorant"white", weight="Semibold")),) : ())...)
  end

  body = v.sidebar_tab == :console ? console_tab_body(v) : params_tab_body(v)
  (card!(v, :sidebar) do
    Column(width(SIDEBAR_W), height(grow=GROW), padding(10px), child_gap=10px, Alignment.Start,
           panel_look(t, panel_round(v))...,
      Row(width(grow=GROW), child_gap=4px,
        tab_btn(:params, "Parameters", mod_n, false),
        tab_btn(:console, "Console", diag_n, has_err)),
      Box(width(grow=GROW), height(1px), background(Ink.faded(t.line, 0.7))),
      body)
  end,)
end

describe(v::ScadView) = begin
  flush_blurred_input!(v)
  if !v.loaded
    load!(v)
  else
    refresh_if_changed!(v)
    if v.result.compiling || isempty(v.result.key)
      tick!(v; debounce = v.result.waiting ? 0.15 : 0.0)
    end
  end
  t = theme(v)
  canvas = part!(() -> ScadCanvas(of=v), v, :canvas)
  gap = panel_gap(v)

  if v.fill
    Stack(width(grow=GROW), height(grow=GROW),
      canvas,
      Column(width(grow=GROW), height(grow=GROW), padding(gap), child_gap=gap, Alignment.Start,
        top_bar(v),
        Row(width(grow=GROW), height(grow=GROW), Alignment.Start, child_gap=gap,
          Column(width(grow=GROW), height(grow=GROW), Alignment.Start,
            Box(height(grow=GROW)),
            section_cut_bar(v)...,
            Box(height(32px))),
          sidebar_panel(v)...)))
  else
    Box(width(grow=GROW), height(v.height), radius(8px), border(1px, :solid, t.line),
      Stack(width(grow=GROW), height(grow=GROW),
        canvas,
        Column(width(grow=GROW), height(grow=GROW), padding(8px), child_gap=6px, Alignment.Start,
          Row(width(grow=GROW), justify=Alignment.End, compact_bar(v)),
          Row(width(grow=GROW), height(grow=GROW), Alignment.Start, child_gap=6px,
            Box(width(grow=GROW), height(grow=GROW)),
            sidebar_panel(v)...))))
  end
end

# --- Viewport mouse, scroll, pinch, and keyboard interaction -----------------

local_spot(v::ScadView, pos) = begin
  a = get(v.parts, :area, (0.0, 0.0, 640.0, 480.0))
  (num(pos[1]) - a[1], num(pos[2]) - a[2])
end

held_keys(w) = Sys.isapple() ?
  (Keys.cmd in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.ctrl in w.keys) :
  (Keys.ctrl in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.cmd in w.keys)

onkey(v::ScadView, e::KeyPress{Keys.mouse_left}) = begin
  _, shft, opt, _ = held_keys(e.window)
  # In a page, a click with ⌥ held is the page's. One with ⌘ held turns the model too.
  !v.fill && opt && return nothing
  focus(v)
  at = local_spot(v, e.window.mouse)
  now = time()
  last_t = get(v.parts, :clicked, 0.0)
  last_at = get(v.parts, :clicked_at, (-99.0, -99.0))
  twice = now - last_t < 0.4 && hypot(at[1] - last_at[1], at[2] - last_at[2]) < 5.0
  v.parts[:clicked] = twice ? 0.0 : now
  v.parts[:clicked_at] = at
  twice && return (fit_camera!(v); handled)
  kind = v.is2d ? :pan2d : (shft ? :pan : :orbit)
  v.drag = ScadDrag(kind, at, v.eye.target)
  handled
end

onkey(v::ScadView, e::KeyRelease{Keys.mouse_left}) = (v.drag = nothing; handled)

onkey(v::ScadView, e::KeyPress{Keys.mouse_right}) = begin
  focus(v)
  at = local_spot(v, e.window.mouse)
  v.drag = ScadDrag(v.is2d ? :pan2d : :pan, at, v.eye.target)
  v.parts[:right_at] = (at, v.eye)
  handled
end
# A press that came up where it went down is a click, and shows the menu
onkey(v::ScadView, e::KeyRelease{Keys.mouse_right}) = begin
  v.drag = nothing
  from, eye = pop!(v.parts, :right_at, (nothing, v.eye))
  at = local_spot(v, e.window.mouse)
  (from === nothing || hypot(at[1] - from[1], at[2] - from[2]) >= 4) && return handled
  v.eye = eye
  right_click!(v, e.window)
end

onkey(v::ScadView, e::KeyPress{Keys.mouse_middle}) = begin
  focus(v)
  at = local_spot(v, e.window.mouse)
  v.drag = ScadDrag(v.is2d ? :pan2d : :pan, at, v.eye.target)
  handled
end
onkey(v::ScadView, e::KeyRelease{Keys.mouse_middle}) = (v.drag = nothing; handled)

onmouse(v::ScadView, e::MouseMove) = begin
  d = v.drag
  d === nothing && return nothing
  held_any = Keys.mouse_left in e.window.keys || Keys.mouse_right in e.window.keys || Keys.mouse_middle in e.window.keys
  if !held_any
    v.drag = nothing
    return nothing
  end
  at = local_spot(v, e.position)
  by = (at[1] - d.at[1], at[2] - d.at[2])
  sz = canvas_size(v)
  if d.kind == :pan2d
    v.pan2d = (v.pan2d[1] + by[1], v.pan2d[2] + by[2])
  elseif d.kind == :orbit
    v.eye = Scenes.turned(v.eye, sz, -0.4 * by[1], 0.4 * by[2], d.pivot)
  elseif d.kind == :pan
    v.eye = Scenes.moved(v.eye, sz, by, d.pivot)
  end
  d.at = at
  handled
end

onscroll(v::ScadView, e::MouseScroll) = begin
  !v.fill && !((Sys.isapple() ? Keys.cmd : Keys.ctrl) in e.window.keys) && return nothing
  dy = num(e.delta[2])
  factor = exp(dy / (e.wheel ? 6.0 : 60.0))
  if v.is2d
    v.zoom2d = clamp(v.zoom2d * factor, 0.1, 40.0)
  else
    v.eye = Scenes.nearer(v.eye, canvas_size(v), factor, v.eye.target)
  end
  handled
end

onpinch(v::ScadView, e::Pinch) = begin
  if v.is2d
    v.zoom2d = clamp(v.zoom2d * Float64(e.scale), 0.1, 40.0)
  else
    v.eye = Scenes.nearer(v.eye, canvas_size(v), Float64(e.scale), v.eye.target)
  end
  handled
end

onkey(v::ScadView, e::KeyPress{Keys.enter}) = begin
  commits = get(v.parts, :input_commits, nothing)
  if commits !== nothing && haskey(commits, e.window.focus)
    ti = e.window.focus
    delete!(v.parts, :last_focused_input)
    commits[ti](ti.text)
    focus(v)
    return handled
  end
  nothing
end

onkey(v::ScadView, e::KeyPress{Keys.s}) =
  !v.readonly && held_keys(e.window) == (true, false, false, false) ? (save!(v); handled) : nothing

onkey(v::ScadView, e::KeyPress{Keys.z}) = begin
  v.readonly && return nothing
  hk = held_keys(e.window)
  hk == (true, false, false, false) ? (undo!(v); handled) :
  hk == (true, true, false, false) ? (redo!(v); handled) : nothing
end

onkey(v::ScadView, e::KeyPress{Keys.y}) =
  !Sys.isapple() && !v.readonly && held_keys(e.window) == (true, false, false, false) ? (redo!(v); handled) : nothing

ontype(v::ScadView, e::Typed) = begin
  e.window.focus === v || return nothing
  (Keys.cmd in e.window.keys || Keys.ctrl in e.window.keys) && return nothing
  if lowercase(e.char) == 'f'
    fit_camera!(v)
    return handled
  end
  nothing
end
