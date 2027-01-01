# A `typeset` block: the page that it's in, as a publication.
#
#     ```typeset
#     template: report
#     author: Jo Bloggs
#     date: today
#     ```
#
# The block shows the page's own text as sheets of paper, set by Typst in one
# of four templates: article, report, paper and letter. Nobody writes Typst
# code for it. markup.jl turns the page's Markdown into Typst markup, and
# templates/kit.typ holds the templates.
#
# A part of the page that isn't text, like a chart, a diagram or a sheet, goes
# in as a drawing of what the page shows. Ladder draws each into a small PDF
# file, in the Paper colours, the way it draws a page for the printer. So the
# drawings are sharp at any size. A table of Markdown, a formula and a picture
# file are set by Typst itself. The lines of a `typst` block go in as they are.
#
# Each line of the block asks for one thing:
#
#     template: article | report | paper | letter
#     title, subtitle, author, date, abstract    the page's front matter gives these too. `date: today` is today.
#     paper: a4 | a5 | a3 | us-letter | us-legal
#     columns: 1 to 4                             how many columns the text is in
#     font: Libertinus Serif                      a font on this Mac. `size: 11` is its size in points.
#     contents: yes                               a table of contents
#     numbered: yes                               numbers before the headings
#     bibliography: works.bib                     a file beside the page. [@key] in the text cites a work.
#     from, to, closing                           for a letter. A ; ends each line of an address.
#
# With no title given, the page's first heading is the title, when it's the
# only heading of the top level.
#
# Typst reads from a folder that Ladder makes: it holds a link to each
# thing in the page's folder, so a path in the page means what it says, and a
# folder `.typeset` with the templates and the drawings.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI Box Column Row Alignment GrowType width height padding px describe draw with_theme redraw_in! cursor handled
@use Skia
@use Dates
@use "./engine" run_typst
@use "./paper" Press press! close! save! trouble in_page filling zoom! words_line waiting_words ZOOM_STEP n waits typst_editor
@use "./markup" MATHS Drawn Code Gone quoted markup inline PICTURE
@use "./typst_block" in_lines to_level! export_name EXPORT_TIP
@use "../markdown" => Markdown
@use "../paths" has_scheme
@use "../markdown" Kind MATH MATTER TOML_MATTER COMMENT
@use "../base" node! Document fixed docdir kinds use! PAPER THEMES theme_shown use_code_font! body layout! Flow edit! touch! block_lines
@use "../base" full! colours block_look component_theme block_button! fillable corner_button! BLOCKS BLOCK_ICONS
@use "../base" block_name block_icon block_insert block_make prepare_block! reread! act! block_close! own_button corner_buttons levels level level!
@use "../additions" each_frame! add_command!
@use "../blocks/columns_view" page_parts
@use "../ext_kit" choose_save_path

const LANG = "typeset"

"The lines that a new block starts with"
const STARTER = ["template: article"]

const TEMPLATES = ("article", "report", "paper", "letter")

"How wide each paper is, in points"
const PAPERS = Dict("a3" => 841.89, "a4" => 595.28, "a5" => 419.53, "us-letter" => 612.0, "us-legal" => 612.0)

"What each template has unless the block asks for another: the margin at each side of its text in cm, the size of its text in points, and how many columns"
const LOOKS = Dict("article" => (2.6, 10.0, 1), "report" => (2.8, 10.5, 1), "paper" => (1.9, 9.5, 2), "letter" => (2.8, 11.0, 1))

"What a line of the block can ask for"
const KEYS = ("template", "title", "subtitle", "author", "authors", "date", "abstract", "paper", "columns", "font", "size", "contents",
              "numbered", "lang", "from", "to", "closing", "bibliography")

