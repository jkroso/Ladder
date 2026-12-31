# The files that are open, as tabs at the top of the sidebar

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" inputs padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font skia_cap_height SemanticUI describe describe! reuse! add_child! detach! window_of focus with_theme handled ishovered cursor redraw_in! Icon click_starts! click_ends! popup! close_popup! popups rect scene draw draw_enter draw_exit refresh_enter refresh_exit register_image forget_image! has_image image_aspect with_clip paint_key paint_key_pure paint_bounds paint_dirty
@use Colors: RGB, RGBA
@use Skia
@use "../agent/session" PAINTING_PICTURE close! agent_state
@use "github.com/jkroso/MiniFB.jl/skia" sk_color
@use "github.com/jkroso/UI.jl/Interface/Semantic/ListTree" => Tree
@use "github.com/jkroso/UI.jl/Interface/abstract" UI
@use "../files/remote" => Remote
@use "../term/view" => Terms
@use "github.com/jkroso/URI.jl" URI
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "github.com/jkroso/URI.jl/FS" => FS FSObject
@use "../base" exports...
@use "../blocks/calc_async" CalcSlot
@use "../files/file_view" exports...
@use "../code/run_code" exports...
@use "../agent/window" exports...
@use "../agent/page" exports...
@use "../folders/news_page" exports...
@use "./showed_before" exports...
@use "./top_bar" exports...
@use "../page/editing" exports...
@use "../folders/git_marks" git_top GitBranch GitMark
@use "../folders/file_changes" exports...
@use "./free_memory" exports...

export tabs_at, TABS_MOST, TabClose, TabLabel, add_tab!, choose_tab!, close_tab!, close_tab_agent!,
       drop_gone_tabs!, fill_tabs!, focus_panel!, new_tab, new_tab!, tab_left!, own_scroll!, own_side_menu,
       show_tab!, show_tab_page!, side_menu, side_tick!, sidebar_view, tab_after_close!, tab_dots,
       tab_folder, tab_keys, tab_keys_shown, tab_list, tab_marks, tab_menu!, tab_name, tab_rows,
       tab_tree, tabbable, NewTab, no_new_tab!, TabsState, OwnSideMenu, files_listed, menu_w,
       news_tab, side_button, side_least, TabItem, TAB_H, TAB_OVER, TAB_UNDER, TAB_LIST_X, tab_line, tab_place, TabFiles, toggle_tab_files!, tab_holds_files,
       TabsDrop, drop_tabs!, drop_tree, tabs_dropped, keep_preview!, forget_preview!, close_previews!, evict_closed!, close_html_node!, page_drawn!, preview_key, TabPreview, PreviewItem, joined_rect, files_open, cutout, tab_side, paint_points!

const TAB_SUMMARY_HOOK = HookCache(Tuple{Any,Any})
const FOLDER_VIEW_HOOK = HookCache(Tuple{Any,Any})
const SIDE_MENU_2 = HookCache(Tuple{Any,Any})
const SIDE_MENU_3 = HookCache(Tuple{Any,Any,Any})

@inline fast_tab_summary(e, @nospecialize(o)) =
  hook_is_default(TAB_SUMMARY_HOOK, tab_summary, typeof(e), typeof(o)) ? nothing : Base.invokelatest(tab_summary, e, o)

@inline fast_folder_view(e, @nospecialize(d)) =
  hook_is_default(FOLDER_VIEW_HOOK, folder_view, typeof(e), typeof(d)) ? (list=nothing, bar=nothing) : Base.invokelatest(folder_view, e, d)

# --- the files that are open, as tabs -------------------------------------------------------
#
# Each file that shows in the window stays open as a tab at the top of the
# sidebar, over the folder, until ⌘W closes it. The tabs are in the order that
# their files opened, so a new one goes at the bottom. A click on a tab shows
# its file again, from where it was scrolled to, and the tab of the file that
# shows is shaded. Each tab is two lines tall. Under the name of a file in a
# git repository that has changes since the last commit, it says how many lines
# are new and how many went, and the names of the parts that changed, like a
# page's headings or a file of code's functions: see file_changes.jl. Under any
# other file's name, it says the folder that the file is in, and under a page
# from a web server, its site. While the mouse is over a tab, an × at its right end closes
# it, and so does a click with the middle button. A tab whose file has changes
# that aren't saved has a dot where the × shows. A tab shows what the tree
# shows of its file too: git's letter, like M for a file with changes, and a
# dot when an agent waits for the page. A terminal's tab has a ring that
# turns while its shell runs a command. A tab with an agent has a ring that
# turns while the agent works, a question mark while it waits for you to answer
# it, and a tick when it has done. A right-click shows the file's menu. Every file, folder or web page that shows in the page has a tab.
# The pages of the settings share one tab: see "settings". When two tabs have the same name, each shows the name
# of its folder after it. When the tabs need more room than `TABS_MOST` of the
# window, they scroll, and the tab of the file that shows stays in sight.
#
# Each tab names the folder of its file under the file's name. The tab of the
# file that shows holds the folder's files: a click on the folder's name there
# opens them inside the tab, under the tab's row: the folder's path, then its
# files. Another click closes them, and they're closed when a window
# opens. They stay open or closed as other tabs show. A click on a file or a
# folder in the list, or on a folder in the path, shows it in the same tab, in
# the place of the file that showed, and so do the arrows that go back and
# forward: see `in_tab!`. While no tab is the page that shows, as when no
# file is open, the folder's files are under the tabs,
# with no path over them.
#
# ⌘W closes the tab of the file that shows: see "closing a file". ⌘T always
# opens a new tab, at the bottom of the tabs: see `new_tab!`. The tab shows the
# folder of the page, or, for a page with no folder of yours, no file, as a tab
# called New Tab. ⌘W on it closes it, and the tab that showed last shows again. ⌘1 shows
# the first tab, ⌘2 the second, and so on to ⌘9, and ⌥Tab drops a list of all
# the tabs down from the top left: see "the tabs in a list that drops down". While ⌘ is held by itself,
# each of the first nine tabs shows its keys at its right end, like ⌘1. They
# show as soon as ⌘ goes down, with no wait. A file that
# gets a new name keeps its tab, and the tab of a file that goes to the Trash
# closes. Ladder keeps the front window's tabs when it quits, and opens with
# them the next time: see "where Ladder opens".
#
# A file has one tab, but a folder can have more than one: ⌘T on a folder's page
# opens another tab on that folder, and each has an agent of its own. So a tab
# is known by its `Tab`, not by its path: `TabsState.on` is the one that shows.
# The tabs of one folder show the same page, so they scroll as one.

"What a window keeps of its tabs between frames"
@def mutable struct TabsState
  open::Vector{Tab} = Tab[]                         # the tabs that are open, in the order that they opened
  on::Union{Nothing,Tab} = nothing                  # the tab of the page that shows, which tells the tabs of one folder apart: see `tab_at`
  to::Union{Nothing,Tab} = nothing                  # while `show_tab_page!` runs, the tab that the page shows in: see `add_tab!`
  seen::Vector{Tab} = Tab[]                         # the tabs that showed and then left, the one that left last at the end: see `tab_before`
  twins::Set{String} = Set{String}()                # the names that two tabs have: see `tab_folder`
  keys_shown::Bool = false                          # the first nine tabs show their keys, like ⌘1
  checked::Float64 = 0.0                            # when the tabs whose files have gone were last closed
  shown::String = ""                                # the file whose tab was last scrolled into sight
  files::Bool = false                               # the tab of the file that shows holds the folder's files, open: see `TabFiles`
  files_from::Float64 = 0.0                         # how far open the files were when they last began to open or close: see `files_open`
  files_at::Float64 = 0.0                           # when that was
  # The cutout, the shape where the tab of the page joins the page, as it slides from tab to tab: see "the cutout slides"
  cut_on::Union{Nothing,Tab} = nothing              # the tab that the cutout is on, or slides to
  cut_row::Int = 0                                  # where that tab is in the list, or 0 when the page has no tab
  cut_from::Union{Nothing,Tuple{Float64,Float64}} = nothing   # the cutout's top, from the top of the list, and its height, where it began to slide, or nothing while it doesn't slide
  cut_at::Float64 = 0.0                             # when it began to slide
  cut_gone::Float64 = 1.0                           # how far it has slid in this frame, from 0 to 1
  replaced::Vector{String} = String[]               # recent non-folder pages replaced in-tab, oldest first: see `remember_replaced!`
  cut_was::Union{Nothing,Tuple{Float64,Float64}} = nothing    # its top and its height, as `cut_from`, where it was drawn last, or nothing when it wasn't
  left_files::Union{Nothing,Tab} = nothing          # the tab that the folder's files slide shut under, as they slide open under the tab that shows
  left_tall::Float64 = 0.0                          # how tall they were there
  twins_paths::Vector{String} = String[]            # tab paths for which `twins` was last computed
  visible_range::UnitRange{Int} = 1:0               # tab rows currently within the tab list scroll viewport (empty = draw all)
end

"What a window keeps of a side menu that a kind of folder made, between frames: see `side_tick!`"
@def mutable struct OwnSideMenu
  own::Bool = false     # the window has such a side menu, in the place of Ladder's sidebar
  least::px = 0px       # how wide it stays while the sidebar is closed
end

"The tabs that are open in the window of `e`, at the top of the sidebar, in the order that they opened"
tabs(e) = state_of(e, TabsState).open

"Every open tab of the page at `path`: a folder can have more than one"
tabs_at(e, path) = (target = tab_target(path); target === nothing ? Tab[] : Tab[t for t in tabs(e) if t.path == target])

"""
The open tab of the page at `path`, or nothing. When a folder has more than
one, it's the tab that shows, or else the one of them that showed last.
"""
tab_at(e, path) = begin
  s = state_of(e, TabsState)
  # The visible page is queried for each tab's paint and layout. Its tab already
  # has the string form of its address. Keep typed comparison for other spellings.
  on = s.on
  if path isa AbstractString && !isempty(path) && on !== nothing && tab_path(on) == path
    is_open(e, on) && return on
  end
  target = tab_target(path)
  target === nothing && return nothing
  on !== nothing && on.path == target && is_open(e, on) && return on
  i = findlast(t -> t.path == target && is_open(e, t), s.seen)
  i === nothing || return s.seen[i]
  i = findfirst(t -> t.path == target, s.open)
  i === nothing ? nothing : s.open[i]
end

"True when `t` is one of the open tabs of the window of `e`"
is_open(e, t) = any(o -> o === t, tabs(e))

"Note that `t` is the tab of the page that the window of `e` shows"
on_tab!(e, t::Tab) = begin
  s = state_of(e, TabsState)
  s.on === t && return e
  s.on, s.shown = t, ""             # it comes into sight in the list
  state_of(e, ShownTab).buf = nothing   # two tabs of a folder have the same page, so `shown_tab` can't see the change
  e
end

"True when the window of `e` has an open tab for `path`"
has_tab(e, path) = tab_at(e, path) !== nothing

"The string paths of the open tabs of the window of `e`, in order"
tab_paths(e) = String[tab_path(t) for t in tabs(e)]

"The open tab that currently shows in the window of `e`, including a ⌘T New Tab, or nothing"
active_tab(e) = (e = top_editor(e); new_tab(e) ? state_of(e, NewTab).tab : tab_at(e, e.buf.path))

"Every `Tab` of the window of `e`, including a ⌘T New Tab when open"
all_tabs(e) = (nt = state_of(e, NewTab).tab; nt === nothing ? tabs(e) : Tab[tabs(e)...; nt])

"End the agent mode session of tab `t`, if it has one"
close_tab_agent!(t::Tab) = begin
  p = t.agent
  p isa AgentPane && p.session !== nothing && close!(p.session)
  t.agent = nothing
  nothing
end

"Close every tab's agent mode session and remove all tabs of the window of `e`"
clear_tabs!(e) = begin
  for t in tabs(e)
    close_tab_agent!(t)
  end
  empty!(tabs(e))
  e
end

"Close and remove every tab of the window of `e` whose local path is inside `path`"
close_tabs_inside!(e, path) = begin
  ts = tabs(e)
  for t in ts
    inside_path(tab_path(t), path) && close_tab_agent!(t)
  end
  filter!(t -> !inside_path(tab_path(t), path), ts)
  ts
end

"""
True when the page at `path` gets a tab: any file, folder, new page, or page
from a web server.
"""
tabbable(path) = !isempty(path)

"True when the folder at `path` is a folder of news, whose front page you read as a page: see `news_companion!`"
news_tab(path) = isdir(path) && (try FS.get(FSPath(path)) isa NewsDirectory catch; false end)

"Show the page of the tab of `path`: its file, or the folder's own page"
show_tab_page!(e, path) = isdir(path) ? open_folder!(e, path, own=false) : open!(e, path)

"""
Show the page of the tab `t` in that tab. A tab that isn't open yet opens, at
the bottom of the tabs, though its folder has another. Between two tabs of one
folder the page stays as it is, and only the tab and its agent change.
"""
show_tab_page!(e, t::Tab) = begin
  s = state_of(e, TabsState)
  path = tab_path(t)
  if path == e.buf.path
    s.on === t && is_open(e, t) && return e
    tab_left!(e)
    is_open(e, t) || push!(s.open, t)
    on_tab!(e, t)
    isdir(path) && e.folder != path && go_folder!(e, path)
    e.popup = :none
    redraw_in!(e, 0)
  else
    s.to = t
    try
      show_tab_page!(e, path)
    finally
      s.to = nothing
    end
  end
  e
end

