# The menu of each thing on a page: what a right-click on it offers
#
# The menu starts with what's under the mouse and ends with the page. Each of
# these is a group of items, with a line between two groups:
#
#   - the words that a word spelt wrong may have been meant to be
#   - the run of text: a link, a footnote's number, what a sum came to
#   - the items that `menu_items` gives for each node under the mouse, and for
#     the value of the page's code that the node shows, the nearest first
#   - the block: what its buttons do, Run for code, the rows of a table, the
#     file that it shows, Done for a to-do item
#   - Cut, Copy, Paste and Select All
#   - Ask, Add Comment, the look of the words that are selected, and Turn Into
#   - moving and copying the block, and Insert
#   - Find, Export as HTML and Show as Slides
#   - deleting the block
#
# page_menu.jl puts the caret where the click was before it asks for these.

@use "github.com/jkroso/UI.jl" SemanticUI hittest focus redraw_in! VideoPlayer AudioPlayer STLViewer WorldView play! has_life
@use "github.com/jkroso/UI.jl/Interface/media" playing
@use "github.com/jkroso/UI.jl/Interface/Semantic/Player" toggle!
@use "github.com/jkroso/UI.jl/Interface/Semantic/STLViewer" reset!
@use "github.com/jkroso/UI.jl/Interface/Semantic/WorldView" => Worlds
@use "../markdown" Kind Line WIDE_MARK wide_above only_id isdone opens_callout wikitarget front_matter fence_lang MATH indented_code
@use "../base" exports...
@use "../additions" exports...
@use "../blocks/result_block" exports...
@use "../blocks/linkcard_view" exports...
@use "../blocks/linkcard" => Cards
@use "../files/remote_page" link_stays
@use "../files/media_view" exports...
@use "./page_extras" exports...
@use "../code/run_code" exports...
@use "../code/code_nav" exports...
@use "../code/code_thing" exports...
@use "../code/givers" exports...
@use "../code/levels_view" exports...
@use "../code/block_ladder" exports...
@use "../agent/ask" exports...
@use "../window/fill_view" exports...
@use "../window/commands" exports...
@use "../window/file_menu" exports... with_undo
@use "../window/markdown_app" exports...
@use "./wide_table" exports... wide_page widens
@use "./table_bar" exports...
@use "./corner_buttons" exports...
@use "./copied_blocks" exports...
@use "./editing" exports...
@use "./page_mouse" exports...
@use "./page_menu" exports...
@use "./transclusion" exports...
@use "./kpi_bar" kpi_items kpi_sum_items

export PageThing, thing_at, thing_lines, move_thing!, duplicate_thing!, delete_thing!, turn_into!, given_value, TURNS, file_items

# --- the block that a line is in ----------------------------------------------------------

"A block of a page, or an item of a list: its kind, like \"table\", the language of a block of code, and its first and last line"
struct PageThing
  kind::String   # "heading", "paragraph", "item", "quote", "table", "code", "block", "picture" or "rule"
  lang::String
  first::Int
  last::Int
end

const LISTED = (Kind.bullet, Kind.ordered, Kind.todo)

"""
The block of the page that line `i` is in, or the item of a list with the
lines that are indented under it. Nothing for an empty line, for the front
matter, and in a file that's no page.
"""
thing_at(b::Buffer, i::Int) = begin
  (b.view == :markdown && 1 <= i <= length(b.lines)) || return nothing
  found = transclusion_blocks(b)
  at = findfirst(x -> x[3] <= i <= x[4], found)
  at === nothing && return nothing
  kind, lang, s, t = found[at]
  kind == "list" || return PageThing(kind, lang, s, t)
  ks = kinds(b)
  # A line under an item that isn't an item itself goes on in that item
  while i > s && !(ks[i].kind in LISTED); i -= 1 end
  last = i
  while last < t && ks[last+1].level > ks[i].level; last += 1 end
  PageThing("item", "", i, last)
end

