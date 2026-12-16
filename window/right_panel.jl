# The panel at the right of the window, which a page of some kinds shows

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of redraw_in! fills_screen draw paint_key
@use "github.com/jkroso/UI.jl/Interface/abstract" UI
@use "../base" exports...
@use "../additions" exports...
@use "../agent/window" exports...
@use "../page/editing" exports...

@use "./fill_view" filled
@use "../page/slides_view" slideshow
@use Colors: RGBA
@use Skia
export text_side, shown_text_file, side_of, MAC_BUTTONS_W, RIGHT_W, RIGHT_WIDEST, SIDE_CARD_GAP, side_round, side_look, cleared, clearing, mac_buttons_room, right_part, right_slid,
       right_sliding, screen_tick!, RightSlide, toggle_right!, right_on, right_home, right_tick!, outline_side, clear_right_view!

# --- the panel at the right ---------------------------------------------------------------
#
# A page of a kind that has one shows a panel at the right of the window, as
# the page of a repository shows what git says beside the repository's files:
# see `page_side`. A page that has an outline, like a page of Markdown, has
# the outline there: see `page_outline`. The button at the right end of the
# top bar shows the panel, and hides it again. It slides as the sidebar does.
#
# Git's panel is hidden when a window goes into a repository, and shows only
# once the button is clicked there: see `right_tick!`. Whether the outline
# shows is a setting: each window shows it or none does, in agent mode too.

const RIGHT_W = 340px        # how wide the panel at the right is, in a window of usual width
const RIGHT_WIDEST = 480px   # how wide it gets in a wide window, where it takes a smaller share of the room
const SIDE_CARD_GAP = 5px    # between the panel's card and the window's top, right and bottom edges, as round a SolidCraft design's panels

"What a window keeps of the panel at its right, between frames"
@def mutable struct RightSlide
  slid::Tuple{Float64,Float64} = (0.0, 0.0)   # how far open the panel was when it last started to slide, from 0 to 1, and when that was
  open::Bool = false                          # whether a panel other than the outline shows, like git's, since its button was clicked
  home::Any = nothing                         # what the panel belonged to in the last frame, like git's panel of a repository: see `right_home`
  view::Any = nothing                         # cached `right_view(e)` for the current frame
  view_key::Tuple{String,Symbol,Int,Bool,Bool,Bool,Bool,Bool,UInt} = ("", :none, -1, false, false, false, false, false, UInt(0))
  view_valid::Bool = false
end

clear_right_view!(e) = (state_of(e, RightSlide).view_valid = false; nothing)

"When the panel at the right last started to slide in or out, and how far open it was then, from 0 to 1"
right_slid(e) = state_of(e, RightSlide).slid

"True when the panel at the right is the page's outline"
outline_side(e) = right_view(e) isa OutlinePane

"Whether the panel at the right is open, or opening: the outline as the setting says, and another panel, like git's, as its button left it"
right_on(e) = agent_shows(e) || outline_side(e) ? e.right : state_of(e, RightSlide).open

"How far the panel at the right is open, from 0 to 1"
right_opened(e) = ((from, at) = right_slid(e); eased(from, right_on(e) ? 1.0 : 0.0, at))

right_sliding(e) = time() - right_slid(e)[2] < SLIDE_TIME

"""
Show or hide the panel at the right of the page: the page's outline, or
git's panel beside a repository's files. Git's panel shows only in this
window, until the window goes out of the repository. The outline is a
setting, so each window does the same.
"""
toggle_right!(e) = begin
  s = state_of(e, RightSlide)
  s.slid = (right_opened(e), time())
  agent_shows(e) || outline_side(e) ? (e.right = !e.right; save_settings!(e)) : (s.open = !s.open)
  e
end
add_command!(toggle_right!, name=:right_panel, title="Show or hide the panel at the right of the page: its outline, or git's panel beside a repository's files")

# The button at the right end of the top bar that shows the panel and hides it
BUTTONS[:right_panel] = ButtonSpec(run=toggle_right!, tip=e -> (right_on(e) ? "Hide " : "Show ") * (agent_shows(e) || outline_side(e) ? "the outline" : side_name(e, side_of(e))),
                                   off=e -> false, strong=false, on=right_on)

