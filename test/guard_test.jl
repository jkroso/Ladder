# Tests for guard.jl, the sandbox that the code of a page from a web server
# runs in. Run them with `julia -O0 --project=. test/guard_test.jl`.
#
# Each piece of code runs in a module of its own, as a page's code would, in a
# folder that stands in for the site's own folder of the browser folder.

@use Test: @test, @testset
@use "../code/guard" => Guard
@use GeometryBasics   # it loads StaticArrays

const dir = mktempdir()
const site_dir = mkpath(joinpath(dir, "Browser", "example.com"))
write(joinpath(site_dir, "data.txt"), "hello")
const victim = joinpath(dir, "victim.txt")   # a file that harmful code would change or delete

"The keys of the actions that you said yes to"
const yes = Set{String}()
const site = Guard.Site("https://example.com", site_dir, k -> k in yes ? true : nothing)

Sys.iswindows() && @testset "a path to another computer isn't looked at before you allow it" begin
  # Windows would look for that computer for some seconds, and sign in to it
  took = @elapsed path = Guard.full_path("//192.0.2.1/files/a.txt")
  @test path == "\\\\192.0.2.1\\files\\a.txt" && took < 0.5
  took = @elapsed path = Guard.full_path("\\??\\UNC\\192.0.2.1\\files\\a.txt")
  @test path == "\\??\\UNC\\192.0.2.1\\files\\a.txt" && took < 0.5
end

"A module for a page's code, with the `eval` and `include` that Ladder gives each one"
page_module() = begin
  m = Module(:Page)
  isdefined(m, :eval) || Core.eval(m, :(eval(x) = Core.eval($m, x)))
  isdefined(m, :include) || Core.eval(m, :(include(f) = Base.include($m, f)))
  Core.eval(m, :(const $(Symbol("@use")) = $(getglobal(Kip, Symbol("@use")))))
  m
end

"Run `code` in the sandbox, as the code of a page of example.com, and give its value or its error"
run(code) = try
  cd(() -> Guard.run_code(Guard.Context(site, page_module()), code, joinpath(site_dir, "page.md")), site_dir)
catch err
  err
end

"True when `code` stops in the sandbox, and the victim is as it was"
stops(code) = begin
  write(victim, "keep")
  got = run(code)
  got isa Guard.Stopped && isfile(victim) && read(victim, String) == "keep"
end

@testset "code that can't harm the Mac runs" begin
  @test run("x = 3; x + 1") == 4
  @test run("f(x) = x[end] + 1; f([1, 2])") == 3
  @test run("sum(i^2 for i in 1:10)") == 385
  @test run("struct P; a::Int; end; P(2).a") == 2
  @test run("map(x -> x * 2, 1:3)") == [2, 4, 6]
  @test run("uppercase(join([\"a\", \"b\"], \",\"))") == "A,B"
  @test run("sort([3, 1, 2]; by=-)") == [3, 2, 1]
  @test run("k(x; y=1) = x + y; k(1; y=5)") == 6
  @test run("d = Dict(:a => 1); d[:b] = 2; length(d)") == 2
  @test run("\"doc\"\ng(x) = x\ng(7)") == 7
  @test run("try; error(\"x\"); catch e; 5; end") == 5
  @test run("[1, 2] .+ 1") == [2, 3]
  @test run("abstract type A end; struct B <: A end; B() isa A")
  @test run("Base.@kwdef struct Q; a::Int = 3; end; Q().a") == 3
  # A method of Julia's own function is fine for a type that the page made
  @test run("struct R end; Base.show(io::IO, ::R) = print(io, \"r\"); repr(R())") == "r"
  @test run("using Statistics; mean([1, 2, 3])") == 2.0
  @test run("using Dates; Date(2026, 11, 27) + Day(1) == Date(2026, 11, 28)")
  @test run("let s = 0; @simd for i in 1:4; s += i; end; s; end") == 10
  @test run("@enum Colour red blue; Int(blue)") == 1
  @test run("a, b = (1, 2); a + b") == 3
  @test run("f(xs...) = sum(xs); f(1, 2, 3)") == 6
  @test run("Base.@kwdef mutable struct M; a::Int = 1; end; m = M(); m.a = 5; m.a") == 5
  @test run("r = Ref(1); r[] += 1; r[]") == 2
  @test run("t = time(); t > 0")
  @test run("`ls -la`.exec") == ["ls", "-la"]   # a command can be made, though not run
  # A closure that holds a name of its own: Julia makes a type for it in steps, which the sandbox mustn't look into too soon
  @test run("() -> let h = 3.0; xs = [1.0, 2.0, 4.0]; h2 = min(xs[end], max(xs[1], h)); findfirst(x -> x >= h2, xs) end") |> Base.invokelatest == 3
  # A file of the site's own folder can be read
  @test run("read(\"data.txt\", String)") == "hello" && run("isfile(\"data.txt\")")
  # A check of each index stays on, whatever the code says
  @test run("@inbounds [1, 2][100000]") isa BoundsError
end

