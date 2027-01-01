# The page of an agent's tab, while the window shows another tab
#
# Each tab in agent mode has an agent of its own, and the agent works on the
# page of its tab. You can go to another tab while it works. The agent's code
# must still find its own page then: a change to a drawing goes into the page
# that has the drawing, and `look()` is a picture of that page.
#
# A window has one editor, which holds the page that shows. So a page that an
# agent works on while you look at another gets an editor of its own, with a
# window that isn't on the screen: the page is *behind* the window. The views
# of its blocks, the design or the picture that it shows, and the live page of
# an HTML file all move to that editor as they are. So a thing that the agent
# holds by a name is still the one that it changes, and `editor(v)` gives the
# editor of the agent's page, not of the page that you look at. When you go back
# to the tab, they move back, and you see what the agent did.
#
#     page_leaves!(e, path)       # the page that leaves goes behind when the agent of its tab works: `send_behind!`
#     tab_editor(p)               # the editor that has the page of the agent's pane `p`, for the agent's code
#     behind_tick!(e)             # in each frame: the pages behind draw what they're asked to
#     bring_back!(e, path)        # the page shows again, or its agent has done
#
# The page behind and the window share the text of each file: `buffers` is one
# Dict. Only the agent's own page is ever in an editor behind, and a tab has at
# most one. A page goes behind when its tab leaves while the agent works, or
# when the agent starts to work while its tab doesn't show. It comes back when the
# tab shows, or `BEHIND_STAYS` seconds after the agent has done.
#
# A page behind draws no frame unless its agent needs one: for `look()`, at the
# start of each piece of code, and when a function of the page waits for a
# frame. So a page that moves, like a video, stands still and costs nothing
# while nobody looks at it.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll Screen
@use "github.com/jkroso/UI.jl" px SemanticUI TextInput window_of focus frame redraw_in! detach! light
@use "github.com/jkroso/UI.jl/Interface/abstract" DESCRIBING THEME
@use "github.com/jkroso/UI.jl/Interface/draw" _soon
@use "../base" exports...
@use "../files/file_view" exports...
@use "../files/remote_page" web_buffer
@use "../code/run_code" PAGE_WINDOWS RUNNING_WINDOW
@use "../cad/design_view" leave_design!
@use "../page/page_extras" FreshLines
@use "../agent/repl" => Repls
@use "../agent/session" AgentSession ActiveDrawing on_page look_waits close_looks!
@use "../agent/window" current_agent_pane
@use "../agent/ask" asked_page
@use "./toasts" TOASTS
@use "./tabs" tab_at tabs_at all_tabs active_tab close_html_node!
@use "./free_memory" names_path

export part_page, behind_tick!, behind_waits, page_buffer, page_leaves!, send_behind!, off_screen, agent_works_on, PagesBehind, BEHIND_STAYS

const BEHIND_STAYS = 2.0   # seconds that a page stays behind after its agent has done, as an agent's next turn can come at once
const BEHIND_EVERY = 0.05  # seconds between two frames of a page behind that its agent's code waits for

"The editors of the pages that are behind a window, each by the path of its page, and how big each page with an agent was when it last left"
@def mutable struct PagesBehind
  kept::Dict{String,Editor} = Dict{String,Editor}()
  sizes::Dict{String,NTuple{2,px}} = Dict{String,NTuple{2,px}}()
end

# --- what moves with a page --------------------------------------------------------------

"""
The kinds of thing that a window keeps under a page's path for a part that
isn't the page: the sidebar, the file finder, git's panel and an agent's pane.
They stay with the window when the page goes behind it. So does the run of the
page, as the page has a run of its own there.
"""
const STAYS = Set([:chat, :read, :go, :pick, :trail, :media_row, :video_folder_row, :tick_change, :put_back, :file_tick,
                   :commit, :commit_line, :commit_way, :git_branch, :git_button, :git_grip, :git_panel,
                   :pull_envelope, :pull_more, :pull_way, :page_run])