"""
Give the page that the window of `e` shows a tab at the bottom of the tabs,
unless it has one. While `show_tab_page!` runs, the page shows in the tab that
it was given. While `in_tab!` runs, the page takes the place of the page
that showed, in that page's tab. A folder does so though another tab shows it
too, so a tab goes from folder to folder and back without a change of tab. A
page of the settings takes the place of the one that has the settings' tab, so
they share one tab.
"""
add_tab!(e) = begin
  path = e.buf.path
  tabbable(path) || return e
  ts, to = tabs(e), state_of(e, TabsState).to
  if to !== nothing && tab_path(to) == path
    is_open(e, to) || push!(ts, to)
    return on_tab!(e, to)
  end
  s = state_of(e, InTab)
  t = isempty(s.into) || path == s.into ? nothing : tab_at(e, s.into)
  # A step back or forward only undoes or does again a change of page in the tab
  t !== nothing && s.step && get(s.came, s.into, "") != path && get(s.came, path, "") != s.into && (t = nothing)
  if has_tab(e, path) && (t === nothing || !isdir(path))
    into_agent_tab!(e, path)
    return on_tab!(e, tab_at(e, path))
  end
  if issettings(path)
    i = findfirst(t -> issettings(tab_path(t)), ts)
    if i !== nothing
      old = tab_path(ts[i])
      ts[i].path = tab_target(path)
      old != path && remember_replaced!(e, old)
      return on_tab!(e, ts[i])
    end
  end
  if t !== nothing
    old = tab_path(t)
    t.path = tab_target(path)
    s.step || (s.came[path] = s.into)
    s.into = path   # a page that it opens in turn, as a blog's folder opens its Readme, takes the same tab
    on_tab!(e, t)
    old != path && remember_replaced!(e, old)
    return e
  end
  nt = state_of(e, NewTab)
  if nt.open && nt.tab !== nothing
    t = nt.tab
    t.path = tab_target(path)
    nt.tab = nothing
    nt.open = false
  else
    t = Tab(path)
  end
  push!(ts, t)
  on_tab!(e, t)
end

"""
While `in_tab!` runs from a tab in agent mode, the page at `path` takes that
tab, though it has a tab of its own, so the agent stays beside it. Its own tab
closes. A tab with an agent of its own stays, and the page shows in it, as a
page with a tab does at other times. A step back or forward changes no tab.
"""
into_agent_tab!(e, path) = begin
  s = state_of(e, InTab)
  (isempty(s.into) || s.step || path == s.into) && return e
  from, own = tab_at(e, s.into), tab_at(e, path)
  (from === nothing || own === nothing || !from.agent_mode || has_agent(own)) && return e
  old = tab_path(from)
  filter!(t -> t !== own, tabs(e))
  from.path = tab_target(path)
  s.came[path] = s.into
  s.into = path   # a page that it opens in turn takes the same tab
  old != path && remember_replaced!(e, old)
  e
end

"True when the tab `t` has an agent of its own: it's in agent mode, or its agent's session goes on"
has_agent(t::Tab) = t.agent_mode || (t.agent isa AgentPane && t.agent.session !== nothing)

"Forget the cached tab preview image of `path` for `e`, dropping it from UI.jl if no other window keeps it"
forget_preview!(e, path) = begin
  (isempty(path) || has_tab(e, path)) && return nothing   # another tab of the folder has the same picture
  kept = state_of(e, TabPreviews).kept
  delete!(kept, path)
  any(ed -> ed !== e && path in state_of(ed, TabPreviews).kept, editors) || forget_image!(preview_key(path))
  nothing
end

"Forget every tab preview image kept by `e` when its window closes"
close_previews!(e) = begin
  kept = state_of(e, TabPreviews).kept
  for p in collect(kept)
    delete!(kept, p)
    any(ed -> ed !== e && p in state_of(ed, TabPreviews).kept, editors) || forget_image!(preview_key(p))
  end
  nothing
end

"Close any live web browser context held by an HTMLPage node before discarding it"
close_html_node!(p) = begin
  (p === nothing || !hasproperty(p, :browser)) && return nothing
  b = p.browser
  b === nothing && return nothing
  if hasproperty(b, :view) && b.view.live !== nothing
    try close(b.view.live) catch end
    b.view.live = nothing
  end
  nothing
end

const KEPT_REPLACED = 4

"Keep up to `KEPT_REPLACED` recently replaced non-folder pages so ⌘⌥← stays instant, evicting older ones"
remember_replaced!(e, path) = begin
  (isempty(path) || path == e.buf.path || has_tab(e, path) || isdir(path)) && return nothing
  kept = state_of(e, TabsState).replaced
  filter!(!=(path), kept)
  push!(kept, path)
  while length(kept) > KEPT_REPLACED
    evict_closed!(e, popfirst!(kept))
  end
  nothing
end

"""
Let go of all that the window of `e` keeps for the page at `path`, whose tab
has closed: its text unless it has changes, its lines as they were laid out,
its blocks and its viewers. Its memory goes back to the Mac soon after: see
free_memory.jl.
"""
evict_closed!(e, path) = begin
  (isempty(path) || path == e.buf.path || has_tab(e, path)) && return nothing
  filter!(!=(path), state_of(e, TabsState).replaced)
  bring_back!(e, path)
  end_left!(e, path)
  b = get(e.buffers, path, nothing)
  if b !== nothing
    dirty(b) ? (reset_page_cache!(b.cache, UInt(0), -1); empty!(b.parked)) : delete!(e.buffers, path)
    forget_buffer!(e, b)
    forget_page_pictures!(b)
  end
  objs = get(e.nodes, :tab_objects, nothing)
  objs isa Dict && delete!(objs, path)
  forget_changes!(e, path)
  for key in (:visible_blocks, :outline_rows, :selection_boxes)
    region = get(e.nodes, key, nothing)
    region !== nothing && region.path == path && delete!(e.nodes, key)
  end
  close_html_node!(pop!(e.nodes, (:html, path), nothing))
  views = Any[v for (_, at, v) in block_registry(e) if at == path]
  evict_blocks!(e, path)
  isempty(views) || forget_views!(e.flows, views)
  for k in ((:fileview, path), (:file_zoom, path), (:model_page, path), (:outcomes, path),
            (:page_values, path), (:run_gave, path), (:page_run, path), (:folder_page, path), (:folder_table, path),
            (:video_page, path), (:sound, path), (:transcribe, path), (:read, path), (:outline, path),
            (:carried_sums, path), (:repo, path), (:git_panel, path), (:commit, path),
            (:notes, path), (:linked_from, path), (:d2_file, path), (:typst_file, path),
            (:typeset_fill, path), (:table_side, path), (:diagram_tab, path), (:media_rows, path), (:kpi_numbers, path))
    delete!(e.nodes, k)
  end
  dead_slots = Base.IdSet{Any}()
  for k in collect(keys(e.nodes))
    if k isa Tuple && length(k) >= 2 && k[2] == path &&
       (k[1] in (:folder_read, :live, :live_loading, :live_async, :live_gen, :pic_loading, :transclude_async,
                 :check_calc, :sheet_cases, :sheet_calc, :sheet_rows,
                 :part, :inline, :amount, :html_lines, :julia, :sheet_run, :table_tab, :db_diagram, :file_table) ||
        (k[1] === :video && length(k) > 2))
      v = pop!(e.nodes, k, nothing)
      v isa CalcSlot && push!(dead_slots, v)
    elseif k isa Tuple && length(k) == 2 && k[1] === :replaced && k[2] isa Tuple && length(k[2]) >= 2 && k[2][2] == path
      delete!(e.nodes, k)
    end
  end
  if !isempty(dead_slots)
    slots = get(e.nodes, :calc_slots, nothing)
    slots isa Vector && filter!(s -> !(s in dead_slots), slots)
  end
  forget_layouts!(e.flows, path)
  forget_drawings!(e)   # last: the parts that went are in none of the tables that it looks through
  free_soon!(e)
  nothing
end

"Close the tabs of files that have gone from the Mac and that the window has no page of, as when another app deleted one"
drop_gone_tabs!(e) = begin
  ts = tabs(e)
  gone = Tab[t for t in ts if (p = tab_path(t); !(p == e.buf.path || t.path isa URI || showable(e, p) || isdir(p)))]
  isempty(gone) && return ts
  filter!(t -> !(t in gone), ts)
  for t in gone
    p = tab_path(t)
    close_tab_agent!(t)
    forget_preview!(e, p)
    evict_closed!(e, p)
  end
  ts
end

"""
The tab of the page that the window of `e` shows is leaving it, so it goes to
the end of the tabs that showed: see `tab_before`. A page that takes the place
of another in the same tab leaves that tab there too.
"""
tab_left!(e) = begin
  e = top_editor(e)
  s = state_of(e, TabsState)
  # The page of a tab that has just closed is no other tab's, though its folder can have another
  s.on === nothing || new_tab(e) || is_open(e, s.on) || return e
  t = active_tab(e)
  t === nothing && return e
  seen = s.seen
  filter!(s -> s !== t, seen)
  push!(seen, t)
  e
end

"""
The open tab that showed last, other than the tab `not`, or nothing when no
other open tab has shown since the window opened. ⌘W shows it: see
`tab_after_close!`.
"""
tab_before(e, not=nothing) = begin
  ts = tabs(e)
  seen = state_of(e, TabsState).seen
  filter!(t -> any(o -> o === t, ts), seen)   # a tab that closed leaves the list
  i = findlast(t -> t !== not, seen)
  i === nothing ? nothing : seen[i]
end

"""
Take the tab of the page that shows out of the tabs, and give the tab that
shows in its place: the tab that you were on before it. That's the tab that
showed last, whatever its place in the list: see `tab_before`. When no other tab
has shown since the window opened, as with the tabs that Ladder opens with,
it's the one that was under it, or the one above when it was the last. It's
nothing when no other tab is open.
"""
tab_after_close!(e) = begin
  drop_gone_tabs!(e)
  ts = tabs(e)
  closed = active_tab(e)
  i = closed === nothing ? nothing : findfirst(t -> t === closed, ts)
  if closed !== nothing
    deleteat!(ts, i)
    close_tab_agent!(closed)
    forget_preview!(e, tab_path(closed))
  end
  isempty(ts) && return nothing
  before = tab_before(e, closed)
  before === nothing || return before
  ts[i === nothing ? end : min(i, end)]
end

"""
Close the tab `t`, or the tab at a path. When it's the one that shows, it
closes as ⌘W closes it, and the tab that you were on before it shows.
"""
close_tab!(e, t::Tab) = begin
  t === active_tab(e) && return (close_file!(e); nothing)
  filter!(o -> o !== t, tabs(e))
  close_tab_agent!(t)
  forget_preview!(e, tab_path(t))
  evict_closed!(e, tab_path(t))
  nothing
end
close_tab!(e, path::AbstractString) = begin
  path == e.buf.path && return (close_file!(e); nothing)
  t = tab_at(e, path)
  t === nothing || return close_tab!(e, t)
  forget_preview!(e, path)
  evict_closed!(e, path)
end

"Whether ⌘T opened a new tab in the window that no file has taken yet: see `new_tab`"
@def mutable struct NewTab
  open::Bool = false
  tab::Union{Nothing,Tab} = nothing
end

"True while the window shows the new tab that ⌘T opened, with no file in it yet"
new_tab(e) = state_of(e, NewTab).open && nofile(e)

"The window of `e` has no new tab any more: a file took its place, or it closed"
no_new_tab!(e) = begin
  nt = state_of(e, NewTab)
  if nt.tab !== nothing
    close_tab_agent!(nt.tab)
    nt.tab = nothing
  end
  nt.open = false
  e
end

"""
Open a new tab, at the bottom of the tabs, on the folder of the page that
shows: the folder that a file is in, or the folder whose page it is. The folder
can have a tab already, and then it has one more. A page
with no folder of your own, like a web page or a page of a site's viewer such
as x.com's, gets an empty new tab. An empty new tab that shows already stays.
"""
new_tab!(e) = begin
  e = top_editor(e)
  folder = new_tab_folder(e)
  if folder === nothing
    nt = state_of(e, NewTab)
    nt.tab === nothing && (nt.tab = Tab())
    nt.open = true
    nofile(e) || show_no_file!(e)
  else
    show_tab_page!(e, Tab(folder))   # a tab of its own, though the folder can have one already
  end
  focus(e)
  e
end

"""
The folder on the disk that a new tab opens on, from the page that shows: see
`new_tab!`. It's nothing for a page with none, and for a web page: its file and
folder in the browser folder are the site's, not yours.
"""
new_tab_folder(e) = begin
  path = e.buf.path
  (isempty(path) || isremote(path) || in_browser(path)) && return nothing
  folder = isdir(path) ? path : dirname(path)
  isdir(folder) ? folder : nothing
end

"Show the `n`th tab, from the top. Nothing happens when there are fewer tabs."
show_tab!(e, n) = begin
  e = top_editor(e)
  drop_gone_tabs!(e)
  n <= length(tabs(e)) && choose_tab!(e, tabs(e)[n])
  nothing
end

"The tabs' rows, by the path of each one's file: the tabs, and \"\" for a new tab that shows"
tab_rows(e) = new_tab(e) ? [tab_paths(e); ""] : tab_paths(e)

"The tabs that have rows in the sidebar: the ones that are open, and an empty new tab that shows"
row_tabs(e) = new_tab(e) ? all_tabs(e) : tabs(e)

"Show the page of the tab `t`, or of the tab at a path, and give the text the keyboard. A tab whose file has gone closes."
choose_tab!(e, t::Union{Nothing,Tab}) = begin
  drop_gone_tabs!(e)
  t !== nothing && is_open(e, t) && t !== active_tab(e) && show_tab_page!(e, t)
  focus(e)
  nothing
end
choose_tab!(e, path::AbstractString) = choose_tab!(e, tab_at(e, path))

"A file that's open, as a tab at the top of the sidebar"
@def mutable struct TabLabel <: SemanticUI
  path::String = ""
  tab::Union{Nothing,Tab} = nothing
  row::Int = 0           # where it is in the list
  close::Any = nothing   # its ×, made the first time the mouse is over the tab
  files::Any = nothing   # the name of its folder that opens the folder's files, made the first time it's the tab of the file that shows: see `TabFiles`
  room::Any = nothing    # how wide its name's line was, the last time its name was fitted to it: see `name_room`
  moves::Bool = false    # it's the tab of the file that shows, and its line says where the file is: see `place_moves`
  fit_key::Tuple{String,String,px} = ("", "", -1px)
  fit_name::String = ""
end

"The × at the right end of a tab, while the mouse is over the tab. A click on it closes the tab."
@def mutable struct TabClose <: SemanticUI
  tab::Union{Nothing,Tab} = nothing
end

"""
The name of the folder under the file's name in the tab of the file that
shows. A click on it opens the folder's files inside the tab, as a click
anywhere on the tab's row does. So the mouse over it changes nothing in how it
looks. Its tooltip says what a click does. As the files open, it moves down and
becomes the path over them: see `place_moves`. A click on the row closes them.
"""
@def mutable struct TabFiles <: SemanticUI
  words::String = ""   # the folder's name, as `tab_place` gives it, or what the folder's kind says: see `tab_line`
end

"True when `l` is the row of the tab of the page that shows"
tab_shows(e, l) = l.tab !== nothing && l.tab === active_tab(e)

"True when the window shows the file of a tab, so that tab holds the folder's files"
tab_holds_files(e) = e.buf.path in tab_rows(e)

