# Tests for the `contact` block of main.jl: a card for a person or a company.
# Run them with `julia -O0 --project=. test/contact_view_test.jl`. They click
# and type in windows that aren't on the screen. A function of the test takes
# the place of the browser, so nothing opens. Another takes the place of the
# web, and the Mac's clipboard is left as it is. Set `LADDER_SHOTS` to a
# folder, and they save pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype onfiledrop
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc sel nsstring
@use GeometryBasics: Vec2
@use "./drive" drive middle
const C = K.Contacts
@use "../blocks/address_book" => Book
@use SQLite
@use SQLite: DBInterface

# What the block opens goes here, and nowhere else
const opened = String[]
const opened_at = Ref(0.0)   # when the last thing was opened
K.BROWSER[] = to -> (push!(opened, to); opened_at[] = time(); nothing)
# ⌘V reads a clipboard that only this test uses
const board = K.Pasteboard.private_board()
K.Pasteboard.other[] = board

const dir = mktempdir()
const page = joinpath(dir, "people.md")
# The pretend web, for a photo that has a web address: what it has at each address, the addresses
# that were asked for, and whether it has answered yet. What comes from it is kept in the test's own folder.
K.MEDIA_CACHE[] = joinpath(dir, "cache")
const web = Dict{String,Vector{UInt8}}()
const asked = String[]
const arrived = Ref(false)
K.Cards.getter[] = (url, file, most) -> begin
  push!(asked, url)
  haskey(web, url) && write(file, first(web[url], most))
  () -> arrived[]
end
# A picture for the photo of a contact. It's wider than it's tall, and its middle is blue.
save_scene(joinpath(dir, "ada.png"), K.Row(K.width(120px), K.height(80px), K.Box(K.width(40px), K.height(80px), K.background(K.colorant"rgb(200,90,60)")),
                                           K.Box(K.width(40px), K.height(80px), K.background(K.colorant"rgb(60,120,200)")),
                                           K.Box(K.width(40px), K.height(80px), K.background(K.colorant"rgb(200,90,60)"))), (120px, 80px))
write(page, """
# People

```contact
Ada Lovelace
role: Engineer
company: Analytical Engines
email: ada@example.com
mobile: 0400 123 456
address: 12 Example St, Sydney NSW 2000
web: example.com
note: Met at the 2026 conference.
ABN: 12 345 678 901
```

Some words between.

```contact
Analytical Engines
kind: company
email: hello@example.com

Charles Babbage
photo: ada.png
phone: (02) 9000 0000
```

```contact
```

The end.
""")

