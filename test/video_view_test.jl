# Tests for Ladder's video editor integration: `VideoDirectory` (`.ladder` + `OWN_KINDS`,
# no auto-detection), `CutFile` (`.cut`), editing/undo/save/unsaved hooks, `⌘E` text
# round-trip, `agent_shown`, `new_video!`, and clean shutdown.
# Run with:
# `julia -O0 --project=. test/video_view_test.jl`

@use Test: @test, @testset, @test_throws
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "./drive" drive
@use "./media_tools" H264

const Videos = K.Videos
const Cuts = Videos.Cuts

const root = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(root, "settings")

# 1. A plain folder containing project.cut and NO .ladder file
const plain_dir = joinpath(root, "plain_video")
mkpath(plain_dir)
write(joinpath(plain_dir, "project.cut"), """
size: 1920x1080
fps: 30
bg: #111111

clip title
  text: "Plain Folder Clip"
  track: v1
  at: 0:00
  for: 4s
""")

# 2. A VideoDirectory declared via .ladder, initially WITHOUT project.cut (auto-scaffolded on open)
const scaffold_dir = joinpath(root, "scaffold_video")
mkpath(scaffold_dir)
write(joinpath(scaffold_dir, ".ladder"), """
```julia
Ladder.VideoDirectory
```
""")

# 3. A VideoDirectory with a pre-existing project.cut containing a clip
const edit_dir = joinpath(root, "edit_video")
mkpath(edit_dir)
write(joinpath(edit_dir, ".ladder"), """
```julia
Ladder.VideoDirectory
```
""")
const edit_proj = joinpath(edit_dir, "project.cut")
write(edit_proj, """
size: 1920x1080
fps: 30
bg: #111111

clip title
  text: "Hello Ladder"
  track: v1
  at: 0:00
  for: 6s
""")

const e = K.build_editor(scaffold_dir)
const w = K.window!(e, size=(1000px, 640px))
const (; frames, key) = drive(w, frames=3, latest=true)
frames()

@testset "no auto-detection for plain folder with project.cut" begin
  @test K.found_kind(plain_dir) === K.FS.Directory
  plain_obj = K.FS.get(FSPath(plain_dir))
  @test plain_obj isa K.FS.Directory
  @test !(plain_obj isa K.VideoDirectory)
end

@testset "VideoDirectory via .ladder scaffolds project.cut and opens directly into VideoView" begin
  # Wait for .ladder execution and show_opened!
  frames(3)
  d = K.FS.get(FSPath(scaffold_dir))
  @test d isa K.VideoDirectory
  @test K.entry_icon(d) == "film"
  @test K.page_first(e, d)
  @test K.page_fills(e, d)
  @test K.page_covers(e, d)
  @test K.crumb_in_page(e, d)

  # Opening scaffold_dir auto-created project.cut and mounted VideoView
  scaffold_proj = joinpath(scaffold_dir, "project.cut")
  @test isfile(scaffold_proj)
  @test e.buf.path == scaffold_dir && e.buf.view == :file
  @test K.page_object(e) isa K.VideoDirectory
  v = K.page_view(e, d)
  @test v isa Videos.VideoView
  @test v.path == scaffold_proj
  @test w.focus === v

  # Show Folder As offers Video -> K.VideoDirectory
  @test any(c -> c.name == "Video" && c.from === K.VideoDirectory, K.choices_for(K.KindChoice, e))

  # agent_shown(e) returns the VideoView when viewing VideoDirectory
  @test K.agent_shown(e) === v
end

@testset "editing, undo, save, and unsaved hooks in Ladder window" begin
  K.folder_pages!(edit_dir)
  d = K.FS.get(FSPath(edit_dir))
  @test d isa K.VideoDirectory
  Base.invokelatest(K.open!, e, d)
  frames(3)

  v = K.page_view(e, d)
  @test v isa Videos.VideoView
  @test v.path == edit_proj
  @test w.focus === v
  @test length(v.doc.cut.clips) == 1
  @test !K.page_edited(e)
  @test isempty(K.unsaved_videos(e))
  @test !K.unsaved()
  @test K.closes!(e, w)

  # Move playhead into the middle of the 6s clip and press S to split
  v.clock.playhead = 3.0
  key(Keys.s)
  frames(2)
  @test length(v.doc.cut.clips) == 2
  @test Videos.edited(v)
  @test K.page_edited(e)
  @test v in K.unsaved_videos(e)
  @test K.unsaved()
  @test !K.closes!(e, w)
  frames(1)
  asked = only(p for p in popups(w) if p.key == :close_ask).content
  @test K.describe(asked).children[1].children[1].content == "Save the changes to this video?"
  # Dismiss the close prompt popup created by closes!(e, w)
  close_popup!(w, :close_ask)
  frames(1)

  # ⌘Z restores clip count and clears edited state
  key(Keys.z, Keys.cmd)
  frames(2)
  @test length(v.doc.cut.clips) == 1
  @test !Videos.edited(v)
  @test !K.page_edited(e)
  @test isempty(K.unsaved_videos(e))
  @test !K.unsaved()
  @test K.closes!(e, w)

  # Split again and save with ⌘S
  v.clock.playhead = 3.0
  key(Keys.s)
  frames(2)
  @test length(v.doc.cut.clips) == 2 && Videos.edited(v)
  key(Keys.s, Keys.cmd)
  frames(2)
  @test !Videos.edited(v)
  @test !K.page_edited(e)
  @test isempty(K.unsaved_videos(e))
  saved_cut, warns = Cuts.parse_cut(read(edit_proj, String))
  @test isempty(warns) && length(saved_cut.clips) == 2