"Open the folder's files inside the tab of the file that shows, or close them. Closed, they give the page the keyboard back."
toggle_tab_files!(e) = begin
  s = state_of(e, TabsState)
  s.files_from, s.files_at = files_open(e), time()
  s.files = !s.files
  # They open and close under this tab. They don't come from the tab that they left the last time another tab showed,
  # so that tab has no room under it that slides shut: see `files_left`.
  s.left_files = nothing
  w = window_of(e)
  !s.files && w !== nothing && w.focus === file_tree(e) && focus(e)
  e
end

inputs(c::TabFiles) = (c.words, colours.faint)

# Room over and under its words, so it's easy to click: a Text is only as tall as its capitals
describe(c::TabFiles) = Box(padding(0px, TAB_LINE_PAD), name="Folder files", label(c.words, 12px, color=colours.faint))

cursor(::TabFiles) = :hand
tip(c::TabFiles) = (e = editor(c); string(state_of(e, TabsState).files ? "Hide " : "Show ", listed_name(e)))

"What to call the things that the tab of the file that shows lists: the folder's files, or what the folder's kind calls its own list"
listed_name(e) = begin
  d = directory(e)
  d === nothing ? "the folder's files" : get(fast_folder_view(e, d), :name, "the folder's files")
end
onkey(c::TabFiles, ev::KeyPress{Keys.mouse_left}) = (click_starts!(c, ev); handled)
onkey(c::TabFiles, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> toggle_tab_files!(editor(c)), c, ev)

"The tabs' list. It's a tree with no groups, so the keys and the clicks that work in the sidebar's tree of files work in it too."
tab_tree(e) = node!(() -> Tree.ListTree(guides=true, frame=false, arrows=false, onchoose=item -> choose_tab!(e, item.firstchild.tab)), e, :tab_tree)

"""
How tall a tab is: room for its name, for a line under it that says where the
file is, and for `TAB_OVER` and `TAB_UNDER`. Every tab is as tall, so no tab
moves when another tab shows.
"""
const TAB_H = 62px
# The room in a tab over its words and under them. There's more over them than under them.
const TAB_OVER = 10px
const TAB_UNDER = 6px

"A tab's row in the tabs' list. It's taller than a row of the tree of files, since a tab matters more and says more."
@def mutable struct TabItem <: Tree.TreeItem end

TabItem(l::TabLabel) = (item = TabItem(); add_child!(item, l); item)

# A click anywhere on the row of the tab of the file that shows opens the folder's files inside the tab, or closes
# them, as a click on the folder's name in the row does. It acts when the mouse button comes up over the row. The
# page gets the keyboard, as it does from a click on any tab. A click on another tab goes on to the list, which
# shows that tab's file.
onkey(item::TabItem, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(item.firstchild)
  (!isempty(item.firstchild.path) && tab_shows(e, item.firstchild)) || return nothing
  click_starts!(item, ev)
  focus(e)
  handled
end
onkey(item::TabItem, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> toggle_tab_files!(editor(item.firstchild)), item, ev)

# Tabs are always top-level ListTree items (depth 0), so TreeItem's custom draw never paints guides.
paint_key_pure(::TabItem) = true
paint_key(item::TabItem, ui::ConcreteRect) = (item.left = ui.left; :none)

# The list makes each tab's row `TAB_H` tall, and shades the tab that the mouse is over. The tab of the file that
# shows is a part of the page: see "the tab that's a part of the page". It's a card with the folder's files under
# its row, while they're open. The card's edge is outside the row, so the row stays where it was as the card opens:
# each row has room at its sides for the edge, and the card goes up over the bottom of the row above it.
Tree.describe_item(item::TabItem, tree::Tree.ListTree) = begin
  e = editor(item.firstchild)
  active = item === tree.focused
  # The tab of a web page has the page's colour, so its words have colours that show on it, and so do its files
  p = active ? tab_colours(e) : nothing
  p === nothing && return tab_item(e, item, active)
  Stack(width(grow=grow), Alignment.Start, colour_mark(p),
        with_colours(() -> with_theme(() -> tab_item(e, item, active), panel_theme()), p),
        colour_mark(nothing))
end

"The row of the tab `item`, or while it's the tab of the file that shows and holds the folder's files, its card"
tab_item(e, item, active) = begin
  card = active && !isempty(item.firstchild.path) && (state_of(e, TabsState).files || files_open(e) > 0)
  inner = Box(width(grow=grow), height(grow=grow), padding(TAB_OVER, 0px, TAB_UNDER, 0px), describe!(item.firstchild))
  row = tab_row(active, Tree.hovered(item), inner)
  row.from = item
  if !card
    gap = files_left(e, item.firstchild.tab)
    tab = Box(width(grow=grow), padding(TAB_CARD_EDGE, 0px), row)
    return gap > 0px ? Column(width(grow=grow), Alignment.Start, tab, Box(width(grow=grow), height(gap))) : tab
  end
  # The card is a part of the page, as the tab is: the cutout under it gives it the page's colour, and the line at the
  # sidebar's edge goes round it. Its edge is where the tab's was, so the tab has no more room round it as the card
  # opens. The folder's files have a little room at their sides and under them.
  files = tab_files(e)
  gone = place_moves(e, item.firstchild)
  moving = 0 < gone < 1 ? moving_place(e, item, gone) : ()
  # The path over the files shows only once the copy that moves into its place has got there
  0 < gone < 1 && (files[1].opacity = 0.0)
  body = Column(width(grow=grow), Alignment.Start, name="Tab files",
                row, slid_files(e, Column(width(grow=grow), Alignment.Start, padding(0px, TAB_CARD_EDGE, TAB_CARD_EDGE, TAB_CARD_EDGE), files...)))
  body.from = node!(TabCard, e, :tab_card)
  Box(width(grow=grow), padding(TAB_CARD_EDGE, 0px), isempty(moving) ? body : Stack(width(grow=grow), Alignment.Start, body, moving...))
end

"""
How far the line under the name of the tab `l` has moved down into the path
over the folder's files, from 0 to 1. The line says where the file is, and so
does the path over the folder's files, so while they're open under the tab, the
tab doesn't say it twice: as they open, the line moves down and becomes the
path, and the name moves down to the middle of the tab. As they shut, the path
moves back up and becomes the line. A line that says what the kind of a folder
says, like how many emails an inbox holds, doesn't say where the file is, so it
stays.
"""
place_moves(e, l::TabLabel) = l.moves && tab_shows(e, l) ? files_open(e) : 0.0

"""
The line under the tab's name and the path over the folder's files, part of the
way from one to the other: a copy of each, in the same place, over the tab's
card, so the boxes that the line and the path are in don't cut them off as they
move. The line fades out as the path fades in. Each starts where the last frame
laid it out, and its words go to where the other's are. Before a frame has laid
out the path, the line has nowhere to go, and while the line isn't there, the
path has nowhere to come from: each one stays where it is then.
"""
moving_place(e, item, gone) = begin
  l = item.firstchild
  row, card = rect(item), rect(node!(TabCard, e, :tab_card))
  words = row === nothing ? nothing : find_drawn(row, "Folder files")
  words === nothing && row !== nothing && (words = find_drawn(row, "Tab place"))
  path = card === nothing ? nothing : find_drawn(card, "Folder")
  first_name = path === nothing || isempty(path.children) ? nothing : path.children[1]
  # Where the words of each are, from the top left corner of the tab. Each is in a box with room round it.
  inside(r) = isempty(r.children) ? r : r.children[1]
  from = words === nothing ? nothing : (w = inside(words); (w.left - row.left, w.top - row.top))
  to = first_name === nothing ? nothing : (w = inside(first_name); (w.left - card.left, w.top - card.top))
  from === nothing && to === nothing && return ()
  from === nothing && (from = to)
  at = to === nothing ? from : from .+ (to .- from) .* gone
  line = Box(offset_x=at[1], offset_y=at[2], opacity=1 - gone, label(l.files.words, 12px, color=colours.faint))
  to === nothing && return (line,)
  # The path's row is where the words of its first name are at `at`
  room = panel_w(e) - 2TAB_LIST_X
  trail = Row(height(26px), padding(8px, 0px), Alignment.Center, opacity=gone,
              offset_x=path.left - card.left + at[1] - to[1], offset_y=path.top - card.top + at[2] - to[2],
              folder_trail(e, room - 16px; acts=false)...)
  (line, trail)
end

"How far the tab's list of the folder's files is open, from 0 to 1. It slides open and shut in as long as the sidebar takes to slide."
files_open(e) = (s = state_of(e, TabsState); eased(s.files_from, s.files ? 1.0 : 0.0, s.files_at))
files_sliding(e) = time() - state_of(e, TabsState).files_at < SLIDE_TIME

"""
The folder's files under the tab's row, in `files`, as far open as `files_open`
says. While they slide, they're in a scroll that's that part of their height:
a scroll lays them out as tall as they are and cuts off the rest. They fade in
and out as they slide. Their height is the height that they had in the frame
before, so the first frame of a slide open, which shows none of them yet, finds it.
"""
slid_files(e, files) = begin
  files.from = node!(SlidFiles, e, :slid_files)
  files_sliding(e) || return files
  redraw_in!(e, 0)   # and one frame more after the slide ends, to lay them out as they are
  shown = files_open(e)
  r = rect(files.from)
  tall = r === nothing ? 0px : r.height
  files.opacity = shown
  scroll = node!(() -> Scroll(width(grow=grow), scrollbar=ScrollbarMode.never), e, :files_slide)
  scroll.height = height(preferred=tall * shown, grow=GrowType.None)
  own_scroll!(scroll)
  scroll.offset = 0px
  reuse!(scroll, files)
end

"The folder's files under the tab's row, so `rect` finds how tall they are: see `slid_files`"
@def mutable struct SlidFiles <: SemanticUI end

"The card of the tab of the file that shows, while it holds the folder's files and is a part of the page, so `rect` finds where it is"
@def mutable struct TabCard <: SemanticUI end

# --- the tab that's a part of the page ----------------------------------------------------
#
# The tab of the file that shows has the page's colour, out to the sidebar's
# right edge, so the tab and the page look like one shape. The line at the
# sidebar's edge breaks beside the tab and goes round it, with a curve where it
# turns: see `draw(ctx, size, ui, ::Sidebar)`. Where the list of tabs scrolls,
# the line goes round only the part of the tab that shows.
#
# While it holds the folder's files, the whole card is a part of the page, and
# the line goes round the card.
#
# In agent mode the agent's pane is beside the sidebar, not the page, so the
# tab joins the pane in the same way: it has the glass's colour, and the line
# between the sidebar and the pane goes round it. The agent's pane is the
# agent of that tab, so the tab is a part of it.
#
# The tab of a web page has the colour of the part of the page beside it,
# down the page's left edge, and words in colours that show on it: dark on a
# light page and light on a dark one. It changes as the page scrolls past it.
# Where that edge has no one colour, like a picture there, the tab has the
# colour under the page's words.
#
# The tab of any other page has the colour that the page's boxes have beside
# it, so a view that paints its own background, like a board's 3D view, has a
# tab of that colour too. It's found in the last layout, not in the pixels:
# see `laid_side`. What a view draws for itself, like a picture or a model,
# isn't a box, so the tab has the colour of the box under it.
#
# --- the cutout slides ---
#
# The page's colour in the tab, and the line round it, are one shape: the
# cutout. The tabs don't draw it. `TabCutout`, under the list of tabs, draws
# its colour, and the sidebar draws the line round it. When another tab
# shows, every tab stays where it is, and the cutout slides from the tab that
# showed to the one that shows, in `SLIDE_TIME`. It doesn't slide when the
# tab shows another file in its place, as a click in the tab's list of files
# does, or when it had no place to slide from, as when the sidebar was shut.

"""
The colour of what the tab of the file that shows joins: the page's beside the
tab, or in agent mode the glass's, which the agent's pane is on
"""
joined_colour(e) = agent_shows(e) ? glass_colour(e) : something(tab_side(e), colours.bg)

"""
The colour of the page that shows, down its left edge beside the tab of the
file that shows, or nothing where it's the window's own colour: a web page's
from what it draws (see `page_side`), and any other page's from its boxes (see `laid_side`)
"""
tab_side(e) = begin
  r = joined_rect(e)
  r === nothing && return page_side(e)
  web = page_side(e, r.top, r.top + r.height)
  web === nothing ? laid_side(e, r.top, r.top + r.height) : web
end

"How many points down the page's edge beside the tab `laid_side` looks at"
const SIDE_POINTS = 9

"""
The colour that the boxes of the window's last layout have down the page's
left edge, 1.5px into the page, from `top` to `bottom`, or nothing where it's
the window's own colour. It's the colour of most of the points looked at
there, or, where no colour has most, as beside a picture, the colour of the
boxes behind all of them. The sidebar's own boxes, and what floats over the
rest, are left out. So is the shade of a row that's selected or that the mouse
is over: it marks a state, and it isn't the page's colour. With it, the tab
beside a list would change colour as the mouse moved over the list's first
row, and again as the tab's card opened beside more rows.
"""
laid_side(e, top, bottom) = begin
  w = window_of(e)
  laid = w === nothing ? nothing : scene(w)
  side = rect(node!(Sidebar, e, :sidebar))
  (laid === nothing || side === nothing || isempty(side.children) || !(side.children[1] isa ConcreteRect)) && return nothing
  col = side.children[1]
  x = num(col.left + col.width) + 1.5
  top, bottom = max(num(top), num(above_page(e))), num(bottom)
  bottom - top < 2 && return nothing
  ys = [top + (bottom - top) * (k - 0.5) / SIDE_POINTS for k in 1:SIDE_POINTS]
  palette = colours_over[] === nothing ? colours : PAGE_KEPT
  own = convert(RGBA{Float64}, palette.bg)
  shades = (convert(RGBA{Float64}, palette.hover), convert(RGBA{Float64}, palette.active))
  # The last of `seen` is behind all the points: it's painted only by what covers them all
  seen = Union{Nothing,RGBA{Float64}}[own for _ in 0:SIDE_POINTS]
  paint_points!(seen, laid, x, ys, side, -Inf, Inf, 1.0, shades)
  bytes(c) = c === nothing ? nothing : (round(Int, 255c.r), round(Int, 255c.g), round(Int, 255c.b))
  seen_bytes = map(bytes, seen)
  most = nothing
  for c in unique(seen_bytes[1:SIDE_POINTS])
    c !== nothing && 2count(==(c), seen_bytes[1:SIDE_POINTS]) > SIDE_POINTS && (most = c; break)
  end
  c = most === nothing ? seen_bytes[end] : most
  (c === nothing || c == bytes(own)) && return nothing
  RGB(c[1] / 255, c[2] / 255, c[3] / 255)
end

"""
Paint in `seen` what the box `ui` and the boxes in it paint at each point
`(x, ys[k])`, and behind all the points (the last of `seen`), over what's there.
A picture has no one colour, so a point under one is nothing till a box covers
it. A scroll or a box that clips cuts off what's in it at its edges: `lo` and
`hi` are how far down the window the boxes round `ui` let it paint. `skip` and
what floats over the rest are left out. `fade` is how much of it they let through.
A box whose colour is one of `shades` paints nothing, but the boxes in it do.
"""
paint_points!(seen, ui::ConcreteRect, x, ys, skip, lo, hi, fade, shades=()) = begin
  ui === skip && return seen
  f = ui.from
  (f isa Container && !f.above && f.opacity > 0) || return seen
  L, T = num(ui.left), num(ui.top)
  L <= x < L + num(ui.width) || return seen
  B = T + num(ui.height)
  from, to = max(lo, T), min(hi, B)   # where it paints
  (to > ys[1] && from <= ys[end]) || return seen
  fade *= f.opacity
  c = convert(RGBA{Float64}, f.background.color)
  a = f isa Wedge || c in shades ? 0.0 : c.alpha * fade
  if f isa Image || a > 0
    for k in eachindex(seen)
      covered = k > length(ys) ? from <= ys[1] && ys[end] < to : from <= ys[k] < to
      covered || continue
      was = seen[k]
      seen[k] = f isa Image ? nothing :
                a >= 1 ? RGBA(c.r, c.g, c.b, 1.0) :
                was === nothing ? nothing :
                RGBA(was.r + (c.r - was.r) * a, was.g + (c.g - was.g) * a, was.b + (c.b - was.b) * a, 1.0)
    end
  end
  if f isa Scroll || f.clip
    lo, hi = from, to
  end
  for child in ui.children
    child isa ConcreteRect && paint_points!(seen, child, x, ys, skip, lo, hi, fade, shades)
  end
  seen
end

"""
The colours of the tab of the file that shows, or nothing for the window's
own: the tab of a web page has the page's colour beside it, and words that
show on it. See `tint_colours!`.
"""
tab_colours(e) = begin
  agent_shows(e) && return nothing
  c = tab_side(e)
  c === nothing ? nothing : tint_colours!(c, TAB_COLOURS)
end

"""
A mark in what the window draws, as a `ColourMark` is: from here on, it's
drawn with the colours `palette`, or with nothing with the page's. It isn't a
node (a `SemanticUI`), so the mouse goes through it to the tab under it.
"""
struct TabColours <: UI
  palette
end
paint_key(::TabColours, ui::ConcreteRect) = :none
draw(ctx, size, ui::ConcreteRect, m::TabColours) = (over_colours!(m.palette); nothing)
colour_mark(p) = (b = Box(fixed(1px), height(grow=grow)); b.from = TabColours(p); b)

const TAB_TURN = 6px   # how round the curve is where the line at the sidebar's edge turns to go round the tab of the page

"""
The row of a tab, which holds `inner`: shaded as a tab that the mouse is over
when `over`. The tab of the file that shows, `active`, has no shade, since the
cutout is under it. The shade of a tab that the mouse is over goes out to the
sidebar's right edge, as the cutout does.
"""
tab_row(active, over, inner) =
  # A second box of the shade's colour, moved right after the layout, takes the shade out to the sidebar's edge,
  # and the row stays as wide as the others, so its × and its letters stay where they are
  over && !active ?
    Stack(width(grow=grow), height(TAB_H),
          Box(width(grow=grow), height(grow=grow), background(colours.hover), offset_x=TAB_LIST_X + 4px),
          Box(width(grow=grow), height(grow=grow), radius(6px, 0px, 0px, 6px), background(colours.hover), name="Hover shade"),
          inner) :
    Row(width(grow=grow), height(TAB_H), Alignment.Center, inner)

"""
Where the tab that's a part of the page is in this frame, with the folder's
files when they're open, or nothing. It's the tab of the file that showed when
the frame was laid out. The list marks a tab that's pressed as the one that
shows before its file shows, so a picture drawn between the press and the next
frame, as of the page that leaves, would otherwise find the cutout there already.
"""
joined_rect(e) = begin
  on = state_of(e, TabsState).cut_on
  on === nothing && return nothing
  item = nothing
  for i in tab_tree(e).children
    i.firstchild.tab === on && (item = i; break)
  end
  item === nothing && return nothing
  !isempty(tab_path(on)) && (state_of(e, TabsState).files || files_open(e) > 0) ? rect(node!(TabCard, e, :tab_card)) : rect(item)
end

"""
What draws the cutout's colour under the list of tabs of the window of `e`:
see "the cutout slides". It isn't a node (a `SemanticUI`), so the mouse goes
through it to the list, as it does between the tabs.
"""
struct TabCutout <: UI
  e
end

"""
Start the cutout's slide when another tab shows, and find how far it has slid
in this frame: see "the cutout slides". `rows` are the tabs of the list.
"""
slide_cutout!(e, rows) = begin
  s = state_of(e, TabsState)
  opened(e) > 0 || (s.cut_was = nothing)   # a shut sidebar drew no cutout to slide from
  on = active_tab(e)
  at = something(findfirst(t -> t === on, rows), 0)
  if on !== s.cut_on
    s.cut_from = at != s.cut_row ? s.cut_was : nothing
    s.cut_from === nothing || files_change_tab!(e, s.cut_on, rows)
    s.cut_at, s.cut_on = time(), on
  end
  s.cut_row = at
  s.cut_gone = eased(0.0, 1.0, s.cut_at)
  s.cut_from === nothing && return
  # The cutout is drawn where it is in each frame, till it gets to the tab
  s.cut_gone < 1 ? redraw_in!(e, 0) : (s.cut_from = nothing)
  nothing
end

"""
While the folder's files are open, they go with the cutout from the tab of
`from` to the tab that shows: they slide shut under the one as they slide open
under the other, so the tabs between move with them and don't jump.
"""
files_change_tab!(e, from, rows) = begin
  s = state_of(e, TabsState)
  r = rect(node!(SlidFiles, e, :slid_files))
  (s.files && from !== nothing && any(t -> t === from, rows) && r !== nothing) || return
  s.left_files, s.left_tall = from, num(r.height) * files_open(e)
  s.files_from, s.files_at = 0.0, time()
end

"""
The room under the tab `t` that the folder's files leave as they slide
shut under it: see `files_change_tab!`
"""
files_left(e, t) = begin
  s = state_of(e, TabsState)
  t !== nothing && t === s.left_files && s.files && files_sliding(e) || return 0px
  s.left_tall * (1 - files_open(e)) * px
end

"""
Where the cutout is in this frame, or nothing: the tab that's a part of the
page, or the place on the way to it that the cutout has slid to. Its top and
its height are on their way from where it began to slide to where the tab is,
so it grows or shrinks as it slides between a tab and a card.
"""
cutout(e) = begin
  s = state_of(e, TabsState)
  to, list = joined_rect(e), rect(tab_tree(e))
  (to === nothing || list === nothing) && return (s.cut_was = nothing)
  top, tall = num(to.top - list.top), num(to.height)
  if s.cut_from !== nothing
    k = s.cut_gone
    top, tall = s.cut_from[1] + (top - s.cut_from[1]) * k, s.cut_from[2] + (tall - s.cut_from[2]) * k
  end
  s.cut_was = (top, tall)
  (left=to.left, top=list.top + top * px, width=to.width, height=tall * px)
end

"""
The page's colour where the cutout is, out to the sidebar's edge and past it,
under the tabs' words. Its shadow is the page's: see `draw(ctx, size, ui, ::Sidebar)`.
"""
paint_bounds(::TabCutout, ui::ConcreteRect) = (num(ui.left), num(ui.top), num(ui.width) + 5.0, num(ui.height))
paint_key(c::TabCutout, ui::ConcreteRect) = (cutout(c.e), cutout_slides(c.e), joined_colour(c.e), agent_shows(c.e) ? nothing : tab_side(c.e))
paint_dirty(::TabCutout, ui::ConcreteRect, was, now) = round_cutout(ui, was, now)

"How far the page's shadow and the line at the sidebar's edge change over and under the cutout: the curve, then as far as the shadow fades out"
const CUTOUT_REACH = 24.0

"True while the cutout is on its way to another tab"
cutout_slides(e) = state_of(e, TabsState).cut_from !== nothing

"""
The parts of the sidebar `ui` to paint when only the cutout moved: where it was
and where it is. `was` and `now` are paint keys, which start with the cutout's
place. It's nothing, for the whole sidebar, when anything else changed too. The
keys say whether the cutout slides, so the last frame of a slide paints the
whole sidebar: the edge of a part that's painted can cut through an icon, and
its dots there come out a little lighter or darker.
"""
round_cutout(ui::ConcreteRect, was, now) = begin
  (was isa Tuple && now isa Tuple && Base.tail(was) == Base.tail(now) && was[1] !== nothing && now[1] !== nothing) || return nothing
  [(num(ui.left), num(t.top) - CUTOUT_REACH, num(ui.width) + 5.0, num(t.height) + 2CUTOUT_REACH) for t in (was[1], now[1])]
end

draw(ctx, size, ui::ConcreteRect, c::TabCutout) = begin
  t = cutout(c.e)
  t === nothing && return nothing
  f(x) = Float32(num(x))
  r = f(6px)
  L, T, B, R = f(t.left), f(t.top), f(t.top + t.height), f(ui.left + ui.width + 4px)
  shape(p) = begin
    Skia.sk_path_move_to(p, R, T)
    Skia.sk_path_arc_to_with_points(p, L, T, L, B, r)
    Skia.sk_path_arc_to_with_points(p, L, B, R, B, r)
    Skia.sk_path_line_to(p, R, B)
    Skia.sk_path_close(p)
  end
  paint_path(shape, ctx, joined_colour(c.e), fill=true)
  # If the page's layout/compositing changed the side colour after the sidebar was described, redraw once so the tab's ink matches
  if !agent_shows(c.e)
    side = tab_side(c.e)
    side !== nothing && side != TAB_COLOURS.bg && redraw_in!(c.e, 0)
  end
  nothing
end

"The part of the window that the sidebar's list of tabs shows, in the sidebar's column `col`, or nothing"
tabs_seen(col) = begin
  for c in col.children
    c isa ConcreteRect && hasproperty(c.from, :name) && c.from.name == "Tabs" && return c
  end
  nothing
end

"Draw the path that `f` makes in the colour `c`, as a line 1px wide, or filled when `fill`"
paint_path(f, ctx, c; fill=false) = begin
  p = Skia.sk_path_new()
  f(p)
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, sk_color(c))
  Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(fill ? 0 : 1))
  fill || Skia.sk_paint_set_stroke_width(paint, 1f0)
  Skia.sk_canvas_draw_path(ctx, p, paint)
  Skia.sk_paint_delete(paint)
  Skia.sk_path_delete(p)
