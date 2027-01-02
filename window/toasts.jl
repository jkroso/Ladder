# Toasts: what says that code which Ladder ran by itself failed, in each window

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font skia_cap_height SemanticUI WrapMode describe window_of handled popup! close_popup! ishovered cursor redraw_in! click_starts! click_ends! Icon
@use "../markdown" words
@use "../agent/waiters" => Agent
@use "./update" => Update
@use "../file_panel" NO_PANEL
@use "../folders/folders" => Folders
@use Colors: @colorant_str, RGBA
@use "../base" exports...
@use "../code/julia_levels" exports...
@use "../files/file_view" exports...
@use "./last_place" exports...
@use "./recent" keep_recent!
@use "./free_memory" watch_idle!
@use "../app/env" => AppEnv
@use "../app/facts" => Facts
@use "../app/crash" leave

export TOASTS, TOAST_SHADE, TOAST_DARK, TOAST_EDGE, TOAST_LIGHT, TOAST_WARN_LIGHT, TOAST_WARN_DARK, TOAST_LINES, TOAST_W, ToastClose, ToastButton, ToastAction, ToastCard, Toasts, NEWS_W, NEWS_LASTS,
       toast_kind, news_card, error_card, toasts_in, shows_in, clear_toasts!, said_result, unsay_result!, toasts_moved!,
       open_editor, toast_colours, toast_lines, toasts_tick!, save_or_say!

# --- toasts ---------------------------------------------------------------------------
#
# Code that Ladder runs by itself, the startup page's and a folder's own page's,
# has no window of its own to say that it failed in, and it can fail before a
# window opens. So each window says so with a toast: a card at its bottom
# right, in the colours of the toast that Centient shows for an error. It says
# what stopped and why, as Julia says it.
#
# A toast stays until you close it with its ×, or until the same page runs
# again with nothing wrong. Every window shows the same toasts, so a toast
# that's closed in one window is closed in all of them.
#
# A toast of a warning says that something may be wrong, like a check of a
# circuit board that didn't pass. It's amber, not red, and it stays until you
# close it, as an error does.
#
# A toast of news says what came of something that you did, like a push to
# GitHub or a commit, or what Ladder does for you while it takes long. It has
# the page's colours, and it goes by itself after a few seconds.
#
# A toast about one window's page, like the count of its words, shows only in
# that window.
#
# A toast that a page made shows only in the tab of that page. In another tab
# it's hidden, and it shows again when you go back to its tab. A toast that
# came from no page, like news of a push to GitHub, shows in every tab. A
# toast of news that a page made while its tab didn't show waits for the tab:
# its seconds start when it first shows, so the end of work that took long
# isn't missed.
#
# A toast can have a button at the left of its ×, like the Undo of one that
# says what a key did. A click on it closes the toast and does the button's work.

"""
The toasts that the windows show, the oldest first: what each is about
(`key`), what stopped or what happened (`title`), why or what more there is
to say (`words`), whether it's an `:error`, a `:warning` or `:news`, when it goes by itself,
in seconds, or Inf for never or while it waits for its tab to show (`until`),
the editor of the only window that shows it, or nothing when every window
does (`in_window`), the path of the page whose tab it shows in, or "" for
every tab (`from`), how many seconds it stays once it shows (`lasts`), and
its button, as what it says => what it does, or nothing (`button`)
"""
const TOASTS = NamedTuple{(:key, :title, :words, :kind, :until, :in_window, :from, :lasts, :button),
                          Tuple{Any,String,String,Symbol,Float64,Any,String,Float64,Union{Nothing,Pair{String,Any}}}}[]

