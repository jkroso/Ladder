# Footnotes, find in the page, spelling, comments in the margin, the page as HTML, and the lines that just changed on the disk
#
# [^name] in a line points to a footnote, and a line that starts [^name]: holds
# the footnote's text. The page shows a small number in place of each: 1 for
# the first footnote that the text points to, and so on. Hold ⌘ and click a
# number to go to its footnote, and click the footnote's number to go back.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl/skia" rectangle rounded_rectangle sk_color with_fill_paint
@use Base64: base64encode
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI GeometricUI describe window_of focus with_theme handled draw ui scene popup! close_popup! ishovered cursor redraw_in! TextInput Icon Mermaid click_starts! click_ends!
@use "../file_panel" ask_path
@use "../spelling" misspelt learn! dictionary_ready
@use "../text_search" SHORT_QUERY ascii_lower ascii_match
@use "../html" html footnotes NOTE escape inline_pictures
@use "../html_runtime" RawHtml with_html_ctx need! wrap_live style!
@use "../html_ui" ui_html
@use "../blocks/spark_view" SparkWord spark_html
@use "../blocks/csv_view" live
@use "../markdown" Kind classify spans words
@use "../blocks/sheet" SHEET NONE parts shown uses ident sheetcells known
@use "../blocks/sheet_view" cellflow row_top exprpieces
@use "../blocks/spreadsheet" moved
@use "../merge" follow
@use Colors: RGBA
@use "../base" exports...
@use "../additions" exports...
@use "../blocks/linkcard_view" exports...
@use "../blocks/math_view" exports...
@use "../code/julia_levels" exports...
@use "../files/file_view" exports...
@use "../blocks/columns_view" exports...
@use "../blocks/live_view" exports...
@use "../blocks/schedule_view" exports...
@use "../blocks/timelog_view" exports...
@use "../agent/page" marking
@use "../files/media_view" table_html
@use "./page_async" with_sync_page

export notes, notes_stamp, follow_note!, NOTE_KEY, NOTE_WAIT, NOTE_CARD_W, note_at, note_card, note_peek!,
       FindBar, FindButton, find_input, open_find!, found, go_found!, find_step!, find_tick!,
       find_key!, FIND_W, findbar, CHECKED, spellable, misspellings, misspelling_at, respell!,
       spelling!, stretches, annotate, COMMENT_W, COMMENT_GAP, COMMENT_PAD, COMMENT_SPACE,
       COMMENT_LEADING, PageComment, has_comments, comments_in, comment_w, comment_room,
       comment_balance, with_comments, page_comments, comment_face, Comments, CommentCard,
       mark_commented, add_comment!, selected_word, same_word, sheet_name_at, name_places, outline_same_word, spell_act!,
       SVG_TEXT_AS_SHAPES, diagram_svg, diagram_png, export_html!, write_html!, stay!, FRESH, FRESH_FADE, fresh!, fresh,
       draw_fresh, NotePeek, note_peeked, FindState, CommentsSeen, FreshLines, save_panel, SPELL_EPOCH

const NOTES_STAMP = Ref(0)

"The number of each footnote of the document, by name, updated incrementally via `change_since`."
notes(e) = begin
  b = e.buf
  pc = page_cache(e, b)
  pc.notes_ver == b.version && return pc.notes
  lines = b.lines
  n = length(lines)
  ch = pc.notes_ver >= 0 ? change_since(b, pc.notes_ver, pc.notes_len) : nothing
  if ch !== nothing
    old_n = ch.old_length
    delta = n - old_n
    lo = ch.head + 1
    hi = n - ch.tail
    old_hi = old_n - ch.tail
    nl = pc.notes_lines
    # Fast path: single-region edit on a document with no footnotes before or after
    if isempty(nl)
      any_new = false
      @inbounds for i in lo:hi
        if occursin("[^", lines[i])
          push!(nl, i)
          any_new = true
        end
      end
      pc.notes_ver = b.version
      pc.notes_len = n
      if !any_new && isempty(pc.notes)
        return pc.notes
      end
    else
      # Rebuild sorted `notes_lines` keeping untouched prefix and shifted suffix
      updated = Int[]
      sizehint!(updated, length(nl))
      for idx in nl
        idx < lo && push!(updated, idx)
      end
      @inbounds for i in lo:hi
        occursin("[^", lines[i]) && push!(updated, i)
      end
      for idx in nl
        idx > old_hi && push!(updated, idx + delta)
      end
      pc.notes_lines = updated
      pc.notes_ver = b.version
      pc.notes_len = n
    end
    val = isempty(pc.notes_lines) ? Dict{String,Int}() : footnotes((@inbounds(lines[i]) for i in pc.notes_lines))
    if pc.notes != val
      pc.notes_stamp = (NOTES_STAMP[] += 1)
      pc.notes = val
    end
    return pc.notes
  end
  nl = Int[]
  @inbounds for i in 1:n
    occursin("[^", lines[i]) && push!(nl, i)
  end
  pc.notes_lines = nl
  val = isempty(nl) ? Dict{String,Int}() : footnotes((@inbounds(lines[i]) for i in nl))
  if pc.notes_ver < 0 || pc.notes != val
    pc.notes_stamp = (NOTES_STAMP[] += 1)
  end
  pc.notes_ver = b.version
  pc.notes_len = n
  pc.notes = val
  val
end

"Changes only when the footnote numbering map of `e.buf` actually changes"
notes_stamp(e) = (notes(e); page_cache(e).notes_stamp)

"The number that shows for the footnote `name`, as text"
note_mark(e, name) = (n = get(notes(e), String(name), 0); n == 0 ? String(name) : string(n))

"Go from where a footnote's number was clicked to its footnote, or from the footnote back to the first place that points to it"
follow_note!(e, name) = begin
  b = e.buf
  starts(text) = (m = match(NOTE, text); m !== nothing && m[1] == name)
  w = window_of(e)
  here = w === nothing ? b.caret[1] : locate(e, w.mouse)[1]
  to = if starts(b.lines[here])
    i = findfirst(text -> !starts(text) && occursin("[^$name]", text), b.lines)
    i === nothing ? nothing : (i, length(first(split(b.lines[i], "[^$name]"))))
  else
    i = findfirst(starts, b.lines)
    i === nothing ? nothing : line_end(b, i)
  end
  to === nothing && return
  b.caret = b.anchor = to
  touch!(e)
end

# When the mouse rests on a footnote's number in the text, a card under the
# number shows the footnote, as the page reads, so you can read it without
# going to the end of the page. The card goes when the mouse leaves the number,
# when a key like ⌘ is held, and while the mouse button is down.

const NOTE_KEY = :footnote   # the key of the popup with a footnote's card
const NOTE_WAIT = 0.25       # seconds that the mouse rests on a number before its card shows
const NOTE_CARD_W = 380px    # how wide the card is

"""
The footnote number under the mouse at `pos`, in a line that points to the
footnote: the footnote's name, and where the number is in the page's text, or
nothing. The number at the start of the footnote's own line isn't one.
"""
note_at(e, pos) = begin
  (isempty(e.layout) || e.buf.view != :markdown) && return nothing
  dx, dy = pos[1] - e.origin[1], pos[2] - e.origin[2]
  dy < 0px && return nothing
  it = e.layout[item_under(e, dx, dy)]
  f = it.content
  (f isa Flow && it.first == it.last) || return nothing
  x, y = dx, dy - it.top
  for (k, vl) in enumerate(f.lines)
    top = line_top(f, k)
    top <= y < top + vl.high || continue
    for s in vl.segs
      (startswith(s.link, '^') && s.x - 2px <= x < s.x + s.w + 2px) || continue
      name = String(s.link[2:end])
      m = match(NOTE, e.buf.lines[it.first])
      m !== nothing && m[1] == name && return nothing
      return (line=it.first, name=name, x=s.x, top=it.top + top, w=s.w, high=vl.high)
    end
  end
  nothing
end

