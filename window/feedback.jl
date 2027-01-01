# Feedback: pages that you write for Ladder's makers, and send with a button of the page

@use Dates: Dates, DateTime
@use "github.com/jkroso/UI.jl" redraw_in! focus
@use "../markdown" front_matter matter_keys after_matter fence_lang
@use "../base" exports...
@use "../additions" exports...
@use "../blocks/live_view" reads!
@use "./update" => Update
@use "./store" => Store
@use "../app/facts" => Facts

export feedback!, send_feedback!, feedback_news, feedback_tick!, feedback_folder, feedback_page, feedback_words,
       feedback_answer, feedback_facts, feedback_draft, isfeedback, mark_sent!, FEEDBACK, FEEDBACK_FOLDER, FEEDBACK_LINE, FEEDBACK_TO

# --- feedback --------------------------------------------------------------------------------
#
# The command Feedback makes a page in the feedback folder, which is in
# Ladder's folder in ~/Library/Application Support, and shows it in a tab. You
# write on it what's wrong, what's missing or what you like, for as long as
# you want: it's a file like any other, and it's still there the next day.
#
# The page ends in a Send button. The button isn't Ladder's: a live block of
# the page makes it, with two names that a window gives the code of its
# pages. `feedback_news()` says how far the page has got, and
# `send_feedback!()` sends the page that shows. See `feedback_page` for the
# block, and page_names.jl for the names.
#
# A click on Send saves the page, and sends its words to ladder.software in a
# task of its own. The site emails them to Ladder's makers. Then Ladder writes
# `sent:` and the time in the page's front matter, and the block says when the
# page went, in the button's place. To say more, run Feedback again for a new
# page.
#
# When the site can't take the words, as when the Mac has no network, Ladder
# starts an email to the makers in your mail app, with the same words in it.
# You send that one yourself. The page stays unsent, and keeps its button.
#
# What goes is what the page shows: its words, without the two lines that it
# started with, and the address on its "Answer me at:" line, which starts as
# the address that you signed in to the store with. The version of Ladder and
# the version of macOS go too. Nothing of your other pages or files goes.

"The address of Ladder's makers, for the email that Ladder starts when the site can't take feedback"
const FEEDBACK_TO = "hello@ladder.software"

"A test names a folder of its own here, to keep out of the real one"
const FEEDBACK_FOLDER = Ref("")
"The folder of the pages of feedback"
feedback_folder() = isempty(FEEDBACK_FOLDER[]) ? joinpath(Facts.support_dir(), "feedback") : FEEDBACK_FOLDER[]
"True when the file at `path` is a page of feedback"
isfeedback(path::AbstractString) = !isempty(path) && dirname(path) == feedback_folder()

"The heading that a page of feedback starts with"
const FEEDBACK_HEAD = "# Feedback on Ladder"
"What a page of feedback asks for, under its heading"
const FEEDBACK_ASKS = "Write what's wrong, what's missing or what you like under this line. Then click Send, and Ladder sends your words to its makers, with its version and your $(Sys.isapple() ? "macOS's" : Sys.iswindows() ? "Windows version" : "Linux version")."
"What starts the line of a page of feedback that has the address to answer"
const FEEDBACK_ANSWER = "Answer me at:"
"The line of a new page of feedback that you write on: the caret starts there"
const FEEDBACK_LINE = 5

"""
The text of a new page of feedback, with `email` as the address to answer.
Its last block is the Send button: code of the page's own, which you can read
with ⌘E on the block.
"""
feedback_page(email::AbstractString="") = """
$FEEDBACK_HEAD

$FEEDBACK_ASKS



$(rstrip("$FEEDBACK_ANSWER $email"))

```ui
news = feedback_news()
isempty(news) ? Button(label="Send", onclick=button -> send_feedback!()) : Text(news, size=page_text_size() * 1px)
```
"""

"True when `line` is the line of a page of feedback that has the address to answer"
answers(line) = startswith(lowercase(lstrip(line)), lowercase(FEEDBACK_ANSWER))

"""
The words of a page of feedback that go to Ladder's makers, from the page's
`lines`: all of them but the front matter, the two lines that the page
started with, the line with the address to answer, and the code of the Send
button. It's empty for a page that nobody has written on.
"""
feedback_words(lines) = begin
  kept, code = String[], false
  for line in after_matter(lines)
    fence = startswith(lstrip(line), "```")
    code && (code = !fence; continue)
    fence && lowercase(fence_lang(line)) == "ui" && (code = true; continue)
    (strip(line) in (FEEDBACK_HEAD, FEEDBACK_ASKS) || answers(line)) && continue
    push!(kept, String(line))
  end
  String(strip(join(kept, '\n')))
