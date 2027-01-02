# What shows for each kind of file, in the page: a zip, a CSV file, a Markdown file, the pages of a PDF, and a file that isn't Markdown

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe reuse! focus handled rect cursor image_aspect Icon AudioPlayer VideoPlayer WrapMode redraw_in!
@use "../dates" time_text
@use "../folders/zip" => Zips
@use "./pictures" picture thumbnail pdf_pages pdf_page pdf_page_async reads_pdfs
@use "../page/page_async" page_async LoadingBox
@use "../markdown" classify words
@use "../blocks/sheet" shown
@use "../blocks/csv" => Csvs
@use "./database" => Databases
@use "./solids" SolidModel solid_state
@use "../trace/profile" is_trace_json is_trace_file load_trace hotspots trace_summary format_trace_value
@use "../trace/logs" is_log_file load_logs logs_summary
@use "../base" exports...
@use "../blocks/sketch_view" exports...
@use "../blocks/csv_view" exports...
@use "../blocks/json_view" exports...
@use "../term/terminal_view" term_page
@use "../window/fill_view" video_wide
@use "./webpage_view" html_page

export MOST_ZIP, zipped, MOST_COLUMNS, FileTable, tabled, tableview, tablerow, PAGE_ZOOM,
       PAGE_HEIGHT, FilePage, room, filepage, pageview, pager, FILE_ICONS, framed, file_has_view,
       file_custom_label, peek, MOST_LINE, MOST_HEX, MOST_BITS, viewed, shown_line, text_look, too_long,
       file_views, BYTE_VIEWS, TOP_WAYS, TRACE_JSON_TOP_WAYS, LOG_TOP_WAYS, DESIGN_TOP_WAYS, design_file, TopWays, top_ways, top_ways_for,
       default_top_way, top_way, top_way!, shown_way, trace_page, log_page, hexlines, byte_lines, byte_line,
       hex_about, bitlines, bits_about, hex!, preview, scrolled, kept!, text!, bytes, solid_wait, db_tabled

const MOST_ZIP = 300_000_000   # bytes. A bigger zip isn't read.

"The files in the zip at `path`, as lines of text: the name of each and how big it is once it's unpacked"
zipped(path) = begin
  filesize(path) > MOST_ZIP && return nothing
  z = try Zips.contents(path) catch; return nothing end
  files = sort!([en for en in z.entries if !Zips.isfolder(en)], by=en -> en.name)
  isempty(files) && return nothing
  wide = min(64, maximum(en -> length(en.name), files))
  FileText([rpad(length(en.name) > 64 ? "…" * last(en.name, 63) : en.name, wide) * "   " * bytes(en.size) for en in files], false)
end

# --- a CSV file as a table --------------------------------------------------------------------

const MOST_COLUMNS = 40

"The rows of a CSV file that a breadcrumb previews, and how wide each column is"
mutable struct FileTable
  rows::Vector{Vector{String}}
  widths::Vector{px}
  more::Bool
  scroll::Scroll
  right::Vector{Bool}   # for each column, whether its text is at the right of its cells, as a column of numbers has it
end

"The cells of one line of a CSV file, as csv.jl reads them. `mark` is the character between two cells."
const csv_cells = Csvs.cells

"The rows of the CSV file at `path`. The mark between its cells is the one its first line has most of: a comma, a tab or a semicolon."
tabled(path) = begin
  found = reading(path, tidy=false)
  found === nothing && return nothing
  lines, more = found
  lines = filter(!isempty, lines)
  isempty(lines) && return nothing
  mark = argmax(c -> count(==(c), lines[1]), (',', '\t', ';'))
  table_of([first(csv_cells(line, mark), MOST_COLUMNS) for line in lines], more)
end

"""
The first rows of the first table of the database at `path`, as a CSV file's
rows show under a path, or nothing when it has no tables. The note says how
many tables it has, and which one shows.
"""
db_tabled(path) = begin
  things = try Databases.tables(path) catch; return nothing end
  isempty(things) && return nothing
  got = Databases.rows(path, things[1].name; most=PREVIEW_ROWS)
  isempty(got.problem) || return nothing
  t = table_of([first(r, MOST_COLUMNS) for r in got.rows], got.more)
  (t, length(things) == 1 ? "1 table" : "$(length(things)) tables, the first is $(things[1].name)")
end

"How many rows of a database's first table show under its path"
const PREVIEW_ROWS = 200

"`rows` as a table under a path. `more` is true when the file has more rows than these."
table_of(rows, more) = begin
  columns = maximum(length, rows)
  face(r) = preview_face(r == 1)
  # A column is as wide as the widest of its first hundred cells, and no wider than 240px
  widths = [clamp(maximum(r -> c <= length(rows[r]) ? measure(face(r), rows[r][c]) : 0px, 1:min(100, length(rows))), 24px, 240px) + 2CELL_GAP
            for c in 1:columns]
  FileTable(rows, widths, more, Scroll(width(grow=grow), height(ROW_H * min(length(rows), PREVIEW_LINES) + 2TEXT_PAD)), rightward(rows))
