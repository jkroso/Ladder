# Tests for how the video editor shows a project: the crop of a picture in the
# preview and in the export, the outline round a selected clip, the timeline's
# zoom to fit, the labels of markers, the lines of a captions clip, the frames
# of a video clip, the names of clips, the edge that makes the timeline
# taller, the Inspector, and the Media panel's files. They need ffmpeg.
# Run with:
# `KIP_FROZEN=1 julia -O0 --project=. test/video_look_test.jl`

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window Keys onscroll KeyPress onkey
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl" rect skia_font MouseScroll popups close_popup!
@use "github.com/jkroso/UI.jl/Interface/Semantic/ElasticSlider" rail
@use "github.com/jkroso/UI.jl" scene
@use GeometryBasics: Vec2
@use "./drive" drive
@use "./media_tools" H264
@use "../video/cut" => Cuts
@use "../video/media" => Media
@use "../video/compose" => Compose
@use "../video/export" => Export
@use "../video/view" => VideoViews

const ffmpeg = Media.tool("ffmpeg")
const dir = realpath(mktempdir())
num(l) = Float64(hasproperty(l, :value) ? l.value : l)

"The line of text that reads `words` in the layout `r`, or `nothing`"
text_in(r, words) = begin
  hasproperty(r, :lines) && return join(r.lines) == words ? r : nothing
  hasproperty(r, :children) || return nothing
  for child in r.children
    found = text_in(child, words)
    found === nothing || return found
  end
  nothing
end

# A green picture as big as the frame
const green = joinpath(dir, "green.png")
run(pipeline(`$ffmpeg -v error -y -f lavfi -i color=c=0x00ff00:s=320x180:d=0.1 -frames:v 1 $green`, stdout=devnull, stderr=devnull))
# A video of 2 seconds with a silent sound
const walk = joinpath(dir, "walk.mp4")
run(pipeline(`$ffmpeg -v error -y -f lavfi -i testsrc=d=2:s=160x90:r=24 -f lavfi -i anullsrc=d=2 -shortest $H264 -pix_fmt yuv420p -c:a aac $walk`, stdout=devnull, stderr=devnull))

"Green enough: the picture, not the black ground"
isgreen(p) = p[2] > 150 && p[1] < 100 && p[3] < 100

@testset "a crop cuts the preview where it cuts the export" begin
  # The crop takes the bottom quarter of the picture, and the scale of 1.2 then grows it about the middle.
  # So the picture ends at 90 + 1.2 × (135 - 90) = 144 of the frame's 180 rows, not at 135.
  cut = Cuts.Cut(width=320, height=180, fps=24, bg="#000000", clips=[
    Cuts.Clip(id="pic", kind=:image, track="v1", src="green.png", at=0.0, dur=0.5,
              fit="cover", crop=(0.0, 0.0, 0.0, 0.25), scale=1.2)])
  preview = Compose.render_frame(cut, 0.25, joinpath(dir, "crop-preview.png"); base_dir=dir)
  @test isgreen(Compose.read_png_pixel(preview, 160, 140))
  @test !isgreen(Compose.read_png_pixel(preview, 160, 150))

  mp4 = joinpath(dir, "crop-export.mp4")
  job = Export.start_export(cut, mp4; base_dir=dir, preset="mp4")
  Export.wait_export!(job; timeout=60.0)
  @test job.ok
  still = joinpath(dir, "crop-export.png")
  run(pipeline(`$ffmpeg -v error -y -ss 0.25 -i $mp4 -frames:v 1 $still`, stdout=devnull, stderr=devnull))
  @test isgreen(Compose.read_png_pixel(still, 160, 140))
  @test !isgreen(Compose.read_png_pixel(still, 160, 150))

  # The box that the clip covers ends there too, and the frame cuts its grown sides
  box = Compose.clip_box(cut.clips[1], cut, 0.25; media_size=(320, 180))
  @test box[1] ≈ 0.0 && box[2] ≈ 0.0 && box[3] ≈ 320.0 && box[4] ≈ 144.0
  # Without the picture's size, the box is the whole frame
  @test Compose.clip_box(cut.clips[1], cut, 0.25) == (0.0, 0.0, 320.0, 180.0)
end

