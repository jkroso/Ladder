# A page after any edits shows what the same page shows when it's just opened.
#
# The test makes small pages of sums, sheets and blocks that give and take
# names, and makes random edits to them. After the edits it reads what the
# window draws, and compares each value with the right one, which `answers`
# works out from the page's lines alone, with none of Ladder's code. So a step
# that ran too soon, a value that stayed from before an edit, and two parts of
# Ladder that work out different values all show here.
#
# The rule that `answers` follows: a step has the names that the parts over it
# give, and none that a part under it gives. When two parts over it give one
# name, the lower one counts, and if that one went wrong, so does the step. A
# block that takes names, as a design takes its parameters, takes them from
# anywhere on the page, and a step that it takes them through can't use what
# the block gives.
#
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/page_edits_test.jl`.
# A page that goes wrong prints its seed, its edits and its lines. To run one
# seed again: PAGE_EDITS_SEED=12 before the command. PAGE_EDITS_PAGES=200 makes
# more pages of each kind than the usual few, and PAGE_EDITS_SORT="sums" makes one kind.

@use Test: @test, @testset
@use Random: Xoshiro, shuffle
@use "../main" => K
@use "../code/page_run" => R
@use "../markdown" spans=>line_spans
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/Prospects.jl" @def
@use "./drive" drive

# What can come before a sum in its line. The end of `run!` isn't the start of a sum.
const ASIDES = ["", "", "", "Call `run!` and `stop!`, and ", "As `x` is \\!`code`, "]

const FRUIT = ["apple", "pear", "plum", "fig", "lime", "grape", "melon", "peach", "quince", "guava"]

# --- three blocks that give the page names ---------------------------------------------------------

"A block that gives the page the names in its lines, at once or some time after its lines change. With `takes = fig lime` in it, it gives twice their sum."
@def mutable struct Giver <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  took::Dict{String,Any} = Dict{String,Any}()
  until::Float64 = 0.0      # it works till then
  version::Int = 1
  parts::Dict{Any,Any} = Dict{Any,Any}()
end
@def mutable struct LateGiver <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  took::Dict{String,Any} = Dict{String,Any}()
  until::Float64 = 0.0
  version::Int = 1
  parts::Dict{Any,Any} = Dict{Any,Any}()
end
@def mutable struct Taker <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  took::Dict{String,Any} = Dict{String,Any}()
  until::Float64 = 0.0
  version::Int = 1
  parts::Dict{Any,Any} = Dict{Any,Any}()
end
const Mine = Union{Giver,LateGiver,Taker}
const WORK = 0.02   # seconds that a slow block works

lang(::Type{Giver}) = "gives"
lang(::Type{LateGiver}) = "late"
lang(::Type{Taker}) = "takes"
K.reread!(v::Mine, lines) = begin
  new = String.(lines)
  new == v.lines || (v.lines = new; v.version += 1; v isa Giver || (v.until = time() + WORK))
  v
end
taken(lines) = String[n for l in lines for n in split(last(split(l, '=')))]
describe(v::Mine) = begin
  e = K.editor(v)
  # A page that has no run of its own reads the page's values as it's drawn, as a design does
  v isa Taker && !K.page_runs(e) && take!(v, Base.invokelatest(K.SHEET_VALUES[], e; besides=("heft",))[1])
  Box(width(grow=K.grow), height(30px), K.label(lang(typeof(v)), 13px))
end
take!(v::Taker, values) = begin
  new = Dict{String,Any}(n => values[n] for n in taken(v.lines) if haskey(values, n))
  new == v.took || (v.took = new; v.version += 1; v.until = time() + WORK)
  nothing
end
for T in (Giver, LateGiver, Taker)
  K.BLOCKS[lang(T)] = T
end
at(T, e, n) = (v = get(e.nodes, (:block, lang(T), e.buf.path, n), nothing); v isa T ? v : nothing)
lines_of(T, e, n) = (s = K.block_lines(e.buf, lang(T), n); s === nothing ? String[] : e.buf.lines[s[1]+1:s[2]-1])
works(T, e, n) = (v = at(T, e, n); v === nothing || v.lines != lines_of(T, e, n) || time() < v.until)
pairs_of(lines) = Tuple{String,String}[(String(strip(a)), String(strip(b))) for (a, b) in split.(lines, '=')]
K.block_names(::Type{Giver}, lines) = pairs_of(lines)
K.block_names(::Type{LateGiver}, e, lines, n::Int) = K.page_runs(e) && works(LateGiver, e, n) ? Tuple{String,String}[] : pairs_of(lines)
K.block_will_give(::Type{LateGiver}, e, n::Int) = first.(pairs_of(lines_of(LateGiver, e, n)))
K.block_waits(::Type{LateGiver}, e, n::Int) = works(LateGiver, e, n)
K.block_names_version(::Type{LateGiver}, e, n::Int) = (v = at(LateGiver, e, n); UInt(v === nothing ? 1 : 2v.version + works(LateGiver, e, n)))
K.block_names(::Type{Taker}, e, lines, n::Int) = begin
  v = at(Taker, e, n)
  (v === nothing || K.page_runs(e) && works(Taker, e, n)) && return Tuple{String,String}[]
  [("heft", string(2sum(Int(round(get(v.took, x, 1))) for x in taken(lines); init=0)))]
end
K.block_will_give(::Type{Taker}, e, n::Int) = ["heft"]
K.block_waits(::Type{Taker}, e, n::Int) = works(Taker, e, n)
K.block_names_version(::Type{Taker}, e, n::Int) = (v = at(Taker, e, n); UInt(v === nothing ? 1 : 2v.version + works(Taker, e, n)))
K.block_takes(::Type{Taker}, e, n::Int) = taken(lines_of(Taker, e, n))
K.block_take!(::Type{Taker}, e, n::Int, values) = (v = at(Taker, e, n); v === nothing || take!(v, values); nothing)

# --- the right answers -----------------------------------------------------------------------------

"One part of a page: a sum, or a block. Each row is the name that it gives, or \"\", and its code."
struct Part
  kind::String
  rows::Vector{Tuple{String,String}}
end

row(code) = (eq = findfirst('=', code); eq === nothing ? ("", String(strip(code))) : (lowercase(strip(code[1:eq-1])), String(strip(code[eq+1:end]))))

"The parts of the page `lines`"
parts_of(lines) = begin
  out, i = Part[], 1
  while i <= length(lines)
    if startswith(lines[i], "```")
      t = findnext(startswith("```"), lines, i + 1)
      push!(out, Part(lines[i][4:end], row.(lines[i+1:t-1])))
      i = t
    else
      append!(out, (Part("sum", [row(s.text)]) for s in line_spans(lines[i]) if s.live))
    end
    i += 1
  end
  out
