# Tests that an email and a page from the web look at no file of another
# computer. On Windows a name like \\server\plans\a.png is such a file, and
# Windows signs in there to look at it, which tells that computer who opened
# the page. See `may_read` in buffer.jl. Run them with
# `julia -O0 --project=. test/other_computer_test.jl`. Nothing is asked of the
# web: a function stands in for `curl`, and the window isn't on the screen. The
# other computer is 192.0.2.1, an address that no computer has, so Windows
# looks for it for seconds when a page asks.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.BROWSER_FOLDER[] = joinpath(dir, "Browser")
K.Eml.CACHE[] = mktempdir()
const opened = String[]
const was_browser, was_getter = K.BROWSER[], K.PAGE_GETTER[]
K.BROWSER[] = url -> push!(opened, url)

const FAR = Sys.iswindows() ? "\\\\192.0.2.1\\files" : joinpath(dir, "files")
"How a page writes the name of `FAR`'s file `name`: with / between its names, or with two \\ for each that it has"
slashes(name) = Sys.iswindows() ? "//192.0.2.1/files/$name" : "files/$name"
backs(name) = replace("$FAR\\$name", "\\" => "\\\\")
far(name) = Sys.iswindows() ? backs(name) : "files/$name"
const WORDS = """
![A plan]($(far("plan.png")))

Words with ![a mark]($(slashes("mark.png"))) in them.

![A table]($(far("rows.csv")))

![A walk]($(slashes("walk.mov")))

![A note]($(far("note.m4a")))

![[$(Sys.iswindows() ? "$FAR\\Ideas" : "files/Ideas")]]

See [[$(Sys.iswindows() ? "$FAR\\Ideas" : "files/Ideas")]] and [the plan]($(far("plan.md"))).

<div><img src="$(slashes("plan.png"))" width="40"></div>
"""
const email = joinpath(dir, "Plans.eml")
write(email, join(["From: Sam Lee <sam@example.com>", "To: Ann Roe <ann@example.com>", "Subject: Plans", "Date: Wed, 18 Nov 2026 17:24:00 +1100",
                   "MIME-Version: 1.0", "Content-Type: text/plain; charset=utf-8", "", replace(WORDS, "\n" => "\r\n")], "\r\n"))

const e = K.build_editor(email)
const w = Window(e, size=(1000px, 1000px))
const (; frames) = drive(w, frames=3)
frames()

@testset "which pages may look at a file of another computer" begin
  mine, web = joinpath(dir, "mine.md"), joinpath(K.BROWSER_FOLDER[], "example.com", "page.md")
  for name in ("//server/plans/a.png", "\\\\server\\plans\\a.png", "\\??\\UNC\\server\\plans\\a.png", "file://server/plans/a.png")
    @test K.may_read(mine, name)
    @test K.may_read(email, name) == K.may_read(web, name) == !Sys.iswindows()
  end
  @test all(page -> K.may_read(page, "plan.png") && K.may_read(page, joinpath(dir, "plan.png")) && K.may_read(page, "https://example.com/a.png"), (mine, email, web))
  # An email on that computer can show the files beside it
  @test K.may_read("\\\\server\\mail\\Plans.eml", "\\\\server\\mail\\plan.png")
end

Sys.iswindows() && @testset "an email opens, and Windows isn't asked for another computer" begin
  took = @elapsed for _ in 1:3
    e.buf.version += 1
    frames()
  end
  @test took < 2
  rows = filter(i -> occursin("192.0.2.1", e.buf.lines[i]), eachindex(e.buf.lines))
  @test length(rows) >= 7   # the names are there as the email has them
  @test (@elapsed @test all(i -> K.picture_item(e, i) === nothing && K.table_rows(e, i) === nothing && !K.transcludes(e.buf, i), rows)) < 0.5
  @test (@elapsed @test K.linked_file(e, "$FAR\\plan.md") === K.linked_file(e, slashes("plan.md")) === nothing) < 0.5
  @test (@elapsed @test !occursin("192.0.2.1", K.wiki_path(e, "$FAR\\Ideas"))) < 0.5
end

Sys.iswindows() && @testset "your own page shows, though the computer with its pictures is off" begin
  mine = joinpath(dir, "mine.md")
  write(mine, WORDS)
  K.open!(e, mine)
  frames()
  @test e.buf.path == mine && length(e.layout) >= 7
  K.open!(e, email)
end

@testset "a link of an email starts no program" begin
  for url in ("calc.exe", "gone/invoice.exe", "file:///gone/invoice.exe", "//server/plans/invoice.exe", "\\\\server\\plans\\invoice.exe", "file://server/plans/invoice.exe")
    K.follow!(e, url)
  end
  frames()
  @test isempty(opened) && e.buf.path == email
  # An address goes to the program for it, as before
  foreach(url -> K.follow!(e, url), ("https://example.com/a", "mailto:sam@example.com"))
  @test opened == ["https://example.com/a", "mailto:sam@example.com"]
end

K.BROWSER[], K.PAGE_GETTER[] = was_browser, was_getter
close(w)
