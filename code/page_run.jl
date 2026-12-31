# The page runs from the top down
#
# The sums in a page's lines, its sheets, and the blocks that give the page
# names, like a SolidCraft design's mass, are the steps of one run, in the
# order of the page. Each step has the names that the steps over it gave, and
# none that a step under it gives.
#
# A step is always in one of four states:
#
#     :waits   it hasn't had its turn, or it has to run again
#     :runs    the worker thread has it
#     :works   a block has the values over it, and makes what it gives on its own
#     :done    what it gave holds
#
#     :waits ──► :runs ──► :done              a sum, a sheet, a `result` block
#     :waits ──► :works ──► :runs ──► :done   a design, a board, a print
#
# A change takes the first step that changed, and each step after it, back to
# `:waits`. Nothing else does: see `again!`. What a step gave is in one place,
# its `Work`, and all that reads the page's values reads them there: the lines,
# the sheets, the checks, the designs, and the page as you print it.
#
# A block that takes long, like a design that SolidCraft makes again or a print
# that Bambu Studio slices, does its work on its own. The run gives it the
# values over it and goes on. The first step under it that uses what it gives
# waits for it, and so does each step that uses what that one gives. So a step
# never shows an error only because a block over it wasn't done yet. A step that
# doesn't use what the block gives doesn't wait: what it shows is the same
# either way.
#
# The code of a `result` block is a step too. It runs in the worker thread, as a
# sum does, but after the sums and sheets that don't use what it gives.
#
# A design that takes its numbers from sums under it, as a picture at the top of
# a page with the numbers in the text, is a step after the last of those sums.
# A step that uses what the design gives, like a sheet of what its parts cost,
# comes after the design then: see `run_order`. It still has the names that the
# steps over it on the page gave, and none that a step under it gives, though
# some of those ran before it: see `names_at` in code/page_gave.jl.
#
# What a step showed stays until its new value comes, and it's grey while it
# waits for more than `RUN_WAIT` seconds.
#
# A page keeps its run when the window shows another page. When you come back,
# it shows what its steps gave at once. A step can read something that changed
# since, like a file that you edited in another tab, so the steps run again soon
# after, while the page stays as it is. Only what came out different is drawn
# again: see `come_back!`.
#
# A `julia` block still runs only with ⌘Return. When it has run, the steps
# under it run again, and so do the steps that use a name of the page's own code
# and the ones that went wrong, wherever they are.
#
# A step that went wrong for want of something from outside Ladder, like the
# exchange rates when the Mac was offline, runs again when that comes: see
# `SUMS_AGAIN`.
#
# In a window on the screen, the steps run in a thread of their own, so the
# window goes on drawing: see `in_background`. For a test, a page that's
# printed, and a page that another page shows, the same steps run at once, as
# something asks for what they give: see `run_now!`. Only the code of a `result`
# block has a thread of its own in a page that another page shows on the screen.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI redraw_in!
@use "github.com/jkroso/UI.jl/Interface/abstract" DESCRIBING Root
@use "../markdown" Kind
@use "../blocks/sheet" SHEET Given NO_VALUE Result NONE hand_down parts ident page_use_bindings compile_names uses
@use "../blocks/calc_async" async_calc async_code
@use "../shared" STARTUP_WAKE SUMS_AGAIN
@use "../files/webpage_view" script_value
@use "../base" exports...
@use "../blocks/live_view" present_inline problems invalidate_live!
@use "./run_code" workspace made_workspace as_running
@use "../blocks/result_block" code_runs
@use "./page_gave" Gave Names names_at add_names! sheet_names scope_of gives_here! value_in forget!
@use "./page_gave" => PageGave
@use "./givers" forget_gone! uses_any block_names_ver code_given
@use "./page_import" publish_page_vars! first_page_import imports_changed
@use "./code_names" page_bounds
@use "../blocks/sleep" given_names given_version block_waits_now will_give_now takes_now take_now! follow_now! sleepers_tick! print_of
@use "../page/page_async" PageLoadState

export PageRun, Work, page_run, page_steps, wait_page!

"One step of the page's run"
struct Step
  kind::Symbol                  # :sum, :sheet or :block
  first::Int                    # the line where it starts
  last::Int                     # and the line where it ends
  code::String                  # a sum's code
  n::Int                        # which sum with this code it is, or which block in its language
  lang::String                  # a block's language
  lines::Vector{String}         # a sheet's or a block's lines, between its fences
  name::Union{Nothing,Symbol}   # the name that a sum gives
end

"What a step runs from: when this changes, the step runs again"
what(s::Step) = (s.kind, s.code, s.n, s.lang, s.lines)

"What the run knows about one step: its state, and what it gave"
@def mutable struct Work
  step::Step
  state::Symbol = :waits                  # :waits, :runs, :works or :done: see the top of this file
  turn::Threads.Atomic{Int} = Threads.Atomic{Int}(0)   # which turn it's on: what comes back from a turn before is dropped
  gave::Union{Nothing,Gave} = nothing     # what it gave when it was last done. It holds only while the step is :done.
  code::String = ""                       # the code that gave it, for a sum
  wrong::Bool = false                     # it went wrong the last time
  late::Bool = false                      # it lacked a name, while a block over it that can give any name still worked
  version::Any = nothing                  # what a block's names were when the run took them
  blank::Bool = false                     # the page showed the block's lines then, and it had no view
  read::Any = nothing                    # the view that a block took the page's values in, with the lines that it had read then: see `view_read`
end

"A piece of the run that the worker thread has"
struct Batch
  task::Any              # nothing when it ran at once
  came::Channel{Any}
end

"The run of the page of an editor: see the top of this file"
@def mutable struct PageRun
  path::String = ""
  works::Vector{Work} = Work[]                                   # the steps, in the order that they run
  steps::Any = nothing                                           # the list of steps that `works` was last made from: see `page_steps`
  batch::Union{Nothing,Batch} = nothing                          # what the worker has
  forget::Set{Symbol} = Set{Symbol}()                            # names of the page's own code that went from the page
  dirty::Int = typemax(Int)                                      # the first step that has to run again, though its text is the same
  since::Float64 = 0.0                                           # when the run last started again
  greyed::Bool = false                                           # the steps that wait show grey
  busy::Bool = false                                             # some step isn't :done
  asked::Int = 0                                                 # how many times in a row a block gave something else once all was done: see `blocks_changed`
  started::Bool = false
  held::Int = 0                                                  # frames that the run waited to start, for the window to make the page's blocks
  index::Dict{Tuple{String,Int},Work} = Dict{Tuple{String,Int},Work}()   # each sum, by its code and which sum with that code it is
  sheets::Dict{Int,Work} = Dict{Int,Work}()                      # each sheet, by which sheet it is
  cache::Dict{Any,Any} = Dict{Any,Any}()                         # the sheets' own, which only the worker touches
  again::Int = SUMS_AGAIN[]                                      # what `SUMS_AGAIN` was when the run last looked
  runs::Int = 0                                                  # how many times the page's `julia` code had run when the run last looked
  imports::Int = 0                                               # what `imports_changed` was for the page when the run last looked
  inside::Bool = false                                           # `run_now!` is at work, so a step that reads the page has what's there so far
  back::Union{Nothing,Float64} = nothing                         # when the window came back to the page, till its steps run again for that
  quiet::Bool = false                                            # the steps run again because the window came back: nothing shows it, unless one gives something else
  news::Bool = false                                             # and one of them did
  seen::Any = nothing                                            # what the page was when `run_now!` last finished
