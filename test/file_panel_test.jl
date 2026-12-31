# Tests for asking which file to open, and where to save one. On Linux a small
# script stands in for the desktop's program that shows the window. A Mac's and
# Windows' own panels need a person, so there only the parts round them are
# tested. Run them with `julia -O0 --project=. test/file_panel_test.jl`.

@use Test: @test, @testset
@use "../file_panel" => P
@use "github.com/jkroso/MiniFB.jl/choose" => Choose
@use "github.com/jkroso/MiniFB.jl" Window Keys

const dir = realpath(mktempdir())

@testset "a window that isn't on the screen asks nothing" begin
  w = Window()
  @test P.ask_path(w) === nothing && P.ask_path(w; save="a.html") === nothing
  @test P.ask_path(nothing; folder=true) === nothing
end

@testset "a name that no file has yet" begin
  @test P.unused(dir, "a page.html") == joinpath(dir, "a page.html")
  touch(joinpath(dir, "a page.html"))
  @test P.unused(dir, "a page.html") == joinpath(dir, "a page 2.html")
  touch(joinpath(dir, "a page 2.html"))
  @test P.unused(dir, "a page.html") == joinpath(dir, "a page 3.html")
end

@testset "what each desktop's program is asked" begin
  words(name; save="", kinds=String[], folder=false, owner=0) = collect(Choose.desktop_command((name, "/bin/$name"), owner, save, "/home/me", kinds, folder))
  @test "--save" in words("zenity"; save="a b.html") && "/home/me/a b.html" in words("zenity"; save="a b.html")
  @test !("--save" in words("zenity")) && "/home/me/" in words("zenity")
  @test "--directory" in words("zenity"; folder=true)
  @test words("zenity"; kinds=["png", "jpg"])[end-1:end] == ["--file-filter", "*.png *.jpg"]
  @test words("kdialog"; owner=7, save="a.html") == ["/bin/kdialog", "--attach", "7", "--getsavefilename", "/home/me/a.html"]
  @test words("kdialog"; kinds=["png"]) == ["/bin/kdialog", "--getopenfilename", "/home/me/", "*.png"]
  @test words("kdialog"; folder=true)[2] == "--getexistingdirectory"
end

Sys.islinux() && @testset "the desktop's program says which file" begin
  bin = mkpath(joinpath(dir, "bin"))
  program = joinpath(bin, "zenity")
  answer(script) = (write(program, "#!/bin/sh\n" * script); chmod(program, 0o755))
  ask(; kw...) = withenv(() -> Choose.choose_path(; kw...), "PATH" => bin * ":" * ENV["PATH"], "XDG_CURRENT_DESKTOP" => "GNOME")
  answer("for a in \"\$@\"; do last=\$a; done; echo \"\$last\"")
  @test ask(save="a page.html", from=dir) == joinpath(dir, "a page.html")
  # The program's words can hold more than a line of ASCII
  answer("sleep 0.2; echo '/tmp/été 漢.png'")
  turns = Ref(0)
  @test ask(pump=() -> turns[] += 1) == "/tmp/été 漢.png"
  @test turns[] > 3   # the window that waits still answers the desktop
  answer("exit 1")
  @test ask() === nothing
end