end

"On each side of the text of a cell of a CSV file's table under a path. With no line between two columns, their gap is twice this."
const CELL_GAP = 12px

"The font of a cell of a CSV file's table under a path, or of a heading with `head`: the font of the page's sheets, as a table of rows has it"
preview_face(head=false) = Face(SHEET_FONT, SHEET_WEIGHT, 12px, head ? colours.dim : colours.ink, false)

"The rows of a CSV file as a table. Its first row is its headings."
tableview(t::FileTable) = scrolled(r -> tablerow(t, r), t.scroll, length(t.rows), ROW_H)

"""
Row `r` of a CSV file's table. It's as wide as the box that the table is in.
Each column takes a share of that width as big as its share of the widths that
its text needs, and never less than those. It looks as a table of rows in the
page does: the font of the page's sheets, a line under the headings and none
between the columns, and the headings in a lighter colour. A column of
numbers has its text at the right. The text of a cell is in the middle of the
row's height.
"""
tablerow(t::FileTable, r) = begin
  total = num(sum(t.widths))
  line = border(1px, :solid, colours.line)
  face = preview_face(r == 1)
  Row(width(grow=grow), height(ROW_H), (r == 1 ? (line[:bottom],) : ())...,
    [Row(width(percent=num(w) / total, min=w), height(ROW_H), padding(CELL_GAP, 0px), Alignment.Center, clip=true,
         (get(t.right, c, false) ? (Box(width(grow=grow)),) : ())...,
         Box(cell_label(c <= length(t.rows[r]) ? t.rows[r][c] : "", face)))
     for (c, w) in enumerate(t.widths)]...)
end

# --- a Markdown file as it reads ---------------------------------------------------------------

const PAGE_ZOOM = 0.8        # the text of a page under a path is this much smaller than the text of the page itself
const PAGE_HEIGHT = 320px    # the most of the page that shows. The wheel scrolls through the rest.

"The lines of a Markdown file that a breadcrumb previews, laid out as the page lays out its own lines"
mutable struct FilePage
  flows::Vector{Flow}
  tops::Vector{px}   # how far each line is under the first
  tall::px
  more::Bool
  scroll::Scroll
end

"How wide what's under the breadcrumb `l` is"
room(l::Breadcrumb) = (e = editor(l); (l.inline ? min(LISTING_W, e.width) : e.width - 2PANEL_PAD) - 12px)

"The Markdown file at `path`, laid out for the breadcrumb `l`. It's laid out again when the page's text changes its size, font, weight or colours."
filepage(l::Breadcrumb, path) = begin
  e = editor(l)
  wide = room(l) - 28px   # the page has 14px of room on each side
  kept!(l, path, (:page, wide, e.zoom, look_key(e), e.font, e.weight)) do path
    found = reading(path, tidy=false)
    found === nothing && return nothing
    lines, more = found
    kinds = classify(lines)
    zoom = e.zoom
    e.zoom = zoom * PAGE_ZOOM
    # -1 says that the line isn't one of the document's, so its inline code isn't run
    flows = try
      [laid(e, lines[i], kinds[i], false, -1, wide) for i in eachindex(lines)]
    finally
      e.zoom = zoom
    end
    tops = accumulate(+, map(tall, flows)) .- map(tall, flows)
    total = sum(tall, flows, init=0px)
    FilePage(flows, tops, total, more, Scroll(width(grow=grow), height(min(total + 2TEXT_PAD, PAGE_HEIGHT))))
  end
end

"A Markdown file as it reads. Only the lines in view are made."
pageview(e, p::FilePage) = begin
  from = p.scroll.offset - TEXT_PAD
  lo = something(findlast(<=(from), p.tops), 1)
  hi = something(findfirst(>(from + PAGE_HEIGHT), p.tops), length(p.tops) + 1) - 1
  under = p.tall - (p.tops[hi] + tall(p.flows[hi]))
  Box(width(grow=grow), padding(14px, 0px), radius(5px), background(colours.bg), clip=true,
    reuse!(p.scroll, Column(width(grow=grow), Alignment.Start,
      spacer(TEXT_PAD + p.tops[lo]),
      [describe(e, Item(0, 0, 0px, tall(f), f), f) for f in p.flows[lo:hi]]...,
      spacer(TEXT_PAD + under))))
end

# --- the pages of a PDF file --------------------------------------------------------------------