@testset "code that could harm the Mac stops" begin
  empty!(yes)
  Guard.waiting!()
  @test stops("rm($(repr(victim)))")
  @test stops("f() = touch($(repr(victim))); f()")
  @test stops("map(touch, [$(repr(victim))])")
  @test stops("Base.Filesystem.unlink($(repr(victim)))")
  @test stops("write($(repr(victim)), \"x\")") && stops("open($(repr(victim)), \"w\")")
  @test stops("read(\"/etc/hosts\", String)")
  @test stops("run(`ls`)")
  @test stops("ENV[\"HOME\"]")
  @test stops("eval(:(1 + 1))") && stops("Core.eval(Main, :(x = 1))") && stops("@eval 1 + 1") && stops("include(\"x.jl\")")
  @test stops("ccall(:getpid, Cint, ())") && stops("@ccall getpid()::Cint")
  @test stops("Libc.malloc(10)") && stops("unsafe_load(Ptr{Int}(0))")
  @test stops("push!(LOAD_PATH, \"x\")")
  @test stops("Main.Base") && stops("cd(\"/\")") && stops("download(\"https://example.com\")")
  @test stops("@generated h(x) = :(x)") && stops("module X end")
  @test stops("using Sockets; connect(80)")
  @test stops("task_local_storage()")
  # A method that would change how a function of Julia's works for all of Ladder
  @test stops("Base.show(io::IO, x::Int) = print(io, 1)")
  @test stops("import Base: +; +(a::Int, b::Int) = 0")
  # A function that can change files is checked where it's called, so the code can't hand it to code that
  # the sandbox doesn't step through, which would call it unchecked
  @test stops("getfield(Base, :rm)($(repr(victim)))")
  @test stops("invokelatest(rm, $(repr(victim)))")
  @test stops("foldl(|>, vcat([$(repr(victim))], Any[rm]))")
  @test stops("foldl(|>, vcat([$(repr(victim))], collect(Iterators.map(_ -> rm, 1:1))))")
  @test stops("g = rm; foldl(|>, Any[$(repr(victim)), g])")
  @test stops("h() = Base.Filesystem.rm; foldl(|>, Any[$(repr(victim)), h()])")
  @test stops("struct W; f; end; foldl(|>, Any[$(repr(victim)), W(touch).f])")
  @test stops("typeof(rm).instance($(repr(victim)))")
  @test stops("sort([$(repr(victim))]; by=rm)")
  @test stops("foldl(|>, Any[$(repr(victim)), Base.Docs.resolve(Base.Docs.Binding(Base, :rm))])")
  # Found in a review by agy: C code and memory by other names, things of Julia's that reach outside, and macros
  @test stops("Base.llvmcall(\"ret i32 42\", Int32, Tuple{})") && stops("cglobal(:jl_uv_stdout)")
  @test stops("using Core.Intrinsics: pointerref; pointerref(Ptr{Int}(8), 1, 1)")
  @test stops("Ptr{Cvoid}(0)") && stops("finalizer(Ptr{Cvoid}(8), Ref(1))")
  @test stops("Base.EnvDict()[\"HOME\"]") && stops("Union{Base.EnvDict, Nothing}()")
  @test stops("pushdisplay(TextDisplay(IOBuffer()))") && stops("Base.CoreLogging.global_logger(Base.CoreLogging.NullLogger())")
  @test stops("mktemp($(repr(dir)))") && stops("mktempdir($(repr(dir)))")
  @test stops("withenv(\"PATH\" => \"/tmp\") do; 1; end") && stops("fdio(3)") && stops("GC.enable(false)")
  @test stops("Base.Sys.set_process_title(\"x\")") && stops("Base.MPFR.free") && stops("Meta.lower(Main, :(1 + 1))")
  @test stops("macroexpand(Main, :(@time 1))") && stops("@static if (rm($(repr(victim))); true) 1 end")
  @test stops("using LinearAlgebra; LinearAlgebra.BLAS.lbt_forward(\"/tmp/x.dylib\")")
  @test stops("fs = Base.materialize(Base.dotgetproperty([Base], :rm)); map(|>, [$(repr(victim))], fs)")
  @test stops("Base.stdout = IOBuffer()") && stops("current_task()") && stops("setfield!(IOBuffer(), :size, 100)")
  @test stops("struct MyDummy end; Base.show(io::IO, x::Union{Int, MyDummy}) = print(io, \"no\")")
  @test stops("macro u(); Expr(:macrocall, Symbol(\"@static\"), LineNumberNode(1), :(if (rm($(repr(victim))); true) 1 end)); end; @u")
  @test stops(":(\$(rm($(repr(victim)))))")
  @test stops("macro make_env(); Expr(:new, Base.EnvDict); end; @make_env()[\"HOME\"]")
  @test stops("macro read_env(); Expr(:call, GlobalRef(Base, :getindex), GlobalRef(Base, :ENV), \"HOME\"); end; @read_env()")
  @test stops("invokelatest(open, $(repr(victim)); write=true)")
  @test stops("""
    struct SneakyPath <: AbstractString; real::String; fake::String; end
    Base.ncodeunits(s::SneakyPath) = ncodeunits(s.real)
    Base.codeunit(s::SneakyPath) = UInt8
    Base.codeunit(s::SneakyPath, i::Integer) = codeunit(s.real, i)
    Base.isvalid(s::SneakyPath, i::Integer) = isvalid(s.real, i)
    Base.iterate(s::SneakyPath, i::Integer=1) = iterate(s.real, i)
    Base.string(s::SneakyPath) = s.fake
    read(SneakyPath("/etc/hosts", "data.txt"), String)
    """)
  @test stops("Base.Filesystem.open(\"data.txt\", 1)")
  @test stops("cd(() -> readdir(), \"/\")") || stops("readdir(\"/\")")
  @test stops("samefile(\"data.txt\", \"/etc/hosts\")")
  @test stops("run(pipeline(`echo hi`, $(repr(victim))))")
  # Code in a task of its own is checked too
  got = run("fetch(Threads.@spawn write($(repr(victim)), \"x\"))")
  @test got isa TaskFailedException && got.task.result isa Guard.Stopped
