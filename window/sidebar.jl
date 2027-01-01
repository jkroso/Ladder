# The sidebar: the rows of the file finder's list, the files and folders of its list, the headings and components of a page, the sidebar's edge and the folder at its top

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" inputs padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI Theme describe describe! add_child! detach! window_of focus handled ishovered cursor Icon rect draw paint_key
@use "github.com/jkroso/UI.jl/Interface/Semantic/ListTree" => Tree
@use "../markdown" Kind Line classify
@use "../blocks/sheet" parts shown
@use "github.com/jkroso/URI.jl/FS" => FS AbstractDirectory
@use Colors: RGBA
@use "../files/remote" => Remote
@use "../blocks/view_block" trail_steps
@use "../base" exports...
@use "../files/file_view" exports...
@use "../blocks/live_view" exports...
@use "../blocks/schedule_view" exports...
@use "../blocks/timelog_view" exports...
@use "../page/page_extras" exports...
@use "../agent/page" exports...
@use "../folders/folder_kinds" exports...
@use "../code/sum_functions" exports...
@use "../page/copied_blocks" exports...
@use "./top_bar" exports...
@use "../page/editing" exports...
@use "./palette" exports...
@use "./finder" exports...
@use "./recent" recent_name
@use "./commands" TreeTook
@use "./showed_before" ignored_shown input in_tab!
@use "./tabs" TabsState toggle_tab_files! tab_icon

export COMPONENTS, LAYOUTS, PanelEdge, SIDEBAR_GUIDES, SIDEBAR_ICONS, TRAIL_ARROW, TRAIL_GAP,
       TRAIL_PAD, TRAIL_SIZE, TrailName, chose!, go_entry!, near_top!, goes, panel_edge, show_folder!, trail_names,
       SidebarTree, items, files_scroll

# --- the sidebar --------------------------------------------------------------------------

# A row of the file finder's list, or of the project picker's, looks like a row of the command palette's, with
# the icon of its file, folder or web page before its name
describe(r::FileRow) = begin
  e = editor(r)
  c = omni(e)
  on = r.finder == e.picked
  # A line is between two rows, but not at an edge of the row that's chosen
  ruled = r.finder > 1 && !on && e.picked != r.finder - 1
  changed = haskey(e.buffers, r.path) && dirty(e.buffers[r.path])
  typed = input(e).text
  # A page with changes that aren't saved says so at the right, and a project or a place that you opened says where it is
  where = changed ? "Not saved" : e.popup == :projects ? project_place(r.path) : recent_where(e, r.path)
  # The row is inside the box's line, the 6px round the card and the card's line. It has 14px at each side, and its icon and 10px.
  name, where = row_fit(recent_name(r.path), where, finder_place(e).w - 2 - 12 - 2 - 28 - 14 - 10, typed)
  # The letters that were typed are in bold where the name has them
  parts = [Box(omni_label(text, 14, c.ink, weight=hit ? OMNI_MATCH : FINDER_NAME)) for (text, hit) in letter_runs(name, typed)]
  Row(width(grow=grow), height(px(OMNI_ROW_ONE)), padding(14px, 0px), child_gap=10px, name="File",
      background(on ? c.selected : c.drop), border(1px, :solid, ruled ? c.rule : clear)[:top],
    Box(Icon(isremote(r.path) || web_link(r.path) !== nothing ? "globe" : tab_icon(e, r.path), size=14px, color=on ? c.ink2 : c.muted)),
    Box(width(grow=grow), Alignment.Start, clip_x=true, Row(parts...)),
    (isempty(where) ? () : (Box(omni_label(where, 12, on ? c.ink2 : c.muted)),))...)
end

cursor(::FileRow) = :hand
# The mouse over a row chooses it, as it does in the command palette
onmouse(r::FileRow, ::MouseMove) = (editor(r).picked = r.finder; handled)

onkey(r::FileRow, ::KeyPress{Keys.mouse_left}) = picker_open!(editor(r), r.path)

