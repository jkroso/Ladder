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
# names that Julia knows them by: the row `Turns` is `turns` (see
# `sheet_rows`). A file runs in a module of its own. Before each run,
# that module gets the sums whose names the file uses and doesn't make itself
# (see `used_names`). So a name that the file makes, like a constant N, never
# changes what the page's sums mean, where N is a newton, and a sum never
# clashes with the file's own constant of the same name. The block shows what
# the code's last line comes to:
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
# The code runs again when a sum of the page that it can use changes, as
# while you drag a number, when the page's code runs with ⌘Return, and when you
# change the code or save the file. Code in the block can give the page names:
# with `t = town()` in it, a sum like !`t.floor` shows the town's floor. Each
# sum that uses such a name, or a name that such a sum gives, runs again when
# the code comes back (see `followers`). A change to those sums doesn't run the
# code again. Only its first run, a run after a change, and a run after
# one that went wrong run all of it. Each other run leaves out the lines that
# make something that stays: a function, a type, a constant, or what `@use`
# loads (see `lasting`). So a drag doesn't make Julia compile the functions
# again, and a model keeps up with the number. A model stays turned as it was,
# and as big. The code runs in a thread of its own, as the code of a page does,
# so the window goes on drawing while slow code runs. What it came to last
# shows until it comes back.
#
# In a window, the code waits for the parts over the block that give the names
# that it uses: a sum that hasn't run yet, or a block that still works, like a
# board that a `view` block shows while its compiler makes it (see
# `waits_over`). Till then the block says what it waits for, or shows what the
# code came to last. So the code never fails only because a name comes late.
# Code that gives names, like `bom = bom_cost(…)`, makes the block a step of
# the page's run, and the sums under it that use those names wait for it too:
# see "a `result` block in the page's run".
#
# A line like `aspect: 16:9` sets the shape of a model, as in a `view` block.
# While the mouse is over a model, a button beside the block's top right
# corner makes the model fill the window. A block that names a file has a
# button that goes to the file too, as a click with ⌘ held does.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe carry! with_theme handled cursor redraw_in! STLViewer WorldView World show!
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
@use "../code/levels_view" BLOCK_LEVELS page_block
@use "../window/showed_before" in_tab!

export RESULT, ResultBlock, RESULT_WAIT, PAGE_RUNS, RESULT_MODULES, result_named, page_sums, lasting,
       made_name, used_names, ends_lasting, result_module, result_run, followers, forget_followers!, glb_bytes, finish!, result!,
       reloading_shown, result_fills, result_content, result_html, sheet_rows, RESULT_LEVELS, code_part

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
  seen::Int = -1                           # `sums_run` when the page's sums were last read
  sums::Any = nothing                      # the page's sums as they were then: see `page_sums`
  filtered_sums::Any = nothing             # cached filtered sums for the last seen sums_run
  filtered_seen::Int = -2                  # sums_run when filtered_sums was computed
  wanted::Set{Symbol} = Set{Symbol}()      # the names of sums that its file's code uses: see `used_names`
  follow::Set{Symbol} = Set{Symbol}()      # the names that the sums which follow what its code gives give: see `followers`
  given::Any = nothing                     # the sums, how many times the page's code had run, and the rows of the page's sheets, when the code last ran
  lent::Set{Symbol} = Set{Symbol}()        # the names of rows of the page's sheets that its code has been given: see `sheet_rows`
  task::Any = nothing                      # the run that hasn't come back yet
  whole::Bool = true                       # that run, or the last one, ran all of the code
  ready::Bool = false                      # a run has come back
  value::Any = nothing                     # what the code came to last
  text::String = ""                        # that value as text, when it shows as text
  node::Any = nothing                      # what shows it: the viewer of a model, a Shown for a node, or nothing for text
  fault::String = ""                       # what went wrong in the last run, or ""
  parts::Dict{Any,Any} = Dict{Any,Any}()
end

"How many seconds a `result` block waits for its code, before the window goes on drawing with what the code came to last"
const RESULT_WAIT = 0.03

"How many times the `julia` code of each page has run with ⌘Return, by the page's path as `page_key` gives it. A `result` block runs again when it's more."
const PAGE_RUNS = Dict{String,Int}()

