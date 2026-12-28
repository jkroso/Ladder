# The page runs from the top down
#
# The sums in a page's lines, its sheets, and the blocks that give the page
# names, like a SolidCraft design's mass, are the steps of one run, in the
# order of the page. Each step has the names that the steps over it gave, and
# none that a step under it gives. The steps run one after another in a thread
# of their own, so the window goes on drawing while they run.
#
# A block that takes long, like a design that SolidCraft makes again or a print
# that Bambu Studio slices, does its work on its own. The run gives it the
# values over it and goes on. The first step under it that uses what it gives
# waits for it, and so does each step under that one. So a step never shows an
# error only because a block over it wasn't done yet. A step that doesn't use
# what the block gives doesn't wait: what it shows is the same either way.
#
# A design that takes its numbers from sums under it, as a picture at the top of
# a page with the numbers in the text, is a step after the last of those sums.
# A step that uses what the design gives, like a sheet of what its parts cost,
# comes after the design then: see `run_order`. It still has the names that the
# steps over it on the page gave, and none that a step under it gives, though
# some of those ran before it: see `over_line` and `as_over!`.
#
# A change runs again only the steps from the first one that changed. What a
# step showed stays until its new value comes, and it's grey while it waits for
# more than `RUN_WAIT` seconds. Before those steps run again, the page's module
# loses the names that they gave, so no step reads a value from the run before.
#
# A `julia` block still runs only with ⌘Return. When it has run, the steps
# under it run again.
#
# A step that went wrong for want of something from outside Ladder, like the
# exchange rates when the Mac was offline, runs again when that comes: see
# `SUMS_AGAIN`.
#
# A `result` block runs its code as the window lays it out, but not before the
# parts over it that give the names its code uses have given them: see
# `waits_over`. So it waits for a board that a `view` block shows, until the
# board's compiler is done. When its code gives names, like `bom = …`, it's a
# step of the run too, and the steps under it that use them wait for it.
#
# Tests, printing, a page that another page shows, and a window that isn't on
# the screen run the sums as their lines are laid out: see `made`. And so does a
# page that this doesn't run: an email, or a page in a file of code.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI redraw_in!
@use "../markdown" Kind
@use "../blocks/sheet" SHEET Given Result NONE parts ident tally name_values needed assign! has_page_use page_use_bindings compile_names uses
@use "../blocks/calc_async" async_calc
@use "../shared" STARTUP_WAKE SUMS_AGAIN
@use "../files/webpage_view" script_value
@use "../base" exports...
@use "../blocks/live_view" present_inline problems invalidate_live!
@use "./run_code" workspace made_workspace
@use "./givers" forget! forget_gone! uses_any block_names_ver code_given
@use "./page_import" publish_page_vars! first_page_import imports_changed
@use "./code_names" page_bounds
@use "../blocks/sleep" given_names given_version block_waits_now will_give_now takes_now take_now! follow_now! sleepers_tick! print_of
@use "../page/page_async" PageLoadState

export PageRun, page_run, page_tick!, page_steps, wait_page!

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

"What a step gave, and the line of the page where the step starts. What the page's `julia` code gave has the line 0."
struct Gave
  line::Int
  given::Vector{Tuple{String,Any}}   # what the sheets under it have from it
  pairs::Vector{Pair{Symbol,Any}}    # the names and the values that it gave the page's module
end

"A piece of the run that the worker thread has"
mutable struct Batch
  task::Task
  came::Channel{Any}
  cut::Threads.Atomic{Int}   # the worker runs no step from this place on, and what comes back from one is dropped
end