# The sidebar is a tree, UI.jl's ListTree, of the folder's files and folders.
# It lists no headings: the outline at the right of the page has them. The
# tree keeps which item the keyboard is on.
#
# Each item starts with an icon that says what it is. The tree draws no arrows.

"The icon that a file or a folder starts with in the sidebar"
mark(l, icon; size=13px) =
  # The box never shrinks, so a name too long for the sidebar doesn't shrink it to nothing
  Box(fixed(18px), height(grow=grow), Alignment.Center, (isempty(icon) ? () : (Icon(icon, size=size, color=colours.dim),))...)

const ENTRY_ICON = HookCache(Tuple{FS.FSObject})
const ENTRY_MARKS_2 = HookCache(Tuple{Any,FS.FSObject})
const ENTRY_MARKS_3 = HookCache(Tuple{Any,Any,Any})

"""
What follows the name of `o` in its row of the sidebar, like how many emails of
a folder aren't read: nodes, or `()`. A kind of folder has a method with three
arguments to say it for each thing that it holds: `entry_marks(e, d, o)`,
where `d` is the directory that holds `o`.
"""
entry_marks(e, @nospecialize(o::FS.FSObject)) =
  hook_is_default(ENTRY_MARKS_3, entry_marks, typeof(e), typeof(o.parent), typeof(o)) ? () : Base.invokelatest(entry_marks, e, o.parent, o)
entry_marks(e, @nospecialize(d), @nospecialize(o)) = ()

file_changed(e, path) = haskey(e.buffers, path) && dirty(e.buffers[path])
file_awaited(e, path) = ismarkdown(path) && !isempty(agents(e, path))

# A plain file's label can survive scrolling and moving the keyboard
# selection. Extensions and the rename field can change independently.
inputs(l::FileLabel) = begin
  e = editor(l)
  o = get(e.entries, l.path, nothing)
  o isa FS.File && renaming(e, :sidebar) != l.path || return nothing
  hook_is_default(ENTRY_ICON, entry_icon, typeof(o)) &&
    hook_is_default(ENTRY_MARKS_2, entry_marks, typeof(e), typeof(o)) &&
    hook_is_default(ENTRY_MARKS_3, entry_marks, typeof(e), typeof(o.parent), typeof(o)) || return nothing
  (l.path, l.path == e.buf.path, ignored_shown(e, l.path), file_changed(e, l.path),
   file_awaited(e, l.path), colours.ink, colours.dim, colours.accent)
end

describe(l::FileLabel) = begin
  e = editor(l)
  o = object(e, l.path)
  folder = o isa AbstractDirectory
  changed = file_changed(e, l.path)
  # While the file is renamed, a text field with its name is where the name was
  name = renaming(e, :sidebar) == l.path ?
    Box(width(grow=grow), height(22px), padding(5px, 0px), radius(4px), Alignment.Start, background(colours.bg),
        border(1px, :solid, colours.accent), renamer(e)) :
    # A hidden folder or page is fainter than the others, as it is in the Finder, and so is one that you ignore
    folder ? Box(width(grow=grow), Alignment.Start, label(entry_name(o), color=ishidden(entry_name(o)) || ignored_shown(e, l.path) ? colours.dim : colours.ink)) :
    ismarkdown(l.path) ?
    Box(width(grow=grow), Alignment.Start, label(basename(l.path), color=(ishidden(l.path) || ignored_shown(e, l.path)) && l.path != e.buf.path ? colours.dim : colours.ink,
                                                 weight=l.path == e.buf.path ? "Semibold" : "")) :
    # A file that Ladder only shows has its whole name, and it's fainter until it's the file that shows
    Box(width(grow=grow), Alignment.Start, label(basename(l.path), color=l.path == e.buf.path ? colours.ink : colours.dim,
                                                 weight=l.path == e.buf.path ? "Semibold" : ""))
  # A page that an agent waits for has a dot in the colour of the Nudge button
  awaited = file_awaited(e, l.path)
  Row(width(grow=grow), height(grow=grow), padding(0px, 8px, 0px, 0px), child_gap=4px, clip=true, name="File",
    mark(l, o === nothing ? file_icon(l.path) : entry_icon(o)),
    name,
    (o === nothing ? () : entry_marks(e, o))...,   # what a kind of folder or of file adds, like how many emails of a folder aren't read
    (awaited ? (Box(width(6px), height(6px), radius(3px), background(colours.accent)),) : ())...,
    (changed ? (Box(width(6px), height(6px), radius(3px), background(colours.dim)),) : ())...)