"True when `k` is the key of the project that the page of the folder `path` shows: a video's or a picture's, whose file is in the folder"
project_of(k, path) = k isa Tuple{Symbol,AbstractString} && k[1] in (:video, :image, :media_rows) && dirname(k[2]) == path

"The keys of `nodes`, the parts that a window keeps, that are of the page at `path`"
page_keys(nodes, path) = Any[k for k in keys(nodes) if k isa Tuple && !isempty(k) && !(first(k) in STAYS) && (names_path(k, path) || project_of(k, path))]

"""
Give the part `x` of a page, which the editor `from` holds, to the editor
`to`. `all` are the parts that move with it. A part that's inside another of
them stays in it, and goes where that one goes.
"""
hand_over!(x, all, from::Editor, to::Editor) = begin
  x isa SemanticUI || return nothing
  # A part that keeps the editor of its page, and the small editor of a part of another page, follow it
  for f in fieldnames(typeof(x))
    f in (:parent, :prevsibling, :nextsibling, :firstchild, :memo) && continue
    v = isdefined(x, f) ? getfield(x, f) : nothing
    v === from && fieldtype(typeof(x), f) >: Editor && setfield!(x, f, to)
    v isa Editor && v !== from && rehost!(v, from, to)
    v isa AbstractDict && foreach(o -> o isa Editor && rehost!(o, from, to), values(v))
  end
  over = getfield(x, :parent)
  at = over
  while at isa SemanticUI && at !== from
    at in all && return nothing
    at = getfield(at, :parent)
  end
  at === from || return nothing
  getfield(x, :prevsibling) !== nothing || getfield(over, :firstchild) === x ? detach!(x) : setfield!(x, :parent, nothing)
  over isa Document ? own!(node!(Document, to, :document), x) : own!(to, x)
  nothing
end

"Note that the small editor `sub`, which the page of `from` showed, is in the page of `to`"
rehost!(sub::Editor, from, to) = (hosted(sub) === from && host!(sub, to); nothing)

"""
The path of the page that `x`, a part of a window, is on: the page whose path
is in the key that the window keeps `x` under, or the part nearest `x` that
holds it. A part of a page inside another page, as a transclusion shows one,
is on the outer page. Each part of a page behind the window is on that page.
It's "" for a part of no page, like the sidebar or an agent's pane. A part
that isn't joined to a window yet is looked for in the editor `e`.
"""
part_page(x, e=nothing) = begin
  ups = IdDict{Any,Int}()   # x and the parts that hold it, the nearest first
  at = x
  # Up to the editor of a window, or of a page behind one, through the small editor of a part of another page
  while at isa SemanticUI && !(at isa Editor && hosted(at) === nothing)
    ups[at] = length(ups)
    at = getfield(at, :parent)
  end
  at isa Editor && (e = at)
  e isa Editor || return ""
  state_of(e, Behind).of === nothing || return String(e.buf.path)
  nearest, page = typemax(Int), ""
  for (k, v) in e.nodes
    i = get(ups, v, nothing)
    (i === nothing || i >= nearest || !(k isa Tuple) || isempty(k) || first(k) in STAYS) && continue
    p = key_page(e, k)
    p === nothing || ((nearest, page) = (i, p))
  end
  page
end

"""
The path of a page in `k`, the key of a part that the window of `e` keeps, or
nothing: a path that has a tab, or that the window shows, before any other
file's path or web address. A key can have other words in it, like a block's
language.
"""
key_page(e, k) = begin
  paths = String[]
  each_word(x) = x isa AbstractString ? push!(paths, String(x)) : x isa Tuple ? foreach(each_word, x) : nothing
  each_word(k)
  i = findfirst(p -> p == e.buf.path || tab_at(e, p) !== nothing, paths)
  i === nothing && (i = findfirst(p -> isabspath(p) || isremote(p), paths))
  i === nothing ? nothing : paths[i]
end

