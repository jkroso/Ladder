# Functions that more than one file gives methods to, each for its own types,
# like a drop at the end of a drag on a calendar, a schedule or a takeoff. A
# function is named here once, so that each file adds its methods to the same
# function and not to one of its own.
#
#     drop!(v::CalendarView) = ...   # calendar_view.jl
#     drop!(v::TakeoffView) = ...    # main.jl

export drop!, dragging, click_twice!, settle!, answer!, commit!, stop_asking!, full_room, row_at, vertical,
       beside, diff_wide, beside!, found!, on_paper, show_place!, ask!, button!, field, fit!, fit_zoom,
       moved!, order_words, page!, say!, table_head, toolbar, callee, extent, julia_file, level, level!,
       levels, ways, way, way!, way_view, type_name, add_row!, field_text, hold!, keep!, narrowed, tip, caret, pointed, press!,
       chip_words, choice_input, choose!, choosing_tick!, chosen, draw_drag, hush!, key_given!, locate, marks,
       more_words, name_row!, own_button, stop_choosing!, theme!, turn!, works_here, step!, locked, asks,
       add_to_favourites!, page_covers, remove_from_favourites!, choices_for, typed_as, put_back!, runs_at_once,
       sidenote, worded, matter_view, on_own_page, table_view, web_kind, table_item, page_side, page_outline, side_name, side_icon,
       shows_lock, page_undo!,
       page_back!, wide_words, chip_click, chip_kind, chip_start, look!, look_of, put_look!, shown_at, drag!,
       hint, head_in_charge, block_in_charge, own_levels, compact_width, chip_wider, open!, trash!, julia_code, go_view!, follow!,
       page_bottom, holds_words, move!, open_palette!, show_code!,
       SyncDict, StagedSyncDict, flush_staged!, in_latest, HookCache, hook_is_default, IconCacheProxy, ICON_CACHE_PROXY, flush_icons!,
       STARTUP_LOADING, STARTUP_WAKE, STARTUP_BUILTIN_BAR_KEYS, working!, SUMS_AGAIN,
       EXT_CACHE_PRELOAD, EXT_CACHE_BUILD, LEARNED_LOAD, LEARN

"A drag on the part `v` ended: what moved is written down"
function drop! end

"True while the mouse drags something of the part `v`"
function dragging end

"Note a click at `(x, y)` on the part `v`. True when it's the second of two clicks in one place."
function click_twice! end

"Take away the field that the part `v` shows for a new thing. With `keep`, what was typed goes into its block."
function settle! end

"Do what the text field of the part `v` was for with what's typed in it"
function answer! end

"Write the part `v` into its block. ⌘Z takes the change back."
function commit! end

"Take the text field of the part `v` away. The keyboard goes back to the part."
function stop_asking! end

"How tall the part `v` is when it fills the window and what it shows needs less"
function full_room end

"The place of the row of the part `v` that's `y` down the window, or nothing"
function row_at end

"The place one line up or down from the caret, in the part that the caret is in"
function vertical end

"True when the part `v` shows the old lines beside the new"
function beside end

"How wide the lines of a change are in the part `v`"
function diff_wide end

"Show the old lines beside the new ones in `x`, or under them"
function beside! end

"Work out again what the search of the part `v` finds"
function found! end

"True while the page of the editor `e` is drawn for paper"
function on_paper end

"Move the part `v`, if it must, so that all of `card` shows"
function show_place! end

"Show the text field for `what`, with `text` in it and selected"
function ask! end

"The button of `v` that's kept under `key`, with what it does and shows now"
function button! end

"The text field in a box, where the thing that it changes was"
function field end

"Show the whole of the view `v`"
function fit! end

"How many px to a point fits the whole page in the view, with white round it"
function fit_zoom end

"Note that the view moved just now, and keep the page in it"
function moved! end

"What the two orders of a column are called"
function order_words end

"Go on by `by` pages"
function page! end

"A sentence at the foot of the block"
function say! end

"The headings of a table: of the measures of a takeoff, or made from `words`"
function table_head end

