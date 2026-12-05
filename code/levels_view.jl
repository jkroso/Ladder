# The ladder in the top bar, and the menu of the levels
#
# A page shows at two levels of abstraction. The lower is its symbols: the
# part with the caret shows the markup that the file holds. The higher is its
# graphics: what the symbols make, like bold words, a table or a chart. See
# "rich text and plain text" above for what each does. A Markdown file has
# three levels under its page, as any file of text has: its text, which is
# the page's lines as code, its bytes in hexadecimal, and its bits. So it has
# five: Bits, Hex, Text, Symbols and Graphics. The top bar of a document has a
# ladder, which goes up and down those levels. At the highest level it's a
# plain ladder. Under it, a rung of the ladder is coloured, to say how far
# down the window is: the lower the level, the lower the rung, and at the
# lowest level it's the bottom rung. A click on the ladder goes down a level
# from the highest, and up to the highest from any other, and ⌘E does too.
# While a takeoff, a schedule or a sketch fills the window, the click goes
# down to the lines that make it, and those lines fill the window as text. See
# `page_level!`. A file of text that's only shown has three levels, and a JSON
# file and a CSV file have four. Julia code has four of its own, and while the
# caret is in a `julia` code block the ladder is about that block. While the
# mouse is over the ladder, a menu with a row for each level drops down from
# it. See "the menu of the levels".

@use "github.com/jkroso/Prospects.jl" @def
@use Colors: RGBA
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe window_of focus handled rect show_tooltip! hide_tooltip! ishovered cursor redraw_in! sync_mouse! popup! close_popup! popups
@use "../markdown" words
@use "../blocks/sheet" parts
@use "../base" exports...
@use "./julia_levels" exports...
@use "../blocks/json_view" exports...
@use "../files/file_view" exports...
@use "../blocks/live_view" exports...
@use "../blocks/check_view" exports...
@use "../files/email_view" exports...
@use "../term/terminal_view" term_page
@use "../files/webpage_view" html_page
@use "../files/pictures" pdf_page

export MODE_W, TITLE_ROOM, level_picture, mode_part, page_levels, mode_tall, FILE_LEVELS, PAGE_LEVELS, BLOCK_LEVELS, MD_LEVELS, MD_VIEWS, md_file, md_level!,
       LEVELS_KEY, OPENS_IN, level_part, other_level, click_level, level_names, stop_tip,
       slide!, openness, drop!, short_name, menu_w, tag_reach, ladder_place, LadderHold, strip_shadow, tag_shadow, TAG_LINK, level_rung, rung_line, RUNGS, LEVEL_ROW_H, RUNG_GAP, go!, plain!, low, block_lang, block_span, page_level!,
       lower!, widen!, confine!, refill!, LoweredState

const MODE_W = 30px   # the room that the picture takes in the top bar
const TITLE_ROOM = 160px   # the least room that the file's name keeps in the top bar of a narrow window

describe(m::Mode) = begin
  ishovered(m) || (m.quiet = false)
  drop!(m, slide!(m))
  level_picture(m)
end

"How tall `m` is: 28px in the top bar, or as tall as the buttons of the page's own toolbar while it's there"
mode_tall(m::Mode) = crumb_in_page(editor(m)) ? m.tall : 28px

"""
The picture that `m` shows in the top bar: a ladder of `RUNGS` rungs, in its
middle. It's the top of the menu's ladder: the menu drops down with its top
row on the picture, and its ladder has the picture's rungs where the picture
has them, so nothing moves as it opens. The rails run on `RAIL_END` past the
top rung and the bottom rung. Under the highest level, the rung of the level
that the window is at is coloured, as the menu colours the rung of that
level: see `level_rung`. At the highest level none is.
"""
level_picture(m::Mode) = begin
  e = editor(m)
  tall = mode_tall(m)
  now = low(e) ? level_rung(e) : 0
  ladder = Stack(width(MODE_W), height(tall), Alignment.Center, name="Ladder",
    Box(width(MODE_W), height((RUNGS - 1) * RUNG_GAP + 2RAIL_END), rails(colours.dim)),
    (rung_line(r == now, (r - (RUNGS + 1) ÷ 2) * RUNG_GAP) for r in 1:RUNGS)...)
  Box(width(MODE_W), height(tall), radius(6px), Alignment.Center, background(ishovered(m) ? colours.hover : clear),
      name=low(e) ? "Plain text" : "Rich text", ladder)
end

const RUNGS = 5        # how many rungs the ladder in the top bar has
const LEVEL_ROW_H = 28px     # how high a row of the menu is
const RUNG_GAP = 4px   # how far apart the rungs of the ladder are, in the top bar and in the menu: a seventh of a row
const RAIL_END = 2px   # how far the rails run on past the rungs at the ends of the ladder