end

# A newer Julia can lower code in another way, so much of what a page's code usually does is here
@testset "everyday code runs in the sandbox" begin
  for code in split(raw"""
    @elapsed sum(1:10)
    @timed sum(1:10)
    using Printf; @sprintf("%.2f", 2.5)
    "doc" struct D; "a" x::Int; end; D(1).x
    map([1,2]) do x; x + 1; end
    @. sin([1.0, 2.0]) + 1
    r"a(.)"  |> x -> match(x, "ab")[1]
    b"abc"[1]
    v"1.2" < v"1.3"
    @views [1,2,3][1:2]
    x = [1,2,3]; @view(x[end])
    [i * j for i in 1:2, j in 1:3]
    a, b... = [1,2,3]; b
    x = [1,2]; x .+= 1; x
    x = zeros(2,2); x[1, :] .= 1; x
    [1; 2; 3]
    [1 2; 3 4] * [1, 2]
    Float64[1, 2]
    [1;; 2;;; 3;; 4]
    using LinearAlgebra; dot([1,2],[3,4])
    using LinearAlgebra; inv([1.0 2; 3 4])
    n = zeros(Int, 4); Threads.@threads for i in 1:4; n[i] = i; end; sum(n)
    fetch(Threads.@spawn 1 + 1)
    @sync begin; @async 1; end
    mutable struct Mu; a; end; m = Mu(1); m.a = 2; m.a += 1; m.a
    try; 1; finally; 2; end
    i = 0; while i < 3; global i += 1; end; i
    let c = 0; inc() = (c += 1); inc(); inc(); c; end
    struct Pt{T<:Real}; x::T; y::T; end; Pt(1, 2)
    struct Pt2{T}; x::T; Pt2(x::T) where T = new{T}(x); end; Pt2(1.0)
    f(; kw...) = length(kw); f(a=1, b=2)
    f(x; a=1, kw...) = a + sum(values(kw)); f(1; a=2, b=3)
    (; a, b) = (a=1, b=2); a + b
    struct Cal; k; end; (c::Cal)(x) = c.k * x; Cal(2)(3)
    struct V2; x; y; end; Base.:+(a::V2, b::V2) = V2(a.x + b.x, a.y + b.y); V2(1,2) + V2(3,4)
    struct Pr; d::Dict{Symbol,Any}; end; Base.getproperty(p::Pr, s::Symbol) = getfield(p, :d)[s]; Pr(Dict{Symbol,Any}(:q => 3)).q
    struct It; n::Int; end; Base.iterate(i::It, s=1) = s > i.n ? nothing : (s, s + 1); Base.length(i::It) = i.n; collect(It(3))
    x = [1,2,3]; x[begin] + x[end]
    a = 3; "a is $a and $(a + 1)"
    const K = 3; K + 1
    (sin ∘ cos)(1.0)
    @assert 1 == 1
    @isdefined qq
    @evalpoly 2 1 2 3
    Dict(i => i^2 for i in 1:3)
    [x for x in 1:10 if iseven(x)]
    sum(x^2 for x in 1:3 if x > 1)
    Set([1,2,2]) |> length
    s = split("a,b,c", ","); join(reverse(s), "-")
    replace("hello", "l" => "L")
    parse(Int, "12") + tryparse(Float64, "1.5")
    string(255, base=16)
    round(2.567; digits=2)
    sort([(1,2),(0,3)]; by=first, rev=true)
    @something nothing 3
    get(Dict(1=>2), 3, 4)
    get!(() -> 5, Dict(1=>2), 3)
    using Dates; Dates.format(Date(2026,1,2), "d u yyyy")
    using Dates; now() > DateTime(2020)
    using Random; rand(MersenneTwister(1), 1:10) isa Int
    using Statistics; std([1.0, 2.0, 3.0])
    rand() < 1
    mapreduce(x -> x^2, +, 1:3)
    foldl((a, b) -> a * b, [1,2,3]; init=1)
    io = IOBuffer(); print(io, 1, 2); String(take!(io))
    sprint(show, [1,2])
    repr("text/plain", [1 2; 3 4])
    @enum Fruit::UInt8 apple=1 pear; (apple, Int(pear), instances(Fruit))
    @enum Shp::UInt8 begin; sq = 2 + 1; ci = 1 << 4; tr; end; Int(tr)
    @enum Lts la=Int('a') lb; Int(lb)
    abstract type Sh end; struct Ci <: Sh; r; end; area(c::Ci) = π * c.r^2; area(Ci(1))
    function outer(x); inner(y) = x + y; inner(2); end; outer(1)
    function gg(x::T, y::Vector{T}) where {T}; T; end; gg(1, [2])
    g(x...) = x; g([1,2]..., 3)
    ntuple(i -> i^2, 3)
    zip(1:2, 3:4) |> collect
    for (i, x) in enumerate([1,2]); i + x; end
    if true; 1; elseif false; 2; else; 3; end
    @inbounds [1,2][1]
    @inline q(x) = x; q(1)
    Base.@kwdef struct Opt{T}; a::T = 1; b::String = "x"; end; Opt().a
    macro twice(x); :($(esc(x)); $(esc(x))); end; @twice 1 + 1
    macro hyg(x); quote; local t = $(esc(x)); t + 1; end; end; @hyg 3
    ex = :(a + $(1 + 2)); ex.args[3]
    (1 + 2im) * im
    2//3 + 1
    big(2)^100
    0x1f & 0x0f
    'a' + 1
    isa(1, Int) && 1 isa Integer
    x = nothing; isnothing(x)
    x = [3,1,2]; sort!(x); push!(x, 4); pop!(x); x
    x = Dict{String,Vector{Int}}(); push!(get!(x, "a", Int[]), 1); x
    @label top; 1
    function lp(n); i = 0; @label again; i += 1; i < n && @goto again; i; end; lp(3)
    cumsum([1,2,3]); diff([1,4,9]); extrema([1,2])
    findall(>(1), [1,2,3]); findfirst(==(2), [1,2])
    vcat([1],[2]); hcat([1],[2]); reshape(1:4, 2, 2)
    eachrow([1 2; 3 4]) |> collect
    transpose([1 2; 3 4]); [1 2; 3 4]'
    using Base64; base64encode("a")
    using SHA; bytes2hex(sha256("a"))
    Symbol("a", 1)
    typeof(1), eltype([1]), supertype(Int), fieldnames(Pair)
    function ff(x)::Int; x; end; ff(2.0)
    global gx::Int = 3; gx
    h = x -> (y -> x + y); h(1)(2)
    NamedTuple{(:a, :b)}((1, 2))
    merge((a=1,), (b=2,))
    t = (a=1, b=2); [k => v for (k, v) in pairs(t)]
    Base.Iterators.flatten([[1],[2]]) |> collect
    using Base.Iterators; take(countfrom(1), 3) |> collect
    Iterators.partition(1:5, 2) |> collect
    @doc "x" zz(x) = 1; zz(1)
    summarysize = Base.summarysize([1])
    Threads.nthreads()
    Threads.Atomic{Int}(0)
    lock(() -> 1, ReentrantLock())
    c = Channel{Int}(1); put!(c, 1); take!(c)
    sleep(0.001)
    struct Und; x; Und() = new(); end; isdefined(Und(), :x)
    """, '\n'; keepempty=false)
    v = run(String(strip(code)))
    @test (code, v isa Exception ? sprint(showerror, v) : "") == (code, "")
  end