@testset "the box of a title is round its words, and grows with its scale" begin
  cut = Cuts.Cut(width=640, height=360)
  title = Cuts.Clip(id="t", kind=:text, text="Hello", track="v2", at=0.0, dur=2.0, font_size=40.0)
  x, y, w, h = Compose.clip_box(title, cut, 1.0)
  @test x + w / 2 ≈ 320.0 && y + h / 2 ≈ 180.0
  @test 60.0 < w < 300.0 && 30.0 < h < 120.0
  title.scale = 2.0
  _, _, w2, h2 = Compose.clip_box(title, cut, 1.0)
  @test w2 ≈ 2w && h2 ≈ 2h
  # A clip of captions covers the line that shows at the time, and nothing between lines
  caps = Cuts.Clip(id="c", kind=:captions, track="v3", at=1.0, dur=3.0,
                   cues=[Cuts.CaptionCue(0.0, 1.0, "First line"), Cuts.CaptionCue(2.0, 3.0, "Second")])
  _, cy, _, ch = Compose.clip_box(caps, cut, 1.5)
  @test cy + ch > 270.0   # the bottom of the frame, where captions go
  @test Compose.clip_box(caps, cut, 2.5) === nothing
end

@testset "a filmstrip has a frame for each second of a video" begin
  cache = joinpath(dir, "cache")
  png, every, count, cols = Media.filmstrip(walk; cache_dir=cache)
  @test isfile(png) && dirname(png) == cache
  @test every == 1.0 && count == 2 && cols == 12
  # A second call gives back the same file without making it again
  t = mtime(png)
  @test Media.filmstrip(walk; cache_dir=cache)[1] == png && mtime(png) == t
end

@testset "text fits its room with an ellipsis" begin
  font = skia_font("Helvetica Neue", px(10), "")
  @test VideoViews._fit_text(font, "Short", 200.0) == "Short"
  cut_short = VideoViews._fit_text(font, "A rather long line of caption words", 60.0)
  @test endswith(cut_short, "…") && Compose._measure_text(font, cut_short) <= 60.0
  @test VideoViews._fit_text(font, "Words", 2.0) == ""
end

@testset "a clip shows the name its maker gave it, or its file's name" begin
  @test VideoViews._clip_display_label(Cuts.Clip(id="opening", kind=:video, src="clips/walk.mp4")) == "opening · walk.mp4"
  @test VideoViews._clip_display_label(Cuts.Clip(id="walk-2", kind=:video, src="clips/walk.mp4")) == "walk.mp4"
  @test VideoViews._clip_display_label(Cuts.Clip(id="my_walk", kind=:video, src="clips/my walk.mp4")) == "my walk.mp4"
  # A title shows all its words: the timeline cuts them to fit the clip
  @test VideoViews._clip_display_label(Cuts.Clip(id="t", kind=:text, text="2 · Everything talks to everything")) ==
        "2 · Everything talks to everything"
end

@testset "a video clip shows its name only while the mouse is over it" begin
  v = VideoViews.VideoView()
  walk_clip = Cuts.Clip(id="walk", kind=:video, src="walk.mp4")
  title = Cuts.Clip(id="title", kind=:text, text="Hello")
  @test !VideoViews._shows_name(v, walk_clip) && VideoViews._shows_name(v, title)
  v.hover_hit = (:clip, "walk")
  @test VideoViews._shows_name(v, walk_clip)
  v.hover_hit = (:trim_out, "walk")
  @test VideoViews._shows_name(v, walk_clip)
  v.hover_hit = (:clip, "title")
  @test !VideoViews._shows_name(v, walk_clip)
  v.hover_hit = (:track_bg, "v1")
  @test !VideoViews._shows_name(v, walk_clip)
end

const cut_path = joinpath(dir, "look.cut")
write(cut_path, """
size: 320x180
fps: 24

marker 0:00 "Intro"
marker 0:01 "Close"
marker 0:01.05 "Tight"
marker 0:04 "Ending"

clip opening
  video: walk.mp4
  track: v1
  at: 0:00
  cut: 0:00..0:02

clip title
  text: "Hello"
  track: v2
  at: 0:02 for 3s
  fade-in: 0.5s

clip words
  captions: bottom
  track: v3
  at: 0:00
    0:00.50..0:02.00 | The first line of the captions
    0:03.00..0:05.50 | The second line
""")

