# Ladder Video Editor Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Implement a non-destructive `.cut` video editor and `VideoDirectory` folder type in Ladder with live AVFoundation+Skia preview, transcript-driven rough cuts, background FFmpeg export, `⌘E` plain-text editing, and full agent mode integration via `for_agents.jl`.

**Architecture:** Plain-text `.cut` files (`project.cut` inside a `.ladder`-declared `VideoDirectory`, or standalone `*.cut`) parse into a `Cut` model mutated exclusively through typed, undoable commands in `video/commands.jl`. Live preview composites hardware-decoded AVFoundation frames, images, Skia-rendered titles/captions, fades, and simple colour/blur effects onto a Skia canvas; export compiles the same model into an out-of-process `ffmpeg` filtergraph using Skia-rasterized PNG overlays for exact title/caption parity. Both the `VideoView` UI and `video/agent.jl` (`Offer.about`/`status`/`tools`) share the exact same command and undo layer.

**Tech Stack:** Julia (Kip `@use` module loader), `UI.jl` (`SemanticUI`, `Skia`, `objc`, `Levels`), `MiniFB.jl`, `Colors.jl`, `JSON.jl`, macOS AVFoundation (`AVPlayer`, `AVPlayerItemVideoOutput`), Ladder's `files/transcribe.jl` (`--times`), `ffmpeg` / `ffprobe`.

**Design Doc:** [docs/plans/2026-11-29-video-editor-design.md](2026-11-29-video-editor-design.md)

---

### Task 1: `.cut` Data Model, Timecodes, Parser & Canonical Formatter

**Files:**
- Create: `video/cut.jl`
- Test: `test/cut_test.jl`

**Step 1: Write the failing test**

Create `test/cut_test.jl` testing timecode parsing/formatting, parsing a complete `.cut` file (header, markers, all 5 clip kinds: `video`, `audio`, `image`, `text`, `captions` with inline cues and `.srt` path, transforms, fades, `fx`, unknown keys), canonical round-trip formatting, duration inference `(out - in) / speed`, and non-fatal warning recovery on malformed lines:

```julia
# Windowless tests for the video editor's data model, commands, transcript
# projection and ffmpeg filtergraph compiler. Run with:
# `julia -O0 --project=. test/cut_test.jl`

@use Test: @test, @testset, @test_throws
@use "../video/cut" => Cuts

@testset "timecodes" begin
  @test Cuts.parse_time("0:00") == 0.0
  @test Cuts.parse_time("0:04.2") ≈ 4.2
  @test Cuts.parse_time("1:05.50") ≈ 65.5
  @test Cuts.parse_time("1:02:03.25") ≈ 3723.25
  @test Cuts.parse_time("3s") == 3.0
  @test Cuts.parse_time("500ms") == 0.5
  @test Cuts.parse_time("12.5") == 12.5
  @test Cuts.format_time(0.0) == "0:00"
  @test Cuts.format_time(4.2) == "0:04.20"
  @test Cuts.format_time(65.0) == "1:05"
  @test Cuts.format_time(3723.25) == "1:02:03.25"
end

@testset "parse and format .cut round-trip" begin
  src = """
  size: 1920x1080
  fps: 30
  bg: #111111
  work: 0:00..0:24

  marker 0:00 "Hook"
  marker 0:12 #e05d44 "Demo"

  clip intro
    video: talk.mp4
    track: v1
    at: 0:00
    cut: 0:04.2..0:16.2
    scale: 1.08
    fade-in: 0.3s
    fx: brightness 0.05, contrast 1.1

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
      0:00.2..0:03.4 | Welcome to Ladder.
      0:03.6..0:06.8 | Everything is an object.

  clip bed
    audio: music.m4a
    track: a1
    at: 0:00
    cut: 0:00..0:24
    gain: -16dB
    fade-out: 1.5s
  """

  cut, warnings = Cuts.parse_cut(src)
  @test isempty(warnings)
  @test cut.width == 1920 && cut.height == 1080 && cut.fps == 30.0
  @test cut.bg == "#111111"
  @test cut.work == (0.0, 24.0)
  @test length(cut.markers) == 2
  @test cut.markers[2].color == "#e05d44"
  @test length(cut.clips) == 5

  intro = cut.clips[1]
  @test intro.id == "intro" && intro.kind == :video && intro.src == "talk.mp4"
  @test intro.in_pt ≈ 4.2 && intro.out_pt ≈ 16.2 && intro.dur ≈ 12.0
  @test intro.fx["brightness"] ≈ 0.05 && intro.fx["contrast"] ≈ 1.1

  screen = cut.clips[2]
  @test screen.dur ≈ 12.0 / 1.25 && screen.muted

  subs = cut.clips[4]
  @test subs.kind == :captions && length(subs.cues) == 2
  @test subs.cues[1].text == "Welcome to Ladder." && subs.dur ≈ 6.8

  # Round-trip stability
  formatted = Cuts.format_cut(cut)
  cut2, warnings2 = Cuts.parse_cut(formatted)
  @test isempty(warnings2)
  @test length(cut2.clips) == 5
  @test cut2.clips[1].in_pt ≈ intro.in_pt
  @test cut2.clips[4].cues == subs.cues
end

@testset "warnings and unknown key preservation" begin
  src = """
  size: bogus
  clip a
    video: a.mp4
    at: 0:00
    cut: 0:00..0:05
    custom-note: keep me
  """
  cut, warnings = Cuts.parse_cut(src)
  @test !isempty(warnings)
  @test cut.width == 1920 && cut.height == 1080
  @test cut.clips[1].extra["custom-note"] == "keep me"
  @test occursin("custom-note: keep me", Cuts.format_cut(cut))
end
```

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/cut_test.jl`
Expected: FAIL (`video/cut.jl` does not exist).

**Step 3: Write minimal implementation**

Create `video/cut.jl` using `@use "github.com/jkroso/Prospects.jl" @def` defining:
- `Marker(at::Float64, label::String, color::String)`
- `CaptionCue(start::Float64, stop::Float64, text::String)`
- `Clip`: `id`, `kind` (`:video`, `:audio`, `:image`, `:text`, `:captions`), `track` (`"v1"`, `"a1"`, …), `at`, `dur`, `on`, `lock`, `src`, `in_pt`, `out_pt`, `speed`, `fit` (`"cover"` / `"contain"`), `gain_db`, `muted`, `opacity`, `scale`, `pos` (preset string or `(x, y)`), `crop` (`(l, t, r, b)` normalized or `nothing`), `fade_in`, `fade_out`, `fx::Dict{String,Float64}`, `text`, `font`, `font_size`, `font_weight`, `color`, `bg`, `align`, `caption_style`, `cues::Vector{CaptionCue}`, `extra::Vector{Pair{String,String}}`.
- `Cut`: `width::Int`, `height::Int`, `fps::Float64`, `bg::String`, `work::Union{Nothing,Tuple{Float64,Float64}}`, `markers::Vector{Marker}`, `clips::Vector{Clip}`, `extra::Vector{Pair{String,String}}`.
- Helper functions: `parse_time`, `format_time`, `parse_cut`, `format_cut`, `duration(cut)`, `track_order(name)` (`"v1" => (1, 1)`, `"a1" => (0, 1)`), `is_audio_track(name)`, `clip_end(c)`, `default_cut()`, `parse_srt(text)`, `format_srt(cues)`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/cut_test.jl`
Expected: PASS (all testsets green).

