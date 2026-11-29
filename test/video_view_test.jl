# Tests for Ladder's video editor integration: `VideoDirectory` (`.ladder` + `OWN_KINDS`,
# no auto-detection), `CutFile` (`.cut`), editing/undo/save/unsaved hooks, `⌘E` text
# round-trip, `agent_shown`, `new_video!`, and clean shutdown.
# Run with:
# `julia -O0 --project=. test/video_view_test.jl`

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "./drive" drive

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
  @test K.level(e) == 4

  v = e.nodes[(:video, edit_proj)]
  @test v isa Videos.VideoView
  @test w.focus === v
  @test K.agent_shown(e) === v

  # Verify no name collision between cut_part (video editor) and video_part (standalone video files)
  @test K.cut_part !== K.video_part

  # Verify Videos.pause!(v) pauses both clock and pool players, and ⌘E calls pause!
  dummy_cp = Videos.Playback.ClipPlayer(
    edit_proj, true, C_NULL, C_NULL, C_NULL, 0, Ptr{Videos.Skia.sk_image_t}(C_NULL),
    NaN, 0.0, time(), true, NaN, 1.0, 0, 0
  )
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
  @test K.level(e) == 3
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

  # Step down to :hex (level 2) and :bits (level 1), then back to :file (level 4)
  K.level!(e, 2)
  frames(2)
  @test e.buf.view == :hex && K.level(e) == 2 && K.readonly(e.buf)
  K.level!(e, 1)
  frames(2)
  @test e.buf.view == :bits && K.level(e) == 1 && K.readonly(e.buf)

  # Press ⌘E from :bits returns to :file (level 4) and reloads VideoView with fps == 60.0
  key(Keys.e, Keys.cmd)
  frames(3)
  @test e.buf.view == :file
  @test K.level(e) == 4
  @test w.focus === v
  @test v.doc.cut.fps == 60.0
  @test K.agent_shown(e) === v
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

close(w)
