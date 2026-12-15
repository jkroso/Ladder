# The view of a `contact` block, contacts from a vCard, and the work that names a contact
#
# A code block in the language `contact` holds contacts: people and
# companies. contact.jl says how the block is written. Each contact shows as
# a card: a round picture, the name, the role and the company under it, and a
# row for each other detail. The cards sit in a grid, as many to a row as fit
# in the page's text. A block with nothing in it shows a card with a place
# for a name.
#
#   - A click on a row uses it. An email address starts a new email, a phone
#     number a call, an address shows in the Maps app, and a web address
#     opens in the browser. Each one goes through `BROWSER`, as the address
#     of a link card does, so a test opens nothing.
#   - While the mouse is over a row, a button at its right end copies its value.
#   - Two clicks on the name, the role, the company or the value of a row
#     change those words where they are, with no box round them. Return keeps
#     the change, esc leaves it, and a click somewhere else keeps it. An
#     emptied value takes its line out of the block. So a click on a row
#     waits a moment for a second click before it opens anything.
#   - While the mouse is over a card, three buttons show at its top right. The
#     + opens a menu of the details to add. The next one writes the contact
#     as a vCard file and opens the file, so the Contacts app asks to add it.
#     The last one takes the contact out of the block. ⌘Z brings it back.
#   - While the mouse is over the block, two buttons show beside its top right
#     corner: see page/corner_buttons.jl. The + opens a form in the place of
#     the next card, as wide as a card, with a field for each detail of a new contact: its name, whether it's a
#     person or a company, its role and company, email, phone, address, web
#     address, photo and note. Tab goes from field to field, Return or Add
#     adds the contact at the end of the block, and Esc or Cancel closes the
#     form. The other button opens a list of the contacts of the Contacts app,
#     with a field at its top that searches them: see address_book.jl. A
#     click on one, or Return, adds it at the end of the block. A contact
#     that's in the block already says so, and isn't added again.
#   - A vCard file that's dropped on the page becomes a block of its
#     contacts, and one that's dropped on a block joins it. ⌘V does the same
#     with a contact that was copied in the Contacts app.
#   - A page that can't be changed, like an email, takes no changes. Its
#     rows still open and copy.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe window_of focus with_theme handled draw ui rect clipboard! show_menu! show_tooltip! hide_tooltip! ishovered cursor open_url redraw_in! with_round_clip image_source TextInput Icon click_starts! click_ends! popup! close_popup! popups placed! RadioGroup reuse!
@use "../markdown" Kind words
@use "../fuzzy" fuzzy_query fuzzy_match
@use "./sheet" parts shown
@use "./spreadsheet" letters
@use "../pasteboard" => Pasteboard
@use "./find" => Searches
@use "./contact" => Contacts
@use "./address_book" => Book
@use "./csv_view" cell_face cell_label HEAD_H CELL_PAD SHEET_ROUND
@use "../files/eml" => Eml
@use "../base" exports...
@use "./linkcard_view" exports...
@use "./takeoff_view" exports...
@use "../files/file_view" exports...
@use "./sheet_view" exports...
@use "./schedule_view" exports...
@use "./calendar_view" exports...

export CONTACT, CONTACT_SMALL, CONTACT_LEVELS, CONTACT_WAYS, contacts_tabled, name_lead, open_row!, PeopleRow, PeopleCell, contact_columns_shown, contact_in_lines, CONTACT_WIDE, CONTACT_LEAST, CONTACT_GAP, CONTACT_FACE, CONTACT_PAD, CONTACT_NAME, CONTACT_LINE, CONTACT_WAIT,
       CONTACT_COPIED, CONTACT_MENU, CONTACT_ICONS, CONTACT_COPIES, ContactView, ContactCard, ContactFace,
       ContactWords, ContactRow, ContactButton, contact_input, contact_field, contact_part!, contact_card!,
       contact_words!, contact_row!, contact_button!, contact_of, contact_cards, contact_wide, contact_columns, change!,
       contact_twice!, contact_opens, use_row!, keep_contact!, contact_act!, contact_photo, contact_lines,
       contact_html, file_contacts, split_contacts, contacts_at, add_contacts!, put_contacts!,
       paste_contacts!, copied_contacts, WORK_ROWS, ContactWork, contact_names, names_one, contact_work,
       work_of, CONTACT_FORM, ContactForm, contact_form, contact_form_field, contact_form_kind, contact_form_company,
       contact_form_shown, contact_form_kinds, contact_form_focused, contact_form_open!, contact_form_close!, contact_form_add!,
       PICK_KEY, PICK_ROWS, ContactPicker, ContactPickRow, contact_picker, contact_picking, contact_picker_field, contact_picker_open!,
       contact_picker_close!, contact_picker_rows!, contact_pick!, contact_here

const CONTACT = Contacts.CONTACT
push!(BLOCK_ICONS, "person-vcard", "person", "building", "envelope", "telephone", "geo-alt", "globe", "card-text", "tag",
      "plus", "plus-circle", "person-plus", "copy", "check", "plus-lg", "person-rolodex", "exclamation-circle", "search", "trash3", "chevron-right", "chevron-down")
const CONTACT_WIDE = 420px   # how wide a card is at the usual size of the text, in a page with room for it
const CONTACT_LEAST = 300px  # how narrow a card can be in the grid. A page with less room for each card has a column fewer.
const CONTACT_GAP = 8px      # the room between two cards of the grid
const CONTACT_FACE = 44px    # how wide the round picture is
const CONTACT_SMALL = 20px   # and the picture beside a name, in the table of the contacts
const CONTACT_PAD = 12px     # the room inside a card's edge, and between the picture and the words
const CONTACT_NAME = 22px    # how tall the line of the name is
const CONTACT_LINE = 20px    # and each other line of a card
const CONTACT_WAIT = 0.35    # how many seconds a click on a row waits for a second click
const CONTACT_COPIED = 1.2   # how many seconds the button of a row shows that it copied
"The details that the + of a card adds: what the menu calls each, and its kind"
const CONTACT_MENU = [("Email", :email), ("Phone", :phone), ("Address", :address), ("Website", :web), ("Note", :note)]
"The icon of a row of each kind. A row of any other kind has a tag."
const CONTACT_ICONS = Dict(:email => "envelope", :phone => "telephone", :address => "geo-alt", :web => "globe", :note => "card-text", :company => "building")
"What the button of a row of each kind copies, as its tooltip says it"
const CONTACT_COPIES = Dict(:email => "the email address", :phone => "the phone number", :address => "the address", :web => "the web address", :note => "the note")

"What a `contact` block shows: a card for each contact of the block"
@def mutable struct ContactView <: SemanticUI
  n::Int = 0                               # its place among the page's blocks of contacts
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  data::Vector{Contacts.Contact} = Contacts.Contact[]
  lines::Vector{String} = String[]         # the lines that `data` was read from
  parts::Dict{Any,Any} = Dict{Any,Any}()   # its cards, their rows and buttons, and the field, kept between frames
  # What's being changed where it is, or nothing: the contact's place in the block, then the line of the
  # contact, or `:name` for its name, or the kind of a new detail, like `:email`
  editing::Any = nothing
  waiting::Any = nothing                   # a click on a row that opens something: when it was, the contact and the line
  clicked::Any = (0.0, nothing, 0.0, 0.0)  # when the last click was, what it was on and where
  copied::Any = (0.0, 0, 0)                # when a value was last copied, and its contact and its line
  menu::Int = 0                            # the card whose menu of details is open, or 0
  tabled::Union{Nothing,Bool} = nothing    # on a page that can't change, the way that it shows for as long as it's open: see `ways`
  opened::Int = 0                          # the row of the table that's open, with the contact's details under it, or 0
end

"The card of one contact"
@def mutable struct ContactCard <: SemanticUI
  of::Any = nothing
  k::Int = 0
  in_table::Bool = false   # it's the details under an open row of the table, not a card of the grid
end
"The round picture of a card: the photo, the initials, or a building for a company"
@def mutable struct ContactFace <: SemanticUI
  of::Any = nothing
  k::Int = 0
  key::String = ""   # of the photo, for drawing, or "" when the card has none to show
  small::Bool = false   # it's the picture of a name, at the highest level, not of a card
end
"Words of a card that two clicks change where they are: the name, the role or the company"
@def mutable struct ContactWords <: SemanticUI
  of::Any = nothing
  k::Int = 0
  i::Any = :name       # the line of the contact, or `:name`
  room::px = 0px       # how wide the words can be
  tight::Bool = false  # other words follow them on their line, so the field is as wide as what's typed
end
"A row of a card: one detail, with its icon"
@def mutable struct ContactRow <: SemanticUI
  of::Any = nothing
  k::Int = 0
  i::Any = 0           # the line of the contact, or the kind of a new detail that's being typed
  room::px = 0px       # how wide the row is
end
"A small button of a card, with only an icon. A click does `contact_act!(view, action, window)`."
@def mutable struct ContactButton <: SemanticUI
  of::Any = nothing
  action::Any = (:none,)
  icon::String = ""
  tip::String = ""
  quiet::Bool = false   # clicked, so no tooltip until the mouse leaves it
end

