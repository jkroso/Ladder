# Tests for the paths of files. Run them with `julia --project=. test/paths_test.jl`.

@use Test: @test, @testset
@use "../paths" inside_path past_path relative slashed from_top tilde joined unended has_scheme kept_name given_name on_computer computer_answers windows_name name_of_windows

at(names...) = joinpath(homedir(), names...)

@testset "a path in a folder" begin
  @test inside_path(at("notes", "a.md"), at("notes")) && inside_path(at("notes"), at("notes"))
  @test !inside_path(at("notes old", "a.md"), at("notes")) && !inside_path(at("notes"), at("notes", "a.md"))
  top = Sys.iswindows() ? "C:\\" : "/"
  @test inside_path(joinpath(top, "a"), top) && inside_path(at("notes"), top)
  @test inside_path(at("notes", "a.md"), at("notes") * Base.Filesystem.path_separator)
  Sys.iswindows() && @test inside_path("C:/Users/sam/a.md", "C:\\Users\\sam")
  @test past_path(at("Notes", "é.md"), at("notes")) == Base.Filesystem.path_separator * "é.md"
  @test past_path(at("notes"), at("notes")) == "" && past_path(at("other"), at("notes")) === nothing
end

@testset "a path as a link and git have it, and back" begin
  @test relative(at("notes", "old", "a.md"), at("notes")) == "old/a.md" && relative(at("a.md"), at("notes")) == "../a.md"
  @test joined(at("notes"), "old/a.md") == at("notes", "old", "a.md")
  @test Sys.iswindows() ? slashed("C:\\a\\b") == "C:/a/b" : slashed("/a\\b") == "/a\\b"
end

@testset "no slash at the end of a path, but for the top of a disk" begin
  @test unended("/") == "/" && unended(at("notes") * "/") == at("notes") == unended(at("notes"))
  Sys.iswindows() && @test unended("C:\\") == "C:\\" && unended("C:\\a\\") == "C:\\a"
end

@testset "the home folder is ~" begin
  @test tilde(homedir()) == "~" && tilde(at("notes")) == joinpath("~", "notes") && expanduser(tilde(at("notes"))) == at("notes")
  @test tilde(homedir() * "2") == homedir() * "2"
  @test from_top("~/notes") && from_top(at("notes")) && !from_top("notes/a.md") && !from_top("./a")
end
@testset "an address starts with its scheme, and a path on a drive of Windows with no scheme" begin
  @test has_scheme("https://example.com") && has_scheme("mailto:sam@example.com") && has_scheme("FILE:///a.md")
  @test !has_scheme("C:\\notes\\a.md") && !has_scheme("c:/notes/a.md") && !has_scheme("notes/a.md") && !has_scheme("/a:b")
end


@testset "a name from a web address as a file of Windows can have it, and back" begin
  for (name, there) in ("localhost:3000" => "localhost%3A3000", "a\\..\\..\\x.md" => "a%5C..%5C..%5Cx.md", "C:\\x.md" => "C%3A%5Cx.md", "what?.md" => "what%3F.md",
                        "a/b" => "a%2Fb", "trail." => "trail%2E", "a b " => "a b%20", "con.md" => "%63on.md", "COM1" => "%43OM1", "50%25" => "50%2525",
                        "plan.md" => "plan.md", "100% é.md" => "100% é.md", "console.md" => "console.md", "a\nb" => "a%0Ab")
    @test windows_name(name) == there && name_of_windows(there) == name
    @test kept_name(name) == (Sys.iswindows() ? there : name) && given_name(kept_name(name)) == name
  end
end

@testset "the computer that shares a file on Windows" begin
  at(path) = on_computer(path; windows=true)
  for path in ("\\\\Server\\plans\\a.png", "//server/plans/a.png", "/\\server/plans", "file://server/plans/a.png", "file:////server/plans/a.png", " \\\\server\\a")
    @test at(path) == "server" && on_computer(path; windows=false) == ""
  end
  # Windows's own names for such a file, which look at that computer too
  @test at("\\\\?\\UNC\\server\\a.png") == "?" && at("\\??\\UNC\\server\\a.png") == "??" && at("\\\\.\\UNC\\server\\a.png") == "."
  for path in ("C:\\plans\\a.png", "C:/plans/a.png", "plans/a.png", "\\plans\\a.png", "/plans/a.png", "file:///C:/plans/a.png", "https://example.com/a.png", "what??/a.png", "")
    @test at(path) == ""
  end
end

Sys.iswindows() && @testset "another thread asks for a computer that may be off" begin
  asked, gate = String[], Channel{Bool}(1)
  ask(share) = (push!(asked, share); take!(gate))
  @test computer_answers("C:\\a.png"; ask) === computer_answers("plans/a.png"; ask) === true && isempty(asked)
  # While that computer says nothing, Ladder goes on, and asks it once
  @test all(_ -> computer_answers("//off/plans/a.png"; ask) === nothing, 1:5)
  put!(gate, false)
  @test computer_answers("\\\\off\\plans\\b.png"; ask, wait=true) === false
  @test asked == ["\\\\off\\plans\\"] && computer_answers("//off/plans/c.png"; ask) === false
  put!(gate, true)
  @test computer_answers("file://on/plans/a.png"; ask, wait=true) === true && asked[end] == "\\\\on\\plans\\"
end
