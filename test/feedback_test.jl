# Tests for feedback: the command Feedback makes a page in the feedback
# folder, and the page's own Send button sends its words to the store's site.
# When the site can't take them, Ladder starts an email with the same words.
# A fake site stands in for ladder.software, so nothing here uses the network,
# the Keychain, a mail app or the real feedback folder.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/feedback_test.jl`.

using Test, Dates
@use "../main" => K
@use "../window/store" => Store
@use "github.com/jkroso/UI.jl" frame Button
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/JSON.jl" => JSON

const ASKED = []          # (method, path, body, token) of each request to the fake site
const ANSWER = Ref(200)   # the status that the fake site gives
const OPENED = String[]   # each address that Ladder opened

fake(method, url, body, token) = begin
  push!(ASKED, (method, replace(url, Store.base() => ""), isempty(body) ? nothing : JSON.parse_json(body), token))
  (ANSWER[], ANSWER[] == 0 ? "" : "{\"ok\": true}")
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

toast() = (i = findlast(t -> t.key == :feedback, K.TOASTS); i === nothing ? nothing : K.TOASTS[i])

"The text that a web address's `s` stands for, with each %XX as its byte"
unpercent(s) = begin
  bytes, i = UInt8[], 1
  while i <= ncodeunits(s)
    s[i] == '%' ? (push!(bytes, parse(UInt8, s[i+1:i+2], base=16)); i += 3) : (push!(bytes, UInt8(s[i])); i += 1)
  end
  String(bytes)
end

"Type `text` on the line of a page of feedback that's for the words"
write_on!(e, text) = (K.edit!(e.buf, (K.FEEDBACK_LINE, 0), (K.FEEDBACK_LINE, 0), text); nothing)

"What the Send block of the page that shows has made: a Button, or a Text"
send_block(e, w) = begin
  frame(w)
  made = [x.value for (k, x) in e.nodes if k isa Tuple && k[1:2] == (:live, e.buf.path) && x isa K.Shown]
  isempty(made) || only(made) isa Button ? (isempty(made) ? nothing : only(made)) : nothing
end

