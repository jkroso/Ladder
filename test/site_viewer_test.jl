# Tests for a site with a viewer of its own: a kind of folder for the site's
# folder in the browser folder, whose method of `open_address!` shows the
# site's pages. See "a site with a viewer of its own" in remote_page.jl. Run
# them with `julia -O0 --project=. test/site_viewer_test.jl`. A function of the
# tests stands in for `curl`, so they use no network. The window isn't on the
# screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "./drive" drive
const FS = K.FS

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const browser = joinpath(dir, "Browser")
const was_folder, was_getter, was_browser = K.BROWSER_FOLDER[], K.PAGE_GETTER[], K.BROWSER[]
K.BROWSER_FOLDER[] = browser
at(p) = joinpath(browser, p)

const asked = String[]    # each address that a server was asked for
const outside = String[]  # each address that went to your browser
K.PAGE_GETTER[] = (address, file, about) -> begin
  push!(asked, address)
  write(file, "# From the server\n"); write(about, "$address\ntext/markdown\n200\n")
  () -> true
end
K.BROWSER[] = url -> (push!(outside, url); nothing)

# A shop's site with a viewer: each address of the site is a folder of the site's folder, and the page shows
# the folder's name. The site has a second name, whose folder isn't there.
@def struct ShopSite <: K.AbstractDirectory end
@def struct ShopItem <: K.AbstractDirectory end
FS.kind(::ShopSite, path::FSPath) = ShopItem
FS.kind(::ShopItem, path::FSPath) = ShopItem
K.SITE_KINDS["shop.test"] = ShopSite
K.SITE_KINDS["www.shop.test"] = ShopSite
const opened = Any[]   # what each call of the kind's method was given
K.open_address!(e, d::ShopSite, address; record=true, reload=false) = begin
  push!(opened, (string(d.path), address, record, reload))
  occursin("/server/", address) && return false   # a page that the kind leaves to Ladder
  rest = strip(replace(address, r"^https?://[^/]*" => "", r"[?#].*$" => ""), '/')
  path = joinpath(at("shop.test"), rest)
  mkpath(path)
  K.open!(e, path; record)
  true
end
K.page_view(e, d::Union{ShopSite,ShopItem}) = K.Box(K.Text("The shop's $(d.path.name)", size=14px), name="Shop page")

write(joinpath(dir, "mine.md"), "# Mine\n\nAn [item](https://shop.test/items/4) and a card:\n\n![An item](https://www.shop.test/items/5)\n")
const e = K.build_editor(joinpath(dir, "mine.md"))
const w = Window(e, size=(1000px, 700px))
const (; frames) = drive(w, frames=3)
frames()

"Each Text in the layout `node`, in the order they read"
texts(node, out=String[]) = begin
  node isa K.Text && push!(out, node.text)
  hasproperty(node, :children) && foreach(c -> texts(c, out), node.children)
  out
end
flat(r, out=Any[]) = (push!(out, r); hasproperty(r, :children) && foreach(c -> flat(c, out), r.children); out)
"True when the window draws the part called `name`"
drawn(name) = any(r -> hasproperty(r.from, :name) && r.from.name == name, flat(K.rect(e)))

@testset "the folder of a site, when it has a kind" begin
  @test !isdir(at("shop.test"))
  d = K.site_folder("https://shop.test/items/3")
  @test d isa ShopSite && string(d.path) == at("shop.test")   # the folder needn't be there
  @test K.site_folder("https://SHOP.test") isa ShopSite
  @test K.site_folder("https://www.shop.test/a") isa ShopSite
  @test K.site_folder("https://plain.test/a") === nothing   # a site with no viewer
  @test K.site_folder("notes.md") === nothing && K.site_folder("https://") === nothing && K.site_folder("mailto:sam@shop.test") === nothing
  # A site's folder that's there, and plain, has no viewer either
  mkpath(at("plain.test"))
  @test K.site_folder("https://plain.test/a") === nothing
  # The viewer is the site's, not a path's: it's there when the browser folder is another one
  K.BROWSER_FOLDER[] = joinpath(dir, "Elsewhere")
  d = K.site_folder("https://shop.test/a")
  @test d isa ShopSite && string(d.path) == joinpath(dir, "Elsewhere", "shop.test")
  # A folder of that name anywhere else is plain
  @test K.found_kind(joinpath(dir, "shop.test")) == FS.Directory
  K.BROWSER_FOLDER[] = browser
end

