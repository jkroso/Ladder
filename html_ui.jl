# Recursive HTML serializer for UI.jl components, 3D meshes (WebGL2 orbit viewer),
# and custom SemanticUI / file-defined blocks.

@use "github.com/jkroso/UI.jl" Checkbox Toggle RadioGroup Dropdown Slider ColorPicker TextInput KeyCombo Tooltip ListTree ItemGroup Inspector STLViewer AudioPlayer VideoPlayer AudioRecorder Mermaid Column Row Box Stack Scroll Text Icon Image Shadow SemanticUI GeometricUI describe load! px read_model
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use Base64: base64encode
@use Colors: RGBA, RGB, Colorant
@use "./paths" inside_path relative
@use "./html" escape
@use "./html_runtime" wrap_live need! RawHtml
@use "./cad/scene" => CadScene

export ui_html, mesh_html_from_shapes, mesh_html_from_file, pack_mesh_payload

const MAX_WEBGL_TRIS = 80_000

"CSS colour string from a Colors.Colorant, UI.jl colour wrapper, or string"
css_rgb(c) = begin
  c === nothing && return ""
  c isa AbstractString && return String(c)
  hasfield(typeof(c), :color) && return css_rgb(getfield(c, :color))
  rgba = try RGBA(c) catch; return "" end
  rgba.alpha <= 0.001 && return "transparent"
  r, g, b = round(Int, 255 * clamp(rgba.r, 0, 1)), round(Int, 255 * clamp(rgba.g, 0, 1)), round(Int, 255 * clamp(rgba.b, 0, 1))
  rgba.alpha >= 0.995 ? "#" * join(string(x, base=16, pad=2) for x in (r, g, b)) :
                        "rgba($r,$g,$b,$(round(rgba.alpha, digits=3)))"
end

"Numeric pixel value from a UI.jl length (`Pixel`, `Size`, etc.) or real number"
px_val(x) = x === nothing ? 0.0 : hasfield(typeof(x), :value) ? px_val(getfield(x, :value)) : x isa Real ? Float64(x) : 0.0

"Direct children of a UI.jl node via its linked-list `firstchild`/`nextsibling`"
ui_children(node) = begin
  out = Any[]
  hasfield(typeof(node), :firstchild) || return out
  c = getfield(node, :firstchild)
  while c !== nothing
    push!(out, c)
    c = hasfield(typeof(c), :nextsibling) ? getfield(c, :nextsibling) : nothing
  end
  out
end

"Little-endian Float32 vector encoded as base64 for WebGL2 typed arrays"
f32_b64(v::Vector{Float32}) = base64encode(reinterpret(UInt8, v))

"Center and normalize triangle positions into [-0.85, 0.85] for the WebGL2 orbit camera"
normalize_positions!(pos::Vector{Float32}) = begin
  n = length(pos) ÷ 3
  n == 0 && return (0.0, 0.0, 0.0)
  xmin = ymin = zmin = Inf32
  xmax = ymax = zmax = -Inf32
  @inbounds for i in 0:n-1
    x, y, z = pos[3i+1], pos[3i+2], pos[3i+3]
    x < xmin && (xmin = x); x > xmax && (xmax = x)
    y < ymin && (ymin = y); y > ymax && (ymax = y)
    z < zmin && (zmin = z); z > zmax && (zmax = z)
  end
  cx, cy, cz = (xmin + xmax) / 2f0, (ymin + ymax) / 2f0, (zmin + zmax) / 2f0
  sx, sy, sz = Float64(xmax - xmin), Float64(ymax - ymin), Float64(zmax - zmin)
  span = max(xmax - xmin, ymax - ymin, zmax - zmin, 1f-6)
  inv = 1.65f0 / span
  @inbounds for i in 0:n-1
    pos[3i+1] = (pos[3i+1] - cx) * inv
    pos[3i+2] = (pos[3i+2] - cy) * inv
    pos[3i+3] = (pos[3i+3] - cz) * inv
  end
  (sx, sy, sz)
end

