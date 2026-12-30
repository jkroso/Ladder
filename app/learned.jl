# Learned code: machine code for what Julia had to compile while you used the app.
#
# The app's image and the caches of the extensions hold machine code for what their builds ran. The rest Julia compiles
# when it's first used, on the thread that draws the window, so the window stops: a page with a few `fea`, `beam` and
# `pressbrake` blocks stopped for 3 s in all, each time the app was opened. An app can't know at its build which blocks
# you use, or with which values. So it learns:
#
#   1. While the app runs, Julia writes each method that it compiles, and how long that took, in `seen-<process>.txt`.
#   2. The next start adds the slow ones to `methods.txt`, and compiles them in the background into a package of their own.
#   3. Each start after that loads the package with the extensions, so none of those methods is compiled again.
#
# It's all in the `learned` folder in the app's folder of Application Support, and never leaves the Mac: a method's name
# can hold the names of your sheets. The package is for one build of the app with its extensions as they are. After an
# update of either, the next start compiles it again from `methods.txt`. Deleting the folder is safe.

const LEARN_LEAST = 1.0     # how many ms a method took to compile, at least, to be learned: these are 95% of the time
const LEARN_MOST = 4000     # how many methods are kept: the slowest
const LEARN_ENOUGH = 200.0  # how many ms of new methods make it worth compiling the package again
const TRACE_FILE = Ref("")  # Julia reads the path from here for as long as the app runs

"Have Julia write each method that it compiles from now on, and the time that it took, into a new file in `root`"
trace_compiles!(root::AbstractString) = begin
  file = joinpath(root, "seen-$(getpid()).txt")
  # Julia throws an error from its compiler when it can't open the file
  try mkpath(root); write(file, "") catch; return false end
  TRACE_FILE[] = file
  options = Ptr{UInt8}(cglobal(:jl_options, Base.JLOptions))
  at(name) = options + fieldoffset(Base.JLOptions, Base.fieldindex(Base.JLOptions, name))
  unsafe_store!(Ptr{Int8}(at(:trace_compile_timing)), Int8(1))
  unsafe_store!(Ptr{Ptr{UInt8}}(at(:trace_compile)), pointer(TRACE_FILE[]))
  true
end

"The time in ms and the method that a line of Julia's file says, or nothing for a line that isn't worth learning"
traced(line::AbstractString) = begin   # LadExt_FEA stands for LadExt_FEA_74e31d03, whose name changes with its code
  m = match(r"^#=\s*([\d.]+) ms =#\s*(precompile\(Tuple\{.*\}\))", line)
  m === nothing && return nothing
  took = parse(Float64, m[1])
  took < LEARN_LEAST || occursin("Main.", m[2]) ? nothing : (took, without_hash(m[2]))
end

"`text` with the name of each extension's package less the letters that change with its code"
without_hash(text::AbstractString) = replace(text, r"\b(LadExt_\w+?)_[0-9a-f]{8}\b" => s"\1")

"The methods that `root` has learned, each with the time that it took to compile"
learned_methods(root::AbstractString) = begin
  file, out = joinpath(root, "methods.txt"), Dict{String,Float64}()
  isfile(file) || return out
  for line in eachline(file)
    parts = split(line, '\t'; limit=2)
    took = length(parts) == 2 ? tryparse(Float64, parts[1]) : nothing
    took === nothing || (out[parts[2]] = took)
  end
  out
end

"Write `methods` as what `root` has learned, the slowest first"
keep_methods!(root::AbstractString, methods) = begin
  rows = first(sort!(collect(methods), by=x -> (-x[2], x[1])), LEARN_MOST)
  file = joinpath(root, "methods.txt")
  write(file * ".new", join("$(took)\t$(method)\n" for (method, took) in rows))
  mv(file * ".new", file; force=true)
end

running(pid::Integer) = ccall(:uv_kill, Cint, (Cint, Cint), pid, 0) == 0

# Reads a method as Julia writes it. Each package has its name in `Names`, and an extension has it without the letters
# that change with its code. Julia writes a value in a type as T(field=value), and a letter by its bits. Neither is a
# call that works, so `readable` puts what does in its place.
const READER = raw"""
module Names end
for (id, m) in collect(Base.loaded_modules)
  name = Symbol(replace(id.name, r"^(LadExt_\w+?)_[0-9a-f]{8}$" => s"\1"))
  try isdefined(Names, name) || Core.eval(Names, Expr(:const, Expr(:(=), name, m))) catch end
end
readable(x) = x
readable(x::Expr) = begin
  args = Any[readable(a) for a in x.args]
  x.head === :call && args[1] === :Char && return :(reinterpret(Char, $(args[2])))
  x.head === :call && length(args) > 1 && all(a -> a isa Expr && a.head === :kw, args[2:end]) && return Expr(:new, args[1], (a.args[2] for a in args[2:end])...)
  Expr(x.head, args...)
end
"""

