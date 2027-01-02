# A block that's copied pastes into another page as a part of its page, like ![[costs#^prices]], and rows of a sheet paste as a sheet

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of focus handled clipboard! open_url redraw_in! rect
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring with_pool
@use "../folders/folder_table" drop_folder
@use "../markdown" Kind wikitarget WIDE_SETTING
@use "../files/eml" => Eml
@use "../blocks/sheet" SHEET parts sheetcells
@use "github.com/jkroso/URI.jl/FS" => FS AbstractDirectory
@use "../pasteboard" => Pasteboard
@use "../base" exports...
@use "../blocks/schedule_view" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/check_view" exports...
@use "../blocks/linkcard_view" BROWSER
@use "../blocks/canvas_view" exports...
@use "./page_extras" exports...
@use "../agent/pane" exports...
@use "../folders/folder_kinds" exports...
@use "../files/remote_page" exports...
@use "./page_mouse" exports...
@use "./peek_cards" exports...
@use "./block_band" exports...
@use "../files/bytes_view" byte_hover!

export COPIED_BLOCK, COPIED_ROWS, copied_rows!, follow_folder!, ispackage, paste_copy!, paste_part!, paste_rows!, pasted_part, pasted_rows

# --- a block that's copied pastes as a part of its page --------------------------------------
#
# Copy a whole block of a page and paste it into another page, and the other
# page gets a line like ![[costs#^prices]]: a part of the first page, which
# you type in, and not a copy of its lines. The block gets a name if it has
# none. A block is copied whole while the caret is on it as a whole, after a
# click with ⌘ and ⌥ down chose it, or when the selection runs from its start
# to its end. A heading with the lines under it is one block, and so is an
# item of a list with the lines indented under it. ⌘⇧V pastes the lines
# instead. A paste in the page that the block came from pastes its lines too,
# and so does a block that's cut, since a cut block leaves its page.

"The block that Ladder last copied whole: the text that it put on the clipboard, the lines of the page that the block is in, the block's lines and its first and last line"
const COPIED_BLOCK = Ref{Any}(nothing)

"Put `text` on the clipboard. A window that isn't on the screen keeps it to itself, so a test leaves the Mac's clipboard alone."
copy_text!(e, text) = (w = window_of(e); w === nothing ? Pasteboard.set_text!(text) : clipboard!(w, text); text)

"Note what was just copied: `text`, from the selection `span` of the page of `e`. A whole block is kept, for a paste in another page."
copied!(e, span, text) = begin
  COPIED_BLOCK[] = nothing
  b = e.buf
  (span === nothing || b.view != :markdown || !isfile(b.path) || Eml.isemail(b.path)) && return nothing
  lo, hi = span
  s, t = lo[1], hi[1]
  hi[2] == 0 && t > s && (t -= 1)   # a selection that ends at the start of the next line
  # It starts no later than the first line's words start, and goes to the end of its last line
  (lo[2] <= kinds(b)[s].prefix && (hi[1] > t || hi[2] >= length(b.lines[t]))) || return nothing
  whole_node(b, s, t) === nothing && return nothing
  COPIED_BLOCK[] = (text=String(text), buf=WeakRef(b), lines=b.lines[s:t], first=s, last=t)
end

"""
The line that shows the block that Ladder last copied whole, when `text` is
what it copied and the page of `e` is another page, or nothing. The block
gets a name in its own page if it has none. Its page is saved then if it had
no other changes, so that a window that reads the page from its file finds the name.
"""
pasted_part(e, text) = begin
  c = COPIED_BLOCK[]
  (c !== nothing && c.text == text) || return nothing
  src = c.buf.value
  src isa Buffer || return nothing
  b = e.buf
  (b.view == :markdown && !readonly(b) && !b.fixed && b.path != src.path && isfile(src.path)) || return nothing
  # The block is on the lines that it was copied from, or it's found again in its page
  s, t = c.first, c.last
  n = t - s
  if !(t <= length(src.lines) && src.lines[s:t] == c.lines)
    k = findfirst(i -> i + n <= length(src.lines) && src.lines[i:i+n] == c.lines, eachindex(src.lines))
    k === nothing && return nothing
    s, t = k, k + n
  end
  whole_node(src, s, t) === nothing && return nothing
  clean = !dirty(src)
  name = node_name!(src, s, t)
  clean && dirty(src) && save!(src)
  "![[$(page_name_for(e, src.path))#^$name]]"