end

# --- whether the page runs, and where ----------------------------------------------------------------

"True when the sums, sheets and blocks of the page of `e` run: in a page of Markdown that isn't an email. A sheet that's on no page, like one of a design's parameters, has its names from the part that shows it."
page_runs(e::Editor) = e.buf.view == :markdown && runs_sums(e) && ties(e).given === nothing

in_background(e::Editor) = page_runs(e) && async_calc(e)

"The run of the page of `e`, made when it's first asked for. The window keeps the run of each page that it has a tab of."
page_run(e::Editor) = begin
  run, path = state_of(e, PageRun), e.buf.path
  run.path == path && return run
  # Another file shows in the window. What the page that left hasn't done waits till it's back.
  foreach(w -> w.state == :done || cancel!(w), run.works)
  kept = get(e.nodes, (:page_run, path), nothing)
  e.states[PageRun] = e.nodes[(:page_run, path)] = kept isa PageRun && kept.path == path ? come_back!(e, kept) :
    # It's busy from the start, so that one who waits for the page waits for its first run too
    PageRun(path=path, busy=true, since=time(), imports=imports_changed(path), runs=code_runs(e))
end

const BACK_WAIT = 0.4   # seconds from when the window comes back to a page till its steps run again. The tab's slide is over by then.

"""
The window shows the page of `run` again. What its steps gave still shows, and
they run again soon, in case one of them reads something that changed since.
Where the steps run at once, as in a test, they do so now.
"""
come_back!(e, run::PageRun) = begin
  run.since, run.greyed = time(), false
  in_background(e) ? (run.back = time()) : (run.dirty = 1)
  run
end

"True when the steps have to run again because the window came back to the page: once, `BACK_WAIT` seconds later, when nothing else runs"
back_due!(e, run::PageRun) = begin
  (run.back === nothing || run.busy) && return false
  left = run.back + BACK_WAIT - time()
  left > 0 && (redraw_in!(e, left); return false)
  run.back = nothing
  true
end

"The run of the page that shows in `e`, when it has one"
run_of(e) = (run = get(e.states, PageRun, nothing); run isa PageRun && run.path == e.buf.path ? run : nothing)

page_busy(e::Editor) = (run = run_of(e); run !== nothing && run.busy && !run.quiet)

"Take the step back to `:waits`. What still comes back from its turn is dropped."
cancel!(w::Work) = (w.turn[] += 1; w.state = :waits; w)

# --- the steps -------------------------------------------------------------------------------------------

"The steps of the page of `e`, in the order of its lines"
line_steps(e) = begin
  b = e.buf
  slot = (:line_steps, b.path)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] == b.version && return hit[2]::Vector{Step}
  ks = kinds(b)
  out = Step[]
  counts = Dict{String,Int}()
  i = 1
  while i <= length(ks)
    k = ks[i]
    if k.kind == Kind.fence && k.level == 0
      t = codeblock(b, i)[2]
      if t > i && ks[t].kind == Kind.fence && ks[t].level == 1
        if haskey(BLOCKS, k.lang)
          n = counts[k.lang] = get(counts, k.lang, 0) + 1
          push!(out, Step(k.lang == SHEET ? :sheet : :block, i, t, "", n, k.lang, b.lines[i+1:t-1], nothing))
        end
        i = t + 1
        continue
      end
    elseif !(k.kind in (Kind.fence, Kind.code)) && occursin(INLINE, b.lines[i])
      line = b.lines[i]
      for m in eachmatch(INLINE_CODE, line)
        code = String(m[1])
        col = length(line, 1, m.offset) + 1   # the column where the code starts, after the ! and the `
        push!(out, Step(:sum, i, i, code, ordinal(e, i, col, code), "", String[], sum_name(code)))
      end
    end
    i += 1
  end
  e.flows[slot] = (b.version, out)
  out
end

"The names, as Julia knows them, that the step `s` gives the steps under it"
step_gives(e, s::Step) = begin
  s.kind == :sum && return (s.name === nothing ? Symbol[] : Symbol[s.name])
  if s.kind == :sheet
    out = Symbol[]
    for (name, expr) in parts.(s.lines)
      id = ident(name)
      if !isempty(id)
        push!(out, Symbol(id))
      else
        parsed = page_use_bindings(expr)
        parsed === nothing && continue
        parsed.alias === nothing || push!(out, Symbol(ident(String(parsed.alias))))
        for (_, to) in parsed.bindings
          push!(out, Symbol(ident(String(to))))
        end
      end
    end
    return out
  end
  block_gives(e, s)
end

block_gives(e, s::Step) = begin
  T = BLOCKS[s.lang]
  will = will_give_now(e, s.lang, T, s.n)
  will !== nothing && return Symbol[Symbol(x) for x in will if !isempty(x)]
  Symbol[Symbol(ident(name)) for (name, _) in given_names(e, s.lang, T, s.lines, s.n) if !isempty(ident(name))]
end

"""
The steps of the page of `e`, in the order that they run: the order of its
lines, but a block that takes names from the page, like a design that takes
its parameters, comes after the last step that gives one of them, and so do
the steps that use what the block gives. See `run_order`.
"""
page_steps(e) = begin
  steps = line_steps(e)
  any(s -> s.kind == :block, steps) || return steps
  moves = Tuple{Int,Set{String}}[]
  for (i, s) in enumerate(steps)
    s.kind == :block || continue
    takes = takes_now(e, s.lang, BLOCKS[s.lang], s.n)
    isempty(takes) || push!(moves, (i, Set{String}(String.(takes))))
  end
  ver = block_names_ver(e)
  slot = (:page_steps, e.buf.path)
  hit = get(e.flows, slot, nothing)
  hit isa Tuple && hit[1] === steps && hit[2] == ver && hit[3] == moves && return hit[4]::Vector{Step}
  # A block that gives the page no names, takes none and has no code, like a chart, is no step: no step waits for it
  taking = Set{Int}(first.(moves))
  kept = [i for (i, s) in enumerate(steps) if s.kind != :block || i in taking || in_latest(block_gives_itself, BLOCKS[s.lang]) || !isempty(step_gives(e, s))]
  out = steps[kept]
  if !isempty(moves)
    takes = Dict{Int,Set{String}}(findfirst(==(i), kept) => names for (i, names) in moves)
    gives = [step_gives(e, s) for s in out]
    # A key typed in the page's words changes no step, so the order stays
    key = (what.(out), gives, takes)
    order_slot = (:run_order, e.buf.path)
    had = get(e.flows, order_slot, nothing)
    order = had isa Tuple && had[1] == key ? had[2]::Vector{Int} : run_order(out, gives, takes)
    e.flows[order_slot] = (key, order)
    out = out[order]
  end
  e.flows[slot] = (steps, ver, moves, out)
  out
end