const CM = 72 / 2.54          # points to a cm
const FIGURE_TEXT = 0.86      # how tall the text of a drawing is, as a share of the publication's text
const OWN = ".typeset"        # the folder of the templates and the drawings, in the folder that typst reads from
const KIT = joinpath(@__DIR__, "templates", "kit.typ")
const SET_BY_TYPST = (".png", ".jpg", ".jpeg", ".gif", ".svg", ".pdf", ".webp")   # the picture files that Typst shows
const IN_PAGE = 0.62          # how much of the width of the page's text the first sheet takes in the page
const QUIET = 0.7             # how many seconds the page is left alone before its publication is set again
const LATE = 2.5              # and how long after that it's looked at once more, for a chart that was still being worked out

# --- what the block asks for -------------------------------------------------------------

"What the lines of a block ask for, by key, and the lines that ask for nothing that Ladder knows"
options(lines) = begin
  asked, odd = Dict{String,String}(), String[]
  for line in lines
    isempty(strip(line)) && continue
    m = match(r"^\s*([A-Za-z]+)\s*:\s*(.*?)\s*$", line)
    key = m === nothing ? "" : lowercase(m[1])
    key in KEYS ? (asked[key == "authors" ? "author" : key] = String(m[2])) : push!(odd, String(strip(line)))
  end
  asked, odd
end

"The name of a paper as Typst knows it, or nothing: `A4` is a4, and `Letter` is us-letter"
paper_of(words::AbstractString) = begin
  name = replace(lowercase(strip(words)), r"[\s_]+" => "-")
  name in ("letter", "legal") && (name = "us-" * name)
  haskey(PAPERS, name) ? name : nothing
end

"True when `words` says yes"
yes(words::AbstractString) = lowercase(strip(words)) in ("yes", "true", "on", "1")

"The people that `words` names: `Jo Bloggs, Sam Smith and Al Jones` is three"
people(words::AbstractString) = String[x for x in strip.(split(words, r"\s*(?:,|;|&|\band\b)\s*")) if !isempty(x)]

"The lines of an address: a ; ends each"
rows(words::AbstractString) = String[x for x in strip.(split(words, r"\s*[;|]\s*")) if !isempty(x)]

"The day that `words` asks for, in words, or nothing for no day: `today` is today"
day(words::AbstractString, today=Dates.today()) = begin
  said = lowercase(strip(words))
  said in ("", "no", "none") && return nothing
  said == "today" ? "$(Dates.day(today)) $(Dates.monthname(today)) $(Dates.year(today))" : String(strip(words))
end

"`s` without the quotes round it that YAML and TOML can have"
unquoted(s::AbstractString) = (t = strip(s); length(t) >= 2 && t[1] == t[end] && t[1] in ('"', '\'') ? String(t[2:end-1]) : String(t))

"""
What the front matter of the page whose lines are `lines` sets each of its
keys to, by the key in small letters: `title: Notes` in YAML between lines of
---, or `title = "Notes"` in TOML between lines of +++. `M` is the module
that reads Markdown.
"""
matter(M::Module, lines) = begin
  said = Dict{String,String}()
  stop = M.front_matter(lines)
  stop == 0 && return said
  pattern = rstrip(lines[1]) == "+++" ? r"^\s*([\w.-]+)\s*=\s*(.*?)\s*$" : r"^(\w[\w .-]*):\s*(.*?)\s*$"
  for line in @view lines[2:stop-1]
    m = match(pattern, line)
    m === nothing || (said[lowercase(strip(m[1]))] = unquoted(m[2]))
  end
  said
end

"What a publication is set with"
struct Setting
  template::String
  args::String          # what the template is given, as Typst code
  room::Float64         # how wide a column of its text is, in points
  size::Float64         # how tall its text is, in points
  bibliography::String  # the file of the works that the text cites, or ""
  titled::Bool          # the block or the front matter gives the title
  odd::Vector{String}   # what was asked for that Ladder doesn't know
end