"""
The card of the footnote `name` of the page of `e`: its number, over its text
as the page reads, a little smaller than the page's own text. It's nothing
when the page has no line that holds the footnote.
"""
note_card(e, name) = begin
  b = e.buf
  i = findfirst(l -> (m = match(NOTE, l); m !== nothing && m[1] == name), b.lines)
  i === nothing && return nothing
  line = b.lines[i]
  text = String(SubString(line, ncodeunits(match(NOTE, line).match) + 1))
  isempty(strip(text)) && return nothing
  wide = NOTE_CARD_W - 2 * 6px - 2 * 14px   # the card has 6px of room on each side, and the text 14px inside that
  zoom = e.zoom
  e.zoom = zoom * PAGE_ZOOM
  # -1 says that the line isn't one of the document's, so its inline code isn't run
  f = try laid(e, text, classify([text])[1], false, -1, wide) finally e.zoom = zoom end
  Column(fixed(NOTE_CARD_W), Alignment.Start, padding(6px), radius(8px), background(colours.block),
         border(1px, :solid, colours.line), lifted, child_gap=4px, name="Footnote",
    Row(width(grow=grow), height(22px), padding(8px, 0px), child_gap=6px, Alignment.Center,
      Icon("superscript", size=12px, color=colours.dim), label("Footnote $(note_mark(e, name))", 12px, color=colours.dim)),
    Box(width(grow=grow), height(tall(f) + 2TEXT_PAD), padding(14px, 0px), radius(5px), background(colours.bg),
      Column(width(grow=grow), Alignment.Start, spacer(TEXT_PAD), describe(e, Item(0, 0, 0px, tall(f), f), f))))
end

"The footnote whose number the mouse is on, which the window keeps so that its card shows once the mouse has rested there: see `note_peek!`"
@def mutable struct NotePeek
  on::Union{Nothing,NamedTuple{(:at, :since, :shown)}} = nothing   # the footnote, since when, and whether its card shows
end

"True while the mouse is on the number of a footnote of the page of `e`"
note_peeked(e) = state_of(e, NotePeek).on !== nothing

"""
In each frame: show the card of the footnote whose number the mouse has
rested on, and take it away when the mouse leaves the number.
"""
note_peek!(e) = begin
  w = window_of(e)
  w === nothing && return nothing
  over = e.popup == :none && unmodified(w) && !(Keys.mouse_left in w.keys) && ishovered(node!(Document, e, :document))
  found = over ? note_at(e, w.mouse) : nothing
  kept = state_of(e, NotePeek)
  was = kept.on
  if found === nothing
    was === nothing && return nothing
    kept.on = nothing
    close_popup!(w, NOTE_KEY)
    return nothing
  end
  if was === nothing || was.at != found
    was === nothing || close_popup!(w, NOTE_KEY)
    kept.on = (at=found, since=time(), shown=false)
    redraw_in!(e, NOTE_WAIT)
    return nothing
  end
  was.shown && return nothing
  wait = NOTE_WAIT - (time() - was.since)
  wait > 0 && return (redraw_in!(e, wait); nothing)
  kept.on = (at=found, since=was.since, shown=true)
  card = note_card(e, found.name)
  card === nothing && return nothing
  popup!(w, card, anchor=(e.origin[1] + found.x, e.origin[2] + found.top, max(found.w, 4px), found.high),
         placement=:below, gap=4px, key=NOTE_KEY, input=false)
  nothing
end

# --- find in the page ----------------------------------------------------------------------
#
# In a file with no search under a › of the path in the top bar, like a file of
# code, ⌘F opens a bar at the top right of the page. (In a page of Markdown, ⌘F
# shows that search: see `find!`.) Each place in the document that has the
# bar's text gets a mark, and the selection goes to the first one after the
# caret. Return and ⌘G go to the next place, ⇧Return and ⌘⇧G go to the one
# before, and esc closes the bar. Capitals don't matter.

"The bar that finds text in the page"
@def mutable struct FindBar <: SemanticUI end
"A button of that bar: `:previous`, `:next` or `:close`"
@def mutable struct FindButton <: SemanticUI
  action::Symbol = :next
end

const FindMatches = Vector{NTuple{3,Int}}
const FIND_HISTORY_BYTES = 2 * 1024^2

"What a window keeps of the bar that finds text in the page, between frames"
@def mutable struct FindState
  open::Bool = false                           # the bar shows
  input::Union{Nothing,TextInput} = nothing    # the bar's field, once it has been asked for
  text::String = ""                            # the field's text when the page last went to a place that has it
  source::WeakRef = WeakRef(nothing)          # a reopened file can have the same path and version
  version::Int = -1
  rows::Int = 0
  query::String = ""
  found::FindMatches = NTuple{3,Int}[]
  prefixes::Vector{Tuple{String,FindMatches}} = Tuple{String,FindMatches}[]
end

finding(e) = state_of(e, FindState).open
find_input(e) = begin
  s = state_of(e, FindState)
  s.input === nothing && (s.input = own!(e, TextInput(placeholder="Find in the page", font_family=SANS, font_size=14px,
                                                     look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))))
  s.input::TextInput
end

"Open the bar and give it the keyboard. What's selected goes into it, if that's part of one line."
open_find!(e) = begin
  b = e.buf
  i = find_input(e)
  lo, hi = selection(b)
  selecting(b) && lo[1] == hi[1] && (i.text = rest(head(b.lines[lo[1]], hi[2]), lo[2]))
  i.anchor, i.cursor = 0, length(i.text)
  s = state_of(e, FindState)
  s.open = true
  s.text = i.text
  focus(i)
  nothing
end

close_find!(e) = (state_of(e, FindState).open = false; focus(e); touch!(e); nothing)

"Append non-overlapping matches, counting each UTF-8 character only once on long lines."
find_on_line!(out, i, line, q, n) = begin
  if n <= SHORT_QUERY && isascii(line)
    sizeof(q) == n || return
    a = codeunit(q, 1)
    col = 0
    while col <= sizeof(line) - n
      if ascii_lower(codeunit(line, col + 1)) == a && ascii_match(line, col, q, 2)
        push!(out, (i, col, col + n))
        col += n
      else
        col += 1
      end
    end
    return
  end
  # The first keystrokes visit most lines. Compare in place to avoid a lowercase copy.
  if n == 1
    want = first(q)
    for (j, c) in enumerate(line)
      lowercase(c) == want && push!(out, (i, j - 1, j))
    end
    return
  elseif n == 2
    a, b = first(q), last(q)
    saw_first = false
    for (j, c) in enumerate(line)
      low = lowercase(c)
      hit = saw_first && low == b
      hit && push!(out, (i, j - 2, j))
      saw_first = !hit && low == a   # don't reuse the end of a match
    end
    return
  end
  low = lowercase(line)
  start, col = 1, 0
  while start <= lastindex(low)
    at = findnext(q, low, start)
    at === nothing && break
    lo = col + length(low, start, first(at)) - 1
    col = lo + n
    push!(out, (i, lo, col))
    start = nextind(low, last(at))
  end
end

# Backspacing can restore an earlier result directly. Keep only ancestors
# of the current query, up to eight results and 2 MiB of text and matches.
find_prefix!(s, q, same) = begin
  prior = s.prefixes
  if !same || isempty(q)
    empty!(prior)
  elseif !isempty(s.query) && startswith(q, s.query)
    size = sizeof(s.query) + sizeof(s.found)
    if size <= FIND_HISTORY_BYTES
      push!(prior, (s.query, s.found))
      while length(prior) > 8 || sum(p -> sizeof(p[1]) + sizeof(p[2]), prior) > FIND_HISTORY_BYTES
        popfirst!(prior)
      end
    end
    return s.query, s.found
  else
    while !isempty(prior) && !startswith(q, last(prior)[1])
      pop!(prior)
    end
    isempty(prior) || return last(prior)[1] == q ? pop!(prior) : last(prior)
  end
  "", s.found
end

# Matches never span lines. The edit journal identifies the unchanged
# prefix and suffix, including when several edits arrive between frames.
find_changed!(out, old, lines, q, n, change) = begin
  before = searchsortedfirst(old, (change.head + 1, 0, 0)) - 1
  after = searchsortedfirst(old, (change.old_length - change.tail + 1, 0, 0))
  for i in change.head+1:change.new_length-change.tail
    find_on_line!(out, i, lines[i], q, n)
  end
  shift = change.new_length - change.old_length
  # Most typing leaves all matches in place. Compare just the edited
  # lines before copying what can be a very long list of positions.
  if (shift == 0 || after > length(old)) && out == @view(old[before+1:after-1])
    return old
  end
  matches = FindMatches(undef, before + length(out) + length(old) - after + 1)
  copyto!(matches, 1, old, 1, before)
  copyto!(matches, before + 1, out, 1, length(out))
  k = before + length(out)
  if shift == 0
    copyto!(matches, k + 1, old, after, length(old) - after + 1)
  else
    for (i, lo, hi) in @view old[after:end]
      k += 1
      matches[k] = (i + shift, lo, hi)
    end
  end
  matches