"""
A rung of the ladder, `y` under the middle of the room that it's in. It's as
wide as the rails are apart, from the outside of one to the outside of the
other. It's 1 high, in the colour of the rails, or darker while `over`, the
mouse is over its row. The rung of the window's level, `lit`, is 2 high, in
the accent colour.
"""
rung_line(lit, y=0px; over=false) =
  Box(width(8px), height(lit ? 2px : 1px), offset_y=y, name=lit ? "Rung" : "",
      background(lit ? colours.accent : over ? colours.ink : colours.dim))

"""
The rung of the ladder in the top bar that the window's level is at, counted
from the top: 1 at the highest level, and `RUNGS`, the bottom rung, at the
lowest. The levels between them are spread over the rungs between, so the
coloured rung is as far down the ladder as the level's row is down the menu.
The highest level has no coloured rung, so the top rung is never coloured.
"""
level_rung(e) = begin
  n, now = length(levels(e)), level(e)
  now >= n && return 1
  clamp(1 + round(Int, (n - now) * (RUNGS - 1) / (n - 1)), 2, RUNGS)
end

cursor(::Mode) = :hand
# The picture's tip is at the left of the tag of the top row of the menu that drops down from it, as the tips of the rows are, so it never covers the menu
onmouse(m::Mode, ev::MouseMove) = begin
  m.quiet && return nothing
  left, top, w, h = m.rect
  reach = tag_reach(editor(m), length(levels(editor(m))))
  show_tooltip!(ev.window, tip_label(tip(m)), left + w - reach, top, reach, h, placement=:left, gap=6px)
  nothing
end
# A block that the click makes fill the window again keeps the keyboard that it took
# What shows the front matter, like the top of an email, keeps the keyboard, so the ladder stays its own
onkey(m::Mode, ::KeyPress{Keys.mouse_left}) = (e = editor(m); level!(e); hush!(m); full_block(e) === nothing && head_in_charge(e) === nothing && focus(e); handled)
# The tip says what a click does, as the count's tip does
tip(m::Mode) = (e = editor(m); stop_tip(e, other_level(e)))

"The ladder for the top bar. A document has one, and so have a file of text that's only shown and a file of Julia code. It's about the part of the page that the caret is in: see `level_part`."
mode_part(e) = e.buf.view == :markdown || !isempty(file_views(e.buf)) || julia_file(e.buf) ? (node!(Mode, e, :mode),) : ()

"""
The ladder for the toolbar of a page that has the file's path in
it, like a video's or a PDF's, or nothing. Such a page runs up to the window's
top, and the top bar has only its left end, so the picture isn't there: see
`crumb_in_page`. It's `tall` high, as the toolbar's buttons are. It's nothing
for a file with no levels, as the top bar would have none.
"""
page_levels(e, tall=28px) = begin
  crumb_in_page(e) || return nothing
  m = mode_part(e)
  isempty(m) && return nothing
  only(m).tall = tall
  only(m)
end

# --- the menu of the levels ----------------------------------------------------------------------
#
# What the window shows can have more than two levels. A file of text that's
# only shown has three: its bits, its bytes in hexadecimal, and its text. A
# JSON file has the tree of its values over those, and a CSV file has its
# table. A Markdown file has the two levels of its page over them. Julia code
# has four, in a file or in a `julia` code block of a page, and they're levels
# of what the code comes to when it runs: its assembly, its LLVM code, its
# inferred code, and its value.
# So while the mouse is over the ladder in the top bar, the ladder runs on
# down from there, over the page, in a narrow strip: that's the menu of the
# levels. It has a row for each level, with the highest at its top. A row has
# a rung of the ladder, and a tag with the short name of its level hangs from
# the rung, at its left. Six more rungs are between the rungs of two levels,
# and the ladder's ends are the ends of the ladder in the top bar. The ladder has the fine lines of the one in the top
# bar, and its rails are where that one's are. The tag of the level that the
# window shows is filled with the accent colour, and its rung is coloured.
# The menu's right end is the picture's, and its top row is on the picture.
# The menu floats over the bar and the page, so nothing in the bar moves. A
# shadow lifts it a little off the page. Beside the outline, the ladder is at
# the page's right edge, so the menu drops down over the page that it's
# about, and it stays there while the menu is open: see `ladder_place`. The
# tip of a row is at the left of its tag.
#
# A click on a row goes to its level, and so does a drag along the menu. The
# top row lies where the picture is, so it's under the mouse as the menu
# drops down from there. A click on it while the window is at the highest
# level goes one level down, as a click on the picture would. So with two
# levels, a click on the picture still goes to the other level.
# ⌘E goes one level down from the highest level, and to the highest level
# from any other. The tip of a row says what a click on it does.
#
# The levels belong to a part of the window, not to the window. The top bar
# asks one part for them: the part that the caret is in. See `level_part`.
# `levels`, `level` and `level!` are functions of a part. A part that has no
# levels of its own passes each of them to the part that it's in, so the
# nearest part up the tree answers. A block of Julia code answers for itself:
# see "what Julia code ran, down a level". The document answers for every
# other part of a page, for a block that fills the window, and for a file. So
# with the caret in a `julia` code block, the menu has the four levels of
# that block, and with the caret in the page's text it has the five of the
# Markdown file. A part gets levels of its own with a method of each of the
# three functions.