"Give all that the editor `from` keeps of the page at `path` to the editor `to`. What `to` kept of it goes."
move_page!(from::Editor, to::Editor, path) = begin
  ks = page_keys(from.nodes, path)
  foreach(k -> haskey(from.nodes, k) || delete!(to.nodes, k), page_keys(to.nodes, path))
  foreach(k -> to.nodes[k] = from.nodes[k], ks)
  moving = Base.IdSet{Any}(from.nodes[k] for k in ks)
  foreach(x -> hand_over!(x, moving, from, to), moving)
  for key in (:block_registry, :fillable_registry)
    mine = get(from.nodes, key, nothing)
    mine === nothing && continue
    theirs = get!(() -> empty(mine), to.nodes, key)
    filter!(x -> x[end-1] != path, theirs)
    append!(theirs, filter(x -> x[end-1] == path, mine))
  end
  drew = state_of(from, ActiveDrawing)
  if drew.path == path
    kept = state_of(to, ActiveDrawing)
    kept.path, kept.last = drew.path, drew.last
  end
  to
end

"""
Let the window of `e` see each part that the page at `path` has made since it
went behind in `h`, so that a design that the agent changed counts as not
saved, and its tab has the dot that says so.
"""
share_page!(e, h, path) = begin
  for k in page_keys(h.nodes, path)
    get(e.nodes, k, nothing) === h.nodes[k] || (e.nodes[k] = h.nodes[k])
  end
  # What the page has to say, like an error, shows in the window that you look at, in the page's tab. Nobody saw
  # it behind the window, so a toast that goes by itself waits for that tab to show.
  for (i, it) in enumerate(TOASTS)
    it.in_window === h && (TOASTS[i] = merge(it, (in_window=e, until=isfinite(it.lasts) ? Inf : it.until)))
  end
  nothing
end

# --- a page goes behind, and comes back -----------------------------------------------------

"""
The text of the file or the folder at `path` for the window of `e`: the one
that it has, or a new one that's read from the disk.
"""
page_buffer(e, path) = get!(e.buffers, path) do
  isfile(path) ? (in_browser(path) ? web_buffer(path) : load(path)) : isdir(path) ? Buffer(path=path, view=:file) : Buffer(path=path)
end

"A window for `e` that isn't on the screen. With no screen, as on a computer that only runs tests, it has the size of a usual one."
off_screen(e; kw...) =
  if !haskey(kw, :screen) && isempty(screens())
    Window(e; screen=virtual_screen(), kw...)
  else
    Window(e; kw...)
  end

"The settings of the window of `e` for `h`, the editor of a page behind it, which has no sidebar and no panel, and never writes the settings"
like_window!(h, e) = begin
  same_settings!(h, e)
  h.remember, h.panel, h.right, h.autosave = false, false, false, false
  h
end

"""
Put the page at `path` behind the window of `e`, in an editor of its own with
a window that isn't on the screen, and give that editor. A page that's behind
already stays as it is. The page is as big as it was when it left the window,
so a picture of it has the same line breaks as you saw.
"""
send_behind!(e, path) = begin
  kept = state_of(e, PagesBehind).kept
  haskey(kept, path) && return kept[path]
  w = window_of(e)
  h = like_window!(Editor(buffers=e.buffers), e)
  window_parts(h).input = own!(h, TextInput())
  h.buf = page_buffer(e, path)
  h.folder = isdir(path) ? path : dirname(path)
  h.folder == e.folder ? ((h.entries, h.files, h.listed) = (e.entries, e.files, e.listed)) : isremote(path) || list_files!(h)
  h.size = get(() -> room_behind(e), state_of(e, PagesBehind).sizes, path)
  h.scroll.offset = h.buf.offset
  state_of(h, Behind).of = e
  state_of(h, Behind).version = h.buf.version
  # What has the keyboard can be a part of the page that goes: the window has it again
  off_screen(h; size=h.size, (w === nothing ? () : (screen=w.screen,))...)
  w !== nothing && w.focus isa SemanticUI && w.focus !== e && any(k -> inside_of(w.focus, e.nodes[k]), page_keys(e.nodes, path)) && focus(e)
  move_page!(e, h, path)
  kept[path] = h
end

"How big the page that the window of `e` shows is, with its top bar"
room_behind(e) = (max(page_room(e)[1], 320px), max(window_size(e)[2], 240px))