@testset "the timeline opens zoomed to show the whole video, and Fit and ⇧Z zoom to it again" begin
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames, key, click) = drive(w)
  frames()
  tl = v.timeline_area
  dur = Cuts.duration(VideoViews.load!(v).cut)
  fit = (tl[3] - VideoViews.LANE_HEADER_W - 24.0) / dur
  @test v.fitting && v.px_per_sec ≈ fit && v.scroll_x == 0.0
  # The video's end is in view
  @test VideoViews.time_to_x(v, dur, tl[1] + VideoViews.LANE_HEADER_W) < tl[1] + tl[3]
  key(Keys.equal, Keys.cmd); key(Keys.equal, Keys.cmd)
  v.scroll_x = 1.0
  @test v.px_per_sec > fit
  key(Keys.z, Keys.shft)
  @test v.px_per_sec ≈ fit && v.scroll_x == 0.0
  key(Keys.equal, Keys.cmd)
  click(v.parts[:tl_zoom_fit])
  @test v.px_per_sec ≈ fit
  # While it fits, the timeline zooms again when its lanes get wider, as when the window grows
  VideoViews._keep_fit!(v, 1400.0)
  @test v.px_per_sec ≈ (1400.0 - 24.0) / dur
  VideoViews._keep_fit!(v, tl[3] - VideoViews.LANE_HEADER_W)
  @test v.px_per_sec ≈ fit
  # A video that grows past the end zooms out to fit. One that gets shorter keeps the zoom, so clips don't jump.
  doc = VideoViews.load!(v)
  title = doc.cut.clips[findfirst(c -> c.id == "title", doc.cut.clips)]
  title.dur += 4.0
  VideoViews._keep_fit!(v, tl[3] - VideoViews.LANE_HEADER_W)
  @test Cuts.duration(doc.cut) == 9.0 && v.px_per_sec ≈ (tl[3] - VideoViews.LANE_HEADER_W - 24.0) / 9.0
  grown = v.px_per_sec
  title.dur -= 4.0
  VideoViews._keep_fit!(v, tl[3] - VideoViews.LANE_HEADER_W)
  @test v.px_per_sec == grown
  click(v.parts[:tl_zoom_fit])
  @test v.px_per_sec ≈ fit
  # A zoom that a person chose stays when the window draws again, or grows
  key(Keys.equal, Keys.cmd)
  zoomed = v.px_per_sec
  frames()
  @test !v.fitting && v.px_per_sec == zoomed
  VideoViews._keep_fit!(v, 1400.0)
  @test v.px_per_sec == zoomed
  # So does a scroll along the timeline
  VideoViews.fit_timeline!(v)
  onscroll(v.timeline_node, MouseScroll(Vec2{px}(px(-4), px(0)), w, true))
  @test !v.fitting && v.scroll_x > 0.0
  VideoViews.close!(v)
end

@testset "markers have labels that never cover each other, and a click on one goes to its time" begin
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames, press, release) = drive(w)
  frames()
  tl = v.timeline_area
  x0 = tl[1] + VideoViews.LANE_HEADER_W
  chips = VideoViews.marker_chips(v, VideoViews.load!(v).cut, x0, tl[1] + tl[3])
  @test [c.marker.label for c in chips] == ["Intro", "Close", "Tight", "Ending"]
  @test all(chips[i].x1 <= chips[i+1].x0 - 2.0 for i in 1:length(chips)-1)
  @test all(c.x0 ≈ VideoViews.time_to_x(v, c.marker.at, x0) for c in chips)
  # "Intro" has room for its name. "Close" ends 0.05s later, at "Tight", so it shows no words.
  @test chips[1].text == "Intro" && chips[2].text == "" && chips[4].text == "Ending"
  # A click on the label of "Ending", to the right of its time, puts the playhead on its time
  y = tl[2] + VideoViews.RULER_H - VideoViews.MARKER_CHIP_H / 2 - 1.0
  press((chips[4].x0 + 20.0, y)); release()
  @test v.clock.playhead == 4.0
  # A click in the ruler above the labels puts the playhead where it is
  t = VideoViews.x_to_time(v, chips[4].x0 + 20.0, x0)
  press((chips[4].x0 + 20.0, tl[2] + 4.0)); release()
  @test v.clock.playhead ≈ t atol=1 / 24
  VideoViews.close!(v)
end

@testset "a video clip shows its frames, once they are made" begin
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames) = drive(w)
  stop = time() + 30
  while get(VideoViews.FILMSTRIPS, walk, :none) in (:none, :making) && time() < stop
    frames(); sleep(0.05)
  end
  made = get(VideoViews.FILMSTRIPS, walk, nothing)
  @test made !== nothing && isfile(made[1]) && made[3] == 2
  # A silent video shows no waveform, so its frames stay clear
  stop = time() + 30
  while !haskey(v.waveforms, walk) && time() < stop
    frames(); sleep(0.05)
  end
  @test haskey(v.waveforms, walk) && !VideoViews._audible(v, VideoViews.load!(v).cut.clips[1])
  VideoViews.close!(v)
end

@testset "a selected clip is outlined round what it covers in the viewer" begin
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames) = drive(w)
  frames()
  cut = VideoViews.load!(v).cut
  v.clock.playhead = 3.0
  v.selected = ["title"]
  frames()
  comp = VideoViews.viewer_comp_rect(v, v.viewer_area)
  bx, by, bw, bh = VideoViews._viewer_clip_box(v, cut.clips[2], cut, comp)
  # The title's box is inside the frame and much smaller than it, with its middle at the frame's middle
  @test comp[1] < bx && bx + bw < comp[1] + comp[3] && bw < comp[3] / 2
  @test bx + bw / 2 ≈ comp[1] + comp[3] / 2 atol=1
  @test by + bh / 2 ≈ comp[2] + comp[4] / 2 atol=1
  # After the title's time, the viewer outlines nothing
  v.clock.playhead = 5.2
  @test VideoViews._active_selected_visual(v, cut) === nothing
  VideoViews.close!(v)
