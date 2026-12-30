# Tests for C++ code as the page draws it: in a sketch for an Arduino, in a
# block of a long page, and in a diff. After an edit, the lines whose colours
# changed are drawn again, also above the edit. See code/tree.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/cpp_page_test.jl`. They draw windows
# that aren't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# pictures there.

@use Test: @test, @testset
@use Random: MersenneTwister
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl" => UI
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const SKETCH = raw"""
#include <Servo.h>
#define BOARD 4  // the board

/* What a
   relay does */
enum class Mode : uint8_t { OFF, Slow = 1 };

void setup() {
  Serial.begin(115200);
  pinMode(LED_BUILTIN, OUTPUT);
}

void loop() {
  if (digitalRead(4) == HIGH) return;
  Mode next = Mode::Slow;
}"""

const file = joinpath(dir, "blink.ino")
write(file, SKETCH)
const e = K.build_editor(file)
e.right = false
const w = Window(e, size=(900px, 600px))
const (; frames, shot) = drive(w, latest=true)
frames()

"A colour of the theme, as the parts of a line have it"
colour(kind) = getfield(K.colours, kind)
"The parts of line `i` as the page of `e` draws it, each with its colour"
drawn(e, i) = (it = K.item(e, i); [s.text => convert(typeof(K.colours.ink), s.face.color) for vl in K.in_colour(e, it, it.content).lines for s in vl.segs if !all(isspace, s.text)])
"The colours of the characters of line `i`, which don't depend on how the line was cut into parts"
dots(e, i) = (it = K.item(e, i); it.content isa K.Flow || return nothing; [(c, p.second) for p in drawn(e, i) for c in p.first if !isspace(c)])
has(e, i, words, kind) = any(p -> occursin(words, p.first) && p.second == colour(kind), drawn(e, i))
"True when each line of `e` reads as it does in a buffer that has just opened with the same text"
as_new(e, path) = K.string_opens(e.buf) == K.string_opens(K.Buffer(path=path, view=e.buf.view, lines=copy(e.buf.lines)))

@testset "a sketch has the colours of its parts" begin
  b = e.buf
  @test has(e, 1, "<Servo.h>", :string) && has(e, 2, "BOARD", :number) && has(e, 2, "// the board", :comment)
  @test has(e, 5, "relay does */", :comment) && has(e, 6, "Mode", :type)
  @test has(e, 8, "setup", :call) && has(e, 9, "Serial", :type) && has(e, 9, "begin", :call) && has(e, 10, "OUTPUT", :number)
  @test has(e, 14, "if", :keyword) && has(e, 14, "digitalRead", :call)
  shot("sketch")
end

@testset "an edit changes the colours of the lines below it and above it" begin
  b = e.buf
  # The comment no longer opens, so its words are code
  K.edit!(b, (4, 0), (4, 2), "", typing=true)
  frames()
  @test !has(e, 5, "relay", :comment) && as_new(e, file)
  K.undo!(b); frames()
  @test has(e, 5, "relay does */", :comment)
  # With /* at the top, the end of the comment below closes it
  K.edit!(b, (1, 0), (1, 0), "/*", typing=true)
  frames()
  @test all(i -> all(p -> p.second == colour(:comment), drawn(e, i)), (1, 2, 4, 5)) && has(e, 6, "Mode", :type)
  K.undo!(b); frames()
  @test has(e, 2, "BOARD", :number)
  # A */ at the end closes a comment that was open far above it
  K.edit!(b, (7, 0), (7, 0), "/* off", typing=true)
  frames()
  @test has(e, 9, "begin", :call)   # it isn't closed yet, so the code is still code
  K.edit!(b, (length(b.lines), 1), (length(b.lines), 1), "*/", typing=true)
  frames()
  @test all(i -> all(p -> p.second == colour(:comment), drawn(e, i)), 8:length(b.lines)) && as_new(e, file)
  K.undo!(b); K.undo!(b); frames()
  @test has(e, 8, "setup", :call) && b.lines == split(SKETCH, '\n')
end