end

"Each place in the document that has the bar's text: its line, and the columns where it starts and ends"
found(e) = begin
  s = state_of(e, FindState)
  b = e.buf
  q = s.open ? lowercase(find_input(e).text) : ""
  current = s.source.value === b
  same = current && s.version == b.version
  (isempty(q) || same) && s.query == q && return s.found
  prefix, matches = find_prefix!(s, q, same)
  if !isempty(q) && prefix == q
    s.query, s.found = q, matches
    return matches
  end
  out = NTuple{3,Int}[]
  n = length(q)
  if !isempty(prefix)
    # When the first letter occurs only once in the old query, we know
    # every possible start. Otherwise a match could have been hidden
    # inside another one, as when extending "aa" to "aab" in "aaab".
    extend = n <= SHORT_QUERY && sizeof(q) == n && count(==(first(q)), prefix) == 1
    previous, check, stop = 0, false, 0
    for (i, lo, hi) in matches
      line = b.lines[i]
      if i != previous
        previous, check, stop = i, extend && isascii(line), 0
        check || find_on_line!(out, i, line, q, n)
      end
      if check && stop <= lo && lo + n <= sizeof(line) && ascii_match(line, lo, q, hi - lo + 1)
        stop = lo + n
        push!(out, (i, lo, stop))
      end
    end
  elseif n > 0
    change = current && s.query == q ? change_since(b, s.version, s.rows) : nothing
    if change === nothing
      for (i, line) in enumerate(b.lines)
        find_on_line!(out, i, line, q, n)
      end
    else
      out = find_changed!(out, s.found, b.lines, q, n, change)
    end
  end
  current || (s.source = WeakRef(b))
  s.version, s.rows, s.query, s.found = b.version, length(b.lines), q, out
  out
end

"Select the place at `k` of the places found, and scroll to it"
go_found!(e, k) = begin
  i, lo, hi = found(e)[k]
  b = e.buf
  b.anchor, b.caret = (i, lo), (i, hi)
  touch!(e)
end

"Go to the next place after the selection, or with `by` of -1 to the one before it. After the last place comes the first."
find_step!(e, by=1) = begin
  places = found(e)
  isempty(places) && return
  lo, hi = selection(e.buf)
  k = by > 0 ? searchsortedfirst(places, (hi[1], hi[2], 0)) :
    searchsortedlast(places, (lo[1], 0, lo[2]), by=p -> (p[1], p[3]))
  go_found!(e, mod1(k, length(places)))
end

"When the bar's text changes, go to the first place at or after the start of the selection"
find_tick!(e) = begin
  finding(e) || return
  text = find_input(e).text
  s = state_of(e, FindState)
  text == s.text && return
  s.text = text
  places = found(e)
  isempty(places) && return
  lo, _ = selection(e.buf)
  k = searchsortedfirst(places, (lo[1], lo[2], 0))
  go_found!(e, k > length(places) ? 1 : k)
end

"What a key does while the bar has the keyboard. `command` is the command that the key bindings give the key, or nothing."
find_key!(e, w, K, command) = begin
  if K == Keys.escape && unmodified(w)
    close_find!(e)
  elseif K == Keys.enter && (unmodified(w) || only_held(w, Keys.shft))
    # ⇧Return goes back to the place found before
    find_step!(e, only_held(w, Keys.shft) ? -1 : 1)
  elseif command == :find
    i = find_input(e)
    i.anchor, i.cursor = 0, length(i.text)
  elseif command in (:find_next, :find_last) || (command !== nothing && command_kind(command) == :window)
    run!(e, w, command)
  end
  nothing
end

const FIND_W = 330px

describe(f::FindBar) = begin
  e = editor(f)
  i = find_input(e)
  i.color, i.placeholder_color = colours.ink, colours.faint
  places = found(e)
  lo, hi = selection(e.buf)
  selected = (lo[1], lo[2], hi[2])
  k = searchsortedfirst(places, selected)
  lo[1] == hi[1] && k <= length(places) && places[k] == selected || (k = 0)
  count = isempty(i.text) ? "" : isempty(places) ? "Not found" : k == 0 ? string(length(places)) : "$k of $(length(places))"
  Row(fixed(FIND_W), height(38px), padding(0px, 6px, 0px, 12px), child_gap=6px, radius(9px), background(colours.float),
      border(1px, :solid, colours.line), lifted,
    Icon("search", size=13px, color=colours.dim), Box(width(2px)), i,
    label(count, 12px, color=colours.dim), Box(width(2px)),
    [node!(() -> FindButton(action=a), e, (:find, a)) for a in (:previous, :next, :close)]...)
end

cursor(::FindBar) = :ibeam
onkey(f::FindBar, ::KeyPress{Keys.mouse_left}) = (focus(find_input(editor(f))); handled)

describe(b::FindButton) = Box(width(24px), height(24px), radius(5px), background(ishovered(b) ? colours.hover : clear),
  Icon(b.action == :previous ? "chevron-up" : b.action == :next ? "chevron-down" : "x-lg", size=11px, color=colours.dim))

