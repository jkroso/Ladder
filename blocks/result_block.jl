# The view of a `result` block: what code comes to
#
# A code block in the language `result` shows what Julia code comes to. It
# holds the code, or the name of a Julia file:
#
#     ```result
#     wall.jl
#     ```
#
# A name with no / at its start is beside the page, as in a `view` block. The
# code gets the names that the page's sums give, with their units: a page with
# !`l = 16m` gives the code `l`, which is 16m. Code in the block runs in the
# page's module, as the page's `julia` and `ui` blocks do, so it has the names
# that they make too. It gets the rows of the page's sheets as well, by the
# names that Julia knows them by: the row `Turns` is `turns`. A file runs in a
# module of its own. Before each run, that module gets the names of the page
# that the file uses and doesn't make itself (see `used_names`). So a name that
# the file makes, like a constant N, never changes what the page's sums mean,
# where N is a newton, and a sum never clashes with the file's own constant of
# the same name. The block shows what the code's last line comes to:
#
#   - The bytes of a .glb file show as a model, in the model viewer.
#   - A World, which UI.jl's World.jl makes, shows in a 3D view that the
#     graphics card draws. You can fly round it, and you stay where you were
#     when the code makes it again.
#   - A node draws itself, as it does in a `ui` block.
#   - A Video shows in a player, and a Frame of one shows as a picture: see
#     video/video.jl.
#
# While the page shows the lines of a block that holds its code, they're Julia
# code as the lines of a `julia` block are, with all that Julia code does, but
# for the levels under the code: see "the levels of a `result` block".
#   - Any other value shows as text.
#
# The block is a step of the page's run, as a sum and a sheet are: see
# code/page_run.jl. Its code has the names that the parts over it give, and it
# waits for a part that hasn't given them yet, like a board that a `view` block
# shows while its compiler makes it. Till then the block says what it waits
# for, or shows what the code came to last. The code runs again when one of
# those names has another value, as while you drag a number, when the page's
# code runs with ⌘Return, and when you change the code or save the file.
#
# Code in the block can give the page names: with `t = town()` in it, a sum
# under it like !`t.floor` shows the town's floor. A block that names a file
# takes the names that the file uses from the whole page, as a design takes its
# parameters: a model at the top can have its numbers in the text under it.
#
# Only its first run, a run after a change of the code, and a run after one
# that went wrong run all of the code. Each other run leaves out the lines that
# make something that stays: a function, a type, a constant, or what `@use`
# loads (see `lasting`). So a drag doesn't make Julia compile the functions
# again, and a model keeps up with the number. A model stays turned as it was,
# and as big. What the code came to last shows until it comes back.
#
# A line like `aspect: 16:9` sets the shape of a model, as in a `view` block.
# While the mouse is over a model, a button beside the block's top right
# corner makes the model fill the window. A block that names a file has a
# button that goes to the file too, as a click with ⌘ held does.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe carry! with_theme handled cursor redraw_in! STLViewer WorldView World show!
@use "../dates" time_text
@use "../markdown" words
@use "./sheet" parts shown
@use "../html_ui" ui_html
@use "../html_runtime" data_table
@use "../base" exports...
@use "./takeoff_view" exports...
@use "../window/fill_view" exports...
@use "./live_view" exports...
@use "./view_block" exports...
@use "../code/julia_levels" julia_part
@use "../code/page_gave" Gave
@use "../code/levels_view" BLOCK_LEVELS page_block
@use "../window/showed_before" in_tab!

export RESULT, ResultBlock, PAGE_RUNS, count_run!, RESULT_MODULES, result_named, page_sums, lasting,
       made_name, used_names, ends_lasting, result_module, result_run, file_uses, given_names_of, glb_bytes,
       reloading_shown, result_fills, result_content, result_html, RESULT_LEVELS, code_part

const RESULT = "result"
push!(BLOCK_ICONS, "code-square")