@testset "the window draws a line again when an edit on another line changed its colours" begin
  notes = joinpath(dir, "notes.md")
  write(notes, "# Notes\n\n```cpp\n/* a\nint b = 1;\nint c = 2;\n```\n\nWords.\n")
  for (path, i, j) in ((file, 4, 5), (notes, 4, 6))
    e = K.build_editor(path)
    w = Window(e, size=(900px, 600px))
    (; frames) = drive(w, latest=true)
    w.focus = e
    frames()
    b = e.buf
    text = e.nodes[:document]
    key() = UI.paint_key(text, rect(text))
    dirty(change) = begin
      b.caret = b.anchor = (j, length(b.lines[j]))
      K.touch!(e); sleep(K.GLIDE_TIME + 0.02); frames()
      was = key()
      change((j, length(b.lines[j])))
      frames(); sleep(K.GLIDE_TIME + 0.02); frames()
      UI.paint_dirty(text, rect(text), was, key())
    end
    if path == notes
      # The end of the comment makes comments of the lines above. Then all of the page is drawn again.
      @test dirty(p -> K.edit!(b, p, p, " */", typing=true)) === nothing && has(e, 5, "int b", :comment)
    end
    # A letter that changes no other line's colours only draws the caret's line again
    parts = dirty(p -> K.edit!(b, p, p, " ", typing=true))
    @test parts isa Vector && 0 < length(parts) < 5
  end
end

@testset "a bracket finds its pair past brackets in comments and strings" begin
  b = e.buf
  K.edit!(b, (9, 0), (9, length(b.lines[9])), "  Serial.println(\"} )\"); /* }", typing=false)
  K.edit!(b, (10, 0), (10, 0), "  } */", typing=false)
  b.caret = b.anchor = (8, length(b.lines[8]))
  K.touch!(e); frames()
  pair = K.bracket_pair(b)
  @test pair !== nothing && issetequal(pair, ((8, 13), (11, 0)))
  K.undo!(b); K.undo!(b); frames()
end

# A page with so many lines that its layout is kept in pieces
const long = joinpath(dir, "long.md")
const words = join(["Line $i of the page.\n" for i in 1:150], "\n")
const code = join(["int read$i(int pin) { return analogRead(pin) * $i; }" for i in 1:200], "\n")
write(long, "# Notes\n\n$words\n\n```cpp\n/* first */\n$code\n```\n\n$words\n\n```js\nconst a = 1\n```\n\nThe end.\n")

@testset "a block of a long page is drawn as in a page that has just opened" begin
  e = K.build_editor(long)
  e.right = false
  w = Window(e, size=(900px, 600px))
  (; frames) = drive(w, latest=true)
  frames()
  b = e.buf
  first_line, last_line = findfirst(==("/* first */"), b.lines), findfirst(startswith("int read200"), b.lines)
  middle = (first_line + last_line) ÷ 2
  "True when each line of the block has the colours that a new page gives it"
  same() = begin
    path = joinpath(dir, "copy.md")
    write(path, join(b.lines, '\n'))
    f = K.build_editor(path)
    f.right = false
    drive(Window(f, size=(900px, 600px)), latest=true).frames()
    f.buf.lines == b.lines || return false
    s, t = findfirst(==("```cpp"), b.lines), findlast(==("```"), b.lines)
    all(i -> dots(e, i) == dots(f, i), s+1:t-1)
  end
  caret!(p) = (b.caret = b.anchor = p; K.touch!(e))
  @test has(e, first_line + 1, "read1", :call) && same()
  # A comment that opens at the top of the block and one that closes at its end change the lines between them
  K.edit!(b, (first_line, 0), (first_line, 11), "/* first", typing=true); frames()
  @test has(e, middle, "return", :keyword)
  K.edit!(b, (last_line, 0), (last_line, 0), "*/ ", typing=true); frames()
  @test all(i -> all(p -> p.second == colour(:comment), drawn(e, i)), first_line:last_line-1) && same()
  K.undo!(b); frames()
  @test has(e, middle, "return", :keyword) && same()
  K.undo!(b); frames()
  @test same()
  rng = MersenneTwister(5)
  bits = ["/* ", " */", "\"", "(", "}", "#if 0", "x", "\nint a;\n", "R\"(", ")\"", "#define A "]
  for step in 1:12
    n = length(b.lines)
    for _ in 1:2
      i = rand(rng, first_line:last_line)
      c = rand(rng, 0:length(b.lines[i]))
      K.edit!(b, (i, c), (i, c), rand(rng, bits), typing=true)
      caret!((rand(rng, Bool) ? i : 3, 0))
      frames()
    end
    @test same()
    step % 4 == 0 && (while K.undo!(b) !== nothing && b.lines[first_line] != "/* first */"; end; frames())
  end