cursor(::FindButton) = :hand
onkey(b::FindButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::FindButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  e = editor(b)
  b.action == :close ? close_find!(e) : find_step!(e, b.action == :previous ? -1 : 1)
  handled
end

"The find bar, placed at the top right of the window, under the top bar. Nothing when it's closed."
findbar(e) = finding(e) ? (Row(width(grow=grow), height(grow=grow), Alignment.Start, justify=Alignment.End,
                               padding(bar_bottom(e) + 6px, 22px, 0px, 0px), node!(FindBar, e, :findbar)),) : ()

# --- spelling --------------------------------------------------------------------------------
#
# The system checks the spelling of the page's text. A word that its dictionary
# doesn't have gets a line of red dots under it. A right-click on the word
# offers the words it may have been meant to be, and Learn Spelling, which
# teaches the dictionary the word. Code isn't checked, and nor is the word that
# the caret is in, which may not be finished. The settings page turns it off.

const CHECKED = (Kind.paragraph, Kind.heading, Kind.bullet, Kind.ordered, Kind.todo, Kind.blockquote)

"""
True when `text` is a word that a dictionary could have. The name of a file,
like notes.md, a name from code, like page_width, and a web address aren't,
and nor is the app's own name.
"""
spellable(text::AbstractString) = text != "Ladder" && !any(c -> isdigit(c) || c in "._/@:\\", text)

const NO_MISSPELLINGS = Tuple{Int,Int}[]
const SPELL_FRAME_BUDGET = 4
const SPELL_FRAME_TIME = Sys.isapple() ? typemax(UInt) : UInt(1_000_000)   # nanoseconds after which a frame checks no more lines

"Every word of line `i` that's spelt wrong: the columns where it starts and ends"
misspellings(e, i) = begin
  b = e.buf
  text, line = b.lines[i], kinds(b)[i]
  # A page that's never changed is somebody's words as they wrote them, so its spelling isn't marked
  (e.spelling && !b.fixed && line.kind in CHECKED) || return NO_MISSPELLINGS
  sp = page_cache(e, b).spelling
  length(sp) >= 2048 && empty!(sp)
  get!(sp, (text, line.prefix)) do
    out = Tuple{Int,Int}[]
    occursin(PICTURE_LINE, text) && return out
    for s in spans(rest(text, line.prefix), line.prefix)
      # The address of a link and the name of a footnote are markup, so only the words that show are checked. A comment doesn't show.
      (s.markup || s.comment || s.code || s.math || startswith(s.link, '^')) && continue
      for (lo, hi) in misspelt(s.text)
        spellable(rest(head(s.text, hi), lo)) && push!(out, (s.col + lo, s.col + hi))
      end
    end
    out
  end
end

"The wrong word at `at`, as its line and its columns, or nothing"
misspelling_at(e, at::Pos) = begin
  k = findfirst(((lo, hi),) -> lo <= at[2] <= hi, misspellings(e, at[1]))
  k === nothing ? nothing : (at[1], misspellings(e, at[1])[k]...)
end

const SPELL_EPOCH = Ref(0)

"Change the spelling of every line again, after the dictionary learns a word"
respell!(e) = (SPELL_EPOCH[] += 1; empty!(page_cache(e).spelling); e)

"Turn the spelling check on or off"
spelling!(e, on::Bool) = (e.spelling = on; save_settings!(e); rerun!(e, :spelling); e)
add_command!(spelling!, title="Turn the spelling check on or off")

"""
Where columns `from` to `to` of `f` are on the screen. A line of the document
can wrap, so there's one for each line of the screen that has some of them: its
left, its right, its top and its height, from the top left of `f`.
"""
stretches(f::Flow, from, to) = begin
  out = NTuple{4,px}[]
  for (k, vl) in enumerate(f.lines)
    (from < vl.to && to > vl.from) || continue
    x1, x2 = col_edges(vl, max(from, vl.from), min(to, vl.to))
    x2 > x1 && push!(out, (x1, x2, line_top(f, k), vl.high))
  end
  out
end

"Draw a mark over each place that the find bar found, and a line of dots under each word that's spelt wrong"
annotate(ctx, e, ui) = begin
  b = e.buf
  places = found(e)
  (isempty(places) && !e.spelling) && return
  lo, hi = selection(b)
  dots = C_NULL
  rect_ref = Ref{Skia.sk_rect_t}()
  left0 = Float32(num(ui.left))
  win = window_of(e)
  budget = win !== nothing && isopen(win) ? SPELL_FRAME_BUDGET : typemax(Int)
  more_spell = false
  spell_from = time_ns()
  check_spell = e.spelling && !b.fixed
  if check_spell && budget != typemax(Int) && !dictionary_ready()
    # The dots come once the dictionary is loaded, and the frames go on until then
    SPELL_EPOCH[] += 1
    redraw_in!(e, 0.1)
    check_spell = false
  end
  sp = check_spell ? page_cache(e, b).spelling : nothing
  ks = check_spell ? kinds(b) : nothing
  clip_ref = Ref{Skia.sk_rect_t}()
  has_clip = Skia.sk_canvas_get_local_clip_bounds(ctx, clip_ref)
  vis_top = has_clip ? px(clip_ref[].top) - 4px : px(-Inf)
  vis_bot = has_clip ? px(clip_ref[].bottom) + 4px : px(Inf)
  for it in @view e.layout[e.shown]
    top = ui.top + it.top
    top > vis_bot && break
    top + it.tall < vis_top && continue
    f = it.content
    f isa Flow || continue
    i = it.first
    k = searchsortedfirst(places, (i, 0, 0))
    while k <= length(places) && places[k][1] == i
      _, from, to = places[k]
      k += 1
      # The place that's selected has the selection's colour already
      (lo, hi) == ((i, from), (i, to)) && continue
      for (x1, x2, y, high) in stretches(f, from, to)
        tall = f.size * 1.35
        rounded_rectangle(ctx, ui.left + x1, top + y + (high - tall) / 2, x2 - x1, tall, 3px, background=FOUND)
      end
    end
    check_spell || continue
    line = @inbounds ks[i]
    line.kind in CHECKED || continue
    text = @inbounds b.lines[i]
    wrong = get(sp, (text, line.prefix), nothing)
    if wrong === nothing
      if budget > 0 && time_ns() - spell_from <= SPELL_FRAME_TIME
        budget -= 1
        wrong = misspellings(e, i)
      else
        more_spell = true
        continue
      end
    end
    for (from, to) in wrong
      # A word that's still being typed isn't wrong yet
      !b.reading && b.caret[1] == i && from <= b.caret[2] <= to && continue
      for (x1, x2, y, high) in stretches(f, from, to)
        under = Float32(num(top + y + high / 2 + f.size * 0.46))
        dots == C_NULL && (dots = Skia.sk_path_new())
        for x in num(x1):3.0:num(x2)-1.5
          lx = left0 + Float32(x)
          rect_ref[] = Skia.sk_rect_t(lx, under, lx + 1.5f0, under + 1.5f0)
          Skia.sk_path_add_rect(dots, rect_ref, Skia.SK_PATH_DIRECTION_CW)
        end
      end
    end
  end
  if dots != C_NULL
    with_fill_paint(SPELL_RED) do paint
      Skia.sk_canvas_draw_path(ctx, dots, paint)
    end
    Skia.sk_path_delete(dots)
  end
  if more_spell
    SPELL_EPOCH[] += 1
    redraw_in!(e, 0)
  end
end

# --- comments in the margin --------------------------------------------------------------
#
# A comment is written as CriticMarkup writes it: {>>a comment<<}. The words
# that it's about go before it, between {== and ==}, and have a highlighter's
# colour behind them: {==these words==}{>>a comment<<}. A comment with no words
# before it is about the place where it is. Rich text hides the comment's
# markup and its words, and shows each comment as a card in the margin at the
# right of the text, level with the words that it's about. A comment that would
# go over the card above it goes under that card. When the window is too narrow
# for the cards beside the text, the text gets narrower.
#
# The mouse over a card marks the words that it's about. A click on a card
# puts the caret in its comment and takes that part of the page down a level,
# so the comment shows as it's written, to change. ⌘E takes it up again. Add
# Comment (⌘⌥M) puts a comment on the words that are selected.

const COMMENT_W = 230px      # how wide a comment's card is, before zooming
const COMMENT_GAP = 36px     # the room between the text and the cards
const COMMENT_PAD = 10px     # the room round a card's words
const COMMENT_SPACE = 8px    # the least room between two cards
const COMMENT_LEADING = 1.4  # how tall a line of a card is, for the size of its words

"A comment of the page: its line, the column where its words start, its words, the columns of the words that it's about, and how far down the page they are"
struct PageComment
  line::Int
  col::Int
  text::String
  lo::Int
  hi::Int
  at::px
end

"What a window keeps of whether its page has a comment for the margin: the page, its version, and whether it had one then"
@def mutable struct CommentsSeen
  seen::Union{Nothing,Tuple{String,Int,Bool}} = nothing
  buf::Any = nothing
  len::Int = 0
  ks::Any = nothing
  lines::Vector{Int} = Int[]
end

"True when the page shows comments in the margin: a page of Markdown, as rich text, with a comment in it"
has_comments(e) = begin
  b = e.buf
  (b.view == :markdown && !numbered(b) && wraps(e) && lowered(e) === nothing && hosted(e) === nothing) || return false
  cs = state_of(e, CommentsSeen)
  seen = cs.seen
  cs.buf === b && seen !== nothing && seen[1] == b.path && seen[2] == b.version && return seen[3]
  ks = kinds(b)
  lines = b.lines
  n = length(lines)
  ch = (cs.buf === b && seen !== nothing && seen[1] == b.path && cs.ks === ks) ? change_since(b, seen[2], cs.len) : nothing
  if ch !== nothing
    lo, hi = ch.head + 1, n - ch.tail
    old_hi = ch.old_length - ch.tail
    delta = n - ch.old_length
    cl = cs.lines
    if isempty(cl)
      @inbounds for i in lo:hi
        occursin("{>>", lines[i]) && push!(cl, i)
      end
    else
      updated = Int[]
      sizehint!(updated, length(cl))
      for idx in cl
        idx < lo && push!(updated, idx)
      end
      @inbounds for i in lo:hi
        occursin("{>>", lines[i]) && push!(updated, i)
      end
      for idx in cl
        idx > old_hi && push!(updated, idx + delta)
      end
      cs.lines = updated
    end
  else
    cl = Int[]
    @inbounds for i in 1:n
      occursin("{>>", lines[i]) && push!(cl, i)
    end
    cs.lines = cl
  end
  # {>> in code, or in a table, is no comment that the margin shows
  yes = !isempty(cs.lines) && any(i -> !(ks[i].kind in (Kind.code, Kind.fence, Kind.table)) &&
                                       !isempty(comments_in(spans(rest(lines[i], ks[i].prefix), ks[i].prefix))), cs.lines)
  cs.buf = b
  cs.len = n
  cs.ks = ks
  cs.seen = (b.path, b.version, yes)
  yes
end

"Where the words of each {>>comment<<} are in `ss`, the spans of a line"
comments_in(ss) = [k for (k, s) in enumerate(ss) if s.comment && k > 1 && ss[k-1].markup && ss[k-1].text == "{>>"]

comment_w(e) = COMMENT_W * e.zoom

"How much room the page's comments take at the right of its text: none when it has none"
comment_room(e) = has_comments(e) ? comment_w(e) + COMMENT_GAP * e.zoom : 0px

"""
The room before a page's text that balances the comments at its right, so
that the text stays in the middle of `space` while the window is wide enough.
"""
comment_balance(e, space) = (extra = comment_room(e); clamp(space - 2PAGE_X - e.width - extra, 0px, extra))

"The page's text, with its comments in a column at its right"
with_comments(e, page) = begin
  comment_room(e) == 0px && return page
  before = comment_balance(e, page_span(e)[2])
  Row(Alignment.Start, Box(fixed(before)), page, Box(fixed(COMMENT_GAP * e.zoom)), node!(Comments, e, :comments))
end

"The comments of the page that rich text shows, from the top, with where each goes in the margin"
page_comments(e) = begin
  b = e.buf
  has_comments(e) || return PageComment[]
  key = (b.path, b.version, b.plain, b.reading, b.plain ? b.caret : (0, 0), b.plain ? b.anchor : (0, 0),
         e.width, length(e.layout), isempty(e.layout) ? 0px : last(e.layout).top)
  cached = get(e.nodes, :page_comments_cache, nothing)
  cached !== nothing && cached[1] == key && return cached[2]::Vector{PageComment}
  out = PageComment[]
  ks = kinds(b)
  for it in e.layout
    f = it.content
    (f isa Flow && !f.raw && it.first == it.last) || continue
    text = b.lines[it.first]
    (occursin("{>>", text) && !(ks[it.first].kind in (Kind.code, Kind.fence, Kind.table))) || continue
    start = ks[it.first].prefix
    ss = spans(rest(text, start), start)
    open = raw_part(b, it.first)   # a comment that the caret is in shows in the text, as it's written
    for k in comments_in(ss)
      s = ss[k]
      markup_shows(open, s.col, s.col + length(s.text)) && continue
      # The words that it's about are between the {== and ==} just before it
      lo = hi = ss[k-1].col
      if k > 2 && ss[k-2].markup && ss[k-2].text == "==}"
        open = findlast(t -> t.markup && t.text == "{==", view(ss, 1:k-3))
        open === nothing || ((lo, hi) = (ss[open].col + 3, ss[k-2].col))
      end
      row, _ = spot(f, lo)
      push!(out, PageComment(it.first, s.col, strip(s.text), lo, hi, it.top + line_top(f, row)))
    end
  end
  e.nodes[:page_comments_cache] = (key, out)
  out
end

comment_face(e) = Face(SANS, "", body(e).size * 0.78, colours.ink, false)

"The column of the page's comments, each card level with the words that it's about"
@def mutable struct Comments <: SemanticUI end

"One comment of the page, as a card in the margin"
@def mutable struct CommentCard <: SemanticUI
  line::Int = 0
  col::Int = 0                   # the column where the comment's words start
  lo::Int = 0                    # the columns of the words that it's about
  hi::Int = 0
  lines::Vector{String} = String[]
end

describe(n::Comments) = begin
  e = editor(n)
  face = comment_face(e)
  high = face.size * COMMENT_LEADING
  parts = Any[]
  bottom = 0px   # where the last card ends
  for (k, note) in enumerate(page_comments(e))
    lines = filter(!isempty, wrapped(face, note.text, num(comment_w(e) - 2COMMENT_PAD)))
    # The card's first line is level with the words, and a card never goes over the one above it
    at = max(note.at - COMMENT_PAD + (body(e).size * 1.35 - high) / 2, k == 1 ? 0px : bottom + COMMENT_SPACE * e.zoom)
    push!(parts, spacer(at - bottom))
    card = node!(CommentCard, e, (:comment_card, k))
    card.line, card.col, card.lo, card.hi, card.lines = note.line, note.col, note.lo, note.hi, lines
    push!(parts, card)
    bottom = at + 2COMMENT_PAD + high * max(1, length(lines))
  end
  Column(fixed(comment_w(e)), Alignment.Start, parts...)
end

describe(c::CommentCard) = begin
  e = editor(c)
  face = comment_face(e)
  high = face.size * COMMENT_LEADING
  words = isempty(c.lines) ? [Row(height(high), Alignment.Center, spared("An empty comment", Face(face, color=colours.faint))...)] :
                             [Row(height(high), Alignment.Center, spared(line, face)...) for line in c.lines]
  Column(fixed(comment_w(e)), Alignment.Start, padding(COMMENT_PAD), radius(6px), name="Comment",
         background(ishovered(c) ? colours.active : colours.block), words...)
end

cursor(::CommentCard) = :hand

"A click on a card puts the caret at the start of its comment, and shows the comment as it's written"
onkey(c::CommentCard, ::KeyPress{Keys.mouse_left}) = begin
  e = editor(c)
  b = e.buf
  1 <= c.line <= length(b.lines) || return handled
  b.caret = b.anchor = (c.line, c.col)
  e.plain || level!(e)
  focus(e)
  touch!(e)
  handled
end

"While the mouse is over a comment's card, mark the words that it's about"
mark_commented(ctx, e, ui) = begin
  has_comments(e) || return
  for k in eachindex(page_comments(e))
    card = get(e.nodes, (:comment_card, k), nothing)
    (card isa CommentCard && ishovered(card)) || continue
    it = item(e, card.line)
    (it.first == card.line && it.content isa Flow) || continue
    f = it.content
    for (x1, x2, y, high) in stretches(f, card.lo, max(card.hi, card.lo + 1))
      tall = f.size * 1.35
      rounded_rectangle(ctx, ui.left + x1 - 2px, ui.top + it.top + y + (high - tall) / 2, x2 - x1 + 4px, tall, 3px, background=highlighter())
    end
  end
end

"""
Put a comment on the words that are selected, in the line where the selection
starts, and put the caret in it to type. With nothing selected, the comment is
about the place where the caret is. The caret's part of the page goes down a
level, so the comment shows as it's written.
"""
add_comment!(e) = begin
  b = e.buf
  (b.view == :markdown && !readonly(b)) || return e
  lo, hi = selection(b)
  hi[1] == lo[1] || (hi = (lo[1], length(b.lines[lo[1]])))
  words = excerpt(b, lo, hi)
  new = isempty(words) ? "{>><<}" : "{==" * words * "==}{>><<}"
  edit!(b, lo, hi, new)
  b.caret = b.anchor = (lo[1], lo[2] + length(new) - 3)
  e.plain || level!(e)
  touch!(e)
  e
end

"""
The word that's selected, or nothing. It's the text of a selection that has
only the characters of a word, all in one line.
"""
selected_word(b::Buffer) = begin
  lo, hi = selection(b)
  (lo != hi && lo[1] == hi[1]) || return nothing
  text = excerpt(b, lo, hi)
  all(isword, text) ? text : nothing
end

"""
The other places on screen that have the selected word. Each one is its line
and its columns, then the text that it's in as it's laid out, and where the top
left of that is from the top left of the page's text. A line of a table has
them in each of its cells. The word is found only where it's a word by itself,
as ⌘D finds it, so these are the places that ⌘D would select. A place that's
selected already isn't one of them.

A sheet has them in each of its cells too. When what's selected is a name that
the sheet knows, like `height` or `wall length`, they're the places where the
sheet reads that name, whatever their capitals are, as the sheet does: "Height"
in the name of a row, and `height` in an expression.
"""
same_word(e) = begin
  b = e.buf
  out = Tuple{Int,Int,Int,Flow,px,px}[]
  lo, hi = selection(b)
  (lo != hi && lo[1] == hi[1]) || return out
  text = excerpt(b, lo, hi)
  word = all(isword, text) ? text : nothing
  # The name of a row of a sheet can have spaces in it
  named = text == strip(text) && all(c -> isword(c) || c in (' ', '_'), text) ? ident(text) : ""
  (word === nothing && isempty(named)) && return out
  taken = [(b.anchor, b.caret); others(b)]
  free(i, from, to) = !any(t -> clash(((i, from), (i, to)), t), taken)
  for it in @view e.layout[e.shown]
    g = it.content
    # Text and tables have the places only of a word
    word === nothing && !(g isa Sheet) && continue
    if g isa Flow
      i = it.first
      for (from, to) in places(b.lines[i], word, true)
        free(i, from, to) && push!(out, (i, from, to, g, 0px, it.top))
      end
    elseif g isa Grid
      for (r, i) in enumerate(g.rows), (from, to) in places(b.lines[i], word, true)
        c = findfirst(cell -> cell.lo <= from && to <= cell.limit, g.cells[r])
        (c === nothing || !free(i, from, to)) && continue
        x, y = cell_origin(g, r, c)
        push!(out, (i, from, to, g.flows[r][c], x, it.top + y))
      end
    elseif g isa Sheet
      for (r, i, from, to) in sheet_places(e, it, g, word, named)
        c = findfirst(cell -> cell.lo <= from && to <= cell.limit, g.cells[r])
        (c === nothing || !free(i, from, to)) && continue
        f, x = cellflow(g, r, c)
        # A wide sheet starts in the margin at the left of the text
        push!(out, (i, from, to, f, item_room(e, it)[1] + x, it.top + row_top(g, r)))
      end
    end
  end
  out
end

"""
The places in the sheet `g`, the item `it`, that have what's selected: its
row, its line, and its columns. When `named`, the name that Julia knows the
selection by, is a name of the sheet, they're the places where the sheet reads
it. Else they're the places where `word` is a word by itself, or none when
`word` is nothing.
"""
sheet_places(e, it, g::Sheet, word, named) = begin
  b = e.buf
  out = Tuple{Int,Int,Int,Int}[]
  names = sheet_names(e, it, g)
  known = !isempty(named) && any(n -> ident(n) == named, names)
  (known || word !== nothing) || return out
  for (r, i) in enumerate(g.rows)
    found = known ? [(lo, hi) for (lo, hi, n) in uses(b.lines[i], names) if ident(n) == named] : places(b.lines[i], word, true)
    append!(out, ((r, i, lo, hi) for (lo, hi) in found))
  end
  out
end

"""
The names that the sheet `g`, the item `it`, has: its rows' and those that it
has from the parts of the page over it. A row can also write a name as Julia
knows it, like wall_length for "Wall length", so each is there that way too.
"""
sheet_names(e, it, g::Sheet) = begin
  b = e.buf
  names = String[strip(name) for name in Iterators.flatten(((first(parts(b.lines[i])) for i in g.rows), first.(sheet_given(e, it.first))))]
  unique!(filter!(!isempty, [names; ident.(names)]))
end

"""
The columns of the name of a sheet at column `col` of line `i`, or nothing
when the line isn't a row of a sheet or no name of the sheet is there. A name
like "wall length" has a space in it, and two clicks select all of it, in the
name of its row or in an expression.
"""
sheet_name_at(e, i::Int, col::Int) = begin
  isempty(e.layout) && return nothing
  it = item(e, i)
  g = it.content
  (g isa Sheet && it.first <= i <= it.last && i in g.rows) || return nothing
  for (lo, hi, _) in uses(e.buf.lines[i], sheet_names(e, it, g))
    lo <= col <= hi && return (lo, hi)
  end
  nothing
end

"""
The places in the page that have the name that's selected, as ⌘D goes to them,
in order, or nothing when what's selected isn't all of a name in a sheet. They
are where each sheet that has the name reads it, whatever its capitals and also
as Julia knows it, and, for a name that's one word, where that word is by
itself outside the sheets. So they're the places that `same_word` outlines.
"""
name_places(e) = begin
  b = e.buf
  lo, hi = selection(b)
  (lo[1] == hi[1] && sheet_name_at(e, lo...) == (lo[2], hi[2])) || return nothing
  text = excerpt(b, lo, hi)
  word = all(isword, text) ? text : nothing
  out = Tuple{Tuple{Int,Int},Tuple{Int,Int}}[]
  for it in e.layout
    g = it.content
    if g isa Sheet
      append!(out, (((i, from), (i, to)) for (_, i, from, to) in sheet_places(e, it, g, word, ident(text))))
    elseif word !== nothing
      for i in it.first:it.last, (from, to) in places(b.lines[i], word, true)
        push!(out, ((i, from), (i, to)))
      end
    end
  end
  sort!(out)
end

"""
Draw a line round each of the other places that have the word that's selected.
The page's text is at `ui`. A name in a sheet's expression is a chip with round
ends, and the line goes round the chip.
"""
outline_same_word(ctx, e, ui) = begin
  line = tint(colours.select, 0.8)
  for (i, from, to, f, x, y) in same_word(e)
    chip = item(e, i).content isa Sheet ? chip_at(f, from, to) : nothing
    if chip !== nothing
      seg, top, high = chip
      tall = num(f.size) * 1.45 + 3   # as tall as the chip that `sheetseg` draws, and the line just outside it
      round_box(ctx, num(ui.left + x + seg.x) - 1.5, num(ui.top + y + top) + (num(high) - tall) / 2, num(seg.w) + 3, tall, tall / 2, line=line)
      continue
    end
    for (x1, x2, top, high) in stretches(f, from, to)
      tall = num(f.size) * 1.35
      round_box(ctx, num(ui.left + x + x1) - 1.5, num(ui.top + y + top) + (num(high) - tall) / 2, num(x2 - x1) + 3, tall, 3.0, line=line)
    end
  end
end

"The chip of `f` that is columns `from` to `to`, with the top and the height of its line, or nothing"
chip_at(f::Flow, from, to) = begin
  for (k, vl) in enumerate(f.lines), seg in vl.segs
    seg.face.chip && seg.col == from && seg.col + seg.n == to && return (seg, line_top(f, k), vl.high)
  end
  nothing
end

"What the item at `k` of the spelling part of the page's menu does. `fixes` are the words it offers for the wrong word at `wrong`."
spell_act!(e, wrong, fixes, k) = begin
  i, lo, hi = wrong
  b = e.buf
  if k <= length(fixes)
    edit!(b, (i, lo), (i, hi), fixes[k])
    b.caret = b.anchor = (i, lo + length(fixes[k]))
    touch!(e)
  elseif k == max(1, length(fixes)) + 1
    learn!(rest(head(b.lines[i], hi), lo))
    respell!(e)
  end
  nothing
end

# --- the page as HTML ------------------------------------------------------------------------
#
# ⌘⇧E, and Export as HTML in the page's menu, write the document as a page of
# HTML that a browser can show. A sheet goes in as a table of its names and
# what they come to. A diagram goes in as a picture in SVG, drawn as the editor
# draws it. A live block goes in as its code, and inline code goes in as the
# text it made, when it made text.

"""
The colours of the palette `p` as CSS, for the part of the page that `selector`
names. The rules of an exported page read them by these names: see `STYLE` in html.jl.
"""
theme_css(p::Palette, selector=":root") = begin
  dark = RGBA(p.bg).r < 0.5
  vars = ["bg" => p.bg, "ink" => p.ink, "dim" => p.dim, "faint" => p.faint, "marker" => p.marker, "line" => p.line,
          "chip" => p.chip, "chip-line" => p.chip_line, "block" => p.block, "head" => p.head, "stripe" => p.stripe,
          "accent" => p.accent, "surface" => dark ? p.bg : p.float, "hover" => p.hover, "active" => p.active,
          "comment" => p.comment, "string" => p.string, "number" => p.number, "keyword" => p.keyword, "call" => p.call,
          "type" => p.type, "ok" => p.added, "bad" => p.removed]
  selector * " { " * join(("--ld-$name: $(css_colour(c));" for (name, c) in vars), " ") * " }\n"
end

"The CSS that gives an exported page the look of the editor `e`: its theme's colours, its font, and how wide its text gets"
page_css(e) = begin
  font = ":root { " * (isempty(e.font) ? "" : "--ld-font: \"$(replace(e.font, '"' => ""))\", Charter, Georgia, serif; ") * "--ld-width: $(round(Int, num(e.widest)))px; }\n"
  # A page with a control for its theme, like the `page_theme` picker, changes theme in the browser too
  theme_css(colours) * font * join(theme_css(getproperty(THEMES, name), "body[data-theme=\"$name\"]") for name in keys(THEMES))
end

"The name of the kind of code that has the colour `c` in a sheet's expression, like number, or \"\" for the colour of plain text"
token_kind(c) = begin
  for kind in (:comment, :string, :number, :keyword, :call, :type)
    RGBA{Float64}(getfield(colours, kind)) == RGBA{Float64}(c) && return string(kind)
  end
  ""
end

"A run of a sheet's expression as HTML: a name that the sheet knows is a chip, and code has its colour"
piece_html(p) = begin
  text = escape(p.text)
  # A line can break before a chip and after it, so a name goes to the next line whole when it has the room
  p.face.chip && return "<wbr><span class=\"ld-chip\">$text</span><wbr>"
  kind = token_kind(p.face.color)
  isempty(kind) ? text : "<span class=\"ld-tok-$kind\">$text</span>"
end

"""
The sheet between lines `s` and `t` as HTML, drawn as the editor draws it: each
row's name, its expression with a chip for each name that it uses, and what it
comes to at the right. The numbers are the ones that the editor worked out.
Nothing for a sheet that isn't closed, which the editor shows as code.
"""
sheet_html(e, s, t) = begin
  b = e.buf
  ks = kinds(b)
  (t > s + 1 && ks[t].kind == Kind.fence && ks[t].level == 1) || return nothing
  rows = collect(s+1:t-1)
  texts = [parts(b.lines[i]) for i in rows]
  given = sheet_given(e, s)
  results = something(run_sheet(e, block_place(b, SHEET, s), texts), (fill(NONE, length(texts)), false))[1]
  ink = Face(SHEET_FONT, SHEET_WEIGHT, body(e).size * 0.86, colours.ink, false)
  names = map(rows) do i
    cells = sheetcells(b.lines[i])
    length(cells) == 2 ? String(rest(head(b.lines[i], cells[1].hi), cells[1].lo)) : ""
  end
  made = map(enumerate(rows)) do (r, i)
    line, cells = b.lines[i], sheetcells(b.lines[i])
    expr = isempty(cells) ? "" : join(piece_html(p) for p in exprpieces(line, cells[end].lo, cells[end].hi, known(texts, r, given), ink))
    res = results[r]
    # A row that went wrong shows a !, which says what went wrong while the mouse is over it
    chip = isempty(res.text) ? "" : res.failed ? "<div class=\"ld-sh-res ld-sh-bad\" title=\"$(escape(res.text))\">!</div>" :
                                                 "<div class=\"ld-sh-res\">$(escape(res.text))</div>"
    "<div class=\"ld-sh-row\"><div class=\"ld-sh-name\">$(escape(names[r]))</div><div class=\"ld-sh-cell\"><div class=\"ld-sh-expr\">$expr</div>$chip</div></div>"
  end
  need!(:sheet)
  widened(b, s) && column_at(e, s) === nothing || return "<div class=\"ld-sheet\">\n" * join(made, "\n") * "\n</div>"
  # A wide sheet is wide here too, as `sheetgrid` lays it out. Its names are in the margin at the
  # left of the text, with the line after them at the text's left edge. `--names` is the length of the longest
  # name, and the style sheet takes as much of the margin as the window has.
  long = maximum(textwidth, names, init=0)
  # The results are past the sheet's right edge when the margin has room for the longest. Each letter of the
  # sheet's font is 0.6 of its size wide. A result has 9px each side of its words, and starts 11px past the edge.
  widest = maximum(res -> res.failed ? 1 : textwidth(res.text), results, init=0)
  letter = 0.6 * 0.86 * num(TEXT_SIZE)
  window = ceil(Int, num(e.widest) + 2 * (11 + widest * letter + 18 + 14))
  widest > 0 && style!("@media (min-width: $(window)px) { .ld-wide.ld-res-$widest .ld-sh-cell { position: relative; } " *
                       ".ld-wide.ld-res-$widest .ld-sh-res { position: absolute; left: calc(100% + 11px); top: 0; } " *
                       ".ld-wide.ld-res-$widest .ld-sh-row:first-child .ld-sh-res { top: 7px; } }")
  "<div class=\"ld-sheet ld-wide ld-res-$widest\" style=\"--names: $long\">\n" * join(made, "\n") * "\n</div>"
end

# Skia's SVG canvas draws text as shapes with this flag, so it needs no font where it's shown
const SVG_TEXT_AS_SHAPES = UInt32(1)

"""
The diagram that `code` describes, as a picture in SVG, or nothing if the code
can't be drawn as a diagram. It has the Sepia colours, which the page of HTML
has too, and it's as big as it is in the editor at its usual size. Its text is
drawn as shapes, so it looks the same on a computer that hasn't got the font.
`language` names the kind of code whose first line doesn't say it, like "d2".
Windows's Skia can't write SVG, so there the SVG holds a sharp PNG of the diagram.
"""
diagram_svg(code::AbstractString; language="") = begin
  Sys.iswindows() && return drawn_diagram(code; language) do scene, size, w, h
    png = scene_png(scene, size, w, h, 3)
    png === nothing ? nothing : "<svg viewBox=\"0 0 $w $h\" role=\"img\" xmlns=\"http://www.w3.org/2000/svg\" width=\"$w\" height=\"$h\">" *
      "<image width=\"$w\" height=\"$h\" href=\"data:image/png;base64,$(base64encode(png))\"/></svg>"
  end
  stream = Skia.sk_dynamic_memory_wstream_new()
  try
    drawn_diagram(code; language) do scene, size, w, h
      bounds = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
      canvas = GC.@preserve bounds Skia.sk_surface_make_canvas_svg(Base.unsafe_convert(Ptr{Skia.sk_rect_t}, bounds),
                                                                   Skia.sk_dynamic_memory_wstream_as_wstream(stream), SVG_TEXT_AS_SHAPES)
      draw(canvas, size, scene)
      # Skia writes the end of the SVG when the canvas is deleted. Its C functions can't delete
      # a canvas, so the canvas's C++ destructor does it.
      ccall((:_ZN8SkCanvasD0Ev, Skia.libskia), Cvoid, (Ptr{Cvoid},), canvas)
      bytes = Vector{UInt8}(undef, Skia.sk_dynamic_memory_wstream_bytes_written(stream))
      Skia.sk_dynamic_memory_wstream_read(stream, bytes, Csize_t(0), Csize_t(length(bytes)))
      # In a page of HTML the SVG needs no line that says it's XML. A viewBox lets a narrow window show it smaller.
      svg = replace(String(bytes), r"^<\?xml[^>]*>\s*" => "")
      replace(svg, "<svg " => "<svg viewBox=\"0 0 $w $h\" role=\"img\" ", count=1)
    end
  finally
    Skia.sk_dynamic_memory_wstream_delete(stream)
  end
end

"""
The diagram that `code` describes, as the bytes of a PNG picture, or nothing
if the code can't be drawn as a diagram. It has the colours of paper, white
behind black, and `scale` pixels to each px, so it's sharp on a page.
"""
diagram_png(code::AbstractString; language="", scale=2) =
  drawn_diagram((scene, size, w, h) -> scene_png(scene, size, w, h, scale; paper=colours.bg), code; language, palette=PAPER)

"The bytes of a PNG of `scene`, which is laid out in `w` × `h` px, with `scale` pixels to each px. Nothing is behind it unless `paper` gives a colour. It's nothing when the picture is too big."
scene_png(scene, size, w, h, scale; paper=nothing) = begin
  W, H = ceil(Int, w * scale), ceil(Int, h * scale)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(W), Int32(H)))
  GC.@preserve info begin
    surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    surface == C_NULL && return nothing
    try
      canvas = Skia.sk_surface_get_canvas(surface)
      Skia.sk_canvas_clear(canvas, paper === nothing ? 0x00000000 : sk_color(paper))
      Skia.sk_canvas_scale(canvas, Float32(scale), Float32(scale))
      draw(canvas, size, scene)
      image = Skia.sk_surface_make_image_snapshot(surface)
      encoded = Skia.sk_encode_png(C_NULL, image, Int32(6))
      bytes = copy(unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(encoded)), Skia.sk_data_get_size(encoded)))
      Skia.sk_data_unref(encoded)
      Skia.sk_image_unref(image)
      bytes
    finally
      Skia.sk_surface_unref(surface)
    end
  end
