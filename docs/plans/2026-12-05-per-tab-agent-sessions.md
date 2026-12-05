# Per-Tab Agent Mode Sessions Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Give each open tab in agent mode its own independent `AgentPane` and `AgentSession`, backed by a first-class `Tab` struct with a typed `Union{Nothing,FSPath,URI}` path.

**Architecture:** Define `Tab` in `editor_type.jl` (exported via `base.jl`), store `Vector{Tab}` in `TabsState.open` and `Union{Nothing,Tab}` in `NewTab.tab`, and resolve `agent_pane(e)` from the active `Tab` (with `AgentMode.pane` kept only as an untabbed fallback and `AgentMode.was` storing window-widening geometry). Every tab-close site closes `Tab.agent.session` immediately, `in_tab!` and `rename!` update `Tab.path` in place so sessions follow the tab, and `session_tick!` ticks all open tabs' panes in the background.

**Tech Stack:** Julia (Kip `@use`, `Prospects.jl` `@def`, `URI.jl` `URI`/`FSPath`, `UI.jl`), existing Ladder test harness (`julia -O0 --project=. test/<name>_test.jl`). Follow `@julia` skill conventions (2-space indent, no `_` prefixes, concise one-liners).

---

### Task 1: Add `Tab`, `tab_target`, `tab_path`, and host declarations

**Files:**
- Modify: `editor_type.jl:10-36`, `editor_type.jl:860-885`
- Modify: `host.jl:34-38`, `host.jl:650-655`

**Step 1: Add `URI` and `FSPath` imports and `Tab` struct + helpers to `editor_type.jl`**

In `editor_type.jl`:
1. Add `@use "github.com/jkroso/URI.jl" URI` and `@use "github.com/jkroso/URI.jl/FSPath" FSPath` next to line 11 (`@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory`).
2. Add `Tab, tab_target, tab_path` to `export` (line 33 alongside `AgentPane`).
3. Directly after `AgentPane` (line 880), remove `was::Any = nothing` from `AgentPane` (no longer needed once `AgentMode.was` holds it — verify no other caller reads `p.was` first) and add:

```julia
"An open tab in a window: its address (`FSPath` for a local file or folder, `URI` for a web page, or `nothing` for a new tab), and its agent mode pane once created"
@def mutable struct Tab
  path::Union{Nothing,FSPath,URI} = nothing
  agent::Union{Nothing,AgentPane} = nothing
end

"The typed address for a tab: `nothing` for \"\", `URI` for an http(s) URL, or `FSPath` for a local path"
tab_target(s::AbstractString) = isempty(s) ? nothing : occursin(r"^https?://[^/\s]"i, s) ? URI(s) : FSPath(s)
tab_target(p::Union{Nothing,FSPath,URI}) = p

"The string path of a tab or its typed address, preserving a root `/` on an http(s) URI"
tab_path(::Nothing) = ""
tab_path(p::FSPath) = string(p)
tab_path(u::URI) = begin
  s = string(u)
  string(u.path) == "/" || return s
  k = findfirst(c -> c == '?' || c == '#', s)
  k === nothing ? s * "/" : s[1:prevind(s, k)] * "/" * s[k:end]
end
tab_path(t::Tab) = tab_path(t.path)

Tab(p::AbstractString; agent=nothing) = Tab(path=tab_target(p), agent=agent)
Tab(p::Union{FSPath,URI}; agent=nothing) = Tab(path=p, agent=agent)
```

**Step 2: Declare cross-module tab helpers in `host.jl`**

In `host.jl`:
1. Add `tab_at, active_tab, all_tabs, has_tab, tab_paths, clear_tabs!, close_tabs_inside!` to `export` alongside `tabs` (line 35).
2. Directly below `function tabs end` (line 651), add docstrings and declarations:
```julia
"The open tab whose address matches `path`, or nothing"
function tab_at end

"The open tab that currently shows in the window of `e`, including a ⌘T New Tab, or nothing"
function active_tab end

"Every `Tab` of the window of `e`, including a ⌘T New Tab when open"
function all_tabs end

"True when the window of `e` has an open tab for `path`"
function has_tab end

"The string paths of the open tabs of the window of `e`, in order"
function tab_paths end

"Close every tab's agent mode session and remove all tabs of the window of `e`"
function clear_tabs! end

"Close and remove every tab of the window of `e` whose local path is inside `path`"
function close_tabs_inside! end
```