end

@testset "a long block that isn't closed yet, at the end of a page" begin
  # The page keeps its pieces that an edit didn't change. Here each second line is empty, so a piece can start with a
  # line that looks the same in a comment and out of it, above lines that don't.
  for shift in 0:1
    path = joinpath(dir, "open$shift.md")
    code = join(["int read$i(int pin) { return $i; }\n" for i in 1:200], "\n")
    write(path, "# Notes\n\n" * "\n"^shift * "$words\n\n```cpp\nint first;\n$code\n/* last */\nint z;")
    e = K.build_editor(path)
    e.right = false
    (; frames) = drive(Window(e, size=(900px, 600px)), latest=true)
    frames(4)   # the first few lay the page out bit by bit
    b = e.buf
    i = findfirst(==("int first;"), b.lines)
    b.caret = b.anchor = (i, 0)
    K.touch!(e); frames(4)
    @test K.page_cache(e, b).chunk_layout isa K.PageLayout
    code_lines = [j for j in i+1:length(b.lines)-2 if !isempty(b.lines[j])]
    @test all(j -> has(e, j, "return", :keyword), code_lines)
    K.edit!(b, (i, 0), (i, 0), "/* ", typing=true); frames(1)   # the first frame after the edit is right already
    @test all(j -> only(drawn(e, j)).second == colour(:comment), code_lines)
    K.undo!(b); frames(1)
    @test all(j -> has(e, j, "return", :keyword), code_lines)
  end
end

@testset "random edits give a buffer the looks of a new one" begin
  rng = MersenneTwister(7)
  pool = ["```cpp", "```", "````", "```ino", "```js", "/* a", "b */", "int a = 1;", "#define A 2", "void f() {", "}", "", "words", "    x", "\"", "\"\"\"", "R\"(", ")\";"]
  # A file of text can be changed when it's there
  write(joinpath(dir, "test.ino"), "int a;\n")
  for (path, view) in ((joinpath(dir, "test.md"), :markdown), (joinpath(dir, "test.ino"), :text), (joinpath(dir, "test.h"), :code))
    b = K.Buffer(path=path, view=view, lines=rand(rng, pool, 40))
    @test !K.readonly(b)
    for step in 1:400
      for _ in 1:rand(rng, 1:3)
        i = rand(rng, eachindex(b.lines))
        j = min(i + rand(rng, 0:2), length(b.lines))
        K.edit!(b, (i, 0), (j, length(b.lines[j])), join(rand(rng, pool, rand(rng, 1:3)), "\n"))
        rand(rng, Bool) && K.string_opens(b)
      end
      before = K.string_opens(b)
      @test before == K.string_opens(K.Buffer(path=path, view=view, lines=copy(b.lines)))
      @test K.string_opens(b) === before
    end
  end
end

@testset "an edit that changes no colours keeps what the page was drawn from" begin
  b = K.Buffer(path=file, view=:text, lines=split(SKETCH, '\n'))
  at = K.string_opens(b)
  kept = copy(at)
  K.edit!(b, (5, 5), (5, 6), "R")
  @test K.string_opens(b) === at && b.lines[5] == "   reRay does */"
  K.edit!(b, (5, 5), (5, 6), "RE")
  @test K.string_opens(b) !== at && at == kept
end