"How wide a toast is: wider than Centient's, which are 360px, so that a line of code that Julia quotes fits"
const TOAST_W = 480px
"How wide a toast of news is: as wide as Centient's"
const NEWS_W = 360px
"How wide and tall the × of a toast is: its circle when the mouse is over it"
const CLOSE_W = 20px
"""
The room in a toast of news around what it says: top, right, bottom and left.
The left is the right's room plus the room in the × at the side of its icon,
so the words are as far from the left edge as the × is from the right one.
"""
const NEWS_PAD = (16px, 14px, 16px, 18px)
"How long a toast of news stays, in seconds, unless it says otherwise"
const NEWS_LASTS = 5.0
"How far a toast is from the window's right and bottom edges"
const TOAST_EDGE = 16px
"The most lines of what went wrong that a toast shows"
const TOAST_LINES = 8
"The colours of a toast for an error on a light page and on a dark one, which are Centient's"
const TOAST_LIGHT = (bg=colorant"#fee2e2", line=colorant"#dc2626", ink=colorant"#991b1b", hover=RGBA(0.6, 0.106, 0.106, 0.1))
const TOAST_DARK = (bg=colorant"#341a1d", line=colorant"#f87171", ink=colorant"#fca5a5", hover=RGBA(0.988, 0.647, 0.647, 0.12))
"The colours of a toast for a warning on a light page and on a dark one: the same shades of amber as the error's of red"
const TOAST_WARN_LIGHT = (bg=colorant"#fef3c7", line=colorant"#d97706", ink=colorant"#92400e", hover=RGBA(0.573, 0.251, 0.055, 0.1))
const TOAST_WARN_DARK = (bg=colorant"#33280f", line=colorant"#fbbf24", ink=colorant"#fcd34d", hover=RGBA(0.988, 0.827, 0.302, 0.12))

"""
Show a toast in each window that says `title`, and why or what more in
`words`, or only in the window of the editor `in_window`. It shows only in
the tab of the page that it's about: `from`, which is a page's path, or the
part of a page that the toast is from, like a view of a block or of a file.
By itself it's the page that `in_window` has now, which is right only for
what you did on that page. Code that runs while another tab shows, like the
end of work that took long, gives its part. A toast that came from no page
shows in every tab. It takes the place of the toast about the same `key` that
shows with it: in the same windows, and in the same tab or in every tab. A toast of the `kind` :error or :warning stays until it's
closed. One of the kind :news goes by itself `lasts` seconds after it first
shows: Inf keeps it, for news of something that hasn't ended. `button` gives
the toast a button, like `"Undo" => undo!`. A click on it closes the toast and
calls the function with the editor of the window that was clicked.
"""
toast!(key, title::AbstractString, words::AbstractString; kind::Symbol=:error, lasts::Real=kind == :news ? NEWS_LASTS : Inf,
       in_window=nothing, from=page_of(in_window), button::Union{Nothing,Pair}=nothing) = begin
  from = from_page(from, in_window)
  filter!(it -> !(it.key == key && it.in_window === in_window && (it.from == from || isempty(it.from) || isempty(from))), TOASTS)
  it = (key=key, title=String(title), words=String(words), kind=kind, until=Inf, in_window=in_window, from=from, lasts=Float64(lasts),
        button=button === nothing ? nothing : Pair{String,Any}(button...))
  push!(TOASTS, seen_now(it) ? started(it) : it)
  foreach(e -> redraw_in!(e, 0), editors)
  nothing
end

"The toast `it` with its seconds started, if it goes by itself and they haven't started yet"
started(it) = isinf(it.until) && isfinite(it.lasts) ? merge(it, (until=time() + it.lasts,)) : it

"""
True when the toast `it` came from no page, or a window shows its page now,
so its seconds start now. Else it waits until its tab shows.
"""
seen_now(it) = isempty(it.from) ||
  (it.in_window === nothing ? any(e -> shows_in(it, e), editors) : window_of(it.in_window) !== nothing && shows_in(it, it.in_window))

"""
True when the window of `e` shows the toast `it`: the toast is for that
window or for every one, and it came from no page or from the page that the
window shows.
"""
shows_in(it, e) = (it.in_window === nothing || it.in_window === e) && (isempty(it.from) || it.from == page_of(e))

# Where the desktop has no panel to choose a file or to answer a question with, a toast says what gives it one
NO_PANEL[] = w -> toast!(:no_panel, "Ladder can't ask you here",
                         "It found no program that shows a window for a question or for choosing a file. Install zenity or kdialog, and try again."; kind=:warning)

"Show a toast of news in each window, or only in the window of `in_window`: see `toast!`"
news!(key, title::AbstractString, words::AbstractString=""; lasts::Real=NEWS_LASTS, in_window=nothing,
      from=page_of(in_window), button=nothing) =
  toast!(key, title, words; kind=:news, lasts=lasts, in_window=in_window, from=from, button=button)