end

"""
The line at the sidebar's right edge, with the page's shadow on the sidebar
beside it. Beside the tab that's a part of the page, it goes round the tab.
The ends of the line that go round are cut off where the list of tabs ends,
so it goes round only the part of the tab that shows. In agent mode it's the
line between the sidebar and the agent's pane, in the panes' colours, and the
pane casts no shadow.
"""
paint_key(s::Sidebar, ui::ConcreteRect) = begin
  e = editor(s)
  col = isempty(ui.children) ? nothing : ui.children[1]
  col isa ConcreteRect || return :empty
  seen = tabs_seen(col)
  seen_r = seen === nothing ? nothing : (seen.left, seen.top, seen.width, seen.height)
  (cutout(e), cutout_slides(e), seen_r, agent_shows(e), dark_page(), colours.line, joined_colour(e))
end
paint_dirty(::Sidebar, ui::ConcreteRect, was, now) = round_cutout(ui, was, now)

draw(ctx, size, ui::ConcreteRect, s::Sidebar) = begin
  e = editor(s)
  dark = agent_shows(e)
  # The sidebar's column has turned the page's colours back on by now: see `PaneColours`
  line = dark ? with_pane_colours(() -> on_glass(0.1)) : colours.line
  fill = joined_colour(e)
  col = isempty(ui.children) ? nothing : ui.children[1]
  col isa ConcreteRect || return nothing
  f(x) = Float32(num(x))
  right = f(col.left + col.width)
  x = right - 0.5f0
  top, bottom = f(col.top), f(col.top + col.height)
  t, seen = cutout(e), tabs_seen(col)
  dark || page_shadow(ctx, ui, right, top, bottom, t, seen; slides=cutout_slides(e))
  if t === nothing || seen === nothing
    paint_path(p -> (Skia.sk_path_move_to(p, x, top); Skia.sk_path_line_to(p, x, bottom)), ctx, line)
    return nothing
  end
  above, under = f(seen.top), f(seen.top + seen.height)
  paint_path(ctx, line) do p
    Skia.sk_path_move_to(p, x, top); Skia.sk_path_line_to(p, x, above)
    Skia.sk_path_move_to(p, x, under); Skia.sk_path_line_to(p, x, bottom)
  end
  r, k = f(TAB_TURN), 6f0
  high, low, left = f(t.top), f(t.top + t.height), f(t.left)
  T, B, L = high + 0.5f0, low - 0.5f0, left + 0.5f0
  with_clip(ctx, col.left, seen.top, col.width + 1px, seen.height) do
    # The page's colour in the curves, where the line turns away from the sidebar's edge
    paint_path(ctx, fill, fill=true) do p
      Skia.sk_path_move_to(p, right, T - r); Skia.sk_path_line_to(p, x, T - r)
      Skia.sk_path_arc_to_with_points(p, x, T, x - r, T, r)
      Skia.sk_path_line_to(p, x - r, high + 1f0); Skia.sk_path_line_to(p, right, high + 1f0); Skia.sk_path_close(p)
      Skia.sk_path_move_to(p, right, B + r); Skia.sk_path_line_to(p, x, B + r)
      Skia.sk_path_arc_to_with_points(p, x, B, x - r, B, r)
      Skia.sk_path_line_to(p, x - r, low - 1f0); Skia.sk_path_line_to(p, right, low - 1f0); Skia.sk_path_close(p)
    end
    paint_path(ctx, line) do p
      Skia.sk_path_move_to(p, x, above - 1f0)
      Skia.sk_path_arc_to_with_points(p, x, T, L, T, r)
      Skia.sk_path_arc_to_with_points(p, L, T, L, B, k)
      Skia.sk_path_arc_to_with_points(p, L, B, x, B, k)
      Skia.sk_path_arc_to_with_points(p, x, B, x, under + 1f0, r)
      Skia.sk_path_line_to(p, x, under + 1f0)
    end
  end
  nothing