"The buttons over the part `v`"
function toolbar end

"The function that a call names: from the types `tt`, or at a place in code"
function callee end

"How far something goes: the lines of a Flow, a canvas, the data of a chart, or a column of a sheet"
function extent end

"True when the page or the buffer is a file of Julia code that you change. For a method `m`, the file of Julia's own code that it's in"
function julia_file end

"The level that `node` shows at"
function level end

"Show `node` at level `i` of `levels(node)`"
function level! end

"The levels of abstraction that `node` can show at, from the lowest to the highest"
function levels end

"The ways that `node` can show at level `i` of `levels(node)`, or `()` for a level with one way to show"
function ways end

"The way of `ways(node, i)` that `node` shows in at level `i`, or would show in there"
function way end

"Show `node` at level `i` of `levels(node)`, in way `k` of `ways(node, i)`. With `node` alone, show its level in its next way."
function way! end

"What shows the file of the part `v` of the page of `e` in the way `way` of its highest level, when that isn't the way that its kind of file starts in: see files/file_ways.jl"
function way_view end

"A type as Julia writes it, with no module's name in front of a type of the module `m`"
function type_name end

"Add a row to the table of the form `v`, with what's in its fields, in one edit, so one ⌘Z takes it away"
function add_row! end

"Lay out the text of the field `f` for `room`, and give what shows it, with how tall its text is and how tall its first line is"
function field_text end

"Keep something as it is: the view on the page, a film's picture for `seconds`, or a column of a sheet"
function hold! end

"Keep only the rows that have `words` in column `column`"
function keep! end

"True when column `c` of `s` shows only some rows"
function narrowed end

"What the mouse over a formula says"
function tip end

"Draw a caret: in a Flow, in a sheet, or at a side of a rectangle"
function caret end

"The name of the thing that the mouse is on in `part`, or nothing"
function pointed end

"What a press of the mouse does on a part: a sheet, a film, or the page"
function press! end

"What a chip says"
function chip_words end

"The field at the top of the list of where rows can come from, that searches it"
function choice_input end

"Choose row `k` of a list, or the thing `item`"
function choose! end

"What happens in each frame to a list while you choose from it"
function choosing_tick! end

"True when the row `r` of the list is where the block's rows come from now, or one of the tables that a chart draws"
function chosen end

"Draw what a drag is doing"
function draw_drag end

"Stop the sound or the video that the breadcrumb's player is playing, and end the program of a SolidCraft design that it shows"
function hush! end

"Keep `key` as the key that `v` names, and say how that went"
function key_given! end

"The place in a sheet under a point that is (dx, dy) from the top left of its item"
function locate end

"The boxes that the selection covers in a Flow or a sheet, or the marks of a folder"
function marks end

"What the line under the table says"
function more_words end

"Give the row on line `i`, which has no name, a place for one, and put the caret there"
function name_row! end

"True when the node `n` has a button beside it that stands for all that's in it"
function own_button end

"Take the list away"
function stop_choosing! end

"Use the colours called `name` for the page"
function theme! end

"Go on: by `by` pages of a PDF file or a view that zooms, or by a turn of an agent's session"
function turn! end

"True when the command called `name` has something to work on in the window of `e`, where the type of what's in focus can't say so"
function works_here end

"While a file of the gallery fills the window, go `by` files on"
function step! end

"True for contacts in a page that can't be changed, like an email"
function locked end

"The arguments of the method `sig` that the palette asks for by their place, in their order"
function asks end

"Make a folder a favourite, for Add To Favourites"
function add_to_favourites! end

"True when what `page_view` gives for `o` covers the page's whole space in the window"
function page_covers end

"Take a folder off the favourites, for Remove From Favourites"
function remove_from_favourites! end

"What the palette's list offers for a chip of the type `T` in the window of `e`, from the nearest"
function choices_for end

"The value of type `T` that `text` means when typed into a palette chip, or nothing"
function typed_as end

"Give the command `name` the bundle's shortcuts again"
function put_back! end