"""
The page at `path` leaves the window of `e`, which still shows it. It goes
behind the window while an agent works on it. Else the window lets go of it.
"""
page_leaves!(e, path) = begin
  all(t -> t.agent === nothing, tabs_at(e, path)) || (state_of(e, PagesBehind).sizes[path] = room_behind(e))
  agent_works_on(e, path) ? send_behind!(e, path) : end_left!(e, path)
end

"True when the node `x` is `part`, or is inside it"
inside_of(x, part) = begin
  while x isa SemanticUI
    x === part && return true
    x = getfield(x, :parent)
  end
  false
end

"""
Give the page at `path` back to the window of `e`, with all that its agent
did to it, and end the window that it had behind. It gives true when the page
was behind, and false when it wasn't.
"""
bring_back!(e, path) = begin
  kept = state_of(e, PagesBehind).kept
  haskey(kept, path) || return false
  h = pop!(kept, path)
  hw = window_of(h)
  write_blocks!(h)   # the page keeps what its blocks hold, as when you leave it
  focus(h)
  share_page!(e, h, path)
  move_page!(h, e, path)
  foreach(k -> delete!(h.nodes, k), page_keys(h.nodes, path))
  for key in (:block_registry, :fillable_registry)
    reg = get(h.nodes, key, nothing)
    reg === nothing || filter!(x -> x[end-1] != path, reg)
  end
  # The code of the page acts on the window again
  for (key, o) in collect(PAGE_WINDOWS)
    o === h && (PAGE_WINDOWS[key] = e)
  end
  RUNNING_WINDOW[] === h && (RUNNING_WINDOW[] = e)
  # Lines that changed behind still have the bar beside them that says so, from now
  fresh = get(h.states, FreshLines, nothing)
  if fresh !== nothing && fresh.path == path && !isempty(fresh.runs)
    s = state_of(e, FreshLines)
    s.at, s.path, s.runs = time(), path, fresh.runs
  end
  b = get(e.buffers, path, nothing)
  # The page is where you left it. When lines came or went over that place, it's where the page behind kept it.
  b === nothing || b.version == state_of(h, Behind).version || state_of(h, Behind).drawn == 0 || (b.offset = h.scroll.offset)
  foreach(d -> filter!(kv -> !names_path(kv.first, path), d), every_width(e.flows))   # the text is laid out again, as it can have changed
  close_looks!(h, :moved)   # a picture that waits is taken of the window that has the page now
  # All that the page behind made for itself closes as a window's parts do. The text of the files is the window's.
  h.buffers = Dict{String,Buffer}()
  hw === nothing || onclose(hw)
  true
end

"Give each page that's behind the window of `e` back to it, or each that's the file or the folder at `inside` or in it"
bring_all_back!(e; inside=nothing) =
  foreach(p -> inside === nothing || inside_path(p, inside) ? bring_back!(e, p) : nothing, collect(keys(state_of(e, PagesBehind).kept)))

"""
Let go of what the window of `e` holds for the page at `path`, which has left
and no agent works on: the live page of an HTML file ends, with its scripts, and a
design, a PDF, a video or a picture with no changes gives up its program and
its memory.
"""
end_left!(e, path) = begin
  close_html_node!(pop!(e.nodes, (:html, path), nothing))
  leave_design!(e, path)
  leave_pdf!(e, path)
  leave_video!(e, path)
  leave_image!(e, path)
  nothing
end

# --- which page an agent works on ------------------------------------------------------------

"True while a piece of the Julia code of the agent of the session `s` runs in Ladder"
code_runs(s) = s isa AgentSession && s.repl !== nothing && islocked(s.repl.lock)

"True while the agent of the session `s` has a turn"
works(s) = s isa AgentSession && (s.busy || s.beside > 0 || code_runs(s))

"The sessions whose agents work on the page at `path` of the window of `e`: the ones of its tabs, and the one that Ask Agent gave a request about it"
sessions_on(e, path) = begin
  asked = asked_page(e)
  Any[(t.agent.session for t in tabs_at(e, path) if t.agent !== nothing && !on_page(t.agent))...,
      (asked !== nothing && asked[1] == path ? (asked[2],) : ())...]