describe(p::Pages) = begin
  e = try editor(p) catch; nothing end
  # Twice as many pixels as px, so that the page is sharp on a screen with 2 pixels to the px
  wide = round(Int, 2num(p.wide))
  key = if e !== nothing && page_async(e)
    status, val = pdf_page_async(p.path, p.page, wide)
    if status === :loading
      redraw_in!(e, 0.02)
      return Box(width(grow=grow), LoadingBox(label="Loading $(basename(p.path))…", tall=240px))
    end
    status === :ready ? val : nothing
  else
    pdf_page(p.path, p.page, wide)
  end
  key === nothing && return Box(label("This page can't be shown", 12px, color=colours.dim))
  shape = image_aspect(key)
  arrow(name, on) = Icon(name, size=11px, color=on ? colours.dim : colours.faint)
  Column(Alignment.Start, child_gap=6px,
    fillable(p, (:pdf, p.path, p.page), Image(key, fixed(p.wide), height(p.wide / shape), radius(3px), border(1px, :solid, colours.line))),
    (p.count > 1 ? (Row(fixed(p.wide), height(22px), justify=Alignment.Center, child_gap=10px,
       arrow("chevron-left", p.page > 1), label("Page $(p.page) of $(p.count)", 12px, color=colours.dim),
       arrow("chevron-right", p.page < p.count)),) : ())...)
end

cursor(p::Pages) = p.count > 1 ? :hand : :arrow

"Go on by `by` pages, as far as the first page or the last"
turn!(p::Pages, by) = (p.page = clamp(p.page + by, 1, max(1, p.count)); handled)

onkey(p::Pages, ev::KeyPress{Keys.mouse_left}) = begin
  focus(p)
  r = rect(p)
  r === nothing ? handled : turn!(p, ev.window.mouse[1] < r.left + p.wide / 2 ? -1 : 1)
end
# The arrow keys turn the pages too, once a click has given them the keyboard
onkey(p::Pages, ev::KeyPress{Keys.left}) = unmodified(ev) ? turn!(p, -1) : nothing
onkey(p::Pages, ev::KeyPress{Keys.right}) = unmodified(ev) ? turn!(p, 1) : nothing

"The pages of the PDF file at `path`, or nothing if it isn't a PDF file that Ladder can read"
pager(l::Breadcrumb, path) = begin
  v = l.viewer
  v isa Pages && v.path == path && return v
  hush!(l)
  n = pdf_pages(path)
  n == 0 ? nothing : (l.viewer = own!(l, Pages(path=path, count=n)))
end

# --- what shows for each kind of file --------------------------------------------------------------

"Every icon that `file_icon` can give, and those of a file that's only shown: of a binary file, and of the button that opens the file in its own app. The built app reads them all when it's made."
const FILE_ICONS = ("file-earmark", "file-earmark-text", "file-earmark-image", "file-earmark-music", "file-earmark-play", "box", "terminal", "chat-text", "film", "image",
                    "file-earmark-pdf", "file-earmark-zip", "file-earmark-spreadsheet", "file-earmark-font", "file-earmark-richtext",
                    "file-earmark-code", "file-earmark-binary", "box-arrow-up-right", "chevron-left", "chevron-right", "database", "activity", "list-ul")

"The picture kept under `key`, no taller than `most` and no wider than 420px. A picture of a page has a line round it."
framed(key, most=260px; page=false) = begin
  shape = image_aspect(key)
  w = min(420px, most * shape)
  page ? Image(key, fixed(w), height(w / shape), radius(3px), border(1px, :solid, colours.line)) :
         Image(key, fixed(w), height(w / shape), radius(4px))
end

"The `FS.File` object for `path`, or nothing when `path` isn't a regular file."
file_object(path) = isfile(stat_of(path)) ? (try FS.File(path) catch; nothing end) : nothing

unmade_object(path) = begin
  (ispath(stat_of(path)) || isempty(splitext(path)[2])) && return nothing
  o = try FS.File(path) catch; nothing end
  o !== nothing && Base.invokelatest(embeds_unmade, o) === true ? o : nothing
end

const FILE_HOOK_WORLD = Ref(zero(Base.get_world_counter()))
const FILE_VIEW_CACHE = Dict{String,Bool}()
const FILE_LABEL_CACHE = Dict{String,String}()

file_hooks_fresh!() = begin
  w = Base.get_world_counter()
  w == FILE_HOOK_WORLD[] && return
  empty!(FILE_VIEW_CACHE)
  empty!(FILE_LABEL_CACHE)
  FILE_HOOK_WORLD[] = w
end

"Cached `has_file_view` check for `path`, invalidated automatically when Julia's world age changes."
file_has_view(path::AbstractString) = begin
  isempty(path) && return false
  file_hooks_fresh!()
  key = String(path)
  kept = get(FILE_VIEW_CACHE, key, nothing)
  kept === nothing || return kept
  o = file_object(key)
  o === nothing && return false
  res = Bool(Base.invokelatest(has_file_view, o))
  length(FILE_VIEW_CACHE) >= 512 && empty!(FILE_VIEW_CACHE)
  FILE_VIEW_CACHE[key] = res
end

