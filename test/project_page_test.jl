# Tests for a project page: a page whose videos and sounds are at web addresses.
# See "video and sound from the web" in media_view.jl. Centient.lad tests the
# button that makes a project page's job in Centient (its test/job_test.jl).
# Run them with
# `julia -O0 --project=. test/project_page_test.jl`. They use no network: `curl` is a
# program of the test's own. They need ffmpeg to make a video and a sound, and
# macOS to play them.

@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive

const dir = mktempdir()

# This `curl` is found before the Mac's own. It copies the file that an address names from the
# folder `web`, and fails as `curl` does if the folder hasn't got it. It waits while the folder
# has a file called hold, and it writes down what it was asked.
const web = mkpath(joinpath(dir, "web"))
const bin = mkpath(joinpath(dir, "bin"))
write(joinpath(bin, "curl"), raw"""
#!/bin/sh
echo "$@" >> "$FAKE_WEB/calls"
while [ -e "$FAKE_WEB/hold" ]; do sleep 0.05; done
while [ $# -gt 1 ]; do
  [ "$1" = "--output" ] && out="$2"
  shift
done
name=$(basename "${1%%\?*}")
[ -f "$FAKE_WEB/$name" ] || exit 22
cp "$FAKE_WEB/$name" "$out"
""")
chmod(joinpath(bin, "curl"), 0o755)
ENV["FAKE_WEB"] = web
ENV["PATH"] = bin * ":" * ENV["PATH"]

@use "../main" => K
K.MEDIA_CACHE[] = joinpath(dir, "cache")

const site = "http://host:9330/walkthrough/projects/3f9c"

@testset "the copy of a video or a sound on the web" begin
  copy = K.media_file("$site/media/walkthrough.mov")
  # It's in the folder of copies, and its name ends as the file's does
  @test dirname(copy) == joinpath(dir, "cache") && endswith(copy, ".mov")
  @test endswith(K.media_file("$site/media/Walk.MOV?key=ab12"), ".mov")
  # Each part of one video has the same copy, whatever follows the ? or the #
  @test K.media_file("$site/media/walkthrough.mov#t=48,112") == copy
  @test K.media_file("$site/media/walkthrough.mov?key=ab12#t=0,20") == copy
  @test K.media_file("$site/media/kitchen.mov") != copy
  @test K.web_media("$site/media/note.m4a?key=ab12") && K.web_media("https://host/walk.mp4#t=1")
  @test !K.web_media("$site/media/kitchen-0135.jpg") && !K.web_media("walk.mov") && !K.web_media("$site/tasks?key=ab12")
  # A file on the Mac, and a picture on the web, are named as they were
  @test K.local_media("$site/media/walkthrough.mov?key=ab12") == copy
  @test K.local_media("walk.mov") == "walk.mov" && K.local_media("$site/media/kitchen-0135.jpg") == "$site/media/kitchen-0135.jpg"
end