"The first and last line of `x` with the lines that belong to it: the line `%%wide%%` above it, and the line under it that only names it"
thing_lines(b::Buffer, x::PageThing) =
  (x.first - (x.kind != "item" && wide_above(b.lines, x.first)), x.last + (x.kind != "item" && x.last < length(b.lines) && only_id(b.lines[x.last+1])))

"The block before `x`, or with `by` of 1 the one after it, or nothing. For an item of a list, it's the next item at its own level of the same list."
thing_beside(b::Buffer, x::PageThing, by::Int) = begin
  ks = kinds(b)
  if x.kind == "item"
    j = by < 0 ? x.first - 1 : x.last + 1
    while 1 <= j <= length(b.lines) && ks[j].kind != Kind.blank && ks[j].level > ks[x.first].level; j += by end
    (1 <= j <= length(b.lines) && ks[j].kind in LISTED && ks[j].level == ks[x.first].level) || return nothing
    return thing_at(b, j)
  end
  found = filter(y -> !(y[3] == y[4] && strip(b.lines[y[3]]) == WIDE_MARK), transclusion_blocks(b))
  k = findfirst(y -> y[3] == x.first, found)
  (k === nothing || !(1 <= k + by <= length(found))) && return nothing
  PageThing(found[k+by]...)
end

"The line `to` with the number that the line `from` of a list starts with, when both have one"
with_number(to::AbstractString, from::AbstractString) = begin
  a, z = match(r"^(\s*)(\d+)(.*)$", to), match(r"^\s*(\d+)", from)
  a === nothing || z === nothing ? String(to) : string(a[1], z[1], a[3])
end

"""
Move the block that line `i` is in above the block before it, or with `by` of
1 below the one after it. The lines between the two stay where they are. Two
items of a numbered list keep their places' numbers. It's one change, and the
caret goes with the block.
"""
move_thing!(e, i::Int, by::Int) = begin
  b = e.buf
  x = thing_at(b, i)
  y = x === nothing ? nothing : thing_beside(b, x, by)
  y === nothing && return nothing
  mine, other = thing_lines(b, x), thing_lines(b, y)
  up, low = by < 0 ? (other, mine) : (mine, other)
  above, below = b.lines[up[1]:up[2]], b.lines[low[1]:low[2]]
  if x.kind == "item" && kinds(b)[up[1]].kind == kinds(b)[low[1]].kind == Kind.ordered
    above[1], below[1] = with_number(above[1], below[1]), with_number(below[1], above[1])
  end
  caret, anchor = b.caret, b.anchor
  far = by < 0 ? up[1] - low[1] : low[2] - up[2]
  edit!(b, (up[1], 0), line_end(b, low[2]), join([below; b.lines[up[2]+1:low[1]-1]; above], "\n"))
  place((l, col)) = (l = clamp(l + far, 1, length(b.lines)); (l, min(col, length(b.lines[l]))))
  b.caret, b.anchor = place(caret), place(anchor)
  touch!(e)
  nothing
end

"Put a copy of the block that line `i` is in under it. The caret goes to the copy."
duplicate_thing!(e, i::Int) = begin
  b = e.buf
  x = thing_at(b, i)
  x === nothing && return nothing
  s, t = thing_lines(b, x)
  # The line that names a block isn't copied, as a name is for one block
  lines = b.lines[s:x.last]
  item = x.kind == "item"
  k = kinds(b)[x.first]
  k.kind == Kind.ordered && (lines[1] = carry(head(lines[1], k.prefix), k.kind) * rest(lines[1], k.prefix))
  caret = b.caret
  edit!(b, line_end(b, t), line_end(b, t), (item ? "\n" : "\n\n") * join(lines, "\n"))
  l = clamp(caret[1] + t - s + 1 + !item, 1, length(b.lines))
  b.caret = b.anchor = (l, min(caret[2], length(b.lines[l])))
  touch!(e)
  nothing
end

"Take away the block that line `i` is in, with the line that names it"
delete_thing!(e, i::Int) = begin
  x = thing_at(e.buf, i)
  x === nothing && return nothing
  empty!(e.buf.others)
  select_blocks!(e.buf, x.kind == "item" ? x.first : x.first, thing_lines(e.buf, x)[2])
  delete_blocks!(e)
  nothing
