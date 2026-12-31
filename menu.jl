# The menus of a right-click, and the items that each thing adds to them
#
# Ladder draws its own menus. A menu is a card with round corners. Each item
# has an icon, its name, and the keys that do the same thing. An item can open
# another menu beside it, like Insert. An item that deletes something is red.
# menu_icons.jl draws the icons.
#
#     open_menu!(w, ["Roll" => () -> roll!(d), "-", MenuItem("Delete", () -> delete!(d))])
#
# `menu_items(x)` gives the items of the thing `x`: a node, a block, or a
# value that a page's code made. A type gets items of its own with a method:
#
#     menu_items(d::Dice) = ["Roll" => () -> roll!(d),
#                            MenuItem("Sides", items=["$n" => (() -> d.sides = n) for n in (6, 12, 20)])]
#
# A right-click asks the part under the mouse, then the part that it's in, and
# so on up to the page. The items of each go in a group, the nearest first.
# The code of a page writes the method with no line that loads the name, as it
# writes any function. An extension adds one to `Ladder.menu_items`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove Typed onkey onmouse ontype
@use "github.com/jkroso/UI.jl" px border radius shadow padding background Box Row Column Scroll Text Theme SemanticUI width height Alignment describe handled cursor window_of rect popup! close_popup! popups hide_tooltip! scroll_into_view! redraw_in!
@use "./look" SANS CODE_FONT codefont codestyle colours Face measure label elide grow fixed key_tip spared spared_width hasall
@use "./menu_icons" MenuIcon MENU_ICONS menu_look

export MenuItem, MenuCard, MenuLine, MENU_KEYS, menu_items, menu_list, open_menu!, close_menu!, open_menu, menu_words, menu_theme,
       drawn_menu!, host_menu!, right_click!, icon_named, thing_items, menu_groups, choose_item!

"""
An item of a menu: its name, and what it does, a function of nothing.

- `icon` is a name from `MENU_ICONS`, or the name of a Bootstrap icon, like
  `"calendar"`. Ladder knows an icon for the usual names, like Copy. It can
  also be a function that's given a side in px and gives the node to draw.
- `keys` is what's written at its right end: the keys that do the same thing.
- `off` is true for one that can't be chosen now. It shows in grey.
- `ticked` is true for the choice that's made now.
- `danger` is true for one that deletes something. It shows in red.
- `items` are the items of the menu that it opens beside it.

`"-"` is a line between two groups, and `"Roll" => f` is an item too. So is
`"Sides" => [items…]`, which opens a menu.
"""
struct MenuItem
  name::String
  act::Any
  icon::Any
  keys::String
  off::Bool
  ticked::Bool
  danger::Bool
  items::Vector{MenuItem}
end
MenuItem(name::AbstractString, act=nothing; icon="", keys="", off=false, ticked=false, danger=name in DANGERS, items=()) =
  MenuItem(String(name), act, icon == "" ? icon_named(name) : icon isa AbstractString ? String(icon) : icon, String(keys), Bool(off), Bool(ticked), Bool(danger), menu_list(items))

"The names of items that delete something, which show in red"
const DANGERS = ("Delete", "Move to Trash", "Delete Row", "Delete Column", "Delete Block", "Delete Point", "Undo Changes")

"""
The items that a right-click on `x` adds to the menu: a list of `MenuItem`s,
of pairs like `"Roll" => () -> roll!(x)`, of named tuples like
`(name="Roll", act=() -> roll!(x), icon="dice-5")`, and `"-"` for a line
between two groups. Add a method for a type of your own. `x` is a node of the page, the
view of a block, or a value that the page's code made.
"""
menu_items(x) = ()

isrule(it::MenuItem) = it.name == "-"
item(it::MenuItem) = it
item(name::AbstractString) = MenuItem(name; off=name != "-")
item(it::NamedTuple) = MenuItem(it.name, get(it, :act, nothing); (k => v for (k, v) in pairs(it) if k in (:icon, :keys, :off, :ticked, :danger, :items))...)
item((name, does)::Pair) = does isa Union{AbstractVector,Tuple} ? MenuItem(name; items=does) : MenuItem(name, does)

