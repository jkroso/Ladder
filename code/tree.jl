# Colours code by its structure, with the parser tree-sitter, which the editors
# Zed, Neovim and Helix use too. It reads a whole block or file and gives a tree
# of its parts. So it knows that a name is a function that's called, or a type,
# where a reader that goes line by line can only guess from the spelling.
#
# A language needs a grammar, which is a package like tree_sitter_cpp_jll, and
# a query, which says what colour each part has: see `CPP`. To add a language,
# add both to `TREES`, and its names to `TREE_NAMES`.
#
# The page colours one line at a time, and keeps each line that it laid out by
# the line's text and one character: what's open at the start of the line. For
# the languages here that character stands for the line's look instead: the
# parts of the line that have a colour, as they read in the whole block. See
# `look`. Two lines with the same text and the same look are drawn the same.
#
# After an edit, tree-sitter only reads the part that changed again, and says
# which other parts it now reads in another way. Only those lines are coloured
# again: see `parse_again!`.

@use tree_sitter_jll: libtreesitter
@use tree_sitter_cpp_jll: libtreesitter_cpp
@use Libdl: dlopen, dlsym

export Parsed, istree, isfresh, parsed, parse_again!, islook, line_looks, look_marks, lone_marks

# --- the languages --------------------------------------------------------------------------

"""
What colour each part of C++ has. C and Arduino's language are read as C++ too.
Each name after an @ is a kind of token of highlight.jl. `@again` is text that
the grammar doesn't read, so it's read by itself: what a #define stands for.
Where two patterns colour the same part, the later one counts, and a part
inside another one keeps its own colour. The parts' names come from the
grammar's version, so check the patterns again when the package changes.
Some of the patterns are from the queries of tree-sitter-c and tree-sitter-cpp,
which have the MIT licence.
"""
const CPP = raw"""
; A name in capitals is a constant
((identifier) @number (#match? @number "^[A-Z][A-Z\\d_]+$"))
(preproc_def name: (identifier) @number)
(preproc_ifdef name: (identifier) @number)
(preproc_defined (identifier) @number)
(enumerator name: (identifier) @number)
[(number_literal) (literal_suffix) (true) (false) (null) (this)] @number

[(type_identifier) (primitive_type) (sized_type_specifier) (auto) (namespace_identifier)] @type
; A cast like (Storage)(a | b) reads as a call
(call_expression function: (parenthesized_expression (identifier) @type))
((identifier) @type (#any-of? @type
  "Serial" "Serial1" "Serial2" "Serial3" "SerialUSB" "Wire" "Wire1" "SPI" "EEPROM" "Keyboard" "Mouse"))

(call_expression function: (identifier) @call)
(call_expression function: (field_expression field: (field_identifier) @call))
(call_expression function: (qualified_identifier name: (identifier) @call))
(call_expression function: (qualified_identifier name: (qualified_identifier name: (identifier) @call)))
(template_function name: (identifier) @call)
(template_method name: (field_identifier) @call)
(function_declarator declarator: [(identifier) (field_identifier) (destructor_name)] @call)
(function_declarator declarator: (qualified_identifier name: [(identifier) (destructor_name)] @call))
(function_declarator declarator: (qualified_identifier name: (qualified_identifier name: [(identifier) (destructor_name)] @call)))
(preproc_function_def name: (identifier) @call)

[(string_literal) (raw_string_literal) (system_lib_string) (char_literal)] @string
(comment) @comment

["alignas" "alignof" "asm" "break" "case" "catch" "class" "co_await" "co_return" "co_yield" "concept" "const"
 "consteval" "constexpr" "constinit" "continue" "decltype" "default" "delete" "do" "else" "enum" "explicit"
 "extern" "final" "for" "friend" "goto" "if" "inline" "mutable" "namespace" "new" "noexcept" "operator"
 "override" "private" "protected" "public" "register" "requires" "return" "sizeof" "static" "static_assert"
 "struct" "switch" "template" "thread_local" "throw" "try" "typedef" "typename" "union" "using" "virtual"
 "volatile" "while" "and" "or" "not" "xor" "__attribute__" "__attribute"
 "#define" "#elif" "#else" "#endif" "#if" "#ifdef" "#ifndef" "#include" "defined" (preproc_directive)] @keyword
((identifier) @keyword (#any-of? @keyword "static_cast" "dynamic_cast" "reinterpret_cast" "const_cast"))
; In code that's half typed, some of these words read as names
([(identifier) (type_identifier) (field_identifier)] @keyword (#any-of? @keyword
  "break" "case" "catch" "class" "const" "constexpr" "continue" "default" "delete" "do" "else" "enum" "extern" "for" "goto"
  "if" "inline" "namespace" "new" "operator" "private" "protected" "public" "return" "sizeof" "static" "struct" "switch"
  "template" "throw" "try" "typedef" "typename" "union" "using" "virtual" "volatile" "while"))

(preproc_def value: (preproc_arg) @again)
(preproc_function_def value: (preproc_arg) @again)
; What #error and #warning say is words, not code
(preproc_call directive: (preproc_directive) @_which argument: (preproc_arg) @again
  (#not-any-of? @_which "#error" "#warning"))
"""