end

"The value that the part `p`, whose rows came to `got`, gives `name`: the last one. Code that went wrong keeps what its lines gave before that."
value_in(p::Part, got, name) = begin
  is = [i for (i, r) in enumerate(p.rows) if r[1] == name]
  p.kind == "result" && filter!(i -> got[i] !== nothing, is)
  isempty(is) ? nothing : got[last(is)]
end

words(code) = String[w for w in split(code) if isletter(first(w))]
gives(p::Part) = p.kind == "takes" ? ["heft"] : filter(!isempty, first.(p.rows))
"The names that a part has from other parts"
needs(p::Part) = begin
  p.kind in ("gives", "late") && return String[]
  own, out = Set{String}(), String[]
  for (name, code) in p.rows
    append!(out, (w for w in words(code) if !(w in own)))
    push!(own, name)
  end
  out
end

"What `code` comes to: a number, a name, or two of them with + or * between, with the values that `value` gives. It's nothing when a name has none."
calculate(code, value) = begin
  w = split(code)
  number(x) = isletter(first(x)) ? value(String(x)) : parse(Int, x)
  a = number(w[1])
  (a === nothing || length(w) == 1) && return a
  b = number(w[3])
  b === nothing ? nothing : w[2] == "+" ? a + b : a * b
end

"What each part of the page `lines` comes to, from the top down: a value for each row, or nothing for one that goes wrong"
answers(lines) = begin
  ps = parts_of(lines)
  giver(name, i; without=0) = findlast(j -> j < i && j != without && name in gives(ps[j]), eachindex(ps))
  # The parts that a block takes its names through can't use what it gives
  block = something(findfirst(p -> p.kind == "takes", ps), 0)
  through = Set{Int}()
  if block > 0
    look = [j for j in block+1:length(ps) if any(in(needs(ps[block])), gives(ps[j]))]
    while !isempty(look)
      j = pop!(look)
      (j in through || j == block) && continue
      push!(through, j)
      append!(look, (g for g in giver.(needs(ps[j]), j) if g !== nothing))
    end
  end
  got = Dict{Int,Vector{Union{Nothing,Int}}}()
  named(j, name) = ps[j].kind == "takes" ? work(j)[1] : value_in(ps[j], work(j), name)
  work(i) = get!(got, i) do
    p = ps[i]
    if p.kind == "takes"
      # The lowest part of the page that gives a name counts, and a name with no value leaves the block's own, 1
      all = [(g = giver(n, length(ps) + 1); g === nothing ? nothing : named(g, n)) for n in needs(p)]
      return Union{Nothing,Int}[2sum(something(x, 1) for x in all; init=0)]
    end
    own = Dict{String,Union{Nothing,Int}}()
    value(n) = begin
      haskey(own, n) && return own[n]
      g = giver(n, i, without=i in through ? block : 0)
      g === nothing ? nothing : named(g, n)
    end
    out = Union{Nothing,Int}[]
    for (name, code) in p.rows
      # Julia code stops at the first line that goes wrong
      stopped = p.kind == "result" && !isempty(out) && out[end] === nothing
      push!(out, stopped ? nothing : calculate(code, value))
      isempty(name) || (own[name] = out[end])
    end
    out
  end
  [(p.kind, work(i)) for (i, p) in enumerate(ps)]