"The run of the page of an editor: see the top of this file"
@def mutable struct PageRun
  path::String = ""
  steps::Vector{Step} = Step[]
  sent::Vector{Any} = Any[]                                      # what each step that ran, or was sent to run, ran from: `what`
  at::Int = 1                                                    # the next step to send
  done::Int = 0                                                  # the steps whose results have come back: 1:done
  batches::Vector{Batch} = Batch[]                               # sent to the worker, oldest first
  gave::Vector{Vector{Pair{Symbol,Any}}} = Vector{Pair{Symbol,Any}}[]          # by place: the names and values that each step gave the module
  given::Vector{Vector{Tuple{String,Any}}} = Vector{Tuple{String,Any}}[]       # by place: what each step gives the sheets under it
  waiting::Vector{Int} = Int[]                                   # the places of blocks that were given their values and still work
  versions::Dict{Int,Any} = Dict{Int,Any}()                      # by place: what a block's names were when the run took them
  forget::Set{Symbol} = Set{Symbol}()                            # names that the next batch takes out of the module first
  reassign::Vector{Pair{Symbol,Any}} = Pair{Symbol,Any}[]        # and names that it gives their values back
  dirty::Int = typemax(Int)                                      # the first step that has to run again, though its text is the same
  since::Float64 = 0.0                                           # when the run last started again
  greyed::Bool = false                                           # the steps that wait show grey
  busy::Bool = false
  held::Int = 0                                                  # frames that the run waited to start, for the window to make the page's blocks
  index::Dict{Tuple{String,Int},Int} = Dict{Tuple{String,Int},Int}()   # the place of each sum, by its code and which sum with that code it is
  sheets::Dict{Int,Int} = Dict{Int,Int}()                        # the place of each sheet, by which sheet it is
  cache::Dict{Any,Any} = Dict{Any,Any}()                         # the sheets' own, which only the worker thread touches
  ours::Set{Symbol} = Set{Symbol}()                              # the names that sheets and blocks gave the module, which only the worker touches
  again::Int = SUMS_AGAIN[]                                      # what `SUMS_AGAIN` was when the run last looked
  imports::Int = 0                                               # what `imports_changed` was for the page when the run last looked
end

# --- whether the page runs this way ------------------------------------------------------------------

"""
True when the page of `e` runs from the top down, in the background: a page of
Markdown in a window on the screen. Anything else runs its sums as their lines
are laid out.
"""
page_runs(e::Editor) = e.buf.view == :markdown && runs_sums(e) && async_calc(e)

"The run of the page of `e`, made when it's first asked for"
page_run(e::Editor) = begin
  run = state_of(e, PageRun)
  run.path == e.buf.path && return run
  # Another file shows in the window: its run starts afresh, once the old one's work is done
  foreach(b -> b.cut[] = 0, run.batches)
  # It's busy from the start, so that one who waits for the page waits for its first run too
  fresh = PageRun(path=e.buf.path, busy=true, since=time(), imports=imports_changed(e.buf.path))
  fresh.batches = run.batches
  e.states[PageRun] = fresh
  fresh
end

page_busy(e::Editor) = (run = get(e.states, PageRun, nothing); run isa PageRun && run.path == e.buf.path && run.busy)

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
      for m in eachmatch(r"!`([^`]+)`", line)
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
  # A block that gives the page no names and takes none, like a chart, is no step: no step waits for it
  taking = Set{Int}(first.(moves))
  kept = [i for (i, s) in enumerate(steps) if s.kind != :block || i in taking || !isempty(step_gives(e, s))]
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
      text = s.kind == :block ? join(s.lines, "\n") : s.name === nothing ? s.code : given_text(s.code)
      foreach(((_, _, used),) -> note(used), uses(text, compiled))
    end
    collect(out)
  end
end

"The forms of `name` that `needs_over` finds it by: as `ident` gives it, and with the letters that `ident` leaves out, like σ"
name_keys(name::AbstractString) = filter!(!isempty, unique!([ident(name), String(strip(lowercase(replace(name, r"[^\p{L}\p{N}]+" => "_")), '_'))]))

"""
True when the step `s` uses one of the names `names`, or gives one. It reads
the step's text with the names as words, so it says yes to a step that only
looks like it uses one: that step then waits when it needn't, and never the
other way round.
"""
mentions(s::Step, names) = begin
  isempty(names) && return false
  s.kind == :block && return false
  text = s.kind == :sum ? s.code : join(s.lines, "\n")
  plain = "_" * lowercase(replace(text, r"[^\p{L}\p{N}]+" => "_")) * "_"
  any(n -> occursin("_" * lowercase(String(n)) * "_", plain), names)
end

# --- each frame ------------------------------------------------------------------------------------------

