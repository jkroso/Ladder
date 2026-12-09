# D2 diagrams (d2lang.com): a `.d2` file shows its diagram, and so does a `d2`
# block in a page. parse.jl reads the code, picture.jl lays out and draws it,
# and edits.jl changes the code when the diagram changes. UI.jl's Mermaid
# component draws the diagram, so it looks and acts as a `mermaid` diagram
# does: a click selects a box, two clicks type its words, and the buttons over
# it add, connect and take away boxes. Each change goes into the code, and ⌘Z
# takes it back.
#
#   - A `d2` block writes its changes into its lines in the page.
#   - A `.d2` file writes them into the file at once, and ⌘Z in the diagram
#     takes them back. ⌘E shows the file's text. A change that another app
#     makes to the file shows in the diagram.
#   - `${name}` in the code is the value of that name on the page: a sum like
#     !`rps = 120` or a row of a sheet over the block. The code's own `vars` win.
#   - A block gives two tables to the page: its shapes, and its connections.
#   - Export writes the diagram as SVG or PNG. A page's HTML has it as SVG.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress onkey
@use "github.com/jkroso/UI.jl" SemanticUI GeometricUI Box Column Row Scroll Alignment GrowType width height padding radius background border px describe with_theme handled popup! close_popup! window_of Mermaid
@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid" => MermaidUI
@use "./parse" D2Diagram D2Shape parse_d2 wanted_names container line_of
@use "./picture" d2_picture
@use "./edits" d2_edits
@use "../code/highlight" Language register_language!
@use "../blocks/sheet" shown name_values
@use "../base" exports...
@use "../additions" exports...
@use "../blocks/json_view" file_level!
@use "../blocks/result_block" page_sums
@use "../code/givers" page_given
@use "../page/page_extras" diagram_svg diagram_png save_panel
@use "../html_runtime" wrap_live

export D2, D2File, D2View, D2_GIVEN, d2_kind, d2_diagram, d2_diagram!, show_d2_code!, undo_d2!, read_d2!, write_d2!, d2_changed!, d2_values, d2_given!, d2_summary,
       export_diagram!, d2_part_line, d2_shape_rows, d2_edge_rows, d2_tables!, d2_names, d2_outline, d2_html, new_d2_diagram!,
       active_d2, export_d2_svg!, export_d2_png!, D2_STARTER

const D2 = "d2"
const D2File = Union{FS.File{:d2}, FS.File{:D2}}
const EXPORT_MENU = :d2_export_menu

"""
The values that the page gives to the diagrams whose code wants some, by
their code. The picture of such a diagram is made with them. See `given!`.
"""
const D2_GIVEN = Dict{String,Dict{String,String}}()

"The picture of the D2 `code`, with the values that its page gives it"
d2_kind(code, pen) = d2_picture(code, pen; given=get(D2_GIVEN, code, Dict{String,String}()))

# UI.jl's Mermaid component draws D2 too, and changes it
MermaidUI.KINDS[D2] = d2_kind
MermaidUI.EDITORS[D2] = d2_edits

