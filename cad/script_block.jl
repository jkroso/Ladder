# A `solidcraft` block in a page: a design, and the TypeScript program of
# SolidCraft's code mode that makes it, which is the level under the design.
# The page shows the design. The program shows while the caret is in the
# block's lines, or after a click on Program on the ladder beside the block.
#
#     ```solidcraft
#     const T = 6;
#     solid.box({length: width, width: 50, height: T, name: "Plate"});
#     for (let i = 0; i < holes; i++) solid.hole({position: [10 + 15 * i, 25, T], diameter: 4});
#     ```
#
# Each of SolidCraft's commands is a function that takes one object: see
# cad/script.jl. The program can use the names of the page's sums and sheets,
# like `width` and `holes` above: a length comes in millimetres, an angle in
# degrees, and any other amount as its number in the unit that the page gives
# it. A value with fields comes as an object, so the program reads
# `plate.width`. The design follows the page, so it changes while you drag a
# number.
#
# Each run starts SolidCraft's program with an empty design. It runs the
# program, and gives the bodies. The design shows as a design in a `view`
# block does: a drag turns it, and two clicks show all of it. The design that
# the program made last shows until the new one comes, turned as it was. A
# program that goes wrong leaves the last design, and a red toast says which
# line went wrong and why. A comment like `// aspect: 16:9` sets the design's
# shape in the page. The block has nothing under the design. Its button
# beside the top right corner, under the one that makes the design fill the
# window, writes the design as a SolidCraft design (.sc), to open in the
# editor, or as a STEP, STL or GLB file: the ending of the name that you give
# says which.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI Box Column Row Text WrapMode Alignment GrowType width padding px describe with_theme redraw_in! cursor handled
@use "./engine" => Engines
@use "./design" => Models
@use "./view" => Views
@use "./script" => Scripts
@use "../code/highlight" LANGUAGES register_language!
@use "../code/sheet_field" page_values
@use "../ext_kit" choose_save_path
@use "../base" exports...
@use "../window/fill_view" exports...
@use "../blocks/live_view" MODEL_HEIGHT
@use "../blocks/view_block" view_high in_page bare_view aspect_of

export SOLIDCRAFT, SCRIPT_STARTER, ScriptBlock

const SOLIDCRAFT = "solidcraft"

"The program that a new block starts with"
const SCRIPT_STARTER = String[
  "const L = 80, W = 50, T = 6;",
  "solid.box({length: L, width: W, height: T, name: \"Plate\"});",
  "for (let i = 0; i < 3; i++)",
  "  solid.hole({position: [20 + 20 * i, W / 2, T], diameter: 5, name: `Hole\${i + 1}`});",
]

"What a `solidcraft` block shows: the design that its program makes"
@def mutable struct ScriptBlock <: SemanticUI
  n::Int = 0                       # which `solidcraft` block of the page it is
  first::Int = 0                   # the line of the block's opening fence
  last::Int = 0                    # the line of its closing fence
  lines::Vector{String} = String[] # the lines that it was last read from
  parts::Dict{Any,Any} = Dict{Any,Any}()
  code::String = ""                # those lines as one text: the program
  aspect::Float64 = 0.0            # the design's width over its height, from a comment `// aspect:`, or 0
  wanted::Set{String} = Set{String}()            # the names in the program, which the page may give
  values::Dict{String,Any} = Dict{String,Any}()  # the page's values that the last run got
  made::UInt = 0                   # what the last run that came back was asked: the program and those values
  asked::UInt = 0                  # what the run that hasn't come back was asked
  next::Any = nothing              # the design that the run that hasn't come back makes
  answer::Any = nothing            # what SolidCraft said of that run once it has, and the problem in words, or nothing
  view::Any = nothing              # the view of the design that the program made last
  fault::String = ""               # what went wrong in the last run, or ""
  line::Int = 0                    # the line of the program that it went wrong at, or 0
  output::String = ""              # what the program logged
  room::String = ""                # a folder of the block's own, the only one that SolidCraft's program may write in
  saving::Any = nothing            # the file that an export writes, the design that its run makes, and what SolidCraft said
end