"""
The places of `steps`, which are in the order of the page's lines, in the
order that they run. `gives` has the names that each step gives, and `takes`
the names that a block takes from the page, by its place.

A block that takes a name from a step under it waits for the last such step. A
step that uses what a waiting step gives waits for that one too. So a sheet
that uses the mass of a design comes after the design, though one of the
design's parameters is at the end of the page.

A step that the block needs can't wait for the block: neither one that gives
it a name, nor one that such a step uses. It stays in its place, and a row of
it that uses what the block gives goes wrong.
"""
run_order(steps::Vector{Step}, gives, takes) = begin
  n = length(steps)
  # The steps under each block that give it a name
  under = Dict{Int,Vector{Int}}()
  for (i, names) in takes
    js = [j for j in i+1:n if any(g -> String(g) in names, gives[j])]
    isempty(js) || (under[i] = js)
  end
  isempty(under) && return collect(1:n)
  over = needs_over(steps, gives, takes)
  # Every step that each of those blocks needs, however far off
  before = Dict{Int,Set{Int}}()
  for (b, js) in under
    all, look = Set{Int}(), copy(js)
    while !isempty(look)
      j = pop!(look)
      j in all && continue
      push!(all, j)
      append!(look, over[j])
      append!(look, get(under, j, ()))
    end
    before[b] = all
  end
  out, waiting, ran = Int[], Int[], falses(n)
  waits = [get(under, i, Int[]) for i in 1:n]
  blocks = [haskey(under, i) ? Set(i) : Set{Int}() for i in 1:n]   # the blocks that each step waits for, in the end
  for i in 1:n
    for j in over[i]
      (ran[j] || any(b -> i in before[b], blocks[j])) && continue
      waits[i] = [waits[i]; j]
      union!(blocks[i], blocks[j])
    end
    push!(waiting, i)
    while (k = findfirst(w -> all(j -> ran[j], waits[w]), waiting)) !== nothing
      ran[waiting[k]] = true
      push!(out, popat!(waiting, k))
    end
  end
  append!(out, waiting)
end

"""
For each of `steps`, the places of the steps over it that give it a name that
it uses. When two of them give one name, it's the lower one. Of the blocks, only
one that takes names, and one whose code gives its names itself, like `result`,
use what the run gives. A beam reads the page's values on its own, so it never
waits here, whatever words its lines have.
"""
needs_over(steps::Vector{Step}, gives, takes) = begin
  givers = Dict{String,Vector{Int}}()
  names = Set{String}()
  give(name, i) = for k in name_keys(name)
    at = get!(() -> Int[], givers, k)
    (isempty(at) || last(at) != i) && push!(at, i)
    push!(names, name, replace(name, '_' => ' '))
  end
  for (i, s) in enumerate(steps)
    foreach(g -> give(String(g), i), gives[i])
    s.kind == :sheet && foreach(l -> give(String(strip(first(parts(l)))), i), s.lines)
  end
  compiled = compile_names(names)
  map(enumerate(steps)) do (i, s)
    out = Set{Int}()
    note(name) = for k in name_keys(name)
      at = get(givers, k, Int[])
      j = findlast(<(i), at)
      j === nothing || push!(out, at[j])
    end
    if s.kind == :sheet
      # A row that uses a name of a row over it in the sheet needs no other step for it
      own = Set{String}()
      for (name, expr) in parts.(s.lines)
        foreach(((_, _, used),) -> ident(used) in own || note(used), uses(expr, compiled))
        push!(own, ident(name))
      end
    elseif haskey(takes, i)
      foreach(note, takes[i])
    elseif s.kind == :sum || in_latest(block_gives_itself, BLOCKS[s.lang])
      # A name that a line of the code gave has its value from there. The line `x = 4` only gives x.
      own = Set{String}()
      for code in (s.kind == :block ? statements(join(s.lines, "\n")) : (s.code,))
        name = sum_name(code)
        foreach(((_, _, used),) -> ident(used) in own || note(used), uses(name === nothing ? code : given_text(code), compiled))
        name === nothing || push!(own, ident(String(name)))
      end
    end
    collect(out)
  end
end

"The text of each statement of the Julia code `code`. What can't be read is one piece, to its end."
statements(code::String) = begin
  out, at = String[], 1
  while at <= ncodeunits(code)
    next = try Meta.parse(code, at)[2] catch; ncodeunits(code) + 1 end
    push!(out, strip(code[at:prevind(code, next)]))
    at = next
  end
  out
end

"The forms of `name` that `needs_over` finds it by: as `ident` gives it, and with the letters that `ident` leaves out, like σ"
name_keys(name::AbstractString) = filter!(!isempty, unique!([ident(name), String(strip(lowercase(replace(name, r"[^\p{L}\p{N}]+" => "_")), '_'))]))

"""
True when the step `s` uses one of the names `names`, or gives one. It reads
the step's text with the names as words, so it says yes to a step that only
looks like it uses one: that step then waits when it needn't, and never the
other way round. A block uses the names that it takes from the page, and its
code when that gives names, as a `result` block's does.
"""
mentions(e, s::Step, names) = begin
  isempty(names) && return false
  if s.kind == :block && !in_latest(block_gives_itself, BLOCKS[s.lang])
    takes = takes_now(e, s.lang, BLOCKS[s.lang], s.n)
    return !isempty(takes) && any(n -> String(n) in takes, names)
  end
  text = s.kind == :sum ? s.code : join(s.lines, "\n")
  plain = "_" * lowercase(replace(text, r"[^\p{L}\p{N}]+" => "_")) * "_"
  any(n -> occursin("_" * lowercase(String(n)) * "_", plain), names)
end

# --- the turns of the run ----------------------------------------------------------------------------------

"""
What the run of the page of `e` does in each frame of a window on the screen:
take what the worker thread worked out, see which steps changed, and send it
the next ones.
"""
page_tick!(e::Editor) = begin
  run = page_run(e)
  if !run.started && blocks_coming(e)
    st = get(e.states, PageLoadState, nothing)
    unlaid = st isa PageLoadState && (st.layout_incomplete || st.views_deferred)
    if unlaid || run.held < 10
      unlaid || (run.held += 1)
      redraw_in!(e, 0)
      return e
    end
  end
  turn!(e, run)
  grey!(e, run)
  run.busy && redraw_in!(e, run.batch === nothing ? 0.05 : 0.02)
  e
end

"""
True while the window still has to make a block of the page, so that a block
that gives the page names, like a design, is a step from the first. A run
waits a few frames for that at most. A block that sleeps behind its picture
has no view, and needs none: see blocks/sleep.jl.
"""
blocks_coming(e) = any(s -> s.kind == :block && !view_made(e, s), line_steps(e))

"True when the view of the block of the step `s` is there, or the block sleeps and has none"
view_made(e, s::Step) = begin
  haskey(e.nodes, (:asleep, s.lang, e.buf.path, s.n)) && return true
  v = get(e.nodes, (:block, s.lang, e.buf.path, s.n), nothing)
  v !== nothing && !in_latest(block_deferred, v)
end

"""
The view of the block of the step `s`, by its id, with the lines that it has
read, or nothing. A view stays when its block goes from the page, and a new
block in its place has that view. It reads its new lines as the window lays the
page out, after the run gave it the page's values. So the block takes them again
once its view has read other lines.
"""
view_read(e, s::Step) = begin
  v = get(e.nodes, (:block, s.lang, e.buf.path, s.n), nothing)
  v === nothing || !hasproperty(v, :lines) ? nothing : (objectid(v), v.lines isa Vector ? copy(v.lines) : v.lines)
