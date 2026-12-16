# The items that each kind of block adds to the menu of a right-click
#
# `menu_items` gives the items of one node under the mouse. A card of a board
# gives the card's, and the board gives its own after them, so each method here
# has only what its node can do. What an item does is what a button or a click
# on the node does. page/object_menu.jl puts the items above those of the page.

@use "github.com/jkroso/UI.jl" window_of
@use "../base" exports...
@use "../files/media_view" exports...
@use "../window/file_menu" exports...
@use "../page/object_menu" file_items
@use "./chart_view" exports...
@use "./board_view" exports... BoardView move_card!
@use "./calendar_view" exports... tick_thing!
@use "./contact_view" exports... contact_act! contact_of locked
@use "./day_view" exports... DayView
@use "./check_view" exports... CheckView
@use "./filter_view" exports... FilterView
@use "./find_view" exports... SearchView found!
@use "./form_view" exports... FormView
@use "./gallery_view" exports... GalleryView
@use "./map_view" exports...
@use "./schedule_view" exports... ScheduleView
@use "./takeoff_view" exports... TakeoffView MeasureRow
@use "./timelog_view" exports... TimelogView log_fixed starts

"True when the page of the block `v` can't be changed"
fixed_page(v) = readonly(editor(v).buf)
"An item of the block `v` that does what its button for `action` does"
does(v, name, action; kw...) = MenuItem(name, () -> act!(v, action, window_of(v)); kw...)

# --- charts and maps ---

menu_items(v::ChartView) =
  ["Chart Kind" => [does(v, name, (:kind, kind); icon, ticked=v.spec.kind == kind, off=fixed_page(v)) for (kind, icon, name) in CHART_KINDS]]

menu_items(v::MapView) = begin
  isempty(strip(v.data.place)) && return ()
  [does(v, "Open in Maps", :open, icon="map"),
   MenuItem("Copy Address", () -> copy_text!(editor(v), String(v.data.place)), icon="copy"), "-",
   does(v, "Zoom In", (:zoom, 1), icon="zoom-in", off=fixed_page(v)),
   does(v, "Zoom Out", (:zoom, -1), icon="zoom-out", off=fixed_page(v)),
   does(v, "Back to the Place", :home, icon="look_at", off=v.data.centre === nothing || fixed_page(v))]
end

# --- boards, calendars, schedules and days ---

"Show the line of the page that says the to-do item `t`. It's in another page when `place` isn't nothing."
show_todo!(v, t, place) = place === nothing ? show_line!(editor(v), t.line) : visit!(editor(v), place.path, place)

menu_items(card::BoardCard) = begin
  v = card.of
  t = card_todo(v, card.key)
  t === nothing && return ()
  place = card_place(v, card.key)
  fixed = planned(v) || past(v) || fixed_page(v)
  now = findfirst(c -> any(x -> x.key == card.key, c), columns!(v))
  [MenuItem("Go to the Item", () -> show_todo!(v, t, place), icon="look_at"),
   MenuItem("Copy Text", () -> copy_text!(editor(v), String(t.name)), icon="copy"),
   MenuItem("Move to", icon="kanban", off=fixed,
            items=[MenuItem(name, () -> move_card!(v, card.key, c), ticked=c == now) for (c, name) in enumerate(v.data.columns)])]
end

menu_items(d::CalendarDay) =
  [MenuItem("Add an Event", () -> add_event!(d.of, d.day), icon="calendar-plus", off=fixed_page(d.of))]

menu_items(c::CalendarThing) = begin
  v, t = c.of, c.thing
  t === nothing && return ()
  place = t.kind == :todo ? item_place(v, t.key) : nothing
  out = [MenuItem("Go to the Line", () -> place === nothing ? show_line!(editor(v), thing_line(v, t)) : visit!(editor(v), place.path, place), icon="look_at")]
  t.kind == :todo && push!(out, MenuItem(t.done ? "Mark as Not Done" : "Mark as Done", () -> tick_thing!(c), icon=t.done ? "untick" : "todo", off=fixed_page(v)))
  out
end