"""
What the run of the page of `e` does in each frame: take what the worker
thread worked out, see which steps changed, and send it the next ones.
"""
page_tick!(e::Editor) = begin
  run = page_run(e)
  # A run that hasn't started waits until the window has made the page's blocks, which it does as it lays the page
  # out, so that a block that gives the page names, like a design, is a step from the first. It waits a few frames at most.
  # A block that sleeps behind its picture has no view, and needs none: see blocks/sleep.jl
  if isempty(run.sent) && any(s -> s.kind == :block && !haskey(e.nodes, (:asleep, s.lang, e.buf.path, s.n)) &&
      ((v = get(e.nodes, (:block, s.lang, e.buf.path, s.n), nothing)) === nothing || in_latest(block_deferred, v)), line_steps(e))
    st = get(e.states, PageLoadState, nothing)
    if st isa PageLoadState && (st.layout_incomplete || st.views_deferred)
      redraw_in!(e, 0)
      return e
    elseif run.held < 10
      run.held += 1
      redraw_in!(e, 0)
      return e
    end
  end
  take_back!(e, run)
  outside_came!(e, run)
  steps = page_steps(e)
  wakes!(e, run, steps)
  gone_names!(e, run, steps)
  from = first_changed(e, run, steps)
  from === nothing ? (run.steps === steps || (run.steps = steps; index!(run))) : again!(e, run, steps, from)
  follow_blocks!(e, run)
  send_steps!(e, run)
  grey!(e, run)
  run.busy && redraw_in!(e, isempty(run.batches) ? 0.05 : 0.02)
  e
end

"""
A name that no part of the page gives any more, like the name of a `julia`
block that's gone, goes from the page's module in the run's next batch, and
each step and live block that uses it runs again, so its error shows: see
`forget_gone!`.
"""
gone_names!(e, run::PageRun, steps::Vector{Step}) = begin
  b = e.buf
  key = (:run_gave, b.path)
  ver = (b.version, block_names_ver(e))
  had = get(e.nodes, key, nothing)
  had isa Tuple && had[1] == ver && return
  gave, gone = forget_gone!(e, had isa Tuple ? had[2] : nothing; now=false)
  e.nodes[key] = (ver, gave)
  isempty(gone) && return
  union!(run.forget, gone)
  run.busy || (run.since = time(); run.greyed = false)
  run.busy = true
  i = findfirst(s -> mentions(s, gone), steps)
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
    if what == :same && haskey(run.versions, i)
      run.versions[i] = in_latest(block_names_version, BLOCKS[lang], e, n)
    else
      run.dirty = min(run.dirty, i)
      run.busy || (run.since = time(); run.greyed = false)
      run.busy = true
    end
  end
end

"""
A print of the value that the run gave each of `names`, by name, or nothing
while a step that gives one of them hasn't come back. A name that no step
gives has none.
"""
read_values(e, run::PageRun, names) = begin
  out = Dict{String,String}()
  isempty(names) && return out
  want = Set{Symbol}(Symbol.(names))
  for i in run.done+1:length(run.steps)
    any(in(want), step_gives(e, run.steps[i])) && return nothing
  end
  for k in by_line(run, run.done), (n, v) in run.gave[k]
    n in want || continue
    x = script_value(v)
    out[String(n)] = print_of(x === nothing ? v : x)
  end
  out
end

"""
The places of the first `upto` steps of the run that have come back, in the
order of the page's lines. When two steps give one name, the lower one on the
page counts, and it can have run first: see `run_order`.
"""
by_line(run::PageRun, upto::Int) = sort(1:min(upto, length(run.gave), length(run.steps)), by=k -> run.steps[k].first)

"The place of each sum and sheet of the run"
index!(run::PageRun) = begin
  empty!(run.index)
  empty!(run.sheets)
  for (i, s) in enumerate(run.steps)
    s.kind == :sum && (run.index[(s.code, s.n)] = i)
    s.kind == :sheet && (run.sheets[s.n] = i)
  end
  run
end

"""
What a step went wrong for want of, like the exchange rates, may have come from
outside Ladder: see `SUMS_AGAIN`. The steps run again from the first one that
went wrong.
"""
outside_came!(e, run::PageRun) = begin
  now = SUMS_AGAIN[]
  if run.again != now
    run.again = now
    i = first_wrong(e, run)
    if i !== nothing
      run.dirty = min(run.dirty, i)
      run.cache = Dict{Any,Any}()
    end
  end
  # A page that this page imports gave new values
  imp = imports_changed(run.path)
  if run.imports != imp
    run.imports = imp
    i = first_page_import(run.steps)
    if i !== nothing
      run.dirty = min(run.dirty, i)
      run.cache = Dict{Any,Any}()
    end
  end
  nothing
end

"The place of the first step of the run that went wrong, or nothing"
first_wrong(e, run::PageRun) = begin
  path = e.buf.path
  for (i, s) in enumerate(run.steps)
    i > run.done && break
    if s.kind == :sum
      out = get(e.nodes, (:inline, path, s.code, s.n), nothing)
      out isa Tuple && out[2] === true && return i
    elseif s.kind == :sheet
      got = get(e.nodes, (:sheet_run, path, s.n), nothing)
      got isa Tuple && any(r -> r isa Result && r.failed, got[2]) && return i
    end
  end
  nothing