**Step 5: Commit**

```bash
git add video/cut.jl test/cut_test.jl
git commit -m "Add .cut video project data model, parser and formatter"
```

---

### Task 2: Typed Commands, Pro Editing Ops & Batch Undo/Redo

**Files:**
- Create: `video/commands.jl`
- Modify: `test/cut_test.jl`

**Step 1: Write the failing test**

Append testsets to `test/cut_test.jl` covering `Document(cut; path="")`, `add_clip!`, `move_clip!`, `trim_clip!` (in/out + `ripple=true` shifting downstream clips on the same track), `split_clip!` (rebasing tail `in_pt`, clearing interior `fade_out` on head and `fade_in` on tail, rejecting split outside clip or < 1 frame), `slip_clip!` (moving `in_pt`/`out_pt` while preserving `at`/`dur`), `delete_clips!` (normal and `ripple=true` closing contiguous interval on track), `set_prop!`, `cut_ranges!` (removing and keeping multiple ranges in a single batch undo step), `add_marker!`, `delete_marker!`, `set_work!`, `set_project!`, `undo!`, `redo!`, and `edited(doc)` dirty tracking against `mark_saved!(doc)`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/cut_test.jl`
Expected: FAIL (`video/commands.jl` does not exist).

**Step 3: Write minimal implementation**

Create `video/commands.jl`:
- `HistoryEntry(label::String, before::Cut, after::Cut)` — immutable deep-copy snapshots of `Cut` (a `.cut` model is tiny, so snapshotting is O(clips), 100% bug-free for undo/redo of complex ripple/batch operations, and enforces clean transactional rollback on error!).
- `Document` struct: `path::String`, `cut::Cut`, `history::Vector{HistoryEntry}`, `cursor::Int`, `saved_cursor::Int`, `version::Int`, `batch_depth::Int`, `batch_before::Union{Nothing,Cut}`, `batch_label::String`, `warnings::Vector{String}`.
- `commit!(doc, label, f)` and `batch!(f, doc, label)`: snapshots `before`, runs `f(doc.cut)`, validates invariants (minimum 1-frame duration, `in_pt >= 0`, `speed > 0`, unlocked clips), pushes entry (truncating redo tail, capping history at 500), increments `doc.version`.
- Implement all editing functions (`add_clip!`, `delete_clips!`, `move_clip!`, `trim_clip!`, `split_clip!`, `slip_clip!`, `set_prop!`, `cut_ranges!`, `add_marker!`, `delete_marker!`, `set_work!`, `set_project!`, `undo!`, `redo!`, `edited`, `mark_saved!`, `reload_text!`).

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/cut_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add video/commands.jl test/cut_test.jl
git commit -m "Add typed video editing commands and batch undo/redo"
```

