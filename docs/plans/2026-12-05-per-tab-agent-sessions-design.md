# Per-Tab Agent Mode Sessions Design

**Date:** 2026-12-05
**Status:** Approved

## Problem

In agent mode (`cmd+shift+a`), a window currently holds a single `AgentPane` on `AgentMode.pane`. Switching between open tabs leaves the same agent session visible beside every tab—even when the session is working on a completely different file, folder, or repository.

## Goals

- Associate a separate agent mode session (and `AgentPane` UI state) with each open tab.
- Represent each tab with a first-class `Tab` struct whose `path` is a typed `FSPath` or `URI` (or `nothing` for an empty New Tab).
- Keep a tab's session attached to the tab when navigating in place (`in_tab!`), renaming a file/folder, or promoting a ⌘T New Tab.
- End a tab's agent session immediately when that tab closes, without affecting other open tabs.
- Allow background tabs' sessions to continue running to completion and surface their busy state in the sidebar tab list.

## Non-Goals

- Persisting live agent mode sessions across app restarts (only tab paths are persisted in `last_place.jl`, as before; `/resume` continues to work per session folder).
- Changing standalone `.chat` session files or News reading companions.

---

## Architecture & Data Model

### 1. `Tab` (`editor_type.jl`, exported via `base.jl`)

Define `Tab` directly below `AgentPane`, importing `FSPath` and `URI` from `URI.jl`:

```julia
"An open tab in a window: its address (`FSPath` for a local file or folder, `URI` for a web page, or `nothing` for a new tab), and its agent mode pane once created"
@def mutable struct Tab
  path::Union{Nothing,FSPath,URI} = nothing
  agent::Union{Nothing,AgentPane} = nothing
end
```

Conversion helpers (also in `editor_type.jl`):

- `tab_target(s::AbstractString)`: returns `nothing` if empty, `URI(s)` if `occursin(r"^https?://[^/\s]"i, s)`, else `FSPath(s)`.
- `tab_target(p::Union{Nothing,FSPath,URI}) = p`.
- `tab_path(p::FSPath) = string(p)` (lossless for spaces, `#`, `%`, relative names).
- `tab_path(u::URI)`: preserves trailing `/` when `string(u.path) == "/"` so `e.buffers` lookups match remote URLs like `"https://example.com/"` and `"https://example.com/?a=1"` losslessly.
- `tab_path(::Nothing) = ""` and `tab_path(t::Tab) = tab_path(t.path)`.
- Convenience constructors `Tab(p::AbstractString; agent=nothing)` and `Tab(p::Union{FSPath,URI}; agent=nothing)`.

### 2. `TabsState` & `NewTab` (`window/tabs.jl`)

- `TabsState.open` changes from `Vector{String}` to `Vector{Tab}`.
- `NewTab` adds `tab::Union{Nothing,Tab} = nothing`, representing the temporary ⌘T tab until a file is chosen or the tab is closed.

### 3. `AgentMode` (`agent/window.jl`)

```julia
@def mutable struct AgentMode
  on::Bool = false
  pane::Union{Nothing,AgentPane} = nothing                   # fallback pane when the window shows no tab
  was::Any = nothing                                         # window geometry before agent mode, to put it back
  menu_room::px = 0px
  grew::Union{Nothing,NamedTuple{(:grew, :moved)}} = nothing
  see_through::Bool = false
  glass_set::Union{Nothing,RGBA{Float64}} = nothing
end
```

Moving `was` from `AgentPane` onto `AgentMode` ensures toggling agent mode on in Tab A and off in Tab B restores the window's original width and position cleanly.

### 4. Cross-Module Functions (`host.jl`, `window/tabs.jl`, `agent/window.jl`)

Declared in `host.jl` (exported via `base.jl`) alongside `tabs`:
- `tab_at(e, path)` — finds the `Tab` matching `tab_target(path)`, or `nothing`.
- `active_tab(e)` — returns `NewTab.tab` while `new_tab(e)` is true, else `tab_at(e, e.buf.path)`.
- `all_tabs(e)` — all `Tab`s in `tabs(e)` plus `NewTab.tab` if non-nothing.
- `has_tab(e, path)` — `tab_at(e, path) !== nothing`.
- `tab_paths(e)` — `String[tab_path(t) for t in tabs(e)]`.
- `clear_tabs!(e)` — closes every tab's agent session and empties `tabs(e)`.
- `close_tabs_inside!(e, path)` — closes and removes every tab whose local path is inside `path` (used by `trash!`).

