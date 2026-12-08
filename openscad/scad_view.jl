# OpenSCAD integration in Ladder: `.scad` file view, Abstraction Ladder hooks,
# Markdown `scad` / `openscad` fenced blocks, sheet & sum bindings, tables, HTML
# export, and command palette actions.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/MiniFB.jl" Keys
@use "github.com/jkroso/UI.jl" SemanticUI Box width Alignment px describe window_of with_theme
@use "github.com/jkroso/Units.jl" => Units
@use Base64: base64encode
@use "./customizer" ScadParam parse_customizer scad_literal coerce_param param_sections
@use "./mesh" ScadStats read_mesh
@use "./view" => Scads
@use "../html_runtime" wrap_live
@use "../html_ui" mesh_html_from_scad
@use "../blocks/sheet" shown name_values
@use "../blocks/json_view" file_level!
@use "../blocks/result_block" page_sums
@use "../blocks/live_view" MODEL_HEIGHT
@use "../code/givers" page_given
@use "../page/page_extras" save_panel
@use "../agent/window" WINDOW_ROUND agent_shows page_card_round
@use "../code/levels_view" page_levels
@use "../window/fill_view" zooming
@use "../base" exports...
@use "../additions" exports...

export SCAD, OPENSCAD, ScadFile, ScadBlock, scad_part, scads, unsaved_scads,
       close_scads!, leave_scad!, scad_values, scad_given!, substitute_scad,
       scad_param_rows, scad_metric_rows, scad_tables!, scad_names, scad_outline,
       scad_html, new_openscad_model!, active_scad, export_openscad_stl!,
       export_openscad_3mf!, SCAD_STARTER

const SCAD = "scad"
const OPENSCAD = "openscad"
const ScadFile = Union{FS.File{:scad},FS.File{:SCAD}}

const SCAD_STARTER = String[
  "/* [Dimensions] */",
  "width = 40; // [10:1:120]",
  "depth = 30; // [10:1:120]",
  "height = 20; // [5:1:80]",
  "corner_radius = 4; // [0:0.5:15]",
  "\$fn = 32;",
  "",
  "hull() {",
  "  for (x = [corner_radius, width - corner_radius], y = [corner_radius, depth - corner_radius])",
  "    translate([x, y, 0]) cylinder(r=corner_radius, h=height);",
  "}",
]

const SCAD_PLACEHOLDER_RE = r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}"

"Find the enclosing `Editor` for `node`, or `nothing` when detached."
scad_editor(node) = begin
  n = node
  while n !== nothing
    n isa Editor && return n
    n = n isa SemanticUI ? getfield(n, :parent) : nothing
  end
  nothing
end

"True when two file paths refer to the same `.scad` file."
same_scad_path(a::AbstractString, b::AbstractString) = begin
  (isempty(a) || isempty(b)) && return false
  a == b && return true
  !isabspath(a) && basename(a) == basename(b) && return true
  pa = ispath(a) ? realpath(a) : abspath(a)
  pb = ispath(b) ? realpath(b) : abspath(b)
  pa == pb
end

"Resolve a diagnostic file path relative to `v.cwd` or `v.path`."
resolve_scad_file(v::Scads.ScadView, file::AbstractString) = begin
  isempty(file) && return ""
  isfile(file) && return abspath(file)
  if !isempty(v.cwd)
    cand = joinpath(v.cwd, file)
    isfile(cand) && return abspath(cand)
  end
  if !isempty(v.path)
    cand = joinpath(dirname(abspath(v.path)), file)
    isfile(cand) && return abspath(cand)
  end
  ""
end

# --- .scad file view & Abstraction Ladder hooks ------------------------------

"Cached `Scads.ScadView` for the `.scad` file at `path` in editor `e`."
scad_part(e, path) = node!(() -> Scads.load!(Scads.ScadView(path=String(path))), e, (:scad, String(path)))