---

### Task 3: Media Probing, Waveforms, Silence Detection, Contact Sheets & Transcript Projection

**Files:**
- Create: `video/media.jl`
- Modify: `test/cut_test.jl`
- Create: `test/video_render_test.jl`

**Step 1: Write the failing tests**

- In `test/cut_test.jl`: add pure unit tests for `project_transcript(cut, transcripts_by_src)` — verifying that a video clip with `cut: 2.0..6.0`, `at: 10.0`, `speed: 2.0` maps a source phrase `(3.0, 5.0, "hello")` to timeline `(10.5, 11.5, "hello")`, clips phrases outside `cut`, and `cues_from_transcript(phrases)` builds `Vector{CaptionCue}` cleanly.
- Create `test/video_render_test.jl`: generate a tiny 2-second 320×180 MP4 with a 0.6s 440Hz tone, 0.8s silence, and 0.6s 880Hz tone using `ffmpeg` in `mktempdir()`, then test:
  - `Media.probe(mp4)` returns `width == 320`, `height == 180`, `fps ≈ 30`, `dur ≈ 2.0`, `has_audio == true`
  - `Media.waveform(mp4; bins=40, cache_dir=...)` returns 40 normalized floats `[0, 1]` with low values in the middle silent region and high values at start/end, and caches cleanly in `.cut-cache/`
  - `Media.detect_silences(mp4; threshold_db=-35, min_dur=0.4)` detects one silent interval overlapping `0.65..1.35`
  - `Media.contact_sheet(mp4, out_png; cols=2, rows=2)` writes a valid PNG file > 0 bytes.

**Step 2: Run tests to verify they fail**

Run: `julia -O0 --project=. test/cut_test.jl && julia -O0 --project=. test/video_render_test.jl`
Expected: FAIL (`video/media.jl` does not exist).

**Step 3: Write minimal implementation**

Create `video/media.jl`:
- Uses `ffprobe -v quiet -print_format json -show_format -show_streams` (parsed with `JSON.jl`) for `probe(path)` -> `MediaInfo(path, kind, width, height, fps, dur, has_video, has_audio, mtime)`, cached in memory and `.cut-cache/`.
- `waveform(path; bins=200, cache_dir=nothing)`: decodes mono PCM via `ffmpeg -i ... -ac 1 -ar 8000 -f f32le pipe:1` and computes RMS/peak per bin in Julia (fast, works headlessly in tests and live in app, cached to `.cut-cache/<hash>.peaks.json`).
- `detect_silences(path; threshold_db=-35.0, min_dur=0.5)`: runs `ffmpeg -i ... -af silencedetect=noise=$(threshold_db)dB:d=$(min_dur) -f null -` and parses `silence_start` / `silence_end` tuples.
- `contact_sheet(path, out_png; cols=4, rows=3, thumb_w=320)`: probes duration, runs `ffmpeg` `fps` + `scale` + `drawtext` (fallback without drawtext if unavailable) + `tile=$(cols)x$(rows)` to write `out_png`.
- `cache_dir(cut_path)` -> `joinpath(dirname(cut_path), ".cut-cache")`, `list_project_media(dir)` (scans non-hidden video/audio/image files in project folder).
- Transcript cache & `transcribe.jl` bridge: `start_transcription!(store, path)`, `poll_transcriptions!(store)`, `project_transcript(cut, transcripts)` returning `Vector{TimelinePhrase}` (`clip_id`, `src`, `src_start`, `src_end`, `t_start`, `t_end`, `text`), and `cues_from_transcript(phrases; max_chars=48)`.

**Step 4: Run tests to verify they pass**

Run: `julia -O0 --project=. test/cut_test.jl && julia -O0 --project=. test/video_render_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add video/media.jl test/cut_test.jl test/video_render_test.jl
git commit -m "Add video media probing, waveforms, silence detection and transcript projection"
```

---

### Task 4: Skia Frame Compositor & Offscreen PNG Renderer

**Files:**
- Create: `video/compose.jl`
- Modify: `test/video_render_test.jl`

**Step 1: Write the failing test**

