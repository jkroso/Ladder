# Tests for files that are dropped on a folder from other apps: from the
# Finder, and a photo from Photos, which the window gets as a file that Photos
# wrote for the drop. See "files dropped from other apps" in
# folders/folder_table.jl, and "a drop that holds no file" in UI.jl's
# Interface/window.jl. Run them with `test/hot test/folder_drop_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window onfiledrop Vec2
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/window" => Win
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring with_pool
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.Folders.FILE[] = joinpath(dir, "home-list")
K.Folders.PAGE[] = () -> joinpath(dir, "ignored-files.md")

const folder = mkpath(joinpath(dir, "examples"))
file(name) = joinpath(folder, name)
write(file("deck.md"), "# Deck\n")
mkpath(file("photos"))
write(file("photos/old.txt"), "old\n")

# What the Finder would drop: files and a folder that are somewhere else
const finder = mkpath(joinpath(dir, "finder"))
const picture = joinpath(finder, "IMG_3122.png")
cp(joinpath(@__DIR__, "web_moving.png"), picture)
write(joinpath(finder, "notes.txt"), "some notes\n")
mkpath(joinpath(finder, "box"))
write(joinpath(finder, "box", "inside.txt"), "inside\n")

const e = K.build_editor(folder)
K.open!(e, folder)   # a folder opens on its newest page, and these tests want the folder's own page with its table
e.panel && K.toggle_panel!(e)
const w = Window(e, size=(1100px, 760px))
const (; frames, at) = drive(w, frames=3, pressed=1, latest=true)
frames()

const t = e.nodes[(:folder_table, folder)]
"The row of the table for `name`"
row(name) = t.rows[(:item, file(name))]
"A place under the rows of the table, where nothing is"
under_rows() = (r = rect(t); (K.num(r.left) + 200, K.num(r.top) + K.num(r.height) + 120))
"Drop the files at `paths` at `place`, as the Finder does"
drop(place, paths...) = (at(place); onfiledrop(w, collect(paths)); frames())
listed() = sort(basename.(t.shown))

@testset "a file from the Finder that's dropped on a folder's page is copied into the folder" begin
  @test e.buf.path == folder && listed() == ["deck.md", "photos"]
  drop(under_rows(), picture)
  @test isfile(file("IMG_3122.png")) && isfile(picture)
  @test read(file("IMG_3122.png")) == read(picture)
  # The table lists the copy at once, and chooses it
  @test "IMG_3122.png" in listed() && t.chosen == Set([file("IMG_3122.png")])
  # Another drop of it makes a copy with a number after its name, as the Finder does
  drop(under_rows(), picture)
  @test isfile(file("IMG_3122 2.png")) && t.chosen == Set([file("IMG_3122 2.png")])
end

@testset "so does a drop of several files and a folder, on the folder's name" begin
  page = e.nodes[(:folder_page, folder)]
  drop((K.num(rect(page).left) + 60, K.num(rect(page).top) + 20), joinpath(finder, "notes.txt"), joinpath(finder, "box") * "/")
  @test read(file("notes.txt"), String) == "some notes\n"
  @test read(file("box/inside.txt"), String) == "inside\n" && isfile(joinpath(finder, "box", "inside.txt"))
  @test t.chosen == Set([file("notes.txt"), file("box")])
end

@testset "a file that's dropped on a folder's row goes into that folder" begin
  drop(middle(row("photos")), joinpath(finder, "notes.txt"))
  @test isfile(file("photos/notes.txt")) && !isfile(file("notes 2.txt"))
  # A file's row isn't a folder, so the file goes into the folder of the table
  drop(middle(row("deck.md")), joinpath(finder, "notes.txt"))
  @test isfile(file("notes 2.txt"))
end

@testset "a file that's in the folder already, or the folder itself, isn't copied" begin
  before = readdir(folder)
  drop(under_rows(), file("deck.md"))
  drop(under_rows(), folder)
  @test readdir(folder) == before && !isdir(file("examples"))
end

@testset "a photo that Photos writes for the drop is copied into the folder where it was dropped" begin
  # Photos writes the photo into a temporary folder that the window gave it, then macOS tells the window
  promise = mktempdir()
  photo = joinpath(promise, "IMG_4000.jpeg")
  cp(picture, photo)
  Win.promised[promise] = (WeakRef(w), Vec2(px(middle(row("photos"))[1]), px(middle(row("photos"))[2])))
  at(under_rows())   # the mouse has moved on since the drop
  with_pool(() -> Win.promise_kept(C_NULL, msg(cls("NSURL"), "fileURLWithPath:", nsstring(photo)), C_NULL))
  frames()
  @test read(file("photos/IMG_4000.jpeg")) == read(picture) && !isfile(file("IMG_4000.jpeg"))
  # The window's mouse is where it was again
  @test K.num(w.mouse[2]) == under_rows()[2]
  # A file that the app couldn't write comes to nothing
  failed() = ccall((:objc_msgSend, libobjc), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Int, Ptr{Cvoid}),
                   cls("NSError"), sel("errorWithDomain:code:userInfo:"), nsstring("test"), 1, C_NULL)
  with_pool(() -> Win.promise_kept(C_NULL, C_NULL, failed()))
  @test !isfile(file("photos/IMG_4001.jpeg"))
end

@testset "a photo from Photos that's dropped on a page is kept beside the page, as macOS empties its folder" begin
  K.open!(e, file("deck.md"))
  frames()
  @test e.buf.path == file("deck.md")
  promise = mktempdir()
  photo = joinpath(promise, "IMG_5000.png")
  cp(picture, photo)
  drop((300, 200), photo)
  text = join(e.buf.lines, "\n")
  @test !occursin(promise, text) && occursin("IMG_5000", text)
  kept = filter(p -> startswith(basename(p), "IMG_5000"), [joinpath(r, f) for (r, _, fs) in walkdir(folder) for f in fs])
  @test length(kept) == 1 && read(only(kept)) == read(picture)
end