"""
What the publication of a page is set with. `asked` is what its block asks
for, and `matter` is what the page's front matter says: the block comes
first. `odd` holds the lines of the block that ask for nothing known. `M` is
the module that reads Markdown.
"""
setting(M::Module, asked, matter=Dict{String,String}(), odd=String[]; today=Dates.today()) = begin
  odd = copy(odd)
  given(key) = (x = get(asked, key, ""); isempty(x) ? get(matter, key, "") : x)
  template = lowercase(get(asked, "template", "article"))
  template in TEMPLATES || (push!(odd, "template: $template"); template = "article")
  margin, size, columns = LOOKS[template]
  content(words) = "[" * inline(M, words) * "]"
  list(items) = "(" * join(content(x) * "," for x in items) * ")"
  args = String[]
  title = given("title")
  isempty(title) || push!(args, "title: " * content(title))
  for key in ("subtitle", "abstract")
    x = given(key)
    isempty(x) || push!(args, "$key: " * content(x))
  end
  who = given("author")
  isempty(who) && (who = get(matter, "authors", ""))
  isempty(who) || push!(args, "authors: " * list(people(who)))
  d = day(given("date"), today)
  d === nothing || push!(args, "date: " * content(d))
  paper = "a4"
  if haskey(asked, "paper")
    p = paper_of(asked["paper"])
    p === nothing ? push!(odd, "paper: " * asked["paper"]) : (paper = p)
  end
  push!(args, "paper: " * quoted(paper))
  if haskey(asked, "columns")
    c = tryparse(Int, asked["columns"])
    c !== nothing && 1 <= c <= 4 ? (columns = c) : push!(odd, "columns: " * asked["columns"])
  end
  push!(args, "columns: $columns")
  if haskey(asked, "size")
    x = tryparse(Float64, replace(asked["size"], r"\s*pt$" => ""))
    x !== nothing && 5 <= x <= 30 ? (size = x) : push!(odd, "size: " * asked["size"])
  end
  push!(args, "size: $(size)pt")
  haskey(asked, "font") && push!(args, "font: " * quoted(asked["font"]))
  haskey(asked, "lang") && push!(args, "lang: " * quoted(asked["lang"]))
  haskey(asked, "contents") && push!(args, "contents: " * string(yes(asked["contents"])))
  haskey(asked, "numbered") && push!(args, "numbered: " * string(yes(asked["numbered"])))
  if template == "letter"
    for key in ("from", "to")
      haskey(asked, key) && push!(args, "$key: " * list(rows(asked[key])))
    end
    haskey(asked, "closing") && push!(args, "closing: " * content(asked["closing"]))
  end
  wide = PAPERS[paper] - 2margin * CM
  gutter = template == "paper" ? 1.6size : 0.04wide
  Setting(template, join(args, ", "), (wide - (columns - 1) * gutter) / columns, size, get(asked, "bibliography", ""), !isempty(title), odd)
end

# --- the block ---------------------------------------------------------------------------

"What a `typeset` block shows: the page that it's in, as a publication"
@def mutable struct TypesetBlock <: SemanticUI
  n::Int = 0                       # which `typeset` block of the page it is
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[] # the lines that it was last read from
  parts::Dict{Any,Any} = Dict{Any,Any}()
  full::Bool = false               # it fills the window
  tall::px = 0px                   # how tall it is in the page
  pinned::px = 0px                 # how far the page was scrolled when it filled the window
  zoom::Float64 = 1.0              # how big its sheets are while it fills the window
  asked::Dict{String,String} = Dict{String,String}()   # what its lines ask for
  odd::Vector{String} = String[]   # its lines that ask for nothing known
  root::String = ""                # the folder that typst reads from
  farmed::Any = nothing            # the page's folder that it has links to, and when that folder last changed
  source::String = ""              # the Typst code of the publication
  key::UInt = UInt(0)              # stands for that code and the files that it reads
  note::String = ""                # what was asked for and can't be had
  seen::Float64 = 0.0              # when the block last showed
  stamp::UInt = UInt(0)            # stands for the page and the block's lines as they were last looked at
  changed::Float64 = 0.0           # when they last changed
  written::UInt = UInt(0)          # the stamp of what the code was last written from
  again::Float64 = 0.0             # when the code is written once more, or 0
  figures::Vector{String} = String[]   # the files of the drawings in the code
  before::Vector{String} = String[]    # and of the code before it
  press::Press = Press()           # its pages
end