end

# --- what the window shows ----------------------------------------------------------------------------

value_of(text, failed) = failed ? nothing : something(tryparse(Int, filter(c -> isdigit(c) || c == '-', text)), Some(text))

"What the page of `e` shows for each sum and each row of a sheet, as `answers` gives them"
shown(e) = begin
  out = []
  for s in R.line_steps(e)
    if s.kind == :sum
      x = K.made(e, s.code, s.n)
      push!(out, ("sum", [x isa Tuple ? value_of(x...) : x]))
    elseif s.kind == :sheet
      # A sheet with the caret on the line that opens it shows its lines, and no values
      got = K.block_layout(K.SheetBlock, e, "sheet", s.first, s.n)
      push!(out, ("sheet", got === nothing ? nothing : [value_of(r.text, r.failed) for r in got[2].results]))
    elseif s.lang == "result"
      # The block shows what its last line comes to. One that never showed, as the caret is still in it, has no view.
      v = get(e.nodes, (:block, "result", e.buf.path, s.n), nothing)
      push!(out, ("result", v === nothing ? nothing : [isempty(v.fault) ? value_of(v.text, !v.ready) : nothing]))
    end
  end
  out
end
same(got, want) = length(got) == length(want) && all(((a, b),) -> a[1] == b[1] && (a[2] === nothing || a[2] == b[2]), zip(got, want))
right(e) = [(k, k == "result" ? got[end:end] : got) for (k, got) in answers(e.buf.lines) if k in ("sum", "sheet", "result")]

"The value of each name that the page `lines` gives, as the lowest part that gives it has it, or nothing where that one went wrong"
right_values(lines) = begin
  out = Dict{String,Union{Nothing,Int}}()
  for (p, (_, got)) in zip(parts_of(lines), answers(lines))
    p.kind == "takes" ? (out["heft"] = got[1]) : foreach(name -> out[name] = value_in(p, got, name), gives(p))
  end
  out
end

"The names whose value in `page_values`, which designs, scripts and extensions read, isn't the right one, each with that value and the right one"
wrong_values(e) = begin
  has = K.page_values(e)[1]
  [(name, get(has, name, nothing), x) for (name, x) in right_values(e.buf.lines) if get(has, name, nothing) != x]
end

"Draw frames until the page of `e` is done, and say whether it was within `limit` seconds"
settle(e, frames; limit=6) = begin
  t, still = time(), 0
  while time() - t < limit
    frames(1)
    still = K.page_busy(e) || K.calcs_run(e) ? 0 : still + 1
    still == 4 && return true
    sleep(0.002)
  end
  false
end