end

"""
Lay out the diagram that `code` describes in the colours `palette`, and give
`f` what's laid out, its size, and its width and its height in px. Gives
nothing when the code can't be drawn as a diagram.
"""
drawn_diagram(f, code::AbstractString; language="", palette=SEPIA) = begin
  isdiagram(code; language) || return nothing
  was = deepcopy(colours)
  use!(palette)
  try
    m = Mermaid(code; language)
    geo = with_theme(component_theme()) do
      convert(GeometricUI, m)
    end
    made = m.made === nothing ? nothing : m.made[2]
    (made === nothing || made isa Exception) && return nothing
    w, h = ceil(Int, made.w), ceil(Int, made.h)
    (w > 0 && h > 0) || return nothing
    size = (px(w), px(h))
    f(describe(Column(fixed(px(w)), Alignment.Start, geo), size), size, w, h)
  finally
    use!(was)
  end
end

"The `mermaid` code block from line `s` to line `t` as HTML: its diagram in an interactive pan/zoom viewer, or nothing to show its code"
diagram_html(e, s, t) = begin
  ks = kinds(e.buf)
  t > s && ks[t].kind == Kind.fence && ks[t].level == 1 || return nothing
  svg = diagram_svg(join(e.buf.lines[s+1:t-1], "\n"))
  svg === nothing && return nothing
  wrap_live("panzoom", "<div class=\"ld-pz-view\"><div class=\"ld-pz-inner\"><div class=\"diagram\">\n$svg</div></div></div>")