**Step 3: Smoke-test `Tab`, `tab_target`, and `tab_path` via Julia**

Run:
```bash
julia -O0 --project=. -e '@use "./base" Tab tab_target tab_path FSPath URI; for s in ("/tmp/a b.md", "/tmp/a#1.md", "https://example.com/", "https://example.com/?a=1", "https://example.com", "https://example.com/p?x=1", ""); t = Tab(s); @assert tab_path(t) == s (s, t, tab_path(t)); end; println("OK")'
```
Expected: `OK`

---

### Task 2: Update `AgentMode` and pane lookup helpers in `agent/window.jl`

**Files:**
- Modify: `agent/window.jl:53-61`, `agent/window.jl:140-156`

**Step 1: Add `was` to `AgentMode` and implement `current_agent_pane`, `agent_pane`, and `agent_panes`**

In `agent/window.jl`:
1. Export `current_agent_pane` and `agent_panes` alongside `agent_pane`.
2. Update `AgentMode`:
```julia
"What a window keeps of agent mode: whether it's in it, a fallback pane when no tab shows, window geometry before agent mode, the room that the mode gives and takes, and the glass behind its panes"
@def mutable struct AgentMode
  on::Bool = false
  pane::Union{Nothing,AgentPane} = nothing                   # fallback pane while no tab shows (e.g. untabbed / no-file)
  was::Any = nothing                                         # how the window was before agent mode, to put it back
  menu_room::px = 0px
  grew::Union{Nothing,NamedTuple{(:grew, :moved)}} = nothing
  see_through::Bool = false
  glass_set::Union{Nothing,RGBA{Float64}} = nothing
end
```
3. Replace `agent_pane(e)` with:
```julia
"The agent's pane of the active tab of `e` (or the untabbed fallback), or nothing if none has been created yet"
current_agent_pane(e) = begin
  e = top_editor(e)
  t = active_tab(e)
  t !== nothing ? t.agent : state_of(e, AgentMode).pane
end

"The agent's pane of the active tab of `e` (creating it lazily). Kept on its `Tab` while the tab stays open."
agent_pane(e) = begin
  e = top_editor(e)
  t = active_tab(e)
  if t !== nothing
    t.agent === nothing && (t.agent = own!(e, AgentPane()))
    return t.agent::AgentPane
  end
  s = state_of(e, AgentMode)
  s.pane === nothing && (s.pane = own!(e, AgentPane()))
  s.pane::AgentPane
end

"Every agent mode pane currently held by the window of `e`, across all open tabs and the untabbed fallback"
agent_panes(e) = begin
  e = top_editor(e)
  out = AgentPane[]
  for t in all_tabs(e)
    t.agent isa AgentPane && push!(out, t.agent)
  end
  fallback = state_of(e, AgentMode).pane
  fallback isa AgentPane && push!(out, fallback)
  out
end
```

---

### Task 3: Migrate `window/tabs.jl` to `Vector{Tab}` and wire tab agent cleanup & busy spinner

**Files:**
- Modify: `window/tabs.jl:8`, `window/tabs.jl:29-36`, `window/tabs.jl:81-276`, `window/tabs.jl:830-945`, `window/tabs.jl:1085-1172`

**Step 1: Import `close!` from `../agent/session` and `URI` from `URI.jl`**

Line 8: `@use "../agent/session" PAINTING_PICTURE close!`
Add `@use "github.com/jkroso/URI.jl" URI` beside `FSPath`.
Export `close_tab_agent!` if useful for tests.

**Step 2: Update `TabsState`, `NewTab`, and tab lookup/lifecycle functions**