end

"""
The first step of the page that has to run again, or nothing: one whose text
changed since it was sent, a block whose names changed or that works again, a
sum whose result went from the page, or a step under code that ran.
"""
first_changed(e, run::PageRun, steps::Vector{Step}) = begin
  from = run.dirty
  run.dirty = typemax(Int)
  n = min(length(run.sent), length(steps))
  for i in 1:n
    i >= from && break
    what(steps[i]) == run.sent[i] || (from = i; break)
  end
  length(steps) < length(run.sent) && (from = min(from, length(steps) + 1))
  path = e.buf.path
  for i in 1:min(run.done, length(steps), from - 1)
    s = steps[i]
    if s.kind == :sum
      # Something took away what the sum made, like a change of the page's settings, so it runs again
      haskey(e.nodes, (:inline, path, s.code, s.n)) || (from = i; break)
    elseif s.kind == :block && !(i in run.waiting) && haskey(run.versions, i)
      T = BLOCKS[s.lang]
      # A block works again, as when its file changed, or it has other names now
      (block_waits_now(e, s.lang, T, s.n) || given_version(e, s.lang, T, s.n) != run.versions[i]) && (from = i; break)
    end
  end
  from > length(steps) && from > length(run.sent) && return nothing
  from
end

"""
Run again the steps of `steps` from the place `from`. What the worker still
runs from there on is dropped, and the names that those steps gave go from
the page's module before they run again.
"""
again!(e, run::PageRun, steps::Vector{Step}, from::Int) = begin
  old = run.steps
  foreach(b -> b.cut[] = min(b.cut[], from), run.batches)
  # The names that the steps from there gave, as their text says and as they gave them, unless a step over them gives the name too
  later = Set{Symbol}()
  for s in Iterators.flatten((view(old, min(from, length(old) + 1):length(old)), view(steps, min(from, length(steps) + 1):length(steps))))
    # A `result` block's code gives its names itself, and the run couldn't give them back
    s.kind == :block && in_latest(block_gives_itself, BLOCKS[s.lang]) && continue
    union!(later, step_gives(e, s))
  end
  for i in from:length(run.gave)
    foreach(((n, _),) -> push!(later, n), run.gave[i])
  end
  over = Set{Symbol}()
  for s in view(steps, 1:min(from - 1, length(steps)))
    union!(over, step_gives(e, s))
  end
  # What each of those has from the steps over the change
  had = Dict{Symbol,Any}(p for k in by_line(run, from - 1) for p in run.gave[k])
  # A name that the page's `julia` code gives stays: that code runs only with ⌘Return
  kept = code_given(e)
  for n in later
    n in kept && continue
    if n in over
      # It gets the value of the last step over the change that gave it
      haskey(had, n) && push!(run.reassign, n => had[n])
    else
      push!(run.forget, n)
    end
  end
  length(run.sent) >= from && resize!(run.sent, from - 1)
  length(run.gave) >= from && resize!(run.gave, from - 1)
  length(run.given) >= from && resize!(run.given, from - 1)
  filter!(i -> i < from, run.waiting)
  filter!(((i, _),) -> i < from, run.versions)
  run.at = min(run.at, from)
  run.done = min(run.done, from - 1)
  run.steps = steps
  index!(run)
  run.busy || (run.since = time(); run.greyed = false)
  run.busy = true
  e
end

"""
The names that the page's Julia code gives: its `julia` blocks, and the blocks
of Julia code like `ui` and `result`. Not the rows of a sheet, though their
lines are in a fence too: the run gives those, and takes them back before the
sheet runs again.
"""
code_given(e) = Set{Symbol}(Symbol(x.name) for x in page_bounds(e) if x.span === nothing && !startswith(x.name, '@'))

"""
Let each block that the run gave its values to go on with its work, and
take the names of each one that's done.
"""
follow_blocks!(e, run::PageRun) = begin
  isempty(run.waiting) && return
  for i in copy(run.waiting)
    s = run.steps[i]
    T = BLOCKS[s.lang]
    follow_now!(e, s.lang, T, s.n)
  end
end

"The values that the steps over the place `i` gave the module, by their names, as a design takes them"
values_over(run::PageRun, i::Int) = begin
  out = Dict{String,Any}()
  for k in by_line(run, i - 1), (n, v) in run.gave[k]
    x = script_value(v)
    x === nothing || (out[String(n)] = x)
  end
  out