"True for a command that changes nothing that you'd want to look at before it runs, like Go To or Theme"
function runs_at_once end

"Fainter words at the right of the row of `x`, or none"
function sidenote end

"The words that the palette shows for `x`, in a row and in a chip"
function worded end

"What shows in place of the card of the front matter of the page `o`, which the directory `d` holds, while the caret isn't in it"
function matter_view end

"True when the page shows the folder `o`'s own page, when that's a file in it, like a blog's Readme"
function on_own_page end

"What shows in place of the table in lines `from` to `to` of the page `o`, which the directory `d` holds, while the caret isn't in it"
function table_view end

"The kind of the web folder at `f`, which is in the web folder `d`"
function web_kind end

"The table in lines `from` to `to` as what its page's kind of folder shows in its place, or nothing when the kind shows the table"
function table_item end

"What shows in a panel at the right of the window, beside what `page_view` gives for `o`"
function page_side end

"""
The outline of `o`, what the page of `e` shows: its headings and its parts, as
`Entry`s, or nothing when a thing of its kind has no outline. A kind of file or
folder that can list its parts has a method of this. An outline can be empty,
like that of a page with no headings yet.
"""
function page_outline end

"What the button that hides the panel at the right calls the panel of `o`"
function side_name end

"The icon of the button that shows and hides the panel at the right of the page of `o`"
function side_icon end

"True when the top bar shows a lock for the page of `o`, a file or a folder that's only shown: one that you can't change"
function shows_lock end

"""
Take back the last change that the page of `o` made to its file, or with
`again`, make again the last change that was taken back, for ⌘Z and ⌘⇧Z.
True when the page did, and false when it has no change of its own to take
back, so the page's text takes it back, as it does a change to its lines.
"""
function page_undo! end

"Take a step back in what `page_view` gives for `o`, before the window shows the file that showed before"
function page_back! end

"True when the words that the command `name` asks for are what it's for, as the words of Ask Agent are"
function wide_words end

"What a click at the mouse of the window `w` chooses for a chip of the type `T`, or nothing"
function chip_click end

"`:choice` for a type whose things to choose from are few and fixed"
function chip_kind end

"What a chip of the type `T` starts as when the palette asks for one, or nothing"
function chip_start end

"Show in the window what the command `name` does with `args`, for a row that the arrows reached"
function look! end

"`look_of(e, Val(name))` gives how the window of `e` looks now in the ways that the command `name` changes it, for a command that shows each row of its list in the window as the arrows reach it"
function look_of end

"What `put_look!` gives"
function put_look! end

"Where the thing `x` that a chip has shows in the window of `e`, for a line round it, or nothing"
function shown_at end

"While the mouse button is down, go to the level of each stop of `l` that the mouse comes to, and return true"
function drag! end

"The first shortcut of the command `name` with two spaces before it, to end a tooltip with, or nothing when the command has no keys"
function hint end

"What shows the page's front matter, like the top of an email, while ⌘E is about it"
function head_in_charge end

"The block of the page of `e` with levels of its own, while ⌘E is about it: see \"the levels of a block\" in sum_functions.jl"
function block_in_charge end

"""
True when `node` has levels of its own: `levels(node)` is its own answer, and
not the answer of the part that it's in. A kind of part has them when its type
has a method of `levels`. A kind whose parts differ says so with a method of
this, like a block that a file defines, which has levels when its file gives
it some.
"""
function own_levels end

"How wide the side menu `menu` stays while the sidebar is closed"
function compact_width end

"`chip_wider(x, e)` gives the thing of the same type as `x` that holds it in the window of `e`, like the block that a paragraph is in, or nothing"
function chip_wider end

"Show the file or the folder at `path` in the page of the editor `e`"
function open! end

"Move the file or the folder at `path` to the Trash, and take it out of the sidebar of the editor `e`"
function trash! end

"The first and last line of the code of the `julia` code block that line `i` is in, or nothing when the line isn't in one"
function julia_code end

