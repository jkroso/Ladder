# Each name that a function uses is there. Kip gives a file only the names that
# it asks for, and Julia looks for a name when the line runs, so a name that's
# missing shows only once a person does that one thing. What's for one system is
# only loaded on that system, so this says the most when it runs on each of them.
@use Test: @test
@use "../main" => K

"Call `f` with each name of a module that the code `x` uses"
names_in(f, x) =
  x isa GlobalRef ? f(x) :
  x isa Expr ? foreach(a -> names_in(f, a), x.args) :
  x isa Core.ReturnNode ? (isdefined(x, :val) && names_in(f, x.val); nothing) :
  x isa Core.GotoIfNot ? names_in(f, x.cond) :
  x isa Core.CodeInfo ? foreach(s -> names_in(f, s), x.code) : nothing

"The names that the functions of Ladder, UI.jl and MiniFB.jl use and that aren't there, each with its file and line"
missing_names() = begin
  out, files, seen = Set{String}(), r"[/\\](Ladder|UI\.jl|MiniFB\.jl)[/\\]", 0
  Base.visit(Core.methodtable) do m
    (m isa Method && occursin(files, String(m.file))) || return
    seen += 1
    code = try Base.uncompressed_ir(m) catch; return end
    names_in(code) do g
      # @sync's own name is looked for and then made. @profview is only there when a page has its package.
      (isdefined(g.mod, g.name) || startswith(String(g.name), "##sync#") || g.name == Symbol("@profview")) && return
      push!(out, "$(g.name) in $(m.file):$(m.line)")
    end
  end
  seen, sort!(collect(out))
end

seen, gone = missing_names()
foreach(println, gone)
@test seen > 10_000
@test isempty(gone)
