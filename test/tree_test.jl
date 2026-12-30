# Tests for the colours of C++ and Arduino code, which tree-sitter reads a whole
# block at a time. See code/tree.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/tree_test.jl`.

@use Test: @test, @testset
@use Random: MersenneTwister
@use "../code/highlight" => Highlight tokens left_open line_opens register_language! Language
@use "../code/tree" => Tree

"Each line of `code` as the parts that have a colour: text => kind"
parts(code, lang="cpp") = begin
  lines = split(code, '\n')
  [[t.text => t.kind for t in tokens(l, lang, o) if t.kind != :plain] for (l, o) in zip(lines, line_opens(lines, lang))]
end
"The same for one line of code"
line(code, lang="cpp") = only(parts(code, lang))

"A sketch with each kind of part that tree.jl knows"
const SKETCH = raw"""
#include <Servo.h>
#define BOARD 4  // the board
#define BYTE_OF(x) ((uint8_t)((x) >> 8))

/* What a
   relay does */
enum class Mode : uint8_t { OFF, Slow = 1 };

template <typename T>
struct Box : public Base<T> {
  explicit Box(int size) : size(size) {}
  virtual void draw(const T &item) const;
  uint8_t cells[BOARD];
};

const char *HELP = R"(
  for (words) in
)";

void ns::Box<int>::draw(const int &item) const {
  if (this->size == 0x1F && item > 1.5f) return;
  std::sort(cells, cells + BOARD);
}

void setup() {
  Serial.begin(115200);
  pinMode(LED_BUILTIN, OUTPUT); /* one */ digitalWrite(4, HIGH);
}"""

@testset "each kind of part has its colour" begin
  @test line("#include <Servo.h>") == ["#include" => :keyword, "<Servo.h>" => :string]
  @test line("void setup() {") == ["void" => :type, "setup" => :call]
  @test line("Servo arm;") == ["Servo" => :type]
  @test line("return a.size() + 0x1F;") == ["return" => :keyword, "size" => :call, "0x1F" => :number]
  @test line("char c = 'x'; // why") == ["char" => :type, "'x'" => :string, "// why" => :comment]
  @test line("Serial.println(F(\"hi\"));", "ino") == ["Serial" => :type, "println" => :call, "F" => :call, "\"hi\"" => :string]
  @test line("pinMode(LED_BUILTIN, OUTPUT);") == ["pinMode" => :call, "LED_BUILTIN" => :number, "OUTPUT" => :number]
  @test line("auto n = static_cast<int>(x);") == ["auto" => :type, "static_cast" => :keyword, "int" => :type]
  @test line("bool on = true;", "c") == ["bool" => :type, "true" => :number]
end

@testset "a function's name is coloured where it's defined, in a class and out of it" begin
  ps = parts(SKETCH)
  @test ("draw" => :call) in ps[12] && ("Box" => :call) in ps[11]
  @test ps[20][1:5] == ["void" => :type, "ns" => :type, "Box" => :type, "int" => :type, "draw" => :call]
  @test ("sort" => :call) in ps[22] && ("std" => :type) in ps[22]
end

@testset "what a #define stands for is coloured as code, and its comment as a comment" begin
  ps = parts(SKETCH)
  @test ps[2] == ["#define" => :keyword, "BOARD" => :number, "4" => :number, "// the board" => :comment]
  @test ps[3] == ["#define" => :keyword, "BYTE_OF" => :call, "uint8_t" => :type, "8" => :number]
  # The words of an #error are words
  @test line("#error Not for this board") == ["#error" => :keyword]
end

@testset "a comment and a string go on over the lines below" begin
  ps = parts(SKETCH)
  @test ps[5] == ["/* What a" => :comment] && ps[6] == ["   relay does */" => :comment]
  @test ps[17] == ["  for (words) in" => :string]
  @test ("/* one */" => :comment) in ps[27] && ("digitalWrite" => :call) in ps[27]
  # While you type a comment, before it's closed, the code below it keeps its colours
  @test last(parts("/* a\nint b;\n\nint c;")) == ["int" => :type]
  @test all(==(:comment) ∘ last, reduce(vcat, parts("/* a\nint b;\n\nint c; */")))
end

@testset "code that's half typed keeps its colours" begin
  @test ("if" => :keyword) in line("if (x ==") && ("else" => :keyword) in line("} else {")
  ps = parts("void f() {\n  if (a\n}\n\nint g() { return 1; }")
  @test ("f" => :call) in ps[1] && ("return" => :keyword) in ps[5] && ("1" => :number) in ps[5]
end