"Show the file of the `view` block `v` in the window, as a click on a link to it does"
function go_view! end

"Open a link"
function follow! end

"The room under the last line of the page"
function page_bottom end

"How many folders and files the table `t`, a `FolderTable`, lists, in words, and what the folder holds, once that's known"
function holds_words end

"Move the caret to `p`, which was reached by going in the direction `by`"
function move! end

"Open the command palette on the command called `name`, to ask for what it takes"
function open_palette! end

"Show the method `m` in a window beside the window of `e`"
function show_code! end

"True while startup.md's code is running on a background worker thread"
const STARTUP_LOADING = Threads.Atomic{Bool}(false)

"Optional C callback (glfwPostEmptyEvent) to wake the UI event loop when background startup finishes"
const STARTUP_WAKE = Ref{Ptr{Cvoid}}(C_NULL)

"""
Ladder adds 1 to this when a sum that went wrong may work now, because what it
read from outside Ladder has come, like the exchange rates. Each page then runs
again its steps that went wrong: see `page_tick!`.
"""
const SUMS_AGAIN = Threads.Atomic{Int}(0)

"Other work on worker threads that Ladder waits for when it quits, besides the runs of `LAST_RUN`: see `work_ended` in buffer.jl"
const WORKING = Task[]
const WORKING_LOCK = ReentrantLock()

"Count the task `t` among the work that Ladder waits for when it quits, and give it back"
working!(t::Task) = @lock WORKING_LOCK (filter!(!istaskdone, WORKING); push!(WORKING, t); t)

"Keys in BAR_PARTS that existed before background startup began, so thread 1 only runs built-ins while extensions load"
const STARTUP_BUILTIN_BAR_KEYS = Ref{Set{Symbol}}(Set{Symbol}())

"Optional callback `(code::AbstractString) -> nothing` to preload compiled `.lad` extension caches before running startup code."
const EXT_CACHE_PRELOAD = Ref{Any}(nothing)

"Optional callback `(code::AbstractString) -> nothing` to compile `.lad` extension caches in the background after startup finishes."
const EXT_CACHE_BUILD = Ref{Any}(nothing)

"Optional callback `(code::AbstractString) -> nothing` to load the machine code that the app has learned, once the extensions are loaded: see app/learned.jl."
const LEARNED_LOAD = Ref{Any}(nothing)

"Optional callback `(code::AbstractString) -> nothing` to compile in the background what earlier runs of the app had to compile in use."
const LEARN = Ref{Any}(nothing)

"""
A thread-safe Dict for Ladder's extension tables (`EACH_FRAME`, `BAR_PARTS`,
`PAGE_TITLES`, `BUTTONS`, `BLOCKS`, `SITE_KINDS`, etc.) so `startup.md` can
register extensions on a worker thread while the window paints on thread 1.
"""
mutable struct SyncDict{K,V} <: AbstractDict{K,V}
  dict::Dict{K,V}
  lock::ReentrantLock
  ks::Union{Nothing,Vector{K}}
  vs::Union{Nothing,Vector{V}}
  ps::Union{Nothing,Vector{Pair{K,V}}}
end
SyncDict{K,V}() where {K,V} = SyncDict{K,V}(Dict{K,V}(), ReentrantLock(), nothing, nothing, nothing)
sync_dirty!(d::SyncDict) = (d.ks = nothing; d.vs = nothing; d.ps = nothing)
Base.length(d::SyncDict) = @lock d.lock length(d.dict)
Base.isempty(d::SyncDict) = @lock d.lock isempty(d.dict)
Base.haskey(d::SyncDict, k) = @lock d.lock haskey(d.dict, k)
Base.getindex(d::SyncDict, k) = @lock d.lock d.dict[k]
Base.setindex!(d::SyncDict, @nospecialize(v), k) = (@lock d.lock (d.dict[k] = v; sync_dirty!(d)); d)
Base.delete!(d::SyncDict, k) = (@lock d.lock (delete!(d.dict, k); sync_dirty!(d)); d)
Base.empty!(d::SyncDict) = (@lock d.lock (empty!(d.dict); sync_dirty!(d)); d)
Base.get(d::SyncDict, k, @nospecialize(default)) = @lock d.lock get(d.dict, k, default)
Base.get(f::Union{Function,Type}, d::SyncDict, k) = @lock d.lock get(f, d.dict, k)
Base.get!(d::SyncDict, k, @nospecialize(default)) = @lock d.lock begin
  haskey(d.dict, k) ? d.dict[k] : (sync_dirty!(d); d.dict[k] = default)