"Each language: what gives its grammar, and its query"
const TREES = Dict{String,Tuple{Function,String}}(
  "cpp" => (() -> ccall((:tree_sitter_cpp, libtreesitter_cpp), Ptr{Cvoid}, ()), CPP))

"The language that each name of a code block and each end of a file's name stands for"
const TREE_NAMES = Dict{String,String}(name => "cpp" for name in
  split("c h cpp c++ cc cxx hpp h++ hh hxx inl ipp tpp ixx cppm ino pde arduino"))

"True when `name` is a language that's read here"
istree(name) = haskey(TREE_NAMES, name) || haskey(TREE_NAMES, lowercase(name))

# --- tree-sitter's own types, as tree_sitter/api.h has them --------------------------------------

struct Point
  row::UInt32
  col::UInt32   # in bytes
end

struct Range
  start::Point
  stop::Point
  from::UInt32
  upto::UInt32
end

struct Edit
  from::UInt32
  old_upto::UInt32
  new_upto::UInt32
  start::Point
  old_stop::Point
  new_stop::Point
end

struct Node
  context::NTuple{4,UInt32}
  id::Ptr{Cvoid}
  tree::Ptr{Cvoid}
end

struct Capture
  node::Node
  index::UInt32
end

struct Match
  id::UInt32
  pattern::UInt16
  count::UInt16
  captures::Ptr{Capture}
end

struct Step
  type::Cint      # 0 ends a test, 1 is a capture, 2 is a string
  value::UInt32
end

from(n::Node) = Int(ccall((:ts_node_start_byte, libtreesitter), UInt32, (Node,), n))
upto(n::Node) = Int(ccall((:ts_node_end_byte, libtreesitter), UInt32, (Node,), n))
root(tree::Ptr{Cvoid}) = ccall((:ts_tree_root_node, libtreesitter), Node, (Ptr{Cvoid},), tree)

"The smallest part of the tree that holds the bytes from `a` to `b`"
part_at(tree::Ptr{Cvoid}, a::Int, b::Int) =
  ccall((:ts_node_descendant_for_byte_range, libtreesitter), Node, (Node, UInt32, UInt32), root(tree), a, b)

# --- grammars and their queries --------------------------------------------------------------

"What the captures of a query stand for. :again is text to read by itself."
const PAINTS = (:comment, :string, :number, :keyword, :call, :type, :again)
const AGAIN = UInt8(length(PAINTS))

"A test of a pattern: the text of the capture `capture` is in `words`, or matches it. `not` turns it round."
struct Test
  capture::UInt32
  words::Union{Regex,Set{String}}
  not::Bool
end

passes(t::Test, text) = t.not != (t.words isa Regex ? occursin(t.words, text) : text in t.words)

"A grammar, ready to read code. The pointers are of this run of Ladder: see `__init__`."
struct Grammar
  parser::Ptr{Cvoid}
  query::Ptr{Cvoid}
  cursor::Ptr{Cvoid}
  paints::Vector{UInt8}          # for each capture of the query, its place in PAINTS, or 0
  tests::Vector{Vector{Test}}    # for each pattern