if Sys.isapple() && Sys.which("ffmpeg") !== nothing
  run(pipeline(`ffmpeg -loglevel error -y -f lavfi -i testsrc=duration=2:size=90x160:rate=10 -pix_fmt yuv420p $(joinpath(dir, "walk.mov"))`, devnull))
  run(pipeline(`ffmpeg -loglevel error -y -f lavfi -i sine=frequency=440:duration=1 $(joinpath(dir, "note.m4a"))`, devnull))
  # One video and one sound are on the Mac already. The web has another video, and it waits before it sends it.
  mkpath(K.media_dir())
  cp(joinpath(dir, "walk.mov"), K.media_file("$site/media/walkthrough.mov"))
  cp(joinpath(dir, "note.m4a"), K.media_file("$site/media/note-1.m4a"))
  cp(joinpath(dir, "walk.mov"), joinpath(web, "later.mov"))
  touch(joinpath(web, "hold"))

  const page = joinpath(dir, "wattle.md")
  write(page, """
  ---
  property: 12/40 Wattle Street, Dickson ACT 2602
  purpose: Ready for a new tenant
  progress: $site/tasks?key=ab12
  ---

  # 12/40 Wattle Street

  ## Kitchen

  ![Kitchen]($site/media/walkthrough.mov?key=ab12#t=0.5,1.2)

  - [ ] **Plumber.** Stop the kitchen tap from dripping.

  ![A note]($site/media/note-1.m4a?key=ab12)

  ## Bathroom

  ![Bathroom]($site/media/later.mov?key=ab12#t=0,1)

  ![The rest of it]($site/media/later.mov?key=ab12#t=1)

  ![Another note]($site/media/lost.m4a?key=ab12)

  The end.
  """)

  const e = K.build_editor(page)
  const w = Window(e, size=(1000px, 1200px))
  const (; frames, at, press, release, click) = drive(w, moved=0)
  frames()

  "Draw frames until `done()`, as the window would while it waits for something"
  settle(done, most=30) = (t = time(); while !done() && time() - t < most; frames(1); sleep(0.02); end; done())

  "The line of the page that starts with `words`"
  line(words) = findfirst(startswith(words), e.buf.lines)
  "What the line that starts with `words` shows in place of its text, or nothing"
  shown(words) = (i = line(words); it = K.item(e, i); it.first == i && it.content isa K.Live ? it.content.node : nothing)
  "The video player that the line that starts with `words` shows, or nothing"
  player(words) = (node = shown(words); node isa K.Shown && node.value isa K.VideoPlayer ? node.value : nothing)
  "What `curl` was asked for the file `name`, once for each time"
  calls(name) = (file = joinpath(web, "calls"); isfile(file) ? filter(contains(name), readlines(file)) : String[])
  "Wait until `curl` has written down that it was asked for each of `names`. It does that a moment after Ladder starts it."
  started(names...) = timedwait(() -> all(name -> !isempty(calls(name)), names), 10) == :ok

  @testset "a video and a sound whose copies are on the Mac show their players" begin
    kitchen = player("![Kitchen]")
    @test kitchen !== nothing && kitchen.path == K.media_file("$site/media/walkthrough.mov")
    @test (kitchen.from, kitchen.to) == (0.5, 1.2)
    note = shown("![A note]")
    @test note isa K.SoundLine && note.path == K.media_file("$site/media/note-1.m4a")
    # What's said in the sound goes under the line that names it. This transcription has finished, so no program runs.
    @test K.sound_line(e, note.path) == line("![A note]")
    K.transcriptions[note.path] = K.Transcription(note.path, nothing, "", "", 1.0, false, "Stop the tap.", "")
    frames()
    @test note.path in K.transcribed && e.buf.lines[line("![A note]") + 2] == "Stop the tap."
    # Ladder asked for the two files that it lacks, and for neither of the two that it has
    @test started("later.mov", "lost.m4a")
    @test isempty(calls("walkthrough.mov")) && isempty(calls("note-1.m4a"))
  end

  @testset "a line whose file is on its way says so" begin
    first, rest, lost = shown("![Bathroom]"), shown("![The rest of it]"), shown("![Another note]")
    @test first isa K.MediaNote && first.words == "Downloading the video…" && !first.failed
    @test rest isa K.MediaNote && rest.words == "Downloading the video…"
    @test lost isa K.MediaNote && lost.words == "Downloading the sound…"
    # The two parts of the video share one download. It asks for the address with its ? and without its #.
    @test length(calls("later.mov")) == 1
    @test endswith(only(calls("later.mov")), "--continue-at - --output $(K.media_file("$site/media/later.mov")).part -- $site/media/later.mov?key=ab12")
    # What `curl` has got so far isn't played
    write(K.media_file("$site/media/later.mov") * ".part", "half")
    frames()
    @test shown("![Bathroom]") isa K.MediaNote
  end

  @testset "the players show once the file is there, and a file that can't be got is tried again" begin
    rm(joinpath(web, "hold"))
    @test settle(() -> player("![Bathroom]") !== nothing && shown("![Another note]").failed)
    first, rest = player("![Bathroom]"), player("![The rest of it]")
    @test first.path == rest.path == K.media_file("$site/media/later.mov")
    @test read(first.path) == read(joinpath(dir, "walk.mov")) && !isfile(first.path * ".part")
    @test (first.from, first.to) == (0.0, 1.0) && (rest.from, rest.to) == (1.0, Inf)
    @test shown("![Another note]").words == "Ladder couldn't get the sound. It tries again in a minute."
    # The web has the sound now. Ladder asks for it again when a minute has gone, and not before.
    cp(joinpath(dir, "note.m4a"), joinpath(web, "lost.m4a"))
    frames()
    @test shown("![Another note]") isa K.MediaNote && length(calls("lost.m4a")) == 1
    K.downloads[K.media_file("$site/media/lost.m4a")] -= K.RETRY
    @test settle(() -> shown("![Another note]") isa K.SoundLine)
    @test length(calls("lost.m4a")) == 2 && length(calls("later.mov")) == 1
  end
end