end

@testset "⌘E text mode round-trip and agent_shown on CutFile" begin
  K.open!(e, edit_proj)
  frames(3)

  @test e.buf.path == edit_proj && e.buf.view == :file
  @test K.cut_page(e.buf) && K.cut_shown(e) && K.video_shown(e)
  @test K.page_object(e) isa K.CutFile
  @test K.file_icon(edit_proj) == "film" && "film" in K.FILE_ICONS
  @test K.levels(e) == (K.FILE_LEVELS..., "the video editor for the file")
  @test K.level(e) == 3

  v = e.nodes[(:video, edit_proj)]
  @test v isa Videos.VideoView
  @test w.focus === v
  @test K.agent_shown(e) === v

  # Verify no name collision between cut_part (video editor) and video_part (standalone video files)
  @test K.cut_part !== K.video_part

  # Verify Videos.pause!(v) pauses both clock and pool players, and ⌘E calls pause!
  # A player of a file that isn't there has no player of macOS behind it
  dummy_cp = Videos.Playback.ClipPlayer(joinpath(root, "no such clip.mp4"))
  dummy_cp.playing, dummy_cp.play_rate = true, 1.0
  v.pool.players["__dummy__"] = dummy_cp
  v.clock.playing = true
  Videos.pause!(v)
  @test !v.clock.playing && !dummy_cp.playing && dummy_cp.play_rate == 0.0

  # Unsaved visual edit before stepping down, plus active playback right when ⌘E fires
  v.clock.playhead = 1.5
  key(Keys.s)
  frames(2)
  @test length(v.doc.cut.clips) == 3 && Videos.edited(v)
  v.pool.players["__dummy__"] = dummy_cp
  dummy_cp.playing = true
  dummy_cp.play_rate = 1.0
  v.clock.playing = true

  # Press ⌘E to step down to :text — pauses both clock and pool, and saves visual edits
  key(Keys.e, Keys.cmd)
  frames(2)
  @test !v.clock.playing && !dummy_cp.playing && dummy_cp.play_rate == 0.0
  delete!(v.pool.players, "__dummy__")
  @test e.buf.view == :text
  @test K.cut_source(e.buf)
  @test !K.readonly(e.buf)
  @test K.level(e) == 2
  @test w.focus === e
  @test K.agent_shown(e) === nothing
  @test any(l -> strip(l) == "fps: 30", e.buf.lines)
  # The 3 clips from before ⌘E are present in the text buffer
  @test count(l -> startswith(strip(l), "clip "), e.buf.lines) == 3

  # Edit fps: 30 -> fps: 60 in the text buffer and save with ⌘S
  idx = findfirst(l -> strip(l) == "fps: 30", e.buf.lines)
  @test idx !== nothing
  K.edit!(e.buf, (idx, 0), (idx, length(e.buf.lines[idx])), "fps: 60")
  @test K.dirty(e.buf)
  key(Keys.s, Keys.cmd)
  frames(2)
  @test !K.dirty(e.buf)
  @test occursin("fps: 60", read(edit_proj, String))

  # Step down to the bytes (level 1), as :hex and then as :bits, then back to :file (level 3)
  K.level!(e, 1)
  frames(2)
  @test e.buf.view == :hex && K.level(e) == 1 && K.readonly(e.buf)
  K.way!(e, 1, 2)
  frames(2)
  @test e.buf.view == :bits && K.level(e) == 1 && K.readonly(e.buf)

  # Press ⌘E from :bits returns to :file (level 3) and reloads VideoView with fps == 60.0
  key(Keys.e, Keys.cmd)
  frames(3)
  @test e.buf.view == :file
  @test K.level(e) == 3
  @test w.focus === v
  @test v.doc.cut.fps == 60.0
  @test K.agent_shown(e) === v
end