end

"""
Draw the page's shadow on the sidebar, whose right edge is at `right`, from
`top` to `bottom`. The page's edge goes round the cutout `t`, or the part of it
that the list of tabs `seen` shows. It's one shape, so the shadow is as dark
where the line turns to go round the tab as along the rest of it. It's cut off
at the sidebar's edge, and none of it falls on the cutout.

It's drawn from two pictures that Ladder keeps: the shadow of a straight edge,
and the shadow round the cutout, which moves with it. So a frame of the slide
makes no picture. Near either end of the edge, where the shadow fades out, it's
one picture of the whole. `slides` says that the cutout is on its way.
"""
page_shadow(ctx, ui, right, top, bottom, t, seen; slides=false) = begin
  f(x) = Float32(num(x))
  far, left = right + 2PAGE_SHADOW_BLUR, f(ui.left)
  high, low = t === nothing || seen === nothing ? (0f0, 0f0) : (max(f(t.top), f(seen.top)), min(f(t.top + t.height), f(seen.top + seen.height)))
  r, k = f(TAB_TURN), 6f0
  L = t === nothing ? 0f0 : f(t.left)
  # The page's edge from `from` to `to`, which goes round a cutout from `high` to `low`, if there's one
  edge(from, to, high, low) = p -> begin
    Skia.sk_path_move_to(p, far, from); Skia.sk_path_line_to(p, right, from)
    if low - high > 2k
      Skia.sk_path_line_to(p, right, high - r)
      Skia.sk_path_arc_to_with_points(p, right, high, L, high, r)
      Skia.sk_path_arc_to_with_points(p, L, high, L, low, k)
      Skia.sk_path_arc_to_with_points(p, L, low, right, low, k)
      Skia.sk_path_arc_to_with_points(p, right, low, right, low + r, r)
    end
    Skia.sk_path_line_to(p, right, to); Skia.sk_path_line_to(p, far, to); Skia.sk_path_close(p)
  end
  straight() = (w = min(right - left, Float32(CUTOUT_REACH)); shadow_beside(ctx, (right - w) * px, ui.top, w * px, ui.height, edge(top, bottom, 0f0, 0f0); tag=:sidebar, key=(right, top, bottom)))
  low - high > 2k || return straight()
  reach, tall = Float32(CUTOUT_REACH), low - high
  # The picture goes on the screen's own pixels, so it's as sharp as it was made
  k_px = device_scale(ctx)
  at = round(high * k_px) / k_px
  a, z = at - reach, at + ceil(tall * k_px) / k_px + reach
  if a < top + reach || z > bottom - reach
    shadow_beside(ctx, ui.left, ui.top, (right - left) * px, ui.height, edge(top, bottom, high, low); tag=:sidebar_whole, key=(right, top, bottom, high, low, L))
    return nothing
  end
  with_clip(straight, ctx, ui.left, ui.top, ui.width, a * px - ui.top)
  with_clip(straight, ctx, ui.left, z * px, ui.width, ui.top + ui.height - z * px)
  # The cutout is on its way, so where it is between two of the screen's pixels makes no picture of its own
  off = slides ? 0f0 : high - at
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_translate(ctx, 0f0, at)
  shadow_beside(ctx, ui.left, -reach * px, (right - left) * px, (z - a) * px, edge(-3reach, z - a + 2reach, off, off + tall); tag=:cutout, key=(right, L, off, tall))
  Skia.sk_canvas_restore(ctx)
  nothing
end

const TAB_CARD_PAD = 3px   # between the edge of the card of a tab that holds the folder's files and its row
const TAB_CARD_EDGE = TAB_CARD_PAD + 1px   # from the card's outside to its row, with the card's line

"""
What the tab of the file that shows holds under its row, while the folder's
files are open: the folder's path, the line that a kind of folder puts over
its list, and the list of the folder's files.
"""
tab_files(e) = begin
  room = panel_w(e) - 2TAB_LIST_X
  own = (d = directory(e); d === nothing ? (list=nothing, bar=nothing) : fast_folder_view(e, d))
  # The card has as much room under the last file as at its sides and over its row
  list = own.list === nothing ? guided_files(e) : own.list
  (Row(width(grow=grow), height(26px), padding(8px, 0px), Alignment.Center, clip=true, name="Folder", folder_trail(e, room - 16px)...),
   (own.bar === nothing ? () : (own.bar,))...,
   list)
end

"""
The line down the left of the folder's files in a tab, under the folder's
path, that joins each of the folder's own files and folders to it, as the
tree's lines join the files in a folder that's open to that folder. A kind of
folder that lists its things in a way of its own has no line.
"""
@def mutable struct FileGuides <: SemanticUI
  rows::Vector{Tree.TreeItem} = Tree.TreeItem[]  # only rows with geometry this frame
end

"The tree of the folder's files in a tab, with room at its left for the line that joins them to the folder: see `FileGuides`"
guided_files(e) = begin
  guides = node!(FileGuides, e, :file_guides)
  row = Row(width(grow=grow), Alignment.Start, name="File guides",
    Box(fixed(Tree.INDENT_WIDTH + Tree.CONNECTOR_GAP)),
    Column(width(grow=grow), Alignment.Start, file_tree_view(e, guides.rows)))
  row.from = guides
  row
end

# The line goes down the middle of the room at the left, and turns to each file and folder of the folder at the
# middle of its row, with the curve that the tree's own lines have. It ends at the last one.
paint_key(g::FileGuides, ui::ConcreteRect) = begin
  e = editor(g)
  (colours.line, length(e.listed), get(g.rows, 1, nothing), length(g.rows), ui.left, ui.top, ui.height)
end

draw(ctx, size, ui::ConcreteRect, g::FileGuides) = begin
  places = filter(!isnothing, map(rect, g.rows))
  isempty(places) && return nothing
  f(x) = Float32(num(x))
  x = f(ui.left + Tree.INDENT_WIDTH / 2) + 0.5f0
  right = f(ui.left + Tree.INDENT_WIDTH)
  middle(r) = f(r.top + r.height / 2) + 0.5f0
  r = 4f0
  paint_path(ctx, colours.line) do p
    Skia.sk_path_move_to(p, x, f(ui.top))
    Skia.sk_path_line_to(p, x, middle(places[end]) - r)
    for place in places
      y = middle(place)
      Skia.sk_path_move_to(p, x, y - r)
      Skia.sk_path_quad_to(p, x, y, x + r, y)
      Skia.sk_path_line_to(p, right, y)
    end
  end
  nothing
end

"The name of the tab of `path`: the file's or folder's name, or the last name of the address of a page from a web server. A new tab has no file."
tab_name(path) = isempty(path) ? "New Tab" : (at = web_address(path); isempty(at) ? (path == "/" ? "/" : basename(path)) : Remote.trail(at)[end][1])

"""
The name of the folder that the file of a tab is in, when another tab has the
same name, or nothing. It tells the two apart. `fill_tabs!` finds the names
that two tabs have.
"""
tab_folder(e, path) = !isempty(path) && !isempty(state_of(e, TabsState).twins) && !isremote(path) && tab_name(path) in state_of(e, TabsState).twins ? basename(dirname(path)) : nothing

# Keep the label of an inactive local tab until its displayed data changes.
# Hover and agent progress need their own child nodes and timers.
peek_name_room(l) = begin
  r = rect(l)
  r === nothing && return l.room
  line = find_drawn(r, "Tab words")
  line === nothing ? l.room : line.width
end

const NO_MARK_KEYS = Tuple{Symbol,String}[]

inputs(l::TabLabel) = begin
  e, path = editor(l), l.path
  Tree.hovered(l.parent) && return nothing
  shows = tab_shows(e, l)
  shows && l.files === nothing && return nothing
  s = state_of(e, TabsState)
  idx = l.row
  idx in eachindex(s.open) && s.open[idx] === l.tab || return nothing
  !shows && !isempty(s.visible_range) && !(idx in s.visible_range) && return (:outside, path)
  (isempty(path) || isremote(path) || s.open[idx].agent !== nothing ||
   haskey(e.nodes, (:chat, path)) || haskey(e.nodes, (:term, path))) && return nothing
  o = tab_object(e, path)
  o isa FSObject || return nothing
  emarks = entry_marks(e, o)
  marks_key = if isempty(emarks)
    NO_MARK_KEYS
  else
    mk = Tuple{Symbol,String}[]
    for m in emarks
      if m isa GitBranch
        push!(mk, (:branch, m.name))
      elseif m isa GitMark
        push!(mk, (:mark, m.tip))
      else
        return nothing
      end
    end
    mk
  end
  said = fast_tab_summary(e, o)
  tally = tab_tally_words(e, path)
  awaited = ismarkdown(path) && !isempty(agents(e, path))
  changed = haskey(e.buffers, path) && dirty(e.buffers[path])
  folder = tab_folder(e, path)
  room = peek_name_room(l)
  h = hash((path, shows, tab_icon(e, path), folder !== nothing, folder === nothing ? "" : folder, tab_keys(e, l.tab)))
  h = hash((room === nothing ? -1px : room, said !== nothing, said === nothing ? "" : string(said), marks_key, tally, awaited, changed, e.theme), h)
  h = hash(shows ? files_open(e) : 0.0, h)
  hash((colours.ink, colours.dim, colours.faint, colours.accent, colours.string, colours.number), h)
end

describe(l::TabLabel) = begin
  e = editor(l)
  shows = tab_shows(e, l)
  over = Tree.hovered(l.parent)
  s = state_of(e, TabsState)
  if !shows && !over && !isempty(s.visible_range)
    l.row > 0 && !(l.row in s.visible_range) && return Box(width(grow=grow), height(grow=grow))
  end
  over && l.close === nothing && (l.close = own!(l, TabClose()))
  over && (l.close.tab = l.tab)
  # The tab's own name of the folder, so the mouse over it is over this tab
  shows && l.files === nothing && (l.files = own!(l, TabFiles()))
  shortcut = tab_keys(e, l.tab)
  closer = over && isempty(shortcut)
  folder = tab_folder(e, l.path)
  icon = tab_icon(e, l.path)
  weight = shows ? "Semibold" : ""
  tally = tab_tally_words(e, l.path)
  # The words after the name, and the gap before each of them
  after = (folder === nothing ? 0px : measure(Face(SANS, "", 11px, colours.faint, false), folder) + 6px) +
          sum(((w, _),) -> measure(Face(SANS, "Medium", 12px, colours.ink, false), w) + 6px, tally, init=0px)
  room = name_room(e, l)
  raw_name = tab_name(l.path)
  name = if room === nothing
    raw_name
  else
    avail = room - after
    key = (raw_name, weight, avail)
    if l.fit_key != key
      l.fit_name = squeezed(raw_name, Face(SANS, weight, 14px, colours.ink, false), avail)
      l.fit_key = key
    end
    l.fit_name
  end
  # Fetch the tab's FSObject and entry_marks once instead of invoking entry_marks twice (branch + marks)
  remote = isempty(l.path) || isremote(l.path)
  o = remote ? nothing : tab_object(e, l.path)
  emarks = o isa FSObject ? entry_marks(e, o) : ()
  # The icon's box is 2px wider than the icon on each side, so the icon is 10px in from the left, as the dot is from the right
  name_row = Row(width(grow=grow), Alignment.Center, child_gap=6px,
                 Box(clip_x=true, name="Tab name", label(name, 14px, color=colours.ink, weight=weight)))
  folder === nothing || with_children!(name_row, (Box(label(folder, 11px, color=colours.faint)),))
  isempty(tally) || with_children!(name_row, tab_tally(tally))
  words_col = Column(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.Center, child_gap=6px, clip_x=true, name="Tab words",
                     name_row)
  line_words, place = isempty(l.path) ? ("", false) : tab_words(e, l.path; obj=o)
  l.moves = shows && place
  gone = place_moves(e, l)
  branch = isempty(l.path) || !isempty(web_address(l.path)) ? nothing : tab_branch_of(emarks)
  # With no branch after it, the line goes, and the name moves down to the middle of the tab, where a name with no
  # line is. The line is as tall as its words' capitals and the room over and under them.
  if branch === nothing && 0 < gone < 1
    name_row.offset_y = (6px + skia_cap_height(Text("", size=12px, family=SANS)) + 2TAB_LINE_PAD) / 2 * gone
  end
  with_children!(words_col, tab_line(e, l.path, line_words, shows ? l.files : nothing; branch, gone))
  row = Row(width(grow=grow), height(grow=grow), padding(0px, 10px, 0px, 8px), child_gap=6px, clip=true, name="Tab",
    Box(fixed(20px), height(grow=grow), Alignment.Center, Icon(icon, size=16px, color=shows ? colours.ink : colours.dim)),
    # The line under the name loses its end, and not git's letter or the dots after it, when it's too long for the sidebar
    words_col)
  with_children!(row, tab_marks(e, l.path; marks=emarks, tab=l.tab))
  # While ⌘ is held, the keys that show the tab take the place of the dots
  with_children!(row, !isempty(shortcut) ? (Box(name="Keys", label(shortcut, 12px, color=colours.dim)),) : tab_dots(e, l.path))
  closer || return row
  # The × takes the place of the right end as the mouse comes over the tab. The row stays as wide and is cut off where the
  # ×'s room starts, so nothing moves to make room for it. The × has no background of its own: what's under it is the
  # shade of the tab or the cutout, which can be on its way here, so no one colour would match it.
  row.from = CloseCut()
  Stack(width(grow=grow), height(grow=grow), row,
    Row(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.End, padding(0px, CLOSE_RIGHT, 0px, 0px),
      Box(height(grow=grow), padding(0px, 0px, 0px, CLOSE_GAP), Alignment.Center, name="Close room", l.close)))
end

const CLOSE_W = 18px
const CLOSE_RIGHT = 10px + 3px - CLOSE_W / 2   # from the × to the tab's right end, so its middle is where the last dot has its middle
const CLOSE_GAP = 8px   # between the tab's words and the ×
const CLOSE_ROOM = CLOSE_GAP + CLOSE_W + CLOSE_RIGHT   # how much of the tab's right end the × has