open_page(text; name="page.md") = begin
  path = joinpath(mktempdir(), name)
  write(path, text)
  e = K.build_editor(path)
  (e, drive(Window(e, size=(1000px, 1400px)), latest=true).frames)
end

# --- pages and edits -------------------------------------------------------------------------------------

"What a page of a test is made of: the kinds of its parts, and whether each name is given once only"
@def struct Sort
  name::String
  kinds::Vector{String}
  once::Bool = true
end

used_names(lines) = [n for p in parts_of(lines) for n in gives(p)]
a_name(r, lines, s) = begin
  had = used_names(lines)
  free = setdiff(FRUIT, had)
  s.once ? (isempty(free) ? nothing : rand(r, free)) : rand(r, FRUIT[1:5])
end
an_atom(r, lines) = (had = used_names(lines); isempty(had) || rand(r) < 0.35 ? string(rand(r, 1:9)) : rand(r) < 0.06 ? rand(r, FRUIT) : rand(r, had))
a_code(r, lines) = rand(r) < 0.35 ? string(rand(r, 1:9)) : an_atom(r, lines) * rand(r, [" + ", " * "]) * (rand(r) < 0.6 ? string(rand(r, 2:5)) : an_atom(r, lines))

"The lines of a new part for a page that has `lines`, or nothing when it has no name left"
a_part(r, lines, s::Sort) = begin
  k = rand(r, s.kinds)
  k in ("gives", "late", "takes") && any(==("```" * k), lines) && (k = "sum")
  k == "gives" && return ["```gives", "mass = $(rand(r, 1:9))", "```"]
  k == "late" && return ["```late", "load = $(rand(r, 1:9))", "```"]
  k == "takes" && return ["```takes", "takes = " * join(shuffle(r, s.once ? FRUIT : FRUIT[1:5])[1:2], ' '), "```"]
  if k == "result"
    rows, seen = String[], copy(lines)
    for _ in 1:rand(r, 1:3)
      n = a_name(r, seen, s)
      n === nothing && break
      push!(rows, n * " = " * a_code(r, seen))
      append!(seen, ["```result", rows[end], "```"])
    end
    return isempty(rows) ? nothing : ["```result"; rows; "```"]
  end
  if k == "sheet"
    rows, seen = String[], copy(lines)
    for _ in 1:rand(r, 1:3)
      n = a_name(r, seen, s)
      n === nothing && break
      push!(rows, uppercasefirst(n) * " = " * a_code(r, seen))
      append!(seen, ["```sheet", rows[end], "```"])
    end
    return isempty(rows) ? nothing : ["```sheet"; rows; "```"]
  end
  code = a_code(r, lines)
  rand(r) < 0.3 && return ["$(rand(r, ASIDES))so it's !`$code` in all."]
  n = a_name(r, lines, s)
  n === nothing ? nothing : ["$(rand(r, ASIDES))here !`$n = $code` counts."]
end

a_page(r, s::Sort) = begin
  lines = ["# A page", ""]
  for _ in 1:rand(r, 4:8)
    p = a_part(r, lines, s)
    p === nothing || append!(lines, [p; ""])
  end
  lines
end

"The first and the last line of each part of the page `lines`, and of each paragraph"
spans(lines) = begin
  out, i = Tuple{Int,Int}[], 3
  while i <= length(lines)
    if startswith(lines[i], "```")
      t = findnext(startswith("```"), lines, i + 1)
      push!(out, (i, t)); i = t
    elseif !isempty(lines[i])
      push!(out, (i, i))
    end
    i += 1
  end
  out
end

"The window draws again after a change, as it does after a key"
changed!(e) = (K.touch!(e); K.redraw_in!(e, 0))
put!(e, lo, hi, text) = (K.edit!(e.buf, lo, hi, text); changed!(e))
"Take the lines `a` to `z` and the empty line after them from the page"
cut!(e, a, z) = z < length(e.buf.lines) ? put!(e, (a, 0), (min(z + 2, length(e.buf.lines)), 0), "") : put!(e, (a, 0), (z, length(e.buf.lines[z])), "")