end

@testset "the edge above the timeline drags to make it taller or shorter" begin
  v = VideoViews.VideoView(path=cut_path)
  # A window tall enough that the side panel doesn't squeeze the timeline
  w = Window(v, size=(1000px, 900px))
  (; frames, at, press, release) = drive(w)
  frames()
  edge = v.parts[:timeline_edge]
  r = rect(edge)
  spot = (num(r.left) + 300.0, num(r.top) + num(r.height) / 2)
  h0 = v.timeline_h
  press(spot); at((spot[1], spot[2] - 80.0)); release()
  @test v.timeline_h == h0 + 80.0
  frames()
  @test num(rect(v.timeline_node).height) == h0 + 80.0
  # It never goes below its least height, and the viewer keeps room
  r = rect(edge)
  spot = (num(r.left) + 300.0, num(r.top) + num(r.height) / 2)
  press(spot); at((spot[1], spot[2] + 400.0)); release()
  @test v.timeline_h == VideoViews.TIMELINE_MIN_H
  r = rect(edge)
  spot = (num(r.left) + 300.0, num(r.top) + num(r.height) / 2)
  press(spot); at((spot[1], 0.0)); release()
  @test v.timeline_h == VideoViews.TIMELINE_MAX_H
  frames()
  @test num(rect(v.viewer_node).height) >= 150.0
  VideoViews.close!(v)
end

@testset "the panel at the right is a card over the stage, and the video fits left of it" begin
  v = VideoViews.VideoView(path=cut_path, side_tab=:transcript)
  w = Window(v, size=(1000px, 640px))
  (; frames, click) = drive(w)
  frames()
  stage = v.viewer_area
  card = rect(v.parts[:side_card])
  left, top = num(card.left), num(card.top)
  right, bottom = left + num(card.width), top + num(card.height)
  gap = VideoViews.PANEL_GAP
  # It lies over the stage, the gap from its top and right edges
  @test top ≈ stage[2] + gap
  @test right ≈ stage[1] + stage[3] - gap
  # With no transcript the panel says only how to make one, so the card is only as tall as that
  @test bottom < stage[2] + stage[4] - gap - 100
  # The video is left of the card
  comp = VideoViews.viewer_comp_rect(v, stage)
  @test comp[1] + comp[3] < left
  # A click on the card goes to it, not to the stage under it, so the video doesn't start
  @test !v.clock.playing
  click((left + 20.0, bottom - 6.0))
  @test !v.clock.playing
  # The inspector of a captions clip is taller than the stage: the card stops the gap above the stage's bottom
  v.side_tab = :inspector
  v.selected = ["words"]
  frames()
  card = rect(v.parts[:side_card])
  @test num(card.top) + num(card.height) <= stage[2] + stage[4] - gap + 0.5
  @test num(card.height) > stage[4] / 2
  # With no panel, the video is in the middle of the whole stage
  v.side_tab = :none
  frames()
  comp = VideoViews.viewer_comp_rect(v, v.viewer_area)
  @test comp[1] + comp[3] / 2 ≈ stage[1] + stage[3] / 2 atol=1
  VideoViews.close!(v)
end

@testset "two fades never take more than their clip" begin
  c = Cuts.Clip(id="c", kind=:text, dur=4.0, fade_in=3.0, fade_out=3.0)
  @test VideoViews._fade_px(c, 40.0, 10.0) == (20.0, 20.0)
  c.fade_out = 0.0
  @test VideoViews._fade_px(c, 40.0, 10.0) == (30.0, 0.0)
  # A handle stays clear of the trim edge when its fade is short or none
  @test VideoViews._fade_handle_xs(100.0, 200.0, 0.0, 0.0) == (100.0 + VideoViews.FADE_HANDLE_MIN, 300.0 - VideoViews.FADE_HANDLE_MIN)
  @test VideoViews._fade_handle_xs(100.0, 200.0, 50.0, 30.0) == (150.0, 270.0)
end

