# Windowless tests for the video editor's .cut data model, timecodes, parser
# and canonical formatter. Run with:
# `julia -O0 --project=. test/cut_test.jl`

@use Test: @test, @testset
@use "../video/cut" => Cuts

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