@testset "an address of the site shows as its kind shows it, and no server is asked" begin
  K.get_page!(e, "https://shop.test/items/3")
  frames()
  @test opened == [(at("shop.test"), "https://shop.test/items/3", true, false)]
  @test e.buf.path == at("shop.test/items/3") && isempty(asked) && K.state_of(e, K.PageAsking).asked === nothing
  @test drawn("Shop page")
  @test K.web_address(e.buf.path) == "https://shop.test/items/3/"
  # Navigate goes the same way, and so does the site's other name
  empty!(opened)
  K.navigate!(e, "www.shop.test/items/7")
  frames()
  @test opened == [(at("www.shop.test"), "https://www.shop.test/items/7", true, false)]
  @test e.buf.path == at("shop.test/items/7") && isempty(asked) && !isdir(at("www.shop.test"))
  # Back shows the page that left
  K.go_back!(e)
  frames()
  @test e.buf.path == at("shop.test/items/3")
end

@testset "Reload Page asks the kind again" begin
  @test e.buf.view == :file && K.in_palette(e, K.COMMANDS[:reload_page])
  empty!(opened)
  K.reload_page!(e)
  frames()
  @test opened == [(at("shop.test"), "https://shop.test/items/3/", false, true)]
  @test e.buf.path == at("shop.test/items/3") && isempty(asked)
end

@testset "a page that the kind leaves to Ladder comes from the server" begin
  empty!(opened)
  @test !K.site_shows!(e, "https://shop.test/server/terms.md")
  K.get_page!(e, "https://shop.test/server/terms.md")
  frames(6)
  # Ladder asks for the page, and for the `.ladder` page of each web folder that it's in
  @test asked[1] == "https://shop.test/server/terms.md" && all(a -> a == asked[1] || endswith(a, "/.ladder"), asked)
  @test e.buf.path == at("shop.test/server/terms.md") && e.buf.lines[1] == "# From the server"
  empty!(asked)
end

@testset "a link and a link card of a page of your own" begin
  K.open!(e, joinpath(dir, "mine.md"))
  frames()
  empty!(opened)
  K.follow!(e, "https://shop.test/items/4")
  frames()
  @test e.buf.path == at("shop.test/items/4") && isempty(asked) && isempty(outside)
  @test only(opened)[2] == "https://shop.test/items/4"
  # A site with no viewer has nothing to show here
  @test !K.site_shows!(e, "https://plain.test/a") && e.buf.path == at("shop.test/items/4")
end

# A site whose viewer leaves links to your browser, as x.com's does
@def struct SignSite <: K.AbstractDirectory end
K.SITE_KINDS["sign.test"] = SignSite
K.takes_links(::SignSite) = false
const signed = String[]   # each address that the sign site's viewer was asked to show
K.open_address!(e, d::SignSite, address; record=true, reload=false) = (push!(signed, address); true)

const leaves_links = parentmodule(K.site_folder).leaves_links   # remote_page.jl's own

@testset "a site whose viewer leaves links to your browser" begin
  @test leaves_links("https://sign.test/a")
  @test !leaves_links("https://shop.test/a") && !leaves_links("https://plain.test/a") && !leaves_links("notes.md")
  # A link of a page of your own goes to your browser, not to the viewer
  @test !K.link_shows!(e, "https://sign.test/a") && isempty(signed)
  # A link of the shop still shows in the shop's viewer
  empty!(opened)
  @test K.link_shows!(e, "https://shop.test/items/8") && only(opened)[2] == "https://shop.test/items/8"
  frames()
  # A link of a page from a web server goes to your browser, and no server is asked
  K.open!(e, at("shop.test/server/terms.md"))
  frames()
  empty!(outside); empty!(asked)
  K.follow_remote!(e, "https://sign.test/b")
  frames()
  @test outside == ["https://sign.test/b"] && isempty(signed) && isempty(asked) && e.buf.path == at("shop.test/server/terms.md")
  # Navigate still shows the site in its viewer
  K.navigate!(e, "sign.test/c")
  frames()
  @test signed == ["https://sign.test/c"] && outside == ["https://sign.test/b"] && isempty(asked)
end

K.BROWSER_FOLDER[], K.PAGE_GETTER[], K.BROWSER[] = was_folder, was_getter, was_browser
delete!(K.SITE_KINDS, "shop.test")
delete!(K.SITE_KINDS, "www.shop.test")
delete!(K.SITE_KINDS, "sign.test")
