# The ladder in the top bar, and the menu of the levels
#
# A page shows at one of two levels of abstraction. The low level is its
# symbols: the markup that the file holds. The high level is its graphics: what
# the symbols make, like bold words, a table or a chart. The top bar of a
# document has a ladder, which goes up and down those levels. At the highest
# level it's a plain ladder. Under it, a mark beside a rung of the ladder says
# how far down the window is: the lower the level, the lower the rung, and at
# the lowest level the mark is beside the bottom rung. A click on the ladder
# goes to the other level, and ⌘E does too. See "rich text and plain text"
# above for what each level does. While a takeoff, a schedule or a sketch
# fills the window, the click goes down to the lines that make it, and those
# lines fill the window as text. See `page_level!`. A file of text that's only
# shown has three levels, and a JSON file and a CSV file have four. Julia code
# has four of its own, and while the caret is in a `julia` code block the
# ladder is about that block. While the mouse is over the ladder, a menu with
# a row for each level drops down from it. See "the menu of the levels".

@use "github.com/jkroso/Prospects.jl" @def
@use Colors: RGBA
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe window_of focus handled rect show_tooltip! hide_tooltip! ishovered cursor redraw_in! sync_mouse! SVGPath Icon icon_cache popup! close_popup! popups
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

export MODE_W, TITLE_ROOM, level_picture, mode_part, page_levels, mode_tall, FILE_LEVELS, PAGE_LEVELS, BLOCK_LEVELS,
       LEVELS_KEY, OPENS_IN, level_part, other_level, click_level, level_names, stop_tip,
       slide!, openness, drop!, short_name, menu_w, TAG_LINK, level_rung, rung_part, rung_mark, RUNGS, go!, plain!, low, block_lang, block_span, page_level!,
       lower!, widen!, confine!, refill!, LoweredState

const MODE_W = 30px   # the room that the picture takes in the top bar
const TITLE_ROOM = 160px   # the least room that the file's name keeps in the top bar of a narrow window

"""
The shape of the mark beside a rung of the ladder: a little triangle that
points right, at the rung, in a square 6 wide. Its point is in the square's
middle, from top to bottom.
"""
const RUNG_MARK = ("M1 0.5L5.5 3L1 5.5Z",)

"""
The name of the icon of the mark beside a rung of the ladder. UI.jl has no
such icon, so the mark's shape goes among UI.jl's icons the first time that
it's asked for. It goes there again when the shape there isn't this one: an
app that loads this file again keeps UI.jl's icons, and with them the shape
that the file had before.
"""
rung_mark() = own_icon!("rung-mark", RUNG_MARK, 6f0)

"Put the icon `name` with the shapes `paths`, drawn in a square `side` wide, among UI.jl's icons, unless it's there with these shapes already. Returns `name`."
own_icon!(name, paths, side=16f0) = begin
  kept = get(icon_cache, name, nothing)
  (kept === nothing || [p.d for p in kept.paths] != collect(paths)) &&
    (icon_cache[name] = (paths=[SVGPath(d=d) for d in paths], viewbox=(0f0, 0f0, side, side)))
  name
end

describe(m::Mode) = begin
  ishovered(m) || (m.quiet = false)
  drop!(m, slide!(m))
  level_picture(m)
end

"How tall `m` and each row of its menu are: 28px in the top bar, or as tall as the buttons of the page's own toolbar while it's there"
mode_tall(m::Mode) = crumb_in_page(editor(m)) ? m.tall : 28px

"""
The picture that `m` shows in the top bar: the ladder. Under the highest
level, it has a mark beside the rung of the level that the window is at: see
`level_rung`. At the highest level it has none.
"""
level_picture(m::Mode) = begin
  e = editor(m)
  tall = mode_tall(m)
  # The ladder is drawn for a square 16 wide, so at this size its lines are on whole pixels
  picture = Box(width(MODE_W), height(tall), radius(6px), Alignment.Center, background(ishovered(m) ? colours.hover : clear),
                Icon("ladder", size=16px, color=colours.dim))
  Stack(width(MODE_W), height(tall), Alignment.Start, name=low(e) ? "Plain text" : "Rich text", picture,
    (low(e) ? (rung_part(level_rung(e), tall),) : ())...)
end