end

"Put `link`, a line that shows a part of another page, on a line of its own: on the empty line that the caret is on, or under the block that it's in. The caret goes onto the part as a whole."
paste_part!(e, link) = begin
  b = e.buf
  selecting(b) && type!(e, "")
  i = b.caret[1]
  if isempty(strip(b.lines[i]))
    edit!(b, (i, 0), line_end(b, i), link)
  else
    under = block_end(b, i)
    after = under < length(b.lines) && !isempty(strip(b.lines[under+1])) ? "\n" : ""
    edit!(b, line_end(b, under), line_end(b, under), "\n\n" * link * after)
    i = under + 2
  end
  b.caret = b.anchor = (i, 0)
  focus(e)
  touch!(e)
end

"Paste what the clipboard holds as text: a block that was copied whole from another page goes in as a copy of its lines, not as a part of that page"
paste_copy!(e) = begin
  copied = COPIED_BLOCK[]
  COPIED_BLOCK[] = nothing
  try paste!(e) finally COPIED_BLOCK[] = copied end
end

# --- rows that are copied from a sheet paste as a sheet --------------------------------------
#
# The rows of a sheet are on the clipboard as their text, like `Width = 3m`,
# which is what another app gets. Ladder remembers that the text is rows, so
# a paste in a page makes a sheet of them, as wide as the one that they came
# from: see `widened`. In a sheet, the rows join it, and in code they're
# pasted as their text.

"The rows that Ladder last copied from a sheet, whether the sheet is wide, and the text that it put on the clipboard for them"
const COPIED_ROWS = Ref{Any}(nothing)

"""
The rows of a sheet that the selection from `lo` to `hi` of `b` holds, as
`(; rows, wide)`, or nothing. `wide` is true when the sheet is a wide one. The selection can go on to the empty lines round the sheet, as it
does when a drag goes past the last row. Text in one row is only a row when
the row's name and its expression are both selected.
"""
rows_selected(b::Buffer, (lo, hi)) = begin
  span = lo[1]:hi[1]
  k = findfirst(i -> insheet(b, i), span)
  k === nothing && return nothing
  s, t = sheet(b, span[k])
  all(i -> s <= i <= t || isempty(strip(b.lines[i])), span) || return nothing
  if length(span) == 1
    cs = sheetcells(b.lines[lo[1]])
    (length(cs) == 2 && lo[2] <= cs[1].lo && cs[2].hi <= hi[2]) || return nothing
  end
  (rows=b.lines[max(s + 1, lo[1]):min(t - 1, hi[1])], wide=widened(b, s))
end

"Note what was just copied: `text`, from the selection `span` of the page of `e`. Rows of a sheet are kept, for a paste."
copied_rows!(e, span, text) = begin
  b = e.buf
  found = span === nothing || b.view != :markdown ? nothing : rows_selected(b, span)
  COPIED_ROWS[] = found === nothing ? nothing : (; text=String(text), found...)
  nothing
end

"The rows of a sheet to paste at the caret of `e`, as `COPIED_ROWS` keeps them, when `text` is what Ladder copied from a sheet, or nothing. In code, the rows are pasted as text."
pasted_rows(e, text) = begin
  c = COPIED_ROWS[]
  (c !== nothing && c.text == text) || return nothing
  b = e.buf
  (b.view == :markdown && !readonly(b) && !b.fixed) || return nothing
  i = b.caret[1]
  incode = kinds(b)[i].kind in (Kind.fence, Kind.code) && !insheet(b, i) && picked(b) === nothing
  incode ? nothing : c
end