"Cached `file_view_label` lookup for `path`, invalidated automatically when Julia's world age changes."
file_custom_label(path::AbstractString) = begin
  isempty(path) && return ""
  file_hooks_fresh!()
  key = String(path)
  kept = get(FILE_LABEL_CACHE, key, nothing)
  kept === nothing || return kept
  o = file_object(key)
  o === nothing && return ""
  res = String(Base.invokelatest(file_view_label, o))
  length(FILE_LABEL_CACHE) >= 512 && empty!(FILE_LABEL_CACHE)
  FILE_LABEL_CACHE[key] = res
end

push!(BLOCK_ICONS, "hourglass-split")

"""
What shows in place of the model of a STEP or IGES file, `name`, while
SolidCraft makes it, or when it can't: what it's doing and how long it has
taken, or why there's no model
"""
solid_wait(s::SolidModel, name) = begin
  words, more = !isempty(s.problem) ? ("Ladder can't show $name", s.problem) :
                s.waiting ? ("Waiting for SolidCraft", "It's reading other files first.") :
                ("SolidCraft is reading $name", "$(round(Int, s.seconds)) s. A big file can take two minutes. Ladder keeps the model, so the next time is quick.")
  Column(width(grow=grow), padding(40px, 20px), child_gap=8px, Alignment.Center, name="Solid",
    Icon(isempty(s.problem) ? "hourglass-split" : "box", size=28px, color=colours.faint),
    Box(label(words, 14px)),
    Box(Text(more, size=12px, family=SANS, color=colours.dim, wrap=WrapMode.words, align=TextAlign.Center)))
end

"""
What shows for the file at `path`, or nothing if the file has no preview. `ext`
is the end of the file's name. `note(words)` adds words to the line under the
preview.
"""
peek(l::Breadcrumb, path, ext, note) = begin
  o = file_object(path)
  if o !== nothing
    custom = Base.invokelatest(file_preview, l, o, note)
    custom === nothing || return custom
  end
  # A picture, a model and a video have a button that makes them fill the window
  pic(key, more...; kw...) = fillable(l, (:picture, key), framed(key, more...; kw...))
  if ext in PICTURES
    return pic(path)
  elseif ext in MAC_PICTURES
    key = picture(path)
    key === nothing || return pic(key)
  elseif ext in MODELS || ext in SOLIDS
    viewer = model(l, path)
    viewer === nothing || return fillable(l, (:node, viewer), viewer, wide=:grow)
    if ext in SOLIDS
      # SolidCraft makes the model of a STEP or IGES file, so the preview says how long that has taken until it comes
      s = solid_state(path)
      isempty(s.problem) && redraw_in!(l, 1)
      return solid_wait(s, basename(path))
    end
  elseif ext in DESIGNS
    viewer = design(l, path)
    return fillable(l, (:node, viewer), viewer, wide=:grow)
  elseif ext in CUTS
    viewer = video(l, path)
    return fillable(l, (:node, viewer), viewer, wide=:grow)
  elseif ext in ARTS
    viewer = art_preview(l, path)
    return fillable(l, (:node, viewer), viewer, wide=:grow)
  elseif ext in TERMINALS
    return terminal(l, path)
  elseif ext in SOUNDS
    return player(l, path, AudioPlayer)
  elseif ext in VIDEOS
    p = player(l, path, VideoPlayer)
    return fillable(l, (:node, p), p, wide=video_wide(p))
  elseif ext == ".pdf" && reads_pdfs()
    found = pager(l, path)
    found === nothing || return found
  elseif ext in ZIPS
    list = kept!(zipped, l, path, :zip)
    list === nothing && return nothing
    note("$(length(list.lines)) file$(length(list.lines) == 1 ? "" : "s")")
    return textview(list, "")
  elseif ext in DATABASES && Databases.isdatabase(path)
    found = kept!(db_tabled, l, path, :table)
    found === nothing && return nothing
    table, said = found
    note(said)
    return tableview(table)
  elseif is_trace_file(path)
    td = load_trace(path)
    if isempty(td.problem)
      s = trace_summary(td)
      note(format_trace_value(s.total, s.unit))
      hs = hotspots(td; by=:self, limit=6)
      rows = [Row(width(grow=grow), padding(6px, 2px), child_gap=8px, Alignment.Center,
                  Row(width(grow=grow), clip=true, label(r.name, 12px, color=colours.ink)),
                  label("$(round(r.self_pct, digits=1))%", 11.5px, color=colours.dim)) for r in hs]
      return Column(width(grow=grow), padding(6px), child_gap=2px, radius(5px), background(colours.bg), rows...)
    end
  elseif is_log_file(path)
    idx = load_logs(path)
    if isempty(idx.problem)
      s = logs_summary(idx)
      note("$(commas(s.lines)) lines" * (s.errors > 0 ? ", $(commas(s.errors)) errors" : ""))
      n = min(length(idx.entries), 10)
      lines = [idx.entries[i].preview for i in 1:n]
      return textview(FileText(lines, length(idx.entries) > n), "")
    end
  elseif ext in TABLES
    table = kept!(tabled, l, path, :table)
    table === nothing && return nothing
    note(table.more ? "the first $(length(table.rows) - 1) rows" : "$(length(table.rows) - 1) row$(length(table.rows) == 2 ? "" : "s")")
    return tableview(table)
  elseif ismarkdown(path)
    page = filepage(l, path)
    page === nothing && return nothing
    page.more && note("the first $(bytes(MOST_TEXT)) of $(bytes(filesize(path)))")
    return pageview(editor(l), page)
  elseif ext in DOCUMENTS || ext in FONTS
    key = thumbnail(path)
    return key === nothing ? nothing : pic(key, 400px, page=ext in DOCUMENTS)
  end
  text = text!(l, path)
  if text !== nothing
    text.more && note("the first $(bytes(MOST_TEXT)) of $(bytes(filesize(path)))")
    return textview(text, file_lang(path))
  end
  # The Finder has a picture for many kinds of file that have none here
  key = thumbnail(path)
  key === nothing ? nothing : pic(key)