Extend `test/video_render_test.jl` to test `Compose.render_frame(cut, t, out_png; base_dir=dir)`:
- A cut with `bg: #102030`, a red 100×100 PNG `image` clip at `v1` with `fade-in: 1.0s`, a `text` clip at `v2`, and a `captions` clip at `v3`.
- Verify `render_frame` at `t = 0.0` produces a valid PNG whose center pixel is close to `#102030` (image faded to 0), at `t = 1.0` center pixel is red (image faded to 1.0), and `render_overlay_png(clip, cut, cue_or_nothing, out_png)` produces a transparent RGBA PNG with non-zero alpha pixels where text/captions are drawn.
- Also verify `Compose.fade_alpha(clip, t)` for fade-in, middle, and fade-out, and `Compose.compute_fit_rect(src_w, src_h, dst_w, dst_h, fit)` for `"cover"` and `"contain"`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/video_render_test.jl`
Expected: FAIL (`video/compose.jl` does not exist).

**Step 3: Write minimal implementation**

Create `video/compose.jl`:
- Uses `Skia`, `Colors`, `UI.jl/Interface/fonts` (`skia_font`) and `MiniFB.jl/skia` helpers.
- `fade_alpha(clip, t)` and `compute_fit_rect(src_w, src_h, dst_w, dst_h, fit)` as pure functions.
- `draw_composition!(canvas, cut, t, rect; frame_provider, image_cache, base_dir)`:
  - Clips to `rect`, scales from `(cut.width, cut.height)` into `rect`, fills `cut.bg`.
  - Sorts enabled clips active at `t` (`clip.at <= t < clip.at + clip.dur`) by `track_order(clip.track)` ascending (skipping audio-only tracks).
  - Applies `opacity * fade_alpha(clip, t)`, optional `sk_colorfilter_new_color_matrix` for `brightness`/`contrast`/`saturation`, optional `sk_imagefilter_new_blur` for `blur`, optional `crop` clip rect, and `scale`/`pos` transform.
  - Draws `:video` via `frame_provider(clip, src_t)` (returning `Ptr{Skia.sk_image_t}` or `C_NULL`), `:image` via cached `Skia.sk_image_new_from_encoded`, `:text` with rounded pill background + wrapped multi-line Skia text at `pos` presets (`center`, `bottom-left`, `bottom`, `top-left`, etc. or `(x, y)`), and `:captions` finding the active `CaptionCue` at `t - clip.at`.
- `render_frame(cut, t, out_png; base_dir, frame_provider=ffmpeg_frame_provider)`: allocates an offscreen RGBA Skia raster surface (`cut.width × cut.height`), calls `draw_composition!`, encodes to PNG (`sk_image_encode_specific` or `sk_surface_new_image_snapshot`), writes `out_png`. (For headless/offscreen video frames when no live `ClipPlayer` is active, extracts the exact single frame via `ffmpeg -ss ... -i ... -frames:v 1 -f image2pipe -vcodec png pipe:1`.)
- `render_overlay_png(clip, cut, out_png; cue=nothing)`: renders a single text or caption cue onto a transparent `cut.width × cut.height` Skia surface and writes `out_png` (reused by `video/export.jl` for exact preview/export parity!).

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/video_render_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add video/compose.jl test/video_render_test.jl
git commit -m "Add Skia frame compositor and offscreen PNG renderer"
```

---

### Task 5: Background FFmpeg Filtergraph Compiler & Multi-Preset Exporter

**Files:**
- Create: `video/export.jl`
- Modify: `test/cut_test.jl`
- Modify: `test/video_render_test.jl`

**Step 1: Write the failing tests**

- In `test/cut_test.jl`: test `Export.build_ffmpeg_args(cut, out_path; base_dir, overlay_files, preset="mp4", work_only=false)` produces valid `-filter_complex` strings with trim, `setpts`, `scale`, `overlay`, `fade`, `eq`, `volume`, `afade`, `adelay`, `amix`, and respects `work_only=true`.
- In `test/video_render_test.jl`: run an actual end-to-end export using the synthetic MP4 + a text title + captions + music clip:
  - Export MP4 (`preset="mp4"`), wait for `Export.poll!(job)` to finish, verify output file exists and `Media.probe(out_mp4)` matches expected resolution and duration (within 0.15s) and has both video and audio streams.
  - Export SRT (`preset="srt"`), verify valid SRT cue timestamps and text.
  - Export Still PNG (`preset="png"`), verify valid PNG.

**Step 2: Run tests to verify they fail**

Run: `julia -O0 --project=. test/cut_test.jl && julia -O0 --project=. test/video_render_test.jl`
Expected: FAIL (`video/export.jl` does not exist).

**Step 3: Write minimal implementation**

