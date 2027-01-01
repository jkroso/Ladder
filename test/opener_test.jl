# Tests for which app opens a file on Windows and Linux: see system/opener.jl.
@use Test: @test, @testset
@use "../system/opener" => Opener

Sys.iswindows() && @testset "Windows says which app opens a file" begin
  @test !isempty(Opener.opener_name("C:\\notes\\list.txt"))
  @test Opener.opener_name("C:\\notes\\list.noappforthis") == ""
  @test Opener.opener_name("C:\\notes\\Makefile") == ""
end

# These files are the same on each system, so a Mac can read them too
Sys.iswindows() || @testset "the desktop's files say which app opens a file" begin
  dir = mktempdir()
  put(text, parts...) = (f = joinpath(dir, parts...); mkpath(dirname(f)); write(f, text))
  put("# comment\n50:image/png:*.png\n50:application/gzip:*.gz\n50:application/x-compressed-tar:*.tar.gz\n50:text/markdown:*.md\n50:text/x-odd:*.odd\n", "share", "mime", "globs2")
  put("application/x-compressed-tar application/gzip\n", "share", "mime", "subclasses")
  put("[Desktop Entry]\nName=Image Viewer\nName[de]=Bildbetrachter\n[Desktop Action new]\nName=New\n", "share", "applications", "org.gnome.eog.desktop")
  put("[Desktop Entry]\nName=Paint\n", "share", "applications", "paint.desktop")
  put("[Desktop Entry]\nName=Archives\n", "share", "applications", "archives.desktop")
  put("[Desktop Entry]\nName=Writer\n", "share", "applications", "writer.desktop")
  put("[MIME Cache]\nimage/png=gone.desktop;org.gnome.eog.desktop;paint.desktop;\napplication/gzip=archives.desktop;\ntext/plain=writer.desktop;\n", "share", "applications", "mimeinfo.cache")
  withenv("XDG_DATA_DIRS" => joinpath(dir, "share"), "XDG_DATA_HOME" => joinpath(dir, "home"), "XDG_CONFIG_HOME" => joinpath(dir, "config"), "XDG_CONFIG_DIRS" => joinpath(dir, "etc"), "XDG_CURRENT_DESKTOP" => "GNOME") do
    name(f) = Opener.linux_opener("/home/ada/$f")
    @test name("plan.png") == "Image Viewer" == name("PLAN.PNG")      # the first that's installed
    @test name("all.tar.gz") == "Archives"                          # a kind that's a special case of another
    @test name("notes.md") == "Writer" == name("x.odd")             # text
    @test name("x.unknown") == "" == name("Makefile")
    # What the person chose comes first
    put("[Added Associations]\nimage/png=writer.desktop;\n[Default Applications]\nimage/png=paint.desktop\n", "config", "mimeapps.list")
    @test name("plan.png") == "Paint"
    put("[Default Applications]\nimage/png=writer.desktop;\n", "config", "gnome-mimeapps.list")
    @test name("plan.png") == "Writer"
  end
end

Sys.islinux() && @testset "Ladder can be the app for Markdown files once it's installed" begin
  dir = mktempdir()
  withenv("XDG_DATA_HOME" => dir) do
    @test !Opener.is_installed() && !Opener.ask_default!(identity)
    mkpath(joinpath(dir, "applications")); write(joinpath(dir, "applications", "ladder.desktop"), "[Desktop Entry]\nName=Ladder\n")
    @test Opener.is_installed()
  end
end

Sys.iswindows() && @testset "Ladder's entry in Windows' registry" begin
  @test Opener.has_key("Software\\Classes") && !Opener.has_key("Software\\No Such Key Here")
end
