# Tests for the colours of an email that gives its page no colour: see
# files/email_ink.jl. Run them with
# `julia -O0 --project=. test/email_ink_test.jl`. They open no window.

@use Test: @test, @testset
@use "github.com/jkroso/UI.jl/Interface/Web/main" => Web
@use "../files/email_ink" => EmailInk
const Paint = EmailInk.Paint
const (; WHITE, light, contrast, on_white, on_page!) = EmailInk

const PAGE, INK = 0xff1e1e20, 0xffdedcd6   # the colours of the night theme
const BLACK = 0xff000000

"What's drawn of an email whose HTML is `html`"
list(html; load=src -> nothing) = Web.page(html; wide=600, load).list
"The same on a page in the colour `page`"
on(html, page=PAGE; kw...) = on_page!(list(html; kw...), page, INK)
of(kind, l) = [i for i in l.items if i isa kind]
"The colours of the letters, in order, each once"
letters(l) = unique(i.color for i in of(Paint.Glyphs, l))
"How far apart two colours are in their red, green or blue, at the most"
apart(a, b) = maximum(abs(Int((a >> k) & 0xff) - Int((b >> k) & 0xff)) for k in (0, 8, 16))

@testset "on a dark page, words look as they looked on white" begin
  black, grey, faint, hidden = letters(on("""<p>Black</p><p style="color:#777">Grey</p><p style="color:#ccc">Faint</p><p style="color:#fff">Hidden</p>"""))
  @test apart(black, INK) <= 2
  # Grey words read well, and each is fainter than the one before. Words that were white on white stay hidden.
  @test contrast(black, PAGE) > contrast(grey, PAGE) >= 4.4 > contrast(faint, PAGE) > 1.8
  @test contrast(hidden, PAGE) < 1.05
  # A link stays blue and reads well, and so does the line under it
  l = on("""<a href="https://example.com">A link</a>""")
  blue = only(letters(l))
  @test contrast(blue, PAGE) >= 4.5 && (blue & 0xff) > ((blue >> 16) & 0xff) + 50
  @test all(i -> i.color == blue, of(Paint.Stroke, l)) && !isempty(of(Paint.Stroke, l))
  # A bright colour that reads well on the page already stays the sender's own
  @test only(letters(on("""<p style="color:#ff9900">Sale</p>"""))) == 0xffff9900
end

@testset "lines and bullets on the page change with the words" begin
  dot = only(of(Paint.Fill, on("<ul><li>One</li></ul>")))
  @test apart(dot.color, INK) <= 2
  rule = only(of(Paint.Edge, on("""<p style="border-bottom:1px solid #ddd">Over a line</p>"""))).colors[3]
  @test 1.2 < contrast(rule, PAGE) < 2.5
end

@testset "what stands on the email's own box keeps its colours" begin
  card = """<p>On the page</p><p style="background:#eef4ff">On a card</p><p style="background:#003366;color:#fff">On a dark one</p>"""
  page, pale, dark = letters(on(card))
  @test apart(page, INK) <= 2 && pale == BLACK && dark == WHITE
  @test [i.color for i in of(Paint.Fill, on(card))] == [0xffeef4ff, 0xff003366]
  # A white box on the page is part of the page, as Outlook puts one behind some words. One on a card stays.
  l = on("""<p>Some <span style="background:white">white</span> words</p>""")
  @test all(c -> apart(c, INK) <= 2, letters(l)) && only(of(Paint.Fill, l)).color >> 24 == 0
  l = on("""<div style="background:#003366;padding:20px"><p style="background:white">On white</p></div>""")
  @test only(letters(l)) == BLACK && [i.color for i in of(Paint.Fill, l)] == [0xff003366, WHITE]
end

@testset "an email that's on white boxes has a white page" begin
  @test on_white(list("""<p>Hi</p><div style="background:#fff"><p>Most of the words are here, on a white box.</p></div>"""))
  @test on_white(list("""<div style="background:#f7f7f7"><p>Some are on a pale box.</p></div><div style="background:#fff"><p>And some on white.</p></div>"""))
  # Not one with no box, with a few words on white, or with a pale card and no white
  @test !on_white(list("<p>Hi Jake</p>"))
  @test !on_white(list("""<p>Most of the words are on no box, and <span style="background:#fff">one</span> is.</p>"""))
  @test !on_white(list("""<p>Hi</p><div style="background:#eef4ff"><p>Most of the words are here, on a pale card.</p></div>"""))
  @test !on_white(list(""))
end

@testset "a see-through picture with dark parts gets a white box behind it" begin
  file = joinpath(mktempdir(), "logo.png")
  logo(colour) = (Web.save(Web.page("""<body style="margin:0"><b style="font-size:40px;color:$colour">LOGO</b>"""; wide=120), file; background=0x00000000); src -> read(file))
  html = """<img src="https://example.com/logo.png" width="120">"""
  boxes(load; page=PAGE) = [(i isa Paint.Fill ? i.color : i) for i in on(html, page; load).items if i isa Paint.Fill || i isa Paint.Picture]
  l = boxes(logo("#001a33"))
  @test length(l) == 2 && l[1] == WHITE && l[2] isa Paint.Picture
  # One in light letters shows as it is, and so does any on a light page
  @test only(boxes(logo("#ffcc00"))) isa Paint.Picture
  @test only(boxes(logo("#001a33"), page=0xfff3ecda)) isa Paint.Picture
end

@testset "on a light page, only the white boxes go" begin
  cream = 0xfff3ecda
  l = on("""<p style="color:#777">Some <span style="background:white">white</span> words</p>""", cream)
  @test letters(l) == [0xff777777] && only(of(Paint.Fill, l)).color >> 24 == 0
  # And on a white one, nothing changes
  l = on("""<p><span style="background:white">white</span></p>""", WHITE)
  @test letters(l) == [BLACK] && only(of(Paint.Fill, l)).color == WHITE
end
