# Where Windows and Linux have the person's own folders, what Ladder shows them
# as, and the site that a file was downloaded from.
@use Test: @test, @testset
@use "../system/folders" => Folders
@use "../folders/macfile" => MacFiles
@use "../folders/desktop" => Desktop
@use "../folders/macfolders_page" => MacPages
@use "../page/printing" => Printing

"Forget the folders that were found"
fresh() = empty!(Folders.found)

@testset "the folders of a Linux desktop" begin
  text = "# A comment\nXDG_DESKTOP_DIR=\"\$HOME/Schreibtisch\"\nXDG_PICTURES_DIR=\"/data/My \\\"best\\\" pictures/\"\nXDG_DOWNLOAD_DIR=\"\$HOME\"\n"
  @test Folders.named_folder(text, "XDG_DESKTOP_DIR") == homedir() * "/Schreibtisch"
  @test Folders.named_folder(text, "XDG_PICTURES_DIR") == "/data/My \"best\" pictures"
  @test Folders.named_folder(text, "XDG_DOWNLOAD_DIR") == homedir() && Folders.named_folder(text, "XDG_MUSIC_DIR") == ""
  Sys.islinux() && mktempdir() do dir
    pictures = mkpath(joinpath(dir, "Bilder", "Screenshots"))
    write(joinpath(dir, "user-dirs.dirs"), "XDG_PICTURES_DIR=\"$(dirname(pictures))\"\nXDG_DOWNLOAD_DIR=\"\$HOME/\"\n")
    withenv("XDG_CONFIG_HOME" => dir) do
      fresh()
      @test Folders.own_folder(:pictures) == dirname(pictures) && Folders.own_folder(:screenshots) == pictures
      @test Folders.own_folder(:downloads) == "" && Folders.own_folder(:desktop) == joinpath(homedir(), "Desktop")
      @test MacPages.mac_kind(pictures) === MacPages.ScreenshotsDirectory && MacPages.mac_kind(dirname(pictures)) === MacPages.PicturesDirectory
      @test MacPages.mac_kind("") === nothing && MacPages.mac_kind(homedir()) === nothing
    end
    fresh()
  end
end

Sys.iswindows() && @testset "the folders that Windows names" begin
  fresh()
  for which in (:downloads, :pictures, :desktop)
    @test isabspath(Folders.own_folder(which)) && !endswith(Folders.own_folder(which), '\\')
  end
  @test MacPages.mac_kind(Folders.own_folder(:downloads)) === MacPages.DownloadsDirectory
  @test MacPages.mac_kind(homedir()) === nothing && MacPages.mac_kind("") === nothing
end

Sys.iswindows() && @testset "the wallpaper of Windows" begin
  paper = Desktop.wallpaper()
  @test isempty(paper) || isfile(paper)
end

Sys.isapple() || @testset "the site that a file came from" begin
  path = joinpath(mktempdir(), "form.pdf")
  write(path, "bytes")
  @test MacFiles.site(path) == ""
  if Sys.iswindows()
    write("$path:Zone.Identifier", "[ZoneTransfer]\r\nZoneId=3\r\nReferrerUrl=https://www.Council.example.org/forms\r\nHostUrl=https://files.example.net/form.pdf?a=b\r\n")
    @test MacFiles.sources(path) == ["https://files.example.net/form.pdf?a=b", "https://www.Council.example.org/forms"]
  else
    MacFiles.keep_extra!(path, "xdg.origin.url", "https://council.example.org/form.pdf")
  end
  @test MacFiles.site(path) == "council.example.org"
end

@testset "when a file was made, and not when it last changed" begin
  path = joinpath(mktempdir(), "ein Brief – 手紙.txt")
  write(path, "Words\n")
  f = Base.Filesystem.open(path, Base.Filesystem.JL_O_RDWR)
  Base.Filesystem.futime(f, time(), time() + 5 * 86400); close(f)
  @test mtime(path) > time() + 4 * 86400
  @test abs(MacFiles.made(path) - time()) < 60 && abs(MacFiles.added(path) - time()) < 60
  @test MacFiles.made(path * " gone") == 0
end

@testset "the paper of the person's country" begin
  @test Printing.paper_size() isa NTuple{2,Float64} && Printing.local_paper() in (Printing.A4, Printing.LETTER)
  Sys.islinux() && withenv("LC_ALL" => "C.UTF-8") do
    @test Printing.local_paper() == Printing.A4
  end
  # Only a Linux that has the words of American English knows its paper
  Sys.islinux() && occursin("en_US.utf8", read(ignorestatus(`locale -a`), String)) && withenv("LC_ALL" => "en_US.UTF-8") do
    @test Printing.local_paper() == Printing.LETTER
  end
end
