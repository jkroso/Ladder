# A `typst` block in a page of Ladder: Typst code, and the pages that it sets.
#
#     ```typst
#     = The beam
#     The beam spans #span and carries #load.
#     $ M = (w L^2) / 8 $
#     ```
#
# `typst` sets the code into pages: see engine.jl and paper.jl. The window
# goes on drawing while typst runs, and the pages of the last run show until
# the next are ready.
#
# The pages are part of the page that the block is in. Ladder puts a line
# before the code that makes the page as wide as the page's text and as tall
# as what's on it, with no paper behind it, and gives the text the page's
# colours: see `page_rules`. A `#set page(...)` in the code still chooses its
# own paper. A file that the export button writes is what typst makes of the
# code alone, as black on white paper.
#
# The code can use the names of the page's sums and sheets, like `span` and
# `load` above. `Unit price` in the page is `unit-price` or `unit_price` in
# the code. An amount with a unit comes as the words that the page shows for
# it, like "6 m", so that it reads well in a sentence. A number with no unit
# comes as a number, which the code can count with. A name that Typst itself
# defines, like `text` or `table`, keeps Typst's meaning.
#
# A path in the code, like `image("plan.png")`, is read from the page's folder.
#
# The button beside the block's top right corner makes the sheets fill the
# window, and the button under it writes them to a PDF file, or to PNG or SVG
# pictures: the ending of the name that you give says which.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI Box Column Row Text WrapMode Alignment GrowType width height padding px describe with_theme redraw_in! cursor handled rect
@use "github.com/jkroso/Units.jl" => Units
@use Dates
@use "./engine" run_typst
@use "./paper" NATURAL Press press! close! save! trouble in_page filling zoom! words_line waiting_words waits ZOOM_STEP n typst_editor
@use "../base" said on_paper editor block_lines picked touch! docdir full! colours block_look component_theme block_button! fillable corner_button! BLOCKS BLOCK_ICONS
@use "../base" block_name block_icon block_insert block_make prepare_block! reread! act! block_close! own_button corner_buttons levels level level!
@use "../code/sheet_field" page_values
@use "../blocks/result_block" page_sums
@use "../ext_kit" choose_save_path

const LANG = "typst"

"The code that a new block starts with"
const STARTER = String[
  "#set text(font: \"New Computer Modern\", size: 11pt)",
  "",
  "= A heading",
  "",
  "Some words, and a formula:",
  "\$ a^2 + b^2 = c^2 \$",
]

"""
The names that Typst itself defines, and its keywords. The page gives the
code no value for one of these, so `table` stays Typst's table in a page
that has a sum called Table.
"""
const STD = Set{String}(split("""
  bool int float str label bytes content array dictionary function arguments type module regex selector datetime decimal
  symbol duration version path repr panic assert eval plugin target calc sys std html document par parbreak strong emph
  list enum terms link title heading divider figure quote footnote outline ref cite bibliography table numbering text
  linebreak smartquote sub super underline overline strike highlight smallcaps raw lower upper lorem length angle ratio
  relative fraction direction alignment page pagebreak v h box block stack grid columns colbreak place align pad repeat
  move scale rotate skew hide measure layout color gradient tiling stroke image line rect square ellipse circle polygon
  curve location counter state metadata here query locate read csv json toml yaml cbor xml emoji sym math pdf black gray
  silver white navy blue aqua teal eastern purple fuchsia maroon red orange yellow olive green lime luma oklab oklch rgb
  cmyk range ltr rtl ttb btt start left center right end top horizon bottom
  none auto true false not and or in let set show if else for while break continue return import include as context"""))