end

"""
Work the page of `e` out on this thread, as far as it goes now, for something
that reads what it gives: a test, a page that's printed, or a page that
another page shows. It does nothing when the page is as it was. With `look`,
it looks at each step too, as a window does in each frame.
"""
run_now!(e::Editor; look::Bool=false) = begin
  run = page_run(e)
  # A step's own code, or a block that a step asks, can read the page: it has what the steps gave so far
  run.inside && return run
  (look || run.busy || run.dirty < typemax(Int) || run.seen != page_now(e)) || return run
  run.inside = true
  try
    # Each turn takes the run at least a step further. A block that gives something else each time it's asked would keep it going for ever.
    for _ in 1:10 + 6 * length(page_steps(e))
      before = states(run)
      turn!(e, run)
      # A block that works on its own can take any time, so nothing waits for it here
      (!run.busy || before == states(run)) && break
    end
    run.seen = page_now(e)
  finally
    run.inside = false
  end
  run
end

"Where each step of the run is. A step that `again!` took back is a new `Work`, whose turns start from 0."
states(run::PageRun) = (run.asked, [(objectid(w), w.state, w.turn[]) for w in run.works])

"What changes when the page of `e` has to run again, but for its code: see `code_ran!`"
page_now(e) = (e.buf.version, block_names_ver(e), SUMS_AGAIN[], imports_changed(e.buf.path), code_runs(e))

"One turn of the run: take what came back, see what changed, and send the steps that can go"
turn!(e, run::PageRun) = begin
  run.started = true
  take_back!(e, run)
  outside_came!(e, run)
  steps = page_steps(e)
  wakes!(e, run, steps)
  gone_names!(e, run, steps)
  from = first_changed(e, run, steps)
  if from !== nothing
    run.quiet && (run.quiet = false; run.since = time())
    again!(e, run, steps, from)
  elseif back_due!(e, run)
    again!(e, run, steps, 1)
    run.quiet, run.news = true, false
  end
  run.steps === steps || same_steps!(run, steps)
  for w in run.works
    w.state == :works && follow_now!(e, w.step.lang, BLOCKS[w.step.lang], w.step.n)
  end
  send_steps!(e, run)
  finished!(e, run)
end

"The steps are the same ones as before, on lines that can have moved"
same_steps!(run::PageRun, steps::Vector{Step}) = begin
  run.steps = steps
  empty!(run.index)
  empty!(run.sheets)
  for (w, s) in zip(run.works, steps)
    w.step = s
    s.kind == :sum && (run.index[(s.code, s.n)] = w)
    s.kind == :sheet && (run.sheets[s.n] = w)
  end
  run
end

"The run has something to do again, from now"
start!(run::PageRun) = (run.busy || (run.since = time(); run.greyed = false); run.busy = true; run)

"""
A name that no part of the page gives any more, like the name of a `julia`
block that's gone, goes from the page's module before the next step runs, and
each step and live block that uses it runs again, so its error shows: see
`forget_gone!`.
"""
gone_names!(e, run::PageRun, steps::Vector{Step}) = begin
  b = e.buf
  key = (:run_gave, b.path)
  ver = (b.version, block_names_ver(e))
  had = get(e.nodes, key, nothing)
  had isa Tuple && had[1] == ver && return
  gave, gone = forget_gone!(e, had isa Tuple ? had[2] : nothing)
  e.nodes[key] = (ver, gave)
  isempty(gone) && return
  union!(run.forget, gone)
  start!(run)
  i = findfirst(s -> mentions(e, s, gone), steps)
  i === nothing || (run.dirty = min(run.dirty, i))
  # A live block that uses a name that went runs again too. What it made is kept until then, as `rerun!` keeps it.
  for k in collect(keys(e.nodes))
    (k isa Tuple && length(k) == 3 && k[2] == b.path &&
     (k[1] === :live || (k[1] === :live_async && !haskey(e.nodes, (:live, k[2], k[3])))) &&
     uses_any(k[3], gone)) || continue
    invalidate_live!(e, (:live, k[2], k[3]))
  end
end

"""
What the run does for the blocks that sleep behind a picture: see
blocks/sleep.jl. A block whose view, now ready, gives what its note gave
keeps its place in the run. One whose view gives something else, or that woke
for a change, runs again from its step.
"""
wakes!(e, run::PageRun, steps::Vector{Step}) = begin
  for (lang, n, what) in sleepers_tick!(e, run.busy, names -> read_values(e, run, names))
    i = findfirst(s -> s.kind == :block && s.lang == lang && s.n == n, steps)
    i === nothing && continue
    if what == :same && i <= length(run.works) && run.works[i].state == :done
      run.works[i].version = in_latest(block_names_version, BLOCKS[lang], e, n)
    else
      run.dirty = min(run.dirty, i)
      start!(run)
    end
  end
end

"""
A print of the value that the run gave each of `names`, by name, or nothing
while a step that gives one of them isn't done. A name that no step gives has
none.
"""
read_values(e, run::PageRun, names) = begin
  out = Dict{String,String}()
  isempty(names) && return out
  want = Set{Symbol}(Symbol.(names))
  any(w -> w.state != :done && any(in(want), step_gives(e, w.step)), run.works) && return nothing
  for (n, x) in names_at(given(run))
    (n in want && x.value !== nothing) || continue
    v = something(x.value)
    s = script_value(v)
    out[String(n)] = print_of(s === nothing ? v : s)
  end
  out
end

"The first line of each step that's done, with what it gave, in the order that they ran. With `old`, a step that runs again has what it gave last."
given(run::PageRun; old::Bool=false) =
  Tuple{Int,Gave}[(w.step.first, w.gave) for w in run.works if w.gave !== nothing && (old || w.state == :done)]

"""
What a step went wrong for want of, like the exchange rates, may have come from
outside Ladder: see `SUMS_AGAIN`. The steps run again from the first one that
went wrong.
"""
outside_came!(e, run::PageRun) = begin
  again(i) = i === nothing || (run.dirty = min(run.dirty, i); run.cache = Dict{Any,Any}())
  now = SUMS_AGAIN[]
  run.again == now || (run.again = now; again(findfirst(w -> w.state == :done && w.wrong, run.works)))
  # The page's own code ran, so a name that it gives can have another value, or be there at last
  runs = code_runs(e)
  if run.runs != runs
    run.runs = runs
    own = own_code_names(e)
    again(findfirst(w -> w.state == :done && (w.wrong || mentions(e, w.step, own)), run.works))
  end
  # A page that this page imports gave new values
  imp = imports_changed(run.path)
  run.imports == imp || (run.imports = imp; again(first_page_import(Step[w.step for w in run.works])))
  nothing
end