"Build an interactive WebGL2 3D orbit viewer widget from packed Float32 vertex/normal arrays"
pack_mesh_payload(pos::Vector{Float32}, norm::Vector{Float32}, col::Union{Nothing,Vector{Float32}}=nothing;
                  title::AbstractString="", tris::Int=length(pos) ÷ 9, fallback_png=nothing,
                  color=(0.76f0, 0.58f0, 0.38f0), unit::AbstractString="") = begin
  isempty(pos) && return nothing
  dims = normalize_positions!(pos)
  dim_str = join((string(round(d, digits=1)) * unit for d in dims), " × ")
  tri_str = "$(tris) triangles"
  fb = fallback_png === nothing ? "" : "data:image/png;base64," * base64encode(fallback_png)
  bar = "<div class=\"ladder-bar\"><strong style=\"color:var(--ld-ink)\">$(escape(isempty(title) ? "3D Model" : title))</strong>" *
        "<button class=\"ladder-btn ld-mesh-wire\" type=\"button\" style=\"margin-left:auto\">Wireframe</button>" *
        "<button class=\"ladder-btn ld-mesh-reset\" type=\"button\">Reset</button></div>"
  noscript = isempty(fb) ? "" : "<noscript><img src=\"$fb\" alt=\"$(escape(title))\" style=\"width:100%\"></noscript>"
  body = "$bar<canvas></canvas>$noscript<div class=\"ld-mesh-foot\"><span>$tri_str</span><span>$dim_str</span></div>"
  data = Dict{String,Any}("pos" => f32_b64(pos), "norm" => f32_b64(norm), "color" => collect(Float64.(color)))
  col !== nothing && (data["col"] = f32_b64(col))
  isempty(fb) || (data["fallback"] = fb)
  wrap_live("mesh3d", body, data; needs=(:mesh3d,))
end

"Pack `CadScene.Shape` bodies (`.glb` or SolidCraft `.sc`) into a WebGL2 orbit viewer"
mesh_html_from_shapes(shapes, colours=Dict(); title::AbstractString="", fallback_png=nothing, unit::AbstractString="") = begin
  total = sum(s -> length(s.triangles), shapes; init=0)
  total == 0 && return nothing
  stride = max(1, cld(total, MAX_WEBGL_TRIS))
  pos = Float32[]; norm = Float32[]; col = Float32[]
  has_col = !isempty(colours)
  for s in shapes
    c = get(colours, s.name, CadScene.PLAIN)
    r, g, b = Float32(CadScene.screen(c[1])), Float32(CadScene.screen(c[2])), Float32(CadScene.screen(c[3]))
    for ti in 1:stride:length(s.triangles)
      t = s.triangles[ti]
      for k in 1:3
        p = s.points[t[k]]
        n = 3*(ti-1) + k <= length(s.normals) ? s.normals[3*(ti-1) + k] : (0.0, 0.0, 1.0)
        push!(pos, Float32(p[1]), Float32(p[2]), Float32(p[3]))
        push!(norm, Float32(n[1]), Float32(n[2]), Float32(n[3]))
        has_col && push!(col, r, g, b)
      end
    end
  end
  pack_mesh_payload(pos, norm, has_col ? col : nothing; title, tris=total, fallback_png, unit)
end

"""
Pack the model `m`, which UI.jl's `read_model` read from an `.stl` or a `.3mf`
file, into a WebGL2 orbit viewer. UI.jl fits a model in a ball of radius 1, so
this scales it back to the size that its file gives, for the sizes under it.
"""
mesh_html_from_model(m; title::AbstractString="", fallback_png=nothing, unit::AbstractString=" mm") = begin
  total = length(m.normals)
  total == 0 && return nothing
  lo = reduce((a, b) -> min.(a, b), m.corners)
  hi = reduce((a, b) -> max.(a, b), m.corners)
  span = maximum(hi .- lo)
  grow = span > 0 ? Float32(maximum(m.size) / span) : 1f0
  stride = max(1, cld(total, MAX_WEBGL_TRIS))
  pos = Float32[]; norm = Float32[]
  for ti in 1:stride:total
    n = m.normals[ti]
    for k in 1:3
      p = m.corners[3(ti - 1) + k]
      push!(pos, p[1] * grow, p[2] * grow, p[3] * grow)
      push!(norm, n[1], n[2], n[3])
    end
  end
  pack_mesh_payload(pos, norm; title, tris=total, fallback_png, unit)
end