const FILE_LEVELS = ("the file's bits", "the file's bytes in hexadecimal", "the file's text")   # and the tree or the table over them
const PAGE_LEVELS = ("the symbols of the part with the caret", "the graphics that the symbols make")
const BLOCK_LEVELS = ("the symbols that make this", "the graphics that the symbols make")
const MD_LEVELS = (FILE_LEVELS..., PAGE_LEVELS...)   # a Markdown file: its bits, its bytes, its text, then the two levels of its page
const MD_VIEWS = (:bits, :hex, :text, :markdown)     # how a Markdown file shows at each of its levels, from the lowest. The page is two levels.

"""
True when `b` is a Markdown file on the Mac, at any of its levels: its page,
its text, its bytes in hexadecimal or its bits. A page that isn't a file of
its own, like one from a web server, an email or what an agent said, has only
the two levels of a page. So has a page of the browser folder, which is a copy
of a web page.
"""
md_file(b::Buffer) = b.view in MD_VIEWS && ismarkdown(b.path) && isfile(b.path) && !in_browser(b.path) && !is_reply(b.path)
const LEVELS_KEY = :levels
const OPENS_IN = 0.14    # seconds for the menu to drop down from the picture

"""
The part of the window that the top bar asks for its levels: what shows the
front matter, like the top of an email, while it or a part of it has the
keyboard or the caret is on it, the `check` block that the caret is on or in,
the block of Julia code that the caret is in, or the document when the caret
is in no such block.
While a block fills the window, the caret is out of sight, and the document
answers for that block.
"""
level_part(e) = begin
  b = e.buf
  full_block(e) === nothing && (h = head_in_charge(e)) !== nothing && return h
  full_block(e) === nothing && (v = check_in_charge(e)) !== nothing && return v
  c = full_block(e) !== nothing ? nothing : julia_file(b) || !caretless(b) ? julia_part(e, b.caret[1]) : nothing
  c === nothing ? node!(Document, e, :document) : c
end

"""
The levels of abstraction that `node` can show at, from the lowest to the
highest. Each is what shows there, as the tip of its stop says it. A part of
the window with no levels of its own gives those of the part that it's in.
"""
levels(node::SemanticUI) = levels(node.parent)
"The level that `node` shows at: its place in `levels(node)`"
level(node::SemanticUI) = level(node.parent)
"Show `node` at level `i` of `levels(node)`"
level!(node::SemanticUI, i::Int) = level!(node.parent, i)

# The window is at the top of the tree. It has no levels of its own, and answers with those of the part that the top bar asks.
levels(e::Editor) = levels(level_part(e))
level(e::Editor) = level(level_part(e))
level!(e::Editor, i::Int) = (level!(level_part(e), i); e)

# The document answers for a page, for a block that fills the window, and for a file with more than one way to show
levels(d::Document) = begin
  e = editor(d)
  b = e.buf
  full_block(e) === nothing || return BLOCK_LEVELS
  md_file(b) && return MD_LEVELS
  views = file_views(b)
  isempty(views) && return PAGE_LEVELS
  views == FILE_VIEWS[1:3] && return FILE_LEVELS
  custom = file_custom_label(b.path)
  top = !isempty(custom) ? custom :
        json_page(b) ? "the tree of the file's values" : html_page(b) ? "the page that the HTML makes" :
        term_page(b) ? "the terminal that the file keeps" : chat_page(b) ? "the session that the file keeps" :
        cut_page(b) ? "the video editor for the file" :
        art_page(b) ? "the image editor for the file" :
        pdf_page(b) ? "the PDF editor for the file" : "the file's table"
  # A file of bytes with a view of its own has no text level
  Tuple(v == :file ? top : FILE_LEVELS[findfirst(==(v), FILE_VIEWS)] for v in views)
end

level(d::Document) = begin
  e = editor(d)
  b = e.buf
  full_block(e) === nothing || return 2
  # A Markdown file's page is its two highest levels
  md_file(b) && return b.view == :markdown ? (e.plain ? 4 : 5) : findfirst(==(b.view), MD_VIEWS)
  views = file_views(b)
  isempty(views) && return e.plain ? 1 : 2
  something(findfirst(==(b.view), views), length(views))
end