"The mark on the row of a tab that shows its ×: the row draws nothing in the `CLOSE_ROOM` at its right end"
struct CloseCut <: UI end
draw_enter(ctx, ui::ConcreteRect, ::CloseCut) = begin
  Skia.sk_canvas_save(ctx)
  f(x) = Float32(num(x))
  r = Ref(Skia.sk_rect_t(f(ui.left), f(ui.top), f(ui.left + ui.width - CLOSE_ROOM), f(ui.top + ui.height)))
  Skia.sk_canvas_clip_rect_with_operation(ctx, r, Skia.SK_CLIP_OP_INTERSECT, false)
  Some(nothing)
end
draw_exit(ctx, ui::ConcreteRect, ::CloseCut, ::Some) = (Skia.sk_canvas_restore(ctx); nothing)

"""
What the line under the name of the tab of `path` says, `words`: the folder
that its file is in, or the site of a page from a web server. A kind of folder
can say something else there, like how many emails an inbox holds: see
`tab_words`. The tab of a repository's top folder has the repository's
`branch` after it, so a long branch loses its end and doesn't push the tab's
name out: see `tab_branch`. The counts of a file's changed lines are on the
name's line: see `tab_tally`. In the tab of the file that shows, `folder` is
the name of the folder that opens the folder's files: see `TabFiles`. `gone`
says how far the words have moved down into the path over those files: see
`place_moves`. While they move, a copy of them moves and these don't show, and
once they're there, the line is only the branch. A new tab has no line, so its
name is in the middle.
"""
const TAB_LINE_PAD = 4px   # over and under the folder's name under a tab's name

tab_line(e, path, words, folder=nothing; branch=nothing, gone=0.0) = begin
  isempty(path) && return ()
  # The words have the same room in every tab, so the name over them is in the same place
  place = folder === nothing ? Box(padding(0px, TAB_LINE_PAD), name="Tab place", label(words, 12px, color=colours.faint)) : (folder.words = words; folder)
  b = branch === nothing ? nothing :
    Row(Alignment.Center, child_gap=3px, Icon("git", size=10px, color=colours.faint), Box(label(branch.name, 12px, color=colours.faint)))
  gone >= 1 && return b === nothing ? () : (Row(Alignment.Center, name="Tab branch", b),)
  gone > 0 && (place = Box(opacity=0.0, place))
  b === nothing && return (place,)
  # The branch moves left into the room that the words leave, so it's where it stays once they've gone
  gone > 0 && (b.offset_x = -(measure(Face(SANS, "", 12px, colours.faint, false), words) + 6px) * gone)
  (Row(Alignment.Center, child_gap=6px, name="Tab branch", place, b),)
end

"""
What the line under the name of the tab of `path` says, and true when that's
where the file is: the folder that it's in, or the site of a page from a web
server. It's false for what the kind of a folder says: see `tab_summary`.
"""
tab_words(e, path; @nospecialize(obj=missing)) = begin
  at = web_address(path)
  isempty(at) || return (Remote.trail(at)[1][1], true)
  said = obj === missing ? tab_said(e, path) : (obj isa FSObject ? fast_tab_summary(e, obj) : nothing)
  said === nothing ? (tab_place(path), true) : (said, false)
end

"The repository's branch in the marks of a tab's file or folder, or nothing: see `tab_branch`"
tab_branch_of(marks) = begin
  for m in marks
    m isa GitBranch && return m
  end
  nothing
end

"""
The branch of the repository whose top folder is the tab's, as a `GitBranch`,
or nothing. A list of folders has it after the folder's name, and the tab has
it under the name: see `tab_line`.
"""
tab_branch(e, path) = begin
  (isempty(path) || isremote(path)) && return nothing
  o = tab_object(e, path)
  o isa FSObject ? tab_branch_of(entry_marks(e, o)) : nothing
end

"What the kind of the folder or the file at `path` says under the name of its tab, or nothing: see `tab_summary`"
tab_said(e, path) = (o = tab_object(e, path); o isa FSObject ? fast_tab_summary(e, o) : nothing)

"""
The counts after the name of the tab of a file in a git repository with
changes since the last commit: how many lines are new, in green, and how many
went, in red. Other tabs have none.
"""
tab_tally(e, path) = tab_tally(tab_tally_words(e, path))
tab_tally(words) = Tuple(Box(label(w, 12px, color=git_colour(kind), weight="Medium")) for (w, kind) in words)

const EMPTY_TALLY = Tuple{String,Symbol}[]

"The words of the counts of changed lines after the name of the tab of `path`, each with its kind of change, like (\"+12\", :added)"
tab_tally_words(e, path) = begin
  (isempty(path) || !isempty(web_address(path))) && return EMPTY_TALLY
  c = file_changes(e, path)
  c === nothing && return EMPTY_TALLY
  [(w, kind) for (n, w, kind) in ((c.added, "+$(c.added)", :added), (c.removed, "−$(c.removed)", :deleted)) if n > 0]
end

"""
How wide the line of the name of the tab `l` was in the last frame, or nothing
before its first frame. The words at the right end of the tab, like git's
letter, say how much room the line has, and they're laid out after the name is
made. So when the room changes, the window draws again, to fit the name to it.
"""
name_room(e, l) = begin
  r = rect(l)
  r === nothing && return nothing
  line = find_drawn(r, "Tab words")
  line === nothing && return nothing
  line.width == l.room || redraw_in!(e, 0)
  l.room = line.width
end

"The rectangle of the box called `called` in the rectangle `r`, as the last frame laid them out, or nothing"
find_drawn(r, called) = begin
  hasproperty(r, :from) && hasproperty(r.from, :name) && r.from.name == called && return r
  hasproperty(r, :children) || return nothing
  for c in r.children
    found = find_drawn(c, called)
    found === nothing || return found
  end
  nothing
end

"""
`name` with a … in the place of letters from its middle, so that it's no wider
than `wide` in `face`, as the Finder shortens a long name. Its first and last
letters stay, so the end of a file's name, like .md, still shows. It's all of
`name` when it fits.
"""
squeezed(name, face, wide) = begin
  measure(face, name) <= wide && return name
  cs = collect(name)
  length(cs) <= 3 && return name
  cut(n) = String(cs[1:cld(n, 2)]) * "…" * String(cs[end-fld(n, 2)+1:end])
  # The most letters that fit with the … between them
  lo, hi = 2, length(cs) - 1
  while lo < hi
    mid = (lo + hi + 1) ÷ 2
    measure(face, cut(mid)) <= wide ? (lo = mid) : (hi = mid - 1)
  end
  cut(lo)
end

"""
Where the file at `path` is, in a few words: its folder, from the folder that
holds its repository, like Ladder/docs, or from the home folder, like ~/Notes
"""
const TAB_PLACE_CACHE = Dict{String,String}()

tab_place(path) = begin
  dir = dirname(path)
  hit = get(TAB_PLACE_CACHE, dir, nothing)
  hit !== nothing && return hit
  length(TAB_PLACE_CACHE) >= 512 && empty!(TAB_PLACE_CACHE)
  root = git_top(dir)
  res = if !isempty(root)
    relpath(dir, dirname(root))
  else
    home = homedir()
    dir == home || startswith(dir, home * "/") ? "~" * dir[length(home)+1:end] : dir
  end
  TAB_PLACE_CACHE[dir] = res
  res
end

"""
The dots at the end of the tab of the file at `path`, as the sidebar's tree
has them: one in the colour of the Nudge button for a page that an agent
waits for, and a grey one for changes that aren't saved.
"""
tab_dots(e, path) = begin
  awaited = !isempty(path) && !isremote(path) && ismarkdown(path) && !isempty(agents(e, path))
  changed = haskey(e.buffers, path) && dirty(e.buffers[path])
  ((awaited ? (Box(width(6px), height(6px), radius(3px), background(colours.accent), name="Dot"),) : ())...,
   (changed ? (Box(width(6px), height(6px), radius(3px), background(colours.dim), name="Dot"),) : ())...)
end

"True when the tabs show the keys that show them: while ⌘ is held by itself, from the moment it goes down"
tab_keys_shown(e) = (w = window_of(e); w !== nothing && only_held(w, Keys.cmd))

"The keys that show the tab `t`, like ⌘1, while the tabs show their keys, or \"\""
tab_keys(e, t) = state_of(e, TabsState).keys_shown ? tab_key(e, t) : ""

"The keys that show the tab `t`, like ⌘1, or \"\" for a tab after the ninth"
tab_key(e, t) = begin
  n = findfirst(o -> o === t, tabs(e))
  n === nothing || n > 9 ? "" : String(strip(hint(e, Symbol(:tab_, n))))
end

"Cached `object(e, path)` for open tabs so sidebar redraws don't walk from `/` with `FS.get` every frame"
tab_object(e, path::AbstractString) = begin
  haskey(e.entries, path) && return e.entries[path]
  cache = get!(() -> Dict{String,Tuple{Float64,Any}}(), e.nodes, :tab_objects)::Dict{String,Tuple{Float64,Any}}
  now = time()
  hit = get(cache, path, nothing)
  hit !== nothing && now - hit[1] < 2.0 && return hit[2]
  o = try object(e, path) catch; nothing end
  length(cache) > 128 && empty!(cache)
  cache[String(path)] = Tuple{Float64,Any}((now, o))
  o
end

"""
What the tab of the file at `path` shows of the file's state, after its name,
as the sidebar's tree shows it: git's letter for a file with changes, like M
or U. A terminal's tab has a ring that turns while its shell runs a command,
and none while the shell waits for one. A tab with an agent shows what the
agent does: a ring that turns while it works, or while agents that it started
work for it, a question mark while it waits
for you to answer it, and a tick when it has done. The dots come after these:
see `tab_dots`.
"""
tab_marks(e, path; @nospecialize(marks=missing), tab=tab_at(e, path)) = begin
  isempty(path) && return Any[]
  remote = isremote(path)
  talk = remote ? nothing : get(e.nodes, (:chat, path), nothing)   # the agent of a session's own file
  state = tab_agent_state(tab === nothing ? nothing : tab.agent, talk)
  v = remote ? nothing : get(e.nodes, (:term, path), nothing)
  working = state == :working || (v !== nothing && Terms.busy(v))
  mark = working ? ("Working", Spinner(size=11px)) :
         state == :asking ? ("Asking", Icon("question-circle", size=12px, color=colours.accent)) :
         state == :done ? ("Done", Icon("check-lg", size=13px, color=colours.string)) : nothing
  emarks = marks === missing ? ((o = remote ? nothing : tab_object(e, path); o isa FSObject ? entry_marks(e, o) : ())) : marks
  # The branch of a repository's top folder is on the line under the name instead: see `tab_line`
  out = Any[]
  for m in emarks
    m isa GitBranch || push!(out, m)
  end
  mark === nothing || push!(out, Box(fixed(18px), height(18px), Alignment.Center, justify=Alignment.Center, name=mark[1], mark[2]))
  out
end

"""
What the agents of the panes `panes` do, as one tab shows it: see
`agent_state`. A tab can have two agents, its own and the session of its
`.chat` file. Then it shows the one that needs you most: a question before
work, and work before a finished turn.
"""
tab_agent_state(panes...) = begin
  states = [agent_state(p.session) for p in panes if p isa AgentPane && p.session !== nothing]
  for state in (:asking, :working, :done)
    state in states && return state
  end
  :none
end

# A click with the middle button closes a tab, as it does in a web browser
onkey(l::TabLabel, ::KeyPress{Keys.mouse_middle}) = (close_tab!(editor(l), l.tab); handled)

describe(c::TabClose) =
  Box(fixed(CLOSE_W), height(CLOSE_W), radius(4px), Alignment.Center, justify=Alignment.Center, name="Close",
      background(ishovered(c) ? colours.active : clear),
    Icon("x-lg", size=10px, color=ishovered(c) ? colours.ink : colours.dim))

cursor(::TabClose) = :hand
onkey(c::TabClose, ::KeyPress{Keys.mouse_left}) = (close_tab!(editor(c), c.tab); handled)

"""
The file's menu, for a right-click on its tab. It has no Rename, since the
name of the file that's renamed is a text field in the sidebar's tree, and
the file may not be in the folder that the tree lists. A page from a web server has no menu.
"""
tab_menu!(e, w, path) = begin
  (isremote(path) || !ispath(path)) && return nothing
  file_menu!(e, w, path, items=filter(!=("Rename"), file_menu(path)))
end

"""
Make the tabs' list hold a row for each tab, and shade the tab of the file
that shows. Tabs whose files have gone close, once a second.
"""
fill_tabs!(e, tree) = begin
  s = state_of(e, TabsState)
  time() - s.checked > 1 && (drop_gone_tabs!(e); s.checked = time())
  rows = row_tabs(e)
  fits(item, t) = item isa TabItem && item.firstchild.tab === t && item.firstchild.path == tab_path(t)
  items = collect(tree.children)
  if length(items) != length(rows) || !all(k -> fits(items[k], rows[k]), eachindex(rows))
    foreach(detach!, items)
    for t in rows
      k = findfirst(item -> fits(item, t), items)
      add_child!(tree, k === nothing ? TabItem(TabLabel(path=tab_path(t), tab=t)) : items[k])
    end
  end
  focused = nothing
  for (k, item) in enumerate(tree.children)
    item.firstchild.row = k
    tab_shows(e, item.firstchild) && (focused = item)
  end
  tree.focused = focused
  find_twins!(e)
  tree
end

"Keep the names that the tabs of two different files have, so `tab_folder` can tell them apart"
find_twins!(e, rows=tab_rows(e)) = begin
  s = state_of(e, TabsState)
  s.twins_paths == rows && return s.twins
  empty!(s.twins)
  seen = Set{String}()
  for p in unique(rows)
    isempty(p) && continue
    n = tab_name(p)
    n in seen ? push!(s.twins, n) : push!(seen, n)
  end
  s.twins_paths = copy(rows)
  s.twins
end

"""
Give the Scroll `s` a place of its own. A Scroll with none takes the place that
its node keeps for the Scroll that it made at that point in the frame, so the
tabs' scroll, which shows only while there are many tabs, would take the
place of the folder's files.
"""
own_scroll!(s) = (getfield(s, :state) === nothing && (s.offset = 0px); s)

"The most of the sidebar's height that the tabs take, as a part of the window's height. More tabs scroll."
const TABS_MOST = 0.45

const TAB_LIST_X = 8px   # between the sidebar's edges and its tabs' rows