"""
`items` as a list of `MenuItem`s. There's no line at either end of it, and no
two lines together. A thing that's no item, as a mistake in the code of a page
can give, shows as an item that says so.
"""
menu_list(items) = begin
  out = MenuItem[]
  for x in items
    it = x isa Union{MenuItem,AbstractString,Pair{<:AbstractString}} || x isa NamedTuple && haskey(x, :name) ? item(x) : MenuItem("No menu item: " * first(repr(x), 40), off=true)
    isrule(it) && (isempty(out) || isrule(last(out))) && continue
    push!(out, it)
  end
  !isempty(out) && isrule(last(out)) && pop!(out)
  out
end

"The groups of items `groups`, with a line between each two. A group with none has no line."
menu_groups(groups...) = menu_list(Iterators.flatten((g..., MenuItem("-")) for g in groups))

"""
The items of the thing `x`. `also` is the module of the page's code, or
nothing. A page's code that writes `menu_items(d::Dice) = …` makes a function
of its own module, so Ladder asks that one too, and the one of the module
that the type of `x` is from.
"""
thing_items(x, also=nothing) = begin
  asked = Any[menu_items]
  for m in (parentmodule(typeof(x)), also)
    m isa Module && Base.invokelatest(isdefined, m, :menu_items) || continue
    f = Base.invokelatest(getglobal, m, :menu_items)
    f isa Function && !any(g -> g === f, asked) && Base.invokelatest(applicable, f, x) && push!(asked, f)
  end
  out = MenuItem[]
  for f in asked
    append!(out, try menu_list(Base.invokelatest(f, x)) catch err
      @error "The menu items of a $(typeof(x)) failed" exception=(err, catch_backtrace())
      [MenuItem(first("menu_items failed: " * sprint(showerror, err), 60), icon="clear", off=true)]
    end)
  end
  out
end

# --- icons by name ------------------------------------------------------------------------

"The icon of an item with each of these names. A name that starts with one of `STARTS` has that icon."
const NAMED = Dict{String,String}(
  "Cut" => "cut", "Copy" => "copy", "Paste" => "paste", "Duplicate" => "duplicate", "Select All" => "select", "Clear Selection" => "clear",
  "Find…" => "find", "Delete" => "delete", "Move to Trash" => "delete", "Undo Changes" => "undo", "Undo" => "undo", "Put Back" => "undo", "Rename" => "edit", "Rename…" => "edit",
  "Export as HTML…" => "export", "Insert" => "insert", "Show as Slides" => "slides", "Learn Spelling" => "spell", "No Guesses Found" => "spell", "Print…" => "print",
  "New Page" => "page_new", "New File" => "page_new", "New Folder" => "folder_new", "New Symlink" => "link", "New Terminal" => "terminal", "New Agent Session" => "ask",
  "Open" => "open", "Open Link" => "open", "Open in New Window" => "window", "Show in Finder" => "folder", "Theme" => "drop", "Sort By" => "sort", "Clean Up" => "sort",
  "Change Wallpaper…" => "picture", "Ignore" => "eye_off", "Stop Ignoring" => "eye", "Show Hidden Files" => "eye", "Hide Hidden Files" => "eye_off",
  "Add to Favourites" => "star", "Remove from Favourites" => "star_off", "Add Comment" => "comment", "Run" => "run", "Run All" => "run_all",
  "Move Up" => "up", "Move Down" => "down", "Turn Into" => "turn", "Fill the Window" => "fill", "Show Code" => "code", "Transcribe" => "chat-left-text",
  "Paragraph" => "paragraph", "Heading 1" => "heading", "Heading 2" => "heading2", "Heading 3" => "heading3", "Bulleted List" => "bullets", "Numbered List" => "numbers",
  "To-do" => "todo", "Quote" => "quote", "Callout" => "callout", "Table" => "table", "Sheet" => "sheet", "Spreadsheet" => "sheet", "Code" => "code", "Diagram" => "diagram", "Formula" => "math",
  "Chart" => "chart", "Link Card" => "link", "Recording" => "mic", "Divider" => "divider", "Front Matter" => "properties", "Bold" => "bold", "Italic" => "italic", "Highlight" => "highlight",
  "Row Above" => "row_above", "Row Below" => "row_below", "Column Left" => "col_left", "Column Right" => "col_right", "Delete Row" => "row_delete", "Delete Column" => "col_delete",
  "Align Left" => "left", "Align Centre" => "center", "Align Right" => "right", "Properties" => "properties", "Measure" => "measure", "Show All" => "fit")