"""
The path of the page that the editor `e` has: the one that its window shows,
or the page behind the window that an agent works on. It's "" for no editor.
"""
page_of(e) = e isa Editor ? String(e.buf.path) : ""

"The path of the page that a toast is about, from the `from` of `toast!`: a path, an editor, a part of a page, or nothing"
from_page(from::AbstractString, _) = String(from)
from_page(from::Editor, _) = page_of(from)
from_page(::Nothing, _) = ""
from_page(from, in_window) = part_page(from, in_window isa Editor ? in_window : nothing)

"Close the toast about `key` in every window, if there's one, or only the one in the window of `in_window`"
untoast!(key; in_window=nothing) = begin
  gone(it) = it.key == key && (in_window === nothing || it.in_window === in_window)
  any(gone, TOASTS) || return nothing
  filter!(!gone, TOASTS)
  foreach(e -> redraw_in!(e, 0), editors)
  nothing
end

"""
Do `save(e)`, which writes the page that the window of `e` shows, or each of its
pages with changes. When a page can't be written, as on a full disk, a toast
says why. The page keeps its changes, and the toast goes once they're saved.
"""
save_or_say!(save, e) = begin
  try
    save(e)
  catch err
    dir = dirname(e.buf.path)
    why = err isa Base.IOError && !isempty(dir) && !isdir(stat_of(dir)) ? "Ladder can't reach the folder $(tilde(dir))" : trouble(err)
    toast!(:save, "Ladder couldn't save your changes", "$why. They're still in this window."; in_window=e)
    return false
  end
  untoast!(:save; in_window=e)
  true
end

"The toasts that the window of `e` shows in the tab that shows, the oldest first"
toasts_in(e) = filter(it -> shows_in(it, e), TOASTS)

"Close every toast that the window of `e` shows (or every toast when `e === nothing`). Those of other tabs stay."
clear_toasts!(e=nothing) = begin
  gone(it) = e === nothing || shows_in(it, e)
  any(gone, TOASTS) || return nothing
  filter!(!gone, TOASTS)
  foreach(ed -> redraw_in!(ed, 0), editors)
  nothing
end

"Close the toast about `key` that the window of `e` shows. A toast about the same key in another tab stays."
close_shown!(e, key) = begin
  gone(it) = it.key == key && shows_in(it, e)
  any(gone, TOASTS) || return nothing
  filter!(!gone, TOASTS)
  foreach(ed -> redraw_in!(ed, 0), editors)
  nothing
end

"""
Give each toast that came from a page that moved its new path, so it still
shows in the page's tab. `to` gives the new path of a path, or the same path
for one that didn't move.
"""
toasts_moved!(to) = begin
  for (i, it) in enumerate(TOASTS)
    isempty(it.from) || (p = to(it.from)) == it.from || (TOASTS[i] = merge(it, (from=String(p),)))
  end
  nothing
end

"""
Say `words` in a toast of news in the window of `e`, which goes by itself
after `lasts` seconds, under `title` when it has one. It takes the place of
what the window said before this way in the same tab. It shows only in the
tab of `from`: see `toast!`.
"""
say_result!(e, words; title="", lasts::Real=NEWS_LASTS, from=page_of(e)) =
  (news!(:said, isempty(title) ? "" : String(title), String(words); lasts=lasts, in_window=e, from=from); e)

"""
Say in a toast in the window of `e` that something failed: `title`, and why in
`words`. It's a toast of the kind :error, so it stays until it's closed. It
takes the place of the failure that the window said before this way in the
same tab. It shows only in the tab of `from`: see `toast!`.
"""
say_failure!(e, title, words; from=page_of(e)) = (toast!(:failed, String(title), String(words); in_window=e, from=from); e)

"What the window of `e` last said with `say_result!`, with when its toast goes, or nothing when the toast has gone"
said_result(e) = begin
  i = findlast(it -> it.key == :said && it.in_window === e && it.until > time(), TOASTS)
  i === nothing ? nothing : (TOASTS[i].words, TOASTS[i].until)
end

