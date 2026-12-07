# Tests that page_key, working_dir, and in_folder survive when the process's
# working directory has been removed (e.g. a deleted folder or a replaced app bundle).
# Run with `julia -O0 --project=. test/working_dir_test.jl`.

@use Test: @test, @testset
@use "../buffer" page_key working_dir in_folder

"Run `f` with the process's working directory pointing at a deleted folder, then restore it"
with_deleted_cwd(f) = begin
  orig = pwd()
  gone = mktempdir()
  try
    cd(gone)
    rm(gone; recursive=true)
    f()
  finally
    cd(orig)
  end
end

@testset "page_key handles empty and relative paths even when pwd is gone" begin
  @test page_key("") == ""
  @test page_key("https://example.com/page") == "https://example.com/page"

  with_deleted_cwd() do
    @test page_key("") == ""
    @test page_key("/tmp/nonexistent-ladder-file.md") == "/tmp/nonexistent-ladder-file.md"
    @test page_key("relative-ladder-file.md") == normpath(joinpath(homedir(), "relative-ladder-file.md"))
  end
end

@testset "working_dir recovers to homedir when pwd is gone" begin
  with_deleted_cwd() do
    @test working_dir() == homedir()
    @test realpath(pwd()) == realpath(homedir())
  end
end

@testset "in_folder survives deleted old cwd, missing target, and deleted old cwd during body" begin
  target = mktempdir()
  try
    with_deleted_cwd() do
      ran_in = in_folder(target) do
        realpath(pwd())
      end
      @test ran_in == realpath(target)
      @test realpath(pwd()) == realpath(homedir())
    end

    # Target missing falls back to current working folder
    here = realpath(pwd())
    ran_in = in_folder(joinpath(target, "does-not-exist")) do
      realpath(pwd())
    end
    @test ran_in == here

    # Old cwd deleted while body runs restores cleanly to homedir instead of throwing
    orig = pwd()
    ephemeral = mktempdir()
    try
      cd(ephemeral)
      ran_in = in_folder(target) do
        rm(ephemeral; recursive=true)
        realpath(pwd())
      end
      @test ran_in == realpath(target)
      @test realpath(pwd()) == realpath(homedir())
    finally
      cd(orig)
    end
  finally
    rm(target; recursive=true, force=true)
  end
end