Create `video/export.jl`:
- `ExportJob` mutable struct: `out_path`, `preset`, `process`, `progress_file`, `err_file`, `temp_dir`, `total_dur`, `progress::Float64`, `done::Bool`, `ok::Bool`, `problem::String`.
- `prepare_overlays(cut, temp_dir)`: calls `Compose.render_overlay_png` for each enabled `:text` clip and each `CaptionCue` in `:captions` clips, returning `(path, t_start, t_end, clip)`.
- `build_ffmpeg_args(cut, out_path; base_dir, overlays, preset, work_only)`:
  - Generates base canvas `color=c=...:s=WxH:r=fps:d=dur`.
  - Adds inputs for video/audio/image clips and Skia overlay PNGs.
  - Chains per-clip video filters (`trim`, `setpts`, `scale`/`crop`/`pad`, `eq`, `boxblur`, `format=rgba`, `fade=t=in/out:alpha=1`, `overlay=x:y:enable='between(t,s,e)'`).
  - Chains per-clip audio filters (`atrim`, `asetpts`, `atempo` when `speed != 1`, `volume`, `afade`, `adelay`) and mixes with `amix=inputs=N:normalize=0`.
  - Preset codec flags:
    - `"mp4"`: try `h264_videotoolbox` (with automatic `libx264` fallback), `-c:a aac -movflags +faststart`
    - `"prores"`: `-c:v prores_ks -profile:v 2 -c:a pcm_s16le`
    - `"webm"`: `-c:v libvpx-vp9 -crf 30 -b:v 0 -c:a libopus`
    - `"audio"`: `-vn -c:a aac`
    - `"png"`: calls `Compose.render_frame` directly (no ffmpeg needed)
    - `"srt"`: writes `Cuts.format_srt` directly
- `start_export(cut, out_path; base_dir, preset="mp4", work_only=false, at=0.0)` -> `ExportJob` running `ffmpeg -y -progress <progress_file> ...` asynchronously (`wait=false`).
- `poll!(job::ExportJob)`: reads `out_time_us=` from `progress_file` to update `job.progress`, checks `process_exited`, cleans `temp_dir`, sets `job.done`/`job.ok`/`job.problem`.
- `cancel!(job::ExportJob)`: kills process and cleans up.

**Step 4: Run tests to verify they pass**

Run: `julia -O0 --project=. test/cut_test.jl && julia -O0 --project=. test/video_render_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add video/export.jl test/cut_test.jl test/video_render_test.jl
git commit -m "Add FFmpeg filtergraph compiler and async video exporter"
```

---

### Task 6: Master Timeline Clock & macOS AVFoundation `ClipPlayer` Pool

**Files:**
- Create: `video/playback.jl`
- Modify: `test/video_render_test.jl`

**Step 1: Write the failing test**

Extend `test/video_render_test.jl` with pure timeline-clock tests (working headlessly without a window):
- `TimelineClock` advances `playhead` at `rate` while `playing == true`, respects `work` loop bounds when `loop_work == true`, stops cleanly at `duration(cut)` when `loop_work == false`.
- `source_time(clip, t)` maps timeline `t` to `clip.in_pt + (t - clip.at) * clip.speed` and returns `nothing` outside `[clip.at, clip.at + clip.dur)`.
- `effective_volume(clip, t)` computes `10^(gain_db/20) * fade_alpha(clip, t)` (and `0.0` when `muted` or `!on`).
- On macOS (`Sys.isapple()`), `ClipPool` constructs, seeks, and `close!(pool)` releases all AVFoundation objects cleanly without leaking or crashing.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/video_render_test.jl`
Expected: FAIL (`video/playback.jl` does not exist).

**Step 3: Write minimal implementation**

Create `video/playback.jl`:
- Pure clock & math: `TimelineClock` (`playhead`, `playing`, `rate`, `last_wall`, `loop_work`, `scrubbing`), `tick!(clock, cut; now=time())`, `source_time(clip, t)`, `effective_volume(clip, t)`.
- macOS AVFoundation `ClipPlayer` (modeled directly on `UI.jl/Interface/media.jl` using `UI.jl/Interface/objc` and `Skia`, WITHOUT `UI.jl`'s single-sounding global `sounding[]` mutex so multiple audio/video tracks play simultaneously!):
  - Holds `AVPlayer`, `AVPlayerItem`, `AVPlayerItemVideoOutput` (sRGB BGRA), cached last `Skia.sk_image_t` (`Still`), `turn` rotation, `last_seek_t`.
  - `seek!(cp, s; exact=true)`: calls `seekToTime:toleranceBefore:toleranceAfter:` with `cmtime(0)` when `exact=true` or `cmtime(0.08)` during fast scrub.
  - `sync!(pool, cut, clock; base_dir, preview_w, preview_h)`: activates `ClipPlayer`s for clips overlapping or within 1.5s lookahead of `clock.playhead`, pauses inactive ones, syncs drift > 0.08s while playing, updates per-clip volume and rate, and pulls latest `sk_image_t` for `Compose.draw_composition!`.
  - `close!(pool)`: pauses and releases every `AVPlayer` and `Skia` image.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=. test/video_render_test.jl`
Expected: PASS.

**Step 5: Commit**

```bash
git add video/playback.jl test/video_render_test.jl
git commit -m "Add timeline clock and multi-track AVFoundation playback pool"
```