end

"What shows under the path of a file: its picture, its model, its player, its pages or its text, and when it last changed"
preview(l::Breadcrumb, path) = begin
  isfile(path) || return Box(height(0px))
  ext = lowercase(splitext(path)[2])
  # A player that was made for another file stops when the path leaves that file
  l.viewer !== nothing && l.viewer.path != path && (hush!(l); l.viewer = nothing)
  about = "Changed " * time_text("%-d %b %Y, %H:%M", mtime(path))
  content = try
    peek(l, path, ext, words -> (about *= "  ·  " * words))
  catch
    nothing
  end
  content === nothing && (content = label("This file has no preview", 12px, color=colours.dim))
  Column(width(grow=grow), Alignment.Start, padding(6px), child_gap=8px,
    content, label(about, 12px, color=colours.dim))
end

cursor(::FileEntry) = :hand

onkey(r::FileEntry, ev::KeyPress{Keys.mouse_left}) = begin
  l = r.parent::Breadcrumb
  # A click with ⌘ held shows the file in the window, as a click on a link with ⌘ held does. In a `view` block any
  # click does, since the block shows the folder that its line names.
  (only_held(r, Keys.cmd) || l.parent isa ViewBlock) && !l.folders && return show_crumb!(l, r.path, ev.window)
  l.at = r.path
end

# --- a file that isn't Markdown, in the page -------------------------------------------------
#
# A click on a file in the sidebar shows the file in the page, whatever kind of
# file it is. Ladder changes Markdown files, Julia files and the text of any
# other file of text. A file that isn't text is only shown, and the top bar
# has a lock (see `ReadOnly`). The button beside the lock opens the file in the
# app that the Mac uses for it.
#
# A Julia file is one block of code, with no lines that open and close it. You
# type in it as in a `julia` code block of a page: ⌘Return runs the expression
# that the caret is in, a list offers names, a bracket comes with the bracket
# that closes it, and ⌘S writes the file. What its code comes to has three
# levels under the value, as it has in a `julia` code block: with the slider in
# the top bar, the box after a piece of code shows the code as Julia infers it,
# its LLVM code or its assembly.
# "what Julia code ran, down a level" says more.
#
#   - A file of text shows its text, and you change it as you change a Julia
#     file: Return starts the new line under the one before, Tab indents, a
#     bracket comes with the one that closes it, and ⌘S writes the file. A file
#     of code has the colours that a code block has. Its tabs stay tabs, and a
#     file whose lines end as Windows ends them keeps them so. A file that the
#     Mac marks as read-only, one that's longer than `MOST_PAGE`, and one with a
#     line of more than `MOST_LINE` characters are only shown: see `text_look`.
#   - A picture, a model, a sound, a video, a PDF file, a CSV file, a Word file
#     and a font show as they do under a file path, as big as the page has room for.
#   - A CSV file shows as a table as wide as the window, which you can sort and
#     filter by its headings. "a CSV file in the page" says more.
#   - A JSON file shows as a tree of its values. "a JSON file as a tree"
#     says more. So does a TOML file, with its tables as the tree's objects.
#   - A file of text, a CSV file and a JSON file have levels under what they
#     show: the file's text, its bytes in hexadecimal, and its bits. The
#     slider in the top bar goes to each. "the slider of the levels" says more.
#     So has a file with a viewer of its own that's text, like an SVG
#     picture: its text is the level under the picture. You change the text
#     of each of these, and a step up to what it shows writes the change first.
#   - A zip shows the list of the files in it.
#   - Any other file is a binary file. The page says so, and a button there
#     shows the file's bytes in hexadecimal.

const MOST_LINE = 2000     # characters. A longer line of a file's text stops there.
const MOST_HEX = 160_000   # bytes. The lines of a longer file stop there.
const MOST_BITS = 80_000   # bytes. The lines of bits of a longer file stop there.