"Take away the toast of what the window of `e` said with `say_result!`"
unsay_result!(e) = untoast!(:said, in_window=e)

"How many back cards peek behind a collapsed toast stack, and how far each step peeks"
const TOAST_PEEK = 2
const TOAST_STEP = 8px
const TOAST_INSET = 12px
"How far apart the toasts of a spread-out list are, and the room around the list for their shadows"
const TOAST_GAP = 8px
"""
The shadow of each toast in a spread-out list. It reaches at most 7px, less
than `TOAST_GAP`, so it doesn't fall on the toast above or below, and the edge
of the list doesn't cut it off.
"""
const TOAST_SHADE = shadow(0, 1, 4, RGBA(0, 0, 0, 0.22))

"The toasts of a window: a single card, a collapsed deck when several are active, or an expanded scrollable list"
@def mutable struct Toasts <: SemanticUI
  closes::Dict{Any,Any} = Dict{Any,Any}()   # the × of each toast, by its key
  buttons::Dict{Any,Any} = Dict{Any,Any}()  # the button of each toast that has one, by its key
  cards::Dict{Any,Any} = Dict{Any,Any}()    # the card of each toast, by its key
  actions::Dict{Any,Any} = Dict{Any,Any}()  # expand / collapse / clear buttons
  expanded::Bool = false
  page::String = ""                         # the page whose toasts it showed last: another tab's start in a deck
end

"The × of the toast about `key`, which closes it"
@def mutable struct ToastClose <: SemanticUI
  key::Any = nothing
end

"The button of the toast about `key`, which says `words`. A click on it closes the toast and calls `act` with the window's editor."
@def mutable struct ToastButton <: SemanticUI
  key::Any = nothing
  words::String = ""
  act::Any = nothing
end

"The card of the toast about `key`, which looks like `look`. In a deck, a click on it spreads the deck out."
@def mutable struct ToastCard <: SemanticUI
  of::Any = nothing   # the Toasts that it's in
  key::Any = nothing
  look::Any = nothing
end

"A clickable control or deck wrapper on `Toasts` (expand, the count that expands too, collapse, or clear all)"
@def mutable struct ToastAction <: SemanticUI
  of::Any = nothing
  kind::Symbol = :expand    # :expand, :collapse, :clear
  look::Any = nothing
end

describe(a::ToastAction) = a.look(ishovered(a))
cursor(::ToastAction) = :hand
onmouse(::ToastAction, ::MouseMove) = handled
onkey(a::ToastAction, ::KeyPress{Keys.mouse_left}) = begin
  t = a.of
  if a.kind in (:expand, :more)
    t.expanded = true
  elseif a.kind === :collapse
    t.expanded = false
  elseif a.kind === :clear
    t.expanded = false
    clear_toasts!(editor(t))
  end
  handled
end

"The colours of a toast of the `kind` :error, :warning or :news on the page that shows"
toast_colours(kind=:error) = kind == :news ?
  (bg=colours.float, line=colours.line, ink=colours.ink, dim=colours.dim, hover=colours.hover) :
  kind == :warning ? (dark_page() ? TOAST_WARN_DARK : TOAST_WARN_LIGHT) :
  dark_page() ? TOAST_DARK : TOAST_LIGHT

"The kind of the toast about `key`, of those that the window of `e` shows when `e` is given: :error, :warning or :news"
toast_kind(key, e=nothing) = (i = findlast(it -> it.key == key && (e === nothing || shows_in(it, e)), TOASTS); i === nothing ? :error : TOASTS[i].kind)