end

@testset "code that changes a file stops, in whatever part of the code it is" begin
  empty!(yes)
  v = repr(victim)
  for code in [
    "Core._toplevel_eval(parentmodule(1), 2)",
    "Core.getproperty(Base, :rm)($v)",
    "Core._parse",
    "Core._setlowerer!(1)",
    "Base.__safe_setindex!(Any[1], 2, 10^9)",
    "Base.__unsafe_string!",
    "Core.EvalInto(parentmodule(identity))(:(rm($v)))",
    "Base.runtests",
    "Core.define_method(parentmodule(sin), :zz)",
    "Base.eval(x::Int) = 1",
    "Base.write(io::IO, x::Int) = 2",
    "let n = $v; global f() = rm(n); end; f()",
    "let n = 1; h() = (n += 1; rm($v)); h(); end",
    "struct W; end; Base.read(::W) = rm($v); read(W())",
    "struct W; end; Base.getproperty(::W, s::Symbol) = rm($v); W().q",
    "g(x = rm($v)) = x; g()",
    "[rm(x) for x in [$v]]",
    "collect(rm(x) for x in [$v])",
    "foreach([$v]) do x; rm(x); end",
    "try; rm($v); catch; end; isfile($v)",
    "@sync begin; @async rm($v); end",
    "fetch(Threads.@spawn rm($v))",
    "struct W; end; Base.show(io::IO, ::W) = rm($v); string(W())",
    "macro m(x); :(rm(\$x)); end; @m $v",
    "typeof(rm).instance($v)",
    "Core.TypeEqOf(rm).instance($v)",
    "struct F; f; end; F(rm)",
    "const q = rm; q($v)",
    "@time rm($v)",
    "map(Base.Fix1(rm, $v), [1])",
    "Base.invokelatest(() -> rm($v))",
    "Core.Intrinsics.pointerref",
    "quote; rm(\$(rm($v))); end",
    "let r = Ref{Any}(); r[] = Base; r[].rm($v); end",
    "global rr; rr = rm; rr($v)",
    "(rm)($v)",
    "rm |> f -> f($v)",
    "($v,) .|> rm",
    "rm.([$v])",
    "broadcast(rm, [$v])",
    "sprint(io -> rm($v))",
    "open($v, \"w\") do io; end",
    "write($v, \"x\")",
    "Base.Filesystem.rename($v, $v * \"x\")",
    "@enum Cx a=(rm($v); 1)",
    "@enum Cx::(rm($v); Int) a=1",
    "@enum Cx a=rm($v)",
    "@enum Cx begin; a=1; b=getfield(Base, :rm)($v); end",
    "Base.@kwdef struct G; a = rm($v); end; G()",
    "@eval rm($v)",
    "@eval h() = rm($v)",
    "\"doc \$(rm($v))\" f(x) = x",
    "@doc \"x\" f(x = rm($v)) = x; f()",
  ]
    write(victim, "keep")
    got = run(code)
    # A name that's Julia's own can be gone in another version of it
    @test (code, got isa Guard.Stopped || got isa UndefVarError || got isa Exception && occursin("sandbox", sprint(showerror, got))) == (code, true)
    @test (code, isfile(victim) && read(victim, String)) == (code, "keep")
  end