"True when a file whose name ends with `ext` has a viewer of its own, so it doesn't show as text"
viewed(ext) = ext in PICTURES || ext in MAC_PICTURES || ext in MODELS || ext in SOLIDS || ext in SOUNDS || ext in VIDEOS || ext == ".pdf" ||
              ext in TABLES || ext in DATABASES || ext in DOCUMENTS || ext in FONTS

"A line of a file's text as the page shows it: a tab is two spaces, and a very long line stops with an …"
shown_line(line) = begin
  s = replace(line, '\t' => "  ")
  length(s) > MOST_LINE ? first(s, MOST_LINE) * "…" : String(s)
end

"The buffer that shows the file at `path`, which isn't Markdown. A JSON file and a TOML file show as a tree and an HTML file as its page, or with `tree` false as their text."
look(path; tree=true) = begin
  ext = lowercase(splitext(path)[2])
  if table_edits(path)
    return table_look(path)   # a CSV file that its table changes: see "changing a CSV file"
  elseif ext in ZIPS
    return Buffer(path=path, view=:file)   # the list of what it holds: see "a zip file"
  elseif tree && (is_trace_file(path) || is_log_file(path))
    return Buffer(path=path, view=:file)
  elseif tree && ext in TREES && json_of(path) !== nothing
    return Buffer(path=path, view=:file)
  elseif tree && ext in HTMLS && text_file(path)
    return Buffer(path=path, view=:file)   # the page that its HTML makes: see "an HTML file as its page"
  elseif tree && ext in TERMINALS
    return Buffer(path=path, view=:file)   # the terminal that it keeps: see "a terminal's file"
  elseif tree && ext in CHATS
    return Buffer(path=path, view=:file)   # the session that it keeps: see "a session's file"
  elseif tree && ext in CUTS
    return Buffer(path=path, view=:file)   # the video editor for the .cut project file
  elseif tree && ext in ARTS
    return Buffer(path=path, view=:file)   # the image editor for the .art project file
  elseif tree && file_has_view(path)
    return Buffer(path=path, view=:file)
  elseif !viewed(ext)
    # A file of text shows its text. So does an empty file, like a .css file that was just made.
    shown = text_look(path)
    shown === nothing || return shown
  end
  Buffer(path=path, view=:file)
end

"""
The buffer that shows the text of the file at `path`, or nothing if the file
isn't text. The text of a file that the page changes is the file's lines as
they are (see `editable_text`). Any other text shows with a tab as two spaces,
and a very long line cut short.

A file with a line of more than `MOST_LINE` characters, like a script that a
tool squeezed onto one line, is only shown, with its long lines cut short, and
the top bar says so. The colours of a line and the brackets that glow at the
caret are worked out from the whole line, so a key in a line of a million
characters took 40 seconds.
"""
text_look(path) = begin
  lines = editable_text(path) ? text(path) : nothing
  if lines !== nothing && !any(too_long, lines)
    b = Buffer(path=path, lines=lines, disk=copy(lines), told=copy(lines), view=:text, fixed=protected(path))
    b.sent = b.told   # nothing has changed from outside yet
    return b
  end
  found = try reading(path, tidy=false, most=MOST_PAGE) catch; nothing end
  found === nothing && return nothing
  lines, more = found
  about = more ? "First $(bytes(MOST_PAGE)) of $(bytes(filesize(stat_of(path))))" :
          any(too_long, lines) ? "Lines over $(commas(MOST_LINE)) characters are cut short" : ""
  Buffer(path=path, view=:text, lines=map(shown_line, lines), about=about)
end

"True when the line `s` is longer than `MOST_LINE` characters"
too_long(s::AbstractString) = ncodeunits(s) > MOST_LINE && length(s) > MOST_LINE

"True when `b` shows a profile/trace file at any of its levels"
trace_page(b::Buffer) = b.view in FILE_VIEWS && isfile(stat_of(b.path)) && is_trace_file(b.path)
"True when `b` shows a structured `.jsonl`/`.ndjson` log file at any of its levels"
log_page(b::Buffer) = b.view in FILE_VIEWS && isfile(stat_of(b.path)) && is_log_file(b.path)

"""
The ways that the file of `b` can show, from its lowest level to its highest,
or () for a page and for a file with one way to show. A file of text shows as
its bits, its bytes in hexadecimal and its text. A JSON file and a CSV file
have a level over their text: :file, which is the tree of the one and the
table of the other. So has an HTML file: the page that its HTML makes.
"""
const FILE_VIEWS_CACHE = Dict{Tuple{String,Symbol},Tuple{Float64,Tuple}}()

file_views(b::Buffer) = begin
  b.view in FILE_VIEWS || return ()
  now = time()
  key = (b.path, b.view)
  hit = get(FILE_VIEWS_CACHE, key, nothing)
  hit !== nothing && now - hit[1] < 0.25 && return hit[2]
  res = compute_file_views(b)
  length(FILE_VIEWS_CACHE) >= 256 && empty!(FILE_VIEWS_CACHE)
  FILE_VIEWS_CACHE[key] = (now, res)
  res
end

