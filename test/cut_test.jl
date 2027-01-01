# Windowless tests for the video editor's .cut data model, timecodes, parser
# and canonical formatter. Run with:
# `julia -O0 --project=. test/cut_test.jl`

@use Test: @test, @testset, @test_throws
@use "../video/cut" => Cuts
@use "../video/commands" => Commands
@use "../video/media" => Media
@use "../video/export" => Export

@testset "timecodes" begin
  # Seconds and fractions
  @test Cuts.parse_time("0") == 0.0
  @test Cuts.parse_time("12.5") == 12.5
  @test Cuts.parse_time("3s") == 3.0
  @test Cuts.parse_time("0.3s") ≈ 0.3
  @test Cuts.parse_time("500ms") == 0.5
  @test Cuts.parse_time("250.5ms") ≈ 0.2505

  # MM:SS and HH:MM:SS
  @test Cuts.parse_time("0:00") == 0.0
  @test Cuts.parse_time("0:04.2") ≈ 4.2
  @test Cuts.parse_time("1:05.50") ≈ 65.5
  @test Cuts.parse_time("1:02:03.25") ≈ 3723.25
  @test Cuts.parse_time("90:00") == 5400.0
  @test Cuts.parse_time("  0:12.5  ") ≈ 12.5

  # Invalid timecodes return nothing
  @test Cuts.parse_time("") === nothing
  @test Cuts.parse_time("   ") === nothing
  @test Cuts.parse_time("bogus") === nothing
  @test Cuts.parse_time("-1") === nothing
  @test Cuts.parse_time("-0:05") === nothing
  @test Cuts.parse_time("0:60") === nothing
  @test Cuts.parse_time("1:60:00") === nothing
  @test Cuts.parse_time("1:02:03:04") === nothing
  @test Cuts.parse_time(":05") === nothing
  @test Cuts.parse_time("1:") === nothing

  # Time ranges
  @test Cuts.parse_time_range("0:04.2..0:16.2") == (4.2, 16.2)
  @test Cuts.parse_time_range("0:00 .. 3s") == (0.0, 3.0)
  @test Cuts.parse_time_range("0:05..0:05") == (5.0, 5.0)
  @test Cuts.parse_time_range("0:10..0:05") === nothing
  @test Cuts.parse_time_range("0:10") === nothing
  @test Cuts.parse_time_range("bad..0:05") === nothing

  # Formatting, including centisecond rounding and carry-over
  @test Cuts.format_time(0.0) == "0:00"
  @test Cuts.format_time(4.2) == "0:04.20"
  @test Cuts.format_time(65.0) == "1:05"
  @test Cuts.format_time(3723.25) == "1:02:03.25"
  @test Cuts.format_time(59.999) == "1:00"
  @test Cuts.format_time(3599.999) == "1:00:00"
  @test Cuts.format_time(3600.0) == "1:00:00"
  @test Cuts.format_time(-5.0) == "0:00"
end

@testset "defaults and isolated mutable fields" begin
  cut1 = Cuts.default_cut()
  cut2 = Cuts.default_cut()
  @test cut1.width == 1920 && cut1.height == 1080 && cut1.fps == 30.0
  @test cut1.bg == "#000000" && cut1.work === nothing
  @test isempty(cut1.markers) && isempty(cut1.clips) && isempty(cut1.extra)
  push!(cut1.markers, Cuts.Marker(1.0, "A"))
  @test isempty(cut2.markers)

  c1 = Cuts.Clip()
  c2 = Cuts.Clip()
  c1.fx["blur"] = 2.0
  push!(c1.cues, Cuts.CaptionCue(0.0, 1.0, "hi"))
  push!(c1.extra, "k" => "v")
  @test isempty(c2.fx) && isempty(c2.cues) && isempty(c2.extra)
end