"""
What the rows of the sheets of the page of `e` come to, by the names that
Julia knows them by: the row `Turns` is `turns`, and `Living width` is
`living_width`. The code in a `result` block gets them, as it gets the page's
sums, and runs again when one changes. A name that a sum of the page gives is
left out, since the page's code has it already.

So is a name that `code` makes, and a row or a sum that uses one, or uses a
name that does. Those change after each run, and must not make the code run
again.
"""
sheet_rows(e, sums, code) = begin
  SHEET_VALUES[] === nothing && return Dict{Symbol,Any}()
  b = e.buf
  apart = get!(e.flows, (:result_apart, b.path, b.version, code)) do
    all = try Meta.parseall(code) catch; nothing end
    made = Symbol[n for n in (all isa Expr ? made_name.(all.args) : ()) if n !== nothing]
    Tuple(sort!(unique!(vcat(made, collect(followers(e, code)[2])))))
  end
  values = Base.invokelatest(SHEET_VALUES[], e; besides=apart)[1]
  theirs = Set{String}(lowercase(String(name)) for name in keys(sums))
  Dict{Symbol,Any}(Symbol(name) => x for (name, x) in values if Base.isidentifier(name) && !(name in theirs))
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
  v.filtered_seen = -2
  v
end

"""
The sums of the page of `e` that give a name, each with what it came to, as
the page's module has it: !`l = 16m` gives `:l => 16m`. A sum that went wrong,
or that hasn't run, is left out.
"""
page_sums(e) = begin
  b = e.buf
  out = Dict{Symbol,Any}()
  values = get(e.nodes, (:sum_values, b.path), nothing)
  values === nothing && return out
  for (_, code, n) in given_and_sums(e, typemax(Int), true)[2]
    haskey(values, (code, n)) || continue
    shown = get(e.nodes, (:inline, b.path, code, n), nothing)
    (shown isa Tuple && !shown[2]) || continue
    out[Symbol(sum_name(code))] = values[(code, n)]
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
stays are left out, since they were made when the code last ran whole. `sums`
is each name of the page's sums with its value, which the module gets first:
a file's module has none of the page's names but these. A name that the module
can't take, like one that the code already used as a unit's, keeps what it
had. It gives true and what
the code came to, or false and what went wrong. It runs in a thread of its
own: see `result!`.
"""
result_run(m, code, path, dir, whole, sums) = try
  for (name, value) in something(sums, ())
    try Core.eval(m, Expr(:(=), name, QuoteNode(value))) catch end
  end
  (true, in_folder(() -> include_string(ex -> whole || !lasting(ex) ? own_units(m, ex) : nothing, m, code, path), dir))
catch err
  # Julia says which line of the code it was. The long name that Julia has for the module says nothing more.
  said = replace(trouble(err), r" in `Main\.[^`]*`" => "")
  (false, err isa LoadError ? "Line $(err.line) of $(basename(err.file)): $said" : said)
end

"""
The sums of the page of `e` that follow what `code`, the code of a `result`
block, gives at its top: each sum that uses a name that the code makes, like
!`t.floor` when the code says `t = town()`, and each sum that uses a name that
one of those gives. It gives the code of each, and which one of the page's
sums with that code it is, as `made` keeps them, and the names that they give.
"""
followers(e, code) = begin
  all = try Meta.parseall(code) catch; nothing end
  names = Set{Symbol}(all isa Expr ? filter(!isnothing, made_name.(all.args)) : ())
  b = e.buf
  codes = String[m[1] for i in inline_lines(e, b) for m in eachmatch(r"!`([^`]+)`", b.lines[i])]
  follow, gave = falses(length(codes)), Set{Symbol}()
  more = !isempty(names)
  while more
    more = false
    for (i, c) in enumerate(codes)
      (follow[i] || !follows(c, names)) && continue
      follow[i] = more = true
      name = sum_name(c)
      name === nothing || (push!(names, name); push!(gave, name))
    end
  end
  counts = Dict{String,Int}()
  out = Tuple{String,Int}[]
  for (i, c) in enumerate(codes)
    n = counts[c] = get(counts, c, 0) + 1
    follow[i] && push!(out, (c, n))
  end
  (out, gave)
end

"Forget what the sums that follow what the code of `v` gives came to, so they run again with what it gave this time, when their lines are next laid out"
forget_followers!(v::ResultBlock) = begin
  e = editor(v)
  sums, v.follow = followers(e, v.code)
  v.filtered_seen = -2
  for (code, n) in sums
    key = (:inline, e.buf.path, code, n)
    get(e.nodes, key, nothing) isa Union{Tuple,Shown} && delete!(e.nodes, key)
  end
  # In a window, the sums are steps of the page's run, which takes back what it was working out for them
  isempty(sums) || rerun_sums!(e, sums)
  v
end

"True when `x` is the bytes of a .glb file, which show as a model"
glb_bytes(x) = x isa Vector{UInt8} && length(x) >= 12 && x[1:4] == b"glTF"

"Take what the run of `v` came to, if the run has come back: a model goes to the block's viewer, which keeps how it's turned"
finish!(v::ResultBlock) = begin
  t = v.task
  (t === nothing || !istaskdone(t)) && return v
  v.task = nothing
  ok, value = try fetch(t) catch err; (false, trouble(err)) end
  v.ready = true
  v.fault = ok ? "" : String(value)
  ok && isempty(v.file) && forget_followers!(v)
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
    in_folder(() -> Base.invokelatest(present, value), isempty(v.file) ? run_place(editor(v))[2] : dirname(v.file))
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

"""
Run the code of the `result` block `v` again, when the code changed, or the
file was saved, or the sums of the page of `e` changed, or the page's code ran,
since its last run. It runs in a thread of its own, after any code of a page
that runs now. The window waits `RESULT_WAIT` seconds for it, so quick code
shows what it came to in the same frame, and a model doesn't fall behind a
number that you drag.
"""
result!(v::ResultBlock, e) = begin
  finish!(v)
  delete!(v.parts, :waits)
  # The sums run as their lines are laid out, so `sums_run` says when they may have changed
  sums_changed = v.seen != sums_run[]
  sums_changed && (v.seen = sums_run[]; v.sums = page_sums(e); v.filtered_seen = -2)
  v.task === nothing || (redraw_in!(v, 0.05); return v)
  ours = isempty(v.file)
  saved = ours ? 0.0 : mtime(v.file)
  code = ours ? v.source_code : saved == v.saved ? v.code : read(v.file, String)
  # A file gets the sums whose names its code uses, and runs again only when one of those changes
  if !ours && (code != v.code || v.given === nothing)
    v.wanted = used_names(code)
    v.filtered_seen = -2
  end
  # Fast path: skip filtering sums when nothing changed since last run
  runs = isempty(e.buf.path) ? 0 : get(PAGE_RUNS, page_key(e.buf.path), 0)
  new = v.given === nothing || code != v.code || saved != v.saved
  # The code in the block gets the rows of the page's sheets by name too
  rows = ours ? sheet_rows(e, v.sums, code) : nothing
  if !new && v.filtered_seen == v.seen && v.given[2] == runs && isequal(v.given[3], rows)
    return v
  end
  # The sums that follow what the code gives change after each run, and don't make it run again
  sums = if v.filtered_seen == v.seen && v.filtered_sums !== nothing
    v.filtered_sums
  else
    fs = ours ? filter(((k, _),) -> !(k in v.follow), v.sums) : filter(((k, _),) -> k in v.wanted, v.sums)
    v.filtered_sums = fs
    v.filtered_seen = v.seen
    fs
  end
  given = (sums, runs, rows)
  (new || !isequal(given, v.given)) || return v
  # A part over the block that gives a name that the code uses isn't done yet, like a board that its compiler still makes
  waits = waits_over(e, v.first, ours ? code_uses(v, code) : v.wanted)
  waits === nothing || (v.parts[:waits] = waits; return v)
  # The page's code made the names that the code uses. A page from somebody else runs none.
  m = try
    ours ? in_folder(() -> running_code(identity, e), run_place(e)[2]) : (running_code(identity, e); result_module(e, v.file))
  catch err
    v.fault, v.ready, v.given, v.code, v.saved = trouble(err), true, given, code, saved
    return v
  end
  # A run after one that went wrong runs all of the code, since what went wrong could be a line that stays
  v.whole = new || !isempty(v.fault)
  v.code, v.saved, v.given = code, saved, given
  # The code in the block runs as the page, with the number that each of its lines has in the page
  path, dir = ours ? run_place(e) : (v.file, dirname(v.file))
  # A name that the page's own code makes stays the page's: a row of a sheet never takes its place
  lend = ours ? filter(((name, _),) -> name in v.lent || !Base.invokelatest(isdefined, m, name), rows) : nothing
  ours && union!(v.lent, keys(lend))
  text, whole, sums = ours ? "\n"^v.first * code : code, v.whole, ours ? lend : sums
  before_ref = Ref{Any}(LAST_RUN[])
  v.task = LAST_RUN[] = Threads.@spawn begin
    prev = before_ref[]
    before_ref[] = nothing
    prev === nothing || try wait(prev) catch end
    try
      Base.invokelatest(result_run, m, text, path, dir, whole, sums)
    finally
      LAST_RUN[] === current_task() && (LAST_RUN[] = nothing)
    end
  end
  # A test waits for every run, as it does for the code of a page; while actively scrubbing, never block the UI thread
  wait_s = !isfinite(RUN_WAIT[]) ? Inf : scrubbing(e) ? 0.0 : RESULT_WAIT
  until = time() + wait_s
  while wait_s > 0 && !istaskdone(v.task) && time() < until
    sleep(0.001)
  end
  finish!(v)
  # The sums under the block run after it's laid out, so another frame reads those too
  redraw_in!(v, 0)
  v
end

"True while `v` is running all of its code again, which can redefine the types and methods of the node that it showed last"
reloading_shown(v::ResultBlock) = v.task !== nothing && v.whole && v.node isa Shown

"What fills the window when you click the button beside the `result` block `v`: its model, or the diagram or the video that its code made, or nothing"
result_fills(v::ResultBlock) = !(v.ready && isempty(v.fault)) || reloading_shown(v) ? nothing :
                               v.node isa Union{STLViewer,WorldView} ? (:node, v.node) :
                               v.node isa Shown && isempty(v.node.fault) ? fill_what(v.node.value) : nothing

"What the `result` block `v` shows: a model by itself, or what the code came to or what went wrong, in the block's frame"
result_content(v::ResultBlock, e) = begin
  if v.ready && isempty(v.fault) && v.node isa Union{STLViewer,WorldView}
    zoomed_node(e, v.node) || (v.node.height = view_high(v, e))
    return bare_view(in_page(e, v.node))
  end
  reloading = reloading_shown(v)
  # So does a part with a frame of its own, like the player of a video that the code made
  if v.ready && isempty(v.fault) && !reloading && v.node isa Shown && isempty(v.node.fault) &&
     (try Base.invokelatest(bare, v.node.value) catch; false end)
    return bare_view(v.node)
  end
  content = !isempty(v.fault) ? note(v.fault, colours.accent) :
            (!v.ready || reloading) ? Box(padding(4px, 6px), label(haskey(v.parts, :waits) ? "Waiting for $(v.parts[:waits])…" : "Running $(isempty(v.named) ? "the code" : v.named)…", 12px, color=colours.dim)) :
            v.node !== nothing ? v.node : note(v.text, colours.ink)
  isempty(v.named) && return Column(block_look()..., padding(6px), name="Result", content)
  ts = v.saved > 0 ? v.saved : mtime(v.file)
  about = v.named * "  ·  Changed " * Libc.strftime("%-d %b %Y, %H:%M", ts)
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
  result!(v, e)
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
# In a window, a block whose code gives names, like `bom = bom_cost(…)`, is a
# step of the page's run: see code/page_run.jl. The steps under it that use
# those names wait until its code comes back, as they wait for a design. The
# run lets its code run while the window doesn't draw it.

"The names that the code `code` of the `result` block `v` uses and doesn't give a value at its top, kept while the code is the same"
code_uses(v::ResultBlock, code) = begin
  had = get(v.parts, :uses, nothing)
  had isa Tuple && had[1] == code && return had[2]::Set{Symbol}
  used = used_names(code)
  v.parts[:uses] = (code, used)
  used
end

"The `n`th `result` block of the page of `e`, once the window has made it"
result_at(e, n::Int) = (v = get(e.nodes, (:block, RESULT, e.buf.path, n), nothing); v isa ResultBlock ? v : nothing)

"True when the `result` block `v` runs, as the window lays it out: it has code, or the file that it names is there"
runs_code(v::ResultBlock) = !all(l -> isempty(strip(l)), v.source) && (isempty(v.named) || isfile(v.file))

block_will_give(::Type{ResultBlock}, e, n::Int) = begin
  span = block_lines(e.buf, RESULT, n)
  span === nothing && return String[]
  lines = e.buf.lines[span[1]+1:span[2]-1]
  get!(e.flows, (:result_gives, lines)) do
    # A file runs in a module of its own, and gives the page nothing
    source = block_julia(ResultBlock, lines)
    all = source === nothing ? nothing : try Meta.parseall(join(source, "\n")) catch; nothing end
    all isa Expr ? String[String(x) for x in made_name.(all.args) if x !== nothing] : String[]
  end
end

block_waits(::Type{ResultBlock}, e, n::Int) = begin
  v = result_at(e, n)
  (v === nothing || !runs_code(v)) && return false
  v.task !== nothing || !v.ready || haskey(v.parts, :waits)
end

block_follow!(::Type{ResultBlock}, e, n::Int) = begin
  v = result_at(e, n)
  v === nothing || !runs_code(v) || result!(v, e)
  nothing
end

block_gives_itself(::Type{ResultBlock}) = true

BLOCKS[RESULT] = ResultBlock
block_name(::Type{ResultBlock}) = "Result"
block_icon(::Type{ResultBlock}) = "code-square"
block_insert(::Type{ResultBlock}) = ("Result", ["```$RESULT", "", "```"], (2, 0))
block_is_code(::Type{ResultBlock}) = true
block_html(e, v::ResultBlock) = result_html(e, v)
block_loading(v::ResultBlock) = v.task !== nothing
