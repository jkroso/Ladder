# The ladder in the top bar, and the menu of the levels
#
# A page's highest level of abstraction is its graphics: what its text makes,
# like bold words, a table or a chart. A Markdown file has two levels under
# that, as any file of text has: its text, which is the page's lines as code,
# and its bytes. So it has three: Bytes, Text and Graphics. A level can show
# in more than one way: a file's bytes show in hexadecimal or as bits. See
# "the ways of a level". A page has two selections on those levels. One is the
# level of the view as a whole. The other is the level of the part under the
# caret, which can be a level under the view's: the page shows as graphics, and
# the part with the caret shows the text that the file holds for it. See "the
# level of the part under the caret", and "rich text and plain text" in rich.jl
# for what shows then. The top bar of a document has a
# ladder, which goes up and down those levels. At the highest level it's a
# plain ladder. Under it, a rung of the ladder is coloured, to say how far
# down the window is: the lower the level, the lower the rung, and at the
# lowest level it's the bottom rung. While the part under the caret is under
# the view, two rungs are coloured: the view's, even at the highest level, and
# that part's. The ladder is always about the page as a whole: a click on it goes
# down a level from the highest, and up to the highest from any other. ⌘E is
# about the part under the caret. In the page's text, it takes that part alone
# down, to the text that makes it, and up again. A block, the code of a `julia`
# block and the top of an email have levels and a ladder of their own, and ⌘E
# goes between those while the caret is on one. See `whole_part` and `level_part`.
# While a takeoff, a schedule or a sketch fills the window, the click goes
# down to the lines that make it, and those lines fill the window as text. See
# `page_level!`. A file of text that's only shown has two levels, and a JSON
# file and a CSV file have three. A file of Julia code has four of its own. While
# the mouse is over the ladder, a menu with a row for each level drops down from
# it. See "the menu of the levels".

@use "github.com/jkroso/Prospects.jl" @def
@use Colors: RGBA
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" inputs padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe window_of focus handled rect show_tooltip! hide_tooltip! ishovered cursor redraw_in! sync_mouse! popup! close_popup! popups
@use "../markdown" words
@use "../blocks/sheet" parts
@use "../base" exports...
@use "./julia_levels" exports...
@use "../blocks/json_view" exports...
@use "../files/file_view" exports...
@use "../trace/profile" is_trace_json
@use "../blocks/live_view" exports...
@use "../blocks/check_view" exports...
@use "../files/email_view" exports...
@use "../term/terminal_view" term_page
@use "../files/webpage_view" html_page
@use "../files/pictures" pdf_page

export TakenPart, SHORT_NAMES, page_shows, ladder_colours, MODE_W, TITLE_ROOM, level_picture, mode_part, page_levels, ladder_of, bar_editor, LadderBar, mode_tall, FILE_LEVELS, PAGE_LEVELS, BLOCK_LEVELS, MD_LEVELS, MD_VIEWS, md_file, md_level!, email_levels, email_level!,
       LEVELS_KEY, OPENS_IN, level_part, whole_part, other_level, other_level!, next_way!, bar_hint, click_level, click!, caret_level, caret_level!, caret_levels, caret_tip, step_tip, part_to!, stop_tip, BYTE_WAYS, BYTES_AS, JSON_WAYS, TABLE_WAYS, BytesWay, bytes_as, level_views,
       page_block, in_block_lines, block_level!, shown_name, level_note, way_tip, tag_names, row_w, level_tag, ladder_part, tag_w,
       slide!, openness, drop!, short_name, menu_w, tag_reach, ladder_place, LadderHold, strip_shadow, tag_shadow, TAG_LINK, level_rung, rung_line, rails, RUNGS, LEVEL_ROW_H, RUNG_GAP, RAIL_END, go!, plain!, low, block_lang, block_span, page_level!,
       lower!, widen!, confine!, refill!, LoweredState, fill_lines!

const MODE_W = 30px   # the room that the picture takes in the top bar
const TITLE_ROOM = 160px   # the least room that the file's name keeps in the top bar of a narrow window

inputs(m::Mode) = begin
  ishovered(m) && return nothing
  e = editor(m)
  w = window_of(m)
  (w === nothing || any(p -> p.key == LEVELS_KEY, popups(w))) && return nothing
  l = get(e.nodes, LEVELS_KEY, nothing)
  (l === nothing || l.open || openness(l) > 0) && return nothing
  m.quiet = false
  wp = whole_part(e)
  lv = level(wp)
  nl = length(levels(wp))
  cl = caret_level(wp)
  tall = mode_tall(m)
  ladder_colours(e) do
    (tall, lv, nl, cl, colours.dim, colours.accent, colours.hover)
  end
end

describe(m::Mode) = ladder_colours(editor(m)) do
  ishovered(m) || (m.quiet = false)
  drop!(m, slide!(m))
  level_picture(m)
end

"""
Run `f` with the colours of the ladder of `e`, and give what it gives. The
ladder has the colours of the part of the top bar that it's in, or the page's
in the page's own toolbar. In agent mode the bar's right end lies over the
dark outline, so the ladder is dark there. The menu that drops down from it
has its colours too. Each part of the menu is described with them, as it can
be described again on its own. Its method is with the top bar's: see `bar_row`.
"""
function ladder_colours end

"How tall `m` is: 28px in the top bar, or as tall as the buttons of the page's own toolbar while it's there"
mode_tall(m::Mode) = crumb_in_page(editor(m)) ? m.tall : 28px