const e = K.build_editor(page)
e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
const w = Window(e, size=(1000px, 1100px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w)
frames()
view(n=1, e=e) = e.nodes[(:block, K.CONTACT, e.buf.path, n)]

"Two clicks in one place, one soon after the other"
twice(place, w=w) = (drive(w).click(place); drive(w).click(place))
"Wait until a click on a row is known to have no second click, and draw"
wait() = (sleep(K.CONTACT_WAIT + 0.1); frames())
"The lines of the `n`th block of contacts of the page that `e` shows"
block(n=1, e=e) = (s = K.block_lines(e.buf, K.CONTACT, n); e.buf.lines[s[1]+1:s[2]-1])
"Where the name of contact `k` starts in its row of the table of `v`"
words_left(v, k) = (c = rect(part(v, :table_cell, k, :name)); c.left + K.CELL_PAD + K.name_lead(1.0))
"A part of a block, and where it was last drawn"
part(v, key...) = v.parts[key]
spot(v, key...) = middle(rect(part(v, key...)))
"True when a part of a block was drawn in the last frame"
shows(v, key...) = haskey(v.parts, key) && rect(v.parts[key]) !== nothing
"Every piece of text that a node shows"
texts(node, out=String[]) = begin
  node isa K.Text ? push!(out, node.content) : node isa K.SemanticUI ? texts(K.describe(node), out) :
  node isa K.GeometricUI && foreach(n -> texts(n, out), node.children)
  out
end
"Where the first words that were drawn in `r` are: the left, the top, how wide and how tall. With `words`, the first ones that say that."
words_at(r, words=nothing) = begin
  r isa K.ConcreteText && (words === nothing || r.from.content == words) && return round.(K.num.((r.left, r.top, r.width, r.height)), digits=1)
  r isa K.ConcreteRect || return nothing
  for child in r.children
    found = words_at(child, words)
    found === nothing || return found
  end
  nothing
end
"The line of the first contact of the block that starts with `words`"
line(v, words, k=1) = findfirst(d -> startswith(d.text, words), v.data[k].lines)
menu() = any(p -> p.key == :menu, popups(w))
tip() = any(p -> p.key == :tooltip, popups(w))

@testset "the block shows a card for each contact" begin
  v, u, n = view(1), view(2), view(3)
  @test length(v.data) == 1 && length(u.data) == 2 && isempty(n.data)
  said = texts(v)
  @test all(t -> t in said, ["Ada Lovelace", "Engineer", ",", "Analytical Engines", "ada@example.com", "mobile", "0400 123 456",
                             "12 Example St, Sydney NSW 2000", "example.com", "Met at the 2026 conference.", "ABN", "12 345 678 901", "AL"])
  # The cards are in a grid. This page has room for two to a row, so a card is half of the text less the gap.
  # Each part of a card is inside it.
  card = rect(part(v, :card, 1))
  @test K.contact_columns(v) == 2 && card.width ≈ (e.width - K.CONTACT_GAP) / 2 && card.width <= 420px && card.left ≈ rect(v).left
  for key in keys(v.parts)
    r = rect(v.parts[key])
    (r === nothing || key == :edit) && continue
    @test card.left <= r.left && r.left + r.width <= card.left + card.width + 0.5px
  end
  # The round picture is at the left, and the name is beside it
  face, name = rect(part(v, :face, 1)), rect(part(v, :words, 1, :name))
  @test face.width ≈ 44px && face.height ≈ 44px && name.left > face.left + face.width && name.top < face.top + face.height
  # A company has a building for its picture, and no line under its name. Its kind is no row.
  @test "Analytical Engines" in texts(u) && !("kind" in texts(u)) && !("company" in texts(u)) && C.iscompany(u.data[1])
  # The second card is beside the first, and the two are as tall as each other
  one, two = rect(part(u, :card, 1)), rect(part(u, :card, 2))
  @test two.top ≈ one.top && two.left ≈ one.left + one.width + K.CONTACT_GAP && two.height ≈ one.height
  # A contact with a photo shows it, and has no initials
  @test !isempty(part(u, :face, 2).key) && !("CB" in texts(u)) && isempty(part(u, :face, 1).key)
  # A block with nothing in it shows a card with a place for a name
  @test "Name" in texts(n) && shows(n, :card, 1)
  @test any(en -> en.title == "Contact", K.outline(e.buf)) && any(x -> x isa Tuple && x[1] == "Contact", K.INSERTS)
  @test K.Searches.block_kind(K.CONTACT) == :contact
  @test !K.dirty(e.buf) && isempty(opened)
  shot("contact.png")
end

@testset "a click on a row uses it" begin
  v = view()
  for (words, to) in [("email", "mailto:ada@example.com"), ("mobile", "tel:0400123456"),
                      ("address", "maps://?q=12%20Example%20St%2C%20Sydney%20NSW%202000"), ("web", "https://example.com")]
    row = part(v, :row, 1, line(v, words))
    at(middle(rect(row)))
    @test K.cursor(row) == :hand
    # It waits to know that no second click comes. No frame is drawn between the press and these tests,
    # so they don't depend on how fast a frame is: the first one in a test run can take more than the wait.
    press(middle(rect(row)))
    @test isempty(opened) && v.waiting !== nothing
    pressed = v.waiting[1]
    release(); wait()
    @test opened == [to] && opened_at[] - pressed >= K.CONTACT_WAIT
    empty!(opened)
  end
  # A note and a line with another label open nothing
  for words in ("note", "ABN")
    row = part(v, :row, 1, line(v, words))
    @test K.cursor(row) == :arrow
    click(middle(rect(row))); wait()
  end
  @test isempty(opened) && !K.dirty(e.buf) && w.focus === e
end

@testset "the button of a row copies its value" begin
  v = view()
  i = line(v, "email")
  @test !shows(v, :button, (:copy, 1, i))
  at(spot(v, :row, 1, i)); frames()
  @test shows(v, :button, (:copy, 1, i)) && !shows(v, :button, (:copy, 1, line(v, "mobile")))
  b = part(v, :button, (:copy, 1, i))
  # It's at the right end of the row
  row = rect(part(v, :row, 1, i))
  @test rect(b).left > row.left + row.width / 2 && rect(b).left + rect(b).width ≈ row.left + row.width
  at(middle(rect(b))); frames()
  @test tip() && b.tip == "Copy the email address"
  shot("contact-copy.png")
  click(middle(rect(b)))
  @test clipboard(w) == "ada@example.com" && isempty(opened) && b.icon == "check"
  wait()
  @test isempty(opened)   # the click on the button isn't a click on the row
  at(spot(v, :row, 1, line(v, "ABN"))); frames()
  click(spot(v, :button, (:copy, 1, line(v, "ABN"))))
  @test clipboard(w) == "12 345 678 901" && part(v, :button, (:copy, 1, line(v, "ABN"))).tip == "Copy this"
end

@testset "two clicks change words where they are" begin
  v = view()
  i = line(v, "email")
  row = part(v, :row, 1, i)
  before = rect(row)
  was = words_at(before, "ada@example.com")
  twice(middle(before))
  field = K.contact_input(v)
  @test v.editing == (1, i) && w.focus === field && field.text == "ada@example.com" && isempty(opened)
  # The row is where it was, and as tall. The words in the field are where the row's words were, and as big.
  @test rect(row).top == before.top && rect(row).height == before.height
  @test words_at(rect(field)) == was
  shot("contact-editing.png")
  # The value was selected, so what's typed takes its place. Return keeps it.
  typed("ada@example.org"); key(Keys.enter)
  @test block()[4] == "email: ada@example.org" && v.editing === nothing && w.focus === e && K.dirty(e.buf)
  wait()
  @test isempty(opened)   # two clicks don't open the row
  # Esc leaves the words as they were
  twice(spot(v, :row, 1, line(v, "mobile")))
  typed("nothing"); key(Keys.escape)
  @test block()[5] == "mobile: 0400 123 456" && v.editing === nothing && w.focus === e
  # A click somewhere else keeps the change
  twice(spot(v, :row, 1, line(v, "note")))
  typed("Met in Sydney.")
  click((900, 1000))
  @test block()[8] == "note: Met in Sydney." && v.editing === nothing
  # A click on another row keeps the change too, and opens nothing
  twice(spot(v, :row, 1, line(v, "note")))
  typed("Met in Perth.")
  click(spot(v, :row, 1, line(v, "email"))); wait()
  @test block()[8] == "note: Met in Perth." && v.editing === nothing && isempty(opened) && w.focus === e
  K.undo!(e.buf); frames()
  # The name, the role and the company
  named = words_at(rect(part(v, :words, 1, :name)))
  twice(spot(v, :words, 1, :name))
  @test v.editing == (1, :name) && field.text == "Ada Lovelace"
  # The name starts where it did, and is as tall. It's in the regular weight while it's changed, so it's narrower.
  @test words_at(rect(field))[[1, 2, 4]] == named[[1, 2, 4]]
  typed("Ada King"); key(Keys.enter)
  role = words_at(rect(part(v, :words, 1, 2)))
  twice(spot(v, :words, 1, 2))
  @test field.text == "Engineer" && words_at(rect(field)) == role
  shot("contact-editing-role.png")
  typed("Mathematician"); key(Keys.enter)
  twice(spot(v, :words, 1, 3)); typed("Engines Pty Ltd"); key(Keys.enter)
  @test block()[1:3] == ["Ada King", "role: Mathematician", "company: Engines Pty Ltd"]
  # An emptied value takes its line out of the block
  twice(spot(v, :row, 1, line(v, "ABN")))
  key(Keys.backspace); key(Keys.enter)
  @test length(block()) == 8 && !any(l -> startswith(l, "ABN"), block())
  # Each change is one step for ⌘Z
  K.undo!(e.buf); frames()
  @test block()[end] == "ABN: 12 345 678 901"
  K.undo!(e.buf); K.undo!(e.buf); K.undo!(e.buf); frames()
  @test block()[1:3] == ["Ada Lovelace", "role: Engineer", "company: Analytical Engines"] && block()[8] == "note: Met in Sydney."
  K.undo!(e.buf); K.undo!(e.buf); frames()
  @test block()[4] == "email: ada@example.com" && block()[8] == "note: Met at the 2026 conference." && !K.dirty(e.buf)
  # A click with ⌥ held shows the lines of the block, and opens nothing
  w.keys |= Keys.opt; click(spot(v, :row, 1, line(v, "email"))); w.keys ⊻= Keys.opt
  wait()
  @test v.first < e.buf.caret[1] <= v.last && isempty(opened) && v.editing === nothing
  e.buf.caret = e.buf.anchor = (1, 0); frames()
  # When the lines change under words that are being changed, the field goes, and the page has the keyboard again
  twice(spot(v, :row, 1, line(v, "email"))); typed("x@example.com"); key(Keys.enter)
  twice(spot(v, :row, 1, line(v, "email")))
  K.undo!(e.buf); frames(3)
  @test v.editing === nothing && w.focus === e && block()[4] == "email: ada@example.com"
end

@testset "the + adds a detail" begin
  v = view()
  at((900, 1000)); frames()
  @test !shows(v, :button, (:more, 1)) && !shows(v, :button, (:keep, 1))
  at(spot(v, :face, 1)); frames()
  @test shows(v, :button, (:more, 1)) && shows(v, :button, (:keep, 1))
  at(spot(v, :button, (:more, 1))); frames()
  @test tip() && part(v, :button, (:more, 1)).tip == "Add a detail"
  click(spot(v, :button, (:more, 1)))
  @test menu() && v.menu == 1
  shot("contact-menu.png")
  # Phone is the second of Email, Phone, Address, Website and Note
  key(Keys.down); key(Keys.down); key(Keys.enter)
  field = K.contact_input(v)
  @test !menu() && v.editing == (1, :phone) && w.focus === field && field.placeholder == "Phone" && length(block()) == 9
  shot("contact-adding.png")
  typed("02 9000 1111"); key(Keys.enter)
  @test block()[end] == "phone: 02 9000 1111" && length(block()) == 10 && w.focus === e
  # One ⌘Z takes the new line back
  K.undo!(e.buf); frames()
  @test length(block()) == 9 && !K.dirty(e.buf)
  # A detail with nothing typed adds no line
  at(spot(v, :face, 1)); frames()
  click(spot(v, :button, (:more, 1)))
  key(Keys.down); key(Keys.enter)
  @test v.editing == (1, :email)
  key(Keys.enter)
  @test length(block()) == 9 && v.editing === nothing && !K.dirty(e.buf)
  # Esc closes the menu, and adds nothing
  at(spot(v, :face, 1)); frames()
  click(spot(v, :button, (:more, 1)))
  key(Keys.escape)
  @test !menu() && v.editing === nothing && v.menu == 0
end

@testset "a contact goes to the Contacts app as a vCard file" begin
  v = view()
  at(spot(v, :face, 1)); frames()
  at(spot(v, :button, (:keep, 1))); frames()
  @test tip() && part(v, :button, (:keep, 1)).tip == "Add to Contacts"
  click(spot(v, :button, (:keep, 1)))
  @test length(opened) == 1 && endswith(opened[1], "/Ada Lovelace.vcf") && isfile(opened[1])
  card = read(opened[1], String)
  @test startswith(card, "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Lovelace;Ada;;;\r\nFN:Ada Lovelace\r\n") && occursin("EMAIL;TYPE=INTERNET:ada@example.com\r\n", card)
  @test !K.dirty(e.buf)
  empty!(opened)
  # A company's vCard says that it's a company, and only that contact is in the file
  u = view(2)
  at(spot(u, :face, 1)); frames()
  click(spot(u, :button, (:keep, 1)))
  card = read(only(opened), String)
  @test occursin("X-ABShowAs:COMPANY\r\n", card) && occursin("FN:Analytical Engines\r\n", card) && !occursin("Babbage", card)
  # The photo is left out
  at(spot(u, :face, 2)); frames()
  click(spot(u, :button, (:keep, 2)))
  @test occursin("FN:Charles Babbage", read(opened[2], String)) && !occursin("ada.png", read(opened[2], String))
  empty!(opened)
end

@testset "a block with several contacts" begin
  u = view(2)
  at((900, 1000)); frames()
  # A change writes only the lines of its own contact
  twice(spot(u, :row, 2, 3)); typed("(02) 9000 1234"); key(Keys.enter)
  @test block(2) == ["Analytical Engines", "kind: company", "email: hello@example.com", "", "Charles Babbage", "photo: ada.png", "phone: (02) 9000 1234"]
  click(spot(u, :row, 1, 3)); wait()
  @test opened == ["mailto:hello@example.com"]
  empty!(opened)
  # The + beside the block's top right corner opens a form under the cards. The buttons show while the mouse is over the block.
  at((900, 1000)); frames()
  @test K.corner_column(e) === nothing && !shows(u, :button, (:new,))
  at(spot(u, :face, 2)); frames()
  found = K.corner_column(e)
  @test found !== nothing && found[1].content.node === u && length(found[3]) == 2
  new, pull = part(u, :corner, :new), part(u, :corner, :pull)
  r, b = rect(u), rect(new)
  @test b.left >= r.left + r.width && abs(b.top - r.top) < 1px && rect(pull).top >= b.top + b.height && abs(rect(pull).left - b.left) < 0.5px
  at(middle(b)); frames()
  @test tip() && new.tip == "Add a contact" && pull.tip == "Add from Contacts"
  tall = rect(u).height
  click(middle(b)); frames()
  f, name = K.contact_form(u), K.contact_form_field(u, :name)
  @test K.contact_form_shown(u) && w.focus === name && new.on && new.tip == "Close the form" && length(block(2)) == 7
  # It has a field for every detail, with its name at its left, under the cards
  said = texts(f)
  @test all(t -> t in said, ["New contact", "Kind", "Person", "Company", "Name", "Role", "Email", "Phone", "Address", "Website", "Photo", "Note", "Add", "Cancel"])
  # It's a card of the grid, in the place of the card that it adds: here the first of the second row
  one = rect(part(u, :card, 1))
  @test rect(f).top >= rect(part(u, :card, 2)).top + rect(part(u, :card, 2)).height && rect(f).left ≈ one.left && rect(u).height > tall + 200px
  @test rect(f).width ≈ K.contact_wide(u) && rect(f).width ≈ one.width && length(K.contact_form_kinds(u)) == 9
  # The mouse can leave the block: the buttons stay while the form shows
  at((900, 1000)); frames()
  @test K.corner_column(e) !== nothing
  shot("contact-form.png")
  # Return with no name adds nothing, and says why
  key(Keys.enter); frames()
  @test f.tried && length(block(2)) == 7 && "A contact needs a name." in texts(f) && w.focus === name
  # Tab goes from field to field, and ⇧Tab back
  typed("Grace Hopper"); key(Keys.tab)
  @test w.focus === K.contact_form_field(u, :role)
  typed("Rear Admiral"); key(Keys.tab); key(Keys.tab)
  @test w.focus === K.contact_form_field(u, :email)
  key(Keys.tab, Keys.shft)
  @test w.focus === K.contact_form_field(u, :company)
  key(Keys.tab); typed("grace@example.com"); key(Keys.tab); typed("0400 555 111"); frames()
  @test "GH" in texts(f)   # the picture shows the initials of the name as it's typed
  shot("contact-form-typed.png")
  key(Keys.enter)
  @test block(2)[end-4:end] == ["", "Grace Hopper", "role: Rear Admiral", "email: grace@example.com", "phone: 0400 555 111"]
  @test !K.contact_form_shown(u) && w.focus === e && length(u.data) == 3
  # The third card starts the second row of the grid, under the first
  frames()
  one, three = rect(part(u, :card, 1)), rect(part(u, :card, 3))
  @test three.left ≈ one.left && three.top >= one.top + one.height + K.CONTACT_GAP - 0.5px
  # A company has no role and no company. The form opens with its fields empty again.
  at(spot(u, :face, 1)); frames()
  click(middle(rect(new))); frames()
  @test isempty(name.text) && !f.tried && "Role" in texts(f)
  click(middle(words_at(rect(K.contact_form_kind(u)), "Company"))); frames()
  @test K.contact_form_company(u) && !("Role" in texts(f)) && "New company" in texts(f) && length(K.contact_form_kinds(u)) == 7
  click(middle(rect(name))); typed("Acme Pty Ltd")
  click(middle(rect(K.contact_form_field(u, :web)))); typed("acme.example"); frames()
  shot("contact-form-company.png")
  click(middle(rect(part(u, :button, :form_add))))
  @test block(2)[end-3:end] == ["", "Acme Pty Ltd", "kind: company", "web: acme.example"] && C.iscompany(u.data[4]) && !K.contact_form_shown(u)
  # Esc and Cancel close the form, and add nothing. So does a second click on the +.
  at(spot(u, :face, 1)); frames()
  click(middle(rect(new))); typed("Nobody"); key(Keys.escape)
  @test !K.contact_form_shown(u) && w.focus === e && length(u.data) == 4
  at(spot(u, :face, 1)); frames()
  click(middle(rect(new))); typed("Nobody"); frames()
  click(middle(rect(part(u, :button, :form_cancel))))
  @test !K.contact_form_shown(u) && length(u.data) == 4
  at(spot(u, :face, 1)); frames()
  click(middle(rect(new))); click(middle(rect(new)))
  @test !K.contact_form_shown(u) && length(u.data) == 4
  # The bin of a card takes its contact out of the block, and ⌘Z brings it back
  at(spot(u, :face, 4)); frames()
  @test shows(u, :button, (:delete, 4)) && part(u, :button, (:delete, 4)).tip == "Delete this card" && !shows(u, :button, (:delete, 3))
  shot("contact-delete.png")
  click(spot(u, :button, (:delete, 4)))
  @test length(u.data) == 3 && block(2)[end] == "phone: 0400 555 111"
  K.undo!(e.buf); frames()
  @test length(u.data) == 4 && C.title(u.data[4]) == "Acme Pty Ltd"
  # ⌘Z takes each change back
  foreach(_ -> K.undo!(e.buf), 1:3); frames()
  @test block(2)[end] == "phone: (02) 9000 0000" && length(u.data) == 2 && !K.dirty(e.buf)
end

"A database of the Contacts app in the folder `folder`, as the app writes one for an account, with four people and a group"
fake_book(folder) = begin
  path = joinpath(folder, "Sources", "A1B2", "AddressBook-v22.abcddb")
  mkpath(dirname(path))
  db = SQLite.DB(path)
  for sql in ["create table Z_PRIMARYKEY (Z_ENT integer, Z_NAME text)",
              "insert into Z_PRIMARYKEY values (19, 'ABCDGroup'), (22, 'ABCDContact')",
              "create table ZABCDRECORD (Z_PK integer primary key, Z_ENT integer, ZFIRSTNAME text, ZMIDDLENAME text, ZLASTNAME text, ZORGANIZATION text, ZJOBTITLE text, ZDISPLAYFLAGS integer)",
              "insert into ZABCDRECORD values (1, 22, 'Grace', NULL, 'Hopper', 'US Navy', 'Rear Admiral', 0), (2, 22, NULL, NULL, NULL, 'Ridgeview Homes', NULL, 1), " *
                "(3, 22, 'Ada', NULL, 'Lovelace', NULL, NULL, 0), (4, 19, 'Friends', NULL, NULL, NULL, NULL, 0), (5, 22, 'Alan', 'M', 'Turing', 'Bletchley Park', NULL, 0)",
              "create table ZABCDEMAILADDRESS (ZOWNER integer, ZADDRESS text, ZORDERINGINDEX integer)",
              "insert into ZABCDEMAILADDRESS values (1, 'grace@navy.example', 0), (2, 'hello@ridgeview.example', 0)",
              "create table ZABCDPHONENUMBER (ZOWNER integer, ZFULLNUMBER text, ZLABEL text, ZORDERINGINDEX integer)",
              "insert into ZABCDPHONENUMBER values (1, '0400 111 222', '_\$!<Mobile>!\$_', 0), (1, '(02) 6000 0000', '_\$!<Work>!\$_', 1), (2, '1300 000 000', NULL, 0)",
              "create table ZABCDPOSTALADDRESS (ZOWNER integer, ZSTREET text, ZCITY text, ZSTATE text, ZZIPCODE text, ZCOUNTRYNAME text, ZCOUNTRYCODE text, ZORDERINGINDEX integer)",
              "insert into ZABCDPOSTALADDRESS values (1, '1 Navy Rd\nUnit 2', 'Arlington', 'VA', '22201', 'United States', 'us', 0), (2, '18 Lochiel Street', 'Karabar', 'NSW', '2620', 'Australia', 'au', 0)",
              "create table ZABCDURLADDRESS (ZOWNER integer, ZURL text, ZORDERINGINDEX integer)",
              "insert into ZABCDURLADDRESS values (2, 'ridgeview.example', 0)",
              "create table ZABCDNOTE (ZCONTACT integer, ZTEXT text)",
              "insert into ZABCDNOTE values (1, 'Wrote the first\ncompiler.')"]
    DBInterface.execute(db, sql)
  end
  close(db)
  path
end

@testset "a contact from the Contacts app" begin
  Book.FOLDER[], Book.REGION[] = joinpath(dir, "AddressBook"), "au"
  fake_book(Book.FOLDER[])
  # The Contacts app's contacts, by name. A group is no contact. A country that's this Mac's is left out.
  people = Book.people()
  @test [C.title(c) for c in people] == ["Ada Lovelace", "Alan M Turing", "Grace Hopper", "Ridgeview Homes"]
  @test C.written(people[3]) == ["Grace Hopper", "role: Rear Admiral", "company: US Navy", "email: grace@navy.example", "mobile: 0400 111 222",
                                 "work: (02) 6000 0000", "address: 1 Navy Rd, Unit 2, Arlington VA 22201, United States", "note: Wrote the first compiler."]
  @test C.written(people[4]) == ["Ridgeview Homes", "kind: company", "email: hello@ridgeview.example", "phone: 1300 000 000",
                                 "address: 18 Lochiel Street, Karabar NSW 2620", "web: ridgeview.example"]
  # The button beside the corner opens the list under it, with the keyboard in its field
  u = view(2)
  at(spot(u, :face, 1)); frames()
  pull = part(u, :corner, :pull)
  click(middle(rect(pull))); frames()
  p = K.contact_picker(u)
  field = K.contact_picker_field(p)
  @test K.contact_picking(u) && w.focus === field && pull.on && length(p.rows) == 4 && isempty(p.problem)
  r, b = rect(p), rect(pull)
  @test r.top > b.top + b.height && abs((r.left + r.width) - (b.left + b.width)) < 1px
  @test "Rear Admiral, US Navy" in texts(p.parts[(:row, 3)]) && "hello@ridgeview.example" in texts(p.parts[(:row, 4)])
  shot("contact-picker.png")
  # Typed letters find the contacts that have them. Return adds the one that's picked.
  typed("grace"); frames()
  @test p.rows == [3] && p.pick == 1
  key(Keys.enter); frames()
  @test !K.contact_picking(u) && w.focus === e && block(2)[end-8:end] == ["", C.written(people[3])...]
  # A click on a row adds its contact too. A company stays a company.
  at(spot(u, :face, 1)); frames()
  click(middle(rect(pull))); typed("ridge"); frames()
  @test p.rows == [4]
  click(middle(rect(p.parts[(:row, 1)])))
  @test C.iscompany(u.data[end]) && block(2)[end] == "web: ridgeview.example" && !K.contact_picking(u)
  # A contact that's in the block already says so, and isn't added again. Esc closes the list.
  v = view(1)
  at(spot(v, :face, 1)); frames()
  click(middle(rect(part(v, :corner, :pull)))); frames()
  q = K.contact_picker(v)
  @test C.title(q.people[q.rows[1]]) == "Ada Lovelace" && "In the block" in texts(q.parts[(:row, 1)]) && !("In the block" in texts(q.parts[(:row, 2)]))
  key(Keys.enter); frames()
  @test K.contact_picking(v) && length(v.data) == 1
  key(Keys.down); frames()
  @test q.pick == 2
  key(Keys.escape); frames()
  @test !K.contact_picking(v) && w.focus === e && length(v.data) == 1
  # With no files of the Contacts app, the list says so
  Book.FOLDER[] = joinpath(dir, "none")
  at(spot(v, :face, 1)); frames()
  click(middle(rect(part(v, :corner, :pull)))); frames()
  @test K.contact_picking(v) && q.problem == "The Contacts app has no contacts on this Mac." && q.problem in texts(q)
  shot("contact-picker-none.png")
  key(Keys.escape); frames()
  foreach(_ -> K.undo!(e.buf), 1:2); frames()
  @test block(2)[end] == "phone: (02) 9000 0000" && !K.dirty(e.buf)
end

@testset "the levels of a block of contacts" begin
  u = view(2)
  @test K.own_levels(u) && K.levels(u) == K.CONTACT_LEVELS && K.level(u) == 2
  @test [K.short_name(l) for l in K.levels(u)] == ["Text", "Contacts"]
  # The contacts show as cards or as a table: two ways of one level
  @test K.ways(u, 1) == () && K.ways(u, 2) == K.CONTACT_WAYS && K.way(u, 2) == 1
  @test [K.short_name(w) for w in K.ways(u, 2)] == ["Cards", "Table"]
  was = block(2)
  K.way!(u, 2, 2); frames()
  @test K.contacts_tabled(u) && K.level(u) == 2 && K.way(u, 2) == 2 && !shows(u, :card, 1) && shows(u, :table_row, 1) && shows(u, :table_row, 2)
  # The block's first line says so, with an empty line after it, so the page shows the table when it opens again
  @test block(2) == ["show: table"; ""; was]
  @test length(u.data) == 2 && K.Contacts.title(u.data[1]) == "Analytical Engines"
  # A column for each kind of detail that a contact has: Analytical Engines has an email, Charles Babbage a phone and a photo
  @test [c[1] for c in K.contact_columns_shown(u)] == [:name, :email, :phone]
  said = texts(u)
  @test all(t -> t in said, ["Name", "Email", "Phone", "Analytical Engines", "Charles Babbage", "hello@example.com"]) && any(startswith("(02) 9000"), said)
  one, two = rect(part(u, :table_row, 1)), rect(part(u, :table_row, 2))
  @test two.left ≈ one.left && two.top ≈ one.top + one.height && one.width ≈ two.width
  @test rect(part(u, :table_cell, 1, :email)).left ≈ rect(part(u, :table_cell, 2, :email)).left
  @test sum(c[3] for c in K.contact_columns_shown(u)) <= e.width
  shot("contact-table.png")
  # A click on a row opens it, as an accordion does: the contact's details show under it, as its card shows them
  tall = rect(part(u, :table_row, 2)).height
  empty!(opened)
  click(middle(rect(part(u, :table_cell, 1, :email)))); frames()
  @test u.opened == 1 && isempty(opened) && shows(u, :card, 1) && u.parts[(:card, 1)].in_table
  mail = K.Contacts.place(u.data[1], :email)
  details = rect(part(u, :card, 1))
  @test shows(u, :row, 1, mail) && details.top >= rect(part(u, :table_row, 1)).top + tall && rect(part(u, :table_row, 2)).top >= details.top + details.height
  # The details start under the name, and the card's buttons are at the right while the mouse is over them
  @test abs(rect(part(u, :row, 1, mail)).left - words_left(u, 1)) < 2px
  at(middle(details)); frames()
  @test shows(u, :button, (:more, 1)) && shows(u, :button, (:delete, 1))
  shot("contact-table-open.png")
  # A click on a detail opens it, as on a card
  click(middle(rect(part(u, :row, 1, mail)))); wait()
  @test opened == ["mailto:hello@example.com"] && u.opened == 1
  # A click on another row opens that one and closes the first, and a click on it again closes it
  click(middle(rect(part(u, :table_cell, 2, :name)))); frames()
  @test u.opened == 2 && !shows(u, :card, 1) && shows(u, :card, 2) && "No other details" ∉ texts(u)
  click(middle(rect(part(u, :table_cell, 2, :name)))); frames()
  @test u.opened == 0 && !shows(u, :card, 2) && rect(part(u, :table_row, 2)).height ≈ tall
  # A contact that comes in while the table shows keeps the line
  K.add_contacts!(u, [K.Contacts.contact(["Grace Hopper", "role: Admiral"])]); frames()
  @test block(2)[1] == "show: table" && block(2)[end-1:end] == ["Grace Hopper", "role: Admiral"] && shows(u, :table_row, 3)
  @test :role in [c[1] for c in K.contact_columns_shown(u)]
  K.undo!(e.buf); frames()
  @test block(2) == ["show: table"; ""; was]
  # The cards take the line away, with the empty line after it
  K.way!(u, 2, 1); frames()
  @test !K.contacts_tabled(u) && K.way(u, 2) == 1 && shows(u, :card, 1) && block(2) == was
  # The lowest level is the block's lines
  K.level!(u, 1); frames()
  @test K.level(u) == 1
  K.level!(u, 2); frames()
  @test K.level(u) == 2 && block(2) == was
  # The ladder beside the block is under the buttons beside its corner, in line with them
  at(spot(u, :face, 2)); frames()
  l = e.nodes[:side_ladder]
  pull = rect(part(u, :corner, :pull))
  @test l.of === u && rect(l).top >= pull.top + pull.height && abs(rect(l).left - pull.left) < 1px
  shot("contact-ladder.png")
  # Open, it has the Cards and the Table side by side on the rung of the contacts, and a click on the Table shows it
  at(l); sleep(2K.OPENS_IN); frames()
  @test [K.side_names(u, i) for i in 1:2] == [("Text",), ("Cards", "Table")]
  shot("contact-ladder-open.png")
  click(l.rungs[2].tags[2]); frames(4)
  @test K.contacts_tabled(u) && K.level(u) == 2 && shows(u, :table_row, 1) && block(2)[1] == "show: table"
  K.way!(u, 2, 1); frames()
  # Each change of the way is one step that ⌘Z takes back, and the page is as it was
  K.undo!(e.buf); frames()
  @test block(2)[1] == "show: table" && K.contacts_tabled(u)
  for _ in 1:3 K.undo!(e.buf) end; frames()
  @test block(2) == was && !K.contacts_tabled(u) && !K.dirty(e.buf)
end

@testset "the line that says how a block shows" begin
  C = K.Contacts
  lines = ["show: table", "", "Ada Lovelace", "address: 12 Example St", "", "Charles Babbage"]
  @test C.shown_as(lines) == :table && [C.title(c) for c in C.contacts(lines)] == ["Ada Lovelace", "Charles Babbage"]
  @test C.block_written(C.contacts(lines), :table) == lines
  @test C.shown_as(["Show: Cards", "Ada"]) == :cards && C.shown_as(["Ada", "show: table"]) == :cards && C.shown_as(String[]) == :cards
  # Only the first line says it: a later one is a detail of a contact
  @test length(C.contacts(["Ada", "show: table"])[1].lines) == 2
  @test C.block_written(C.contacts(["Ada"]), :table) == ["show: table", "", "Ada"]
  # A place in a block counts the line
  @test K.block_places(K.ContactView, lines) == [(name="Ada Lovelace", place="12 Example St", line=4)]
end

@testset "a block with nothing in it takes a name" begin
  n = view(3)
  # One click on the place for the name starts on it
  click(spot(n, :words, 1, :name))
  field = K.contact_input(n)
  @test n.editing == (1, :name) && w.focus === field && field.placeholder == "Name"
  shot("contact-empty.png")
  typed("Jo Ng"); key(Keys.enter)
  @test block(3) == ["Jo Ng"] && "JN" in texts(n) && w.focus === e
  K.undo!(e.buf); frames()
  @test isempty(block(3)) && "Name" in texts(n)
  # A detail can come before the name
  at(spot(n, :face, 1)); frames()
  @test shows(n, :button, (:more, 1)) && !shows(n, :button, (:keep, 1)) && !shows(n, :button, (:new,))
  click(spot(n, :button, (:more, 1))); key(Keys.down); key(Keys.enter)
  typed("jo@example.com"); key(Keys.enter)
  @test block(3) == ["email: jo@example.com"] && "Name" in texts(n)
  K.undo!(e.buf); frames()
  # The keyboard alone: the caret on the block as a whole, then Return, starts on the name
  s = K.block_lines(e.buf, K.CONTACT, 3)
  e.buf.caret = e.buf.anchor = (s[1], 0); frames()
  @test K.picked(e.buf) !== nothing
  key(Keys.enter)
  @test w.focus === field && n.editing == (1, :name)
  typed("Sam Lee"); key(Keys.enter)
  @test block(3) == ["Sam Lee"] && w.focus === e
  K.undo!(e.buf); frames()
  @test isempty(block(3)) && !K.dirty(e.buf)
  e.buf.caret = e.buf.anchor = (1, 0); frames()
end

@testset "the page as HTML and on paper" begin
  html = K.page_html(e)
  @test count("class=\"h-card\"", html) == 3 && !occursin("```contact", html)
  # Printing draws the page for paper, with no buttons, and leaves the window as it was
  at(spot(view(), :face, 1)); frames()
  @test length(K.print_pdf(e)) > 1000
  frames()
  @test shows(view(), :button, (:more, 1))
end

@testset "the dark page" begin
  light = K.colours.block
  e.theme = :night; K.restyle!(e); frames()
  at(spot(view(), :row, 1, 4)); frames()
  # The card has the colours of the page
  @test K.dark_page() && K.colours.block != light && "Ada Lovelace" in texts(view())
  shot("contact-night.png")
  twice(spot(view(), :words, 1, :name))
  shot("contact-night-editing.png")
  key(Keys.escape)
  e.theme = :sepia; K.restyle!(e); frames()
  at((900, 1000))
end

@testset "a page whose text is bigger" begin
  v = view()
  K.text_size!(e, 26); frames(3)
  card, face = rect(part(v, :card, 1)), rect(part(v, :face, 1))
  @test e.zoom > 1.4 && card.width ≈ K.contact_wide(v) && card.width <= 420px * e.zoom + 0.5px && face.width ≈ 44px * e.zoom
  shot("contact-zoomed.png")
  K.text_size!(e, 17); frames(3)
  @test rect(part(v, :card, 1)).width ≈ (e.width - K.CONTACT_GAP) / 2
end

@testset "a vCard file that's dropped, and a contact that's pasted" begin
  vcf = joinpath(dir, "two.vcf")
  write(vcf, "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Hopper;Grace;;;\r\nFN:Grace Hopper\r\nTEL;type=CELL:0400 555 666\r\nEND:VCARD\r\n" *
             "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Example Pty Ltd\r\nORG:Example Pty Ltd;\r\nX-ABShowAs:COMPANY\r\nEND:VCARD\r\n")
  # On the page's text, the file becomes a block of its contacts under the line that it's dropped on
  i = findfirst(==("Some words between."), e.buf.lines)
  it = K.item(e, i)
  at((K.num(e.origin[1]) + 60, K.num(e.origin[2] + it.top + it.tall / 2)))
  onfiledrop(w, [vcf]); frames()
  @test e.buf.lines[i:i+9] == ["Some words between.", "", "```contact", "Grace Hopper", "mobile: 0400 555 666", "", "Example Pty Ltd", "kind: company", "```", ""]
  @test length(view(2).data) == 2 && C.iscompany(view(2).data[2]) && e.buf.caret == (i + 9, 0)
  shot("contact-dropped.png")
  # One ⌘Z takes the block back
  K.undo!(e.buf); frames()
  @test e.buf.lines[i:i+2] == ["Some words between.", "", "```contact"] && e.buf.lines[i+3] == "Analytical Engines" && !K.dirty(e.buf)
  # On a block of contacts, the contacts join the block
  v = view()
  at(spot(v, :face, 1)); frames()
  onfiledrop(w, [vcf]); frames()
  @test length(v.data) == 3 && block()[end-5:end] == ["", "Grace Hopper", "mobile: 0400 555 666", "", "Example Pty Ltd", "kind: company"]
  K.undo!(e.buf); frames()
  @test length(v.data) == 1 && !K.dirty(e.buf)
  # A file that isn't a vCard goes in as a file does, and a vCard file with no contact in it does too
  bad = joinpath(dir, "none.vcf")
  write(bad, "not a card")
  @test isempty(K.file_contacts(bad)) && isempty(K.file_contacts(joinpath(dir, "ada.png"))) && length(K.file_contacts(vcf)) == 2
  # ⌘V with a contact that was copied in the Contacts app
  put(kind, s) = ccall((:objc_msgSend, libobjc), Bool, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), board, sel("setString:forType:"), nsstring(s), nsstring(kind))
  ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), board, sel("clearContents"))
  put("public.vcard", "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alan Kay\r\nEMAIL;type=INTERNET:alan@example.com\r\nEND:VCARD\r\n")
  put("public.utf8-plain-text", "Alan Kay")
  @test K.Pasteboard.vcard() == "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alan Kay\r\nEMAIL;type=INTERNET:alan@example.com\r\nEND:VCARD\r\n"
  j = findfirst(==("The end."), e.buf.lines)
  e.buf.caret = e.buf.anchor = K.line_end(e.buf, j); frames()
  K.paste!(e); frames()
  @test e.buf.lines[j:j+5] == ["The end.", "", "```contact", "Alan Kay", "email: alan@example.com", "```"] && e.buf.caret[1] == j + 6
  K.undo!(e.buf); frames()
  @test e.buf.lines[j] == "The end." && !any(==("Alan Kay"), e.buf.lines)
  # The text of a vCard is pasted the same way
  ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), board, sel("clearContents"))
  put("public.utf8-plain-text", "BEGIN:VCARD\nFN:Alan Kay\nEND:VCARD\n")
  e.buf.caret = e.buf.anchor = K.line_end(e.buf, j); frames()
  K.paste!(e); frames()
  @test e.buf.lines[j+2:j+4] == ["```contact", "Alan Kay", "```"]
  K.undo!(e.buf); frames()
  # Any other text is pasted as text
  ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), board, sel("clearContents"))
  put("public.utf8-plain-text", "plain words")
  K.paste!(e); frames()
  @test endswith(e.buf.lines[j], "plain words")
  K.undo!(e.buf); frames()
  # In a code block of another language, a vCard is pasted as its text
  code = joinpath(dir, "code.md")
  write(code, "# Code\n\n```julia\nx = 1\n```\n\n```contact\nAda\n```\n")
  e5 = K.build_editor(code)
  e5.buf.caret = e5.buf.anchor = (4, 0)
  @test isempty(K.copied_contacts(e5, "BEGIN:VCARD\nFN:Alan Kay\nEND:VCARD\n"))
  # With the caret in the lines of a block of contacts, the contact joins the block
  e5.buf.caret = e5.buf.anchor = (8, 0)
  list = K.copied_contacts(e5, "BEGIN:VCARD\nFN:Alan Kay\nEND:VCARD\n")
  @test length(list) == 1
  K.paste_contacts!(e5, list)
  @test e5.buf.lines[7:11] == ["```contact", "Ada", "", "Alan Kay", "```"]
  e.buf.caret = e.buf.anchor = (1, 0); frames()
  @test !K.dirty(e.buf)