"""
The first step of the page that has to run again, or nothing: one whose text
changed, a block whose names changed or that works again, a sum whose result
went from the page, or a step under code that ran.
"""
first_changed(e, run::PageRun, steps::Vector{Step}) = begin
  from = run.dirty
  run.dirty = typemax(Int)
  works = run.works
  if run.steps !== steps
    n = min(length(works), length(steps))
    i = findfirst(i -> what(steps[i]) != what(works[i].step), 1:n)
    i === nothing && length(works) != length(steps) && (i = n + 1)
    i === nothing || (from = min(from, i))
  end
  path = e.buf.path
  for i in 1:min(length(works), from - 1)
    w = works[i]
    s = w.step
    w.state in (:works, :done) && w.read !== nothing && w.read != view_read(e, s) && return i
    w.state == :done || continue
    if s.kind == :sum
      # Something took away what the sum made, like a change of the page's settings, so it runs again
      haskey(e.nodes, (:inline, path, s.code, s.n)) || return i
    elseif s.kind == :sheet
      haskey(e.nodes, (:sheet_run, path, s.n)) || return i
    elseif s.kind == :block
      T = BLOCKS[s.lang]
      # A block works again, as when its file changed, or it has other names now
      w.blank && (view_made(e, s) ? (return i) : continue)
      (block_waits_now(e, s.lang, T, s.n) || given_version(e, s.lang, T, s.n) != w.version) && return i
    end
  end
  from > max(length(steps), length(works)) ? nothing : from
end

"""
Run again the steps of `steps` from the place `from`. What the worker still
runs from there on is dropped. Each one keeps what it gave last, for the
page to show till it's done.
"""
again!(e, run::PageRun, steps::Vector{Step}, from::Int) = begin
  old = run.works
  had = Dict{Any,Work}()
  for w in view(old, min(from, length(old) + 1):length(old))
    cancel!(w)
    had[what(w.step)] = w
    get!(had, same_step(w.step), w)
  end
  run.works = Work[view(old, 1:min(from - 1, length(old)));
                   (begin
                     # Two sums can give one name, so the step itself comes before one that gives the same name
                     w = @something get(had, what(s), nothing) get(had, same_step(s), nothing) Some(nothing)
                     w === nothing ? Work(step=s) : Work(step=s, gave=w.gave, code=w.code)
                   end for s in view(steps, from:length(steps)))...]
  same_steps!(run, steps)
  start!(run)
end

"What makes a step the one that it was before an edit: its name, or its code, or its place among its kind"
same_step(s::Step) = s.kind != :sum ? (s.lang, s.n) : s.name === nothing ? (s.code, s.n) : s.name

"""
Send the worker the steps that can go now, in their order. A step that uses
what a step before it gives, and that one waits for a block, waits too. All
the others go, so a block that takes long holds up only what uses it. The code
of a block, as a `result` block has, goes last: the sums under it that don't
use it show their new values first, as while you drag a number.
"""
send_steps!(e, run::PageRun) = begin
  run.batch === nothing || return
  items, codes = Any[], Any[]
  # A block that's done gives its names, before the steps that wait for them
  for w in run.works
    w.state == :works && !block_waits_now(e, w.step.lang, BLOCKS[w.step.lang], w.step.n) && push!(items, names_item!(e, w))
  end
  hold, blind, own = Set{Symbol}(), false, nothing
  held!(s) = (union!(hold, step_gives(e, s)); s.kind == :block && (blind |= gives_any(e, s)))
  for w in run.works
    s = w.step
    w.state == :works && (held!(s); continue)
    w.state == :waits || continue
    if s.kind == :block && needs_view(e, s) && !view_made(e, s)
      # The window makes a block's view as it lays the page out. Till then a design can't take the page's numbers.
      shows_lines(e, s) || (held!(s); continue)
      w.blank = true
      push!(items, item!(w; kind=:keep, gave=Gave()))
      continue
    end
    w.blank = false
    if !isempty(hold) || blind
      own === nothing && (own = own_code_names(e))
      # Code of the page's own, like a function of a `julia` block, can read any name
      (mentions(e, s, hold) || mentions(e, s, own) || (blind && w.late)) && (held!(s); continue)
    end
    if s.kind == :block
      # A block takes the values over it, so what the steps over it gave has to be back
      isempty(items) || (held!(s); continue)
      T = BLOCKS[s.lang]
      if in_latest(block_gives_itself, T)
        item = code_item!(e, run, w)
        item.kind == :keep ? push!(items, item) : (push!(codes, item); held!(s))
        continue
      end
      w.read = view_read(e, s)
      take_now!(e, s.lang, T, s.n, values_over(run, w))
      follow_now!(e, s.lang, T, s.n)
      if block_waits_now(e, s.lang, T, s.n)
        w.state = :works
        held!(s)
        continue
      end
      push!(items, names_item!(e, w))
      continue
    end
    push!(items, step_item!(e, run, w))
  end
  append!(items, codes)
  # A page whose code never ran has no module that a name can go from
  made_workspace(e) === nothing && empty!(run.forget)
  isempty(items) && isempty(run.forget) && return
  send!(e, run, items)
end

"What the worker needs to run the step `w`, which has its turn now"
item!(w::Work; more...) = (w.turn[] += 1; w.state = :runs; (; work=w, turn=w.turn[], line=w.step.first, more...))

"The names that the block of `w` gives now, for the worker to work out"
names_item!(e, w::Work) = begin
  s, T = w.step, BLOCKS[w.step.lang]
  w.version = given_version(e, s.lang, T, s.n)
  item!(w; kind=:names, rows=Tuple{String,Any}[given_names(e, s.lang, T, s.lines, s.n)...])
end

"The code of the block of `w`, for the worker to run: see `block_job`"
code_item!(e, run::PageRun, w::Work) = begin
  s, T = w.step, BLOCKS[w.step.lang]
  w.version = given_version(e, s.lang, T, s.n)
  # A block that takes names, as one with a file does, has them from the lowest part that gives them. Any other has the names over it.
  line = isempty(takes_now(e, s.lang, T, s.n)) ? s.first : typemax(Int)
  names = Pair{Symbol,Any}[n => something(x.value) for (n, x) in names_at(given(run), line) if x.value !== nothing]
  job = in_latest(block_job, T, e, s.n, names)
  job === nothing && return item!(w; kind=:keep, gave=Gave())
  haskey(job, :gave) ? item!(w; kind=:keep, gave=job.gave) : item!(w; kind=:code, run=job.run, gives=job.gives, stays=job.stays)
end

step_item!(e, run::PageRun, w::Work) = begin
  s = w.step
  s.kind == :sheet && return item!(w; kind=:sheet, rows=Tuple{String,String}[(String(a), String(b)) for (a, b) in parts.(s.lines)])
  # A sum that made a node, like a switch, keeps it, so that the switch stays as it was, unless it's made from the page's names
  was = get(e.nodes, (:inline, e.buf.path, s.code, s.n), nothing)
  keep = was isa Shown && w.gave !== nothing && w.code == s.code && !follows(s.code, all_names(e, run))
  keep ? item!(w; kind=:keep, gave=w.gave) : item!(w; kind=:sum, code=s.code, name=s.name)
end

"True when the block of the step `s` does its work, or takes the page's numbers, in the view that the window makes of it"
needs_view(e, s::Step) = (T = BLOCKS[s.lang]; in_latest(block_gives_itself, T) || will_give_now(e, s.lang, T, s.n) !== nothing || !isempty(takes_now(e, s.lang, T, s.n)))