const RUNGS = 5   # how many rungs UI.jl's ladder has

"""
The rung of the ladder that the window's level is at, counted from the top:
1 at the highest level, and `RUNGS`, the bottom rung, at the lowest. The
levels between them are spread over the rungs between, so the mark is as far
down the ladder as the level's row is down the menu. The highest level has no
mark, so the mark is never beside the top rung.
"""
level_rung(e) = begin
  n, now = length(levels(e)), level(e)
  now >= n && return 1
  clamp(1 + round(Int, (n - now) * (RUNGS - 1) / (n - 1)), 2, RUNGS)
end

"""
The mark beside rung `r` of the ladder in a picture that's `tall` high. The
ladder is in the picture's middle, 16 wide and high. Its rails are 4 and 12
from its left, and rung `r` is a line 1 high whose middle is `3r - 0.5` from
its top. So the mark's point is 1.5 to the left of the left rail, level with
the middle of the rung.
"""
rung_part(r, tall) = begin
  top = (tall - 16px) / 2 + 3px * r - 0.5px - 3px   # the mark is 6 high, with its point in its middle
  left = (MODE_W - 16px) / 2 + 4px - 1.5px - 5.5px   # its point is 5.5 from its left
  Box(width(6px), height(6px), offset_x=left, offset_y=top, name="Rung", Icon(rung_mark(), size=6px, color=colours.accent))
end

cursor(::Mode) = :hand
# The picture's tip is at the left of the top row of the menu that drops down from it, as the tips of the rows are, so it never covers the menu
onmouse(m::Mode, ev::MouseMove) = begin
  m.quiet && return nothing
  left, top, w, h = m.rect
  wide = menu_w(editor(m))
  show_tooltip!(ev.window, tip_label(tip(m)), left + w - wide, top, wide, h, placement=:left, gap=6px)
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
# table. Julia code has four, in a file or in a `julia` code block of a page,
# and they're levels of what the code comes to when it runs: its assembly,
# its LLVM code, its inferred code, and its value.
# So while the mouse is over the ladder in the top bar, the ladder runs on
# down from there, over the page, in a narrow strip: that's the menu of the
# levels. It has a row for each level, with the highest at its top. A row has
# a rung of the ladder, and a tag with the short name of its level hangs from
# the rung, at its left. Three more rungs are between the rungs of two levels. The ladder has the fine lines of the one in the top
# bar, and its rails are where that one's are. The tag of the level that the
# window shows is filled with the accent colour, and its rung is coloured.
# The menu's right end is the picture's, and its top row is on the picture.
# The menu floats over the bar and the page, so nothing in the bar moves.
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
# that block, and with the caret in the page's text it has the two of the
# page. A part gets levels of its own with a method of each of the three
# functions.

const FILE_LEVELS = ("the file's bits", "the file's bytes in hexadecimal", "the file's text")   # and the tree or the table over them
const PAGE_LEVELS = ("the symbols of the part with the caret", "the graphics that the symbols make")
const BLOCK_LEVELS = ("the symbols that make this", "the graphics that the symbols make")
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
  views = file_views(b)
  isempty(views) && return full_block(e) === nothing ? PAGE_LEVELS : BLOCK_LEVELS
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
  views = file_views(e.buf)
  isempty(views) && return e.plain && full_block(e) === nothing ? 1 : 2
  something(findfirst(==(e.buf.view), views), length(views))
end