@testset "a drag on a fade handle at a clip's top corner changes its fade" begin
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames, at, press, release, key) = drive(w)
  frames()
  doc = VideoViews.load!(v)
  find(id) = doc.cut.clips[findfirst(c -> c.id == id, doc.cut.clips)]
  tl = v.timeline_area
  x0 = tl[1] + VideoViews.LANE_HEADER_W
  rows = VideoViews.ordered_tracks(doc.cut)
  top = tl[2] + VideoViews.RULER_H + (findfirst(==("v2"), rows) - 1) * VideoViews.LANE_H + 3.0
  y = top + VideoViews.FADE_HANDLE_Y
  handles() = begin
    t = find("title")
    cx0 = VideoViews.time_to_x(v, t.at, x0)
    cw = VideoViews.time_to_x(v, Cuts.clip_end(t), x0) - cx0
    (cx0, cw, VideoViews._fade_handle_xs(cx0, cw, VideoViews._fade_px(t, cw, v.px_per_sec)...)...)
  end
  cx0, cw, hin, hout = handles()
  # The fade in handle is at the top of its slope. With no fade out, that handle waits near the end.
  @test hin ≈ cx0 + 0.5 * v.px_per_sec
  @test hout ≈ cx0 + cw - VideoViews.FADE_HANDLE_MIN
  @test VideoViews.hit_timeline(v, hin, y, tl) == (:fade_in, "title")
  @test VideoViews.hit_timeline(v, hout, y, tl) == (:fade_out, "title")
  # Lower down, the same place is the clip itself
  @test VideoViews.hit_timeline(v, hin, top + 20.0, tl) == (:clip, "title")

  # A drag of the fade in handle half a second to the right makes the fade half a second longer
  at((hin, y)); press((hin, y)); at((hin + 0.5 * v.px_per_sec, y)); release()
  @test find("title").fade_in ≈ 1.0 atol=0.02
  @test v.selected == ["title"] && v.drag === nothing
  # ⌘Z puts it back
  key(Keys.z, Keys.cmd)
  @test find("title").fade_in ≈ 0.5

  # The fade out drags in from the end. The two fades never add up to more than the clip.
  cx0, cw, hin, hout = handles()
  press((hout, y)); at((hout - 2.8 * v.px_per_sec, y)); release()
  t = find("title")
  @test t.fade_out ≈ t.dur - t.fade_in
  # Now the two handles meet. A drag to the right moves the fade out's, and back out past the end leaves no fade.
  cx0, cw, hin, hout = handles()
  @test hin ≈ hout
  press((hout, y)); at((cx0 + cw + 40.0, y)); release()
  @test find("title").fade_out == 0.0 && find("title").fade_in ≈ 0.5

  # A locked clip has no fade handles
  VideoViews.Commands.set_prop!(doc, "title"; lock=true)
  frames()
  cx0, cw, hin, hout = handles()
  @test VideoViews.hit_timeline(v, hin, y, tl) != (:fade_in, "title")
  VideoViews.close!(v)
end