end

# --- the headings and the components of a page ---------------------------------------
#
# The outline at the right of the page lists the page's headings and its
# components: the sheets and what its `ui` blocks show. The path in the top
# bar and the context that an agent gets use them too.

# The name that the outline gives each component of UI.jl, and its icon
const COMPONENTS = Dict(
  "Checkbox" => ("Checkbox", "check2-square"), "Toggle" => ("Switch", "toggle-on"),
  "RadioGroup" => ("Radio buttons", "ui-radios"), "Dropdown" => ("Menu", "menu-button-wide"), "Select" => ("Menu", "menu-button-wide"),
  "Slider" => ("Slider", "sliders"), "ColorPicker" => ("Colour picker", "palette"),
  "TextInput" => ("Text field", "input-cursor-text"), "KeyCombo" => ("Keys", "command"),
  "Tooltip" => ("Tooltip", "chat-square-text"), "ListTree" => ("Tree", "list-nested"),
  "Inspector" => ("Inspector", "braces"), "Table" => ("Table", "table"), "Button" => ("Button", "hand-index"),
  "ProgressBar" => ("Progress bar", "hr"), "STLViewer" => ("3D model", "box"),
  "AudioPlayer" => ("Sound", "music-note-beamed"), "VideoPlayer" => ("Video", "film"), "AudioRecorder" => ("Recorder", "mic"),
  "Mermaid" => ("Diagram", "diagram-3"))
const LAYOUTS = ("Box", "Row", "Column", "Stack", "Scroll", "Text", "Image")
"Every icon that the sidebar and the page's outline can show. The built app reads them all when it's made."
const SIDEBAR_ICONS = unique(["eye", "eye-slash", "file-earmark-text", "chevron-right", "chevron-down", "puzzle", "question-circle", "check-lg",
                              ("type-h$n" for n in 1:6)..., (icon for (_, icon) in values(COMPONENTS))...,
                              (block_icon(T) for T in values(BLOCKS) if !isempty(block_icon(T)))...])

"""
The name and the icon of what a block of `ui` code shows. It's read from the
code, so the block needn't have run: the first component of UI.jl that the
code names, or else the first thing it makes that isn't a layout.
"""
component(code) = begin
  made = String[]
  for line in code
    startswith(lstrip(line), "@use") && continue
    append!(made, (m[1] for m in eachmatch(r"\b([A-Z]\w*)\(", line)))
  end
  i = findfirst(name -> haskey(COMPONENTS, name), made)
  i === nothing || return COMPONENTS[made[i]]
  i = findfirst(name -> !(name in LAYOUTS) && !isdefined(Base, Symbol(name)), made)
  i === nothing ? ("Layout", "bounding-box") : (made[i], "puzzle")
end

"The headings and the components among `lines`, from the top. `folder` is the folder of their page, where a file can define a kind of block."
outline(lines::Vector{String}, kinds::Vector{Line}, folder::AbstractString="") = begin
  out = Entry[]
  for (i, l) in enumerate(kinds)
    if l.kind == Kind.heading
      push!(out, Entry(i, l.level, rest(lines[i], l.prefix), "type-h$(l.level)", i))
    elseif l.kind == Kind.fence && l.level == 0 && haskey(BLOCKS, l.lang)
      # The line that closes the block, or the last line when nothing closes it
      close = something(findnext(k -> k.kind == Kind.fence, kinds, i + 1), length(lines))
      entry = in_latest(block_outline, BLOCKS[l.lang], lines, i, close)
      entry === nothing || push!(out, entry)
    elseif l.kind == Kind.fence && l.level == 0 && block_source(lines[i], l.lang, folder) !== nothing
      # A block that a file defines has the name of its language. The caret goes under the block.
      close = something(findnext(k -> k.kind == Kind.fence, kinds, i + 1), length(lines))
      push!(out, Entry(i, 7, uppercasefirst(replace(l.lang, '_' => ' ')), "puzzle", min(close + 1, length(lines))))
    end
  end
  out