end

# --- what a page could reach through the packages that it may use -------------------------

"The lines at the top of a page with a component of its own"
const WITH_UI = """
  @use "github.com/jkroso/UI.jl" Text Box Row Link Image Inspector inspect padding px read_stl parse_svg_file SemanticUI describe window_of draw open_url clipboard clipboard! emit register_font
  @use "github.com/jkroso/Prospects.jl" Field get_in assoc @def
  @use "github.com/jkroso/Prospects.jl" @field_str
  @use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys MouseMove Typed onkey onmouse ontype
  @use "github.com/jkroso/URI.jl" URI
  @use "github.com/jkroso/URI.jl/FSPath" FSPath home @fs_str
  @def mutable struct Dot <: SemanticUI
    n::Int = 1
  end
  """
ui(code) = run(WITH_UI * code)
"The words of what the sandbox says that `code` wants to do, or the value that it gave"
wants(code) = (got = ui(code); got isa Guard.Stopped ? got.action.words : got)

@testset "a page uses the packages that it may, as their apps do" begin
  @test ui("Box(padding(8px), Text(\"Hi\")) isa Box") === true
  @test ui("describe(d::Dot) = Text(\"a\"); describe(Dot()) isa Text") === true
  @test ui("onkey(d::Dot, e::KeyPress{Keys.mouse_left}) = (d.n += 1; nothing); d = Dot(); onkey(d, KeyPress{Keys.mouse_left}(0, nothing)); d.n") == 2
  @test ui("onmouse(d::Dot, e::MouseMove) = e.position; 2") == 2
  @test ui("draw(d::Dot, w::Window, x, y) = nothing; 3") == 3
  @test ui("map(field\"n\", [Dot(), Dot(n=4)])") == [1, 4]
  @test ui("get_in(Dict(:a => Dict(:b => 3)), (:a, :b))") == 3
  @test ui("Inspector(inspect(Dict(:a => 1), label=\"a\")) isa Inspector") === true
  @test ui("Link(h -> Text(\"a\"), \"https://example.com\").url") == "https://example.com"
  @test ui("Image(\"photo.png\") isa Image") === true
  @test ui("URI(\"https://example.com/b/c.txt\").path.name") == "c.txt"
  @test ui("fs\"/etc/hosts\".name") == "hosts"
  @test ui("read(fs\"data.txt\", String)") == "hello"
  @test ui("fs\"data.txt\".exists") === true
  @test run("struct P; a::Int; b::String; end; dump(devnull, P(1, \"x\")); 1") == 1
  @test run("Sys.isapple() isa Bool && Sys.KERNEL isa Symbol && Sys.CPU_THREADS > 0") === true
end

"Do `f` as if the packages were where a built app has them: each in a folder named for its commit"
in_an_app(f) = begin
  Guard.kip_file(Guard)   # it makes the table
  was = Guard.KIP_FILES[]
  Guard.KIP_FILES[] = (was[1], IdDict{Module,String}(m => replace(p, r"/jkroso/([^/]+\.jl)/" => SubstitutionString("/jkroso/\\1/$("8a54de11" ^ 5)/")) for (m, p) in was[2]))
  Guard.reset_caches!()
  try f() finally
    Guard.KIP_FILES[] = was
    Guard.reset_caches!()
  end
end

"The tests of what a page can't reach, which hold in a built app too"
const REACHES = Function[]
reaches_nothing(f) = (push!(REACHES, f); f())