end

"The name of capture `i` of `query`, or its string `i`"
query_name(query, i) = (n = Ref{UInt32}(0);
  unsafe_string(ccall((:ts_query_capture_name_for_id, libtreesitter), Ptr{UInt8}, (Ptr{Cvoid}, UInt32, Ref{UInt32}), query, i, n), n[]))
query_string(query, i) = (n = Ref{UInt32}(0);
  unsafe_string(ccall((:ts_query_string_value_for_id, libtreesitter), Ptr{UInt8}, (Ptr{Cvoid}, UInt32, Ref{UInt32}), query, i, n), n[]))

"The tests of pattern `i` of `query`, like (#match? @number \"^[A-Z]\")"
query_tests(query, i) = begin
  n = Ref{UInt32}(0)
  steps = ccall((:ts_query_predicates_for_pattern, libtreesitter), Ptr{Step}, (Ptr{Cvoid}, UInt32, Ref{UInt32}), query, i, n)
  out, name, capture, words = Test[], "", UInt32(0), String[]
  for k in 1:n[]
    s = unsafe_load(steps, k)
    if s.type == 1
      capture = s.value
    elseif s.type == 2
      w = query_string(query, s.value)
      isempty(name) ? (name = w) : push!(words, w)
    else
      name in ("match?", "any-of?", "not-any-of?") || error("tree.jl has no test called #$name")
      push!(out, Test(capture, name == "match?" ? Regex(only(words)) : Set(words), startswith(name, "not-")))
      name, words = "", String[]
    end
  end
  out
end

Grammar(name::String) = begin
  language, source = TREES[name][1](), TREES[name][2]
  parser = ccall((:ts_parser_new, libtreesitter), Ptr{Cvoid}, ())
  ccall((:ts_parser_set_language, libtreesitter), Bool, (Ptr{Cvoid}, Ptr{Cvoid}), parser, language) ||
    error("This version of tree-sitter can't use the grammar of $name")
  at, why = Ref{UInt32}(0), Ref{Cint}(0)
  query = ccall((:ts_query_new, libtreesitter), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{UInt8}, UInt32, Ref{UInt32}, Ref{Cint}),
                language, source, sizeof(source), at, why)
  query == C_NULL && error("The query of $name is wrong at: ", first(source[thisind(source, at[] + 1):end], 60))
  captures = ccall((:ts_query_capture_count, libtreesitter), UInt32, (Ptr{Cvoid},), query)
  patterns = ccall((:ts_query_pattern_count, libtreesitter), UInt32, (Ptr{Cvoid},), query)
  paint(i) = (n = query_name(query, i); startswith(n, "_") ? 0x00 :
              UInt8(something(findfirst(==(Symbol(n)), PAINTS), nothing)))
  Grammar(parser, query, ccall((:ts_query_cursor_new, libtreesitter), Ptr{Cvoid}, ()),
          [paint(i) for i in 0:Int(captures)-1], [query_tests(query, i) for i in 0:Int(patterns)-1])
end

"The grammars that were used, by their languages"
const GRAMMARS = Dict{String,Grammar}()
grammar(language::String) = get!(() -> Grammar(language), GRAMMARS, language)

"A parser, a query's cursor and the tables below serve one thread at a time"
const LOCK = ReentrantLock()

"tree-sitter's function that frees a tree. Its address is kept, as Julia's garbage collector can't wait for it to be looked up."
const FREE_TREE = Ref{Ptr{Cvoid}}(C_NULL)

"The tree of some code. tree-sitter's memory for it goes when Julia has no more use of it."
mutable struct Tree
  at::Ptr{Cvoid}
  Tree(at) = begin
    FREE_TREE[] == C_NULL && (FREE_TREE[] = dlsym(dlopen(libtreesitter), :ts_tree_delete))
    finalizer(free!, new(at))
  end
end
free!(t::Tree) = (t.at == C_NULL || ccall(FREE_TREE[], Cvoid, (Ptr{Cvoid},), t.at); t.at = C_NULL; nothing)