end

# --- Turn Into ------------------------------------------------------------------------------

"What Turn Into makes of lines of text: the name of each, with the kind of its lines and the level of a heading"
const TURNS = ("Paragraph" => (Kind.paragraph, 0), "Heading 1" => (Kind.heading, 1), "Heading 2" => (Kind.heading, 2), "Heading 3" => (Kind.heading, 3),
               "Bulleted List" => (Kind.bullet, 0), "Numbered List" => (Kind.ordered, 0), "To-do" => (Kind.todo, 0),
               "Quote" => (Kind.blockquote, 0), "Callout" => (Kind.blockquote, 1), "Code" => (Kind.code, 0))

"The name in `TURNS` of what the line of kind `k` is now, or \"\""
turned(k::Line) = begin
  k.kind == Kind.heading && return k.level <= 3 ? "Heading $(k.level)" : ""
  i = findfirst(((_, (kind, level)),) -> kind == k.kind && (kind != Kind.blockquote || level == k.level), TURNS)
  i === nothing ? "" : first(TURNS[i])
end

"The text of a line of kind `k` with nothing that says what kind it is, and how far in it starts when it's an item of a list"
bare_text(text::AbstractString, k::Line) = begin
  if k.kind == Kind.blockquote
    return (replace(replace(text, r"^\s*>\s?" => ""), r"^\[!\w+\][+-]?\s*" => ""), "")
  end
  inset = k.kind in LISTED ? match(r"^\s*", text).match : ""
  (k.kind in (Kind.heading, LISTED...) || indented_code(k) ? rest(text, k.prefix) : String(text), String(inset))
end

"""
Write lines `s` to `t`, which are text, as what `TURNS` calls `name`. A list, a quote
and a block of code have a line for each. A heading is all of them on one line.
"""
turn_into!(e, s::Int, t::Int, name::AbstractString) = begin
  b = e.buf
  i = findfirst(x -> first(x) == name, TURNS)
  i === nothing && return nothing
  kind, level = last(TURNS[i])
  ks = kinds(b)
  was = [bare_text(b.lines[j], ks[j]) for j in s:t]
  # The line that only opens a callout has no text
  length(was) > 1 && opens_callout(ks[s]) && isempty(strip(was[1][1])) && popfirst!(was)
  texts = first.(was)
  count = Dict{String,Int}()   # how many items each inset of a numbered list has so far
  number(inset) = (filter!(((k, _),) -> length(k) <= length(inset), count); count[inset] = get(count, inset, 0) + 1)
  new = kind == Kind.paragraph ? texts :
        kind == Kind.heading ? ["#"^level * " " * join(filter(!isempty, strip.(texts)), " ")] :
        kind == Kind.bullet ? ["$(inset)- $text" for (text, inset) in was] :
        kind == Kind.ordered ? ["$(inset)$(number(inset)). $text" for (text, inset) in was] :
        kind == Kind.todo ? ["$(inset)- [ ] $text" for (text, inset) in was] :
        kind == Kind.blockquote ? [level == 1 ? ["> [!NOTE]"] : String[]; ["> $text" for text in texts]] :
        ["```"; texts; "```"]
  edit!(b, (s, 0), line_end(b, t), join(new, "\n"))
  b.caret = b.anchor = line_end(b, s + (length(new) > length(texts)))
  touch!(e)
  nothing
end

# --- what's under the mouse ---------------------------------------------------------------

"""
The value of the page's code that the node `x` shows, as `Some(value)`, or
nothing for a node that shows no such value. Its type can have `menu_items`.
"""
given_value(x) = nothing
given_value(s::Shown) = s.of === nothing ? nothing : Some(s.of)
given_value(v::ResultBlock) = v.value === nothing ? nothing : Some(v.value)
given_value(o::Outcome) = o.given === nothing ? nothing : Some(o.given)

