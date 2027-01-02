# Tests for a file's bytes: the colours of the lines, the characters at the
# right, the marks of the mouse and of the selection, changing a byte, the bytes
# that changed since the last commit, and the strip at the right. See
# files/bytes_look.jl and files/bytes_view.jl. Run them with
# `julia -O0 --project=. test/bytes_view_test.jl`. They write files into a
# temporary folder, which is a git repository, and click in a window that isn't
# on the screen. Set `LADDER_SHOTS` to a folder, and they save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle

const dir = mktempdir()
file(name, text) = (path = joinpath(dir, name); write(path, text); path)
git(args...) = run(pipeline(Cmd(`git -c user.name=Sam -c user.email=sam@example.com $(collect(args))`, dir=dir), stdout=devnull, stderr=devnull))

# 16 bytes to a line: "# Caf" is 5 bytes, é is 2, so é is bytes 6 and 7. The − of line 3 takes 3 bytes.
const page = file("notes.md", "# Café\n\nIt was −5 °C, and **cold**.\n\n- one\n- two\n")
const blob = joinpath(dir, "blob.bin")
write(blob, UInt8[0x00, 0x01, 0x41, 0xff, 0xfe, 0x00, 0x7f, 0x20])
git("init"); git("add", "."); git("commit", "-m", "First")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 800px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w, pressed=1)
frames()

"The colour of a line's run of text as one of the theme's"
theme_colour(c) = convert(typeof(K.colours.ink), c)
"The runs of line `i` as the page draws them: the text and the colour of each"
runs(i) = [(s.text, theme_colour(s.face.color)) for s in K.in_colour(e, K.item(e, i), K.item(e, i).content).lines[1].segs]
"The middle of column `col` of line `i` in the window"
cell(i, col) = begin
  it = K.item(e, i)
  wide = K.byte_pitch(it.content)
  (K.num(e.origin[1] + wide * (col + 0.5)), K.num(e.origin[2] + it.top + it.tall / 2))
end
bytes() = K.byte_facts(e).data

@testset "each byte has the colour of its kind, and a character of several bytes shows once" begin
  K.level!(e, 1); frames()
  b = e.buf
  @test b.view == :hex && startswith(b.lines[1], "23 20 43 61 66 c3 a9 0a  0a 49 74 20 77 61 73 20")
  facts = K.byte_facts(e)
  @test facts.data == read(page)
  @test facts.kinds[1] == K.ByteKind.mark && facts.kinds[2] == K.ByteKind.space && facts.kinds[3] == K.ByteKind.letter
  @test facts.kinds[6] == facts.kinds[7] == K.ByteKind.wide && facts.kinds[8] == K.ByteKind.ending
  @test K.char_bytes(facts, 7) == (6, 7) && K.char_bytes(facts, 3) == (3, 3)
  # The − starts at byte 17, the first byte of line 2, and has 3 bytes
  @test K.char_bytes(facts, 18) == (17, 19)
  rs = runs(1)
  # A line starts with its first byte: it has no column for its place in the file
  @test rs[1] == ("23 ", K.colours.call)
  @test ("23 ", K.colours.call) in rs && ("43 61 66 ", K.colours.ink) in rs && ("c3 a9 ", K.colours.string) in rs
  @test any(r -> startswith(r[1], "0a") && r[2] == K.colours.keyword, rs)
  # At the right, é shows once, in a cell as wide as its two bytes
  line = K.in_colour(e, K.item(e, 1), K.item(e, 1).content).lines[1]
  seg = only(filter(s -> s.text == "é", line.segs))
  @test seg.col == K.HEX_CHARS + 5 && seg.n == 2 && seg.w ≈ 2K.byte_pitch(K.item(e, 1).content)
  # Every run is where its columns are, so the line is as wide as its characters are many
  @test all(s -> s.x ≈ K.byte_pitch(K.item(e, 1).content) * s.col, line.segs)
  @test sum(s -> s.n, line.segs) == length(b.lines[1])
  # A heading's words have the colour that they have where the file shows as its text
  @test !isempty(facts.tones)
  shot("bytes-hex.png")
end

@testset "the mouse on a byte marks its character, and a click puts the page's mark there" begin
  b = e.buf
  at(cell(1, K.byte_col(:hex, 5)))   # the first digit of c3
  s = K.state_of(e, K.BytesState)
  @test s.hover == 6
  at(cell(1, K.HEX_CHARS + 2)); frames()   # the C at the right
  @test s.hover == 3
  shot("bytes-hover.png")
  at((500, 700)); frames()
  @test s.hover == 0
  # A click on the second digit of 43
  click(cell(1, K.byte_col(:hex, 2) + 1))
  @test b.caret == b.anchor == (1, K.byte_col(:hex, 2) + 1) && K.caret_cell(b) == (3, :digits, 1)
  @test occursin("Byte 3 of $(filesize(page))", b.about) && occursin("43 is 67", b.about)
  shot("bytes-mark.png")
end

