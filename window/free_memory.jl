# The memory of a page goes back to the Mac when its tab closes
#
# `evict_closed!`, in tabs.jl, takes a closed page out of the tables that the
# window keeps. Three things kept its memory all the same, and this file ends
# them:
#
#   1. Other parts of the window still pointed at the page. A part of the
#      window that doesn't show now, like a button of another kind of page,
#      keeps the drawing that it had last. That drawing is in the tree of the
#      whole window, as it was then, so it kept the page that showed beside it:
#      a 3D model, a video, an HTML page. `forget_drawings!` drops those
#      drawings. `forget_buffer!` and `forget_layouts!` do the same for the
#      text of the page and for its lines as they were laid out.
#   2. Julia collects its garbage when it needs room. What has lived for a
#      while is only looked at in a full collection, and hours can go by before
#      one comes. `free_soon!` asks for one after a page closes.
#   3. macOS keeps the memory of a big array that Julia lets go of, to give it
#      out again, and it counts as Ladder's until the Mac runs short.
#      `give_back!` hands it over at once. Linux keeps what was in smaller
#      pieces in the same way, and Windows keeps nothing. Skia does the same with the memory
#      on the graphics card that a big picture took, and `free_memory!`
#      empties that too.
#
# A full collection stops every window: for 20 to 40 ms with 100 MB of live
# data, and for seconds with some GB. So it waits until nobody types, scrolls
# or moves the mouse, and it waits longer when the stop will be longer: see
# `time_to_free`. Ten tabs that close one after another need only one.

@use "github.com/jkroso/UI.jl" SemanticUI window_of
@use "github.com/jkroso/UI.jl/Interface/abstract" Memo
@use "github.com/jkroso/MiniFB.jl/metal_bridge" cached_offscreen_ctx purge_cache!
@use "../base" exports...
@use "../files/pictures" forget_pictures!
@use "../page/page_async" wake_page!

export FREES, FREEING, IDLE_WATCHING, IDLE_QUIET, IDLE_EVERY, IDLE_ALLOC,
       forget_buffer!, forget_drawings!, forget_layouts!, forget_views!, forget_page_pictures!,
       free_memory!, free_soon!, give_back!, names_path, time_to_free, time_to_idle_free, watch_idle!

"True when the key `k` of a window's parts has the path `path` in it, at any depth"
names_path(k, path) = k isa AbstractString ? k == path : k isa Tuple && any(x -> names_path(x, path), k)

# --- what still points at a closed page ---------------------------------------------------

"""
Drop the lines of the page at `path`, as they were laid out, from `flows`. A
part of the page that's wider or narrower than the text has a store of its own
in `flows`, with the lines of every page that had one of that width.
"""
forget_layouts!(flows::FlowStore, path) = begin
  for d in every_width(flows), (k, v) in collect(d)
    v isa FlowStore ? forget_layouts!(v, path) : names_path(k, path) && delete!(d, k)
  end
  flows
end

"Drop what `flows` keeps of the block views `views`, whose page has closed"
forget_views!(flows::FlowStore, views) = begin
  for d in every_width(flows), (k, v) in collect(d)
    v isa FlowStore ? forget_views!(v, views) : k isa Tuple && any(x -> x in views, k) && delete!(d, k)
  end
  flows
end

"""
Take the text `b` of a closed page out of the notes that the parts of the
window keep about the page they last looked at. Such a note is a field that's
nothing until its part first looks at a page, so it can be nothing again.
"""
forget_buffer!(e, b) = begin
  for s in values(e.states), i in 1:fieldcount(typeof(s))
    isdefined(s, i) && Nothing <: fieldtype(typeof(s), i) || continue
    v = getfield(s, i)
    (v === b || v isa Tuple && any(x -> x === b, v)) && setfield!(s, i, nothing)
  end
  e
end

"True when a field or a list of the type `T` can hold a part of the window, or a list of them"
can_hold(T) = typeintersect(T, Union{SemanticUI,AbstractDict,AbstractVector}) !== Union{} &&
  !(T <: Union{AbstractDict,AbstractVector} && typeintersect(eltype(T) <: Pair ? fieldtype(eltype(T), 2) : eltype(T), Union{SemanticUI,AbstractDict,AbstractVector}) === Union{})

"The fields of each kind of part that can hold other parts"
const HOLDERS = IdDict{DataType,Vector{Int}}()
holders(T::DataType) = get!(() -> Int[i for i in 1:fieldcount(T) if fieldname(T, i) !== :memo && can_hold(fieldtype(T, i))], HOLDERS, T)