@testset "the Inspector edits a clip with sliders, time boxes, a position grid and toggles" begin
  v = VideoViews.VideoView(path=cut_path, side_tab=:inspector)
  w = Window(v, size=(1000px, 1100px))
  (; frames, at, press, release, click, typed, key) = drive(w)
  frames()
  doc = VideoViews.load!(v)
  find(id) = doc.cut.clips[findfirst(c -> c.id == id, doc.cut.clips)]
  v.selected = ["title"]
  frames()

  # The words of a choice button are in its middle
  for key in ((:insp_trk, "v2"), (:insp_weight, 700))
    button = rect(v.parts[key])
    inner = button.children[1]
    @test num(inner.left) + num(inner.width) / 2 ≈ num(button.left) + num(button.width) / 2 atol=1
  end

  # A drag along a slider changes the value as it goes, and makes one step of undo
  track = rail(v.parts[(:insp_slider, :opacity)])
  right, y = num(track.left) + num(track.width), num(track.top) + 1.0
  steps = doc.cursor
  press((right, y)); at((right - num(track.width) / 4, y)); at((right - num(track.width) / 2, y)); release()
  @test find("title").opacity ≈ 0.5 atol=0.02
  @test doc.cursor == steps + 1
  key(Keys.z, Keys.cmd)
  @test find("title").opacity == 1.0
  # Two drags a while apart are two steps
  press((right, y)); at((right - num(track.width) / 2, y)); release()
  v.live_edit = merge(v.live_edit, (at=time() - 5,))
  press((right - num(track.width) / 2, y)); at((right - num(track.width) / 4, y)); release()
  @test doc.cursor == steps + 2
  # The button beside a changed value puts back its default
  frames()
  click(v.parts[(:insp_reset, :opacity)])
  @test find("title").opacity == 1.0

  # A drag of a time's name moves it a frame for every 3px, as one step of undo
  lab = v.parts[(:insp_scrub, :at)]
  r = rect(lab)
  spot = (num(r.left) + 10.0, num(r.top) + num(r.height) / 2)
  steps = doc.cursor
  press(spot); at((spot[1] + 15.0, spot[2])); at((spot[1] + 30.0, spot[2])); release()
  @test find("title").at ≈ 2.0 + 10 / 24
  @test doc.cursor == steps + 1
  # The buttons beside it step it a frame
  click(v.parts[(:insp_step, :at, -1)])
  @test find("title").at ≈ 2.0 + 9 / 24

  # A time typed into the box is set on Enter, on the nearest frame
  inp = v.parts[(:insp_time, :dur)]
  click(inp); key(Keys.a, Keys.cmd); typed("2.5"); key(Keys.enter)
  @test find("title").dur ≈ 2.5 && w.focus === v
  # Words that aren't a time change nothing, and Esc leaves the box as it was
  click(inp); key(Keys.a, Keys.cmd); typed("soon"); key(Keys.enter)
  @test find("title").dur ≈ 2.5
  click(inp); key(Keys.a, Keys.cmd); typed("1"); key(Keys.escape)
  frames()
  @test find("title").dur ≈ 2.5 && inp.text == Cuts.format_time(2.5)

  # A click on a dot of the position grid puts the clip there
  click(v.parts[(:insp_pos, "bottom-left")])
  @test find("title").pos == "bottom-left"
  # The joined buttons choose one of their values
  click(v.parts[(:insp_align, "right")])
  @test find("title").align == "right"
  click(v.parts[(:insp_weight, 400)])
  @test find("title").font_weight == 400

  # The eye hides the clip, and the lock keeps the sliders from changing it
  click(v.parts[:insp_on])
  @test !find("title").on
  click(v.parts[:insp_lock])
  @test find("title").lock
  frames()
  track = rail(v.parts[(:insp_slider, :opacity)])
  press((num(track.left) + 2.0, num(track.top) + 1.0)); release()
  frames()
  @test find("title").opacity == 1.0

  # A video shows the part of its file that it plays
  v.selected = ["opening"]
  frames()
  @test haskey(v.parts, (:insp_slider, :speed)) && haskey(v.parts, (:insp_slider, :gain))
  # Pulled past its end, the Volume slider's thumb stops short of the value beside it, which stays
  s = v.parts[(:insp_slider, :gain)]
  track = rail(s)
  y, right = num(track.top) + 1.0, num(track.left) + num(track.width)
  press((right - num(track.width) * (s.max - s.value) / (s.max - s.min), y))
  at((right + 100.0, y)); at((right + 300.0, y))
  value = text_in(scene(w), VideoViews._decibels(s.max))
  @test value !== nothing && value.from.color == VideoViews.theme(v).text
  # The thumb swells to 1.28 times its size while it's held. The value moves out with the track,
  # and stops short of the button beside it.
  @test s.over.x > 5
  @test right + s.over.x + 9 * 1.28 < num(value.left)
  @test num(value.left) + num(value.width) < num(rect(v.parts[(:insp_reset, :gain)]).left)
  release()
  # With nothing selected, the Inspector shows the project
  v.selected = String[]
  frames()
  click(v.parts[(:proj_fps, 60.0)])
  @test doc.cut.fps == 60.0
  VideoViews.close!(v)
end

@testset "a drag joined into one step of undo still marks the project changed after a save" begin
  v = VideoViews.VideoView(path=cut_path)
  doc = VideoViews.load!(v)
  VideoViews._live_prop!(v, "title", :opacity; opacity=0.8)
  VideoViews.save!(v)
  @test !VideoViews.edited(v)
  VideoViews._live_prop!(v, "title", :opacity; opacity=0.6)
  @test VideoViews.edited(v)
  VideoViews.close!(v)
end