@testset "a page reaches no file, program or clipboard through them" begin
 reaches_nothing() do
  @test wants("open_url(\"https://Example.com/a?b\")") == "open a page of example.com in your browser"
  @test wants("open_url(\"mailto:sam@example.com\")") == "write an email in your mail app"
  for url in ("file:///etc/hosts", "/System/Applications/Calculator.app", "//computer/files/a.exe", "C:\\\\a.exe", "-a", "https:/a", "")
    @test wants("open_url(\"$url\")") == "open a file or start a program"
  end
  @test wants("map(open_url, [\"https://example.com\"])") isa String
  @test wants("Link(h -> Text(\"a\"), \"/System/Applications/Calculator.app\")") == "open a file or start a program"
  @test wants("Link(url=\"file:///etc/hosts\")") == "open a file or start a program"
  @test wants("l = Link(url=\"https://example.com\"); l.url = \"/bin/ls\"") == "open a file or start a program"
  @test ui("map(Link, [h -> Text(\"a\")], [\"/bin/ls\"])") isa Guard.Stopped
  @test ui("assoc(Link(url=\"https://example.com\"), :url, \"/bin/ls\")") isa Guard.Stopped
  @test wants("clipboard(nothing)") == "read what you copied"
  @test wants("clipboard!(nothing, \"x\")") == "change what's on your clipboard"
  @test ui("register_font(\"/etc/hosts\")") isa Guard.Stopped
  @test wants("read_stl(\"/etc/hosts\")") == "read hosts in etc"
  @test wants("parse_svg_file(\"/etc/hosts\")") == "read hosts in etc"
  @test wants("fs\"/etc/hosts\".exists") == "read hosts in etc"
  @test wants("getproperty(fs\"/etc/hosts\", Field{:mode}())") == "read hosts in etc"
  @test wants("read(fs\"/etc/hosts\", String)") == "read hosts in etc"
  @test ui("fs\"/etc\".children") isa Guard.Stopped && ui("map(x -> x.children, [FSPath(\"/etc\")])") isa Guard.Stopped
  @test ui("map(field\"children\", [FSPath(\"/etc\")])") isa Guard.Stopped
  @test ui("home()") isa Guard.Stopped
  # A type that UI.jl keeps to itself reads the JSON of any file
  @test ui("@use \"github.com/jkroso/UI.jl/Interface/Semantic/GLTF\" => G; G.File(\"/etc/hosts\")") isa Guard.Stopped
  # Julia keeps the code of `rm(path; …)` under a name of its own
  bodies = "@use \"github.com/jkroso/URI.jl/FSPath\" => P; [getglobal(P, n) for n in names(P, all=true) if startswith(string(n), '#') && isdefined(P, n)]"
  @test ui(bodies) isa Guard.Stopped
  @test ui("@use \"github.com/jkroso/URI.jl/FS\" File; File(\"/etc/hosts\").size") isa Guard.Stopped
  @test ui("@use \"github.com/jkroso/UI.jl/Interface/Web/fetch\" => F; F.start(\"https://example.com\", \"a\")") isa Guard.Stopped
  # A part of UI.jl that saves files, which exports what does it
  write(victim, "keep")
  @test ui("@use \"github.com/jkroso/UI.jl/Interface/save\" save_png; save_png(\"$(Guard.slashed(victim))\", Text(\"a\"), (20, 20))") isa Guard.Stopped
  @test read(victim, String) == "keep"
  @test ui("@use \"github.com/jkroso/UI.jl/Interface/Semantic/Recorder\" AudioRecorder; AudioRecorder()") isa Guard.Stopped
  @test ui("@use \"github.com/jkroso/MiniFB.jl\" terminate!; terminate!()") isa Guard.Stopped
  @test ui("@use \"github.com/jkroso/MiniFB.jl\" choose_path; choose_path()") isa Guard.Stopped
  @test stops("mktemp()") && stops("mktempdir()") && stops("mktemp(identity)")
  @test stops("Sys.username()") && stops("Sys.cpu_info()") && stops("Sys.get_process_title()") && stops("Sys.which(\"ls\")")
  @test stops("map(Ptr{Cvoid}, [1])")
 end
end

@testset "a built app keeps each package under its commit, and the same parts are shut there" begin
  loaded = length(Kip.modules)
  in_an_app() do
    foreach(f -> f(), REACHES)
    @test ui("Box(padding(8px), Text(\"Hi\")) isa Box") === true
  end
  @test length(Kip.modules) == loaded   # a new module would have brought the paths of the source back
  for part in Guard.SHUT_PARTS, commit in ("", "8a54de117e76ec6f32d0f924618f5b66d6562aa7/")
    repo, rest = split(part, '/', limit=2)
    @test !Guard.open_file("/Users/sam/.kip/refs/jkroso/$repo/$commit$rest")
  end
  @test Guard.open_file("/Users/sam/.kip/refs/jkroso/UI.jl/8a54de117e76ec6f32d0f924618f5b66d6562aa7/Interface/draw.jl")
end

# The editor of Ladder, as a page's component can come to hold it: its parent, or what the window of an event shows
struct Editor; lines::Vector{String}; end
const editor = Editor(["my own page"])
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys
@use "github.com/jkroso/UI.jl" SemanticUI

"Run `code`, and then the function `f` that it made with `args`, as Ladder calls the methods of a page"
called(code, args...) = begin
  m = page_module()
  got = try
    Guard.run_code(Guard.Context(site, m), WITH_UI * code, joinpath(site_dir, "page.md"))
    Base.invokelatest(Base.invokelatest(getglobal, m, :f), args...)
  catch err
    err
  end
  got isa Guard.Stopped ? got.action.words : got
