# Writing a file when the disk is full. A Mac makes a small disk for this, and
# Linux needs one at LADDER_FULL_DISK. Elsewhere only the rest is tested.
@use Test: @test, @testset, @test_throws
@use "../files/whole_file"...
@use "../files/whole_file" => Whole

const text = "a page of a person\n"^10

check(dir) = begin
  page, other = joinpath(dir, "page.md"), joinpath(dir, "plan é.pdf")
  for name in (page, other), n in (0, 190, 5_000, 200_000)
    write_ = name == page ? write_whole : write_beside
    write_(name, "x"^n)
    @test read(name, String) == "x"^n
    write_(name, text)
    @test read(name, String) == text
  end
  @test write_whole(page, UInt8[1, 2, 3]) == 3 && read(page) == [1, 2, 3]
  @test write_beside(other, text) == abspath(other)
  @test sort(readdir(dir)) == ["page.md", "plan é.pdf"]
end

@testset "a file is written whole" begin
  mktempdir(check)
  mktempdir() do dir
    write_beside(joinpath(dir, "new", "folder", "a.txt"), text)
    @test read(joinpath(dir, "new", "folder", "a.txt"), String) == text
    @test_throws SystemError write_whole(joinpath(dir, "no folder", "a.txt"), text)
  end
end

"Do `f` with a folder on a disk of 2 MB, or with nothing where there's no such disk"
small_disk(f) = begin
  haskey(ENV, "LADDER_FULL_DISK") && return f(ENV["LADDER_FULL_DISK"])
  Sys.isapple() || return f(nothing)
  mktempdir() do dir
    image, at = joinpath(dir, "small.dmg"), joinpath(dir, "disk")
    run(pipeline(`hdiutil create -quiet -size 2m -fs HFS+ -volname LadderSmall $image`, stderr=devnull))
    run(pipeline(`hdiutil attach -quiet -nobrowse -mountpoint $at $image`, stderr=devnull))
    try f(at) finally run(pipeline(`hdiutil detach -quiet -force $at`, stderr=devnull)) end
  end
end

@testset "a full disk leaves each file as it was, and says so" begin
  small_disk() do disk
    disk === nothing && return println("skipped: there's no small disk here")
    dir = mkpath(joinpath(disk, "pages"))
    page, big = joinpath(dir, "page.md"), joinpath(disk, "fill")
    write(page, text)
    # All but a few thousand bytes of the disk
    open(big, "w") do io
      try while write(io, zeros(UInt8, 1024)) == 1024; flush(io) end catch end
    end
    for n in (30_000, 400_000, 5_000_000), write_ in (write_whole, write_beside)
      @test_throws DiskFull write_(page, "x"^n)
      @test read(page, String) == text
      @test_throws DiskFull write_(joinpath(dir, "new.md"), "x"^n)
    end
    @test filter(startswith("."), readdir(dir)) == []
    @test sprint(showerror, DiskFull(page)) == "There's no room left on the disk for page.md"
    rm(big)
    write_whole(page, "x"^200_000)
    @test filesize(page) == 200_000
  end
end
