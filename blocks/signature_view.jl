# The view of a `signature` block
#
# A code block in the language `signature` is a place where a person signs
# the page with the mouse or the trackpad. signature.jl says how the block is
# written. The block shows a line to sign on, with a ✕ at its left end and
# the name of who signs right under it, as a paper form has. The box to sign
# in has no fill and no border. A block with no name has a field under the
# line to type it in.
#
#   - Press in the box and drag to draw. Each stroke is a line of the block,
#     so the file holds the signature, and ⌘Z takes back the last stroke.
#   - The first stroke writes the day and the time. From then on the block
#     says who signed and on which day.
#   - A stroke that leaves the box goes on when the mouse comes back. The
#     page's text doesn't select meanwhile, and the page doesn't scroll.
#   - While the mouse is over a signed block, a Clear button shows. It takes
#     the strokes and the day away, and ⌘Z brings them back.
#   - A page that can't be changed, like an email, takes no strokes.
#   - While the mouse is over a block that nobody signed, a Send for Signing
#     button shows. It asks for the signer's email address, and then
#     window/signing.jl sends the page to ladder.software, which emails them
#     a link to sign it. The page is locked from then on: it takes no change
#     but its signatures, until you cancel the request or clear the
#     signature. The box says that it waits, and Copy Link and Cancel Request
#     show under it. When they sign, their strokes come into the block.

@use "github.com/jkroso/Prospects.jl" @def
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe window_of focus with_theme handled draw ui ishovered cursor MouseScroll with_round_clip TextInput
@use "../files/pictures" picture
@use "../html" escape
@use "../html_runtime" wrap_live
@use "../markdown" words fence_lang
@use "./sheet" parts
@use "./signature" => Signatures
@use "./contact" => Contacts
@use Dates: Dates
@use "../base" exports...
@use "./sketch_view" exports...
@use "./schedule_view" exports...

export SIGNATURE, SIGN_STEP, sign_clock, SignatureView, SignArea, sign_area, signer_input, sign_wide,
       sign_scale, sign_place, signature_html, email_input, signer_email, SIGN_ACTIONS, SIGN_HERE, write_signature!

const SIGNATURE = Signatures.SIGNATURE
push!(BLOCK_ICONS, "pen")
const SIGN_STEP = 1.0   # how far the mouse moves, in the box's own measure, before a stroke gets a new place
"The clock that says when a block is signed. A test puts its own clock here."
const sign_clock = Ref{Function}(Dates.now)

"What a `signature` block shows: a box to sign in, and the name of who signs"
@def mutable struct SignatureView <: SemanticUI
  n::Int = 0                               # its place among the page's signatures
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  data::Signatures.Signature = Signatures.Signature()
  lines::Vector{String} = String[]         # the lines that `data` was read from
  draft::Any = nothing                     # the places of the stroke that's being drawn, or nothing
  asked::Bool = false                      # the block had no name once, so its field takes the name
  stay::px = 0px                           # how far the page was scrolled when the stroke started
  box::NTuple{4,Float64} = (0.0, 0.0, 0.0, 0.0)   # where the box was last drawn in the window
  parts::Dict{Any,Any} = Dict{Any,Any}()   # its box, its field and its button, kept between frames
  asking::Bool = false                     # the field for the signer's email address shows, with Send
  news::String = ""                        # what window/signing.jl says while it sends, or ""
end

"""
What the buttons that send a block to its signer do: `f(v, action)`, where
`action` is :send, :cancel_request or :copy_link. window/signing.jl puts its
function here.
"""
const SIGN_ACTIONS = Ref{Function}((v, action) -> nothing)

"""
The place of the signature that goes to its signer while Ladder writes its
page as HTML, as `(path, n)`, or nothing. That block is an empty place in the
HTML, where ladder.software puts the box to sign in.
"""
const SIGN_HERE = Ref{Any}(nothing)

"The box of a signature that's drawn in"
@def mutable struct SignArea <: SemanticUI
  of::Any = nothing
end

sign_area(v::SignatureView) = block_part!(() -> SignArea(of=v), v, :area)

