# Pick the tests that run the code that you changed: what `test/hot changed` runs.
#
#     julia --startup-file=no test/pick.jl [file...]
#
#     julia --startup-file=no test/pick.jl page/page_draw.jl:overhang   # the tests that run one definition
#
# Give the files that you changed. With none, it takes every file that git says has changed,
# which includes the work of other sessions in this folder. It prints the tests to run, one to
# a line, and on stderr why it picked them. A change is a top-level definition that's new,
# different or gone since git's last commit. A test runs when:
#
#   - it's one of the files given,
#   - its record (see test/cover.jl) says that it ran a definition that changed,
#   - a definition that changed ran in no test, as a new function, a const or a struct does,
#     and the test's text names it, or the test ran a definition that names it,
#   - nothing above picked a test for a changed Julia file, and the test ran some of that file,
#   - a changed file isn't Julia, and the test's text names the file,
#   - it has no record yet: a test's first run in a worker makes its record.

include("cover.jl")
using .Cover: ROOT, top_level, keys_of, names_in, bare, read_record, record_of

cd(ROOT)
const TESTS = ["test/$f" for f in sort!(readdir("test")) if endswith(f, "_test.jl")]

say(xs...) = println(stderr, xs...)

"The files that git says changed: changed, new or gone since the last commit"
changed_files() = map(readlines(`git status --porcelain=v1 -uall`)) do l
  path = l[4:end]
  occursin(" -> ", path) ? split(path, " -> ")[2] : path
end

"`path` as git names it, from Ladder's folder. A name after it, as in `page.jl:draw`, stays."
in_repo(path) = begin
  m = match(r"^(.*\.jl):([^/]+)$", path)
  m === nothing ? relpath(abspath(path), ROOT) : relpath(abspath(m[1]), ROOT) * ":" * m[2]
end

text_at_head(f) = try read(pipeline(`git show HEAD:$f`, stderr=devnull), String) catch; "" end
text_now(f) = isfile(f) ? read(f, String) : ""

"The keys of the top-level definitions of `f` that are new, different or gone since the last commit"
changed_keys(f) = begin
  old = [bare(ex) => ex for (_, ex) in top_level(text_at_head(f), f)]
  new = [bare(ex) => ex for (_, ex) in top_level(text_now(f), f)]
  olds, news = Set(first.(old)), Set(first.(new))
  keys = Set{String}()
  for (b, ex) in old; b in news || union!(keys, keys_of(ex)) end
  for (b, ex) in new; b in olds || union!(keys, keys_of(ex)) end
  keys
end

"Whether `text` has `name` as a whole word"
has_word(text, name) = begin
  word(c) = isletter(c) || isdigit(c) || c in ('_', '!')
  for r in findall(name, text)
    before = prevind(text, first(r))
    after = nextind(text, last(r))
    (before < 1 || !word(text[before])) && (after > ncodeunits(text) || !word(text[after])) && return true
  end
  false
end

mentions(ex::Symbol, name) = ex === name
mentions(ex::Expr, name) = any(a -> mentions(a, name), ex.args)
mentions(ex::QuoteNode, name) = mentions(ex.value, name)
mentions(_, name) = false

"Each top-level definition of Ladder's own code: its file, its keys and its code"
const everything = Ref{Vector{Tuple{String,Vector{String},Any}}}()
definitions() = isassigned(everything) ? everything[] : (everything[] = [
  (f, keys_of(ex), ex)
  for f in readlines(`git ls-files -co --exclude-standard '*.jl'`) if !endswith(f, "_test.jl") && isfile(f)
  for (_, ex) in (try top_level(read(f, String), f) catch; [] end)])

const records = Dict(t => read_record(record_of(t)) for t in TESTS if isfile(record_of(t)))
"The tests that ran the definition `key` of `file`"
ran(file, key) = [t for (t, r) in records if key in get(r, file, ())]
"The tests that ran any of `file`"
ran(file) = [t for (t, r) in records if haskey(r, file)]

texts = Dict{String,String}()
naming(name) = [t for t in TESTS if has_word(get!(() -> read(t, String), texts, t), name)]

picked = Set{String}()
starred = false
pick!(why, tests) = (union!(picked, tests); say("  ", why, ": ", count_of(tests)))
count_of(tests) = isempty(tests) ? "no test" : length(tests) == 1 ? basename(only(tests)) : "$(length(tests)) tests"

files = isempty(ARGS) ? changed_files() : in_repo.(ARGS)
isempty(files) && say("Nothing changed since the last commit.")
"The runner's own files, which no test runs"
const RUNNER = Set(["test/hot", "test/hot.jl", "test/cover.jl", "test/pick.jl"])

"How long the test at `t` took when it last ran in a worker, from its log"
took(t) = begin
  log = joinpath(ROOT, "test", ".hot", "logs", splitext(basename(t))[1] * ".log")
  m = isfile(log) ? match(r" in ([0-9.]+) s$", last(readlines(log), 1) |> x -> isempty(x) ? "" : only(x)) : nothing
  m === nothing ? 0.0 : parse(Float64, m[1])
end

for f in files
  if startswith(f, "..")
    say("$f is outside Ladder's folder, and no record says which tests run it. Run test/hot all.")
  elseif first(split(f, ':')) in RUNNER
    say("$(first(split(f, ':'))) is the test runner's: no test runs it")
  elseif endswith(f, "_test.jl")
    isfile(f) && pick!(f, [f])
  elseif endswith(f, ".jl") || occursin(".jl:", f)
    changed = if occursin(".jl:", f)
      f, name = split(f, ".jl:")
      f = "$f.jl"
      Set([name])
    else
      try
        changed_keys(f)
      catch e
        pick!("$f doesn't parse, so every test that ran it", ran(f))
        continue
      end
    end
    isempty(changed) && (say("$f: no definition changed"); continue)
    for_file = Set{String}()
    why = String[]
    unnamed = 0
    for key in sort!(collect(changed))
      tests = ran(f, key)
      if startswith(key, '#')
        unnamed += 1
      elseif isempty(tests)
        # It ran in no test: a new function, a const or a struct. What uses it ran.
        name = Symbol(key)
        users = unique((uf, k) for (uf, ks, ex) in definitions() if mentions(ex, name) for k in ks if !(uf == f && k == key))
        tests = union(naming(key), [t for (uf, k) in users for t in ran(uf, k)])
        push!(why, "$key $(length(tests))*")
        global starred = true
      else
        push!(why, "$key $(length(tests))")
      end
      union!(for_file, tests)
    end
    unnamed > 0 && push!(why, "$unnamed unnamed")
    if isempty(for_file)
      say(f, ": no test for ", join(why, ", "))
      pick!("  so every test that ran some of $f", ran(f))
    else
      union!(picked, for_file)
      say(f, ": ", count_of(for_file), " for ", join(why, ", "))
    end
  else
    pick!("the tests that name $(basename(f))", naming(basename(f)))
  end
end
unrecorded = setdiff(TESTS, keys(records))
isempty(unrecorded) || pick!("no record yet", unrecorded)
starred && say("(* ran in no test, so the count is of the tests that name it or run what uses it)")
secs = sum(took, picked, init=0.0)
say("$(length(picked)) of $(length(TESTS)) tests, about $(round(Int, secs / 60)) of $(round(Int, sum(took, TESTS, init=0.0) / 60)) minutes of test time")
foreach(println, sort!(collect(picked)))