was = (transport=Store.transport[], browser=Store.browser[])
dir = mktempdir()
w = nothing
try
  global w
  Store.transport[] = fake
  Store.browser[] = url -> (push!(OPENED, url); nothing)
  Store.vault[] = Dict{String,String}()
  Store.place[] = joinpath(dir, "store")
  Store.forget!()
  K.FEEDBACK_FOLDER[] = joinpath(dir, "feedback")
  doc = joinpath(dir, "doc.md")
  write(doc, "# Doc\n")
  e = K.build_editor(doc)
  w = K.window!(e, title="feedback test", size=(900px, 700px))
  frame(w)
  today = string(Dates.today())

  @testset "what a page of feedback sends" begin
    page = split(K.feedback_page("sam@example.com"), '\n')
    @test page[1] == "# Feedback on Ladder" && isempty(page[K.FEEDBACK_LINE]) && page[7] == "Answer me at: sam@example.com"
    @test K.feedback_words(page) == "" && K.feedback_answer(page) == "sam@example.com"
    @test split(K.feedback_page(), '\n')[7] == "Answer me at:" && K.feedback_answer(split(K.feedback_page(), '\n')) == ""
    page[K.FEEDBACK_LINE] = "The outline is great.\n\n```julia\n1 + 1\n```\n\nMore **words**."
    lines = split(join(page, '\n'), '\n')
    @test K.feedback_words(lines) == "The outline is great.\n\n```julia\n1 + 1\n```\n\nMore **words**."
    # Front matter stays at home, and an address that isn't one counts as none
    @test K.feedback_words(["---", "sent: 2026-12-08T12:31", "---", "", lines...]) == K.feedback_words(lines)
    @test K.feedback_answer(["Answer me at: not an address"]) == "" && K.feedback_answer(["answer me at:  lee@example.com "]) == "lee@example.com"
  end

  @testset "Feedback makes a page in the feedback folder and shows it" begin
    K.open_palette!(e, :feedback)   # it asks for nothing, so it runs at once
    path = joinpath(K.feedback_folder(), "$today.md")
    @test e.buf.path == path && isfile(path) && K.isfeedback(path) && !K.isfeedback(doc)
    @test read(path, String) == K.feedback_page()   # nobody is signed in to the store, so no address
    @test e.buf.caret == (K.FEEDBACK_LINE, 0)
    @test path in K.tab_paths(e)
    # The page's own code makes the button
    @test occursin("```ui\nnews = feedback_news()", read(path, String)) && occursin("onclick=button -> send_feedback!()", read(path, String))
    @test send_block(e, w) isa Button && K.feedback_news(e) == ""

    # A page that nobody wrote on shows again, and no second one is made
    K.open!(e, doc)
    K.feedback!(e)
    @test e.buf.path == path && readdir(K.feedback_folder()) == ["$today.md"]

    # Send on such a page sends nothing
    send_block(e, w).onclick(nothing)
    @test isempty(ASKED) && K.FEEDBACK[] === nothing && occursin("first", toast().words)
  end

  @testset "the Send button sends the page's words" begin
    path = e.buf.path
    write_on!(e, "The outline is great.")
    K.edit!(e.buf, (7, 13), (7, 13), " sam@example.com")
    send_block(e, w).onclick(nothing)
    @test K.FEEDBACK[] !== nothing && K.feedback_news(e) == "Sending…"
    @test occursin("The outline is great.", read(path, String))   # the page was saved first
    @test frames_until(() -> K.FEEDBACK[] === nothing, w)
    method, at, body, token = only(ASKED)
    @test (method, at, token) == ("POST", "/api/store/feedback", "")
    @test body["words"] == "The outline is great." && body["email"] == "sam@example.com"
    @test body["version"] == K.feedback_facts().version && !isempty(body["version"])
    @test toast().words == "Thanks. Ladder sent your feedback to its makers." && toast().kind == :news
    @test isempty(OPENED)

    # The page says that it went, in its file too, and has no button now
    lines = split(read(path, String), '\n')
    @test lines[1] == "---" && startswith(lines[2], "sent: $today") && lines[3] == "---" && lines[5] == "# Feedback on Ladder"
    @test e.buf.lines == lines && e.buf.saved == e.buf.version
    @test startswith(K.feedback_news(e), "Ladder sent this page to its makers on ") && send_block(e, w) === nothing
    K.send_feedback!(e)   # a page goes once
    @test length(ASKED) == 1 && K.FEEDBACK[] === nothing

    # Any other page stays at home
    K.open!(e, doc)
    K.send_feedback!(e)
    @test length(ASKED) == 1 && toast().title == "This page isn't in the feedback folder"
  end

  @testset "the next page of the day, with the address that's signed in to the store" begin
    Store.vault[]["lee@example.com"] = "tok-lee"
    mkpath(Store.home())
    write(Store.account_file(), "lee@example.com\n")
    Store.forget!()
    K.feedback!(e)
    @test e.buf.path == joinpath(K.feedback_folder(), "$today 2.md")
    @test e.buf.lines[7] == "Answer me at: lee@example.com"
  end

  @testset "when the site can't take the words, Ladder starts an email" begin
    path = e.buf.path
    write_on!(e, "Is 50% off & free?\nSecond line.")
    for status in (0, 404, 503)
      empty!(ASKED); empty!(OPENED)
      ANSWER[] = status
      K.send_feedback!(e)
      @test frames_until(() -> K.FEEDBACK[] === nothing, w)
      @test only(ASKED)[3]["email"] == "lee@example.com" && only(ASKED)[4] == ""   # the store's token stays at home
      url = only(OPENED)
      @test startswith(url, "mailto:hello@ladder.software?subject=Feedback%20on%20Ladder%20")
      @test !occursin(' ', url) && !occursin('\n', url) && count("&", url) == 1
      body = unpercent(last(split(url, "&body=")))
      facts = K.feedback_facts()
      @test startswith(body, "Is 50% off & free?\r\nSecond line.\r\n\r\nLadder $(facts.version)")
      @test isempty(facts.macos) || endswith(body, "macOS $(facts.macos)")
      @test toast().title == "Ladder couldn't send your feedback itself" && occursin("hello@ladder.software", toast().words)
      # The page hasn't gone, so it keeps its button
      @test K.feedback_news(e) == "" && !occursin("sent:", read(path, String)) && send_block(e, w) isa Button
    end
    ANSWER[] = 200
  end

  @testset "a page whose tab closed while it went is marked in its file" begin
    path = joinpath(K.feedback_folder(), "closed.md")
    write(path, replace(K.feedback_page(), "\n\n\n\n" => "\n\nWords.\n\n", count=1))
    K.mark_sent!(e, path, DateTime(2026, 12, 8, 9, 5))
    @test startswith(read(path, String), "---\nsent: 2026-12-08T09:05\n---\n\n# Feedback on Ladder\n")
    K.open!(e, path)
    @test K.feedback_news(e) == "Ladder sent this page to its makers on 8 December 2026 at 9:05. Thanks."
  end
finally
  Store.transport[], Store.browser[] = was.transport, was.browser
  Store.vault[], Store.place[] = nothing, ""
  Store.forget!()
  K.FEEDBACK[] = nothing
  K.FEEDBACK_FOLDER[] = ""
  K.untoast!(:feedback)
  w === nothing || close(w)
  rm(dir, recursive=true, force=true)
end