"True when the page shows the lines of the block of the step `s`, as with the caret in them, so the window makes no view of it now"
shows_lines(e, s::Step) = begin
  isempty(e.layout) && return false
  it = item(e, s.first)
  it.first == s.first && it.last < s.last
end

"True when the block of the step `s`, which isn't done, doesn't say what it will give"
gives_any(e, s::Step) = will_give_now(e, s.lang, BLOCKS[s.lang], s.n) === nothing

"The values that the steps over the block of `w` in the run gave, by their names, as a design takes them"
values_over(run::PageRun, w::Work) = begin
  out = Dict{String,Any}()
  for (n, x) in names_at(given(run))
    x.value === nothing && continue
    v = script_value(something(x.value))
    v === nothing || (out[String(n)] = v)
  end
  out
end

"Run `items`, in the worker thread or at once, after what `run.forget` has goes from the page's module"
send!(e, run::PageRun, items) = begin
  m = workspace(e)
  path = e.buf.path
  isempty(path) || (PAGE_WINDOWS[page_key(path)] = e)
  dir = isdir(docdir(e)) ? docdir(e) : working_dir()
  run_path = isempty(path) ? joinpath(e.folder, "untitled.md") : path
  forget = collect(run.forget)
  empty!(run.forget)
  # The sheets have what the page's `julia` code made, before what the steps over them gave: see `code_given`
  over = Tuple{Int,Gave}[(0, Gave(code_given(e, m), Pair{Symbol,Union{Nothing,Some}}[], false)); given(run)]
  came = Channel{Any}(Inf)
  # The code of a block can take long, so in a page that another page shows it doesn't run at once either
  if !in_background(e) && !(any(x -> x.kind == :code, items) && async_code(e))
    Base.ScopedValues.with(DESCRIBING => nothing) do
      as_running(() -> run_items!(items, m, run_path, dir, over, came, run.cache, forget), e)
    end
    run.batch = Batch(nothing, came)
    take_back!(e, run)
    return
  end
  before = LAST_RUN[]
  # Slow code of another page can still have the worker, and then there's nothing to wait for
  first_run = all(w -> w.gave === nothing, run.works) && (before === nothing || istaskdone(before))
  task = Threads.@spawn begin
    before === nothing || try wait(before) catch end
    try
      run_items!(items, m, run_path, dir, over, came, run.cache, forget)
    finally
      LAST_RUN[] === current_task() && (LAST_RUN[] = nothing)
    end
  end
  LAST_RUN[] = task
  run.batch = Batch(task, came)
  # A page that shows for the first time waits a moment for its values, as code that ⌘Return runs does, so it doesn't show dots that soon go
  if first_run
    asked = time()
    most = isfinite(RUN_WAIT[]) ? min(RUN_WAIT[], FIRST_WAIT) : RUN_WAIT[]
    while !istaskdone(task) && time() < asked + most
      sleep(0.002)
    end
    take_back!(e, run)
  end
  nothing
end

"How many seconds the window waits for the values of a page that it shows for the first time. The page's tab waits with it, so this is shorter than `RUN_WAIT`."
const FIRST_WAIT = 0.04

"Every name that a step of the page gives"
all_names(e, run::PageRun) = begin
  slot, ver = (:all_names, run.path), block_names_ver(e)
  had = get(e.flows, slot, nothing)
  had isa Tuple && had[1] === run.steps && had[2] == ver && return had[3]::Set{Symbol}
  out = Set{Symbol}()
  foreach(w -> union!(out, step_gives(e, w.step)), run.works)
  e.flows[slot] = (run.steps, ver, out)
  out
end

"Once every step is done, the page's `check` blocks run again, and what waited stops being grey"
finished!(e, run::PageRun) = begin
  (run.busy && run.batch === nothing && all(w -> w.state == :done, run.works)) || return
  # The next turn takes the new names
  run.asked < 5 && blocks_changed(e) && (run.asked += 1; return)
  run.asked = 0
  run.busy = false
  run.greyed = false
  publish_page_vars!(e, Pair{Symbol,Any}[n => something(x.value) for (n, x) in names_at(given(run)) if x.value !== nothing])
  # The page shows all this already
  same = run.quiet && !run.news
  run.quiet = run.news = false
  same && return
  CODE_RUNS[] += 1
  sums_run[] += 1
  redraw_in!(e, 0)
end

"""
Ask each block for its names, now that every step is done, and say whether one
gives something else than before. A block can read the page's values on its
own, like a wire harness that takes a length from a sheet under it. It had the
values from before when it had its turn, or it had nothing to give then and is
no step yet. A block whose version is 0 has the same names for the same lines.
"""
blocks_changed(e) = begin
  before = block_names_ver(e)
  for s in line_steps(e)
    s.kind == :block || continue
    T = BLOCKS[s.lang]
    (in_latest(block_gives_itself, T) || (needs_view(e, s) && !view_made(e, s))) && continue
    iszero(given_version(e, s.lang, T, s.n)) || given_names(e, s.lang, T, s.lines, s.n)
  end
  block_names_ver(e) != before
end

"The steps that wait show grey once they've waited for `RUN_WAIT` seconds"
grey!(e, run::PageRun) = begin
  (run.busy && !run.greyed && !run.quiet) || return
  if time() - run.since >= RUN_WAIT[]
    run.greyed = true
    sums_run[] += 1
  else
    redraw_in!(e, RUN_WAIT[] - (time() - run.since) + 0.005)
  end
end

# --- what comes back -------------------------------------------------------------------------------------

"Take what the worker thread worked out, and show it"
take_back!(e, run::PageRun) = begin
  run.batch === nothing && return
  batch, got = run.batch, false
  # It's asked whether the task ended before what it sent is taken, so nothing comes after the last take
  ended = batch.task === nothing || istaskdone(batch.task)
  while isready(batch.came)
    r = Base.take!(batch.came)
    if r.work.turn[] == r.turn
      took!(e, run, r) === :same || (got = run.news = true)
    elseif r.kind == :code && !r.wrong && any(w -> same_step(w.step) == same_step(r.work.step), run.works)
      # The block runs again already, as while you drag a number. It shows what it came to on the way, so it keeps up.
      in_latest(block_came!, BLOCKS[r.work.step.lang], e, r.work.step.n, true, r.value, r.gave)
      got = true
    end
  end
  if ended
    run.batch = nothing
    batch.task === nothing || !istaskfailed(batch.task) || @error "The page's run went wrong" exception=TaskFailedException(batch.task)
    # A step that the worker never came to waits for another turn
    foreach(w -> w.state == :runs && cancel!(w), run.works)
  end
  got && (sums_run[] += 1; redraw_in!(e, 0))
  nothing
end