end

"""
Send the worker the steps that can run now: from the next step, up to a block
that needs the results of the steps over it, or up to a step that uses what a
block that still works gives.
"""
send_steps!(e, run::PageRun) = begin
  isempty(run.batches) || return
  steps = run.steps
  items = Any[]
  isempty(run.forget) && isempty(run.reassign) ||
    (push!(items, (kind=:forget, place=0, line=0, names=collect(run.forget), pairs=copy(run.reassign))); empty!(run.forget); empty!(run.reassign))
  # A block that's done gives its names, before the steps that wait for them
  for i in copy(run.waiting)
    s = steps[i]
    T = BLOCKS[s.lang]
    block_waits_now(e, s.lang, T, s.n) && continue
    filter!(!=(i), run.waiting)
    push!(items, (kind=:names, place=i, line=s.first, pairs=Tuple{String,Any}[given_names(e, s.lang, T, s.lines, s.n)...]))
    run.versions[i] = given_version(e, s.lang, T, s.n)
  end
  waits_for = Set{Symbol}()
  for i in run.waiting
    union!(waits_for, step_gives(e, steps[i]))
  end
  path = e.buf.path
  while run.at <= length(steps)
    i = run.at
    s = steps[i]
    mentions(s, waits_for) && break
    if s.kind == :block
      # A block takes the values over it, so what the steps over it gave has to be back. A block that still works gives nothing yet.
      any(it -> it.kind != :forget, items) && break
      T = BLOCKS[s.lang]
      take_now!(e, s.lang, T, s.n, values_over(run, i))
      follow_now!(e, s.lang, T, s.n)
      push_sent!(run, i, s)
      run.at += 1
      if block_waits_now(e, s.lang, T, s.n)
        push!(run.waiting, i)
        union!(waits_for, step_gives(e, s))
        continue
      end
      push!(items, (kind=:names, place=i, line=s.first, pairs=Tuple{String,Any}[given_names(e, s.lang, T, s.lines, s.n)...]))
      run.versions[i] = given_version(e, s.lang, T, s.n)
      # The steps under it need what it gives, which comes back with this batch
      break
    elseif s.kind == :sum
      # A sum that made a node, like a switch, keeps it, so that the switch stays as it was, unless it's made from the page's names
      was = get(e.nodes, (:inline, path, s.code, s.n), nothing)
      keep = was isa Shown && !follows(s.code, all_names(e, run))
      push!(items, (kind=keep ? :keep : :sum, place=i, line=s.first, code=s.code, n=s.n, name=s.name))
    else
      push!(items, (kind=:sheet, place=i, line=s.first, n=s.n, rows=Tuple{String,String}[(String(a), String(b)) for (a, b) in parts.(s.lines)]))
    end
    push_sent!(run, i, s)
    run.at += 1
  end
  if isempty(items)
    finished!(e, run)
    return
  end
  m = workspace(e)
  isempty(path) || (PAGE_WINDOWS[page_key(path)] = e)
  dir = isdir(docdir(e)) ? docdir(e) : working_dir()
  run_path = isempty(path) ? joinpath(e.folder, "untitled.md") : path
  # The sheets have what the page's `julia` code made, before what the steps over them gave: see `code_given`.
  # A name that the run gave is the run's, and no batch runs now, so `run.ours` is the main thread's to read.
  given = Gave[Gave(0, code_given(e, m, run.ours), Pair{Symbol,Any}[])]
  append!(given, (Gave(steps[k].first, run.given[k], run.gave[k]) for k in 1:min(length(run.given), run.done)))
  came = Channel{Any}(Inf)
  cut = Threads.Atomic{Int}(typemax(Int))
  first_run = run.done == 0
  before = LAST_RUN[]
  task = Threads.@spawn begin
    before === nothing || try wait(before) catch end
    try
      run_steps!(items, m, run_path, dir, given, cut, came, run.cache, run.ours)
    finally
      LAST_RUN[] === current_task() && (LAST_RUN[] = nothing)
    end
  end
  LAST_RUN[] = task
  push!(run.batches, Batch(task, came, cut))
  run.busy = true
  # A page that shows for the first time waits a moment for its values, as code that ⌘Return runs does, so it doesn't show dots that soon go
  if first_run
    asked = time()
    while !istaskdone(task) && time() < asked + RUN_WAIT[]
      sleep(0.002)
    end
    take_back!(e, run)
  end
  nothing