reread!(v::TypesetBlock, lines) = begin
  v.lines = String.(lines)
  v.asked, v.odd = options(v.lines)
  v
end

# --- the folder that typst reads from ----------------------------------------------------

"""
The folder that typst reads from for the block `v`, whose page is in the
folder `dir`: made the first time, with a link to each thing in `dir`. The
links are made again when something joins or leaves `dir`.
"""
farm!(v::TypesetBlock, dir::AbstractString) = begin
  (isempty(v.root) || !isdir(v.root)) && (v.root = mktempdir(prefix="typeset-"); v.farmed = nothing)
  root = v.root
  own = joinpath(root, OWN)
  mkpath(own)
  kit = joinpath(own, "kit.typ")
  (!isfile(kit) || mtime(kit) < mtime(KIT)) && cp(KIT, kit, force=true)
  state = !isempty(dir) && isdir(dir) ? (String(dir), mtime(dir)) : ("", 0.0)
  if state != v.farmed
    for name in readdir(root)
      path = joinpath(root, name)
      islink(path) && rm(path)
    end
    if !isempty(state[1])
      for name in readdir(dir)
        name == OWN || symlink(joinpath(dir, name), joinpath(root, name))
      end
    end
    v.farmed = state
  end
  root
end

"""
The path, as Typst reads paths, of the picture file that a page in `dir`
calls `src`, or nothing when Typst can't show it. The file gets a link in the
folder of `v`, since it can be anywhere on the Mac. `times` gets when the
file last changed.
"""
picture!(v::TypesetBlock, dir::AbstractString, src::AbstractString, times) = begin
  has_scheme(src) && return nothing
  path = replace(startswith(src, '~') ? expanduser(src) : isabspath(src) ? src : joinpath(dir, src), "%20" => " ")
  ending = lowercase(splitext(path)[2])
  (ending in SET_BY_TYPST && isfile(path)) || return nothing
  name = "pic-" * string(hash(path), base=16) * ending
  link = joinpath(v.root, OWN, name)
  islink(link) || symlink(abspath(path), link)
  push!(times, mtime(path))
  "/$OWN/$name"
end

# --- drawings of the parts that aren't text ----------------------------------------------

"""
The bytes of a PDF file with a drawing of the part `it` of the page of `e`,
as the page shows it. `scale` is how many points of paper a px of the page
takes. The page is laid out for paper when this is called: see `write!`.
"""
drawing(e, it, scale::Real) = begin
  d = node!(Document, e, :document)
  wide, tall = e.width, it.tall
  whole = Column(fixed(wide), Alignment.Start, page_parts(d, e, [it])...)
  # A block's code can load the drawing methods of what it shows, so the newest methods are used
  scene = Base.invokelatest(describe, whole, (wide, tall))
  stream = Skia.sk_dynamic_memory_wstream_new()
  title, creator, none = "A part of a page", "Ladder", ""
  never = Skia.sk_date_time_t(0, 0, 0, 0, 0, 0, 0, 0)
  doc = GC.@preserve title creator none begin
    about = Ref(Skia.sk_metadata_t(pointer(title), pointer(none), pointer(none), pointer(none), pointer(creator), pointer(creator),
                                   never, never, 72f0, 0f0, Cint(101)))
    GC.@preserve about Skia.sk_document_make_pdf(Skia.sk_dynamic_memory_wstream_as_wstream(stream),
                                                 Base.unsafe_convert(Ptr{Skia.sk_metadata_t}, about))
  end
  canvas = Skia.sk_document_begin_page(doc, Float32(n(wide) * scale), Float32(n(tall) * scale))
  Skia.sk_canvas_scale(canvas, Float32(scale), Float32(scale))
  Base.invokelatest(draw, canvas, (wide, tall), scene)
  Skia.sk_document_end_page(doc)
  Skia.sk_document_close(doc)
  bytes = Vector{UInt8}(undef, Skia.sk_dynamic_memory_wstream_bytes_written(stream))
  Skia.sk_dynamic_memory_wstream_read(stream, bytes, Csize_t(0), Csize_t(length(bytes)))
  Skia.sk_dynamic_memory_wstream_delete(stream)
  bytes