"What a `typst` block shows: the pages that its code sets"
@def mutable struct TypstBlock <: SemanticUI
  n::Int = 0                       # which `typst` block of the page it is
  first::Int = 0                   # the line of the block's opening fence
  last::Int = 0                    # the line of its closing fence
  lines::Vector{String} = String[] # the lines that it was last read from
  parts::Dict{Any,Any} = Dict{Any,Any}()
  full::Bool = false               # it fills the window
  tall::px = 0px                   # how tall it is in the page
  pinned::px = 0px                 # how far the page was scrolled when it filled the window
  zoom::Float64 = 1.0              # how big its sheets are while it fills the window
  code::String = ""                # those lines as one text
  wanted::Set{String} = Set{String}()            # the names in the code that the page may give
  values::Dict{String,String} = Dict{String,String}()   # the page's values that the last run got, each as Typst code
  head::String = ""                # the line that put the pages of the last run into the page: see `page_rules`
  press::Press = Press(clear=true) # its pages, which have no paper behind them
end

# --- the page's values, as Typst code gets them ------------------------------------------

"`s` as Typst code writes a string"
quoted(s::AbstractString) = "\"" * replace(s, "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n", "\r" => "\\r", "\t" => "\\t") * "\""

"""
A value of the page as Typst code, or nothing for a value that Typst can't
take. A number is a number, and words are a string. An amount with a unit, and
a day or a time, is a string of the words that the page shows for it. A list
is an array, and a value with named parts is a dictionary.
"""
typst_value(x::Bool) = x ? "true" : "false"
typst_value(x::Integer) = string(x)
typst_value(x::Real) = isfinite(x) ? repr(Float64(x)) : nothing
typst_value(x::AbstractString) = quoted(x)
typst_value(x::Symbol) = quoted(string(x))
typst_value(x::Union{Units.Unit,Dates.TimeType,Dates.Period}) = try quoted(String(said(x))) catch; nothing end
typst_value(x::Union{AbstractVector,Tuple}) = begin
  parts = Any[typst_value(y) for y in x]
  any(isnothing, parts) && return nothing
  "(" * join(parts, ", ") * (length(parts) == 1 ? ",)" : ")")
end
typst_value(x::NamedTuple) = typst_value(Dict{String,Any}(string(k) => y for (k, y) in pairs(x)))
typst_value(x::AbstractDict) = begin
  parts = String[]
  for k in sort!(collect(keys(x)), by=string)
    code = typst_value(x[k])
    code === nothing && return nothing
    push!(parts, quoted(string(k)) * ": " * code)
  end
  isempty(parts) ? "(:)" : "(" * join(parts, ", ") * ")"
end
typst_value(x) = nothing

"A name with only its letters and digits, in small letters: `Unit price`, `unit-price` and `unit_price` are one name"
plain(name::AbstractString) = lowercase(replace(name, r"[^A-Za-z0-9]" => ""))

"The names in `code` that the page may give a value for: each name that Typst doesn't define itself"
names_in(code::AbstractString) = begin
  out = Set{String}()
  for m in eachmatch(r"[A-Za-z_][A-Za-z0-9_-]*", code)
    name = String(rstrip(m.match, '-'))
    name in STD || push!(out, name)
  end
  out
end

"The values in `given`, by the page's names, that code with the names `wanted` gets: each by its name in the code, as Typst code"
values_for(wanted, given) = begin
  out = Dict{String,String}()
  (isempty(wanted) || isempty(given)) && return out
  byplain = Dict{String,Any}(plain(String(k)) => x for (k, x) in given)
  for name in wanted
    x = get(byplain, plain(name), nothing)
    x === nothing && continue
    code = typst_value(x)
    code === nothing || (out[name] = code)
  end
  out
end

"""
The values of the page of `e` that code with the names `wanted` can use, each
as Typst code: the rows of its sheets, and its sums in lines of text, like
!`span = 6m`, once they have run. A sum comes before a row of the same name.
"""
values_given(wanted, e) = begin
  (e === nothing || isempty(wanted)) && return Dict{String,String}()
  given = try
    Dict{String,Any}(page_values(e)[1])
  catch err
    @warn "Ladder couldn't read the page's values for a typst block" exception=err
    return Dict{String,String}()
  end
  for (name, x) in page_sums(e)
    given[String(name)] = x
  end
  values_for(wanted, given)
end