@testset "a diff of C++ reads the old lines together, and the new ones" begin
  page = joinpath(dir, "diff.md")
  write(page, """
  ```changes
  --- a/blink.cpp
  +++ b/blink.cpp
  @@ -1,4 +1,4 @@
   /* What a
  -   relay for */ int a = 1;
  +   relay while */ float b = 2;
   void setup() {
   }
  ```
  """)
  e = K.build_editor(page)
  w = Window(e, size=(900px, 600px))
  drive(w, latest=true).frames()
  v = e.nodes[(:block, K.CHANGES, page, 1)]
  l = K.laid(v, 1, K.diff_wide(v))
  kinds(j) = [String(l.texts[j].chars[r]) => k for (r, k) in l.texts[j].parts if k != :plain]
  @test kinds(1) == ["/* What a" => :comment]
  @test kinds(2) == ["   relay for */" => :comment, "int" => :type, "1" => :number]
  @test kinds(3) == ["   relay while */" => :comment, "float" => :type, "2" => :number]
  @test kinds(4) == ["void" => :type, "setup" => :call]
end

@testset "constants are among the names that code offers, and words in a comment aren't" begin
  path = joinpath(dir, "names.ino")
  write(path, "const int PUMP_PIN = 4;\n\n/* pumpkins\n   pumping */\nvoid pumpWater() {}\nvoid loop() {\n  \n}\n")
  e = K.build_editor(path)
  b = e.buf
  offered(i, words) = begin
    K.edit!(b, (i, 0), (i, length(b.lines[i])), words, typing=true)
    b.caret = b.anchor = (i, length(b.lines[i]))
    found = K.code_offered(e)
    found === nothing ? String[] : found[3]
  end
  "The names of the page's code, and the same worked out from nothing"
  both() = (K.page_names(e, "ino"), (K.page_cache(e, b).page_names = nothing; K.page_names(e, "ino")))
  @test issetequal(offered(7, "  pum"), ["PUMP_PIN", "pumpWater"])
  @test "PUMP_PIN" in offered(7, "  PUM") && "nullptr" ∉ keys(K.page_names(e, "ino"))
  # Inside the comment nothing is offered
  @test isempty(offered(4, "   pum */")) && isempty(offered(3, "/* pum")) && ==(both()...)
  K.edit!(b, (3, 0), (3, length(b.lines[3])), "/* pumpkins")
  # When a comment no longer opens, its words are code, and the names follow
  K.edit!(b, (3, 0), (3, 2), "", typing=true)
  a, c = both()
  @test a == c && haskey(a, "pumpkins")
  K.edit!(b, (3, 0), (3, 0), "/*", typing=true)
  a, c = both()
  @test a == c && !haskey(a, "pumpkins")
end

@testset "⌘/ makes comments of the lines of a sketch, and takes the marks off again" begin
  path = joinpath(dir, "marks.ino")
  write(path, "void loop() {\n  read();\n  write();\n}\n")
  e = K.build_editor(path)
  w = Window(e, size=(900px, 600px))
  (; frames, key) = drive(w, latest=true)
  w.focus = e
  frames()
  b = e.buf
  b.anchor, b.caret = (2, 0), (3, 3)
  K.touch!(e); frames()
  key(Keys.slash, Keys.cmd)
  @test b.lines[1:4] == ["void loop() {", "  // read();", "  // write();", "}"] && has(e, 2, "// read();", :comment)
  key(Keys.slash, Keys.cmd)
  @test b.lines[1:4] == ["void loop() {", "  read();", "  write();", "}"]
end

@testset "the bytes of a comment of several lines have its colour" begin
  path = joinpath(dir, "bytes.ino")
  code = "/* a\n   int */\nint b;\n"
  write(path, code)
  e = K.build_editor(path)
  (; frames) = drive(Window(e, size=(1000px, 800px)), latest=true)
  frames()
  K.file_level!(e, :hex); frames(3)
  tones = K.byte_facts(e).tones
  at = first(findfirst("int */", code))
  @test e.buf.view == :hex && tones[at] == :comment && tones[first(findfirst("int b", code))] == :type
end