@testset "the path in the video's top bar can be pinned" begin
  (; at, click, shot) = drive(w, frames=3, latest=true)
  v = K.agent_shown(e)
  @test v isa Videos.VideoView && K.crumb_in_page(e) && K.crumb_pins(e)
  title, grip = e.nodes[:title], v.parts[:grip]
  trail() = (p = findfirst(p -> p.key == :title_trail, popups(w)); p === nothing ? nothing : popups(w)[p].content)
  away = (K.num(rect(v.viewer_node).left) + 100.0, K.num(rect(v.viewer_node).top) + 100.0)
  at(away)
  @test trail() === nothing
  # The file's name is in the middle of its room in the video's top bar, as in a design's toolbar
  @test abs(K.num(rect(title).left + rect(title).width / 2) - K.num(rect(grip).left + rect(grip).width / 2)) <= 2
  # The mouse over the file's name shows the path, and a click on the name pins it
  at(title); sleep(K.TT_WAIT + 0.05); frames(3)
  @test trail() !== nothing
  name = only(c for c in values(trail().crumbs) if c.last)
  click(name)
  @test e.pinned && K.trail_pinned(e)
  # It stays when the mouse leaves it, in the middle of the video's top bar, with no shadow or border
  at(away); frames(3)
  t = trail()
  @test t !== nothing && t.centred
  tr, gr = rect(t), rect(grip)
  @test abs(K.num(tr.left + tr.width / 2) - K.num(gr.left + gr.width / 2)) <= 2
  @test K.num(tr.left) >= K.num(gr.left) - 0.5 && K.num(tr.left + tr.width) <= K.num(gr.left + gr.width) + 0.5
  shot("video-path-pinned")
  # A second click lets it go when the mouse leaves it
  click(only(c for c in values(trail().crumbs) if c.last))
  @test !e.pinned && !K.trail_pinned(e)
  at(away); frames(3)
  @test trail() === nothing
end

@testset "the video's top bar has the ladder" begin
  (; frames, at, click, shot) = drive(w, frames=3, latest=true)
  v = K.agent_shown(e)
  @test v isa Videos.VideoView && K.crumb_in_page(e) && K.level(e) == 3
  # It's the ladder, at the right end of the video's top bar, after Save, in line with its buttons
  m, save = e.nodes[:mode], v.parts[:save_btn]
  r, s = rect(m), rect(save)
  @test K.level_picture(m).children[1].name == "Ladder"
  @test r.height == s.height == 26px && K.num(r.left) > K.num(s.left + s.width) && r.top == s.top
  # The mouse over it opens the menu of the file's three levels, to the left, so its top row is under the mouse
  at(m); sleep(2K.OPENS_IN); frames(3)
  l = e.nodes[K.LEVELS_KEY]
  @test l.open && length(l.stops) == 3
  top = rect(l.stops[3])
  @test abs(K.num(top.left + top.width) - K.num(r.left + r.width)) <= 1
  # A row of the menu is higher than the picture here, so the menu starts over the picture, with its top row's middle at the picture's
  @test top.height == K.LEVEL_ROW_H && top.top + top.height / 2 == r.top + r.height / 2
  shot("video-levels")
  # A click on the ladder goes down to the `.cut` file's text. The top bar has the ladder there too, with a rung coloured.
  click(l.stops[3])
  @test e.buf.view == :text && K.level(e) == 2 && K.cut_source(e.buf)
  at((10, 300)); sleep(2K.OPENS_IN); frames(3)
  @test K.level_picture(e.nodes[:mode]).children[1].name == "Ladder"
  # A click on the ladder goes back up to the video editor
  click(e.nodes[:mode])
  @test e.buf.view == :file && K.level(e) == 3 && K.agent_shown(e) isa Videos.VideoView
  at((10, 300)); sleep(2K.OPENS_IN); frames(3)
end