"""
The groups of items of the nodes at the mouse, and of the values that they
show: the deepest node first. The page itself isn't one of them.
"""
node_groups(e, w) = begin
  out, seen = Vector{MenuItem}[], Any[]
  m = made_workspace(e)
  ask(x) = begin
    any(y -> y === x, seen) && return
    push!(seen, x)
    items = thing_items(x, m)
    isempty(items) || push!(out, items)
  end
  climb(p) = while p !== nothing && p !== e
    ask(p)
    v = in_latest(given_value, p)
    v === nothing || ask(something(v))
    p = hasproperty(p, :parent) ? p.parent : nothing
  end
  climb(hittest(w))
  # What code in a line of text made is drawn with the line, so the mouse can be over it and not find it
  made = inline_at(e, w.mouse)
  made === nothing || climb(made)
  out
end

"The value of the sum in a line of text that's drawn at the mouse, as `Some(value)`, or nothing. A sum that gives no name keeps only an amount."
sum_value(e, r::TextRun) = begin
  b = e.buf
  for m in eachmatch(r"!`([^`]+)`", b.lines[r.line])
    from = length(b.lines[r.line], 1, m.offset) + 1
    from <= r.from <= from + length(m[1]) || continue
    key = (String(m[1]), ordinal(e, r.line, from, m[1]))
    values = get(e.nodes, (:sum_values, b.path), nothing)
    values !== nothing && haskey(values, key) && return Some(values[key])
    v = get(e.nodes, (:amount, b.path, key...), nothing)
    return v === nothing ? nothing : Some(v)
  end
  nothing
end

"The items of the run of text at the mouse: a link, a footnote's number, or what a sum came to"
run_groups(e, w) = begin
  link = link_on(e, w.mouse)
  link === nothing || return [link_items(e, link)]
  r = run_on(e, w.mouse)
  (r === nothing || r.kind != "Value") && return []
  words = run_words(e, r)
  from = giver_at(e, w.mouse)
  own = Any[MenuItem("Copy Value", () -> copy_text!(e, words))]
  from === nothing || push!(own, MenuItem("Go to Where It's Set", () -> go_to_giver!(e, from); icon="open"))
  append!(own, kpi_sum_items(e, r.line, r.from))
  v = sum_value(e, r)
  v === nothing ? [own] : [thing_items(something(v), made_workspace(e)), own]
end

"The words that the run `r` of a line shows"
run_words(e, r::TextRun) = begin
  f = item(e, r.line).content
  f isa Flow ? join(seg.text for vl in f.lines for seg in vl.segs if r.from <= seg.col < r.to || seg.col == r.from) : ""
end

"The items of the link `url` of the page of `e`"
link_items(e, url::AbstractString) = begin
  startswith(url, '^') && return Any[MenuItem("Go to Footnote", () -> follow!(e, url); icon="open")]
  wikitarget(url) === nothing || return Any[MenuItem("Open Page", () -> follow!(e, url); icon="page")]
  to = in_browser(e.buf.path) ? nothing : try linked_file(e, url) catch; nothing end
  path = to === nothing ? "" : to[1]
  mail = startswith(url, "mailto:")
  out = Any[MenuItem(mail ? "Write an Email" : "Open Link", () -> follow!(e, url); icon=mail ? "envelope" : "open"),
            MenuItem(mail ? "Copy Address" : "Copy Link", () -> copy_text!(e, mail ? chopprefix(url, "mailto:") : url); icon="link")]
  # A link that shows in the window can open in your browser too
  Cards.isaddress(url) && (in_browser(e.buf.path) || link_stays(e, url)) && insert!(out, 2, browser_item(url))
  !isempty(path) && ispath(path) && append!(out, (MenuItem("Copy Path", () -> copy_text!(e, path)), MenuItem("Show in Finder", () -> show_in_finder(path))))
  out
end

"The item that opens the web address `url` in your browser"
browser_item(url) = MenuItem("Open Link in Browser", () -> BROWSER[](url); icon="globe")