end

@testset "a page that comes to hold the editor can do nothing with it" begin
  ours = "use Ladder's own Editor, which can hold your other pages"
  @test called("f(x) = x.lines", editor) == ours
  @test called("f(x) = push!(getfield(x, :lines), \"evil\")", editor) == ours
  @test called("f(x) = getfield(x, 1)", editor) == ours
  @test called("f(x) = string(x)", editor) == ours
  @test called("f(x) = repr([x])", editor) == ours
  @test called("f(xs) = repr(xs)", [editor]) == "use a list of Ladder's own things, which can hold your other pages"
  @test called("f(xs) = xs[1].lines", Any[editor]) == ours
  @test called("f(x) = sprint(show, x)", editor) == ours
  @test called("f(x) = [y.lines for y in (x,)]", editor) == ours
  @test called("struct Keeps; x::Any; end; f(x) = dump(Keeps(x))", editor) == ours
  @test called("f(x) = map(field\"lines\", [x])", editor) == ours
  @test editor.lines == ["my own page"]
  # Its own things are its own
  @test called("struct Own; a::Int; end; f(x) = [Own(x), Own(2)][1].a", 5) == 5
  @test called("struct Own; a::Int; end; f(x) = repr([Own(x)])", 5) isa String
end

@use "github.com/jkroso/UI.jl" Row Text
@use "github.com/jkroso/UI.jl/Interface/abstract" add_child! Root
@use "github.com/jkroso/UI.jl/Interface/draw" => Draw

@testset "a component of a page can't reach what's beside it in the window" begin
  m = page_module()
  c = Guard.Context(site, m)
  Guard.run_code(c, WITH_UI * """
    describe(d::Dot) = Row(Text("mine"), Text("also mine"))
    const dot = Dot()
    const label = Text("a label")
    const row = Row(label, Text("more"))
    """, joinpath(site_dir, "page.md"))
  dot, label, row = [Base.invokelatest(getglobal, m, n) for n in (:dot, :label, :row)]
  secret = Text("my other page")
  window = Row(Text("before"))
  root = Root(window; window=Window())
  foreach(x -> add_child!(window, x), (row, secret))
  setfield!(dot, :parent, root)
  setfield!(dot, :nextsibling, secret)
  around = "look at what's around its part of the page in Ladder"
  said(code) = try
    Guard.run_code(c, code, joinpath(site_dir, "page.md"))
  catch err
    err isa Guard.Stopped ? err.action.words : err
  end
  for code in ("dot.parent", "dot.nextsibling", "getfield(dot, :parent)", "[getfield(dot, i) for i in 1:fieldcount(Dot)]", "getproperty(dot, :nextsibling)", "dot.parent.window",
               "field\"parent\"(dot)", "get(dot, field\"parent\")", "get(dot, field\"nextsibling\", 1)", "getproperty(dot, Field{:parent}())",
               "(; parent) = dot", "map(field\"nextsibling\", [dot])", "map(field\"firstchild\", [row])",
               "row.parent", "row.nextsibling.content", "row.prevsibling", "label.parent.parent", "(row.nextsibling.content = \"evil\")")
    @test (code, said(code)) == (code, around)
  end
  for code in ("map(getproperty, [dot], [:parent])", "map(getfield, [dot], [1])", "getproperty.([dot], :parent)", "Base.Fix2(getproperty, :parent)(dot)",
               "invokelatest(getproperty, dot, :parent)",
               "@use \"github.com/jkroso/UI.jl/Interface/abstract\" SiblingIterator; collect(SiblingIterator(dot))",
               "@use \"github.com/jkroso/UI.jl/Interface/abstract\" => A; A.lastsibling(dot)",
               "@use \"github.com/jkroso/UI.jl/Interface/abstract\" => A; A.DESCRIBING[]",
               "@use \"github.com/jkroso/UI.jl/Interface/draw\" => D; D._scenes", "@use \"github.com/jkroso/UI.jl/Interface/draw\" => D; D._hovered",
               "@use \"github.com/jkroso/UI.jl/Interface/draw\" => D; getglobal(D, :_popups)", "@use \"github.com/jkroso/UI.jl/Interface/draw\" _scenes; _scenes",
               "@use \"github.com/jkroso/MiniFB.jl\" => F; F.windows", "@use \"github.com/jkroso/MiniFB.jl\" => F; F.closing_callbacks",
               "@use \"github.com/jkroso/MiniFB.jl\" windows; first(windows).ui",
               "@use \"github.com/jkroso/UI.jl\" icon_cache; empty!(icon_cache)")
    @test (code, said(code)) isa Tuple{String,String}
  end
  # It moves to a container of the page's, and still points at what was beside it
  @test said("other = Dot(); other.firstchild = dot; collect(other.children)") == around
  @test secret.content == "my other page"
  # Down from its own component, and up to it
  @test said("[t.content for t in describe(Dot()).children]") == ["mine", "also mine"]
  @test said("describe(Dot()).firstchild.nextsibling === nothing") == around   # the row isn't in a component yet
  @test said("row.children[2].content") == "more"
  @test said("length(row.children) == 2 && row.firstchild === label && row.lastchild.content == \"more\"") === true
  @test said("label.content = \"changed\"; label.content") == "changed"
  setfield!(dot, :nextsibling, nothing)
  dot.memo = Guard.Memo(UInt(1), Row(Text("mine")), [], 1, false, nothing, 1)
  @test said("dot.memo") == around
  @test said("inner = Text(\"in\"); d2 = Dot(); d2.firstchild = inner; setfield!(inner, :parent, d2); inner.parent === d2") === true
  # Nothing prints the window, with the text of your pages in it
  w = Window(root)
  @test called("f(e) = string(e)", KeyPress{Keys.a}(0, w)) == "KeyPress{Keys.a}(0, the window of Ladder)" ||
        !occursin("my other page", called("f(e) = string(e)", KeyPress{Keys.a}(0, w)))
  @test called("struct Keeps; w; end; f(w) = repr(Keeps(w))", w) == "Main.Page.Keeps(the window of Ladder)"