level!(d::Document, i::Int) = begin
  e = editor(d)
  i == level(d) && return d
  b = e.buf
  if full_block(e) === nothing && md_file(b)
    i <= 3 && (md_level!(e, MD_VIEWS[i]); return d)
    # The page has two levels, so it goes to the other one
    b.view == :markdown && (page_level!(e); return d)
    # Up to the page, which shows at the level that was clicked, at the same place in the file
    plain!(e, i == 4, hold=false)
    md_level!(e, :markdown)
    return d
  end
  views = file_views(b)
  # A page has two levels, so it goes to the other one
  isempty(views) ? page_level!(e) : file_level!(e, views[i])
  d
end

"""
Show the Markdown file of the page at the level `view`: :bits, :hex, :text,
or :markdown for its page. The page and the file's text are the same lines, so
a step between them keeps the caret, the selection and what ⌘Z undoes, and a
change that isn't saved stays that way. The bits and the bytes are read from
the file, so the page writes a change first, as a file's text does. From the
bits or the bytes, the page reads the file again. The window stays at the
same place in the file. Lines of a block that fill the window go back among
the page's lines first: see `lower!`.
"""
md_level!(e, view::Symbol) = begin
  b = e.buf
  b.view == view && return e
  state_of(e, LoweredState).kept === nothing || widen!(e)
  # Bytes that you changed are written first, as the page reads the file again
  bytes_page(b) && dirty(b) && (save!(b); empty!(b.undo); empty!(b.redo))
  at = place_in_file(e)
  # A page with a line too long to colour as code shows its text cut short, and only shown, as a file of text with one does: see `text_look`
  same = view == :markdown ? text_source(b) : view == :text && b.view == :markdown && editable_text(b.path) && !any(too_long, b.lines)
  if same
    clean = b.saved == b.version
    b.view = view
    # Each line is read again as what it is at its new level
    b.version = (stamp[] += 1)
    clean && (b.saved = b.version)
  elseif view == :markdown
    page = load(b.path)
    b.lines, b.disk, b.told, b.sent, b.fixed, b.about = page.lines, page.disk, page.told, page.sent, page.fixed, ""
    b.view, b.caret, b.anchor = :markdown, page.caret, page.anchor
    b.saved = b.version = (stamp[] += 1)
    empty!(b.undo); empty!(b.redo)
  else
    # What ⌘Z undoes is a change to the page's lines, and the lines at the new level are others
    b.view == :markdown && (save!(b); empty!(b.undo); empty!(b.redo))
    return file_level!(e, view)
  end
  empty!(b.others)
  e.scroll.offset = 0px
  line = line_of_byte(b, at)
  line > 1 && hold!(e, line, 0px)
  focus(e)
  e
end

"The level that ⌘E goes to: one down from the highest level, and the highest level from any other"
other_level(node) = (n = length(levels(node)); level(node) == n ? n - 1 : n)

"""
The level that a click on the row of level `i` goes to: its own level. The
top row lies where the picture in the top bar is, so while the window is at
the highest level, a click on it goes down a level, as a click on the picture
does.
"""
click_level(node, i::Int) = (n = length(levels(node)); i == n == level(node) ? n - 1 : i)

"What each level of the part that the top bar asks shows, as the tips of the rows of the menu say it. An email with HTML has its own words for its two levels."
level_names(e) = level_part(e) isa Document && full_block(e) === nothing && sent_html(e) !== nothing ? SENT_LEVELS : levels(e)

"""
What the tip of the row of level `i` in the menu says. The row of the level
that the window is at says what the window shows, and what a click on it does
when a click does something. Each other row says what a click on it does.
"""
stop_tip(e, i::Int) = begin
  ls, now = level_names(e), level(e)
  # An email that can't show as it was sent shows its words at both levels, and its ladder says why
  ls === SENT_LEVELS && i == now == 2 && (why = sent_problem(e)) !== nothing && return why
  # The stop of the other level of an email with HTML says plainly what a click on it shows
  ls === SENT_LEVELS && i != now && return (i == 2 ? "Show HTML email" : "Show plain text email") * hint(e, :plain)
  to = click_level(e, i)
  shows = "The window shows $(ls[now])"
  to == now && return shows
  steps = abs(to - now)
  go = "$(to > now ? "up" : "down") $(steps == 1 ? "a level" : "$steps levels")"
  words = i == now ? "$shows. A click goes $go" : "Go $go, to $(ls[to])"
  to == other_level(e) ? words * hint(e, :plain) : words
end

"What the window keeps of where the ladder was when its menu opened: see `ladder_place`"
@def mutable struct LadderHold
  dist::Union{Nothing,px} = nothing   # how far the ladder's right end was from the window's right edge, or nothing while the menu is closed
end