"""
What the panel at the right of the window belongs to, like git's panel of the
repository that the window is in, or nothing: the panel of the page, or else of
the sidebar's folder, as while a file of the repository shows.
"""
const PAGE_SIDE_HOOK = HookCache(Tuple{Any,Any})
const TEXT_SIDE_HOOK = HookCache(Tuple{Any,Any,Any})

@inline fast_page_side(e, @nospecialize(o)) =
  hook_is_default(PAGE_SIDE_HOOK, page_side, typeof(e), typeof(o)) ? nothing : in_latest(page_side, e, o)

right_home(e) = begin
  o = page_object(e)
  p = o === nothing ? nothing : fast_page_side(e, o)
  p === nothing || return p
  t = text_side(e)
  t === nothing || return t
  d = directory(e)
  d === nothing ? nothing : fast_page_side(e, d)
end

"""
What the panel at the right shows beside the page of text `o`, which the
directory `d` holds, in place of the page's outline: a node, or nothing for the
outline. A kind of folder has a method of this to say what it knows of a page
that it holds, as a repository from GitHub shows what GitHub says of it beside
its Readme. Such a panel shows as soon as the page does, and its button hides it.
"""
text_side(e, @nospecialize(d), @nospecialize(o)) = nothing

"What shows in the panel at the right beside the page of text that shows, or nothing: see `text_side(e, d, o)`. None shows in agent mode."
text_side(e) = begin
  o = shown_text_file(e)
  (o === nothing || o.parent === nothing) && return nothing
  hook_is_default(TEXT_SIDE_HOOK, text_side, typeof(e), typeof(o.parent), typeof(o)) ? nothing : Base.invokelatest(text_side, e, o.parent, o)
end

"""
The file of the page of text that shows, as the folders on the Mac make it, or
nothing. It's a file even in the browser folder, where `text_object` gives the
page of the web that the file is a copy of.
"""
shown_text_file(e::Editor) = begin
  path = e.buf.path
  (agent_shows(e) || e.buf.view == :file || isempty(path)) && return nothing
  haskey(e.entries, path) && return e.entries[path]
  # One that the sidebar doesn't list is found again after a second, and not in each frame, as `page_object` does
  s = state_of(e, TextFileKept)
  kept = s.found
  kept !== nothing && kept[1] == path && time() - kept[2] < 1 && return kept[3]
  o = isfile(path) ? (try object(e, path) catch; nothing end) : nothing
  s.found = (path, time(), o)
  o
end

"The file of the page of text, as it was last found: see `shown_text_file`"
@def mutable struct TextFileKept
  found::Union{Nothing,Tuple{String,Float64,Any}} = nothing   # the page's path, when its file was looked for, and the file or nothing
end

"The object whose panel shows at the right: the file or the folder that the page shows its own way, or else the folder of the page of text"
side_of(e) = (o = page_object(e); o !== nothing ? o : (t = shown_text_file(e); t === nothing ? nothing : t.parent))

"""
Hide the panel at the right, with no slide, when the window goes somewhere that
it belongs to something else, as when the window goes into a repository. So
git's panel shows only once its button is clicked there. While the window shows
the files and folders of the same repository, the panel stays as it was. The
outline is a setting, which this leaves alone.
"""
right_tick!(e) = begin
  agent_shows(e) && return
  s = state_of(e, RightSlide)
  home = right_home(e)
  home === s.home && return
  # A panel beside a page of text shows at once. Git's panel waits for its button.
  s.home, s.open, s.slid = home, home !== nothing && home === text_side(e), (0.0, 0.0)
  nothing
end

"""
How wide the panel at the right is when it's open. It takes 40% of the room
beside the sidebar, up to `RIGHT_W`, so a narrow window keeps room for the page.
A wide window gives it 30% of the room, up to `RIGHT_WIDEST`, where git's panel
has room for a commit on one line: see `ONE_LINE_LEAST`.
"""
right_w(e) = begin
  w, _ = window_size(e)
  # The outline is narrower than a panel, and a narrow window makes it narrower still
  outline = px(round(num(min(OUTLINE_W, w * 0.22))))
  (agent_shows(e) || outline_side(e)) && return outline
  left = lowered(e) === nothing ? side_w(e) : 0px
  room = w - left
  px(round(num(clamp(max(min(room * 0.4, RIGHT_W), min(room * 0.3, RIGHT_WIDEST)), 200px, RIGHT_WIDEST))))