---

### Task 7: `VideoView` Core UI — Viewer, Transport Bar & Multi-Track Timeline

**Files:**
- Create: `video/view.jl`

**Step 1: Design & implement `VideoView` core (`video/view.jl`)**

Following `cad/view.jl` and `term/view.jl` conventions (`SemanticUI`, `describe`, `draw`, `onkey`, `onmouse`, `onscroll`, `onfiledrop`):
- `@def mutable struct VideoView <: SemanticUI`:
  - `path::String`, `doc::Commands.Document`, `clock::Playback.TimelineClock`, `pool::Playback.ClipPool`
  - `selected::Vector{String}` (selected clip IDs), `side_tab::Symbol` (`:media`, `:transcript`, `:inspector`, `:none`), `side_width::px`
  - `px_per_sec::Float64 = 60.0`, `scroll_x::Float64 = 0.0`, `timeline_h::px = 210px`
  - `drag::Any = nothing` (state machine for `:playhead`, `:move`, `:trim_in`, `:trim_out`, `:slip`, `:viewer_pos`)
  - `media_cache::Dict{String,Media.MediaInfo}`, `waveforms::Dict{String,Vector{Float32}}`, `transcripts::Dict{String,Any}`, `image_cache::Dict{String,Any}`
  - `export_open::Bool`, `export_preset::String`, `export_work_only::Bool`, `export_job::Any`
  - Chrome callbacks matching `cad/view.jl` (`file_part`, `corner_room`, `button_line`, `edge_rounds`)
- **Top bar:** crumb/file path, side-panel tab toggles (`Media`, `Transcript`, `Inspector`), `Export`, `Undo` / `Redo`, save indicator.
- **Viewer canvas (`ViewerCanvas <: SemanticUI`):** custom `draw` calling `Compose.draw_composition!` into the fitted letterboxed rect, drawing selection box around selected clip, drag-to-reposition selected clip (`pos`), click to play/pause when not dragging.
- **Transport bar:** `⏮` (start), `◀` (-1 frame), `▶`/`⏸` (play/pause), `▶` (+1 frame), `⏭` (end), formatted timecode `00:12.04 / 00:24.00`, speed toggle (`0.5×`, `1×`, `1.5×`, `2×`), work-range loop button, parse-warning banner when `!isempty(doc.warnings)`.
- **Multi-track timeline (`TimelineCanvas <: SemanticUI`):**
  - Toolbar strip: `+Text`, `+Captions`, `Split`, `Ripple Delete`, zoom `-`/`+`.
  - Custom Skia `draw`: time ruler with adaptive ticks, markers (colored flags + labels), work-range highlight bar, track lane headers (`v3`, `v2`, `v1`, `a1`, …), rounded clip blocks colored by kind with clip name + cached audio waveform inside, trim handles on hover/selection, red playhead line + scrub handle.
  - Mouse interactions: click/drag ruler to scrub; click clip to select (⇧-click multi-select); drag clip body to move across time & tracks with magnetic snapping (8px threshold to playhead and adjacent clip edges); drag left/right edges to trim (`⌥`-drag for ripple trim); `⌥⇧`-drag to slip; scroll wheel / pinch to zoom and pan timeline.
- **Keyboard shortcuts (`onkey`):** `Space` play/pause, `J`/`K`/`L` shuttle, `←`/`→` frame step (`⇧` 1s), `S`/`⌘B` split selected (or clip at playhead on top video track), `Backspace`/`Delete` delete (`⇧` ripple delete), `I`/`O` set work start/end, `M` add marker at playhead, `⌘Z`/`⌘⇧Z` undo/redo, `⌘S` save (`write(path, Cuts.format_cut(doc.cut))` + `mark_saved!`), `⌘+`/`⌘-` timeline zoom.
- **Lifecycle helpers:** `load!(v)`, `save!(v)`, `edited(v)`, `reload!(v)`, `tick!(v)`, `close!(v)`.

**Step 2: Smoke-test module load**

Run: `julia -O0 --project=. -e '@use "./video/view" => V; println(V.VideoView)'`
Expected: Prints `VideoView` with no syntax or import errors.

**Step 3: Commit**

```bash
git add video/view.jl
git commit -m "Add VideoView core UI with viewer, transport and multi-track timeline"
```

---

### Task 8: Side Panel Tabs (Media Bin, Transcript Editor, Inspector) & Export Sheet

**Files:**
- Modify: `video/view.jl`

**Step 1: Add the three side panel tabs and export popover in `video/view.jl`**

- **Media tab:**
  - Lists media files from `Media.list_project_media(dirname(v.path))` with kind icon, filename, and probed duration/dimensions.
  - Clicking `+` appends the file as a clip on `v1` (video/image) or `a1` (audio) at the end of that track (or playhead); dragging external files onto `VideoView` (`onfiledrop`) copies them into the project folder (if outside) and adds clips.
  - Button to **Transcribe** any video/audio source using `files/transcribe.jl --times` (shows inline progress bar while running).