"""
Drop the drawing that each part of the window of `e` keeps to use again. The
next frame draws the parts that show, and the others wait until they show.
"""
forget_drawings!(e) = begin
  seen, todo, trees = Base.IdSet{Any}(), Any[], Base.IdSet{Any}()
  look(@nospecialize(x), deep=2) = if x isa SemanticUI
    x in seen || (push!(seen, x); push!(todo, x))
  elseif deep > 0 && x isa Union{AbstractDict,AbstractVector} && can_hold(typeof(x))
    foreach(v -> look(v, deep - 1), x isa AbstractDict ? collect(values(x)) : x)
  end
  # The parts in the tree that the drawing `g` is in: its own window's, as it was when `g` was last drawn there
  tree(@nospecialize(g)) = begin
    while (up = getfield(g, :parent)) !== nothing
      g in trees && return
      g = up
    end
    below = Any[g]
    while !isempty(below)
      n = pop!(below)
      n in trees && continue
      push!(trees, n)
      hasfield(typeof(n), :from) && look(getfield(n, :from))
      child = hasfield(typeof(n), :firstchild) ? getfield(n, :firstchild) : nothing
      while child !== nothing
        push!(below, child)
        child = getfield(child, :nextsibling)
      end
    end
  end
  look(e)
  look(e.nodes)
  while !isempty(todo)
    x = pop!(todo)
    memo = getfield(x, :memo)
    setfield!(x, :memo, nothing)
    memo isa Memo && tree(memo.geometry)
    x === e || foreach(i -> isdefined(x, i) && look(getfield(x, i)), holders(typeof(x)))
  end
  length(seen)
end

"The files of the pictures that the page `b` shows"
picture_files(b) = begin
  isabspath(b.path) || return Set{String}()
  dir = dirname(b.path)
  Set{String}(abspath(dir, expanduser(unescaped(p.src))) for l in b.lines if occursin("![", l) for p in pictures_in(l, 0, length(l)) if !occursin("://", p.src))
end

"""
Let go of the pictures of the page `b`, which has closed. A picture stays when
another open page of any window has a file of that name in its text.
"""
forget_page_pictures!(b) = begin
  files = picture_files(b)
  isempty(files) && return nothing
  for e in editors, o in values(e.buffers)
    o === b && continue
    filter!(f -> !any(l -> occursin("![", l) && occursin(basename(f), l), o.lines), files)
  end
  forget_pictures!(files)
end

# --- giving it back -----------------------------------------------------------------------

"""
Hand the memory that Julia has let go of back to macOS, and give how many
bytes that was. The allocator of macOS queues it, and the kernel takes it from
the queue only when the Mac runs short. It then counts as Ladder's, and macOS
writes it to the disk before it takes it. This asks the kernel to take it all
now. On Linux the C library keeps the memory of smaller arrays, and this has it
give back each page that's empty. It's 0 on a macOS that has no such queue, and
on Windows.
"""
give_back!() = begin
  if Sys.islinux()
    before = in_memory()
    @ccall gc_safe=true malloc_trim(0::Csize_t)::Cint
    return max(0, before - in_memory())
  end
  Sys.isapple() || return 0
  got, due = Ref{UInt64}(0), Ref{UInt64}(0)
  try
    me = unsafe_load(cglobal(:mach_task_self_, UInt32))
    ccall(:mach_vm_deferred_reclamation_buffer_flush, Cint, (UInt32, UInt32, Ptr{UInt64}, Ptr{UInt64}), me, typemax(UInt32), got, due) == 0 || return 0
    Int(got[])
  catch
    0
  end
end

"How many bytes of memory this process has now, on Linux"
in_memory() = parse(Int, split(read("/proc/self/statm", String))[2]) * Int(ccall(:getpagesize, Cint, ()))

const FREE_LOCK = ReentrantLock()
const LAST_FREED = Ref(0.0)
const LAST_ALLOC = Ref(Int64(0))

"Collect all of Julia's garbage and hand its memory back to macOS. It gives how many bytes macOS took."
free_memory!() = lock(FREE_LOCK) do
  live = Base.gc_live_bytes()
  STOP_RATE[] = @elapsed(GC.gc(true)) / max(live, 1)
  # What a picture or a model had on the graphics card goes in the window's next frame
  wake_page!()
  sleep(0.2)
  # A window empties its own store of what it drew after 10 seconds. Nothing empties the one for pictures off the screen.
  purge_cache!(cached_offscreen_ctx[])
  got = give_back!()
  LAST_FREED[] = time()
  LAST_ALLOC[] = Int64(Base.gc_total_bytes(Base.gc_num()))
  got
end

"True or false to free the memory of a closed page or not, whatever its window. When it's nothing, a window on the screen does."
const FREES = Ref{Union{Nothing,Bool}}(nothing)
const FREE_AFTER = 1.0    # seconds after the last page closed
const QUIET = 0.5         # seconds in which nobody used a window
const FREE_BY = 20.0      # seconds after which a short stop doesn't wait for that
const SHORT_STOP = 0.1    # seconds
"How many seconds a full collection takes for each byte of live data: a guess, until the first one has run"
const STOP_RATE = Ref(4e-10)