end

push_sent!(run::PageRun, i::Int, s::Step) = (length(run.sent) >= i ? (run.sent[i] = what(s)) : push!(run.sent, what(s)); run)

"Every name that a step of the page gives"
all_names(e, run::PageRun) = begin
  out = Set{Symbol}()
  foreach(s -> union!(out, step_gives(e, s)), run.steps)
  out
end

"Nothing more to run: the page's `check` blocks run again, and what waited stops being grey"
finished!(e, run::PageRun) = begin
  (run.busy && run.at > length(run.steps) && isempty(run.waiting) && isempty(run.batches)) || return
  run.busy = false
  run.greyed = false
  all_gave = Pair{Symbol,Any}[]
  for k in by_line(run, run.done)
    append!(all_gave, run.gave[k])
  end
  publish_page_vars!(e, all_gave)
  CODE_RUNS[] += 1
  sums_run[] += 1
  redraw_in!(e, 0)
end

"The steps that wait show grey once they've waited for `RUN_WAIT` seconds"
grey!(e, run::PageRun) = begin
  run.busy || return
  run.greyed && return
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
  isempty(run.batches) && return
  got = false
  while !isempty(run.batches)
    batch = run.batches[1]
    ended = istaskdone(batch.task)
    while isready(batch.came)
      r = Base.take!(batch.came)
      r.place < batch.cut[] && (took!(e, run, r); got = true)
    end
    ended || break
    Base.istaskfailed(batch.task) && @error "The page's run went wrong" exception=TaskFailedException(batch.task)
    popfirst!(run.batches)
  end
  got && (sums_run[] += 1; redraw_in!(e, 0))
  isempty(run.batches) && run.at > length(run.steps) && finished!(e, run)
end

"Show what one step `r` came to"
took!(e, run::PageRun, r) = begin
  r.kind == :forget && return
  i = r.place
  path = e.buf.path
  while length(run.gave) < i; push!(run.gave, Pair{Symbol,Any}[]) end
  while length(run.given) < i; push!(run.given, Tuple{String,Any}[]) end
  run.gave[i] = r.gave
  run.given[i] = r.given
  run.done = max(run.done, i)
  if r.kind == :sum
    key = (:inline, path, r.code, r.n)
    if r.out isa Tuple
      e.nodes[key] = r.out
      r.out[2] && push!(problems, r.out[1])
    else
      shown = Shown(value=r.out, inline=true, of=r.value)
      r.out isa SemanticUI && own!(shown, r.out)
      e.nodes[key] = shown
    end
    amount = (:amount, path, r.code, r.n)
    r.amount === nothing ? delete!(e.nodes, amount) : (e.nodes[amount] = something(r.amount))
    values = get!(() -> Dict{Tuple{String,Int},Any}(), e.nodes, (:sum_values, path))
    delete!(values, (r.code, r.n))
    isempty(r.gave) || (values[(r.code, r.n)] = r.gave[1].second)
    # The code can load the drawing methods of a node, so the window draws one more frame soon after
    one_more_frame!(e)
  elseif r.kind == :sheet
    e.nodes[(:sheet_run, path, r.n)] = (r.rows, r.results)
  end
  nothing
end

run_shown(e::Editor, code::AbstractString, n::Int) = begin
  out = get(e.nodes, (:inline, e.buf.path, String(code), n), nothing)
  run = get(e.states, PageRun, nothing)
  waits = run isa PageRun && run.path == e.buf.path && run.busy && get(run.index, (String(code), n), 0) > run.done
  out === nothing && return (WAITING, true)
  (out, waits && run.greyed)
end

"What a sum shows before its first value has come"
const WAITING = ("…", false)

run_sheet(e::Editor, n::Int, texts) = begin
  got = get(e.nodes, (:sheet_run, e.buf.path, n), nothing)
  got === nothing && return nothing
  rows, results = got
  run = get(e.states, PageRun, nothing)
  place = run isa PageRun && run.path == e.buf.path ? get(run.sheets, n, 0) : 0
  fresh = rows == texts && !(run isa PageRun && run.busy && place > run.done)
  length(results) == length(texts) && return (results, fresh)
  (Result[r <= length(results) ? results[r] : NONE for r in eachindex(texts)], false)
end

sheet_waits(e::Editor, n::Int) = begin
  run = get(e.states, PageRun, nothing)
  run isa PageRun && run.path == e.buf.path && run.busy && run.greyed && get(run.sheets, n, 0) > run.done
