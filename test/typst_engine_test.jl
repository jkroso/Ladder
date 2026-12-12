# The runs of typst, typst/engine.jl, with no window. Run with:
#   julia -O0 --threads=2,1 --project=. test/typst_engine_test.jl
# It needs typst: brew install typst

@use Test: @test, @testset
@use "../typst/engine" find_typst Job stop! Fault faults_of run_typst first_error root_of LIMIT NO_TYPST

@testset "the faults that typst writes" begin
  said = """
  downloading @preview/mitex:0.2.7
  ../../<stdin>:2:4: error: unclosed delimiter
  chapter.typ:3:0: warning: unknown font family: nofont
  error: file not found (searched at /pic.png)
  """
  fs = faults_of(said)
  @test length(fs) == 3
  # Code that came as text has no file. A column is counted from 1.
  @test fs[1] == Fault("unclosed delimiter", "", 2, 5, false)
  @test fs[2] == Fault("unknown font family: nofont", "chapter.typ", 3, 1, true)
  @test fs[3] == Fault("file not found (searched at /pic.png)", "", 0, 0, false)
  @test first_error(fs) === fs[1]
  @test first_error(fs[2:2]) === nothing
  @test isempty(faults_of("")) && isempty(faults_of("a line of other words"))
end

@testset "the folder that a file of code reads from" begin
  dir = mktempdir()
  mkpath(joinpath(dir, "book", "chapters"))
  path = joinpath(dir, "book", "chapters", "one.typ")
  write(path, "= One")
  @test root_of(path) == joinpath(dir, "book", "chapters")
  write(joinpath(dir, "book", "typst.toml"), "")
  @test root_of(path) == joinpath(dir, "book")
end

if find_typst() === nothing
  @info "No typst on this Mac: the tests that set pages didn't run"
  exit()
end

@testset "pages from code" begin
  dir = mktempdir()
  out = joinpath(dir, "out.pdf")
  r = run_typst(out; code="= Hello\nSome words.", root=dir)
  @test r.ok && isempty(r.faults) && r.out == out
  @test String(read(out)[1:5]) == "%PDF-"

  # A fault has the line of the code that it's at
  r = run_typst(joinpath(dir, "bad.pdf"); code="= Title\n#nothing-of-this-name\n", root=dir)
  @test !r.ok && !isfile(joinpath(dir, "bad.pdf"))
  f = first_error(r.faults)
  @test f.line == 2 && f.column == 2 && f.file == "" && occursin("unknown variable", f.words)

  # A warning doesn't stop the pages
  r = run_typst(out; code="#set text(font: \"No Font Of This Name\")\nWords", root=dir)
  @test r.ok && length(r.faults) == 1 && r.faults[1].warning && r.faults[1].line == 1

  # Code reads a file beside it, and no file outside its folder
  write(joinpath(dir, "part.typ"), "#let size = 7")
  r = run_typst(out; code="#import \"part.typ\": size\n#size", root=dir)
  @test r.ok
  inner = mkpath(joinpath(dir, "inner"))
  r = run_typst(out; code="#import \"../part.typ\": size\n#size", root=inner)
  @test !r.ok

  # The words that the code gets by name
  r = run_typst(joinpath(dir, "in.svg"); code="#sys.inputs.at(\"who\")", root=dir, inputs=["who" => "Ladder words"])
  @test r.ok && occursin("<svg", read(joinpath(dir, "in.svg"), String))

  # A picture of each page
  r = run_typst(joinpath(dir, "p-{p}.png"); code="One\n#pagebreak()\nTwo", root=dir, ppi=72)
  @test r.ok && isfile(joinpath(dir, "p-1.png")) && isfile(joinpath(dir, "p-2.png"))
  @test read(joinpath(dir, "p-1.png"))[2:4] == b"PNG"

  # An ending that typst doesn't write
  r = run_typst(joinpath(dir, "out.docx"); code="Words", root=dir)
  @test !r.ok && occursin(".docx", r.faults[1].words)
end

@testset "pages from a file" begin
  dir = mktempdir()
  write(joinpath(dir, "letter.typ"), "#include \"body.typ\"")
  write(joinpath(dir, "body.typ"), "Dear reader,\n#oops")
  r = run_typst(joinpath(dir, "letter.pdf"); file=joinpath(dir, "letter.typ"), root=dir)
  f = first_error(r.faults)
  @test !r.ok && f.file == "body.typ" && f.line == 2
  write(joinpath(dir, "body.typ"), "Dear reader,")
  r = run_typst(joinpath(dir, "letter.pdf"); file=joinpath(dir, "letter.typ"), root=dir)
  @test r.ok && isfile(joinpath(dir, "letter.pdf"))
end

@testset "a run that never ends is stopped" begin
  dir = mktempdir()
  # typst stops a loop that never ends by itself
  r = run_typst(joinpath(dir, "out.pdf"); code="#let n = 0\n#while n < 1 { n = n - 1 }", root=dir)
  @test !r.ok && occursin("infinite", first_error(r.faults).words) && first_error(r.faults).line == 2

  # A program in typst's place that never ends
  slow = joinpath(dir, "slow")
  write(slow, "#!/bin/sh\nexec sleep 30\n")
  chmod(slow, 0o755)
  withenv("TYPST" => slow) do
    was = LIMIT[]
    LIMIT[] = 1.0
    t = time()
    r = run_typst(joinpath(dir, "out.pdf"); code="Words", root=dir)
    LIMIT[] = was
    @test !r.ok && occursin("more than 1 seconds", r.faults[1].words) && time() - t < 10

    # `stop!` ends a job that another thread waits for
    job = Job()
    job.task = Threads.@spawn run_typst(job, joinpath(dir, "out.pdf"); code="Words", root=dir)
    sleep(0.5)
    stop!(job)
    r = fetch(job.task)
    @test !r.ok && r.faults[1].words == "Stopped."
  end

  # No typst at all
  withenv("TYPST" => joinpath(dir, "none")) do
    r = run_typst(joinpath(dir, "out.pdf"); code="Words", root=dir)
    @test !r.ok && r.faults[1].words == NO_TYPST
  end
end