end

"Keep the drawing `bytes` as a file of `v`, and give its path as Typst reads paths. The same drawing has the same name, so a part that didn't change is the same file."
figure!(v::TypesetBlock, bytes) = begin
  name = "fig-" * string(hash(bytes), base=16) * ".pdf"
  path = joinpath(v.root, OWN, name)
  isfile(path) || write(path, bytes)
  push!(v.figures, name)
  "/$OWN/$name"
end

"""
What takes the place, in the publication of `v`, of the part `it` of the page
of `e`, which isn't text: see markup.jl. It's nothing for a part that Typst
sets itself: a table of Markdown, a formula, a picture file, front matter.
"""
part_of(v::TypesetBlock, e, it, ks, picture, scale) = begin
  line = ks[it.first]
  if line.kind == Kind.fence
    line.lang == LANG && return Gone(it.last)
    line.lang == "typst" && return Code(it.last)
    line.lang in (MATH, MATTER, TOML_MATTER, COMMENT) && return nothing
  elseif line.kind == Kind.table
    return nothing
  else
    m = match(PICTURE, e.buf.lines[it.first])
    m !== nothing && picture(String(m[2])) !== nothing && return nothing
  end
  Drawn(it.last, figure!(v, drawing(e, it, scale)))
end

# --- the Typst code of the publication ---------------------------------------------------

"The words that a sum in a line of text of the page of `e` made, or nothing when it hasn't run or went wrong"
value_in(e, code) = begin
  made = get(e.nodes, (:inline, e.buf.path, code, 1), nothing)
  made isa Tuple && length(made) >= 2 && made[2] === false ? String(made[1]) : nothing
end

"How many lines Ladder writes before the page's own text"
const HEAD = 3

"""
Write the Typst code of the publication of `v` again, from the page of `e` as
it is now. The page is laid out for paper while its parts are drawn, as it is
for the printer: no caret, the Paper colours, and lines as long as a column
of the publication. Then it's laid out for the window again.
"""
write!(v::TypesetBlock, e) = begin
  b = e.buf
  dir = String(docdir(e))
  root = farm!(v, dir)
  s = setting(Markdown, v.asked, matter(Markdown, b.lines), v.odd)
  ks = kinds(b)
  times = Float64[]
  picture(src) = picture!(v, dir, src, times)
  parts = Dict{Int,Any}()
  v.before, v.figures = v.figures, String[]
  caret, anchor, wrapped = b.caret, b.anchor, e.wrap
  try
    # With the caret on no line, each line hides its markup and each block shows what it made
    b.caret = b.anchor = (0, 1)
    e.wrap = true
    use!(PAPER)
    use_code_font!(e)
    empty!(e.flows)
    scale = FIGURE_TEXT * s.size / n(body(e).size)
    layout!(e, px(s.room / scale))
    for it in e.layout
      it.content isa Flow && continue
      part = part_of(v, e, it, ks, picture, scale)
      part === nothing || (parts[it.first] = part)
    end
  finally
    b.caret, b.anchor, e.wrap = caret, anchor, wrapped
    use!(getproperty(THEMES, theme_shown(e)))
    empty!(e.flows)
    layout!(e)
  end
  r = markup(Markdown, b.lines; kinds=ks, parts, value=code -> value_in(e, code), picture, cites=!isempty(s.bibliography), titled=!s.titled)
  args = r.title === nothing ? s.args : "title: [" * r.title * "], " * s.args
  code, from = r.code, r.from
  if !isempty(s.bibliography)
    code *= "\n#bibliography(" * quoted(s.bibliography) * ")"
    push!(from, something(block_lines(b, LANG, v.n), (1, 1))[1])
    path = joinpath(dir, s.bibliography)
    isfile(path) && push!(times, mtime(path))
  end
  v.source = "#import \"/$OWN/kit.typ\": *\n" * (r.maths ? MATHS : "") * "\n#show: $(s.template).with($args)\n" * code
  v.key = hash(v.source, hash(times, hash(root)))
  v.note = isempty(s.odd) ? "" : "Ladder doesn't know " * join(("`$x`" for x in s.odd), ", ", " and ") * "."
  p = v.press
  p.shift, p.from = HEAD, from
  # The drawings of this code and of the code before it stay: a run of typst that's on its way may read the older ones
  kept = Set{String}([v.figures; v.before])
  for name in readdir(joinpath(root, OWN))
    startswith(name, "fig-") && !(name in kept) && rm(joinpath(root, OWN, name), force=true)
  end
  v