"""
The lines that a toast shows of what went wrong, each with whether it wraps:
as many as fit, and … for the rest. A file in the home folder starts with ~,
and the words that say only where Julia was, `LoadError:` and `in expression
starting at`, go, as does the ⭒ of the name of a page's module, which the font
of code doesn't have. The lines of code that Julia quotes after `# Error @` don't
wrap, so that the mark under the place that's wrong stays under it. When the
mark is further in than `room` characters, each of those lines starts further
in, after …, so that the place shows.
"""
toast_lines(words, room=typemax(Int)) = begin
  out = Tuple{String,Bool}[]
  code = false
  for line in split(rstrip(replace(words, homedir() => "~", "LoadError: " => "", "⭒" => "")), '\n')
    startswith(line, "in expression starting at") && continue
    push!(out, (String(rstrip(line)), !code || startswith(line, "# Error @")))
    startswith(line, "# Error @") ? (code = true) : (code && startswith(line, '#') && (code = false))
  end
  mark = findfirst(((s, wraps),) -> !wraps && startswith(s, '#') && '╙' in s, out)
  if mark !== nothing
    at = length(out[mark][1], 1, findfirst('╙', out[mark][1]))
    if at > room - 8
      cut = at - room ÷ 2
      out = [wraps ? (s, wraps) : (length(s) > cut ? "…" * s[nextind(s, 0, cut + 1):end] : "", wraps) for (s, wraps) in out]
    end
  end
  length(out) > TOAST_LINES ? [first(out, TOAST_LINES); ("…", true)] : out
end

toast_action!(t::Toasts, key::Symbol, look) = begin
  a = get!(() -> own!(t, ToastAction(of=t, kind=key)), t.actions, key)
  a.of = t
  a.kind = key
  a.look = look
  a
end

"True when the card `c` is the front one of a deck of toasts that hasn't spread out"
in_deck(c::ToastCard) = c.of isa Toasts && !c.of.expanded && length(toasts_in(editor(c.of))) > 1

describe(c::ToastCard) = c.look
cursor(c::ToastCard) = in_deck(c) ? :hand : nothing
onmouse(::ToastCard, ::MouseMove) = handled
# The front card of a deck spreads the deck out, as the rest of the deck does
onkey(c::ToastCard, ::KeyPress{Keys.mouse_left}) = in_deck(c) ? (c.of.expanded = true; handled) : nothing

"A small pill button in the expanded toast header (`Collapse` or `Clear all`)."
stack_pill(icon::AbstractString, text::AbstractString, hovered::Bool) = begin
  c = toast_colours(:news)
  Row(height(26px), padding(10px, 0px), child_gap=5px, radius(13px), Alignment.Center,
      border(1px, :solid, c.line), background(hovered ? c.hover : c.bg), TOAST_SHADE,
    Icon(icon, size=11px, color=c.dim),
    Text(text, size=12px, family=SANS, subfamily="Medium", color=c.ink, wrap=WrapMode.none))
end

"The `+N` count badge shown in the front card header when multiple toasts are stacked."
stack_badge(extra::Int, kind::Symbol) = begin
  c = toast_colours(kind)
  Box(height(20px), padding(7px, 0px), radius(10px), Alignment.Center, background(c.hover),
    Text("+$(extra)", size=11px, family=SANS, subfamily="Semibold", color=c.ink, wrap=WrapMode.none))
end

"A peeking card tucked behind the front toast in a collapsed stack."
peek_card(it, front_w, step_idx::Int, depth::Int) = begin
  c = toast_colours(it.kind)
  inset = TOAST_INSET * step_idx
  top_pad = TOAST_STEP * (depth - step_idx)
  Box(width(front_w), padding(top_pad, inset, 0px, inset),
    Box(width(grow=grow), height(32px), radius(12px), border(1px, :solid, c.line), background(c.bg), TOAST_SHADE))
end