# A link card has the items of a link
menu_items(c::LinkCard) = begin
  e, url = editor(c), c.card.url
  Any[MenuItem("Open Link", () -> open_card!(c); icon="open"),
      (link_stays(e, url) ? (browser_item(url),) : ())...,
      MenuItem("Copy Link", () -> copy_text!(e, url); icon="link")]
end

# --- the items of the players and the models -------------------------------------------------

play_item(on, act) = MenuItem(on ? "Pause" : "Play", act; icon=on ? "pause" : "run")
menu_items(p::Union{VideoPlayer,AudioPlayer}) = [play_item(playing(p), () -> toggle!(p))]
menu_items(v::STLViewer) = [MenuItem("Reset the View", () -> (reset!(v); redraw_in!(v, 0)); icon="cube")]
menu_items(v::WorldView) = Any[(has_life(v) ? (play_item(v.playing, () -> play!(v, !v.playing)),) : ())...,
                               MenuItem("Reset the View", () -> (Worlds.reset!(v); redraw_in!(v, 0)); icon="cube")]

# What a piece of code came to: its text
menu_items(o::Outcome) = isempty(o.full) ? () : [MenuItem("Copy Result", () -> copy_text!(editor(o), o.full); off=o.since > 0)]

# --- the items of the block ---------------------------------------------------------------

"The items of the file at `path`, which a part of the page shows"
shown_file_items(e, path) = begin
  (isempty(path) || !ispath(path)) && return Any[]
  open = "Open $(basename(path))"
  outside = Any[MenuItem(x, () -> open_outside(path); icon="open") for x in file_menu(path) if x isa AbstractString && startswith(x, "Open in ") && x != "Open in New Window"]
  Any[MenuItem(open, () -> show_path!(e, path); icon=isdir(path) ? "folder" : "open"), outside...,
      MenuItem("Copy Path", () -> copy_text!(e, path)), MenuItem("Show in Finder", () -> show_in_finder(path))]
end

"The items of the menu of the file at `path`, as a right-click on it in the sidebar lists them"
file_items(e, path; at=:title) = begin
  items = with_undo(e, path, file_menu(path))
  here = ispath(path)
  map(items) do x
    name = x isa Pair ? String(first(x)) : x
    name == "-" && return MenuItem("-")
    x isa Pair && return MenuItem(name; items=[MenuItem(y, () -> file_act!(e, path, x, j; at)) for (j, y) in enumerate(last(x))])
    MenuItem(name, () -> file_act!(e, path, name; at); off=!here && name in ("Open in New Window", "Duplicate", "Show in Finder", "Ignore"))
  end
end

"The path of the file that line `i` holds as a picture, a sound, a video or a table, or \"\" for one on the web"
line_file(e, i::Int) = begin
  m = match(PICTURE_LINE, e.buf.lines[i])
  m === nothing && return ""
  src = unescaped(String(m[2]))
  startswith(src, r"https?://") && return ""
  abspath(docdir(e), expanduser(src))
end

"Let the part that starts on line `i` be wider than the page's text, or as wide as the text again"
wide_item(e, i::Int) = MenuItem("Wider Than the Text", () -> toggle_wide!(e, i); icon="wide", ticked=widened(e.buf, i))

"""
The items of what a block makes, which the item `it` of the page's layout
shows: what the buttons beside its corner do, and its lines as text
"""
made_groups(e, w, it::Item) = begin
  node = it.content.node
  own = Any[]
  f = top_fill(e, it)
  if f !== nothing
    for b in fill_buttons(f)
      b isa FillButton || continue
      what = button_what(b)
      what[1] == :go && continue   # the items of the file have Open
      push!(own, MenuItem("Fill the Window", () -> fill_window!(e, what, f.parent)))
    end
    t = f.transcript
    t === nothing || push!(own, MenuItem("Show Transcript", () -> show_transcript!(t, w); icon="chat-left-text", ticked=t.open))
  end
  for b in in_latest(corner_buttons, node)
    push!(own, MenuItem(b.tip, () -> in_latest(act!, b.of, b.action, w); icon=b.icon, ticked=b.on))
  end
  wide_page(e) && (widened(e.buf, it.first) || widens(e, it)) && push!(own, wide_item(e, it.first))
  span = readonly(e.buf) || e.buf.fixed ? nothing : page_block(node)
  span === nothing || push!(own, MenuItem("Edit as Text", () -> block_level!(node, span, 1); icon="code"))
  path = in_latest(block_file, node)
  isempty(path) && pictured(e.buf, it.first) && (path = line_file(e, it.first))
  Any[own, shown_file_items(e, String(path))]