"A D2 diagram in the page, or the diagram of a `.d2` file"
@def mutable struct D2View <: SemanticUI
  n::Int = 0                       # which `d2` block of the page it is
  first::Int = 0                   # the line of the block's opening fence
  last::Int = 0                    # the line of its closing fence
  lines::Vector{String} = String[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
  full::Bool = false               # it fills the window
  tall::px = 0px                   # how tall it is in the page
  pinned::px = 0px                 # how far the page was scrolled when it filled the window
  path::String = ""                # the `.d2` file that it shows, or empty for a block
  code::String = ""
  given::Dict{String,String} = Dict{String,String}()   # the values that the page gives to the `${name}` in the code
  asked::Float64 = 0.0             # when the page was last asked for them
  stamp::Float64 = 0.0             # of a file: when it was changed, as it was last read or written
  undo::Vector{String} = String[]  # of a file: its code before each change, for ⌘Z
  redo::Vector{String} = String[]
end

in_page(v::D2View) = isempty(v.path)

"The diagram of `v`, or nothing before it's first shown"
d2_diagram(v::D2View) = get(v.parts, :diagram, nothing)

"The diagram of `v`: the Mermaid component, drawing D2"
d2_diagram!(v::D2View) = begin
  m = block_part!(() -> Mermaid(v.code; language=D2), v, :diagram)
  m.onchange === nothing && (m.onchange = m -> d2_changed!(v, m.code))
  m.code == v.code || (m.code = v.code)
  e = editor(v)
  # A page's buffer that shows a file's own view is read-only, so a file's diagram asks the file
  m.editing = in_page(v) ? e !== nothing && !readonly(e.buf) : writable(v.path)
  m
end

"True when the file at `path` can be changed"
writable(path) = isfile(path) && (uperm(path) & 0x02) != 0

"Write the code that the diagram has after a change where it's drawn"
d2_changed!(v::D2View, code::String) = begin
  if in_page(v)
    v.code = code
    write_block!(v, D2, String.(split(code, '\n')); reread=false)
  else
    push!(v.undo, v.code)
    length(v.undo) > 200 && popfirst!(v.undo)
    empty!(v.redo)
    write_d2!(v, code)
  end
  nothing
end

"Read the code of the file of `v`"
read_d2!(v::D2View) = begin
  v.code = isfile(v.path) ? read(v.path, String) : ""
  v.stamp = isfile(v.path) ? mtime(v.path) : 0.0
  v
end

"Make `code` the code of `v`, and write it into its file"
write_d2!(v::D2View, code::String) = begin
  v.code = code
  write(v.path, code)
  v.stamp = mtime(v.path)
  v
end

"Take back the last change to the file of `v`, or with `back` false do it again"
undo_d2!(v::D2View; back=true) = begin
  from, to = back ? (v.undo, v.redo) : (v.redo, v.undo)
  isempty(from) && return false
  push!(to, v.code)
  write_d2!(v, pop!(from))
  m = d2_diagram(v)
  m === nothing || (m.picked = m.typing = nothing)
  true
end

# ⌘Z/Ctrl+Z and ⇧⌘Z/Ctrl+Shift+Z/Ctrl+Y in a file's diagram. In a block they go on to the page, whose lines the changes are.
onkey(v::D2View, e::KeyPress{Keys.z}) = begin
  in_page(v) && return nothing
  w = e.window
  keys = Sys.isapple() ? (Keys.cmd in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.ctrl in w.keys) :
                         (Keys.ctrl in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.cmd in w.keys)
  keys == (true, false, false, false) ? (undo_d2!(v); handled) : keys == (true, true, false, false) ? (undo_d2!(v, back=false); handled) : nothing
end
onkey(v::D2View, e::KeyPress{Keys.y}) = begin
  (Sys.isapple() || in_page(v)) && return nothing
  w = e.window
  (Keys.ctrl in w.keys, Keys.shft in w.keys, Keys.opt in w.keys, Keys.cmd in w.keys) == (true, false, false, false) ?
    (undo_d2!(v, back=false); handled) : nothing
end

"Read the lines of the block again"
reread!(v::D2View, lines) = begin
  v.lines = String.(lines)
  v.code = join(v.lines, "\n")
  v
end

# --- values from the page --------------------------------------------------------------

"A value as a page shows it: 120, 2.5 kW"
given_text(x) = x isa AbstractString ? String(x) : String(shown(x))

"""
The values of the names in `wanted` that the page of `e` gives over line
`upto`: from its sums, like !`rps = 120`, and from the rows of its sheets.
"""
d2_values(e, wanted, upto::Int) = begin
  out = Dict{String,String}()
  for (k, x) in page_sums(e)
    String(k) in wanted && (out[String(k)] = given_text(x))
  end
  rows = page_given(e, upto; sums=true)
  if !isempty(rows)
    for (k, x) in name_values(collect(rows))
      String(k) in wanted && !haskey(out, String(k)) && (out[String(k)] = given_text(x))
    end
  end
  out
end

"""
Ask the page for the values of the `\${name}` that the code of `v` uses and
doesn't give itself, at most once a second. The picture is made again when
they change.
"""
d2_meta(v::D2View) = begin
  hit = get(v.parts, :d2_meta, nothing)
  hit isa Tuple && hit[1] == v.code && return hit[2]::Tuple{Vector{String},String}
  d = parse_d2(v.code)
  wanted = if occursin("\${", v.code)
    ns = String[]
    for m in eachmatch(r"\$\{([^}]*)\}", v.code)
      n = String(strip(m[1]))
      haskey(d.vars, n) || n in ns || push!(ns, n)
    end
    ns
  else
    String[]
  end
  summary = if isempty(d.problems)
    parents = Set{String}(s.parent for s in d.shapes if !isempty(s.parent))
    n, k = count(s -> !(s.id in parents), d.shapes), length(d.edges)
    "$n shape$(n == 1 ? "" : "s") · $k connection$(k == 1 ? "" : "s")"
  else
    ""
  end
  val = (wanted, summary)
  v.parts[:d2_meta] = (v.code, val)
  val
end

d2_given!(v::D2View, e, m) = begin
  wanted = d2_meta(v)[1]
  if isempty(wanted)
    v.given = Dict{String,String}()
  elseif time() - v.asked >= 1
    v.asked = time()
    v.given = d2_values(e, wanted, in_page(v) ? v.first : typemax(Int))
  end
  was = get(D2_GIVEN, v.code, Dict{String,String}())
  was == v.given && return nothing
  length(D2_GIVEN) > 200 && empty!(D2_GIVEN)
  isempty(v.given) ? delete!(D2_GIVEN, v.code) : (D2_GIVEN[v.code] = v.given)
  m.made = nothing
  nothing
end

# --- what it shows ---------------------------------------------------------------------

"How many shapes and connections the code of `v` has, as words"
d2_summary(v::D2View) = d2_meta(v)[2]

describe(v::D2View) = begin
  e = editor(v)
  # The diagram of a file is what the file says now. Another app may have changed it.
  !in_page(v) && isfile(v.path) && mtime(v.path) != v.stamp && read_d2!(v)
  m = d2_diagram!(v)
  e === nothing || d2_given!(v, e, m)
  t = component_theme(e === nothing ? 1.0 : e.zoom)
  # It has the page's colours and font, as a `mermaid` diagram has
  picture = with_theme(() -> convert(GeometricUI, m), t)
  bar = block_bar(Box(width(10px)), label(d2_summary(v), 12px, color=colours.dim), Box(width(grow=GrowType.Grow)),
                  block_button!(v, :export, :export_menu, icon="box-arrow-up", tip="Export the diagram as SVG or PNG"),
                  # In the page, the button that makes it fill the window is beside its top right corner. While it fills the window, this one puts it back.
                  (!in_page(v) ? (block_button!(v, :code, :code, icon="code-slash", tip="Show the code of what's selected  ⌘E"),) :
                   v.full ? (block_button!(v, :full, :full, icon="fullscreen-exit", tip="Back to the page  esc"),) : ())...,
                  Box(width(4px)))
  if in_page(v) && !v.full
    card = Column(block_look()..., clip=true, bar, Box(width(grow=GrowType.Grow), padding(16px), picture))
    Box(width(grow=GrowType.Grow), Alignment.Start, fillable(v, (:block, v), card, wide=:grow))
  else
    Column(width(grow=GrowType.Grow), height(grow=GrowType.Grow), Alignment.Start, background(colours.bg), bar,
           Scroll(width(grow=GrowType.Grow), height(grow=GrowType.Grow), Box(width(grow=GrowType.Grow), padding(24px), picture)))
  end
end

"What a button of the bar of `v` does"
act!(v::D2View, action, w) = begin
  if action == :full
    full!(v, !v.full)
  elseif action == :export_menu
    items = [block_button!(v, (:export, f), (:export, f), words=words) for (f, words) in ((:svg, "SVG picture (.svg)"), (:png, "PNG picture (.png)"))]
    menu = Box(padding(4px), radius(8px), background(colours.float), border(1px, :solid, colours.line), Column(child_gap=2px, items...))
    popup!(w, EXPORT_MENU, menu, (w.mouse[1] - 150px, w.mouse[2] + 14px))
  elseif action isa Tuple && action[1] == :export
    close_popup!(w, EXPORT_MENU)
    export_diagram!(v, action[2], w)
  elseif action == :code
    show_d2_code!(v)
  end
  handled
end

"The name that an exported picture of `v` has at first"
export_stem(v::D2View) = begin
  in_page(v) || return splitext(basename(v.path))[1]
  e = editor(v)
  page = e === nothing || isempty(e.buf.path) ? "diagram" : splitext(basename(e.buf.path))[1]
  v.n > 1 ? "$page-$(v.n)" : page
end

"""
Write the diagram of `v` as a picture in the format `format`, :svg or :png,
to `dest`, or where the person chooses in the window `w`. Gives the path, or
nothing when nothing was written.
"""
export_diagram!(v::D2View, format::Symbol, w=nothing; dest=nothing) = begin
  e = editor(v)
  if dest === nothing
    # A window that isn't on the screen, like one a test makes, has no panel to ask with
    (e !== nothing && w !== nothing && Sys.isapple() && !isempty(w.glfw)) || return nothing
    dest = save_panel(e, export_stem(v) * "." * String(format))
    # The panel took the keyboard, so the window never heard the keys that opened it come up
    w.keys = Keys(0)
    dest === nothing && return nothing
  end
  data = format == :svg ? diagram_svg(v.code; language=D2) : diagram_png(v.code; language=D2)
  if data === nothing
    toast!(:d2_export, "The diagram wasn't exported", "Its code has a problem, so it can't be drawn."; in_window=w)
    return nothing
  end
  write(dest, data)
  news!(:d2_export, "Exported the diagram", basename(dest); in_window=w)
  dest
end

"Show the text of the `.d2` file of `v`, with the caret on the line of the part that's selected"
show_d2_code!(v::D2View) = begin
  e = editor(v)
  (e === nothing || in_page(v)) && return nothing
  line = d2_part_line(v.code, d2_diagram(v) === nothing ? nothing : d2_diagram(v).picked)
  file_level!(e, :text)
  b = e.buf
  b.caret = b.anchor = (clamp(line, 1, length(b.lines)), 0)
  nothing
end

"The line of `code` that says the part `picked`, a kind and a key, or 1"
d2_part_line(code, picked) = begin
  picked === nothing && return 1
  d = parse_d2(code)
  kind, key = picked
  if kind in (:box, :group) && haskey(d.index, key)
    s = d.shapes[d.index[key]]
    at = isempty(s.label_at) ? (isempty(s.says) ? nothing : first(s.says)) : s.label_at
    at === nothing ? 1 : line_of(code, first(at))
  elseif kind == :line && key isa Int && 1 <= key <= length(d.edges)
    line_of(code, first(d.chains[d.edges[key].chain].at))
  else
    1
  end
end

# --- what a block gives to the page ----------------------------------------------------

"The shapes of a diagram as a table: a row for each, with its links in and out"
d2_shape_rows(d::D2Diagram) = begin
  rows = Vector{String}[["Name", "Label", "Shape", "Container", "Links in", "Links out"]]
  for s in d.shapes
    container(d, s.id) && continue
    ins = count(e -> e.to == s.id, d.edges)
    outs = count(e -> e.from == s.id, d.edges)
    push!(rows, String[s.id, s.label, s.shape, s.parent, string(ins), string(outs)])
  end
  rows
end

"The connections of a diagram as a table"
d2_edge_rows(d::D2Diagram) = begin
  rows = Vector{String}[["From", "To", "Label"]]
  for e in d.edges
    push!(rows, String[e.from, e.to, e.label])
  end
  rows
end

d2_tables!(e, i::Int, t::Int, under::AbstractString, out) = begin
  d = parse_d2(join(e.buf.lines[i+1:t-1], "\n"))
  isempty(d.problems) || return nothing
  shapes, links = d2_shape_rows(d), d2_edge_rows(d)
  length(shapes) > 1 && push!(out, (first=i, last=t, under=String(under), rows=shapes, headed=true, ranged=false))
  length(links) > 1 && push!(out, (first=i, last=t, under=isempty(under) ? "connections" : under * " connections", rows=links, headed=true, ranged=false))
  nothing
end

"""
What a `d2` block gives to the sheets and sums under it: `diagram`, with how
many shapes, connections and containers it has, as `diagram.shapes`.
"""
d2_names(lines) = begin
  d = parse_d2(join(lines, "\n"))
  isempty(d.problems) || return Tuple{String,String}[]
  boxes = count(s -> container(d, s.id), d.shapes)
  [("diagram", "(shapes = $(length(d.shapes) - boxes), connections = $(length(d.edges)), containers = $boxes)")]
end

"The block's line in the page's outline: its title, if it has one at the top"
d2_outline(lines::Vector{String}, i::Int, close::Int) = begin
  d = parse_d2(join(lines[i+1:close-1], "\n"))
  titles = [s.label for s in d.shapes if s.shape == "text" && startswith(get(s.meta, "near", ""), "top")]
  Entry(i, 7, isempty(titles) ? "Diagram" : titles[1], "diagram-2", min(close + 1, length(lines)))
end

"The diagram of the block of `v` in the page's HTML, as SVG"
d2_html(e, v::D2View) = begin
  svg = diagram_svg(v.code; language=D2)
  svg === nothing && return nothing
  wrap_live("panzoom", "<div class=\"ld-pz-view\"><div class=\"ld-pz-inner\"><figure class=\"diagram\">$svg</figure></div></div>")
end

const D2_STARTER = ["direction: right", "web: Web app", "api: API {shape: hexagon}", "db: Database {shape: cylinder}",
                    "web -> api: HTTPS", "api -> db: SQL"]

BLOCKS[D2] = D2View
block_name(::Type{D2View}) = "D2 diagram"
block_icon(::Type{D2View}) = "diagram-2"
block_insert(::Type{D2View}) = ("D2 diagram", ["```$D2"; D2_STARTER; "```"], (2, 0))
block_safe(::Type{D2View}) = true
block_make(::Type{D2View}, n::Int) = D2View(n=n)
block_outline(::Type{D2View}, lines::Vector{String}, i::Int, close::Int) = d2_outline(lines, i, close)
block_table_kind(::Type{D2View}) = "D2 diagram"
block_tables!(::Type{D2View}, e, i::Int, t::Int, under::AbstractString, out) = d2_tables!(e, i, t, under, out)
block_names(::Type{D2View}, lines) = d2_names(lines)
block_html(e, v::D2View) = d2_html(e, v)
for icon in ("diagram-2", "box-arrow-up", "fullscreen", "fullscreen-exit", "code-slash")
  icon in BLOCK_ICONS || push!(BLOCK_ICONS, icon)
end

# --- a .d2 file ------------------------------------------------------------------------

has_file_view(::D2File) = true
file_view_label(::D2File) = "the diagram"
page_view(e, o::D2File) = node!(() -> read_d2!(D2View(path=string(o.path))), e, (:d2_file, string(o.path)))
page_fills(e, ::D2File) = true
entry_icon(::D2File) = "diagram-2"
shows_lock(e, o::D2File) = !writable(string(o.path))

# Read the file again when the page comes back to the diagram from the file's text
reload_file_view!(e, o::D2File) = (v = get(e.nodes, (:d2_file, string(o.path)), nothing); v isa D2View && read_d2!(v); nothing)

# The steps that ⌘Z takes go with the file between its diagram and its text: see `file_view_history`
file_view_history(e, o::D2File) = (v = page_view(e, o); (replace(v.code, "\r\n" => "\n"), v.undo, v.redo))
file_view_history!(e, o::D2File, text, undo, redo) = begin
  v = page_view(e, o)
  v.code, v.undo, v.redo = text, undo, redo
  nothing
end

# ⌘Z and ⇧⌘Z while the page has the keyboard and not the diagram
page_undo!(e, o::D2File, again::Bool) = (v = get(e.nodes, (:d2_file, string(o.path)), nothing); v isa D2View && undo_d2!(v, back=!again); true)

file_preview(l, o::D2File, note) = begin
  path = string(o.path)
  isfile(path) || return nothing
  code = read(path, String)
  d = parse_d2(code)
  isempty(d.problems) || return nothing
  note("$(length(d.shapes)) shapes · $(length(d.edges)) connections")
  Box(width(280px), Mermaid(code; language=D2))
end

"Make a new `.d2` file beside the page, with a small diagram in it, and open it"
new_d2_diagram!(e, name::String="diagram") = begin
  clean = strip(name)
  isempty(clean) && (clean = "diagram")
  file = endswith(lowercase(clean), ".d2") ? clean : clean * ".d2"
  path = joinpath(docdir(e), file)
  isfile(path) || write(path, join(D2_STARTER, "\n") * "\n")
  open!(e, path)
  path
end

"The D2 diagram that the page of `e` shows, or the one that the caret is in"
active_d2(e) = begin
  o = page_object(e)
  o isa D2File && return get(e.nodes, (:d2_file, string(o.path)), nothing)
  reg = get(e.nodes, :block_registry, nothing)
  reg === nothing && return nothing
  line = e.buf.caret[1]
  for (lang, path, node) in reg
    (path == e.buf.path && lang == D2 && node isa D2View) || continue
    (node.full || node.first <= line <= node.last) && return node
  end
  nothing
end

export_d2_svg!(e) = (v = active_d2(e); v === nothing ? nothing : export_diagram!(v, :svg, window_of(e)))
export_d2_png!(e) = (v = active_d2(e); v === nothing ? nothing : export_diagram!(v, :png, window_of(e)))
works_here(e, ::Val{:export_d2_svg}) = active_d2(e) !== nothing
works_here(e, ::Val{:export_d2_png}) = active_d2(e) !== nothing
add_command!(export_d2_svg!, title="Export the D2 diagram as an SVG picture")
add_command!(export_d2_png!, title="Export the D2 diagram as a PNG picture")
add_command!(new_d2_diagram!, title="Make a new D2 diagram (.d2) and open it")

# --- the colours of its code -------------------------------------------------------------

register_language!([D2], Language(join(("direction shape label style near icon tooltip link class classes vars width height",
                                        "constraint primary_key foreign_key unique layers scenarios steps grid-rows grid-columns",
                                        "fill stroke stroke-width stroke-dash border-radius opacity font-size font-color bold italic",
                                        "shadow multiple 3d double-border animated source-arrowhead target-arrowhead",
                                        "rectangle square page parallelogram document cylinder queue package step callout",
                                        "stored_data person diamond oval circle hexagon cloud text code class sql_table image sequence_diagram"), " "),
                                   "true false null"; comment="#", quotes="\"'"))