has_file_view(::ScadFile) = true
file_view_label(::ScadFile) = "the model"
entry_icon(::ScadFile) = "box"
page_view(e, o::ScadFile) = scad_part(e, string(o.path))
page_fills(e, ::ScadFile) = true
page_covers(e, ::ScadFile) = true
crumb_in_page(e, ::ScadFile) = true
page_edited(e, o::ScadFile) = begin
  v = get(e.nodes, (:scad, string(o.path)), nothing)
  v isa Scads.ScadView && Scads.edited(v)
end

"The OpenSCAD file views currently open in the window of `e`."
scads(e) = Scads.ScadView[v for (key, v) in e.nodes
                          if key isa Tuple && length(key) == 2 && key[1] === :scad && v isa Scads.ScadView]

"The OpenSCAD file views of `e` that have unsaved Customizer edits."
unsaved_scads(e) = filter(Scads.edited, scads(e))

"Release an unmodified `.scad` view when leaving its file, keeping unsaved edits alive."
leave_scad!(e, path) = begin
  isempty(path) && return nothing
  key = (:scad, String(path))
  v = get(e.nodes, key, nothing)
  (v isa Scads.ScadView && !Scads.edited(v)) || return nothing
  Scads.close!(v)
  delete!(e.nodes, key)
  nothing
end

"Close every OpenSCAD view (standalone files and inline blocks) when the window closes."
close_scads!(e) = begin
  for v in scads(e)
    Scads.close!(v)
    delete!(e.nodes, (:scad, v.path))
  end
  reg = get(e.nodes, :block_registry, nothing)
  if reg !== nothing
    for (_, _, node) in reg
      node isa ScadBlock && node.view !== nothing && Scads.close!(node.view)
    end
  end
  nothing
end

reload_file_view!(e, o::ScadFile) = begin
  v = get(e.nodes, (:scad, string(o.path)), nothing)
  v isa Scads.ScadView && Scads.refresh_if_changed!(v; force=true)
  nothing
end

leave_file_view!(e, o::ScadFile) = leave_scad!(e, string(o.path))

page_undo!(e, o::ScadFile, again::Bool) = begin
  v = get(e.nodes, (:scad, string(o.path)), nothing)
  v isa Scads.ScadView || return false
  again ? Scads.redo!(v) : Scads.undo!(v)
  true
end

"Create or reuse a readonly `ScadView` inside a `Breadcrumb` or `view` block."
scad_preview(l::Breadcrumb, path::AbstractString) = begin
  p = String(path)
  v = l.viewer
  (v isa Scads.ScadView && v.path == p) && return v
  hush!(l)
  l.viewer = own!(l, Scads.load!(Scads.ScadView(path=p, readonly=true, fill=false, height=MODEL_HEIGHT)))
end

file_preview(l, o::ScadFile, note) = begin
  path = string(o.path)
  isfile(path) || return nothing
  v = scad_preview(l, path)
  np = length(v.params)
  if v.stats.triangles > 0
    s = v.stats.size
    dims = "$(round(s[1], digits=1))×$(round(s[2], digits=1))×$(round(s[3], digits=1)) mm"
    note(np > 0 ? "$np parameter$(np == 1 ? "" : "s") · $dims" : dims)
  elseif np > 0
    note("$np parameter$(np == 1 ? "" : "s")")
  else
    note("OpenSCAD model")
  end
  scad_editor(l) === nothing ? v : fillable(l, (:node, v), v, wide=:grow)
end

# --- ScadView chrome & host callbacks ----------------------------------------

Scads.file_part(v::Scads.ScadView, room, ground) = begin
  e = scad_editor(v)
  e !== nothing && crumb_in_page(e) && return page_crumb(e, room, ground)
  name = isempty(v.path) ? "OpenSCAD" : basename(v.path)
  label(Scads.edited(v) ? name * " — edited" : name, 12.5px, color=colours.dim, weight="Medium")
end

Scads.corner_room(v::Scads.ScadView) =
  (e = scad_editor(v); e !== nothing && crumb_in_page(e) ? bar_corner(e) : 0px)

Scads.button_line(v::Scads.ScadView) =
  (e = scad_editor(v); e !== nothing && crumb_in_page(e) && under_bar(e) == 0px ? TOPBAR_H / 2 : nothing)