"The step of `r` is done: keep what it gave, and show it. It gives :same when the page shows that already."
took!(e, run::PageRun, r) = begin
  w, s, path = r.work, r.work.step, e.buf.path
  i = findfirst(x -> x === w, run.works)
  i === nothing && return
  # A name that isn't there can be one that a block over the step gives once it's done
  if r.lacks && any(x -> x.state in (:works, :waits) && x.step.kind == :block && gives_any(e, x.step), view(run.works, 1:i-1))
    cancel!(w)
    w.late = true
    return
  end
  if run.quiet && gave_same(e, w, r)
    w.wrong, w.late, w.state = r.wrong, false, :done
    return :same
  end
  w.gave, w.code, w.wrong, w.late, w.state = r.gave, s.code, r.wrong, false, :done
  if r.kind == :sum
    key, amount = (:inline, path, s.code, s.n), (:amount, path, s.code, s.n)
    if r.out isa Tuple
      e.nodes[key] = r.out
      if r.wrong
        length(problems) >= 500 && popfirst!(problems)
        push!(problems, r.out[1])
      end
    else
      shown = Shown(value=r.out, inline=true, of=r.value)
      r.out isa SemanticUI && own!(shown, r.out)
      e.nodes[key] = shown
    end
    r.amount === nothing ? delete!(e.nodes, amount) : (e.nodes[amount] = something(r.amount))
    # The code can load the drawing methods of a node, so the window draws one more frame soon after
    one_more_frame!(e)
  elseif r.kind == :sheet
    e.nodes[(:sheet_run, path, s.n)] = (r.rows, r.results)
  elseif r.kind == :code
    in_latest(block_came!, BLOCKS[s.lang], e, s.n, !r.wrong, r.value, r.gave)
  end
  if r.kind == :names || r.kind == :code
    # A step under the block that ran while it worked can use a name that the block didn't say it would give
    names = first.(r.gave.names)
    k = findfirst(x -> x.state == :done && mentions(e, x.step, names), view(run.works, i+1:length(run.works)))
    k === nothing || (run.dirty = min(run.dirty, i + k))
  end
  nothing
end

"True when what came back of the step of `w` is what it gave the last time, so all that the page made of that still holds"
gave_same(e, w::Work, r) = begin
  (w.gave === nothing || r.kind == :code || !same_gave(w.gave, r.gave)) && return false
  s, path = w.step, e.buf.path
  if r.kind == :sum
    was = get(e.nodes, (:inline, path, s.code, s.n), nothing)
    w.code == s.code || return false
    r.out isa Tuple || return was isa Shown && same_value(was.of, r.value)
    was == r.out && same_value(get(e.nodes, (:amount, path, s.code, s.n), nothing), r.amount === nothing ? nothing : something(r.amount))
  elseif r.kind == :sheet
    was = get(e.nodes, (:sheet_run, path, s.n), nothing)
    was !== nothing && was[1] == r.rows && length(was[2]) == length(r.results) &&
      all(((a, b),) -> (a.text, a.failed, a.solved) == (b.text, b.failed, b.solved) && same_value(a.value, b.value), zip(was[2], r.results))
  else
    true
  end
end

"True when two runs of a step gave the same names, with the same values"
same_gave(a::Gave, b::Gave) = a === b ||
  (a.over == b.over && length(a.names) == length(b.names) && length(a.sheets) == length(b.sheets) &&
   all(((x, y),) -> x.first == y.first && same_value(x.second, y.second), zip(a.names, b.names)) &&
   all(((x, y),) -> x[1] == y[1] && (x[2] === NO_VALUE) == (y[2] === NO_VALUE), zip(a.sheets, b.sheets)))

"True when `a` and `b` are the same value. Something that code can change in its place counts as changed, as nothing says whether it did."
same_value(a, b) = a === b ? a isa String || !ismutable(a) : typeof(a) === typeof(b) && try isequal(a, b) === true catch; false end
same_value(a::Some, b::Some) = same_value(something(a), something(b))
# A run makes a part like `ProgressBar(value = done / all)` anew. It shows the same when it was made with the same.
same_value(a::SemanticUI, b::SemanticUI) = a !== b && typeof(a) === typeof(b) && a.firstchild === b.firstchild === nothing &&
  all(f -> f in NODE_FIELDS || same_value(getfield(a, f), getfield(b, f)), fieldnames(typeof(a)))

"The fields that each part of a window has for UI.jl's own use"
const NODE_FIELDS = filter(!=(:window), fieldnames(Root))

# --- who reads it ------------------------------------------------------------------------------------------

"The run of the page of `e`, worked out as far as it goes now: in a window, as far as the worker has come"
ran(e::Editor) = in_background(e) ? page_run(e) : run_now!(e)

run_shown(e::Editor, code::AbstractString, n::Int) = begin
  run = ran(e)
  key = (:inline, e.buf.path, String(code), n)
  out = get(e.nodes, key, nothing)
  if out === nothing && !in_background(e)
    # Something took away what the sum made since the page last ran
    run_now!(e; look=true)
    out = get(e.nodes, key, nothing)
  end
  out === nothing && return (WAITING, true)
  w = get(run.index, (String(code), n), nothing)
  (out, run.greyed && w !== nothing && w.state != :done)
end

"What a sum shows before its first value has come"
const WAITING = ("…", false)

run_sheet(e::Editor, n::Int, texts) = begin
  run = ran(e)
  got = get(e.nodes, (:sheet_run, e.buf.path, n), nothing)
  got === nothing && return nothing
  rows, results = got
  w = get(run.sheets, n, nothing)
  length(results) == length(texts) && return (results, rows == texts && w !== nothing && (w.state == :done || run.quiet))
  (Result[r <= length(results) ? results[r] : NONE for r in eachindex(texts)], false)
end

"The step of the `n`th block in `lang` of the page of `e`, and its place in the run, or nothing"
step_of(e, lang, n::Int) = begin
  run = page_runs(e) ? ran(e) : nothing
  i = run === nothing ? nothing : findfirst(w -> w.step.kind == :block && w.step.lang == lang && w.step.n == n, run.works)
  i === nothing ? nothing : (run, i)
end

step_state(e::Editor, lang, n::Int) = begin
  at = step_of(e, lang, n)
  at === nothing && return nothing
  run, i = at
  run.quiet && run.works[i].gave !== nothing ? :done : run.works[i].state
end

waits_for(e::Editor, lang, n::Int) = begin
  at = step_of(e, lang, n)
  (at === nothing || at[1].quiet || at[1].works[at[2]].state != :waits) && return nothing
  run, i = at
  for w in view(run.works, 1:i-1)
    w.state == :done && continue
    for name in step_gives(e, w.step)
      mentions(e, run.works[i].step, (name,)) && return name
    end
  end
  nothing
end

sheet_waits(e::Editor, n::Int) = begin
  run = run_of(e)
  run !== nothing && run.greyed && (w = get(run.sheets, n, nothing); w !== nothing && w.state != :done)
end

"""
What the steps of the page of `e` gave, each with the first line of its step,
in the order that they ran. A step that runs again has what it gave last.
"""
page_gave(e::Editor) = page_runs(e) ? given(ran(e); old=true) : Tuple{Int,Gave}[]

sum_came(e::Editor, code::AbstractString, n::Int) = begin
  page_runs(e) || return nothing
  w = get(ran(e).index, (String(code), n), nothing)
  (w === nothing || w.gave === nothing || isempty(w.gave.names)) && return nothing
  w.gave.names[1].second
end