"""
Put `rows`, which were copied from a sheet, in the page of `e`, and the caret
at the end of the last one. In a sheet, they take the place of the rows that
are selected, or of the caret's row when it's empty. Otherwise they go under
the caret's row, or over it when the caret is at its very start. Anywhere
else in the page, they're a new sheet, where the Insert menu would put one. The
new sheet is wide when `wide`.
"""
paste_rows!(e, rows; wide=false) = begin
  b = e.buf
  lo, hi = selection(b)
  text = join(rows, "\n")
  if lo[1] < hi[1] && insheet(b, lo[1]) && insheet(b, hi[1]) && sheet(b, lo[1]) == sheet(b, hi[1])
    at = lo[1]
    edit!(b, (at, 0), line_end(b, hi[1]), text)
  else
    selecting(b) && type!(e, "")
    at = b.caret[1]
    if !insheet(b, at)
      return add_block!(e, [wide ? "```$SHEET $WIDE_SETTING" : "```$SHEET"; rows; "```"], (length(rows) + 1, sheetcells(rows[end])[end].hi))
    end
    if all(isempty, parts(b.lines[at]))
      edit!(b, (at, 0), line_end(b, at), text)
    elseif b.caret[2] <= sheetcells(b.lines[at])[1].lo
      edit!(b, (at, 0), (at, 0), text * "\n")
    else
      edit!(b, line_end(b, at), line_end(b, at), "\n" * text)
      at += 1
    end
  end
  b.caret = b.anchor = (at + length(rows) - 1, sheetcells(rows[end])[end].hi)
  focus(e)
  touch!(e)
end

"True when the Finder shows the folder at `path` as one file, as it shows an app"
ispackage(path) = Sys.isapple() && with_pool() do
  ccall((:objc_msgSend, libobjc), Bool, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
        msg(cls("NSWorkspace"), "sharedWorkspace"), sel("isFilePackageAtPath:"), nsstring(path))
end

"""
Open a link. A file on the Mac shows in this editor, like a page, or a file
that came with an email. A folder on the Mac shows in the page, and the
sidebar lists it. Anything else opens in the app that the Mac uses for it. A path can start at the home folder, like `~/Mail`.
"""
follow!(e, url) = begin
  startswith(url, '^') && return follow_note!(e, url[2:end])
  in_browser(e.buf.path) && return follow_remote!(e, url)   # a link of a page from a web server is from the page's address
  target = wikitarget(url)
  target === nothing || return follow_wiki!(e, target)   # a wiki link, like [[Ideas]]
  go_lines!(e, url) && return e   # lines of a file, like main.jl#L12-L20
  occursin('#', url) && follow_heading!(e, url) && return e   # a heading of a page, like welcome.md#tables
  to = linked_file(e, url)
  to !== nothing && (ispath(stat_of(to[1])) || web_link(to[1]) !== nothing) && return show_path!(e, to[1])
  # The address of a page of Markdown on a web server shows in the window: see "a page from a web server"
  reads_here(e, url) && return get_page!(e, url, else_browser=true)
  # An email's link opens an address. It starts no program, and opens no file of another computer.
  foreign(e.buf.path) && (!has_scheme(url) || startswith(url, r"\s*file:"i)) && return e
  # A site with a viewer of its own shows in the window too, unless the viewer leaves links to your browser: see "a site with a viewer of its own"
  link_shows!(e, url) ? e : BROWSER[](url)
end

"""
Show the file or the folder at `path` in the window, as a link to it does.
The sidebar lists the folder, and it stays as it was: open or closed. Only
you open it. A folder that the Finder shows as one file, like an app, opens as
that file does. A link to a web page shows the page, as a favourite site does:
see `web_link`. A toast says when there's nothing at `path`.
"""
show_path!(e, path) = begin
  hosted(e) === nothing || return show_path!(top_editor(e), path)   # a link in a part of another page shows in the window
  address = web_link(path)
  address === nothing || return get_page!(e, address, else_browser=true)
  found = stat_of(path)
  isfile(found) && return open!(e, path)
  # A file that's gone, or whose computer the network has lost, is no file for another app either
  if isabspath(path) && !ispath(found)
    toast!(:show_path, "Couldn't open $(basename(path))", "There's no file or folder at $(tilde(path)) that Ladder can reach.", in_window=e)
    return e
  end
  (isdir(found) && !ispackage(path)) || return open_url(path)
  path = unended(path)
  # The folder's own page says its kind, and loads the code of the kind. It runs now if it hasn't, and
  # the rest goes on with that code.
  folder_pages!(path)
  Base.invokelatest(follow_folder!, e, path)
  e
end

"""
Do what a click on the folder at `path` does in the sidebar. A kind of folder
can show a page of its own, like a blog's Readme. When the click only lists the
folder in the sidebar, the page shows the folder too, so you see it with the
sidebar closed.
"""
follow_folder!(e, path) = begin
  folder_pages_tick!(e)   # the sidebar can have listed the folder before its page ran
  was = e.buf.path
  o = try object(e, path) catch; nothing end
  o isa AbstractDirectory ? open!(e, o) : go_folder!(e, path)
  # A blog's Readme that already showed is the folder's own page, so it stays
  e.buf.path == was && !on_own_page(e, o) && show_beside!(e, path)
  e
