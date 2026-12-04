# A SQLite database in the page: the names of its tables, and the rows of one
#
# A database file that the sidebar opens shows the names of its tables in a
# row at the top of the page, and the rows of one of them under it. The rows
# show as a CSV file's do: as wide as the window, with menus on the headings
# that sort them and show fewer of them. See "a CSV file in the page". The
# first table shows first. A click on another name shows that one, from the
# top. A view, which is a query that the database keeps with a name, has an
# eye in place of the table's picture. Names that don't fit on one row go on
# to the next.
#
# Ladder never changes a database: it opens the file for reading only. So a
# table has no fields to type in, and the top bar has a lock. When the
# database changes, as when an app writes to it, the table shows its new
# rows. The top bar says how many rows the table has, and how many show.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI WrapMode describe handled ishovered cursor redraw_in! Icon click_starts! click_ends!
@use "./database" => Databases
@use "../base" exports...
@use "../blocks/csv_view" exports...

export TableTab, TABLE_TAB_H, TABLE_TAB_GAP, table_tab_width, table_tab_rows, database_view, choose_table!

const TABLE_TAB_H = 28px     # how tall the name of a table is
const TABLE_TAB_GAP = 6px    # between two names, and between two rows of them
const TABS_UNDER = 10px   # between the names and the table
push!(BLOCK_ICONS, "database", "table", "eye")

"The name of a table or a view of a database, over its rows. A click shows that table."
@def mutable struct TableTab <: SemanticUI
  of::Any = nothing     # the FileView of the database
  name::String = ""
  view::Bool = false    # it's a view, and not a table
end

"How wide the name `t` is, with its picture and the room round them"
table_tab_width(t::TableTab) = 10px + 13px + 6px + measure(Face(SANS, "", 13px, colours.ink, false), t.name) + 12px

"True when the table of `t` is the one that shows"
chosen(t::TableTab) = chosen_table(t.of.path) == t.name

describe(t::TableTab) = begin
  on = chosen(t)
  Row(height(TABLE_TAB_H), padding(0px, 12px, 0px, 10px), radius(TABLE_TAB_H / 2), child_gap=6px, Alignment.Center, name="Table",
      background(on ? colours.chip : ishovered(t) ? colours.hover : clear), border(1px, :solid, on ? colours.chip_line : clear),
    Icon(t.view ? "eye" : "table", size=13px, color=on ? colours.ink : colours.dim),
    Box(label(t.name, 13px, color=on ? colours.ink : colours.dim)))
end

cursor(::TableTab) = :hand
onmouse(::TableTab, ::MouseMove) = handled
onkey(t::TableTab, ev::KeyPress{Keys.mouse_left}) = (click_starts!(t, ev); handled)
onkey(t::TableTab, ev::KeyRelease{Keys.mouse_left}) = click_ends!(() -> choose_table!(t.of, t.name), t, ev)

"Show the table `name` of the database that `v` shows, from its top"
choose_table!(v, name) = begin
  DB_CHOSEN[v.path] = name
  e = editor(v)
  e.scroll.offset = 0px
  redraw_in!(v, 0)
  handled
end

"""
The names in `tabs` on rows that are no wider than `wide`, and how tall the rows
are with the room under them
"""
table_tab_rows(tabs, wide) = begin
  lines, used = Vector{Any}[Any[]], 0px
  for t in tabs
    w = table_tab_width(t)
    !isempty(lines[end]) && used + w > wide && (push!(lines, Any[]); used = 0px)
    push!(lines[end], t)
    used += w + TABLE_TAB_GAP
  end
  rows = [Row(height(TABLE_TAB_H), child_gap=TABLE_TAB_GAP, Alignment.Center, line...) for line in lines]
  rows, length(lines) * TABLE_TAB_H + (length(lines) - 1) * TABLE_TAB_GAP + TABS_UNDER
end

"""
What the page of the database that `v` shows has: the names of its tables
and views, then the rows of the one that's chosen. Nothing for a file whose
name ends as a database's does, but isn't one. `note(words)` adds to what the
top bar says of the file.
"""
database_view(v, e, note) = begin
  Databases.isdatabase(v.path) || return nothing
  things, problem = database_things(v.path)
  s = current_sheet!(v, e)
  tabs = [node!(() -> TableTab(of=v, name=t.name), e, (:table_tab, v.path, t.name)) for t in things]
  for (tab, t) in zip(tabs, things)
    tab.of, tab.view = v, t.view
  end
  rows, high = table_tab_rows(tabs, e.width)
  s.above = isempty(tabs) ? 0px : high
  top = isempty(tabs) ? () : (Column(width(grow=grow), height(high), Alignment.Start, child_gap=TABLE_TAB_GAP, rows...),)
  why = isempty(s.table.problem) ? "" : s.table.problem
  if !isempty(why)
    return Column(width(grow=grow), Alignment.Start, top...,
                  Box(width(grow=grow), padding(30px, 0px), Text(why, size=13px, family=SANS, color=colours.dim, wrap=WrapMode.words)))
  end
  frame = sheet_view(v, e, note)
  Column(width(grow=grow), Alignment.Start, top..., frame)
end
