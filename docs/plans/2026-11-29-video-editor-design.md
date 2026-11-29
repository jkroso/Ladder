# Ladder Video Editor Design

A non-destructive video editor for Ladder, inspired by [Powermove](https://trypowermove.com) and tailored for cutting talking-head and screen-recording footage alongside Ladder's agent mode.

> [!IMPORTANT]
> **Key decisions locked in so far**
> - **File format:** Ladder-style plain-text `.cut` files (`project.cut` inside a project folder, or standalone `*.cut`), dropping to raw text with `⌘E`.
> - **Folder type:** `VideoDirectory`, declared via a `.ladder` file (no auto-detection), registered in `OWN_KINDS` (`Show Folder As → Video`).
> - **Engine:** AVFoundation (`ClipPlayer` pool) + Skia live compositor in Julia, with background `ffmpeg` export.
> - **Primary workflow:** Cutting talking-head & screen recordings — trims, joins, titles, captions, music beds, and agent-assisted rough cuts from transcripts.

---

## Architecture

```mermaid
flowchart LR
  Folder["VideoDirectory (.ladder + project.cut)"] --> Parser["video/cut.jl (Parser & Model)"]
  Parser --> Cmds["video/commands.jl (Typed Edits + Undo)"]
  UI["video/view.jl (Timeline, Viewer, Transcript)"] --> Cmds
  Agent["video/agent.jl (for_agents.jl Tools)"] --> Cmds
  Cmds --> Play["video/playback.jl (AVFoundation Pool)"]
  Cmds --> Comp["video/compose.jl (Skia Compositor)"]
  Play --> Comp
  Comp --> UI
  Cmds --> Exp["video/export.jl (FFmpeg + Skia Overlays)"]
  Media["video/media.jl (ffprobe, Levels, Transcribe)"] --> UI
  Media --> Agent
```

Every edit — whether from mouse drags, keyboard shortcuts, transcript deletions, or Ladder's agent — flows through `video/commands.jl`. Changes appear live in the window and roll back with a single `⌘Z`.

---

## 1. Folder Type & `.cut` Format

### `VideoDirectory`
- Registered in `OWN_KINDS` so **Show Folder As → Video** writes the folder's `.ladder` file (`Ladder.VideoDirectory`) and scaffolds `project.cut` if absent.
- **New Video** in a folder menu creates a new folder containing `.ladder` and `project.cut`.
- Opening a `VideoDirectory` opens the editor directly on `project.cut` (`page_first`, `page_view`, `page_fills`, `page_covers`, `page_edited`) with a `film` icon in the sidebar.
- Footage, music, images, and exports live in the project folder; generated caches (transcripts, waveforms) go in `.cut-cache/`.
- Standalone `*.cut` files open in the same editor, and pressing `⌘E` on `project.cut` drops down through `FILE_VIEWS` to the plain-text source.

### Plain-Text `.cut` Syntax

```yaml
size: 1920x1080
fps: 30
bg: #000000
work: 0:00..0:24

marker 0:00 "Hook"
marker 0:12 "Demo"

clip intro
  video: talk.mp4
  track: v1
  at: 0:00
  cut: 0:04.2..0:16.2
  scale: 1.08
  fade-in: 0.3s

clip screen
  video: screen.mov
  track: v1
  at: 0:12
  cut: 0:00..0:12
  speed: 1.25
  muted: true

clip title
  text: "How Ladder works"
  track: v2
  at: 0:01 for 3s
  pos: bottom-left
  size: 48
  color: #ffffff
  bg: #00000099

clip subs
  captions: bottom
  track: v3
  at: 0:00
    0:00.2..0:03.4 | Ladder brings the composability of the CLI to the GUI.
    0:03.6..0:06.8 | Everything is an object you can inspect and change.

clip bed
  audio: music.m4a
  track: a1
  at: 0:00
  cut: 0:00..0:24
  gain: -16dB
  fade-out: 1.5s
```

| Clip kind | Type-specific fields | Notes |
|---|---|---|
| `video` | `video`, `cut`, `speed`, `fit` (`cover`/`contain`), `gain`, `muted` | Duration inferred as `(out - in) / speed` unless `for:` is explicit |
| `audio` | `audio`, `cut`, `gain`, `fade-in`, `fade-out` | Lives on `a1`, `a2`, … lanes |
| `image` | `image`, `fit` | Stills, slides, diagrams |
| `text` | `text`, `font`, `size`, `weight`, `color`, `bg`, `align`, `pos` | Titles & lower thirds (`bottom-left` or `x, y`) |
| `captions` | `captions` (`bottom`/`middle`/`top` or `.srt` path), inline `start..end \| text` cues, `size`, `color`, `bg` | Generated from transcript or hand-edited |

**Common clip fields** (omitted when at defaults): `id`, `track` (`v1`, `v2`, … / `a1`, `a2`, …), `at`, `for`, `on`, `lock`, `opacity`, `scale`, `pos`, `crop`, `fade-in`, `fade-out`, `fx` (`brightness`, `contrast`, `saturation`, `blur`).

**Resilience:** Timecodes accept `SS`, `SS.ms`, `MM:SS`, `MM:SS.ms`, `HH:MM:SS.ms`, `3s`, or `500ms`. `parse_cut(text)` returns `(cut, warnings)` so syntax mistakes made in `⌘E` text mode show a non-fatal banner instead of breaking the editor, and unknown keys survive round-trips in `extra`.

---

## 2. Typed Commands & Transcript Cutting

All mutations run through `video/commands.jl` with a shared undo/redo stack (`⌘Z` / `⌘⇧Z`). Multi-step edits wrap in `batch!(doc, label)` so an entire agent rough cut undoes in one step.

| Command | Behaviour |
|---|---|
| `add_clip!` / `delete_clips!` | Add a clip, or delete clips (with `ripple=true` to shift downstream clips left and close the gap) |
| `move_clip!` | Change `at` and/or `track`, with playhead and clip-edge snapping in the UI |
| `trim_clip!` | Adjust in or out edge (with `ripple=true` to shift downstream clips by the delta) |
| `split_clip!` | Cut a clip at a timestamp, rebasing the tail's source `cut` in-point and clearing interior fades |
| `slip_clip!` | Slide the source `cut` window without moving the clip on the timeline |
| `set_prop!` | Update speed, gain, mute, opacity, transform, fades, `fx`, or text/caption properties |
| `add_marker!` / `delete_marker!` / `set_work!` / `set_project!` | Edit timeline markers, work range, and composition header |

**Transcript rough cuts:**
- Uses Ladder's on-device [transcribe.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/files/transcribe.jl) (`--times`), cached per source in `.cut-cache/`.
- Projects each clip's active `cut` window into a live **timeline transcript**.
- Clicking a phrase seeks the playhead; selecting and deleting text executes `split_clip!` + `ripple_delete!` non-destructively.
- **Generate Captions** converts the current timeline transcript into an editable `captions` clip.

---

## 3. Live Playback, Skia Compositor & FFmpeg Export

- **Playback (`video/playback.jl`):** Master timeline clock (`playhead`, `playing`, `rate`, `work` loop) driving a pool of macOS AVFoundation `ClipPlayer`s (`AVPlayer` + `AVPlayerItemVideoOutput`), bypassing `UI.jl`'s single-audio-file guard so speech and music tracks mix live with per-clip gain and fade envelopes. Fast scrubbing uses relaxed seek tolerance and snaps to exact frame (`cmtime(0)`) on release.
- **Skia compositor (`video/compose.jl`):** Clears `cut.bg`, walks enabled clips from `v1` upward, draws hardware-decoded video frames, cached images, and Skia-laid-out text/captions with `opacity × fade`, transforms, colour matrix (`brightness`/`contrast`/`saturation`), and blur. Also renders any timestamp offscreen to a PNG.
- **FFmpeg export (`video/export.jl`):** Compiles `Cut` into a `filter_complex` graph (trims, speed, scale/crop/overlay, fades, colour/blur, audio mix). Text and caption clips are rasterized as transparent PNGs by the same Skia renderer so preview and export match pixel-for-pixel. Runs out-of-process with `-progress` feeding a progress bar and Cancel button.
  - **Presets:** MP4 (H.264 via VideoToolbox, `libx264` fallback), QuickTime (ProRes), WebM (VP9), Audio (M4A), Still frame (PNG), Captions (SRT).

---

## 4. Editor Layout & Ladder Integration

```sketch
box radius 8 10,10 710,410
line 10,44 710,44
text 22,22 project.cut
box radius 5 blue 210,17 265,37
text blue 220,21 Media
box radius 5 273,17 352,37
text 282,21 Transcript
box radius 5 360,17 434,37
text 369,21 Inspector
box radius 5 green 578,17 640,37
text green 590,21 Export
box radius 5 648,17 698,37
text 657,21 Undo

line 185,44 185,248
line 10,248 710,248

text size 12 22,56 Media / Transcript / Inspector
box radius 4 22,78 172,112
text size 12 30,89 talk.mp4  (04:12)
box radius 4 22,120 172,154
text size 12 30,131 screen.mov (02:05)
box radius 4 22,162 172,196
text size 12 30,173 music.m4a (03:40)

box radius 6 205,56 690,210
text size 14 395,126 Viewer (Skia canvas)
line 205,218 690,218
text size 12 215,226 |<  <  Play  >  >|   00:12.04 / 00:24.00   1x   [In / Out]

text size 12 22,258 Timeline   [+Text] [+Captions] [Split] [Ripple]
line 10,278 710,278
text size 11 54,282 0:00          0:05          0:10          0:15          0:20
line 10,298 710,298

text size 11 22,306 v3
box radius 4 blue 54,302 520,322
text size 11 blue 62,306 captions

text size 11 22,332 v2
box radius 4 orange 95,328 240,348
text size 11 orange 103,332 title

text size 11 22,358 v1
box radius 4 54,354 310,374
text size 11 62,358 intro (talk.mp4)
box radius 4 314,354 580,374
text size 11 322,358 screen (screen.mov)

text size 11 22,384 a1
box radius 4 green 54,380 580,400
text size 11 green 62,384 music bed  ~~~ waveform ~~~

line red width 2 355,278 355,404
```

- **Shortcuts:** `Space` play/pause, `J`/`K`/`L` shuttle, `←`/`→` frame step (`⇧` 1s), `S`/`⌘B` split, `Backspace` delete (`⇧Backspace` ripple delete), `⌥`-drag edge ripple trim, `⌥⇧`-drag slip, `I`/`O` work range, `M` marker, `⌘Z`/`⌘⇧Z` undo/redo, `⌘S` save, `⌘E` raw `.cut` text.
- **Agent mode:** Fits directly inside Ladder's page card alongside the existing agent pane (following `cad/design_view.jl`'s `crumb_in_page`, `agent_shows`, `onclose`, and `unsaved` hooks).