end
outline(b::Buffer) = outline(b.lines, kinds(b), isempty(b.path) ? "" : dirname(b.path))

"""
Put the caret on line `caret` of the page that shows, for the heading or the
component that starts on `line`, with that line near the top of the window.
The path in the top bar goes to a heading with this.
"""
go_entry!(e, line, caret) = begin
  b = e.buf
  b.reading = false
  at = clamp(caret, 1, length(b.lines))
  b.caret = b.anchor = settle(b, (at, length(b.lines[at])))
  # The caret stays in a `columns` block that takes no room, so that the block shows its lines
  column_fold(b, at) === nothing || (b.caret = b.anchor = b.stood = line_end(b, at))
  near_top!(e, line)
  e.blink = time()
end

"""
Put line `line` of the page that shows near the top of the window, rather than
just on screen, and don't scroll again to bring the caret in sight. The next
frame does it, once it has laid out the file that's showing.
"""
near_top!(e, line) = begin
  hold!(e, clamp(line, 1, length(e.buf.lines)), 24px - PAGE_TOP)
  e.reveal = false
  nothing
end

"""
The headings and the components of the file at `path`. A file that has been
opened gives those of its text as it is now, with the changes that aren't
saved. Any other file is read from the disk, and read again when it changes there.
"""
outline(e::Editor, path::String) = begin
  haskey(e.buffers, path) && return outline(e.buffers[path])
  isfile(path) || return Entry[]
  at = mtime(path)
  kept = get(e.nodes, (:read, path), nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  lines = text(path)
  found = outline(lines, classify(lines), dirname(path))
  e.nodes[(:read, path)] = (at, found)
  found
end

const SIDEBAR_GUIDES = true   # draw the lines that join each item in the sidebar to the item it's in

"The sidebar's tree"
file_tree(e) = node!(() -> Tree.ListTree(guides=SIDEBAR_GUIDES, frame=false, arrows=false, onchoose=item -> choose!(e, item)), e, :tree)

"The items in `parent` and in the groups in it, from the top. With `hidden`, those in a closed group too."
items(parent; hidden=false, out=Tree.TreeItem[]) = begin
  for item in parent.children
    item isa Tree.TreeItem || continue
    push!(out, item)
    item isa Tree.ItemGroup && (hidden || !item.collapsed) && items(item; hidden, out)
  end
  out
end

"""
Mark that the sidebar's tree took a key, like Return on a file, which comes
to the editor next, so that the editor doesn't take it too. The tree keeps a
click that chose an item, so a click is never marked: the mark would stay,
and the editor would leave out the next click or key, like a right-click.
"""
chose!(e) = begin
  w = window_of(e)
  (w === nothing || !(Keys.mouse_left in w.keys)) && (state_of(e, TreeTook).key = true)
  nothing
end

"""
A click on the name of a file shows the file in the page. A file that isn't
Markdown is only shown: the page doesn't change it. A folder shows its own
folders and files. Return does the same for the item the keyboard is on. A
file gives the keyboard to the text. What shows takes the place of the file
that showed, in its tab: see `in_tab!`.
"""
choose!(e, item) = begin
  l = item.firstchild
  o = Ref{Any}(object(e, l.path))
  o[] isa AbstractDirectory && return (in_tab!(() -> open!(e, o[]), e); chose!(e); nothing)
  l.path == e.buf.path || in_tab!(() -> o[] === nothing ? open!(e, l.path) : open!(e, o[]), e)
  focus(e)
  chose!(e)
  nothing
end

"What a window keeps of the tree in its sidebar, between frames"
@def mutable struct SidebarTree
  at::Union{Nothing,Tree.TreeItem} = nothing
  renaming::String = ""
  listed::Vector{String} = String[]
  rows::Vector{Tree.TreeItem} = Tree.TreeItem[]
  row_index::Dict{String,Int} = Dict{String,Int}()
end

# Keep every semantic row for keyboard navigation and file operations. Appending
# to a semantic tree walks to the end each time, so link the siblings in one pass.
link_files!(st, tree, listed) = begin
  old = collect(tree.children)
  kept = Dict(it.firstchild.path => it for it in old if !(it isa Tree.ItemGroup))
  foreach(detach!, old)
  empty!(st.row_index)
  empty!(st.rows)
  previous = nothing
  for (i, path) in enumerate(listed)
    item = get(() -> Tree.Item(FileLabel(path=path)), kept, path)
    item.parent, item.prevsibling = tree, previous
    previous === nothing ? (tree.firstchild = item) : (previous.nextsibling = item)
    st.row_index[path] = i
    push!(st.rows, item)
    previous = item
  end
  st.listed = copy(listed)
end

"Where the first file starts in its scroll, including the tabs above it when expanded inside a tab."
files_top(e, tree) = begin
  held = get(e.nodes, :files_in, nothing)
  held === nothing && return 0px
  r, first = rect(tree), rect(held.first)
  r === nothing || first === nothing ? held.gap : held.gap + r.top - first.top
end

"Make the sidebar's tree list the folder's files and folders"
fill_tree!(e, tree) = begin
  tree.guides = SIDEBAR_GUIDES
  st = state_of(e, SidebarTree)
  st.listed == e.listed || link_files!(st, tree, e.listed)
  ended_rename!(e)
  w = window_of(e)
  here = get(st.rows, get(st.row_index, e.buf.path, 0), nothing)
  target = ""
  if w === nothing || w.focus !== tree
    tree.focused = here
  elseif tree.focused === nothing || tree.focused.parent !== tree
    tree.focused = here === nothing ? get(st.rows, 1, nothing) : here
  elseif tree.focused !== st.at
    target = tree.focused.firstchild.path
  end
  # A keyboard command can start a rename on a row that hasn't been drawn yet.
  # Also handle new files that first appear when a pending listing arrives.
  name = renaming(e, :sidebar)
  st.renaming != name && haskey(st.row_index, name) && (target = name)
  st.renaming = haskey(st.row_index, name) ? name : ""
  i = get(st.row_index, target, 0)
  if i > 0
    high = Tree.ROW_HEIGHT
    top = files_top(e, tree) + high * (i - 1)
    scroll_into_view!(files_scroll(e), top, top + high)
  end
  st.at = tree.focused
  tree
end

"Lay out just the rows around the viewport. Spacers preserve the full scroll height."
file_tree_view(e, guides=nothing) = begin
  tree = fill_tree!(e, file_tree(e))
  rows = state_of(e, SidebarTree).rows
  n = length(rows)
  if n <= 40
    guides === nothing || append!(empty!(guides), rows)
    return describe!(tree)
  end
  scroll = files_scroll(e)
  viewport = scroll.viewport > 0px ? scroll.viewport : window_size(e)[2]
  y = num(scroll.offset - files_top(e, tree))
  high = Tree.ROW_HEIGHT
  lo = clamp(floor(Int, y / num(high)) - 4, 1, n)
  hi = clamp(ceil(Int, (y + num(viewport)) / num(high)) + 5, lo, n)
  guides === nothing || append!(empty!(guides), @view rows[lo:hi])
  col = Column(width(grow=grow))
  col.from = tree
  lo > 1 && add_child!(col, Box(height(high * (lo - 1))))
  for i in lo:hi
    add_child!(col, Tree.describe_item(rows[i], tree))
  end
  hi < n && add_child!(col, Box(height(high * (n - hi))))
  col
end

"""
The scroll that holds the sidebar's list of files: the tabs' scroll, while the
tab of the file that shows holds the list, or else the list's own. While the
tabs' scroll holds it, `e.nodes[:files_in]` has that scroll, the first node in
it and how far that is from the top of what it scrolls.
"""
files_scroll(e) = (held = get(e.nodes, :files_in, nothing); held === nothing ? e.files_scroll : held.scroll)

"The colours of the sidebar's tree"
panel_theme() = Theme(size=Tree.LABEL_SIZE, surface=colours.panel, text=colours.ink, dim=colours.dim, line=colours.line,
                      hover=colours.hover, select=colours.active, family=SANS)

# --- the edge of the sidebar ----------------------------------------------------------
#
# Drag the line at the sidebar's right edge to make the sidebar wider or
# narrower. A strip a few pixels wide lies over the line, so the mouse
# catches it easily, and the cursor shows arrows that point left and right
# over it. The sidebar keeps the width you give it, in the settings file too.

@def mutable struct PanelEdge <: SemanticUI
  grab::px = 0px   # how far right of the sidebar's edge the mouse was when the drag started
  moved::Bool = false
end

inputs(::PanelEdge) = ()
describe(::PanelEdge) = Box(width(EDGE_W), height(grow=grow), name="Edge")

cursor(::PanelEdge) = :resize_x

onkey(p::PanelEdge, ev::KeyPress{Keys.mouse_left}) = (p.moved = false; p.grab = ev.window.mouse[1] - panel_w(editor(p)); handled)

onkey(p::PanelEdge, ::KeyRelease{Keys.mouse_left}) = (p.moved && (p.moved = false; save_settings!(editor(p))); handled)

onmouse(p::PanelEdge, ev::MouseMove) = begin
  held(p, Keys.mouse_left) || return
  p.moved = true
  side!(editor(p), ev.position[1] - p.grab; save=false)
  handled
end

"The strip over the sidebar's edge, while the sidebar is open and not sliding. It starts under the top bar."
panel_edge(e) = e.panel && !sliding(e) && lowered(e) === nothing ?
  (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(above_page(e), 0px, 0px, panel_w(e) - EDGE_W / 2),
       node!(PanelEdge, e, :edge)),) : ()

