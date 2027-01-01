# A table of what's in a folder
#
# A folder that has no page of its own shows in the page as a table of its
# folders and files, as the home folder does, and so does a repository's page. A row for each folder and file that the sidebar lists, with
# its icon, its size and when it last changed. The icon is its kind. A
# folder's size is of every file in it, at any depth, and its time is when
# anything in it last changed: see `Folders.newest` and `Folders.sizes`. The one that
# changed last is at the top.
#
# A click on a heading opens the menu of its column, as a CSV file's table
# has: its two orders, and what shows fewer rows. The heading over the icons
# has a tick for each kind, as the Finder names it. The name has a field for
# words that it holds, and the size and the time each have two ends, like
# `10 MB` and `2 GB`, or `3 days ago` and `1 Nov 2026`. A column that shows fewer rows has a funnel by its heading,
# and a line over the rows says how many show. Return closes the menu and
# keeps what's typed, and esc puts back what the column had.
#
# A click on a folder opens it in the page, and a click on a file shows it. A
# right-click on a row shows the menu of the folder or the file. Its Rename puts a text
# field with the name in the row, as the sidebar does. A right-click where no
# row is shows the menu of the table's own folder: see "the menu of the folder".
# The folder is read again each second, so a new file gets its row.
#
# Letters that you type on the folder's page search the names of its rows:
# see "searching the table".

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" draw paint_key paint_key_pure load_icon render_svg
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI describe inputs window_of focus handled popup! close_popup! ishovered cursor redraw_in! TextInput Icon rect hittest
@use "../markdown" words
@use "../blocks/sheet" parts known shown
@use "../dates" => DatesRead
@use "./git" => Git
@use "./zip" => Zips
@use "./macfile" => MacFiles
@use "./folders" => Folders
@use "github.com/jkroso/URI.jl/FS" => FS FSObject AbstractDirectory
@use Colors: RGBA
@use Dates: Dates, Date, Day
@use "../base" exports...
@use "../additions" exports...
@use "../window/showed_before" ignored_shown in_tab! hidden!

@use "../flow" rows
@use "../blocks/calc_async" calc_slot! calc_run!
@use "../page/page_async" page_async page_load_state
@use "../fuzzy" FuzzyScratch fuzzy_query fuzzy_match match_runs
export search_text, search_shows, end_search!, table_scroll, FolderItem, FolderTable, FolderHead, FolderMenu, FolderOrder, FolderKind, FOLDER_COLUMNS, FOLDER_HEADS,
       FOLDER_ICON_W, FOLDER_COL_W, FOLDER_ROWS_FIRST, FOLDER_MENU_W, FOLDER_KEY, folder_table!,
       folder_items!, folder_sorted, read_size, day_edge, read_when, FOLDER_FIELD_HINTS, folder_field!,
       unread_field, folder_filtered, folder_was, field_keys, clear_filters!, folder_head, folder_part!,
       close_folder_menu!, field_help, folder_item_row, size_cell, Favourite, go_to_favourite!,
       TableRow, table_band, chosen_rows, on_name, RowDrag, DragCard, rows_dragged, drag_over, drop_folder,
       spring_target, spring_open!, row_drag_move!, SPRING_WAIT, show_row!, dropped_into, copy_into!

"A folder or a file in the table of a folder"
@def struct FolderItem
  path::String = ""
  object::Any = nothing   # its object, as the sidebar lists it
  folder::Bool = false
  kind::String = ""       # what the Finder calls its kind, like Folder or PNG image. Its icon shows it.
  size::Int = 0           # in bytes. A folder's is of every file in it, at any depth.
  sized::Bool = true      # its size is known. A folder's isn't while it's still being read, or when it isn't read, like ~/Library.
  when::Float64 = 0.0     # when it last changed, or 0 when macOS doesn't say. For a folder, when anything in it did.
  known::Bool = true      # its time is known. A folder's isn't while it's still being read.
end

"""
The row of a folder's table for a folder or a file in it. Its clicks and drags
are the table's: see "choosing rows".
"""
@def mutable struct TableRow <: SemanticUI
  table::Any = nothing   # the FolderTable that it's on
  path::String = ""
  parts::Any = ()        # what the row shows, from the left
  name::String = ""
  icon::String = ""
  dim::Bool = false
  size_words::String = ""
  modified::String = ""
  marks::Any = ()
  renamed::Bool = false
end

const RankedItems = typeof(view(FolderItem[], Int[]))

"The table of the folders and files in the folder at `path`, with the column that it's sorted by, and what shows fewer rows"
@def mutable struct FolderTable <: SemanticUI
  path::String = ""
  rows::Dict{Any,TableRow} = Dict{Any,TableRow}()   # each row, by (:item, its path)
  chosen::Set{String} = Set{String}()            # the paths of the rows that are chosen
  last::String = ""                              # the path of the row that was chosen last, which a click with ⇧ chooses from
  press::Any = nothing                           # where the mouse button went down: (path, at, more, before). See "choosing rows".
  band::Bool = false                             # the mouse has moved far enough since then to draw a box
  moved::Tuple{Float64,Float64} = (0.0, 0.0)     # how far it has moved
  shown::Vector{String} = String[]               # the paths of the rows that show, from the top
  laid::UnitRange{Int} = 1:0                    # rows near the viewport, excluding any distant rename field
  buttons::Dict{Any,PageButton} = Dict{Any,PageButton}()
  items::Vector{FolderItem} = FolderItem[]       # each folder and file in the folder, as it was read last
  read::Float64 = 0.0                            # when the folder was read
  sort::Symbol = :when                           # the column that the table is sorted by: :name, :kind, :size or :when
  desc::Bool = true                              # Z, the largest or the newest first
  heads::Dict{Symbol,Any} = Dict{Symbol,Any}()   # the heading of each column
  every::Bool = false                            # it shows every row, not only the first ones
  hidden::Bool = false                           # it listed the hidden files and folders when it was read
  kinds::Set{String} = Set{String}()             # the kinds that are ticked in the menu of the kinds. With none, every kind shows.
  fields::Dict{Symbol,Any} = Dict{Symbol,Any}()  # the text fields of the menus: :name, :size_lo, :size_hi, :when_lo and :when_hi
  asking::Symbol = :none                         # the column whose menu is open
  was::Any = nothing                             # what that column had when its menu opened, which esc puts back
  parts::Dict{Any,Any} = Dict{Any,Any}()         # the menu, and its orders and kinds
  kindof::Dict{String,String} = Dict{String,String}()   # what macOS called the kind of each thing, by its path
  bytes::Int = -1                                # what the folder holds, at any depth, hidden files too, or -1 while that isn't known
  pending::Union{Nothing,Function} = nothing   # the current read, with no reference to the table or editor
  items_ver::Int = 0
  subtitle::Union{Nothing,Tuple{NTuple{3,Int},String}} = nothing  # listing revision, item count and total bytes
  all_known::Bool = false
  filtered_items::Vector{FolderItem} = FolderItem[]  # column order and filters, before typing a search
  search_names::Vector{String} = String[]           # display names in that order, collected on the first keystroke
  view_key::Any = nothing
  view_items::Union{Vector{FolderItem},RankedItems} = FolderItem[]
  search::Any = nothing                          # the field of the letters typed to search the names, once a search has started: see "searching the table"
  letters::Vector{Char} = Char[]                 # the current search without spaces
  hits::Dict{String,Vector{Int}} = Dict{String,Vector{Int}}()   # the places to show in bold, for rows that have come into view
  ranked::Vector{NTuple{3,Int}} = NTuple{3,Int}[]   # negative score, name length and index in filtered_items
  searched::String = ""                          # what the search had in the last frame, so that a change chooses its best row again
  shown_key::Any = nothing                       # (view_key, every) for which `t.shown` was last built
  item_by_path::Dict{String,FolderItem} = Dict{String,FolderItem}()   # O(1) lookup for `folder_item`
  item_index_ver::Int = -1
  doc_top::Float64 = 0.0                         # table's document-relative top (screen top + scroll offset) for accurate row culling
  last_scroll::Float64 = 0.0                     # scroll offset when `rect(t)` was last laid out
  has_doc_top::Bool = false
end

"The heading of a column of a folder's table. A click on it opens the column's menu."
@def mutable struct FolderHead <: SemanticUI
  table::Any = nothing   # the FolderTable that it's on
  key::Symbol = :name    # :name, :kind, :size or :when
end

"The menu of a column of a folder's table: its two orders, and what shows fewer rows"
@def mutable struct FolderMenu <: SemanticUI
  table::Any = nothing
end

"One of the two orders in the menu of a column of a folder's table"
@def mutable struct FolderOrder <: SemanticUI
  table::Any = nothing
  desc::Bool = false   # Z, the largest or the newest first
end

"A kind in the menu of the kinds of a folder's table, with its icon. A click ticks it, or takes the tick away."
@def mutable struct FolderKind <: SemanticUI
  table::Any = nothing
  kind::String = ""
  icon::String = "file"
  count::Int = 0
end

"The columns of a folder's table, from the left. The kind is the column of icons."
const FOLDER_COLUMNS = (:kind, :name, :size, :when)
"The words of each heading of a folder's table. The heading of the icons has an icon."
const FOLDER_HEADS = Dict(:name => "Name", :size => "Size", :when => "Modified")
"How wide the column of icons is"
const FOLDER_ICON_W = 16px
"How wide the columns of sizes and times are"
const FOLDER_COL_W = 90px
"How many rows a folder's table shows before the button that shows them all"
const FOLDER_ROWS_FIRST = 100
"How wide the menu of a column of a folder's table is"
const FOLDER_MENU_W = 260px
"The key of the popup of that menu"
const FOLDER_KEY = :folder_column
# The app that's built has only the icons that it loaded when it was made
push!(BLOCK_ICONS, "files", "funnel-fill")

"The table of the folder at `path`, for a part of a page that `owner` draws. It keeps its order and what it shows while the window is open."
folder_table!(e, owner, path) = get!(() -> own!(owner, FolderTable(path=path)), e.nodes, (:folder_table, path))

"A worker-safe listing of a regular directory, or nothing for a custom entries method."
function table_reader end

# Capture the names already known to the table once per request, never on a polling frame.
table_job(reader, path, kindof) = () -> try
  read_items(path, reader(), kindof; parallel=true)
catch err
  @warn "Could not refresh folder" path exception=(err, catch_backtrace())
  nothing
end