"""
How far the right end of the ladder is from the window's right edge, or
nothing for its own place among the buttons at the right end of the top bar.
`outline` is how much of the window the outline takes. Beside the outline,
the ladder is at the page's right edge, 8px from the outline, so the menu
that drops down from it lies over the page that it's about. While the menu is
open, the ladder stays where it was when the menu opened. A level with no
outline, like a Markdown file's text, would move it from under the mouse.
"""
ladder_place(e, outline) = begin
  hold = state_of(e, LadderHold)
  l = get(e.nodes, LEVELS_KEY, nothing)
  if l === nothing || !(l.open || openness(l) > 0)
    hold.dist = nothing
    return outline > 0px ? outline + 8px : nothing
  end
  if hold.dist === nothing
    r = rect(e.nodes[:mode])   # where the ladder was in the last frame
    hold.dist = r === nothing ? (outline > 0px ? outline + 8px : nothing) : window_size(e)[1] - r.left - r.width
  end
  hold.dist
end

"""
Open the menu of the levels while the mouse is over `m`, the picture in the
top bar, and close it when the mouse leaves. The menu drops down from the
picture, with its top row on the picture. It's a part of `m`, so the mouse
is over `m` while it's over the menu. Returns the menu.
"""
slide!(m::Mode) = begin
  e = editor(m)
  l = get!(() -> own!(m, Levels()), e.nodes, LEVELS_KEY)
  over = ishovered(m)
  if over != l.open
    # It opens or closes from where it is, so a mouse that comes back while it closes opens it again from there
    l.from, l.since, l.open = openness(l), time(), over
    l.pressed = -1
  end
  # A window hears nothing of a mouse that has left it, and the top bar is at its edge. So while the menu
  # is open, the window looks where the mouse is, and soon looks again.
  w = window_of(m)
  l.open && w !== nothing && !isempty(w.glfw) && (sync_mouse!(w); redraw_in!(m, 0.2))
  l
end

"How far the menu of the levels is open, from 0 for the picture to 1. It drops down quick at first, then slower, and closes the same way."
openness(l::Levels) = begin
  t = clamp((time() - l.since) / OPENS_IN, 0.0, 1.0)
  k = 1 - (1 - t)^2
  l.open ? l.from + (1 - l.from) * k : l.from * (1 - k)
end

"""
Show the menu `l` under `m`, the picture in the top bar, while it's open and
while it closes, and take it away once it has closed. It floats over the bar
and the page. Its right end is the picture's, and its top row is on the
picture, with its middle at the picture's. A row is `LEVEL_ROW_H` high, and the
picture can be lower, in a page's own toolbar: then the menu's top is over
the picture's by half the difference. It goes with the picture: when
the picture goes out of sight, so does the menu.
"""
drop!(m::Mode, l::Levels) = begin
  w = window_of(m)
  w === nothing && return
  shown = any(p -> p.key == LEVELS_KEY, popups(w))
  if l.open || openness(l) > 0
    # Moved up over the picture by as much as the picture is tall, and by half of what a row has more
    tall = mode_tall(m)
    shown || popup!(w, l, anchor=m, placement=:below_end, gap=-(tall + (LEVEL_ROW_H - tall) / 2), key=LEVELS_KEY, modal=false)
  else
    shown && close_popup!(w, LEVELS_KEY)
  end
  nothing
end

"A short name for each level, for its row of the menu"
const SHORT_NAMES = Dict(
  "the symbols of the part with the caret" => "Symbols", "the graphics that the symbols make" => "Graphics",
  "the symbols that make this" => "Symbols", "the file's bits" => "Bits", "the file's bytes in hexadecimal" => "Hex",
  "the file's text" => "Text", "the tree of the file's values" => "Tree", "the file's table" => "Table",
  "the page that the HTML makes" => "Page", "the terminal that the file keeps" => "Terminal",
  "the session that the file keeps" => "Session", "the video editor for the file" => "Video",
  "the image editor for the file" => "Image", "the PDF editor for the file" => "PDF",
  "the assembly of what you run" => "Assembly", "the LLVM code of what you run" => "LLVM",
  "the inferred code of what you run" => "Inferred", "the value of what you run" => "Value",
  "the checks as lines of Julia" => "Code", "each check, with what it found" => "Results", "a dot for each check" => "Dots",
  "the plain text email" => "Plain text", "the HTML email" => "HTML",
  "every field of the email's header" => "All fields", "the email's subject, sender and date" => "Summary")

"The short name of the level that the words `s` say, for its row of the menu. A level with no short name of its own has the last word of `s`."
short_name(s) = get(SHORT_NAMES, s, uppercasefirst(String(last(split(s)))))

"""
The font of the names on the tags of the menu, in the weight `weight`. The
name of the window's level is in the medium weight, and the others are in the
regular weight, which is thinner. So the menu is as wide as the medium weight
needs.
"""
menu_face(weight="Medium") = Face(SANS, weight, TAG_TEXT, colours.ink, false)

