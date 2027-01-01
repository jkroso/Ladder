# Tests of what differs on Windows and on Linux: the page of a file that only
# a Mac draws, the keys that Ladder's own pages name, and what the system keeps
# with a file. On a Mac they test
# that nothing changes there. Run them with
# `julia -O0 --project=. test/pages_off_mac_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../look" page_words key_tip
@use "../folders/macfile" => MacFiles
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

@testset "the keys that Ladder's own pages name" begin
  if Sys.isapple()
    @test page_words("Press ⌘E. Hold ⌘, and click. ⌃- goes back.") == "Press ⌘E. Hold ⌘, and click. ⌃- goes back."
  else
    @test page_words("Press ⌘E. Then ⌘⇧P, or ⌘Return.") == "Press Ctrl+E. Then Ctrl+Shift+P, or Ctrl+Enter."
    @test page_words("Hold ⌘, and click. ⌘, opens the settings. Unless you hold ⌘.") == "Hold Ctrl, and click. Ctrl+, opens the settings. Unless you hold Ctrl."
    @test page_words("Press ⌘⇧. as you do, or 10 mm with ⇧.") == "Press Ctrl+Shift+. as you do, or 10 mm with Shift."
    # The keys that go back and forward, and move by words, are the system's own
    @test page_words("⌃- goes back, ⌘⌥→ forward, ⌥← by a word") == "Alt+← goes back, Alt+→ forward, Ctrl+← by a word"
    @test key_tip("Copy ⌘C") == "Copy Ctrl+C"
  end
end

@testset "a PDF and a video" begin
  for name in ("a.pdf", "b.mp4", "c.mp3")
    path = joinpath(dir, name)
    write(path, "%PDF-1.4 not a real one")
    e = K.build_editor(path)
    w = Window(e, size=(900px, 700px))
    frame(w); frame(w)
    v = get(e.nodes, (:fileview, path), nothing)
    if Sys.isapple()
      @test v === nothing || v.button === nothing || nameof(typeof(v.button)) != :OpenButton
    else
      @test nameof(typeof(v.button)) == :OpenButton && v.button.path == path
    end
  end
end

@testset "what the system keeps with a file, beside what's in it" begin
  path = joinpath(dir, "marked file.md")
  write(path, "# Words\n")
  was = mtime(path)
  @test MacFiles.extra(path, "software.ladder.test") === nothing
  MacFiles.keep_extra!(path, "software.ladder.test", "https://example.com/a?b=c&d")
  @test String(MacFiles.extra(path, "software.ladder.test")) == "https://example.com/a?b=c&d"
  MacFiles.keep_extra!(path, "software.ladder.test", "short")
  @test String(MacFiles.extra(path, "software.ladder.test")) == "short"
  # The file itself is as it was
  @test read(path, String) == "# Words\n" && abs(mtime(path) - was) < 0.01
  # A page keeps it when Ladder writes the page again, longer and shorter
  for words in ("# Many more words\n", "# W\n")
    K.write_over(path, words)
    @test read(path, String) == words && String(MacFiles.extra(path, "software.ladder.test")) == "short"
  end
  @test Sys.isapple() || MacFiles.finder_kind(path) == "MD file"
  @test MacFiles.finder_kind(dir) == "Folder"
end
exit(0)