Defined in `agent/window.jl`:
- `current_agent_pane(e)` — returns `active_tab(e).agent` (or fallback `AgentMode.pane`) without creating a pane.
- `agent_pane(e)` — lazily creates `own!(e, AgentPane())` on `active_tab(e)` (or on `AgentMode.pane` if untabbed) and returns it.
- `agent_panes(e)` — collects every non-nothing `AgentPane` across `all_tabs(e)` and the fallback `AgentMode.pane`.

---

## Lifecycle & Data Flow

### Navigating & Opening Tabs
- **New tab via `open!` / link / file finder:** `add_tab!(e)` checks `has_tab(e, path)` first. If `new_tab(e)` is active and `NewTab.tab !== nothing`, it promotes that `Tab` (`t.path = tab_target(path); push!(tabs(e), t)`) and clears `NewTab` without closing its session. Otherwise it pushes `Tab(path)`.
- **Navigating in place (`in_tab!`):** `add_tab!(e)` updates `tabs(e)[i].path = tab_target(path)` on the existing `Tab`, keeping `t.agent` (session, draft prompt, scroll, expanded steps) intact.
- **Renaming (`rename!` in `window/file_menu.jl`):** updates `t.path = tab_target(to(tab_path(t)))` on each `Tab` in place, preserving `t.agent`.

### Closing Tabs & Windows
A single helper `close_tab_agent!(t::Tab)` in `window/tabs.jl` (using `close!` from `agent/session.jl`) ends `t.agent.session` immediately and sets `t.agent = nothing`. It is invoked from every tab-removal site:
- `tab_after_close!(e)` (⌘W / `close_file!`)
- `close_tab!(e, path)` (clicking × or middle-clicking a tab)
- `drop_gone_tabs!(e)` (externally deleted file)
- `close_tabs_inside!(e, path)` (`trash!` in `page/renames.jl`)
- `clear_tabs!(e)` (settings window / tests)
- `no_new_tab!(e)` (closing or replacing an unpromoted ⌘T New Tab)

Window close (`close_agent!(e)` in `agent/pane.jl`) closes every session in `agent_panes(e)` and clears `t.agent` / `AgentMode.pane`.

### Toggling Agent Mode
`agent_mode!(e)` toggles `AgentMode.on` and widens/narrows using `AgentMode.was` without closing any tab's session.

### Background Sessions, Focus, Popups & Indicators
- **`session_tick!(e)`** ticks every pane `p` in `agent_panes(e)` so background turns stream output, update items, tick reply sub-editors, and finish cleanly.
- **Focus:** if a non-active pane's `p.field` still holds `w.focus`, `session_tick!` moves focus back to `e` (matching `chat_tick!`).
- **Popups:** `slash_tick!` only closes `SLASH_MENU` if that popup belongs to its own `menu`; `session_tick!` closes `AGENT_MENU`, `MODEL_MENU`, or `MODE_MENU` if the popup's owner pane is no longer the shown agent pane (or shown `.chat` pane).
- **Sidebar spinner:** `tab_marks(e, path)` checks `t.agent` (for both local and remote tabs) and draws the spinning ring while `t.agent.session.busy` is true.
- **Active-pane readers:** `drawing_agent_ready(e)`, `commit_talk(e)`, and `works_here(e, ::Val{:end_agent_session})` use `current_agent_pane(e)` instead of reading `AgentMode.pane` directly.

### Persistence
`window/last_place.jl` saves `[tab_path(t) for t in tabs(e) if t.path isa FSPath && ispath(t.path)]` and restores `Tab.(p.tabs)`.

---

## Testing Strategy

1. Update existing tab tests (`test/tabs_test.jl`, `test/sidebar_test.jl`, `test/blog_folder_test.jl`, `test/agent_session_test.jl`, `test/news_test.jl`) for `Tab` / `tab_paths` / `has_tab`.
2. Add comprehensive multi-tab agent mode tests in `test/agent_mode_test.jl` covering:
   - Separate `AgentPane` and `AgentSession` per tab (independent replies, draft text, scroll state).
   - `in_tab!` navigation preserving the tab's session.
   - File rename preserving the tab's session.
   - Background tab session running to completion while another tab is active, with the sidebar busy spinner shown on the background tab.
   - Closing a tab (`close_file!`, `close_tab!`, `trash!`) immediately closing only that tab's session while leaving other tabs' sessions running.
   - Entering agent mode on Tab A, switching to Tab B, and leaving agent mode restoring window width/position.
   - ⌘T New Tab promoting its `Tab` and `AgentPane` when a file is chosen, and closing its session if dismissed.
   - `Tab` path typing (`FSPath` for local paths with spaces/`#`, `URI` for `https://...` including root `/`, `nothing` for New Tab).