const TAG_TEXT = 12px   # the size of the names on the tags
const TAG_H = 20px      # how high a tag is
const TAG_PAD = 8px     # the room between a tag's edge and its name, at each end
const TAG_LINK = 6px    # how long the line from a tag to its rung is

"""
The shadow under the strip of the ladder in the menu, which lifts the menu
just off the page. The tags have a smaller one. A dark page needs a darker
shadow, or it doesn't show.
"""
strip_shadow() = shadow(0, 2, 6, RGBA(0, 0, 0, dark_page() ? 0.3 : 0.12))
"The shadow under a tag of the menu: see `strip_shadow`"
tag_shadow() = shadow(0, 1, 4, RGBA(0, 0, 0, dark_page() ? 0.4 : 0.16))

"How wide the tag with the name `words` in the weight `weight` is: the name, the room at each end, and its edge, which is 1 wide"
tag_w(words, weight="") = measure(menu_face(weight), words) + 1px + 2TAG_PAD + 2px

"How far the left end of the tag in the row of level `i` is from the right end of the menu. The tip of the row points at that end of the tag, so a short name's tip is as near its tag as a long one's."
tag_reach(e, i) = tag_w(short_name(level_names(e)[i]), i == level(e) ? "Medium" : "") + TAG_LINK + MODE_W

"How wide the menu of the levels of `e` is: its widest tag, the line from the tag to its rung, and the strip of the ladder"
menu_w(e) = maximum(tag_w(short_name(n), "Medium") for n in level_names(e)) + TAG_LINK + MODE_W

describe(l::Levels) = begin
  e = editor(l)
  n = length(levels(e))
  # A row for each level. A page that fills the window with a block, or a file of another kind, can have a different number.
  length(l.stops) == n || (l.stops = Any[own!(l, Stop(level=i)) for i in 1:n])
  tall = LEVEL_ROW_H
  time() - l.since < OPENS_IN && redraw_in!(l, 1/60)
  full = n * tall
  # It drops down from the picture, so the top row stays where the picture is
  now = tall + (full - tall) * openness(l)
  wide = menu_w(e)
  # The strip of the ladder is as wide as the picture, with its right end at the picture's, so its rails go on from the picture's
  strip = Row(fixed(wide), height(full), Alignment.Start,
    Box(width(grow=grow), height(1px)),
    Box(fixed(MODE_W), height(full), radius(7px), background(colours.float), border(1px, :solid, colours.line)))
  # It's cut off at its foot while it drops down. Open, it's whole, so the shadows of its tags are too.
  menu = Column(width(wide), height(now), Alignment.Start, clip=openness(l) < 1,
    Stack(fixed(wide), height(preferred=full, grow=GrowType.None), Alignment.Start, strip,
      Column(fixed(wide), height(full), Alignment.Start, reverse(l.stops)...)))
  # The strip's shadow is under the menu, as tall as the part that has dropped down, so the cut doesn't cut it off
  under = Row(fixed(wide), height(now), Alignment.Start, Box(width(grow=grow), height(1px)),
    Box(fixed(MODE_W), height(now), radius(7px), background(colours.float), strip_shadow()))
  Stack(width(wide), height(now), Alignment.Start, name="Levels", under, menu)
end

"""
The two rails of the ladder in a row of the menu, in `colour`, as high as the
room that they're given. They're 1 wide and 6 apart, in the middle of a
column as wide as the picture, so they're where the rails of the picture are.
"""
rails(colour) =
  Row(fixed(MODE_W), height(grow=grow), child_gap=6px, Alignment.Start, justify=Alignment.Center,
    Box(width(1px), height(grow=grow), background(colour)), Box(width(1px), height(grow=grow), background(colour)))

# A click on the menu outside its rows does nothing, and the picture under the menu doesn't get it
onkey(l::Levels, ::KeyPress{Keys.mouse_left}) = (l.pressed = 0; handled)
onmouse(l::Levels, ev::MouseMove) = (drag!(l, ev); handled)

"""
While the mouse button is down, go to the level of each row of `l` that the
mouse comes to, and return true. The part of the window that the button went
down on hears each move of the mouse until the button comes up, so the row
under the mouse isn't always the one that hears the move.
"""
drag!(l::Levels, ev::MouseMove) = begin
  Keys.mouse_left in ev.window.keys || (l.pressed = -1; return false)
  x, y = ev.position
  i = findfirst(l.stops) do s
    r = rect(s)
    r !== nothing && r.left <= x < r.left + r.width && r.top <= y < r.top + r.height
  end
  # The row that the button went down on does nothing more until the mouse has left it
  i === nothing || l.pressed < 0 || l.pressed == i || (l.pressed = 0; i == level(editor(l)) || go!(l.stops[i]))
  true