end

"Export a file-defined custom block (from `file_blocks.jl`) as HTML: module `html(node)` hook if defined, else `ui_html`"
custom_block_html(e, lang::AbstractString, s::Int, t::Int) = begin
  b = e.buf
  src = block_source(b, s)
  src === nothing && return nothing
  # Look up existing live FileBlock in layout or e.nodes
  k = findfirst(it -> it.first == s && it.content isa Live, e.layout)
  node = k === nothing ? nothing : e.layout[k].content.node
  if node === nothing
    for (nk, nv) in e.nodes
      if nk isa Tuple && length(nk) >= 3 && nk[1] === :file_block && nk[2] == b.path && hasfield(typeof(nv), :first) && nv.first == s
        node = nv; break
      end
    end
  end
  val = node !== nothing && hasfield(typeof(node), :value) ? getfield(node, :value) : node
  val === nothing && return nothing
  # Check if the custom block's defining module defines an optional `html(val)` method
  mod = parentmodule(typeof(val))
  if Base.invokelatest(isdefined, mod, :html)
    fn = Base.invokelatest(getglobal, mod, :html)
    if Base.invokelatest(hasmethod, fn, Tuple{typeof(val)})
      made = try Base.invokelatest(fn, val) catch; nothing end
      made isa AbstractString && return String(made)
    end
  end
  ui_html(e, val; diagram_fn=diagram_svg)
