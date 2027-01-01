# Tests for the top of an email, which has levels of its own: a click gives it
# the keyboard, and ⌘E then shows every field of the email's header. So does the
# ladder beside it, while the ladder in the top bar is the page's. See "the top of an email" in email_head.jl. Run them with
# `julia -O0 --project=. test/email_head_test.jl`. They click in a window
# that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "./webpage_fake" => Fake
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

K.Webpages.HELPER[] = Fake.helper   # no program draws an email, and the web isn't asked
K.Webpages.OPENER[] = Fake.opener
K.MEDIA_CACHE[] = mktempdir()
K.Eml.CACHE[] = mktempdir()

const dir = mktempdir()
const SIGNATURE = "v=1; a=rsa-sha256; c=relaxed/relaxed; d=example.com; s=selector1; bh=" * "Qx7"^40 * "; b=" * "AbCdEfGh0123456789+/"^20
const LONG_NAME = "X-MS-Exchange-CrossTenant-OriginalAttributedTenantConnectingIp"
const email = joinpath(dir, "RE Centient production.eml")
write(email, join(["Delivered-To: jake@example.com",
                   "Received: from mail.example.com (mail.example.com. [203.0.113.7])",
                   "        by mx.example.com with ESMTPS id 42; Wed, 18 Nov 2026 06:24:03 +0000",
                   "DKIM-Signature: $SIGNATURE",
                   "$LONG_NAME: 203.0.113.7",
                   "From: Sam Lee <sam@example.com>",
                   "To: Jake Rosoman <jake@example.com>",
                   "Subject: RE: Centient production",
                   "Message-ID: <abc123@example.com>",
                   "Date: Wed, 18 Nov 2026 17:24:00 +1100",
                   "MIME-Version: 1.0",
                   "Content-Type: text/plain; charset=utf-8",
                   "", "Hi Jake,", "", "I hope that you're well.", ""], "\r\n"))
# A page that's an email and not an .eml file: one that was sent, which can be changed
const sent = joinpath(dir, "Sent.md")
write(sent, "---\nfrom: Jake Rosoman <jake@example.com>\nto: Sam Lee <sam@example.com>\ndate: 18 Nov 2026, 5:30 pm\nsubject: The quote\n---\n\nHi Sam,\n")

const e = K.build_editor(email)
e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
const w = Window(e, size=(1000px, 900px))
const (; frames, at, press, release, click, key, shot) = drive(w)
K.plain!(e, false)   # the page starts at the high level, whatever a test before this one left
frames(3)
K.focus(e)

"Press ⌘E"
cmd_e() = (w.keys |= HOLD_CMD; onkey(w, KeyPress{Keys.e}(0, w)); w.keys ⊻= HOLD_CMD; frames())
"The slider, or nothing while it's closed"
slider() = (l = get(e.nodes, K.LEVELS_KEY, nothing); l !== nothing && l.open ? l : nothing)
"Put the mouse over the picture in the top bar, and wait until the slider has opened all the way"
hover() = (at(middle(rect(e.nodes[:mode]))); sleep(2K.OPENS_IN); frames(); slider())

head() = e.nodes[:email_head]
"The words that the top of the email shows"
words(node=rect(head()), out=String[]) = (node isa K.ConcreteText ? push!(out, node.from.content) : foreach(n -> words(n, out), node.children); out)
"The texts that the top of the email shows, each where it was drawn"
texts(node=rect(head()), out=[]) = (node isa K.ConcreteText ? push!(out, node) : foreach(n -> texts(n, out), node.children); out)
has(word) = any(t -> occursin(word, t), words())

@testset "the top of an email is a part with levels of its own" begin
  @test parentmodule(K.fold) === parentmodule(K.whole_header)   # the email's own fold: no function of another module has the name
  @test head() isa K.EmailHead && has("RE: Centient production") && has("Sam Lee")
  # Until the top has the keyboard, ⌘E is the page's
  @test K.level_part(e) isa K.Document
  low = rect(head()).height
  # Its words have room between them and the line round the top, as the words of an email below it have
  @test all(t -> t.left - rect(head()).left >= 20px && rect(head()).left + rect(head()).width - t.left - t.width >= 20px, texts())
  click(middle(rect(head())))
  @test w.focus === head() && K.level_part(e) === head()
  @test K.levels(head()) == K.HEAD_LEVELS && K.level(head()) == 2
  @test K.side_tip(head(), 1) == "Go down a level, to every field of the email's header  ⌘E"
  # The ladder in the top bar is the page's all the same
  @test K.whole_part(e) isa K.Document && K.levels(e) != K.HEAD_LEVELS && K.level(e) == 3
  shot("head_focused.png")
end

@testset "⌘E shows every field of the header, and goes back up" begin
  page = e.plain
  cmd_e()
  @test head().full && K.level(head()) == 1 && K.level(e) == 3 && e.plain == page   # the page stays at its own level
  @test w.focus === head()   # and the top keeps the keyboard
  @test has("Received") && has("Message-ID") && has("<abc123@example.com>") && has("DKIM-Signature")
  # A field on two lines is one, which breaks only where the card has no more room
  @test any(t -> occursin("from mail.example.com (mail.example.com. [203.0.113.7]) by mx.example.com", replace(t, '\n' => ' ')), words())
  # The page's layout has room for every field
  item = e.layout[1]
  @test item.content.node === head() && item.tall >= rect(head()).height
  shot("head_full.png")
  cmd_e()
  @test !head().full && K.level(head()) == 2 && w.focus === head()