const STARTS = ("Copy " => "copy", "Ask " => "ask", "Open in " => "open", "Open " => "open", "Export" => "export", "Save " => "export", "Delete " => "delete", "Show " => "eye", "Hide " => "eye_off",
                "New " => "insert", "Add " => "insert", "Insert " => "insert", "Remove " => "clear", "Edit " => "edit", "Find " => "find", "Run " => "run", "Reply" => "reply", "Forward" => "forward")

"The icon that an item called `name` has when it doesn't say one, or \"\""
icon_named(name::AbstractString) = begin
  found = get(NAMED, name, nothing)
  found === nothing || return found
  for (start, icon) in STARTS
    startswith(name, start) && return icon
  end
  ""
end

# --- a menu on the screen -----------------------------------------------------------------

"""
A menu that shows. Its `entries` are its items. `under` is the menu whose item
opened it, and `beside` is the menu that one of its own items opened.
"""
@def mutable struct MenuCard <: SemanticUI
  entries::Vector{MenuItem} = MenuItem[]
  lines::Vector{Any} = Any[]       # the MenuLine of each item, or nothing for a line between two groups
  active::Int = 0                  # the item that's lit, or 0
  under::Any = nothing
  beside::Any = nothing
  of::Int = 0                      # the item of `under` that opened it
  wide::px = 190px
  room::px = 0px                   # how tall its items can be in the window
  scroll::Any = nothing            # moves through the items of a menu that's taller than the window
  spot::Any = nothing              # where the mouse was when the first menu opened
  moved::Bool = false              # the mouse has moved since, so a release picks the item under it
  waits::Tuple{Int,Float64} = (0, 0.0)   # the item that the mouse went over on its way to `beside`, and when
  typed::Tuple{String,Float64} = ("", 0.0)   # the letters that were typed to find an item, and when
  onclose::Any = nothing
end

"The line of an item in a menu"
@def mutable struct MenuLine <: SemanticUI
  of::Any = nothing
  i::Int = 0
end

const ITEM_H = 30px          # how tall an item is
const RULE_H = 11px          # and the room of a line between two groups
const CARD_PAD = 6px         # between the card's edge and its items
const CARD_ROUND = 17px
const ITEM_X = 7px           # between an item's edge and its icon
const ICON_W = 15px
const NAME_X = 30px          # where an item's name starts, from the item's edge
const WIDEST_MENU = 420px
const TEXT = 13px
const KEY_TEXT = 11.5px

"The colours and the text size of a menu that floats over the window"
menu_theme() = (c = menu_look(); Theme(size=12px, surface=c.frame, text=c.label, dim=c.dim, line=c.rule, hover=c.pick, select=c.pick, family=SANS))

key_face(c) = Face(codefont(), codestyle(), KEY_TEXT, c, false)

"""
The keys of a menu item, as `keys` gives them, in the code font. A code font
like Source Code Pro has no ⌘, ⌥ or ⇧. Those signs come from the Mac's own
font of code, which puts each one at the middle of its capitals. Menlo, where
other code finds such signs, draws ⇧ a pixel lower than ⌘.
"""
key_words(keys, c) = begin
  f = key_face(c)
  hasall(f, keys) || return Row(Alignment.Start, spared(keys, f, from=CODE_FONT)...)
  Text(keys, size=KEY_TEXT, family=f.family, subfamily=f.style, color=c)