@testset "the sidebar of a video's folder is its media pane" begin
  ffmpeg = Videos.Media.tool("ffmpeg")
  dir = joinpath(root, "media_video")
  mkpath(joinpath(dir, "clips"))
  write(joinpath(dir, ".ladder"), "```julia\nLadder.VideoDirectory\n```\n")
  write(joinpath(dir, "project.cut"), """
  size: 320x180
  fps: 24

  clip walk
    video: clips/walk.mp4
    track: v1
    at: 0:00
    cut: 0:00..0:02
  """)
  walk = joinpath(dir, "clips", "walk.mp4")
  run(pipeline(`$ffmpeg -v error -y -f lavfi -i testsrc=d=2:s=160x90:r=24 $H264 -pix_fmt yuv420p $walk`, stdout=devnull, stderr=devnull))
  hum = joinpath(dir, "hum.wav")
  run(pipeline(`$ffmpeg -v error -y -f lavfi -i sine=f=330:r=16000:d=1.5 $hum`, stdout=devnull, stderr=devnull))
  K.folder_pages!(dir)
  d = K.FS.get(FSPath(dir))
  @test d isa K.VideoDirectory
  Base.invokelatest(K.open!, e, d)
  e.panel || Base.invokelatest(K.toggle_panel!, e)
  K.state_of(e, K.TabsState).files = true   # the tab of the file that shows holds the folder's list, open: see test/sidebar_test.jl
  # The sidebar slides in
  (; at, press, release, click) = drive(w, frames=3, latest=true)
  stop = time() + 1.0
  while time() < stop
    frames(1); sleep(0.02)
  end
  v = K.page_view(e, d)
  @test v isa Videos.VideoView && K.directory(e) isa K.VideoDirectory

  # The sidebar lists the folder, with each folder's video, sound and picture files under it, and how often the video uses each
  row(path) = e.nodes[(:media_row, path)]
  @test haskey(e.nodes, (:media_row, walk)) && haskey(e.nodes, (:media_row, hum))
  @test row(walk).inset && row(walk).rel == "clips/walk.mp4" && !row(hum).inset
  @test row(walk).uses == 1 && row(hum).uses == 0
  @test haskey(e.nodes, (:video_folder_row, joinpath(dir, "clips"))) && haskey(e.nodes, (:video_folder_row, joinpath(dir, "project.cut")))
  # So the video editor has no Media panel
  @test Videos.media_elsewhere(v) && v.side_tab != :media && !haskey(v.parts, (:side_tab, :media))

  # While the mouse is over a file, the timeline outlines its clips. A click selects them.
  at(row(walk))
  @test Videos.hovered_file(v) == walk
  click(row(walk))
  @test v.selected == ["walk"]

  # A drag of the sound onto the timeline puts it where it lands
  tl = v.timeline_area
  x0 = tl[1] + Videos.LANE_HEADER_W
  lanes = Videos.ordered_tracks(v.doc.cut)
  y = tl[2] + Videos.RULER_H + (findfirst(==("a1"), lanes) - 0.5) * Videos.LANE_H
  n = length(v.doc.cut.clips)
  press(row(hum)); at((x0 + 1.0 * v.px_per_sec, y)); release()
  @test length(v.doc.cut.clips) == n + 1
  sound = v.doc.cut.clips[end]
  @test sound.kind == :audio && sound.src == "hum.wav" && sound.track == "a1" && isapprox(sound.at, 1.0, atol=0.1)
  frames()
  @test row(hum).uses == 1
  @test Videos.undo!(v)
  frames()
  @test !K.page_edited(e)
end

@testset "New Video command and clean shutdown" begin
  new_parent = joinpath(root, "workspace")
  mkpath(new_parent)
  K.open_folder!(e, new_parent)
  frames(2)

  created = Base.invokelatest(K.new_video!, e)
  frames(3)
  @test isdir(created)
  @test isfile(joinpath(created, ".ladder"))
  @test isfile(joinpath(created, "project.cut"))
  @test K.FS.get(FSPath(created)) isa K.VideoDirectory
  @test K.page_object(e) isa K.VideoDirectory
  @test K.agent_shown(e) isa Videos.VideoView

  # Cleanup closes all video views cleanly
  @test !isempty(K.videos(e))
  K.close_videos!(e)
  @test isempty(K.videos(e))
  @test isempty(K.unsaved_videos(e))
end