end
Base.get!(f::Union{Function,Type}, d::SyncDict, k) = @lock d.lock begin
  haskey(d.dict, k) ? d.dict[k] : (v = f(); sync_dirty!(d); d.dict[k] = v)
end
Base.keys(d::SyncDict) = @lock d.lock (d.ks === nothing && (d.ks = collect(keys(d.dict))); d.ks)
Base.values(d::SyncDict) = @lock d.lock (d.vs === nothing && (d.vs = collect(values(d.dict))); d.vs)
Base.pairs(d::SyncDict) = @lock d.lock (d.ps === nothing && (d.ps = collect(pairs(d.dict))); d.ps)
Base.copy(d::SyncDict) = @lock d.lock copy(d.dict)
Base.iterate(d::SyncDict) = (snap = pairs(d); isempty(snap) ? nothing : (snap[1], (snap, 2)))
Base.iterate(::SyncDict, (snap, i)) = i > length(snap) ? nothing : (snap[i], (snap, i + 1))

"Call `f(args...)` in the latest world without attaching method-table backedges to open extension hooks."
in_latest(f, args...; kw...) = Base.invokelatest(f, args...; kw...)

"""
World-age-cached dispatch check for open extension hooks (e.g. `tab_summary`, `window_view`, `page_side`).
Caches whether `(typeof(args)...)` resolves to the hook's known default method in the current world
(`Base.get_world_counter()`), avoiding `Base.invokelatest` dynamic dispatch and tuple boxing on hot
frames for plain `FS.File` / `FS.Directory` objects without attaching method-table backedges.
"""
mutable struct HookCache
  world::UInt
  fallback_tt::DataType
  default_method::Any
  a1::Any; a2::Any; a3::Any; av::Bool
  b1::Any; b2::Any; b3::Any; bv::Bool
  signatures::IdDict{DataType,Bool}
end
HookCache(fallback_tt::DataType) = HookCache(UInt(0), fallback_tt, nothing, nothing, nothing, nothing, false, nothing, nothing, nothing, false, IdDict{DataType,Bool}())

# A list of heterogeneous files supplies types at runtime. Accept the type
# values directly so checking a cached entry doesn't dispatch on each one.
@inline function hook_is_default(c::HookCache, @nospecialize(f), T1::Type)
  w = Base.get_world_counter()
  if c.world == w
    c.a1 === T1 && return c.av
    c.b1 === T1 && return c.bv
  end
  resolve_hook!(c, w, f, Tuple{T1}, T1, nothing, nothing)
end

@inline function hook_is_default(c::HookCache, @nospecialize(f), T1::Type, T2::Type)
  w = Base.get_world_counter()
  if c.world == w
    (c.a1 === T1 && c.a2 === T2) && return c.av
    (c.b1 === T1 && c.b2 === T2) && return c.bv
  end
  resolve_hook!(c, w, f, Tuple{T1,T2}, T1, T2, nothing)
end

@inline function hook_is_default(c::HookCache, @nospecialize(f), T1::Type, T2::Type, T3::Type)
  w = Base.get_world_counter()
  if c.world == w
    (c.a1 === T1 && c.a2 === T2 && c.a3 === T3) && return c.av
    (c.b1 === T1 && c.b2 === T2 && c.b3 === T3) && return c.bv
  end
  resolve_hook!(c, w, f, Tuple{T1,T2,T3}, T1, T2, T3)
end