"""
Read the folder of the table `t` again: the folders and files that the
sidebar lists, each with its kind, its size and when it last changed. A
folder's size and time are of everything in it. It's read a second after it
was last read, or at once when the sidebar starts or stops listing hidden files.
It also adds up what the whole folder holds, as the Finder does, with the
hidden folders and files that the table leaves out.
"""
folder_items!(e, t::FolderTable; defer=false) = begin
  current = t.hidden == e.hidden && t.read > Folders.changed()
  current && t.pending === nothing && time() - t.read < 1 && return t.items
  # A direct read after e.g. creating a file must include it immediately.
  # During a redraw, keep the previous rows usable while a large directory is read.
  background = defer && page_async(e)
  current && background || (t.pending = nothing)
  if t.pending === nothing
    t.read, t.hidden = time(), e.hidden
    d = try object(e, t.path) catch; nothing end
    large = length(t.items) > FOLDER_ROWS_FIRST || (e.folder == t.path &&
      (length(e.listed) > FOLDER_ROWS_FIRST || page_load_state(e).pending_list_task !== nothing))
    reader = background && large && d isa AbstractDirectory ? table_reader(e, d) : nothing
    if reader === nothing
      found = d isa AbstractDirectory ? Base.invokelatest(entries, e, d) : FSObject[]
      return show_items!(t, read_items(t.path, found, t.kindof))
    end
    t.pending = table_job(reader, t.path, copy(t.kindof))
  end
  slot = calc_slot!(e, (:folder_read, t.path))
  result, ready = calc_run!(slot, t.read, t.pending, e; fallback=()->nothing)
  ready || return t.items
  t.pending = nothing
  t.read = time()
  result === nothing ? t.items : show_items!(t, result)
end

# Asking macOS for localized type names dominates a cold listing. Each worker
# writes its own slots. Only the parent task ever updates the dictionary.
read_kinds!(kindof, paths, found) = begin
  missing = [i for i in eachindex(paths) if !haskey(kindof, paths[i]) && !(found[i] isa FS.SymLink)]
  length(missing) >= FOLDER_ROWS_FIRST || return
  names = Vector{String}(undef, length(missing))
  Threads.@threads for j in eachindex(missing)
    names[j] = MacFiles.finder_kind(paths[missing[j]])
  end
  for (j, i) in enumerate(missing)
    kindof[paths[i]] = names[j]
  end
end

"Read file metadata without touching any UI state."
read_items(root, found, kindof; parallel=false) = begin
  paths = String[joinpath(root, o.path.name) for o in found]
  # What the table leaves out, like hidden files, still counts in the folder's size. With a folder in it that
  # isn't read, like ~/Library, that size is never known, so its hidden folders, like ~/.julia, aren't read for it.
  path_set = Set(paths)
  out = try String[p for p in readdir(root, join=true, sort=false) if !(p in path_set)] catch; String[] end
  whole = !any(Folders.unread, [paths; out])
  stats = whole ? [(p, try lstat(p) catch; nothing end) for p in out] : []
  out_folders = [p for (p, st) in stats if st !== nothing && isdir(st)]
  # When anything in each folder last changed, for the folders that have been read
  dir_paths = String[paths[i] for i in eachindex(paths) if found[i] isa AbstractDirectory]
  append!(dir_paths, out_folders)
  deep = Folders.newest(root, dir_paths)
  # How big each folder is, for the folders that have been read to the end
  bytes = Folders.sizes(root)
  length(kindof) > 10_000 && empty!(kindof)
  parallel && read_kinds!(kindof, paths, found)
  items = FolderItem[]
  sizehint!(items, length(paths))
  for i in eachindex(paths)
    path = paths[i]
    o = found[i]
    folder = o isa AbstractDirectory
    # A link to a web page leads to no file, so its size and time are the link's own
    link = web_link(o) !== nothing
    # macOS can refuse to say, as it does for the Trash before Ladder has Full Disk Access
    st = try link ? lstat(path) : stat(path) catch; nothing end
    own = st === nothing ? 0.0 : st.mtime
    kind = link ? "Web link" : get!(() -> MacFiles.finder_kind(path), kindof, path)
    sz = folder ? get(bytes, path, 0) : st === nothing ? 0 : Int(st.size)
    sized = !folder || haskey(bytes, path)
    when = folder ? max(own, get(deep, path, 0.0)) : own
    known_t = !folder || haskey(deep, path)
    push!(items, invoke(FolderItem, Tuple{String,Any,Bool,String,Int,Bool,Float64,Bool},
                        path, o, folder, kind, sz, sized, when, known_t))
  end
  known = whole && all(it -> it.sized, items) && all(p -> haskey(bytes, p), out_folders)
  total = !known ? -1 : sum(it -> it.size, items, init=0) + sum(p -> bytes[p], out_folders, init=0) +
    sum(((p, st),) -> st === nothing || isdir(st) ? 0 : Int(st.size), stats, init=0)
  (; items, paths, kindof, total, all_known=all(it -> it.sized && it.known, items))
end

"Apply one complete listing, preserving selections made while the worker ran."
show_items!(t, result) = begin
  t.items, t.kindof = result.items, result.kindof
  t.bytes, t.all_known = result.total, result.all_known
  intersect!(t.chosen, result.paths)
  t.items_ver += 1
  t.items
end

"The folders and files of the table `t`, in the order of the column that it's sorted by. Rows with the same value keep the sidebar's order."
folder_sorted(t::FolderTable) = begin
  # Ask each object for its display name just once, even for a custom directory.
  keys = if t.sort == :name
    String[lowercase(entry_name(it.object)) for it in t.items]
  elseif t.sort == :kind
    [lowercase(it.kind) for it in t.items]
  elseif t.sort == :size
    [it.sized ? it.size : -1 for it in t.items]
  else
    [it.when for it in t.items]
  end
  t.items[sortperm(keys, rev=t.desc)]
end

# --- what shows fewer rows ---

"""
The bytes that `text` says, as the Finder counts them, in thousands: `300` or
`300 bytes`, `48 KB`, `1.5 MB`, `2 GB`, `1 TB`, or `500k`. It's nothing when the
text says no size.
"""
read_size(text::AbstractString) = begin
  m = match(r"^\s*(\d+(?:\.\d+)?|\.\d+)\s*([a-zA-Z]*)\s*$", text)
  m === nothing && return nothing
  unit = lowercase(m[2])
  scale = unit in ("", "b", "byte", "bytes") ? 1 : unit in ("k", "kb") ? 1_000 : unit in ("m", "mb") ? 1_000_000 :
          unit in ("g", "gb") ? 1_000_000_000 : unit in ("t", "tb") ? 1_000_000_000_000 : nothing
  scale === nothing ? nothing : round(Int, parse(Float64, m[1]) * scale)
end

"The start of the day `d` in the Mac's time zone, in seconds, or its end when `upto` is true"
day_edge(d::Date, upto::Bool) = begin
  upto && return day_edge(d + Day(1), false) - 0.001
  tm = Libc.TmStruct()
  tm.year, tm.month, tm.mday = Dates.year(d) - 1900, Dates.month(d) - 1, Dates.day(d)
  tm.hour, tm.min, tm.sec, tm.isdst = 0, 0, 0, -1
  Libc.time(tm)
end

"""
The time that `text` says, in seconds, as the Modified column writes times:
`just now`, `5 min ago`, `3 h ago`, `today`, `yesterday`, `4 days ago`, `2 weeks
ago`, `6 months ago`, or a day like `1 Nov 2026`. `ago` can be left out. A day is
its start, or its end when `upto` is true, so a day at both ends shows that
day. It's nothing when the text says no time.
"""
read_when(text::AbstractString, upto::Bool; now::Real=time()) = begin
  w = lowercase(strip(text))
  isempty(w) && return nothing
  w in ("now", "just now") && return Float64(now)
  today = DatesRead.day(now)
  w == "today" && return day_edge(today, upto)
  w == "yesterday" && return day_edge(today - Day(1), upto)
  m = match(r"^(\d+(?:\.\d+)?)\s*([a-z]+)(?:\s+ago)?$", w)
  if m !== nothing
    u = m[2]
    secs = u in ("s", "sec", "secs", "second", "seconds") ? 1 : u in ("m", "min", "mins", "minute", "minutes") ? 60 :
           u in ("h", "hr", "hrs", "hour", "hours") ? 3600 : u in ("d", "day", "days") ? 86400 :
           u in ("w", "wk", "wks", "week", "weeks") ? 7 * 86400 : u in ("mo", "mos", "month", "months") ? 30 * 86400 :
           u in ("y", "yr", "yrs", "year", "years") ? 365 * 86400 : nothing
    secs === nothing || return now - parse(Float64, m[1]) * secs
  end
  d = DatesRead.day(w; today, year=:past)
  d === nothing ? nothing : day_edge(d, upto)
end

"What's typed in the field `key` of the menus of the table `t`"
field_text(t::FolderTable, key::Symbol) = (f = get(t.fields, key, nothing); f === nothing ? "" : f.text)

"The words that each field of the menus of a folder's table shows before anything is typed in it"
const FOLDER_FIELD_HINTS = Dict(:name => "Contains…", :size_lo => "10 MB", :size_hi => "2 GB", :when_lo => "3 days ago", :when_hi => "1 Nov 2026")

"The text field `key` of the menus of the table `t`"
folder_field!(t::FolderTable, key::Symbol) = get!(t.fields, key) do
  own!(t, TextInput(placeholder=FOLDER_FIELD_HINTS[key], font_family=SANS, font_size=13px,
                    look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text)))
end

"True when something is typed in the field `key` of the table `t` that it can't read: a size field needs a size, and a time field a time"
unread_field(t::FolderTable, key::Symbol) = begin
  text = strip(field_text(t, key))
  isempty(text) && return false
  key in (:size_lo, :size_hi) ? read_size(text) === nothing :
  key in (:when_lo, :when_hi) ? read_when(text, key == :when_hi) === nothing : false
end

"True when the column `key` of the table `t` shows fewer rows"
narrowed(t::FolderTable, key::Symbol) =
  key == :name ? !isempty(strip(field_text(t, :name))) :
  key == :kind ? !isempty(t.kinds) :
  key == :size ? read_size(field_text(t, :size_lo)) !== nothing || read_size(field_text(t, :size_hi)) !== nothing :
  key == :when ? read_when(field_text(t, :when_lo), false) !== nothing || read_when(field_text(t, :when_hi), true) !== nothing : false