"""
The picture that `m` shows in the top bar: a ladder of `RUNGS` rungs, in its
middle. It's the top of the menu's ladder: the menu drops down with its top
row on the picture, and its ladder has the picture's rungs where the picture
has them, so nothing moves as it opens. The rails run on `RAIL_END` past the
top rung and the bottom rung. Under the highest level, the rung of the level
that the window is at is coloured, as the menu colours the rung of that
level: see `level_rung`. At the highest level none is. While the part
under the caret is at a level under the window's, two rungs are coloured: the
window's, even at the highest level, and the rung of that part's level. See
`caret_level`. The rungs are all the
same width, as a level that shows in more than one way has its tags in the
menu only.
"""
level_picture(m::Mode) = begin
  e = editor(m)
  tall = mode_tall(m)
  at, c = level(e), caret_level(e)
  two = c !== nothing && c < at
  now = at < length(levels(e)) || two ? level_rung(e) : 0
  part = two ? level_rung(e, c) : 0
  ladder = Stack(width(MODE_W), height(tall), Alignment.Center, name="Ladder",
    Box(width(MODE_W), height((RUNGS - 1) * RUNG_GAP + 2RAIL_END), rails(colours.dim)),
    (rung_line(r == now || r == part, (r - (RUNGS + 1) ÷ 2) * RUNG_GAP, name=r == part ? "Caret rung" : r == now ? "Rung" : "") for r in 1:RUNGS)...)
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
mouse is over its row. A coloured rung, `lit`, is 2 high, in the accent
colour: the rung of the window's level, and the rung of the level of the part
under the caret. Its `name` says which, for tests.
"""
rung_line(lit, y=0px; over=false, name=lit ? "Rung" : "") =
  Box(width(8px), height(lit ? 2px : 1px), offset_y=y, name=name,
      background(lit ? colours.accent : over ? colours.ink : colours.dim))

"""
The rung of the ladder in the top bar that level `now` is at, which is the
window's level unless you give another, counted from the top: 1 at the highest
level, and `RUNGS`, the bottom rung, at the lowest. The levels between them
are spread over the rungs between, so the coloured rung is as far down the
ladder as the level's row is down the menu. The highest level has no coloured
rung, so the top rung is never coloured.
"""
level_rung(e, now=level(e)) = begin
  n = length(levels(e))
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
onkey(m::Mode, ::KeyPress{Keys.mouse_left}) = (e = editor(m); click!(e, length(levels(e))); hush!(m); full_block(e) === nothing && focus(e); handled)
# A right click on the picture does nothing, and the window under it shows no menu for it
onkey(::Mode, ::KeyPress{Keys.mouse_right}) = handled
# The tip says what a click does, as the count's tip does
tip(m::Mode) = step_tip(editor(m))

"The ladder for the top bar. A document has one, and so have a file of text that's only shown and a file of Julia code. It's about the page as a whole: see `whole_part`."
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

"Whose top bar the ladder of an editor is in, when the editor isn't the window's own: see `ladder_of`"
@def mutable struct LadderBar
  of::Any = nothing   # the window's editor, or nothing for a ladder in its own editor's bar
end

"""
The ladder of the page that the editor `sub` shows, for the top bar of the
window of `e`, or nothing for a file with no levels. A page that shows a file
in an editor of its own, like a list of files with the chosen one beside it,
puts this among its buttons in the bar: see `page_actions`. The ladder and its
menu are about the file that `sub` shows, and they have the colours of the bar
of `e`.
"""
ladder_of(e, sub) = begin
  m = mode_part(sub)
  isempty(m) && return nothing
  state_of(sub, LadderBar).of = e
  only(m)
end

"The editor whose top bar has the ladder of `e`: `e` itself, but for the editor of a part of a window: see `ladder_of`"
bar_editor(e) = something(state_of(e, LadderBar).of, e)

# --- the menu of the levels ----------------------------------------------------------------------
#
# What the window shows can have more than two levels. A file of text that's
# only shown has two: its bytes, which show in hexadecimal or as bits, and its
# text. A JSON file has the tree of its values over those, and a CSV file has
# its table. A Markdown file has the two levels of its page over them. Julia code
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
# ⌘E takes the part under the caret one level down from the highest level, and
# to the highest level from any other. The tip of a row says what a click on it does.
#
# The levels belong to a part of the window, not to the window. The top bar
# asks one part for them, the one that stands for the page as a whole: see
# `whole_part`. ⌘E asks the part that the caret is in: see `level_part`.
# `levels`, `level` and `level!` are functions of a part. A part that has no
# levels of its own passes each of them to the part that it's in, so the
# nearest part up the tree answers. A block of Julia code answers for itself:
# see "what Julia code ran, down a level". The document answers for every
# other part of a page, for a block that fills the window, and for a file. So
# the menu has the three levels of the Markdown file wherever the caret is, and
# with the caret in a `julia` code block, ⌘E goes between the levels of that
# block. The block has a ladder of its own beside it for them: see
# block_ladder.jl. A part gets levels of its own with a method of each of the
# three functions.

const FILE_LEVELS = ("the file's bytes", "the file's text")   # and the tree or the table over them
const BYTE_WAYS = ("the file's bytes in hexadecimal", "the file's bits")   # the ways that a file's bytes show, which are one level
const BYTES_AS = (:hex, :bits)   # how the page shows in each of `BYTE_WAYS`
# The ways that the highest level of a JSON file, a CSV file, a Chrome trace JSON, and a JSONL log show
const JSON_WAYS = ("the tree of the file's values", "the file's values as a table", "the file's values as a chart")
const TABLE_WAYS = ("the file's rows as a tree", "the file's table", "the file's table as a chart")
const TRACE_JSON_WAYS = ("the trace flamegraph", "the tree of the file's values", "the file's values as a table", "the file's values as a chart")
const LOG_WAYS = ("the log explorer", "the log's rows as a table", "the log's rows as a chart", "the log's rows as a tree")
# The ways that a SolidCraft design's page shows, in the order of `DESIGN_TOP_WAYS`: the design in its editor, and its drawing.
# Their tags are 3D and 2D.
const DESIGN_WAYS = ("the design in 3D", "the design's drawing in 2D")
const GRAPHICS = "the graphics that the text makes"
# A page that's no file of its own shows as graphics, and only the part under its caret goes down to its text: see `caret_level`
const PAGE_LEVELS = ("the text of the part with the caret", GRAPHICS)
const BLOCK_LEVELS = ("the text that makes this", GRAPHICS)
const MD_LEVELS = (FILE_LEVELS..., GRAPHICS)   # a Markdown file: its bytes, its text, then its page
const MD_VIEWS = (:bits, :hex, :text, :markdown)     # the ways that a Markdown file shows, from the lowest. Its bits and its bytes in hexadecimal are one level.

"""
True when `b` is a Markdown file on the Mac, at any of its levels: its page,
its text, its bytes in hexadecimal or its bits. A page that isn't a file of
its own, like one from a web server or what an agent said, has only the two
levels of a page: see `PAGE_LEVELS`. So has a page of the browser folder,
which is a copy of a web page. An email file has levels of its own: see
`email_levels`.
"""
md_file(b::Buffer) = b.view in MD_VIEWS && ismarkdown(b.path) && isfile(stat_of(b.path)) && !in_browser(b.path) && !is_reply(b.path)
const LEVELS_KEY = :levels
const OPENS_IN = 0.14    # seconds for the menu to drop down from the picture

"""
The part that stands for all that the window shows, which the ladder in the
top bar is about: the document, for a page, a file, or a block that fills the
window. A file of Julia code is one block of code, and answers for itself, and
so does the code of a `julia` block whose lines fill the window. A block of the
page is never this part, even while the caret is in it, as it has a ladder of
its own beside it: see block_ladder.jl.
"""
whole_part(e) = begin
  b = e.buf
  c = full_block(e) === nothing && (julia_file(b) || !page_shows(e)) ? julia_part(e, b.caret[1]) : nothing
  c === nothing ? node!(Document, e, :document) : c
end

"""
The part of the window that ⌘E and ⌘⌥E are about: what shows the
front matter, like the top of an email, while it or a part of it has the
keyboard or the caret is on it, a block with levels of its own, like a `check`
block or a block that a file defines, while the caret is on it or in it or it
took the last click, or the block of Julia code that the caret is in. Each of
those has a ladder of its own beside it. With the caret in no such part, it's
the part that the ladder in the top bar is about: see `whole_part`.
While a block fills the window, the caret is out of sight, and the document
answers for that block.
"""
level_part(e) = begin
  full_block(e) === nothing || return whole_part(e)
  b = e.buf
  (h = head_in_charge(e)) === nothing || return h
  (v = check_in_charge(e)) === nothing || return v
  (v = block_in_charge(e)) === nothing || return v
  c = caretless(b) ? nothing : julia_part(e, b.caret[1])
  c === nothing ? whole_part(e) : c
end

"The shortcut of the command `name`, :plain or :way, to end a tip of the ladder in the top bar with, or \"\" while that shortcut is about another part than the ladder is: see `level_part`"
bar_hint(e, name) = level_part(e) === whole_part(e) ? hint(e, name) : ""

"""
What a window keeps of the block that last took a press of the mouse for
itself, like a drag of its slider. Such a press takes the caret off the page,
so the caret can't say which part ⌘E is about. While the
page has no caret, that block is the part: see `block_in_charge`.
"""
@def mutable struct TakenPart
  node::Any = nothing
end

"""
The levels of abstraction that `node` can show at, from the lowest to the
highest. Each is what shows there, as the tip of its stop says it. A part of
the window with no levels of its own gives those of the part that it's in. A
block of a page with none of its own has two: see "the two levels of a block".
"""
levels(node::SemanticUI) = page_block(node) === nothing ? levels(node.parent) : BLOCK_LEVELS
"The level that `node` shows at: its place in `levels(node)`"
level(node::SemanticUI) = (span = page_block(node); span === nothing ? level(node.parent) : in_block_lines(node, span) ? 1 : 2)
"Show `node` at level `i` of `levels(node)`"
level!(node::SemanticUI, i::Int) = (span = page_block(node); span === nothing ? level!(node.parent, i) : block_level!(node, span, i))

# --- the two levels of a block ---------------------------------------------------------------
#
# Every block of a page that its lines make into something, like a chart, a map
# or a stress study, has two levels at least: its lines, and what they make. So
# each has the ladder beside it while the mouse is over it, under the buttons
# beside its top right corner, and ⌘E goes between the block's levels while
# it's selected. A kind of block with more levels, like the `check` block, has
# its own `levels`, `level` and `level!`. The page shows a block's lines while
# the caret is in them, so the lower level puts the caret there.

"""
The first and the last line of the block of a page that `node` is the view of,
or nothing. A view of a file's own page, or of a file in a `view` block, is no
block.
"""
page_block(node) = begin
  T = typeof(node)
  hasfield(T, :n) && hasfield(T, :parent) || return nothing
  n = getfield(node, :n)
  n isa Integer && n > 0 || return nothing
  e = node
  while e !== nothing && !(e isa Editor)
    e = hasproperty(e, :parent) ? e.parent : nothing
  end
  e === nothing ? nothing : view_lines(e, node)
end

"True while the caret is in the lines `span` of the block of `v`, so that the page shows them"
in_block_lines(v, span) = (b = editor(v).buf; span[1] <= b.caret[1] <= span[2] && picked(b) != span)

"""
Show the block of `v`, whose lines are `span`, at level `i`. At level 1 the
caret goes into its lines, at the start of the first, as a click with ⌥ held
puts it. At level 2 a caret in its lines goes onto the block as a whole, so the
block shows what its lines make.
"""
block_level!(v, span, i::Int) = begin
  e = editor(v)
  b = e.buf
  s, t = span
  if i <= 1
    b.caret = b.anchor = (min(s + 1, t), 0)
  else
    s <= b.caret[1] <= t && (b.caret = b.anchor = (s, 0))
  end
  touch!(e)
  redraw_in!(v, 0)
  v
end

const OWN_LEVELS_WORLD = Ref(UInt(0))
const OWN_LEVELS_CACHE = Dict{DataType,Bool}()

# A kind of part has levels of its own when its type has a method of `levels`, and not only the one above that passes the question on.
# A block of a page has the two of a block.
own_levels(@nospecialize(node)) = begin
  node isa SemanticUI || return false
  w = Base.get_world_counter()
  if OWN_LEVELS_WORLD[] != w
    empty!(OWN_LEVELS_CACHE)
    OWN_LEVELS_WORLD[] = w
  end
  T = typeof(node)
  has = haskey(OWN_LEVELS_CACHE, T) ? OWN_LEVELS_CACHE[T] :
        (OWN_LEVELS_CACHE[T] = which(levels, Tuple{T}) !== which(levels, Tuple{SemanticUI}))
  has || page_block(node) !== nothing
end

# The window is at the top of the tree. It has no levels of its own, and answers with those of the page as a whole, as the top bar shows them.
levels(e::Editor) = levels(whole_part(e))
level(e::Editor) = level(whole_part(e))
level!(e::Editor, i::Int) = (level!(whole_part(e), i); one_more_frame!(e))   # a part can keep its level where the window doesn't look for a change

# The document answers for a page, for a block that fills the window, and for a file with more than one way to show
levels(d::Document) = begin
  e = editor(d)
  b = e.buf
  page_shows(e) || return BLOCK_LEVELS
  email_file(b) && return email_levels(e)
  md_file(b) && return MD_LEVELS
  views = file_views(b)
  isempty(views) && return PAGE_LEVELS
  views == FILE_VIEWS[1:3] && return FILE_LEVELS
  custom = file_custom_label(b.path)
  top = !isempty(custom) ? custom :
        trace_page(b) ? "the trace flamegraph" :
        log_page(b) ? "the log explorer" :
        json_page(b) ? "the tree of the file's values" : html_page(b) ? "the page that the HTML makes" :
        term_page(b) ? "the terminal that the file keeps" : chat_page(b) ? "the session that the file keeps" :
        cut_page(b) ? "the video editor for the file" :
        art_page(b) ? "the image editor for the file" :
        pdf_page(b) ? "the PDF editor for the file" : "the file's table"
  # A file of bytes with a view of its own has no text level
  Tuple(v == :file ? top : v == :text ? FILE_LEVELS[2] : FILE_LEVELS[1] for v in level_views(views))
end

"""
True when the window shows the page or the file itself, and no block of it
fills the window: neither as graphics, nor as the lines that make it, which
are the two levels of such a block. See `lower!`.
"""
page_shows(e) = begin
  full_block(e) === nothing || return false
  kept = state_of(e, LoweredState).kept
  !(kept !== nothing && e.plain && kept.path == e.buf.path && !e.buf.fixed)
end

"""
The levels of an email file, from the lowest: its bytes, its raw text as a
server sent it, and the email. The email of one with HTML shows in two ways,
as the HTML email and as the plain text email: see `ways`.
"""
email_levels(e) = (FILE_LEVELS[1], EMAIL_TEXT, email_html(e) ? "the email" : "the plain text email")

"The way that each level of a file shows first, from the lowest, for a file that shows in the ways `views`. Its bits are at the level of its bytes: see `ways`."
level_views(views) = Tuple(v for v in views if v != :bits)

"What a window keeps of how it last showed a file's bytes, so that a step down to the bytes shows them that way again"
@def mutable struct BytesWay
  view::Symbol = :hex
end

"How the window of `e` shows a file's bytes, :hex or :bits: as it shows them now, or as it last did"
bytes_as(e) = (s = state_of(e, BytesWay); bytes_page(e.buf) && (s.view = e.buf.view); s.view)

level(d::Document) = begin
  e = editor(d)
  b = e.buf
  # A block that fills the window is graphics, and its lines that fill the window are its text
  page_shows(e) || return full_block(e) === nothing ? 1 : 2
  # A Markdown file's page is its highest level, whatever the part under the caret shows: see `caret_level`
  (md_file(b) || email_file(b)) && return b.view == :markdown ? 3 : b.view == :text ? 2 : 1
  views = level_views(file_views(b))
  # A page that's no file always shows as graphics
  isempty(views) && return 2
  something(findfirst(==(b.view == :bits ? :hex : b.view), views), length(views))
end

# The part under the caret goes with the view. So the level that the view is at already still takes that part up to it.
level!(d::Document, i::Int) = begin
  e = editor(d)
  i == level(d) && something(caret_level(d), i) == i && return d
  b = e.buf
  # The bytes show as they last did: see `ways`
  bytes = bytes_as(e)
  page_shows(e) && email_file(b) && (email_level!(e, i == 1 ? bytes : i == 2 ? :text : :markdown); return d)
  if page_shows(e) && md_file(b)
    i <= 2 && (md_level!(e, i == 1 ? bytes : :text); return d)
    # The page shows already, so only the part under the caret is under it, and comes up
    b.view == :markdown && (page_level!(e); return d)
    # Up to the page, all of it as graphics, at the same place in the file
    plain!(e, false, hold=false)
    md_level!(e, :markdown)
    return d
  end
  views = level_views(file_views(b))
  isempty(views) || (file_level!(e, views[i] == :hex ? bytes : views[i]); return d)
  # A block that fills the window goes to the lines that make it, and those go back into the block. A page that's no file
  # has no text for the view to go down to, so only the part under its caret goes to level 1, and comes up again at level 2.
  (!page_shows(e) || (i == 1) != e.plain) && page_level!(e)
  d
end

# --- the level of the part under the caret ------------------------------------------------------------
#
# A page has two selections on its levels. One is the level of the view as a
# whole, which `level` gives. The other is the level of the part under the
# caret, which can be a level under that: the page shows as graphics, and the
# run of text or the block that the caret is in shows the text that makes it.
# See "rich text and plain text" in rich.jl for what shows then.
# `caret_level(node)` gives that level, or nothing for a part of the window
# with one selection, like a file's table, a block of Julia code or a block that fills the window.
# A page has one selection too while the caret is on a part with a ladder of its own, like a block:
# that ladder says what level the part is at.
# `caret_level!(node, i)` takes only the part under the caret to level `i`.
# The selection stays on its level when the caret moves: each part that the
# caret goes into shows at that level. It's never over the level of the view,
# and it goes down with the view. A part of a page has no bytes of its own to
# show, so by itself it goes no lower than the text: see `caret_levels`.
# In the menu, the tag of the view's level is filled, and the tag of the level
# of the part under the caret has a line round it. A click on a row takes both
# to its level, and a right click takes only the part under the caret there.
# ⌘E takes the part under the caret down a level and up again: see
# `other_level!`. A click on the ladder in the top bar takes both: see `click!`.

caret_level(node::SemanticUI) = nothing
caret_level!(node::SemanticUI, i::Int) = node
"The levels that the part under the caret of `node` can go to by itself, from the lowest, or `()` when it can't leave the level of the view"
caret_levels(node::SemanticUI) = ()

# The window answers with the page as a whole, as it does with its levels
caret_level(e::Editor) = caret_level(whole_part(e))
caret_level!(e::Editor, i::Int) = (caret_level!(whole_part(e), i); e)
caret_levels(e::Editor) = caret_levels(whole_part(e))

# A page has the second selection. A block that fills the window has none, a file that isn't a page has none, and an
# email has none: it has no caret, and its plain text is a way of its highest level. A page whose caret is on a part
# with a ladder of its own has none either, so the ladder in the top bar never takes that part down.
caret_level(d::Document) = begin
  e = editor(d)
  b = e.buf
  page_shows(e) || return nothing
  email_file(b) && return nothing
  level_part(e) === d || return nothing
  md_file(b) && return b.view == :markdown && e.plain ? 2 : level(d)
  isempty(file_views(b)) ? (e.plain ? 1 : 2) : nothing
end

# While the view is at its highest level, the part under the caret is there or a level under it
caret_levels(d::Document) = (n = length(levels(d)); caret_level(d) !== nothing && level(d) == n ? (n - 1, n) : ())

# The part under the caret is at one of two levels, so it goes to the other. Lines of a block that fill the window go back
# into the block that way too: see `page_level!`.
caret_level!(d::Document, i::Int) = (i in caret_levels(d) && i != caret_level(d) && page_level!(editor(d)); d)

# --- the ways of a level ---------------------------------------------------------------------------
#
# The levels go up and down. A level can also show in more than one way, and
# those are side by side: a file's bytes show in hexadecimal or as bits, and
# neither is over the other. `ways(node, i)` gives what each way of level `i`
# shows, as the tips say it, or `()` for a level with one way. `way(node, i)`
# is the way that the level shows in, or would show in: each level goes back
# to the way that it last showed in. `way!(node, i, k)` shows the level in way
# `k`. In the menu, the row of such a level has a tag for each way, side by
# side on its rung, and ⌘⌥E goes to the level's next way. A part gets ways for
# a level with a method of each of the three functions. A part with none has
# one way at each level. The highest level of a JSON file and of a CSV file
# shows as a tree, as a table or as a chart: see files/file_ways.jl.

ways(node::SemanticUI, i::Int) = ()
way(node::SemanticUI, i::Int) = 1
way!(node::SemanticUI, i::Int, k::Int) = level!(node, i)

# The window answers with the ways of the page as a whole, as it does with its levels
ways(e::Editor, i::Int) = ways(whole_part(e), i)
way(e::Editor, i::Int) = way(whole_part(e), i)
way!(e::Editor, i::Int, k::Int) = (way!(whole_part(e), i, k); e)

"Show the level of `node` in its next way, and in its first after its last. A level with one way stays as it is."
next_way!(node) = (i = level(node); n = length(ways(node, i)); n > 1 && way!(node, i, mod1(way(node, i) + 1, n)); node)
"What ⌘⌥E does: show the level of the part that the caret is in another way. See `level_part`."
way!(e::Editor) = (next_way!(level_part(e)); e)

# A file's bytes are its lowest level, and they show in hexadecimal or as bits. The values of a JSON file and
# the rows of a CSV file are its highest, and they show as a tree, as a table or as a chart. An email with HTML
# is the highest level of its file, and it shows as the HTML email or as the plain text email.
ways(d::Document, i::Int) = begin
  e = editor(d)
  b = e.buf
  page_shows(e) || return ()
  i == 1 && (md_file(b) || email_file(b) || :bits in file_views(b)) && return BYTE_WAYS
  email_file(b) && return i == 3 && email_html(e) ? EMAIL_WAYS : ()
  i > 1 && design_file(b.path) && i == length(levels(d)) && return DESIGN_WAYS
  i > 1 && top_ways(b) && i == length(levels(d)) &&
    return log_page(b) ? LOG_WAYS : is_trace_json(b.path) ? TRACE_JSON_WAYS : json_page(b) ? JSON_WAYS : TABLE_WAYS
  ()
end

way(d::Document, i::Int) = begin
  ws = ways(d, i)
  isempty(ws) && return 1
  e = editor(d)
  ws === EMAIL_WAYS && return e.plain ? 2 : 1
  ws === BYTE_WAYS ? findfirst(==(bytes_as(e)), BYTES_AS) : something(findfirst(==(top_way(e)), top_ways_for(e.buf.path)), 1)
end

way!(d::Document, i::Int, k::Int) = begin
  ws = ways(d, i)
  isempty(ws) && return level!(d, i)
  e = editor(d)
  b = e.buf
  # The plain text email is the window's plain text, which each email shows in from then on: see `plain!`
  ws === EMAIL_WAYS && (plain!(e, k == 2, hold=b.view == :markdown); return level!(d, i))
  if ws !== BYTE_WAYS
    syms = top_ways_for(b.path)
    chosen = syms[clamp(k, 1, length(syms))]
    # The tree, the table, the chart, the trace and the logs each show from their top
    top_way(e) == chosen || (top_way!(e, chosen); b.view == :file && (e.scroll.offset = 0px))
    return level!(d, i)
  end
  view = BYTES_AS[k]
  was = bytes_as(e)
  state_of(e, BytesWay).view = view
  # From a level over the bytes, it's a step down, to the bytes in that way
  bytes_page(b) || return level!(d, i)
  was == view && return d
  # The mark stays on its byte, and the bytes that are selected stay selected
  g = byte_grid(b.view)
  byte(p) = p[2] >= g.chars ? (p[1] - 1) * g.row + min(p[2] - g.chars, g.row - 1) : byte_at(b, p)
  picked = selecting(b)
  from, to = minmax(byte(b.anchor), byte(b.caret))
  md_file(b) ? md_level!(e, view) : file_level!(e, view)
  place = byte_place(b, from)
  b.anchor, b.caret = place, picked ? byte_place(b, to, after=true) : place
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

"""
Show the email file of the page at the level `view`: :bits, :hex, :text for
the email's raw text, or :markdown for the email. The email is made from the
file, so its lines aren't the file's, and a step between the email and a level
under it starts at the top. An email is never changed, at any of its levels.
"""
email_level!(e, view::Symbol) = begin
  b = e.buf
  b.view == view && return e
  state_of(e, LoweredState).kept === nothing || widen!(e)
  if b.view == :markdown || view == :markdown
    empty!(b.undo); empty!(b.redo); empty!(b.others)
    e.scroll.offset = 0px
  end
  view == :markdown || return file_level!(e, view)
  page = load(b.path)
  b.lines, b.disk, b.told, b.sent, b.fixed, b.about = page.lines, page.disk, page.told, page.sent, page.fixed, ""
  b.view, b.caret, b.anchor = :markdown, page.caret, page.anchor
  b.saved = b.version = (stamp[] += 1)
  focus(e)
  e
end

"The level that ⌘E goes to: one down from the highest level, and the highest level from any other. On a page, ⌘E takes only the part under the caret down: see `other_level!`."
other_level(node) = (n = length(levels(node)); level(node) == n ? n - 1 : n)

"""
What a click on the row of level `i` of the menu does: the view goes to that
level, and the part under the caret with it. The top row lies where the
picture in the top bar is, so a click on it does what a click on the picture
does. While all the window is at the highest level, that takes all of it down a
level. From any lower level, or with only the part under the caret down, it
brings all of the window up.
"""
click!(e, i::Int) = (n = length(levels(e)); level!(e, i == n && !low(e) ? n - 1 : i))

"""
The level that a click on the row of level `i` goes to: its own level. The
top row lies where the picture in the top bar is, so while the window is at
the highest level, a click on it goes down a level, as a click on the picture
does.
"""
click_level(node, i::Int) = (n = length(levels(node)); i == n == level(node) ? n - 1 : i)

"""
What the tip of the row of level `i` in the menu says. The row of the level
that the window is at says what the window shows, and what a click on it does
when a click does something. Each other row says what a click on it does.
"""
stop_tip(e, i::Int) = begin
  now = level(e)
  # An email that can't show as it was sent shows its words in the HTML way too, and its ladder says why
  i == now && whole_part(e) isa Document && full_block(e) === nothing && (why = sent_problem(e)) !== nothing && return why
  (words = caret_tip(e, i)) === nothing || return words
  to = click_level(e, i)
  shows = "The window shows $(shown_name(e, now))$(level_note(e, now))"
  to == now && return shows
  steps = abs(to - now)
  go = "$(to > now ? "up" : "down") $(steps == 1 ? "a level" : "$steps levels")"
  words = i == now ? "$shows. A click goes $go" : "Go $go, to $(shown_name(e, to))$(level_note(e, to))"
  to == other_level(e) ? words * bar_hint(e, :plain) : words
end

"""
What the tip of the row of level `i` says on a page whose view is at its
highest level, or nothing when the row's tip is as that of any other part:
see `stop_tip`. A page has a second selection, the level of the part under
the caret, and the two highest rows say what a click does to it. The row
under the highest also says what a right click and ⌘E do. A page that's no file
has no text for its view to go down to, so a click on that row takes only the
part under the caret there.
"""
caret_tip(e, i::Int) = begin
  c, n = caret_level(e), length(levels(e))
  (c === nothing || level(e) < n || i < n - 1) && return nothing
  apart = "The part with the caret shows its text"
  i == n && c < n && return "$apart. A click shows it as graphics again" * hint(e, :plain)
  if !md_file(e.buf)
    i == n && return "The window shows $(shown_name(e, n)). A click shows the text of the part with the caret" * hint(e, :plain)
    return c == n ? step_tip(e) : apart
  end
  i == n && return "The window shows $(shown_name(e, n)). A click goes down a level, to $(shown_name(e, n - 1))"
  c == n ? "Go down a level, to $(shown_name(e, i)). A right click shows only the text of the part with the caret" * hint(e, :plain) :
           "$apart. A click goes down a level, to $(shown_name(e, i))"
end

"""
What the tip of the ladder in the top bar says: what a click on it does, and
⌘E when that does the same. While only the part under the caret is down, both
bring it up. A page that's no file has no text to go down to, so there both
take the part under the caret down.
"""
step_tip(e) = begin
  c, n = caret_level(e), length(levels(e))
  (c === nothing || level(e) < n) && return stop_tip(e, other_level(e))
  c == n && md_file(e.buf) && return "Go down a level, to $(shown_name(e, n - 1))"
  (c == n ? "Show the text of the part with the caret" : "Show the part with the caret as graphics again") * hint(e, :plain)
end

"What level `i` of the page as a whole shows, or would show, as the tips say it. A level with more than one way shows in the way that it last did."
shown_name(e, i::Int) = (ws = ways(e, i); isempty(ws) ? levels(e)[i] : ws[way(e, i)])

"""
What the tip of level `i` of `node` says after what the level shows, with the
full stop before it, or "" when it says nothing more. The levels of Julia code
under its value change only the results that ⌘Return shows after its lines,
and the tip says so.
"""
level_note(node, i::Int) = ""
level_note(e::Editor, i::Int) = level_note(whole_part(e), i)
level_note(::JuliaCode, i::Int) = i < length(CODE_LEVELS) ? key_tip(". Only the results of ⌘Return change, not the code itself") : ""

"""
What the tip of the tag of way `k` in the row of level `i` says. The tag of
the way that the level shows in says what its row would with one tag: see
`stop_tip`. Each other tag says what a click on it shows.
"""
way_tip(e, i::Int, k::Int) = begin
  now, ws = level(e), ways(e, i)
  k == way(e, i) && return stop_tip(e, i)
  i == now && return "Show $(ws[k])" * (k == mod1(way(e, i) + 1, length(ws)) ? bar_hint(e, :way) : "")
  steps = abs(i - now)
  "Go $(i > now ? "up" : "down") $(steps == 1 ? "a level" : "$steps levels"), to $(ws[k])"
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
  l.open && w !== nothing && isopen(w) && (sync_mouse!(w); redraw_in!(m, 0.2))
  l
end

"""
How far the menu of the levels is open, from 0 for the picture to 1. It drops
down quick at first, then slower, and closes the same way. The ladder beside a
block drops down from its small ladder in the same way: see block_ladder.jl.
`l` has the fields `open`, `since` and `from` of a `Levels`.
"""
openness(l) = begin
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
  "the text of the part with the caret" => "Text", GRAPHICS => "Graphics",
  "the text that makes this" => "Text", "the file's bits" => "Bits", "the file's bytes in hexadecimal" => "Hex",
  "the file's text" => "Text", "the tree of the file's values" => "Tree", "the file's table" => "Table",
  "the file's values as a table" => "Table", "the file's values as a chart" => "Chart", "the file's rows as a tree" => "Tree",
  "the file's table as a chart" => "Chart",
  "the trace flamegraph" => "Trace", "the log explorer" => "Logs",
  "the log's rows as a table" => "Table", "the log's rows as a chart" => "Chart", "the log's rows as a tree" => "Tree",
  "the page that the HTML makes" => "Page", "the terminal that the file keeps" => "Terminal",
  "the session that the file keeps" => "Session", "the video editor for the file" => "Video",
  "the image editor for the file" => "Image", "the PDF editor for the file" => "PDF",
  "the assembly of what you run" => "Assembly", "the LLVM code of what you run" => "LLVM",
  "the inferred code of what you run" => "Inferred", "the value of what you run" => "Value",
  "the checks as lines of Julia" => "Code", "each check, with what it found" => "Results", "a dot for each check" => "Dots",
  "the contacts as lines of text" => "Text", "the contacts" => "Contacts", "a card for each contact" => "Cards", "a table of the contacts" => "Table",
  "the takeoff as lines of text" => "Text", "the plan and what's measured on it" => "Takeoff",
  "the plain text email" => "Plain text", "the HTML email" => "HTML", EMAIL_TEXT => "Raw text",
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
const RING_W = 2px      # how wide the line round the tag of the level of the part under the caret is
const RING_GAP = 2px    # how wide the gap between that line and what fills the tag is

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

"The names on the tags in the row of level `i`: the short name of the level, or of each way that it can show in"
tag_names(e, i::Int) = (ws = ways(e, i); isempty(ws) ? (short_name(levels(e)[i]),) : map(short_name, ws))

"How wide a row with tags of the names `names` is: each tag with its name in the medium weight, the line from each tag to the next or to the rung, and the strip of the ladder"
row_w(names) = sum(n -> tag_w(n, "Medium") + TAG_LINK, names) + MODE_W

"How far the left end of the tags in the row of level `i` is from the right end of the menu. The tip of the row points at that end, so a short name's tip is as near its tag as a long one's."
tag_reach(e, i) = (names = tag_names(e, i); length(names) > 1 ? row_w(names) : tag_w(only(names), i == level(e) ? "Medium" : "") + TAG_LINK + MODE_W)

"How wide the menu of the levels of `e` is: its widest row of tags, with the line from each tag to its rung, and the strip of the ladder"
menu_w(e) = maximum(row_w(tag_names(e, i)) for i in eachindex(levels(e)))

describe(l::Levels) = ladder_colours(editor(l)) do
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
rails(colour, wide=MODE_W) =
  Row(fixed(wide), height(grow=grow), child_gap=6px, Alignment.Start, justify=Alignment.Center,
    Box(width(1px), height(grow=grow), background(colour)), Box(width(1px), height(grow=grow), background(colour)))

# A click on the menu outside its rows does nothing, and the picture under the menu doesn't get it
onkey(l::Levels, ::KeyPress{Keys.mouse_left}) = (l.pressed = 0; handled)
onkey(::Levels, ::KeyPress{Keys.mouse_right}) = handled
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
  on(node) = (r = rect(node); r !== nothing && r.left <= x < r.left + r.width && r.top <= y < r.top + r.height)
  i = findfirst(on, l.stops)
  (i === nothing || l.pressed < 0) && return true
  # A drag along a row with a tag for each way of its level goes to the way of each tag that the mouse comes to
  k = something(findfirst(on, l.stops[i].ways), 0)
  # The row or the tag that the button went down on does nothing more until the mouse has left it
  (l.pressed, l.way) == (i, k) && return true
  l.pressed = 0
  e = editor(l)
  k > 0 ? ((i, k) == (level(e), way(e, i)) || way!(e, i, k)) : (i == level(e) || go!(l.stops[i]))
  true
end

"""
A row of the menu: a rung of the ladder, and a tag with the short name of
its level, which hangs from the rung by a short line. The rows make one
ladder from the top of the menu to its bottom: the rails of each row meet
those of the next, and they run on a little past the top rung and the bottom
rung. A level that can show in more than one way has a tag for each way,
side by side, with the first nearest the rung: see `Way`. The line from the
rung runs on from each tag to the next. Between the rungs of two levels are six more rungs with no tag, so
the rungs are `RUNG_GAP` apart, as close as a ladder's. The ladder runs on
two rungs past the top rung with a tag and the bottom one, and its rails run
on `RAIL_END` past those, as the picture's do: the top row of the menu is
the picture with more under it. The ladder has the fine lines of the
picture's, and its rails are where the picture's are. The tag of the window's level is filled with the accent
colour, with its name in the medium weight, and its rung is coloured. The
tag of the level of the part under the caret has a line round it, and its
rung is coloured too: see `caret_level`. The
mouse over a row makes its name and its rung darker, and its tag too.
"""
describe(s::Stop) = ladder_colours(editor(s)) do
  e = editor(s)
  n = length(levels(e))
  here = s.level == level(e)
  part = s.level == caret_level(e)
  over = ishovered(s)
  over || (s.quiet = false)
  tall = LEVEL_ROW_H
  names = tag_names(e, s.level)
  many = length(names) > 1
  length(s.ways) == (many ? length(names) : 0) || (s.ways = Any[own!(s, Way(level=s.level, way=k)) for k in 1:(many ? length(names) : 0)])
  rung = ladder_part(s.level, n, here || part, over=over, name=here ? "Rung" : part ? "Caret rung" : "")
  link() = Box(width(TAG_LINK), height(1px), background(colours.line))
  tags = many ? Iterators.flatten((w, link()) for w in reverse(s.ways)) : (level_tag(only(names), here, over, ring=part), link())
  # The top row lies on the top bar. The words of the bar would show in the gaps between its tags, so the tags of a
  # level that shows in more than one way lie on the page's colour there.
  many && s.level == n && (tags = (Row(height(tall), Alignment.Center, background(colours.bg), name="Tags", tags...),))
  # The room before the tags puts them against their rung
  Row(width(grow=grow), height(tall), Alignment.Center, name="Stop", Box(width(grow=grow), height(1px)), tags..., rung)
end

"""
The part of a ladder that the row of `level` holds, in a ladder with a row for
each of `n` levels: the two rails, the rung of the level in the row's middle,
and the rungs with no tag over it and under it. The level's rung is coloured
while `lit`, and darker while the mouse is `over` the row. Its `name` is for
tests. The menu of the levels is made of these, and so is the ladder beside a
block: see block_ladder.jl.
"""
ladder_part(level, n, lit; over=false, name=lit ? "Rung" : "", wide=MODE_W) = begin
  tall = LEVEL_ROW_H
  # The rungs past the ends are the picture's over and under its middle rung, and the rails run on past those
  past = (RUNGS - 1) ÷ 2
  ends = tall / 2 - past * RUNG_GAP - RAIL_END
  above, below = level == n ? ends : 0px, level == 1 ? ends : 0px
  # The rungs with no tag, as many from the middle of the row as each is from its rung: three over it and three
  # under it, as a row has seven rungs, or the rungs past the end of the ladder
  most = round(Int, tall / RUNG_GAP) ÷ 2
  between = Any[k * RUNG_GAP for k in (level == n ? -past : -most):(level == 1 ? past : most) if k != 0]
  Stack(width(wide), height(tall), Alignment.Center,
    Box(width(wide), height(tall), padding(above, 0px, below, 0px), rails(colours.dim, wide)),
    (rung_line(false, y) for y in between)..., rung_line(lit, over=over, name=name))
end

"""
A tag of the menu with the name `words`. The tag of what the window shows,
`here`, is filled with the accent colour, with its name in the medium weight.
The mouse `over` it makes it and its name darker. It's as wide as its name
needs, or `wide`. The tag of the level of the part under the caret has a
`ring`: a line of the accent colour round it, a little way off its edge.
"""
level_tag(words, here, over; ring=false, wide=tag_w(words, here ? "Medium" : "")) = begin
  weight = here ? "Medium" : ""
  fill = here ? colours.accent : over ? colours.hover : colours.float
  # The ring is a shadow with no blur, RING_W wider than the tag all round. The tag's edge is the gap between the two:
  # the page's colour round a filled tag, so the ring shows apart from the fill.
  edge = ring ? border(RING_GAP, :solid, here ? colours.bg : fill) : border(1px, :solid, here ? colours.accent : colours.line)
  Box(width(wide), height(TAG_H), radius(TAG_H / 2), Alignment.Center, ring ? shadow(0, 0, 0, colours.accent, spread=RING_W) : tag_shadow(),
      name="Tag", background(fill), edge,
    Box(width(measure(menu_face(weight), words) + 1px), label(words, TAG_TEXT, color=here ? colours.float : over ? colours.ink : colours.dim, weight=weight)))
end

# The tag of a way is as wide as its name in the medium weight needs, whichever way the level shows in, so
# the tags beside it stay where they are. While the mouse is on the row beside its tags, the tag of the
# way that a click there goes to is the darker one.
describe(w::Way) = ladder_colours(editor(w)) do
  e = editor(w)
  s = w.parent::Stop
  ishovered(w) || (w.quiet = false)
  names = tag_names(e, w.level)
  w.way <= length(names) || return Box(width(0px), height(0px))
  mine = w.way == way(e, w.level)
  over = ishovered(w) || (mine && ishovered(s) && !any(ishovered, s.ways))
  level_tag(names[w.way], mine && w.level == level(e), over, ring=mine && w.level == caret_level(e), wide=tag_w(names[w.way], "Medium"))
end

cursor(::Way) = :hand

"Show the level of `w` in its way, and give the page the keyboard, as `go!` of its row does. A click on the tag of what the window shows does what a click on its row does."
go!(w::Way) = begin
  e = editor(w)
  (w.level, w.way) == (level(e), way(e, w.level)) ? click!(e, w.level) : way!(e, w.level, w.way)
  w.quiet = true
  hide_tooltip!(window_of(w))
  full_block(e) === nothing && focus(e)
  handled
end

onkey(w::Way, ::KeyPress{Keys.mouse_left}) = begin
  l = (w.parent::Stop).parent::Levels
  l.pressed, l.way = w.level, w.way
  go!(w)
end

onmouse(w::Way, ev::MouseMove) = begin
  s = w.parent::Stop
  drag!(s.parent::Levels, ev) && return handled
  r = rect(s)
  (w.quiet || r === nothing) && return handled
  # The tip is at the left of the row's tags, as the tip of a row with one tag is
  reach = tag_reach(editor(w), w.level)
  show_tooltip!(ev.window, tip_label(way_tip(editor(w), w.level, w.way)), r.left + r.width - reach, r.top, reach, r.height, placement=:left, gap=6px)
  handled
end

cursor(::Stop) = :hand

"Go to the level that a click on `s` goes to, and give the page the keyboard. A block that fills the window again keeps the keyboard that it took."
go!(s::Stop) = begin
  e = editor(s)
  click!(e, s.level)
  s.quiet = true
  hide_tooltip!(window_of(s))
  full_block(e) === nothing && focus(e)
  handled
end

onkey(s::Stop, ::KeyPress{Keys.mouse_left}) = begin
  l = s.parent::Levels
  l.pressed, l.way = s.level, 0
  go!(s)
end

"""
Take only the part under the caret to level `i`, as a right click on `row`
does, a row of the menu or a tag of one. The view stays at its level. A row
that the part under the caret can't go to by itself does nothing.
"""
part_to!(row, i::Int) = begin
  e = editor(row)
  caret_level!(e, i)
  row.quiet = true
  hide_tooltip!(window_of(row))
  full_block(e) === nothing && focus(e)
  handled
end

onkey(s::Stop, ::KeyPress{Keys.mouse_right}) = part_to!(s, s.level)
onkey(w::Way, ::KeyPress{Keys.mouse_right}) = part_to!(w, w.level)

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
      k = something(e.layout isa FileLayout ? file_row(e.layout, y) :
                    e.layout isa PageLayout ? page_row(e.layout, y) :
                    findfirst(it -> it.top + it.tall > y, e.layout), 1)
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
# and the top bar shows the ladder. Going down from there shows the text
# that makes the block: the lines of the block fill the window as text, with
# nothing else of the page and no sidebar, and the caret stays in them. Going
# up again makes the block fill the window again. Esc puts the lines back
# among the lines of the page, as it puts a block that fills the window back
# in the page.

"True when `node`, or the part under its caret, shows under its highest level. For the window, that's the page as a whole: the part of a page with the caret shows its text and no block fills the window, a file shows its bytes, or its text when it has a tree or a table, or a file of Julia code shows under the value of what ran."
low(node) = min(level(node), something(caret_level(node), level(node))) < length(levels(node))

"The language of the block that `v` is the view of, or nothing"
block_lang(v) = findfirst(T -> (T isa Type && v isa T) || (T isa BlockKind && T.view isa Type && v isa T.view), BLOCKS)
block_lang(v::FilterView) = v.lang
block_lang(v::ViewBlock) = v.lang

"The first and the last line of the block that `v` is the view of, or nothing"
block_span(b::Buffer, v) = (lang = block_lang(v); lang === nothing ? nothing : block_lines(b, lang, v.n))

"""
Take `node` down a level from its highest level, or up to that again. On a page
whose view is at its highest level, only the part under the caret goes down,
and the view stays: see `caret_level`. From any lower level, the view goes up,
and that part with it. A click on the ladder in the top bar is about the page
as a whole: see `click!`.
"""
other_level!(node) = begin
  n, c = length(levels(node)), caret_level(node)
  c === nothing && return level!(node, other_level(node))
  level(node) == n == c ? caret_level!(node, n - 1) : level!(node, n)
end
"What ⌘E does: take the part that the caret is in down a level, or up again. See `level_part`."
level!(e::Editor) = (other_level!(level_part(e)); e)

"Take the part under the caret of a page to the other of its two levels: down from graphics to the text that makes them, or up again. A block that fills the window goes down to its lines. A Markdown file's levels under its page are `md_level!`'s."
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
  state_of(e, LoweredState).kept = (view=v, path=b.path, offset=e.scroll.offset, rich=false)
  e.scroll.offset = 0px
  touch!(e)
end

"""
Make the lines of the block of `v`, which the page of `e` shows as they're
written, fill the window, as a file of code does: nothing else of the page
shows, there's no sidebar, each line of code has its number, and the caret
stays in them. Esc puts them back among the lines of the page, which shows as
it did. Going up a level shows what the lines make. A page that's never
changed keeps its lines where they are.
"""
fill_lines!(e, v) = begin
  b = e.buf
  span = block_span(b, v)
  (span === nothing || b.fixed || lowered(e) !== nothing) && return e
  s, t = span
  empty!(b.others)
  # A caret that's in the lines stays where it is
  (s < b.caret[1] < t && s < b.anchor[1] < t) || (b.caret = b.anchor = (min(s + 1, t), 0))
  b.reading = false
  was, offset = e.plain, e.scroll.offset
  plain!(e, true, hold=false)
  hold!(e, nothing)
  state_of(e, LoweredState).kept = (view=v, path=b.path, offset=offset, rich=!was)
  e.scroll.offset = 0px
  focus(e)
  touch!(e)
end

alone_lines(e::Editor) = begin
  span = lowered(e)
  span === nothing && return nothing
  s, t = span
  # A block with no line of code has only the two lines that open and close it to show
  t - s >= 2 ? (s + 1, t - 1) : span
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
  # Lines that filled the window from a page of rich text go back into a page of rich text, with the caret still in them
  if kept.rich && kept.path == e.buf.path && e.plain
    plain!(e, false, hold=false)
    # A caret would go onto the block as a whole when the page turns to rich text: see `stand!`. This one stays where it is.
    b = e.buf
    b.view == :markdown && (b.plain = false; b.stood = b.caret)
  end
  e
end

"Keep the caret, and each selection, in the lines that fill the window, or in the part of a page that another page shows"
confine!(e) = begin
  span = hosted(e) === nothing ? alone_lines(e) : shown_span(e)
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
  # A block that can't fill the window shows what its lines make in the page, where the page was
  in_latest(can_fill, kept.view) ? full!(kept.view, true) : (e.reveal = true)
  e
end