"Read `text`. `old` is its tree from before an edit that the tree was told of, or C_NULL."
parse_tree(g::Grammar, text::String, old::Ptr{Cvoid}=C_NULL) =
  Tree(ccall((:ts_parser_parse_string, libtreesitter), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt8}, UInt32),
             g.parser, old, text, sizeof(text)))

"""
Put the colours of bytes `lo + 1` to `hi` of `text` in `out`, as places in
`PAINTS`. The colour of byte k goes to `out[k - shift]`.
"""
paint!(out::Vector{UInt8}, shift::Int, g::Grammar, tree::Tree, text::String, lo::Int, hi::Int) = begin
  # Each part with a colour: how long it is, the pattern that matched, its first and last byte, and its colour
  found = Tuple{Int,Int,Int,Int,UInt8}[]
  ccall((:ts_query_cursor_set_byte_range, libtreesitter), Bool, (Ptr{Cvoid}, UInt32, UInt32), g.cursor, lo, hi)
  GC.@preserve tree ccall((:ts_query_cursor_exec, libtreesitter), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Node), g.cursor, g.query, root(tree.at))
  m = Ref{Match}()
  GC.@preserve tree while ccall((:ts_query_cursor_next_match, libtreesitter), Bool, (Ptr{Cvoid}, Ref{Match}), g.cursor, m)
    captures = unsafe_wrap(Array, m[].captures, Int(m[].count))
    all(t -> all(c -> c.index != t.capture || passes(t, SubString(text, thisind(text, from(c.node) + 1), thisind(text, upto(c.node)))), captures),
        g.tests[m[].pattern+1]) || continue
    for c in captures
      paint = g.paints[c.index+1]
      a, b = from(c.node), upto(c.node)
      paint == 0 || a >= b || push!(found, (a - b, Int(m[].pattern), a + 1, b, paint))
    end
  end
  # A part inside another is shorter, so it's painted after it
  sort!(found)
  for (_, _, a, b, paint) in found
    if paint == AGAIN
      inner = String(codeunits(text)[a:b])
      paint!(out, shift - a + 1, g, parse_tree(g, inner), inner, 0, sizeof(inner))
    else
      fill!(view(out, max(a - shift, 1):min(b - shift, length(out))), paint)
    end
  end
  out
end

# --- how a line looks -------------------------------------------------------------------------

const Marks = Vector{Tuple{Int,Int,Symbol}}   # the first and last character of each part of a line with a colour, and its kind

"The character of each look: a line's length in characters, and its marks"
const LOOKS = Dict{Tuple{Int,Marks},Char}()
const LOOK_MARKS = Dict{Char,Tuple{Int,Marks}}()
const FIRST_LOOK = 0x100000   # after the characters that highlight.jl and kate.jl use for what a line leaves open
const LAST_LOOK = 0x1fffff
const NEXT_LOOK = Ref(FIRST_LOOK)

"Each new text of a line can have a new look. So once there are this many, they go, and the pages' lines are coloured again."
const MOST_LOOKS = 100_000

"Changes when the looks go, and when Ladder starts. A `Parsed` of another age is no use: see `isfresh`."
const AGE = Ref(0)

forget_looks!() = (empty!(LOOKS); empty!(LOOK_MARKS); empty!(LONE); AGE[] += 1; nothing)

"The character for the look of a line of `n` characters with the marks `marks`"
look(n::Int, marks::Marks) = get!(LOOKS, (n, marks)) do
  c = Char(NEXT_LOOK[])
  # A number isn't used again until a million others were, so nothing that's kept by it is left by then
  NEXT_LOOK[] = NEXT_LOOK[] == LAST_LOOK ? FIRST_LOOK : NEXT_LOOK[] + 1
  LOOK_MARKS[c] = (n, marks)
  c
end