end

"What stands for the page of `e` and the lines of `v` as they are now"
stamp_of(v::TypesetBlock, e) = hash(e.buf.version, hash(v.lines, hash(e.buf.path)))

"""
Write the code of `v` again when the page has changed and has been left alone
for a moment, and once more a little later, for a part like a chart that was
still being worked out. This is called between two frames, never while the
page is drawn, since it lays the page out for paper and back.
"""
tick!(v::TypesetBlock, e) = begin
  now = time()
  now - v.seen > 1.5 && return v   # the block doesn't show
  stamp = stamp_of(v, e)
  stamp == v.stamp || (v.stamp = stamp; v.changed = now)
  if v.written != stamp && (waits() || isempty(v.source) || now - v.changed >= QUIET)
    write!(v, e)
    v.written = stamp
    v.again = waits() ? 0.0 : now + LATE
  elseif v.again > 0 && now >= v.again
    v.again = 0.0
    write!(v, e)
  end
  v
end

"Each `typeset` block of the page of `e`"
blocks_of(e) = begin
  reg = get(e.nodes, :block_registry, nothing)
  reg === nothing && return TypesetBlock[]
  TypesetBlock[node for (lang, path, node) in copy(reg) if node isa TypesetBlock && path == e.buf.path]
end

"What Ladder does for publications in each frame of the window of `e`, before the page is laid out: it keeps each publication that shows up to date"
typeset_tick!(e) = begin
  nodes = blocks_of(e)
  foreach(v -> tick!(v, e), nodes)
  # The command that shows a page as a publication waits here for the block that it added
  wants = (:typeset_fill, e.buf.path)
  if haskey(e.nodes, wants) && !isempty(nodes)
    delete!(e.nodes, wants)
    full!(nodes[1], true)
  end
  nothing
end

"What runs typst for the code of `v`: see `press!`"
work_of(v::TypesetBlock) = (source = v.source; root = v.root; (job, out) -> run_typst(job, out; code=source, root=root))

# --- what shows --------------------------------------------------------------------------

act!(v::TypesetBlock, action, w) = begin
  e = typst_editor(v)
  if action === :export
    isempty(v.press.sizes) && return handled
    path = choose_save_path(w, export_name(e); dir=e === nothing ? "" : docdir(e))
    path === nothing || save!(work_of(v), v.press, v, path)
  elseif action === :full
    full!(v, !v.full)
  elseif action === :bigger
    zoom!(v, ZOOM_STEP)
  elseif action === :smaller
    zoom!(v, 1 / ZOOM_STEP)
  elseif action === :again
    v.written = UInt(0)
  end
  handled
end

const AGAIN_TIP = "Set the pages again from the page as it is now"