@testset "the Media panel shows the folder's files, and a drag puts one on the timeline" begin
  proj = joinpath(dir, "media")
  mkpath(proj)
  cp(walk, joinpath(proj, "walk.mp4"))
  cp(green, joinpath(proj, "green.png"))
  hum = joinpath(proj, "hum.wav")
  run(pipeline(`$ffmpeg -v error -y -f lavfi -i sine=f=330:r=16000:d=1.5 $hum`, stdout=devnull, stderr=devnull))
  path = joinpath(proj, "m.cut")
  write(path, """
  size: 320x180
  fps: 24

  clip opening
    video: walk.mp4
    track: v1
    at: 0:00
    cut: 0:00..0:02
  """)
  v = VideoViews.VideoView(path=path, side_tab=:media, fitting=false, px_per_sec=80.0)
  w = Window(v, size=(1100px, 800px))
  (; frames, at, press, release, click, key) = drive(w)
  frames()
  doc = VideoViews.load!(v)
  @test v.media_files == ["green.png", "hum.wav", "walk.mp4"]

  # Each file says how often the video uses it
  uses = VideoViews._media_uses(v)
  @test get(uses, joinpath(proj, "walk.mp4"), 0) == 1 && get(uses, hum, 0) == 0
  @test VideoViews._uses_words(0) == "Not used yet" && VideoViews._uses_words(2) == "Used twice"

  # Each shows a picture once it is made: a frame of a video, and the shape of a sound
  stop = time() + 30
  while (get(VideoViews.THUMBNAILS, joinpath(proj, "walk.mp4"), :none) in (:none, :making) ||
         !haskey(v.waveforms, hum)) && time() < stop
    VideoViews.tick!(v); frames(); sleep(0.05)
  end
  png = get(VideoViews.THUMBNAILS, joinpath(proj, "walk.mp4"), nothing)
  @test png !== nothing && isfile(png)
  @test haskey(v.waveforms, hum)
  frames()

  card(rel) = v.parts[(:media_card, rel)]
  tl = v.timeline_area
  x0 = tl[1] + VideoViews.LANE_HEADER_W
  lane(trk) = tl[2] + VideoViews.RULER_H + (findfirst(==(trk), VideoViews.ordered_tracks(doc.cut)) - 0.5) * VideoViews.LANE_H

  # While the mouse is over a file, the timeline outlines the clips that show it. A click selects them.
  at(card("walk.mp4"))
  @test VideoViews._hovered_media(v) == joinpath(proj, "walk.mp4")
  click(card("walk.mp4"))
  @test v.selected == ["opening"] && v.drag === nothing
  click(card("hum.wav"))
  @test isempty(v.selected)

  # A drag of the picture onto v1 at 3 s puts it there. On the way, the timeline shows where it will land.
  n = length(doc.cut.clips)
  press(card("green.png")); at((x0 + 3.0 * v.px_per_sec, lane("v1")))
  @test v.drag.track == "v1" && isapprox(v.drag.at, 3.0, atol=0.05)
  ghost = VideoViews._with_placing(v, doc.cut).clips[end]
  @test ghost.src == "green.png" && ghost.id == VideoViews._placing_id(v) && VideoViews._shows_name(v, ghost)
  release()
  pic = doc.cut.clips[end]
  @test length(doc.cut.clips) == n + 1 && v.drag === nothing
  @test pic.kind == :image && pic.src == "green.png" && pic.track == "v1" && isapprox(pic.at, 3.0, atol=0.05)
  @test v.selected == [pic.id]
  # One ⌘Z takes it away
  key(Keys.z, Keys.cmd)
  @test length(doc.cut.clips) == n

  # A sound let go over a lane of pictures goes on a1, at the time under the mouse
  press(card("hum.wav")); at((x0 + 1.0 * v.px_per_sec, lane("v1"))); release()
  sound = doc.cut.clips[end]
  @test sound.kind == :audio && sound.track == "a1" && isapprox(sound.at, 1.0, atol=0.05) && isapprox(sound.dur, 1.5, atol=0.1)

  # Let go away from the timeline, it adds nothing
  n = length(doc.cut.clips)
  press(card("walk.mp4")); at((x0 + 100.0, tl[2] - 80.0)); release()
  @test length(doc.cut.clips) == n && v.drag === nothing

  # + adds the file at the end of its lane
  click(v.parts[(:media_add, "walk.mp4")])
  @test doc.cut.clips[end].track == "v1" && doc.cut.clips[end].at ≈ 2.0
  @test VideoViews._media_uses(v)[joinpath(proj, "walk.mp4")] == 2
  VideoViews.close!(v)
end