- **Transcript tab:**
  - Displays the live `Media.project_transcript(v.doc.cut, v.transcripts)` grouped by clip/phrase.
  - Clicking a phrase seeks `v.clock.playhead` to `phrase.t_start`.
  - Hovering/clicking a `×` button (or selecting phrases and pressing `Backspace`) executes a batched `split_clip!` + `delete_clips!(ripple=true)` on that phrase's time range — true text-based rough cutting with single-step `⌘Z` undo.
  - **Transcribe all** button and **Generate Captions** button (creates/replaces a `:captions` clip on the top video track via `Commands.add_clip!`).
- **Inspector tab:**
  - Shows editable controls for the currently selected clip (or project header `size`, `fps`, `bg` when no clip is selected):
    - Common: `track`, `at`, `dur`, `on` toggle, `lock` toggle, `opacity` slider, `scale`, `pos`, `fade-in`, `fade-out`
    - `video`/`audio`: `cut` (`in..out`), `speed`, `gain` (dB), `muted` toggle, `fit` (`cover`/`contain`)
    - `fx`: `brightness`, `contrast`, `saturation`, `blur`
    - `text`: text input, `font_size`, `color`, `bg`, `pos` preset buttons
    - `captions`: placement (`bottom`/`middle`/`top`), `font_size`, cue count + quick cue list
- **Export sheet:**
  - Opens from the top-bar `Export` button: preset picker (`MP4 (H.264)`, `QuickTime (ProRes)`, `WebM`, `Audio (M4A)`, `Still frame (PNG)`, `Captions (SRT)`), toggle `Work range only`, default output filename in the project folder (`exports/<name>.<ext>`), **Export** button, live progress bar + **Cancel** while `v.export_job` is active, and clickable "Reveal / Open" message on completion.

**Step 2: Smoke-test module load**

Run: `julia -O0 --project=. -e '@use "./video/view" => V; v = V.VideoView(); println(v.side_tab)'`
Expected: Prints `media` cleanly.

**Step 3: Commit**

```bash
git add video/view.jl
git commit -m "Add Media, Transcript, Inspector panels and Export sheet to VideoView"
```

---

### Task 9: Ladder Integration (`VideoDirectory`, `CutFile`, `FILE_VIEWS` `⌘E`, Lifecycle)

**Files:**
- Create: `video/video_view.jl`
- Modify: `folder_page.jl:46-90` (add `CUTS = (".cut",)` and `"film"` icon in `file_icon`)
- Modify: `host.jl:15,163` (declare `function cut_page end`)
- Modify: `files/file_view.jl:14,215,362` (handle `.cut` in `file_view` and `FILE_VIEWS`)
- Modify: `code/levels_view.jl:31,176` (level label for `cut_page`)
- Modify: `blocks/json_view.jl:42,328` (save/reload `VideoView` when stepping down/up with `⌘E`)
- Modify: `folders/folder_kinds.jl:20,535` (register `VideoDirectory` in `OWN_KINDS`)
- Modify: `window/windows.jl:762` (call `close_videos!(e)` in `onclose`)
- Modify: `window/app_updates.jl:8,44` (include `unsaved_videos(o)` in `unsaved()`)
- Modify: `main.jl:408,498` (load `./video/view`, `./video/agent`, `./video/video_view`)
- Create: `test/video_view_test.jl`

**Step 1: Write the failing test**

