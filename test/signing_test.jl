# Tests for sending a page for signing: a `signature` block's Send for
# Signing button sends the page to ladder.software, the page locks, and the
# signer's strokes come back into the block. A fake site stands in for
# ladder.software, so nothing here uses the network or the Keychain.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/signing_test.jl`.

using Test, Dates
@use "../main" => K
@use "../window/store" => Store
@use "github.com/jkroso/UI.jl" frame clipboard
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/UI.jl" focus
@use "./drive" drive
const S = K.Signatures

# --- the fake site -----------------------------------------------------------------------------

const ASKED = []                           # (method, path, body, token) of each request
const STATE = Dict{String,Any}()           # what the site says of each request, by its number
const NEXT = Ref(7)                        # the number of the next request
const SEND_ANSWER = Ref(201)               # the status that a send gets
const CANCEL_ANSWER = Ref(200)             # the status that a cancel gets
const SIGNED_AT = 1.7812e9                 # when the signer signs, in seconds since 1970

fake(method, url, body, token) = begin
  path = replace(url, Store.base() => "")
  push!(ASKED, (method, path, isempty(body) ? nothing : JSON.parse_json(body), token))
  json(status, x) = (status, sprint(JSON.write_json, x))
  if method == "POST" && path == "/api/store/signings"
    SEND_ANSWER[] == 0 && return (0, "")
    SEND_ANSWER[] == 201 || return json(SEND_ANSWER[], Dict("error" => "The store can't send emails yet."))
    id = string(NEXT[])
    NEXT[] += 1
    STATE[id] = Dict{String,Any}("id" => parse(Int, id), "status" => "waiting", "link" => "https://ladder.test/sign.html#secret-$id", "strokes" => [])
    return json(201, STATE[id])
  elseif (m = match(r"^/api/store/signings/(\d+)/cancel$", path)) !== nothing
    CANCEL_ANSWER[] == 0 && return (0, "")
    CANCEL_ANSWER[] == 200 && (STATE[m[1]]["status"] = "cancelled")
    return json(CANCEL_ANSWER[], STATE[m[1]])
  elseif method == "GET" && (m = match(r"^/api/store/signings/(\d+)$", path)) !== nothing
    return haskey(STATE, m[1]) ? json(200, STATE[m[1]]) : json(404, Dict("error" => "You sent no page with that number."))
  end
  json(404, Dict("error" => "There's nothing here."))
end

"Run frames of `w` until `done()`, for 15 seconds at most"
frames_until(done, w) = begin
  deadline = time() + 15
  while !done() && time() < deadline
    frame(w)
    sleep(0.01)
  end
  frame(w)
  done()
end

toast(key=:signing) = (i = findlast(t -> t.key == key, K.TOASTS); i === nothing ? nothing : K.TOASTS[i])
asked(method, path) = filter(a -> a[1] == method && a[2] == path, ASKED)

# A picture of one pixel, which the page shows from its own folder
const PNG = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01,
                  0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
                  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0, 0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99, 0x3d, 0x1d, 0x00, 0x00,
                  0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]

const QUOTE = """
# 18 Lochiel St quote

```contact
Mark Kowalski
role: Construction Manager
email: mark@example.com
```

![The site](site.png)

By signing below, Ridgeview Homes approves the works for **4,200 dollars**.

The crew needs !`2 + 3` days on site.

```signature
name: Mark Kowalski
```

```signature
name: Jake
pen 1,2 30,40
```
"""