end

"How wide the inside of the card of the panel at the right is, when it's open: see `right_panel`"
side_inner(e) = right_w(e) - SIDE_CARD_GAP - 2px

"""
How tall the band at the top of the card of the panel at the right is, whose
middle is level with the top bar's buttons. The panel puts its first row there,
as a SolidCraft design puts its tabs, and leaves the bar's button at the right
end room. It's none while the bar hides, and in agent mode.
"""
side_band(e) = agent_shows(e) || above_page(e) == 0px ? 0px : 2 * (TOPBAR_H / 2 - SIDE_CARD_GAP - 1px)

"How round the corners of the card of the panel at the right are: so their middle is the window's corners' middle, or 9px in full screen"
side_round(e) = e.full_screen ? 9px : WINDOW_ROUND - SIDE_CARD_GAP

"""
How the card of the panel at the right looks: as a panel over a SolidCraft
design, with its colour, line, corners and shadow.
"""
side_look(e) = (background(colours.float), radius(side_round(e)),
                border(1px, :solid, colours.line), shadow(0, 3, 14, RGBA(0, 0, 0, dark_page() ? 0.35 : 0.12)))

"""
What the panel at the right shows for the page, or nothing when the page has
no panel: the panel of its kind, like git's beside a repository's files (see
`page_side`), the panel that the folder of a page of text shows beside it (see
`text_side`), or else the page's outline, for a page that shows a thing that
has an outline, even an empty one (see `page_outline`). In agent mode it's
only the outline. A page of another kind, like a design, has none, so the
page has the room. Slides have none, and nor has a part of another page or an
agent's reply, which is in a window's page.
"""
right_view(e) = begin
  f, app, nf, ss, h = filled(e), as_app(e), nofile(e), slideshow(e) !== nothing, hosted(e) !== nothing
  (f || app || nf || ss || h) && return nothing
  s = state_of(e, RightSlide)
  b = e.buf
  key = (b.path, b.view, b.version, agent_shows(e), f, app, ss, h, Base.get_world_counter())
  s.view_valid && s.view_key == key && return s.view
  o = page_object(e)
  own = agent_shows(e) || o === nothing ? nothing : fast_page_side(e, o)
  res = if own !== nothing
    own
  else
    side = text_side(e)
    side !== nothing ? side : (page_outline(e) === nothing ? nothing : node!(OutlinePane, e, :outline_pane))
  end
  s.view, s.view_key, s.view_valid = res, key, true
  res
end

"""
The panel at the right of the window, while the page has one. A panel like
git's is beside the page, so the page gets narrower as it slides in: see
`window_body`. The panel keeps its width as it slides in and out from the
right edge, so only its left part shows while it's partly out.

A panel like git's is a card, as the panels over a SolidCraft design are:
`SIDE_CARD_GAP` from the window's top, right and bottom edges, with its corners
round about the same middle as the window's. Its first row is in the band at
its top, level with the top bar's buttons: see `side_band`.

The outline is a panel as the sidebar is: from the window's top to its
bottom, at its right edge, in the sidebar's colour with a line at its edge.
The top bar lies over its top, with the button that hides it. In agent mode
it's on the window's glass, as the agent's pane is.
"""
right_panel(e) = begin
  shows = right_opened(e)
  shows > 0 || return ()
  own = right_view(e)
  own === nothing && return ()
  right_sliding(e) && redraw_in!(e, 0)
  wide = right_w(e)
  # In agent mode the window's glass shows behind the outline, as it does behind the agent's pane. Else it's the sidebar's colour.
  agent = agent_shows(e)
  if agent || own isa OutlinePane
    side = Column(fixed(wide), height(grow=grow), Alignment.Start, name="Side",
                  (agent ? () : (background(colours.panel), border(1px, :solid, colours.line)[:left]))...,
                  Box(width(grow=grow), height(max(above_page(e), SIDE_GAP))),   # under the top bar
                  own)
    agent || (side.from = OutlineShadow())   # the page's shadow on it, as on the sidebar
    return (Row(fixed(wide * shows), height(grow=grow), Alignment.Start, clip=true, side),)
  end
  gap = SIDE_CARD_GAP
  # While the bar hides, the panel's first row has no band to go in, so it starts as near the top as the sidebar's list
  over = side_band(e) > 0px ? () : (Box(width(grow=grow), height(SIDE_GAP - gap)),)
  # Only a panel that's sliding is cut off, so the card's shadow shows at its left the rest of the time
  (Row(fixed(wide * shows), height(grow=grow), Alignment.Start, clip=shows < 1,
     Column(fixed(wide), height(grow=grow), Alignment.Start, padding(gap, gap, gap, 0px),
       Column(width(grow=grow), height(grow=grow), Alignment.Start, clip=true, side_look(e)..., name="Side",
         over..., own))),)