end

"""
The document as a page of HTML. A sum in a line of text that hasn't run, or
that went wrong, shows its code, and its code goes in `unshown`.
"""
page_html(e; unshown=String[]) = with_sync_page() do
  with_html_ctx() do _
    write_blocks!(e)   # a block that a file defines is in the page as what it holds now
    b = e.buf
    styled = Ref(false)   # whether the rules that give a card its look are in the page yet
    # The page has the colours of the theme that the editor shows it in. Each part reads them from `colours` as it's made.
    was = deepcopy(colours)
    use!(getproperty(THEMES, theme_shown(e)))
    try
      html(b.lines, title=title(b.path), style=page_css(e),
           block=(lang, s, t) -> begin
             if lang == LIVE
               code = join(b.lines[s+1:t-1], "\n")
               item = live(e, code)
               return item === nothing ? nothing : ui_html(e, item.node; code, diagram_fn=diagram_svg)
             elseif haskey(BLOCKS, lang)
               return block_html(e, lang, s, t)
             else
               return custom_block_html(e, lang, s, t)
             end
           end,
           value=code -> begin
             made = get(e.nodes, (:inline, b.path, code, 1), nothing)
             # A sum reads as the words that it made, as it does in the editor. The editor worked the number out, and
             # a browser can't work it out again: it has no units, no maps and none of the page's code.
             made isa Tuple && !made[2] && return made[1]
             if made isa Shown
               val = made.value
               val isa SparkWord && return RawHtml(spark_html(e, val))
               h = ui_html(e, val; code, inline=true, diagram_fn=diagram_svg)
               h === nothing || return RawHtml(h)
             end
             (made === nothing || made isa Tuple) && push!(unshown, code)
             nothing
           end,
           file=text -> (made = table_html(e, text)) !== nothing ? made : card_html(e, text, styled),
           columns=html_columns(e))
    finally
      use!(was)
    end
  end
