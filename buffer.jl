# The document: the lines of an open file, its carets and selections, what each
# line is, and the edits to it, with undo and redo. A Buffer knows nothing of
# the window.
#
#     b = load("/Users/sam/notes.md")
#     edit!(b, (1, 0), (1, 0), "# Notes\n")
#     undo!(b)

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe version
@use "github.com/jkroso/UI.jl" redraw_in!
@use "./markdown" Kind Line classify front_matter reclassify looks_back
@use "./code/highlight" left_open bytree
@use "./code/tree" Parsed isfresh parsed parse_again!
@use "./shared" SyncDict WORKING WORKING_LOCK
@use "./blocks/sheet" parts
@use "./blocks/spreadsheet" moved
@use "./merge" changes combine follow
@use "./files/eml" => Eml
@use "./files/remote" => Remote
@use "./files/whole_file" write_whole
@use "./paths" on_computer computer_answers stat_of
@use "./folder_page" MARKDOWN ZIPS CUTS ARTS TABLES TERMINALS CHATS on_screen
@use "./look" exports...
@use "./flow" exports...
@use "./blocks/schedule" => Schedules
@use "./blocks/filter" => Filters
@use "./blocks/timelog" => Timelogs
@use "./blocks/chart" => Charts
@use "./blocks/save" => Saves
@use "./blocks/signature" => Signatures

export look, table_text, editable_text, text_source, cut_source, art_source, pdf_text, in_browser, web_address, copied_from, julia_own, is_reply, web_site, site_runs,
       inspread, insheet, shared_lang, shown_only!, sandbox_only!, Pos, PageCache, reset_page_cache!, Buffer, readonly, protected, isremote, web_link,
       foreign, sandboxed, may_read, runs_sums, page_site, caretless, follows_links, stamp, load, text, load_email,
       refresh!, file_lang, kinds, Opens, OPENS, leaves_open, string_opens, look_in_block, same_chars, string_open,
       dirty, name, selecting, selection, block_selection, select_blocks!, head, rest, excerpt, others, keep_others!, clash, touching, as_one, join_touching, snapshot,
       restore!, edit!, replace_text!, undo!, redo!, writes, lines_of_file, save!, sealed, sign_edit!, crlf, ismarkdown, CODE_FILES, iscode,
       MOST_TEXT, MOST_PAGE, reading, HEX, HEX_BYTES, HEX_CHARS, BITS, BITS_ROW, BITS_CHARS, same_text,
       unchanged, change_since, line_end, FOLDER_PAGE, working_dir, in_folder, page_key, unescaped, bytes_page, byte_grid, byte_col, row_bytes, byte_edits, STEP, FILE_VIEWS, JULIA, LIVE,
       TEXT_READ, text_file, SCHEDULE, FILTER, CODE_RUNS, LOAD, QUERY, FOLDER_PAGES, TIMELOG, HTMLS, TERM_CARETS,
       TERM_PASTS, VIEW_BLOCK, PAGE_MODULES, table_reads, CHART, SAVE, RUN_WAIT, LAST_RUN, work_ended, fetches,
       MATTER_TITLES, MATTER_CARDS, PAGE_MEDIA, page_media

# A kind of page or of file decides these, so this file only names them. The
# file that knows the kind gives each its methods.

"The buffer that shows the file at `path`, which isn't Markdown, as its kind of file shows it"
function look end

"True when `b` shows the table or the text of a CSV file that its page changes"
function table_text end

"True when the file at `path` is a page of the browser folder"
function in_browser end

"The address on the web of the page at `path`"
function web_address end

"The address of the page on the web that the file at `path` is a copy of, or \"\" when it's no copy"
function copied_from end

"True when the file at `path` is in a folder of Julia's own code, which Ladder never changes"
function julia_own end

"True when `path` is the path of a page that holds what an agent said in a session"
function is_reply end

"The site of `address`, like https://example.com"
function web_site end

"True when you trust `site`, so the code of its pages runs with no sandbox. False or nothing when you don't."
function site_runs end

"True when line `i` of `b` is a row of a spreadsheet"
function inspread end

"True when line `i` of `b` is a row of a sheet"
function insheet end

"The language that code in `lang` shares its names with"
function shared_lang end

"Mark the lines `ks` of blocks that show only as what they make"
function shown_only! end

"Make each code block of the lines `ks`, on a page of a site that you don't trust, one that only shows its code, unless the sandbox can run it"
function sandbox_only! end

# --- the document ----------------------------------------------------------------

const Pos = Tuple{Int,Int}   # a line, from 1, and a column, from 0

# A conservative interval, in whole lines. The first head and last tail
# lines survived this edit. No old text is retained by the journal.
struct TextChange
  before::Int
  after::Int
  old_length::Int
  new_length::Int
  head::Int
  tail::Int
  lookback::Bool
end

const CHANGE_LIMIT = 64

"Concrete typed per-buffer caches released automatically when a buffer closes or `empty!(e.flows)` advances `gen`."
Base.@kwdef mutable struct PageCache
  owner::UInt = UInt(0)
  gen::Int = -1
  notes_ver::Int = -1
  notes_len::Int = 0
  notes_lines::Vector{Int} = Int[]
  notes::Dict{String,Int} = Dict{String,Int}()
  notes_stamp::Int = 0
  inline_ver::Int = -1
  inline_len::Int = 0
  inline_lines::Vector{Int} = Int[]
  # The version of the page, and where each piece of inline code ends: see `inline_ends`. It's one field, so a thread reads both at once.
  inline_ends::Union{Nothing,Tuple{Int,Dict{String,Vector{Tuple{Int,Int}}}}} = nothing
  spelling::Dict{Tuple{String,Int},Vector{Tuple{Int,Int}}} = Dict{Tuple{String,Int},Vector{Tuple{Int,Int}}}()
  plain_flows::Dict{Tuple{String,Line,Bool,Union{Nothing,Vector{Tuple{Int,Int}}}},Flow} = Dict{Tuple{String,Line,Bool,Union{Nothing,Vector{Tuple{Int,Int}}}},Flow}()
  code_flows::Dict{Tuple{String,Line,Bool,Char},Flow} = Dict{Tuple{String,Line,Bool,Char},Flow}()
  file_flows::Dict{Tuple{String,Line,Char},Flow} = Dict{Tuple{String,Line,Char},Flow}()
  text_region::Any = nothing
  plain_cache::Any = nothing
  page_names::Any = nothing
  outline_cache::Any = nothing
  words_cache::Any = nothing
  visible_blocks::Any = nothing
  selection_boxes::Any = nothing
  laid_key::Any = nothing
  laid::Any = nothing
  opens::Any = nothing
  chunk_layout::Any = nothing
  prog_layout::Any = nothing
  wide_code::Any = nothing    # the blocks of code that the last layout found to be wider than the text: see `came_back!`
end

"Clear all cached layout/flow entries on `c` when its editor's flow generation advances."
function reset_page_cache!(c::PageCache, owner::UInt, gen::Int)
  c.owner = owner
  c.gen = gen
  c.notes_ver = -1
  c.notes_len = 0
  empty!(c.notes_lines)
  c.inline_ver = -1
  c.inline_ends = nothing
  empty!(c.spelling)
  empty!(c.plain_flows)
  empty!(c.code_flows)
  empty!(c.file_flows)
  c.text_region = nothing
  c.plain_cache = nothing
  c.page_names = nothing
  c.outline_cache = nothing
  c.words_cache = nothing
  c.visible_blocks = nothing
  c.selection_boxes = nothing
  c.laid_key = nothing
  c.laid = nothing
  c.opens = nothing
  c.chunk_layout = nothing
  c.prog_layout = nothing
  c.wide_code = nothing
  c