# --- running the program -----------------------------------------------------------------

reread!(v::ScriptBlock, lines) = begin
  v.lines = String.(lines)
  v.code = join(v.lines, "\n")
  isempty(strip(v.code)) || Engines.warm!(; sandbox=scripts_root())
  v.wanted = Scripts.takes(v.code)
  said = nothing
  for l in v.lines
    m = match(r"^\s*//\s*aspect\s*:\s*(.*?)\s*$"i, l)
    m === nothing || (said = m[1])
  end
  v.aspect = said === nothing ? 0.0 : aspect_of(said)
  v
end

"""
The values of the page of `e` that the program of `v` uses, each as a program
gets it: see `Scripts.js_value`
"""
page_numbers(v::ScriptBlock, e) = begin
  out = Dict{String,Any}()
  (e === nothing || isempty(v.wanted)) && return out
  given = try
    page_values(e)[1]
  catch err
    @warn "A solidcraft block couldn't read the page's values" exception=err
    return out
  end
  for (name, x) in given
    name in v.wanted || continue
    y = Scripts.js_value(x)
    y === nothing || (out[name] = y)
  end
  out
end

"A single scratch folder that holds every `solidcraft` block's room, so all blocks share one sandboxed warm server"
const SCRIPTS_ROOT = Ref("")
scripts_root() = (isempty(SCRIPTS_ROOT[]) || !isdir(SCRIPTS_ROOT[])) ? (SCRIPTS_ROOT[] = mktempdir()) : SCRIPTS_ROOT[]
__init__() = (SCRIPTS_ROOT[] = ""; nothing)

"The folder of the block's own, where SolidCraft's program may write. It goes when the block closes."
room!(v::ScriptBlock) = (isempty(v.room) || !isdir(v.room)) ? (v.room = mktempdir(scripts_root())) : v.room

"""
A new design in SolidCraft's program, which runs `code`, and `answer(said,
words)` gets what SolidCraft said of it, and the problem in words when it
went wrong. The program writes only in the block's own folder.
"""
new_run(v::ScriptBlock, code, answer) = begin
  m = Models.open_design(joinpath(room!(v), "design.sc"); sandbox=scripts_root(), readonly=true)
  isempty(m.problem) && Models.script!(m, code; quiet=true, then=answer)
  m
end

"""
Run the program of `v` again when it, or a value of the page that it uses,
has changed since its last run. SolidCraft's program runs it while the
window goes on drawing, and the design that the program made last shows
until the new one comes.
"""
run_program!(v::ScriptBlock, e) = begin
  take_run!(v)
  export_done!(v)
  isempty(strip(v.code)) && return v
  v.next === nothing || return v
  if !Engines.available()
    v.fault, v.line = "SolidCraft isn't installed on this Mac. A solidcraft block runs its program in the program inside SolidCraft.app.", 0
    return v
  end
  values = page_numbers(v, e)
  key = hash(v.code, hash(sort!([k => repr(x) for (k, x) in values])))
  key == v.made && return v
  v.values, v.asked, v.answer = values, key, nothing
  m = new_run(v, Scripts.with_values(v.code, values), (said, words) -> (v.answer = (said, words)))
  if !isempty(m.problem)
    v.fault, v.line, v.made = m.problem, 0, key
    tell_fault!(v)
    return v
  end
  v.next = m
  redraw_in!(v, 0.016)
  v
end

"""
Take what the run of `v` came to, once SolidCraft has said it, and has given
the bodies: the design goes to the block's view, which stays turned as it
was. A run that went wrong leaves the design that showed.
"""
take_run!(v::ScriptBlock) = begin
  m = v.next
  m === nothing && return v
  Models.tick!(m)
  (v.answer === nothing || Models.busy(m)) && (redraw_in!(v, 0.016); return v)
  said, words = v.answer
  v.next, v.answer, v.made = nothing, nothing, v.asked
  if words === nothing
    v.fault, v.line = "", 0
    v.output = said isa AbstractDict ? string(get(said, "output", "")) : ""
    if v.view === nothing
      v.view = own!(v, Views.DesignView(readonly=true, fill=false, height=MODEL_HEIGHT, model=m))
    else
      Views.shown!(v.view, m)
    end
  else
    v.line, v.fault = Scripts.failure_line(said)
    Models.close!(m)
  end
  tell_fault!(v)
  redraw_in!(v, 0)
  v
