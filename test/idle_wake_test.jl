# Regression tests for idle energy usage: a window should sleep (`w.wake == 0.0`)
# when no blinking caret is shown, and `:file` views should not run a redundant
# full `describe` + layout pass inside `file_item` on every frame.
# Run with `julia -O0 --project=. test/idle_wake_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" rect frame TextInput Box px SemanticUI describe
@use "github.com/jkroso/Prospects.jl" @def
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const md_path = joinpath(dir, "note.md")
const ro_path = joinpath(dir, "readonly.md")
const csv_path = joinpath(dir, "items.csv")
write(md_path, "# Note\n\nEditable words.\n")
write(ro_path, "# Read Only\n\nLocked words.\n")
chmod(ro_path, 0o444)
write(csv_path, "Name,Value\nAlpha,1\nBeta,2\n")

@def mutable struct DummyCanvas <: SemanticUI end
describe(::DummyCanvas) = Box()

const e = K.build_editor(md_path)
e.right = false
const w = Window(e, size=(1000px, 700px))
const (; frames) = drive(w)
frames(5)
K.focus(e)
e.buf.reading = false
frames(3)

@testset "editable markdown page wakes to blink caret" begin
  @test w.focus === e
  @test K.caret_blinks(e, e, w)
  @test 0.0 < w.wake <= 0.52
end

@testset "caretless and readonly pages sleep" begin
  e.buf.reading = true
  frames(2)
  @test !K.caret_blinks(e, e, w)
  @test w.wake == 0.0

  K.open!(e, ro_path)
  K.focus(e)
  frames(2)
  @test e.buf.fixed
  @test !K.caret_blinks(e, e, w)
  @test w.wake == 0.0
  chmod(ro_path, 0o644)
end

@testset "non-editor focus without a blinking caret sleeps" begin
  K.open!(e, md_path)
  e.buf.reading = false
  c = DummyCanvas()
  w.focus = c
  frames(2)
  @test w.focus === c
  @test w.wake == 0.0
end

@testset "file view sleeps and avoids double layout in file_item" begin
  K.open!(e, csv_path)
  K.focus(e)
  frames(3)
  @test e.buf.view == :file
  @test !K.caret_blinks(e, e, w)
  @test w.wake == 0.0
  # Root layout! skips pre-measuring FileView height; Document lays it out once naturally
  @test length(e.layout) == 1 && e.layout[1].tall == 0px
  v = only(n for n in values(e.nodes) if n isa K.FileView && n.path == csv_path)
  r = rect(v)
  @test r !== nothing && r.height > 40px
  @test endswith(e.buf.about, "2 rows")
end

@testset "explicit file_item measurement still works for printing/transclusion" begin
  it = K.file_item(e, e.buf; measure=true)
  @test it.tall > 40px
end