end

"""
Draws the page's shadow on the outline, all down the line at its left edge,
as the sidebar has it at its right edge: see `shadow_beside`. It isn't a node,
so the mouse goes through it to the outline.
"""
struct OutlineShadow <: UI end

paint_key(::OutlineShadow, ui::ConcreteRect) = (ui.left, ui.top, ui.width, ui.height, dark_page())

draw(ctx, size, ui::ConcreteRect, ::OutlineShadow) = begin
  f(x) = Float32(num(x))
  left, top, bottom = f(ui.left), f(ui.top), f(ui.top + ui.height)
  far = left - 2PAGE_SHADOW_BLUR
  edge(p) = (Skia.sk_path_move_to(p, far, top); Skia.sk_path_line_to(p, left, top); Skia.sk_path_line_to(p, left, bottom);
             Skia.sk_path_line_to(p, far, bottom); Skia.sk_path_close(p))
  shadow_beside(ctx, ui.left, ui.top, min(ui.width, px(ceil(2PAGE_SHADOW_BLUR + 4))), ui.height, edge; tag=:outline, key=())
  nothing
end

"What the button that hides the panel at the right calls the panel of `o`"
side_name(e, o) = "the panel"

"The icon of the button that shows and hides the panel at the right of the page of `o`, like git's for a repository's panel"
side_icon(e, o) = "layout-sidebar-reverse"

"""
The button at the right end of the top bar that shows the panel at the right,
while the page has a panel that's hidden. While a panel like git's shows, the
button is at the right end of the panel's first row, in the same place: see
`side_band`. The button that shows and hides the outline is always in the
bar, which lies over the outline's top as it does over the sidebar's.
"""
right_part(e) = begin
  own = right_view(e)
  own === nothing && return ()
  outline = own isa OutlinePane
  !outline && right_on(e) && return ()
  b = button(e, :right_panel, "layout-sidebar-reverse")
  b.icon = outline ? "layout-sidebar-reverse" : side_icon(e, side_of(e))
  (b,)
end

"""
Notice when the window starts or stops filling a screen of its own, as the
green button makes it do. macOS hides the close, minimise and zoom buttons
then, so the buttons of the top bar slide left into their room. They slide
back when the window leaves full screen.
"""
screen_tick!(e) = begin
  w = window_of(e)
  # A window that isn't on the screen can't fill one. Its setting stays as it is, so a test can set it.
  (w === nothing || isempty(w.glfw)) && return
  on = fills_screen(w)
  on == e.full_screen && return
  e.screened_from = cleared(e)
  e.screened = time()
  e.full_screen = on
end

clearing(e) = time() - e.screened < SLIDE_TIME

"How far the buttons of the top bar have slid into the room of the close, minimise and zoom buttons, from 0 to 1"
cleared(e) = eased(e.screened_from, e.full_screen ? 1.0 : 0.0, e.screened)

const MAC_BUTTONS_W = 84px   # the room at the left of the top bar for the close, minimise and zoom buttons

"""
The room that the top bar leaves at its left for macOS's close, minimise and
zoom buttons. In full screen they're hidden, and on Windows/Linux the OS draws
its own window frame, so it leaves 8px, as it does after the arrows at the right.
"""
mac_buttons_room(e; apple::Bool=Sys.isapple()) = apple ? MAC_BUTTONS_W - (MAC_BUTTONS_W - 8px) * cleared(e) : 8px