end

"An open file"
Base.@kwdef mutable struct Buffer
  path::String = ""
  lines::Vector{String} = [""]
  caret::Pos = (1, 0)
  anchor::Pos = (1, 0)                  # where the selection starts. The caret is its other end.
  # The other selections, when there are several at once: where each starts, and its caret. See `others`.
  others::Vector{Tuple{Pos,Pos}} = Tuple{Pos,Pos}[]
  others_for::Tuple{Pos,Pos,Int} = ((1, 0), (1, 0), -1)   # the anchor, the caret and the version that `others` goes with
  many::Bool = false                    # true while something is done at each selection in turn
  undo::Vector{Any} = Any[]
  redo::Vector{Any} = Any[]
  version::Int = 0                      # changes with every edit
  saved::Int = 0                        # the version that's in the file
  typed::Float64 = 0.0                  # when a character was last typed, to undo words not letters
  offset::px = 0px                      # how far it's scrolled
  across::px = 0px                      # how far it's scrolled to the right, in a file of code whose long lines don't wrap
  kinds::Vector{Line} = Line[]
  kinds_at::Int = -1
  changes::Vector{TextChange} = TextChange[]
  kinds_change::Union{Nothing,TextChange} = nothing
  kinds_local::Bool = false
  sealed_at::Int = -1
  sealed_val::Bool = false
  # After Escape the caret is hidden, until a click puts the caret back
  reading::Bool = false
  # True while the page is written as plain text: the part with the caret shows its markup. The window sets it from its setting.
  plain::Bool = false
  # The part of the page that the caret is on as a whole, and the text, caret and so on that it was worked out for. See `picked`.
  picked::Union{Nothing,Tuple{Int,Int}} = nothing
  picked_for::Tuple{Int,Pos,Pos,Bool,Bool} = (-1, (0, 0), (0, 0), false, false)
  # Where the caret was when the page last looked at where it is, or nothing before the first look. See `stand!`.
  stood::Union{Nothing,Pos} = nothing
  # The version of the text when the page last looked at where the caret is. See `caret_back!`.
  looked::Int = -1
  # The version, the anchor and the caret for which the selection is of whole blocks of the page. See `block_selection`.
  whole::Tuple{Int,Pos,Pos} = (-1, (0, 0), (0, 0))
  # How the file shows. A Markdown file is a document that you change, and :code is a file of
  # code that you change, which is one block of code. Any other file is only shown: :text shows
  # its text, :hex shows its bytes in hexadecimal, :bits shows them as bits, and :file shows a viewer of its kind.
  view::Symbol = :markdown
  # The language of a file of code that has no file, like Julia for a field of code. "" takes it from the file's name.
  lang::String = ""
  # True for a page that's read, and never changed or written: an email, or a file that the Mac marks as
  # read-only. The lines of an email are the email as a page, which mail.jl makes from the file: the file
  # holds the email as the server sent it.
  fixed::Bool = false
  about::String = ""                    # what the top bar says of a file that's only shown, like how much of it shows
  disk::Vector{String} = [""]           # the file's text as it was last read or written
  # The file's time when `disk` was read or written, as the disk tells it. Each page of a file has its own, so when one
  # window saves the file, another window's page of it finds the file changed, and reads it again: see `refresh!`.
  disk_at::Float64 = 0.0
  # The text as an agent last knew it: what you last sent it, with every change that was made to the file from outside since
  told::Vector{String} = [""]
  sent::Vector{String} = [""]           # the text as it was when you last sent it to an agent, or when the file was opened
  cache::PageCache = PageCache()
  parked::Vector{PageCache} = PageCache[]   # its caches for other widths of the text: see `page_cache`
  word_counts::Any = nothing            # how many words each of its lines has: see `words_left`
end

"True when `b` shows the structured `:text` representation of a PDF file (form fields and page text)."
pdf_text(b::Buffer) = b.view == :text && lowercase(splitext(b.path)[2]) == ".pdf" && isfile(b.path)

const EDITABLE_TEXT_CACHE = Dict{String,Tuple{Float64,Int64,Bool}}()

"""
True when the page changes the text of the file at `path`, as code, while it
shows the file's text: any file of text of up to `MOST_PAGE` bytes, like
HTML, CSS, a script or a file of settings, and an empty file. A JSON file and
an HTML file have a level over their text, and their text is the level under
it. These have their own ways: a PDF file, whose `:text` is its form; a CSV
file, whose text and table are the same lines (`table_text`); a zip; and the
file of a terminal or of a session, which its shell or its agent writes. A
file with a very long line shows its text cut short, and only shows it: see
`text_look`.
"""
editable_text(path) = begin
  lowercase(splitext(path)[2]) in (".pdf", TABLES..., ZIPS..., TERMINALS..., CHATS...) && return false
  s = stat(path)   # the page asks each frame, so the disk is asked once
  isfile(s) || return false
  n = filesize(s)
  n == 0 && return true
  n > MOST_PAGE && return false
  mt = s.mtime
  hit = get(EDITABLE_TEXT_CACHE, path, nothing)
  hit !== nothing && hit[1] == mt && hit[2] == n && return hit[3]
  ok = text_file(path)
  length(EDITABLE_TEXT_CACHE) > 256 && empty!(EDITABLE_TEXT_CACHE)
  EDITABLE_TEXT_CACHE[String(path)] = (mt, n, ok)
  ok
end

"""
True when `b` shows the text of a file that the page changes: see
`editable_text`. Text that's cut short, which the top bar says (`about`), like
a file with a very long line, is only shown.
"""
text_source(b::Buffer) = b.view == :text && isempty(b.about) && editable_text(b.path)

"True when `b` shows the text of a `.cut` video project file that its page changes"
cut_source(b::Buffer) = text_source(b) && lowercase(splitext(b.path)[2]) in CUTS

"True when `b` shows the text of a `.art` image project file that its page changes"
art_source(b::Buffer) = text_source(b) && lowercase(splitext(b.path)[2]) in ARTS

"""
True when the file is only shown. Ladder changes Markdown files, the files of code in `CODE_FILES`, CSV files, the text of any other file of text, and PDF `:text` form fields.
A file's bytes are only shown too, as their lines aren't the file's text. The keys that change a byte have their own code: see `byte_edits` and files/bytes_view.jl.
"""
readonly(b::Buffer) = !(b.view in (:markdown, :code) || table_text(b) || text_source(b) || pdf_text(b))

"""
True when Ladder shows the file at `path` as a page and never changes it: the
file is an email, a file of Julia's own code, or the Mac marks it as
read-only. Ladder marks each email that it keeps, and a mark that you put on a
page of your own counts the same.
"""
protected(path) = Eml.isemail(path) || julia_own(path) || (isfile(path) && !iswritable(path))

"""
True when the page `b` is locked because a signature in it went to its
signer: it waits for them, or they signed it. Nothing but a signature block
changes it then (see `sign_edit!`), so what was signed stays as it was. To
change the page, cancel the request or clear the signature.
"""
sealed(b::Buffer) = begin
  b.view == :markdown || return false
  if b.sealed_at != b.version
    b.sealed_val = Signatures.sealed(b.lines)
    b.sealed_at = b.version
  end
  b.sealed_val
end

"True when `path` is the address of a page on a web server, like https://example.com/notes.md, and not a file on the Mac. See \"a page from a web server\"."
isremote(path::AbstractString) = Remote.isaddress(path)

"""
The address of the web page that the link at `path` leads to, or nothing when
`path` isn't a link to one. A link to a site is a symbolic link whose target is
the site's address, as `ln -s https://julialang.org Julia` makes. It leads to
no file, so the Finder can't open it, but a click on it in Ladder shows the site.
"""
web_link(path::AbstractString) = begin
  (try islink(path) catch; false end) || return nothing
  to = try readlink(path) catch; return nothing end
  isremote(to) ? to : nothing