"Read a `.stl`, `.3mf`, or `.glb` file and export it as an interactive WebGL2 orbit viewer"
mesh_html_from_file(path::AbstractString; title::AbstractString=basename(path), fallback_png=nothing) = begin
  isfile(path) || return nothing
  ext = lowercase(splitext(path)[2])
  try
    if ext in (".stl", ".3mf")
      m = read_model(path)
      return m isa AbstractString ? nothing : mesh_html_from_model(m; title, fallback_png)
    elseif ext == ".glb"
      shapes, colours = CadScene.read_glb(read(path))
      return mesh_html_from_shapes(shapes, colours; title, fallback_png)
    end
  catch
  end
  nothing
end

"Detect well-known Ladder page-control bindings from a `ui` block's source code"
page_bind(code::AbstractString) = begin
  occursin("page_theme!", code) && return "theme"
  occursin("page_font!", code) && return "font"
  occursin("page_text_size!", code) && return "size"
  occursin("page_width!", code) && return "width"
  ""
end

"Resolve a relative asset path from editor `e`'s document folder"
resolve_asset(e, path::AbstractString) = begin
  isempty(path) && return ""
  isabspath(path) && return path
  dir = e === nothing ? "" : try dirname(e.buf.path) catch; "" end
  isempty(dir) ? path : normpath(joinpath(dir, path))
end

"Relative URL for an asset in exported HTML"
asset_href(e, path::AbstractString) = begin
  isempty(path) && return ""
  if e !== nothing && isabspath(path)
    dir = try dirname(e.buf.path) catch; "" end
    !isempty(dir) && inside_path(path, dir) && (path = relative(path, dir))
  end
  replace(path, " " => "%20")
end

"CSS inline styles extracted from a GeometricUI container (`Box`, `Row`, `Column`, `Stack`, `Scroll`)"
box_style(node) = begin
  styles = String[]
  if hasfield(typeof(node), :padding) && node.padding !== nothing
    p = node.padding
    vals = p isa Tuple && length(p) == 4 ? (px_val(p[1]), px_val(p[2]), px_val(p[3]), px_val(p[4])) :
           hasfield(typeof(p), :top) ? (px_val(p.top), px_val(p.right), px_val(p.bottom), px_val(p.left)) : (0.0, 0.0, 0.0, 0.0)
    any(>(0.0), vals) && push!(styles, "padding:$(round(vals[1], digits=1))px $(round(vals[2], digits=1))px $(round(vals[3], digits=1))px $(round(vals[4], digits=1))px")
  end
  if hasfield(typeof(node), :width) && node.width !== nothing
    w = node.width
    hasfield(typeof(w), :value) && px_val(w.value) > 0 && push!(styles, "width:$(px_val(w.value))px;max-width:100%")
  end
  if hasfield(typeof(node), :height) && node.height !== nothing
    h = node.height
    hasfield(typeof(h), :value) && px_val(h.value) > 0 && push!(styles, "min-height:$(px_val(h.value))px")
  end
  if hasfield(typeof(node), :child_gap) && node.child_gap !== nothing
    g = px_val(node.child_gap)
    g > 0 && push!(styles, "gap:$(g)px")
  end
  if hasfield(typeof(node), :background) && node.background !== nothing
    bg = css_rgb(node.background)
    !isempty(bg) && bg != "transparent" && push!(styles, "background:$bg")
  end
  if hasfield(typeof(node), :radius) && node.radius !== nothing
    r = node.radius
    rv = hasfield(typeof(r), :top_left) ? px_val(r.top_left) : px_val(r)
    rv > 0 && push!(styles, "border-radius:$(rv)px")
  end
  if hasfield(typeof(node), :shadow) && node.shadow !== nothing
    sh = node.shadow
    if sh isa Shadow
      sc = css_rgb(sh.color)
      sx, sy, sb, sp = px_val(sh.x), px_val(sh.y), px_val(sh.blur), px_val(sh.spread)
      if sc != "transparent" && (sx != 0 || sy != 0 || sb != 0 || sp != 0)
        isempty(sc) && (sc = "rgba(0,0,0,0.18)")
        push!(styles, "box-shadow:$(sx)px $(sy)px $(sb)px $(sp)px $sc")
      end
    end
  end
  join(styles, ";")
end