"The look of the line of `text` that's bytes `a` to `b`, whose colours are in `paints` from its place `at` on"
line_look(text::String, a::Int, b::Int, paints::Vector{UInt8}, at::Int) = begin
  marks = Marks()
  n = 0                      # characters so far
  now, start = 0x00, 0       # the colour of the run that's open, and its first character
  @inbounds for k in a:b
    codeunit(text, k) & 0xc0 == 0x80 && continue   # the rest of a character of several bytes
    n += 1
    paint = paints[at+k-a]
    paint == now && continue
    now == 0x00 || push!(marks, (start, n - 1, PAINTS[now]))
    now, start = paint, n
  end
  now == 0x00 || push!(marks, (start, n, PAINTS[now]))
  look(n, marks)
end

"True when `c` is a look, and not what a line of another language leaves open"
islook(c::Char) = UInt32(c) >= FIRST_LOOK

"The marks of the look `c` for a line of `n` characters. Nothing when `c` is no look, or the look of a line of another length."
look_marks(c::Char, n::Int) = begin
  islook(c) || return nothing
  found = lock(() -> get(LOOK_MARKS, c, nothing), LOCK)
  found === nothing || found[1] != n ? nothing : found[2]
end

# --- blocks of code ----------------------------------------------------------------------------

"A block or a file of code as it was last read"
mutable struct Parsed
  language::String
  text::String
  starts::Vector{Int}     # how many bytes are before each line
  tree::Tree
  looks::Vector{Char}     # the look of each line
  age::Int
end

"True when `p` can be read again from where it was. One from before Ladder started, in a built app, can't: its tree is gone."
isfresh(p::Parsed) = p.age == AGE[]

"Code with more bytes than this is coloured line by line, each line by itself, as reading it all would keep you waiting"
const MOST_TREE = 2_000_000

line_starts(lines) = begin
  out = Vector{Int}(undef, length(lines))
  at = 0
  for (i, l) in enumerate(lines)
    out[i] = at
    at += sizeof(l) + 1
  end
  out
end

"Colour lines `lo` to `hi` of `p` again"
relook!(p::Parsed, lo::Int, hi::Int) = begin
  a = p.starts[lo]
  stop(i) = i == length(p.starts) ? sizeof(p.text) : p.starts[i+1] - 1
  paints = paint!(zeros(UInt8, stop(hi) - a), a, grammar(p.language), p.tree, p.text, a, stop(hi))
  for i in lo:hi
    p.looks[i] = line_look(p.text, p.starts[i] + 1, stop(i), paints, p.starts[i] - a + 1)
  end
  p
end

"Read the lines `lines` of code in the language `name`, one of `TREE_NAMES`. Nothing when they're too long."
parsed(lines, name::AbstractString) = lock(LOCK) do
  sum(sizeof, lines, init=0) + length(lines) > MOST_TREE && return nothing
  length(LOOKS) > MOST_LOOKS && forget_looks!()
  language = TREE_NAMES[lowercase(name)]
  text = join(lines, '\n')
  p = Parsed(language, text, line_starts(lines), parse_tree(grammar(language), text), fill('\0', length(lines)), AGE[])
  isempty(lines) ? p : relook!(p, 1, length(lines))
end

"How many bytes `a` and `b` have in common at their start, up to `most`"
common_start(a::String, b::String, most::Int) = begin
  n = 0
  GC.@preserve a b while n + 256 <= most && ccall(:memcmp, Cint, (Ptr{UInt8}, Ptr{UInt8}, Csize_t), pointer(a) + n, pointer(b) + n, 256) == 0
    n += 256
  end
  while n < most && codeunit(a, n + 1) == codeunit(b, n + 1); n += 1 end
  n
end

"The same at their end"
common_end(a::String, b::String, most::Int) = begin
  n, i, j = 0, sizeof(a), sizeof(b)
  GC.@preserve a b while n + 256 <= most && ccall(:memcmp, Cint, (Ptr{UInt8}, Ptr{UInt8}, Csize_t), pointer(a) + i - n - 256, pointer(b) + j - n - 256, 256) == 0
    n += 256
  end
  while n < most && codeunit(a, i - n) == codeunit(b, j - n); n += 1 end
  n
end