1. `TabsState.open::Vector{Tab} = Tab[]`
2. `NewTab`:
```julia
@def mutable struct NewTab
  open::Bool = false
  tab::Union{Nothing,Tab} = nothing
end
```
3. Implement `tabs`, `tab_at`, `active_tab`, `all_tabs`, `has_tab`, `tab_paths`, `close_tab_agent!`, `clear_tabs!`, `close_tabs_inside!`:
```julia
tabs(e) = state_of(e, TabsState).open
tab_at(e, path) = (target = tab_target(path); target === nothing ? nothing : (i = findfirst(t -> t.path == target, tabs(e)); i === nothing ? nothing : tabs(e)[i]))
has_tab(e, path) = tab_at(e, path) !== nothing
tab_paths(e) = String[tab_path(t) for t in tabs(e)]
active_tab(e) = (e = top_editor(e); new_tab(e) ? state_of(e, NewTab).tab : tab_at(e, e.buf.path))
all_tabs(e) = begin
  nt = state_of(e, NewTab).tab
  nt === nothing ? tabs(e) : Tab[tabs(e)...; nt]
end

"End the agent mode session of tab `t`, if it has one"
close_tab_agent!(t::Tab) = begin
  p = t.agent
  p isa AgentPane && p.session !== nothing && close!(p.session)
  t.agent = nothing
  nothing
end

clear_tabs!(e) = begin
  for t in tabs(e)
    close_tab_agent!(t)
  end
  empty!(tabs(e))
  e
end

close_tabs_inside!(e, path) = begin
  ts = tabs(e)
  for t in ts
    inside_path(tab_path(t), path) && close_tab_agent!(t)
  end
  filter!(t -> !inside_path(tab_path(t), path), ts)
  ts
end
```
4. Update `add_tab!(e)`:
   - Check `has_tab(e, path)` instead of `path in tabs(e)`.
   - For `in_tab!`: find `i = findfirst(t -> tab_path(t) == s.into, tabs(e))`, and update `tabs(e)[i].path = tab_target(path)` in place (keeping `tabs(e)[i].agent` intact!).
   - If `tabbable(path)`: if `nt = state_of(e, NewTab); nt.open && nt.tab !== nothing`, promote `nt.tab` (`nt.tab.path = tab_target(path); push!(tabs(e), nt.tab); nt.tab = nothing; nt.open = false`); else `push!(tabs(e), Tab(path))`.
5. Update `evict_closed!(e, path)`: check `has_tab(e, path)`.
6. Update `drop_gone_tabs!(e)`: iterate `Tab`s, determine gone `Tab`s via `p = tab_path(t)`, call `close_tab_agent!(t)`, `forget_preview!(e, p)`, `evict_closed!(e, p)` for each gone tab.
7. Update `tab_after_close!(e)`: find `i = findfirst(t -> tab_path(t) == e.buf.path, ts)`. When `i === nothing`, look up `j = findlast(p -> has_tab(e, p), e.back)` and return `j === nothing ? tab_path(ts[end]) : e.back[j]`. When `i !== nothing`, `closed = ts[i]; deleteat!(ts, i); close_tab_agent!(closed); forget_preview!(e, tab_path(closed)); isempty(ts) ? nothing : tab_path(ts[min(i, end)])`.
8. Update `close_tab!(e, path)`: if `path == e.buf.path`, `return (close_file!(e); nothing)`; else find matching `Tab`, remove it from `tabs(e)`, call `close_tab_agent!(t)`, `forget_preview!(e, path)`, `evict_closed!(e, path)`.
9. Update `no_new_tab!(e)` and `new_tab!(e)`:
   - `no_new_tab!(e)`: if `nt.tab !== nothing`, call `close_tab_agent!(nt.tab); nt.tab = nothing`; set `nt.open = false`.
   - `new_tab!(e)`: `nt = state_of(e, NewTab); nt.tab === nothing && (nt.tab = Tab()); nt.open = true`.
