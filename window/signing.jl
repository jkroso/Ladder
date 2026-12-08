# Pages sent for signing
#
# A `signature` block can go to the person who signs it. Its Send for Signing
# button asks for their email address. Then Ladder writes the page as HTML,
# as Export as HTML does, with an empty place where the block was, and sends
# it to ladder.software. The site keeps that copy, and emails the signer a
# link to sign.html, where they read the page and sign in the box with a
# finger or the mouse. They need no account and no app. LadderStore's
# signing.jl is the site's side, and README.md there lists its routes.
#
# Sending needs the sender to be signed in to ladder.software (Sign In To
# Store), so that nobody sends email through the site without an account.
#
# Once the page went, the block has `email:`, `sent:` and `request:` lines
# (see blocks/signature.jl), and the page is locked: `sealed` in buffer.jl.
# It takes no change but its signatures, so that the page stays as it was
# when it went. Cancel Request takes the page back from the site and unlocks
# it. Clear on a signed block takes the signature away and unlocks it too.
#
# While a page that's open waits, Ladder asks the site about each of its
# requests every `CHECK_EVERY` seconds, in a task of its own. When the signer
# has signed, their strokes come into the block, and a toast says so. When
# the request was cancelled or its link ended, the block forgets it, and the
# page unlocks.

@use Dates: Dates, DateTime
@use Base64: base64encode
@use "github.com/jkroso/UI.jl" redraw_in! focus clipboard! window_of
@use "../markdown" Kind
@use "../base" exports...
@use "../additions" exports...
@use "../blocks/signature" => Signatures
@use "../blocks/signature_view" exports...
@use "../page/page_extras" page_html
@use "./commands" open_palette!
@use "./store" => Store

export send_for_signing!, cancel_request!, copy_sign_link!, signing_tick!, page_to_sign, inline_pictures, page_heading,
       fill_request!, requests_in, SENDS, CHECKS, LINKS, CHECK_EVERY, SIGN_CLOCK

"How often Ladder asks ladder.software whether a page that's open is signed, in seconds"
const CHECK_EVERY = Ref(30.0)
"The clock that says when a page went. A test puts its own clock here."
const SIGN_CLOCK = Ref{Function}(Dates.now)

"""
What Ladder is asking ladder.software for the buttons of signature blocks:
the `view`, its `editor` and `path`, what it asks (`:send`, `:cancel` or
`:link`), the window `w`, the `address` for a send, and the `task`.
"""
const SENDS = Any[]

"""
For each request of a page that's open, by its number: when Ladder last asked
the site about it, and the task that's asking now, or nothing
"""
const CHECKS = Dict{String,Any}()

"The links that sign each request, by its number, as the site gave them"
const LINKS = Dict{String,String}()

"Wake the windows when a task is done, so that its answer is seen at once"
sign_wake() = (f = STARTUP_WAKE[]; f == C_NULL || ccall(f, Cvoid, ()))

"Ask the site in a task of its own, and wake the windows when it answers. The task gives `(status, said)`."
ask_site(method, path; body=nothing) = begin
  key = Store.token()   # read here, as the Keychain is the main task's
  Threads.@spawn begin
    got = try Store.request(method, path; body, key) catch; (0, Dict{String,Any}()) end
    sign_wake()
    got
  end
end

"The number of a request, as the site's JSON gives it: a whole number, which the JSON reader gives as a Float64"
request_number(x) = x isa Real && isinteger(x) ? string(Int(x)) : x isa AbstractString ? String(x) : ""

"A time that the site gives, in seconds since 1970 by UTC, as the Mac's own clock says it"
local_time(t::Real) = Dates.unix2datetime(t) + round(Dates.now() - Dates.now(Dates.UTC), Dates.Minute)

# --- the page that goes ------------------------------------------------------------------------

"The page's first heading, which says what it is better than its file's name, or else the file's name"
page_heading(b) = begin
  ks = kinds(b)
  for (i, k) in enumerate(ks)
    k.kind == Kind.heading && k.level == 1 && return String(strip(chop(b.lines[i], head=k.prefix, tail=0)))
  end
  title(b.path)
end

"The kind of picture that a file is, by its name, for a `data:` address"
const PICTURES = Dict(".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg", ".gif" => "image/gif",
                      ".webp" => "image/webp", ".svg" => "image/svg+xml", ".avif" => "image/avif")