"""
Read `p` again, whose lines are `lines` now, in the language `name`, and give it
back, or nothing when they're too long. tree-sitter gets the bytes that changed, and says which other
parts it reads in another way than before, like all that follows a new /*. The
lines of those get new looks. The others keep theirs.
"""
parse_again!(p::Parsed, lines, name::AbstractString) = lock(LOCK) do
  (isfresh(p) && p.language == TREE_NAMES[lowercase(name)] && length(LOOKS) <= MOST_LOOKS && !isempty(p.looks) && !isempty(lines)) ||
    return parsed(lines, name)
  old, text = p.text, join(lines, '\n')
  text == old && length(lines) == length(p.looks) && return p
  sizeof(text) > MOST_TREE && return nothing
  most = min(sizeof(old), sizeof(text))
  head = common_start(old, text, most)
  tail = common_end(old, text, most - head)
  before, starts = p.starts, line_starts(lines)
  row(starts, byte) = searchsortedlast(starts, byte)
  point(starts, byte) = (r = row(starts, byte); Point(r - 1, byte - starts[r]))
  was, now = sizeof(old) - tail, sizeof(text) - tail   # where the change ends
  edit = Edit(head, was, now, point(before, head), point(before, was), point(starts, now))
  tree = p.tree
  GC.@preserve tree ccall((:ts_tree_edit, libtreesitter), Cvoid, (Ptr{Cvoid}, Ref{Edit}), tree.at, edit)
  new = parse_tree(grammar(p.language), text, tree.at)
  changed = [(head, now)]
  n = Ref{UInt32}(0)
  GC.@preserve tree new begin
    ranges = ccall((:ts_tree_get_changed_ranges, libtreesitter), Ptr{Range}, (Ptr{Cvoid}, Ptr{Cvoid}, Ref{UInt32}), tree.at, new.at, n)
    for k in 1:n[]
      r = unsafe_load(ranges, k)
      push!(changed, (min(Int(r.from), sizeof(text)), min(Int(r.upto), sizeof(text))))
    end
    # tree-sitter allocated them, so it frees them
    ranges == C_NULL || ccall(unsafe_load(cglobal((:ts_current_free, libtreesitter), Ptr{Cvoid})), Cvoid, (Ptr{Cvoid},), ranges)
  end
  # The lines before the change keep their looks, and so do the lines after it, wherever they are now
  first_row, delta = row(starts, head), length(starts) - length(before)
  looks = fill('\0', length(starts))
  copyto!(looks, 1, p.looks, 1, first_row - 1)
  last_row = row(starts, now)
  copyto!(looks, last_row + 1, p.looks, last_row + 1 - delta, length(starts) - last_row)
  finalize(tree)
  p.text, p.starts, p.tree, p.looks = text, starts, new, looks
  # A change inside a part, like what a #define stands for, can change the colours of all of it. The tree doesn't hold
  # the empty lines that the code starts with.
  rows = sort!([(row(starts, min(a, from(part_at(new.at, a, a)))), row(starts, max(b, upto(part_at(new.at, b, b))))) for (a, b) in changed])
  lo, hi = rows[1]
  for (a, b) in rows
    a <= hi + 1 ? (hi = max(hi, b)) : (relook!(p, lo, hi); (lo, hi) = (a, b))
  end
  relook!(p, lo, hi)
end

"The look of each of the lines `lines` of a block of code in the language `name`"
line_looks(lines, name) = (p = parsed(lines, name); p === nothing ? fill('\0', length(lines)) : p.looks)

"The looks of lines that were read by themselves, by their language and text"
const LONE = Dict{Tuple{String,String},Char}()

"The marks of `text`, a line of code in the language `name` that's read by itself, like code in the text of a page"
lone_marks(text::String, name) = begin
  c = lock(LOCK) do
    length(LONE) >= 2000 && empty!(LONE)
    get!(() -> only(line_looks([text], name)), LONE, (TREE_NAMES[lowercase(name)], text))
  end
  something(look_marks(c, length(text)), Marks())
end

# A built app starts with what the build made, whose pointers are of the build's own run
__init__() = (empty!(GRAMMARS); FREE_TREE[] = C_NULL; forget_looks!(); AGE[] = Int(time_ns() >> 1); nothing)