reader_module() = (m = Module(:Reader); include_string(m, READER); m)

"True when a package or the app's image holds the method. False for one that was made as the app ran."
in_image(m::Method) = ccall(:jl_object_in_image, UInt8, (Any,), m) != 0

"The type `T` in the words that Julia uses in the file of `trace_compiles!`, where each name can be read again"
written(@nospecialize(T)) = mktemp() do file, io
  ccall(:jl_static_show, Csize_t, (Ptr{Cvoid}, Any), io, T)
  close(io)
  read(file, String)
end

"""
Add to `out` what the method for the arguments `T` calls, when that method was made as the app ran. An extension makes
some as it starts, like `prepare_block!(e, v::FeaView) = (solve!(v, e); v)`. No package holds such a method, so its own
code can't be learned. The code of what it calls can, and that's what takes the time.
"""
calls!(out::Vector{String}, @nospecialize(T), deep::Int=3) = begin
  (deep == 0 || in_image(which(T))) && return out
  for (code, _) in Base.code_typed_by_type(T), x in code.code
    x isa Expr && x.head === :(=) && (x = x.args[2])
    x isa Expr && x.head === :invoke || continue
    called = x.args[1] isa Core.CodeInstance ? x.args[1].def : x.args[1]
    called isa Core.MethodInstance && called.def isa Method || continue
    in_image(called.def) ? push!(out, without_hash(written(called.specTypes))) : calls!(out, called.specTypes, deep - 1)
  end
  out
end

"What the method that `line` says calls, as lines like it: see `calls!`. Empty when the app doesn't have the method."
called_lines(line::AbstractString, reader::Module) = try
  T = Core.eval(reader.Names, reader.readable(Meta.parse(line)).args[2])
  ["precompile($called)" for called in calls!(String[], T)]
catch
  String[]
end

"Add what the apps that have quit wrote to what `root` has learned"
learn_traces!(root::AbstractString) = begin
  isdir(root) || return nothing
  methods = learned_methods(root)
  before = length(methods)
  reader = nothing
  for name in readdir(root)
    m = match(r"^seen-(\d+)\.txt$", name)
    (m === nothing || running(parse(Int, m[1]))) && continue
    file = joinpath(root, name)
    for line in eachline(file)
      found = traced(line)
      (found === nothing || haskey(methods, found[2])) && continue
      methods[found[2]] = found[1]
      reader === nothing && (reader = reader_module())
      foreach(called -> get!(methods, called, found[1]), Base.invokelatest(called_lines, found[2], reader))
    end
    rm(file; force=true)
  end
  length(methods) > before && keep_methods!(root, methods)
  nothing
end

"How many ms the methods that `root` has learned took to compile, without the ones that the package `name` was made from"
unpacked_time(root::AbstractString, name::AbstractString) = begin
  file = joinpath(root, "pkgs", name, "src", "methods.txt")
  packed = isfile(file) ? Set(eachline(file)) : Set{String}()
  sum((took for (method, took) in learned_methods(root) if !(method in packed)); init=0.0)
end

"What the package in `root` was compiled for, and its name, or nothing when there's none"
learned_package(root::AbstractString) = begin
  file = joinpath(root, "package.toml")
  isfile(file) || return nothing
  try TOML.parsefile(file) catch; nothing end
end

learned_id(name) = Base.PkgId(Base.UUID(first(reinterpret(UInt128, SHA.sha256("learned:" * name)[1:16]))), name)

"Run `f` while Julia also finds packages in `folders`, and compiled ones in `depots`"
with_packages(f, folders, depots) = @lock EXT_CACHE_LOCK begin
  prepend!(LOAD_PATH, folders); prepend!(DEPOT_PATH, depots)
  try f() finally
    filter!(!in(folders), LOAD_PATH); filter!(!in(depots), DEPOT_PATH)
  end
end

learned_folders(root, name, ext_root, exts) = [joinpath(root, "pkgs", name); [joinpath(ext_root, "pkgs", x.name) for x in exts]]
learned_depots(root, ext_root) = [joinpath(root, "depot"), joinpath(ext_root, "depot")]