end

"""
A row of the menu: a rung of the ladder, and a tag with the short name of
its level, which hangs from the rung by a short line. The rows make one
ladder from the top of the menu to its bottom: the rails of each row meet
those of the next, and they run on a little past the top rung and the bottom
rung. Between the rungs of two levels are six more rungs with no tag, so
the rungs are `RUNG_GAP` apart, as close as a ladder's. The ladder runs on
two rungs past the top rung with a tag and the bottom one, and its rails run
on `RAIL_END` past those, as the picture's do: the top row of the menu is
the picture with more under it. The ladder has the fine lines of the
picture's, and its rails are where the picture's are. The tag of the window's level is filled with the accent
colour, with its name in the medium weight, and its rung is coloured. The
mouse over a row makes its name and its rung darker, and its tag too.
"""
describe(s::Stop) = begin
  e = editor(s)
  n = length(levels(e))
  here = s.level == level(e)
  over = ishovered(s)
  over || (s.quiet = false)
  tall = LEVEL_ROW_H
  words = short_name(level_names(e)[s.level])
  # The rungs past the ends are the picture's over and under its middle rung, and the rails run on past those
  past = (RUNGS - 1) ÷ 2
  ends = tall / 2 - past * RUNG_GAP - RAIL_END
  above, below = s.level == n ? ends : 0px, s.level == 1 ? ends : 0px
  # The rungs with no tag, as many from the middle of the row as each is from its rung: three over it and three
  # under it, as a row has seven rungs, or the rungs past the end of the ladder
  most = round(Int, tall / RUNG_GAP) ÷ 2
  between = Any[k * RUNG_GAP for k in (s.level == n ? -past : -most):(s.level == 1 ? past : most) if k != 0]
  rung = Stack(width(MODE_W), height(tall), Alignment.Center,
    Box(width(MODE_W), height(tall), padding(above, 0px, below, 0px), rails(colours.dim)),
    (rung_line(false, y) for y in between)..., rung_line(here, over=over))
  weight = here ? "Medium" : ""
  tag = Box(width(tag_w(words, weight)), height(TAG_H), radius(TAG_H / 2), Alignment.Center, tag_shadow(), name="Tag",
            background(here ? colours.accent : over ? colours.hover : colours.float), border(1px, :solid, here ? colours.accent : colours.line),
    Box(width(measure(menu_face(weight), words) + 1px), label(words, TAG_TEXT, color=here ? colours.float : over ? colours.ink : colours.dim, weight=weight)))
  # The room before the tag puts it against its rung, as a Row doesn't move what's in it by 1.5px or less
  Row(width(grow=grow), height(tall), Alignment.Center, name="Stop",
    Box(width(grow=grow), height(1px)), tag, Box(width(TAG_LINK), height(1px), background(colours.line)), rung)
end

cursor(::Stop) = :hand

"Go to the level that a click on `s` goes to, and give the page the keyboard. A block that fills the window again keeps the keyboard that it took, and so does what shows the front matter, like the top of an email."
go!(s::Stop) = begin
  e = editor(s)
  level!(e, click_level(e, s.level))
  s.quiet = true
  hide_tooltip!(window_of(s))
  full_block(e) === nothing && head_in_charge(e) === nothing && focus(e)
  handled
end

onkey(s::Stop, ::KeyPress{Keys.mouse_left}) = ((s.parent::Levels).pressed = s.level; go!(s))

onmouse(s::Stop, ev::MouseMove) = begin
  drag!(s.parent::Levels, ev) && return handled
  r = rect(s)
  (s.quiet || r === nothing) && return handled
  # The tip is at the left of the row's tag, so it covers none of the rows under this one, and it points at the tag
  reach = tag_reach(editor(s), s.level)
  show_tooltip!(ev.window, tip_label(stop_tip(editor(s), s.level)), r.left + r.width - reach, r.top, reach, r.height, placement=:left, gap=6px)
  handled
end

"""
Write the page as plain text, or with `on` false as rich text. Only the part
with the caret changes how it shows. Every window does the same, and the
setting is kept. The caret's line stays where it is in the window. When the
caret isn't in sight, the line at the top of the window stays there. With
`hold` false, what's at the top of the window is left to the caller, as for a
file whose page doesn't show yet.
"""
plain!(e, on::Bool; hold=true) = begin
  e.plain == on && return e
  e.plain = on
  if hold && !isempty(e.layout)
    y = e.scroll.offset
    line = e.buf.caret[1]
    it = item(e, line)
    if e.buf.reading || it.top + it.tall <= y || it.top >= y + e.scroll.viewport
      k = something(findfirst(it -> it.top + it.tall > y, e.layout), 1)
      it, line = e.layout[k], e.layout[k].first
    end
    hold!(e, line, it.top - y)
  end
  save_settings!(e)
  rerun!(e, :plain)
  e