describe(t::Toasts) = begin
  e = editor(t)
  shown = toasts_in(e)
  filter!(((key, _),) -> any(it -> it.key == key, shown), t.closes)
  filter!(((key, _),) -> any(it -> it.key == key && it.button !== nothing, shown), t.buttons)
  filter!(((key, _),) -> any(it -> it.key == key, shown), t.cards)
  n = length(shown)

  make_card(it; extra::Int=0) = begin
    x = get!(() -> own!(t, ToastClose(key=it.key)), t.closes, it.key)
    # The count of the toasts under the front one spreads them out
    badge = extra > 0 ? toast_action!(t, :more, _ -> stack_badge(extra, it.kind)) : nothing
    button = it.button === nothing ? nothing : get!(() -> own!(t, ToastButton(key=it.key)), t.buttons, it.key)
    button === nothing || ((button.words, button.act) = it.button)
    c = get!(() -> own!(t, ToastCard(of=t, key=it.key)), t.cards, it.key)
    shade = n > 1 && t.expanded ? TOAST_SHADE : lifted
    c.look = (it.kind == :news ? news_card : error_card)(it, x; badge=badge, button=button, shade=shade)
    c
  end

  if n <= 1
    cards = [make_card(it) for it in shown]
    return Column(width(grow=grow), Alignment.End, child_gap=8px, name="Toasts", cards...)
  end

  if !t.expanded
    front = shown[end]
    front_w = front.kind == :news ? NEWS_W : TOAST_W
    depth = min(n - 1, TOAST_PEEK)
    layers = Any[]
    # Draw furthest back card first so closer cards layer cleanly on top
    for step_idx in depth:-1:1
      back_it = shown[end - step_idx]
      push!(layers, peek_card(back_it, front_w, step_idx, depth))
    end
    front_card = Box(width(front_w), padding(TOAST_STEP * depth, 0px, 0px, 0px), make_card(front; extra=n - 1))
    push!(layers, front_card)
    deck = toast_action!(t, :expand, _ -> Stack(width(front_w), Alignment.Start, layers...))
    return Column(width(grow=grow), Alignment.End, name="Toasts", deck)
  end

  # Expanded view: compact header controls + bounded scrollable list (newest on top)
  cards = [make_card(it) for it in reverse(shown)]
  collapse_btn = toast_action!(t, :collapse, hov -> stack_pill("chevron-down", "Stack", hov))
  clear_btn = toast_action!(t, :clear, hov -> stack_pill("x-lg", "Clear all ($(n))", hov))
  header = Row(width(grow=grow), padding(TOAST_GAP, 0px), justify=Alignment.End, child_gap=6px, Alignment.Center, collapse_btn, clear_btn)
  _, high = window_size(e)
  max_h = max(px(200), high - 120px)
  # The Scroll cuts off what's past its edges, so it has room for the shadows inside it: see `toasts_tick!`.
  # Its scrollbar is in the room at the right.
  Column(width(grow=grow), Alignment.End, name="Toasts",
    header,
    Scroll(width(grow=grow), height(max=max_h + 2TOAST_GAP), key=:toasts_scroll, scrollbar_inset=1px,
      Column(width(grow=grow), padding(TOAST_GAP), Alignment.End, child_gap=TOAST_GAP, cards...)))
end

"""
The card of the toast `it` of something that went wrong, or may have, in the
colours of its kind: red for an error, amber for a warning. It has its × `x`,
the `badge` that counts the toasts under it in a deck, if it has one, and its
`button`, if it has one. `shade` is its shadow. Its title wraps, so a long one makes the card taller and not
wider. What went wrong is under it, in the font of code.
"""
error_card(it, x; badge=nothing, button=nothing, shade=lifted) = begin
  c = toast_colours(it.kind)
  face = Face(codefont(), codestyle(), 12px, c.ink, false)
  room = floor(Int, num(TOAST_W - 24px) / num(measure(face, "0")))   # how many characters of code fit across the toast
  lines = [Box(width(grow=grow), Alignment.Start, Text(line, size=12px, family=codefont(), subfamily=codestyle(), color=c.ink,
                                                       wrap=wraps ? WrapMode.words : WrapMode.none))
           for (line, wraps) in toast_lines(it.words, room)]
  extras = filter(!isnothing, (badge, button))
  Box(width(TOAST_W), padding(14px, 12px, 12px, 12px), radius(12px), border(1px, :solid, c.line), background(c.bg), shade,
    Column(width(grow=grow), Alignment.Start, child_gap=6px,
      # A Box of its own keeps the title from taking half of the row
      Row(width(grow=grow), Alignment.Start, child_gap=8px,
        by_close(omni_label(it.title, 15, c.ink, weight="SemiBold", wrap=WrapMode.words)), extras..., x),
      # A line of code that's too long for the toast goes past its right edge, out of sight
      (isempty(strip(it.words)) ? () : (Box(width(grow=grow), Alignment.Start, clip_x=true, Column(width(grow=grow), Alignment.Start, child_gap=6px, lines...)),))...))
end