"""
Load the package of `root`, when it was compiled for this build of the app,
`stamp`, and for the packages `exts` of its extensions, which are in
`ext_root`. True when its code is in use.

A file marks that it's loading. When the file is there at the start, the app
died as it loaded the package before, so the package isn't used again.
"""
load_learned!(root::AbstractString, stamp::AbstractString, exts, ext_root::AbstractString) = begin
  made = learned_package(root)
  made === nothing && return false
  mark = joinpath(root, "loading")
  if isfile(mark)
    foreach(f -> rm(joinpath(root, f); force=true), ("loading", "package.toml"))
    return false
  end
  (made["stamp"] == stamp && made["extensions"] == sort!([x.name for x in exts])) || return false
  id = learned_id(made["name"])
  haskey(Base.loaded_modules, id) && return true
  touch(mark)
  try
    with_packages(() -> Base.require(id), learned_folders(root, id.name, ext_root, exts), learned_depots(root, ext_root))
    true
  catch
    false
  finally
    rm(mark; force=true)
  end
end

"The file of a package that compiles each line of `methods.txt` beside it, and writes the ones that it can't into `failed.txt`"
learned_source(name, exts) = """
module $name
$(join("Base.require(Base.PkgId(Base.UUID(\"$(x.uuid)\"), \"$(x.name)\"))\n" for x in exts))
$READER
let failed = String[]
  ccall(:jl_tag_newly_inferred_enable, Cvoid, ())
  for line in eachline(joinpath(@__DIR__, "methods.txt"))
    done = try Core.eval(Names, readable(Meta.parse(line))) === true catch; false end
    done || push!(failed, line)
  end
  ccall(:jl_tag_newly_inferred_disable, Cvoid, ())
  write(joinpath(@__DIR__, "failed.txt"), join(failed, "\\n"))
end
end
"""

"Compile what `root` has learned into a package for the app `stamp` with the extensions `exts`. True when it's there."
build_learned!(root::AbstractString, stamp::AbstractString, exts, ext_root::AbstractString) = begin
  methods = learned_methods(root)
  isempty(methods) && return false
  names = sort!([x.name for x in exts])
  id = learned_id("LadLearned_" * bytes2hex(SHA.sha256(join([stamp; names; sort!(collect(keys(methods)))], "\0")))[1:8])
  dir = joinpath(root, "pkgs", id.name)
  mkpath(joinpath(dir, "src"))
  write(joinpath(dir, "Project.toml"), "name = \"$(id.name)\"\nuuid = \"$(id.uuid)\"\nversion = \"0.1.0\"\n\n[deps]\n" * join("$(x.name) = \"$(x.uuid)\"\n" for x in exts))
  write(joinpath(dir, "src", "methods.txt"), join(sort!(collect(keys(methods)), by=k -> -methods[k]), "\n"))
  source = joinpath(dir, "src", id.name * ".jl")
  write(source, learned_source(id.name, exts))
  mkpath(joinpath(root, "depot"))
  made = try
    with_packages(() -> Kip.compilecache(id, source, IOBuffer()), learned_folders(root, id.name, ext_root, exts), learned_depots(root, ext_root))
  catch err
    err
  end
  made isa Exception && (rm(dir; recursive=true, force=true); return false)
  # A method that can't be compiled here counts for nothing from now on, so it doesn't have the package made again. It's
  # of a package that only a page of yours loads, or of an extension that's off, or it's gone from the code.
  failed = joinpath(dir, "src", "failed.txt")
  if isfile(failed)
    foreach(line -> haskey(methods, line) && (methods[line] = 0.0), eachline(failed))
    keep_methods!(root, methods)
  end
  open(io -> TOML.print(io, Dict("name" => id.name, "stamp" => stamp, "extensions" => names)), joinpath(root, "package.toml"), "w")
  drop_old_learned!(root, id.name)
  true
end

"Delete each package of `root` but `name`"
drop_old_learned!(root::AbstractString, name::AbstractString) = begin
  for dir in (joinpath(root, "pkgs"), joinpath(root, "depot", "compiled", "v$(VERSION.major).$(VERSION.minor)"))
    isdir(dir) || continue
    for old in readdir(dir)
      startswith(old, "LadLearned_") && old != name && try rm(joinpath(dir, old); recursive=true, force=true) catch end
    end
  end
end

"""
Learn from the apps that ran before, once this one has started: compile the
package again when they compiled much that's new, or when it's for another
build of the app or other extensions. Gives true when there's a new one.
"""
learn!(root::AbstractString, stamp::AbstractString, exts, ext_root::AbstractString) = begin
  learn_traces!(root)
  made = learned_package(root)
  fits = made !== nothing && made["stamp"] == stamp && made["extensions"] == sort!([x.name for x in exts])
  fits && unpacked_time(root, made["name"]) < LEARN_ENOUGH && return false
  build_learned!(root, stamp, exts, ext_root)
end