end

close(w)

@testset "a narrow window" begin
  e2 = K.build_editor(page)
  w2 = Window(e2, size=(300px, 1300px))
  frames(w2, 3)
  v = view(1, e2)
  card = rect(part(v, :card, 1))
  # The card is as wide as the page's text, and nothing leaves it
  @test card.width ≈ e2.width && card.width < 300px && card.left + card.width <= 300px
  for key in keys(v.parts)
    r = rect(v.parts[key])
    (r === nothing || key == :edit) && continue
    @test card.left <= r.left && r.left + r.width <= card.left + card.width + 0.5px
  end
  # The address is on more lines than one, and a long email address ends in …
  @test rect(part(v, :row, 1, 6)).height > rect(part(v, :row, 1, 5)).height
  drive(w2).shot("contact-narrow.png")
  close(w2)
end

@testset "a block whose lines are wrong still shows" begin
  wrong = joinpath(dir, "wrong.md")
  write(wrong, """
  # Wrong

  ```contact
  : :
  email:
  kind: nothing
  photo: missing.png
  https://example.com/a/very/long/address/that/has/no/spaces/in/it/and/goes/on/and/on/and/on
  a-very-long-name-with-no-spaces-in-it-that-is-wider-than-any-card-can-be-in-this-window@example.com
  note: $("word "^60)
  ```

  ```contact
  photo: https://example.com/nobody.png
  kind: company
  ```

  ```contact
  """)
  e3 = K.build_editor(wrong)
  w3 = Window(e3, size=(800px, 1000px))
  frames(w3, 3)
  v = view(1, e3)
  card = rect(part(v, :card, 1))
  @test card.width ≈ 420px && length(v.data) == 1 && C.title(v.data[1]) == ": :"
  for key in keys(v.parts)
    r = rect(v.parts[key])
    (r === nothing || key == :edit) && continue
    @test card.left <= r.left && r.left + r.width <= card.left + card.width + 0.5px
  end
  # A photo that isn't there, and one that the web doesn't have, leave the head or the building
  arrived[] = true; frames(w3, 3)
  @test isempty(part(v, :face, 1).key) && isempty(part(view(2, e3), :face, 1).key)
  drive(w3).shot("contact-wrong.png")
  @test K.page_html(e3) isa String
  close(w3)