"The text field that takes the name of who signs"
signer_input(v::SignatureView) = block_part!(v, :input) do
  TextInput(placeholder="Type your name", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"The text field that takes the email address of who signs, to send them the page"
email_input(v::SignatureView) = block_part!(v, :email) do
  TextInput(placeholder="Their email address", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"""
The address to send the block to: its `email:` line, or else the email of a
`contact` in the page whose name is the block's name, or else \"\"
"""
signer_email(v::SignatureView) = begin
  s = v.data
  isempty(s.email) || return s.email
  isempty(s.name) && return ""
  lines, i = editor(v).buf.lines, 1
  while i <= length(lines)
    t = lstrip(lines[i])
    i += 1
    (startswith(t, "```") && lowercase(fence_lang(t)) == Contacts.CONTACT) || continue
    j = something(findnext(l -> startswith(lstrip(l), "```"), lines, i), length(lines) + 1)
    for c in Contacts.contacts(lines[i:j-1])
      lowercase(Contacts.title(c)) == lowercase(s.name) && !isempty(Contacts.said(c, :email)) && return Contacts.said(c, :email)
    end
    i = j + 1
  end
  ""
end

reread!(v::SignatureView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  v.data = Signatures.signature(lines)
  # The field shows the name that the block has, as it does after ⌘Z takes some of it back
  i = signer_input(v)
  strip(i.text) == v.data.name || (i.text = v.data.name; i.anchor = i.cursor = length(i.text))
  v
end

"True for a signature in a page that's never changed, like an email. A page that's locked because a signature in it went to its signer is changed by its signatures."
page_fixed(v::SignatureView) = (b = editor(v).buf; readonly(b) || (b.fixed && !sealed(b)))

"True for a signature that takes no strokes: in a page that's never changed, or one that went to its signer, who signs it on ladder.software"
locked(v::SignatureView) = page_fixed(v) || Signatures.went(v.data)

"""
Write the block's lines as its `data` has them. A page that's locked because
a signature went to its signer takes it too, as only a signature changes it.
"""
write_signature!(v::SignatureView; typing=false) =
  sign_edit!(() -> write_block!(v, SIGNATURE, Signatures.written(v.data); typing), editor(v).buf)

"True while the page is drawn for paper. Printing puts the caret on no line."
on_paper(v::SignatureView) = editor(v).buf.caret[1] == 0

"""
True when a field under the box takes the name: the block has no name, or it
had none and the name was typed in the field. A signed block has no field.
"""
asks(v::SignatureView) = begin
  isempty(v.data.name) && (v.asked = true)
  v.asked && !Signatures.issigned(v.data) && !locked(v) && !on_paper(v)
end

"How wide the box is in the page: 420 px at the usual size of the text, and no wider than the page's text"
sign_wide(v::SignatureView) = (e = editor(v); min(px(Signatures.WIDE * e.zoom), e.width))

"How many px of the window one of the box's own measure is"
sign_scale(v::SignatureView) = v.box[3] > 0 ? v.box[3] / Signatures.WIDE : num(sign_wide(v)) / Signatures.WIDE

"The place in the box that's at `pos` in the window. A place outside the box has numbers that are outside it."
sign_place(v::SignatureView, pos) = (s = sign_scale(v); ((num(pos[1]) - v.box[1]) / s, (num(pos[2]) - v.box[2]) / s))

"""
How far down the box the page lays what comes under it, in the box's own
measure: just under the line to sign on, so the name is right under the line,
as on a paper form. The ink below the line goes on down to the box's foot.
"""
const SIGN_FOOT = Signatures.LINE + 2

# The box has no fill and no border: the line, its ✕ and the name under it say where to sign
describe(a::SignArea) = begin
  wide = sign_wide(a.of)
  Box(fixed(wide), height(wide * (SIGN_FOOT / Signatures.WIDE)), name="Box to sign in")
end

draw(ctx, size, ui::ConcreteRect, a::SignArea) = begin
  v = a.of
  # The ink can go below the line, past the end of the box's place in the page, to the box's foot
  tall = ui.width * (Signatures.TALL / Signatures.WIDE)
  v.box = (num(ui.left), num(ui.top), num(ui.width), num(tall))
  v.box[3] > 0 || return
  s = sign_scale(v)
  at(p) = (v.box[1] + p[1] * s, v.box[2] + p[2] * s)
  with_round_clip(ctx, ui.left, ui.top, ui.width, tall, 8px) do
    # The line to sign on, and the ✕ at its left end, as paper forms have
    trace(ctx, [at((Signatures.EDGE, Signatures.LINE)), at((Signatures.WIDE - Signatures.EDGE, Signatures.LINE))], colours.marker, 1.0)
    foreach(((from, to),) -> trace(ctx, [at(from), at(to)], colours.dim, max(1.0, 1.5s)), Signatures.CROSS)
    # The words go with the first stroke. A page that takes no strokes doesn't ask for one. A box that went
    # to its signer says that it waits for them.
    words = Signatures.waiting(v.data) ? "Waiting for " * (isempty(v.data.name) ? "the signer" : v.data.name) :
            !Signatures.issigned(v.data) && v.draft === nothing && !locked(v) ? "Sign here" : ""
    if !isempty(words)
      face = Face(SANS, "", 13px * editor(v).zoom, colours.faint, false)
      write_ink(ctx, words, v.box[1] + (v.box[3] - num(measure(face, words))) / 2, at((0.0, Signatures.LINE - 12))[2], face)
    end
    # The ink is the colour of the page's text, with round ends
    paint = ink(colours.ink, max(1.2, Signatures.INK * s))
    foreach(points -> draw_curve(ctx, at.(points), paint), v.data.strokes)
    v.draft === nothing || draw_curve(ctx, at.(v.draft), paint)
    Skia.sk_paint_delete(paint)
  end
end

cursor(a::SignArea) = locked(a.of) ? :arrow : :crosshair
cursor(::SignatureView) = :arrow

# A press in the box starts a stroke. The click goes on to the page, which takes the keyboard back from the
# name's field. With ⌥ held the page shows the block's lines, and a page that can't be changed takes no strokes.
onkey(a::SignArea, ev::KeyPress{Keys.mouse_left}) = begin
  v = a.of
  (only_held(v, Keys.opt) || locked(v) || v.box[3] <= 0) && return nothing
  v.draft === nothing || drop!(v)   # a stroke that no frame has taken yet
  v.draft = Signatures.Place[sign_place(v, ev.window.mouse)]
  v.stay = editor(v).scroll.offset
  nothing
end

# UI.jl gives the box each move of the mouse while its button is down, in the box or out of it
onmouse(a::SignArea, ev::MouseMove) = begin
  v = a.of
  v.draft === nothing && return nothing
  Keys.mouse_left in ev.window.keys || return handled
  p = sign_place(v, ev.position)
  hypot((p .- v.draft[end])...) >= SIGN_STEP && push!(v.draft, p)
  handled   # the drag is the signature's, so the page's text doesn't select
end

# The wheel doesn't scroll the page under a stroke that's being drawn
onscroll(a::SignArea, ::MouseScroll) = a.of.draft === nothing ? nothing : handled

"The mouse let go. The stroke that was drawn joins the signature, and the first stroke writes the day and the time."
drop!(v::SignatureView) = begin
  points = v.draft
  v.draft = nothing
  points === nothing && return v
  Signatures.sign!(v.data, points, sign_clock[]()) && write_signature!(v)
  v
end

block_tick!(v::SignatureView) = begin
  if v.draft !== nothing
    # The page stays where it was while a stroke is drawn, whatever scrolls it
    held(v, Keys.mouse_left) ? (editor(v).scroll.offset = v.stay) : drop!(v)
  end
  # What was typed in the field is written into the block as the name
  name = String(strip(signer_input(v).text))
  name == v.data.name && return v
  v.data.name = name
  write_signature!(v, typing=true)
end

describe(v::SignatureView) = begin
  e = editor(v)
  s = v.data
  signed = Signatures.issigned(s)
  input = signer_input(v)
  input.color = colours.ink
  w = window_of(v)
  typing = w !== nothing && w.focus === input
  with_theme(component_theme(e.zoom)) do
    # Under the box: who signed and when, or the field that takes the name, or the name. The words are
    # bigger in a page whose text is bigger, as the box is.
    size = 13px * e.zoom
    under = signed ? (Box(width(grow=grow), Text(Signatures.caption(s), size=size, family=SANS, color=colours.dim, wrap=WrapMode.words)),) :
            asks(v) ? (Box(fixed(min(sign_wide(v), 240px * e.zoom)), height(28px * e.zoom), padding(9px, 0px), radius(6px), background(colours.bg),
                           border(1px, :solid, typing ? colours.accent : colours.line), input), Box(width(grow=grow))) :
            (Box(width(grow=grow), Text(s.name, size=size, family=SANS, subfamily="Medium", color=colours.ink, wrap=WrapMode.words)),)
    went = Signatures.went(s)
    hovered = ishovered(v) && v.draft === nothing && !on_paper(v) && !page_fixed(v)
    # The buttons show while the mouse is over the block, and never on paper. Clear shows on a signed block. A block
    # that waits has Copy Link and Cancel Request. One that nobody signed has Send for Signing, once it has a name.
    buttons = signed && hovered ? (block_button!(v, :clear, :clear, words="Clear", tip=went ? "Take the signature away. The page unlocks." : "Take the signature away"),) :
              Signatures.waiting(s) && hovered ? (block_button!(v, :copy_link, :copy_link, words="Copy Link", tip="Copy the link that signs the page, to send it another way"),
                                                  block_button!(v, :cancel_request, :cancel_request, words="Cancel Request", tip="Make the link stop working, so they can't sign. The page unlocks.")) :
              !signed && !went && !v.asking && isempty(v.news) && hovered && !isempty(s.name) && isfile(e.buf.path) ?
                (block_button!(v, :send_ask, :send_ask, words="Send for Signing…", tip="Email $(s.name) a link to sign this page in a web browser"),) : ()
    rows = Any[Row(width(grow=grow), height(min=26px), child_gap=8px, Alignment.Center, under..., buttons...)]
    # A block that waits for its signer says, under the name, where it went
    Signatures.waiting(s) && push!(rows, Box(width(grow=grow), Text(Signatures.waiting_words(s), size=size, family=SANS, color=colours.dim, wrap=WrapMode.words)))
    if !isempty(v.news)
      push!(rows, Box(width(grow=grow), Text(v.news, size=size, family=SANS, color=colours.dim, wrap=WrapMode.words)))
    elseif v.asking && !signed && !went && !page_fixed(v)
      field = email_input(v)
      field.color = colours.ink
      push!(rows, Row(width(grow=grow), height(min=26px), child_gap=8px, Alignment.Center,
        Box(width(grow=grow), height(28px * e.zoom), padding(9px, 0px), radius(6px), background(colours.bg),
            border(1px, :solid, w !== nothing && w.focus === field ? colours.accent : colours.line), field),
        block_button!(v, :send, :send, words="Send", tip="Send the page to $(s.name)", bold=true),
        block_button!(v, :send_stop, :send_stop, words="Cancel", tip="Don't send the page")))
      who = isempty(s.name) ? "the signer" : s.name
      push!(rows, Box(width(grow=grow), Text("Ladder emails $who a link to sign this page in a web browser. They don't need an app or an account. " *
                                           "You can't change this page until they sign or you cancel.",
                                           size=size, family=SANS, color=colours.dim, wrap=WrapMode.words)))
    end
    # What's under the box starts and ends where the line to sign on does
    edge = sign_wide(v) * (Signatures.EDGE / Signatures.WIDE)
    Box(width(grow=grow), Alignment.Start,
      Column(fixed(sign_wide(v)), Alignment.Start, name="Signature",
        sign_area(v), Column(width(grow=grow), padding(0px, edge, 0px, edge), child_gap=6px, rows...)))
  end
end

# Clear takes the strokes and the day away in one change, so one ⌘Z brings them back. Send for Signing shows
# the field for the signer's address, with the address that the block or a contact gives. Send, Copy Link and
# Cancel Request are window/signing.jl's.
act!(v::SignatureView, action, w) = begin
  if action == :clear
    Signatures.clear!(v.data)
    write_signature!(v)
  elseif action == :send_ask
    v.asking = true
    field = email_input(v)
    isempty(strip(field.text)) && (field.text = signer_email(v); field.anchor = field.cursor = length(field.text))
    focus(field)
  elseif action == :send_stop
    v.asking = false
    focus(editor(v))
  elseif action in (:send, :cancel_request, :copy_link)
    Base.invokelatest(SIGN_ACTIONS[], v, action)
  end
  handled
end

# Return in the name's field gives the keyboard back to the page. Return in the field of the signer's address sends the page.
onkey(v::SignatureView, ev::KeyPress{Keys.enter}) = begin
  unmodified(ev) || return nothing
  w = window_of(v)
  v.asking && w !== nothing && w.focus === email_input(v) && return act!(v, :send, w)
  focus(editor(v))
  handled
end

"""
The signature as HTML: a picture of the line to sign on and the strokes, with
who signed and when under it. The block that goes to its signer is an empty place as big
as the box, where ladder.software's page lays the box to sign in.
"""
signature_html(e, v::SignatureView) = begin
  s = v.data
  if SIGN_HERE[] == (e.buf.path, v.n)
    return "<div class=\"diagram\">\n<div id=\"ladder-sign-here\" style=\"width: 420px; max-width: 100%; aspect-ratio: 420 / 130; margin: 0 auto; " *
           "border: 1px dashed #d8d0bd; border-radius: 8px\"></div>\n</div>" *
           (isempty(s.name) ? "" : "\n<p style=\"margin-top: -0.5em; font-size: 0.88em; color: #6b6259\">$(escape(s.name))</p>")
  end
  # As the editor shows it: no box, the line to sign on with its ✕, and the name right under the line
  picture = Signatures.svg(s, ink="var(--ld-ink, #2b2622)", line="none", mark="var(--ld-marker, #968870)")
  signed = Signatures.issigned(s)
  under = signed ? Signatures.caption(s) : s.name
  wrap_live("signature", "<div class=\"ld-sig\">\n$picture\n<div class=\"ld-sig-under\"><span>$(escape(under))</span></div>\n</div>", Dict("signed" => signed))
end

BLOCKS[SIGNATURE] = SignatureView
block_name(::Type{SignatureView}) = "Signature"
block_icon(::Type{SignatureView}) = "pen"
block_insert(::Type{SignatureView}) = ("Signature", ["```$SIGNATURE", "```", "", ""], (4, 0))
block_html(e, v::SignatureView) = signature_html(e, v)