"""
How much room the top bar keeps over the sidebar's list: as much as it keeps
over a page that isn't in agent mode. Agent mode's bar is lower, but the tabs
stay where they are while its page shows, so they don't jump as you go between
a tab in agent mode and one that isn't. A bar that hides keeps none. (In agent
mode, the bar keeps its own height over the page while it shows, and a little
less while it hides.)
"""
side_top(e) = agent_shows(e) ? (above_page(e) == bar_height(e) ? TOPBAR_H : 0px) : above_page(e)

"""
The list of the tabs, with room at its sides for the edge of a tab's card (see
`TAB_CARD_EDGE`), over the cutout's colour (see "the cutout slides")
"""
tabs_column(e, tree, pad) = begin
  under = Box(width(grow=grow), height(grow=grow))
  under.from = TabCutout(e)
  Stack(width(grow=grow), Alignment.Start, under,
        Column(width(grow=grow), Alignment.Start, padding(pad, TAB_LIST_X - TAB_CARD_EDGE, pad, TAB_LIST_X - TAB_CARD_EDGE),
               with_theme(() -> describe!(tree), panel_theme())))
end

"""
The tabs at the top of the sidebar, with a line under them, or nothing when no
tab is open. When they need more room than `TABS_MOST` of the window, they
scroll, and the tab of the file that shows comes into sight when another file
shows. While the tab of the file that shows holds the folder's files, the tabs
have the whole sidebar, and scroll when they need more room than that.
"""
tab_list(e) = begin
  rows = row_tabs(e)
  isempty(rows) && return ()
  state_of(e, TabsState).keys_shown = tab_keys_shown(e)
  tree = fill_tabs!(e, tab_tree(e))
  slide_cutout!(e, rows)
  high = TAB_H
  pad = 8px
  scroll = node!(() -> own_scroll!(Scroll(width(grow=grow), height(grow=grow))), e, :tabs_scroll)
  if tab_holds_files(e)
    ts = state_of(e, TabsState)
    # The list of files scrolls with the tabs: see `files_scroll`
    e.nodes[:files_in] = (scroll=scroll, first=tree, gap=pad)
    on = active_tab(e)
    at = findfirst(t -> t === on, rows)
    if ts.shown != e.buf.path
      scroll.viewport > 0px ? (scroll_into_view!(scroll, high * (at - 1), high * at + 2pad); ts.shown = e.buf.path) :
                              redraw_in!(e, 0)
    end
    if !ts.files && files_open(e) == 0 && !files_sliding(e) && length(rows) > 16
      view_h = scroll.viewport > 0px ? scroll.viewport : window_size(e)[2] - side_top(e)
      lo = clamp(floor(Int, (num(scroll.offset) - num(pad)) / num(high)) - 1, 1, length(rows))
      hi = clamp(ceil(Int, (num(scroll.offset) + num(view_h) - num(pad)) / num(high)) + 2, lo, length(rows))
      ts.visible_range = lo:hi
    else
      ts.visible_range = 1:0
    end
    list = tabs_column(e, tree, pad)
    return (Box(width(grow=grow), height(grow=grow), Alignment.Start, name="Tabs", reuse!(scroll, list)),)
  end
  delete!(e.nodes, :files_in)
  needs = high * length(rows) + 2pad + 1px   # with the line under the tabs, which takes room in their box
  room = max(high + 2pad, (window_size(e)[2] - side_top(e)) * TABS_MOST)
  on = active_tab(e)
  at = findfirst(t -> t === on, rows)
  if needs > room && at !== nothing && state_of(e, TabsState).shown != e.buf.path
    # The scroll knows how tall it is once it has been laid out, so a scroll that's new waits a frame
    if scroll.viewport > 0px
      scroll_into_view!(scroll, high * (at - 1), high * at + 2pad)   # with the room above the tab and under it
      state_of(e, TabsState).shown = e.buf.path
    else
      redraw_in!(e, 0)
    end
  end
  if needs > room && length(rows) > 16
    view_h = scroll.viewport > 0px ? scroll.viewport : room
    lo = clamp(floor(Int, (num(scroll.offset) - num(pad)) / num(high)) - 1, 1, length(rows))
    hi = clamp(ceil(Int, (num(scroll.offset) + num(view_h) - num(pad)) / num(high)) + 2, lo, length(rows))
    state_of(e, TabsState).visible_range = lo:hi
  else
    state_of(e, TabsState).visible_range = 1:0
  end
  list = tabs_column(e, tree, pad)
  (Box(width(grow=grow), height(min(needs, room)), Alignment.Start, name="Tabs", border(1px, :solid, colours.line)[:bottom],
       needs > room ? reuse!(scroll, list) : list),)
end

# --- the tabs in a list that drops down ------------------------------------------------------
#
# ⌥Tab drops a list of all the tabs down from the top left of the window,
# under the button that shows the sidebar, whether the sidebar shows or not.
# It's a quick way to go to another tab. Each row has a tab's name and its
# keys, like ⌘1, over a picture of the page that the tab shows, as it looked
# when it last showed: `keep_preview!` takes it as the page leaves. A tab that
# hasn't shown since Ladder opened has its icon in the picture's place. The
# name of the file that shows is bold. The shaded row is the one that Return
# shows: it starts at the tab of the file that shows. Tab, or ↓, shades the
# next row, and ⇧Tab, or ↑, the one before, round from one end to the other,
# with ⌥ held or not. A click on a row shows its tab. Esc, a click outside the
# list, or any other key closes it, and that key goes on to the page.

"The list of all the tabs that ⌥Tab drops down"
@def mutable struct TabsDrop <: SemanticUI
  top::px = 0px      # where the list's top is in the window
  shown::Union{Nothing,Tab} = nothing   # the tab of the shaded row, when it was last scrolled into sight
end

"A tab's row in the list that ⌥Tab drops down"
@def mutable struct PreviewItem <: Tree.TreeItem end

"What a tab's row in the list that ⌥Tab drops down shows: its name and its keys, over a picture of its page"
@def mutable struct TabPreview <: SemanticUI
  path::String = ""
  tab::Union{Nothing,Tab} = nothing
end

PreviewItem(t::TabPreview) = (item = PreviewItem(); add_child!(item, t); item)

"The pages that have a picture for the list that ⌥Tab drops down, by their paths"
@def mutable struct TabPreviews
  kept::Set{String} = Set{String}()
  laid::String = ""   # the page that the window's last frame drew
end

"Note the page that the window of `e` draws in this frame, so its picture goes to its own tab: see `keep_preview!`"
page_drawn!(e) = (PAINTING_PICTURE[] || (state_of(e, TabPreviews).laid = e.buf.path); nothing)

"The rows of the list that ⌥Tab drops down: a tree of its own"
drop_tree(e) = node!(() -> Tree.ListTree(guides=false, frame=false, arrows=false, onchoose=item -> drop_chosen!(e, item.firstchild.tab)), e, :tabs_drop_tree)

"True while the window `w` shows the list of tabs that ⌥Tab drops down"
tabs_dropped(w) = any(p -> p.key == :tabs_drop, popups(w))

const DROP_X = 6px          # between the window's left edge and the list
const DROP_GAP = 4px        # between the bottom of the sidebar's button and the list
const DROP_PAD = 6px        # round the rows, inside the list's edge
const DROP_UNDER = 24px     # the least room that the window keeps under the list
const PREVIEW_PAD = 8px     # round a row's name and picture, inside its shading
const PREVIEW_NAME = 18px   # how tall the line of a row's name is
const PREVIEW_GAP = 6px     # between that line and the picture
const PREVIEW_NONE = 0.6    # how tall the place of a picture that isn't there is, for its width
const PREVIEW_PX = 480      # how many pixels wide a picture is: about twice as wide as it shows, for a Retina screen
const PREVIEW_SHAPE = 1.6   # the least width of a picture for its height: a taller page shows its top

"How wide the list that ⌥Tab drops down is: as wide as the sidebar, but for a gap at each side"
drop_w(e) = panel_w(e) - 2DROP_X

"How wide a picture in the list is"
preview_w(e) = drop_w(e) - 2px - 2DROP_PAD - 2PREVIEW_PAD

"The name of the picture of the page at `path`, as UI.jl keeps it"
preview_key(path) = "tab preview " * path

"How tall the picture of the page at `path` is in the list, or the place of one that isn't there"
preview_h(e, path) = (k = preview_key(path); preview_w(e) * (has_image(k) ? 1 / image_aspect(k) : PREVIEW_NONE))

"How tall the row of the tab of `path` is in the list"
preview_row_h(e, path) = 2PREVIEW_PAD + PREVIEW_NAME + PREVIEW_GAP + preview_h(e, path)

"""
Keep a picture of the page of `e` as the window showed it in the last frame,
under the top bar and beside the sidebar, for its tab's row in the list that
⌥Tab drops down. A page whose part of the window is taller than 10/16 of its
width keeps the top of it. Only a page with a tab gets one.
"""
keep_preview!(e) = begin
  path = e.buf.path
  w = window_of(e)
  (w === nothing || isempty(path) || !has_tab(e, path) || state_of(e, TabPreviews).laid != path) && return nothing
  laid = scene(w)
  laid === nothing && return nothing
  # Lines went from the page since that frame, so what it laid out no longer fits them. The picture from before stays.
  any(it -> it.last > length(e.buf.lines), e.layout) && return nothing
  left, room = page_span(e)
  top = above_page(e)
  high = min(window_size(e)[2] - top, room / PREVIEW_SHAPE)
  (room <= 0px || high <= 0px) && return nothing
  k = PREVIEW_PX / num(room)
  pw, ph = PREVIEW_PX, max(1, round(Int, num(high) * k))
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_OPAQUE, pw, ph))
  image = C_NULL
  GC.@preserve info begin
    surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    surface == C_NULL && return nothing
    canvas = Skia.sk_surface_get_canvas(surface)
    Skia.sk_canvas_scale(canvas, Float32(k), Float32(k))
    Skia.sk_canvas_translate(canvas, Float32(-num(left)), Float32(-num(top)))
    # The window as it was laid out, without its popups. What waits for the window's next frame doesn't take this one: see `look_drawn!`.
    PAINTING_PICTURE[] = true
    try
      draw(canvas, w.size, laid)
    finally
      PAINTING_PICTURE[] = false
    end
    image = Skia.sk_surface_make_image_snapshot(surface)
    Skia.sk_surface_unref(surface)
  end
  image == C_NULL && return nothing
  key = preview_key(path)
  forget_image!(key)
  uim = parentmodule(register_image)
  uim._images[key] = uim.ImageSource(image, pw, ph)
  push!(state_of(e, TabPreviews).kept, path)
  nothing
end

"""
Drop the list of all the tabs down from the top left of the window of `e`, or
close it. The page that shows gets a new picture first. The row of the file
that shows is shaded. A window with no tabs has no list.
"""
drop_tabs!(e) = begin
  e = top_editor(e)
  w = window_of(e)
  (w === nothing || isempty(tabs(e))) && return nothing
  tabs_dropped(w) && return close_popup!(w, :tabs_drop)
  keep_preview!(e)
  tree = fill_drop!(e, drop_tree(e))
  rows = collect(tree.children)
  tree.focused = rows[something(findfirst(item -> tab_shows(e, item.firstchild), rows), 1)]
  b = get(e.nodes, :panel, nothing)   # the top bar's button that shows the sidebar
  r = b === nothing ? nothing : rect(b)
  top = r === nothing ? above_page(e) + DROP_GAP : r.top + r.height + DROP_GAP
  d = node!(TabsDrop, e, :tabs_drop)
  d.top, d.shown = top, nothing
  popup!(w, d, anchor=(DROP_X, top, 0px, 0px), placement=:below, width=drop_w(e), key=:tabs_drop)
  nothing
end

"""
Make the rows of the list that ⌥Tab drops down match the tabs. The shaded row
stays on its tab while that tab is there. The pictures of tabs that closed go.
"""
fill_drop!(e, tree) = begin
  ts = tabs(e)
  paths = tab_paths(e)
  kept = state_of(e, TabPreviews).kept
  for p in collect(kept)
    p in paths || (forget_image!(preview_key(p)); delete!(kept, p))
  end
  fits(item, t) = item.firstchild.tab === t && item.firstchild.path == tab_path(t)
  items = collect(tree.children)
  length(items) == length(ts) && all(k -> fits(items[k], ts[k]), eachindex(ts)) && return tree
  was = tree.focused === nothing ? active_tab(e) : tree.focused.firstchild.tab
  foreach(detach!, items)
  for t in ts
    k = findfirst(item -> fits(item, t), items)
    add_child!(tree, k === nothing ? PreviewItem(TabPreview(path=tab_path(t), tab=t)) : items[k])
  end
  rows = collect(tree.children)
  at = something(findfirst(item -> item.firstchild.tab === was, rows), findfirst(item -> tab_shows(e, item.firstchild), rows), 1)
  tree.focused = isempty(rows) ? nothing : rows[at]
  tree
end

"Close the list that ⌥Tab dropped down, and show the tab `t`"
drop_chosen!(e, t) = begin
  w = window_of(e)
  w === nothing || close_popup!(w, :tabs_drop)
  choose_tab!(e, t)
end

"Shade the row `by` rows on from the shaded one, round from one end of the list to the other"
drop_step!(e, by) = begin
  tree = drop_tree(e)
  rows = collect(tree.children)
  isempty(rows) && return
  at = something(findfirst(item -> item === tree.focused, rows), 1)
  tree.focused = rows[mod1(at + by, length(rows))]
  nothing
end

# The list shades the row that Return shows, and the row that the mouse is over
Tree.describe_item(item::PreviewItem, tree::Tree.ListTree) = begin
  row = Column(width(grow=grow), Alignment.Start, padding(PREVIEW_PAD), radius(8px),
               background(item === tree.focused ? colours.active : Tree.hovered(item) ? colours.hover : clear),
               describe!(item.firstchild))
  row.from = item
  row
end

"The icon of the tab of `path`: its file's, a folder's, a web page's globe, or a + for a new tab"
tab_icon(e, path) = isempty(path) ? "plus-lg" : !isempty(web_address(path)) ? "globe" :
                    (o = tab_object(e, path); o isa FS.AbstractDirectory ? entry_icon(o) : file_icon(path))