end

"The address to answer that a page of feedback gives on its \"Answer me at:\" line, or an empty string when it gives none that's an email address"
feedback_answer(lines) = begin
  i = findfirst(answers, lines)
  i === nothing && return ""
  address = strip(lstrip(lines[i])[ncodeunits(FEEDBACK_ANSWER)+1:end])
  occursin(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", address) ? String(address) : ""
end

"The version of Ladder that's running, as words, or an empty string when Ladder can't tell"
ladder_version() = begin
  v = Update.running()[2]
  v > v"0" ? string(v) : try String(Facts.app_version()) catch; "" end
end

"""
What goes with feedback: the `version` of Ladder and the version of `macos`,
as words. The site says macOS of the second, so Windows and Linux go with the
first. Linux's number is its C library's, which says how old the system is.
"""
feedback_facts() = begin
  m = Update.macos()
  system = m === nothing ? "" : string(m)
  Sys.isapple() ? (version=ladder_version(), macos=system) :
    (version=rstrip("$(ladder_version()) on $(Sys.iswindows() ? "Windows" : "Linux") $(Sys.islinux() && !isempty(system) ? "with glibc " : "")$system"), macos="")
end

"`text` as part of a web address: each byte that isn't a letter, a digit or one of -._~ is written as % and its number"
percent(text::AbstractString) =
  join(b in UInt8('a'):UInt8('z') || b in UInt8('A'):UInt8('Z') || b in UInt8('0'):UInt8('9') || b in b"-._~" ?
       string(Char(b)) : "%" * uppercase(string(b, base=16, pad=2)) for b in codeunits(text))

"""
The address that starts an email to Ladder's makers in a mail app, with the
`words` in it and the `facts` under them
"""
feedback_draft(words, facts) = begin
  subject = isempty(facts.version) ? "Feedback on Ladder" : "Feedback on Ladder $(facts.version)"
  under = join(filter(!isempty, [isempty(facts.version) ? "" : "Ladder $(facts.version)", isempty(facts.macos) ? "" : "macOS $(facts.macos)"]), ", ")
  body = isempty(under) ? String(words) : "$words\n\n$under"
  # An email's lines end in a return and a newline
  "mailto:$FEEDBACK_TO?subject=$(percent(subject))&body=$(percent(replace(body, r"\r?\n" => "\r\n")))"
end

# --- a new page of feedback ---

"The page of the feedback folder that nobody has written on or sent, or nothing"
blank_feedback() = begin
  dir = feedback_folder()
  for name in (isdir(dir) ? readdir(dir) : String[])
    endswith(name, ".md") || continue
    lines = try split(read(joinpath(dir, name), String), '\n') catch; continue end
    isempty(feedback_words(lines)) && !haskey(matter_keys(lines), "sent") && return joinpath(dir, name)
  end
  nothing
end

"A path in the feedback folder that no file has, named by the day: 2026-12-08.md, then \"2026-12-08 2.md\""
new_feedback_path() = begin
  dir, day = feedback_folder(), string(Dates.today())
  path, n = joinpath(dir, "$day.md"), 2
  while ispath(path)
    path = joinpath(dir, "$day $n.md")
    n += 1
  end
  path
end

"""
Start a page of feedback for Ladder's makers, and show it: write what's
wrong, what's missing or what you like on it, then click its Send button. A
page that you started and never wrote on shows again.
"""
feedback!(e) = begin
  e = top_editor(e)
  path = blank_feedback()
  if path === nothing
    mkpath(feedback_folder())
    path = new_feedback_path()
    write(path, feedback_page(Store.email()))
  end
  open!(e, path)
  b = e.buf
  length(b.lines) >= FEEDBACK_LINE && isempty(strip(b.lines[FEEDBACK_LINE])) && (b.caret = b.anchor = (FEEDBACK_LINE, 0))
  focus(e)
  touch!(e)
  nothing
end
add_command!(feedback!, title="Start a page of feedback for Ladder's makers: write what's wrong, what's missing or what you like, then click Send on the page")

# --- sending a page ---

"""
The page of feedback that Ladder is sending: its `path`, the editor `of` the
window that shows it, its `words`, the `email` to answer, the `facts` that go
with it, and the `task` that asks the site. Nothing while Ladder sends none.
"""
const FEEDBACK = Ref{Any}(nothing)

"""
Send the page of feedback that shows in the window of `e` to Ladder's makers.
It's what the page's Send button does. The page is saved first, so that its
file has what went.
"""
send_feedback!(e) = begin
  e = top_editor(e)
  b = e.buf
  isfeedback(b.path) || return news!(:feedback, "This page isn't in the feedback folder", "Run Feedback to start a page for Ladder's makers.", lasts=10)
  haskey(matter_keys(b.lines), "sent") && return nothing
  now = FEEDBACK[]
  (now === nothing || istaskdone(now.task)) || return nothing
  words = feedback_words(b.lines)
  isempty(words) && return news!(:feedback, "", "Write your feedback on the page first, then click Send.", lasts=10)
  save!(b)
  # The page and the app's own facts are read here, not in the task
  email, facts = feedback_answer(b.lines), feedback_facts()
  task = Threads.@spawn begin
    sent = try Store.feedback(words, email, facts.version, facts.macos) catch; false end
    wake = STARTUP_WAKE[]
    wake == C_NULL || ccall(wake, Cvoid, ())
    sent
  end
  FEEDBACK[] = (path=b.path, of=e, words=words, email=email, facts=facts, task=task)
  rerun!(e, :feedback)
  redraw_in!(e, 0.1)
  nothing
end

"""
What a page of feedback says in its Send button's place, for the page that
shows in the window of `e`: that Ladder is sending it, or when it went. It's
an empty string for a page that hasn't gone, which has the button.
"""
feedback_news(e) = begin
  reads!(e, :feedback)
  b = top_editor(e).buf
  f = FEEDBACK[]
  f !== nothing && f.path == b.path && return "Sending…"
  stamp = get(matter_keys(b.lines), "sent", "")
  isempty(stamp) && return ""
  at = tryparse(DateTime, stamp)
  "Ladder sent this page to its makers on $(at === nothing ? stamp : Dates.format(at, "d U yyyy \\a\\t H:MM")). Thanks."
end

"Where the line that says when a page of feedback went goes in the page's `lines`, and the text to put there"
sent_mark(lines, stamp) = front_matter(lines) == 0 ? ((1, 0), "---\nsent: $stamp\n---\n\n") : ((2, 0), "sent: $stamp\n")

"""
Write in the page of feedback at `path` that it went at `at`. A window that
has the page open changes its lines, so that ⌘Z and the caret stay right, and
saves it. A page that no window has is changed in its file.
"""
mark_sent!(e, path, at::DateTime=Dates.now()) = begin
  stamp = Dates.format(at, "yyyy-mm-ddTHH:MM")
  b = get(e.buffers, path, nothing)
  if b === nothing
    lines = try split(read(path, String), '\n') catch; return nothing end
    (line, _), text = sent_mark(lines, stamp)
    try write(path, join([lines[1:line-1]; chomp(text); lines[line:end]], '\n')) catch end
    return nothing
  end
  pos, text = sent_mark(b.lines, stamp)
  caret, anchor, down = b.caret, b.anchor, count('\n', text)
  edit!(b, pos, pos, text)
  b.caret, b.anchor = (caret[1] + down, caret[2]), (anchor[1] + down, anchor[2])
  save!(b)
  nothing
end

"""
Once the site has answered, write in the page that it went. When the site
couldn't take it, start an email with the same words, and say so.
"""
feedback_tick!(e) = begin
  f = FEEDBACK[]
  f === nothing && return
  istaskdone(f.task) || return redraw_in!(e, 0.2)
  FEEDBACK[] = nothing
  if (try fetch(f.task) catch; false end)
    mark_sent!(f.of, f.path)
    news!(:feedback, "", "Thanks. Ladder sent your feedback to its makers.")
  else
    Base.invokelatest(Store.browser[], feedback_draft(f.words, f.facts))
    news!(:feedback, "Ladder couldn't send your feedback itself",
          "It started an email to $FEEDBACK_TO with your words in it. Send that email from your mail app.", lasts=15)
  end
  rerun!(f.of, :feedback)
  redraw_in!(f.of, 0)
  nothing
end
each_frame!(feedback_tick!)