@testset "Video agent tools (for_agents.jl)" begin
  function _is_plain_data(x)::Bool
    (x === nothing || x isa Bool || x isa Number || x isa AbstractString) && return true
    if x isa Tuple
      return all(_is_plain_data, x)
    elseif x isa AbstractVector
      return all(_is_plain_data, x)
    elseif x isa AbstractDict
      return all((k isa AbstractString || k isa Symbol) && _is_plain_data(v) for (k, v) in x)
    end
    false
  end

  agent_dir = joinpath(root, "agent_video")
  mkpath(agent_dir)
  write(joinpath(agent_dir, ".ladder"), """
```julia
Ladder.VideoDirectory
```
""")
  agent_proj = joinpath(agent_dir, "project.cut")
  write(agent_proj, """
size: 640x360
fps: 30
bg: #102030
""")

  # Synthetic 2.0s 320x180 30fps MP4 with tone + silence + tone
  ffmpeg = Videos.Media.tool("ffmpeg")
  sample_mp4 = joinpath(agent_dir, "sample.mp4")
  audio_graph = "sine=f=440:r=44100:d=0.6[a1];anullsrc=r=44100:cl=mono,atrim=0:0.8[a2];sine=f=880:r=44100:d=0.6[a3];[a1][a2][a3]concat=n=3:v=0:a=1[aout]"
  run(pipeline(`$ffmpeg -v error -y
    -f lavfi -i testsrc=size=320x180:rate=30:duration=2
    -filter_complex $audio_graph
    -map 0:v -map "[aout]"
    $H264 -pix_fmt yuv420p -c:a aac -b:a 128k -shortest $sample_mp4`,
    stdout=devnull, stderr=devnull))
  @test isfile(sample_mp4)

  K.folder_pages!(agent_dir)
  d = K.FS.get(FSPath(agent_dir))
  @test d isa K.VideoDirectory
  Base.invokelatest(K.open!, e, d)
  frames(3)

  v = K.page_view(e, d)
  @test v isa Videos.VideoView
  @test K.agent_shown(e) === v

  # Offer.about, Offer.status, Offer.tools
  about_txt = K.Offer.about(v)
  @test !isempty(about_txt)
  @test occursin(".cut", about_txt)
  @test occursin("undo", lowercase(about_txt)) || occursin("⌘Z", about_txt)

  status0 = K.Offer.status(v)
  @test occursin("640×360", status0)
  @test occursin("30 fps", status0)
  @test occursin("0 clips", status0)
  @test occursin("playhead 0:00", status0)
  @test occursin("Saved.", status0)

  offered = K.Offer.tools(v)
  expected_names = Set([
    :timeline, :media, :transcript, :silences, :contact_sheet, :render_frame,
    :add_clip!, :move!, :trim!, :split!, :slip!, :delete!, :set!, :cut_ranges!,
    :generate_captions!, :add_marker!, :set_work!, :seek!, :undo!, :redo!,
    :save!, :export_video!,
  ])
  tool_map = Dict(nameof(t.f) => t.f for t in offered)
  @test length(offered) == 22
  @test keys(tool_map) == expected_names
  # Security invariant: every offered tool belongs strictly to VideoTools (never Base)
  @test all(t -> parentmodule(t.f) === K.VideoTools, offered)

  t_timeline = tool_map[:timeline]
  t_media = tool_map[:media]
  t_transcript = tool_map[:transcript]
  t_silences = tool_map[:silences]
  t_sheet = tool_map[:contact_sheet]
  t_render = tool_map[:render_frame]
  t_add = tool_map[:add_clip!]
  t_move = tool_map[:move!]
  t_trim = tool_map[:trim!]
  t_split = tool_map[:split!]
  t_slip = tool_map[:slip!]
  t_delete = tool_map[:delete!]
  t_set = tool_map[:set!]
  t_cut_ranges = tool_map[:cut_ranges!]
  t_captions = tool_map[:generate_captions!]
  t_marker = tool_map[:add_marker!]
  t_work = tool_map[:set_work!]
  t_seek = tool_map[:seek!]
  t_undo = tool_map[:undo!]
  t_redo = tool_map[:redo!]
  t_save = tool_map[:save!]
  t_export = tool_map[:export_video!]

  # 1. Inspect & perceive tools
  mlist = t_media(v)
  @test _is_plain_data(mlist)
  @test length(mlist) == 1
  @test mlist[1]["file"] == "sample.mp4"
  @test mlist[1]["kind"] == "video"
  @test mlist[1]["width"] == 320 && mlist[1]["height"] == 180
  @test mlist[1]["has_video"] && mlist[1]["has_audio"]
  @test 1.8 <= mlist[1]["dur"] <= 2.2

  sils = t_silences(v, "sample.mp4"; threshold_db=-35.0, min_dur=0.4)
  @test _is_plain_data(sils)
  @test length(sils) >= 1
  @test sils[1]["start"] >= 0.4 && sils[1]["stop"] <= 1.6 && sils[1]["dur"] >= 0.4

  sheet_png = t_sheet(v, "sample.mp4"; cols=2, rows=2, thumb_w=160)
  @test _is_plain_data(sheet_png)
  @test isfile(sheet_png) && filesize(sheet_png) > 0 && endswith(sheet_png, ".png")

  # 2. add_clip! (video with auto-probed dur + text overlay)
  c_vid = t_add(v; kind="video", id="vid", src="sample.mp4", at=0.0)
  @test _is_plain_data(c_vid)
  @test c_vid["id"] == "vid" && c_vid["kind"] == "video"
  @test 1.8 <= c_vid["dur"] <= 2.2
  @test v.selected == ["vid"]
  @test length(v.doc.cut.clips) == 1

  c_txt = t_add(v; kind=:text, id="title", track="v2", at=0.0, dur=1.5, text="Hello Agent")
  @test _is_plain_data(c_txt)
  @test c_txt["id"] == "title" && c_txt["kind"] == "text" && c_txt["track"] == "v2"
  @test length(v.doc.cut.clips) == 2

  tl = t_timeline(v)
  @test _is_plain_data(tl)
  @test tl["width"] == 640 && tl["height"] == 360 && tl["fps"] == 30.0
  @test tl["edited"] == true
  @test length(tl["clips"]) == 2
  @test occursin("Unsaved changes.", K.Offer.status(v))
  @test occursin("2 clips", K.Offer.status(v))

  # 3. split!, move!, trim!, slip!, set!
  sp = t_split(v, "vid", 1.0; tail_id="vid_b")
  @test _is_plain_data(sp)
  @test sp["head"]["id"] == "vid"
  @test sp["head"]["dur"] ≈ 1.0 atol=1e-4
  @test sp["tail"]["id"] == "vid_b"
  @test sp["tail"]["at"] ≈ 1.0 atol=1e-4
  @test length(v.doc.cut.clips) == 3

  mv_c = t_move(v, "vid_b"; at=1.2, track="v1")
  @test _is_plain_data(mv_c)
  @test mv_c["at"] ≈ 1.2 atol=1e-4

  tr_c = t_trim(v, "vid_b"; in_delta=0.1, out_delta=-0.1)
  @test _is_plain_data(tr_c)
  @test tr_c["at"] ≈ 1.3 atol=1e-4
  @test tr_c["in_pt"] ≈ 1.1 atol=1e-4

  sl_c = t_slip(v, "vid_b", 0.05)
  @test _is_plain_data(sl_c)
  @test sl_c["at"] ≈ 1.3 atol=1e-4
  @test sl_c["in_pt"] ≈ 1.15 atol=1e-4

  set_c = t_set(v, "title"; text="Edited Title", opacity=0.85, pos=[12, -8], fx=Dict("brightness" => 0.1))
  @test _is_plain_data(set_c)
  @test set_c["text"] == "Edited Title"
  @test set_c["opacity"] ≈ 0.85 atol=1e-6
  @test set_c["pos"] == (12.0, -8.0)
  @test set_c["fx"]["brightness"] ≈ 0.1 atol=1e-6

  # 4. cut_ranges! (single undoable batch)
  before_cut_dur = Cuts.duration(v.doc.cut)
  tl_cut = t_cut_ranges(v, [[0.2, 0.5]]; keep=false, track="v1")
  @test _is_plain_data(tl_cut)
  @test tl_cut["duration"] < before_cut_dur
  @test t_undo(v) == true
  @test Cuts.duration(v.doc.cut) ≈ before_cut_dur atol=1e-4
  @test t_redo(v) == true
  @test Cuts.duration(v.doc.cut) < before_cut_dur
  @test t_undo(v) == true

  # 5. add_marker!, set_work!, seek!, render_frame
  mk = t_marker(v, 0.5, "Intro Beat"; color="#ffaa00")
  @test _is_plain_data(mk) && mk["label"] == "Intro Beat"
  @test mk["at"] ≈ 0.5 atol=1e-6
  @test length(v.doc.cut.markers) == 1

  wk = t_work(v, 0.0, 1.0)
  @test _is_plain_data(wk) && wk == (0.0, 1.0)
  @test v.doc.cut.work == (0.0, 1.0)
  @test t_work(v, nothing) === nothing
  @test v.doc.cut.work === nothing

  v.clock.playing = true
  ph = t_seek(v, 0.5)
  @test _is_plain_data(ph)
  @test ph ≈ 0.5 atol=1e-4
  @test !v.clock.playing
  @test v.clock.playhead ≈ 0.5 atol=1e-4

  frame_png = t_render(v)
  @test _is_plain_data(frame_png) && isfile(frame_png) && filesize(frame_png) > 0
  frame_png2 = t_render(v, 0.25)
  @test _is_plain_data(frame_png2) && isfile(frame_png2) && filesize(frame_png2) > 0

  # 6. transcript & generate_captions!
  abs_sample = abspath(sample_mp4)
  v.transcripts.cache[abs_sample] = [
    Videos.Media.Phrase(0.0, 0.55, "Hello from Ladder"),
    Videos.Media.Phrase(1.1, 1.65, "Second phrase here"),
  ]
  tr_all = t_transcript(v)
  @test _is_plain_data(tr_all)
  @test length(tr_all) >= 2
  @test tr_all[1]["clip_id"] == "vid" && tr_all[1]["text"] == "Hello from Ladder"

  tr_clip = t_transcript(v, "vid")
  @test _is_plain_data(tr_clip)
  @test length(tr_clip) == 1 && tr_clip[1]["text"] == "Hello from Ladder"

  tr_file = t_transcript(v, "sample.mp4")
  @test _is_plain_data(tr_file)
  @test length(tr_file) == 2 && tr_file[1]["start"] == 0.0 && tr_file[2]["text"] == "Second phrase here"

  cap_clip = t_captions(v; style="top")
  @test _is_plain_data(cap_clip)
  @test cap_clip["kind"] == "captions" && cap_clip["caption_style"] == "top"
  @test length(cap_clip["cues"]) >= 2

  # Single undo rolls back generate_captions!(style="top") completely
  @test t_undo(v) == true
  @test !any(c -> c.kind == :captions, v.doc.cut.clips)
  @test t_redo(v) == true
  @test any(c -> c.kind == :captions && c.caption_style == "top", v.doc.cut.clips)

  # 7. delete!, undo!, redo!, save!
  n_del = t_delete(v, "title")
  @test _is_plain_data(n_del) && n_del == 1
  @test Videos.Commands.find_clip(v.doc, "title") === nothing
  @test t_undo(v) == true
  @test Videos.Commands.find_clip(v.doc, "title") !== nothing

  saved_p = t_save(v)
  @test _is_plain_data(saved_p) && saved_p == agent_proj
  @test !Videos.edited(v)
  @test occursin("Saved.", K.Offer.status(v))

  # 8. export_video! (srt, png, wait=false schema consistency, and orphan cancellation)
  srt_out = joinpath(agent_dir, "captions.srt")
  res_srt = t_export(v, srt_out; preset="srt")
  @test _is_plain_data(res_srt)
  @test Set(keys(res_srt)) == Set(["ok", "done", "path", "preset", "problem"])
  @test res_srt["ok"] == true && res_srt["done"] == true && res_srt["preset"] == "srt" && isfile(res_srt["path"])
  @test occursin("Hello from Ladder", read(res_srt["path"], String))

  png_out = joinpath(agent_dir, "snapshot.png")
  res_png = t_export(v, png_out; preset="png")
  @test _is_plain_data(res_png)
  @test Set(keys(res_png)) == Set(["ok", "done", "path", "preset", "problem"])
  @test res_png["ok"] == true && res_png["done"] == true && res_png["preset"] == "png" && isfile(res_png["path"])
  @test filesize(res_png["path"]) > 0

  srt_async_out = joinpath(agent_dir, "captions_async.srt")
  res_async = t_export(v, srt_async_out; preset="srt", wait=false)
  @test _is_plain_data(res_async)
  @test Set(keys(res_async)) == Set(["ok", "done", "path", "preset", "problem"])
  @test res_async["ok"] == true && res_async["done"] == true && isfile(res_async["path"])

  # Back-to-back render_frame calls get distinct monotonic paths
  rf_a = t_render(v, 0.2)
  rf_b = t_render(v, 0.2)
  @test rf_a != rf_b && isfile(rf_a) && isfile(rf_b)

  # 9. Input validation: NaN/Inf/negative timeout & non-finite seek!
  @test_throws ErrorException t_transcript(v; timeout=NaN)
  @test_throws ErrorException t_transcript(v; timeout=-1.0)
  @test_throws ErrorException t_transcript(v; timeout=Inf)
  @test_throws ErrorException t_export(v, srt_out; preset="srt", timeout=NaN)
  @test_throws ErrorException t_export(v, srt_out; preset="srt", timeout=-5.0)
  @test_throws ErrorException t_seek(v, NaN)
  @test_throws ErrorException t_seek(v, Inf)
  @test_throws ErrorException t_seek(v, -Inf)

  # 10. Path confinement security tests (../, absolute outside paths, and symlink escapes)
  outside_dir = joinpath(root, "outside_secret")
  mkpath(outside_dir)
  outside_mp4 = joinpath(outside_dir, "secret.mp4")
  cp(sample_mp4, outside_mp4)
  link_file = joinpath(agent_dir, "escape_file.mp4")
  symlink(outside_mp4, link_file)
  link_dir = joinpath(agent_dir, "escape_dir")
  symlink(outside_dir, link_dir)

  outside_rel = joinpath("..", "outside_secret", "secret.mp4")
  outside_out_rel = joinpath("..", "outside_secret", "pwned.srt")
  outside_non_tmp = "/etc/ladder_agent_forbidden.png"

  # Read paths must stay strictly inside base_dir
  @test_throws ErrorException t_silences(v, outside_rel)
  @test_throws ErrorException t_silences(v, outside_mp4)
  @test_throws ErrorException t_silences(v, "escape_file.mp4")
  @test_throws ErrorException t_silences(v, joinpath("escape_dir", "secret.mp4"))

  @test_throws ErrorException t_sheet(v, outside_rel)
  @test_throws ErrorException t_sheet(v, outside_mp4)
  @test_throws ErrorException t_sheet(v, "escape_file.mp4")

  @test_throws ErrorException t_transcript(v, outside_rel)
  @test_throws ErrorException t_transcript(v, outside_mp4)
  @test_throws ErrorException t_transcript(v, "escape_file.mp4")

  @test_throws ErrorException t_add(v; kind=:video, src=outside_rel, dur=1.0)
  @test_throws ErrorException t_add(v; kind=:video, src=outside_mp4, dur=1.0)
  @test_throws ErrorException t_add(v; kind=:video, src="escape_file.mp4", dur=1.0)
  @test_throws ErrorException t_set(v, "vid"; src=outside_rel)
  @test_throws ErrorException t_set(v, "vid"; src=outside_mp4)
  @test_throws ErrorException t_set(v, "vid"; src="escape_file.mp4")

  # Write paths: export_video! strictly inside base_dir; render_frame inside base_dir or tempdir()
  @test_throws ErrorException t_export(v, outside_out_rel; preset="srt")
  @test_throws ErrorException t_export(v, joinpath(outside_dir, "pwned.srt"); preset="srt")
  @test_throws ErrorException t_export(v, joinpath("escape_dir", "pwned.srt"); preset="srt")
  @test_throws ErrorException t_render(v, 0.2; out=outside_non_tmp)

  # 11. Readonly guard rejects edits/exports and confines render_frame to tempdir()
  v.readonly = true
  @test_throws ErrorException t_add(v; kind=:text, text="blocked")
  @test_throws ErrorException t_add(v; kind=:video, src="sample.mp4")
  @test_throws ErrorException t_delete(v, "title")
  @test_throws ErrorException t_save(v)
  @test_throws ErrorException t_export(v, srt_out; preset="srt")
  @test_throws ErrorException t_render(v, 0.2; out=joinpath(agent_dir, "blocked_ro.png"))
  ro_default_png = t_render(v, 0.2)
  @test isfile(ro_default_png) && !startswith(realpath(ro_default_png), realpath(agent_dir))
  @test startswith(realpath(ro_default_png), realpath(tempdir()))
  ro_tmp_out = joinpath(mktempdir(), "allowed_ro.png")
  @test isfile(t_render(v, 0.2; out=ro_tmp_out))
  v.readonly = false

  # 12. Real sandboxed Agent REPL execution (offer! + Guard + delete! without extending Base)
  r = K.Repls.Repl("TestAgent", agent_dir; shown=() -> v, ask=(action, code) -> false)
  said_tl, fail_tl = K.Repls.run_code(r, "length(timeline(shown)[\"clips\"])")
  @test !fail_tl && parse(Int, strip(said_tl)) == length(v.doc.cut.clips)
  said_add, fail_add = K.Repls.run_code(r, "add_clip!(shown; kind=\"text\", id=\"repl_note\", text=\"Hi\", dur=1.0)[\"id\"]")
  @test !fail_add && strip(said_add) == "repl_note"
  said_del, fail_del = K.Repls.run_code(r, "delete!(shown, \"repl_note\")")
  @test !fail_del && strip(said_del) == "1"
  said_undo, fail_undo = K.Repls.run_code(r, "undo!(shown)")
  @test !fail_undo && strip(said_undo) == "true"
  # Direct mutation of live VideoView is blocked by the Guard sandbox
  said_bad, fail_bad = K.Repls.run_code(r, "shown.readonly = true")
  @test fail_bad && !v.readonly
  @test !(Base in r.context.also)
  K.Repls.close!(r)

  K.close_videos!(e)
  @test isempty(K.videos(e))