"Make one edit to the page of `e`, and say what it was"
edit!(r, e, frames, s::Sort) = begin
  b = e.buf
  sp = spans(b.lines)
  op = rand(r, [:number, :number, :number, :code, :code, :insert, :insert, :delete, :move, :undo, :redo, :caret, :away, :drag])
  isempty(sp) && (op = :insert)
  lines_with(pattern) = [i for i in 3:length(b.lines) if occursin(pattern, b.lines[i])]
  change(i, m, new) = (from = length(b.lines[i], 1, m.offset) - 1; put!(e, (i, from), (i, from + length(m.match)), new))
  if op in (:number, :drag)
    is = lines_with(r"\d")
    isempty(is) && return "nothing"
    i = rand(r, is)
    for _ in 1:(op == :drag ? 5 : 1)
      change(i, match(r"\d+", b.lines[i]), string(rand(r, 1:9)))
      op == :drag && frames(rand(r, 0:2))
    end
    return "$op, line $i: $(b.lines[i])"
  elseif op == :code
    # The code of a sum, of a row of a sheet, or of a line of a `result` block
    coded = [i for (a, z) in sp if b.lines[a] == "```result" for i in a+1:z-1]
    is = [i for i in 3:length(b.lines) if occursin(r"!`", b.lines[i]) || occursin(r"^[A-Z]\w+ = ", b.lines[i]) || i in coded]
    isempty(is) && return "nothing"
    i = rand(r, is)
    m = match(r"(?<== )[^`]+", b.lines[i])
    m === nothing && (m = match(r"(?<= !`)[^`]+", b.lines[i]))
    change(i, m, a_code(r, b.lines))
    return "code, line $i: $(b.lines[i])"
  elseif op == :insert
    p = a_part(r, b.lines, s)
    p === nothing && return "nothing"
    i = isempty(sp) ? length(b.lines) : rand(r, sp)[1]
    put!(e, (i, 0), (i, 0), join([p; ""; ""], '\n'))
    return "insert, line $i: $(join(p, " / "))"
  elseif op == :delete
    a, z = rand(r, sp)
    was = join(b.lines[a:z], " / ")
    cut!(e, a, z)
    return "delete, line $a: $was"
  elseif op == :move
    a, z = rand(r, sp)
    p = b.lines[a:z]
    cut!(e, a, z)
    to = spans(b.lines)
    i = isempty(to) ? length(b.lines) : rand(r, to)[1]
    put!(e, (i, 0), (i, 0), join([p; ""; ""], '\n'))
    return "move, line $a to $i: $(join(p, " / "))"
  elseif op == :away
    path = b.path
    K.save!(b)
    other = joinpath(dirname(path), "other.md")
    write(other, "# Another page\n\nHere !`apple = 77`.\n")
    K.open!(e, other); frames(rand(r, 1:4))
    K.open!(e, path)
    return "show another page and come back"
  elseif op == :caret
    i = rand(r, 1:length(b.lines))
    b.caret = b.anchor = (i, 0)
    return "caret to line $i"
  end
  op == :undo ? K.undo!(b) : K.redo!(b)
  changed!(e)
  string(op)
end

"Print what a page of the test did before it went wrong"
report(seed, s, did, lines, got, want, why) = println("\n--- $(s.name), PAGE_EDITS_SEED=$seed: $why\n", join("  " .* did, "\n"), "\n  the page:\n", join("    " .* lines, "\n"),
                                                     "\n  shows:   ", got, "\n  must be: ", want)

"""
Make a page of the sort `s` from `seed` and edit it. It gives nothing when all
that it showed was right, or which check went wrong: :edits, :opened for a
fresh copy, :printed for a copy worked out as printing does, or :stopped.
"""
try_page(seed, s::Sort; kw...) = begin
  did = String[]
  try
    edit_page(seed, s, did; kw...)
  catch err
    println("\n--- $(s.name), PAGE_EDITS_SEED=$seed: Ladder stopped with ", first(sprint(showerror, err), 300), "\n", join("  " .* did, "\n"))
    :stopped
  end
end