@testset "the tokens of a line hold all of its characters" begin
  for code in (SKETCH, "", "\n\n", "\n\nint a;", "  // ü → é\nString s = \"日本\"; int ü = 1;", "\tint\ta;\r\n/*\r\n*/\r", "\0\0int a;")
    lines = split(code, '\n')
    for (l, o) in zip(lines, line_opens(lines, "cpp"))
      ts = tokens(l, "cpp", o)
      @test join(t.text for t in ts) == l
      @test all(t.col == sum(length(u.text) for u in ts[1:k-1]; init=0) for (k, t) in enumerate(ts))
    end
  end
  @test isempty(line_opens(String[], "cpp"))
  # A letter with more than one byte before a part doesn't move the part's colour
  @test last(parts("  // ü → é\nString s = \"日本\"; int ü = 1;")) == ["String" => :type, "\"日本\"" => :string, "int" => :type, "1" => :number]
end

@testset "a line by itself, with what's open from another language, is read alone" begin
  @test [t.text => t.kind for t in tokens("int a = 1;", "cpp") if t.kind != :plain] == ["int" => :type, "1" => :number]
  @test tokens("int a = 1;", "cpp", '"') == tokens("int a = 1;", "cpp")
  # What stands for the look of a line of another length isn't used for this one
  long = only(line_opens(["int another = 1;"], "cpp"))
  @test tokens("int a = 1;", "cpp", long) == tokens("int a = 1;", "cpp")
  @test left_open("/* a", "cpp", long) == '\0' && left_open("a", "julia", long) == '\0'
end

@testset "a reader that an extension registers comes first" begin
  try
    register_language!("pde", Language("setup", "", comment="//"))
    @test !Highlight.bytree("pde") && line("setup x", "pde") == ["setup" => :keyword]
  finally
    delete!(Highlight.LANGUAGES, "pde")
    empty!(Highlight.STATEFUL); empty!(Highlight.DISPATCH)
  end
  @test Highlight.bytree("pde") && Highlight.bytree("INO") && !Highlight.bytree("go") && !Highlight.bytree("julia")
end

@testset "an edit colours each line again that it changed" begin
  rng = MersenneTwister(30)
  whole = String.(split(SKETCH, '\n'))
  bits = ["/*", "*/", "\"", "(", ")", "{", "}", ";", "#if 0", "#endif", "// ", "\\", "foo(", "int ", "#define A ", "'", "<", "é", " ", "R\"(", ")\"", ""]
  now, p, fresh_too = copy(whole), Tree.parsed(whole, "cpp"), 0
  for step in 1:1500
    i = rand(rng, eachindex(now))
    l, c, what = now[i], rand(rng, 0:length(now[i])), rand(rng)
    if what < 0.6
      now[i] = first(l, c) * rand(rng, bits) * last(l, length(l) - c)
    elseif what < 0.7
      insert!(now, i, rand(rng, whole))
    elseif what < 0.8 && length(now) > 4
      deleteat!(now, i:min(i + rand(rng, 0:2), length(now)))
    else
      now[i] = rand(rng, whole)
    end
    step % 25 == 0 && (now = copy(whole))
    p = Tree.parse_again!(p, now, "cpp")
    fresh, looks = Tree.parsed(now, "cpp").looks, copy(p.looks)
    # Whole code reads as it does the first time. In broken code, tree-sitter can find another way on than it does from the start, but it seldom does.
    step % 25 == 0 && @test looks == fresh
    fresh_too += looks == fresh
    @test looks == Tree.relook!(p, 1, length(now)).looks
  end
  @test fresh_too > 1480
end

@testset "when the looks are forgotten, code is read again" begin
  p = Tree.parsed(["int a = 1;"], "cpp")
  before = p.looks[1]
  Tree.forget_looks!()
  @test !Tree.isfresh(p) && Tree.look_marks(before, 10) === nothing
  q = Tree.parse_again!(p, ["int a = 1;"], "cpp")
  @test q !== p && Tree.isfresh(q) && q.looks[1] != before && Tree.look_marks(q.looks[1], 10) == [(1, 3, :type), (9, 9, :number)]
  # As a built app does when it starts: nothing from the build's run is used
  Tree.__init__()
  @test !Tree.isfresh(q) && isempty(Tree.GRAMMARS)
  @test Tree.parse_again!(q, ["int b;"], "cpp").looks == line_opens(["int b;"], "cpp")
  finalize(q.tree); GC.gc()
end

@testset "code that's very long is coloured line by line" begin
  lines = fill("int a = 1; // " * "words "^20, Tree.MOST_TREE ÷ 100)
  @test Tree.parsed(lines, "cpp") === nothing && all(==('\0'), line_opens(lines, "cpp"))
  @test tokens(lines[1], "cpp", '\0')[1].kind == :type
end