end

"The key of the toast that says what went wrong in the last run of `v`"
fault_toast(v::ScriptBlock) = (:solidcraft_program, objectid(v))

"""
Say in a red toast what went wrong in the last run of `v`, while the block
shows the design that the program made before it. The toast goes when a run
works. With no design yet, the block itself says what went wrong.
"""
tell_fault!(v::ScriptBlock) = begin
  if isempty(v.fault) || v.view === nothing
    untoast!(fault_toast(v))
  else
    title = v.line > 0 ? "Line $(v.line) of the design's program went wrong" : "The design's program went wrong"
    toast!(fault_toast(v), title, sentence(v.fault) * " The block shows the design that the program made before."; from=v)
  end
  v
end

"The words `s` with a full stop at their end, if they have nothing there that ends a sentence"
sentence(s) = (t = rstrip(s); isempty(t) || last(t) in ".!?…" ? t : t * ".")

block_close!(v::ScriptBlock) = begin
  untoast!(fault_toast(v))
  v.next === nothing || Models.close!(v.next)
  v.view === nothing || Views.close!(v.view)
  v.saving === nothing || Models.close!(v.saving[2])
  v.next = v.answer = v.saving = v.view = nothing
  v.made = v.asked = UInt(0)
  isempty(v.room) || rm(v.room, recursive=true, force=true)
  v.room = ""
  nothing
end

# --- the export --------------------------------------------------------------------------

"What SolidCraft writes, by the ending of the file's name"
const FORMATS = Dict(".step" => "step", ".stp" => "step", ".stl" => "stl", ".glb" => "glb", ".obj" => "obj", ".3mf" => "3mf")

"""
Write the design of `v` to the file at `path`: a SolidCraft design for a name
that ends in .sc, else the format that the ending names. The program runs
again in a design of its own, which SolidCraft writes into the block's
folder, and Ladder copies the file to `path`.
"""
export_design!(v::ScriptBlock, path::AbstractString) = begin
  ext = lowercase(splitext(path)[2])
  if !(ext == ".sc" || haskey(FORMATS, ext))
    news!((:solidcraft_export, path), "Ladder can't write $(basename(path))", "Give the file a name that ends in .sc, .step, .stl, .glb, .obj or .3mf."; from=v)
    return v
  end
  v.saving === nothing || Models.close!(v.saving[2])
  said = Ref{Any}(nothing)               # "" once SolidCraft has written the file, else what went wrong
  made = joinpath(room!(v), "export" * ext)
  rm(made, force=true)
  design = Ref{Any}(nothing)
  # Once the program has made the design, SolidCraft writes it
  write_it(answer, words) = begin
    words === nothing || return (said[] = words)
    command, params = ext == ".sc" ? ("file.save", Dict{String,Any}("path" => made)) :
                                     ("file.export", Dict{String,Any}("path" => made, "format" => FORMATS[ext]))
    Engines.run!((_, problem) -> (said[] = something(problem, "")), design[].engine, command, params)
  end
  m = design[] = new_run(v, Scripts.with_values(v.code, v.values), write_it)
  if !isempty(m.problem)
    news!((:solidcraft_export, path), "Ladder couldn't write $(basename(path))", m.problem; from=v)
    return v
  end
  v.saving = (String(path), m, said, made)
  redraw_in!(v, 0.05)
  v
end

"Say how the export of the block `v` went, once SolidCraft has written the file"
export_done!(v::ScriptBlock) = begin
  v.saving === nothing && return v
  path, m, said, made = v.saving
  Models.tick!(m)
  said[] === nothing && (redraw_in!(v, 0.05); return v)
  v.saving = nothing
  Models.close!(m)
  ok = isempty(said[]) && isfile(made)
  ok && mv(made, path, force=true)
  news!((:solidcraft_export, path), ok ? "Wrote $(basename(path))" : "Ladder couldn't write $(basename(path))", ok ? "" : said[]; from=v)
  v