end

"How wide `key_words` draws `keys`"
keys_width(keys, c) = spared_width(keys, key_face(c), from=CODE_FONT)

"True when the items of `card` leave room at their left for an icon or a tick"
has_icons(card) = any(it -> it.icon != "" || it.ticked, card.entries)
name_x(card) = has_icons(card) ? NAME_X : ITEM_X + 3px
items_tall(card) = sum((isrule(it) ? RULE_H : ITEM_H for it in card.entries), init=0px)

"How wide a menu of `entries` is: the longest name, and the keys beside it"
card_width(card) = begin
  face = Face(SANS, "", TEXT, colours.ink, false)
  wide = 0px
  for it in card.entries
    isrule(it) && continue
    w = measure(face, key_tip(it.name))
    isempty(it.keys) || (w += 18px + keys_width(it.keys, colours.ink))
    isempty(it.items) || (w += 18px)
    it.ticked && it.icon != "" && (w += 20px)
    wide = max(wide, w)
  end
  clamp(px(ceil(wide.value)) + name_x(card) + 9px + 2CARD_PAD + 2px, 170px, WIDEST_MENU)
end

"The key of the popup of `card`: `:menu` for the first, so that a window shows one menu"
card_key(card) = card.under === nothing ? :menu : Symbol(:menu_, depth(card))
depth(card) = card.under === nothing ? 0 : 1 + depth(card.under)
first_card(card) = card.under === nothing ? card : first_card(card.under)

make_card(entries, w; under=nothing, of=0, spot=nothing, onclose=nothing) = begin
  card = MenuCard(entries=entries, under=under, of=of, spot=spot, onclose=onclose)
  card.lines = Any[isrule(it) ? nothing : MenuLine(of=card, i=i) for (i, it) in enumerate(entries)]
  card.wide = card_width(card)
  card.room = w.size[2] - 8px - 2CARD_PAD - 2px
  card
end

"""
Show a menu of `items` in the window `w`, with its left top corner at `at`:
the mouse, unless you say. A click on an item, or Return, closes the menu and
does what the item does. Esc and a click outside close it. ↑ and ↓ go from
item to item, → opens the menu of an item and ← closes it, and letters go to
the item whose name starts with them. `onclose` is called when the menu closes
with nothing chosen. With `above`, the menu's foot is a little over `at`, for
a button at the foot of the window. It gives the menu, or nothing when
there's no item.
"""
open_menu!(w, items; at=(w.mouse[1], w.mouse[2]), above=false, onclose=nothing) = begin
  entries = menu_list(items)
  close_menu!(w)
  isempty(entries) && return nothing
  hide_tooltip!(w)
  card = make_card(entries, w; spot=w.mouse, onclose)
  top = convert(px, at[2])
  above && (top = max(4px, top - min(items_tall(card), card.room) - 2CARD_PAD - 8px))
  popup!(w, card; anchor=(convert(px, at[1]), top), width=card.wide, key=:menu, theme=menu_theme(),
         onclose=() -> card.onclose === nothing || card.onclose())
  card
end

"""
Show the menu of a right-click at the mouse, for the node or window part `p`,
and give true. It's false for a node that has no menu of its own to add to.
"""
host_menu!(p, w) = false

"""
Show the menu of the node `x`, for one that has to wait until the button comes
up to know that the press was a click: it's the menu of the page that `x` is
in, which has the items of `x` in it, or only those when it's in no page
"""
right_click!(x, w) = begin
  p = x.parent
  while p !== nothing
    Base.invokelatest(host_menu!, p, w) && return handled
    p = hasproperty(p, :parent) ? p.parent : nothing
  end
  open_menu!(w, thing_items(x))
  handled
end