end

"""
True when somebody else wrote the page at `path` and Ladder runs none of its
code: an email. A block that would run code, like a `ui` block or a sum in a
line of text, shows as its code. A page from a web server runs its code in
the sandbox instead: see `sandboxed`.
"""
foreign(path::AbstractString) = Eml.isemail(path)

"""
True when the page at `path` is from a web server, or a copy of one, and you
don't trust its site: its code runs in the sandbox, and a block that would
read the Mac's files or ask a server shows as its code. See "the sandbox".
"""
sandboxed(path::AbstractString) =
  (isremote(path) || in_browser(path) || !isempty(copied_from(path))) && site_runs(page_site(path)) !== true

"""
True when Ladder may look at the file `src` for the page at `path`, which
names it. On Windows a name like \\\\server\\plans\\a.png is a file of another
computer, and Windows signs in there to look at it. So an email or a page from
the web with a picture there would tell that computer who opened it. Only a
page of your own has such a file.
"""
may_read(path::AbstractString, src::AbstractString) = (at = on_computer(src); isempty(at) || at == on_computer(path) || !(foreign(path) || sandboxed(path) || in_browser(path)))
"""
True when Ladder may look at the file `src` for the page of `e` now. A file of
another computer waits until that computer answers, so the window goes on
while Windows looks for one that's off. What `src` shows comes then.
"""
may_read(e, src::AbstractString) = begin
  may_read(e.buf.path, src) || return false
  said = computer_answers(src; wait=!on_screen(e))
  said === nothing && redraw_in!(e, 0.25)
  said === true
end

"True when the sums in the lines of the page of `e` run: on any page but an email. A page from the web runs them in the sandbox."
runs_sums(e) = !foreign(e.buf.path)

"The site that the page at `path` is from, like https://example.com: the site of a page from a web server or of a copy of one, or \"\""
page_site(path::AbstractString) = (at = web_address(path); isempty(at) && (at = copied_from(path)); isempty(at) ? "" : web_site(at))

"True when the page shows no caret and no key changes it: after Escape, and all the time in a page that's never changed"
caretless(b::Buffer) = b.reading || b.fixed

"True when a click with no key held on a link of the page `b` opens the link: in a page that's never changed, in a page from a web server, and in what an agent said"
follows_links(b::Buffer) = b.fixed || in_browser(b.path) || is_reply(b.path)

const stamp = Ref(0)

"""
The page of the file at `path`, read from the disk. It notes the file's time
before it reads the file, so a change that's made while it reads is read again.
"""
load(path) = (at = mtime(path); b = read_page(path); b.disk_at = at; b)

"The page of the file at `path`, as `load` reads it"
read_page(path) = begin
  Eml.isemail(path) && return load_email(path)
  md = ismarkdown(path)
  if !md
    lines = read_code(path)
    lines === nothing && return look(path)
    saved = copy(lines)
    b = Buffer(path=path, lines=lines, disk=saved, told=saved, view=:code, fixed=protected(path))
    b.sent = b.told
    return b
  end
  lines = text(path)
  saved = copy(lines)
  b = Buffer(path=path, lines=lines, disk=saved, told=saved, view=:markdown, fixed=protected(path) || Signatures.sealed(lines))
  b.sent = b.told   # nothing has changed from outside yet
  # The caret starts at the text, after any front matter, so the front matter shows as a card
  t = front_matter(b.lines)
  if t > 0
    i = something(findnext(l -> !isempty(strip(l)), b.lines, t + 1), min(t + 1, length(b.lines)))
    b.caret = b.anchor = (i, 0)
  end
  b
end
text(path) = source_lines(read(path, String))

"The lines of `s`, without the \\n or \\r\\n that ends each"
source_lines(s) = begin
  lines = sizehint!(String[], count(==(UInt8('\n')), codeunits(s)) + 1)
  start = 1
  while (stop = findnext('\n', s, start)) !== nothing
    push!(lines, String(chomp(SubString(s, start, stop))))
    start = stop + 1
  end
  push!(lines, String(SubString(s, start)))
end

"""
The email file at `path`, as a page that's read and not changed: who it's from
and its subject at the top, then its text. A file that isn't an email after
all shows as any other file does.
"""
load_email(path) = begin
  lines = try Eml.render(path) catch; return look(path) end
  saved = copy(lines)
  b = Buffer(path=path, lines=lines, disk=saved, told=saved, fixed=true)
  b.sent = b.told
  t = front_matter(b.lines)
  i = something(findnext(l -> !isempty(strip(l)), b.lines, t + 1), min(t + 1, length(b.lines)))
  b.caret = b.anchor = (i, 0)
  b
end

"""
Read the file again if something else changed it on the disk, like an agent
that's working on the page with you. A document with changes that aren't saved
keeps them, and gets the file's changes too. Where both changed the same lines,
the document keeps its own. Returns the lines of the document that changed, as
`changes` gives them, or nothing.
"""
refresh!(b::Buffer) = begin
  isempty(b.path) && return
  s = stat_of(b.path)
  isfile(s) || return
  # The Mac's mark can go on a file, or come off it, while the file is open
  prot = Eml.isemail(b.path) || julia_own(b.path) || !iswritable(b.path) || sealed(b)
  if b.fixed != prot
    b.fixed = prot
    b.picked_for = (-1, (0, 0), (0, 0), false, false)
  end
  at = s.mtime
  at == b.disk_at && return
  b.disk_at = at
  unsaved = false
  if readonly(b)
    # Bytes that you changed and haven't saved stay as you changed them. ⌘S writes only those bytes: see `save_bytes!`.
    bytes_page(b) && dirty(b) && return
    # A file that's only shown is read again as it was shown: as bytes, or as its kind of file. A JSON file that
    # shows its text goes on showing its text.
    new = look(b.path, b.view)
    b.view, b.about = new.view, new.about
    lines = new.lines
    bytes_page(b) && (b.disk = new.disk)
    # A file can become one whose text the page changes, like one whose very long lines went
    text_source(new) && ((b.disk, b.told, b.sent, b.fixed) = (new.disk, new.told, new.sent, new.fixed))
  elseif pdf_text(b)
    # A PDF's `:text` buffer holds formatted structured text, never the raw binary PDF bytes on disk.
    dirty(b) && return
    new = look(b.path, :text)
    lines = new.lines
    b.disk = copy(lines)
  else
    theirs = Eml.isemail(b.path) && b.view == :markdown ? (try Eml.render(b.path) catch; b.disk end) : text(b.path)
    theirs == b.disk && return
    # An agent knows the changes it made to the file, and none of yours until you send them
    b.told = combine(b.disk, b.told, theirs, keep=:theirs)
    # The page's lines are a copy, so a change that you make to them later never changes `disk` too
    lines = dirty(b) ? combine(b.disk, b.lines, theirs) : copy(theirs)
    b.disk = theirs
    unsaved = lines != theirs
  end
  moved = changes(b.lines, lines)
  if !isempty(moved)
    b.lines = lines
    empty!(b.changes)
    empty!(b.undo); empty!(b.redo)
    b.version = (stamp[] += 1)
    # The caret stays on its line, wherever that line is now
    place(p) = (i = clamp(follow(moved, p[1]), 1, length(lines)); (i, clamp(p[2], 0, length(lines[i]))))
    b.caret, b.anchor = place(b.caret), place(b.anchor)
  end
  unsaved || (b.saved = b.version)
  isempty(moved) ? nothing : moved
end