end

act!(v::ScriptBlock, action, w) = begin
  action === :export || return handled
  v.view === nothing && return handled
  e = editor(v)
  path = choose_save_path(w, "design.sc"; dir=e === nothing ? "" : docdir(e))
  path === nothing || export_design!(v, path)
  handled
end

# --- what shows --------------------------------------------------------------------------

"What went wrong in the last run of `v`, with the line of the program that it went wrong at"
fault_words(v::ScriptBlock) = v.line > 0 ? "Line $(v.line): $(v.fault)" : v.fault

"A line of words in the block, which wraps"
words_line(words, colour) = Row(width(grow=GrowType.Grow), padding(10px, 4px), Alignment.Center, clip=true,
                                Box(width(grow=GrowType.Grow), Text(words, size=12px, family=SANS, color=colour, wrap=WrapMode.words)))

describe(v::ScriptBlock) = begin
  e = editor(v)
  grow = GrowType.Grow
  told(words, colour=colours.dim) = Column(block_look()..., name="SolidCraft", padding(0px, 6px), words_line(words, colour))
  isempty(strip(v.code)) && return told("Write a SolidCraft program in this block, like solid.box({length: 40, width: 30, height: 10})")
  run_program!(v, e)
  with_theme(component_theme(e === nothing ? 1.0 : e.zoom)) do
    v.view === nothing && return isempty(v.fault) ? told("Running the program…") : told(fault_words(v), colours.accent)
    model = if e === nothing
      v.view
    else
      zoomed_node(e, v.view) || (v.view.height = view_high(v, e))
      fillable(v, (:node, v.view), bare_view(in_page(e, v.view)), wide=:grow)
    end
    Column(width(grow=grow), Alignment.Start, name="SolidCraft", model)
  end
end

# The button that writes the design to a file is beside the block's top right
# corner, under the one that makes the design fill the window
corner_buttons(v::ScriptBlock) = v.view === nothing ? () :
  (corner_button!(v, :export, :export, icon="box-arrow-up", tip="Write the design as a SolidCraft design, or a STEP, STL or GLB file"),)

cursor(::ScriptBlock) = :arrow
own_button(::ScriptBlock) = true
prepare_block!(e, v::ScriptBlock) = (run_program!(v, e); v)
block_tick!(v::ScriptBlock) = (v.next === nothing || take_run!(v); v.saving === nothing || export_done!(v); v)

# --- the levels of the block: its program, and the design --------------------------------

# The ladder's tag for a level is the last word of its name: Program and Design
const SCRIPT_LEVELS = ("the design's program", "the design")

levels(::ScriptBlock) = SCRIPT_LEVELS

"True while the caret is in the lines of the block of `v`, so that the page shows them"
in_lines(v::ScriptBlock) = begin
  b = editor(v).buf
  span = block_lines(b, SOLIDCRAFT, v.n)
  span !== nothing && span[1] <= b.caret[1] <= span[2] && picked(b) != span
end

level(v::ScriptBlock) = in_lines(v) ? 1 : 2

level!(v::ScriptBlock, i::Int) = begin
  e = editor(v)
  b = e.buf
  span = block_lines(b, SOLIDCRAFT, v.n)
  span === nothing && return v
  s, t = span
  if i <= 1
    b.caret = b.anchor = (min(s + 1, t), 0)
  elseif s <= b.caret[1] <= t
    b.caret = b.anchor = (s, 0)
  end
  touch!(e)
  v
end

# --- into the page -----------------------------------------------------------------------

BLOCKS[SOLIDCRAFT] = ScriptBlock
block_name(::Type{ScriptBlock}) = "SolidCraft design"
block_icon(::Type{ScriptBlock}) = "box"
block_insert(::Type{ScriptBlock}) = ("SolidCraft design", ["```$SOLIDCRAFT"; SCRIPT_STARTER; "```"], (2, 0))
block_loading(v::ScriptBlock) = v.next !== nothing

# The lines of a block have the colours of TypeScript
register_language!((SOLIDCRAFT,), LANGUAGES["typescript"])