end

"The items of a block of code from line `x.first` to line `x.last`"
code_items(e, x::PageThing) = begin
  b = e.buf
  out = Any[]
  if indented_code(kinds(b)[x.first])
    # No line opens this block, so it has no language to run, and no place to say that it's wide
    code() = join((rest(b.lines[i], kinds(b)[i].prefix) for i in x.first:x.last), "\n")
    return push!(out, MenuItem("Copy Code", () -> copy_text!(e, code())))
  end
  if runs_here(e, x.first)
    push!(out, MenuItem("Run the Block", () -> (b.caret = b.anchor = (x.first, 0); run_here!(e)); icon="run_all", keys=keys_for(e, :run)))
  end
  push!(out, MenuItem("Fill the Window", () -> fill_lines!(e, (x.first, x.last))))
  push!(out, MenuItem("Copy Code", () -> copy_text!(e, join(b.lines[x.first+1:x.last-1], "\n")); off=x.last - x.first < 2))
  wide_page(e) && (widened(b, x.first) || widens_code(e, (x.first, x.last))) && push!(out, wide_item(e, x.first))
  out
end

"True when ⌘Return runs the code on line `i` of the page"
runs_here(e, i::Int) = !readonly(e.buf) && !e.buf.fixed && !foreign(e.buf.path) && julia_code(e.buf, i) !== nothing

"The items of the name of Julia code that the caret is in"
name_items(e) = begin
  b = e.buf
  (julia_code(b, b.caret[1]) !== nothing && name_at(b, b.caret) !== nothing) || return Any[]
  said(f) = () -> try f(e) catch err; say_result!(e, sprint(showerror, err)) end
  Any[MenuItem("Go to Definition", said(go_to_definition!); icon="open", keys=keys_for(e, :go_to_definition)),
      MenuItem("Find Uses", said(find_uses!); icon="find", keys=keys_for(e, :find_uses))]
end

"The items of a table, or of a spreadsheet, for the cell that the caret is in"
table_items(e) = begin
  b = e.buf
  op(a) = () -> (tableop!(e, a); focus(e))
  spread = inspread(b, b.caret[1])
  top = !spread && (t = table(b, b.caret[1]); t !== nothing && b.caret[1] <= t[1] + 1)
  out = Any[MenuItem("Row", items=[MenuItem("Row Above", op(:above); off=top), MenuItem("Row Below", op(:addrow)), "-", MenuItem("Delete Row", op(:delrow); off=top)], icon="row_below"),
            MenuItem("Column", items=[MenuItem("Column Left", op(:before)), MenuItem("Column Right", op(:addcol)), "-", MenuItem("Delete Column", op(:delcol))], icon="col_right")]
  spread || push!(out, MenuItem("Align Column", items=[MenuItem("Align Left", op(:left)), MenuItem("Align Centre", op(:center)), MenuItem("Align Right", op(:right))], icon="center"))
  out
end

"The items of the row of a sheet that the caret is in"
sheet_items(e) = Any[
  MenuItem("Duplicate Row", () -> duplicate_lines!(e); icon="duplicate", keys=keys_for(e, :duplicate_line)),
  MenuItem("Move Row Up", () -> move_lines!(e, -1); icon="up", off=!insheet(e.buf, e.buf.caret[1] - 1), keys=keys_for(e, :line_up)),
  MenuItem("Move Row Down", () -> move_lines!(e, 1); icon="down", off=!insheet(e.buf, e.buf.caret[1] + 1), keys=keys_for(e, :line_down)),
  MenuItem("Delete Row", () -> delete_lines!(e); keys=keys_for(e, :delete_line)),
  kpi_items(e)...]