@inline function hook_is_default(c::HookCache, @nospecialize(f), T1::Type, T2::Type, T3::Type, ::Type{Int}, ::Type{Int})
  w = Base.get_world_counter()
  if c.world == w
    (c.a1 === T1 && c.a2 === T2 && c.a3 === T3) && return c.av
    (c.b1 === T1 && c.b2 === T2 && c.b3 === T3) && return c.bv
  end
  resolve_hook!(c, w, f, Tuple{T1,T2,T3,Int,Int}, T1, T2, T3)
end

@noinline function resolve_hook!(c::HookCache, w::UInt, @nospecialize(f), @nospecialize(tt),
                                 @nospecialize(t1), @nospecialize(t2), @nospecialize(t3))
  if c.world != w
    c.world = w
    c.a1 = c.a2 = c.a3 = nothing
    c.b1 = c.b2 = c.b3 = nothing
    empty!(c.signatures)
  end
  # Each file extension has its own type. Keep the common one- and
  # two-type cases inline, but don't repeat method lookup for a mixed list.
  known = get(c.signatures, tt, nothing)
  known === nothing || return known
  dm = c.default_method
  if dm === nothing
    dm = c.default_method = try Base.invokelatest(which, f, c.fallback_tt) catch; nothing end
  end
  is_def = dm !== nothing && try Base.invokelatest(which, f, tt) === dm catch; false end
  c.b1, c.b2, c.b3, c.bv = c.a1, c.a2, c.a3, c.av
  c.a1, c.a2, c.a3, c.av = t1, t2, t3, is_def
  length(c.signatures) >= 256 && empty!(c.signatures)
  c.signatures[tt] = is_def
  is_def
end

"""
A thread-safe Dict whose writes from a background startup thread stage in
`pending` until `flush_staged!(d)` merges them on thread 1. Thread 1 never
sees a half-registered extension block mid-frame, while the worker thread
still sees its own staged entries.
"""
mutable struct StagedSyncDict{K,V} <: AbstractDict{K,V}
  dict::Dict{K,V}
  pending::Dict{K,V}
  lock::ReentrantLock
  ks::Union{Nothing,Vector{K}}
  vs::Union{Nothing,Vector{V}}
  ps::Union{Nothing,Vector{Pair{K,V}}}
end
StagedSyncDict{K,V}() where {K,V} = StagedSyncDict{K,V}(Dict{K,V}(), Dict{K,V}(), ReentrantLock(), nothing, nothing, nothing)
staging_now() = STARTUP_LOADING[] && Threads.threadid() != 1
sync_dirty!(d::StagedSyncDict) = (d.ks = nothing; d.vs = nothing; d.ps = nothing)
Base.length(d::StagedSyncDict) = @lock d.lock length(d.dict)
Base.isempty(d::StagedSyncDict) = @lock d.lock isempty(d.dict)
Base.haskey(d::StagedSyncDict, k) = @lock d.lock (staging_now() ? (haskey(d.pending, k) || haskey(d.dict, k)) : haskey(d.dict, k))
Base.getindex(d::StagedSyncDict, k) = @lock d.lock (staging_now() && haskey(d.pending, k) ? d.pending[k] : d.dict[k])
Base.setindex!(d::StagedSyncDict, @nospecialize(v), k) = (@lock d.lock (staging_now() ? (d.pending[k] = v) : (d.dict[k] = v; sync_dirty!(d))); d)
Base.delete!(d::StagedSyncDict, k) = (@lock d.lock (staging_now() ? delete!(d.pending, k) : (delete!(d.dict, k); delete!(d.pending, k); sync_dirty!(d))); d)
Base.empty!(d::StagedSyncDict) = (@lock d.lock (empty!(d.dict); empty!(d.pending); sync_dirty!(d)); d)
Base.get(d::StagedSyncDict, k, @nospecialize(default)) = @lock d.lock (staging_now() && haskey(d.pending, k) ? d.pending[k] : get(d.dict, k, default))
Base.get(f::Union{Function,Type}, d::StagedSyncDict, k) = @lock d.lock (staging_now() && haskey(d.pending, k) ? d.pending[k] : get(f, d.dict, k))
Base.get!(d::StagedSyncDict, k, @nospecialize(default)) = @lock d.lock begin
  if staging_now()
    haskey(d.pending, k) ? d.pending[k] : haskey(d.dict, k) ? d.dict[k] : (d.pending[k] = default)
  else
    haskey(d.dict, k) ? d.dict[k] : (sync_dirty!(d); d.dict[k] = default)
  end