edit_page(seed, s::Sort, did; edits=14, quiet=false) = begin
  r = Xoshiro(seed)
  K.CALC_ASYNC[] = true
  e, frames = open_page(join(a_page(r, s), "\n"))
  # A block with the caret in it shows its lines, and doesn't work with the new ones until the caret leaves
  leave_block(e) = any(((a, z),) -> z > a && a <= e.buf.caret[1] <= z && e.buf.lines[a] in ("```late", "```takes", "```result"), spans(e.buf.lines)) &&
                   (e.buf.caret = e.buf.anchor = (1, 0); K.touch!(e))
  check(e, why) = begin
    got, want = shown(e), right(e)
    off = wrong_values(e)
    same(got, want) && isempty(off) && return true
    quiet || report(seed, s, did, e.buf.lines, got, want, isempty(off) ? why : "$why, and page_values has $off")
    false
  end
  settle(e, frames) && check(e, "just opened") || return :opened
  for _ in 1:edits
    push!(did, edit!(r, e, frames, s))
    # Often the next edit comes while the page still works
    rand(r) < 0.45 && (push!(did, "  (no wait)"); frames(rand(r, 0:2)); continue)
    leave_block(e)
    settle(e, frames) || (quiet || report(seed, s, did, e.buf.lines, "", "", "it never finished"); return :edits)
    check(e, "after edits") || return :edits
  end
  leave_block(e)
  settle(e, frames) && check(e, "after edits") || return :edits
  haskey(ENV, "PAGE_EDITS_WINDOW") && return nothing   # only what the window shows
  text = join(e.buf.lines, "\n")
  e2, frames2 = open_page(text)
  settle(e2, frames2) && check(e2, "a fresh copy") || return :opened
  K.CALC_ASYNC[] = false
  try
    e3, frames3 = open_page(text)
    settle(e3, frames3) && check(e3, "as printed") || return :printed
  finally
    K.CALC_ASYNC[] = true
  end
  nothing
end

const SORTS = [
  Sort(name="sums", kinds=["sum"]),
  Sort(name="sums and sheets", kinds=["sum", "sheet"]),
  Sort(name="blocks that give names", kinds=["sum", "sheet", "gives", "late"]),
  Sort(name="a block that takes names", kinds=["sum", "sheet", "takes", "late"]),
  Sort(name="names given twice", kinds=["sum", "sheet", "late"], once=false),
  Sort(name="blocks of code", kinds=["sum", "sheet", "result", "result", "late"]),
  Sort(name="blocks of code, and names given twice", kinds=["sum", "sheet", "result", "takes"], once=false),
]
const PAGES = parse(Int, get(ENV, "PAGE_EDITS_PAGES", "8"))
const ONE = get(ENV, "PAGE_EDITS_SEED", "")
const FIRST_LIMIT = 60   # seconds for the first page, as Julia compiles what it needs then
const ONLY = get(ENV, "PAGE_EDITS_SORT", "")   # the name of one kind of page, or "" for all

const was_async = K.CALC_ASYNC[]
try
  K.CALC_ASYNC[] = true
  let (e, frames) = open_page("# First\n\nHere !`apple = 1`.\n\n```sheet\nPear = apple + 1\n```\n")
    @test settle(e, frames; limit=FIRST_LIMIT)
  end
  # The view of a block that's gone stays, so the new block has it: it reads its lines after the run gave it values
  @testset "a block in the place of one that's gone takes the page's values" for wait in (true, false)
    e, frames = open_page("# A\n\n```takes\ntakes = pear\n```\n\nHere !`fig = 3`.\n\nHere !`lime = 7`.\n")
    @test settle(e, frames; limit=FIRST_LIMIT)
    cut!(e, 3, 5)
    wait ? settle(e, frames) : frames(1)
    put!(e, (3, 0), (3, 0), "```takes\ntakes = lime fig\n```\n\n")
    e.buf.caret = e.buf.anchor = (1, 0)
    K.touch!(e)
    @test settle(e, frames)
    @test K.page_values(e)[1]["heft"] == 20 && isempty(wrong_values(e))
  end
  @testset "$(s.name)" for s in filter(s -> ONLY in ("", s.name), SORTS)
    seeds = isempty(ONE) ? (1:PAGES) : [parse(Int, ONE)]
    wrong = filter(x -> x[2] !== nothing, [(seed, try_page(seed, s)) for seed in seeds])
    println(s.name, ": ", length(seeds) - length(wrong), " of ", length(seeds), " pages were right", isempty(wrong) ? "" : ", wrong: $wrong")
    @test isempty(wrong)
  end
finally
  K.CALC_ASYNC[] = was_async
end