const IDLE_QUIET = Ref(15.0)                # seconds of no input before an idle full collection runs
const IDLE_EVERY = Ref(45.0)                # minimum seconds between idle full collections
const IDLE_ALLOC = Ref(32 * 1024 * 1024)    # bytes allocated since the last sweep before idling collects again

"""
True when a full collection that stops the windows for about `stop` seconds can
run now: `closed` seconds after the last page closed, and `still` seconds after
somebody last used a window. A stop of 1 second waits until nobody has used one
for 10 seconds, so it doesn't come between two words that somebody types.
"""
time_to_free(closed, still, stop) =
  closed >= FREE_AFTER && still >= max(QUIET, 10stop) || closed >= FREE_BY && stop < SHORT_STOP

"""
True when an idle full collection can run now: `since_free` seconds since the
last full collection, `still` seconds since somebody last used a window, `stop`
seconds of expected pause, and `allocated` bytes allocated since the last sweep.
"""
time_to_idle_free(since_free, still, stop, allocated) =
  allocated >= IDLE_ALLOC[] && since_free >= IDLE_EVERY[] && still >= max(IDLE_QUIET[], 10stop)

const CLOSED_AT = Ref(0.0)
const FREEING = Threads.Atomic{Bool}(false)
const IDLE_WATCHING = Threads.Atomic{Bool}(false)

__init__() = begin
  CLOSED_AT[] = 0.0
  LAST_FREED[] = 0.0
  LAST_ALLOC[] = Int64(0)
  FREEING[] = false
  IDLE_WATCHING[] = false
  nothing
end

"What changes in the windows while somebody uses them"
in_use() = Any[(w = window_of(e); w === nothing ? nothing : (w.mouse, w.keys, e.scroll.offset, e.buf.version, e.buf.caret)) for e in copy(editors)]

"Free the memory of the page that just closed in the window of `e`, once the windows are quiet: see `free_memory!`. It doesn't wait."
free_soon!(e) = begin
  (FREES[] === nothing ? on_screen(e) : FREES[]) || return nothing
  CLOSED_AT[] = time()
  Threads.atomic_cas!(FREEING, false, true) && return nothing   # one is on its way, and it waits for this page too
  errormonitor(Threads.@spawn free_when_quiet!())
  nothing
end

"Wait until nobody uses a window, then free the memory of every page that closed up to then"
free_when_quiet!() = try
  done = 0.0
  while done < CLOSED_AT[]
    was, since = in_use(), time()
    while !time_to_free(time() - CLOSED_AT[], time() - since, STOP_RATE[] * Base.gc_live_bytes())
      sleep(0.1)
      now = in_use()
      isequal(now, was) || ((was, since) = (now, time()))   # a mouse that's outside the window is at NaN, which isn't == NaN
    end
    done = time()
    free_memory!()
  end
finally
  FREEING[] = false
end

"Start watching open windows so memory is reclaimed whenever the app sits idle after doing work."
watch_idle!() = begin
  FREES[] === false && return nothing
  Threads.atomic_cas!(IDLE_WATCHING, false, true) && return nothing
  errormonitor(Threads.@spawn idle_when_quiet!())
  nothing
end

"While any window is open, run `free_memory!` whenever the app sits idle after allocating memory."
idle_when_quiet!() = try
  LAST_FREED[] == 0.0 && (LAST_FREED[] = time())
  LAST_ALLOC[] == 0 && (LAST_ALLOC[] = Int64(Base.gc_total_bytes(Base.gc_num())))
  was, since = in_use(), time()
  while !isempty(editors) && FREES[] !== false
    sleep(min(1.0, max(0.05, IDLE_QUIET[] / 4)))
    (isempty(editors) || FREES[] === false) && break
    now_t = time()
    now_state = in_use()
    if !isequal(now_state, was)
      was, since = now_state, now_t
      continue
    end
    FREEING[] && continue
    allocated = Int64(Base.gc_total_bytes(Base.gc_num())) - LAST_ALLOC[]
    if time_to_idle_free(now_t - LAST_FREED[], now_t - since, STOP_RATE[] * Base.gc_live_bytes(), allocated)
      free_memory!()
      was, since = in_use(), time()
    end
  end
finally
  IDLE_WATCHING[] = false
end

# The build of the app closes tabs in a window that isn't on the screen, so it never runs these
precompile(free_when_quiet!, ())
precompile(idle_when_quiet!, ())
precompile(watch_idle!, ())
precompile(free_memory!, ())
precompile(give_back!, ())