"The language of the file at `path`: the end of its name, like jl, or its whole name when it has no end, like makefile"
file_lang(path) = (ext = lowercase(splitext(path)[2]); isempty(ext) ? lowercase(basename(path)) : String(lstrip(ext, '.')))

"""
The unchanged ends common to all edits since a consumer's version, or
nothing if the journal cannot prove continuity. Versions are global stamps
and need not be consecutive. Undo can revisit a stamp on a different branch.
"""
change_since(b::Buffer, version::Int, rows::Int) = begin
  version < 0 && return nothing
  at, n = b.version, length(b.lines)
  head = tail = n
  lookback = false
  for change in Iterators.reverse(b.changes)
    change.after == at && change.new_length == n || return nothing
    head = min(head, change.head)
    tail = min(tail, change.tail)
    lookback |= change.lookback
    at, n = change.before, change.old_length
    if at == version
      n == rows || return nothing
      return TextChange(at, b.version, n, length(b.lines), head, tail, lookback)
    end
  end
  nothing
end

# Editor caches can survive reopening a path. Version zero is shared by
# newly loaded files, so compare the saved lines in that case.
unchanged(b::Buffer, version::Int, old::Vector{String}) = begin
  c = version > 0 ? change_since(b, version, length(old)) : nothing
  # An insertion at column zero can leave the complete original line
  # after it. Parsers need the tight boundary, especially for incomplete code.
  c === nothing ? unchanged(b.lines, old) : unchanged(b.lines, old, c.head, c.tail)
end

kinds(b::Buffer) = begin
  if b.kinds_at != b.version && b.view != :markdown
    b.kinds_local = false
    b.kinds_change = nothing
    # Each line of a file that isn't Markdown is a line of code, in the language that the file's name gives
    lang = b.view == :hex ? HEX : b.view == :bits ? BITS : isempty(b.lang) ? file_lang(b.path) : b.lang
    n = length(b.lines)
    if !isempty(b.kinds) && b.kinds[1].kind == Kind.code && b.kinds[1].lang == lang
      old = length(b.kinds)
      if old != n
        resize!(b.kinds, n)
        n > old && fill!(view(b.kinds, old+1:n), b.kinds[1])
      end
    else
      b.kinds = fill(Line(Kind.code, 0, 0, lang), n)
    end
    b.kinds_at = b.version
  elseif b.kinds_at != b.version
    mail = foreign(b.path)
    restricted = !mail && sandboxed(b.path)
    trusted = !mail && !restricted
    change = trusted && b.kinds_local ? change_since(b, b.kinds_at, length(b.kinds)) : nothing
    b.kinds_change = nothing
    if change === nothing || change.lookback
      # The words of an email were typed as text, so a line that's far in is no code
      b.kinds = classify(b.lines; indents=!mail)
      # Always apply the full policy to foreign and sandboxed documents.
      mail ? shown_only!(b.kinds) : restricted && sandbox_only!(b.kinds)
    else
      ks, head, tail = reclassify(b.lines, b.kinds, change.head, change.tail)
      b.kinds = ks
      b.kinds_change = TextChange(b.kinds_at, b.version, change.old_length, length(ks), head, tail, false)
    end
    b.kinds_local = trusted
    b.kinds_at = b.version
  end
  b.kinds
end

# --- strings in three quotes ---------------------------------------------------------------
#
# A string in three quotes, like a docstring, can run over several lines. The
# lines inside it are all the colour of a string, though they have words like
# for and end. Each line is coloured by itself, so the page keeps the quote of
# the string that's open at the start of each line: see `string_opens`.
#
# C++ is read a whole block at a time, as tree.jl does it. There, what the page
# keeps for a line is how the line reads in its block. An edit can change that
# for any line of the block, also for one above the edit.

"For the lines `lines` and their kinds `kinds`, of the version `version` of the file at `path` as `view` shows it: `at[i]` is the quote of a string in three quotes that's open at the start of line i, or '\\0'"
struct Opens
  path::String
  view::Symbol
  version::Int
  kinds::Vector{Line}
  at::Vector{Char}
  quotes::Vector{Char}                # the same, but '\0' on each line of `blocks`
  blocks::Vector{Tuple{Int,Parsed}}   # the first line of each block that tree.jl reads, and the block
end
Opens(path, view, version, kinds, at) = Opens(path, view, version, kinds, at, at, NO_BLOCKS)
const NO_BLOCKS = Tuple{Int,Parsed}[]

const OPENS = WeakKeyDict{Buffer,Opens}()

"What a string in three quotes is at the end of `text`, a line of the kind `line` that starts with `open` open: see `left_open`"
leaves_open(text::String, line::Line, open::Char) = line.kind == Kind.code ? left_open(text, shared_lang(line.lang), open) : '\0'

"""
For each line of `b`, the quote of a string in three quotes that's open at the
start of the line, like the middle of a docstring, or '\\0'. A code block of a
page starts with none open. After a change, it's worked out again from the
first line that changed, until a line after the change starts as it did before.
For a line of a block that tree.jl reads, it's how the line reads in its block:
see `line_opens` in highlight.jl.
"""
string_opens(b::Buffer) = begin
  kept = get(OPENS, b, nothing)
  kept !== nothing && kept.version == b.version && kept.path == b.path && kept.view == b.view &&
    all(((_, p),) -> isfresh(p), kept.blocks) && return kept.at
  # What was worked out for another file, or for another view of this one, is no help
  kept !== nothing && (kept.path != b.path || kept.view != b.view) && (kept = nothing)
  lines, ks = b.lines, kinds(b)
  n = length(lines)
  was = kept === nothing ? Char[] : kept.quotes
  m = length(was)
  change = if kept === nothing
    nothing
  elseif b.view == :markdown && ks !== kept.kinds
    c = b.kinds_change
    c !== nothing && c.before == kept.version && c.old_length == m ? c : nothing
  elseif n > 0 && m > 0 && !isempty(kept.kinds) && ks[1] == kept.kinds[1]
    change_since(b, kept.version, m)
  end
  head, tail = change === nothing ? (0, 0) : (change.head, change.tail)
  # Layout still owns the previous quote vector. Share it until a quote
  # actually changes, then copy it once. A resize always needs a new vector.
  at = n == m ? was : Vector{Char}(undef, n)
  at === was || copyto!(at, 1, was, 1, head)
  q = head == 0 ? '\0' : head < m ? was[head+1] : leaves_open(lines[head], ks[head], at[head])
  for i in head+1:n
    j = i - n + m
    if i > n - tail && q == was[j]
      at === was || copyto!(at, i, was, j, n - i + 1)
      break
    end
    if at === was
      if q != was[i]
        at = copy(was)
        at[i] = q
      end
    else
      at[i] = q
    end
    q = leaves_open(lines[i], ks[i], q)
  end
  # A prose edit that kept every kind can't introduce a new tree-sitter block.
  # NO_BLOCKS is distinct from an empty result after a block exceeded the size limit.
  blocks = if kept !== nothing && kept.kinds === ks && kept.blocks === NO_BLOCKS
    NO_BLOCKS
  else
    tree_blocks(lines, ks, kept === nothing ? NO_BLOCKS : kept.blocks, n - m)
  end
  quotes = at
  if !isempty(blocks)
    at = copy(quotes)
    for (first, p) in blocks
      copyto!(at, first, p.looks, 1, length(p.looks))
    end
    # As above, the vector from before is shared while nothing in it changed
    kept !== nothing && length(kept.at) == n && same_chars(at, 1, kept.at, 1, n) && (at = kept.at)
  end
  OPENS[b] = Opens(b.path, b.view, b.version, ks, at, quotes, blocks)
  at
end