@testset "a right-click on a video or a sound clip offers to transcribe it" begin
  silent = joinpath(dir, "silent.mp4")
  run(pipeline(`$ffmpeg -v error -y -f lavfi -i testsrc=d=1:s=160x90:r=24 $H264 -pix_fmt yuv420p $silent`, stdout=devnull, stderr=devnull))
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames, at) = drive(w)
  frames()
  doc = VideoViews.load!(v)
  find(id) = doc.cut.clips[findfirst(c -> c.id == id, doc.cut.clips)]
  VideoViews.probe_cached!(v, walk)
  VideoViews.probe_cached!(v, silent)
  @test first.(VideoViews._clip_menu(v, find("opening"))) == ["Transcribe"]
  # A title has no menu, and a video with no sound has nothing to transcribe
  @test isempty(VideoViews._clip_menu(v, find("title")))
  mute = Cuts.Clip(id="mute", kind=:video, src="silent.mp4", track="v1", at=0.0, dur=1.0)
  @test first.(VideoViews._clip_menu(v, mute)) == ["No Sound to Transcribe"]

  # A right-click on a clip selects it and shows its menu
  tl = v.timeline_area
  x0 = tl[1] + VideoViews.LANE_HEADER_W
  y = tl[2] + VideoViews.RULER_H + (findfirst(==("v1"), VideoViews.ordered_tracks(doc.cut)) - 0.5) * VideoViews.LANE_H
  at((VideoViews.time_to_x(v, 1.0, x0), y))
  w.keys |= Keys.mouse_right; onkey(w, KeyPress{Keys.mouse_right}(0, w)); w.keys ⊻= Keys.mouse_right
  frames()
  menu = VideoViews.Menus.open_menu(w)
  @test VideoViews.Menus.menu_words(menu) == ["Transcribe"] && v.selected == ["opening"]
  close_popup!(w, :menu)

  # Once its file has words, the item shows them in the Transcript panel, which lists them with Generate Captions
  v.transcripts.cache[walk] = Media.Phrase[Media.Phrase(0.2, 1.0, "Hello there")]
  items = VideoViews._clip_menu(v, find("opening"))
  @test first.(items) == ["Show Transcript"]
  items[1][2]()
  frames()
  @test v.side_tab == :transcript && haskey(v.parts, (:tr_phrase, 1)) && haskey(v.parts, :tr_gen_caps)
  @test !haskey(v.parts, :tr_all)
  VideoViews.close!(v)
end

@testset "a toast follows a transcription: how far it has got, then what came of it" begin
  v = VideoViews.VideoView(path=cut_path)
  w = Window(v, size=(1000px, 640px))
  (; frames, click, shot) = drive(w)
  v.side_tab = :none
  frames()
  # The toolbar has no tab for the Transcript panel. The toast and the clip's menu open it.
  @test haskey(v.parts, (:side_tab, :inspector)) && !haskey(v.parts, (:side_tab, :transcript))
  doc = VideoViews.load!(v)
  find(id) = doc.cut.clips[findfirst(c -> c.id == id, doc.cut.clips)]
  # A job that runs, which is a program that sleeps and has written that it's 40% done: no real transcription starts
  progress = joinpath(dir, "progress")
  write(progress, "done 0.4\n")
  job = Media.Transcribe.Transcription(walk, run(`sleep 60`, wait=false), joinpath(dir, "text"), progress, 0.0, false, nothing, "")
  v.transcripts.active[walk] = job
  VideoViews.toast_transcript!(v, walk)
  frames()
  card = v.parts[(:toast, walk)]
  r, stage = rect(card), rect(v.viewer_node)
  n(l) = Float64(l.value)
  # The toast is at the bottom right of the stage, and the panel at the right doesn't open
  @test r !== nothing && v.side_tab == :none && job.done ≈ 0.4
  @test isapprox(n(r.left + r.width), n(stage.left + stage.width) - VideoViews.PANEL_GAP; atol=1) &&
        isapprox(n(r.top + r.height), n(stage.top + stage.height) - VideoViews.PANEL_GAP; atol=1)
  # While it runs, the clip's menu says so and has nothing to pick
  @test VideoViews._clip_menu(v, find("opening")) == ["Transcribing…" => nothing]
  shot("toast-running")

  # It ends with words: the toast says how many, and its button opens the panel that lists them
  job.text = "0.2\t1.0\tHello there"
  kill(job.process)
  frames()
  @test !haskey(v.transcripts.active, walk) && length(v.transcripts.cache[walk]) == 1
  @test haskey(v.parts, (:toast_show, walk)) && rect(v.parts[(:toast_show, walk)]) !== nothing
  shot("toast-done")
  click(v.parts[(:toast_show, walk)])
  frames()
  @test v.side_tab == :transcript && isempty(VideoViews.TOASTS[v])

  # A toast of words that were written down goes by itself
  VideoViews.transcribe_media!(v, "walk.mp4")   # they're known, so nothing runs
  frames()
  list = VideoViews.TOASTS[v]
  @test length(list) == 1 && isfinite(list[1][2]) && v.side_tab == :transcript
  list[1] = (walk, time() - 1)
  frames()
  @test isempty(VideoViews.TOASTS[v])

  # A failure stays until its × closes it, which forgets it
  v.side_tab = :none
  v.transcripts.errors[walk] = "walk.mp4 has no sound that macOS can read"
  delete!(v.transcripts.cache, walk)
  VideoViews.toast_transcript!(v, walk)
  frames()
  @test haskey(v.parts, (:toast_close, walk)) && length(VideoViews.TOASTS[v]) == 1
  shot("toast-failed")
  click(v.parts[(:toast_close, walk)])
  frames()
  @test isempty(VideoViews.TOASTS[v]) && !haskey(v.transcripts.errors, walk)
  VideoViews.close!(v)
end
