# The menu of the page, which a right-click on the page opens

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of focus ishovered
@use "../spelling" guesses
@use "../markdown" Kind Line Cell tablecells front_matter
@use "../blocks/sheet" SHEET
@use "../blocks/spreadsheet" SPREADSHEET
@use "../base" exports...
@use "../blocks/sketch_view" exports...
@use "../blocks/math_view" exports...
@use "../blocks/takeoff_view" exports...
@use "../blocks/map_view" exports...
@use "../blocks/sheet_view" exports...
@use "../blocks/columns_view" exports...
@use "../blocks/board_view" exports...
@use "../blocks/calendar_view" exports...
@use "../blocks/gallery_view" exports...
@use "../blocks/check_view" exports...
@use "../blocks/canvas_view" exports...
@use "../blocks/find_view" exports...
@use "../blocks/contact_view" exports...
@use "../blocks/signature_view" exports...
@use "../blocks/result_block" exports...
@use "../blocks/shop_drawing" exports...
@use "../blocks/render_view" exports...
@use "./slides_view" exports...
@use "../files/email_view" exports...
@use "../files/media_view" exports...
@use "./page_extras" exports...
@use "../blocks/form_view" exports...
@use "../code/code_thing" exports...
@use "../agent/ask" exports...
@use "../blocks/day_view" exports...
@use "./copied_blocks" exports...
@use "./editing" exports...
@use "./select_more" select_more!

export INSERTS, PAGE_MENU, FIELD_MENU, add_front_matter!, context_menu!, cut!, page_act!, page_menu!, is_field_text, field_menu!, select_step!

# --- the menu of the page ------------------------------------------------------------------
#
# A right-click on the page opens a menu at the mouse. Its items are about what's
# there: see page/object_menu.jl. On a word that's spelt wrong, the menu starts
# with the words it may have been meant to be. Insert opens a menu of the kinds of block that a page can
# hold. A right-click on the selection keeps it. Anywhere else, it puts the
# caret there first.

"""
What the Insert menu adds. Each one has its name, the lines of the block, and
the line and the column of the block that the caret goes to. "-" is a line
between two groups.
"""
const INSERTS = [
  ("Paragraph",     [""],                           (1, 0)),
  ("Heading 1",     ["# "],                         (1, 2)),
  ("Heading 2",     ["## "],                        (1, 3)),
  ("Heading 3",     ["### "],                       (1, 4)),
  "-",
  ("Bulleted List", ["- "],                         (1, 2)),
  ("Numbered List", ["1. "],                        (1, 3)),
  ("To-do",         ["- [ ] "],                     (1, 6)),
  ("Quote",         ["> "],                         (1, 2)),
  ("Callout",       ["> [!NOTE]", "> "],            (2, 2)),
  "-",
  ("Table",         ["|  |  |  |", "|---|---|---|", "|  |  |  |", "|  |  |  |"], (1, 2)),
  block_insert(SHEET),
  block_insert(SPREADSHEET),
  ("Code",          ["```julia", "", "```"],        (2, 0)),
  block_insert(LIVE),
  block_insert(DIAGRAM),
  ("Formula",       ["\$\$", "", "\$\$"],           (2, 0)),
  # An agent writes a question and a set of changes, so the menu has neither
  (block_insert(lang) for lang in (TAKEOFF, SCHEDULE, CHART, BOARD, CALENDAR, DAY_BLOCK, COLUMN_BLOCK, FIND,
                                   CHECK, FILTER, SAVE, LOAD, QUERY, FORM, SKETCH, CANVAS, VIEW_BLOCK, SHOPDRAWING, RENDER, RESULT,
                                   SIGNATURE, CONTACT, GALLERY, MAP, TIMELOG))...,
  # A card is the address of a page, written as a picture's is. The caret goes after the https://.
  ("Link Card",     ["![](https://)"],              (1, 12)),
  # This one records from the microphone into a new file, and the line shows the recorder. The caret goes
  # to an empty line under it, so that you can type while it records.
  ("Recording",     ["![Recording]()", "", ""],     (3, 0)),
  "-",
  # The caret goes to an empty line under the divider
  ("Divider",       ["---", "", ""],                (3, 0)),
  "-",
  # This one goes at the top of the document, wherever the caret is
  ("Front Matter",  ["---", "title: ", "---"],      (2, 7)),
]

# The items of the menu that are about the whole page, or that put a block in it. `page_act!` does what each one says.
# Ask Agent… shows with the name of the agent that it asks, like "Ask Claude…".
const PAGE_MENU = ["Ask Agent…", "-", "Cut", "Copy", "Paste", "-", "Select All", "-", "Find…", "Export as HTML…", "-",
                   "Insert" => [x isa String ? x : x[1] for x in INSERTS], "-", "Show as Slides"]