"How line `i` of `b` reads in its block, for a language that tree.jl reads, or '\\0' for a line of any other"
look_in_block(b::Buffer, i::Int) = (l = kinds(b)[i]; l.kind == Kind.code && bytree(shared_lang(l.lang)) ? string_opens(b)[i] : '\0')

"""
The blocks of the lines `lines` that tree.jl reads: the first line of each, and
the block. `ks` are the lines' kinds. A block of `was`, the blocks before an
edit that added `shift` lines, is read again only where it changed.
"""
tree_blocks(lines::Vector{String}, ks::Vector{Line}, was::Vector{Tuple{Int,Parsed}}, shift::Int) = begin
  out, was = NO_BLOCKS, copy(was)
  i, n = 1, min(length(ks), length(lines))
  while i <= n
    l = ks[i]
    l.kind == Kind.code || (i += 1; continue)
    j = i
    while j < n && ks[j+1].kind == Kind.code && ks[j+1].lang == l.lang; j += 1 end
    lang = shared_lang(l.lang)
    if bytree(lang)
      # Capture a fixed row so Julia doesn't box the loop counter on every line.
      row = i
      k = findfirst(((first, _),) -> first == row || first == row - shift, was)
      p = k === nothing ? parsed(view(lines, i:j), lang) : parse_again!(popat!(was, k)[2], view(lines, i:j), lang)
      out === NO_BLOCKS && (out = Tuple{Int,Parsed}[])
      p === nothing || push!(out, (i, p))
    end
    i = j + 1
  end
  out
end

"True when the `n` characters of `a` from `i` are the ones of `b` from `j`. It compares them as memory, which is quick for the lines of a long file."
same_chars(a::Vector{Char}, i::Int, b::Vector{Char}, j::Int, n::Int) =
  n <= 0 || GC.@preserve a b ccall(:memcmp, Cint, (Ptr{Char}, Ptr{Char}, Csize_t), pointer(a, i), pointer(b, j), n * sizeof(Char)) == 0

"The quote of a string in three quotes that's open at the start of line `i` of the page `b`, when `text` is that line, or '\\0'"
string_open(b::Buffer, i::Int, text::AbstractString) =
  1 <= i <= length(b.lines) && same_text(b.lines[i], String(text)) ? string_opens(b)[i] : '\0'

dirty(b::Buffer) = b.version != b.saved
name(b::Buffer) = isempty(b.path) ? "Untitled" : (at = web_address(b.path); isempty(at) ? basename(b.path) : Remote.label(at))
selecting(b::Buffer) = b.caret != b.anchor

"""
The first and last line of the blocks of the page that are selected as whole
blocks, as a drag from the page's margin selects them, or nothing. See "blocks
that a drag in the margin selects". The selection is theirs until the text,
the caret or the other end of the selection changes. Until then, every block
shows as it reads, with no caret in it.
"""
block_selection(b::Buffer) = selecting(b) && b.whole == (b.version, b.anchor, b.caret) ? (b.anchor[1], b.caret[1]) : nothing

"Select lines `s` to `t` of `b` as whole blocks: see `block_selection`"
select_blocks!(b::Buffer, s::Int, t::Int) = begin
  b.anchor, b.caret = (s, 0), (t, length(b.lines[t]))
  b.whole = (b.version, b.anchor, b.caret)
  b
end
"""
The two ends of the selection, first end first. A selection that covers several
lines takes the whole of each row of a table or a sheet that it touches.
"""
selection(b::Buffer) = begin
  lo, hi = minmax(b.caret, b.anchor)
  (lo[1] == hi[1] || readonly(b)) && return (lo, hi)
  ks = kinds(b)
  (ks[lo[1]].kind == Kind.table || insheet(b, lo[1]) || inspread(b, lo[1])) && (lo = (lo[1], 0))
  (ks[hi[1]].kind == Kind.table || insheet(b, hi[1]) || inspread(b, hi[1])) && (hi = (hi[1], length(b.lines[hi[1]])))
  (lo, hi)
end

head(s, n) = String(first(s, n))
rest(s, n) = String(chop(s, head=n, tail=0))

"The text from `lo` to `hi`"
excerpt(b::Buffer, lo::Pos, hi::Pos) = begin
  lo[1] == hi[1] && return rest(head(b.lines[lo[1]], hi[2]), lo[2])
  join([rest(b.lines[lo[1]], lo[2]); b.lines[lo[1]+1:hi[1]-1]; head(b.lines[hi[1]], hi[2])], "\n")
end

"""
The other selections, when there are several at once. ⌘D on a word that's
selected adds the next place that has the word. What's typed then goes in at
each of them. They last until the caret moves, or the text changes, in a way
that isn't done at each of them: a click, ⌘↑, undo, a change from outside.
"""
others(b::Buffer) = begin
  isempty(b.others) && return b.others
  (b.many || b.others_for == (b.anchor, b.caret, b.version)) || empty!(b.others)
  b.others
end

"Keep the other selections with the caret where it is now"
keep_others!(b::Buffer) = (b.others_for = (b.anchor, b.caret, b.version); b)

"True when two selections share some text, or start at the same place"
clash(s, t) = begin
  (a, b), (c, d) = minmax(s...), minmax(t...)
  a == c || (a < d && c < b)
end

"True when two selections share some text or meet end to end, or a caret is in or at an end of the other"
touching(s, t) = begin
  (a, b), (c, d) = minmax(s...), minmax(t...)
  a <= d && c <= b
end

"One selection from the start of the first of `s` and `t` to the end of the last. Its caret is at the end that `s` has its caret at, or `t` when `s` is only a caret."
as_one(s, t) = begin
  lo, hi = min(s..., t...), max(s..., t...)
  forward = s[1] != s[2] ? s[2] > s[1] : t[2] >= t[1]
  forward ? (lo, hi) : (hi, lo)
end

"""
`list` with the selections that touch made one: see `touching` and `as_one`.
Each stays at the place in the list of the first of the ones that made it.
"""
join_touching(list) = begin
  list = copy(list)
  i = 1
  while i <= length(list)
    # A selection that's earlier in the list touched none of these two, so it doesn't touch the one that they make
    j = findfirst(k -> touching(list[i], list[k]), i+1:length(list))
    j === nothing && (i += 1; continue)
    list[i] = as_one(list[i], list[i+j])
    deleteat!(list, i + j)
  end
  list
end

"Where `p` is after the text from `lo` to `hi` was replaced by text that ends at `stop`"
moved(p::Pos, lo::Pos, hi::Pos, stop::Pos) =
  p <= lo ? p : p < hi ? stop : p[1] == hi[1] ? (stop[1], stop[2] + p[2] - hi[2]) : (p[1] + stop[1] - hi[1], p[2])

# Share unchanged groups of lines between history entries. Compare the actual
# lines since a single undo step may include edits at several unrelated carets.
const HISTORY_ROWS = 256
struct HistoryLines <: AbstractVector{String}
  chunks::Vector{Vector{String}}
  ends::Vector{Int}
end
Base.size(lines::HistoryLines) = (last(lines.ends),)
Base.IndexStyle(::Type{HistoryLines}) = IndexLinear()
Base.getindex(lines::HistoryLines, i::Int) = begin
  @boundscheck checkbounds(lines, i)
  k = searchsortedfirst(lines.ends, i)
  lines.chunks[k][i - (k == 1 ? 0 : lines.ends[k-1])]
end

# Restore into a fresh editable vector without searching for each row.
Base.collect(lines::HistoryLines) = begin
  result = Vector{String}(undef, length(lines))
  start = 1
  for chunk in lines.chunks
    copyto!(result, start, chunk, 1, length(chunk))
    start += length(chunk)
  end
  result
