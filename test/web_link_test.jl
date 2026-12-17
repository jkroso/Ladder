# Tests for links to web pages: a symbolic link whose target is a site's
# address, as `ln -s https://example.com/docs/ Docs` makes. A click on one, in
# the sidebar, in a folder's table, on a desktop or as a link in a page, shows
# the site in the window. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/web_link_test.jl`. A function of the
# tests stands in for `curl`, so they use no network. The window isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const browser = joinpath(dir, "Browser")
K.BROWSER_FOLDER[] = browser

# What the stand-in for a server has at each address
const SITE = Dict(
  "https://example.com/docs/" => ("text/markdown; charset=utf-8", "# Docs\n\nThe docs of the site.\n"),
  "https://example.com/plans.pdf" => ("application/pdf", "%PDF bytes"))
const asked = String[]
const outside = String[]   # each address that went to the Mac's browser
const was_getter, was_browser = K.PAGE_GETTER[], K.BROWSER[]
K.PAGE_GETTER[] = (address, file, about) -> begin
  push!(asked, address)
  at = get(SITE, address, nothing)
  if at === nothing
    write(file, "Not found"); write(about, "$address\ntext/plain\n404\n")
  else
    write(file, at[2]); write(about, "$address\n$(at[1])\n200\n")
  end
  () -> true
end
K.BROWSER[] = url -> push!(outside, url)

const links = joinpath(dir, "Links")
mkpath(joinpath(links, "Sub"))
write(joinpath(links, "notes.md"), "# Notes\n\nThe [docs](Docs) of the site.\n")
symlink("https://example.com/docs/", joinpath(links, "Docs"))
symlink("https://example.com/plans.pdf", joinpath(links, "Plans"))
symlink(joinpath(dir, "nowhere.md"), joinpath(links, "Gone"))   # a link that leads nowhere isn't one to a web page
symlink(joinpath(links, "notes.md"), joinpath(links, "Notes link"))   # nor is a link to a file
const desk = joinpath(dir, "Desk")
mkpath(desk)
write(joinpath(desk, ".ladder"), "This folder is a desktop.\n\n```julia\nLadder.DesktopDirectory\n```\n")
symlink("https://example.com/docs/", joinpath(desk, "Docs"))
write(joinpath(desk, "todo.md"), "# To do\n")

const e = K.build_editor(joinpath(links, "notes.md"))
const w = Window(e, size=(1000px, 800px))
const (; frames, key, typed) = drive(w, frames=3, latest=true)
frames()
docs() = K.web_address(e.buf.path) == "https://example.com/docs/"
leave!() = (K.open!(e, joinpath(links, "notes.md")); frames())

@testset "a link whose target is a web address is a link to a web page" begin
  @test K.web_link(joinpath(links, "Docs")) == "https://example.com/docs/"
  @test K.web_link(joinpath(links, "Gone")) === nothing
  @test K.web_link(joinpath(links, "Notes link")) === nothing
  @test K.web_link(joinpath(links, "notes.md")) === nothing
  @test K.web_link(joinpath(links, "missing")) === nothing
end

@testset "the sidebar lists a link to a web page with the files, with a globe" begin
  e.panel = true
  K.state_of(e, K.TabsState).files = true   # the tab of the file that shows holds the folder's files, open
  K.go_folder!(e, links); frames()
  # A link to a file lists as that file. One that leads nowhere else isn't listed.
  @test basename.(e.listed) == ["Sub", "Docs", "Notes link", "notes.md", "Plans"]
  @test K.entry_icon(K.object(e, joinpath(links, "Docs"))) == "globe"
  @test K.entry_icon(K.object(e, joinpath(links, "notes.md"))) != "globe"
end

@testset "a click on it in the sidebar shows the site" begin
  item(name) = only(i for i in K.file_tree(e).children if basename(i.firstchild.path) == name)
  K.choose!(e, item("Docs")); frames()
  @test docs() && "https://example.com/docs/" in asked
  # What isn't a page of Markdown or HTML opens in the Mac's browser, as a link in a page does
  leave!()
  # The window sends the request in the next frame, though nothing else changed, as the mouse didn't move
  K.choose!(e, item("Plans")); frames()
  @test "https://example.com/plans.pdf" in outside
end

@testset "a folder's table shows it as a web link, and a click shows the site" begin
  K.open_folder!(e, links); frames()
  t = e.nodes[(:folder_table, links)]
  it = only(i for i in K.folder_items!(e, t) if basename(i.path) == "Docs")
  @test it.kind == "Web link" && it.when > 0
  parentmodule(K.folder_table!).open_table_row!(t, it.path); frames()
  @test docs()
end

@testset "a link to it in a page shows the site" begin
  leave!()
  K.follow!(e, "Docs"); frames()
  @test docs()
end

@testset "a desktop shows it as an icon, and two clicks show the site" begin
  K.open_folder!(e, desk); frames()
  v = e.nodes[(:desktop, desk)]
  @test sort(v.names) == ["Docs", "todo.md"]
  K.desktop_open!(v, "Docs"); frames()
  @test docs()
end

@testset "⌘O finds it by its name, with the folder's pages, and Return shows the site" begin
  leave!()
  @test basename.(K.finder_files(e)) == ["Docs", "notes.md", "Plans"]
  K.tree_took!(e)   # an earlier test chose in the sidebar with no key, so the next key would be the sidebar's
  key(Keys.o, Keys.cmd)
  typed("Docs")
  link = joinpath(links, "Docs")
  found = K.finder_shown(e)
  @test link in found
  row = e.nodes[(:pick, findfirst(==(link), found), link)]
  # The icons that the row drew
  flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
  @test "globe" in [x.from.from.name for x in flat(K.rect(row)) if hasproperty(x.from, :from) && x.from.from isa K.Icon]
  e.picked = findfirst(==(link), found)
  key(Keys.enter)
  @test e.popup == :none && docs()
end

@testset "Move to Trash takes it away" begin
  trashed, was_trasher = String[], K.trasher[]
  K.trasher[] = path -> (push!(trashed, path); rm(path); true)
  K.go_folder!(e, links); frames()
  K.trash!(e, joinpath(links, "Plans")); frames()
  @test trashed == [joinpath(links, "Plans")] && !islink(joinpath(links, "Plans"))
  @test !(joinpath(links, "Plans") in e.listed)
  K.trasher[] = was_trasher
end

K.PAGE_GETTER[], K.BROWSER[] = was_getter, was_browser
K.BROWSER_FOLDER[] = ""