end

@testset "a long signature and a long name break onto more lines and stay in the card" begin
  cmd_e()
  card = rect(head())
  right = card.left + card.width
  @test all(t -> t.left + t.width <= right + 1px, texts())
  signature = only(filter(t -> startswith(t.from.content, "v=1;"), texts()))
  @test count('\n', signature.from.content) >= 3
  @test replace(signature.from.content, '\n' => "", ' ' => "") == replace(SIGNATURE, ' ' => "")   # no character is lost
  name = only(filter(t -> startswith(t.from.content, "X-MS-"), texts()))
  @test occursin('\n', name.from.content) && replace(name.from.content, '\n' => "") == LONG_NAME
  @test all(endswith('-'), split(name.from.content, '\n')[1:end-1])   # it breaks after a hyphen
  # The name of each field is beside the first line of its value
  value = only(filter(t -> t.from.content == "203.0.113.7", texts()))
  @test abs(K.num(value.top - name.top)) < 1
  cmd_e()
end

"Put the mouse over the top of the email, then on the ladder beside it, and give that ladder once it has opened"
beside() = begin
  r = rect(head())
  at((K.num(r.left) + 150, K.num(r.top) + 12)); frames()
  at(middle(rect(e.nodes[:side_ladder]))); sleep(2K.OPENS_IN); frames()
  e.nodes[:side_ladder]
end

@testset "the ladder beside the top of the email is the top's, and a click on it keeps the top's keyboard" begin
  l = beside()
  @test l.of === head() && l.open && length(l.rungs) == 2
  @test [K.side_names(l.of, i) for i in 1:2] == [("All fields",), ("Summary",)]
  shot("head_ladder.png")
  click(middle(rect(l.rungs[1])))
  @test head().full && w.focus === head() && K.level_part(e) === head()
  click(middle(rect(l.rungs[2])))
  @test !head().full && w.focus === head()
  at((500, 600)); sleep(2K.OPENS_IN); frames()
  @test e.nodes[:side_ladder].of === nothing
end

@testset "a click on the ladder in the top bar takes the email down, and not its top" begin
  l = hover()
  @test length(l.stops) == 3
  click(middle(rect(l.stops[2])))
  @test e.buf.view == :text && !head().full && w.focus === e
  click(middle(rect(l.stops[3])))
  @test e.buf.view == :markdown && !head().full
  at((500, 600)); sleep(2K.OPENS_IN); frames()
  click(middle(rect(head())))
  @test w.focus === head()
end

@testset "esc, a click on the page and a key that scrolls give the keyboard back to the page" begin
  cmd_e()
  key(Keys.escape)
  @test w.focus === e && K.level_part(e) isa K.Document
  @test head().full   # the top stays at its level
  click(middle(rect(head())))
  @test w.focus === head()
  key(Keys.space)
  @test w.focus === e
  click(middle(rect(head())))
  r = rect(head())
  click((K.num(r.left + r.width / 2), K.num(r.top + r.height) + 60))
  @test w.focus === e
  K.level!(head(), 2); frames()
end

@testset "in plain text, the top of the email still shows and has its levels" begin
  K.focus(e)
  K.plain!(e, true); frames()
  @test K.level(e) == 3 && K.level_part(e) isa K.Document
  @test head() isa K.EmailHead && has("Sam Lee")
  click(middle(rect(head())))
  @test w.focus === head()
  cmd_e()
  @test head().full && e.plain && has("Message-ID")
  cmd_e()
  key(Keys.escape)
  K.plain!(e, false); frames()
  @test !e.plain && !head().full
end

@testset "down a level from the email, its raw text shows, with no top" begin
  K.focus(e)
  cmd_e()
  @test e.buf.view == :text && K.level(e) == 2 && K.level_part(e) isa K.Document
  @test e.buf.lines[1] == "Delivered-To: jake@example.com" && "Message-ID: <abc123@example.com>" in e.buf.lines
  cmd_e()
  @test e.buf.view == :markdown && K.level(e) == 3 && !head().full && has("Sam Lee")
end

@testset "a page that's an email but not an .eml file shows its front matter as its header" begin
  K.open!(e, sent); frames(3)
  @test head() isa K.EmailHead && !head().full   # another file shows the top at its highest level
  @test has("The quote") && has("Jake Rosoman")
  click(middle(rect(head())))
  @test w.focus === head()
  cmd_e()
  @test has("from") && has("Sam Lee <sam@example.com>") && has("18 Nov 2026, 5:30 pm")
  # Return shows the front matter as it's written, with the caret in it
  key(Keys.enter)
  @test w.focus === e && e.buf.caret[1] == 2 && K.incode(e.buf, 1)
end

@testset "a page that can change: the caret on the top as a whole gives ⌘E to the top" begin
  b = e.buf
  b.caret = b.anchor = (8, 0); K.touch!(e); frames()
  K.level!(head(), 2)   # the test before left it a level down
  @test K.level_part(e) isa K.Document
  b.caret = b.anchor = (1, 0); K.touch!(e); frames()
  @test K.picked(b) !== nothing && K.level_part(e) === head()
  cmd_e()
  @test head().full
  cmd_e()
  K.open!(e, email); frames(3)
  @test !head().full
end