"Render a `ListTree` node recursively as nested collapsible `<ul>` HTML"
tree_item_html(node) = begin
  kids = ui_children(node)
  lbl = hasfield(typeof(node), :left) ? string(node.left) : string(node)
  if node isa ItemGroup || !isempty(kids)
    closed = hasfield(typeof(node), :collapsed) && node.collapsed ? " closed" : ""
    inner = join(tree_item_html.(kids), "\n")
    "<li class=\"ld-tree-node ld-tree-group$closed\"><div class=\"ld-tree-row\"><span class=\"ld-tree-arr\">▶</span><span>$(escape(lbl))</span></div><ul>$inner</ul></li>"
  else
    "<li class=\"ld-tree-node\"><div class=\"ld-tree-row\"><span class=\"ld-tree-arr\"></span><span>$(escape(lbl))</span></div></li>"
  end
end

"Render an `Inspector` value recursively as a collapsible, editable HTML tree"
inspect_val_html(val, label::AbstractString="", depth::Int=0) = begin
  prefix = isempty(label) ? "" : "<span class=\"ld-insp-k\">$(escape(label))</span>: "
  if val isa AbstractDict
    open = depth < 2 ? " open" : ""
    rows = join((inspect_val_html(v, string(k), depth + 1) for (k, v) in val), "\n")
    "<details$open><summary>$prefix<span>Dict($(length(val)))</span></summary>$rows</details>"
  elseif val isa AbstractVector
    open = depth < 2 ? " open" : ""
    rows = join((inspect_val_html(v, "[$i]", depth + 1) for (i, v) in enumerate(val)), "\n")
    "<details$open><summary>$prefix<span>Vector($(length(val)))</span></summary>$rows</details>"
  else
    "<div class=\"ld-insp-row\">$prefix<span class=\"ld-insp-v\" contenteditable=\"true\">$(escape(repr(val)))</span></div>"
  end
end

const KEY_SYMS = Dict(
  :cmd => Sys.isapple() ? "⌘" : "Ctrl",
  :shift => Sys.isapple() ? "⇧" : "Shift",
  :opt => Sys.isapple() ? "⌥" : "Alt",
  :alt => Sys.isapple() ? "⌥" : "Alt",
  :ctrl => Sys.isapple() ? "⌃" : "Ctrl",
  :ArrowUp => "↑", :ArrowDown => "↓", :ArrowLeft => "←", :ArrowRight => "→",
  :Enter => Sys.isapple() ? "↩" : "Enter", :Escape => Sys.isapple() ? "⎋" : "Esc",
  :Tab => Sys.isapple() ? "⇥" : "Tab", :Backspace => Sys.isapple() ? "⌫" : "Bksp")