Scads.levels_button(v::Scads.ScadView) =
  (e = scad_editor(v); e === nothing ? nothing : page_levels(e, Scads.RIBBON_ROW))

Scads.edge_rounds(v::Scads.ScadView) = begin
  e = scad_editor(v)
  (e !== nothing && crumb_in_page(e)) || return nothing
  agent_shows(e) && return ((l, r) = page_card_round(e); (l, r, r, l))
  e.full_screen ? nothing : ntuple(_ -> WINDOW_ROUND, 4)
end

Scads.jump_to_line!(v::Scads.ScadView, file::AbstractString, line::Int) = begin
  e = scad_editor(v)
  (e === nothing || line <= 0) && return nothing
  if v.in_page
    if isempty(file) && v.parent isa ScadBlock && v.parent.first > 0
      b = e.buf
      ln = clamp(v.parent.first + line, 1, max(1, length(b.lines)))
      b.caret = b.anchor = (ln, 0)
      hold!(e, max(1, ln - 3), 0px)
      touch!(e)
    end
    return nothing
  end
  if isempty(file) || same_scad_path(file, v.path)
    file_level!(e, :text)
    b = e.buf
    ln = clamp(line, 1, max(1, length(b.lines)))
    b.caret = b.anchor = (ln, 0)
    hold!(e, max(1, ln - 3), 0px)
    touch!(e)
    return nothing
  end
  target = resolve_scad_file(v, file)
  if !isempty(target)
    open!(e, target)
    file_level!(e, :text)
    b = e.buf
    ln = clamp(line, 1, max(1, length(b.lines)))
    b.caret = b.anchor = (ln, 0)
    hold!(e, max(1, ln - 3), 0px)
    touch!(e)
  end
  nothing
end

Scads.choose_export_path(v::Scads.ScadView, ext::AbstractString, name::AbstractString) = begin
  e = scad_editor(v)
  w = e === nothing ? window_of(v) : window_of(e)
  (e !== nothing && w !== nothing && Sys.isapple() && !isempty(w.glfw)) || return nothing
  dest = save_panel(e, String(name))
  w.keys = Keys(0)
  dest
end

# --- Markdown fenced blocks (`scad` & `openscad`) ----------------------------