"""
The line that goes before the code: `head`, then a `let` for each of the
page's `values`. It's one line, so that the code's own lines are one further
down, or \"\" when it would be empty.
"""
prelude(values, head::AbstractString="") =
  isempty(values) && isempty(head) ? "" : head * join(("#let $name = $code;" for (name, code) in sort!(collect(values)))) * "\n"

"A colour as Typst code"
typst_colour(c) = "rgb(\"#" * join(string(round(Int, 255 * clamp(x, 0, 1)), base=16, pad=2) for x in (c.r, c.g, c.b)) * "\")"

"""
The rules that put the pages of a block into the page of `e`: a page as wide
as the page's text, as tall as what's on it, with no paper behind it and
almost no margin. Its text, its lines and its links have the page's colours,
and the lines of a table are as faint as a table's in the page. A rule in the
code comes after these, so `#set page(paper: \"a4\")` in the code still gives
a sheet of A4.
"""
page_rules(e) = begin
  wide = e === nothing ? 640.0 / NATURAL : n(e.width) / (NATURAL * e.zoom)
  ink = typst_colour(colours.ink)
  "#set page(width: $(round(wide, digits=1))pt, height: auto, margin: 2pt, fill: none);#set text(fill: $ink);" *
    "#set line(stroke: $ink);#set table(stroke: $(typst_colour(colours.line)));#show link: set text(fill: $(typst_colour(colours.accent)));"
end

"When each file that `code` names in a string was last changed, for the files in the folder `root`. A change to one makes the pages out of date."
read_times(code::AbstractString, root::AbstractString) = begin
  times = Float64[]
  isempty(root) && return times
  for m in eachmatch(r"\"([^\"\n\\]{1,200})\"", code)
    path = joinpath(root, lstrip(m[1], '/'))
    isfile(path) && push!(times, mtime(path))
  end
  times
end

# --- setting the pages -------------------------------------------------------------------

reread!(v::TypstBlock, lines) = begin
  v.lines = String.(lines)
  v.code = join(v.lines, "\n")
  v.wanted = names_in(v.code)
  v
end

"The folder of the page of `e`, where the code's paths are read from. A page with no folder has a folder that holds nothing."
page_folder(e) = begin
  dir = e === nothing ? "" : String(docdir(e))
  isempty(dir) || !isdir(dir) ? mktempdir() : dir
end

"What runs typst for the code of `v`, with the page's values `values` and the rules `head` before it: see `press!`"
work_of(v::TypstBlock, values, root; head::AbstractString="") = begin
  source = prelude(values, head) * v.code
  (job, out) -> run_typst(job, out; code=source, root=root)
end

"Set the pages of `v` again when its code, or a value of the page that it uses, has changed since the last run"
run!(v::TypstBlock, e) = begin
  isempty(strip(v.code)) && return v
  values = values_given(v.wanted, e)
  head = page_rules(e)
  root = get!(() -> page_folder(e), v.parts, (:root, e === nothing ? "" : e.buf.path))
  key = hash(v.code, hash(sort!(collect(values)), hash(read_times(v.code, root), hash(root, hash(head)))))
  p = v.press
  # A page that's drawn for paper, as for the printer, can't wait for the next frame: it waits for typst
  press!(work_of(v, values, root; head), p, v, key; wait=waits() || (e !== nothing && on_paper(e)))
  # The run that just started, or that just came back, had this line before the code
  p.asked == key && (v.values = values; v.head = head; p.shift = 1)
  v
end

"The name that a file of the pages of the page of `e` has at first"
export_name(e) = begin
  path = e === nothing ? "" : e.buf.path
  (isempty(path) ? "pages" : splitext(basename(path))[1]) * ".pdf"
end

act!(v::TypstBlock, action, w) = begin
  e = typst_editor(v)
  if action === :export
    isempty(v.press.sizes) && return handled
    path = choose_save_path(w, export_name(e); dir=e === nothing ? "" : docdir(e))
    path === nothing || save!(work_of(v, v.values, page_folder(e)), v.press, v, path)
  elseif action === :full
    full!(v, !v.full)
  elseif action === :bigger
    zoom!(v, ZOOM_STEP)
  elseif action === :smaller
    zoom!(v, 1 / ZOOM_STEP)
  end
  handled