@testset "a digit that's typed changes the byte, ⌘Z takes it back and ⌘S writes it" begin
  b = e.buf
  typed("4")   # 43 becomes 44, a D
  @test startswith(b.lines[1], "23 20 44 61") && endswith(b.lines[1], "# Daf....It was ") && K.dirty(b)
  @test K.caret_cell(b) == (4, :digits, 0) && bytes()[3] == 0x44
  # A letter that's no digit changes nothing there
  typed("z")
  @test bytes()[4] == 0x61 && K.caret_cell(b) == (4, :digits, 0)
  key(Keys.right); key(Keys.down)
  @test K.caret_cell(b) == (20, :digits, 1)
  key(Keys.left); key(Keys.up)
  @test K.caret_cell(b) == (4, :digits, 0)
  key(Keys.z, Keys.cmd)
  @test bytes()[3] == 0x43 && read(page)[3] == 0x43
  key(Keys.z, Keys.cmd, Keys.shft)
  @test bytes()[3] == 0x44 && K.dirty(b)
  key(Keys.s, Keys.cmd)
  @test !K.dirty(b) && read(page, String) == "# Dafé\n\nIt was −5 °C, and **cold**.\n\n- one\n- two\n"
  # At the right, a character goes in place of the byte
  click(cell(1, K.HEX_CHARS + 2))
  @test K.caret_cell(b) == (3, :chars, 0)
  typed("C")
  @test bytes()[3] == 0x43 && K.caret_cell(b) == (4, :chars, 0) && startswith(b.lines[1], "23 20 43 61")
  # A step up to the text writes the change first, and the text has it
  K.level!(e, 2); frames()
  @test b.view == :text && b.lines[1] == "# Café" && read(page, String)[1:5] == "# Caf"
  # A bit is changed the same way, where the file shows as its bits: 01000011 becomes 01000010, a B
  K.way!(e, 1, 2); frames()
  click(cell(1, K.byte_col(:bits, 2) + 7))
  @test b.view == :bits && K.caret_cell(b) == (3, :digits, 7)
  typed("0")
  @test bytes()[3] == 0x42 && K.caret_cell(b) == (4, :digits, 0)
  shot("bytes-bits.png")
  key(Keys.z, Keys.cmd)
  @test bytes()[3] == 0x43 && !K.dirty(b)
  K.way!(e, 1, 1); frames()
end

@testset "bytes that are selected as digits are marked as characters too" begin
  b = e.buf
  b.anchor, b.caret = (1, K.byte_col(:hex, 2)), (1, K.byte_col(:hex, 4) + 2)
  frames()
  @test K.picked_bytes(b) == (3, 5)
  @test occursin("3 bytes from 3", b.about) && occursin("low byte first", b.about)
  # 43 61 66 as a whole number, from each end
  @test occursin("6,709,571 low byte first", b.about) && occursin("4,415,846 high byte first", b.about)
  shot("bytes-selected.png")
  b.anchor, b.caret = (1, K.HEX_CHARS + 2), (2, K.HEX_CHARS + 3)
  frames()
  # The selection takes in the digits of the line that it ends in, as it's a selection of text
  @test K.picked_bytes(b) == (3, 32)
  # With the caret between the two sides, on no byte, the top bar says nothing
  b.anchor = b.caret = (1, K.HEX_CHARS - 1)
  frames()
  @test K.caret_cell(b) === nothing && b.about == ""
end

@testset "the bytes of a line that changed since the last commit are found while the diff button shows changes" begin
  b = e.buf
  facts = K.byte_facts(e)
  @test isempty(K.changed_bytes!(e, facts))
  # Line 5 of the text, "- one", becomes "- ONE"
  text = read(page, String)
  write(page, replace(text, "- one" => "- ONE"))
  frames(3)
  K.toggle_diff!(e)
  for _ in 1:200
    frames()
    isempty(K.changed_bytes!(e, K.byte_facts(e))) || break
    sleep(0.02)
  end
  from = findfirst("- ONE", read(page, String))
  @test K.changed_bytes!(e, K.byte_facts(e)) == [first(from):last(from)+1]   # the line and its line break
  shot("bytes-changed.png")
  K.toggle_diff!(e); frames()
  @test isempty(K.changed_bytes!(e, K.byte_facts(e)))
end