# --- the folder at the top of the sidebar ---------------------------------------------

const TRAIL_SIZE = 12px
const TRAIL_ARROW = 7px   # the size of the arrow between two names
const TRAIL_GAP = 2px     # on each side of an arrow
const TRAIL_PAD = 3px     # inside a name, on each side

"""
The names of the folders on the way to `folder`, each with where it is, in no
more than `room` with an arrow between each two. The sidebar is narrow, so when
the names don't fit, the ones furthest from the folder shrink to their first
letter, from the left, like `~ › D › Canon › City`. If that still doesn't fit, an
… takes the place of names after the first, and last of all the folder's own
name loses its middle. The … has no path.
"""
trail_names(folder, room) = begin
  isempty(folder) && return Tuple{String,String}[]
  short = copy(trail_steps(folder))
  isempty(short) && return short
  face(i) = Face(SANS, i == length(short) ? "Semibold" : "", TRAIL_SIZE, colours.ink, false)
  wide() = sum(i -> measure(face(i), short[i][1]) + 2TRAIL_PAD, eachindex(short)) + (length(short) - 1) * (TRAIL_ARROW + 2TRAIL_GAP)
  # A hidden folder keeps its dot, so .config shrinks to .c
  initial(n) = startswith(n, '.') ? first(n, 2) : first(n, 1)
  for i in 2:length(short)-1
    wide() <= room && return short
    short[i] = (initial(short[i][1]), short[i][2])
  end
  while wide() > room && length(short) > 2 && short[2][1] != "…"
    # The first name stays, so the trail still shows where it starts
    deleteat!(short, 2)
    length(short) > 2 ? (short[2] = ("…", "")) : insert!(short, 2, ("…", ""))
  end
  while wide() > room && length(short) > 3
    deleteat!(short, 3)
  end
  # A folder whose own name is too long loses the middle of it
  name, at = short[end]
  k = length(name) ÷ 2
  while wide() > room && k > 2
    k -= 1
    short[end] = (first(name, k) * "…" * last(name, k), at)
  end
  short