"What a `result` block shows: what its code, or the Julia file that it names, comes to"
@def mutable struct ResultBlock <: SemanticUI
  n::Int = 0                               # its place among the page's `result` blocks
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  lines::Any = nothing                     # the lines that it was last read from
  source::Vector{String} = String[]        # those lines, with each line of settings left empty: its code, or the name of its file
  settings::Vector{String} = String[]      # its lines of settings, like `aspect: 16:9`, as they're written
  aspect::Float64 = 0.0                    # its width over its height, from its line `aspect:`, or 0 when it has none
  named::String = ""                       # the name of the file that it runs, as it's written, or "" when the block holds the code
  file::String = ""                        # that file's whole path, as `view_target` gives it
  source_code::String = ""                 # cached join(source, "\n") for inline blocks
  code::String = ""                        # the code that ran last
  saved::Float64 = 0.0                     # when the file had been saved, as the last run found it
  given::Any = nothing                     # what the code ran from then: the names that it uses with their values, how many times the page's code had run, and its module
  asked::Any = nothing                     # the code, when its file was saved, and what it runs from, for the run now: see `block_job`
  gave::Gave = Gave()                      # the names that it gave the page then
  whole::Bool = true                       # the run now, or the last one, ran all of the code
  ready::Bool = false                      # a run has come back
  value::Any = nothing                     # what the code came to last
  text::String = ""                        # that value as text, when it shows as text
  node::Any = nothing                      # what shows it: the viewer of a model, a Shown for a node, or nothing for text
  fault::String = ""                       # what went wrong in the last run, or ""
  parts::Dict{Any,Any} = Dict{Any,Any}()
end

"How many times the `julia` code of each page has run with ⌘Return, by the page's path as `page_key` gives it. A `result` block runs again when it's more."
const PAGE_RUNS = Dict{String,Int}()

# What `code_runs` found in it for the path of each page, until code of some page runs again. One frame asks for the
# number dozens of times, and each time the key took a look at the disk to find the file's real path.
const RUNS_FOUND = Dict{String,Int}()
const RUNS_LOCK = ReentrantLock()

"Count a run of the code of the page at `path`"
count_run!(path::AbstractString) = begin
  key = page_key(path)
  lock(RUNS_LOCK) do
    PAGE_RUNS[key] = get(PAGE_RUNS, key, 0) + 1
    empty!(RUNS_FOUND)
  end
  nothing
end

"The module that the Julia file of a `result` block runs in, for each page and file: see `result_module`"
const RESULT_MODULES = Dict{Tuple{String,String},Module}()

"""
The name of the Julia file that the lines `source` of a `result` block give,
as it's written, or "" when they hold code. Such a block has one line, a name
or a path that ends in .jl, with no space in it.
"""
result_named(source) = begin
  lines = filter(l -> !isempty(strip(l)), source)
  length(lines) == 1 && occursin(r"^[^\s()\[\]{}\"'`=,;#]+\.jl$", strip(lines[1])) ? String(strip(lines[1])) : ""
end