end

# A takeoff, a schedule or a sketch that fills the window is graphics, so the
# window is at the high level then, whatever level the page under it is at,
# and the top bar shows the ladder. Going down from there shows the symbols
# that make the block: the lines of the block fill the window as text, with
# nothing else of the page and no sidebar, and the caret stays in them. Going
# up again makes the block fill the window again. Esc puts the lines back
# among the lines of the page, as it puts a block that fills the window back
# in the page.

"True when `node` shows under its highest level. For the window, that's the part that the top bar asks: a page shows its symbols and no block fills the window, a file shows its bytes, or its text when it has a tree or a table, or the Julia code with the caret shows under the value of what ran."
low(node) = level(node) < length(levels(node))

"The language of the block that `v` is the view of, or nothing"
block_lang(v) = findfirst(T -> (T isa Type && v isa T) || (T isa BlockKind && T.view isa Type && v isa T.view), BLOCKS)
block_lang(v::FilterView) = v.lang
block_lang(v::ViewBlock) = v.lang

"The first and the last line of the block that `v` is the view of, or nothing"
block_span(b::Buffer, v) = (lang = block_lang(v); lang === nothing ? nothing : block_lines(b, lang, v.n))

"Go to the level that ⌘E goes to, of the part that the top bar asks: down from the highest level, or up to it again"
level!(e::Editor) = level!(e, other_level(e))

"Take a page to the other of its two levels: down from graphics to the symbols that make them, or up again. A Markdown file's levels under its page are `md_level!`'s."
page_level!(e) = begin
  v = full_block(e)
  v === nothing || return lower!(e, v)
  e.plain || return plain!(e, true)
  kept = lowered(e) === nothing ? nothing : state_of(e, LoweredState).kept
  plain!(e, false)
  kept === nothing || refill!(e, kept)
  e
end

"What a window keeps of a block whose lines fill it as text: see `lower!`"
@def mutable struct LoweredState
  kept::Union{Nothing,NamedTuple} = nothing   # the block as `view`, the `path` of its page, and the `offset` that the page was scrolled to. Nothing while no block's lines fill the window.
end

"""
Go down a level from `v`, a block that fills the window. The lines of the
block fill the window in its place, as text, with the caret in them. A page
that's never changed has no caret, so its block goes back into the page.
"""
lower!(e, v) = begin
  b = e.buf
  span = block_span(b, v)
  v.full = false
  focus(e)
  (span === nothing || b.fixed) && return plain!(e, true)
  s, t = span
  empty!(b.others)
  b.caret = b.anchor = (min(s + 1, t), 0)
  plain!(e, true)
  hold!(e, nothing)   # the lines start at the top of the window
  state_of(e, LoweredState).kept = (view=v, path=b.path, offset=e.scroll.offset)
  e.scroll.offset = 0px
  touch!(e)
end

"""
The first and the last line of the block whose lines fill the window as text,
or nothing. They stop filling it when the block goes, when the page goes up a
level and when another file shows.
"""
lowered(e) = begin
  kept = state_of(e, LoweredState).kept
  kept === nothing && return nothing
  b = e.buf
  span = e.plain && kept.path == b.path && !b.fixed ? block_span(b, kept.view) : nothing
  span === nothing && widen!(e)
  span
end

"""
Put the lines that fill the window back among the lines of the page. The page
is where it was, or as near to that as shows the caret.
"""
widen!(e) = begin
  state = state_of(e, LoweredState)
  kept = state.kept
  kept === nothing && return e
  state.kept = nothing
  kept.path == e.buf.path && (e.scroll.offset = kept.offset; e.reveal = true)
  e
end

"Keep the caret, and each selection, in the lines that fill the window, or in the part of a page that another page shows"
confine!(e) = begin
  span = hosted(e) === nothing ? lowered(e) : shown_span(e)
  span === nothing && return e
  b = e.buf
  s, t = span
  near(p) = p[1] < s ? (s, 0) : p[1] > t ? line_end(b, t) : p
  b.caret, b.anchor = near(b.caret), near(b.anchor)
  filter!(o -> all(p -> s <= p[1] <= t, o), b.others)
  b.reading = false   # without a caret, the block would show as what it makes
  e
end

"Make the block whose lines fill the window fill it again. The caret goes onto the block as a whole, and the page under it is where it was."
refill!(e, kept) = begin
  b = e.buf
  state_of(e, LoweredState).kept = nothing
  hold!(e, nothing)
  e.scroll.offset = kept.offset
  span = block_span(b, kept.view)
  span === nothing && return e
  empty!(b.others)
  b.caret = b.anchor = (span[1], 0)
  full!(kept.view, true)
  e
end