"True when any column of the table `t` shows fewer rows"
narrowed(t::FolderTable) = any(k -> narrowed(t, k), FOLDER_COLUMNS)

"""
The folders and files of `items` that the menus of the table `t` let show: a
name that holds the words typed, a kind that's ticked, and a size and a time
between the two ends. A folder whose size or time isn't known yet doesn't show
while its column has an end.
"""
folder_filtered(t::FolderTable, items) = begin
  words = lowercase(strip(field_text(t, :name)))
  slo, shi = read_size(field_text(t, :size_lo)), read_size(field_text(t, :size_hi))
  wlo, whi = read_when(field_text(t, :when_lo), false), read_when(field_text(t, :when_hi), true)
  sizing, timing = slo !== nothing || shi !== nothing, wlo !== nothing || whi !== nothing
  isempty(words) && isempty(t.kinds) && !sizing && !timing && return items
  filter(items) do it
    (isempty(words) || occursin(words, lowercase(entry_name(it.object)))) &&
    (isempty(t.kinds) || it.kind in t.kinds) &&
    (!sizing || it.sized && (slo === nothing || it.size >= slo) && (shi === nothing || it.size <= shi)) &&
    (!timing || it.known && it.when > 0 && (wlo === nothing || it.when >= wlo) && (whi === nothing || it.when <= whi))
  end
end

"What the column `key` of the table `t` has, for esc to put back"
folder_was(t::FolderTable, key::Symbol) =
  key == :kind ? copy(t.kinds) : [field_text(t, f) for f in field_keys(key)]

"The fields of the menu of the column `key`"
field_keys(key::Symbol) = key == :name ? (:name,) : key == :size ? (:size_lo, :size_hi) : key == :when ? (:when_lo, :when_hi) : ()

"Put back in the column `key` of the table `t` what `folder_was` gave"
put_back!(t::FolderTable, key::Symbol, was) = begin
  if key == :kind
    t.kinds = was
  else
    for (f, text) in zip(field_keys(key), was)
      field = folder_field!(t, f)
      field.text = text
      field.cursor = field.anchor = length(text)
    end
  end
  nothing
end

"Show every row of the table `t` again: take away what's typed in its menus, and the ticks of its kinds"
clear_filters!(t::FolderTable) = begin
  for f in values(t.fields)
    f.text = ""
    f.cursor = f.anchor = 0
  end
  empty!(t.kinds)
  nothing
end

# --- the headings and their menus ---

"The heading of the column `key` of the table `t`"
folder_head(t::FolderTable, key::Symbol) = get!(() -> own!(t, FolderHead(table=t, key=key)), t.heads, key)

"A part of the menus of the table `t`, kept under `key`"
folder_part!(make, t::FolderTable, key) = get!(() -> own!(t, make()), t.parts, key)

describe(h::FolderHead) = begin
  t = h.table
  on = t.sort == h.key
  lit = ishovered(h) || t.asking == h.key
  fewer = narrowed(t, h.key)
  # Over the icons there's room for one mark: the funnel, the arrow of the order, or two files, so the heading shows that it opens
  if h.key == :kind
    mark = fewer ? Icon("funnel-fill", size=10px, color=colours.accent) :
           on ? Icon(t.desc ? "chevron-down" : "chevron-up", size=9px, color=colours.ink) :
           Icon(lit ? "chevron-down" : "files", size=lit ? 9px : 11px, color=lit ? colours.ink : colours.faint)
    return Row(fixed(FOLDER_ICON_W), height(grow=grow), Alignment.Center, justify=Alignment.Center, name="Heading", mark)
  end
  # The funnel of a column that shows fewer rows, and the arrow of its order. With neither, the mouse over the heading shows that it opens.
  marks = ((fewer ? (Icon("funnel-fill", size=9px, color=colours.accent),) : ())...,
           (on ? (Icon(t.desc ? "chevron-down" : "chevron-up", size=9px, color=colours.ink),) :
            lit && !fewer ? (Icon("chevron-down", size=9px, color=colours.faint),) : ())...)
  # The words are in a Box of their own, so they're as wide as they are and don't fill the heading
  parts = (Box(label(FOLDER_HEADS[h.key], 11px, color=fewer ? colours.accent : on || lit ? colours.ink : colours.dim)), marks...)
  # Words go at the left of their column and numbers at the right. The marks go on the side away from the column's edge, so they don't push the words.
  left = h.key == :name
  Row(left ? width(grow=grow) : fixed(FOLDER_COL_W), height(grow=grow), Alignment.Center,
      child_gap=4px, name="Heading", justify=left ? Alignment.Start : Alignment.End, (left ? parts : reverse(parts))...)
end

cursor(::FolderHead) = :hand

onkey(h::FolderHead, ev::KeyPress{Keys.mouse_left}) = begin
  t, key = h.table, h.key
  t.asking, t.was = key, folder_was(t, key)
  menu = folder_part!(() -> FolderMenu(table=t), t, :menu)
  e = editor(t)
  # A click outside the menu closes it and keeps what's chosen
  popup!(ev.window, menu, anchor=h, placement=:below, gap=4px, width=FOLDER_MENU_W, key=FOLDER_KEY,
         onclose=() -> (t.asking = :none; focus(e)), theme=component_theme(e.zoom))
  # The first field takes the keyboard, with the caret after what it has
  fields = field_keys(key)
  if !isempty(fields)
    f = folder_field!(t, first(fields))
    f.cursor = f.anchor = length(f.text)
    focus(f)
  end
  redraw_in!(t, 0)
  handled
end

"Close the menu of the table `t`, and give the keyboard back to the page"
close_folder_menu!(t::FolderTable) = begin
  t.asking = :none
  w = window_of(t)
  w === nothing || close_popup!(w, FOLDER_KEY)
  focus(editor(t))
  handled
end

"The words of the order of the column `key` that puts Z, the largest or the newest first when `desc` is true"
order_words(key::Symbol, desc::Bool) =
  key == :size ? (desc ? "Largest first" : "Smallest first") :
  key == :when ? (desc ? "Newest first" : "Oldest first") : (desc ? "Z–A" : "A–Z")

"How to write in the fields of the column `key`"
field_help(key::Symbol) =
  key == :size ? "Like 500 KB, 10 MB or 1.5 GB" :
  key == :when ? "Like 3 days ago or 1 Nov 2026" : ""

describe(m::FolderMenu) = begin
  t, c = m.table, found_colours()
  key = t.asking
  section(words) = Row(width(grow=grow), height(22px), padding(8px, 0px), Alignment.Center, label(words, 10px, color=c.dim, weight="Semibold"))
  field(f) = Box(width(grow=grow), height(28px), padding(8px, 0px), radius(6px), border(1px, :solid, unread_field(t, f) ? git_colour(:deleted) : c.line),
                 background(c.frame), folder_field!(t, f))
  # A field of one end of the size or the time, with its name before it
  end_field(words, f) = Row(width(grow=grow), padding(4px, 2px), child_gap=8px, Alignment.Center,
                            Box(fixed(52px), label(words, 12px, color=unread_field(t, f) ? git_colour(:deleted) : c.dim)), field(f))
  # It's clipped, so a long line can't make the menu wider than its frame
  help = Row(width(grow=grow), padding(8px, 4px), clip=true, Box(label(field_help(key), 11px, color=c.dim)))
  fewer = if key == :name
    (section("NAME HAS"), Box(width(grow=grow), padding(4px, 2px), field(:name)))
  elseif key == :kind
    counts, icons = Dict{String,Int}(), Dict{String,String}()
    for it in t.items
      counts[it.kind] = get(counts, it.kind, 0) + 1
      get!(() -> entry_icon(it.object), icons, it.kind)
    end
    rows = map(sort!(collect(keys(counts)), by=lowercase)) do kind
      r = folder_part!(() -> FolderKind(table=t, kind=kind), t, (:kind, kind))
      r.count, r.icon = counts[kind], icons[kind]
      r
    end
    (section("SHOW"), rows...)
  elseif key == :size
    (section("SIZE"), end_field("At least", :size_lo), end_field("At most", :size_hi), help)
  else
    (section("MODIFIED"), end_field("From", :when_lo), end_field("To", :when_hi), help)
  end
  Box(width(grow=grow), padding(6px), radius(8px), background(c.frame), border(1px, :solid, c.line),
      shadow(0, 6, 16, c.shade), name="Column menu",
    Column(width(grow=grow), Alignment.Start,
      section("SORT"), folder_part!(() -> FolderOrder(table=t, desc=false), t, (:order, false)),
      folder_part!(() -> FolderOrder(table=t, desc=true), t, (:order, true)),
      Box(width(grow=grow), height(13px), Alignment.Center, Box(width(grow=grow), height(1px), background(c.rule))),
      fewer...))
end

# The menu sees a key before its text field does. Return keeps what's typed, and esc puts back what the column had.
onkey(m::FolderMenu, ev::KeyPress{Keys.enter}) = unmodified(ev) ? close_folder_menu!(m.table) : nothing
onkey(m::FolderMenu, ev::KeyPress{Keys.escape}) = begin
  unmodified(ev) || return nothing
  t = m.table
  t.asking == :none || put_back!(t, t.asking, t.was)
  close_folder_menu!(t)
end
# Tab goes from one end of the size or the time to the other
onkey(m::FolderMenu, ev::KeyPress{Keys.tab}) = begin
  t = m.table
  fields = field_keys(t.asking)
  length(fields) == 2 || return nothing
  w = ev.window
  at = findfirst(f -> haskey(t.fields, f) && w.focus === t.fields[f], fields)
  next = folder_field!(t, fields[at == 1 ? 2 : 1])
  next.cursor, next.anchor = length(next.text), 0   # what it has is chosen, so typing takes its place
  focus(next)
  handled
end