reread!(v::ResultBlock, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  # A line of settings is no code. It's left empty, so each line of the code keeps its number in the page.
  set = [i for i in eachindex(lines) if view_setting(lines[i]) !== nothing]
  v.settings = String.(lines[set])
  said = filter(!isnothing, view_setting.(v.settings))
  v.aspect = isempty(said) ? 0.0 : aspect_of(last(said)[2])
  v.source = [i in set ? "" : String(l) for (i, l) in enumerate(lines)]
  v.source_code = join(v.source, "\n")
  v.named = result_named(v.source)
  v.file = isempty(v.named) ? "" : view_target(editor(v), [v.named])
  v
end

"""
The sums of the page of `e` that give a name, each with what it came to, as
the page's run has it: !`l = 16m` gives `:l => 16m`. A sum that went wrong, or
that hasn't run, is left out. The blocks of diagrams and boards that Ladder's
extensions show read the page's numbers here.
"""
page_sums(e) = begin
  out = Dict{Symbol,Any}()
  for (_, code, n) in given_and_sums(e, typemax(Int), true)[2]
    value = sum_came(e, code, n)
    value === nothing || (out[Symbol(sum_name(code))] = something(value))
  end
  out
end

"""
True when `ex`, an expression at the top of some code, makes or loads
something that stays: a function, a macro, a type, a constant, a module, or
the names that `using`, `import` or `@use` loads. A docstring or a macro round
one of those, like `@kwdef struct …`, is one too. A `result` block makes them
again only when its code changes: see `result_run`.
"""
lasting(ex) = begin
  ex isa Expr || return false
  ex.head in (:function, :macro, :struct, :abstract, :primitive, :const, :module, :using, :import, :export, :public) && return true
  if ex.head == :(=)
    # f(x) = …, with a type or a `where` after it, or not
    left = ex.args[1]
    while Meta.isexpr(left, (:where, :(::)))
      left = left.args[1]
    end
    return Meta.isexpr(left, :call)
  end
  ex.head == :macrocall || return false
  name = ex.args[1]
  name = name isa GlobalRef ? name.name : Meta.isexpr(name, :.) && name.args[end] isa QuoteNode ? name.args[end].value : name
  name == Symbol("@use") || lasting(ex.args[end])
end

"""
The name that `ex`, an expression at the top of some code, gives a value: the
name of a function, a constant, a type or a global, like `f` for `f(x) = 2x`.
It's nothing for any other expression.
"""
made_name(ex) = begin
  while Meta.isexpr(ex, :macrocall)
    ex = ex.args[end]
  end
  Meta.isexpr(ex, (:const, :global)) && (ex = ex.args[1])
  ex isa Expr || return nothing
  target = ex.head in (:(=), :function, :abstract) ? ex.args[1] : ex.head == :struct ? ex.args[2] : nothing
  # f(x)::T where T, and P{T} <: Q
  while target isa Expr && target.head in (:where, :(::), :call, :curly, :(<:))
    target = target.args[1]
  end
  target isa Symbol ? target : nothing
end

"""
The names that `code` uses and doesn't give a value at its top level. A file
of a `result` block gets the page's sums with these names, and no others: a
sum with the name of the file's own constant, like `tubes`, would clash with it.
"""
used_names(code) = begin
  all = try Meta.parseall(code) catch; return Set{Symbol}() end
  used = Set{Symbol}()
  walk(x) = x isa Symbol ? push!(used, x) : x isa Expr ? foreach(walk, x.args) : nothing
  walk(all)
  setdiff!(used, filter(!isnothing, made_name.(all.args)))
end

"True when the last expression of `code` makes something that stays, so a run that leaves out such lines doesn't change what the code comes to"
ends_lasting(code) = begin
  all = try Meta.parseall(code) catch; return false end
  i = findlast(x -> !(x isa LineNumberNode), all.args)
  i !== nothing && lasting(all.args[i])
end

"""
The module that the Julia file `file` of a `result` block of the page of `e`
runs in. It has the names that a page's code has (see `usual_module`), and
it's kept for the page and the file, so what the file made stays between runs.
"""
result_module(e, file::AbstractString) = begin
  key = isempty(e.buf.path) ? "" : page_key(e.buf.path)
  length(RESULT_MODULES) > 128 && empty!(RESULT_MODULES)
  get!(RESULT_MODULES, (key, file)) do
    usual_module(e, Symbol("⭒", Base.Filesystem.contractuser(file)), isempty(key) ? nothing : key)
  end
end

"""
Run `code` in the module `m`, as the file at `path` and in the folder `dir`.
With `whole`, all of it runs. Without, the lines that make something that
stays are left out, since they were made when the code last ran whole. `values`
is each name of the page with its value, which the module gets first: a file's
module has none of the page's names but these. A name that the module can't
take, like one that the code already used as a unit's, keeps what it had. It
gives true and what the code came to, or false and what went wrong, and then
the names that the code gave a value before that. It runs in the worker
thread: see code/page_run.jl.
"""
result_run(m, code, path, dir, whole, values) = begin
  gave, now = Symbol[], nothing   # the names of the lines that ran, and of the one that runs now
  next!(ex) = begin
    now === nothing || push!(gave, now)
    now = made_name(ex)
    whole || !lasting(ex) ? own_units(m, ex) : nothing
  end
  try
    for (name, value) in something(values, ())
      try Core.eval(m, Expr(:(=), name, QuoteNode(value))) catch end
    end
    value = in_folder(() -> include_string(next!, m, code, path), dir)
    now === nothing || push!(gave, now)
    (true, value, gave)
  catch err
    # Julia says which line of the code it was. The long name that Julia has for the module says nothing more.
    said = replace(trouble(err), r" in `Main\.[^`]*`" => "")
    (false, err isa LoadError ? "Line $(err.line) of $(basename(err.file)): $said" : said, gave)
  end
end

"True when `x` is the bytes of a .glb file, which show as a model"
glb_bytes(x) = x isa Vector{UInt8} && length(x) >= 12 && x[1:4] == b"glTF"

"""
Show `value`, what the code of `v` came to, or what went wrong when `ok` is
false. A model goes to the block's viewer, which keeps how it's turned.
"""
show_result!(v::ResultBlock, ok::Bool, value) = begin
  v.ready = true
  v.fault = ok ? "" : String(value)
  # Code that ends with a function comes to what it came to when it last ran whole
  (ok && (v.whole || !ends_lasting(v.code))) || return v
  v.value = value
  if glb_bytes(value)
    v.node isa STLViewer || (v.node = own!(v, STLViewer(path=isempty(v.file) ? editor(v).buf.path : v.file, height=MODEL_HEIGHT, foot=false)))
    show!(v.node, value)
    return v
  end
  if value isa World
    v.node isa WorldView || (v.node = own!(v, WorldView(height=MODEL_HEIGHT)))
    show!(v.node, value)
    return v
  end
  # A relative path, like fs"plan.pdf", is beside the page or the file, as it is for a live block
  node = try
    changer = Base.invokelatest(present_code, value, editor(v), v.code, v)
    changer !== nothing ? changer : in_folder(() -> Base.invokelatest(present, value), isempty(v.file) ? run_place(editor(v))[2] : dirname(v.file))
  catch err
    v.fault = shown_fault(err, catch_backtrace())
    return v
  end
  if node === nothing
    v.node = nothing
    v.text = value isa AbstractString ? String(value) : try Base.invokelatest(value_text, value) catch err; trouble(err) end
  else
    shown = Shown(value=node, of=value)
    node isa SemanticUI && own!(shown, node)
    # A node that carries on from the one before, like a chooser that slides to its choice, gets what that one had
    if v.node isa Shown && typeof(v.node.value) === typeof(node)
      try Base.invokelatest(carry!, node, v.node.value) catch end
    end
    v.node = own!(v, shown)
  end
  v
end

"True while `v` is running all of its code again, which can redefine the types and methods of the node that it showed last"
reloading_shown(v::ResultBlock) = v.whole && v.node isa Shown && !stays_shown(v.node.value) && step_state(editor(v), RESULT, v.n) == :runs

"What fills the window when you click the button beside the `result` block `v`: its model, or the diagram or the video that its code made, or nothing"
result_fills(v::ResultBlock) = !(v.ready && isempty(v.fault)) || reloading_shown(v) ? nothing :
                               v.node isa Union{STLViewer,WorldView} ? (:node, v.node) :
                               v.node isa Shown && isempty(v.node.fault) ? fill_what(v.node.value) : nothing

"True when the `result` block `v` shows a part with a frame of its own, like the player of a video that its code made, with no card round it"
shows_bare(v::ResultBlock) = v.ready && isempty(v.fault) && !reloading_shown(v) && v.node isa Shown && isempty(v.node.fault) &&
  (try Base.invokelatest(bare, v.node.value) catch; false end)

"What the `result` block `v` shows: a model by itself, or what the code came to or what went wrong, in the block's frame"
result_content(v::ResultBlock, e) = begin
  if v.ready && isempty(v.fault) && v.node isa Union{STLViewer,WorldView}
    zoomed_node(e, v.node) || (v.node.height = view_high(v, e))
    return bare_view(in_page(e, v.node))
  end
  shows_bare(v) && return bare_view(v.node)
  reloading = reloading_shown(v)
  content = !isempty(v.fault) ? note(v.fault, colours.accent) :
            (!v.ready || reloading) ? Box(padding(4px, 6px), label((waits = waits_for(e, RESULT, v.n)) !== nothing ? "Waiting for $waits…" : "Running $(isempty(v.named) ? "the code" : v.named)…", 12px, color=colours.dim)) :
            v.node !== nothing ? v.node : note(v.text, colours.ink)
  isempty(v.named) && return Column(block_look()..., padding(6px), name="Result", content)
  ts = v.saved > 0 ? v.saved : mtime(v.file)
  about = v.named * "  ·  Changed " * time_text("%-d %b %Y, %H:%M", ts)
  Column(block_look()..., padding(6px), child_gap=8px, name="Result", content, Box(padding(4px, 0px), label(about, 12px, color=colours.dim)))
end

describe(v::ResultBlock) = begin
  e = editor(v)
  told(words) = Column(block_look()..., name="Result", block_note(words))
  all(l -> isempty(strip(l)), v.source) &&
    return told("Write Julia code in this block, or the name of a Julia file like model.jl, to show what it comes to")
  if !isempty(v.named) && !isfile(v.file)
    # A page from a web server runs a copy of the file, which may still be on its way
    url = in_browser(e.buf.path) && !isempty(v.file) ? remote_src(e, v.named) : nothing
    why = url === nothing ? nothing : view_coming(e, url, v.file)
    return told(something(why, "$(v.named) isn't there"))
  end
  page_runs(e) || return told("The code of this block doesn't run here")
  # A page that another page shows has no frames of its own, so the block looks whether its code is back
  in_background(e) || step_state(e, RESULT, v.n) in (nothing, :done) || redraw_in!(v, 0.05)
  with_theme(component_theme(e.zoom)) do
    content = result_content(v, e)
    what = result_fills(v)
    # A block that names a file has a button that goes to it. A model has one that makes it fill the window.
    f = if !isempty(v.file)
      g = fillable(v, (:go, v.file), content, wide=:grow)
      g isa Fillable && (g.also = what)
      g
    elseif what !== nothing
      fillable(v, what, content, wide=:grow)
    else
      delete!(fills(e), objectid(v))
      content
    end
    Box(width(grow=grow), Alignment.Start, f)
  end
end

# The block's button stands for what it shows, so a model or a diagram in it has no button of its own
own_button(::ResultBlock) = true

# The block is a card while it's selected, however short: its frame, or the table, the video or the model that it shows
pick_look(::ResultBlock, high) = :shadow

"Show the file of the `result` block `v` in the window, as a click on a link to it does: in the page's tab. ⌘⌥← comes back."
go_view!(v::ResultBlock) = (e = top_editor(editor(v)); isfile(v.file) && in_tab!(() -> show_path!(e, v.file), e); handled)

cursor(::ResultBlock) = :arrow

# A click is the model's, or goes on to the document, which picks the block. A ⌘-click opens no file: the block's
# button goes to it.

"The `result` block as HTML: its table, its UI node, its text value, or a link to its file"
result_html(e, v::ResultBlock) = begin
  escaped(s) = replace(s, '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '"' => "&quot;")
  if v.ready && isempty(v.fault)
    shown = v.node isa Shown ? v.node.value : nothing
    if shown isa ValueTable
      t = shown.values
      return data_table("Table", "", t.rows; numbers=t.numbers,
                        after=t.more ? "\n<p><em>The table has more rows than these.</em></p>" : "")
    elseif v.node !== nothing && !(v.node isa Shown && !isempty(v.node.fault))
      made = try ui_html(e, v.node) catch; nothing end
      made === nothing || return made
    else
      return "<pre>" * escaped(v.text) * "</pre>"
    end
  end
  isempty(v.named) ? nothing : "<p><a href=\"$(escaped(v.named))\">$(escaped(v.named))</a></p>"
end

# --- the levels of a `result` block -----------------------------------------------------------
#
# A block has two levels, as any block has: its lines, and what they make. In
# a block that holds its code, the lines are Julia code as the lines of a
# `julia` block are, with all that Julia code does: ⌘Return runs a piece of
# them and shows what it comes to in a box. So its lower level is named for
# code and not for text. The block doesn't have the levels that a `julia` block
# has under its code, like its inferred code and its assembly: the ladder is
# for going between the code and what it makes.

"The levels of a `result` block that holds its code: the code, then what it comes to"
const RESULT_LEVELS = ("the block's Julia code", BLOCK_LEVELS[2])

block_julia(::Type{ResultBlock}, lines) = begin
  source = String[view_setting(l) === nothing ? String(l) : "" for l in lines]
  isempty(result_named(source)) ? source : nothing
end

"The Julia code of the block `v`, whose lines are `span`, as the part that Julia code has, or nothing for a block that names a file"
code_part(v::ResultBlock, span) = julia_part(editor(v), min(span[1] + 1, span[2]))

own_levels(v::ResultBlock) = page_block(v) !== nothing

levels(v::ResultBlock) = begin
  span = page_block(v)
  span === nothing && return levels(v.parent)
  code_part(v, span) === nothing ? BLOCK_LEVELS : RESULT_LEVELS
end

# --- a `result` block in the page's run -------------------------------------------------------
#
# A block is a step of the page's run: see code/page_run.jl. The run asks it
# for its code when the parts over it are done, runs the code, and hands it
# what the code came to.

"The `n`th `result` block of the page of `e`, once the window has made it"
result_at(e, n::Int) = (v = get(e.nodes, (:block, RESULT, e.buf.path, n), nothing); v isa ResultBlock ? v : nothing)

"True when the `result` block `v` has code, or the file that it names is there"
runs_code(v::ResultBlock) = !all(l -> isempty(strip(l)), v.source) && (isempty(v.named) || isfile(v.file))

"The names that the code of each file uses and doesn't make itself, by the file's path, with when it was saved"
const FILE_USES = Dict{String,Tuple{Float64,Vector{String}}}()

file_uses(path) = begin
  (isempty(path) || !isfile(path)) && return String[]
  at = mtime(path)
  had = get(FILE_USES, path, nothing)
  had !== nothing && had[1] == at && return had[2]
  length(FILE_USES) > 200 && empty!(FILE_USES)
  names = sort!(String[String(n) for n in used_names(read(path, String))])
  FILE_USES[path] = (at, names)
  names
end

# A file takes the names that it uses from the whole page, as a design takes its parameters
block_takes(::Type{ResultBlock}, e, n::Int) = (v = result_at(e, n); v === nothing ? String[] : file_uses(v.file))

"The names that the code of a `result` block makes, or nothing when it also loads some that it doesn't say, as `@use` and `include` do"
made_names(code) = begin
  all = try Meta.parseall(code) catch; return String[] end
  loads(x) = x isa Expr && (x.head in (:using, :import) || x.head == :macrocall && x.args[1] == Symbol("@use") || Meta.isexpr(x, :call) && x.args[1] == :include)
  any(loads, all.args) ? nothing : unique!(String[String(x) for x in made_name.(all.args) if x !== nothing])
end

block_will_give(::Type{ResultBlock}, e, n::Int) = begin
  v = result_at(e, n)
  code = if v === nothing || v.lines === nothing
    # The window hasn't made its view yet, so its lines say what it will give
    span = block_lines(e.buf, RESULT, n)
    source = span === nothing ? nothing : block_julia(ResultBlock, e.buf.lines[span[1]+1:span[2]-1])
    source === nothing ? "" : join(source, "\n")
  else
    isempty(v.file) ? v.source_code : ""
  end
  # A file runs in a module of its own, and gives the page nothing
  isempty(code) ? String[] : get!(() -> made_names(code), e.flows, (:result_gives, code))
end

"""
The names of `all` that `code` gives a value on each run, like `bom` for
`bom = …`, and the ones that stay once a run has made them, like a function: see `lasting`
"""
given_names_of(code) = begin
  all = try Meta.parseall(code) catch; return (Symbol[], Symbol[]) end
  names(xs) = unique!(Symbol[n for n in made_name.(xs) if n !== nothing])
  (names(filter(!lasting, all.args)), names(filter(lasting, all.args)))
end

"How many times the code of the page of `e` has run with ⌘Return"
code_runs(e) = isempty(e.buf.path) ? 0 : lock(RUNS_LOCK) do
  get!(() -> get(PAGE_RUNS, page_key(e.buf.path), 0), RUNS_FOUND, e.buf.path)
end

# The code runs again when its file is saved, and when the page's code has run. While the page shows the block's lines,
# what the view last read of them holds, so code that you're still typing doesn't run.
block_names_version(::Type{ResultBlock}, e, n::Int) = begin
  v = result_at(e, n)
  v === nothing ? UInt(1) : hash((v.lines, isempty(v.file) ? 0.0 : mtime(v.file), code_runs(e))) | UInt(1)
end

"""
The values of `names`, by name, that the code of the block `v` can use: the
names in it, or all of them when it uses the page's own code, as a function of
a `julia` block can read any name. The code runs again when one of them has another value.
"""
values_for(v::ResultBlock, e, code, names) = begin
  uses = isempty(v.file) ? get!(() -> code_words(code), v.parts, (:uses, code)) : Set{Symbol}(Symbol.(file_uses(v.file)))
  all = isempty(v.file) && (:include in uses || :eval in uses || any(in(uses), own_code_names(e)))
  Dict{Symbol,Any}(k => x for (k, x) in names if all || k in uses)
end

"Each name in `code`"
code_words(code) = begin
  out = Set{Symbol}()
  walk(x) = x isa Symbol ? push!(out, x) : x isa Expr ? foreach(walk, x.args) : x isa QuoteNode ? walk(x.value) : nothing
  walk(try Meta.parseall(code) catch; nothing end)
  out
end

block_gives_itself(::Type{ResultBlock}) = true

block_job(::Type{ResultBlock}, e, n::Int, names) = begin
  v = result_at(e, n)
  (v === nothing || !runs_code(v)) && return nothing
  ours = isempty(v.file)
  saved = ours ? 0.0 : mtime(v.file)
  code = ours ? v.source_code : read(v.file, String)
  # The page's code made the names that the code uses
  own = running_code(identity, e)
  m = ours ? own : result_module(e, v.file)
  given = (values_for(v, e, code, names), code_runs(e), m)
  new = v.given === nothing || code != v.code || saved != v.saved || v.given[3] !== m
  # With the same values, what it came to last still holds
  !new && isempty(v.fault) && (try isequal(given, v.given) catch; false end) && return (gave=v.gave,)
  # A run after one that went wrong runs all of the code, since what went wrong could be a line that stays
  v.whole = new || !isempty(v.fault)
  v.asked = (code, saved, given)
  # The code in the block runs as the page, with the number that each of its lines has in the page
  path, dir = ours ? run_place(e) : (v.file, dirname(v.file))
  span = block_lines(e.buf, RESULT, n)
  text, whole = ours && span !== nothing ? "\n"^span[1] * code : code, v.whole
  gives, stays = ours ? given_names_of(code) : (Symbol[], Symbol[])
  (; gives, stays, run=() -> result_run(m, text, path, dir, whole, ours ? nothing : given[1]))
end

block_came!(::Type{ResultBlock}, e, n::Int, ok::Bool, value, gave) = begin
  v = result_at(e, n)
  (v === nothing || v.asked === nothing) && return nothing
  v.code, v.saved, v.given = v.asked
  v.gave = gave
  show_result!(v, ok, value)
  redraw_in!(v, 0)
  nothing
end

BLOCKS[RESULT] = ResultBlock
block_name(::Type{ResultBlock}) = "Result"
block_icon(::Type{ResultBlock}) = "code-square"
block_insert(::Type{ResultBlock}) = ("Result", ["```$RESULT", "", "```"], (2, 0))
block_is_code(::Type{ResultBlock}) = true
block_html(e, v::ResultBlock) = result_html(e, v)
block_loading(v::ResultBlock) = step_state(editor(v), RESULT, v.n) == :runs