end

@testset "Embedding a VideoDirectory in a Markdown view block" begin
  doc_md = joinpath(root, "embed_test.md")
  write(doc_md, """
  # Embedded video project

  ```view
  edit_video
  aspect: 16:9
  ```

  ```view
  plain_video
  ```
  """)

  K.open!(e, doc_md)
  frames(4)
  K.run_folder_pages!()
  frames(4)

  vb_video = e.nodes[(:block, K.VIEW_BLOCK, doc_md, 1)]
  @test vb_video.target == edit_dir
  @test vb_video.crumb !== nothing
  @test vb_video.crumb.viewer isa Videos.VideoView
  @test vb_video.crumb.viewer.readonly == true
  @test vb_video.crumb.viewer.path == joinpath(edit_dir, "project.cut")
  # Clicking the fill-window action zooms the embedded VideoView and restores cleanly on zoom_out!
  fills = K.view_fills(vb_video, e)
  @test fills !== nothing && fills[1] == :node && fills[2] === vb_video.crumb.viewer
  K.zoom_in!(e, fills)
  frames(2)
  @test vb_video.crumb.viewer.fill == true
  K.zoom_out!(K.zoom_view(e))
  frames(2)
  @test vb_video.crumb.viewer.fill == false

  # A plain folder with project.cut and NO .ladder still renders as a folder listing (no auto-detection)
  vb_plain = e.nodes[(:block, K.VIEW_BLOCK, doc_md, 2)]
  @test vb_plain.target == plain_dir
  @test vb_plain.crumb === nothing || !(vb_plain.crumb.viewer isa Videos.VideoView)

  K.hush!(vb_video.crumb)
end

close(w)