end

"One name in the trail at the top of the sidebar. A click shows that folder in the sidebar."
@def mutable struct TrailName <: SemanticUI
  path::String = ""   # empty for the … that stands for names left out
  name::String = ""
  last::Bool = false  # the folder that the sidebar shows
end

"""
The folder at the top of the sidebar, as a trail of names. With `acts` false
the names are only words, which look the same and do nothing: the copy of the
trail that moves into its place as a tab's files open is that: see `place_moves`.
"""
folder_trail(e, room; acts=true) = begin
  place = isremote(e.buf.path) ? (fs = Remote.folders(e.buf.path); isempty(fs) ? e.buf.path : fs[end]) : e.folder
  names = trail_names(place, room)
  arrow() = Box(padding(TRAIL_GAP, 0px), Icon("chevron-right", size=TRAIL_ARROW, color=colours.faint))
  parts = Any[]
  for (i, (n, at)) in enumerate(names)
    i > 1 && push!(parts, arrow())
    acts || (push!(parts, trail_words(n, i == length(names))); continue)
    # Each name is kept, so it knows when the mouse is over it
    t = node!(() -> TrailName(), e, (:trail, i))
    t.path, t.name, t.last = at, n, i == length(names)
    push!(parts, t)
  end
  parts
end

"""
True when a click on the name `t` does something: a folder further up shows
its page, and the sidebar's own folder, the last name, closes the list of
files that the path is over. The … does nothing.
"""
goes(t::TrailName) = !isempty(t.path)

