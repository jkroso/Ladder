# Tests of what differs on Windows and on Linux: the keys and the parts of a Mac
# that Ladder's own pages name, and what the system keeps with a file. On a Mac
# they test that nothing changes there. Run them with
# `julia -O0 --project=. test/pages_off_mac_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../look" page_words key_tip
@use "../folders/macfile" => MacFiles
@use "../files/whole_file" write_whole
@use "../files/pictures" => Pictures
@use "../pdf/bridge" => Bridge
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress onkey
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

@testset "what the pages say of the parts of a Mac" begin
  for (page, gone) in ("settings/settings.md" => ("the Mac's dictionary", "Mac default", "~/Library/Sounds", "System Settings, click Notifications"),
                       "settings/terminal.md" => ("Sound settings of your Mac",), "welcome.md" => ("the Mac's dictionary", "your Keychain", "the Keychain", "brew install", "opens the Maps app"))
    text = read(joinpath(@__DIR__, "..", "pages", page), String)
    @test all(words -> occursin(words, text), gone)
    @test Sys.isapple() ? page_words(text) == text : !any(words -> occursin(words, page_words(text)), gone)
  end
end

@testset "a PDF has Ladder's own page for it, not a button that opens it elsewhere" begin
  path = joinpath(dir, "a.pdf")
  write(path, "%PDF-1.4 not a real one")
  e = K.build_editor(path)
  w = Window(e, size=(900px, 700px))
  frame(w); frame(w)
  v = get(e.nodes, (:fileview, path), nothing)
  @test v === nothing || v.button === nothing || nameof(typeof(v.button)) != :OpenButton
end

@testset "pictures and PDF files of every kind that the system reads show in a page" begin
  icon = read(joinpath(@__DIR__, "..", "app", "icon.png"))
  # A picture from the web often has no ending on its name
  write(joinpath(dir, "6d4b"), icon)
  # An icon of a website: a header, a line for its one picture, and that picture as a PNG
  write(joinpath(dir, "favicon.ico"), UInt16[0, 1, 1], UInt8[0, 0, 0, 0], UInt16[1, 32], UInt32[length(icon), 22], icon)
  write(joinpath(dir, "drawing"), """<?xml version="1.0"?>\n<!-- a mark --><svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="red"/></svg>""")
  write(joinpath(dir, "notes"), "Some words, <b>no</b> picture")
  # A TIFF picture of 2 × 1 pixels, red then blue: a list of 9 facts, the sizes of a colour's 3 parts, and the pixels
  fact(tag, kind, n, value) = vcat(reinterpret(UInt8, UInt16[tag, kind]), reinterpret(UInt8, UInt32[n, value]))
  write(joinpath(dir, "scan.tiff"), b"II*\0", UInt32(8), UInt16(9), fact(256, 3, 1, 2), fact(257, 3, 1, 1), fact(258, 3, 3, 122), fact(259, 3, 1, 1),
        fact(262, 3, 1, 2), fact(273, 4, 1, 128), fact(277, 3, 1, 3), fact(278, 3, 1, 1), fact(279, 4, 1, 6), UInt32(0), UInt16[8, 8, 8], UInt8[255, 0, 0, 0, 0, 255])
  shape(name) = (key = K.picture_key(joinpath(dir, name)); key === nothing ? nothing : image_aspect(key))
  @test shape("6d4b") == 1 && shape("drawing") == 2 && shape("notes") === nothing
  @test shape("favicon.ico") == 1
  @test shape("scan.tiff") == 2
  # A window on the screen reads them beside the page, in another thread
  e = K.build_editor(joinpath(dir, "marks.md"))
  form = joinpath(dir, "form.pdf")
  Bridge.make_test_form(form)
  finished(ask) = (until = time() + 30; while time() < until; r = ask(); Pictures.pictures_tick!(e); first(r) == :loading || return r; sleep(0.01); end; (:late, ""))
  for name in ("6d4b", "favicon.ico", "scan.tiff")
    how, key = finished(() -> Pictures.picture_async(joinpath(dir, name), side=1500))
    @test how == :ready && has_image(key)
  end
  if Pictures.reads_pdfs()
    how, key = finished(() -> Pictures.pdf_page_async(form, 1, 600))
    @test how == :ready && abs(image_aspect(key) - 612 / 792) < 0.01
  end
  # A picture that's made smaller for the page still says how big it is
  how, key = finished(() -> Pictures.picture_async(joinpath(dir, "6d4b"), side=100))
  @test how == :ready && Pictures.natural(key) == (1024, 1024)
end

Sys.isapple() || @testset "F11 fills the screen with the window" begin
  editor = K.build_editor(joinpath(dir, "marked.md"))
  window = Window(editor, size=(900px, 700px))
  frame(window)
  keys = only(K.keys_now(editor).of[:full_screen])
  @test only(keys).key == Keys.f11 && K.caps(keys) == "F11"
  # A window that isn't on the screen stays as it is. MiniFB's input_test.jl fills a real one.
  onkey(window, KeyPress{Keys.f11}(0, window)); frame(window)
  @test !editor.full_screen && !isopen(window)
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
    write_whole(path, words)
    @test read(path, String) == words && String(MacFiles.extra(path, "software.ladder.test")) == "short"
  end
  @test Sys.isapple() || MacFiles.finder_kind(path) == "MD file"
  @test MacFiles.finder_kind(dir) == "Folder"
end
exit(0)