was = (transport=Store.transport[], every=K.CHECK_EVERY[], clock=K.SIGN_CLOCK[])
dir = mktempdir()
w = nothing
try
  global w
  Store.transport[] = fake
  Store.vault[] = Dict{String,String}()
  Store.place[] = joinpath(dir, "store")
  Store.forget!()
  K.SIGN_CLOCK[] = () -> DateTime(2026, 12, 8, 17, 30, 45)
  K.CHECK_EVERY[] = 3600.0
  page = joinpath(dir, "quote.md")
  other = joinpath(dir, "other.md")
  write(page, QUOTE)
  write(other, "# Other\n")
  write(joinpath(dir, "site.png"), PNG)
  e = K.build_editor(page)
  w = K.window!(e, title="signing test", size=(1000px, 900px))
  frame(w)
  v = e.nodes[(:block, K.SIGNATURE, page, 1)]
  block(n=1, b=e.buf) = (s = K.block_lines(b, K.SIGNATURE, n); b.lines[s[1]+1:s[2]-1])
  # Set `LADDER_SHOTS` to a folder, and the test saves pictures of the block there
  (; at, shot) = drive(w)
  hover() = at((v.box[1] + 200, v.box[2] + 60))

  @testset "Send for Signing asks for the signer's address" begin
    @test !e.buf.fixed && !K.sealed(e.buf)
    hover()
    @test haskey(v.parts, (:button, :send_ask))
    shot("signing-send-button")
    K.act!(v, :send_ask, w)
    # The address comes from the contact with the block's name
    @test v.asking && K.email_input(v).text == "mark@example.com" && w.focus === K.email_input(v)
    frame(w)
    @test haskey(v.parts, (:button, :send))
    shot("signing-asking")
  end

  @testset "a page goes only when you're signed in" begin
    K.act!(v, :send, w)
    @test isempty(ASKED) && occursin("sign in with your email address", toast().words)
    # A bad address doesn't go either
    Store.vault[]["jake@example.com"] = "tok-jake"
    mkpath(Store.home())
    write(Store.account_file(), "jake@example.com\n")
    Store.forget!()
    K.email_input(v).text = "not an address"
    K.act!(v, :send, w)
    @test isempty(ASKED) && occursin("isn't an email address", toast().words)
    K.email_input(v).text = "mark@example.com"
    # Sign In To Store asked for the address in the palette. Signing in another way closes it.
    K.close_palette!(e)
    t = time()
    while K.palette_shows(e) && time() - t < 2
      frame(w)
      sleep(0.02)
    end
  end

  @testset "a page with a sum that went wrong doesn't go" begin
    # The signer must see the amounts that they sign for, not the code of a sum
    i = findfirst(startswith("The crew"), e.buf.lines)
    added = "Haulage is !`no_such_total`. "
    K.edit!(e.buf, (i, 0), (i, 0), added)
    foreach(_ -> frame(w), 1:5)
    K.act!(v, :send, w)
    @test isempty(ASKED) && toast().title == "Ladder didn't send the page"
    @test occursin("`no_such_total` shows an error", toast().words) && !K.sealed(e.buf)
    K.edit!(e.buf, (i, 0), (i, length(added)), "")
    @test !any(contains("no_such_total"), e.buf.lines)
    foreach(_ -> frame(w), 1:5)
  end

  @testset "Send sends the page as HTML, and the page locks" begin
    K.act!(v, :send, w)
    @test v.news == "Sending the page to mark@example.com…"
    @test frames_until(() -> isempty(K.SENDS), w)
    method, path, body, token = only(ASKED)
    @test (method, path, token) == ("POST", "/api/store/signings", "tok-jake")
    @test body["title"] == "18 Lochiel St quote" && body["name"] == "Mark Kowalski" && body["email"] == "mark@example.com"
    html = body["html"]
    # The block that goes is an empty place for the box. The other signature is a picture, and the picture is in the page.
    @test count("id=\"ladder-sign-here\"", html) == 1 && count("aria-label=\"Signed by Jake", html) == 1 && occursin("<span>Signed by Jake", html)
    @test occursin("src=\"data:image/png;base64,", html) && !occursin("src=\"site.png\"", html)
    @test !occursin("<script", html)
    @test occursin("4,200 dollars", html) && occursin("needs 5 days", replace(html, r"<[^>]+>" => "")) && K.SIGN_HERE[] === nothing
    # The block says where it went, the page is locked, and its file says so too
    @test block() == ["name: Mark Kowalski", "email: mark@example.com", "sent: 2026-12-08 17:30", "request: 7"]
    @test e.buf.fixed && K.sealed(e.buf) && !v.asking && v.news == ""
    @test occursin("request: 7", read(page, String)) && !K.dirty(e.buf)
    @test toast().title == "Ladder sent the page to Mark Kowalski" && occursin("the page is locked", toast().words)
    @test S.waiting(v.data) && K.locked(v)
    hover()
    @test haskey(v.parts, (:button, :copy_link)) && haskey(v.parts, (:button, :cancel_request))
    shot("signing-waiting")
  end

  @testset "a locked page takes no change" begin
    lines = copy(e.buf.lines)
    K.edit!(e.buf, (1, 0), (1, 0), "Changed ")
    K.undo!(e.buf)
    @test e.buf.lines == lines
    # A key says why it types nothing, and how to change the page
    focus(e)
    drive(w).typed("x")
    @test e.buf.lines == lines && toast(:sealed).title == "This page is locked" && occursin("cancel the request", toast(:sealed).words)
    shot("signing-locked")
    # Reading the file again keeps it locked
    K.refresh!(e.buf)
    @test e.buf.fixed
    @test K.load(page).fixed
    # The other signature on the page can still be cleared and signed: only signatures change a locked page
    u = e.nodes[(:block, K.SIGNATURE, page, 2)]
    @test !K.locked(u)
  end

  @testset "Copy Link copies the link that signs the page" begin
    K.act!(v, :copy_link, w)
    @test clipboard(w) == "https://ladder.test/sign.html#secret-7" && occursin("Whoever has it", toast().words)
    # Without the link at hand, Ladder asks the site for it
    empty!(K.LINKS)
    K.act!(v, :copy_link, w)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test clipboard(w) == "https://ladder.test/sign.html#secret-7" && !isempty(asked("GET", "/api/store/signings/7"))
  end

  @testset "the signer's strokes come into the block" begin
    # While nobody has signed, asking changes nothing
    K.CHECK_EVERY[] = 0.0
    n = length(ASKED)
    @test frames_until(() -> length(asked("GET", "/api/store/signings/7")) >= 3, w)
    @test block()[end] == "request: 7"
    STATE["7"]["status"] = "signed"
    STATE["7"]["signed"] = SIGNED_AT
    STATE["7"]["strokes"] = [[[52, 80], [60, 71.5], [74, 90]], [[90, 62], [96, 88]]]
    @test frames_until(() -> S.issigned(S.signature(block())), w)
    when = Dates.unix2datetime(SIGNED_AT) + round(Dates.now() - Dates.now(Dates.UTC), Dates.Minute)
    @test block() == ["name: Mark Kowalski", "email: mark@example.com", "signed: $(Dates.format(floor(when, Minute), "yyyy-mm-dd HH:MM"))",
                      "request: 7", "pen 52,80 60,71.5 74,90", "pen 90,62 96,88"]
    @test e.buf.fixed && !K.dirty(e.buf) && occursin("pen 90,62 96,88", read(page, String))
    @test toast().title == "Mark Kowalski signed the page" && occursin("is in 18 Lochiel St quote.", toast().words)
    # A signed page isn't asked about again
    n = length(ASKED)
    foreach(_ -> (frame(w); sleep(0.01)), 1:20)
    @test length(ASKED) == n
    hover()
    @test S.caption(v.data) == "Signed by Mark Kowalski on $(Dates.format(when, "d U yyyy"))" && haskey(v.parts, (:button, :clear))
    shot("signing-signed")
  end

  @testset "Clear takes the signature away and unlocks the page" begin
    K.act!(v, :clear, w)
    @test block() == ["name: Mark Kowalski", "email: mark@example.com"]
    @test !e.buf.fixed && !K.sealed(e.buf) && !occursin("request:", read(page, String))
    K.edit!(e.buf, (1, 0), (1, 0), "x")
    @test startswith(e.buf.lines[1], "x# 18")
    K.edit!(e.buf, (1, 0), (1, 1), "")
  end

  @testset "Cancel Request takes the page back and unlocks it" begin
    K.CHECK_EVERY[] = 3600.0
    K.act!(v, :send_ask, w)
    @test K.email_input(v).text == "mark@example.com"   # the block's own address now
    K.act!(v, :send, w)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test block()[end] == "request: 8" && e.buf.fixed
    # When the site can't be reached, the request stays, and so does the lock
    CANCEL_ANSWER[] = 0
    K.act!(v, :cancel_request, w)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test block()[end] == "request: 8" && e.buf.fixed && toast().title == "Ladder couldn't take the page back"
    CANCEL_ANSWER[] = 200
    K.act!(v, :cancel_request, w)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test !isempty(asked("POST", "/api/store/signings/8/cancel"))
    @test block() == ["name: Mark Kowalski", "email: mark@example.com"] && !e.buf.fixed && !occursin("request:", read(page, String))
    @test occursin("can't sign the page now", toast().words)
  end

  @testset "a request that the site cancelled or ended unlocks the page" begin
    K.act!(v, :send_ask, w)
    K.act!(v, :send, w)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test block()[end] == "request: 9"
    STATE["9"]["status"] = "ended"
    K.CHECK_EVERY[] = 0.0
    @test frames_until(() -> !K.sealed(e.buf), w)
    @test block() == ["name: Mark Kowalski", "email: mark@example.com"] && occursin("ended before Mark Kowalski signed it", toast().words)
    K.CHECK_EVERY[] = 3600.0
  end

  @testset "a page that the site refuses stays unlocked" begin
    SEND_ANSWER[] = 503
    K.act!(v, :send_ask, w)
    K.act!(v, :send, w)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test !e.buf.fixed && block() == ["name: Mark Kowalski", "email: mark@example.com"]
    @test toast().title == "Ladder couldn't send the page" && toast().words == "The store can't send emails yet."
    @test v.asking   # the field stays, to send again
    SEND_ANSWER[] = 201
  end

  @testset "the answer goes in the page that asked, after its tab changed" begin
    K.act!(v, :send, w)
    K.open!(e, other)
    @test frames_until(() -> isempty(K.SENDS), w)
    @test e.buf.path == other && e.buf.lines == ["# Other", ""] && !e.buf.fixed
    @test occursin("request: 10", read(page, String))
    @test K.load(page).fixed
  end
finally
  Store.transport[] = was.transport
  K.CHECK_EVERY[] = was.every
  K.SIGN_CLOCK[] = was.clock
  Store.vault[] = nothing
  Store.place[] = ""
  Store.forget!()
  K.untoast!(:signing)
  w === nothing || close(w)
  rm(dir, recursive=true, force=true)
end