end

history_lines(lines, previous) = begin
  n = length(lines)
  n <= HISTORY_ROWS && return copy(lines)
  if previous isa HistoryLines && length(previous) == n
    # Ordinary typing keeps the boundaries, even across multiple carets.
    chunks = copy(previous.chunks)
    start = 0
    for (k, chunk) in enumerate(chunks)
      stop = previous.ends[k]
      matching_rows(lines, start, chunk) || (chunks[k] = lines[start+1:stop])
      start = stop
    end
    return HistoryLines(chunks, previous.ends)
  end

  # An insertion shifts every row after it. Match whole chunks from both
  # ends so that only the middle needs new storage.
  old = previous isa HistoryLines ? previous.chunks : Vector{String}[]
  left, right = 0, length(old)
  start, stop = 0, n
  while left < right
    chunk = old[left+1]
    start + length(chunk) <= stop && matching_rows(lines, start, chunk) || break
    start += length(chunk)
    left += 1
  end
  while right > left
    chunk = old[right]
    offset = stop - length(chunk)
    offset >= start && matching_rows(lines, offset, chunk) || break
    stop = offset
    right -= 1
  end
  # Avoid accumulating tiny chunks after repeated single-line insertions.
  if 0 < stop - start < HISTORY_ROWS ÷ 2
    if left > 0
      start -= length(old[left])
      left -= 1
    elseif right < length(old)
      right += 1
      stop += length(old[right])
    end
  end
  count = cld(stop - start, HISTORY_ROWS)
  chunks = Vector{Vector{String}}(undef, left + count + length(old) - right)
  copyto!(chunks, 1, old, 1, left)
  for k in 1:count
    # Spread extra rows evenly instead of leaving a short final chunk.
    a = start + (k-1) * (stop-start) ÷ count
    z = start + k * (stop-start) ÷ count
    chunks[left+k] = lines[a+1:z]
  end
  copyto!(chunks, left+count+1, old, right+1, length(old)-right)
  HistoryLines(chunks, cumsum(length.(chunks)))
end

matching_rows(lines, start, old) = begin
  @inbounds for i in eachindex(old)
    pointer(lines[start+i]) == pointer(old[i]) || return false
  end
  true
end

# What ⌘Z puts back: the lines, the caret and the selections, and whether the page had a caret at all. A change
# that a button of a block made while the page had none leaves it with none when it's taken back: see `ontaken`.
snapshot(b::Buffer, history=nothing) = begin
  previous = history === nothing || isempty(history) ? nothing : last(history)[1]
  lines = history === nothing ? copy(b.lines) : history_lines(b.lines, previous)
  (lines, b.caret, b.anchor, b.version, copy(others(b)), b.reading)
end

restore!(b::Buffer, (lines, caret, anchor, version, rest, reading)) = begin
  empty!(b.changes)
  lines isa HistoryLines && (lines = collect(lines))
  b.lines, b.caret, b.anchor, b.version, b.others = lines, caret, anchor, version, copy(rest)
  b.reading = reading
  keep_others!(b)
  b.typed = 0.0
end

"""
Replace the text from `lo` to `hi` with `new`, and put the caret after it.
With `keep_caret`, the caret and the selection stay with the text they were
in. A control of the page, like a slider or a button of a `ui` block, changes
the text that way: the person didn't click in the text, so the page doesn't go
to the change. ⌘Z puts the caret back where it was before the change.
"""
edit!(b::Buffer, lo::Pos, hi::Pos, new::AbstractString; typing=false, keep_caret=false) = begin
  (readonly(b) || b.fixed) && return b   # nothing changes a file that's only shown, an email, or a file that's read-only
  # No key types in the lines of a CSV file while its table shows. The table changes them with `table_edit!`.
  b.view == :file && return b
  keep_caret || return replace_text!(b, lo, hi, new; typing)
  caret, anchor = b.caret, b.anchor
  replace_text!(b, lo, hi, new; typing)
  b.caret, b.anchor = moved(caret, lo, hi, b.caret), moved(anchor, lo, hi, b.caret)
  b
end

"""
Let `f` change the page `b` as a signature block does: when the page sends a
signature to its signer, or takes one back, or gets one that was signed. A
page that's locked by a signature takes the change, and it's locked again
when a signature in it still went. A page that locks or unlocks is saved at
once, so that its file says so. A page that's never changed for another
reason, like an email, isn't changed.
"""
sign_edit!(f, b::Buffer) = begin
  was = sealed(b)
  b.fixed && !was && return nothing
  b.fixed = false
  try
    f()
  finally
    now = sealed(b)
    (was || now) && save!(b)
    b.fixed = now
  end
end

"Replace the text from `lo` to `hi` with `new`, and put the caret after it, so that ⌘Z puts it back. `edit!` says what may be changed."
replace_text!(b::Buffer, lo::Pos, hi::Pos, new::AbstractString; typing=false) = begin
  # Letters typed one after another undo together
  if !(typing && time() - b.typed < 1 && !isempty(b.undo))
    push!(b.undo, snapshot(b, b.undo))
    # Each step back keeps a list of the file's lines, so a long file keeps fewer steps: 500 for a
    # file of 16,000 lines or less, 228 for one of 35,000 lines, and never less than 20
    while length(b.undo) > clamp(8_000_000 ÷ max(length(b.lines), 1), 20, 500)
      popfirst!(b.undo)
    end
  end
  empty!(b.redo)
  b.typed = typing ? time() : 0.0
  old_length = length(b.lines)
  lookback = b.view == :markdown && any(looks_back, @view b.lines[lo[1]:hi[1]])
  joined = head(b.lines[lo[1]], lo[2]) * new * rest(b.lines[hi[1]], hi[2])
  newline = findlast(==('\n'), new)
  if newline === nothing
    if lo[1] == hi[1]
      b.lines[lo[1]] = joined
    else
      splice!(b.lines, lo[1]:hi[1], (joined,))
    end
    stop = (lo[1], lo[2] + length(new))
  else
    parts = String.(split(joined, '\n'))
    splice!(b.lines, lo[1]:hi[1], parts)
    stop = (lo[1] + length(parts) - 1, length(SubString(new, nextind(new, newline))))
  end
  b.caret = b.anchor = stop
  # Each of the other selections stays with its own text
  isempty(b.others) || map!(((a, c),) -> (moved(a, lo, hi, stop), moved(c, lo, hi, stop)), b.others, b.others)
  before = b.version
  b.version = (stamp[] += 1)
  lookback |= b.view == :markdown && any(looks_back, @view b.lines[lo[1]:stop[1]])
  length(b.changes) >= CHANGE_LIMIT && popfirst!(b.changes)
  push!(b.changes, TextChange(before, b.version, old_length, length(b.lines), lo[1]-1, old_length-hi[1], lookback))
  b
end

# A page that's never changed has nothing to take back. A locked page keeps what was signed.
undo!(b::Buffer) = b.fixed || isempty(b.undo) || (push!(b.redo, snapshot(b, b.redo)); restore!(b, pop!(b.undo)))
redo!(b::Buffer) = b.fixed || isempty(b.redo) || (push!(b.undo, snapshot(b, b.undo)); restore!(b, pop!(b.redo)))

"""
True when the lines of `b` are what its file holds. The lines of a file that's
only shown can be a part of the file, or its bytes. The lines of an email are
the email as a page, which isn't what its file holds.
A page from a web server is a file of the browser folder: ⌘S writes your changes
there, and never to the server. See "the browser folder". What an agent said
is in no file of its own: a session's file keeps it.
"""
lines_of_file(b::Buffer) = !(isempty(b.path) || readonly(b) || pdf_text(b) || Eml.isemail(b.path) || isremote(b.path) || is_reply(b.path))