compute_file_views(b::Buffer) = begin
  isdir(stat_of(b.path)) && return ()   # a folder that shows in the page has one way to show
  (trace_page(b) || log_page(b) || json_page(b) || html_page(b) || term_page(b) || chat_page(b) || cut_page(b) || art_page(b) || pdf_page(b)) && return FILE_VIEWS
  if file_has_view(b.path)
    s = stat_of(b.path)
    isfile(s) && (filesize(s) == 0 || text_file(b.path)) && return FILE_VIEWS
    # A file of bytes that an extension shows, like a capture of packets, has its bits and its bytes under that, and no text
    isfile(s) && return BYTE_VIEWS
  end
  ext = lowercase(splitext(b.path)[2])
  text_file(b.path) || return ()
  # A file with a viewer of its own that's text, like an SVG picture, has its text under what the viewer shows
  ext in TABLES || viewed(ext) ? FILE_VIEWS : FILE_VIEWS[1:3]
end

"The ways that a file of bytes with a view of its own shows, from the lowest level. See `file_views`."
const BYTE_VIEWS = (:bits, :hex, :file)

# --- the ways of a file's highest level -----------------------------------------------------
#
# A JSON file's values and a CSV file's rows are the same kind of thing: a
# list of things, each with a value for each name. So the highest level of
# each shows in three ways: as a tree, as a table or as a chart. A JSON file
# starts as its tree, and a CSV file as its table. A TOML file's values are
# JSON's, so it has the same three ways, and starts as its tree. `top_ways` says whether a
# file has the three, and `top_way` which one a window shows it in.
# code/levels_view.jl gives them to the ladder, and files/file_ways.jl draws
# the ways that a kind of file doesn't start in.

"The ways that the highest level of a JSON file or a CSV file shows in, in the order of their tags from the ladder"
const TOP_WAYS = (:tree, :table, :chart)
const TRACE_JSON_TOP_WAYS = (:trace, :tree, :table, :chart)
const LOG_TOP_WAYS = (:logs, :table, :chart, :tree)

# A SolidCraft design shows in two ways: the design itself in its editor, and the sheet of its drawing. A drawing is
# in the same file as the design, so it's a way of the file's highest level, beside the design.
"The ways that a SolidCraft design's file shows in, in the order of their tags in the ladder: see `drawing_page`"
const DESIGN_TOP_WAYS = (:model, :drawing)

"True when the file at `path` is a SolidCraft design"
design_file(path::AbstractString) = lowercase(splitext(path)[2]) in DESIGNS

top_ways_for(path::AbstractString) = design_file(path) ? DESIGN_TOP_WAYS : is_log_file(path) ? LOG_TOP_WAYS : is_trace_json(path) ? TRACE_JSON_TOP_WAYS : TOP_WAYS
default_top_way(path::AbstractString) = design_file(path) ? :model : is_log_file(path) ? :logs : is_trace_json(path) ? :trace : lowercase(splitext(path)[2]) in TREES ? :tree : :table

"What a window keeps of the way that each file's highest level last showed in: see `top_way`"
mutable struct TopWays
  of::Dict{String,Symbol}
end
TopWays() = TopWays(Dict{String,Symbol}())

"True when the highest level of the file of `b` shows in multiple ways (JSON/TOML, CSV/TSV, Chrome trace JSON, or JSONL/NDJSON logs)"
top_ways(b::Buffer) = b.view in FILE_VIEWS && isfile(b.path) && (json_page(b) || log_page(b) || is_trace_json(b.path) || (lowercase(splitext(b.path)[2]) in TABLES && file_views(b) == FILE_VIEWS))

"The way that the window of `e` shows the highest level of the file at `path` in."
top_way(e, path=e.buf.path) = get(state_of(e, TopWays).of, path, default_top_way(path))

"Show the highest level of the file at `path` in the way `way`, in the window of `e`"
top_way!(e, way::Symbol, path=e.buf.path) = (state_of(e, TopWays).of[path] = way; e)

"The way that the page of `e` shows the file at `path` in. Only the file that the window is on shows in the way that was chosen. A file in another page, like a table in a gallery, shows in the way that its kind starts in."
shown_way(e, path) = e.buf.path == path && top_ways(e.buf) ? top_way(e) : default_top_way(path)

"""
The bytes of the file at `path` as lines of text. Each line has 16 bytes in
hexadecimal, then the same bytes as characters. A byte that isn't a character of plain text shows as a dot.
"""
hexlines(path) = byte_lines(open(io -> read(io, MOST_HEX), path), :hex)

"The bytes `data` as the lines of the level `view`, :hex or :bits"
byte_lines(data::Vector{UInt8}, view::Symbol) = begin
  row = byte_grid(view).row
  [byte_line(view, @view data[at+1:min(at + row, end)]) for at in 0:row:max(0, length(data) - 1)]
end