@testset "the strip at the right shows all the bytes, and a click on it goes to that part of the file" begin
  long = file("long.txt", join(("Line " * lpad(k, 4, '0') for k in 1:3000), "\n") * "\n")
  K.open!(e, long); frames(3)
  K.level!(e, 1); frames(3)
  b = e.buf
  @test b.view == :hex && K.byte_map_shows(e)
  m = e.nodes[:byte_map]
  @test e.scroll.scrollbar == ScrollbarMode.never
  @test m.box[3] ≈ 64 && m.rows == cld(filesize(long), m.per) && m.per in (16, 32, 64, 128)
  @test K.shown_bytes(e)[1] == 1
  shot("bytes-strip.png")
  # The mouse on the strip shows what its colours mean, and which byte the mouse is on
  said(x, out=String[]) = begin
    has(f) = f in fieldnames(typeof(x))
    has(:content) && (v = getfield(x, :content); v isa AbstractString ? push!(out, v) : v === nothing || said(v, out))
    kid = has(:firstchild) ? getfield(x, :firstchild) : nothing
    while kid !== nothing
      said(kid, out)
      kid = getfield(kid, :nextsibling)
    end
    out
  end
  @test m.box[4] ≈ m.rows   # each dot is 1px
  at((m.box[1] + 1, m.box[2] + 1))
  words = said(only(p for p in popups(w) if p.key == :tooltip).content)
  @test words[1] == "Each dot is one byte of the file." && "Letters" in words && "Digits" in words && "Ends of lines" in words
  @test !("Bytes of 0" in words) && !any(startswith("Lines that changed"), words) && last(words) == "The mouse is on byte $(m.per + 2). Click to go there."   # the dot 1px in and 1px down from the strip's corner
  @test K.map_byte(m, (m.box[1] + m.box[3] - 1, m.box[2] + m.box[4] - 1), filesize(long)) > filesize(long) - m.per
  # A click half way down the picture shows the middle of the file
  click((m.box[1] + 20, m.box[2] + m.box[4] / 2))
  lo, hi = K.shown_bytes(e)
  @test lo < filesize(long) / 2 < hi
  # A drag goes on from there
  press((m.box[1] + 20, m.box[2] + m.box[4] / 2)); at((m.box[1] + 20, m.box[2] + m.box[4] - 1)); release()
  @test K.shown_bytes(e)[2] >= filesize(long) - 16
  shot("bytes-strip-end.png")
  # A page of text has no strip
  K.level!(e, 2); frames()
  @test !K.byte_map_shows(e) && e.scroll.scrollbar == ScrollbarMode.hover
end

@testset "a file that isn't text has the colours of its bytes at the right too, and ⌘S writes only the byte that changed" begin
  K.open!(e, blob); frames(3)
  b = e.buf
  b.view == :hex || (K.hex!(e); frames())
  @test b.view == :hex && startswith(b.lines[1], "00 01 41 ff fe 00 7f 20")
  facts = K.byte_facts(e)
  @test isempty(facts.tones)
  @test facts.kinds == [K.ByteKind.null, K.ByteKind.control, K.ByteKind.letter, K.ByteKind.high, K.ByteKind.high, K.ByteKind.null, K.ByteKind.control, K.ByteKind.space]
  shot("bytes-binary.png")
  click(cell(1, K.byte_col(:hex, 3)))
  typed("0f")
  @test bytes()[4] == 0x0f && K.caret_cell(b) == (5, :digits, 0)
  key(Keys.s, Keys.cmd)
  @test read(blob) == UInt8[0x00, 0x01, 0x41, 0x0f, 0xfe, 0x00, 0x7f, 0x20]
end

@testset "a file that the Mac marks as read-only keeps its bytes, and only its top bar has the lock" begin
  # Each file has a window of its own, since a window keeps its lock once it has shown one
  shown(path) = begin
    e2 = K.build_editor(path)
    d = drive(Window(e2, size=(1000px, 800px)), pressed=1)
    d.frames(3)
    K.level!(e2, 1); d.frames(3)
    e2, d
  end
  free, _ = shown(file("free.txt", "abc\n"))
  @test free.buf.view == :hex && K.byte_edits(free.buf) && !haskey(free.nodes, :read_only)
  fixed = file("fixed.txt", "abc\n")
  chmod(fixed, 0o444)
  locked, d = shown(fixed)
  b = locked.buf
  @test b.view == :hex && !K.byte_edits(b) && haskey(locked.nodes, :read_only)
  it = K.item(locked, 1)
  wide = K.byte_pitch(it.content)
  d.click((K.num(locked.origin[1] + wide * (K.byte_col(:hex, 0) + 0.5)), K.num(locked.origin[2] + it.top + it.tall / 2)))
  @test K.caret_cell(b) == (1, :digits, 0)
  d.typed("7")
  @test K.byte_facts(locked).data == UInt8[0x61, 0x62, 0x63, 0x0a] && !K.dirty(b)
  chmod(fixed, 0o644)
end

@testset "the characters of a long file get their colours over the frames that follow" begin
  long = file("long.md", join(("## Heading $k\n\nSome **words** of $k.\n" for k in 1:6_000), "\n"))   # no two lines are the same, so a fast computer needs several frames too
  K.open!(e, long); frames(3)
  K.level!(e, 1); frames()
  facts = K.byte_facts(e)
  @test !K.all_toned(facts) && facts.done > 0 && facts.tones[1] == :call
  for _ in 1:2000
    K.all_toned(facts) && break
    frames(1)
  end
  @test K.all_toned(facts) && K.byte_facts(e) === facts
  @test facts.tones[facts.lines[findlast(startswith("## "), facts.text)]] == :call   # the last heading that the page shows
end

rm(dir, recursive=true, force=true)