end

@testset "a photo from the web comes in the background" begin
  photo = "https://example.com/people/ada.png"
  web[photo] = read(joinpath(@__DIR__, "..", "app", "icon.png"))
  arrived[] = false
  empty!(asked)
  online = joinpath(dir, "online.md")
  write(online, "# Online\n\n```contact\nAda Lovelace\nphoto: $photo\n```\n")
  e6 = K.build_editor(online)
  w6 = Window(e6, size=(800px, 500px))
  frames(w6, 3)
  v = view(1, e6)
  # Until the picture has come, the card shows the initials, and the window isn't held up
  @test asked == [photo] && isempty(part(v, :face, 1).key) && "AL" in texts(v)
  arrived[] = true
  for _ in 1:200
    frames(w6, 1)
    isempty(part(v, :face, 1).key) || break
    sleep(0.01)
  end
  @test !isempty(part(v, :face, 1).key) && !("AL" in texts(v)) && asked == [photo]
  drive(w6).shot("contact-web-photo.png")
  close(w6)
end

@testset "a page that can't be changed still opens and copies" begin
  fixed = joinpath(dir, "fixed.md")
  write(fixed, "# Fixed\n\n```contact\nAda Lovelace\nrole: Engineer\nemail: ada@example.com\n```\n\n```contact\n```\n")
  chmod(fixed, 0o444)
  e4 = K.build_editor(fixed)
  w4 = Window(e4, size=(800px, 700px))
  frames(w4, 3)
  v, n = view(1, e4), view(2, e4)
  @test e4.buf.fixed && K.locked(v)
  # A click opens at once, since no second click can change anything
  empty!(opened)
  drive(w4).click(spot(v, :row, 1, 3))
  @test opened == ["mailto:ada@example.com"]
  twice(spot(v, :words, 1, :name), w4)
  @test v.editing === nothing
  drive(w4).at(spot(v, :row, 1, 3)); frames(w4, 2)
  # It has the buttons that copy and that add to Contacts, and none that changes the block
  @test shows(v, :button, (:copy, 1, 3)) && shows(v, :button, (:keep, 1)) && !shows(v, :button, (:more, 1)) && !shows(v, :button, (:new,))
  @test isempty(K.corner_buttons(v)) && K.corner_column(e4) === nothing
  drive(w4).click(spot(v, :button, (:copy, 1, 3)))
  @test clipboard(w4) == "ada@example.com"
  # An empty block says nothing, and takes no name
  @test !("Name" in texts(n))
  drive(w4).click(spot(n, :words, 1, :name))
  @test n.editing === nothing && !K.dirty(e4.buf)
  drive(w4).shot("contact-fixed.png")
  close(w4)
  chmod(fixed, 0o644)
end