Create `test/video_view_test.jl` (modeled on `test/terminal_view_test.jl` using `drive(w)`):
- Creates a temporary folder with `.ladder` containing ```` ```julia\nLadder.VideoDirectory\n``` ```` and a `project.cut` with a synthetic clip + title.
- Opens the folder in Ladder's `Editor` + `Window(e, size=(1000px, 640px))`, runs `frames()`:
  - Verifies the folder resolves to `K.VideoDirectory` (and a plain folder with `project.cut` but NO `.ladder` stays `FS.Directory` — verifying no auto-detection!).
  - Verifies `page_view` renders a `Videos.VideoView` bound to `project.cut`.
  - Presses `S` (split) and checks clip count increases and `page_edited` becomes `true`; presses `⌘Z` and checks clip count restores and `page_edited` returns to `false`.
  - Opens `project.cut` directly, presses `⌘E` to drop down to `:text` mode, verifies `e.buf.view == :text` and raw `.cut` lines appear; edits a header value in `:text` mode, presses `⌘E` to go back up to `:file`, verifies `VideoView` reflects the updated `.cut` text!
  - Verifies `K.close_videos!(e)` cleans up cleanly.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/video_view_test.jl`
Expected: FAIL (`VideoDirectory` / `video/video_view.jl` not yet wired).

**Step 3: Write minimal implementation**

Create `video/video_view.jl`:
- `const CutFile = Union{FS.File{:cut}, FS.File{:CUT}}`
- `struct VideoDirectory <: AbstractDirectory; path::FSPath; end` (following `BlogDirectory` in `folders/blog_page.jl`!)
- `cut_page(b::Buffer) = b.view in FILE_VIEWS && lowercase(splitext(b.path)[2]) in CUTS && isfile(b.path)`
- `video_part(e, path)`: returns cached `node!(() -> Videos.VideoView(path=path), e, (:video, path))` (creates minimal `project.cut` if opening a `VideoDirectory` whose `project.cut` doesn't exist yet).
- `page_view(e, o::CutFile)` & `page_view(e, d::VideoDirectory)` -> `video_part(...)`
- `page_first(e, ::VideoDirectory) = true`, `page_fills`, `page_covers`, `crumb_in_page`, `page_edited`, `folder_icon(::VideoDirectory) = "film"`
- `videos(e)`, `unsaved_videos(e)`, `close_videos!(e)`, `video_tick!(e)` (ticks playback, transcriptions, and exports in each frame; closes players for hidden videos).
- Add command **New Video** (`new_video!(e)`) creating a new folder with `.ladder` (`Ladder.VideoDirectory`) and starter `project.cut`.
- Wire the minimal one-line hooks in `folder_page.jl`, `host.jl`, `files/file_view.jl`, `code/levels_view.jl`, `blocks/json_view.jl`, `folders/folder_kinds.jl`, `window/windows.jl`, `window/app_updates.jl`, and `main.jl`.

**Step 4: Run tests to verify they pass**

Run: `julia -O0 --project=. test/video_view_test.jl`
Expected: PASS.
Also run existing regression tests (`test/cut_test.jl`, `test/video_render_test.jl`, `test/terminal_view_test.jl`) to confirm zero regressions in `FILE_VIEWS` or folder kinds.

**Step 5: Commit**

```bash
git add video/video_view.jl folder_page.jl host.jl files/file_view.jl code/levels_view.jl blocks/json_view.jl folders/folder_kinds.jl window/windows.jl window/app_updates.jl main.jl test/video_view_test.jl
git commit -m "Integrate VideoDirectory, .cut files and ⌘E text mode into Ladder"
```

---

### Task 10: Agent Mode Tools (`video/agent.jl`)

**Files:**
- Create: `video/agent.jl`
- Modify: `test/video_view_test.jl`

**Step 1: Write the failing test**

Extend `test/video_view_test.jl` to test Ladder's `Offer` protocol on the open `VideoView`:
- `Offer.about(v)` is non-empty and explains `.cut` + undoable editing.
- `Offer.status(v)` includes resolution, fps, duration, clip count, playhead, and saved/unsaved state.
- `Offer.tools(v)` exposes `timeline`, `media`, `transcript`, `silences`, `contact_sheet`, `render_frame`, `add_clip!`, `move!`, `trim!`, `split!`, `slip!`, `delete!`, `set!`, `cut_ranges!`, `generate_captions!`, `add_marker!`, `set_work!`, `seek!`, `undo!`, `redo!`, `save!`, `export_video!`.
- Calling `add_clip!`, `split!`, `cut_ranges!`, `set!`, `render_frame`, and `undo!` through the offered tools updates the live `VideoView`, reflects immediately in `timeline(v)` and `Offer.status(v)`, and rolls back cleanly with `undo!(v)`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=. test/video_view_test.jl`
Expected: FAIL (`Offer.tools(v)` is empty).

**Step 3: Write minimal implementation**

Create `video/agent.jl` (modeling strictly on `cad/agent.jl` — this module contains ONLY agent-callable functions, runs UI/document mutations via `Offer.on_main`, and returns plain Julia dicts/arrays/strings/paths, never live UI nodes):
- Implement all inspect/perceive tools (`timeline`, `media`, `transcript`, `silences`, `contact_sheet`, `render_frame`).
- Implement all undoable edit tools (`add_clip!`, `move!`, `trim!`, `split!`, `slip!`, `delete!`, `set!`, `cut_ranges!`, `generate_captions!`, `add_marker!`, `set_work!`, `seek!`, `undo!`, `redo!`, `save!`).
- Implement `export_video!` (runs export and waits up to timeout or returns job status/output path).
- Implement `Offer.about(v::VideoView)`, `Offer.status(v::VideoView)`, and `Offer.tools(v::VideoView)`.

**Step 4: Run full verification suite**

Run:
```bash
julia -O0 --project=. test/cut_test.jl
julia -O0 --project=. test/video_render_test.jl
julia -O0 --project=. test/video_view_test.jl
```
Expected: All three test files PASS with 0 failures.

**Step 5: Commit**

```bash
git add video/agent.jl test/video_view_test.jl
git commit -m "Add agent mode tools for Ladder video editor via for_agents.jl"
```