end

# --- what shows --------------------------------------------------------------------------

const EXPORT_TIP = "Write the pages as a PDF file, or as PNG or SVG pictures"

describe(v::TypstBlock) = begin
  e = typst_editor(v)
  grow = GrowType.Grow
  p = v.press
  told(words, colour=colours.dim) = Column(block_look()..., name="typst", padding(0px, 6px), words_line(words, colour))
  isempty(strip(v.code)) && return told("Write Typst code in this block, like = A heading")
  run!(v, e)
  with_theme(component_theme(e === nothing ? 1.0 : e.zoom)) do
    if v.full
      return filling(v, p,
                     block_button!(v, :export, :export, icon="box-arrow-up", tip=EXPORT_TIP),
                     block_button!(v, :full, :full, icon="fullscreen-exit", tip="Back to the page  esc"))
    end
    isempty(p.sizes) && return told(waiting_words(p), isempty(trouble(p)) ? colours.dim : colours.accent)
    paper = in_page(v, p, e === nothing ? 640px : e.width, e === nothing ? 1.0 : e.zoom)
    e === nothing ? paper : Box(width(grow=grow), Alignment.Start, fillable(v, (:block, v), paper, wide=:grow))
  end
end

cursor(::TypstBlock) = :arrow

"""
The button of the block `v` beside its top right corner, under the one that
makes it fill the window: it writes the pages to a file. A block with no
pages yet has none.
"""
corner(v::TypstBlock) = begin
  (isempty(v.press.sizes) || v.full) && return ()
  (corner_button!(v, :export, :export, icon="box-arrow-up", tip=EXPORT_TIP),)
end

# --- the levels of the block: its code, and the pages ------------------------------------

# The ladder's tag for a level is the last word of its name: Code and Pages
const LEVELS = ("the pages' Typst code", "the pages")

"True while the caret is in the lines of the block of `v`, so that the page shows them"
in_lines(v, lang=LANG) = begin
  b = editor(v).buf
  span = block_lines(b, lang, v.n)
  span !== nothing && span[1] <= b.caret[1] <= span[2] && picked(b) != span
end

"Show the block `v` as its lines, with the caret at the start of them, or as its pages"
to_level!(v, i::Int, lang=LANG) = begin
  e = editor(v)
  b = e.buf
  span = block_lines(b, lang, v.n)
  span === nothing && return v
  s, t = span
  if i <= 1
    b.caret = b.anchor = (min(s + 1, t), 0)
  elseif s <= b.caret[1] <= t
    b.caret = b.anchor = (s, 0)
  end
  touch!(e)
  v
end

# --- into Ladder -------------------------------------------------------------------------
#
# Ladder colours the lines of a block, and of a `.typ` file, with Kate's
# definition of Typst: see code/kate.jl.

BLOCKS[LANG] = TypstBlock
block_name(::Type{TypstBlock}) = "Typst pages"
block_icon(::Type{TypstBlock}) = "file-earmark-richtext"
block_insert(::Type{TypstBlock}) = ("Typst pages", ["```" * LANG; STARTER; "```"], (4, 0))
block_make(::Type{TypstBlock}, n::Int) = TypstBlock(n=n)
prepare_block!(e, v::TypstBlock) = (run!(v, e); v)
block_close!(v::TypstBlock) = close!(v.press)
own_button(::TypstBlock) = true
corner_buttons(v::TypstBlock) = corner(v)
levels(::TypstBlock) = LEVELS
level(v::TypstBlock) = in_lines(v) ? 1 : 2
level!(v::TypstBlock, i::Int) = to_level!(v, i)

for icon in ("file-earmark-richtext", "box-arrow-up", "zoom-in", "zoom-out", "fullscreen-exit")
  icon in BLOCK_ICONS || push!(BLOCK_ICONS, icon)
end

export LANG, STARTER, STD, TypstBlock, quoted, typst_value, plain, names_in, values_for, values_given, prelude, typst_colour, page_rules, read_times,
       run!, corner, export_name, page_folder, in_lines, to_level!, EXPORT_TIP