cut!(e) = begin
  run = picked(e.buf)
  copied = copy_selection!(e)
  COPIED_BLOCK[] = nothing   # a block that's cut leaves its page, so it pastes as its lines
  copied === false && return false
  # Blocks that are selected as whole blocks go with an empty line beside them, as ⌫ takes them
  block_selection(e.buf) === nothing || return delete_blocks!(e)
  # The part that the caret was on as a whole goes, as ⌫ takes it
  run === nothing ? each_selection!(() -> type!(e, ""), e) : delete_lines!(e)
end
select_all!(e) = begin
  fb = full_block(e)
  fb isa CanvasView && return (select_all_canvas!(fb); nothing)
  fb isa SketchView && return (select_all_sketch!(fb); nothing)
  b = e.buf
  b.reading = false   # a selection shows the caret's end of it
  # In a part of another page, it's all of the part
  s, t = hosted(e) === nothing ? (1, length(b.lines)) : shown_span(e)
  b.anchor, b.caret = (s, 0), line_end(b, t)
  e
end

"""
What ⌘A does in the page of `e`: it selects a little more each time, out to
the whole page. See "a selection that grows" in select_more.jl. A small field,
like the words that you type to an agent, has all of its text selected at
once, and so has a drawing that fills the window.
"""
select_step!(e) = is_field_text(e) || full_block(e) isa Union{CanvasView,SketchView} ? select_all!(e) : (select_more!(e); e)

"The last line of the block that line `i` is in: the end of its table or of its code block, or the line itself"
block_end(b::Buffer, i::Int) = begin
  k = kinds(b)[i].kind
  k == Kind.table ? table(b, i)[2] : k in (Kind.fence, Kind.code) ? codeblock(b, i)[2] : i
end

"""
Add a block of `lines` to the document, and put the caret at `at`: a line and
a column of the block. On an empty line, the block takes that line's place.
From any other line, it goes after the block that the caret is in. An empty
line goes between the new block and the text on each side of it. A list item
that's added to a list of its own kind goes straight after the item before it.
"""
add_block!(e, lines::Vector{String}, at::Pos) = begin
  b = e.buf
  ks = kinds(b)
  i = b.caret[1]
  onblank = ks[i].kind == Kind.blank
  t = onblank ? i : block_end(b, i)
  before, after = (onblank ? i - 1 : t), t + 1   # the lines that the block will sit between
  blank(j) = !(1 <= j <= length(ks)) || ks[j].kind == Kind.blank
  kind = Line(lines[1]).kind
  item = kind in (Kind.bullet, Kind.ordered, Kind.todo)
  joins = item && !blank(before) && ks[before].kind == kind
  if joins
    # It's the next item of that list: the next number, and as far in as the item before
    lead = carry(head(b.lines[before], ks[before].prefix), kind)
    lines, at = [lead], (1, length(lead))
  end
  pre = !joins && !blank(before)
  post = !blank(after) && !(item && ks[after].kind == kind)
  new = join([pre ? [""] : String[]; lines; post ? [""] : String[]], "\n")
  onblank ? edit!(b, (i, 0), line_end(b, i), new) : edit!(b, line_end(b, t), line_end(b, t), "\n" * new)
  row = (onblank ? i : t + 1) + pre + at[1] - 1
  b.caret = b.anchor = (row, at[2])
  # In a new table, the first cell is selected, as Tab would leave it
  cells = kinds(b)[row].kind == Kind.table ? tablecells(b.lines[row]) : Cell[]
  isempty(cells) || (b.anchor = (row, cells[1].lo); b.caret = (row, cells[1].hi))
  focus(e)
  touch!(e)
end

"""
Add front matter to the top of the document, and put the caret after its first
key. A document has front matter only once, so if it's there already the caret
just goes to it.
"""
add_front_matter!(e) = begin
  b = e.buf
  if front_matter(b.lines) == 0
    _, lines, _ = last(INSERTS)
    # An empty line goes between the front matter and the text
    edit!(b, (1, 0), (1, 0), join(lines, "\n") * "\n" * (isempty(strip(b.lines[1])) ? "" : "\n"))
  end
  b.caret = b.anchor = line_end(b, 2)
  focus(e)
  touch!(e)
end

"Do what the item at `i` of the page's menu does. `j` is the item's place in the Insert menu, when it's one of those."
page_act!(e, i::Int, j::Int=0) = begin
  name = PAGE_MENU[i] isa Pair ? first(PAGE_MENU[i]) : PAGE_MENU[i]
  if name == "Ask Agent…"
    ask_selected!(e)
  elseif name == "Cut"
    cut!(e)
  elseif name == "Copy"
    # While an email as it was sent has the keyboard, what's selected is its words
    a = sent_keys(e)
    a === nothing ? copy_selection!(e) : sent_copy!(a)
  elseif name == "Paste"
    paste!(e)
  elseif name == "Select All"
    a = sent_keys(e)
    a === nothing || a.of.shown === nothing ? select_all!(e) : sent_select_all!(a)
  elseif name == "Find…"
    find!(e)
  elseif name == "Export as HTML…"
    w = window_of(e)
    w === nothing || export_html!(e, w)
  elseif name == "Show as Slides"
    show_slides!(e)
  elseif name == "Insert" && j in eachindex(INSERTS) && INSERTS[j] isa Tuple
    block = INSERTS[j][1]
    block == "Front Matter" ? add_front_matter!(e) : block == "Recording" ? add_recording!(e) : add_block!(e, INSERTS[j][2], INSERTS[j][3])
  end
  nothing