10. Update `show_tab!(e, n)`: `n <= length(tabs(e)) && choose_tab!(e, tab_path(tabs(e)[n]))`.
11. Update `tab_rows(e)`: `new_tab(e) ? [tab_paths(e); ""] : tab_paths(e)`.
12. Update `choose_tab!(e, path)`: check `has_tab(e, path)`.
13. Update `tab_key(e, path)`: `n = findfirst(t -> tab_path(t) == path, tabs(e))`.
14. Update `tab_marks(e, path)`:
```julia
tab_marks(e, path) = begin
  isempty(path) && return ()
  t = tab_at(e, path)
  pane = t === nothing ? nothing : t.agent
  agent_working = pane isa AgentPane && pane.session !== nothing && pane.session.busy
  if isremote(path)
    agent_working || return ()
    redraw_in!(e, SPIN_FRAME)
    return (Box(fixed(18px), height(18px), Alignment.Center, justify=Alignment.Center, Spinner(size=11px)),)
  end
  o = tab_object(e, path)
  v = get(e.nodes, (:term, path), nothing)
  talk = get(e.nodes, (:chat, path), nothing)   # a session's tab has the ring while its agent works
  working = (v !== nothing && Terms.busy(v)) || (talk isa AgentPane && talk.session !== nothing && talk.session.busy) || agent_working
  working && redraw_in!(e, SPIN_FRAME)   # the ring turns
  ((o isa FSObject ? entry_marks(e, o) : ())...,
   (working ? (Box(fixed(18px), height(18px), Alignment.Center, justify=Alignment.Center, Spinner(size=11px)),) : ())...)
end
```
15. Update `find_twins!(e)`: iterate `tab_path(t)` for `t in tabs(e)`.
16. Update `keep_preview!(e)`: check `!has_tab(e, path)`.
17. Update `fill_drop!(e, tree)`: use `ts = tab_paths(e)`.

---

### Task 4: Update `agent/pane.jl` for per-tab panes, background ticking, popups, and `AgentMode.was`

**Files:**
- Modify: `agent/pane.jl:902-909`, `agent/pane.jl:1149-1158`, `agent/pane.jl:1543-1560`, `agent/pane.jl:2623-2690`, `agent/pane.jl:2994`, `agent/pane.jl:3050-3056`

**Step 1: Update `drawing_agent_ready`, `commit_talk`, `end_agent_session` (`works_here`), and `chat_tick!`**

- `drawing_agent_ready(e::Editor)` (line 904): use `p = current_agent_pane(e)` instead of `state_of(e, AgentMode).pane`.
- `commit_talk(e)` (line 3053): use `p = current_agent_pane(e)` instead of `state_of(e, AgentMode).pane`.
- `works_here(e, ::Val{:end_agent_session})` (line 2689): `(p = current_agent_pane(e); agent_mode(e) && p !== nothing && p.session !== nothing)`.
- `chat_tick!(e)` (line 2994): `!has_tab(e, p.file)` instead of `!(p.file in tabs(e))`.

**Step 2: Make `slash_tick!` multi-pane safe**

Line 1152:
```julia
  if isempty(rows) || r === nothing
    if menu.open
      k === nothing || close_popup!(w, SLASH_MENU)
      menu.open = false
    end
```

**Step 3: Update `close_agent!` and `session_tick!` to cover all open tabs' panes**

```julia
"End every agent mode session of the window of `e`: the window has closed"
close_agent!(e) = begin
  for p in agent_panes(e)
    p.session !== nothing && close!(p.session)
  end
  for t in all_tabs(e)
    t.agent = nothing
  end
  state_of(e, AgentMode).pane = nothing
  nothing
end

"""
Give the tasks that read what each tab's agent prints their turn, and draw the
window again when any session of the window of `e` has something new. Releases
keyboard focus and agent menus from panes that aren't currently shown.
"""
session_tick!(e) = begin
  shown = agent_shows(e) ? current_agent_pane(e) : nothing
  chat_p = chat_shown(e) ? get(e.nodes, (:chat, e.buf.path), nothing) : nothing
  w = window_of(e)
  if w !== nothing
    for key in (AGENT_MENU, MODEL_MENU, MODE_MENU)
      k = findfirst(q -> q.key == key, popups(w))
      if k !== nothing
        owner = popups(w)[k].content.of
        owner === shown || owner === chat_p || close_popup!(w, key)
      end
    end
  end
  for p in agent_panes(e)
    if p !== shown && w !== nothing && p.field !== nothing && w.focus === p.field
      focus(e)
    end
    pane_tick!(p, e)
  end
  nothing
end
```