end

"True when the page shows the folder `o`'s own page, when that's a file in it, like a blog's Readme"
on_own_page(e, o) = false

drag!(e, pos) = begin
  scrubbing(e) && held(e, Keys.mouse_left) && return scrub_to!(e, pos)
  held(e, Keys.mouse_left) && e.clicked[3] == 1 || return
  b = e.buf
  at = settle(b, locate(e, pos))
  at == b.caret && return
  # A drag with ⌥ held selects text at the caret that the press added, and the other carets stay
  many = only_held(e, Keys.opt) && !isempty(others(b))
  b.caret = at
  many && keep_apart!(b)
  touch!(e)
end

onkey(d::Document, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(d)
  done = press!(e, ev.window.mouse)
  # Beside the text, where the page's box takes in a part that's wider than the text, a drag selects blocks as it does
  # in the rest of the margin: see `spill`. On the text, this only ends a drag that went before.
  start_band!(e, ev.window.mouse)
  # In what an agent said, once it's all said, the click puts the caret there, and so does a click in words that wait for the
  # agent. The pane under it would give the keyboard to the words that you type. In words that you gave the agent, which
  # never change, the click keeps the keyboard there, so ⌘C copies what a drag selects in them.
  owner_of(e) isa PaneSaid || owner_of(e) isa Union{PaneReply,PaneWaiting} && !e.buf.fixed ? handled : done
end
"""
The table of the folder whose page shows, when the page shows one, or nothing.
A click or a drag beside the table or under it is the table's: a click there
chooses no rows, and a drag draws a box that chooses the rows that it touches.
"""
side_table(e) = begin
  v = get(e.nodes, (:folder_page, e.buf.path), nothing)
  (v isa FolderPage && rect(v) !== nothing) || return nothing
  get(e.nodes, (:folder_table, e.buf.path), nothing)
end

# Rows that are dragged go into the folder whose page shows, when they're dropped beside its table: see "moving rows"
drop_folder(p::Page) = (e = editor(p); side_table(e) === nothing ? nothing : e.buf.path)

# A press beside the page's text puts the caret at the nearest place in the text. A drag from there draws a box that
# selects the blocks that it touches: see "blocks that a drag in the margin selects".
onkey(p::Page, ev::KeyPress{Keys.mouse_left}) = begin
  e = editor(p)
  t = side_table(e)
  t === nothing || return onkey(t, ev)
  done = press!(e, ev.window.mouse)
  start_band!(e, ev.window.mouse)
  done
end
onkey(p::Page, ev::KeyRelease{Keys.mouse_left}) = (t = side_table(editor(p)); t === nothing ? (end_band!(editor(p)) ? handled : nothing) : onkey(t, ev))
# A right-click beside a folder's table, on the folder's name or under the rows shows the menu of the folder. On any other page it's the page's menu.
onkey(p::Page, ev::KeyPress{Keys.mouse_right}) = (t = side_table(editor(p)); t === nothing ? nothing : onkey(t, ev))
onmouse(d::Document, ev::MouseMove) = begin
  e = editor(d)
  e.buf.view == :code && Base.invokelatest(hover_check!, e, ev.position)
  byte_hover!(e, ev.position)   # a page of bytes marks the byte under the mouse
  # The window draws again as the mouse goes on to a footnote's number or off it, for its card: see `note_peek!`
  (note_peeked(e) || note_at(e, ev.position) !== nothing) && redraw_in!(e, 0)
  band_move!(e, ev.position) && return handled
  drag!(e, ev.position)
end
onmouse(p::Page, ev::MouseMove) = begin
  e = editor(p)
  t = side_table(e)
  t === nothing || t.press === nothing || return onmouse(t, ev)
  byte_hover!(e, ev.position)
  band_move!(e, ev.position) ? handled : drag!(e, ev.position)
end
# Keep tracking an active number scrub even if the cursor drifts outside the page text (e.g. over the outline or sidebar)
onmouse(e::Editor, ev::MouseMove) = scrubbing(e) && held(e, Keys.mouse_left) ? (scrub_to!(e, ev.position); handled) : nothing