end

rerun_below!(e::Editor, line::Int) = begin
  page_runs(e) || return
  run = page_run(e)
  i = findfirst(s -> s.first > line, run.steps)
  i === nothing || (run.dirty = min(run.dirty, i))
  redraw_in!(e, 0)
  nothing
end

# A `result` block's code gives names that sums under it use, and it runs as the
# window lays the block out, not as a step of the run. When it has run, the sums
# that use its names run again. What the run still works on from the first of
# them is dropped: a sum that went wrong for want of such a name, as it does when
# it runs before the block, would come back with that and show it.
rerun_sums!(e::Editor, sums) = begin
  page_runs(e) || return
  run = page_run(e)
  for (code, n) in sums
    i = get(run.index, (String(code), n), 0)
    i > 0 && (run.dirty = min(run.dirty, i))
  end
  redraw_in!(e, 0)
  nothing
end

waits_over(e::Editor, line::Int, names) = begin
  page_runs(e) || return nothing
  run = page_run(e)
  run.busy || return nothing
  # Before the run has started, nothing over the line has given anything
  started = !isempty(run.sent)
  steps = started ? run.steps : page_steps(e)
  # A block that's a step itself waits only for the steps before it. A design that takes numbers from under it runs
  # after them, and one of those could wait for the block.
  own = something(findfirst(s -> s.first == line, steps), length(steps) + 1)
  for (i, s) in enumerate(steps)
    (i < own && s.first < line) || continue
    (!started || i > run.done || i in run.waiting) || continue
    for n in step_gives(e, s)
      n in names && return n
    end
  end
  nothing
end