"The most bytes that one picture can have to go in the page"
const MOST_PICTURE = 3_000_000

"""
The `html` with each picture that a file of the Mac gives, named from the
folder `dir`, in the page itself as a `data:` address. The signer's browser
has none of the Mac's files. A picture from the web stays as it is.
"""
inline_pictures(html::AbstractString, dir::AbstractString) =
  replace(html, r"(<img\b[^>]*?\bsrc=\")([^\"]+)(\")"i => s -> begin
    m = match(r"(<img\b[^>]*?\bsrc=\")([^\"]+)(\")"i, s)
    src = m[2]
    occursin(r"^(https?|data):"i, src) && return s
    path = joinpath(dir, replace(replace(src, "%20" => " "), "&amp;" => "&"))
    kind = get(PICTURES, lowercase(splitext(path)[2]), "")
    (isempty(kind) || !isfile(path) || filesize(path) > MOST_PICTURE) && return s
    m[1] * "data:" * kind * ";base64," * base64encode(read(path)) * m[3]
  end)

"""
The page of `e` as HTML for the signer of the block `v`: that block is an
empty place where the site puts the box to sign in. The code of each sum
that would show its code, not its value, goes in `unshown`.
"""
page_to_sign(e, v; unshown=String[]) = begin
  SIGN_HERE[] = (e.buf.path, v.n)
  html = try page_html(e; unshown) finally SIGN_HERE[] = nothing end
  # The copy that's signed is still: a script could change what it shows. The live parts of an export show their plain HTML without it.
  html = replace(html, r"<script\b[^>]*>.*?</script>\s*"is => "")
  inline_pictures(html, dirname(e.buf.path))
end

"""
What to say when the page would show the code of the sums `codes`, not their
values: a signer must see the amounts that they sign for
"""
unshown_words(e, codes) = begin
  code = first(codes)
  more = length(unique(codes)) - 1
  also = more == 0 ? "" : more == 1 ? " So does 1 more sum." : " So do $more more sums."
  if get(e.nodes, (:inline, e.buf.path, code, 1), nothing) isa Tuple
    "The sum `$code` shows an error, so the signer would see its code, not its value.$also Fix it, then click Send again."
  else
    "The sum `$code` hasn't shown its value yet, so the signer would see its code.$also Wait until it shows, then click Send again."
  end
end

# --- the buttons -------------------------------------------------------------------------------

"True while Ladder asks the site something for the block `v`"
sign_busy(v) = any(it -> it.view === v && !istaskdone(it.task), SENDS)