level!(d::Document, i::Int) = begin
  e = editor(d)
  i == level(d) && return d
  views = file_views(e.buf)
  # A page has two levels, so it goes to the other one
  isempty(views) ? page_level!(e) : file_level!(e, views[i])
  d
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
and the page. Its right end is the picture's, and its top is the picture's
top, so its top row is on the picture. It goes with the picture: when
the picture goes out of sight, so does the menu.
"""
drop!(m::Mode, l::Levels) = begin
  w = window_of(m)
  w === nothing && return
  shown = any(p -> p.key == LEVELS_KEY, popups(w))
  if l.open || openness(l) > 0
    # Moved up over the picture by as much as the picture is tall
    shown || popup!(w, l, anchor=m, placement=:below_end, gap=-mode_tall(m), key=LEVELS_KEY, modal=false)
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
const TAG_SHADOW = shadow(0, 1, 3, RGBA(0, 0, 0, 0.12))

"How wide the tag with the name `words` in the weight `weight` is: the name, the room at each end, and its edge, which is 1 wide"
tag_w(words, weight="") = measure(menu_face(weight), words) + 1px + 2TAG_PAD + 2px

"How wide the menu of the levels of `e` is: its widest tag, the line from the tag to its rung, and the strip of the ladder"
menu_w(e) = maximum(tag_w(short_name(n), "Medium") for n in level_names(e)) + TAG_LINK + MODE_W

describe(l::Levels) = begin
  e = editor(l)
  n = length(levels(e))
  # A row for each level. A page that fills the window with a block, or a file of another kind, can have a different number.
  length(l.stops) == n || (l.stops = Any[own!(l, Stop(level=i)) for i in 1:n])
  tall = mode_tall(l.parent::Mode)
  time() - l.since < OPENS_IN && redraw_in!(l, 1/60)
  full = n * tall
  # It drops down from the picture, so the top row stays where the picture is
  now = tall + (full - tall) * openness(l)
  wide = menu_w(e)
  # The strip of the ladder is as wide as the picture, with its right end at the picture's, so its rails go on from the picture's
  strip = Row(fixed(wide), height(full), Alignment.Start,
    Box(width(grow=grow), height(1px)),
    Box(fixed(MODE_W), height(full), radius(7px), background(colours.float), border(1px, :solid, colours.line)))
  Column(width(wide), height(now), Alignment.Start, clip=true, name="Levels",
    Stack(fixed(wide), height(preferred=full, grow=GrowType.None), Alignment.Start, strip,
      Column(fixed(wide), height(full), Alignment.Start, reverse(l.stops)...)))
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
rung. Between the rungs of two levels are three more rungs with no tag, so
the rungs are a quarter of a row apart, as close as a ladder's. The ladder
has the fine lines of the picture's, and its rails are where the picture's
are. The tag of the window's level is filled with the accent
colour, with its name in the medium weight, and its rung is coloured. The
mouse over a row makes its name and its rung darker, and its tag too.
"""
describe(s::Stop) = begin
  e = editor(s)
  n = length(levels(e))
  here = s.level == level(e)
  over = ishovered(s)
  over || (s.quiet = false)
  tall = mode_tall(s.parent.parent::Mode)
  words = short_name(level_names(e)[s.level])
  # The rails start 7px over the top rung and end 7px under the bottom rung
  above, below = s.level == n ? tall / 2 - 7px : 0px, s.level == 1 ? tall / 2 - 7px : 0px
  # The rungs with no tag, from the middle of the row. A row under the top one has the rung on its top edge and
  # the one between that and its own rung, and a row over the bottom one has the one under its own rung.
  between = Any[k * tall / 4 for k in (s.level < n ? (-2, -1) : ())]
  s.level > 1 && push!(between, tall / 4)
  # A rung is as wide as the rails are apart, from the outside of one to the outside of the other, as in the picture
  rung = Stack(width(MODE_W), height(tall), Alignment.Center,
    Box(width(MODE_W), height(tall), padding(above, 0px, below, 0px), rails(colours.dim)),
    (Box(width(8px), height(1px), offset_y=y, background(colours.dim)) for y in between)...,
    Box(width(8px), height(here ? 2px : 1px), background(here ? colours.accent : over ? colours.ink : colours.dim)))
  weight = here ? "Medium" : ""
  tag = Box(width(tag_w(words, weight)), height(TAG_H), radius(TAG_H / 2), Alignment.Center, TAG_SHADOW, name="Tag",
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
  # The tip is at the left, so it covers none of the rows under this one
  show_tooltip!(ev.window, tip_label(stop_tip(editor(s), s.level)), r.left, r.top, r.width, r.height, placement=:left, gap=6px)
  handled
end

"""
Write the page as plain text, or with `on` false as rich text. Only the part
with the caret changes how it shows. Every window does the same, and the
setting is kept. The caret's line stays where it is in the window. When the
caret isn't in sight, the line at the top of the window stays there.
"""
plain!(e, on::Bool) = begin
  e.plain == on && return e
  e.plain = on
  if !isempty(e.layout)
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

"Take a page to the other of its two levels: down from graphics to the symbols that make them, or up again"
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