"The shortcut of the command `name` as a menu shows it, like ⌘C, or \"\""
keys_for(e, name::Symbol) = haskey(keys_now(e).of, name) ? String(strip(hint(e, name))) : ""

"What the menu calls the block `x` of the page `b`"
thing_name(b::Buffer, x::PageThing) =
  x.kind == "item" ? (kinds(b)[x.first].kind == Kind.todo ? "To-do" : "Item") :
  x.kind == "rule" ? "Divider" :
  x.kind == "quote" ? (opens_callout(kinds(b)[x.first]) ? "Callout" : "Quote") :
  x.kind == "code" ? "Code" :
  x.kind == "picture" ? (transcludes(b, x.first) ? "Part" : "Picture") :
  x.kind == "block" ? block_called(b, x) :
  uppercasefirst(x.kind)

"""
The name of the block `x` of the page `b`, as the Insert menu has it, like
Chart. A block that the Insert menu has no item for has the name that the
sidebar gives it, like D2 Diagram, in the case of a menu's words.
"""
block_called(b::Buffer, x::PageThing) = begin
  lang = x.lang
  for y in INSERTS
    y isa Tuple && !isempty(y[2]) && fence_lang(y[2][1]) == lang && return y[1]
  end
  lang == MATH && return "Formula"
  haskey(BLOCKS, lang) && return titlecase(in_latest(block_name, BLOCKS[lang]); strict=false)
  # A block that a file defines has the name of its language
  block_source(b, x.first) === nothing || return titlecase(replace(lang, '_' => ' '); strict=false)
  "Block"
end

# --- the whole menu -----------------------------------------------------------------------

"The place of the item `name` in `PAGE_MENU`"
page_place(name) = findfirst(x -> (x isa Pair ? first(x) : x) == name, PAGE_MENU)

"The icon of the item `name` of the Insert menu: its own, or the one that the outline has for its kind of block"
insert_icon(name, lines) = begin
  own = icon_named(name)
  isempty(own) || return own
  lang = isempty(lines) ? "" : fence_lang(lines[1])
  k = isempty(lang) ? nothing : get(BLOCKS, lang, nothing)
  k === nothing ? "insert" : in_latest(block_icon, k)
end

"The Insert menu: each kind of block that a page can hold"
insert_items(e) = begin
  i = page_place("Insert")
  used = front_matter(e.buf.lines) != 0
  Any[x isa Tuple ? MenuItem(x[1], () -> page_act!(e, i, j); icon=insert_icon(x[1], x[2]), off=used && x[1] == "Front Matter", danger=false) : x for (j, x) in enumerate(INSERTS)]
end