end
Base.get!(f::Union{Function,Type}, d::StagedSyncDict, k) = @lock d.lock begin
  if staging_now()
    haskey(d.pending, k) ? d.pending[k] : haskey(d.dict, k) ? d.dict[k] : (d.pending[k] = f())
  else
    haskey(d.dict, k) ? d.dict[k] : (v = f(); sync_dirty!(d); d.dict[k] = v)
  end
end
Base.keys(d::StagedSyncDict) = @lock d.lock (d.ks === nothing && (d.ks = collect(keys(d.dict))); d.ks)
Base.values(d::StagedSyncDict) = @lock d.lock (d.vs === nothing && (d.vs = collect(values(d.dict))); d.vs)
Base.pairs(d::StagedSyncDict) = @lock d.lock (d.ps === nothing && (d.ps = collect(pairs(d.dict))); d.ps)
Base.copy(d::StagedSyncDict) = @lock d.lock copy(d.dict)
Base.iterate(d::StagedSyncDict) = (snap = pairs(d); isempty(snap) ? nothing : (snap[1], (snap, 2)))
Base.iterate(::StagedSyncDict, (snap, i)) = i > length(snap) ? nothing : (snap[i], (snap, i + 1))

"Merge entries staged from a background startup thread into `d` on thread 1. True if any were merged."
flush_staged!(d::StagedSyncDict) = @lock d.lock begin
  isempty(d.pending) && return false
  merge!(d.dict, d.pending)
  empty!(d.pending)
  sync_dirty!(d)
  true
end

"""
Proxy for UI.jl's `icon_cache`. On thread 1 it reads and writes UI.jl's dict
directly. When a background startup thread registers SVG icons, writes stage in
a locked `pending` dict so thread 1's `load_icon` never races with a rehash,
and `flush_icons!()` merges them into `ui` on thread 1 when startup finishes.
"""
struct IconCacheProxy <: AbstractDict{String,Any}
  ui::Dict
  pending::Dict{String,Any}
  lock::ReentrantLock
end
IconCacheProxy(ui::Dict) = IconCacheProxy(ui, Dict{String,Any}(), ReentrantLock())
const ICON_CACHE_PROXY = Ref{Union{Nothing,IconCacheProxy}}(nothing)
Base.haskey(p::IconCacheProxy, k) =
  Threads.threadid() == 1 ? haskey(p.ui, k) : (@lock p.lock haskey(p.pending, k))
Base.getindex(p::IconCacheProxy, k) =
  Threads.threadid() == 1 ? p.ui[k] : (@lock p.lock p.pending[k])
Base.setindex!(p::IconCacheProxy, @nospecialize(v), k) = begin
  if Threads.threadid() == 1
    p.ui[k] = v
  else
    @lock p.lock (p.pending[k] = v)
  end
  p
end
Base.delete!(p::IconCacheProxy, k) = (Threads.threadid() == 1 ? delete!(p.ui, k) : (@lock p.lock delete!(p.pending, k)); p)
Base.length(p::IconCacheProxy) = length(p.ui)
Base.keys(p::IconCacheProxy) = keys(p.ui)
Base.values(p::IconCacheProxy) = values(p.ui)
Base.iterate(p::IconCacheProxy, s...) = iterate(p.ui, s...)
flush_icons!() = begin
  p = ICON_CACHE_PROXY[]
  p === nothing && return nothing
  @lock p.lock begin
    for (k, v) in p.pending
      haskey(p.ui, k) || (p.ui[k] = v)
    end
    empty!(p.pending)
  end
  nothing
end