**Step 4: Move `was` from `AgentPane` to `AgentMode` in `widen_for_agent!`, `narrow_from_agent!`, and `agent_mode!`**

Lines 2623-2680:
- `widen_for_agent!(e, w, side_was)` stores `mode.was = (mode.was..., grew=new - wide, moved=left - x)` on `mode = state_of(e, AgentMode)`.
- `narrow_from_agent!(e, w)` reads `was = state_of(e, AgentMode).was`.
- `agent_mode!(e)` sets `mode.was = (;)` on entry and calls `widen_for_agent!(e, w, side_was)` / `narrow_from_agent!(e, w)`.

---

### Task 5: Update remaining callers of `tabs(e)` across Ladder

**Files:**
- Modify: `window/file_menu.jl:327`
- Modify: `page/renames.jl:342-345`
- Modify: `window/last_place.jl:49`, `window/last_place.jl:93`
- Modify: `window/settings.jl:74`
- Modify: `files/long_file.jl:232`
- Modify: `folders/news_page.jl:532`

**Step 1: Apply each clean update**

1. `window/file_menu.jl:327`:
   ```julia
   for t in tabs(e)
     t.path = tab_target(to(tab_path(t)))
   end
   ```
2. `page/renames.jl:342-345`:
   ```julia
   ts = tabs(e)
   over = count(t -> !inside_path(tab_path(t), path), ts[1:something(findfirst(t -> tab_path(t) == e.buf.path, ts), length(ts) + 1)-1])
   close_tabs_inside!(e, path)
   ```
   And line 353:
   ```julia
   open!(e, !isempty(ts) ? tab_path(ts[min(over + 1, end)]) : isempty(e.files) ? joinpath(e.folder, "Untitled.md") : e.files[min(at, end)])
   ```
3. `window/last_place.jl`:
   - Line 49: `(; p..., path, folder=e.folder, tabs=String[tab_path(t) for t in tabs(e) if t.path isa FSPath && ispath(t.path)])`
   - Line 93: `append!(tabs(e), Tab(t) for t in p.tabs)`
4. `window/settings.jl:74`: `clear_tabs!(s)`
5. `files/long_file.jl:232`: `live = Set{String}(tab_paths(e))`
6. `folders/news_page.jl:532`: `(any(t -> t.path isa FSPath && truepath(tab_path(t)) == folder, tabs(e)) || (!isempty(e.buf.path) && truepath(e.buf.path) == folder)) && continue`

---

### Task 6: Update existing tab tests and run the existing test suites

**Files:**
- Modify: `test/tabs_test.jl:52`, `test/tabs_test.jl:438`
- Modify: `test/sidebar_test.jl:100`
- Modify: `test/blog_folder_test.jl:409-413`
- Modify: `test/agent_session_test.jl:151`
- Modify: `test/news_test.jl:533`, `test/news_test.jl:586`, `test/news_test.jl:593`

**Step 1: Update the 5 test files for `Tab` / `tab_paths` / `has_tab` / `clear_tabs!`**

- `test/tabs_test.jl`:
  - Line 52: `names(e) = basename.(K.tab_paths(e))`
  - Line 438: `push!(K.tabs(e), K.Tab(d))`
- `test/sidebar_test.jl`:
  - Line 100: `tabbed() = basename.(K.tab_paths(e))`
- `test/blog_folder_test.jl`:
  - Line 409: `K.clear_tabs!(e)`
  - Line 411: `@test K.tab_paths(e) == [joinpath(canon, "Readme.md")]`
  - Line 413: `@test e.buf.path == canon && e.buf.view == :file && K.tab_paths(e) == [canon]`