"Close the menu that the window `w` shows, and the ones that its items opened"
close_menu!(w) = foreach(p -> p.content isa MenuCard && close_popup!(w, p.key), collect(popups(w)))

"The menu that has the keys in the window `w`: the last one that an item opened, or the first. Nothing when no menu shows."
open_menu(w) = begin
  i = findlast(p -> p.content isa MenuCard, collect(popups(w)))
  i === nothing ? nothing : popups(w)[i].content
end

"""
The names of the items of `card` that can be chosen, from the top, as a test
reads them: ✓ goes before one that's ticked and › after one that opens a menu
"""
menu_words(card::MenuCard) = String[(it.ticked ? "✓ " : "") * it.name * (isempty(it.items) ? "" : "  ›") for it in card.entries if can_pick(it)]

"Choose the item of `card` that `menu_words` names `name`, as a click on it does"
choose_item!(card::MenuCard, name) = begin
  i = findfirst(it -> can_pick(it) && (it.name == name || (it.ticked ? "✓ " : "") * it.name * (isempty(it.items) ? "" : "  ›") == name), card.entries)
  i === nothing && error("The menu has no item called $name. Its items are ", join(menu_words(card), ", "))
  pick!(card, i; by_key=true)
end

can_pick(it) = !isrule(it) && !it.off && (it.act !== nothing || !isempty(it.items))

"Open the menu of item `i` of `card` beside it. With `lit`, its first item is lit, as it is when a key opened it."
open_beside!(card, i; lit=false) = begin
  w = window_of(card)
  (w === nothing || (card.beside !== nothing && card.beside.of == i)) && return nothing
  close_beside!(card)
  line, all = rect(card.lines[i]), rect(card)
  (line === nothing || all === nothing) && return nothing
  next = make_card(card.entries[i].items, w; under=card, of=i, spot=first_card(card).spot)
  lit && (next.active = something(findfirst(can_pick, next.entries), 0))
  right = all.left + all.width - 4px
  x = right + next.wide <= w.size[1] - 4px ? right : max(4px, all.left - next.wide + 4px)
  card.beside = next
  # A click in `card` closes the menus over it before the click gets to its item, which can then open its menu again
  popup!(w, next; anchor=(x, line.top - CARD_PAD - 1px), width=next.wide, key=card_key(next), theme=menu_theme(),
         onclose=() -> card.beside === next && (card.beside = nothing))
  next
end

"Close the menu that an item of `card` opened beside it, and the ones beside that"
close_beside!(card) = begin
  next = card.beside
  next === nothing && return nothing
  close_beside!(next)
  w = window_of(card)
  w === nothing || close_popup!(w, card_key(next))
  card.beside = nothing
end

"""
Do what item `i` of `card` does: open its menu, or close every menu and call
its function. While the function runs, the mouse is where it was when the menu
opened, so that Paste puts things there and not where the item was.
"""
pick!(card, i; by_key=false) = begin
  it = card.entries[i]
  can_pick(it) || return handled
  isempty(it.items) || (card.active = i; open_beside!(card, i; lit=by_key); return handled)
  w = window_of(card)
  spot = first_card(card).spot
  w === nothing || close_menu!(w)
  now = w === nothing ? nothing : w.mouse
  w === nothing || spot === nothing || (w.mouse = spot)
  try
    Base.invokelatest(it.act)
  finally
    w === nothing || w.mouse !== spot || (w.mouse = now)
    w === nothing || w.ui === nothing || redraw_in!(w.ui, 0)
  end
  handled
end

describe(card::MenuCard) = begin
  c = menu_look()
  waited!(card)
  # A new box for each line between two groups: one box in two places of a layout never finishes its layout
  between() = Box(width(grow=grow), height(RULE_H), padding(0px, 5px), Box(width(grow=grow), height(1px), background(c.rule)))
  rows = Column(width(grow=grow), Alignment.Start, (l === nothing ? between() : l for l in card.lines)...)
  tall = items_tall(card)
  card.scroll = tall > card.room ? Scroll(width(grow=grow), height(card.room), key=:items, rows) : nothing
  Box(width(grow=grow), padding(CARD_PAD), radius(CARD_ROUND), background(c.frame), border(1px, :solid, c.edge),
      shadow(0px, 8px, 24px, c.shade), something(card.scroll, rows))