---

## 5. Agent Tools & Testing Plan

`video/agent.jl` implements `Offer.about`, `Offer.status`, and `Offer.tools` ([for_agents.jl](file:///Users/jake/Desktop/JuliaLang/Ladder/agent/for_agents.jl)). Mutating calls run on the main thread via `on_main` and share the editor's undo stack.

| Category | Offered functions |
|---|---|
| **Inspect & perceive** | `timeline(shown)`, `media(shown)`, `transcript(shown, target=nothing)`, `silences(shown, file; threshold_db=-35, min_dur=0.5)`, `contact_sheet(shown, file; cols=4, rows=3)`, `render_frame(shown, at)` (plus `look()`) |
| **Edit (undoable)** | `add_clip!`, `move!`, `trim!`, `split!`, `slip!`, `delete!`, `set!`, `cut_ranges!(shown, ranges; keep=false, track="v1")`, `generate_captions!`, `add_marker!`, `set_work!`, `seek!`, `undo!`, `redo!`, `save!` |
| **Export** | `export_video!(shown, out; preset="mp4", work_only=false)` |

### Module Layout & Tests

| File | Responsibility |
|---|---|
| `video/cut.jl` | Data model, timecodes, `.cut` parser & canonical formatter |
| `video/commands.jl` | Typed commands, ripple/split/trim/slip math, batch undo/redo |
| `video/media.jl` | `ffprobe`, waveforms, silence detection, contact sheets, `.cut-cache/`, transcript projection |
| `video/playback.jl` | Master clock + macOS AVFoundation `ClipPlayer` pool |
| `video/compose.jl` | Skia frame compositor + offscreen PNG renderer |
| `video/export.jl` | `ffmpeg` filtergraph compiler + Skia overlay PNGs + background runner |
| `video/view.jl` | `VideoView` UI (viewer, transport, timeline, side panels, export sheet) |
| `video/video_view.jl` | `VideoDirectory`, `CutFile`, `OWN_KINDS`, `FILE_VIEWS` (`⌘E`), lifecycle hooks |
| `video/agent.jl` | `for_agents.jl` methods |

- **`test/cut_test.jl`** — fast windowless unit tests: parse/format round-trips, timecodes, warning recovery, every timeline edit command + batch undo/redo, transcript projection, filtergraph generation.
- **`test/video_render_test.jl`** — headless tests with tiny `ffmpeg`-generated fixtures: `ffprobe`, silence detection, contact sheet PNG, Skia `render_frame` pixel checks, end-to-end MP4 & SRT export.
- **`test/video_view_test.jl`** — Ladder window tests: `VideoDirectory` via `.ladder`, standalone `.cut`, `⌘E` text round-trip, shortcuts, and `video/agent.jl` tool calls.