end

"Ask where to save a file, with `name` to start with, in the document's folder. It gives the path, or nothing if you cancel."
save_panel(e, name) = ask_path(window_of(e); save=name, from=docdir(e))

"Write the document as a page of HTML, to the file that you choose"
export_html!(e, w) = begin
  e.buf.view == :markdown || return nothing   # only a Markdown file is a page
  path = save_panel(e, title(e.buf.path) * ".html")
  path === nothing && return nothing
  write_html!(e, path)
end

"""
Write the document as a page of HTML to the file at `path`. Its pictures are
in the file, so the page shows them in any folder. If Ladder can't make the
page or write the file, a toast in the window says why, and the log has the
whole error.
"""
write_html!(e, path) = begin
  try
    write(path, inline_pictures(page_html(e), docdir(e)))
  catch err
    @error "Ladder couldn't export the page as HTML" path exception=(err, catch_backtrace())
    say_failure!(e, "Ladder couldn't export the page", first(split(sprint(showerror, err), '\n')))
  end
  nothing
end

"""
The file changed on the disk, and `moved` is the lines that changed. Keep the
line at the top of the window where it is, so the text you're reading doesn't
jump when an agent adds lines above it.
"""
stay!(e, moved) = begin
  y = e.scroll.offset
  i = e.layout isa FileLayout ? file_row(e.layout, y) :
      e.layout isa PageLayout ? page_row(e.layout, y) :
      findfirst(it -> it.top + it.tall > y, e.layout)
  i === nothing && return
  it = e.layout[i]
  hold!(e, clamp(follow(moved, it.first), 1, length(e.buf.lines)), it.top - y)
end

# --- the lines that just changed on the disk ------------------------------------------------
#
# When something else changes the file, like an agent, a bar shows for a few
# seconds in the margin beside each line that it changed or added, and fades.
# While the diff button shows the file's changes since the last commit, a
# button with an eye beside it shows the bars again, beside every line that
# was changed since you last sent the page. They stay until you click the
# button again, or hide the changes.

const FRESH = 4.0        # how many seconds a bar shows
const FRESH_FADE = 1.5   # how many of them it takes to fade

"What a window keeps of the lines that changed on the disk a moment ago: when they changed, the page, and the runs of lines"
@def mutable struct FreshLines
  at::Float64 = 0.0
  path::String = ""
  runs::Vector{UnitRange{Int}} = UnitRange{Int}[]
end

"Remember the lines that just changed. `moved` is what `refresh!` gave."
fresh!(e, moved) = begin
  s = state_of(e, FreshLines)
  s.at, s.path, s.runs = time(), e.buf.path, UnitRange{Int}[c[2] for c in moved if !isempty(c[2])]
  (s.at, s.path, s.runs)
end

"The runs of lines of the page that changed on the disk in the last few seconds"
fresh(e) = begin
  s = state_of(e, FreshLines)
  (s.path == e.buf.path && time() - s.at < FRESH) && return s.runs
  s.at, s.path, s.runs = 0.0, "", UnitRange{Int}[]
  s.runs
end

"Draw a bar in the margin beside each item on screen that shows a line that just changed. The text starts at `left`, and its first line is at `top`."
draw_fresh(ctx, e, left, top) = begin
  # The button in the top bar keeps the bars of all the agent's changes on the page. They don't fade.
  kept = marking(e) ? theirs(e) : UnitRange{Int}[]
  runs = isempty(kept) ? fresh(e) : kept
  isempty(runs) && return
  strength = isempty(kept) ? clamp((FRESH - (time() - state_of(e, FreshLines).at)) / FRESH_FADE, 0, 1) : 1.0
  ink = RGBA(colours.accent, strength * 0.7)
  for it in @view e.layout[e.shown]
    any(r -> first(r) <= it.last && last(r) >= it.first, runs) || continue
    rectangle(ctx, left - 16px, top + it.top, 3px, it.tall, background=ink, border=0px)
  end
end
