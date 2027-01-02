# Tests of app/learned.jl: what Julia compiled in one run of the app is ready in the next.
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/learned_test.jl`.

using Kip
import SHA, TOML
const EXT_CACHE_LOCK = ReentrantLock()   # of app/ext_cache.jl
include("../app/learned.jl")
using Test

line(ms, sig) = "#=  $ms ms =# precompile(Tuple{$sig})\n"
const nobody = 999999   # no process has this id

@testset "a line of Julia's file" begin
  @test traced(chomp(line("12.5", "typeof(Base.sort), Array{Int64, 1}"))) == (12.5, "precompile(Tuple{typeof(Base.sort), Array{Int64, 1}})")
  @test traced(chomp(line("0.4", "typeof(Base.sort), Array{Int64, 1}"))) === nothing             # quick to compile
  @test traced(chomp(line("90.0", "typeof(Main.f), Int64"))) === nothing                          # the code of a page
  @test traced("precompile(Tuple{typeof(Base.sort)})") === nothing
  @test traced("") === nothing
  # An extension's package has another name after each change of its code
  @test traced(chomp(line("5.0", "typeof(LadExt_FEA_74e31d03.M_2.f), LadExt_FEA_74e31d03.M_2.T")))[2] ==
    "precompile(Tuple{typeof(LadExt_FEA.M_2.f), LadExt_FEA.M_2.T})"
end

@testset "what apps that have quit wrote is learned once" begin
  root = mktempdir()
  write(joinpath(root, "seen-$nobody.txt"), line("3.0", "typeof(Base.a)") * line("7.0", "typeof(Base.b)") * line("0.1", "typeof(Base.c)"))
  write(joinpath(root, "seen-$(getpid()).txt"), line("50.0", "typeof(Base.d)"))
  learn_traces!(root)
  @test learned_methods(root) == Dict("precompile(Tuple{typeof(Base.a)})" => 3.0, "precompile(Tuple{typeof(Base.b)})" => 7.0)
  @test readdir(root) == ["methods.txt", "seen-$(getpid()).txt"]     # the app that still runs keeps its file
  @test startswith(read(joinpath(root, "methods.txt"), String), "7.0\t")
  @test unpacked_time(root, "none") == 10.0
  mkpath(joinpath(root, "pkgs", "P", "src"))
  write(joinpath(root, "pkgs", "P", "src", "methods.txt"), "precompile(Tuple{typeof(Base.b)})")
  @test unpacked_time(root, "P") == 3.0
  # Only the slowest are kept
  keep_methods!(root, Dict("m$k" => Float64(k) for k in 1:LEARN_MOST+5))
  @test length(learned_methods(root)) == LEARN_MOST
  @test !haskey(learned_methods(root), "m5") && haskey(learned_methods(root), "m6")
end

@testset "of a method that was made as the app ran, what it calls is learned" begin
  root = mktempdir()
  made = @eval module MadeAsItRan
    show_it(x) = (sprint(show, (x, x)); nothing)
    over(x) = show_it(x)
  end
  reader = reader_module()
  read_line(line) = Base.invokelatest(called_lines, line, reader)
  Core.eval(Base.invokelatest(getglobal, reader, :Names), :(const Made = $made))
  found = read_line("precompile(Tuple{typeof(Made.over), Tuple{Int8, Char}})")
  @test !isempty(found) && !any(contains("MadeAsItRan"), found)      # through both, down to a method of Base
  @test all(line -> Core.eval(Module(:Fresh), Meta.parse(line)) === true, found)
  @test isempty(read_line("precompile(Tuple{typeof(Base.sort), Array{Int64, 1}})"))   # a package can hold this one itself
  @test isempty(read_line("precompile(Tuple{typeof(Base.no_such_function_here), Int64})"))
  # A name that isn't a plain word can be read again
  slash = Core.eval(Module(Symbol("a/b")), :(struct Plain end; Plain))
  @test written(Tuple{typeof(sort),slash}) == "Tuple{typeof(Base.sort), var\"a/b\".Plain}"
  # A method that a package can hold brings nothing else
  write(joinpath(root, "seen-$nobody.txt"), line("30.0", "typeof(Base.sort), Array{Int64, 1}"))
  learn_traces!(root)
  @test collect(keys(learned_methods(root))) == ["precompile(Tuple{typeof(Base.sort), Array{Int64, 1}})"]
end

@testset "Julia writes what it compiles in a run" begin
  root = mktempdir()
  code = """
  import SHA, TOML; const EXT_CACHE_LOCK = ReentrantLock(); include($(repr(abspath(joinpath(@__DIR__, "../app/learned.jl")))))
  trace_compiles!($(repr(root))) || exit(1)
  slow(x) = (sort!([(string(k), Float32(x)) for k in 1:3]; by=last); sprint(show, Dict((Int8(k), Float16(x)) => (UInt16(k), 'a') for k in 1:3)))
  Base.invokelatest(slow, 1)
  """
  @test success(`$(Base.julia_cmd()) --startup-file=no -e $code`)
  file = joinpath(root, only(readdir(root)))
  @test occursin("sort!", read(file, String))
  learn_traces!(root)
  @test !isempty(learned_methods(root))
end

@testset "a package of what's learned" begin
  root, exts = mktempdir(), Base.PkgId[]
  @test !load_learned!(root, "one", exts, root)
  @test !learn!(root, "one", exts, root)                               # nothing is learned yet
  sig = "precompile(Tuple{typeof(Base.sort!), Array{Tuple{Char, UInt16, Float16}, 1}})"
  letter = "precompile(Tuple{typeof(Base.string), Base.Val{Char(0x61000000)}})"
  gone = "precompile(Tuple{typeof(Base.no_such_function_here), Int64})"
  off = "precompile(Tuple{typeof(LadExt_Other.f), Int64})"
  keep_methods!(root, Dict(sig => 300.0, letter => 5.0, gone => 9.0, off => 2.0))
  @test learn!(root, "one", exts, root)
  made = learned_package(root)
  @test made["stamp"] == "one" && startswith(made["name"], "LadLearned_")
  # What can't be compiled counts for nothing, and is tried again with the next package
  @test learned_methods(root) == Dict(sig => 300.0, letter => 5.0, gone => 0.0, off => 0.0)
  write(joinpath(root, "seen-$nobody.txt"), "#= 900.0 ms =# $gone\n#= 900.0 ms =# $sig\n")
  @test !learn!(root, "one", exts, root)                               # it knows all of it now
  @test !load_learned!(root, "two", exts, root)                        # another build of the app
  @test !load_learned!(root, "one", [Base.PkgId(Base.UUID(1), "LadExt_X_00000000")], root)
  paths = copy(LOAD_PATH), copy(DEPOT_PATH)
  @test load_learned!(root, "one", exts, root)
  @test haskey(Base.loaded_modules, learned_id(made["name"]))
  @test (LOAD_PATH, DEPOT_PATH) == paths
  @test !isfile(joinpath(root, "loading"))
  @test load_learned!(root, "one", exts, root)                         # it's in use already
  compiled = @elapsed precompile(sort!, (Vector{Tuple{Char,UInt16,Float16}},))
  @test compiled < 0.05
  # Another build of the app compiles it again, and the old package goes
  @test learn!(root, "two", exts, root)
  @test readdir(joinpath(root, "pkgs")) == [learned_package(root)["name"]] != [made["name"]]
end

@testset "a package that killed the app isn't loaded again" begin
  root = mktempdir()
  open(io -> TOML.print(io, Dict("name" => "LadLearned_00000000", "stamp" => "one", "extensions" => String[])), joinpath(root, "package.toml"), "w")
  touch(joinpath(root, "loading"))
  @test !load_learned!(root, "one", Base.PkgId[], root)
  @test isempty(readdir(root))
  # A package whose files are gone does no harm
  open(io -> TOML.print(io, Dict("name" => "LadLearned_00000000", "stamp" => "one", "extensions" => String[])), joinpath(root, "package.toml"), "w")
  @test !load_learned!(root, "one", Base.PkgId[], root)
  @test !isfile(joinpath(root, "loading"))
end
