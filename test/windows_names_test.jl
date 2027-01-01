# Tests of files on Windows whose names have letters outside English, or quotes.
# They only run on Windows, and put a few small files in its Recycle Bin. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/windows_names_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../page/renames" trash

Sys.iswindows() && @testset "a file goes to the Recycle Bin, whatever its name" begin
  dir = realpath(mktempdir())
  for name in ("plain.md", "it's.md", "Jake’s café 日本.md", "a ‘b’ \$(x) `c`.md")
    path = joinpath(dir, name)
    write(path, "words")
    @test trash(path) && !ispath(path)
  end
  folder = joinpath(dir, "José’s")
  mkpath(folder); write(joinpath(folder, "a.md"), "words")
  @test trash(folder) && !ispath(folder)
  @test !trash(joinpath(dir, "gone.md"))
end

Sys.iswindows() && @testset "tar unpacks in a folder whose name has such letters" begin
  dir = joinpath(realpath(mktempdir()), "José 日本")
  tar = joinpath(ENV["SystemRoot"], "System32", "tar.exe")
  mkpath(joinpath(dir, "from")); mkpath(joinpath(dir, "to")); write(joinpath(dir, "from", "a.md"), "words")
  packed = joinpath(dir, "packed.tar.gz")
  write(packed, read(Cmd(`$tar -czf - a.md`, dir=joinpath(dir, "from"))))
  run(pipeline(Cmd(`$tar -xzf -`, dir=joinpath(dir, "to")), stdin=packed))
  @test read(joinpath(dir, "to", "a.md"), String) == "words"
end