menu_items(v::CalendarView) =
  [does(v, "Month Before", :before, icon="chevron-left", off=fixed_page(v)),
   does(v, "Month After", :after, icon="chevron-right", off=fixed_page(v)),
   does(v, "This Month", :today, icon="calendar", off=fixed_page(v))]

menu_items(v::ScheduleView) =
  [does(v, "Change the First Day…", :start, icon="calendar", off=fixed_page(v)),
   does(v, "Work on Weekends", :weekends, icon="calendar-week", ticked=v.data.weekends, off=fixed_page(v)),
   does(v, "Fit All the Days", :fit, icon="fit")]

menu_items(v::DayView) =
  [does(v, "Day Before", :back, icon="chevron-left"), does(v, "Day After", :on, icon="chevron-right"), does(v, "Today", :today, icon="calendar")]

menu_items(v::TimelogView) =
  [does(v, starts(v) ? "Start the Clock" : "Stop the Clock", :clock, icon=starts(v) ? "run" : "stop-fill", off=log_fixed(v)),
   does(v, v.open ? "Hide the Rows" : "Show the Rows", :fold, icon=v.open ? "eye_off" : "eye")]

# --- contacts ---

menu_items(card::ContactCard) = begin
  v, k = card.of, card.k
  w, off = window_of(v), locked(v)
  ["Add" => [MenuItem(name, () -> change!(v, k, kind); icon=get(CONTACT_ICONS, kind, ""), off) for (name, kind) in CONTACT_MENU],
   MenuItem("Rename", () -> change!(v, k, :name), icon="edit", off=off),
   MenuItem("Delete Contact", () -> contact_act!(v, (:delete, k), w), icon="delete", danger=true, off=off)]
end

menu_items(row::ContactRow) = begin
  v, k, i = row.of, row.k, row.i
  lines = contact_of(v, k).lines
  (i isa Int && i in eachindex(lines)) || return ()
  [MenuItem("Copy " * String(lines[i].value), () -> contact_act!(v, (:copy, k, i), window_of(v)), icon="copy"),
   MenuItem("Change", () -> change!(v, k, i), icon="edit", off=locked(v))]
end

# --- rows, lists and files ---

menu_items(v::CheckView) = [does(v, "Run the Checks", :again, icon="run")]
menu_items(v::FormView) = [does(v, "Add the Row", :add, icon="insert", off=fixed_page(v))]
menu_items(v::FilterView) =
  [does(v, "Read the Rows Again", :refresh, icon="again"), does(v, "Save the Rows…", :save, icon="save")]

menu_items(p::SearchPage) = [MenuItem("Open Page", () -> visit!(editor(p.of), p.path), icon="open"), "-", file_items(editor(p.of), p.path)...]
menu_items(r::SearchRow) = begin
  ms = found!(r.of).matches
  r.i in eachindex(ms) || return ()
  m = ms[r.i]
  [MenuItem("Go to the Line", () -> visit!(editor(r.of), m.path, m), icon="look_at")]
end

menu_items(t::GalleryThumb) = begin
  p = item_at(t.of, t.i)
  p === nothing && return ()
  [MenuItem("Open", () -> open_item!(t.of, t.i), icon="open"), "-", file_items(editor(t.of), p.path)...]
end
menu_items(v::GalleryView) = [does(v, "Change the Size of the Pictures", :size, icon="fit")]

menu_items(r::MeasureRow) = begin
  v, i = r.of, r.i
  i in eachindex(v.data.measures) || return ()
  [does(v, "Delete Measure", (:delete, i), icon="delete", danger=true, off=fixed_page(v))]
end
menu_items(v::TakeoffView) =
  [does(v, "Set the Scale…", :scale, icon="measure", off=fixed_page(v)), does(v, "Choose a Plan…", :choose, icon="folder", off=fixed_page(v)),
   does(v, "Add a Measure", :add, icon="insert", off=fixed_page(v)), does(v, "Fit the Plan", :fit, icon="fit"),
   does(v, "Snap to the Plan's Lines", :snap, icon="magnet", ticked=v.snap)]