"Inline OpenSCAD fenced code block (` ```scad ` / ` ```openscad `) in a Markdown page."
@def mutable struct ScadBlock <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  raw_code::String = ""
  raw_params::Vector{ScadParam} = ScadParam[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
  view::Union{Nothing,Scads.ScadView} = nothing
  given::Dict{String,Any} = Dict{String,Any}()
  asked::Float64 = 0.0
end

"Convert a Ladder sheet/sum value into an OpenSCAD-friendly Julia value (lengths in mm)."
scad_value(x::Bool) = x
scad_value(x::Integer) = Int(x)
scad_value(x::Real) = Float64(x)
scad_value(x::AbstractString) = String(x)
scad_value(x::AbstractVector) = [scad_value(v) for v in x]
scad_value(x::Units.Unit) = try
  dims = Units.dimensions(typeof(x))
  if length(dims) == 1 && Units.unwrap(dims[1]) <: Units.Length && Units.power(dims[1]) == 1
    Float64(convert(Units.mm, x).value)
  else
    Float64(x.value)
  end
catch
  String(shown(x))
end
scad_value(x) = String(shown(x))

"Format a value for `\${name}` text substitution inside OpenSCAD source."
scad_sub_text(v::AbstractString) = String(v)
scad_sub_text(v) = scad_literal(scad_value(v))

"All `\${name}` placeholder names referenced in `code`."
scad_wanted(code::AbstractString) =
  Set{String}(String(m.captures[1]) for m in eachmatch(SCAD_PLACEHOLDER_RE, code))

"Substitute `\${name}` placeholders in OpenSCAD `code` using values from `given`."
substitute_scad(code::AbstractString, given::AbstractDict) = begin
  isempty(given) && return String(code)
  replace(String(code), SCAD_PLACEHOLDER_RE => m -> begin
    key = String(m[3:end-1])
    if haskey(given, key)
      scad_sub_text(given[key])
    elseif haskey(given, Symbol(key))
      scad_sub_text(given[Symbol(key)])
    else
      m
    end
  end)
end

"Collect values of `wanted` names from page sums and sheets above line `upto`."
scad_values(e, wanted, upto::Int=typemax(Int)) = begin
  out = Dict{String,Any}()
  isempty(wanted) && return out
  for (k, x) in page_sums(e)
    ks = String(k)
    ks in wanted && (out[ks] = scad_value(x))
  end
  rows = page_given(e, upto; sums=true)
  if !isempty(rows)
    for (k, x) in name_values(collect(rows))
      ks = String(k)
      ks in wanted && !haskey(out, ks) && (out[ks] = scad_value(x))
    end
  end
  out
end

"Ensure `b.view` exists and is owned by `b`."
scad_block_view!(b::ScadBlock, e=nothing) = begin
  v = b.view
  if v === nothing
    dir = e === nothing ? "" : docdir(e)
    v = Scads.ScadView(code=substitute_scad(b.raw_code, b.given), cwd=dir,
                       in_page=true, fill=false, height=MODEL_HEIGHT)
    b.view = own!(b, v)
  end
  v
end

"Sync `\${name}` placeholders and matching Customizer parameters on `b` from the page."
scad_given!(b::ScadBlock, e) = begin
  v = scad_block_view!(b, e)
  wanted = scad_wanted(b.raw_code)
  for p in b.raw_params
    push!(wanted, p.name)
  end
  if isempty(wanted)
    b.given = Dict{String,Any}()
  elseif b.asked == 0.0 || time() - b.asked >= 1.0
    b.asked = time()
    b.given = scad_values(e, wanted, b.first > 0 ? b.first : typemax(Int))
  end
  sub_code = substitute_scad(b.raw_code, b.given)
  changed = false
  if v.code != sub_code
    v.code = sub_code
    v.params = parse_customizer(v.code)
    changed = true
  end
  param_given = Dict{String,Any}()
  for p in v.params
    haskey(b.given, p.name) && (param_given[p.name] = coerce_param(p, b.given[p.name]))
  end
  if v.page_given != param_given
    v.page_given = param_given
    changed = true
  end
  if !v.loaded
    Scads.load!(v)
  elseif changed
    Scads.tick!(v; debounce=0.0)
  end
  v
end

reread!(b::ScadBlock, lines) = begin
  b.lines = String.(lines)
  b.raw_code = join(b.lines, "\n")
  b.raw_params = parse_customizer(b.raw_code)
  b.asked = 0.0
  v = b.view
  if v !== nothing
    sub = substitute_scad(b.raw_code, b.given)
    if v.code != sub
      v.code = sub
      v.params = parse_customizer(v.code)
      v.loaded = true
      Scads.tick!(v; debounce=0.15)
    end
  end
  b
end

block_tick!(b::ScadBlock) = begin
  v = b.view
  v !== nothing && v.loaded && v.result.compiling && Scads.tick!(v; debounce=0.0)
  b
end

describe(b::ScadBlock) = begin
  e = scad_editor(b)
  v = scad_block_view!(b, e)
  if e !== nothing
    v.cwd = docdir(e)
    scad_given!(b, e)
  elseif !v.loaded
    Scads.load!(v)
  end
  t = component_theme(e === nothing ? 1.0 : e.zoom)
  with_theme(t) do
    inner = e === nothing ? v : fillable(b, (:node, v), v, wide=:grow)
    Box(width(grow=grow), Alignment.Start, inner)
  end
end

# --- Tables, names, outline, and HTML export ---------------------------------

param_display(val) = val isa AbstractString ? String(val) : scad_literal(val)

"Format Customizer parameters as a Ladder table (`Parameter`, `Section`, `Value`, `Type`, `Description`)."
scad_param_rows(params::Vector{ScadParam}, overrides::AbstractDict=Dict{String,Any}()) = begin
  rows = Vector{String}[["Parameter", "Section", "Value", "Type", "Description"]]
  for p in params
    val = haskey(overrides, p.name) ? coerce_param(p, overrides[p.name]) : p.default
    push!(rows, String[p.name, p.section, param_display(val), string(p.kind), p.description])
  end
  rows
end
scad_param_rows(code::AbstractString, overrides::AbstractDict=Dict{String,Any}()) =
  scad_param_rows(parse_customizer(String(code)), overrides)
scad_param_rows(v::Scads.ScadView) =
  scad_param_rows(v.params, Scads.effective_overrides(v))

"Format compiled mesh statistics as a Ladder table (`Metric`, `Value`)."
scad_metric_rows(stats::ScadStats) = begin
  rows = Vector{String}[["Metric", "Value"]]
  stats.triangles <= 0 && return rows
  push!(rows, ["width_mm", string(round(stats.size[1], digits=2))])
  push!(rows, ["depth_mm", string(round(stats.size[2], digits=2))])
  push!(rows, ["height_mm", string(round(stats.size[3], digits=2))])
  push!(rows, ["triangles", string(stats.triangles)])
  push!(rows, ["volume_cm3", string(round(stats.volume_cm3, digits=3))])
  push!(rows, ["manifold", stats.manifold ? "true" : "false"])
  rows
end
scad_metric_rows(v::Scads.ScadView) = scad_metric_rows(v.stats)

"Find a live `ScadBlock` on `e` opening at line `i`, or `nothing`."
scad_block_at(e, i::Int) = begin
  reg = get(e.nodes, :block_registry, nothing)
  reg === nothing && return nothing
  for (lang, path, node) in reg
    path == e.buf.path && (lang == SCAD || lang == OPENSCAD) && node isa ScadBlock && node.first == i && return node
  end
  nothing
end

"Find the `n`th live `ScadBlock` on `e`, or `nothing`."
scad_block_n(e, n::Int) = begin
  for lang in (SCAD, OPENSCAD)
    node = get(e.nodes, (:block, lang, e.buf.path, n), nothing)
    node isa ScadBlock && return node
  end
  nothing
end

scad_tables!(e, i::Int, t::Int, under::AbstractString, out) = begin
  blk = scad_block_at(e, i)
  v = blk === nothing ? nothing : blk.view
  prows = v !== nothing ? scad_param_rows(v) : scad_param_rows(join(e.buf.lines[i+1:t-1], "\n"))
  if length(prows) > 1
    push!(out, (first=i, last=t, under=isempty(under) ? "parameters" : String(under) * " parameters",
                rows=prows, headed=true, ranged=false))
  end
  if v !== nothing && v.stats.triangles > 0
    mrows = scad_metric_rows(v.stats)
    length(mrows) > 1 && push!(out, (first=i, last=t, under=isempty(under) ? "metrics" : String(under) * " metrics",
                                     rows=mrows, headed=true, ranged=false))
  end
  nothing
end

"Expose `(parameters = N, sections = M)` (plus compiled dimensions when available) to page sheets and sums."
scad_names(lines; stats::Union{Nothing,ScadStats}=nothing) = begin
  code = lines isa AbstractString ? String(lines) : join(lines, "\n")
  params = parse_customizer(code)
  secs = length(param_sections(params))
  parts = ["parameters = $(length(params))", "sections = $secs"]
  if stats !== nothing && stats.triangles > 0
    push!(parts, "width_mm = $(round(stats.size[1], digits=2))")
    push!(parts, "depth_mm = $(round(stats.size[2], digits=2))")
    push!(parts, "height_mm = $(round(stats.size[3], digits=2))")
    push!(parts, "triangles = $(stats.triangles)")
    push!(parts, "volume_cm3 = $(round(stats.volume_cm3, digits=3))")
  end
  [("model", "(" * join(parts, ", ") * ")")]
end

"Find the `n`th live `ScadBlock` on `e` matching `lines`, falling back to `scad_block_n`."
scad_block_match(e, lines, n::Int) = begin
  code = lines isa AbstractString ? String(lines) : join(lines, "\n")
  for lang in (SCAD, OPENSCAD)
    node = get(e.nodes, (:block, lang, e.buf.path, n), nothing)
    node isa ScadBlock && node.raw_code == code && return node
  end
  scad_block_n(e, n)
end

scad_block_names(e, lines, n::Int) = begin
  blk = scad_block_match(e, lines, n)
  v = blk === nothing ? nothing : blk.view
  scad_names(lines; stats = v === nothing ? nothing : v.stats)
end

scad_block_names_version(e, n::Int) = begin
  b1 = get(e.nodes, (:block, SCAD, e.buf.path, n), nothing)
  b2 = get(e.nodes, (:block, OPENSCAD, e.buf.path, n), nothing)
  v1 = (b1 isa ScadBlock && b1.view !== nothing) ? UInt(b1.view.mesh_version) : UInt(0)
  v2 = (b2 isa ScadBlock && b2.view !== nothing) ? UInt(b2.view.mesh_version) : UInt(0)
  (v1 == 0 && v2 == 0) ? UInt(0) : hash((v1, v2))
end

"Sidebar outline entry for an OpenSCAD fenced block."
scad_outline(lines::Vector{String}, i::Int, close::Int) = begin
  body = i < close ? lines[i+1:close-1] : String[]
  heading = "OpenSCAD model"
  idx = findfirst(l -> !isempty(strip(l)), body)
  if idx !== nothing
    l = strip(body[idx])
    m_sec = match(r"^/\*\s*\[([^\]]+)\]\s*\*/$", l)
    m_cmt = match(r"^//\s*(.+)$", l)
    if m_sec !== nothing && !isempty(strip(m_sec[1]))
      heading = String(strip(m_sec[1]))
    elseif m_cmt !== nothing && !isempty(strip(m_cmt[1]))
      heading = String(strip(m_cmt[1]))
    end
  end
  Entry(i, 7, heading, "box", min(close + 1, length(lines)))
end

"Render a `Scads.ScadView` as HTML: inline SVG when 2D, or base64 PNG snapshot when 3D."
scad_html(v::Scads.ScadView; wait_seconds::Float64=5.0) = begin
  if !v.loaded
    Scads.load!(v)
  end
  t0 = time()
  while v.result.compiling && time() - t0 < wait_seconds
    sleep(0.02)
    Scads.tick!(v; debounce=0.0)
  end
  if v.is2d && !isempty(v.loaded_output) && isfile(v.loaded_output)
    svg = read(v.loaded_output, String)
    return wrap_live("panzoom", "<div class=\"ld-pz-view\"><div class=\"ld-pz-inner\"><figure class=\"openscad\">$svg</figure></div></div>")
  end
  png = Scads.scad_snapshot(v)
  meshes = !isempty(v.meshes) ? v.meshes : (!isempty(v.loaded_output) && isfile(v.loaded_output) ? (try read_mesh(v.loaded_output) catch; Any[] end) : Any[])
  if !isempty(meshes)
    title = isempty(v.path) ? "OpenSCAD model" : basename(v.path)
    m3d = mesh_html_from_scad(meshes; title, fallback_png=png)
    m3d === nothing || return "<figure class=\"openscad\">$m3d</figure>"
  end
  png === nothing && return nothing
  "<figure class=\"openscad\"><img src=\"data:image/png;base64,$(base64encode(png))\" alt=\"OpenSCAD model\" style=\"max-width:100%\"></figure>"
end

scad_html(e, b::ScadBlock; wait_seconds::Float64=5.0) = begin
  v = scad_block_view!(b, e)
  e === nothing || (v.cwd = docdir(e); scad_given!(b, e))
  scad_html(v; wait_seconds=wait_seconds)
end

block_name(::Type{ScadBlock}) = "OpenSCAD model"
block_icon(::Type{ScadBlock}) = "box"
block_insert(::Type{ScadBlock}) = ("OpenSCAD model", ["```$SCAD"; SCAD_STARTER; "```"], (2, 0))
block_safe(::Type{ScadBlock}) = true
block_make(::Type{ScadBlock}, n::Int) = ScadBlock(n=n)
block_outline(::Type{ScadBlock}, lines::Vector{String}, i::Int, close::Int) = scad_outline(lines, i, close)
block_table_kind(::Type{ScadBlock}) = "OpenSCAD model"
block_tables!(::Type{ScadBlock}, e, i::Int, t::Int, under::AbstractString, out) = scad_tables!(e, i, t, under, out)
block_names(::Type{ScadBlock}, lines) = scad_names(lines)
block_names(::Type{ScadBlock}, e, lines, n::Int) = scad_block_names(e, lines, n)
block_names_version(::Type{ScadBlock}, e, n::Int) = scad_block_names_version(e, n)
block_html(e, b::ScadBlock) = scad_html(e, b)
own_button(::ScadBlock) = true

# --- Commands ----------------------------------------------------------------

"Make a new `.scad` file beside the page, with a parametric starter model, and open it."
new_openscad_model!(e, name::String="model") = begin
  clean = strip(name)
  isempty(clean) && (clean = "model")
  file = endswith(lowercase(clean), ".scad") ? clean : clean * ".scad"
  path = joinpath(docdir(e), file)
  isfile(path) || write(path, join(SCAD_STARTER, "\n") * "\n")
  open!(e, path)
  path
end

"The OpenSCAD model currently shown in `e`, zoomed, or containing the caret."
active_scad(e) = begin
  o = page_object(e)
  o isa ScadFile && return get(e.nodes, (:scad, string(o.path)), nothing)
  z = zooming(e)
  z !== nothing && z.what isa Tuple && z.what[1] == :node && z.what[2] isa Scads.ScadView && return z.what[2]
  reg = get(e.nodes, :block_registry, nothing)
  reg === nothing && return nothing
  line = e.buf.caret[1]
  for (lang, path, node) in reg
    (path == e.buf.path && (lang == SCAD || lang == OPENSCAD) && node isa ScadBlock) || continue
    node.first <= line <= node.last && return node.view
  end
  nothing
end

export_scad_command!(e, ext::String; dest=nothing) = begin
  v = active_scad(e)
  v === nothing && return nothing
  if dest === nothing
    stem = isempty(v.path) ? (isempty(e.buf.path) ? "model" : splitext(basename(e.buf.path))[1]) : splitext(basename(v.path))[1]
    dest = Scads.choose_export_path(v, ext, "$stem.$ext")
    (dest === nothing || isempty(dest)) && return nothing
  end
  res = Scads.export_scad!(v, dest)
  w = window_of(e)
  if res.ok
    news!(:scad_export, "Exported the OpenSCAD model", basename(res.path); in_window=w)
    res.path
  else
    toast!(:scad_export, "The OpenSCAD model wasn't exported", res.problem; in_window=w)
    nothing
  end
end

"Export the active OpenSCAD model as an STL file."
export_openscad_stl!(e) = export_scad_command!(e, "stl")
"Export the active OpenSCAD model as a 3MF file."
export_openscad_3mf!(e) = export_scad_command!(e, "3mf")

works_here(e, ::Val{:export_openscad_stl}) = active_scad(e) !== nothing
works_here(e, ::Val{:export_openscad_3mf}) = active_scad(e) !== nothing

# --- Registration (top-level & __init__ for Kip .ji survival) ----------------

register_scad!() = begin
  BLOCKS[SCAD] = ScadBlock
  BLOCKS[OPENSCAD] = ScadBlock
  for icon in ("box", "box-arrow-up", "sliders", "terminal", "arrow-counterclockwise",
               "arrow-clockwise", "save", "x-lg", "chevron-down", "chevron-right")
    icon in BLOCK_ICONS || push!(BLOCK_ICONS, icon)
  end
  add_command!(new_openscad_model!, title="Make a new OpenSCAD model (.scad) and open it")
  add_command!(export_openscad_stl!, title="Export the OpenSCAD model as STL (.stl)")
  add_command!(export_openscad_3mf!, title="Export the OpenSCAD model as 3MF (.3mf)")
  nothing
end

register_scad!()
__init__() = register_scad!()