"""
Send the page of the block `v` to its signer, at the address in its field.
It's what the block's Send button does.
"""
send_for_signing!(v) = begin
  e, s = editor(v), v.data
  b = e.buf
  sign_busy(v) && return nothing
  address = String(strip(email_input(v).text))
  occursin(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", address) ||
    return news!(:signing, "", isempty(address) ? "Type the email address of $(s.name) first." : "“$(address)” isn't an email address.", lasts=10)
  unshown = String[]
  html = page_to_sign(e, v; unshown)
  isempty(unshown) || return news!(:signing, "Ladder didn't send the page", unshown_words(e, unshown), lasts=20)
  if !Store.signed_in()
    news!(:signing, "", "To send a page for signing, sign in to ladder.software with your email address. Then click Send again.", lasts=15)
    open_palette!(top_editor(e), :sign_in_to_store)
    return nothing
  end
  v.news = "Sending the page to $address…"
  task = ask_site("POST", "/api/store/signings", body=Dict("title" => page_heading(b), "html" => html, "name" => s.name, "email" => address))
  push!(SENDS, (view=v, editor=e, path=b.path, n=v.n, what=:send, w=window_of(v), address=address, task=task))
  redraw_in!(e, 0.1)
  nothing
end

"Take the page of the block `v` back from the site, so that its signer can't sign it, and unlock the page"
cancel_request!(v) = begin
  sign_busy(v) && return nothing
  isempty(v.data.request) && return nothing
  v.news = "Taking the page back…"
  task = ask_site("POST", "/api/store/signings/$(v.data.request)/cancel")
  push!(SENDS, (view=v, editor=editor(v), path=editor(v).buf.path, n=v.n, what=:cancel, w=window_of(v), address="", task=task))
  redraw_in!(editor(v), 0.1)
  nothing
end

"Copy the link that signs the page of the block `v`, to send it another way"
copy_sign_link!(v, w=window_of(v)) = begin
  id = v.data.request
  isempty(id) && return nothing
  if haskey(LINKS, id)
    w === nothing || clipboard!(w, LINKS[id])
    return news!(:signing, "", "Copied the link. Whoever has it can sign the page as $(v.data.name).", lasts=10)
  end
  sign_busy(v) && return nothing
  task = ask_site("GET", "/api/store/signings/$id")
  push!(SENDS, (view=v, editor=editor(v), path=editor(v).buf.path, n=v.n, what=:link, w=w, address="", task=task))
  nothing
end

SIGN_ACTIONS[] = (v, action) ->
  action == :send ? send_for_signing!(v) :
  action == :cancel_request ? cancel_request!(v) :
  action == :copy_link ? copy_sign_link!(v) : nothing

# --- the blocks of a page ----------------------------------------------------------------------

"Each signature block of the lines that went to its signer: `(first, last, signature)`, with the lines of its fences"
requests_in(lines) = begin
  out = Tuple{Int,Int,Signatures.Signature}[]
  i = 1
  while i <= length(lines)
    t = lstrip(lines[i])
    if startswith(t, "```")
      j = something(findnext(l -> startswith(lstrip(l), "```"), lines, i + 1), length(lines) + 1)
      if lowercase(strip(t[4:end])) == Signatures.SIGNATURE
        s = Signatures.signature(lines[i+1:j-1])
        Signatures.went(s) && push!(out, (i, j, s))
      end
      i = j + 1
    else
      i += 1
    end
  end
  out
end

"""
Change the signature block of the page `b` whose fences are on the lines `i`
and `j`: `f` changes its Signature, and its lines are written again. The
caret stays where it was, as when a block writes itself.
"""
rewrite_block!(f, b, i, j) = begin
  old = b.lines[i+1:j-1]
  s = Signatures.signature(old)
  f(s)
  new = Signatures.written(s)
  new == old && return true
  sign_edit!(b) do
    caret, anchor = b.caret, b.anchor
    edit!(b, line_end(b, i), line_end(b, j - 1), isempty(new) ? "" : "\n" * join(new, "\n"))
    by = length(new) - length(old)
    moved(p) = p[1] >= j ? (p[1] + by, p[2]) : p[1] > i ? (i, 0) : p
    b.caret, b.anchor = moved(caret), moved(anchor)
  end
  true
end

"Change the signature block of the page `b` that has the request `id`, as `rewrite_block!` does. True when there was such a block."
fill_request!(f, b, id) = begin
  k = findfirst(r -> r[3].request == id, requests_in(b.lines))
  k === nothing && return false
  i, j, _ = requests_in(b.lines)[k]
  j > length(b.lines) && return false   # a block that isn't closed
  rewrite_block!(f, b, i, j)
end

"Change the `n`th signature block of the page `b`, as `rewrite_block!` does. True when there was such a block."
fill_nth!(f, b, n) = begin
  span = block_lines(b, Signatures.SIGNATURE, n)
  span === nothing && return false
  rewrite_block!(f, b, span...)
end

"""
The page at `path`, as the window of `e` has it open, or as its file has it
when no tab shows it, so that an answer that comes after its tab closed
still goes in the file. Nothing when there's no such file.
"""
page_at(e, path) = e.buf.path == path ? e.buf : haskey(e.buffers, path) ? e.buffers[path] : isfile(path) ? load(path) : nothing

"""
Put what the site says of a request in the page `b`: the strokes, when it's
signed, or no request, when it was cancelled or its link ended. A toast says
what changed.
"""
take_answer!(b, id, said) = begin
  status = get(said, "status", "")
  strokes, at = get(said, "strokes", []), get(said, "signed", nothing)
  if status == "signed" && strokes isa AbstractVector && !isempty(strokes) && at isa Real
    name = Ref("")
    fill_request!(b, id) do s
      name[] = s.name
      Signatures.signed_there!(s, strokes, local_time(at))
    end && news!(:signing, "$(isempty(name[]) ? "The signer" : name[]) signed the page",
                 "Their signature is in $(page_heading(b)). The page stays locked. To change it, clear the signature.", lasts=20)
  elseif status in ("cancelled", "ended")
    name = Ref("")
    fill_request!(b, id) do s
      name[] = s.name
      Signatures.unsent!(s)
    end && news!(:signing, "", status == "ended" ?
                 "The link to sign $(page_heading(b)) ended before $(name[]) signed it, so the page is unlocked. Send it again to ask once more." :
                 "The request to sign $(page_heading(b)) was cancelled, so the page is unlocked.", lasts=20)
  end
  nothing
end

# --- each frame --------------------------------------------------------------------------------

"Do what each answer of the site says, for the buttons of signature blocks"
answers!() = begin
  done = filter(it -> istaskdone(it.task), SENDS)
  filter!(it -> !istaskdone(it.task), SENDS)
  for it in done
    v, e = it.view, it.editor
    status, said = try fetch(it.task) catch; (0, Dict{String,Any}()) end
    v.news = ""
    # The answer goes in the page that asked, whichever page the window shows now
    b = page_at(e, it.path)
    if it.what == :send
      if status in (200, 201) && b !== nothing
        id = request_number(get(said, "id", nothing))
        link = get(said, "link", "")
        link isa AbstractString && !isempty(id) && (LINKS[id] = link)
        v.asking = false
        name = v.data.name
        fill_nth!(b, it.n) do s
          s.email, s.sent, s.request = it.address, floor(SIGN_CLOCK[](), Dates.Minute), id
        end
        CHECKS[id] = (at=time(), task=nothing)
        news!(:signing, "Ladder sent the page to $name",
              "ladder.software emailed $(it.address) a link to sign it. The page is locked until $name signs or you cancel the request.", lasts=20)
      else
        toast!(:signing, "Ladder couldn't send the page", Store.trouble(status, said), lasts=20)
      end
    elseif it.what == :cancel
      if status in (200, 404, 410)
        # The site took it back, or has it no more: either way nobody can sign it now
        b === nothing || fill_nth!(Signatures.unsent!, b, it.n)
        news!(:signing, "", "ladder.software took the page back, so $(v.data.name) can't sign it now. The page is unlocked.", lasts=15)
      elseif status == 409 && b !== nothing
        # They signed it before it was taken back
        take_answer!(b, v.data.request, said)
      else
        toast!(:signing, "Ladder couldn't take the page back", Store.trouble(status, said) * " The request is still open, so the page stays locked.", lasts=20)
      end
    elseif it.what == :link
      link = get(said, "link", "")
      if status == 200 && link isa AbstractString && !isempty(link)
        LINKS[v.data.request] = link
        it.w === nothing || clipboard!(it.w, link)
        news!(:signing, "", "Copied the link. Whoever has it can sign the page as $(v.data.name).", lasts=10)
      else
        toast!(:signing, "Ladder couldn't get the link", Store.trouble(status, said), lasts=15)
      end
    end
    redraw_in!(e, 0)
  end
end

"""
Ask the site about each request of the pages that are open in the window of
`e`, once in `CHECK_EVERY` seconds, and put each answer in its page
"""
checks!(e) = begin
  Store.signed_in() || return nothing
  for b in Iterators.flatten(((e.buf,), values(e.buffers)))
    sealed(b) || continue
    for (_, _, s) in requests_in(b.lines)
      id = s.request
      c = get(CHECKS, id, nothing)
      if c !== nothing && c.task !== nothing
        istaskdone(c.task) || continue
        status, said = try fetch(c.task) catch; (0, Dict{String,Any}()) end
        CHECKS[id] = (at=c.at, task=nothing)
        status == 200 && take_answer!(b, id, said)
        redraw_in!(e, 0)
      elseif Signatures.waiting(s) && (c === nothing || time() - c.at >= CHECK_EVERY[])
        CHECKS[id] = (at=time(), task=ask_site("GET", "/api/store/signings/$id"))
      end
    end
  end
  nothing
end

"Each frame: the answers to the buttons of signature blocks, and the requests of the pages that are open"
signing_tick!(e) = begin
  isempty(SENDS) || answers!()
  checks!(e)
  isempty(SENDS) || redraw_in!(e, 0.2)
  nothing
end
each_frame!(signing_tick!)