end

"True while an agent works on the page at `path` of the window of `e`"
agent_works_on(e, path) = any(works, sessions_on(e, path))

"""
The editor that has the page at `path` of the window of `e`: the window's own
while it shows the page, and else the one of the page behind the window, which
is made when it's first asked for. It's nothing for a page that the window
can't have now, like one from a web server that hasn't come.
"""
page_editor(e, path) = begin
  haskey(e.nodes, :closed) && return nothing
  path == e.buf.path && return e
  (isempty(path) || isremote(path) && !haskey(e.buffers, path)) && return nothing
  send_behind!(e, path)
end

"""
The editor that has the page that the agent of the pane `p` works on: the
page of the tab that the pane is of, whatever tab the window shows. A pane of
no tab, as when you closed every tab, has the window while no tab shows. A
session's file is its own page, so its pane has the window while the window
shows it. It's nothing when the pane has no page. Call it on the main thread.
"""
tab_editor(p) = begin
  e = editor(p)
  haskey(e.nodes, :closed) && return nothing
  on_page(p) && return e.buf.path == p.file ? e : nothing
  ts = all_tabs(e)
  i = findfirst(t -> t.agent === p, ts)
  i === nothing && return current_agent_pane(e) === p ? e : nothing
  ts[i] === active_tab(e) ? e : page_editor(e, tab_path(ts[i]))
end

# --- the frames of a page behind ---------------------------------------------------------------

"""
In each frame of the window of `e`, before the window draws: the page of each
tab that doesn't show goes behind the window while its agent works. It draws
when the agent waits for a picture of it or for a frame. A page whose agent
has done comes back, and lets go of what it held.
"""
behind_tick!(e) = begin
  kept = state_of(e, PagesBehind).kept
  # An agent can start a turn by itself while its tab doesn't show, and a file can get a new name while its agent works
  for t in all_tabs(e)
    path = tab_path(t)
    path == e.buf.path || haskey(kept, path) || t.agent === nothing || on_page(t.agent) || !works(t.agent.session) || page_editor(e, path)
  end
  for path in collect(keys(kept))
    h = kept[path]
    was = state_of(h, Behind)
    now = time()
    if agent_works_on(e, path) || look_waits(h)
      was.needed = now
    elseif now - was.needed > BEHIND_STAYS
      bring_back!(e, path)
      path == e.buf.path || end_left!(e, path)
      continue
    else
      redraw_in!(e, BEHIND_STAYS / 4)
    end
    # The page can come again from its server, with a new text
    b = get(e.buffers, path, nothing)
    b === nothing || b === h.buf || (h.buf = b)
    share_page!(e, h, path)
    hw = window_of(h)
    asks = haskey(_soon, objectid(hw)) || (hw.wake > 0 && now - was.drawn >= hw.wake)
    if look_waits(h) || (asks && now - was.drawn >= BEHIND_EVERY && any(code_runs, sessions_on(e, path)))
      draw_behind!(e, h, hw)
    end
    look_waits(h) && redraw_in!(e, 0)
    asks && redraw_in!(e, BEHIND_EVERY)
  end
  nothing
end

"""
True while a page behind the window of `e` needs `behind_tick!`: its agent's
code runs or waits for a frame of it, or its agent has done, so it goes back
to the window soon. The window makes its frames anew then, and shows no kept
one, as a kept frame never comes to `behind_tick!`.
"""
behind_waits(e) = any(state_of(e, PagesBehind).kept) do (path, h)
  look_waits(h) || any(code_runs, sessions_on(e, path)) || !agent_works_on(e, path)
end

"Draw a frame of `h`, a page behind the window of `e`, in its own window `hw`. It's drawn inside a frame of `e`, and takes nothing from it."
draw_behind!(e, h, hw) = begin
  like_window!(h, e)
  Base.ScopedValues.with(() -> Base.invokelatest(frame, hw), DESCRIBING => nothing, THEME => light)
  state_of(h, Behind).drawn = time()
  share_page!(e, h, h.buf.path)
end