@testset "parse and format .cut round-trip" begin
  src = """
  # Project header comment
  size: 1920x1080
  fps: 30
  bg: #111111 # dark background
  work: 0:00..0:24
  author: jake

  marker 0:00 "Hook"
  marker 0:12 #e05d44 "Demo"
  marker 0:20 Outro

  clip intro
    video: talk.mp4
    track: v1
    at: 0:00
    cut: 0:04.2..0:16.2
    fit: contain
    opacity: 0.9
    scale: 1.08
    pos: 10, -20.5
    crop: 0.05, 0.1, 0.05, 0.1
    fade-in: 0.3s
    fx: brightness 0.05, contrast 1.1, saturation 1.05, blur 4

  clip screen
    video: screen.mov
    track: v1
    at: 0:12
    cut: 0:00..0:12
    speed: 1.25
    muted: true
    lock: true

  clip slide
    image: diagram.png
    track: v2
    at: 0:05
    for: 4.5s
    fit: contain
    on: false

  clip title
    text: "How \\"Ladder\\" works\\nLine 2"
    track: v2
    at: 0:01 for 3s
    pos: bottom-left
    font: Inter
    size: 56
    weight: 600
    color: #eeeeee
    bg: #00000099
    align: left

  clip subs
    captions: bottom
    track: v3
    at: 0:00
      0:00.2..0:03.4 | Welcome to Ladder #1.
      0:03.6..0:06.8 | Everything is an object.

  clip ext-subs
    captions: captions.srt
    track: v3
    at: 0:07
    for: 5s

  clip bed
    audio: music.m4a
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
  @test cut.extra == ["author" => "jake"]

  @test length(cut.markers) == 3
  @test cut.markers[1] == Cuts.Marker(0.0, "Hook", "")
  @test cut.markers[2] == Cuts.Marker(12.0, "Demo", "#e05d44")
  @test cut.markers[3] == Cuts.Marker(20.0, "Outro", "")

  @test length(cut.clips) == 7

  intro = cut.clips[1]
  @test intro.id == "intro" && intro.kind == :video && intro.src == "talk.mp4"
  @test intro.track == "v1" && intro.at == 0.0
  @test intro.in_pt ≈ 4.2 && intro.out_pt ≈ 16.2 && intro.dur ≈ 12.0
  @test intro.fit == "contain" && intro.opacity ≈ 0.9 && intro.scale ≈ 1.08
  @test intro.pos == (10.0, -20.5)
  @test intro.crop == (0.05, 0.1, 0.05, 0.1)
  @test intro.fade_in ≈ 0.3
  @test intro.fx["brightness"] ≈ 0.05 && intro.fx["contrast"] ≈ 1.1
  @test intro.fx["saturation"] ≈ 1.05 && intro.fx["blur"] ≈ 4.0

  screen = cut.clips[2]
  @test screen.dur ≈ 12.0 / 1.25 && screen.speed ≈ 1.25
  @test screen.muted && screen.lock && screen.on

  slide = cut.clips[3]
  @test slide.kind == :image && slide.src == "diagram.png"
  @test slide.at ≈ 5.0 && slide.dur ≈ 4.5 && !slide.on && slide.fit == "contain"

  title = cut.clips[4]
  @test title.kind == :text && title.text == "How \"Ladder\" works\nLine 2"
  @test title.at ≈ 1.0 && title.dur ≈ 3.0
  @test title.pos == "bottom-left" && title.font == "Inter"
  @test title.font_size == 56.0 && title.font_weight == 600
  @test title.color == "#eeeeee" && title.bg == "#00000099" && title.align == "left"

  subs = cut.clips[5]
  @test subs.kind == :captions && subs.caption_style == "bottom" && subs.src == ""
  @test length(subs.cues) == 2
  @test subs.cues[1] == Cuts.CaptionCue(0.2, 3.4, "Welcome to Ladder #1.")
  @test subs.cues[2] == Cuts.CaptionCue(3.6, 6.8, "Everything is an object.")
  @test subs.dur ≈ 6.8

  ext_subs = cut.clips[6]
  @test ext_subs.kind == :captions && ext_subs.src == "captions.srt"
  @test ext_subs.at ≈ 7.0 && ext_subs.dur ≈ 5.0

  bed = cut.clips[7]
  @test bed.kind == :audio && bed.src == "music.m4a"
  @test bed.track == "a1" # defaulted because audio clip omitted track
  @test bed.gain_db ≈ -16.0 && bed.fade_out ≈ 1.5 && bed.dur ≈ 24.0

  # Round-trip stability and canonical idempotency
  formatted = Cuts.format_cut(cut)
  cut2, warnings2 = Cuts.parse_cut(formatted)
  @test isempty(warnings2)
  @test cut2.width == cut.width && cut2.height == cut.height && cut2.fps == cut.fps
  @test cut2.bg == cut.bg && cut2.work == cut.work && cut2.extra == cut.extra
  @test cut2.markers == cut.markers
  @test length(cut2.clips) == length(cut.clips)
  @test cut2.clips[1].in_pt ≈ intro.in_pt && cut2.clips[1].out_pt ≈ intro.out_pt
  @test cut2.clips[1].pos == intro.pos && cut2.clips[1].crop == intro.crop
  @test cut2.clips[1].fx == intro.fx
  @test cut2.clips[2].dur ≈ screen.dur && cut2.clips[2].speed ≈ screen.speed
  @test cut2.clips[3].dur ≈ slide.dur && !cut2.clips[3].on
  @test cut2.clips[4].text == title.text && cut2.clips[4].pos == title.pos
  @test cut2.clips[5].cues == subs.cues && cut2.clips[5].dur ≈ subs.dur
  @test cut2.clips[6].src == "captions.srt" && cut2.clips[6].dur ≈ 5.0
  @test cut2.clips[7].track == "a1" && cut2.clips[7].gain_db ≈ -16.0
  @test Cuts.format_cut(cut2) == formatted
end

@testset "duration inference, bare clip ids and gain variants" begin
  src = """
  clip
    text: "Hello"
    at: 0:02

  clip
    image: logo.png
    at: 0:00

  clip fast
    video: a.mp4
    cut: 0:02..0:10
    speed: 2

  clip explicit
    video: b.mp4
    cut: 0:00..0:10
    for: 4s
    gain: +3.5dB

  clip plain-gain
    audio: voice.wav
    track: a2
    cut: 0:00..0:05
    gain: -6
  """
  cut, warnings = Cuts.parse_cut(src)
  @test isempty(warnings)
  @test cut.clips[1].id == "clip-1" && cut.clips[1].dur == 3.0
  @test cut.clips[2].id == "clip-2" && cut.clips[2].dur == 3.0
  @test cut.clips[3].dur ≈ 4.0
  @test cut.clips[4].dur ≈ 4.0 && cut.clips[4].gain_db ≈ 3.5
  @test cut.clips[5].track == "a2" && cut.clips[5].gain_db ≈ -6.0

  # Explicit for on video clip survives round-trip
  cut2, w2 = Cuts.parse_cut(Cuts.format_cut(cut))
  @test isempty(w2)
  @test cut2.clips[4].dur ≈ 4.0
end

@testset "warnings and unknown key preservation" begin
  src = """
  size: bogus
  fps: -5
  work: 0:10..0:02
  header-meta: keep header
  marker notatime "Bad"
  clip a
    video: a.mp4
    at: nope
    cut: 0:10..0:02
    speed: 0
    opacity: 2.5
    fit: stretch
    pos: nowhere
    crop: 1, 2
    fx: badentry
    custom-note: keep me
    second-note: in order
  """
  cut, warnings = Cuts.parse_cut(src)
  @test length(warnings) >= 8
  @test all(w -> occursin(r"Line \d+:", w), warnings)
  @test cut.width == 1920 && cut.height == 1080
  @test cut.fps == 30.0
  @test cut.work === nothing
  @test cut.extra == ["header-meta" => "keep header"]
  @test isempty(cut.markers)
  c = cut.clips[1]
  @test c.at == 0.0 && c.in_pt == 0.0 && c.out_pt == 0.0
  @test c.speed == 1.0 && c.opacity == 1.0 && c.fit == "cover"
  @test c.extra == ["custom-note" => "keep me", "second-note" => "in order"]

  formatted = Cuts.format_cut(cut)
  @test occursin("header-meta: keep header", formatted)
  @test occursin("custom-note: keep me", formatted)
  @test occursin("second-note: in order", formatted)
end

@testset "SRT parsing and formatting" begin
  srt = """
  1
  00:00:00,200 --> 00:00:03,400
  Welcome to Ladder.

  2
  00:01:05,000 --> 00:01:08,750
  First line
  Second line
  """
  cues = Cuts.parse_srt(srt)
  @test length(cues) == 2
  @test cues[1] == Cuts.CaptionCue(0.2, 3.4, "Welcome to Ladder.")
  @test cues[2] == Cuts.CaptionCue(65.0, 68.75, "First line\nSecond line")

  out = Cuts.format_srt(cues)
  @test occursin("00:00:00,200 --> 00:00:03,400", out)
  @test occursin("00:01:05,000 --> 00:01:08,750", out)
  @test Cuts.parse_srt(out) == cues
  @test Cuts.format_srt(Cuts.CaptionCue[]) == ""

  # BOM, CRLF, dot milliseconds, and trailing positioning metadata
  srt2 = "\ufeff1\r\n00:00:01.500 --> 00:00:03.250 X1:40\r\nHello world\r\n"
  cues2 = Cuts.parse_srt(srt2)
  @test cues2 == [Cuts.CaptionCue(1.5, 3.25, "Hello world")]

  # Malformed SRT with missing stop timestamp must not throw
  srt_bad = "1\n00:00:01,000 --> \nBroken cue\n\n2\n00:00:02,000 --> 00:00:04,000\nGood cue\n"
  @test Cuts.parse_srt(srt_bad) == [Cuts.CaptionCue(2.0, 4.0, "Good cue")]
end

@testset "edge cases: paths with #, track before audio, fractional fps, marker ctors" begin
  @test Cuts.Marker(1.5, "A") == Cuts.Marker(at=1.5, label="A", color="")
  @test Cuts.Marker(1.5, "A", "#fff") == Cuts.Marker(at=1.5, label="A", color="#fff")

  cut = Cuts.Cut(fps=29.97)
  push!(cut.clips, Cuts.Clip(id="take #1", kind=:video, src="take #2.mp4", in_pt=0.0, out_pt=4.0, dur=4.0))
  push!(cut.clips, Cuts.Clip(id="aud-v2", kind=:audio, track="v2", src="sfx.wav", in_pt=0.0, out_pt=2.0, dur=2.0))
  push!(cut.clips, Cuts.Clip(id="cap-pipe", kind=:captions, track="v3", dur=4.0,
                             cues=[
                               Cuts.CaptionCue(0.0, 2.0, "Left | Right"),
                               Cuts.CaptionCue(2.0, 4.0, "Line 1\nLine 2\\end"),
                             ]))

  text = Cuts.format_cut(cut)
  cut2, w = Cuts.parse_cut(text)
  @test isempty(w)
  @test cut2.fps ≈ 29.97
  @test cut2.clips[1].id == "take #1" && cut2.clips[1].src == "take #2.mp4"
  @test cut2.clips[2].track == "v2"
  @test cut2.clips[3].cues == cut.clips[3].cues
  @test Cuts.format_cut(cut2) == text

  # format_dur boundary carry-over and non-finite guards
  @test Cuts.format_dur(59.9995) == "1:00"
  @test Cuts.format_dur(NaN) == "0s"
  @test Cuts.format_dur(Inf) == "0s"
  @test Cuts.format_dur(-2.0) == "0s"

  # format_bare_or_quoted quotes carriage returns
  @test Cuts.format_bare_or_quoted("a\rb") == "\"a\\rb\""

  # Unicode multi-byte inputs, empty keys, suffix variants, and captions extra key with .. and |
  tricky = """
  : empty header key
  clip c1
    video: a.mp4
    cut: 0:00..0:06
    speed: 1.5x
    : empty clip key

  clip c2
    text: "Styled"
    size: 48px
    weight: normal

  clip c3
    text: "Bold"
    weight: bold

  clip c4
    video: b.mp4
    speed: ½x
    size: ½px

  clip c5
    captions: bottom
    custom-note: a..b | c
      0:00..0:02 | First\\nSecond
  """
  cut3, w3 = Cuts.parse_cut(tricky)
  @test length(w3) == 4  # 2 empty keys + ½x + ½px
  @test isempty(cut3.extra)
  @test cut3.clips[1].speed ≈ 1.5 && cut3.clips[1].dur ≈ 4.0 && isempty(cut3.clips[1].extra)
  @test cut3.clips[2].font_size == 48.0 && cut3.clips[2].font_weight == 400
  @test cut3.clips[3].font_weight == 700
  @test cut3.clips[4].speed == 1.0 && cut3.clips[4].font_size == 48.0
  @test cut3.clips[5].extra == ["custom-note" => "a..b | c"]
  @test cut3.clips[5].cues == [Cuts.CaptionCue(0.0, 2.0, "First\nSecond")]
end

@testset "helpers: duration, track_order, unique_clip_id, deep_copy" begin
  cut = Cuts.default_cut()
  @test Cuts.duration(cut) == 0.0
  @test Cuts.unique_clip_id(cut) == "clip-1"
  @test Cuts.unique_clip_id(cut, "intro") == "intro"

  push!(cut.clips, Cuts.Clip(id="intro", at=2.0, dur=8.0, track="v1", fx=Dict("blur" => 1.0)))
  push!(cut.clips, Cuts.Clip(id="clip-1", at=0.0, dur=5.0, track="a1"))
  @test Cuts.clip_end(cut.clips[1]) == 10.0
  @test Cuts.duration(cut) == 10.0
  @test Cuts.unique_clip_id(cut) == "clip-2"
  @test Cuts.unique_clip_id(cut, "intro") == "intro-2"

  cut.work = (0.0, 15.0)
  @test Cuts.duration(cut) == 15.0

  @test Cuts.is_audio_track("a1") && Cuts.is_audio_track("A2")
  @test !Cuts.is_audio_track("v1") && !Cuts.is_audio_track("V3")
  @test Cuts.track_order("a1") == (0, 1)
  @test Cuts.track_order("a2") == (0, 2)
  @test Cuts.track_order("v1") == (1, 1)
  @test Cuts.track_order("v2") == (1, 2)
  @test sort(["v2", "a2", "v1", "a1", "v10"]; by=Cuts.track_order) == ["a1", "a2", "v1", "v2", "v10"]

  # deep_copy independence
  push!(cut.markers, Cuts.Marker(1.0, "M"))
  push!(cut.extra, "k" => "v")
  push!(cut.clips[1].cues, Cuts.CaptionCue(0.0, 1.0, "hi"))
  push!(cut.clips[1].extra, "note" => "x")

  cloned = Cuts.deep_copy(cut)
  @test cloned.width == cut.width && cloned.work == cut.work
  @test cloned.markers == cut.markers && cloned.extra == cut.extra
  @test cloned.clips[1].fx == cut.clips[1].fx
  @test cloned.clips[1].cues == cut.clips[1].cues

  # Mutating clone must not affect original
  cloned.width = 1280
  push!(cloned.markers, Cuts.Marker(2.0, "N"))
  push!(cloned.extra, "k2" => "v2")
  cloned.clips[1].at = 99.0
  cloned.clips[1].fx["blur"] = 9.0
  push!(cloned.clips[1].cues, Cuts.CaptionCue(1.0, 2.0, "bye"))
  push!(cloned.clips[1].extra, "note2" => "y")

  @test cut.width == 1920
  @test length(cut.markers) == 1
  @test length(cut.extra) == 1
  @test cut.clips[1].at == 2.0
  @test cut.clips[1].fx["blur"] == 1.0
  @test length(cut.clips[1].cues) == 1
  @test length(cut.clips[1].extra) == 1
end

@testset "Commands: Document lifecycle, open/save/reload" begin
  doc = Commands.Document()
  @test doc.path == ""
  @test doc.cursor == 0 && doc.saved_cursor == 0 && doc.version == 0
  @test !Commands.edited(doc)
  @test !Commands.can_undo(doc) && !Commands.can_redo(doc)
  @test Commands.undo_label(doc) == "" && Commands.redo_label(doc) == ""
  @test !Commands.undo!(doc) && !Commands.redo!(doc)

  mktempdir() do dir
    missing_path = joinpath(dir, "new.cut")
    d_new = Commands.open_document(missing_path)
    @test d_new.path == missing_path
    @test isempty(d_new.cut.clips) && isempty(d_new.warnings)
    @test !Commands.edited(d_new)

    Commands.add_clip!(d_new; id="c1", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=5.0)
    @test Commands.edited(d_new)
    Commands.save!(d_new)
    @test !Commands.edited(d_new)
    @test isfile(missing_path)

    # Re-open saved file
    d_loaded = Commands.open_document(missing_path)
    @test length(d_loaded.cut.clips) == 1
    @test d_loaded.cut.clips[1].id == "c1"
    @test isempty(d_loaded.warnings)
    @test !Commands.edited(d_loaded)

    # Reload from raw text (with warning) resets history and clears edited
    Commands.add_clip!(d_loaded; id="c2", kind=:text, text="Hi", at=5.0)
    @test Commands.edited(d_loaded) && Commands.can_undo(d_loaded)
    v_before = d_loaded.version
    Commands.reload_text!(d_loaded, "size: 1280x720\nfps: -1\nclip reloaded\n  text: \"Ok\"\n  at: 0:00 for 2s\n")
    @test d_loaded.cut.width == 1280 && d_loaded.cut.height == 720
    @test length(d_loaded.cut.clips) == 1 && d_loaded.cut.clips[1].id == "reloaded"
    @test length(d_loaded.warnings) == 1
    @test !Commands.can_undo(d_loaded) && !Commands.can_redo(d_loaded)
    @test d_loaded.cursor == 0 && d_loaded.saved_cursor == 0
    @test !Commands.edited(d_loaded)
    @test d_loaded.version == v_before + 1
  end

  # Saving without path throws
  @test_throws ErrorException Commands.save!(doc)
end

@testset "Commands: undo/redo, rollback, saved_cursor, MAX_HISTORY, nested batch!" begin
  doc = Commands.Document()
  Commands.add_clip!(doc; id="a", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=4.0)
  Commands.add_clip!(doc; id="b", kind=:video, src="b.mp4", at=4.0, in_pt=0.0, out_pt=4.0)
  @test doc.cursor == 2 && Commands.edited(doc)
  @test Commands.can_undo(doc) && !Commands.can_redo(doc)
  @test !isempty(Commands.undo_label(doc))

  # Save at cursor 2, undo to 1, branch with a new edit -> saved_cursor becomes -1
  Commands.mark_saved!(doc)
  @test !Commands.edited(doc)
  @test Commands.undo!(doc)
  @test doc.cursor == 1 && Commands.edited(doc) && Commands.can_redo(doc)
  @test !isempty(Commands.redo_label(doc))
  Commands.add_clip!(doc; id="c", kind=:video, src="c.mp4", at=4.0, in_pt=0.0, out_pt=3.0)
  @test doc.saved_cursor == -1
  @test Commands.edited(doc)
  @test !Commands.can_redo(doc)
  # Undoing back to cursor 0 still shows edited == true because saved branch was truncated
  @test Commands.undo!(doc)
  @test Commands.undo!(doc)
  @test doc.cursor == 0 && Commands.edited(doc)

  # Redo back to cursor 2 restores "c", not "b"
  @test Commands.redo!(doc) && Commands.redo!(doc)
  @test Commands.find_clip(doc.cut, "c") !== nothing
  @test Commands.find_clip(doc.cut, "b") === nothing

  # Rollback on error inside commit!
  v_before = doc.version
  len_before = length(doc.history)
  @test_throws ErrorException Commands.commit!(doc, "Fail op") do cut
    cut.width = 640
    error("boom")
  end
  @test doc.cut.width == 1920
  @test doc.version == v_before
  @test length(doc.history) == len_before

  # Nested batch! collapses into a single history entry
  doc2 = Commands.Document()
  Commands.batch!(doc2, "Outer batch") do
    Commands.add_clip!(doc2; id="x", kind=:video, src="x.mp4", at=0.0, in_pt=0.0, out_pt=5.0)
    Commands.batch!(doc2, "Inner batch") do
      Commands.move_clip!(doc2, "x"; at=2.0)
      Commands.set_prop!(doc2, "x"; opacity=0.5)
    end
  end
  @test length(doc2.history) == 1
  @test doc2.history[1].label == "Outer batch"
  @test doc2.batch_depth == 0 && doc2.batch_before === nothing
  @test Commands.find_clip(doc2.cut, "x").at == 2.0
  @test Commands.find_clip(doc2.cut, "x").opacity == 0.5
  @test Commands.undo!(doc2)
  @test isempty(doc2.cut.clips)
  @test Commands.redo!(doc2)
  @test Commands.find_clip(doc2.cut, "x").at == 2.0

  # Failed nested batch! rolls back everything cleanly
  @test_throws ErrorException Commands.batch!(doc2, "Failing outer") do
    Commands.move_clip!(doc2, "x"; at=10.0)
    Commands.batch!(doc2, "Failing inner") do
      Commands.set_prop!(doc2, "x"; opacity=0.1)
      error("inner failure")
    end
  end
  @test doc2.batch_depth == 0 && doc2.batch_before === nothing
  @test Commands.find_clip(doc2.cut, "x").at == 2.0
  @test Commands.find_clip(doc2.cut, "x").opacity == 0.5
  @test length(doc2.history) == 1

  # MAX_HISTORY trimming adjusts cursor and saved_cursor cleanly
  doc3 = Commands.Document()
  Commands.mark_saved!(doc3) # saved_cursor == 0
  for i in 1:(Commands.MAX_HISTORY + 5)
    Commands.commit!(doc3, "Step $i") do cut
      cut.width = 1000 + i
    end
  end
  @test length(doc3.history) == Commands.MAX_HISTORY
  @test doc3.cursor == Commands.MAX_HISTORY
  @test doc3.saved_cursor == -1  # initial saved state fell off the back
  @test Commands.edited(doc3)

  # When saved_cursor is within retained window, trimming shifts it down accurately
  doc4 = Commands.Document()
  for i in 1:10
    Commands.commit!(doc4, "Step $i") do cut
      cut.width = 1000 + i
    end
  end
  Commands.mark_saved!(doc4) # saved_cursor == 10
  for i in 11:(Commands.MAX_HISTORY + 3)
    Commands.commit!(doc4, "Step $i") do cut
      cut.width = 1000 + i
    end
  end
  @test length(doc4.history) == Commands.MAX_HISTORY
  @test doc4.saved_cursor == 7 # 10 - 3
  @test Commands.edited(doc4)
  # Undo back to cursor == 7 -> state matches saved state (width == 1010) and edited == false
  while doc4.cursor > 7
    Commands.undo!(doc4)
  end
  @test doc4.cut.width == 1010
  @test !Commands.edited(doc4)
end

@testset "Commands: add_clip!, move_clip!, delete_clips! (normal & ripple)" begin
  doc = Commands.Document()
  @test Commands.min_dur(doc.cut) ≈ 1.0 / 30.0

  # Auto unique IDs and defaults
  c1 = Commands.add_clip!(doc; kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=4.0)
  @test c1.id == "clip-1" && c1.dur ≈ 4.0 && c1.track == "v1"

  c2 = Commands.add_clip!(doc, Cuts.Clip(id="clip-1", kind=:video, src="b.mp4", at=4.0, in_pt=0.0, out_pt=4.0, dur=4.0))
  @test c2.id == "clip-1-2"

  ca = Commands.add_clip!(doc; id="bgm", kind=:audio, src="song.mp3", at=0.0, in_pt=0.0, out_pt=10.0)
  @test ca.track == "a1" && ca.dur ≈ 10.0

  ct = Commands.add_clip!(doc; id="title", kind=:text, text="Hello", at=1.0)
  @test ct.dur ≈ 3.0 && ct.track == "v1"

  # Empty placeholder captions clip allowed with dur=0
  cc = Commands.add_clip!(doc, Cuts.Clip(id="empty-subs", kind=:captions))
  @test cc.dur == 0.0

  # Validation rejections
  @test_throws ErrorException Commands.add_clip!(doc; kind=:video, src="a.mp4", at=-1.0, dur=2.0)
  @test_throws ErrorException Commands.add_clip!(doc; kind=:video, src="a.mp4", at=0.0, dur=0.001)
  @test_throws ErrorException Commands.add_clip!(doc; kind=:video, src="a.mp4", at=0.0, dur=2.0, speed=0.0)
  @test_throws ErrorException Commands.add_clip!(doc; kind=:video, src="a.mp4", at=0.0, dur=2.0, speed=-1.0)

  # move_clip!
  Commands.move_clip!(doc, "title"; at=2.5, track="v2")
  @test Commands.find_clip(doc.cut, "title").at == 2.5
  @test Commands.find_clip(doc.cut, "title").track == "v2"
  @test_throws ErrorException Commands.move_clip!(doc, "title"; at=-0.5)
  @test_throws ErrorException Commands.move_clip!(doc, "title"; track="")
  @test_throws ErrorException Commands.move_clip!(doc, "missing"; at=1.0)

  # Locked clip cannot be moved or deleted
  Commands.set_prop!(doc, "title"; lock=true)
  @test_throws ErrorException Commands.move_clip!(doc, "title"; at=3.0)
  @test_throws ErrorException Commands.delete_clips!(doc, ["title"])
  @test Commands.find_clip(doc.cut, "title") !== nothing

  # Ripple delete tests
  rdoc = Commands.Document()
  Commands.add_clip!(rdoc; id="a", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=4.0)
  Commands.add_clip!(rdoc; id="b", kind=:video, src="b.mp4", at=4.0, in_pt=0.0, out_pt=3.0)
  Commands.add_clip!(rdoc; id="c", kind=:video, src="c.mp4", at=7.0, in_pt=0.0, out_pt=5.0)
  Commands.add_clip!(rdoc; id="d", kind=:video, src="d.mp4", at=12.0, in_pt=0.0, out_pt=2.0)
  Commands.add_clip!(rdoc; id="aud", kind=:audio, src="m.wav", at=4.0, in_pt=0.0, out_pt=6.0)

  # Lock upstream clip "a": ripple deleting "b" does NOT move "a", so it succeeds
  Commands.set_prop!(rdoc, "a"; lock=true)
  n = Commands.delete_clips!(rdoc, ["b"]; ripple=true)
  @test n == 1
  @test Commands.find_clip(rdoc.cut, "b") === nothing
  @test Commands.find_clip(rdoc.cut, "a").at ≈ 0.0
  @test Commands.find_clip(rdoc.cut, "c").at ≈ 4.0
  @test Commands.find_clip(rdoc.cut, "d").at ≈ 9.0
  @test Commands.find_clip(rdoc.cut, "aud").at ≈ 4.0  # different track untouched
  Commands.undo!(rdoc)

  # Lock downstream clip "d": ripple deleting "b" would have to move "d" -> reject & rollback!
  Commands.set_prop!(rdoc, "d"; lock=true)
  @test_throws ErrorException Commands.delete_clips!(rdoc, ["b"]; ripple=true)
  @test Commands.find_clip(rdoc.cut, "b") !== nothing
  @test Commands.find_clip(rdoc.cut, "c").at ≈ 7.0
  Commands.set_prop!(rdoc, "d"; lock=false)

  # Non-contiguous multi-clip ripple delete ("b" [4..7] and "d" [12..14])
  # Plus another clip after "d" to verify both gaps close
  Commands.add_clip!(rdoc; id="e", kind=:video, src="e.mp4", at=14.0, in_pt=0.0, out_pt=3.0)
  n2 = Commands.delete_clips!(rdoc, ["b", "d"]; ripple=true)
  @test n2 == 2
  @test Commands.find_clip(rdoc.cut, "c").at ≈ 4.0
  @test Commands.find_clip(rdoc.cut, "e").at ≈ 9.0

  # Ripple delete rejects when a surviving clip crosses into removed interval
  xdoc = Commands.Document()
  Commands.add_clip!(xdoc; id="del", kind=:video, src="a.mp4", at=2.0, in_pt=0.0, out_pt=6.0)
  Commands.add_clip!(xdoc; id="cross", kind=:video, src="b.mp4", at=4.0, in_pt=0.0, out_pt=5.0)
  @test_throws ErrorException Commands.delete_clips!(xdoc, ["del"]; ripple=true)
  @test Commands.find_clip(xdoc.cut, "del") !== nothing
end

@testset "Commands: trim_clip! (normal, ripple, speed, clamping)" begin
  doc = Commands.Document()
  Commands.add_clip!(doc; id="v1", kind=:video, src="a.mp4", at=2.0, in_pt=2.0, out_pt=12.0, speed=2.0)
  # dur = (12 - 2) / 2 = 5.0, occupies [2.0, 7.0]
  Commands.add_clip!(doc; id="v2", kind=:video, src="b.mp4", at=7.0, in_pt=0.0, out_pt=4.0)

  # Normal in_delta (+1.0s): in_pt advances by 1*2 = 2 -> 4.0, dur becomes 4.0, at becomes 3.0; v2 stays at 7.0
  Commands.trim_clip!(doc, "v1"; in_delta=1.0)
  v1 = Commands.find_clip(doc.cut, "v1")
  @test v1.in_pt ≈ 4.0 && v1.out_pt ≈ 12.0 && v1.dur ≈ 4.0 && v1.at ≈ 3.0
  @test Commands.find_clip(doc.cut, "v2").at ≈ 7.0

  # Extend left past in_pt == 0 (-5.0s requested, only 4.0/2.0 = 2.0s available before in_pt hits 0)
  Commands.trim_clip!(doc, "v1"; in_delta=-5.0)
  v1 = Commands.find_clip(doc.cut, "v1")
  @test v1.in_pt ≈ 0.0 && v1.dur ≈ 6.0 && v1.at ≈ 1.0

  # Ripple in_delta (+1.0s): at stays at 1.0, in_pt -> 2.0, dur -> 5.0, v2 shifts left by 1.0 -> 6.0
  Commands.trim_clip!(doc, "v1"; in_delta=1.0, ripple=true)
  v1 = Commands.find_clip(doc.cut, "v1")
  @test v1.at ≈ 1.0 && v1.in_pt ≈ 2.0 && v1.dur ≈ 5.0
  @test Commands.find_clip(doc.cut, "v2").at ≈ 6.0

  # Ripple out_delta (-2.0s): dur -> 3.0, out_pt -> 12 - 4 = 8.0, v2 shifts left by 2.0 -> 4.0
  Commands.trim_clip!(doc, "v1"; out_delta=-2.0, ripple=true)
  v1 = Commands.find_clip(doc.cut, "v1")
  @test v1.dur ≈ 3.0 && v1.out_pt ≈ 8.0 && v1.at ≈ 1.0
  @test Commands.find_clip(doc.cut, "v2").at ≈ 4.0

  # Ripple out_delta (+1.5s): dur -> 4.5, out_pt -> 11.0, v2 shifts right by 1.5 -> 5.5
  Commands.trim_clip!(doc, "v1"; out_delta=1.5, ripple=true)
  v1 = Commands.find_clip(doc.cut, "v1")
  @test v1.dur ≈ 4.5 && v1.out_pt ≈ 11.0
  @test Commands.find_clip(doc.cut, "v2").at ≈ 5.5

  # Trimming below min_dur rejects
  @test_throws ErrorException Commands.trim_clip!(doc, "v1"; out_delta=-4.49)
  @test_throws ErrorException Commands.trim_clip!(doc, "v1"; in_delta=4.49)

  # Ripple trim rejects if downstream clip is locked
  Commands.set_prop!(doc, "v2"; lock=true)
  @test_throws ErrorException Commands.trim_clip!(doc, "v1"; out_delta=-1.0, ripple=true)
  @test Commands.find_clip(doc.cut, "v1").dur ≈ 4.5
  @test Commands.find_clip(doc.cut, "v2").at ≈ 5.5
end

@testset "Commands: split_clip! (video & captions) and slip_clip!" begin
  doc = Commands.Document()
  Commands.add_clip!(doc; id="intro", kind=:video, src="talk.mp4", at=1.0, in_pt=2.0, out_pt=14.0,
                     speed=1.5, fade_in=1.0, fade_out=1.0)
  # dur = 12 / 1.5 = 8.0, occupies [1.0, 9.0]

  head, tail = Commands.split_clip!(doc, "intro", 4.0)
  @test head.id == "intro" && tail.id == "intro-2"
  @test head.at ≈ 1.0 && head.dur ≈ 3.0
  @test head.in_pt ≈ 2.0 && head.out_pt ≈ 2.0 + 3.0 * 1.5
  @test head.fade_in ≈ 1.0 && head.fade_out == 0.0
  @test tail.at ≈ 4.0 && tail.dur ≈ 5.0
  @test tail.in_pt ≈ 6.5 && tail.out_pt ≈ 14.0
  @test tail.fade_in == 0.0 && tail.fade_out ≈ 1.0

  # Splitting too close to edges rejects
  @test_throws ErrorException Commands.split_clip!(doc, "intro", 1.01)
  @test_throws ErrorException Commands.split_clip!(doc, "intro", 3.99)
  @test_throws ErrorException Commands.split_clip!(doc, "intro", 0.5)

  # Split with explicit tail_id and fade clamping
  head2, tail2 = Commands.split_clip!(doc, "intro", 1.5; tail_id="mid")
  @test tail2.id == "mid"
  @test head2.dur ≈ 0.5 && head2.fade_in ≈ 0.5  # clamped from 1.0 to 0.5

  # Split captions clip cleanly across boundary
  cues = [
    Cuts.CaptionCue(0.0, 2.0, "Before"),
    Cuts.CaptionCue(2.5, 5.5, "Straddling"),
    Cuts.CaptionCue(6.0, 8.0, "After"),
  ]
  Commands.add_clip!(doc; id="subs", kind=:captions, track="v3", at=10.0, dur=8.0, cues=cues)
  ch, ct = Commands.split_clip!(doc, "subs", 14.0)  # local_split = 4.0
  @test ch.at ≈ 10.0 && ch.dur ≈ 4.0
  @test ct.at ≈ 14.0 && ct.dur ≈ 4.0
  @test ch.cues == [Cuts.CaptionCue(0.0, 2.0, "Before"), Cuts.CaptionCue(2.5, 4.0, "Straddling")]
  @test ct.cues == [Cuts.CaptionCue(0.0, 1.5, "Straddling"), Cuts.CaptionCue(2.0, 4.0, "After")]

  # slip_clip!
  sdoc = Commands.Document()
  Commands.add_clip!(sdoc; id="v", kind=:video, src="a.mp4", at=3.0, in_pt=2.0, out_pt=10.0, speed=2.0)
  # dur = 4.0, src_dur = 8.0
  Commands.slip_clip!(sdoc, "v", 1.0) # shift = +2.0
  v = Commands.find_clip(sdoc.cut, "v")
  @test v.at ≈ 3.0 && v.dur ≈ 4.0 && v.in_pt ≈ 4.0 && v.out_pt ≈ 12.0

  # Slip backward past 0 clamps in_pt to 0 while keeping src_dur == 8.0
  Commands.slip_clip!(sdoc, "v", -10.0)
  v = Commands.find_clip(sdoc.cut, "v")
  @test v.at ≈ 3.0 && v.dur ≈ 4.0 && v.in_pt ≈ 0.0 && v.out_pt ≈ 8.0

  # Cannot slip text clip or locked clip
  Commands.add_clip!(sdoc; id="t", kind=:text, text="Hi", at=0.0)
  @test_throws ErrorException Commands.slip_clip!(sdoc, "t", 1.0)
  Commands.set_prop!(sdoc, "v"; lock=true)
  @test_throws ErrorException Commands.slip_clip!(sdoc, "v", 1.0)
end

@testset "Commands: set_prop! (lock toggle, speed recalc, validation)" begin
  doc = Commands.Document()
  Commands.add_clip!(doc; id="v", kind=:video, src="a.mp4", at=0.0, in_pt=2.0, out_pt=10.0)
  @test Commands.find_clip(doc.cut, "v").dur ≈ 8.0

  # Speed change recalculates dur
  Commands.set_prop!(doc, "v"; speed=2.0)
  v = Commands.find_clip(doc.cut, "v")
  @test v.speed ≈ 2.0 && v.dur ≈ 4.0

  # Speed change with explicit dur keeps explicit dur
  Commands.set_prop!(doc, "v"; speed=1.0, dur=5.0)
  v = Commands.find_clip(doc.cut, "v")
  @test v.speed ≈ 1.0 && v.dur ≈ 5.0

  # Various valid properties
  Commands.set_prop!(doc, "v";
    gain_db=-6.0, muted=true, on=false, opacity=0.75, scale=1.2,
    pos="bottom-left", crop=(0.1, 0.0, 0.1, 0.0), fade_in=0.5, fade_out=0.25,
    fx=Dict("blur" => 3.0), fit="contain", track="v2"
  )
  v = Commands.find_clip(doc.cut, "v")
  @test v.gain_db ≈ -6.0 && v.muted && !v.on && v.opacity ≈ 0.75 && v.scale ≈ 1.2
  @test v.pos == "bottom-left" && v.crop == (0.1, 0.0, 0.1, 0.0)
  @test v.fade_in ≈ 0.5 && v.fade_out ≈ 0.25 && v.fx["blur"] ≈ 3.0
  @test v.fit == "contain" && v.track == "v2"

  Commands.set_prop!(doc, "v"; pos=(12.0, -4.5), crop=nothing)
  @test Commands.find_clip(doc.cut, "v").pos == (12.0, -4.5)
  @test Commands.find_clip(doc.cut, "v").crop === nothing

  # Lock & unlock rules
  Commands.set_prop!(doc, "v"; lock=true)
  @test Commands.find_clip(doc.cut, "v").lock
  @test_throws ErrorException Commands.set_prop!(doc, "v"; opacity=0.2)
  @test_throws ErrorException Commands.set_prop!(doc, "v"; lock=false, opacity=0.2)
  @test Commands.find_clip(doc.cut, "v").lock  # still locked after failed edit
  Commands.set_prop!(doc, "v"; lock=false)
  @test !Commands.find_clip(doc.cut, "v").lock
  Commands.set_prop!(doc, "v"; opacity=0.2)
  @test Commands.find_clip(doc.cut, "v").opacity ≈ 0.2

  # Unknown prop and invalid values reject
  @test_throws ErrorException Commands.set_prop!(doc, "v"; nonexistent=1)
  @test_throws ErrorException Commands.set_prop!(doc, "v"; opacity=1.5)
  @test_throws ErrorException Commands.set_prop!(doc, "v"; fit="stretch")
  @test_throws ErrorException Commands.set_prop!(doc, "v"; align="justify")
end

@testset "Commands: cut_ranges! (keep=false and keep=true)" begin
  # keep=false with overlapping/unsorted ranges inside a single clip
  doc = Commands.Document()
  Commands.add_clip!(doc; id="talk", kind=:video, src="talk.mp4", at=0.0, in_pt=0.0, out_pt=20.0)
  Commands.add_clip!(doc; id="bgm", kind=:audio, src="bgm.wav", at=0.0, in_pt=0.0, out_pt=20.0)

  hist_before = length(doc.history)
  Commands.cut_ranges!(doc, [(10.0, 14.0), (2.0, 5.0), (4.0, 6.0)]; keep=false, track="v1")
  # Merged removed intervals: [2, 6] (4s) and [10, 14] (4s) -> kept: [0..2], [6..10], [14..20] = 12s
  @test length(doc.history) == hist_before + 1  # single batch undo entry!
  v1_clips = sort(filter(c -> c.track == "v1", doc.cut.clips); by=c -> c.at)
  @test length(v1_clips) == 3
  @test v1_clips[1].at ≈ 0.0 && v1_clips[1].dur ≈ 2.0 && v1_clips[1].in_pt ≈ 0.0 && v1_clips[1].out_pt ≈ 2.0
  @test v1_clips[2].at ≈ 2.0 && v1_clips[2].dur ≈ 4.0 && v1_clips[2].in_pt ≈ 6.0 && v1_clips[2].out_pt ≈ 10.0
  @test v1_clips[3].at ≈ 6.0 && v1_clips[3].dur ≈ 6.0 && v1_clips[3].in_pt ≈ 14.0 && v1_clips[3].out_pt ≈ 20.0
  # Audio track untouched
  @test Commands.find_clip(doc.cut, "bgm").dur ≈ 20.0

  # Single undo restores original clip completely
  @test Commands.undo!(doc)
  @test length(filter(c -> c.track == "v1", doc.cut.clips)) == 1
  @test Commands.find_clip(doc.cut, "talk").dur ≈ 20.0

  # keep=true: keep only [2..5] and [12..16] -> tightly joined at [0..3] and [3..7]
  Commands.cut_ranges!(doc, [(12.0, 16.0), (2.0, 5.0)]; keep=true, track="v1")
  v1_kept = sort(filter(c -> c.track == "v1", doc.cut.clips); by=c -> c.at)
  @test length(v1_kept) == 2
  @test v1_kept[1].at ≈ 0.0 && v1_kept[1].dur ≈ 3.0 && v1_kept[1].in_pt ≈ 2.0 && v1_kept[1].out_pt ≈ 5.0
  @test v1_kept[2].at ≈ 3.0 && v1_kept[2].dur ≈ 4.0 && v1_kept[2].in_pt ≈ 12.0 && v1_kept[2].out_pt ≈ 16.0

  # Undo once restores [0..20]
  @test Commands.undo!(doc)
  @test Commands.find_clip(doc.cut, "talk").dur ≈ 20.0

  # Locked clip on track rejects and rolls back entire cut_ranges!
  Commands.set_prop!(doc, "talk"; lock=true)
  @test_throws ErrorException Commands.cut_ranges!(doc, [(2.0, 5.0)]; keep=false, track="v1")
  @test length(filter(c -> c.track == "v1", doc.cut.clips)) == 1
  @test Commands.find_clip(doc.cut, "talk").dur ≈ 20.0

  # Multi-clip + gap with keep=true joins kept pieces tightly and clears empty ranges
  gdoc = Commands.Document()
  Commands.add_clip!(gdoc; id="a", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=4.0)
  Commands.add_clip!(gdoc; id="b", kind=:video, src="b.mp4", at=6.0, in_pt=0.0, out_pt=4.0)
  Commands.cut_ranges!(gdoc, [(1.0, 3.0), (7.0, 9.0)]; keep=true, track="v1")
  gclips = sort(filter(c -> c.track == "v1", gdoc.cut.clips); by=c -> c.at)
  @test length(gclips) == 2
  @test gclips[1].at ≈ 0.0 && gclips[1].dur ≈ 2.0 && gclips[1].in_pt ≈ 1.0 && gclips[1].out_pt ≈ 3.0
  @test gclips[2].at ≈ 2.0 && gclips[2].dur ≈ 2.0 && gclips[2].in_pt ≈ 1.0 && gclips[2].out_pt ≈ 3.0

  # keep=true with empty ranges clears the track
  Commands.cut_ranges!(gdoc, Tuple{Float64,Float64}[]; keep=true, track="v1")
  @test isempty(gdoc.cut.clips)
  Commands.undo!(gdoc)
  @test length(gdoc.cut.clips) == 2

  # Caught inner error inside batch! rolls back inner partial mutation
  bdoc = Commands.Document()
  Commands.add_clip!(bdoc; id="k", kind=:video, src="k.mp4", at=0.0, in_pt=2.0, out_pt=6.0)
  Commands.batch!(bdoc, "Outer survives inner failure") do
    Commands.set_prop!(bdoc, "k"; opacity=0.8)
    try
      Commands.batch!(bdoc, "Inner fail") do
        Commands.set_prop!(bdoc, "k"; opacity=0.3, out_pt=1.0) # out_pt < in_pt fails
      end
    catch
    end
  end
  @test Commands.find_clip(bdoc.cut, "k").opacity ≈ 0.8
  @test Commands.find_clip(bdoc.cut, "k").out_pt ≈ 6.0
end

@testset "Commands: markers, work range, project settings" begin
  doc = Commands.Document()
  Commands.add_marker!(doc, 2.5, "Intro"; color="#ff0000")
  Commands.add_marker!(doc, 10.0, "Demo")
  @test length(doc.cut.markers) == 2
  @test doc.cut.markers[1] == Cuts.Marker(2.5, "Intro", "#ff0000")
  @test_throws ErrorException Commands.add_marker!(doc, -1.0, "Bad")

  # Delete by index and by at
  Commands.delete_marker!(doc, 1)
  @test length(doc.cut.markers) == 1 && doc.cut.markers[1].label == "Demo"
  Commands.delete_marker!(doc; at=10.0)
  @test isempty(doc.cut.markers)
  @test_throws ErrorException Commands.delete_marker!(doc, 1)
  @test_throws ErrorException Commands.delete_marker!(doc; at=5.0)

  # Work range
  Commands.set_work!(doc, (1.0, 12.5))
  @test doc.cut.work == (1.0, 12.5)
  Commands.set_work!(doc, nothing)
  @test doc.cut.work === nothing
  @test_throws ErrorException Commands.set_work!(doc, (10.0, 5.0))
  @test_throws ErrorException Commands.set_work!(doc, (-1.0, 5.0))

  # Project settings
  Commands.set_project!(doc; width=1280, height=720, fps=60, bg="#112233")
  @test doc.cut.width == 1280 && doc.cut.height == 720
  @test doc.cut.fps == 60.0 && doc.cut.bg == "#112233"
  @test_throws ErrorException Commands.set_project!(doc; width=0)
  @test_throws ErrorException Commands.set_project!(doc; fps=-30)
  @test_throws ErrorException Commands.set_project!(doc; bg="")

  # Undo reverts project settings
  @test Commands.undo!(doc)
  @test doc.cut.width == 1920 && doc.cut.fps == 30.0
end

@testset "Commands: review regressions (atomic save, captions trim, validation, no-ops, batch guards)" begin
  # 1. Atomic save!(doc, new_path) creates parent dirs, updates path, leaves no stray temp files
  mktempdir() do dir
    doc = Commands.Document()
    Commands.add_clip!(doc; id="a", kind=:text, text="Hello", at=0.0)
    target = joinpath(dir, "nested", "project.cut")
    Commands.save!(doc, target)
    @test doc.path == target
    @test !Commands.edited(doc)
    @test isfile(target)
    @test readdir(joinpath(dir, "nested")) == ["project.cut"]
    # Overwriting an existing file atomically also leaves only the target file
    Commands.set_prop!(doc, "a"; text="Updated")
    @test Commands.edited(doc)
    Commands.save!(doc)
    @test !Commands.edited(doc)
    @test readdir(joinpath(dir, "nested")) == ["project.cut"]
    @test occursin("Updated", read(target, String))
  end

  # 2. split_clip! with explicit dur > (out_pt - in_pt)/speed keeps tail.out_pt >= tail.in_pt
  sdoc = Commands.Document()
  Commands.add_clip!(sdoc, Cuts.Clip(id="v", kind=:video, src="a.mp4", at=0.0, dur=10.0,
                                     in_pt=0.0, out_pt=4.0, speed=1.0))
  h, t = Commands.split_clip!(sdoc, "v", 6.0)
  @test h.in_pt ≈ 0.0 && h.out_pt ≈ 6.0 && h.dur ≈ 6.0
  @test t.in_pt ≈ 6.0 && t.out_pt ≈ 6.0 && t.out_pt >= t.in_pt && t.dur ≈ 4.0

  # 3. trim_clip! on :captions shifts cues and clips/drops outside [0, new_dur]
  cdoc = Commands.Document()
  cues = [
    Cuts.CaptionCue(0.0, 2.0, "A"),
    Cuts.CaptionCue(2.0, 5.0, "B"),
    Cuts.CaptionCue(6.0, 8.0, "C"),
  ]
  Commands.add_clip!(cdoc; id="caps", kind=:captions, track="v3", at=2.0, dur=8.0, cues=cues)
  # Left trim inward by +3.0 -> A dropped, B clipped to [0, 2], C shifted to [3, 5]
  Commands.trim_clip!(cdoc, "caps"; in_delta=3.0)
  caps = Commands.find_clip(cdoc.cut, "caps")
  @test caps.at ≈ 5.0 && caps.dur ≈ 5.0
  @test caps.cues == [Cuts.CaptionCue(0.0, 2.0, "B"), Cuts.CaptionCue(3.0, 5.0, "C")]
  # Right trim inward by -1.5 (new_dur = 3.5) -> C clipped to [3.0, 3.5]
  Commands.trim_clip!(cdoc, "caps"; out_delta=-1.5)
  caps = Commands.find_clip(cdoc.cut, "caps")
  @test caps.dur ≈ 3.5
  @test caps.cues == [Cuts.CaptionCue(0.0, 2.0, "B"), Cuts.CaptionCue(3.0, 3.5, "C")]
  # Left extend outward by -1.0 -> cues shift right by +1.0
  Commands.trim_clip!(cdoc, "caps"; in_delta=-1.0)
  caps = Commands.find_clip(cdoc.cut, "caps")
  @test caps.at ≈ 4.0 && caps.dur ≈ 4.5
  @test caps.cues == [Cuts.CaptionCue(1.0, 3.0, "B"), Cuts.CaptionCue(4.0, 4.5, "C")]

  # 4. Comprehensive validation in add_clip! & set_prop!, fade clamping, whitespace-only id
  vdoc = Commands.Document()
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:video, src="a.mp4", dur=2.0, gain_db=Inf))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:video, src="a.mp4", dur=2.0, fit="stretch"))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:text, text="x", dur=2.0, align="justify"))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:captions, dur=2.0, caption_style="left"))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:text, text="x", dur=2.0, font_size=0.0))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:text, text="x", dur=2.0, font_weight=0))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:video, src="a.mp4", dur=2.0, fx=Dict("" => 1.0)))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:video, src="a.mp4", dur=2.0, fx=Dict("blur" => NaN)))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:captions, dur=2.0, cues=[Cuts.CaptionCue(0.0, Inf, "bad")]))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:captions, dur=2.0, cues=[Cuts.CaptionCue(2.0, 1.0, "rev")]))
  @test_throws ErrorException Commands.add_clip!(vdoc, Cuts.Clip(kind=:video, src="a.mp4", dur=2.0, in_pt=5.0, out_pt=0.0))

  # Whitespace-only id gets auto-assigned and fades clamp to dur on add_clip! and set_prop!
  wc = Commands.add_clip!(vdoc; id="   ", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=4.0,
                          fade_in=10.0, fade_out=8.0)
  @test wc.id == "clip-1" && wc.fade_in ≈ 4.0 && wc.fade_out ≈ 4.0
  Commands.set_prop!(vdoc, wc.id; speed=2.0) # dur -> 2.0, fades clamp to 2.0
  wc = Commands.find_clip(vdoc.cut, "clip-1")
  @test wc.dur ≈ 2.0 && wc.fade_in ≈ 2.0 && wc.fade_out ≈ 2.0
  Commands.set_prop!(vdoc, wc.id; dur=1.0)
  wc = Commands.find_clip(vdoc.cut, "clip-1")
  @test wc.fade_in ≈ 1.0 && wc.fade_out ≈ 1.0
  @test_throws ErrorException Commands.set_prop!(vdoc, wc.id; fx=Dict("  " => 1.0))
  @test_throws ErrorException Commands.set_prop!(vdoc, wc.id; cues=[Cuts.CaptionCue(-1.0, 1.0, "neg")])

  # 5. cut_ranges! no-ops, 0-duration boundary preservation, and sub-frame overhangs
  ndoc = Commands.Document()
  # Empty track no-op
  Commands.cut_ranges!(ndoc, [(0.0, 5.0)]; keep=false, track="v1")
  @test isempty(ndoc.history) && ndoc.version == 0
  Commands.add_clip!(ndoc; id="main", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=10.0)
  h0, v0 = length(ndoc.history), ndoc.version
  # Ranges strictly past track_end -> no history entry or version bump
  Commands.cut_ranges!(ndoc, [(10.0, 15.0), (20.0, 25.0)]; keep=false, track="v1")
  @test length(ndoc.history) == h0 && ndoc.version == v0

  # 0-duration clips sitting on cut boundaries lo / hi survive (hi shifts left), interior deleted
  zdoc = Commands.Document()
  Commands.add_clip!(zdoc, Cuts.Clip(id="z-lo", kind=:captions, track="v1", at=2.0, dur=0.0))
  Commands.add_clip!(zdoc, Cuts.Clip(id="z-mid", kind=:captions, track="v1", at=3.0, dur=0.0))
  Commands.add_clip!(zdoc, Cuts.Clip(id="z-hi", kind=:captions, track="v1", at=5.0, dur=0.0))
  Commands.cut_ranges!(zdoc, [(2.0, 5.0)]; keep=false, track="v1")
  @test Commands.find_clip(zdoc.cut, "z-lo") !== nothing && Commands.find_clip(zdoc.cut, "z-lo").at ≈ 2.0
  @test Commands.find_clip(zdoc.cut, "z-mid") === nothing
  @test Commands.find_clip(zdoc.cut, "z-hi") !== nothing && Commands.find_clip(zdoc.cut, "z-hi").at ≈ 2.0

  # Sub-frame boundary overhang trimming on left and right edges
  odoc = Commands.Document()
  Commands.add_clip!(odoc; id="v", kind=:video, src="a.mp4", at=0.0, in_pt=0.0, out_pt=10.0)
  Commands.cut_ranges!(odoc, [(0.01, 0.02)]; keep=false, track="v1")
  v = Commands.find_clip(odoc.cut, "v")
  @test v !== nothing && v.at ≈ 0.01 && v.dur ≈ 9.98 && v.in_pt ≈ 0.02
  Commands.undo!(odoc)
  Commands.cut_ranges!(odoc, [(9.98, 9.99)]; keep=false, track="v1")
  v = Commands.find_clip(odoc.cut, "v")
  @test v !== nothing && v.at ≈ 0.0 && v.dur ≈ 9.98 && v.out_pt ≈ 9.98

  # 6. No-op commands skip empty history entries; undo!/redo! rejected inside active batch!
  noop_doc = Commands.Document()
  Commands.add_clip!(noop_doc; id="x", kind=:video, src="a.mp4", at=1.0, in_pt=0.0, out_pt=5.0)
  h1, v1 = length(noop_doc.history), noop_doc.version
  Commands.move_clip!(noop_doc, "x")
  Commands.trim_clip!(noop_doc, "x"; in_delta=0.0, out_delta=0.0)
  Commands.slip_clip!(noop_doc, "x", 0.0)
  Commands.set_project!(noop_doc)
  @test length(noop_doc.history) == h1 && noop_doc.version == v1

  @test_throws ErrorException Commands.batch!(noop_doc, "Bad undo in batch") do
    Commands.move_clip!(noop_doc, "x"; at=4.0)
    Commands.undo!(noop_doc)
  end
  @test noop_doc.batch_depth == 0 && Commands.find_clip(noop_doc.cut, "x").at ≈ 1.0

  Commands.move_clip!(noop_doc, "x"; at=2.0)
  Commands.undo!(noop_doc)
  @test Commands.can_redo(noop_doc)
  @test_throws ErrorException Commands.batch!(noop_doc, "Bad redo in batch") do
    Commands.redo!(noop_doc)
  end
  @test noop_doc.batch_depth == 0 && Commands.find_clip(noop_doc.cut, "x").at ≈ 1.0
end

@testset "Media: cache keys, path resolution, media_kind, fps parsing & TranscriptStore" begin
  @test Media.cache_dir("/tmp/project/film.cut") == normpath("/tmp/project/.cut-cache")
  @test Media.resolve_path("/abs/clip.mp4", "/base/dir") == "/abs/clip.mp4"
  @test Media.resolve_path("clips/a.mp4", "/base/dir") == normpath("/base/dir/clips/a.mp4")
  @test Media.resolve_path("../shared/b.mov", "/base/dir") == normpath("/base/shared/b.mov")

  @test Media.media_kind("talk.mp4") == :video
  @test Media.media_kind("CLIP.MOV") == :video
  @test Media.media_kind("clip.webm") == :video
  @test Media.media_kind("voice.m4a") == :audio
  @test Media.media_kind("song.WAV") == :audio
  @test Media.media_kind("sound.caf") == :audio
  @test Media.media_kind("slide.png") == :image
  @test Media.media_kind("photo.JPEG") == :image
  @test Media.media_kind("film.cut") == :other
  @test Media.media_kind("notes.txt") == :other

  @test Media.parse_fps("30000/1001") ≈ 30000.0 / 1001.0
  @test Media.parse_fps("30/1") ≈ 30.0
  @test Media.parse_fps("24") ≈ 24.0
  @test Media.parse_fps("0/0") == 0.0
  @test Media.parse_fps("30/0") == 0.0
  @test Media.parse_fps("N/A") == 0.0
  @test Media.parse_fps("") == 0.0
  @test Media.parse_fps(nothing) == 0.0
  @test Media.parse_fps(true) == 0.0
  @test Media.parse_fps(false) == 0.0

  mktempdir() do dir
    # source_key on nonexistent path is deterministic and valid hex
    missing_file = joinpath(dir, "does_not_exist.mp4")
    km1 = Media.source_key(missing_file)
    km2 = Media.source_key(missing_file)
    @test km1 == km2
    @test length(km1) == 16 && all(c -> c in "0123456789abcdef", km1)

    f = joinpath(dir, "sample.mp4")
    write(f, "hello")
    k1 = Media.source_key(f)
    k2 = Media.source_key(f)
    @test k1 == k2
    @test !isempty(k1) && all(c -> c in "0123456789abcdef", k1)

    # Modifying file invalidates source_key
    write(f, "hello world longer")
    k3 = Media.source_key(f)
    @test k3 != k1

    # TranscriptStore disk cache round-trip
    cdir = joinpath(dir, ".cut-cache")
    store = Media.TranscriptStore(cdir)
    @test Media.load_cached_transcript(store, f) === nothing
    sample_phrases = [
      Media.Phrase(0.2, 1.8, "Welcome to Ladder."),
      Media.Phrase(2.1, 4.5, "Let's edit some video."),
    ]
    Media.save_cached_transcript(store, f, sample_phrases)
    loaded = Media.load_cached_transcript(store, f)
    @test loaded == sample_phrases

    # start_transcription! hits disk cache (:cached) and in-memory cache (:cached)
    @test Media.start_transcription!(store, f) == :cached
    @test store.cache[abspath(f)] == sample_phrases
    @test Media.start_transcription!(store, f) == :cached
    @test isempty(store.active)
    @test !Media.poll_transcriptions!(store)

    # start_transcription! on missing file returns :error and populates store.errors
    @test Media.start_transcription!(store, missing_file) == :error
    @test haskey(store.errors, abspath(missing_file))
    @test isempty(store.active)

    # Corrupted transcript cache JSON recovers gracefully (returns nothing)
    f_corrupt = joinpath(dir, "corrupt_cache.mp4")
    write(f_corrupt, "data")
    bad_tcache = joinpath(cdir, "$(Media.source_key(f_corrupt)).transcript.json")
    write(bad_tcache, "{not valid json")
    @test Media.load_cached_transcript(store, f_corrupt) === nothing
    write(bad_tcache, "{\"wrong_key\": 123}")
    @test Media.load_cached_transcript(store, f_corrupt) === nothing

    # poll_transcriptions! converts finished Transcribe.Transcription into Phrases & persists to disk
    f2 = joinpath(dir, "clip2.mp4")
    write(f2, "clip2 bytes")
    store2 = Media.TranscriptStore(cdir)
    done_job = Media.Transcribe.Transcription(abspath(f2), nothing, "", "", 1.0, false,
                                            "0.5\t2.0\tHello world\n2.5\t4.0\tSecond line\n", "")
    store2.active[abspath(f2)] = done_job
    @test Media.poll_transcriptions!(store2)
    @test isempty(store2.active)
    @test store2.cache[abspath(f2)] == [
      Media.Phrase(0.5, 2.0, "Hello world"),
      Media.Phrase(2.5, 4.0, "Second line"),
    ]
    @test Media.load_cached_transcript(store2, f2) == store2.cache[abspath(f2)]

    # poll_transcriptions! records errors from failed Transcription jobs
    f3 = joinpath(dir, "bad.mp4")
    write(f3, "bad")
    err_job = Media.Transcribe.Transcription(abspath(f3), nothing, "", "", 0.0, false, nothing, "No speech found")
    store2.active[abspath(f3)] = err_job
    @test Media.poll_transcriptions!(store2)
    @test isempty(store2.active)
    @test store2.errors[abspath(f3)] == "No speech found"
    @test !haskey(store2.cache, abspath(f3))
  end
end

@testset "Media: project_transcript" begin
  cut = Cuts.default_cut()
  # Clip 1: normal speed, trimmed to [2.0, 10.0] placed at timeline 1.0 (timeline [1.0, 9.0])
  push!(cut.clips, Cuts.Clip(id="c1", kind=:video, track="v1", src="talk.mp4",
                             at=1.0, in_pt=2.0, out_pt=10.0, dur=8.0, speed=1.0))
  # Clip 2: 2x speed, trimmed to [10.0, 18.0] -> dur=4.0, placed at timeline 10.0
  push!(cut.clips, Cuts.Clip(id="c2", kind=:video, track="v1", src="clips/fast.mp4",
                             at=10.0, in_pt=10.0, out_pt=18.0, dur=4.0, speed=2.0))
  # Clip 3: audio clip placed earlier at timeline 0.0 (tests sorting by t_start)
  push!(cut.clips, Cuts.Clip(id="vo", kind=:audio, track="a1", src="voice.wav",
                             at=0.0, in_pt=0.0, out_pt=1.0, dur=1.0, speed=1.0))
  # Clip 4: muted video clip (must be skipped)
  push!(cut.clips, Cuts.Clip(id="muted-v", kind=:video, track="v2", src="talk.mp4",
                             at=20.0, in_pt=0.0, out_pt=10.0, dur=10.0, muted=true))
  # Clip 5: disabled clip (must be skipped)
  push!(cut.clips, Cuts.Clip(id="off-v", kind=:video, track="v2", src="talk.mp4",
                             at=30.0, in_pt=0.0, out_pt=10.0, dur=10.0, on=false))
  # Clip 6: text clip (must be skipped)
  push!(cut.clips, Cuts.Clip(id="title", kind=:text, track="v2", text="Hi", at=0.0, dur=3.0))

  base_dir = "/proj"
  transcripts = Dict{String,Vector{Media.Phrase}}(
    "talk.mp4" => [
      Media.Phrase(0.0, 1.5, "Before cut"),           # completely before in_pt=2.0 -> dropped
      Media.Phrase(1.5, 3.0, "Clipped start"),        # clipped to [2.0, 3.0] -> timeline [1.0, 2.0]
      Media.Phrase(4.0, 6.5, "Middle phrase"),        # [4.0, 6.5] -> timeline [3.0, 5.5]
      Media.Phrase(9.0, 12.0, "Clipped end"),         # clipped to [9.0, 10.0] -> timeline [8.0, 9.0]
      Media.Phrase(10.0, 10.00005, "Tiny sliver"),    # dropped (overlap <= 1e-4)
    ],
    Media.resolve_path("clips/fast.mp4", base_dir) => [
      Media.Phrase(10.0, 14.0, "Double speed first"), # [10, 14] at 2x -> timeline [10.0, 12.0]
      Media.Phrase(16.0, 20.0, "Double speed end"),   # clipped [16, 18] at 2x -> timeline [13.0, 14.0]
    ],
    "voice.wav" => [
      Media.Phrase(0.1, 0.9, "Intro voiceover"),      # timeline [0.1, 0.9]
    ],
  )

  projected = Media.project_transcript(cut, transcripts; base_dir=base_dir)
  @test length(projected) == 6
  # Sorted by t_start: voiceover first, then c1 phrases, then c2 phrases
  @test projected[1] == Media.TimelinePhrase("vo", "voice.wav", 0.1, 0.9, 0.1, 0.9, "Intro voiceover")
  @test projected[2].clip_id == "c1" && projected[2].text == "Clipped start"
  @test projected[2].src_start ≈ 2.0 && projected[2].src_end ≈ 3.0
  @test projected[2].t_start ≈ 1.0 && projected[2].t_end ≈ 2.0
  @test projected[3].clip_id == "c1" && projected[3].text == "Middle phrase"
  @test projected[3].t_start ≈ 3.0 && projected[3].t_end ≈ 5.5
  @test projected[4].clip_id == "c1" && projected[4].text == "Clipped end"
  @test projected[4].src_start ≈ 9.0 && projected[4].src_end ≈ 10.0
  @test projected[4].t_start ≈ 8.0 && projected[4].t_end ≈ 9.0
  @test projected[5].clip_id == "c2" && projected[5].text == "Double speed first"
  @test projected[5].t_start ≈ 10.0 && projected[5].t_end ≈ 12.0
  @test projected[6].clip_id == "c2" && projected[6].text == "Double speed end"
  @test projected[6].src_start ≈ 16.0 && projected[6].src_end ≈ 18.0
  @test projected[6].t_start ≈ 13.0 && projected[6].t_end ≈ 14.0

  # Convenience overload project_transcript(cut, store)
  tstore = Media.TranscriptStore()
  for (k, v) in transcripts
    tstore.cache[k] = v
  end
  @test Media.project_transcript(cut, tstore; base_dir=base_dir) == projected
end

@testset "Media: cues_from_transcript" begin
  # Normal short phrases pass through directly
  short = [
    Media.TimelinePhrase("c1", "a.mp4", 0.0, 2.0, 0.0, 2.0, "Hello world."),
    Media.TimelinePhrase("c1", "a.mp4", 2.5, 4.5, 2.5, 4.5, "Welcome to Ladder."),
  ]
  cues = Media.cues_from_transcript(short)
  @test cues == [
    Cuts.CaptionCue(0.0, 2.0, "Hello world."),
    Cuts.CaptionCue(2.5, 4.5, "Welcome to Ladder."),
  ]

  # Long phrase wraps cleanly on word boundaries with proportional timing
  long_text = "This is a much longer spoken sentence that definitely needs to wrap onto multiple subtitle cues cleanly"
  long_ph = [Media.TimelinePhrase("c1", "a.mp4", 0.0, 6.0, 10.0, 16.0, long_text)]
  wrapped = Media.cues_from_transcript(long_ph; max_chars=36, max_dur=4.5)
  @test length(wrapped) >= 3
  @test wrapped[1].start ≈ 10.0
  @test wrapped[end].stop ≈ 16.0
  @test join([c.text for c in wrapped], " ") == long_text
  @test all(c -> length(c.text) <= 36, wrapped)
  @test all(c -> (c.stop - c.start) <= 4.5 + 1e-6, wrapped)
  for i in 1:(length(wrapped) - 1)
    @test wrapped[i].stop ≈ wrapped[i + 1].start
  end
  # Check proportionality to character counts
  total_chars = sum(length(c.text) for c in wrapped)
  for c in wrapped
    @test (c.stop - c.start) ≈ 6.0 * (length(c.text) / total_chars)
  end

  # Multi-byte Unicode text wraps by character count without corrupting codepoints
  uni_text = "Café résumé naïve über 日本語テスト 🎬編集 素晴らしい動画"
  uni_ph = [Media.TimelinePhrase("c1", "a.mp4", 0.0, 4.0, 2.0, 6.0, uni_text)]
  uni_cues = Media.cues_from_transcript(uni_ph; max_chars=18, max_dur=4.5)
  @test length(uni_cues) >= 2
  @test uni_cues[1].start ≈ 2.0 && uni_cues[end].stop ≈ 6.0
  @test join([c.text for c in uni_cues], " ") == uni_text
  @test all(c -> length(c.text) <= 18, uni_cues)
  uni_total = sum(length(c.text) for c in uni_cues)
  for c in uni_cues
    @test (c.stop - c.start) ≈ 4.0 * (length(c.text) / uni_total)
  end

  # Short text with long duration splits to respect max_dur
  slow_ph = [Media.TimelinePhrase("c1", "a.mp4", 0.0, 9.0, 0.0, 9.0, "One two three four five six")]
  slow_cues = Media.cues_from_transcript(slow_ph; max_chars=48, max_dur=4.5)
  @test length(slow_cues) >= 2
  @test slow_cues[1].start ≈ 0.0 && slow_cues[end].stop ≈ 9.0
  @test join([c.text for c in slow_cues], " ") == "One two three four five six"

  # Single huge word stays intact; empty/zero-dur/non-finite phrases skipped
  edge = [
    Media.TimelinePhrase("c1", "a.mp4", 0.0, 1.0, 0.0, 1.0, "   "),
    Media.TimelinePhrase("c1", "a.mp4", 1.0, 1.0, 1.0, 1.0, "Zero duration"),
    Media.TimelinePhrase("c1", "a.mp4", 0.0, 1.0, NaN, 2.0, "NaN start"),
    Media.TimelinePhrase("c1", "a.mp4", 0.0, 1.0, 1.0, Inf, "Inf end"),
    Media.TimelinePhrase("c1", "a.mp4", 2.0, 3.0, 2.0, 3.0, "Supercalifragilisticexpialidocious"),
  ]
  edge_cues = Media.cues_from_transcript(edge; max_chars=12, max_dur=4.5)
  @test edge_cues == [Cuts.CaptionCue(2.0, 3.0, "Supercalifragilisticexpialidocious")]
end

@testset "Export: presets, atempo_chain, export_range, build_ffmpeg_args" begin
  @testset "PRESETS and preset_ext" begin
    @test Export.PRESETS == ("mp4", "prores", "webm", "audio", "png", "srt")
    @test Export.preset_ext("mp4") == ".mp4"
    @test Export.preset_ext("MP4") == ".mp4"
    @test Export.preset_ext("prores") == ".mov"
    @test Export.preset_ext("webm") == ".webm"
    @test Export.preset_ext("audio") == ".m4a"
    @test Export.preset_ext("png") == ".png"
    @test Export.preset_ext("srt") == ".srt"
    @test_throws ErrorException Export.preset_ext("avi")
  end

  @testset "atempo_chain" begin
    @test Export.atempo_chain(1.0) == ""
    @test Export.atempo_chain(1.5) == "atempo=1.5"
    @test Export.atempo_chain(2.0) == "atempo=2.0"
    @test Export.atempo_chain(4.0) == "atempo=2.0,atempo=2.0"
    @test Export.atempo_chain(3.0) == "atempo=2.0,atempo=1.5"
    @test Export.atempo_chain(0.5) == "atempo=0.5"
    @test Export.atempo_chain(0.25) == "atempo=0.5,atempo=0.5"
    @test Export.atempo_chain(0.4) == "atempo=0.5,atempo=0.8"
    @test_throws ErrorException Export.atempo_chain(0.0)
    @test_throws ErrorException Export.atempo_chain(-1.0)
    @test_throws ErrorException Export.atempo_chain(NaN)
  end

  @testset "export_range" begin
    cut = Cuts.Cut(clips=[Cuts.Clip(id="v1", kind=:video, src="a.mp4", at=0.0, dur=10.0)])
    @test Export.export_range(cut) == (0.0, 10.0)
    @test Export.export_range(cut; work_only=true) == (0.0, 10.0)

    cut.work = (2.0, 6.5)
    @test Export.export_range(cut; work_only=false) == (0.0, 10.0)
    @test Export.export_range(cut; work_only=true) == (2.0, 6.5)
  end

  # Helper to extract -filter_complex value from ffmpeg arg vector
  function _get_fc(args::Vector{String})
    idx = findfirst(==("-filter_complex"), args)
    idx === nothing ? "" : args[idx + 1]
  end

  @testset "build_ffmpeg_args: video trim, speed, scale, crop, fx, fades, overlays, multi-audio" begin
    cut = Cuts.Cut(width=1280, height=720, fps=30.0, bg="#102030", clips=[
      Cuts.Clip(
        id="talk", kind=:video, track="v1", src="talk.mp4",
        at=0.0, in_pt=2.0, out_pt=8.0, dur=4.0, speed=1.5,
        fit="contain", scale=0.8, pos=(20.0, -10.0),
        crop=(0.1, 0.0, 0.1, 0.0), opacity=0.85, fade_in=0.5, fade_out=0.4,
        fx=Dict("brightness" => 0.1, "contrast" => 1.2, "saturation" => 1.1, "blur" => 3.0),
        gain_db=-3.0,
      ),
      Cuts.Clip(
        id="logo", kind=:image, track="v2", src="logo.png",
        at=1.0, dur=2.0, fit="contain", pos="top-right", opacity=0.9, fade_in=0.2,
      ),
      Cuts.Clip(
        id="off_clip", kind=:video, track="v1", src="ignored.mp4",
        at=0.0, dur=3.0, on=false,
      ),
      Cuts.Clip(
        id="bgm", kind=:audio, track="a1", src="music.wav",
        at=0.5, in_pt=1.0, out_pt=4.5, dur=3.5, gain_db=-12.0, fade_in=0.3, fade_out=0.5,
      ),
    ])

    overlays = [
      Export.OverlaySpec("/tmp/title.png", 0.5, 3.0, 0.9, 0.25, 0.25, "v3", 10),
    ]

    args = Export.build_ffmpeg_args(
      cut, "/out/final.mp4";
      base_dir="/proj",
      overlays=overlays,
      preset="mp4",
      video_codec="libx264",
      has_audio_fn=p -> endswith(p, "talk.mp4"),
    )

    fc = _get_fc(args)
    @test !isempty(fc)

    # Disabled clip is absent
    @test !any(a -> occursin("ignored.mp4", a), args)

    # Inputs include video, looped image, looped overlay, and audio
    @test normpath("/proj/talk.mp4") in args
    @test normpath("/proj/logo.png") in args
    @test "/tmp/title.png" in args
    @test normpath("/proj/music.wav") in args
    @test count(==("-loop"), args) == 2

    # Base canvas uses cut bg, dimensions, fps, duration
    @test occursin("color=c=0x102030:s=1280x720:r=30:d=4,format=rgba[base0]", fc)

    # Video clip trim, speed, fps, scale, crop, fx, opacity, fade, overlay
    @test occursin("trim=start=2:end=8", fc)
    @test occursin("setpts=(PTS-STARTPTS)/1.5+0/TB", fc)
    @test occursin("fps=30", fc)
    @test occursin("force_original_aspect_ratio=decrease", fc)
    @test occursin("crop=", fc)
    @test occursin("lutyuv=y='clip((val-127.5)*1.2+127.5+255*0.1,0,255)':u='clip((val-128)*1.1+128,0,255)':v='clip((val-128)*1.1+128,0,255)'", fc)
    @test occursin("gblur=sigma=3", fc)
    # The FFmpeg that comes with Ladder on Windows and Linux has no filter of the GPL
    @test !occursin(r"[,\]](eq|boxblur|hqdn3d|delogo|perspective|smartblur)=", fc)
    @test occursin("colorchannelmixer=aa=0.85", fc)
    @test occursin("fade=t=in:st=0:d=0.5:alpha=1", fc)
    @test occursin("fade=t=out:st=3.6:d=0.4:alpha=1", fc)
    @test occursin("enable='between(t,0,4)':eof_action=pass", fc)

    # Overlay input composited in track order after v1 & v2
    @test occursin("enable='between(t,0.5,3)':eof_action=pass", fc)
    @test occursin("format=yuv420p[vout]", fc)

    # Multi-track audio: atempo for talk.mp4, adelay for bgm, amix=inputs=2
    @test occursin("atrim=start=2:end=8", fc)
    @test occursin("atempo=1.5", fc)
    @test occursin("adelay=500:all=1", fc)
    @test occursin("afade=t=in:st=0:d=0.3", fc)
    @test occursin("afade=t=out:st=3:d=0.5", fc)
    @test occursin("amix=inputs=2:duration=first:dropout_transition=0:normalize=0,atrim=0:4[aout]", fc)

    # Codec args for libx264 MP4
    @test "-map" in args && "[vout]" in args && "[aout]" in args
    @test "-c:v" in args && "libx264" in args && "-crf" in args && "18" in args
    @test "-c:a" in args && "aac" in args && "-movflags" in args && "+faststart" in args
    @test args[end] == "/out/final.mp4"
  end

  @testset "build_ffmpeg_args: work_only rebasing, muted/no-audio, and presets" begin
    cut = Cuts.Cut(width=640, height=360, fps=24.0, bg="#000000", work=(2.0, 5.0), clips=[
      Cuts.Clip(id="early", kind=:video, track="v1", src="early.mp4", at=0.0, dur=1.5),
      Cuts.Clip(id="mid", kind=:video, track="v1", src="mid.mp4", at=1.0, in_pt=0.5, out_pt=6.5, dur=6.0, muted=true),
      Cuts.Clip(id="late", kind=:video, track="v1", src="late.mp4", at=6.0, dur=2.0),
    ])
    ov_in = Export.OverlaySpec("/tmp/ov_in.png", 1.5, 4.0, 1.0, 0.0, 0.0, "v2", 2)
    ov_out = Export.OverlaySpec("/tmp/ov_out.png", 5.5, 7.0, 1.0, 0.0, 0.0, "v2", 3)

    args = Export.build_ffmpeg_args(
      cut, "/out/work.mp4";
      base_dir="/proj",
      overlays=[ov_in, ov_out],
      preset="mp4",
      work_only=true,
      has_audio_fn=_ -> true,
    )
    fc = _get_fc(args)

    # Only mid and ov_in overlap [2.0, 5.0] -> duration 3.0s
    @test !any(a -> occursin("early.mp4", a), args)
    @test !any(a -> occursin("late.mp4", a), args)
    @test !any(a -> occursin("ov_out.png", a), args)
    @test normpath("/proj/mid.mp4") in args
    @test "/tmp/ov_in.png" in args
    @test occursin("d=3,format=rgba[base0]", fc)
    # mid starts at 1.0 with in_pt=0.5; clipped to [2.0, 5.0] => src_in=1.5, src_out=4.5, out_s=0, out_e=3
    @test occursin("trim=start=1.5:end=4.5", fc)
    @test occursin("enable='between(t,0,3)'", fc)
    # ov_in [1.5, 4.0] clipped & rebased to [0, 2]
    @test occursin("enable='between(t,0,2)'", fc)
    # mid is muted => no audio stream => -an
    @test "-an" in args
    @test !("[aout]" in args)
    # On Apple default mp4 uses h264_videotoolbox
    if Sys.isapple()
      @test "h264_videotoolbox" in args
    else
      @test "libx264" in args
    end

    # ProRes preset
    pr_args = Export.build_ffmpeg_args(cut, "/out/master.mov"; base_dir="/proj", preset="prores", has_audio_fn=_ -> false)
    pr_fc = _get_fc(pr_args)
    @test occursin("format=yuv422p10le[vout]", pr_fc)
    @test "prores_ks" in pr_args && "-profile:v" in pr_args && "2" in pr_args

    # WebM preset
    wm_args = Export.build_ffmpeg_args(cut, "/out/web.webm"; base_dir="/proj", preset="webm", has_audio_fn=_ -> false)
    @test "libvpx-vp9" in wm_args && "-crf" in wm_args && "30" in wm_args

    # Audio-only preset on cut with no audio generates silent anullsrc
    au_args = Export.build_ffmpeg_args(cut, "/out/silent.m4a"; base_dir="/proj", preset="audio", work_only=true, has_audio_fn=_ -> false)
    au_fc = _get_fc(au_args)
    @test "-vn" in au_args && "aac" in au_args && "[aout]" in au_args && !("[vout]" in au_args)
    @test occursin("anullsrc=r=48000:cl=stereo,atrim=0:3[aout]", au_fc)
  end

  @testset "build_ffmpeg_args: review regressions (a wide blur, extreme crop, audio norm, work_only fades, gain clamp, dash paths)" begin
    # 1. Large blur, near-extreme crop, fully-cropped clip skipped, extreme gain clamped, audio normalized
    cut = Cuts.Cut(width=320, height=180, fps=30.0, bg="#000000", clips=[
      Cuts.Clip(
        id="blur_crop", kind=:video, track="v1", src="a.mp4",
        at=0.0, dur=2.0, fit="contain", crop=(0.99, 0.0, 0.0, 0.0),
        fx=Dict("brightness" => 0.05, "blur" => 80.0), gain_db=10000.0,
      ),
      Cuts.Clip(
        id="gone_crop", kind=:image, track="v2", src="gone.png",
        at=0.0, dur=2.0, crop=(0.5, 0.0, 0.5, 0.0),
      ),
      Cuts.Clip(
        id="quiet_bed", kind=:audio, track="a1", src="-dash.wav",
        at=0.0, dur=2.0, gain_db=-1000.0,
      ),
    ])

    args = Export.build_ffmpeg_args(cut, "-weird.mp4"; base_dir="", preset="mp4",
                                    video_codec="libx264", has_audio_fn=_ -> true)
    fc = _get_fc(args)

    # Fully-cropped clip omitted from inputs and filtergraph
    @test !any(a -> occursin("gone.png", a), args)
    # Near-extreme crop runs in rgba with clamped bounds
    @test occursin("format=rgba,crop=w='max(1,iw*0.01)':h='max(1,ih*1)':x='min(iw-max(1,iw*0.01),iw*0.99)':y='min(ih-max(1,ih*1),ih*0)'", fc)
    # The blur runs after format=rgba, so what's clear is blurred too
    @test occursin("format=rgba,gblur=sigma=80", fc)
    # Audio branches normalize to 48kHz stereo fltp before adelay/amix
    @test occursin("aresample=48000,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo,adelay=", fc)
    # Extreme gain_db clamped cleanly to [-120, 60] (never Inf)
    @test occursin("volume=1000,", fc)
    @test occursin("volume=0.000001,", fc)
    # Dash-prefixed relative input and output paths guarded with "./"
    @test "./-dash.wav" in args
    @test args[end] == "./-weird.mp4"

    # 2. Right-cropped fade_in and fade_out under work_only preserve full fade duration (stop mid-ramp)
    fade_cut = Cuts.Cut(width=320, height=180, fps=30.0, work=(0.0, 1.0), clips=[
      Cuts.Clip(id="v", kind=:video, track="v1", src="a.mp4",
                at=0.0, dur=4.0, fade_in=2.0, fade_out=2.0),
    ])
    f1_fc = _get_fc(Export.build_ffmpeg_args(fade_cut, "/out/f1.mp4"; work_only=true, has_audio_fn=_ -> true))
    @test occursin("fade=t=in:st=0:d=2:alpha=1", f1_fc)
    @test occursin("afade=t=in:st=0:d=2", f1_fc)

    fade_cut.work = (1.0, 3.0)
    f2_fc = _get_fc(Export.build_ffmpeg_args(fade_cut, "/out/f2.mp4"; work_only=true, has_audio_fn=_ -> true))
    # Left-cropped fade_in finishes at 2.0 (1.0s left), right-cropped fade_out starts at 2.0 (1.0s into work) with full d=2
    @test occursin("fade=t=in:st=0:d=1:alpha=1", f2_fc)
    @test occursin("fade=t=out:st=1:d=2:alpha=1", f2_fc)
    @test occursin("afade=t=in:st=0:d=1", f2_fc)
    @test occursin("afade=t=out:st=1:d=2", f2_fc)
  end
end