"""
The card of the toast of news `it`, with its × `x`, its `badge` and its `button`, as
`error_card`'s: its title, and what more it says under it. News with no
title has its words in the title's place, in the title's colour, so a
sentence goes over as many lines as it needs.
"""
news_card(it, x; badge=nothing, button=nothing, shade=lifted) = begin
  c = toast_colours(:news)
  says(words, colour) = Box(width(grow=grow), Alignment.Start, Text(words, size=13px, family=SANS, color=colour, wrap=WrapMode.words))
  top = by_close(isempty(it.title) ? Text(it.words, size=14px, family=SANS, color=c.ink, wrap=WrapMode.words) :
                                     omni_label(it.title, 14, c.ink, weight="SemiBold", wrap=WrapMode.words))
  extras = filter(!isnothing, (badge, button))
  Box(width(NEWS_W), padding(NEWS_PAD...), radius(12px), border(1px, :solid, c.line), background(c.bg), shade,
    # The edge of a button reaches lower than the title does
    Column(width(grow=grow), Alignment.Start, child_gap=button === nothing ? 4px : 8px,
      Row(width(grow=grow), Alignment.Start, child_gap=8px, top, extras..., x),
      (isempty(it.title) || isempty(it.words) ? () : (says(it.words, c.dim),))...))
end

"""
The title `t` of a toast, or the words of one of news that has none, moved
down so that the middle of its capitals is level with the middle of the ×. A
one-line Text is only as tall as its capitals, so in a Row it sits at the top
of the ×. A title that wraps keeps its first line there.
"""
by_close(t::Text) = Box(width(grow=grow), Alignment.Start, padding(max(0px, (CLOSE_W - skia_cap_height(t)) / 2), 0px, 0px, 0px), t)

describe(x::ToastClose) = (c = toast_colours(toast_kind(x.key, editor(x)));
  Box(fixed(CLOSE_W), height(CLOSE_W), radius(CLOSE_W / 2), Alignment.Center, justify=Alignment.Center,
      background(ishovered(x) ? c.hover : clear), Icon("x-lg", size=12px, color=c.ink)))
cursor(::ToastClose) = :hand
onmouse(::ToastClose, ::MouseMove) = handled
onkey(x::ToastClose, ::KeyPress{Keys.mouse_left}) = (close_shown!(editor(x), x.key); handled)

# It's as tall as the ×, so the two are level
describe(b::ToastButton) = (c = toast_colours(toast_kind(b.key, editor(b)));
  Box(height(CLOSE_W), padding(9px, 0px), radius(CLOSE_W / 2), Alignment.Center, name="Button",
      border(1px, :solid, c.line), background(ishovered(b) ? c.hover : clear),
    Text(b.words, size=12px, family=SANS, subfamily="Medium", color=c.ink, wrap=WrapMode.none)))