describe(t::TabPreview) = begin
  e = editor(t)
  shows = tab_shows(e, t)
  keys = tab_key(e, t.tab)
  key = preview_key(t.path)
  wide, high = preview_w(e), preview_h(e, t.path)
  picture = has_image(key) ?
    Image(key, fixed(wide), height(high), radius(4px), border(1px, :solid, colours.line), name="Preview") :
    Box(fixed(wide), height(high), radius(4px), border(1px, :solid, colours.line), background(colours.bg), Alignment.Center,
        justify=Alignment.Center, name="No preview", Icon(tab_icon(e, t.path), size=28px, color=colours.faint))
  head = Row(width(grow=grow), height(PREVIEW_NAME), Alignment.Center, child_gap=6px, clip=true,
    Icon(tab_icon(e, t.path), size=14px, color=shows ? colours.ink : colours.dim),
    Box(width(grow=grow), clip_x=true, label(tab_name(t.path), 13px, color=colours.ink, weight=shows ? "Semibold" : "")))
  with_children!(head, tab_dots(e, t.path))
  isempty(keys) || with_children!(head, (Box(name="Keys", label(keys, 12px, color=colours.dim)),))
  Column(width(grow=grow), Alignment.Start, child_gap=PREVIEW_GAP, head, picture)
end

describe(d::TabsDrop) = begin
  e = editor(d)
  tree = fill_drop!(e, drop_tree(e))
  rows = collect(tree.children)
  list = Column(width(grow=grow), Alignment.Start, padding(DROP_PAD), with_theme(() -> describe!(tree), panel_theme()))
  highs = [preview_row_h(e, item.firstchild.path) for item in rows]
  needs = sum(highs; init=0px) + 2DROP_PAD
  room = max((isempty(highs) ? 0px : highs[1]) + 2DROP_PAD, window_size(e)[2] - d.top - DROP_UNDER)
  if needs > room
    # Too many tabs for the window scroll, and the shaded row comes into sight as the keys move it
    scroll = node!(() -> own_scroll!(Scroll(width(grow=grow), height(grow=grow))), e, :tabs_drop_scroll)
    at = something(findfirst(item -> item === tree.focused, rows), 1)
    picked = tree.focused === nothing ? nothing : tree.focused.firstchild.tab
    if d.shown !== picked
      above = sum(highs[1:at-1]; init=0px)
      scroll.viewport > 0px ? (scroll_into_view!(scroll, above, above + highs[at] + 2DROP_PAD); d.shown = picked) : redraw_in!(e, 0)
    end
    list = Box(width(grow=grow), height(room), reuse!(scroll, list))
  end
  Column(width(grow=grow), Alignment.Start, radius(10px), background(colours.panel), border(1px, :solid, colours.line), clip=true,
         shadow(0, 4, 18, RGBA(0, 0, 0, theme_shown(e) == :night ? 0.5 : 0.14)), name="Tabs list", list)
end

# The list takes the keys that go from row to row before the page does. Esc closes it, as it closes any popup.
onkey(d::TabsDrop, ev::KeyPress{K}) where K = tabs_drop_key!(d, ev.window, K)

tabs_drop_key!(d::TabsDrop, w, K::Keys) = begin
  e = editor(d)
  K in (Keys.shft, Keys.opt, Keys.cmd, Keys.ctrl, Keys.mouse_left, Keys.mouse_right, Keys.mouse_middle, Keys.escape) && return nothing
  held = held_keys(w)
  tab_mod = Sys.isapple() ? Keys.opt : Keys.ctrl
  free = held in (Keys(0), tab_mod)   # ⌥ (or Ctrl on Windows) may still be down from the shortcut that dropped the list
  if K == Keys.tab && held in (Keys(0), tab_mod, Keys.shft, tab_mod | Keys.shft)
    drop_step!(e, Keys.shft in held ? -1 : 1)
  elseif (K == Keys.down || K == Keys.up) && free
    drop_step!(e, K == Keys.down ? 1 : -1)
  elseif K == Keys.enter && free
    tree = drop_tree(e)
    tree.focused === nothing || drop_chosen!(e, tree.focused.firstchild.tab)
  else
    # Any other key closes the list, and goes on to the page
    close_popup!(w, :tabs_drop)
    return nothing
  end
  redraw_in!(e, 0)
  handled
end

"Show the sidebar, if it's hidden, and give its list of files the keyboard. The tab of the file that shows opens to show the list."
focus_panel!(e) = begin
  e.panel || toggle_panel!(e)
  tab_holds_files(e) && !state_of(e, TabsState).files && toggle_tab_files!(e)
  focus(file_tree(e))
end

"""
The sidebar keeps its width as it slides in and out from the left edge of the
window, so only its right part shows while it's partly out. It holds the tabs
of the files that are open. The tab of the file that shows holds the folder's
files and its path: see `TabFiles`. While no tab is the file that shows, the
folder's files are under the tabs, with no path over them. In agent mode it's dark, on the window's glass, as the
agent's pane beside it is, with a line between the two that goes round the tab of the file that shows, as the line
beside the page does.
"""
sidebar_inputs(s::Sidebar, e) = begin
  (!e.panel || opened(e) < 1 || sliding(e) || files_sliding(e) || agent_shows(e) || haskey(e.nodes, (:html, e.buf.path)) || new_tab(e)) && return nothing
  files_listed(e) || return nothing
  w = window_of(s)
  wide = panel_w(e)
  tree = get(e.nodes, :tab_tree, nothing)
  ftree = get(e.nodes, :tree, nothing)
  if w !== nothing
    # `tab_tree` and `file_tree` are owned by `e` rather than `s`, so `ishovered(s)` is false while the pointer is on a row.
    (ishovered(s) || (tree !== nothing && ishovered(tree)) || (ftree !== nothing && ishovered(ftree))) && return nothing
    (w.focus === ftree || w.focus === tree || w.focus === get(e.nodes, :renamer, nothing)) && return nothing
  end
  ts = state_of(e, TabsState)
  (ts.cut_from !== nothing || ts.files) && return nothing
  b = e.buf
  holds = tab_holds_files(e)
  (holds || length(ts.open) > 0) && ts.shown != b.path && return nothing
  tabs_h = hash(objectid(ts.on), UInt(length(ts.open)))
  @inbounds for t in ts.open
    t.agent === nothing || return nothing
    tabs_h = hash(tab_path(t), tabs_h)
  end
  tscroll = get(e.nodes, :tabs_scroll, nothing)
  tscroll_key = tscroll === nothing ? (0px, 0px) : (tscroll.offset, tscroll.viewport)
  h = hash((wide, window_size(e)[2], above_page(e), e.hidden, e.theme, e.look, b.path, b.view))
  h = hash((holds, tab_keys_shown(e), tabs_h, ts.shown, tscroll_key, e.folder, objectid(e.listed), length(e.listed)), h)
  h = hash((e.files_scroll.offset, e.files_scroll.viewport, colours.panel, colours.bg, colours.ink, colours.dim), h)
  hash((colours.faint, colours.line, colours.accent, colours.hover), h)
end

inputs(s::Sidebar) = begin
  e = editor(s)
  key = sidebar_inputs(s, e)
  tree = get(e.nodes, :tab_tree, nothing)
  tree === nothing || (tree.memo_key = key)
  key
end

refresh_enter(s::Sidebar) = agent_shows(editor(s)) ? Some(over_colours!(PANE_COLOURS)) : nothing
refresh_exit(s::Sidebar, saved::Some) = (over_colours!(something(saved)); nothing)
draw_enter(ctx, ui::ConcreteRect, s::Sidebar) = agent_shows(editor(s)) ? Some(over_colours!(PANE_COLOURS)) : nothing
draw_exit(ctx, ui::ConcreteRect, s::Sidebar, saved::Some) = (over_colours!(something(saved)); nothing)

describe(s::Sidebar) = (dark = agent_shows(editor(s)); with_pane_colours(() -> sidebar_view(s, dark), dark))

sidebar_view(s::Sidebar, dark::Bool) = begin
  e = editor(s)
  wide = panel_w(e)
  shows = wide * opened(e)
  own_scroll!(e.files_scroll)   # the tabs' scroll comes and goes over it
  tabs = tab_list(e)   # the files that are open
  # The tab of the file that shows holds the folder's files. Else they're under the tabs.
  folder = tab_holds_files(e) ? () : begin
    # A folder shows as a tree of its files, unless code from the startup page lists it another way, as a folder of emails is listed
    own = (d = directory(e); d === nothing ? (list=nothing, bar=nothing) : fast_folder_view(e, d))
    list = own.list === nothing ? Column(width(grow=grow), Alignment.Start, padding(0px, 8px, 12px, 8px),
      with_theme(() -> file_tree_view(e), panel_theme())) : own.list
    ((own.bar === nothing ? () : (own.bar,))...,
     reuse!(e.files_scroll, list))
  end
  Row(fixed(shows), height(grow=grow), Alignment.Start, clip=true,
    # The sidebar draws the line at its right edge, so the line can go round the tab of the file that shows
    Column(fixed(wide), height(grow=grow), Alignment.Start, background(dark ? clear : colours.panel), name="Files",
           offset_x=shows - wide,
      # Under the top bar.
      Box(width(grow=grow), height(max(side_top(e), SIDE_GAP))),
      tabs...,
      folder...))
end

"""
The side menu of the window while it's about `o`: a node. Ladder's own is its
sidebar. A kind of folder has a method of this to have a side menu of its own
in the sidebar's place: `side_menu(e, d)` for the folder, and
`side_menu(e, d, o)` for each thing `o` that it holds. Ladder's sidebar isn't
there then: nothing of it shows, not its colour, its line, its tabs or its
list. So the kind's menu draws all of itself, on the page's colour.

The kind's menu has the sidebar's room. It's as wide as the sidebar, which you
drag, and it runs from the top of the window to the bottom, so the window's
buttons and the left end of the top bar lie over its top: `above_page(e)` is
how tall that part is. It slides in and out as the sidebar does.

A kind's menu can have a compact form, which stays while the sidebar is
closed: a method of `compact_width` for the menu's node says how wide that is.
The menu then never slides out. It narrows to that width, and it's laid out as
wide as it shows. While the sidebar is closed, `e.panel` is false, and the
menu draws its compact form. Such a menu is always there, so the top bar's own
button that shows and hides the sidebar goes. A method of `side_button` for the
menu's node gives a button of the menu's own for that place.
"""
side_menu(e, @nospecialize(o)) =
  hook_is_default(SIDE_MENU_3, side_menu, typeof(e), typeof(o.parent), typeof(o)) ? node!(Sidebar, e, :sidebar) : Base.invokelatest(side_menu, e, o.parent, o)
side_menu(e, ::Nothing) = side_menu(e, nothing, nothing)
side_menu(e, @nospecialize(d), @nospecialize(o)) = node!(Sidebar, e, :sidebar)

"""
How wide the side menu `menu` stays while the sidebar is closed: its compact
form, like a rail of icons. 0px is a menu that goes when the sidebar closes,
as Ladder's sidebar does. A kind of folder has a method of this for the node
that its `side_menu` gives.
"""
compact_width(menu) = 0px

"""
The button that the top bar has for the side menu `menu`, in the place of its
own button that shows and hides the sidebar: a node 30px wide at the most, or
nothing. The top bar lies over the top of the menu and takes the clicks there,
so a button in that place is the bar's to draw. It's asked only for a menu
with a compact form. Its click calls `toggle_panel!(e)`.
"""
side_button(menu) = nothing

"""
Find the side menu of the window of `e` for this frame, before anything is
laid out: the page beside it needs its width. `side_part` shows it.
"""
side_tick!(e) = begin
  wo = window_object(e)
  menu = if wo === nothing
    node!(Sidebar, e, :sidebar)
  elseif hook_is_default(SIDE_MENU_2, side_menu, typeof(e), typeof(wo))
    hook_is_default(SIDE_MENU_3, side_menu, typeof(e), typeof(wo.parent), typeof(wo)) ? node!(Sidebar, e, :sidebar) : Base.invokelatest(side_menu, e, wo.parent, wo)
  else
    Base.invokelatest(side_menu, e, wo)
  end
  own = !(menu isa Sidebar)
  window_parts(e).side_menu = menu
  state_of(e, OwnSideMenu).own = own
  least = own ? clamp(convert(px, Base.invokelatest(compact_width, menu)), 0px, panel_w(e)) : 0px
  state_of(e, OwnSideMenu).least = least
  # In agent mode the agent's pane is beside the side menu, and it gives the menu its room: see `menu_room`. While the
  # menu slides, the pane is as wide as it is beside the open menu, so its words don't wrap again in each frame.
  state_of(e, AgentMode).menu_room = !agent_shows(e) ? 0px : e.panel || sliding(e) ? panel_w(e) : least
  agent_shows(e) && sliding(e) && redraw_in!(e, 0)   # one more frame after the slide ends gives the pane its room back
  nothing
end

"How wide the side menu stays while the sidebar is closed: its compact form's width, or 0px"
side_least(e) = state_of(e, OwnSideMenu).least

"""
How wide the sidebar is now, or the side menu that a kind of folder has in its
place: all of its width while it's open, none while it's closed, or the width
of its compact form, and between the two while it slides.
"""
menu_w(e)::px = (least = side_least(e); least + (panel_w(e) - least) * opened(e))

"""
How wide all that's at the left of the page is now: the sidebar, or the side
menu that a kind of folder has in its place, and in agent mode the agent's
pane beside it.
"""
side_w(e) = menu_w(e) + (agent_shows(e) ? agent_wide(e) : 0px)

"""
What's at the left of the window of `e`: Ladder's sidebar, or the side menu
that a kind of folder has in its place, in the sidebar's room.
"""
side_part(e) = begin
  window_parts(e).side_menu === nothing && side_tick!(e)
  menu = window_parts(e).side_menu
  menu isa Sidebar && return menu
  wide, shows = panel_w(e), menu_w(e)
  # A menu with a compact form narrows to it, and is laid out as wide as it shows
  side_least(e) > 0px && return Row(fixed(shows), height(grow=grow), Alignment.Start, clip=sliding(e), name="Side menu", menu)
  # Another keeps its width while it slides, as the sidebar does. Once it's open nothing clips it, so a shadow of its own shows whole.
  Row(fixed(shows), height(grow=grow), Alignment.Start, clip=opened(e) < 1, name="Side menu",
    Column(fixed(wide), height(grow=grow), Alignment.Start, offset_x=shows - wide, menu))
end

"True when the window has a side menu that a kind of folder made, in the place of Ladder's sidebar"
own_side_menu(e) = state_of(e, OwnSideMenu).own

"True when the sidebar shows Ladder's own tree of the folder's files, and not a list or a menu that a kind of folder made"
files_listed(e) = !own_side_menu(e) && (d = directory(e); d === nothing || fast_folder_view(e, d).list === nothing)