describe(r::FolderOrder) = begin
  t, c = r.table, found_colours()
  on = t.sort == t.asking && t.desc == r.desc
  Row(width(grow=grow), height(28px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(on || ishovered(r) ? c.pick : c.frame),
    Icon(r.desc ? "chevron-down" : "chevron-up", size=10px, color=on ? c.ink : c.dim),
    label(order_words(t.asking, r.desc), 13px, color=on ? c.ink : c.dim, weight=on ? "Semibold" : ""))
end

cursor(::FolderOrder) = :hand
onmouse(::FolderOrder, ::MouseMove) = handled
onkey(r::FolderOrder, ::KeyPress{Keys.mouse_left}) = (t = r.table; t.asking == :none || ((t.sort, t.desc) = (t.asking, r.desc)); handled)

describe(r::FolderKind) = begin
  t, c = r.table, found_colours()
  on = r.kind in t.kinds
  Row(width(grow=grow), height(26px), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(ishovered(r) ? c.pick : c.frame),
    Box(fixed(10px), (on ? (Icon("check", size=10px, color=c.ink),) : ())...),
    Box(fixed(14px), Icon(r.icon, size=13px, color=on || isempty(t.kinds) ? c.ink : c.dim)),
    Box(width(grow=grow), Alignment.Start, clip_x=true,
      label(r.kind, 13px, color=on || isempty(t.kinds) ? c.ink : c.dim, weight=on ? "Semibold" : "")),
    Box(label(commas(r.count), 11px, color=c.dim)))
end

cursor(::FolderKind) = :hand
onmouse(::FolderKind, ::MouseMove) = handled
# A click ticks the kind, or takes the tick away. With every kind ticked, or none, every row shows.
onkey(r::FolderKind, ::KeyPress{Keys.mouse_left}) = begin
  t = r.table
  r.kind in t.kinds ? delete!(t.kinds, r.kind) : push!(t.kinds, r.kind)
  length(t.kinds) == length(unique(it.kind for it in t.items)) && empty!(t.kinds)
  handled
end

# --- the rows ---

# Rasterize the whole icon even when the exposed strip of a scroll cuts
# through it. Clipping the SVG paths changes their antialiased edges.
@def mutable struct RowIcon <: SemanticUI
  icon::Icon = Icon()
end

describe(i::RowIcon) = describe(i.icon)
inputs(i::RowIcon) = inputs(i.icon)
paint_key(i::RowIcon, ui) = paint_key(i.icon, ui)
paint_key_pure(::RowIcon) = true

draw(ctx, size, ui::ConcreteRect, i::RowIcon) = begin
  Skia.sk_canvas_save(ctx)
  try
    Skia.sk_canvas_translate(ctx, Float32(num(ui.left)), Float32(num(ui.top)))
    cached_overlay(ctx, :folder_row_icon, 0, 0, num(ui.width), num(ui.height), inputs(i)) do canvas
      data = load_icon(i.icon.name)
      render_svg(canvas, 0px, 0px, ui.width, ui.height, data.paths, data.viewbox, i.icon.color)
    end
  finally
    Skia.sk_canvas_restore(ctx)
  end
end

"""
The row of the table `t` for the folder or the file `it`: its icon, which
shows its kind, its name, its size, and when it changed. While it's renamed,
a text field with its name is where the name was.
"""
folder_item_row(t::FolderTable, e, it::FolderItem) = begin
  o = it.object
  r = get!(() -> own!(t, TableRow(table=t, path=it.path)), t.rows, (:item, it.path))
  r.name = o === nothing ? "" : entry_name(o)   # a link that's being made has no object yet
  if !isempty(t.letters) && o !== nothing && !haskey(t.hits, it.path)
    match = fuzzy_match(r.name, t.letters)
    match === nothing || (t.hits[it.path] = match[2])
  end
  r.icon = o === nothing ? "link-45deg" : entry_icon(o)
  r.dim = ishidden(r.name) || ignored_shown(e, it.path)
  r.size_words = o === nothing ? "" : size_cell(it)
  r.modified = !it.known ? "Reading…" : it.when > 0 ? Git.ago(it.when) : ""
  r.renamed = renaming(e, :table) == it.path
  r.marks = r.renamed || o === nothing ? () : entry_marks(e, o)
  r
end

# The field and extension marks have their own changing contents. Ordinary
# rows can keep their layout while the mouse moves over other rows.
inputs(r::TableRow) = begin
  (r.renamed || r.marks !== ()) && return nothing
  t = r.table::FolderTable
  e = editor(t)
  (r.name, r.icon, r.dim, r.size_words, r.modified, get(t.hits, r.path, nothing),
   r.path in t.chosen, r.path == drag_over(e), t.band || rows_dragged(e),
   colours.ink, colours.dim, colours.faint, colours.accent, colours.active, colours.hover)
end

describe(r::TableRow) = begin
  t = r.table::FolderTable
  e = editor(t)
  ink = r.dim ? colours.dim : colours.ink
  hits = get(t.hits, r.path, nothing)
  words = r.renamed ?
    Box(width(grow=grow), height(22px), padding(5px, 0px), radius(4px), Alignment.Start, background(colours.bg),
        border(1px, :solid, colours.accent), renamer(e)) :
    hits === nothing ? Box(label(r.name, 13px, color=ink)) :
    # The letters that the search found are bold
    Box(Row(Alignment.Start, (Box(label(part, 13px, color=ink, weight=hit ? "Bold" : "")) for (part, hit) in match_runs(r.name, hits))...))
  parts = r.parts = (
    Box(width(FOLDER_ICON_W), RowIcon(icon=Icon(r.icon, size=14px, color=colours.dim))),
    with_children!(Row(width(grow=grow), height(grow=grow), clip=true, child_gap=8px, words), r.marks),
    Box(fixed(FOLDER_COL_W), Alignment.End, Box(label(r.size_words, 12px, color=colours.faint))),
    Box(fixed(FOLDER_COL_W), Alignment.End, Box(label(r.modified, 12px, color=colours.faint))))
  # Chosen rows share a background behind them. Only the drop target has a visible border.
  into = r.path == drag_over(e)
  dragging = t.band || rows_dragged(e)
  Row(width(grow=grow), height(PAGE_ROW_H), padding(8px, 0px), radius(6px), child_gap=8px, clip=true, name="Line",
      background(into ? colours.active : !(r.path in t.chosen) && !dragging && ishovered(r) ? colours.hover : clear),
      border(1px, :solid, into ? colours.accent : clear), parts...)
end

cursor(::TableRow) = :hand

"What the table says of the size of `it`: nothing for a folder that Ladder doesn't read, like ~/Library"
size_cell(it::FolderItem) = it.sized ? Zips.size_words(it.size) : Folders.unread(it.path) ? "" : "Reading…"

"Cached sorted and filtered items for `t` so mouse moves and redraws don't re-sort or re-parse filters every frame."
folder_view_items(t::FolderTable) = begin
  wl, wh = field_text(t, :when_lo), field_text(t, :when_hi)
  bucket = (isempty(wl) && isempty(wh)) ? 0 : floor(Int, time() / 30)
  typed = search_text(t)
  columns = (t.items_ver, t.sort, t.desc, isempty(t.kinds) ? UInt(0) : hash(t.kinds),
    field_text(t, :name), field_text(t, :size_lo), field_text(t, :size_hi), wl, wh, bucket)
  key = (columns, typed)
  t.view_key == key && return t.view_items
  same = t.view_key !== nothing && t.view_key[1] == columns
  if !same
    t.filtered_items = folder_filtered(t, folder_sorted(t))
    empty!(t.search_names)
  end
  narrow = same && !isempty(strip(t.view_key[2])) && startswith(typed, t.view_key[2])
  items = search_items(t, t.filtered_items, typed, narrow)
  t.view_key = key
  t.view_items = items
  items
end

describe(t::FolderTable) = begin
  e = editor(t)
  folder_items!(e, t; defer=true)
  redraw_in!(e, t.all_known ? 4.0 : 1.0)   # 1s while folder sizes load, 4s once settled
  if isempty(t.items)
    empty!(t.shown)
    t.laid = 1:0
    empty!(t.rows)
    note = t.pending === nothing ? "This folder is empty." : "Reading…"
    table = Column(width(grow=grow), Alignment.Start, name="Table")
    search_shows(t) && with_children!(table, (search_line(t, 0),))
    return with_children!(table, (page_note(note),))
  end
  items = folder_view_items(t)
  # A search that changed chooses the row that matches best, which Return opens
  typed = search_text(t)
  if typed != t.searched
    t.searched = typed
    search_has_keys(t) && (t.chosen = isempty(items) || isempty(strip(typed)) ? Set{String}() : Set([first(items).path]))
  end
  shown = t.every ? items : @view items[1:min(FOLDER_ROWS_FIRST, end)]
  skey = (t.view_key, t.every)
  if t.shown_key != skey
    t.shown = [it.path for it in shown]
    t.shown_key = skey
  end
  more = length(items) - length(shown)
  # The button can come up where the window doesn't hear it, like over a menu
  w = window_of(e)
  t.press === nothing || w === nothing || Keys.mouse_left in w.keys || let_go!(t)
  # The headings are over the rows' icons and words
  heads = Row(width(grow=grow), height(24px), padding(8px, 0px), child_gap=8px, name="Headings",
    (folder_head(t, k) for k in FOLDER_COLUMNS)...)
  # While a menu shows fewer rows, a line says how many show, with a button that shows them all again
  fewer = narrowed(t) ?
    (Row(width(grow=grow), height(PAGE_ROW_H), padding(8px, 0px), child_gap=10px, Alignment.Center, name="Shown",
       Box(label(isempty(items) ? "Nothing in this folder matches" : "$(commas(length(items))) of $(commas(length(t.items))) show", 12px, color=colours.dim)),
       page_button!(t, :clear, _ -> (clear_filters!(t); nothing), icon="funnel", words="Show All")),) : ()
  n_shown = length(shown)
  row_nodes = Any[]
  rows(ks) = chosen_shapes([folder_item_row(t, e, shown[k]) for k in ks], [shown[k].path in t.chosen for k in ks], colours.select)
  lo, hi = 1, n_shown
  if n_shown > 40
    s = table_scroll(t.parent)
    scroll_y = num(s.offset)
    r_t = rect(t)
    if r_t !== nothing
      t.doc_top = num(r_t.top) + t.last_scroll
      t.has_doc_top = true
    end
    t.last_scroll = scroll_y
    header_h = (search_shows(t) ? num(PAGE_ROW_H) + 8.0 : 0.0) + 25.0 + (narrowed(t) ? num(PAGE_ROW_H) : 0.0)
    rows_y = (t.has_doc_top ? t.doc_top : num(above_page(e)) + num(PAGE_TOP)) - scroll_y + header_h
    _, win_h = window_size(e)
    row_h = num(PAGE_ROW_H)
    lo = clamp(floor(Int, (-250.0 - rows_y) / row_h) + 1, 1, n_shown)
    hi = clamp(ceil(Int, (num(win_h) + 250.0 - rows_y) / row_h), lo, n_shown)
  end
  t.laid = lo:hi
  ren = renaming(e, :table)
  editing = isempty(ren) ? nothing : findfirst(==(ren), t.shown)
  # Keep a little scroll history without retaining the layout of every row visited.
  if length(t.rows) > max(200, 2length(t.laid))
    keep = Set(@view t.shown[t.laid])
    editing === nothing || push!(keep, ren)
    filter!(pair -> pair.second.path in keep, t.rows)
  end
  # Keep a distant rename field attached at its true position. The other
  # offscreen rows on each side of it need only their combined height.
  gap(n) = n > 0 && push!(row_nodes, Box(width(grow=grow), height(PAGE_ROW_H * n)))
  function offscreen(first, last)
    if editing !== nothing && first <= editing <= last
      gap(editing - first)
      append!(row_nodes, rows(editing:editing))
      gap(last - editing)
    else
      gap(last - first + 1)
    end
  end
  sizehint!(row_nodes, length(t.laid) + (editing === nothing ? 2 : 4))
  offscreen(1, lo - 1)
  append!(row_nodes, rows(t.laid))
  offscreen(hi + 1, n_shown)
  # The row of a link that's being made, under the others, with the field to type what it leads to
  link = link_row(t)
  isempty(link) || push!(row_nodes, folder_item_row(t, e, FolderItem(path=link, kind="Link")))
  table = Column(width(grow=grow), Alignment.Start, name="Table")
  search_shows(t) && with_children!(table, (search_line(t, length(items)),))
  with_children!(table, (heads, Box(width(grow=grow), height(1px), background(colours.line))))
  isempty(fewer) || with_children!(table, fewer)
  with_children!(table, row_nodes)
  if more > 0
    with_children!(table, (Row(padding(8px, 8px), page_button!(t, :items, _ -> (t.every = true; nothing), words="Show $more More")),))
  elseif t.every && length(items) > FOLDER_ROWS_FIRST
    with_children!(table, (Row(padding(8px, 8px), page_button!(t, :items, _ -> (t.every = false; nothing), words="Show Fewer")),))
  end
  box = table_band(t)
  box === nothing && return table
  l, top, r, b = box
  Stack(width(grow=grow), Alignment.Start, table,
    Box(fixed(px(r - l)), height(px(b - top)), offset_x=px(l), offset_y=px(top), radius(2px),
        background(colours.select), border(1px, :solid, tint(colours.accent, 0.6))))
end

"The folder or the file of the table `t` at `path`, as it was read last, or nothing"
folder_item(t::FolderTable, path) = begin
  if t.item_index_ver != t.items_ver
    empty!(t.item_by_path)
    for it in t.items
      t.item_by_path[it.path] = it
    end
    t.item_index_ver = t.items_ver
  end
  get(t.item_by_path, path, nothing)
end

cursor(::FolderTable) = :arrow

# --- choosing rows ---
#
# A click on a row opens its folder or file. A click with ⌘ chooses the row,
# or takes it out of the rows that are chosen, and a click with ⇧ chooses every
# row from the one that was chosen last. A drag from the rest of a row, past
# its name, or from under the rows on a folder's page, draws a box, and the
# rows that the box touches are chosen, with the ones that were chosen before
# when ⌘ or ⇧ is held. A click anywhere else on the page with no key held, like
# under the rows, beside them or on the folder's name, chooses none. A chosen
# row has the colour of chosen text, and chosen rows that are next to each
# other make one shape. While rows are chosen, the table has the keyboard: ⌘A
# chooses every row, ⌘⌫ moves the chosen rows to the Trash, and esc chooses
# none. A right-click on one of several chosen rows shows a menu for them all.
#
# A drag from a row's icon or name moves the row, with the other chosen rows
# when it's one of them, as the Finder's list does: see "moving rows".

"Where `pos`, a place in the window, is in the table `t`, from its top left corner. It's nothing until the table has been drawn."
table_at(t::FolderTable, pos) = (r = rect(t); r === nothing ? nothing : (num(pos[1]) - num(r.left), num(pos[2]) - num(r.top)))

"""
The box that a drag in the table `t` draws, as its left, top, right and
bottom from the table's top left corner, or nothing. It can go under the
table, as far as the space at the foot of the page.
"""
table_band(t::FolderTable) = begin
  (t.press === nothing || !t.band) && return nothing
  r = rect(t)
  r === nothing && return nothing
  page = rect(t.parent)
  # A repository's page has a scroll of its own, so the space at its foot is in it. A folder's page ends over that space.
  foot = table_scroll(t.parent) === editor(t).scroll ? 0.0 : num(PAGE_BOTTOM)
  low = page === nothing ? 0.0 : num(page.top) + num(page.height) - foot - num(r.top)
  edge = (num(r.width), max(num(r.height), low))
  a, b = clamp.(t.press.at, 0.0, edge), clamp.(t.press.at .+ t.moved, 0.0, edge)
  (min(a[1], b[1]), min(a[2], b[2]), max(a[1], b[1]), max(a[2], b[2]))
end

"Where the row of the table `t` for `path` was drawn last, or nothing"
row_rect(t::FolderTable, path) = (r = get(t.rows, (:item, path), nothing); r === nothing ? nothing : rect(r))

"The path of the row of the table `t` that's at `pos`, a place in the window, or \"\" for none"
row_at(t::FolderTable, pos) = begin
  x, y = num(pos[1]), num(pos[2])
  on(path) = (r = row_rect(t, path); r !== nothing && num(r.top) <= y <= num(r.top) + num(r.height) && num(r.left) <= x <= num(r.left) + num(r.width))
  for path in @view t.shown[t.laid]
    on(path) && return path
  end
  link = link_row(t)
  !isempty(link) && on(link) ? link : ""
end

"The path of the link that's being made in the folder of the table `t`, whose row is under the others, or \"\""
link_row(t::FolderTable) = (link = making_link(editor(t), :table); !isempty(link) && dirname(link) == t.path ? link : "")

"""
True when `pos`, a place in the window, is on the icon or the name of the row
of the table `t` for `path`, where a drag moves the row
"""
on_name(t::FolderTable, path, pos) = begin
  r, it = row_rect(t, path), folder_item(t, path)
  (r === nothing || it === nothing) && return false
  left = num(r.left)
  # The row's edge and padding, the icon and the gap after it, then the name
  ends = left + 9 + num(FOLDER_ICON_W) + 8 + num(measure(Face(SANS, "", 13px, colours.ink, false), entry_name(it.object))) + 6
  left <= num(pos[1]) <= min(ends, left + num(r.width) - 2num(FOLDER_COL_W) - 25)
end


"Choose every row of the table `t` from the one that was chosen last to the one at `path`"
choose_to!(t::FolderTable, path) = begin
  a = something(findfirst(==(t.last), t.shown), findfirst(==(path), t.shown))
  b = findfirst(==(path), t.shown)
  (a === nothing || b === nothing) && return
  union!(t.chosen, t.shown[min(a, b):max(a, b)])
end

onkey(t::FolderTable, ev::KeyPress{Keys.mouse_left}) = begin
  w = ev.window
  e = editor(t)
  path = row_at(t, w.mouse)
  # A click in the field of a name that's being typed is the field's
  !isempty(path) && renaming(e, :table) == path && return nothing
  end_table_rename!(e)
  at = table_at(t, w.mouse)
  at === nothing && return handled
  cmd, shift = only_held(w, Keys.cmd), only_held(w, Keys.shft)
  before = copy(t.chosen)
  if cmd && !isempty(path)
    path in t.chosen ? delete!(t.chosen, path) : push!(t.chosen, path)
    t.last = path
  elseif shift && !isempty(path)
    choose_to!(t, path)
    t.last = path
  elseif !(cmd || shift) && isempty(path)
    empty!(t.chosen)
  end
  # While rows are chosen the table has the keyboard, and then the page has it again
  (cmd || shift) && !isempty(t.chosen) ? focus(t) : isempty(t.chosen) && w.focus === t && focus(e)
  grab = !(cmd || shift) && !isempty(path) && on_name(t, path, w.mouse)
  t.press = (path=path, at=at, more=cmd || shift, before=before, grab=grab)
  t.band, t.moved = false, (0.0, 0.0)
  redraw_in!(t, 0)
  handled
end

# All rows have the same height. Measure from a row in the last frame so the
# selection can reach offscreen rows even as the table scrolls or its header changes.
band_rows(t::FolderTable) = begin
  isempty(t.laid) && return 1:0
  i = first(t.laid)
  q = row_rect(t, t.shown[i])
  q === nothing && return 1:0
  l, top, r, b = table_band(t)
  origin = rect(t)
  x = num(q.left) - num(origin.left)
  (x > r || x + num(q.width) < l) && return 1:0
  h = num(PAGE_ROW_H)
  y = num(q.top) - num(origin.top) - (i - 1) * h
  # Touching either edge of a row counts.
  max(1, ceil(Int, (top - y) / h)):min(length(t.shown), floor(Int, (b - y) / h) + 1)
end

# Each move of a drag comes here, since the button went down on the table
onmouse(t::FolderTable, ev::MouseMove) = begin
  p = t.press
  (p === nothing || !(Keys.mouse_left in ev.window.keys)) && return nothing
  # Rows that are dragged go on moving after another folder opens, and this table isn't drawn any more
  e = editor(t)
  state_of(e, RowDrag).from === t && return row_drag_move!(e, ev.window, ev.position)
  at = table_at(t, ev.position)
  at === nothing && return handled
  t.moved = at .- p.at
  t.band || hypot(t.moved...) > 4 || return handled
  if !t.band
    focus(t)
    if p.grab
      # A drag from a row's name moves the row, with the other chosen rows when it's one of them
      p.path in t.chosen || (t.chosen = Set([p.path]); t.last = p.path)
      start_row_drag!(t, chosen_rows(t))
      return row_drag_move!(e, ev.window, ev.position)
    end
    t.band = true
  end
  touched = @view t.shown[band_rows(t)]
  t.chosen = union(p.more ? p.before : Set{String}(), touched)
  isempty(touched) || (t.last = last(touched))
  redraw_in!(t, 0)
  handled
end

"""
The mouse button came up on the table `t`. Rows that a drag moved go into the
folder that they're over. A click with no key held and no drag opens the row
that it went down on, if the mouse is still over it, in the tab of the page
that shows: see `in_tab!`.
"""
onkey(t::FolderTable, ev::KeyRelease{Keys.mouse_left}) = begin
  p = t.press
  p === nothing && return nothing
  d = state_of(editor(t), RowDrag)
  moving = d.from === t
  paths, into = d.paths, d.over
  dragged = t.band || moving
  let_go!(t)
  w = ev.window
  if moving
    isempty(into) || move_into!(t, paths, into)
  elseif !dragged && !p.more && !isempty(p.path) && row_at(t, w.mouse) == p.path
    open_table_row!(t, p.path)
  end
  handled
end

"Open the row of the table `t` for `path` in the tab of the page that shows. A search ends, and the page has the keyboard again."
open_table_row!(t::FolderTable, path) = begin
  e = editor(t)
  end_search!(t)
  empty!(t.chosen)
  t.last = path
  w = window_of(e)
  w === nothing || w.focus !== t || focus(e)
  in_tab!(() -> open_folder!(e, path), e)
end

"End the press of the mouse button on the table `t`, and the box that it drew or the rows that it moved"
let_go!(t::FolderTable) = begin
  t.press, t.band, t.moved = nothing, false, (0.0, 0.0)
  e = editor(t)
  state_of(e, RowDrag).from === t && end_row_drag!(e)
  redraw_in!(t, 0)
  nothing
end

"""
Move the folders and files at `paths` into the folder at `into`, as a drag of
their rows onto its row does. The links to them in the project's pages follow
them. One whose name the folder has already stays where it is, and a toast
says so.
"""
move_into!(t::FolderTable, paths, into) = begin
  e = editor(t)
  kept = String[]
  for p in paths
    to = joinpath(into, basename(p))
    ispath(to) ? push!(kept, basename(p)) : move!(e, p, to)
  end
  setdiff!(t.chosen, paths)
  t.read = 0.0
  # The table of the folder that they went into lists them at once, when it shows
  u = get(e.nodes, (:folder_table, into), nothing)
  u isa FolderTable && (u.read = 0.0)
  w = window_of(e)
  isempty(t.chosen) && w !== nothing && w.focus === t && focus(e)
  isempty(kept) || say_result!(e, "$(basename(into)) already has $(join(kept, ", ", " and ")), so $(length(kept) == 1 ? "it" : "they") didn't move")
  nothing
end

# --- files dropped from other apps ---
#
# A file or a folder that's dropped from the Finder, or a photo from Photos,
# is copied into the folder that it's dropped on, wherever rows that are
# dragged would go: see "moving rows". Its page lists the copies at once,
# and its table chooses them. A copy gets a number after its name when the
# folder has that name already, as the Finder does. The window gets a photo
# from Photos as the file that Photos writes for a drop on the Finder: a JPEG,
# with the photo's edits. See "a drop that holds no file" in UI.jl's window.jl.

"The folder that files that are dropped on the window `w` go into: the one under the mouse, or \"\" for none"
dropped_into(w) = (f = ask_up(drop_folder, hittest(w, w.mouse)); !isempty(f) && isdir(f) ? f : "")

"""
Copy the files and folders at `paths` into the folder at `into`, as a drop of
them does: see "files dropped from other apps". One that's in the folder
already, or that holds the folder, isn't copied. It gives the paths of the copies.
"""
copy_into!(e, paths, into) = begin
  copies, failed = String[], String[]
  for p in (String(rstrip(String(p), '/')) for p in paths)
    (ispath(p) && dirname(p) != into && p != into && !startswith(into, p * "/")) || continue
    folder = isdir(p)
    to = free_path(e, into, folder ? basename(p) : splitext(basename(p))[1], folder ? "" : splitext(p)[2])
    try
      cp(p, to)
      push!(copies, to)
    catch
      push!(failed, basename(p))
    end
  end
  # The page that shows the folder reads it again at once: its table, the list of Downloads, the grid of Pictures, or a desktop
  for kind in (:folder_table, :filelist, :tiles, :desktop)
    n = get(e.nodes, (kind, into), nothing)
    n === nothing || (n.read = 0.0)
  end
  t = get(e.nodes, (:folder_table, into), nothing)
  if t isa FolderTable && !isempty(copies)
    folder_items!(e, t)
    foreach(p -> show_row!(t, p), copies)
    t.chosen, t.last = Set(copies), last(copies)
  end
  isempty(copies) || list_files!(e)   # the sidebar lists them too
  isempty(failed) || say_result!(e, "Ladder couldn't copy $(join(failed, ", ", " and ")) into $(basename(into))")
  redraw_in!(e, 0)
  copies
end

onkey(t::FolderTable, ev::KeyPress{K}) where K = folder_table_key!(t, ev.window, K)

folder_table_key!(t::FolderTable, w, K::Keys) = begin
  e = editor(t)
  # A key that the field of a search has no use for, like ↓ or Return, is for the rows that it found
  t.search !== nothing && w.focus === t.search && return search_key!(t, w, K)
  # A key in a field of a column's menu comes here too, when the field has no use for it. It's not the table's.
  (w.focus === t && t.asking == :none) || return nothing
  # Esc while rows are dragged leaves them where they are
  K == Keys.escape && t.press !== nothing && return (let_go!(t); handled)
  cmd = only_held(w, Keys.cmd)
  if K == Keys.a && cmd
    t.chosen = Set(t.shown)
  elseif K in (Keys.backspace, Keys.delete) && cmd
    table_trash!(t, chosen_rows(t))
  elseif K == Keys.escape && unmodified(w)
    empty!(t.chosen)
    focus(e)
  else
    return nothing   # any other key is the window's, like the one that goes back
  end
  redraw_in!(t, 0)
  handled
end

"The paths of the rows of the table `t` that are chosen, from the top"
chosen_rows(t::FolderTable) = filter(in(t.chosen), t.shown)

"Move the folders and files at `paths` to the Trash, and give the keyboard back to the page"
table_trash!(t::FolderTable, paths) = begin
  e = editor(t)
  foreach(p -> trash!(e, p), paths)
  setdiff!(t.chosen, paths)
  t.read = 0.0
  window_of(e) === nothing || window_of(e).focus !== t || focus(e)
  nothing
end

"""
The menu of the rows of the table `t` that are chosen, when there are several:
Open, then each item of their own menus that every one of them has, apart from
the ones for one alone, like Rename. Each item does its work to all of them.
"""
chosen_menu!(t::FolderTable, w) = begin
  e = editor(t)
  paths = chosen_rows(t)
  items = ["Open", "-", several_menu(paths)...]
  act(i) = begin
    item = get(items, i, "")
    item == "Open" ? foreach(p -> open_folder!(e, p), paths) :
    item == "Move to Trash" ? table_trash!(t, paths) : several_act!(e, paths, item)
    nothing
  end
  # A file that isn't on the disk any more can't be opened, copied or shown, as in a file's own menu
  off = all(ispath, paths) ? Int[] : findall(in(("Open in New Window", "Duplicate", "Show in Finder", "Ignore")), items)
  drawn_menu!(w, items, act; off)
  nothing
end

"""
Give the folder or the file that's renamed in a folder's table the name
that's typed, as a click anywhere else does. A click on a row needs this,
since the click doesn't take the keyboard from the text field.
"""
end_table_rename!(e) = begin
  isempty(renaming(e, :table)) && return
  focus(e)
  ended_rename!(e)
end

"""
A right-click on a row shows the menu of its folder or file, where Rename puts
a text field with its name in the row. On one of several rows that are
chosen, it shows the menu for them all. On a row that isn't chosen, it
chooses none. Where no row is, it chooses none and shows the menu of the
folder itself: see "the menu of the folder".
"""
onkey(t::FolderTable, ev::KeyPress{Keys.mouse_right}) = begin
  e, w = editor(t), ev.window
  path = row_at(t, w.mouse)
  was = renaming(e, :table)
  end_table_rename!(e)
  # The one that was renamed may have another path now, so a right-click on its field only gives it the name
  !isempty(path) && was == path && return handled
  if isempty(path)
    # The chosen rows go, as a click there makes them go, and the page has the keyboard again
    empty!(t.chosen)
    w.focus === t && focus(e)
    table_menu!(t, w)
  else
    path in t.chosen || empty!(t.chosen)
    length(t.chosen) > 1 ? chosen_menu!(t, w) : file_menu!(e, w, path; at=:table)
  end
  handled
end

# --- the menu of the folder ---
#
# A right-click where no row is, under the rows, on the folder's name or
# beside the page, shows the menu of the folder itself. New Page, New Folder
# and New File make one in the folder, and its row shows its name as a text
# field, to type the name it should have, as the Finder's New Folder does. The
# folder's page stays. New Symlink shows a row under the rows, with a field to
# type what the link leads to: see "a new link" in window/file_menu.jl. New Terminal and New Agent Session show the new one at
# once, as they do from the sidebar. The menu also sorts the rows, shows the
# hidden files, copies the folder's path, shows it in the Finder and makes it
# a favourite.

"The ways to sort a folder's table, as its menu names them: the column, and true when the largest or the newest comes first, as in the Finder"
const TABLE_SORTS = ["Name" => (:name, false), "Kind" => (:kind, false), "Size" => (:size, true), "Date Modified" => (:when, true)]

"The items of the menu of the folder of the table `t`, as `drawn_menu!` takes them. \"-\" is a line between two groups."
table_menu(t::FolderTable) = Any["New Page", "New Folder", "New File", "New Symlink", "New Terminal", "New Agent Session", "-",
                                 "Sort By" => first.(TABLE_SORTS), "Show Hidden Files", "-",
                                 "Copy Path", "Show in Finder", "-", favourite_item(t.path), theme_item(t.path)]

"""
Show the menu of the folder of the table `t`. The way that the rows are
sorted has a tick, and so has Show Hidden Files while they show.
"""
table_menu!(t::FolderTable, w) = begin
  e = editor(t)
  items = table_menu(t)
  sorts = findfirst(x -> x isa Pair, items)
  hidden = findfirst(==("Show Hidden Files"), items)
  act(i, j=0) = begin
    name = items[i] isa Pair ? first(items[i]) : items[i]
    name == "New Page" ? table_new!(t, :page) :
    name == "New Folder" ? table_new!(t, :folder) :
    name == "New File" ? table_new!(t, :file) :
    name == "New Symlink" ? table_new!(t, :link) :
    name == "Sort By" ? table_sort!(t, j) :
    name == "Show Hidden Files" ? hidden!(e, !e.hidden) :
    file_act!(e, t.path, items[i], j)
    nothing
  end
  on = findfirst(s -> last(s)[1] == t.sort, TABLE_SORTS)
  ticked = menu_ticks(items, t.path)
  on === nothing || push!(ticked, (sorts, on))
  e.hidden && push!(ticked, (hidden,))
  drawn_menu!(w, items, act; ticked)
  nothing
end

"Sort the rows of the table `t` in the way that is `j`th in `TABLE_SORTS`"
table_sort!(t::FolderTable, j) = begin
  j in eachindex(TABLE_SORTS) || return
  t.sort, t.desc = last(TABLE_SORTS[j])
  redraw_in!(t, 0)
  nothing
end

"""
Make a new page, folder or file in the folder of the table `t`, as `kind`
says: `:page`, `:folder` or `:file`. A page is Untitled.md. A file is Untitled,
with no ending, so the name that's typed is all of its name, like data.csv.
Its row shows its name as a text field, to type the name it should have. A
`:link` isn't made yet: a row under the rows has a field to type what it leads to.
"""
table_new!(t::FolderTable, kind::Symbol) = begin
  e = editor(t)
  kind == :link && return (rename!(e, free_path(e, t.path, "Untitled"), at=:table, new=:link); nothing)
  path = free_path(e, t.path, "Untitled", kind == :page ? ".md" : "")
  try kind == :folder ? mkdir(path) : touch(path) catch; return end   # the disk said no
  # The table reads the folder at once, so the new row is there for its text field, and the sidebar lists it too
  t.read = 0.0
  folder_items!(e, t)
  list_files!(e)
  show_row!(t, path)
  rename!(e, path, at=:table, new=kind)
  nothing
end

"""
Make the row of the table `t` for `path` show: take away what's typed in the
menus of the columns when they leave it out, and show every row when it's
past the first ones.
"""
show_row!(t::FolderTable, path) = begin
  at() = findfirst(it -> it.path == path, folder_view_items(t))
  at() === nothing && (clear_filters!(t); end_search!(t))
  i = at()
  i !== nothing && i > FOLDER_ROWS_FIRST && (t.every = true)
  nothing
end

# --- searching the table ---
#
# On a folder's page, the letters that you type search the names of the
# folders and files in its table, as the Finder's list jumps to a name. A
# line over the headings shows the letters, and the rows are only the ones
# whose names have those letters in order, not side by side: `fpg` finds
# folder_page.jl. The best match is at the top, and the letters that matched
# are bold: see fuzzy.jl. The search is of this folder's rows only, not of
# the folders in it.
#
# The best row is chosen, so Return opens it. ↑ and ↓ choose the row above or
# below. Esc, or ⌫ with nothing typed, ends the search and every row shows
# again. A click on a row opens it, as it always does, and that ends the
# search too. A space starts no search, since it scrolls the page.

"The table of a window whose names are searched, if one is: see `table_search_tick!`"
@def mutable struct TableSearch
  table::Any = nothing
end

"The field of the letters typed to search the names in the table `t`"
search_field!(t::FolderTable) = begin
  t.search === nothing || return t.search
  t.search = own!(t, TextInput(placeholder="Search this folder", font_family=SANS, font_size=13px,
                               look=(_, text) -> Row(width(grow=grow), height(grow=grow), clip=true, text)))
end

"What's typed in the search of the table `t`"
search_text(t::FolderTable) = t.search === nothing ? "" : t.search.text

"True when the field of the search of the table `t` has the keyboard"
search_has_keys(t::FolderTable) = (w = window_of(editor(t)); t.search !== nothing && w !== nothing && w.focus === t.search)

"True when the table `t` shows the line of its search: something is typed in it, or it has the keyboard"
search_shows(t::FolderTable) = !isempty(search_text(t)) || search_has_keys(t)

"""
The folders and files of `items` whose names have the letters of `typed`, the
best match first. Two that match as well keep the order of `items`, after the
one with the shorter name. Only the rows laid out by `folder_item_row` need
their own copy of the positions to show in bold.
"""
search_items(t::FolderTable, items, typed, narrow=false) = begin
  empty!(t.hits)
  query = t.letters = fuzzy_query(typed)
  found = t.ranked
  narrow || empty!(found)
  isempty(query) && return items
  # Resolve the display names just once for this listing and column order.
  # Most are already strings held by the filesystem objects.
  names = t.search_names
  isempty(names) && (names = t.search_names = String[entry_name(it.object) for it in items])
  scratch = FuzzyScratch()
  positions = Int[]
  # Extending a query can only remove names. Compact the previous matches
  # in place, retaining each name's original column position to break ties.
  n = 0
  for k in 1:(narrow ? length(found) : length(items))
    i = narrow ? found[k][3] : k
    name = names[i]
    m = fuzzy_match(name, query, scratch, positions)
    m === nothing && continue
    n += 1
    rank = (-m[1], length(name), i)
    narrow ? (found[n] = rank) : push!(found, rank)
  end
  resize!(found, n)
  sort!(found, alg=QuickSort)
  # Keep a snapshot of the order. The next search reuses the score buffer.
  view(items, [f[3] for f in found])
end

"The line over the headings of the table `t` while it's searched: the letters typed, and how many of the rows have them"
search_line(t::FolderTable, found) = begin
  f = search_field!(t)
  f.color, f.placeholder_color = colours.ink, colours.dim   # a folder's page has no theme of its own to give them
  words = isempty(strip(f.text)) || isempty(t.items) ? "" : found == 0 ? "No names match" : "$(commas(found)) of $(commas(length(t.items)))"
  Column(width(grow=grow), padding(0px, 0px, 8px, 0px), name="Search",
    Row(width(grow=grow), height(PAGE_ROW_H), padding(8px, 0px), child_gap=8px, Alignment.Center, radius(6px),
        background(colours.bg), border(1px, :solid, search_has_keys(t) ? colours.accent : colours.line),
      Box(width(FOLDER_ICON_W), Icon("search", size=13px, color=colours.dim)),
      Box(width(grow=grow), height(grow=grow), f),
      (isempty(words) ? () : (Box(label(words, 12px, color=colours.faint)),))...))
end
push!(BLOCK_ICONS, "search")

"""
A character typed on a folder's page starts a search of the names in its
table, or goes on with one. The page gives it here when the page has the
keyboard: see `ontype(e::Editor, …)`. So does the table, while it has the
keyboard for the rows that are chosen.
"""
ontype(t::FolderTable, ev::Typed) = begin
  w, e, c = ev.window, editor(t), ev.char
  (iscntrl(c) || '' <= c <= '') && return nothing
  (w.focus === e || w.focus === t) && t.asking == :none && e.popup == :none || return nothing
  (rect(t) === nothing || (isempty(t.items) && t.pending === nothing) || t.path != e.buf.path) && return nothing
  isspace(c) && isempty(search_text(t)) && return nothing
  f = search_field!(t)
  isempty(f.text) && (table_scroll(t.parent).offset = 0px)   # the line of the search is at the top of the table
  state_of(e, TableSearch).table = t
  f.text *= string(c)
  f.cursor = f.anchor = length(f.text)
  f.last_action = time()
  focus(f)
  redraw_in!(t, 0)
  handled
end

"The scroll of the page that the table of a folder is on, from the node `v` that shows the table"
table_scroll(v) = editor(v).scroll

"""
A key that the field of the search of the table `t` has no use for: ↑ and ↓
choose the row above or below, Return opens the chosen row, and esc, or ⌫
with nothing typed, ends the search.
"""
search_key!(t::FolderTable, w, K) = begin
  plain = unmodified(w)
  if K in (Keys.up, Keys.down) && plain
    isempty(t.shown) && return handled
    at = length(t.chosen) == 1 ? findfirst(==(only(t.chosen)), t.shown) : nothing
    k = at === nothing ? 1 : clamp(at + (K == Keys.down ? 1 : -1), 1, length(t.shown))
    t.chosen, t.last = Set([t.shown[k]]), t.shown[k]
    scroll_to_row!(t, t.shown[k])
  elseif K == Keys.enter && plain
    path = length(t.chosen) == 1 ? only(t.chosen) : isempty(t.shown) ? "" : first(t.shown)
    isempty(path) || open_table_row!(t, path)
  elseif K == Keys.escape && plain || K == Keys.backspace && isempty(search_text(t))
    end_search!(t)
  else
    return nothing
  end
  redraw_in!(t, 0)
  handled
end

"Scroll the page of the table `t` the least that shows the row for `path` whole, under the top bar"
scroll_to_row!(t::FolderTable, path) = begin
  s = table_scroll(t.parent)
  r = row_rect(t, path)
  if r !== nothing
    top, bottom = num(r.top), num(r.top) + num(r.height)
  elseif t.has_doc_top
    idx = findfirst(==(path), t.shown)
    idx === nothing && return
    header_h = (search_shows(t) ? num(PAGE_ROW_H) + 8.0 : 0.0) + 25.0 + (narrowed(t) ? num(PAGE_ROW_H) : 0.0)
    top = t.doc_top - num(s.offset) + header_h + (idx - 1) * num(PAGE_ROW_H)
    bottom = top + num(PAGE_ROW_H)
  else
    return
  end
  up, down = num(TOPBAR_H) + 8, num(window_size(editor(t))[2]) - 8
  by = top < up ? top - up : bottom > down ? bottom - down : 0.0
  by == 0 || (s.offset = clamp(s.offset + px(by), 0px, max(0px, s.content_height - s.viewport)))
  nothing
end

"End the search of the table `t`: its letters go, every row shows again, none is chosen, and the page has the keyboard"
end_search!(t::FolderTable) = begin
  t.search === nothing && return
  e = editor(t)
  s = state_of(e, TableSearch)
  s.table === t && (s.table = nothing)
  search_has_keys(t) && focus(e)
  t.search.text, t.search.cursor, t.search.anchor = "", 0, 0
  t.searched = ""
  empty!(t.chosen)
  redraw_in!(t, 0)
  nothing
end

"""
In each frame: a search whose table doesn't show any more, as when another
page shows, ends. So the folder's page shows every row when it's back, and the
page has the keyboard if the search had it.
"""
table_search_tick!(e) = begin
  s = state_of(e, TableSearch)
  t = s.table
  (t === nothing || rect(t) !== nothing) && return
  s.table = nothing
  end_search!(t)
end

each_frame!(table_search_tick!)

# --- moving rows ---
#
# A drag from a row's icon or name moves the row, with the other chosen rows
# when it's one of them. A card that follows the mouse says what moves. Let go
# over a folder, and they go into it:
#
#   - a folder's row in the table
#   - a folder's name in the path in the top bar, to move them up
#   - a folder in the list under a › of that path
#   - the page of another folder, beside or under its rows, or a file's row there
#
# Rest the mouse on a folder's row, or on a folder's name in the path, for a
# second, and that folder opens in the page, so the drag goes on there. Rest
# it on a › of the path, and the list of what's in its folder opens under it.
# Let go anywhere else, or press esc, and nothing moves.
#
# The drag is the window's, not the table's, as the table that it started on
# goes when another folder opens. The table still hears the mouse, since the
# button went down on it, apart from over the path and its lists, which are
# popups: they tell the drag of each move themselves.

"How many seconds the mouse rests on a folder, or on a › of the path, before it opens"
const SPRING_WAIT = 1.0

"A drag of rows of a folder's table, which moves them into a folder: see \"moving rows\""
@def mutable struct RowDrag
  from::Any = nothing                # the FolderTable that it started on, or nothing when no rows are dragged
  paths::Vector{String} = String[]   # what moves
  over::String = ""                  # the folder that they'd go into, or ""
  rest::Any = nothing                # what the mouse rests on that opens after a while: a folder's path, or a › of the path
  since::Float64 = 0.0               # when the mouse came to rest on it
  card::Any = nothing                # the DragCard that follows the mouse
end

"True while rows are dragged in the window of the editor `e`"
rows_dragged(e) = state_of(e, RowDrag).from !== nothing

"The folder that the rows that are dragged would go into, or \"\""
drag_over(e) = state_of(e, RowDrag).over

"The card that follows the mouse while rows are dragged, in a popup of its own"
@def mutable struct DragCard <: SemanticUI
  of::Any = nothing   # the Editor
end

# It's the icon and the name of the one row, or how many rows there are
describe(c::DragCard) = begin
  d = state_of(c.of, RowDrag)
  n = length(d.paths)
  it = n == 1 && d.from !== nothing ? folder_item(d.from, only(d.paths)) : nothing
  Row(height(26px), padding(9px, 0px), radius(6px), child_gap=6px, Alignment.Center, background(colours.float),
      border(1px, :solid, colours.line),
      Icon(it === nothing ? "files" : entry_icon(it.object), size=13px, color=colours.dim),
      Box(label(it === nothing ? "$n items" : entry_name(it.object), 12px)))
end

# A mouse that moves fast can land on the card before the card moves
onmouse(c::DragCard, ev::MouseMove) = row_drag_move!(c.of, ev.window, ev.position)

"Start a drag of the rows of the table `t` at `paths`"
start_row_drag!(t::FolderTable, paths) = begin
  e = editor(t)
  d = state_of(e, RowDrag)
  d.from, d.paths, d.over, d.rest = t, paths, "", nothing
  d.card === nothing && (d.card = DragCard(of=e))
  nothing
end

"End the drag of rows, if there's one, and take its card away. The lists that it opened under the path go too."
end_row_drag!(e) = begin
  d = state_of(e, RowDrag)
  d.from, d.paths, d.over, d.rest = nothing, String[], "", nothing
  w = window_of(e)
  w === nothing || close_popup!(w, :row_drag)
  redraw_in!(e, 0)
  nothing
end

"""
The folder that rows that are dropped on the node `n` go into: its path, or
\"\" for none, or nothing to ask the node that it's in. See "moving rows".
"""
drop_folder(n) = nothing
# A folder's row takes them. A file's row is part of the table, which takes them into its own folder.
drop_folder(r::TableRow) = (it = folder_item(r.table, r.path); it !== nothing && it.folder ? r.path : nothing)
drop_folder(t::FolderTable) = t.path
drop_folder(v::FolderPage) = v.path

"""
What opens when the mouse rests on the node `n` while rows are dragged: a
folder's path, or something that `spring_open!` opens, or nothing to ask the
node that it's in. \"\" is nothing, and the nodes that it's in aren't asked.
"""
spring_target(n) = nothing
spring_target(r::TableRow) = (it = folder_item(r.table, r.path); it !== nothing && it.folder ? r.path : "")

"Open what the mouse rested on while rows are dragged: here a folder, in the page"
spring_open!(e, w, path::AbstractString) = begin
  d = state_of(e, RowDrag)
  open_folder!(e, path)
  # The table where the drag started keeps the keyboard, so esc still stops it
  d.from === nothing || focus(d.from)
  nothing
end

"The first answer of `f` for the node `n` or the nodes that it's in, with \"\" for none"
ask_up(f, n) = begin
  while n !== nothing
    got = f(n)
    got === nothing || return got
    n = getfield(n, :parent)
    while n !== nothing && !(n isa SemanticUI)
      n = getfield(n, :parent)
    end
  end
  ""
end

"True when the path `f` is one of the rows that are dragged, or in one of them"
within(d::RowDrag, f) = any(p -> p == f || startswith(f, p * "/"), d.paths)

"True when the folder at `f` can take the rows that are dragged: it isn't one of them or in one, and they aren't all in it already"
takes(d::RowDrag, f) = !isempty(f) && isdir(f) && !within(d, f) && !all(p -> dirname(p) == f, d.paths)

"""
The mouse moved to `pos` in the window `w` while rows are dragged: find the
folder that they'd go into there and what opens if the mouse rests there, and
move the card to the mouse.
"""
row_drag_move!(e, w, pos) = begin
  d = state_of(e, RowDrag)
  d.from === nothing && return nothing
  # The card isn't what the mouse is over. It moves back in a moment.
  close_popup!(w, :row_drag)
  n = hittest(w, pos)
  f = ask_up(drop_folder, n)
  d.over = takes(d, f) ? f : ""
  # A folder that shows already, or one of those that move, doesn't open
  s = ask_up(spring_target, n)
  s isa AbstractString && (isempty(s) || s == e.buf.path || !isdir(s) || within(d, s)) && (s = nothing)
  if !isequal(s, d.rest)
    d.rest, d.since = s, time()
    s === nothing || redraw_in!(e, SPRING_WAIT + 0.02)
  end
  x, y = num(pos[1]), num(pos[2])
  popup!(w, d.card, anchor=(px(x + 14), px(y + 10)), placement=:below, gap=0px, key=:row_drag, input=false, modal=false)
  redraw_in!(e, 0)
  handled
end

"""
In each frame while rows are dragged: open what the mouse has rested on for
`SPRING_WAIT` seconds. A button that came up where the window didn't hear it
ends the drag.
"""
row_drag_tick!(e) = begin
  d = state_of(e, RowDrag)
  d.from === nothing && return
  w = window_of(e)
  w === nothing && return
  Keys.mouse_left in w.keys || return end_row_drag!(e)
  d.rest === nothing && return
  wait = SPRING_WAIT - (time() - d.since)
  wait > 0 && return redraw_in!(e, wait + 0.02)
  s, d.rest = d.rest, nothing
  spring_open!(e, w, s)
  nothing
end

each_frame!(row_drag_tick!)

# Under the folder's name is what it holds, as a repository's page has it. The page reaches down to the bottom
# of the window, so a click or a drag under the rows is the table's: see "choosing rows".
describe(v::FolderPage) = begin
  e = editor(v)
  t = folder_table!(e, v, v.path)
  folder_items!(e, t; defer=true)
  # As tall as the page's room, less what the page has round it. Any taller and the page would scroll. These
  # are the last frame's heights, which don't change as the page scrolls.
  r, s = rect(v), e.scroll
  low = r === nothing ? 0.0 : max(floor(num(s.viewport) - (num(s.content_height) - num(r.height))) - 1, 0.0)
  Column(width(grow=grow), height(min=px(low)), Alignment.Start, name="Folder",
    page_title("folder", basename(v.path), holds_words(t)),
    t)
end

onkey(v::FolderPage, ev::KeyPress{Keys.mouse_left}) = onkey(folder_table!(editor(v), v, v.path), ev)
onmouse(v::FolderPage, ev::MouseMove) = onmouse(folder_table!(editor(v), v, v.path), ev)
onkey(v::FolderPage, ev::KeyRelease{Keys.mouse_left}) = onkey(folder_table!(editor(v), v, v.path), ev)
# A right-click on the folder's name, or under the rows, shows the menu of the folder: see "the menu of the folder"
onkey(v::FolderPage, ev::KeyPress{Keys.mouse_right}) = onkey(folder_table!(editor(v), v, v.path), ev)

cursor(::FolderPage) = :arrow

"A favourite folder, for a command to take"
struct Favourite
  path::String
end
choices_for(::Type{Favourite}, e) = [Favourite(p) for p in Folders.favourites()]
worded(f::Favourite) = basename(f.path)
sidenote(f::Favourite) = tilde(dirname(f.path))
runs_at_once(::Val{:go_to_favourite}) = true

"Open one of your favourite folders in the page"
go_to_favourite!(e, favourite::Favourite) = (open_folder!(e, favourite.path); nothing)
"Make the folder `d` a favourite, so Go To Favourite goes to it"
add_to_favourites!(e, d::AbstractDirectory) = begin
  path = path_of(d)
  was = Folders.isfavourite(path)
  Folders.favourite!(path)
  say_result!(e, was ? "$(basename(path)) is a favourite already." : "$(basename(path)) is a favourite now. Go To Favourite opens it.")
  nothing
end
"Take the folder `d` off the favourites"
remove_from_favourites!(e, d::AbstractDirectory) = begin
  path = path_of(d)
  Folders.unfavourite!(path)
  say_result!(e, "$(basename(path)) isn't a favourite now.")
  nothing
end
add_command!(go_to_favourite!, title="Go to one of the folders that you made a favourite")
add_command!(add_to_favourites!; group="The file or the folder in focus", title="Make the folder a favourite, so Go To Favourite goes to it")
add_command!(remove_from_favourites!; group="The file or the folder in focus", title="Take the folder off the favourites, so Go To Favourite doesn't list it")

"The path of the nearest folder in `focus`, which is the one that a command for a folder takes, or \"\""
folder_in(focus) = (k = findfirst(x -> x isa AbstractDirectory, focus); k === nothing ? "" : path_of(focus[k]))
# The palette lists the one of the two that would change something, as the folder's menu does. A folder of a site
# has neither, since a page from the web has commands of its own: see `add_site_to_favourites!`.
works_here(e, ::Val{:add_to_favourites}, focus) = (path = folder_in(focus); !isempty(path) && !in_browser(path) && !Folders.isfavourite(path))
works_here(e, ::Val{:remove_from_favourites}, focus) = (path = folder_in(focus); !isempty(path) && Folders.isfavourite(path))