settle_page!(e::Editor; timeout::Real=20) = begin
  page_runs(e) || return true
  limit = time() + timeout
  while time() < limit
    page_tick!(e)
    page_busy(e) || return true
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
the steps before them gave. It stops at a step from the place `cut`.
`cache` and `ours` are the run's own, which only this thread touches.
"""
run_steps!(items, m::Module, path::String, dir::String, given::Vector{Gave}, cut, came, cache, ours::Set{Symbol}) = begin
  for item in items
    item.place == 0 || item.place < cut[] || break
    # The names that steps under this one gave before it ran: see `run_order`. Its code can't use their values.
    low = item.place == 0 ? Set{Symbol}() : Set{Symbol}(n for g in given if g.line > item.line for (n, _) in g.pairs)
    used = item.kind == :sum && !isempty(low) ? Symbol[n for n in low if !isempty(uses(item.code, (String(n),)))] : Symbol[]
    as_over!(m, used, given, item.line)
    r = try
      Base.invokelatest(run_item, item, m, path, dir, over_line(given, item.line), cache, ours)
    catch err
      @error "A step of the page's run went wrong" exception=(err, catch_backtrace())
      nothing
    end
    r === nothing || item.place == 0 || push!(given, Gave(item.line, r.given, r.gave))
    # The steps after it have the lowest value of each name again
    isempty(low) || as_over!(m, r === nothing ? used : union(used, (n for (n, _) in r.gave if n in low)), given, typemax(Int))
    r === nothing && continue
    put!(came, r)
    wake_window!()
  end
end

"What the steps over the line `line` of the page gave the sheets, in the order of the page"
over_line(given::Vector{Gave}, line::Int) =
  Tuple{String,Any}[x for g in sort(filter(g -> g.line <= line, given), by=g -> g.line) for x in g.given]

"""
Give each of `names` in the module `m` the value that it has at the line `line`
of the page: that of the lowest step over the line that gave it. A name that
no step over the line gave goes from the module.
"""
as_over!(m::Module, names, given::Vector{Gave}, line::Int) = begin
  pairs = Pair{Symbol,Any}[]
  for n in names
    at, value = -1, nothing
    for g in given
      at <= g.line <= line || continue
      k = findlast(p -> p.first == n, g.pairs)
      if k !== nothing
        at, value = g.line, Some(g.pairs[k].second)
      elseif g.line == 0 && (k = findlast(x -> x[1] == String(n), g.given)) !== nothing
        at, value = 0, Some(g.given[k][2].value)
      end
    end
    value === nothing ? forget!(m, n) : push!(pairs, n => something(value))
  end
  isempty(pairs) || assign!(m, pairs)
  nothing
end

"What a sum's code gives its name, as text: `2GW` for `farm = 2GW`"
given_text(code::AbstractString) = (eq = findfirst('=', code); eq === nothing ? "" : String(strip(code[nextind(code, eq):end])))

"Run one step of the page, on the worker thread"
run_item(item, m, path, dir, given, cache, ours) = begin
  if item.kind == :forget
    for n in item.names
      forget!(m, n)
      delete!(ours, n)
    end
    isempty(item.pairs) || assign!(m, item.pairs)
    return (kind=:forget, place=0, given=Tuple{String,Any}[])
  elseif item.kind == :keep
    gave = Pair{Symbol,Any}[]
    # The code of the steps before this one can have given the name a value, in a newer world than this one
    item.name === nothing || !Base.invokelatest(isdefined, m, item.name) || push!(gave, item.name => Base.invokelatest(getglobal, m, item.name))
    return (kind=:keep, place=item.place, gave=gave, given=Tuple{String,Any}[(String(n), Given(v)) for (n, v) in gave])
  elseif item.kind == :sum
    value, failed = try
      (in_folder(() -> run_sum(m, item.code, path), dir), false)
    catch err
      (err isa LoadError ? err.error : err, true)
    end
    amount = nothing
    if failed
      out = (first(Base.invokelatest(sprint, showerror, value), LONGEST_FAILURE), true)
    else
      node = Base.invokelatest(present_inline, value)
      node === nothing && (amount = Some(value))
      out = node !== nothing ? node : (Base.invokelatest(said, value), false)
    end
    gave = Pair{Symbol,Any}[]
    given_now = Tuple{String,Any}[]
    if item.name !== nothing
      if !failed && Base.invokelatest(isdefined, m, item.name)
        v = Base.invokelatest(getglobal, m, item.name)
        push!(gave, item.name => v)
        push!(given_now, (String(item.name), Given(v)))
      else
        push!(given_now, (String(item.name), given_text(item.code)))
      end
    end
    return (kind=:sum, place=item.place, code=item.code, n=item.n, out=out, value=failed ? nothing : value, amount=amount, gave=gave, given=given_now)
  elseif item.kind == :sheet
    rows = item.rows
    results = try
      sheet_work(() -> tally(rows; given=given, at=nothing, cache=cache), path)
    catch err
      fill(Result(sprint(showerror, err), true), length(rows))
    end
    gave = gives!(path, m, Tuple{String,Any}[rows...], given, ours)
    keep = Tuple{String,Any}[(n, x) for (n, x) in rows if !isempty(ident(n))]
    own_ids = Set{String}(ident(n) for (n, _) in keep)
    for (sym, val) in gave
      String(sym) in own_ids || push!(keep, (replace(String(sym), '_' => ' '), Given(val)))
    end
    return (kind=:sheet, place=item.place, n=item.n, rows=rows, results=results, gave=gave, given=keep)
  else   # :names, what a block gives
    gave = gives!(path, m, item.pairs, given, ours)
    return (kind=:names, place=item.place, gave=gave, given=item.pairs)
  end
end

"""
Give the page's module `m` the names of `rows`, each with what its expression
comes to, with the names `given` from over them. A name that the page's own
code gave, like a function of a `julia` block, keeps its value. It gives the
names and values that it gave.
"""
gives!(path::String, m::Module, rows::Vector{Tuple{String,Any}}, given, ours::Set{Symbol}) = begin
  isempty(rows) && return Pair{Symbol,Any}[]
  own = Set{String}(ident(n) for (n, _) in rows if !isempty(ident(n)))
  has_imp = has_page_use(rows)
  if has_imp
    for (_, expr) in rows
      parsed = page_use_bindings(expr)
      parsed === nothing && continue
      parsed.alias === nothing || push!(own, ident(String(parsed.alias)))
      for (_, to) in parsed.bindings
        push!(own, ident(String(to)))
      end
    end
  end
  given_needed = needed(given, rows)
  given_ids = Set{String}(ident(n) for (n, _) in given_needed if !isempty(ident(n)))
  values = try
    sheet_work(() -> name_values(Tuple{String,Any}[given_needed..., rows...]), path)
  catch
    Pair{String,Any}[]
  end
  last = Dict{Symbol,Any}()
  for (id, v) in values
    s = String(id)
    (s in own || (has_imp && !(s in given_ids))) && (last[Symbol(id)] = v)
  end
  to_set = Pair{Symbol,Any}[n => v for (n, v) in last if n in ours || !Base.invokelatest(isdefined, m, n)]
  isempty(to_set) || assign!(m, to_set)
  foreach(((n, _),) -> push!(ours, n), to_set)
  to_set
end
