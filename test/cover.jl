# What each test runs of Ladder's code, so that `test/hot changed` can pick the tests that run
# the code that you changed (test/pick.jl).
#
# `test/hot` starts each worker with Julia's line counts on for the files in Ladder's folder.
# Before a test the worker sets the counts to zero, and after it the worker reads them and
# writes `test/.hot/cover/<test>.txt`: a line for each file of Ladder's that the test ran, with
# the name of each top-level definition in it that ran, like `draw` or `Editor`. Code that
# defines no name, like `add_command!("Save") do e ... end`, goes by a hash of its text.
# Names and hashes outlast a change of line numbers, which a record of lines would not.
#
# Plain Julia only, no Kip: test/pick.jl uses this file in a process of its own.
module Cover

const ROOT = dirname(@__DIR__)
const COVER = joinpath(@__DIR__, ".hot", "cover")

"The files of test/ whose own lines don't count: the runner's"
const RUNNER = Set(joinpath(@__DIR__, f) for f in ("hot.jl", "cover.jl", "put_back.jl", "pick.jl"))

"The names that `ex`, a top-level expression, defines"
names_in(ex) = begin
  names = Set{String}()
  name(x) =
    if x isa Symbol
      push!(names, String(x))
    elseif x isa QuoteNode
      name(x.value)
    elseif Meta.isexpr(x, :.)
      name(x.args[end])
    elseif Meta.isexpr(x, :tuple)
      foreach(name, x.args)
    elseif Meta.isexpr(x, (:call, :where, :(::), :curly, :<:)) && !isempty(x.args)
      name(x.args[1])
    end
  if Meta.isexpr(ex, (:function, :(=), :abstract, :primitive))
    name(ex.args[1])
  elseif Meta.isexpr(ex, :macro)
    Meta.isexpr(ex.args[1], :call) && push!(names, "@" * String(ex.args[1].args[1]))
  elseif Meta.isexpr(ex, :struct)
    name(ex.args[2])
  elseif Meta.isexpr(ex, (:const, :global))
    foreach(a -> union!(names, names_in(a)), ex.args)
  elseif Meta.isexpr(ex, :macrocall)
    # Docstrings, @inline, @kwdef and the like wrap a definition
    foreach(a -> a isa Expr && union!(names, names_in(a)), ex.args[3:end])
  end
  names
end

"`ex` without its line numbers, so that code that only moved is the same"
bare(ex::Expr) =
  ex.head == :macrocall ? Expr(:macrocall, ex.args[1], nothing, map(bare, ex.args[3:end])...) :
                          Expr(ex.head, (bare(a) for a in ex.args if !(a isa LineNumberNode))...)
bare(x) = x

"The keys of `ex`: the names it defines, or for code that defines none, a hash of its text"
keys_of(ex) = begin
  names = names_in(ex)
  isempty(names) ? ["#" * string(Base._crc32c(string(bare(ex))), base=36)] : sort!(collect(names))
end

"Each top-level expression of `text`, with its first line"
top_level(text, path="none") = begin
  out = Tuple{Int,Any}[]
  line = 1
  for ex in Meta.parseall(text, filename=path).args
    if ex isa LineNumberNode
      line = ex.line
    else
      Meta.isexpr(ex, (:error, :incomplete)) && error("$path doesn't parse")
      push!(out, (line, ex))
    end
  end
  out
end

"The first line of each top-level expression of the file at `path`, and its keys"
const spans = Dict{String,Tuple{Float64,Vector{Int},Vector{Vector{String}}}}()
spans_of(path) = begin
  t = mtime(path)
  haskey(spans, path) && spans[path][1] == t && return spans[path]
  exprs = top_level(read(path, String), path)
  spans[path] = (t, first.(exprs), [keys_of(ex) for (_, ex) in exprs])
end

"The keys of the top-level expressions of `path` that hold `lines`"
keys_at(path, lines) = begin
  _, starts, keys = spans_of(path)
  out = Set{String}()
  for l in lines
    i = searchsortedlast(starts, l)
    i > 0 && union!(out, keys[i])
  end
  out
end

counting() = Base.JLOptions().code_coverage != 0

"Set Julia's line counts to zero, before a test"
cover_start!() = counting() && ccall(:jl_clear_coverage_data, Cvoid, ())

"The lines of each of Ladder's files that ran since `cover_start!()`"
lines_run() = begin
  info = tempname() * ".info"
  ccall(:jl_write_coverage_data, Cvoid, (Cstring,), info)
  ran = Dict{String,Vector{Int}}()
  file = ""
  for l in eachline(info)
    if startswith(l, "SF:")
      file = normpath(l[4:end])
    elseif startswith(l, "DA:")
      line, n = split(l[4:end], ',')
      n == "0" || push!(get!(Vector{Int}, ran, file), parse(Int, line))
    end
  end
  rm(info, force=true)
  ran
end

"The file in `COVER` that says what the test at `test` ran"
record_of(test) = joinpath(COVER, splitext(basename(test))[1] * ".txt")

"Each file of the record at `path`, with the keys that ran in it"
read_record(path) = begin
  out = Dict{String,Set{String}}()
  for l in eachline(path)
    parts = split(l, '\t')
    out[parts[1]] = Set{String}(parts[2:end])
  end
  out
end

"""
Write what the test at `test` ran since `cover_start!()`. When it failed, it may have stopped
early, so what it ran goes in with what the record already says.
"""
cover_save!(test, passed) = begin
  counting() || return
  ran = Dict{String,Set{String}}()
  for (file, lines) in lines_run()
    rel = relpath(file, ROOT)
    (startswith(rel, "..") || file in RUNNER || endswith(file, "_test.jl") || !isfile(file)) && continue
    keys = try keys_at(file, lines) catch; continue end
    isempty(keys) || (ran[rel] = keys)
  end
  dest = record_of(test)
  if !passed && isfile(dest)
    for (rel, keys) in read_record(dest)
      union!(get!(Set{String}, ran, rel), keys)
    end
  end
  mkpath(COVER)
  tmp = "$dest.$(getpid())"
  write(tmp, join(("$rel\t" * join(sort!(collect(keys)), '\t') for (rel, keys) in sort!(collect(ran), by=first)), '\n'))
  mv(tmp, dest, force=true)
end

end
