# Tests for STEP and IGES files, which SolidCraft makes into models that the
# page shows. See files/solids.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/solids_test.jl`. A script stands in
# for SolidCraft's program: it waits a moment, then copies the satellite's
# model to where it was asked to write, or fails on a file whose name has
# "bad" in it. The models go into a temporary folder, and not Ladder's cache.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" rect
@use "./drive" drive
const px = K.px
const S = K.Solids
const Engines = parentmodule(S.program)

const dir = mktempdir()
const bin = mkpath(joinpath(dir, "bin"))
const model = joinpath(K.pages_dir[], "satellite.glb")
write(joinpath(bin, "solidcraft-cli"), """
  #!/bin/sh
  out=""; in=""
  while [ \$# -gt 0 ]; do case "\$1" in --in) in="\$2"; shift;; --out) out="\$2"; shift;; esac; shift; done
  sleep 1
  case "\$in" in *bad*) echo "error: \$in: invalid input: STEP syntax error at line 4: expected (" >&2; exit 1;; esac
  cp "$model" "\$out"
  """)
chmod(joinpath(bin, "solidcraft-cli"), 0o755)
Engines.PLACE[] = bin
S.FOLDER[] = mkpath(joinpath(dir, "models"))

"A STEP file called `name` in the folder of the tests. What's in it doesn't count, as the stand-in doesn't read it."
part(name) = (path = joinpath(dir, name); write(path, "ISO-10303-21;\nHEADER;\nENDSEC;\nEND-ISO-10303-21;\n"); path)

"Wait until SolidCraft has finished with the file at `path`, for 20 seconds at most"
finished(path) = begin
  t = time()
  while time() - t < 20
    s = S.solid_state(path)
    (!isempty(s.glb) || !isempty(s.problem)) && return s
    sleep(0.2)
  end
  S.solid_state(path)
end

const page = joinpath(dir, "notes.md")
write(page, "# Notes\n")
const e = K.build_editor(page)
const w = Window(e, size=(1200px, 800px))
const (; frames) = drive(w)
frames()
K.focus(e)

@testset "SolidCraft makes a STEP file into a model, once" begin
  drill = part("drill.step")
  s = S.solid_state(drill)
  @test isempty(s.glb) && isempty(s.problem) && !s.waiting
  s = finished(drill)
  @test isfile(s.glb) && dirname(s.glb) == S.FOLDER[]
  @test read(s.glb) == read(model)
  # The next time, it's there at once, with no program
  @test S.solid_state(drill).glb == s.glb && isempty(S.JOBS)
  @test S.solid_made(drill)
  # A change to the file makes a new model
  sleep(1.1)
  write(drill, read(drill, String) * "\n")
  @test !S.solid_made(drill) && isempty(S.solid_state(drill).glb)
  @test finished(drill).glb != s.glb
end

@testset "the page shows the model, under the STEP file's name" begin
  saw = part("saw.stp")
  K.open!(e, saw)
  frames(3)
  # Until the model comes, the page says that SolidCraft is reading the file
  @test !K.model_shown(e)
  v = only(n for n in values(e.nodes) if n isa K.FileView && n.path == saw)
  finished(saw)
  frames(3)
  @test K.model_shown(e)
  m = K.model_part(e)
  @test m isa K.STLViewer && m.path == saw && m.given
  # The file's text is the level under the model
  @test K.file_views(e.buf) == K.FILE_VIEWS
  @test K.file_icon(saw) == "box"
end

@testset "two files are made at once, and the others wait" begin
  paths = [part("box $k.step") for k in 1:3]
  states = [S.solid_state(p) for p in paths]
  @test count(s -> s.waiting, states) == 1
  @test count(j -> j.process !== nothing, values(S.JOBS)) == 2
  @test all(p -> isfile(finished(p).glb), paths)
end

@testset "a file that SolidCraft can't read says why" begin
  bad = part("bad.step")
  s = finished(bad)
  @test isempty(s.glb)
  @test s.problem == "SolidCraft couldn't read bad.step: invalid input: STEP syntax error at line 4: expected ("
  # Ladder doesn't ask again until the file changes
  @test isempty(S.JOBS) && S.solid_state(bad).problem == s.problem
  K.open!(e, bad)
  frames(3)
  @test !K.model_shown(e)
end

@testset "an IGES file is a model too" begin
  router = part("router.igs")
  @test isfile(finished(router).glb)
  @test lowercase(splitext(router)[2]) in K.SOLIDS
end

@testset "a view block shows a STEP file's model, once SolidCraft has made it" begin
  bracket = part("bracket.step")
  doc = joinpath(dir, "view.md")
  write(doc, "# View\n\n```view\nbracket.step\n```\n")
  K.open!(e, doc)
  e.scroll.offset = 0px
  frames(3)
  v = e.nodes[(:block, K.VIEW_BLOCK, doc, 1)]
  # While SolidCraft reads the file, the viewer has no model yet
  m = v.crumb.viewer
  @test m isa K.STLViewer && !m.given
  finished(bracket)
  frames(3)
  @test v.crumb.viewer === m && m.given && m.model isa K.Mesh
  @test rect(m) !== nothing
end