run_at(e::Editor, line::Int, nth::Int, run) = begin
  page_runs(e) || return run
  # The sums of the line before this one, and all the steps on the lines over it
  left = [same_step(s) for s in Iterators.take(Iterators.filter(s -> s.first == line, line_steps(e)), nth - 1)]
  works = [w for w in ran(e).works if w.gave !== nothing]
  over = Tuple{Int,Gave}[(w.step.first, w.gave) for w in works if w.step.first < line || same_step(w.step) in left]
  all = Tuple{Int,Gave}[(w.step.first, w.gave) for w in works]
  (m, code, path) -> lock(scope_of(m).turn) do
    PageGave.fit!(m, names_at(over))
    name = sum_name(code)
    # What the code gives a name goes again, as the name is the sum's when the page runs
    try
      gives_here!(() -> run(m, code, path), m, name === nothing ? Symbol[] : Symbol[name])
    finally
      PageGave.fit!(m, names_at(all))
    end
  end
end

rerun_below!(e::Editor, line::Int) = begin
  page_runs(e) || return
  run = page_run(e)
  i = findfirst(w -> w.step.first > line, run.works)
  i === nothing || (run.dirty = min(run.dirty, i))
  redraw_in!(e, 0)
  nothing
end

settle_page!(e::Editor; timeout::Real=20) = begin
  page_runs(e) || return true
  limit = time() + timeout
  while time() < limit
    in_background(e) ? page_tick!(e) : run_now!(e; look=true)
    run = page_run(e)
    run.busy || run.back !== nothing || return true
    sleep(0.005)
  end
  false
end
wait_page!(e::Editor; kw...) = settle_page!(e; kw...)

# --- on the worker thread ----------------------------------------------------------------------------------

"Wake the window from the worker thread, so it takes what came back"
wake_window!() = (f = STARTUP_WAKE[]; f == C_NULL || ccall(f, Cvoid, ()); nothing)

"""
Run the steps `items` of the page at `path` in its module `m`, in the folder
`dir`, one after another, and put what each comes to in `came`. `given` is what
the steps before them gave, each with its line. It stops at a step that has
lost its turn. `cache` is the run's own, which only this uses. The names in
`forget` go from the module first.
"""
run_items!(items, m::Module, path::String, dir::String, given::Vector{Tuple{Int,Gave}}, came, cache, forget) = begin
  lock(() -> run_each!(items, m, path, dir, given, came, cache, forget), scope_of(m).turn)
  nothing
end

run_each!(items, m, path, dir, given, came, cache, forget) = begin
  foreach(n -> forget!(m, n), forget)
  names, whole = names_at(given), true     # what the module has, and whether that's what every step gave
  PageGave.fit!(m, names)
  for item in items
    item.work.turn[] == item.turn || break
    if any(((line, _),) -> line > item.line, given)
      # Steps under this one ran before it: see `run_order`. It can't use what they gave.
      names, whole = names_at(given, item.line), false
      PageGave.fit!(m, names)
    elseif !whole
      names, whole = names_at(given), true
      PageGave.fit!(m, names)
    end
    r = try
      Base.invokelatest(run_item, item, m, path, dir, sheet_names(given, item.line), cache)
    catch err
      @error "A step of the page's run went wrong" exception=(err, catch_backtrace())
      broken(item, err)
    end
    add_names!(names, r.gave)
    refused = PageGave.fit!(m, names, first.(r.gave.names))
    if r.kind == :sum && !isempty(refused)
      r = failed_sum(item, only(values(refused)))
      add_names!(names, r.gave)
    end
    push!(given, (item.line, r.gave))
    put!(came, r)
    wake_window!()
  end
  whole || PageGave.fit!(m, names_at(given))
end

const NamePair = Pair{Symbol,Union{Nothing,Some}}

"Run one step of the page, on the worker thread. `given` is what the sheets have from the steps over it."
run_item(item, m, path, dir, given, cache) = begin
  if item.kind == :keep
    return came_to(item, item.gave)
  elseif item.kind == :sum
    value = try
      in_folder(() -> run_sum(m, item.code, path), dir)
    catch err
      return failed_sum(item, err isa LoadError ? err.error : err)
    end
    node = Base.invokelatest(present_inline, value)
    gave = item.name === nothing ? Gave() : Gave([(String(item.name), Given(value))], NamePair[item.name => Some(value)], true)
    return came_to(item, gave; value, out=node !== nothing ? node : (Base.invokelatest(said, value), false), amount=node === nothing ? Some(value) : nothing)
  end
  if item.kind == :code
    ok, value, gave = gives_here!(item.run, m, item.gives)
    # Code that went wrong gave the names that it came to before that. Another name can still have the value that a step over the block gave.
    names = NamePair[NamePair(n, n in gave ? value_in(m, n) : nothing) for n in item.gives]
    sheets = Tuple{String,Any}[(String(n), x === nothing ? NO_VALUE : Given(something(x)))
                               for (n, x) in Iterators.flatten((names, (n => value_in(m, n) for n in item.stays)))]
    return came_to(item, Gave(sheets, names, true); value, wrong=!ok, lacks=!ok && occursin("UndefVarError", string(value)))
  end
  got = try
    sheet_work(() -> hand_down(item.rows; given, cache), path)
  catch err
    (results=fill(Result(sprint(showerror, err), true), length(item.rows)), handed=Tuple{String,Any}[(n, NO_VALUE) for (n, _) in item.rows], gave=Pair{Symbol,Any}[])
  end
  wrong = findall(r -> r isa Result && r.failed, got.results)
  came_to(item, Gave(got.handed, sheet_pairs(got.handed, got.gave), false); wrong=!isempty(wrong), results=got.results,
          lacks=any(k -> occursin(NOT_THERE, got.results[k].text), wrong))
end

"What a row of a sheet says when it uses a name that isn't there: see `result_of` in blocks/sheet.jl"
const NOT_THERE = "isn't a name here"

"Each name that the rows `handed` give, with its value in `values`, or nothing when its row went wrong"
sheet_pairs(handed, values) = begin
  have = Set{Symbol}(first.(values))
  NamePair[(NamePair(Symbol(ident(name)), nothing) for (name, _) in handed if !isempty(ident(name)) && !(Symbol(ident(name)) in have))...;
           (NamePair(n, Some(v)) for (n, v) in values)...]
end

"What the step of `item` came to"
came_to(item, gave::Gave; wrong=false, lacks=false, value=nothing, out=nothing, amount=nothing, results=nothing) =
  (; kind=item.kind, work=item.work, turn=item.turn, gave, wrong, lacks, value, out, amount, results, rows=get(item, :rows, nothing))

failed_sum(item, err) =
  came_to(item, item.name === nothing ? Gave() : Gave([(String(item.name), NO_VALUE)], NamePair[item.name => nothing], true);
          wrong=true, lacks=err isa UndefVarError, out=(first(Base.invokelatest(sprint, showerror, err), LONGEST_FAILURE), true))

"What a step comes to when Ladder's own code for it broke. It's done, and says so, or the page would wait for it for ever."
broken(item, err) = begin
  item.kind == :sum && return failed_sum(item, err)
  item.kind == :keep && return came_to(item, item.gave)
  item.kind == :code && return came_to(item, Gave(); wrong=true, value=sprint(showerror, err))
  handed = Tuple{String,Any}[(n, NO_VALUE) for (n, _) in item.rows]
  came_to(item, Gave(handed, sheet_pairs(handed, ()), false); wrong=true, results=fill(Result(sprint(showerror, err), true), length(item.rows)))
end