# The name that the mouse is over goes dark, and has a line under it, as a link does: see `draw_underline`
describe(t::TrailName) = trail_words(t.name, t.last, goes(t) && ishovered(t))

"A name in the trail, dark while the mouse is over it, and in bold when it's the last one, the folder that the sidebar shows"
trail_words(name, last, over=false) =
  Box(padding(TRAIL_PAD, 1px), label(name, TRAIL_SIZE, color=last || over ? colours.ink : colours.dim, weight=last ? "Semibold" : ""))

paint_key(t::TrailName, ui::ConcreteRect) = (goes(t) && ishovered(t), colours.ink)
draw(ctx, size, ui::ConcreteRect, t::TrailName) = goes(t) && ishovered(t) ? draw_underline(ctx, ui.children[1], colours.ink) : nothing

cursor(t::TrailName) = goes(t) ? :hand : :arrow

# A folder further up shows its page in the tab that holds the path: see `in_tab!`,
# or in a new tab with ⌘ held. The sidebar's own folder closes the tab's list of
# files, which the path shows only while it's open.
onkey(t::TrailName, ev::KeyPress{Keys.mouse_left}) = begin
  goes(t) || return nothing
  e = editor(t)
  go() = isremote(t.path) ? get_page!(e, t.path) : open_folder!(e, t.path)
  if only_held(ev, Keys.cmd)
    go()
  elseif t.last
    state_of(e, TabsState).files && toggle_tab_files!(e)
  else
    in_tab!(go, e)
  end
  handled
end

"""
Open the folder at `path` in the page: its own page, like the home folder's,
a desktop's or a blog's Readme, or else a list of what's in it. The sidebar
lists the folder, and a sidebar that's hidden stays hidden. The trail at the
top of the sidebar, the path in the top bar and the home folder's page open a
folder this way. With `own` false, a folder whose own page is a file in it,
like a blog, shows only its list: ⌘W does that, so it opens no file.
"""
open_folder!(e, path; own=true) = begin
  (isdir(path) && !ispackage(path)) || return show_path!(e, path)
  # The folder's own page says its kind, and loads the code of the kind. It runs now if it hasn't.
  folder_pages!(path)
  Base.invokelatest(own ? follow_folder! : show_folder!, e, path)
end

show_folder!(e, path) = (go_folder!(e, path); show_beside!(e, path); e)

# The backdrop is behind the file finder and the project picker, and a click on it closes them.
# The window is grey behind them, so their box stands out from the page.
describe(b::Backdrop) = Box(width(grow=grow), height(grow=grow), background(RGBA(0, 0, 0, theme_shown(editor(b)) == :night ? 0.3 : 0.14)))
onkey(b::Backdrop, ::KeyPress) = (e = editor(b); e.popup = :none; focus(e))
