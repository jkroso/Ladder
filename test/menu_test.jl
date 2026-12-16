# The menu that a right-click shows: the mouse, the keys, a menu in a menu, and what can't be chosen
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease Keys onkey Typed ontype
@use "github.com/jkroso/UI.jl" px rect popups
@use "./drive.jl" drive
@use Test: @testset, @test
@use "../main.jl" => K

const dir = realpath(mktempdir())
write(joinpath(dir, "page.md"), "# T\n\nSome words\n")
const e = K.build_editor(joinpath(dir, "page.md"))
const w = Window(e, size=(900px, 600px))
const (; frames, at, press, release, click, typed, key) = drive(w, latest=true)
K.focus(e); frames()
struct Broken end
K.menu_items(::Broken) = error("no items today")
const did = String[]
does(name; kw...) = K.MenuItem(name, () -> push!(did, name); kw...)
items() = [does("Alpha", keys="⌘1"), does("Beta", off=true), "-", "-", K.MenuItem("More", items=[does("Inner"), does("Other")]), does("Gamma", ticked=true), "-"]
show!(list=items()) = (empty!(did); at((300, 200)); c = K.open_menu!(w, list); frames(); c)
middle(l) = (r = rect(l); (K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)))

@testset "a menu" begin
  c = show!()
  # Two lines beside each other are one, and there's none at the end
  @test [i.name for i in c.entries] == ["Alpha", "Beta", "-", "More", "Gamma"]
  @test K.menu_words(c) == ["Alpha", "More  ›", "✓ Gamma"]

  @testset "a click on an item does it, and a click on a grey one doesn't" begin
    click(middle(c.lines[2]))
    @test isempty(did) && K.open_menu(w) === c
    click(middle(c.lines[1]))
    @test did == ["Alpha"] && K.open_menu(w) === nothing
  end

  @testset "the arrows go past what can't be chosen" begin
    c = show!()
    key(K.Keys.down); @test c.active == 1
    key(K.Keys.down); @test c.active == 4
    key(K.Keys.right)
    inner = K.open_menu(w)
    @test inner !== c && inner.active == 1
    key(K.Keys.left); @test K.open_menu(w) === c
    key(K.Keys.up); key(K.Keys.up); @test c.active == 5
    key(K.Keys.enter); @test did == ["Gamma"] && K.open_menu(w) === nothing
  end

  @testset "the mouse opens the menu in a menu" begin
    c = show!()
    at(middle(c.lines[4])); frames()
    inner = K.open_menu(w)
    @test inner !== c && K.menu_words(inner) == ["Inner", "Other"]
    # It's beside the first one
    @test rect(inner).left >= rect(c).left + rect(c).width - 8px
    click(middle(inner.lines[2]))
    @test did == ["Other"] && isempty(popups(w))
  end

  @testset "letters go to the item with that name, and not into the page" begin
    c = show!()
    typed("g"); @test c.active == 5
    key(K.Keys.escape)
    @test K.open_menu(w) === nothing && isempty(did)
    @test !occursin("g", e.buf.lines[3]) && e.buf.lines[3] == "Some words"
    typed("x"); @test any(l -> occursin("x", l), e.buf.lines)
  end

  @testset "a menu near the edge stays in the window, and a tall one scrolls" begin
    at((880, 580)); c = K.open_menu!(w, items()); frames()
    r = rect(c)
    @test r.left + r.width <= 900px && r.top + r.height <= 600px
    c = show!([does("Item $i") for i in 1:60])
    @test rect(c).height <= 600px && c.scroll !== nothing
    key(K.Keys.up); key(K.Keys.enter)
    @test did == ["Item 60"]
  end

  @testset "an item that goes wrong in a method of `menu_items` is a grey item" begin
    @test K.thing_items(42, nothing) == []
    it = only(K.thing_items(Broken(), nothing))
    @test it.off && startswith(it.name, "menu_items failed: ")
  end
end