"True when the lines of `b` can be written to its file: they're what it holds, and nothing locks the page"
writes(b::Buffer) = lines_of_file(b) && !b.fixed

save!(b::Buffer) = begin
  bytes_page(b) && return save_bytes!(b)
  writes(b) || return
  refresh!(b)   # a change that something else made to the file a moment ago is kept
  # A file whose lines end as Windows ends them keeps them that way, so a change to one line changes no others
  write_whole(b.path, join(b.lines, crlf(b.path) ? "\r\n" : "\n"))
  b.disk_at = mtime(b.path)
  b.disk = copy(b.lines)
  b.saved = b.version
end

"True when the lines of the file at `path` end with a carriage return and a line feed, as Windows ends them. Its first line says."
crlf(path) = begin
  isfile(path) || return false
  start = open(io -> read(io, 65_536), path)
  i = findfirst(==(0x0a), start)
  i !== nothing && i > 1 && start[i-1] == 0x0d
end

@inline _eq_ascii_lower(cu, from::Int, len::Int, lit::String) = begin
  lcu = codeunits(lit)
  len == length(lcu) || return false
  @inbounds for k in 1:len
    b = cu[from + k - 1]
    (b >= UInt8('A') && b <= UInt8('Z') ? b | 0x20 : b) == lcu[k] || return false
  end
  true
end

# A folder's own page, `.ladder`, is Markdown too: see "a folder's own page" below
ismarkdown(path::AbstractString) = begin
  cu = codeunits(path)
  n = length(cu)
  n == 0 && return false
  slash = 0
  dot = 0
  @inbounds for i in n:-1:1
    b = cu[i]
    if b == UInt8('/') || (Sys.iswindows() && b == UInt8('\\'))
      slash = i
      break
    elseif b == UInt8('.') && dot == 0
      dot = i
    end
  end
  # Match `basename(path) == FOLDER_PAGE` (".ladder")
  bn_len = n - slash
  if bn_len == ncodeunits(FOLDER_PAGE)
    same = true
    fcu = codeunits(FOLDER_PAGE)
    @inbounds for k in 1:bn_len
      cu[slash + k] == fcu[k] || (same = false; break)
    end
    same && return true
  end
  # Match `lowercase(splitext(path)[2]) in MARKDOWN` (leading dot in basename is not an extension)
  dot > slash + 1 || return false
  ext_len = n - dot + 1
  for ext in MARKDOWN
    _eq_ascii_lower(cu, dot, ext_len, ext) && return true
  end
  false
end
ismarkdown(path) = lowercase(splitext(path)[2]) in MARKDOWN || basename(path) == FOLDER_PAGE

# The files of code that the page changes, as it changes a Markdown file. The whole file is one block of code.
const CODE_FILES = (".jl",)

"""
True when the file at `path` is code that the page can change: a kind of file
in `CODE_FILES`, whose text shows whole. A file of any usual length does: see
"the lines of a long file". A file that's longer than `MOST_PAGE`, or that
isn't text, is only shown.
"""
iscode(path) = begin
  (lowercase(splitext(path)[2]) in CODE_FILES && isfile(path)) || return false
  sz = filesize(path)
  sz == 0 && return true
  sz > MOST_PAGE && return false
  bytes = try read(path) catch; return false end
  !(0x00 in view(bytes, 1:min(length(bytes), 4000))) && isvalid(String, bytes)
end

"Read a code file's lines in a single pass, or return `nothing` if it isn't editable UTF-8 code <= `MOST_PAGE` bytes."
read_code(path) = begin
  (lowercase(splitext(path)[2]) in CODE_FILES && isfile(path)) || return nothing
  sz = filesize(path)
  sz == 0 && return [""]
  sz > MOST_PAGE && return nothing
  bytes = try read(path) catch; return nothing end
  (0x00 in view(bytes, 1:min(length(bytes), 4000))) && return nothing
  s = String(bytes)
  isvalid(s) || return nothing
  source_lines(s)
end

const MOST_TEXT = 400_000    # bytes. The preview of a longer file stops there.

const MOST_PAGE = 20_000_000 # bytes. A file that shows as a page shows this much of its text: see "the lines of a long file".

"""
The lines of the file at `path` and whether it has more, or nothing if it isn't
text. With `tidy`, a tab is two spaces and a long line stops at 200 characters,
which is how the lines of a file of code are shown. No more than `most` bytes
of the file are read.
"""
reading(path; tidy=true, most=MOST_TEXT) = begin
  # Julia makes room for as many bytes as it's asked to read, so it's asked for no more than the file has
  bytes = open(io -> read(io, min(most, filesize(path)) + 1), path)
  more = length(bytes) > most
  more && resize!(bytes, most)
  (isempty(bytes) || 0x00 in view(bytes, 1:min(length(bytes), 4000))) && return nothing
  s = String(bytes)
  # A file that was cut short can stop part way through a character
  for _ in 1:3
    (isvalid(s) || !more) && break
    s = String(codeunits(s)[1:end-1])
  end
  isvalid(s) || return nothing
  lines = [tidy ? String(first(replace(rstrip(line, '\r'), '\t' => "  "), 200)) : String(rstrip(line, '\r')) for line in split(s, '\n')]
  # The last line of a file that was cut short isn't all there, and a file that ends with a new line has no line after it
  (more || isempty(lines[end])) && length(lines) > 1 && pop!(lines)
  lines, more
end

const HEX = "hex"          # the language of the lines that show a file's bytes

const HEX_BYTES = 0        # the column of such a line where the bytes start: a line has nothing before them

const HEX_CHARS = HEX_BYTES + 3 * 16 + 2   # the column where the same bytes start as characters

const BITS = "bits"        # the language of the lines that show a file's bytes as bits

const BITS_ROW = 6         # how many bytes such a line has, so that it's no longer than a line of hexadecimal

const BITS_CHARS = HEX_BYTES + 9BITS_ROW + 1   # the column of such a line where its bytes start as characters

"True when `a` and `b` are the same text. Two lines of a file that didn't change are one string, which is quick to see."
same_text(a::String, b::String) = pointer(a) == pointer(b) || a == b

"How many lines at the start of `new` are as they are in `old`, and how many at the end of the lines that are left"
unchanged(new::Vector{String}, old::Vector{String}, head=0, tail=0) = begin
  n, m = length(new), length(old)
  while head < min(n, m) && same_text(new[head+1], old[head+1])
    head += 1
  end
  tail = min(tail, min(n, m) - head)
  while tail < min(n, m) - head && same_text(new[n-tail], old[m-tail])
    tail += 1
  end
  (head, tail)
end

line_end(b, i) = (i, length(b.lines[i]))

"The name of the page of a folder that says the folder's kind"
const FOLDER_PAGE = ".ladder"

# --- paths -----------------------------------------------------------------------------

"The process's working folder, or the user's home folder when that folder no longer exists"
working_dir() = try
  pwd()
catch
  dir = homedir()
  try cd(dir) catch end
  dir
end

"Run `f` with `dir` as the working folder, restoring the old one if it is still there"
in_folder(f, dir::AbstractString) = begin
  old = working_dir()
  target = isdir(dir) ? dir : old
  try cd(target) catch; try cd(homedir()) catch end end
  try
    f()
  finally
    try cd(isdir(old) ? old : homedir()) catch; try cd(homedir()) catch end end
  end
end

"The path that the module of the page at `path` is kept by: the file's real path, as Kip keeps a module by, the address of a page on the web, or \"\" for an unsaved page"
page_key(path::AbstractString) =
  isempty(path) ? "" : isremote(path) ? String(path) : isfile(stat_of(path)) ? realpath(path) :
  normpath(isabspath(path) ? String(path) : joinpath(working_dir(), path))