end

describe(l::MenuLine) = begin
  card, it, c = l.of, l.of.entries[l.i], menu_look()
  dead = !can_pick(it)
  ink = dead ? colours.faint : it.danger ? c.danger : c.label
  small = dead ? colours.faint : it.danger ? c.danger : c.dim
  right = Any[]
  isempty(it.keys) || push!(right, Box(key_words(it.keys, small)))
  it.ticked && it.icon != "" && push!(right, Box(MenuIcon(name="check", side=13px, faded=dead)))
  isempty(it.items) || push!(right, Box(MenuIcon(name="chevron-right", side=11px, faded=dead)))
  used = sum((keys_width(it.keys, c.dim) + 14px for _ in 1:!isempty(it.keys)), init=0px) + (isempty(it.items) ? 0px : 18px)
  name = elide(key_tip(it.name), TEXT, card.wide - 2CARD_PAD - 2px - name_x(card) - 8px - used)
  icon = it.ticked && it.icon == "" ? "check" : it.icon
  mark = !has_icons(card) ? Box(width(name_x(card) - ITEM_X)) :
         Row(fixed(NAME_X - ITEM_X), height(grow=grow), Alignment.Center, (icon == "" ? () : (icon isa String ? MenuIcon(name=icon, side=ICON_W, faded=dead) : Base.invokelatest(icon, ICON_W),))...)
  Row(width(grow=grow), height(ITEM_H), padding(ITEM_X, 0px), radius(CARD_ROUND - CARD_PAD - 1px), child_gap=10px, Alignment.Center,
      background(card.active == l.i && !dead ? c.pick : c.frame),
    Row(width(grow=grow), height(grow=grow), Alignment.Center, clip_x=true, mark, label(name, TEXT, color=ink)),
    right...)
end

cursor(::MenuCard) = :arrow

# --- the mouse in a menu ---

const WAIT = 0.25   # seconds that a menu beside an item stays while the mouse crosses other items on its way there

"Light item `i`, and open its menu when it has one. Any other menu beside the card closes."
light!(card, i) = begin
  card.active = i
  card.waits = (0, 0.0)
  it = card.entries[i]
  next = card.beside
  next !== nothing && next.of != i && close_beside!(card)
  can_pick(it) && !isempty(it.items) && open_beside!(card, i)
  nothing
end

"Light the item that the mouse waited on, when it's still there after `WAIT` seconds"
waited!(card) = begin
  i, since = card.waits
  i == 0 && return
  left = WAIT - (time() - since)
  if left > 0
    redraw_in!(card, left)
  elseif card.beside !== nothing && card.beside.active != 0
    card.waits = (0, 0.0)   # the mouse got to the menu beside
  else
    light!(card, i)
  end
  nothing
end

onmouse(l::MenuLine, e::MouseMove) = begin
  card = l.of
  root = first_card(card)
  root.moved || (root.moved = root.spot === nothing || abs(e.position[1] - root.spot[1]) + abs(e.position[2] - root.spot[2]) > 4px)
  if card.beside !== nothing && card.beside.of != l.i
    # The mouse can go over other items on its way to the menu beside, so that menu stays for a moment
    card.waits[1] == l.i || (card.waits = (l.i, time()))
    redraw_in!(card, WAIT)
  else
    light!(card, l.i)
  end
  # The item that opened this menu stays lit
  up = card
  while up.under !== nothing
    up.under.active, up.under.waits = up.of, (0, 0.0)
    up = up.under
  end
  handled
end
onmouse(card::MenuCard, ::MouseMove) = handled