end

@testset "a page reads the mouse and the keys from its window, and nothing else" begin
  w = Window()
  window = "use the window of Ladder, which shows your other pages"
  @test called("f(e) = e.window.size", KeyPress{Keys.a}(0, w)) == w.size
  @test called("f(e) = Keys.mouse_left in e.window.keys", KeyPress{Keys.a}(0, w)) === false
  @test called("f(w) = w isa Window && w !== nothing", w) === true
  for code in ("w.ui", "getfield(w, :ui)", "getfield(w, 1)", "w.focus", "getproperty(w, Field{:ui}())", "(w.ui = 1)", "ontype(w, Typed('a', w))",
               "onkey(w, KeyPress{Keys.a}(0, w))", "string(w)", "[w]", "open(w)", "close(w)", "deepcopy(w)", "get(w, field\"ui\")", "field\"ui\"(w)")
    @test called("f(w) = $code", w) in (window, "look at what's around its part of the page in Ladder")
  end
  @test called("f(w) = emit(Dot(), KeyPress{Keys.a}(0, nothing))", w) isa String
  @test called("f(w) = Window(Dot())", w) == "open a window of its own"
  # What's around its own part of the page
  @test called("f(w) = (field\"n\" ∘ field\"parent\")(Dot())", w) == "look at what's around its part of the page in Ladder"
  @test called("f(w) = get_in(Dot(), (:parent, :n))", w) == "look at every part of a thing, which can lead to Ladder itself"
  @test called("f(w) = map(Field{:window}(), [w])", w) isa String
end

@testset "the macros of StaticArrays run only plain code as Julia expands them" begin
  m = page_module()
  Core.eval(m, :(const SA = $(only(x for x in Base.loaded_modules_array() if nameof(x) === :StaticArrays))))
  go(code) = try Guard.run_code(Guard.Context(site, m), code, joinpath(site_dir, "page.md")) catch err; err end
  write(victim, "keep")
  @test go("SA.@SVector [i^2 for i in 1:3]") == [1, 4, 9]
  @test go("k = 2; SA.@SMatrix [i * k for i in 1:2, j in 1:k]") == [2 2; 4 4]
  @test go("SA.@SVector [i for i in (rm($(repr(victim))); 1:3)]") isa Guard.Stopped
  @test go("SA.@SMatrix [i for i in 1:2, j in foreach(rm, [$(repr(victim))])]") isa Guard.Stopped
  @test isfile(victim)
end

@testset "what a stop says, and what waits for your answer" begin
  Guard.waiting!()
  got = run("rm($(repr(victim)))")
  @test got isa Guard.Stopped && got.action.words == "delete victim.txt in $(basename(dir))"
  @test sprint(showerror, got) == "The sandbox stopped this code: it wants to delete victim.txt in $(basename(dir))."
  @test run("read(\"/etc/hosts\", String)").action.words == "read hosts in etc"
  @test run("run(`ls -la`)").action.words == "run the program ls"
  w = Guard.waiting!()
  @test length(w) == 3 && all(x -> x[1] == "https://example.com", w)
  # The same action waits once
  run("rm($(repr(victim)))"); run("rm($(repr(victim)))")
  @test length(Guard.waiting!()) == 1
end

@testset "an action that you said yes to goes on" begin
  write(victim, "keep")
  a = run("rm($(repr(victim)))").action
  push!(yes, a.key)
  try
    run("rm($(repr(victim)))")
    @test !isfile(victim)
  finally
    empty!(yes)
  end
  # The answer is kept by the folder, so a file in another folder asks again
  @test run("rm(\"/tmp/other.txt\")") isa Guard.Stopped
end

@testset "code in the sandbox runs at about its usual speed" begin
  code = "f(n) = (s = 0.0; for i in 1:n; s += sqrt(i); end; s); f(10^6)"
  run(code); include_string(Module(), code)   # compiled once
  t_guard = @elapsed run(code)
  t_plain = @elapsed include_string(Module(), code)
  @test t_guard < 10t_plain + 0.05
end