"The field that takes the place of words of a card while you change them"
contact_input(v::ContactView) = block_part!(v, :edit) do
  TextInput(placeholder="", font_family=SANS, font_size=13px,
            look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"""
That field in a box with no border and no background, set to draw its text
`size` tall. `sizing` says how wide and how tall the box is.
"""
contact_field(v::ContactView, size, sizing...) = begin
  input = contact_input(v)
  input.color = colours.ink
  theme = component_theme(editor(v).zoom)
  # A size in points is a part of the theme's size
  input.font_size = (12 * num(size) / num(theme.size))pt
  with_theme(() -> Box(sizing..., input), theme)
end

"""
A part of a block of contacts that's kept between frames. `parent` is the part
that it's drawn in. So the mouse over a button of a row is over the row too,
and over the row's card.
"""
contact_part!(make, v::ContactView, key, parent) = begin
  node = get!(make, v.parts, key)
  node.parent === nothing && setfield!(node, :parent, parent)
  node
end

contact_card!(v::ContactView, k) = contact_part!(() -> ContactCard(of=v, k=k), v, (:card, k), v)
contact_words!(v::ContactView, k, i) = contact_part!(() -> ContactWords(of=v, k=k, i=i), v, (:words, k, i), contact_card!(v, k))
contact_row!(v::ContactView, k, i) = contact_part!(() -> ContactRow(of=v, k=k, i=i), v, (:row, k, i), contact_card!(v, k))
"The button of the block that's kept for `action`, with what it shows now"
contact_button!(v::ContactView, action, icon, tip, parent) = begin
  b = contact_part!(() -> ContactButton(of=v), v, (:button, action), parent)
  b.action, b.icon, b.tip = action, icon, tip
  b
end

reread!(v::ContactView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  v.data = Contacts.contacts(lines)
  # The line that was being changed can go, as when ⌘Z takes it back
  v.editing = v.waiting = nothing
  v
end

"True for contacts in a page that can't be changed, like an email. They take no changes."
locked(v::ContactView) = (b = editor(v).buf; readonly(b) || b.fixed)

"The contact at `k` of the block. A place after the last one has a contact with nothing in it: the one that a new name starts."
contact_of(v::ContactView, k::Int) = k in eachindex(v.data) ? v.data[k] : Contacts.Contact()

"How many cards the block shows: one for each contact, one for a block with none, and one more while a new contact gets its name"
contact_cards(v::ContactView) = max(1, length(v.data), v.editing === nothing ? 0 : v.editing[1])

"How many cards a row of the grid holds: as many as fit in the page's text at 300 px each, at the usual size of the text"
contact_columns(v::ContactView) = (e = editor(v); max(1, floor(Int, num(e.width + CONTACT_GAP * e.zoom) / num((CONTACT_LEAST + CONTACT_GAP) * e.zoom))))

"How wide a card is in the page: an equal share of the page's text for each column of the grid, and no wider than 420 px at the usual size of the text"
contact_wide(v::ContactView) = begin
  e = editor(v)
  n = contact_columns(v)
  min(CONTACT_WIDE * e.zoom, (e.width - CONTACT_GAP * e.zoom * (n - 1)) / n)
end

"""
Keep what the field holds: write it into the line that was being changed, as
the name, or as a new detail. A contact that's left with no lines goes out of
the block. It's true when that changed the block.
"""
settle!(v::ContactView) = begin
  v.editing === nothing && return false
  k, what = v.editing
  text = contact_input(v).text
  v.editing = nothing
  locked(v) && return false
  list = Contacts.contacts(v.lines)
  fresh = k > length(list)
  c = fresh ? Contacts.Contact() : list[k]
  changed = what === :name ? Contacts.rename!(c, text) : what isa Symbol ? Contacts.add!(c, what, text) : Contacts.set!(c, what, text)
  changed || return false
  fresh && Contacts.add!(list, c)
  isempty(c.lines) && Contacts.remove!(list, k)
  write_block!(v, CONTACT, Contacts.block_written(list, Contacts.shown_as(v.lines)))
  true
end

"""
Put the field in the place of words of contact `k`, with the words in it and
selected. `what` is the line of the contact, or `:name`, or the kind of a new
detail, which starts with nothing in it.
"""
change!(v::ContactView, k::Int, what) = begin
  locked(v) && return handled
  c = contact_of(v, k)
  words = what === :name ? Contacts.title(c) : what isa Symbol ? "" : what in eachindex(c.lines) ? c.lines[what].value : nothing
  words === nothing && return handled
  input = contact_input(v)
  input.text = words
  input.anchor, input.cursor, input.scroll = 0, length(words), 0px
  input.placeholder = what === :name ? "Name" : what isa Symbol ? first(CONTACT_MENU[findfirst(m -> last(m) == what, CONTACT_MENU)]) : ""
  v.editing, v.waiting = (k, what), nothing
  v.clicked = (0.0, nothing, 0.0, 0.0)
  # The press isn't a click on the page's text, so the text doesn't select when the mouse moves
  e = editor(v)
  e.clicked = (e.clicked[1], e.clicked[2], 0)
  focus(input)
  handled
end

"Note a click on `what`. True when it's the second of two clicks in one place."
contact_twice!(v::ContactView, what, w) = begin
  at, on, x, y = v.clicked
  mx, my = num(w.mouse[1]), num(w.mouse[2])
  v.clicked = (time(), what, mx, my)
  time() - at < CONTACT_WAIT && on == what && hypot(mx - x, my - y) < 4
end

"True when the block can open something now. A window that isn't on the screen opens nothing, unless a test put its own function in place of the browser."
contact_opens(v::ContactView) = on_screen(v) || BROWSER[] !== open_url

"Open what line `i` of contact `k` names: a new email, a call, the Maps app or the browser"
use_row!(v::ContactView, k, i) = begin
  c = contact_of(v, k)
  i in eachindex(c.lines) || return nothing
  to = Contacts.link(c.lines[i])
  to === nothing || !contact_opens(v) || BROWSER[](to)
  nothing
end

"Write contact `k` as a vCard file in a folder for temporary files, and open the file, so the Contacts app asks to add it"
keep_contact!(v::ContactView, k) = begin
  c = contact_of(v, k)
  (Contacts.isblank(c) || !contact_opens(v)) && return nothing
  path = joinpath(mktempdir(), Contacts.filename(c))
  write(path, Contacts.vcard(c))
  BROWSER[](path)
  nothing
end

"Do what a button of a card does"
contact_act!(v::ContactView, action, w) = begin
  kind = action[1]
  # What was being changed is kept first. A line that went with it leaves the others in new places.
  n = length(v.lines)
  settle!(v)
  length(v.lines) == n || kind in (:new, :pull, :form_add, :form_cancel) || return handled
  if kind == :copy
    c = contact_of(v, action[2])
    if action[3] in eachindex(c.lines)
      clipboard!(w, c.lines[action[3]].value)
      v.copied = (time(), action[2], action[3])
      redraw_in!(v, CONTACT_COPIED + 0.05)   # so that the button shows its own icon again
    end
  elseif kind == :more
    # The menu hangs under the button, which stays while the menu is open
    k = action[2]
    v.menu = k
    show_menu!(w, [first(m) for m in CONTACT_MENU], w.mouse[1], w.mouse[2], 150px, theme=menu_theme(), item_height=28px, lift=3.0,
               under=v.parts[(:button, action)], gap=4px,
               onselect=j -> (v.menu = 0; j in eachindex(CONTACT_MENU) && change!(v, k, last(CONTACT_MENU[j])); nothing))
  elseif kind == :keep
    keep_contact!(v, action[2])
  elseif kind == :delete
    # The contact goes out of the block, with the empty lines before it. ⌘Z brings it back.
    locked(v) && return handled
    list = Contacts.contacts(v.lines)
    action[2] in eachindex(list) || return handled
    Contacts.remove!(list, action[2])
    write_block!(v, CONTACT, Contacts.block_written(list, Contacts.shown_as(v.lines)))
    hide_tooltip!(w)
  elseif kind == :new
    contact_form_shown(v) ? contact_form_close!(v) : contact_form_open!(v)
  elseif kind == :pull
    contact_picking(v) ? contact_picker_close!(v) : contact_picker_open!(v, w)
  elseif kind == :form_add
    contact_form_add!(v)
  elseif kind == :form_cancel
    contact_form_close!(v)
  end
  handled
end

act!(v::ContactView, action, w) = contact_act!(v, action, w)

"""
What happens to a block of contacts in each frame, before the page is laid
out. A click somewhere else keeps what the field holds. A click on a row
that no second click followed opens what the row names.
"""
block_tick!(v::ContactView) = begin
  w = window_of(v)
  typing = w !== nothing && w.focus === contact_input(v)
  v.editing === nothing || typing || settle!(v)
  # The field went, as when ⌘Z took its line back, so the page has the keyboard again
  v.editing === nothing && typing && focus(editor(v))
  if v.waiting !== nothing && time() - v.waiting[1] >= CONTACT_WAIT
    _, k, i = v.waiting
    v.waiting = nothing
    use_row!(v, k, i)
  end
  v
end

# The keys that the field has no use for come here. Return keeps what's typed, and esc leaves the words as they were.
# In the form of a new contact, Return adds the contact, Esc closes the form, and Tab and ⇧Tab go from field to field.
onkey(v::ContactView, ev::KeyPress{Keys.enter}) = begin
  unmodified(ev) || return nothing
  contact_form_focused(v, ev.window) === nothing || return contact_form_add!(v)
  ev.window.focus === contact_input(v) ? (settle!(v); focus(editor(v)); handled) : nothing
end
onkey(v::ContactView, ev::KeyPress{Keys.escape}) = begin
  unmodified(ev) || return nothing
  contact_form_focused(v, ev.window) === nothing || return contact_form_close!(v)
  ev.window.focus === contact_input(v) ? (v.editing = nothing; focus(editor(v)); handled) : nothing
end
onkey(v::ContactView, ev::KeyPress{Keys.tab}) = begin
  kind = contact_form_focused(v, ev.window)
  (kind !== nothing && (unmodified(ev) || only_held(ev, Keys.shft))) || return nothing
  kinds = contact_form_kinds(v)
  k = something(findfirst(==(kind), kinds), 1)
  # The field that's left keeps no selection, and the next one has all its words selected
  left = ev.window.focus
  left isa TextInput && (left.anchor = left.cursor)
  to = contact_form_field(v, kinds[mod1(k + (only_held(ev, Keys.shft) ? -1 : 1), length(kinds))])
  to.anchor, to.cursor = 0, length(to.text)
  focus(to)
  handled
end

# Return, while the caret is on the block as a whole, starts on the name of its first contact
keyboard_part(v::ContactView) = locked(v) ? nothing : (v.editing === nothing && change!(v, 1, :name); contact_input(v))

describe(b::ContactButton) = begin
  ishovered(b) || (b.quiet = false)
  z = editor(b.of).zoom
  Box(fixed(20px * z), height(20px * z), radius(5px * z), Alignment.Center, name="Button", background(ishovered(b) ? colours.active : clear),
      Row(Alignment.Center, Icon(b.icon, size=13px * z, color=colours.dim)))
end

cursor(::ContactButton) = :hand
onmouse(b::ContactButton, ev::MouseMove) = begin
  (b.quiet || isempty(b.tip)) && return
  show_tooltip!(ev.window, tip_label(b.tip), b, placement=:bottom, gap=6px)
end
onkey(b::ContactButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::ContactButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  b.quiet = true
  hide_tooltip!(ev.window)
  contact_act!(b.of, b.action, ev.window)
end

"""
The key, for drawing, of the picture that a contact names, or "" while there's
none to show. A file is named from the page's folder, as a picture line names
one. A picture from the web is fetched in the background and kept, as the
picture of a link card is. An email asks a web site for nothing.
"""
contact_photo(e, src::AbstractString) = begin
  isempty(src) && return ""
  occursin(r"^https?://"i, src) && return Eml.isemail(e.buf.path) ? "" : card_picture(e, src)
  something(picture_key(abspath(docdir(e), expanduser(unescaped(src)))), "")
end

describe(f::ContactFace) = begin
  v = f.of
  e = editor(v)
  z = e.zoom
  c = contact_of(v, f.k)
  side = (f.small ? CONTACT_SMALL : CONTACT_FACE) * z
  part = f.small ? CONTACT_SMALL / CONTACT_FACE : 1.0   # the icons and the initials are as much smaller
  f.key = contact_photo(e, Contacts.photo(c))
  # With no photo: a building for a company, the initials of a person, and a head for a contact with no name yet
  letters = Contacts.initials(Contacts.title(c))
  mark = !isempty(f.key) ? () : Contacts.iscompany(c) ? (Icon("building", size=20px * z * part, color=colours.accent),) :
         isempty(letters) ? (Icon("person", size=22px * z * part, color=colours.faint),) :
         (label(letters, max(16px * part, 10px) * z, color=colours.accent, weight="Semibold"),)
  Box(fixed(side), height(side), radius(side / 2), Alignment.Center, name="Picture",
      background(isempty(letters) && !Contacts.iscompany(c) ? colours.hover : tint(colours.accent, 0.13)), Row(Alignment.Center, mark...))
end

# The photo fills the circle. What doesn't fit in a square is cut off at its sides, or at its top and bottom.
draw(ctx, size, ui::ConcreteRect, f::ContactFace) = begin
  isempty(f.key) && return
  source = try image_source(f.key) catch; return end
  w, h = Float64(source.width), Float64(source.height)
  side = min(w, h)
  side > 0 || return
  with_round_clip(ctx, ui.left, ui.top, ui.width, ui.height, ui.width / 2) do
    paint_picture(ctx, source.raw, ((w - side) / 2, (h - side) / 2, side, side), (num(ui.left), num(ui.top), num(ui.width), num(ui.height)))
  end
end

describe(t::ContactWords) = begin
  v = t.of
  z = editor(v).zoom
  c = contact_of(v, t.k)
  name = t.i === :name
  size, tall = name ? (15px * z, CONTACT_NAME * z) : (13px * z, CONTACT_LINE * z)
  if v.editing == (t.k, t.i)
    # The words are changed where they are, with no box round them. A field with words after it is as wide as what's typed.
    field = contact_input(v)
    typed = measure(Face(SANS, "", size, colours.ink, false), isempty(field.text) ? field.placeholder : field.text) + 4px * z
    wide = t.tight ? fixed(clamp(typed, 24px * z, max(24px * z, t.room))) : width(grow=grow)
    return contact_field(v, size, wide, height(tall))
  end
  words = name ? Contacts.title(c) : t.i in eachindex(c.lines) ? c.lines[t.i].value : ""
  face = Face(SANS, name ? "Semibold" : "", size, name ? colours.ink : colours.dim, false)
  # A contact with no name says where its name goes
  shown, colour = isempty(words) && name ? (on_paper(editor(v)) || locked(v) ? "" : "Name", colours.faint) : (shortened(face, words, t.room), face.color)
  Row(height(tall), Box(label(shown, size, color=colour, weight=face.style)))
end

cursor(t::ContactWords) = :arrow
# Two clicks change the words. A contact with no name takes its name at the first click. Any other click goes on to the page.
onkey(t::ContactWords, ev::KeyPress{Keys.mouse_left}) = begin
  v = t.of
  (only_held(v, Keys.opt) || locked(v) || v.editing == (t.k, t.i)) && return nothing
  twice = contact_twice!(v, (t.k, t.i), ev.window)
  settle!(v) && return nothing   # the click kept what was being changed, and the lines aren't where they were
  nameless = t.i === :name && isempty(Contacts.title(contact_of(v, t.k)))
  twice || nameless ? change!(v, t.k, t.i) : nothing
end

"The lines that the value of the detail `d` takes in a row with `room` for it. An address and a note wrap. Anything else is one line."
contact_lines(d::Contacts.Detail, face::Face, room) =
  d.kind in (:email, :web, :phone) || isempty(d.value) ? [d.value] : wrapped(face, d.value, num(room))

describe(r::ContactRow) = begin
  v, k = r.of, r.k
  e = editor(v)
  z = e.zoom
  c = contact_of(v, k)
  # A new detail that's being typed has no line yet
  d = r.i isa Symbol ? Contacts.Detail(r.i, "", "") : r.i in eachindex(c.lines) ? c.lines[r.i] : nothing
  d === nothing && return Box(height(0px))
  size, line, gap = 13px * z, CONTACT_LINE * z, 7px * z
  editing = v.editing == (k, r.i)
  to = Contacts.link(d)
  face = Face(SANS, "", size, to === nothing ? colours.ink : colours.accent, false)
  grey = Face(SANS, "", size, colours.dim, false)
  # The label of a row that has one is cut short before it takes more than a third of the row
  caption = shortened(grey, Contacts.caption(d), r.room / 3)
  room = r.room - 15px * z - gap - (isempty(caption) ? 0px : measure(grey, caption) + gap) - 20px * z - gap
  lines = contact_lines(d, face, room)
  cell(words, colour) = Row(height(line), Box(label(words, size, color=colour)))
  value = if editing
    # The words are changed where they are, with no box round them. The row stays as tall as it was.
    Column(width(grow=grow), Alignment.Start, contact_field(v, size, width(grow=grow), height(line)),
           (length(lines) > 1 ? (Box(height(line * (length(lines) - 1))),) : ())...)
  else
    Column(width(grow=grow), Alignment.Start, (cell(shortened(face, words, room), face.color) for words in lines)...)
  end
  over = ishovered(r) && !editing && !isempty(d.value) && !on_paper(e)
  done = v.copied[2:3] == (k, r.i) && time() - v.copied[1] < CONTACT_COPIED
  button = over || done ? (contact_button!(v, (:copy, k, r.i), done ? "check" : "copy", "Copy " * get(CONTACT_COPIES, d.kind, "this"), r),) : ()
  Row(width(grow=grow), Alignment.Start, child_gap=gap, name="Detail",
    Box(fixed(15px * z), height(line), Alignment.Center, Row(Alignment.Center, Icon(get(CONTACT_ICONS, d.kind, "tag"), size=13px * z, color=colours.dim))),
    (isempty(caption) ? () : (cell(caption, colours.dim),))...,
    value,
    Box(fixed(20px * z), height(line), Alignment.Center, button...))
end

cursor(r::ContactRow) = begin
  c = contact_of(r.of, r.k)
  r.i in eachindex(c.lines) && Contacts.link(c.lines[r.i]) !== nothing ? :hand : :arrow
end

# A click on a row opens what the row names, once it's known that no second click comes. Two clicks change
# the row's value. The click goes on to the page, which takes the keyboard back from the field.
onkey(r::ContactRow, ev::KeyPress{Keys.mouse_left}) = begin
  v = r.of
  (only_held(v, Keys.opt) || v.editing == (r.k, r.i)) && return nothing
  twice = contact_twice!(v, (r.k, r.i), ev.window)
  settle!(v) && return nothing   # the click kept what was being changed, and the lines aren't where they were
  c = contact_of(v, r.k)
  r.i in eachindex(c.lines) || return nothing
  # A page that can't be changed has no second click to wait for
  locked(v) && return use_row!(v, r.k, r.i)
  twice && return change!(v, r.k, r.i)
  if Contacts.link(c.lines[r.i]) !== nothing
    v.waiting = (time(), r.k, r.i)
    redraw_in!(v, CONTACT_WAIT + 0.02)
  end
  nothing
end

const CARD_BUTTONS = 64px   # the room at the top right of a card for its buttons, at the usual size of the text

"The buttons at the top right of `card`, which show while the mouse is `over` it"
card_buttons(card::ContactCard, over::Bool) = begin
  v, k = card.of, card.k
  z = editor(v).zoom
  c = contact_of(v, k)
  Row(fixed(CARD_BUTTONS * z), height(20px * z), child_gap=2px * z, justify=Alignment.End,
    (over && !locked(v) ? (contact_button!(v, (:more, k), "plus", "Add a detail", card),) : ())...,
    (over && !Contacts.isblank(c) ? (contact_button!(v, (:keep, k), "person-plus", "Add to Contacts", card),) : ())...,
    (over && !locked(v) && k in eachindex(v.data) ? (contact_button!(v, (:delete, k), "trash3", "Delete this card", card),) : ())...)
end

"The rows of the details of `card`, `inner` wide, with the one that's being typed at the end"
card_rows(card::ContactCard, inner) = begin
  v, k = card.of, card.k
  rows = Any[contact_row!(v, k, i) for i in Contacts.rows(contact_of(v, k))]
  # A new detail that's being typed is a row at the end
  v.editing !== nothing && v.editing[1] == k && v.editing[2] isa Symbol && v.editing[2] !== :name && push!(rows, contact_row!(v, k, v.editing[2]))
  foreach(r -> r.room = inner, rows)
  rows
end

"Under the details of `card`: the to-do items that name the contact, with a line over them"
card_jobs(card::ContactCard, inner) = begin
  v, k = card.of, card.k
  z = editor(v).zoom
  work = contact_work(v, k)
  isempty(work) && return ()
  (Box(height(6px * z)), Box(fixed(inner), height(1px), background(colours.line)), Box(height(4px * z)),
   [(r = contact_part!(() -> ContactWork(of=v, k=k, i=i), v, (:work_row, k, i), card); r.room = inner; r) for i in 1:min(length(work), WORK_ROWS)]...,
   (length(work) > WORK_ROWS ? (Row(fixed(inner), height(CONTACT_LINE * z), padding(0px, 0px, 0px, 25px * z), Alignment.Center,
                                  Box(label("and $(length(work) - WORK_ROWS) more", 11.5px * z, color=colours.faint)), Box(width(grow=grow))),) : ())...)
end

describe(card::ContactCard) = begin
  card.in_table && return describe_details(card)
  v, k = card.of, card.k
  e = editor(v)
  z = e.zoom
  c = contact_of(v, k)
  pad = CONTACT_PAD * z
  inner = contact_wide(v) - 2pad - 2px - CONTACT_FACE * z - pad   # how wide the column beside the picture is
  over = !on_paper(e) && (ishovered(card) || v.menu == k)
  # The buttons have their room at the top right, so the name isn't cut shorter when they show
  buttons = CARD_BUTTONS * z
  name = contact_words!(v, k, :name)
  name.room, name.tight = inner - buttons - 4px * z, false
  filler(node) = v.editing == (k, node.i) && !node.tight ? () : (Box(width(grow=grow)),)
  head = Row(width(grow=grow), height(CONTACT_NAME * z), justify=Alignment.Start, name, filler(name)..., card_buttons(card, over))
  # Under the name of a person: the role, a comma, the company
  role, firm = Contacts.under(c)
  grey = Face(SANS, "", 13px * z, colours.dim, false)
  both = role !== nothing && firm !== nothing
  comma = both ? measure(grey, ",") + 4px * z : 0px
  under = Any[]
  taken = 0px
  if role !== nothing
    t = contact_words!(v, k, role)
    # The company keeps half of the line at the least
    t.tight, t.room = both, both ? max(inner / 2, inner - comma - measure(grey, c.lines[firm].value)) : inner
    taken = min(measure(grey, c.lines[role].value), t.room)
    push!(under, t)
    both && push!(under, Row(height(CONTACT_LINE * z), Box(label(",", 13px * z, color=colours.dim))), Box(width(4px * z)))
  end
  if firm !== nothing
    t = contact_words!(v, k, firm)
    t.tight, t.room = false, inner - taken - comma
    push!(under, t)
  end
  tag = isempty(under) ? () : (Row(width(grow=grow), height(CONTACT_LINE * z), justify=Alignment.Start, under..., filler(under[end])...),)
  rows = card_rows(card, inner)
  jobs = card_jobs(card, inner)
  # A card with only a name, or a name and the line under it, has them level with the middle of the picture
  # A card is marked while the mouse is on its contact in another part of the page, like its pin on a map
  lit = !ishovered(card) && !isempty(Contacts.title(c)) && marked(v, Contacts.title(c))
  # Each card is as tall as the tallest card of its row in the grid
  Row(fixed(contact_wide(v)), height(grow=grow), isempty(rows) && isempty(jobs) ? Alignment.Center : Alignment.Start, padding(pad), child_gap=pad, radius(8px), border(1px, :solid, lit ? colours.accent : colours.line),
      background(lit ? mark_colour(colours.block) : colours.block), clip=true, name="Contact",
    contact_part!(() -> ContactFace(of=v, k=k), v, (:face, k), card),
    Column(width(grow=grow), Alignment.Start, head, tag..., (isempty(rows) ? () : (Box(height(5px * z)),))..., rows..., jobs...))
end

cursor(::ContactCard) = :arrow
cursor(::ContactView) = :arrow

describe(v::ContactView) = begin
  e = editor(v)
  z = e.zoom
  # The form of a new contact goes under the cards. A block with no contact shows only the form while it's open.
  form = contact_form_shown(v) ? (contact_form(v),) : ()
  n, gap = contact_columns(v), CONTACT_GAP * z
  if contacts_tabled(v) && !isempty(v.data)
    return Box(width(grow=grow), Alignment.Start,
      Column(width(grow=grow), Alignment.Start, child_gap=gap, name="Contacts", contact_table(v), (isempty(form) ? () : (Row(Alignment.Start, form...),))...))
  end
  # The form is a card of the grid, in the place of the card that it adds
  cards = Any[(isempty(v.data) && !isempty(form) ? () : ((c = contact_card!(v, k); c.in_table = false; c) for k in 1:contact_cards(v)))..., form...]
  # The cards fill the grid a row at a time, from the left
  grid = [Row(Alignment.Start, child_gap=gap, cards[i:min(i + n - 1, end)]...) for i in 1:n:length(cards)]
  Box(width(grow=grow), Alignment.Start,
    Column(Alignment.Start, child_gap=gap, name="Contacts", grid...))
end

# The buttons beside the block's top right corner: one opens the form of a new contact, and one the list of the Contacts app's contacts
corner_buttons(v::ContactView) = begin
  (locked(v) || on_paper(editor(v))) && return ()
  form, list = contact_form_shown(v), contact_picking(v)
  (corner_button!(v, :new, (:new,), icon="plus-lg", tip=form ? "Close the form" : "Add a card", on=form),
   corner_button!(v, :pull, (:pull,), icon="person-rolodex", tip="Add from Contacts", on=list))
end

# --- the levels of a block of contacts ----------------------------------------------------------
#
# A block of contacts has two levels: its lines, and the contacts. The
# contacts show in two ways, side by side on the ladder: a card for each, with
# each detail, or a table with a row for each and a column for each kind of
# detail. The cards are what a block shows until you choose the table, with
# the ladder beside the block, or with ⌘⌥E. The table
# writes `show: table` as the block's first line, so the page shows the
# table when it opens again. The cards take that line away.

const CONTACT_LEVELS = ("the contacts as lines of text", "the contacts")
const CONTACT_WAYS = ("a card for each contact", "a table of the contacts")

levels(::ContactView) = CONTACT_LEVELS

"True while the caret is in the lines of the block of `v`, so that the block shows as its lines"
contact_in_lines(v::ContactView) = begin
  b = editor(v).buf
  span = block_lines(b, CONTACT, v.n)
  span !== nothing && span[1] <= b.caret[1] <= span[2] && picked(b) != span
end

level(v::ContactView) = contact_in_lines(v) ? 1 : 2

level!(v::ContactView, i::Int) = begin
  e = editor(v)
  b = e.buf
  span = block_lines(b, CONTACT, v.n)
  span === nothing && return v
  s, t = span
  if i == 1
    # The block shows its lines, with the caret at the start of the first, as a click with ⌥ held puts it
    settle!(v)
    b.caret = b.anchor = (min(s + 1, t), 0)
  else
    # The caret leaves the block's lines and goes onto the block as a whole, so the block shows as what it makes
    s <= b.caret[1] <= t && (b.caret = b.anchor = (s, 0))
  end
  touch!(e)
  redraw_in!(v, 0)
  v
end

"""
True when the block of `v` shows a table of its contacts. Its first line says
so: `show: table`. A page that can't change shows the other way while it's
open, when the ladder asks.
"""
contacts_tabled(v::ContactView) = v.tabled === nothing ? Contacts.shown_as(v.lines) == :table : v.tabled

ways(::ContactView, i::Int) = i == 2 ? CONTACT_WAYS : ()
way(v::ContactView, i::Int) = i == 2 && contacts_tabled(v) ? 2 : 1

"""
Show the contacts of `v` in way `k`: the cards or the table. The table writes
`show: table` as the block's first line, and the cards take that line away,
so the page shows the same way when it opens again.
"""
way!(v::ContactView, i::Int, k::Int) = begin
  if i == 2 && (k == 2) != contacts_tabled(v)
    if locked(v)
      v.tabled = k == 2
    else
      settle!(v)
      lines = Contacts.block_written(Contacts.contacts(v.lines), k == 2 ? :table : :cards)
      # The empty line after `show: table` goes with it
      k == 2 || (lines = lines[something(findfirst(l -> !isempty(strip(l)), lines), length(lines) + 1):end])
      write_block!(v, CONTACT, lines)
    end
  end
  level!(v, i)
end

# --- the table of the contacts -------------------------------------------------------------------
#
# The table looks as every table of rows does: the sheets' font, the headings
# in a lighter colour with a line under them, and no line between columns. It
# has a column for each kind of detail that a contact in the block has, in the
# order that a card shows them. The name has the contact's small picture
# before it. Where a contact has two of a kind, like two emails, the column
# shows the first. The columns share the page's width as their words need it.
# When the page is too narrow, the last columns go.
#
# A click on a row opens it, as an accordion does: the contact's details show
# under it, as its card shows them, with the card's buttons. A click on a
# detail opens it, and two change it. A click on the row again closes it, and
# so does a click on another row, which opens that one.

const TABLE_KINDS = ((:name, "Name"), (:role, "Role"), (:company, "Company"), (:email, "Email"), (:phone, "Phone"),
                     (:address, "Address"), (:web, "Website"))
const TABLE_ROW = 30px      # how tall a row of the table is
const TABLE_WIDEST = 260px  # the widest a column's words make it, before the columns share the room that's left
const TABLE_TWIST = 10px    # how wide the arrow at the start of a row is, which points down while it's open

"How far the name of a row is from the start of its cell, at the zoom `z`: the arrow, the picture and the gaps after them"
name_lead(z) = (TABLE_TWIST + CONTACT_SMALL + 16px) * z

"A cell of the table of the contacts: the detail of kind `kind` of contact `k`, or its heading where `k` is 0"
@def mutable struct PeopleCell <: SemanticUI
  of::Any = nothing
  k::Int = 0
  kind::Symbol = :name
  wide::typeof(1px) = 0px
end

"A row of the table of the contacts, with the contact's details under it while it's open"
@def mutable struct PeopleRow <: SemanticUI
  of::Any = nothing
  k::Int = 0
  cells::Vector{Any} = Any[]
end

"The words in the cell of contact `k`'s detail of kind `kind`"
table_words(v::ContactView, k::Int, kind::Symbol) = begin
  c = contact_of(v, k)
  kind == :name && return Contacts.title(c)
  i = Contacts.place(c, kind)
  i === nothing ? "" : c.lines[i].value
end

"""
The columns of the table of `v`, as `(kind, heading, width)`: one for each kind
of detail that a contact has, as wide as the page shares out. The name is
always there. Where the page is too narrow, the last columns go.
"""
contact_columns_shown(v::ContactView) = begin
  e = editor(v)
  z = e.zoom
  plain, head = cell_face(), cell_face(true)
  room = e.width - 2px
  cols = Any[]
  for (kind, heading) in TABLE_KINDS
    words = [table_words(v, k, kind) for k in eachindex(v.data)]
    kind == :name || any(!isempty, words) || continue
    need = maximum((measure(plain, w) for w in words), init=0px)
    need = max(need + (kind == :name ? name_lead(z) : 0px), measure(head, heading))
    push!(cols, (kind, heading, min(need, TABLE_WIDEST * z) + 2CELL_PAD))
  end
  while length(cols) > 2 && sum(c[3] for c in cols) > room
    pop!(cols)
  end
  total = sum(c[3] for c in cols)
  # The columns share what's left of the page's width, or what they need over it, as their words need it
  [(kind, heading, floor(w * room / total)) for (kind, heading, w) in cols]
end

"The table of the contacts of `v`: its headings, and a row for each contact"
contact_table(v::ContactView) = begin
  cols = contact_columns_shown(v)
  v.opened in eachindex(v.data) || (v.opened = 0)
  cell!(k, (kind, _, w), parent) = (c = contact_part!(() -> PeopleCell(of=v, k=k, kind=kind), v, (:table_cell, k, kind), parent); c.wide = w; c)
  heads = Row(width(grow=grow), height(HEAD_H), Alignment.Start, border(1px, :solid, colours.line)[:bottom], name="Headings",
              (cell!(0, col, v) for col in cols)...)
  rows = map(eachindex(v.data)) do k
    r = contact_part!(() -> PeopleRow(of=v, k=k), v, (:table_row, k), v)
    # A click on a cell is the row's
    r.cells = Any[cell!(k, col, r) for col in cols]
    r
  end
  Column(width(grow=grow), Alignment.Start, radius(SHEET_ROUND), border(1px, :solid, colours.line), background(colours.float), clip=true,
         name="Table", heads, rows...)
end

describe(r::PeopleRow) = begin
  v, k = r.of, r.k
  z = editor(v).zoom
  open = v.opened == k
  line = Row(width(grow=grow), height(TABLE_ROW * z), Alignment.Start, name="Row",
             (!open && ishovered(r) ? (background(colours.hover),) : ())..., r.cells...)
  open || return line
  card = contact_card!(v, k)
  card.in_table = true
  # An open row and its details are one piece, in the colour of a card, with a line over it and under it.
  # The first row has the headings' line over it already, and the last has the table's edge under it.
  edge = border(1px, :solid, colours.line)
  Column(width(grow=grow), Alignment.Start, background(colours.block), name="Open row",
         (k > 1 ? (edge[:top],) : ())..., (k < length(v.data) ? (edge[:bottom],) : ())..., line, card)
end

cursor(::PeopleRow) = :hand
onkey(r::PeopleRow, ev::KeyPress{Keys.mouse_left}) = unmodified(ev) ? (click_starts!(r, ev); handled) : nothing
onkey(r::PeopleRow, ev::KeyRelease{Keys.mouse_left}) = click_ends!(r, ev) do
  open_row!(r.of, r.of.opened == r.k ? 0 : r.k)
end

"Open row `k` of the table of `v`, with the contact's details under it, and close the one that was open. 0 closes them all."
open_row!(v::ContactView, k::Int) = begin
  # What was being changed in the details is kept first
  settle!(v)
  v.menu = 0
  v.opened = k
  redraw_in!(v, 0)
  handled
end

describe(c::PeopleCell) = begin
  v = c.of
  z = editor(v).zoom
  room = max(c.wide - 2CELL_PAD, 8px)
  if c.k == 0
    heading = TABLE_KINDS[findfirst(x -> x[1] == c.kind, TABLE_KINDS)][2]
    face = cell_face(true)
    return Row(fixed(c.wide), height(HEAD_H), padding(CELL_PAD, 0px), Alignment.Center, clip=true, Box(cell_label(shortened(face, heading, room), face)))
  end
  face = cell_face()
  lead = ()
  if c.kind == :name
    twist = Box(fixed(TABLE_TWIST * z), Alignment.Center, Icon(v.opened == c.k ? "chevron-down" : "chevron-right", size=TABLE_TWIST * z, color=colours.faint))
    lead = (twist, contact_part!(() -> ContactFace(of=v, k=c.k, small=true), v, (:small_face, c.k), c))
    room -= name_lead(z)
  end
  Row(fixed(c.wide), height(TABLE_ROW * z), padding(CELL_PAD, 0px), child_gap=8px * z, Alignment.Center, clip=true,
      lead..., Box(cell_label(shortened(face, table_words(v, c.k, c.kind), max(room, 8px)), face)))
end

cursor(c::PeopleCell) = c.k > 0 ? :hand : :arrow

"""
The details of the contact of `card` under its open row of the table: the
rows that its card has, under the row's name, with the card's buttons at the
right.
"""
describe_details(card::ContactCard) = begin
  v, k = card.of, card.k
  e = editor(v)
  z = e.zoom
  over = !on_paper(e) && (ishovered(card) || v.menu == k)
  indent = CELL_PAD + name_lead(z)
  inner = e.width - 2px - indent - CELL_PAD - (CARD_BUTTONS + 8px) * z
  rows, jobs = card_rows(card, inner), card_jobs(card, inner)
  none = isempty(rows) && isempty(jobs) ? (Row(height(CONTACT_LINE * z), Alignment.Center, Box(label("No other details", 12px * z, color=colours.faint))),) : ()
  Row(width(grow=grow), Alignment.Start, padding(0px, CELL_PAD, 10px * z, indent), child_gap=8px * z, name="Details",
      Column(width(grow=grow), Alignment.Start, rows..., jobs..., none...), card_buttons(card, over))
end

# --- the form of a new contact ------------------------------------------------------------------
#
# The + beside the block's top right corner opens a form under the cards. It
# has a field for each detail that a card shows, with its name at its left, as
# a `form` block has. A chooser at its top says whether the contact is a
# person or a company. A company has no role and no company, so their fields
# go while it's picked. The round picture at the top shows the initials of the
# name as it's typed.

"The fields of the form of a new contact: the kind of detail that each one adds, what the form calls it, and what it says while it's empty"
const CONTACT_FORM = [(:name, "Name", ""), (:role, "Role", ""), (:company, "Company", ""), (:email, "Email", ""),
                      (:phone, "Phone", ""), (:address, "Address", ""), (:web, "Website", ""),
                      (:photo, "Photo", "A picture file, or a web address"), (:note, "Note", "")]

"The form of a new contact, under the cards of a block"
@def mutable struct ContactForm <: SemanticUI
  of::Any = nothing
  open::Bool = false
  tried::Bool = false   # Add was asked for while the name was empty, so the name's field says that it needs one
end

contact_form(v::ContactView) = block_part!(() -> ContactForm(of=v), v, :form)

"True while the form of a new contact shows in the block"
contact_form_shown(v::ContactView) = (f = get(v.parts, :form, nothing); f !== nothing && f.open && !locked(v))

"The text field of the form for the detail `kind`"
contact_form_field(v::ContactView, kind::Symbol) = block_part!(v, (:form_field, kind)) do
  TextInput(placeholder="", font_family=SANS, font_size=13px, look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text))
end

"The chooser at the top of the form, which says whether the new contact is a person or a company"
contact_form_kind(v::ContactView) = block_part!(() -> RadioGroup(labels=["Person", "Company"]), v, :form_kind)

"True when the new contact is a company"
contact_form_company(v::ContactView) = contact_form_kind(v).selected == 2

"The details that the form has a field for now: a company has no role and no company"
contact_form_kinds(v::ContactView) = [kind for (kind, _, _) in CONTACT_FORM if !(contact_form_company(v) && kind in (:role, :company))]

"The detail whose field of the form has the keyboard of the window `w`, or nothing"
contact_form_focused(v::ContactView, w) = begin
  (w === nothing || !contact_form_shown(v)) && return nothing
  for (kind, _, _) in CONTACT_FORM
    get(v.parts, (:form_field, kind), nothing) === w.focus && return kind
  end
  nothing
end

"Open the form of a new contact, with its fields empty and the keyboard in the name's field"
contact_form_open!(v::ContactView) = begin
  locked(v) && return handled
  settle!(v)
  v.editing = nothing
  f = contact_form(v)
  f.open, f.tried = true, false
  for (kind, _, _) in CONTACT_FORM
    input = contact_form_field(v, kind)
    input.text, input.anchor, input.cursor, input.scroll = "", 0, 0, 0px
  end
  g = contact_form_kind(v)
  g.selected, g.was, g.slid = 1, 0, 1.0
  # The press isn't a click on the page's text, so the text doesn't select when the mouse moves
  e = editor(v)
  e.clicked = (e.clicked[1], e.clicked[2], 0)
  focus(contact_form_field(v, :name))
  redraw_in!(v, 0)
  handled
end

"Close the form of a new contact, and give the page the keyboard when the form had it"
contact_form_close!(v::ContactView) = begin
  f = get(v.parts, :form, nothing)
  (f === nothing || !f.open) && return handled
  w = window_of(v)
  had = contact_form_focused(v, w) !== nothing
  f.open = false
  had && focus(editor(v))
  redraw_in!(v, 0)
  handled
end

"""
Add the contact that the form holds at the end of the block, and close the
form. A contact needs a name: with none, the name's field says so and keeps
the keyboard.
"""
contact_form_add!(v::ContactView) = begin
  contact_form_shown(v) || return handled
  f = contact_form(v)
  name = strip(contact_form_field(v, :name).text)
  if isempty(name)
    f.tried = true
    focus(contact_form_field(v, :name))
    return handled
  end
  c = Contacts.Contact()
  Contacts.rename!(c, name)
  contact_form_company(v) && Contacts.add!(c, :kind, "company")
  for kind in contact_form_kinds(v)
    kind == :name || Contacts.add!(c, kind, contact_form_field(v, kind).text)
  end
  contact_form_close!(v)
  add_contacts!(v, [c])
  focus(editor(v))
  handled
end

describe(f::ContactForm) = begin
  v = f.of
  e = editor(v)
  z = e.zoom
  w = window_of(v)
  theme = component_theme(z)
  size, tall, pad = 13px * z, 24px * z, CONTACT_PAD * z
  grey = Face(SANS, "", 12px * z, colours.dim, false)
  name = strip(contact_form_field(v, :name).text)
  company = contact_form_company(v)
  # The round picture, as a card has: the initials of the name as it's typed, a building for a company, or a head
  letters = Contacts.initials(name)
  side = CONTACT_FACE * z
  mark = company ? Icon("building", size=20px * z, color=colours.accent) :
         isempty(letters) ? Icon("person", size=22px * z, color=colours.faint) : label(letters, 16px * z, color=colours.accent, weight="Semibold")
  face = Box(fixed(side), height(side), radius(side / 2), Alignment.Center, name="Picture",
             background(isempty(letters) && !company ? colours.hover : tint(colours.accent, 0.13)), Row(Alignment.Center, mark))
  # Beside the picture: the title, then a row for the kind and for each detail, with its name at its left. The names are as wide as the widest.
  names = maximum(measure(grey, words) for (_, words, _) in CONTACT_FORM) + 4px * z
  row(words, part) = Row(width(grow=grow), child_gap=8px * z, Alignment.Center, name="Field",
                         Box(fixed(names), Alignment.Start, label(words, 12px * z, color=colours.dim)), part)
  chooser = with_theme(() -> Box(name="Kind", contact_form_kind(v)), component_theme(12 / 17 * z))
  fields = map(contact_form_kinds(v)) do kind
    words, hint = CONTACT_FORM[findfirst(x -> x[1] == kind, CONTACT_FORM)][2:3]
    input = contact_form_field(v, kind)
    input.color, input.placeholder = colours.ink, hint
    input.font_size = (12 * num(size) / num(theme.size))pt   # a size in points is a part of the theme's size
    typing = w !== nothing && w.focus === input
    wrong = kind == :name && f.tried && isempty(name)
    row(words, Row(width(grow=grow), height(tall), padding(7px * z, 0px), radius(5px * z), Alignment.Center, background(colours.bg),
                   border(1px, :solid, wrong ? CHECK_BAD : typing ? colours.accent : colours.line),
                 Box(width(grow=grow), height(grow=grow), input)))
  end
  # A contact needs a name: Add with none says so at the left of the buttons
  why = f.tried && isempty(name) ?
    (Icon("exclamation-circle", size=13px * z, color=CHECK_BAD),
     Box(width(grow=grow), Text("A contact needs a name.", size=12px * z, family=SANS, color=CHECK_BAD, wrap=WrapMode.words))) :
    (Box(width(grow=grow)),)
  foot = Row(width(grow=grow), child_gap=6px * z, Alignment.Center, why...,
    block_button!(v, :form_cancel, (:form_cancel,), words="Cancel", tip="Close the form  Esc"),
    block_button!(v, :form_add, (:form_add,), icon="plus-lg", words="Add", bold=true, off=isempty(name),
                  tip=isempty(name) ? "Type a name first" : "Add $(name) to the block  Return"))
  with_theme(theme) do
    Row(fixed(contact_wide(v)), height(grow=grow), Alignment.Start, padding(pad), child_gap=pad, radius(8px), border(1px, :solid, colours.line),
        background(colours.block), name="New contact",
      face,
      Column(width(grow=grow), Alignment.Start, child_gap=5px * z,
        Row(width(grow=grow), height(CONTACT_NAME * z), Alignment.Center, Box(label(company ? "New company" : "New contact", 15px * z, weight="Semibold"))),
        row("Kind", chooser), fields..., Box(height(1px)), foot))
  end
end

cursor(::ContactForm) = :arrow
# A click in the form, but not on a field or a button, does nothing to the page
onkey(::ContactForm, ::KeyPress{Keys.mouse_left}) = handled

# --- contacts from the Contacts app -------------------------------------------------------------
#
# The other button beside the block's corner opens a list of the Contacts
# app's contacts under it, with a field at its top that searches them by
# their name, their company and their email. ↓ and ↑ pick a row, and Return
# or a click adds its contact at the end of the block. Esc, a click outside
# the list, and a second click on the button close it. address_book.jl reads
# the contacts.

const PICK_KEY = :contact_picker   # the popup of the list
const PICK_ROWS = 9                # how many rows the list shows before it scrolls
const PICK_MOST = 60               # the most rows that it has
const PICK_WIDE = 340px

"The list of the Contacts app's contacts, which floats under the button that opened it"
@def mutable struct ContactPicker <: SemanticUI
  of::Any = nothing                                       # the block
  people::Vector{Contacts.Contact} = Contacts.Contact[]   # every contact of the Contacts app
  problem::String = ""                                    # why it has none, when the Contacts app's files couldn't be read
  rows::Vector{Int} = Int[]                               # the contacts that the words in the field find, by their place in `people`
  typed::Union{Nothing,String} = nothing                  # the words that `rows` were found for
  pick::Int = 1                                           # the row that Return adds
  shown::Int = 0                                          # the row that the list last scrolled to
  side::Symbol = :bottom                                  # the side of the button that it's on
  parts::Dict{Any,Any} = Dict{Any,Any}()                  # its field, its scroll and its rows
end

"A row of that list: one contact"
@def mutable struct ContactPickRow <: SemanticUI
  of::Any = nothing
  k::Int = 0
end

"The list of the block `v`. It's a node of its own, not one of the block's parts, so a key or a click that it doesn't use goes nowhere."
contact_picker(v::ContactView) = get!(() -> ContactPicker(of=v), v.parts, :picker)

"The field at the top of the list"
contact_picker_field(p::ContactPicker) = get!(p.parts, :field) do
  f = own!(p, TextInput(placeholder="Search Contacts", font_family=SANS, font_size=13px,
                        look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text)))
  f.color, f.placeholder_color = colours.ink, colours.faint
  f
end

"True while the list of the block `v` shows"
contact_picking(v::ContactView) = (w = window_of(v); w !== nothing && haskey(v.parts, :picker) && any(q -> q.key == PICK_KEY && q.content === v.parts[:picker], popups(w)))

"True when the block has a contact with the name of `c` already"
contact_here(v::ContactView, c::Contacts.Contact) = (name = lowercase(Contacts.title(c)); any(d -> lowercase(Contacts.title(d)) == name, v.data))

"""
Open the list of the Contacts app's contacts under the button `:pull` of the
block, with the keyboard in its field. It reads the contacts now. When it
can't, the list says why.
"""
contact_picker_open!(v::ContactView, w) = begin
  locked(v) && return handled
  settle!(v)
  p = contact_picker(v)
  p.problem = ""
  p.people = try
    Book.people()
  catch err
    p.problem = err isa Book.NoAccess ? err.why : "Ladder couldn't read the Contacts app's files: " * sprint(showerror, err)
    Contacts.Contact[]
  end
  isempty(p.people) && isempty(p.problem) && (p.problem = "The Contacts app has no contacts on this Mac.")
  field = contact_picker_field(p)
  field.text, field.anchor, field.cursor, field.scroll = "", 0, 0, 0px
  p.typed, p.pick, p.shown = nothing, 1, 0
  button = corner_button!(v, :pull, (:pull,), icon="person-rolodex", tip="Add from Contacts", on=true)
  r = rect(button)
  popup!(w, p, anchor=r === nothing ? button.rect : button, placement=:below_end, gap=8px, width=PICK_WIDE, key=PICK_KEY,
         theme=component_theme(), onclose=() -> left_picker!(v))
  focus(field)
  redraw_in!(v, 0)   # the button stays lit while the list shows
  handled
end

"Give the keyboard back to the page when the field of the list, which has gone, has it"
left_picker!(v::ContactView) = begin
  w = window_of(v)
  p = get(v.parts, :picker, nothing)
  w === nothing || p === nothing || w.focus !== get(p.parts, :field, nothing) || focus(editor(v))
  nothing
end

"Close the list of the Contacts app's contacts"
contact_picker_close!(v::ContactView) = begin
  w = window_of(v)
  w === nothing || close_popup!(w, PICK_KEY)
  left_picker!(v)
  redraw_in!(v, 0)
  handled
end

"""
Find the contacts that the words in the field of `p` name, the best first. With
no words, it's every contact, by name. The list has `PICK_MOST` rows at most.
"""
contact_picker_rows!(p::ContactPicker) = begin
  typed = String(strip(contact_picker_field(p).text))
  typed == p.typed && return p.rows
  p.typed = typed
  if isempty(typed)
    p.rows = collect(1:min(length(p.people), PICK_MOST))
  else
    found = Tuple{Int,Int}[]
    query = fuzzy_query(typed)
    for (k, c) in enumerate(p.people)
      emails = [d.value for d in c.lines if d.kind == :email]
      m = fuzzy_match(join([Contacts.title(c); Contacts.said(c, :company); emails], " "), query)
      m === nothing || push!(found, (m[1], k))
    end
    sort!(found, by=x -> (-x[1], x[2]))
    p.rows = [k for (_, k) in found[1:min(end, PICK_MOST)]]
  end
  p.pick, p.shown = isempty(p.rows) ? 0 : 1, 0
  p.rows
end

"Add the contact of row `r` of the list at the end of the block, and close the list. One that's in the block already isn't added again."
contact_pick!(p::ContactPicker, r::Int) = begin
  v = p.of
  r in eachindex(p.rows) || return handled
  c = p.people[p.rows[r]]
  contact_here(v, c) && return handled
  contact_picker_close!(v)
  add_contacts!(v, [deepcopy(c)])
  focus(editor(v))
  handled
end

describe(p::ContactPicker) = begin
  v = p.of
  field = contact_picker_field(p)
  top = Row(width(grow=grow), height(grow=grow), child_gap=6px, Alignment.Center,
    Icon("search", size=12px, color=found_colours().dim), Box(width(grow=grow), height(grow=grow), field))
  if !isempty(p.problem)
    c = found_colours()
    words = Row(width(grow=grow), padding(8px, 6px), child_gap=8px, Alignment.Start,
      Icon("exclamation-circle", size=13px, color=c.dim),
      Box(width(grow=grow), Text(p.problem, size=12px, family=SANS, color=c.dim, wrap=WrapMode.words)))
    return float_list(nothing, words, name="Contacts")
  end
  rows = contact_picker_rows!(p)
  n, high = length(rows), FLOAT_ROW
  n == 0 && return float_list(top, float_none("No contact has those letters"), name="Contacts")
  scroll = get!(() -> own!(p, Scroll(width(grow=grow))), p.parts, :scroll)
  # Half a row at the bottom says that the list goes on
  scroll.height = height(n <= PICK_ROWS ? n * high : PICK_ROWS * high - high / 2)
  p.shown == p.pick || (p.shown = p.pick; p.pick > 0 && scroll_into_view!(scroll, high * (p.pick - 1), high * p.pick))
  list = reuse!(scroll, Column(width(grow=grow), Alignment.Start, [get!(() -> own!(p, ContactPickRow(of=p, k=k)), p.parts, (:row, k)) for k in 1:n]...))
  more = isempty(p.typed) && length(p.people) > n ?
    (Box(width(grow=grow), height(1px), background(found_colours().rule)), float_none("$n of $(length(p.people)) contacts. Type to find the others.")) : ()
  float_list(top, Column(width(grow=grow), Alignment.Start, list, more...), name="Contacts")
end

describe(r::ContactPickRow) = begin
  p = r.of
  r.k in eachindex(p.rows) || return Box(height(0px))
  c = p.people[p.rows[r.k]]
  here = contact_here(p.of, c)
  # What's beside the name: the role and the company of a person, or the first email
  emails = [d.value for d in c.lines if d.kind == :email]
  beside = !isempty(Contacts.tagline(c)) ? Contacts.tagline(c) : isempty(emails) ? "" : emails[1]
  name = Contacts.title(c)
  room = PICK_WIDE - 70px - measure(Face(SANS, "", 13px, colours.ink, false), name) - (here ? 70px : 0px)
  short = room < 40px || isempty(beside) ? "" : elide(beside, 12px, room)
  mark = here ? (Box(label("In the block", 12px, color=found_colours().dim)),) : ()
  float_row(name, short, picked=p.pick == r.k, icon=Contacts.iscompany(c) ? "building" : "person", after=mark)
end

cursor(r::ContactPickRow) = (p = r.of; r.k in eachindex(p.rows) && contact_here(p.of, p.people[p.rows[r.k]]) ? :arrow : :hand)
onmouse(r::ContactPickRow, ::MouseMove) = (p = r.of; p.pick = p.shown = r.k; handled)
onkey(r::ContactPickRow, ::KeyPress{Keys.mouse_left}) = contact_pick!(r.of, r.k)

placed!(p::ContactPicker, side) = (p.side = side; nothing)
draw(ctx, size, ui::ConcreteRect, p::ContactPicker) = (b = get(p.of.parts, (:corner, :pull), nothing); caret(ctx, ui, p.side, b === nothing ? nothing : rect(b)))

# The list sees a key before its field does. The arrows pick a row, Return adds its contact, and Esc closes the list.
onkey(p::ContactPicker, ev::KeyPress{Keys.down}) = unmodified(ev) ? (isempty(p.rows) || (p.pick = min(p.pick + 1, length(p.rows))); handled) : nothing
onkey(p::ContactPicker, ev::KeyPress{Keys.up}) = unmodified(ev) ? (isempty(p.rows) || (p.pick = max(p.pick - 1, 1)); handled) : nothing
onkey(p::ContactPicker, ev::KeyPress{Keys.enter}) = unmodified(ev) ? contact_pick!(p, p.pick) : nothing
onkey(p::ContactPicker, ev::KeyPress{Keys.escape}) = unmodified(ev) ? contact_picker_close!(p.of) : nothing
onkey(::ContactPicker, ::KeyPress{Keys.mouse_left}) = handled
onmouse(::ContactPicker, ::MouseMove) = handled

"The contacts of the block as HTML: a card for each one, with the class names of the h-card microformat"
contact_html(e, v::ContactView) = Contacts.cards(v.data)

BLOCKS[CONTACT] = ContactView
block_name(::Type{ContactView}) = "Contact"
block_icon(::Type{ContactView}) = "person-vcard"
block_insert(::Type{ContactView}) = ("Contact", ["```$CONTACT", "", "```"], (2, 0))
block_html(e, v::ContactView) = contact_html(e, v)
block_places(::Type{ContactView}, lines) = begin
  out = @NamedTuple{name::String, place::String, line::Int}[]
  # A first line like `show: table` is before the first contact
  at = length(lines) - length(Contacts.contact_lines(lines))
  for c in Contacts.contacts(lines)
    at += c.before
    k = Contacts.place(c, :address)
    k === nothing || push!(out, (name=Contacts.title(c), place=c.lines[k].value, line=at + k))
    at += length(c.lines)
  end
  out
end

# --- contacts from a vCard ---------------------------------------------------------------------
#
# The Contacts app writes a contact as a vCard: a .vcf file, or text that
# starts with BEGIN:VCARD. contact.jl reads one. A vCard file that's dropped
# on the page, or pasted, goes in as a block of its contacts.

"The contacts that the file at `path` holds, when it's a vCard file. Any other file has none, and so has one that can't be read."
file_contacts(path::AbstractString) = begin
  (isfile(path) && lowercase(splitext(path)[2]) in (".vcf", ".vcard")) || return Contacts.Contact[]
  try Contacts.from_vcard(read(path, String)) catch; Contacts.Contact[] end
end

"The contacts of the vCard files among `paths`, and the paths that are left"
split_contacts(paths) = begin
  list = Contacts.Contact[]
  rest = filter(paths) do p
    found = file_contacts(p)
    foreach(c -> Contacts.add!(list, c), found)
    isempty(found)
  end
  (list, rest)
end

"The block of contacts under the mouse, or nothing. Only a block that the page shows now is where it was last drawn."
contacts_at(e, w) = begin
  x, y = w.mouse
  for it in view(e.layout, intersect(e.shown, eachindex(e.layout)))
    node = it.content isa Live ? it.content.node : nothing
    node isa ContactView || continue
    r = rect(node)
    r !== nothing && r.left <= x < r.left + r.width && r.top <= y < r.top + r.height && return node
  end
  nothing
end

"Add `list` to the contacts of the block, each one after an empty line. It's true when the block took them."
add_contacts!(v::ContactView, list) = begin
  (isempty(list) || locked(v)) && return false
  settle!(v)
  all = Contacts.contacts(v.lines)
  foreach(c -> Contacts.add!(all, c), list)
  write_block!(v, CONTACT, Contacts.block_written(all, Contacts.shown_as(v.lines)))
  true
end

"""
Put the contacts of `list` into the text at `at`, and give the place for the
caret. In a block of contacts, they join the block. Anywhere else, they go in
as a new block under the block that `at` is in, as a picture that's dropped
does, and the caret goes to an empty line under it.
"""
put_contacts!(e, list, at::Pos) = begin
  b = e.buf
  (isempty(list) || readonly(b) || b.fixed) && return at
  ks = kinds(b)
  if ks[at[1]].kind in (Kind.fence, Kind.code)
    s, t = codeblock(b, at[1])
    if ks[s].lang == CONTACT && t > s && ks[t].kind == Kind.fence && ks[t].level == 1
      old = b.lines[s+1:t-1]
      all = Contacts.contacts(old)
      foreach(c -> Contacts.add!(all, c), list)
      edit!(b, line_end(b, s), line_end(b, t - 1), "\n" * join(Contacts.block_written(all, Contacts.shown_as(old)), "\n"))
      return (s, 0)
    end
  end
  under = block_end(b, at[1])
  empty = isempty(strip(b.lines[under]))
  block = ["```$CONTACT"; Contacts.written(collect(Contacts.Contact, list)); "```"]
  # An empty line goes under the block, for the caret, unless the page has one there
  spare = under < length(b.lines) && isempty(strip(b.lines[under+1]))
  edit!(b, empty ? (under, 0) : line_end(b, under), line_end(b, under), (empty ? "" : "\n\n") * join(block, "\n") * (spare ? "" : "\n"))
  (under + (empty ? 0 : 2) + length(block), 0)
end

"Put the contacts of `list` in the page at the caret, in place of what's selected, as ⌘V does with a contact that was copied"
paste_contacts!(e, list) = begin
  b = e.buf
  selecting(b) && type!(e, "")
  b.caret = b.anchor = put_contacts!(e, list, settle(b, b.caret))
  focus(e)
  touch!(e)
end

"""
The contacts that ⌘V pastes, or none: the clipboard holds the text of a
vCard, or a contact that was copied in the Contacts app. In a code block of
another language, a vCard is pasted as its text.
"""
copied_contacts(e, text::AbstractString) = begin
  b = e.buf
  b.view == :markdown || return Contacts.Contact[]   # a file of code has no blocks
  k = kinds(b)[b.caret[1]]
  k.kind == Kind.code && kinds(b)[codeblock(b, b.caret[1])[1]].lang != CONTACT && return Contacts.Contact[]
  card = Contacts.isvcard(text) ? text : Sys.isapple() ? Pasteboard.vcard() : ""
  try Contacts.from_vcard(card) catch; Contacts.Contact[] end
end

# --- the work that names a contact --------------------------------------------------------------
#
# Under the details of a contact, its card lists the to-do items that name
# the contact and aren't ticked yet: the items of this page, and of every
# page of this page's folder and of the folders in it. A person is named by
# the whole name, or by the first name alone. A click on an item goes to its
# line, in its own page. The mouse on an item marks it in the other parts of
# the page that show it: see "one thing in many parts of the page".
#
# The card reads the pages as a `find` block does, with `folder_pages` and
# `page_text`, so a page is read again only when it changes. A page that
# can't be changed, like an email, lists none.

const WORK_ROWS = 4   # the most items that a card lists. Under them, a line says how many more there are.
push!(BLOCK_ICONS, "square")

"A row under the details of a contact: a to-do item that names the contact"
@def mutable struct ContactWork <: SemanticUI
  of::Any = nothing
  k::Int = 0        # the contact
  i::Int = 0        # the item's place among the contact's items
  room::px = 0px    # how wide the row is
end

"The words that name the contact `c` in a line of text: its whole name, and for a person the first name too, when it has three letters or more"
contact_names(c::Contacts.Contact) = begin
  title = String(strip(Contacts.title(c)))
  isempty(title) && return String[]
  first_name = String(first(split(title)))
  !Contacts.iscompany(c) && first_name != title && length(first_name) >= 3 ? [title, first_name] : [title]
end

"True when `text` has one of `names` in it as whole words. Capital letters make no difference."
names_one(text::AbstractString, names) = begin
  low = lowercase(text)
  any(names) do name
    n = lowercase(name)
    at = findfirst(n, low)
    while at !== nothing
      before = first(at) == firstindex(low) ? ' ' : low[prevind(low, first(at))]
      after = last(at) == lastindex(low) ? ' ' : low[nextind(low, last(at))]
      (isletter(before) || isdigit(before) || isletter(after) || isdigit(after)) || return true
      at = findnext(n, low, nextind(low, first(at)))
    end
    false
  end
end

"""
The to-do items that name contact `k` of the block and aren't ticked, in
every page of this page's folder and of the folders in it. They're found
again when a page changes in Ladder, and when the folder is read again.
"""
contact_work(v::ContactView, k::Int) = begin
  e = editor(v)
  names = contact_names(contact_of(v, k))
  folder = docdir(e)
  (isempty(names) || locked(v) || !isdir(folder)) && return Searches.Match[]
  listed = folder_pages(folder)
  key = (names, hash([b.version for b in values(e.buffers)]), listed.read)
  kept = get(e.flows, (:contact_work, objectid(v), k), nothing)
  kept !== nothing && kept[1] == key && return kept[2]
  pages = get!(() -> Dict{String,Any}(), e.flows, :contact_todos)   # the open items of each page, for every card of the window
  every = Searches.Query(:todo, String[], "", String[])
  out = Searches.Match[]
  for (path, at) in listed.pages
    lines, ks, mark = page_text(e, path, at)
    had = get(pages, path, nothing)
    items = had !== nothing && had[1] == mark ? had[2] : (pages[path] = (mark, Searches.matches(every, path, lines, ks)))[2]
    append!(out, (m for m in items if m.kind == :todo && names_one(m.text, names)))
  end
  e.flows[(:contact_work, objectid(v), k)] = (key, out)
  out
end

"The to-do item that the row `r` shows, or nothing when the contact has it no more"
work_of(r::ContactWork) = (found = contact_work(r.of, r.k); r.i in eachindex(found) ? found[r.i] : nothing)

describe(r::ContactWork) = begin
  v = r.of
  e = editor(v)
  z = e.zoom
  m = work_of(r)
  m === nothing && return Box(height(0px))
  # An item of another page says which page it's in
  page = m.path == e.buf.path ? "" : splitext(relpath(m.path, docdir(e)))[1]
  grey = Face(SANS, "", 11.5px * z, colours.faint, false)
  tail = isempty(page) ? 0px : min(measure(grey, page), r.room * 0.4) + 8px * z
  Row(fixed(r.room), height(CONTACT_LINE * z), child_gap=7px * z, Alignment.Center, radius(4px), clip=true, name="Item",
      background(ishovered(r) ? colours.hover : clear),
    Box(fixed(18px * z), Alignment.Center, Icon("square", size=12px * z, color=colours.dim)),
    Box(label(elide(m.text, 13px * z, r.room - 25px * z - tail), 13px * z, color=colours.ink)), Box(width(grow=grow)),
    (isempty(page) ? () : (Box(label(elide(page, 11.5px * z, tail - 8px * z), 11.5px * z, color=colours.faint)),))...)
end

cursor(::ContactWork) = :hand
onkey(r::ContactWork, ::KeyPress{Keys.mouse_left}) = (m = work_of(r); m === nothing ? handled : visit!(editor(r.of), m.path, m))