end

"Show the page's menu at the mouse"
page_menu!(e, w) = begin
  b = e.buf
  e.popup = :none
  # A viewer has no text to put the caret in, and nor has a block that fills the window
  (b.view == :file || full_block(e) !== nothing) && return (open_menu!(w, object_menu(e, w, nothing, [])); nothing)
  focus(e)
  at = settle(b, locate(e, w.mouse))
  # A right-click on a part that shows as one thing, like a formula or a diagram, puts the caret on it as a whole, as a click does
  it = isempty(e.layout) ? nothing : e.layout[item_under(e, w.mouse[1] - e.origin[1], w.mouse[2] - e.origin[2])]
  it !== nothing && it.content isa Live && rich(b) && !b.fixed && part(b, it.first) == (it.first, it.last) && (at = (it.first, 0))
  lo, hi = selection(b)
  # A right-click on the selection keeps it. Anywhere else, it puts the caret there.
  if !(selecting(b) && lo <= at <= hi)
    b.caret = b.anchor = at
    touch!(e)
  end
  # A right-click on a word that's spelt wrong puts the words it may have been meant to be at the top of the menu
  wrong = misspelling_at(e, at)
  fixes = wrong === nothing ? String[] : first(guesses(rest(head(b.lines[wrong[1]], wrong[3]), wrong[2])), 5)
  spell = wrong === nothing ? Any[] : Any[(isempty(fixes) ? ["No Guesses Found"] : fixes)..., "Learn Spelling", "-"]
  n = length(spell)
  is_field_text(e) && return field_menu!(e, w, b, spell, wrong, fixes)
  off = wrong !== nothing && isempty(fixes)
  words = Any[x == "-" ? x : MenuItem(x, () -> spell_act!(e, wrong, fixes, k); icon="spell", off=off && k == 1) for (k, x) in enumerate(spell)]
  open_menu!(w, object_menu(e, w, it, words))
  nothing
end

"""
True when `e` is the editor of a field's text: a small editor that shows no
lines of a page, like the box that you type to an agent in, or a cell of a
table. Its words are no page of their own.
"""
is_field_text(e) = owner_of(e) !== nothing && hosted(e) === nothing

# A field's menu has the items of the page's menu that work on its text. What's in a field is no page, so it has
# nothing to find, to export, to insert into or to show as slides, and the words that you type to an agent are
# already for the agent.
const FIELD_MENU = ["Cut", "Copy", "Paste", "-", "Select All"]

"""
Show the menu of the field `e` at the mouse: the words that a word spelt
wrong may have been meant to be, as `spell` has them, and then `FIELD_MENU`
"""
field_menu!(e, w, b, spell, wrong, fixes) = begin
  n = length(spell)
  items = Any[spell..., FIELD_MENU...]
  act(i) = i <= n ? spell_act!(e, wrong, fixes, i) : page_act!(e, findfirst(==(FIELD_MENU[i - n]), PAGE_MENU))
  off = Any[]
  wrong !== nothing && isempty(fixes) && push!(off, 1)
  selecting(b) || append!(off, n .+ findall(in(("Cut", "Copy")), FIELD_MENU))
  (readonly(b) || b.fixed) && append!(off, n .+ findall(in(("Cut", "Paste")), FIELD_MENU))
  drawn_menu!(w, items, act; off)
  nothing
end

host_menu!(e::Editor, w) = (context_menu!(e, w); true)

"Show the menu for what the mouse is over: the page, what a piece of its code came to, or a file in the sidebar"
context_menu!(e, w) = begin
  # The text is the editor's own node, so the mouse can be over it and not over the area around it
  # A part like a link card or a picture hangs from the editor and not from the text, so the page asks for it by itself
  onpage = ishovered(node!(Document, e, :document)) || ishovered(node!(Page, e, :page)) || any(it -> it.content isa Live && ishovered(it.content.node), e.layout)
  onpage && return page_menu!(e, w)
  # The click on a small editor, like the box that you type to an agent in, comes to the window's editor too
  open_menu(w) === nothing || return nothing
  # A part over the page, like the box of what code came to, has the items of its own
  open_menu!(w, menu_groups(node_groups(e, w)...)) === nothing && file_menu!(e, w)
  nothing
end