cursor(::ToastButton) = :hand
onmouse(::ToastButton, ::MouseMove) = handled
onkey(b::ToastButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
# The toast closes first, so that its button can show another about the same. The button can be of
# an extension that loaded after the window opened.
onkey(b::ToastButton, ev::KeyRelease{Keys.mouse_left}) =
  click_ends!(() -> (e = editor(b); close_shown!(e, b.key); Base.invokelatest(b.act, e)), b, ev)

"""
Show the toasts at the bottom right of the window of `e` that are for the tab
that shows, or none when there are none. While the palette of commands shows,
they're over its bar.
"""
toasts_tick!(e) = begin
  win = window_of(e)
  win === nothing && return
  # A toast of news goes when its time is up. Till then the window draws again when the next one's is.
  filter!(it -> it.until > time(), TOASTS)
  # The seconds of a toast that waited for its tab start when the tab shows
  for (i, it) in enumerate(TOASTS)
    shows_in(it, e) && (TOASTS[i] = started(it))
  end
  shown = toasts_in(e)
  isempty(shown) && return close_popup!(win, :toasts)
  next = minimum(it -> it.until, shown)
  isfinite(next) && redraw_in!(e, max(0.0, next - time()))
  wide, high = window_size(e)
  bottom = high - TOAST_EDGE
  e.popup == :commands && (bottom = min(bottom, px(palette_plan(e, palette(e)).band.y) - TOAST_EDGE))
  t = node!(Toasts, e, :toasts)
  # The toasts of another tab start in a deck, though the last tab's were spread out
  t.page == page_of(e) || (t.page = page_of(e); t.expanded = false)
  length(shown) > 1 || (t.expanded = false)
  # A spread-out list has room on each side for the shadows of its toasts, which stay where they were
  room = t.expanded ? TOAST_GAP : 0px
  # Under the toasts the mouse is theirs, and anywhere else it's the window's: a click elsewhere leaves them
  popup!(win, t, anchor=(wide - TOAST_EDGE - TOAST_W - room, bottom + room, TOAST_W + 2room, 0px), placement=:top, width=TOAST_W + 2room, key=:toasts, modal=false)
  nothing
end

"Activate the two-tier stacked environment when running Ladder from source."
setup_source_env!(; user_env::AbstractString=joinpath(Facts.support_dir(), "env")) = begin
  active = Base.active_project()
  active_dir = active === nothing ? nothing : abspath(dirname(active))
  ladder_root = abspath(Facts.ROOT)
  builtin_env = (active_dir !== nothing && isdir(active_dir) &&
                 isfile(joinpath(active_dir, "Project.toml")) &&
                 realpath(active_dir) == realpath(ladder_root)) ? active_dir : ladder_root
  AppEnv.migrate_user_env!(user_env, AppEnv.builtin_package_uuids())
  AppEnv.activate_stacked_env!(user_env, builtin_env; include_global=true, kip_mod=Kip)
end

"""
Open an editor window and run it until it closes. `args` can name a Markdown
file or a folder, and `--paper` or `--night` to choose the colours for this
window. With no file, the window shows where Ladder was when it last quit, or
else the startup page: see "where Ladder opens".
"""
open_editor(args) = begin
  move_old_folders!()
  Base.in_sysimage(Base.PkgId(Kip)) || setup_source_env!()
  # macOS can pass its own -options to an app it opens, so skip anything with a dash
  paths = filter(a -> !startswith(a, "-"), args)
  Agent.announce()   # an agent's script knows from now on that this Ladder can send it a page
  home = startup_page!()
  Folders.page!()   # the page that lists what you ignore, which the Settings page links to
  async_startup = Threads.nthreads(:default) >= 2 && isfile(home)
  async_startup || run_startup!(home)
  was = isempty(paths) ? take_place!() : nothing
  # The code of the startup page can have made methods since this function started, like those of a kind of folder
  e = was === nothing ? build_editor(isempty(paths) ? home : paths[1]) : Base.invokelatest(place_editor, was)
  load_settings!(e)
  "--night" in args && (e.theme = :night)
  "--paper" in args && (e.theme = :paper)
  e.remember = true
  keep_recent!(e, e.buf.path)   # the page that it opened on, which showed before the window kept its places
  e.size = paper_window(screen_room(), e.side)
  w = window!(e, title="Ladder", size=e.size)
  was === nothing || put_place!(e, was)
  active = join(filter(!isempty, (e.folder, e.buf.path)), "\n")
  async_startup && start_startup_async!(home; active, defer=true)
  watch_idle!()
  # This returns when the last window has closed. The window is drawn with the methods of the startup page's code too.
  Base.invokelatest(display, w)
  keep_place!(quit_editor(e))
  # What code from the startup page does last, like the end of a look for email
  STARTUP_LOADING[] || foreach(f -> Base.invokelatest(f), values(AT_QUIT))
  # Each extension moves up to the new code that Ladder fetched, which loads the next time that Ladder opens
  x = Update.extensions()
  Update.quit!(x)
  # After Restart Ladder, the program that puts a newer version of the app in its place opens it again too
  x.again && (Update.own().again = true)
  # A newer version of the app that's ready takes the app's place once Ladder has quit
  done = Update.quit!(Update.own()) || Update.reopen!(x)
  # Julia's exit frees what the code of a page still uses, so Ladder waits for that code. Code that runs on
  # after that time stops with Ladder, and Ladder ends with no finalizers: see `leave`
  work_ended(QUIT_WAIT) || leave(0)
  done
end

"How many seconds Ladder waits, once its windows have closed, for the code of its pages to end"
const QUIT_WAIT = 5.0