"The path that a link wrote with `escaped`"
unescaped(path) = replace(path, "%20" => ' ', "%28" => '(', "%29" => ')')

"True when the page shows a file's bytes, in hexadecimal or as bits. Each line keeps its columns, so the lines never wrap."
bytes_page(b::Buffer) = b.view in (:hex, :bits)

"""
How a line of a file's bytes is set out at the level `view`, :hex or :bits:
how many bytes a line has, how many columns each takes with the space after
it, how many digits it has and in what base, and the column where the same
bytes start as characters.
"""
byte_grid(view::Symbol) = view == :bits ? (row=BITS_ROW, wide=9, digits=8, base=2, chars=BITS_CHARS) :
                                          (row=16, wide=3, digits=2, base=16, chars=HEX_CHARS)

"True when you can change the bytes that the page of `b` shows: it shows a file's bytes, and the file can be written to"
byte_edits(b::Buffer) = bytes_page(b) && !b.reading && !b.fixed && !protected(b.path)

"The column where the digits of byte `k` of a line of bytes start, counted from 0. A line of hexadecimal has a second space after its 8th byte."
byte_col(view::Symbol, k::Int) = HEX_BYTES + byte_grid(view).wide * k + (view == :hex && k >= 8 ? 1 : 0)

"""
The bytes that `line` shows, which is a line of a file's bytes at the level
`view`. The line has a character for each byte at its end, so that says how
many they are. Digits that aren't digits read as 0.
"""
row_bytes(line::AbstractString, view::Symbol) = begin
  g = byte_grid(view)
  units = codeunits(line)
  n = clamp(length(units) - g.chars, 0, g.row)
  out = Vector{UInt8}(undef, n)
  for k in 0:n-1
    x = 0
    for c in @view units[byte_col(view, k)+1:byte_col(view, k)+g.digits]
      d = c <= UInt8('9') ? c - UInt8('0') : (c | 0x20) - UInt8('a') + 10
      x = x * g.base + (d < g.base ? d : 0)
    end
    out[k+1] = x % UInt8
  end
  out
end

"""
Write the bytes that you changed in the page `b`, which shows a file's bytes,
to its file. Only the bytes that differ from the ones that the page read are
written, each at its own place, so the rest of the file stays as it is on the
disk, and the file keeps its length.
"""
save_bytes!(b::Buffer) = begin
  (dirty(b) && isfile(b.path) && iswritable(b.path) && length(b.disk) == length(b.lines)) || return
  row = byte_grid(b.view).row
  size = filesize(b.path)
  open(b.path, "r+") do io
    for (i, (new, old)) in enumerate(zip(b.lines, b.disk))
      same_text(new, old) && continue
      now, was = row_bytes(new, b.view), row_bytes(old, b.view)
      for k in eachindex(now)
        at = row * (i - 1) + k - 1
        (k > length(was) || now[k] != was[k]) && at < size && (seek(io, at); write(io, now[k]))
      end
    end
  end
  b.disk_at = mtime(b.path)
  b.disk = copy(b.lines)
  b.saved = b.version
end

const STEP = "  "   # one step of indentation

const FILE_VIEWS = (:bits, :hex, :text, :file)   # the ways that a file with levels shows, from the lowest level

const JULIA = ("julia", "jl")   # the names of the language whose code blocks run

const LIVE = "ui"

"Whether each file that was asked about is text, with the file's time then. Only the last few are kept."
const TEXT_READ = Dict{String,Tuple{Float64,Bool}}()

"""
True when the file at `path` is text, so it can show as its text. A file is
read once to find out, and again after it changes. A zip isn't text: what
shows for it is the list of its files.
"""
text_file(path::AbstractString) = begin
  lowercase(splitext(path)[2]) in ZIPS && return false
  at = mtime(stat_of(path))
  kept = get(TEXT_READ, path, nothing)
  kept !== nothing && kept[1] == at && return kept[2]
  found = isfile(stat_of(path)) && (try reading(path, tidy=false) !== nothing catch; false end)
  length(TEXT_READ) >= 16 && empty!(TEXT_READ)
  TEXT_READ[path] = (at, found)
  found
end

const SCHEDULE = Schedules.SCHEDULE

const FILTER = Filters.FILTER

"How many times the code of a page has run in this Ladder. A `check` block runs its lines again when it's more than it was."
const CODE_RUNS = Ref(0)

const LOAD = "load"

"The language of a block that reads a SQLite database with SQL, and shows the rows as a filter does. See blocks/filter.jl."
const QUERY = "query"

# What each folder that a list looks in held when it was last read: its pages, with when each file last changed
const FOLDER_PAGES = Dict{String,Any}()

const TIMELOG = Timelogs.TIMELOG

const HTMLS = (".html", ".htm")

const TERM_CARETS = (:block, :bar, :underline)

const TERM_PASTS = (1_000, 10_000, 50_000)

const VIEW_BLOCK = "view"

"""
The module of each Markdown page's `julia` code, by the real path of the
page's file. There's one for each file, as Kip has one for each Julia file.
The page's live blocks, the code that you run on it in any window, and the
kinds of block that it defines are all in the same module. See `page_module`.
"""
const PAGE_MODULES = Dict{String,Module}()

# How many times a CSV file has been read. What's worked out from a file's table is worked out again when this changes.
const table_reads = Ref(0)

const CHART = Charts.CHART

const SAVE = Saves.SAVE

"""
How many seconds a window waits for what its code comes to, before it goes on
drawing. A box whose code takes longer shows a spinner until the code comes
back. Tests make it longer, so that every result is there when a key's handler
ends.
"""
const RUN_WAIT = Ref(0.1)

"The task of the code that started to run last, in any window. Each run waits for the one before it to end, so two pieces of code never run at once."
const LAST_RUN = Ref{Any}(nothing)

"""
Wait until the code of the pages has stopped and the work of `working!` has
ended, for at most `most` seconds. True when it has. Julia's exit frees what
that code still uses, and the code then crashes Ladder.
"""
work_ended(most::Real) = begin
  until = time() + most
  while true
    # A run that ends can start another, so the list is read again each time
    left = @lock WORKING_LOCK (filter!(!istaskdone, WORKING); Any[LAST_RUN[], WORKING...])
    all(t -> !(t isa Task) || istaskdone(t), left) && return true
    time() < until || return false
    sleep(0.01)
  end
end

# What's known of each web address that a picture has: the `curl` that's fetching
# it, the file it's kept in, or nothing if it couldn't be fetched
const fetches = Dict{String,Any}()

"What the card of the page's front matter is called: `f(e)` gives the word, or nothing for FRONTMATTER"
const MATTER_TITLES = SyncDict{Symbol,Any}()

"""
What shows in place of the card of the page's front matter, while the caret
isn't in it: `f(e, rows)` gives a node, or nothing to leave the card. `rows`
are the front matter's keys, each as its line, the key and what it's set to.
"""
const MATTER_CARDS = SyncDict{Symbol,Any}()

# A file that a page makes goes in a folder called .media beside the page: a
# picture that's pasted, a recording, a copy of a temporary file. Only the page
# that made it has a use for it, so it stays out of the list of the page's
# folder. The Finder and the sidebar leave out a name that starts with a dot
# until you ask for the hidden files.
const PAGE_MEDIA = ".media"

"The folder for the files that the pages of the folder `dir` make. It's made if it isn't there."
page_media(dir) = begin
  media = joinpath(dir, PAGE_MEDIA)
  # A folder that can't be made leaves the file's own write to say what went wrong
  try mkpath(media) catch end
  media
end