describe(v::TypesetBlock) = begin
  e = typst_editor(v)
  grow = GrowType.Grow
  p = v.press
  v.seen = time()
  # The page is read between two frames: see `tick!`. Frames go on until the code is up to date.
  e === nothing || ((v.written != stamp_of(v, e) || v.again > 0) && redraw_in!(v, 0.2))
  isempty(v.source) || press!(work_of(v), p, v, v.key)
  told(words, colour=colours.dim) = Column(block_look()..., name="typeset", padding(0px, 6px), words_line(words, colour))
  with_theme(component_theme(e === nothing ? 1.0 : e.zoom)) do
    if v.full
      return filling(v, p,
                     block_button!(v, :again, :again, icon="arrow-clockwise", tip=AGAIN_TIP),
                     block_button!(v, :export, :export, icon="box-arrow-up", tip=EXPORT_TIP),
                     block_button!(v, :full, :full, icon="fullscreen-exit", tip="Back to the page  esc"))
    end
    isempty(p.sizes) && return told(waiting_words(p), isempty(trouble(p)) ? colours.dim : colours.accent)
    # In its own page the publication shows its first sheet: the button beside the corner shows them all
    paper = in_page(v, p, (e === nothing ? 640px : e.width) * IN_PAGE, e === nothing ? 1.0 : e.zoom, most=1)
    shown = isempty(v.note) ? paper : Column(width(grow=grow), Alignment.Center, paper, words_line(v.note, colours.accent))
    e === nothing ? shown : Box(width(grow=grow), Alignment.Start, fillable(v, (:block, v), shown, wide=:grow))
  end
end

cursor(::TypesetBlock) = :arrow

"The button of the block `v` beside its top right corner, under the one that makes it fill the window: it writes the pages to a file"
corner(v::TypesetBlock) = begin
  (isempty(v.press.sizes) || v.full) && return ()
  (corner_button!(v, :export, :export, icon="box-arrow-up", tip=EXPORT_TIP),)
end

"Stop what `v` has going, and take away the files that it keeps"
shut!(v::TypesetBlock) = begin
  close!(v.press)
  isempty(v.root) || rm(v.root, force=true, recursive=true)
  v.root, v.farmed, v.source = "", nothing, ""
  nothing
end

# The ladder's tag for a level is the last word of its name: Options and Pages
const LEVELS = ("the publication's options", "the pages")

# --- the command -------------------------------------------------------------------------

"Show this page as a publication: sheets of paper that a template sets"
typeset_page!(e) = begin
  b = e.buf
  if block_lines(b, LANG, 1) === nothing
    # The page gets a block at its end, and the caret stays where it is
    caret, anchor = b.caret, b.anchor
    last = length(b.lines)
    at = (last, length(b.lines[last]))
    edit!(b, at, at, (isempty(strip(b.lines[last])) ? "" : "\n") * "\n```$LANG\n" * join(STARTER, "\n") * "\n```")
    b.caret, b.anchor = caret, anchor
    touch!(e)
  end
  # The block fills the window once the page has made it: see `typeset_tick!`
  e.nodes[(:typeset_fill, b.path)] = true
  nothing
end

# --- into Ladder -------------------------------------------------------------------------

BLOCKS[LANG] = TypesetBlock
block_name(::Type{TypesetBlock}) = "Publication"
block_icon(::Type{TypesetBlock}) = "journal-richtext"
block_insert(::Type{TypesetBlock}) = ("Publication", ["```" * LANG; STARTER; "```"], (2, length(STARTER[1])))
block_make(::Type{TypesetBlock}, n::Int) = TypesetBlock(n=n)
prepare_block!(e, v::TypesetBlock) = v
block_close!(v::TypesetBlock) = shut!(v)
own_button(::TypesetBlock) = true
corner_buttons(v::TypesetBlock) = corner(v)
levels(::TypesetBlock) = LEVELS
level(v::TypesetBlock) = in_lines(v, LANG) ? 1 : 2
level!(v::TypesetBlock, i::Int) = to_level!(v, i, LANG)

for icon in ("journal-richtext", "arrow-clockwise", "box-arrow-up", "zoom-in", "zoom-out", "fullscreen-exit")
  icon in BLOCK_ICONS || push!(BLOCK_ICONS, icon)
end

each_frame!(typeset_tick!)
add_command!(typeset_page!; name=:typeset_page, group="Typeset", title="Show this page as a publication: sheets of paper that a template sets")

export LANG, STARTER, TEMPLATES, PAPERS, KEYS, HEAD, TypesetBlock, Setting, options, setting, matter, paper_of, yes, people, rows, day, farm!, picture!,
       drawing, figure!, part_of, write!, tick!, typeset_tick!, typeset_page!, work_of, corner, shut!, stamp_of, blocks_of