- `test/agent_session_test.jl`:
  - Line 151: `@test e.buf.path == chat && isfile(chat) && K.chat_shown(e) && K.has_tab(e, chat)`
- `test/news_test.jl`:
  - Line 533: `@test ok && K.running(s) && !K.has_tab(e, p.file)`
  - Line 586: `@test K.has_tab(e, news)`
  - Line 593: `@test ok && !haskey(K.NEWS_COMPANIONS, folder) && !K.has_tab(e, news)`

**Step 2: Run existing test suites in parallel**

Run:
- `julia -O0 --project=. test/tabs_test.jl`
- `julia -O0 --project=. test/sidebar_test.jl`
- `julia -O0 --project=. test/agent_mode_test.jl`
- `julia -O0 --project=. test/agent_session_test.jl`
- `julia -O0 --project=. test/blog_folder_test.jl`
- `julia -O0 --project=. test/news_test.jl`

Expected: All existing tests PASS.

---

### Task 7: Add dedicated tests for per-tab agent mode sessions and `Tab` typed paths

**Files:**
- Modify: `test/agent_mode_test.jl` (add a new `@testset "Each tab has its own agent mode session"` before `finally` cleanup)

**Step 1: Add thorough tests covering every requirement**

1. **Typed `Tab.path`:** local paths (including spaces/`#`) are `FSPath`, remote URLs (including trailing `/`) are `URI`, New Tab is `nothing`, and `tab_path` round-trips all of them.
2. **Separate sessions & UI state per tab:**
   - Open Tab A (`page`) and Tab B (`other.md`) in agent mode.
   - Start a session and type draft text on Tab A; switch to Tab B.
   - Verify `K.agent_pane(e)` is a distinct `AgentPane`, `paneB.session === nothing`, and `paneB.field` is empty.
   - Start a separate session on Tab B; switch back to Tab A and verify Tab A's session and draft text are preserved.
3. **`in_tab!` navigation follows the tab:**
   - Navigate Tab B in place via `K.in_tab!(() -> K.open!(e, third), e)`.
   - Verify `K.tab_at(e, third)` is the same `Tab` object with the same `AgentPane` and running `AgentSession`.
4. **File rename follows the tab:**
   - Rename `third` via `K.rename!` (or `finish_rename!` helper) and verify its `Tab` and `AgentSession` stay attached under the new `FSPath`.
5. **Background tab keeps running + shows sidebar spinner:**
   - Trigger `"Now go slow"` on Tab A so Tab A's session is busy, then immediately switch to Tab B.
   - Verify `K.tab_marks(e, page)` includes a `Spinner` while Tab A is busy.
   - Keep drawing frames on Tab B until Tab A's session finishes (`!paneA.session.busy`) and verify Tab A received its full reply in the background.
6. **Closing a tab ends only that tab's session immediately:**
   - Close Tab B with `K.close_tab!(e, ...)` (and verify `close_file!` / `trash!` too): Tab B's session stops running (`!K.running(sB)`) immediately while Tab A's session keeps running.
7. **Window geometry restored across tabs:**
   - Enter agent mode on Tab A, switch to Tab B, toggle agent mode off, and verify window width/position returns to pre-agent-mode dimensions.
8. **⌘T New Tab promotion:**
   - Call `K.new_tab!(e)`, verify `K.active_tab(e)` has `path === nothing`, create its pane, open a new file `fourth.md`, and verify the `Tab` and its `AgentPane` promoted cleanly into `K.tabs(e)`.

**Step 2: Run all modified and related test files to verify 100% pass**

Run:
- `julia -O0 --project=. test/agent_mode_test.jl`
- `julia -O0 --project=. test/tabs_test.jl`
- `julia -O0 --project=. test/sidebar_test.jl`
- `julia -O0 --project=. test/agent_session_test.jl`
- `julia -O0 --project=. test/blog_folder_test.jl`
- `julia -O0 --project=. test/news_test.jl`
- `julia -O0 --project=. test/remote_page_test.jl`
- `julia -O0 --project=. test/drawing_agent_test.jl`

Expected: All tests PASS with 0 failures.