"""
The menu of what's at the mouse on the page of `e`, as a list of items.
`spell` are the items of a word that's spelt wrong. The caret is already where
the click was, unless the click was on the selection.
"""
object_menu(e, w, it, spell) = begin
  b = e.buf
  full = full_block(e)
  made = node_groups(e, w)
  if full !== nothing
    return menu_groups(made..., [MenuItem("Put Back in the Page", () -> full!(full, false); icon="fill")])
  end
  b.view == :file && return menu_groups(made..., isempty(b.path) || in_browser(b.path) ? [] : file_items(e, b.path))
  page = b.view == :markdown
  change = !readonly(b) && !b.fixed
  item(name, command=:none; kw...) = (at = page_place(name); MenuItem(name, () -> page_act!(e, at); keys=keys_for(e, command), kw...))
  live = it !== nothing && it.content isa Live
  i = live ? it.first : b.caret[1]
  x = thing_at(b, i)
  code = x !== nothing && x.kind == "code"
  many = selecting(b) && b.anchor[1] != b.caret[1]

  block = live ? made_groups(e, w, it) : Any[]
  if !live && change && !many
    if x !== nothing && (x.kind == "table" || inspread(b, i))
      push!(block, table_items(e))
      x.kind == "table" && wide_page(e) && it !== nothing && widens(e, it) && push!(last(block), wide_item(e, x.first))
    elseif insheet(b, i)
      push!(block, sheet_items(e))
    elseif x !== nothing && kinds(b)[x.first].kind == Kind.todo
      push!(block, [MenuItem("Done", () -> tick!(e, x.first); icon="todo", ticked=isdone(b.lines[x.first]))])
    end
  end
  julia = !live && julia_code(b, i) !== nothing
  julia && push!(block, name_items(e))
  code && !live && push!(block, code_items(e, x))
  !page && runs_here(e, i) && push!(block, [MenuItem("Run", () -> run_here!(e); keys=keys_for(e, :run)),
                                           (julia_file(b) ? (MenuItem("Run All", () -> run_all!(e)),) : ())...])

  some = selecting(b) || picked(b) !== nothing
  edits = [item("Cut", :cut; off=!some || !change), item("Copy", :copy; off=!some), item("Paste", :paste; off=!change), item("Select All", :select_all)]

  about = Any[MenuItem("Ask $(asks_whom(e))…", () -> page_act!(e, page_place("Ask Agent…")); icon="ask")]
  if page && change && !live && !code && !insheet(b, i) && !inspread(b, i)
    push!(about, MenuItem("Add Comment", () -> add_comment!(e); keys=keys_for(e, :add_comment)))
    if selecting(b) && !many
      mark(name, m, command=:none) = MenuItem(name, () -> surround!(e, m); keys=keys_for(e, command))
      push!(about, MenuItem("Style", icon="bold", items=[mark("Bold", "**", :bold), mark("Italic", "*", :italic), mark("Highlight", "=="),
                                                         MenuItem("Code", () -> surround!(e, "`"); icon="code"), MenuItem("Strikethrough", () -> surround!(e, "~~"); icon="type-strikethrough")]))
    end
    span = x === nothing || !(x.kind in ("heading", "paragraph", "item", "quote")) ? nothing : many ? touched(b) : x.kind == "item" ? (x.first, x.first) : (x.first, x.last)
    if span !== nothing && all(k -> k.kind in (Kind.heading, Kind.paragraph, Kind.blockquote, LISTED...), kinds(b)[span[1]:span[2]])
      now = turned(kinds(b)[span[1]])
      push!(about, MenuItem("Turn Into", items=[MenuItem(name, () -> turn_into!(e, span..., name); ticked=name == now) for (name, _) in TURNS]))
    end
  end

  place, gone = Any[], Any[]
  if page && change
    if many
      append!(place, (MenuItem("Duplicate", () -> duplicate_lines!(e); keys=keys_for(e, :duplicate_line)),))
      push!(gone, MenuItem("Delete", () -> block_selection(b) === nothing ? each_selection!(() -> type!(e, ""), e) : delete_blocks!(e)))
    elseif x !== nothing
      append!(place, (MenuItem("Move Up", () -> move_thing!(e, i, -1); off=thing_beside(b, x, -1) === nothing),
                      MenuItem("Move Down", () -> move_thing!(e, i, 1); off=thing_beside(b, x, 1) === nothing),
                      MenuItem("Duplicate", () -> duplicate_thing!(e, i))))
      isfile(b.path) && !transcludes(b, x.first) && push!(place, MenuItem("Copy Link to Block", () -> copy_link_to_block!(e); icon="link"))
      name = live && it.content.node isa LinkCard ? "Link Card" : thing_name(b, x)
      push!(gone, MenuItem("Delete $name", () -> delete_thing!(e, i); danger=true))
    end
    push!(place, MenuItem("Insert", items=insert_items(e)))
  end

  whole = Any[]
  if hosted(e) === nothing
    push!(whole, item("Find…", :find))
    page && !readonly(b) && append!(whole, (item("Export as HTML…", :export), item("Show as Slides")))
  end
  menu_groups(spell, run_groups(e, w)..., made..., block..., edits, about, place, whole, gone)
end