"Inner HTML of a single UI.jl node (recursive)"
ui_node_html(e, node; code::AbstractString="", diagram_fn=nothing, depth::Int=0, skip_from::Bool=false) = begin
  depth > 16 && return ""
  node === nothing && return ""
  # Unwrap Ladder's Shown wrapper
  if nameof(typeof(node)) == :Shown && hasfield(typeof(node), :value)
    return ui_node_html(e, getfield(node, :value); code, diagram_fn, depth=depth + 1)
  end
  # When UI.jl lowers a SemanticUI widget (like Dropdown, ListTree, Inspector) into a GeometricUI box during layout,
  # its `.from` field preserves the original SemanticUI widget — recover it so we emit the live interactive widget!
  if !skip_from && !(node isa SemanticUI) && hasfield(typeof(node), :from)
    orig = getfield(node, :from)
    if orig isa SemanticUI && orig !== node
      return ui_node_html(e, orig; code, diagram_fn, depth=depth + 1)
    end
  end
  bind = page_bind(code)
  battr = isempty(bind) ? "" : (need!(:page_controls); " data-page-bind=\"$bind\"")

  if node isa Checkbox
    chk = node.checked ? " checked" : ""
    return "<label class=\"ld-ui-chk\"><input type=\"checkbox\"$chk> <span>$(escape(string(node.label)))</span></label>"
  elseif node isa Toggle
    on = node.on ? " on" : ""
    return "<button class=\"ld-toggle$on\" type=\"button\" role=\"switch\" aria-checked=\"$(node.on)\"></button>"
  elseif node isa RadioGroup
    opts = join(("<button class=\"ld-radio-opt$(i == node.selected ? " on" : "")\" type=\"button\" data-value=\"$(escape(string(l)))\">$(escape(string(l)))</button>"
                 for (i, l) in enumerate(node.labels)), "")
    return "<div class=\"ld-radio-group\"$battr>$opts</div>"
  elseif node isa Dropdown
    opts = join(("<option value=\"$(escape(string(o)))\"$(i == node.selected ? " selected" : "")>$(escape(string(o)))</option>"
                 for (i, o) in enumerate(node.options)), "")
    return "<select class=\"ladder-select\"$battr>$opts</select>"
  elseif node isa Slider
    val_str = try node.format !== nothing ? string(node.format(node.value)) : string(node.value) catch; string(node.value) end
    return "<div class=\"ld-slider\"$battr><input type=\"range\" min=\"$(node.min)\" max=\"$(node.max)\" step=\"$(node.step)\" value=\"$(node.value)\"><span class=\"ld-slider-val\">$(escape(val_str))</span></div>"
  elseif node isa ColorPicker
    hex = css_rgb(node.color)
    isempty(hex) && (hex = "#9c5626")
    return "<div class=\"ld-color\"><input type=\"color\" value=\"$hex\"><span class=\"ld-color-hex\">$hex</span></div>"
  elseif node isa TextInput
    return "<input class=\"ladder-input\" type=\"text\" value=\"$(escape(node.text))\" placeholder=\"$(escape(node.placeholder))\" style=\"width:100%;box-sizing:border-box\">"
  elseif node isa KeyCombo
    mods = [get(KEY_SYMS, m, uppercase(string(m))) for m in node.mods]
    k = get(KEY_SYMS, node.key, string(node.key))
    return "<span class=\"ld-kbd\">" * join(("<kbd>$(escape(x))</kbd>" for x in [mods; k]), "") * "</span>"
  elseif node isa Tooltip
    lbl = node.label isa AbstractString ? escape(node.label) : ui_node_html(e, node.label; diagram_fn, depth=depth + 1)
    tip = node.content isa AbstractString ? escape(node.content) : ui_node_html(e, node.content; diagram_fn, depth=depth + 1)
    return "<span class=\"ld-tooltip\">$lbl<span class=\"ld-tooltip-pop\">$tip</span></span>"
  elseif node isa ListTree
    need!(:tree)
    kids = join(tree_item_html.(ui_children(node)), "\n")
    return wrap_live("tree", "<div class=\"ld-tree\"><ul>$kids</ul></div>"; needs=(:tree,))
  elseif node isa Inspector
    need!(:inspector)
    c = ui_children(node)
    inner = if !isempty(c) && hasfield(typeof(c[1]), :data)
      lbl = hasfield(typeof(c[1]), :label) ? string(c[1].label) : ""
      inspect_val_html(getfield(c[1], :data), lbl, 0)
    else
      escape(repr(node))
    end
    return wrap_live("inspector", "<div class=\"ld-inspector\">$inner</div>"; needs=(:inspector,))
  elseif node isa AudioPlayer
    need!(:media)
    href = escape(asset_href(e, string(node.path)))
    body = "<div class=\"ld-media\"><audio controls preload=\"metadata\" src=\"$href\"></audio>" *
           "<div class=\"ld-media-bar\"><span>$(escape(basename(string(node.path))))</span><button class=\"ladder-btn ld-media-speed\" type=\"button\" style=\"margin-left:auto\">1×</button></div></div>"
    return wrap_live("media", body; needs=(:media,))
  elseif node isa VideoPlayer
    need!(:media)
    href = escape(asset_href(e, string(node.path)))
    body = "<div class=\"ld-media\"><video controls preload=\"metadata\" src=\"$href\"></video>" *
           "<div class=\"ld-media-bar\"><span>$(escape(basename(string(node.path))))</span><button class=\"ladder-btn ld-media-speed\" type=\"button\" style=\"margin-left:auto\">1×</button></div></div>"
    return wrap_live("media", body; needs=(:media,))
  elseif node isa AudioRecorder
    need!(:media)
    full = resolve_asset(e, string(node.path))
    if isfile(full)
      href = escape(asset_href(e, string(node.path)))
      body = "<div class=\"ld-media\"><audio controls preload=\"metadata\" src=\"$href\"></audio>" *
             "<div class=\"ld-media-bar\"><span>$(escape(basename(full)))</span><button class=\"ladder-btn ld-media-speed\" type=\"button\" style=\"margin-left:auto\">1×</button></div></div>"
      return wrap_live("media", body; needs=(:media,))
    end
    body = "<div class=\"ld-media\"><div class=\"ld-media-bar\"><span class=\"ld-rec-dot\"></span>" *
           "<button class=\"ladder-btn ld-rec-btn\" type=\"button\">Record</button><span>$(escape(basename(string(node.path))))</span></div><div class=\"ld-rec-out\"></div></div>"
    return wrap_live("media", body; needs=(:media,))
  elseif node isa Mermaid
    svg = diagram_fn === nothing ? nothing : diagram_fn(node.code; language=node.language)
    svg === nothing && return "<pre><code>$(escape(node.code))</code></pre>"
    return wrap_live("panzoom", "<div class=\"ld-pz-view\"><div class=\"ld-pz-inner\"><div class=\"diagram\">$svg</div></div></div>")
  elseif node isa STLViewer
    full = resolve_asset(e, string(node.path))
    m = mesh_html_from_file(full; title=basename(string(node.path)))
    m === nothing || return m
    return "<p><a href=\"$(escape(asset_href(e, string(node.path))))\">$(escape(basename(string(node.path))))</a></p>"
  elseif node isa FSPath
    s = string(node)
    return "<a class=\"ld-fspath\" href=\"$(escape(asset_href(e, s)))\">📁 $(escape(isempty(basename(s)) ? s : basename(s)))</a>"
  elseif node isa Text
    st = String[]
    col = css_rgb(node.color)
    isempty(col) || push!(st, "color:$col")
    sz = px_val(node.size)
    sz > 0 && push!(st, "font-size:$(sz)px")
    isempty(node.family) || push!(st, "font-family:$(escape(node.family))")
    style = isempty(st) ? "" : " style=\"$(join(st, ';'))\""
    return "<span$style>$(escape(string(node.content)))</span>"
  elseif node isa Icon
    return "<span class=\"ld-icon\" title=\"$(escape(string(node.name)))\">•</span>"
  elseif node isa Image
    src = node.src isa AbstractString ? escape(asset_href(e, node.src)) : ""
    isempty(src) && return ""
    return "<img src=\"$src\" alt=\"\" style=\"max-width:100%\">"
  elseif node isa Column || node isa Row || node isa Box || node isa Stack || node isa Scroll
    cls = node isa Column ? "ld-ui-col" : node isa Row ? "ld-ui-row" : "ld-ui-box"
    st = box_style(node)
    style = isempty(st) ? "" : " style=\"$st\""
    kids = join((ui_node_html(e, c; code, diagram_fn, depth=depth + 1) for c in ui_children(node)), "")
    return "<div class=\"$cls\"$style>$kids</div>"
  elseif node isa SemanticUI
    # Try walking `describe(node)` for custom SemanticUI blocks (like Counter in counter.md)
    desc = try Base.invokelatest(describe, node) catch; nothing end
    if desc !== nothing && desc !== node
      rendered = ui_node_html(e, desc; code, diagram_fn, depth=depth + 1, skip_from=true)
      !isempty(strip(rendered)) && return rendered
    end
    return "<span class=\"ld-fspath\">$(escape(string(nameof(typeof(node)))))</span>"
  elseif node isa AbstractString || node isa Number || node isa Bool
    return "<span>$(escape(string(node)))</span>"
  elseif node isa AbstractDict || node isa AbstractVector
    need!(:json)
    return wrap_live("json", "<pre>$(escape(repr(node)))</pre>", Dict("name" => string(nameof(typeof(node))), "value" => node); needs=(:json,))
  else
    return "<code>$(escape(sprint(show, node)))</code>"
  end
end

"Export any UI.jl node or value to live HTML"
ui_html(e, node; code::AbstractString="", inline::Bool=false, diagram_fn=nothing) = begin
  inner = ui_node_html(e, node; code, diagram_fn)
  isempty(strip(inner)) && return nothing
  # Already wrapped in a dedicated widget (tree, inspector, media, mesh3d, panzoom, json)
  startswith(inner, "<div id=\"") || startswith(inner, "<span id=\"") ? inner :
    inline ? (need!(:ui); "<span class=\"ladder-ui\" data-ladder=\"ui\">$inner</span>") :
             wrap_live("ui", inner; needs=(:ui,))
end