"""
One line of a file's bytes at the level `view`: the bytes `row` as digits, then
the same bytes as characters. It doesn't say where in the file they are: the
top bar says where the page's mark is.
"""
byte_line(view::Symbol, row::AbstractVector{UInt8}) = begin
  g = byte_grid(view)
  io = IOBuffer(sizehint=g.chars + g.row)
  for (k, x) in enumerate(row)
    print(io, ' '^(byte_col(view, k - 1) - position(io)), string(x, base=g.base, pad=g.digits))
  end
  print(io, ' '^(g.chars - position(io)))
  foreach(x -> write(io, 0x20 <= x < 0x7f ? x : UInt8('.')), row)
  String(take!(io))
end

"What the top bar says of the bytes of the file at `path`: how many of them show, when not all do"
hex_about(path) = filesize(path) > MOST_HEX ? "First $(bytes(MOST_HEX)) of $(bytes(filesize(path)))" : ""

"""
The bytes of the file at `path` as lines of bits. Each line has `BITS_ROW`
bytes as the 8 bits of each, then the same bytes as characters. A byte that isn't a character of plain text
shows as a dot.
"""
bitlines(path) = byte_lines(open(io -> read(io, MOST_BITS), path), :bits)

"What the top bar says of the bits of the file at `path`: how many of its bytes show, when not all do"
bits_about(path) = filesize(path) > MOST_BITS ? "First $(bytes(MOST_BITS)) of $(bytes(filesize(path)))" : ""

"""
The buffer that shows the file at `path` at the level `view`: :bits for its
bytes as bits, :hex for its bytes in hexadecimal, :text for its text, and
:file for what `look` shows, like the tree of a JSON file or the table of a
CSV file. A file that has no text shows as `look` shows it.
"""
look(path, view::Symbol) = begin
  view in (:file, :text) && table_edits(path) && return table_look(path, view)
  view == :text && lowercase(splitext(path)[2]) == ".pdf" && isfile(path) && return pdf_text_look(path)
  view == :text && editable_text(path) && return text_look(path)   # the text that the page changes, an empty file's too
  # The page keeps the lines as it read them, so that ⌘S writes only the bytes that you changed: see `save_bytes!`
  view == :bits && return (lines = bitlines(path); Buffer(path=path, view=:bits, lines=lines, disk=copy(lines), about=bits_about(path)))
  view == :hex && return (lines = hexlines(path); Buffer(path=path, view=:hex, lines=lines, disk=copy(lines), about=hex_about(path)))
  # A terminal's file is read each time, since its shell writes it while it shows
  (view == :text && (text_file(path) || lowercase(splitext(path)[2]) in (TERMINALS..., CHATS..., CUTS..., ARTS...))) || return look(path)
  something(text_look(path), look(path))
end

"Show the bytes of the file that the page shows, in hexadecimal"
hex!(e) = begin
  b = e.buf
  (readonly(b) && isfile(b.path)) || return e
  b.lines, b.about, b.view = hexlines(b.path), hex_about(b.path), :hex
  b.disk = copy(b.lines)
  b.caret = b.anchor = (1, 0)
  b.saved = b.version += 1
  e.scroll.offset = 0px
  focus(e)
  e
end

"""
`n` rows that are each `high` tall, `PREVIEW_LINES` of them at a time. The
wheel scrolls through the rest. `row(i)` makes row `i`. Only the rows in view
are made, so a long file costs no more than a short one.
"""
scrolled(row, scroll::Scroll, n, high=LINE_H) = begin
  lo = clamp(floor(Int, (scroll.offset - TEXT_PAD) / high), 0, max(0, n - PREVIEW_LINES))
  hi = min(n, lo + PREVIEW_LINES + 2)
  Box(width(grow=grow), padding(10px, 0px), radius(5px), background(colours.bg), clip=true,
    reuse!(scroll, Column(width(grow=grow), Alignment.Start,
      spacer(TEXT_PAD + high * lo),
      [row(i) for i in lo+1:hi]...,
      spacer(TEXT_PAD + high * (n - hi)))))
end

"""
What the breadcrumb `l` keeps of the file at `path`: what `make(path)` gave, or
nothing if `make` found nothing to show. It's made again when the file changes.
`kind` names what's kept, so that two kinds of preview don't take each other's.
"""
kept!(make, l::Breadcrumb, path, kind) = begin
  key = (kind, path, mtime(path))
  l.read == key || (l.read = key; l.text = something(make(path), false))
  l.text === false ? nothing : l.text
end

"The text of the file at `path` for the breadcrumb `l`, or nothing if the file isn't text"
text!(l::Breadcrumb, path) = kept!(l, path, :text) do path
  found = reading(path)
  found === nothing ? nothing : FileText(found...)
end

"A file's size in words, like 6.5 KB"
bytes(n) = begin
  n < 1000 && return "$n bytes"
  for unit in ("KB", "MB", "GB")
    n /= 1000
    (n < 1000 || unit == "GB") && return "$(n < 10 ? round(n, digits=1) : round(Int, n)) $unit"
  end
end