# An item acts when the button comes up over it, as the Mac's own menus do. So the right button can stay down
# from the click that opened the menu to the item.
onkey(l::MenuLine, ::KeyPress{Keys.mouse_left}) = (first_card(l.of).moved = true; l.of.active = l.i; handled)
onkey(l::MenuLine, ::KeyRelease{Keys.mouse_left}) = first_card(l.of).moved ? pick!(l.of, l.i) : handled
onkey(l::MenuLine, ::KeyRelease{Keys.mouse_right}) = first_card(l.of).moved ? pick!(l.of, l.i) : handled

# --- the keys in a menu ---

"Light the next item that can be chosen, `by` one down or up, round from the last to the first"
step!(card, by) = begin
  can = findall(can_pick, card.entries)
  isempty(can) && return handled
  at = findfirst(==(card.active), can)
  show_item!(card, can[at === nothing ? (by > 0 ? 1 : length(can)) : mod1(at + by, length(can))])
end

"Light item `i`, and scroll a tall menu so that the item is in sight"
show_item!(card, i) = begin
  close_beside!(card)
  card.active = i
  if card.scroll !== nothing
    top = sum((isrule(it) ? RULE_H : ITEM_H for it in view(card.entries, 1:i-1)), init=0px)
    scroll_into_view!(card.scroll, top, top + ITEM_H)
  end
  handled
end

onkey(card::MenuCard, ::KeyPress{Keys.down}) = step!(card, 1)
onkey(card::MenuCard, ::KeyPress{Keys.up}) = step!(card, -1)
onkey(card::MenuCard, ::KeyPress{Keys.enter}) = card.active == 0 ? handled : pick!(card, card.active; by_key=true)
onkey(card::MenuCard, ::KeyPress{Keys.right}) =
  card.active == 0 || isempty(card.entries[card.active].items) ? handled : pick!(card, card.active; by_key=true)
onkey(card::MenuCard, ::KeyPress{Keys.left}) = (card.under === nothing || close_beside!(card.under); handled)
onkey(card::MenuCard, e::KeyPress{Keys.escape}) = begin
  root = first_card(card)
  close_menu!(e.window)
  root.onclose === nothing || root.onclose()
  handled
end
onkey(::MenuCard, ::KeyPress) = handled   # no other key goes on to the page

ontype(card::MenuCard, e::Typed) = begin
  iscntrl(e.char) && return handled
  said, at = card.typed
  said = (time() - at < 1 ? said : "") * lowercase(e.char)
  card.typed = (said, time())
  i = findfirst(it -> can_pick(it) && startswith(lowercase(key_tip(it.name)), said), card.entries)
  i === nothing ? handled : show_item!(card, i)
end

# --- items by their places ----------------------------------------------------------------

"What's at the right of each item that has one of these names, in a menu that gives no keys: the keys that do the same thing"
const MENU_KEYS = Dict("Cut" => "⌘X", "Copy" => "⌘C", "Paste" => "⌘V", "Select All" => "⌘A")

"""
Show a menu of `items`, each a name, `"-"` for a line, or
`name => names` for one that opens a menu. `act` gets the place of the item
that's chosen, as `act(3)`, or `act(4, 2)` for one in the menu of the fourth.
`off` and `ticked` are the places of the items that are grey and that have a
tick, like `(3, (4, 2))`.
"""
drawn_menu!(w, @nospecialize(items), @nospecialize(act); @nospecialize(off=()), @nospecialize(ticked=()), at=(w.mouse[1], w.mouse[2])) = begin
  isin(list, path) = any(p -> (p isa Tuple ? p : (p,)) == path, list)
  make(list, path) = map(enumerate(list)) do (i, x)
    here = (path..., i)
    name, inside = x isa Pair ? (String(first(x)), last(x)) : (String(x), ())
    MenuItem(name, () -> act(here...); off=isin(off, here), ticked=isin(ticked, here), keys=get(MENU_KEYS, name, ""), items=make(inside, here))
  end
  open_menu!(w, make(items, ()); at)
end
