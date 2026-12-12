# The pages that typst set, as sheets of paper in a window of Ladder.
#
# A `Press` holds the pages of one piece of code: the PDF file that typst
# wrote, how big each page is, and what typst said of the code. `press!` sets
# the pages again when the code has changed. The run is in a thread of its
# own, and the sheets of the last run show until the next one is back.
#
# `in_page` gives the sheets one under another, for a block in a page.
# `filling` gives them under a bar of buttons, in a box that scrolls, for a
# block that fills the window and for a file of Typst code.
#
# A press can be `clear`: its pages have no paper behind them, as the pages of
# a `typst` block in a page have. In the page they show with no sheet at all,
# and while they fill the window each is a sheet of the page's colour.
#
# macOS draws each sheet from the PDF file. Only the sheets that the window
# shows are drawn, and each is drawn again when it gets wider, so that a sheet
# is sharp at any size.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI Box Column Row Text Image Scroll WrapMode Alignment GrowType width height padding background radius shadow px describe reuse! redraw_in! rect cursor
@use Colors: RGBA, @colorant_str
@use "./engine" NO_TYPST Job stop! Fault failed first_error
@use "../base" Editor colours SANS label block_bar block_button! news! window_size RUN_WAIT
@use "../files/pictures" pdf_page pdf_size pdf_pages forget_picture

"How many px of a window a point of paper takes at its own size: 96 to an inch, and a point is a 72nd of an inch"
const NATURAL = 96 / 72

"How many times its own size a sheet is at most, when it has all the room that it wants"
const ROOMY = 1.35

"How many pixels wide a sheet is drawn at most"
const MOST_PIXELS = 3600

const GAP = 14px          # between two sheets
const DESK_PAD = 24px     # between the sheets and the edge of the box that they scroll in
const SHEET_PAD = 16px    # round clear pages on a sheet of the page's colour, which have almost no margin of their own
const A4 = (595.276, 841.89)

"A length in px, as a number"
n(l) = Float64(convert(px, l).value)

"True when the window waits for each run of typst, as a test does"
waits() = !isfinite(RUN_WAIT[])

"The editor that the node `node` is in, or nothing while it's in no window"
typst_editor(node) = begin
  while node !== nothing && !(node isa Editor)
    node = node isa SemanticUI ? getfield(node, :parent) : nothing
  end
  node
end

"The pages that typst set from one piece of code, and the work of setting them again"
@def mutable struct Press
  pdf::String = ""                 # the PDF file of the pages that show, or "" before the first are set
  sizes::Vector{NTuple{2,Float64}} = NTuple{2,Float64}[]   # how wide and how tall each page is, in points
  faults::Vector{Fault} = Fault[]  # what typst said of the code that it was given last
  shift::Int = 0                   # how many lines Ladder put before the code, which typst counts and the code's writer doesn't
  from::Vector{Int} = Int[]        # for code that Ladder wrote from a page: the line of the page that each line of the code came from
  made::UInt = UInt(0)             # the key of the code that the last run that came back was given
  asked::UInt = UInt(0)            # the key of the code of the run that hasn't come back
  began::Float64 = 0.0             # when that run began
  job::Any = nothing               # that run
  dir::String = ""                 # the folder of the PDF files
  runs::Int = 0                    # how many runs there have been
  shown::Dict{Int,String} = Dict{Int,String}()   # the picture of each page that's drawn now, by the page's number
  version::UInt = UInt(0)          # changes when the pages or the faults change
  saving::Any = nothing            # the file that a run writes for the export button, and that run
  clear::Bool = false              # its pages have no paper behind them: they're drawn on what's under them
end

"The folder that the press `p` keeps its PDF files in"
home!(p::Press) = (isempty(p.dir) || !isdir(p.dir)) ? (p.dir = mktempdir(prefix="typeset-")) : p.dir

"How wide and how tall each page of the PDF file at `path` is, in points"
page_sizes(path::AbstractString) =
  NTuple{2,Float64}[(s = pdf_size(path, k); s === nothing ? A4 : (Float64(s[1]), Float64(s[2]))) for k in 1:pdf_pages(path)]

"Let go of the pictures of the pages of `p`"
forget!(p::Press) = begin
  foreach(forget_picture, values(p.shown))
  empty!(p.shown)
  p
end

"Take what the run of `p` came to, if it has come back. Pages that typst couldn't set leave the last pages as they are."
finish!(p::Press, owner) = begin
  job = p.job
  (job === nothing || !istaskdone(job.task)) && return p
  p.job = nothing
  r = try fetch(job.task) catch err; failed(sprint(showerror, err)) end
  p.made = p.asked
  p.faults = r.faults
  if r.ok && isfile(r.out)
    old = p.pdf
    forget!(p)
    p.pdf, p.sizes = r.out, page_sizes(r.out)
    old == r.out || rm(old, force=true)
  end
  p.version = hash((p.pdf, p.faults))
  redraw_in!(owner, 0)
  p
end

"""
Set the pages of `p` again when `key`, which stands for the code and all that
it reads, isn't the key of the last run. `work(job, out)` runs typst, and
writes the pages to the PDF file `out`. It runs in a thread of its own, so it
reads nothing of the window. One run goes at a time: a change that comes
while a run is on its way is set when that run is back.
"""
press!(work, p::Press, owner, key::UInt; wait::Bool=waits()) = begin
  finish!(p, owner)
  saved!(p, owner)
  # A page that's drawn for paper waits for the run that's on its way, and then for its own
  wait && p.job !== nothing && (Base.wait(p.job.task); finish!(p, owner))
  p.job === nothing || (redraw_in!(owner, 0.03); return p)
  # typst may have been installed since the press last asked for it
  !isempty(p.faults) && p.faults[1].words == NO_TYPST && time() - p.began > 3 && (p.made = UInt(0))
  key == p.made && return p
  out = joinpath(home!(p), "pages-$(p.runs += 1).pdf")
  p.asked, p.began = key, time()
  job = Job()
  job.task = Threads.@spawn work(job, out)
  p.job = job
  if wait
    Base.wait(job.task)
    finish!(p, owner)
  else
    redraw_in!(owner, 0.03)
  end
  p
end

"Stop what `p` has going, and take away the files and the pictures that it keeps"
close!(p::Press) = begin
  p.job === nothing || stop!(p.job)
  p.job = nothing
  forget!(p)
  isempty(p.dir) || rm(p.dir, force=true, recursive=true)
  p.dir, p.pdf, p.made = "", "", UInt(0)
  empty!(p.sizes)
  nothing
end

# --- writing the pages to a file ---------------------------------------------------------

"The name of a file of pictures of `count` pages: with more pages than one, each page's number goes before the ending"
pictures_name(path::AbstractString, count::Int) = begin
  (count <= 1 || occursin("{p}", path) || occursin("{0p}", path)) && return String(path)
  stem, ending = splitext(path)
  stem * "-{p}" * ending
end

"Tell the window how the writing of a file went. A click on the toast shows the tab of `owner`'s page."
tell(path, ok, why=""; owner=nothing) =
  news!((:typeset_export, path), ok ? "Wrote $(basename(path))" : "Ladder couldn't write $(basename(path))", ok ? "" : String(why);
        (owner === nothing ? (;) : (from=owner,))...)

"""
Write the pages of `p` to the file at `path`, in the kind that its ending
names. A PDF file is a copy of the pages that show, unless they're clear. For
clear pages, and for a PNG or an SVG file, `work(job, out)` runs typst again,
as for `press!`.
"""
save!(work, p::Press, owner, path::AbstractString) = begin
  ending = lowercase(splitext(path)[2])
  if ending == ".pdf" && !p.clear
    ok = !isempty(p.pdf) && isfile(p.pdf)
    why = ok ? "" : "There are no pages yet."
    ok && try cp(p.pdf, path, force=true) catch err; (ok, why) = (false, sprint(showerror, err)) end
    tell(path, ok, why; owner)
    return p
  end
  out = ending == ".pdf" ? String(path) : pictures_name(path, p.clear ? 1 : length(p.sizes))
  job = Job()
  job.task = Threads.@spawn begin
    r = work(job, out)
    # Clear pages say nothing of how many pages the code sets on its own: a picture of each needs its number in the name
    !r.ok && out != pictures_name(out, 2) && any(f -> occursin("page number template", f.words), r.faults) ? work(job, pictures_name(out, 2)) : r
  end
  p.saving = (out, job)
  redraw_in!(owner, 0.05)
  p
end

"Say how the writing of a file went, once the run that writes it is back"
saved!(p::Press, owner) = begin
  p.saving === nothing && return p
  path, job = p.saving
  istaskdone(job.task) || (redraw_in!(owner, 0.05); return p)
  p.saving = nothing
  r = try fetch(job.task) catch err; failed(sprint(showerror, err)) end
  shown = replace(r.ok ? r.out : path, "{p}" => "1", "{0p}" => "1")
  tell(shown, r.ok, r.ok ? "" : first_error(r.faults).words; owner)
  p
end

# --- what a fault says -------------------------------------------------------------------

"""
What the fault `f` says, with its place before it. A fault in the code itself
has its line, less the `shift` lines that Ladder put before the code. A
fault in a file that the code reads has that file's name.
"""
trouble(f::Fault, shift::Int=0, from=()) = begin
  isempty(f.file) || return "$(f.file), line $(f.line): $(f.words)"
  line = f.line - shift
  # Code that Ladder wrote from a page: the fault is in the line of the page that the code's line came from
  isempty(from) || return 1 <= line <= length(from) ? "Line $(from[line]) of the page: $(f.words)" : f.words
  line > 0 ? "Line $line: $(f.words)" : f.words
end

"The fault of `p` that stopped the pages, in words, or \"\" when nothing did"
trouble(p::Press) = (f = first_error(p.faults); f === nothing ? "" : trouble(f, p.shift, p.from))

"The name of the paper that's `w` points wide and `h` tall, or its size in millimetres"
paper_name(w, h) = begin
  for (name, a, b) in (("A4", 595.28, 841.89), ("A5", 419.53, 595.28), ("A3", 841.89, 1190.55), ("US Letter", 612.0, 792.0), ("US Legal", 612.0, 1008.0))
    abs(w - a) < 1.5 && abs(h - b) < 1.5 && return name
    abs(w - b) < 1.5 && abs(h - a) < 1.5 && return name * " on its side"
  end
  mm(x) = round(Int, x * 25.4 / 72)
  "$(mm(w)) × $(mm(h)) mm"
end

"What the bar says of the pages of `p`: how many there are, and their paper"
about(p::Press) = begin
  count = length(p.sizes)
  count == 0 && return ""
  pages = count == 1 ? "1 page" : "$count pages"
  same = all(s -> abs(s[1] - p.sizes[1][1]) < 1.5 && abs(s[2] - p.sizes[1][2]) < 1.5, p.sizes)
  same ? "$pages  ·  $(paper_name(p.sizes[1]...))" : pages
end

# --- the sheets --------------------------------------------------------------------------

"The sheets of paper of a press, one under another"
@def mutable struct Sheets <: SemanticUI
  press::Any = nothing
  wide::px = 0px           # how wide the widest sheet is
  span::Any = nothing      # the part of the sheets that shows, in px from their top, or nothing to work it out from where they were last drawn
  most::Int = typemax(Int) # how many sheets show at most: the first ones
  look::Symbol = :paper    # what's behind each page: :paper, white with a shadow, :page, the page's colour with a shadow, or :bare, nothing
end

cursor(::Sheets) = :arrow

"The part of `s` that the window shows, as px from its top and to its bottom"
shown_span(s::Sheets) = begin
  s.span === nothing || return s.span
  r, e = rect(s), typst_editor(s)
  # Before the first frame nobody knows where the sheets are: the top ones are drawn, and the next frame knows
  (r === nothing || e === nothing) && (redraw_in!(s, 0.02); return (0.0, 1600.0))
  tall = n(window_size(e)[2])
  (-n(r.top), tall - n(r.top))
end

"The picture of page `k` of `p`, `pixels` wide, or nothing when macOS can't draw it. The picture that the page had at another width goes."
picture!(p::Press, k::Int, pixels::Int) = begin
  key = pdf_page(p.pdf, k, pixels; clear=p.clear)
  old = get(p.shown, k, "")
  isempty(old) || old == key || forget_picture(old)
  key === nothing ? delete!(p.shown, k) : (p.shown[k] = key)
  key
end

"""
One sheet, `w` wide and `h` tall, with the picture `key` of its page on it
once that's drawn. `look` says what's behind the page: see `Sheets`.
"""
sheet(key, w, h, look::Symbol=:paper) = begin
  picture = key === nothing ? () : (Image(key, width(w), height(h)),)
  look === :bare && return Box(width(w), height(h), name="Sheet", picture...)
  look === :page && return Box(width(w + 2SHEET_PAD), height(h + 2SHEET_PAD), padding(SHEET_PAD), background(colours.bg),
                               shadow(0px, 1px, 6px, RGBA(0, 0, 0, 0.2)), name="Sheet", picture...)
  Box(width(w), height(h), background(look === :page ? colours.bg : colorant"white"), shadow(0px, 1px, 6px, RGBA(0, 0, 0, 0.2)),
      name="Sheet", picture...)
end

describe(s::Sheets) = begin
  p = s.press
  (p === nothing || isempty(p.sizes) || s.wide <= 0px) && return Box(width(0px), height(0px))
  k = n(s.wide) / maximum(first, p.sizes)   # px to the point
  from, to = shown_span(s)
  top, gap = 0.0, n(GAP) + (s.look === :page ? 2n(SHEET_PAD) : 0.0)
  near = Set{Int}()
  rows = Any[]
  for (i, (w, h)) in enumerate(p.sizes)
    i > s.most && break
    sw, sh = round(w * k), round(h * k)
    # A sheet that's within a sheet's height of the part that shows is drawn too, so that it's there when it scrolls in
    key = top + sh >= from - sh && top <= to + sh ? picture!(p, i, clamp(round(Int, 2sw), 1, MOST_PIXELS)) : nothing
    key === nothing || push!(near, i)
    push!(rows, sheet(key, px(sw), px(sh), s.look))
    top += sh + gap
  end
  for (i, key) in collect(p.shown)
    i in near || (forget_picture(key); delete!(p.shown, i))
  end
  Column(s.look === :bare ? Alignment.Start : Alignment.Center, child_gap=GAP, name="Sheets", rows...)
end

"The part of the view `v` that's kept under `key`, made by `make` the first time"
part!(make, v, key) = get!(v.parts, key) do
  node = make()
  node isa SemanticUI && setfield!(node, :parent, v)
  node
end

"A line of words under the sheets, which wraps"
words_line(words, colour) =
  Row(width(grow=GrowType.Grow), padding(10px, 4px), Alignment.Center, clip=true,
      Box(width(grow=GrowType.Grow), Text(words, size=12px, family=SANS, color=colour, wrap=WrapMode.words)))

"What a view with no pages yet says: what went wrong, or that typst is at work"
waiting_words(p::Press) = (said = trouble(p); isempty(said) ? "Setting the pages…" : said)

"""
The sheets of `p` in a page, for the view `v`: one under another, as wide as
the page's text, `wide`, at most. A sheet that's narrower than that at its
own size, like a card, shows at its own size, times the page's `zoom`.
Clear pages have no sheet, and start at the left of the page's text.
"""
in_page(v, p::Press, wide::px, zoom::Real=1.0; most::Int=typemax(Int)) = begin
  s = part!(() -> Sheets(press=p), v, :sheets)
  s.span, s.most, s.look = nothing, most, p.clear ? :bare : :paper
  s.wide = isempty(p.sizes) ? 0px : px(min(n(wide), maximum(first, p.sizes) * NATURAL * zoom))
  said = trouble(p)
  more = length(p.sizes) > most ? (words_line("The first " * (most == 1 ? "page" : "$most pages") * " of $(length(p.sizes))", colours.dim),) : ()
  Column(width(grow=GrowType.Grow), p.clear ? Alignment.Start : Alignment.Center, name="Paper", padding(0px, 6px), s, more...,
         (isempty(said) ? () : (words_line(said, colours.accent),))...)
end

"How much bigger or smaller a click on a zoom button makes the sheets"
const ZOOM_STEP = 1.25
const ZOOMS = (0.3, 4.0)

"""
The sheets of `p` with all the room of the view `v`: a bar of buttons, then
the sheets on a desk that scrolls. `buttons` are the bar's own buttons, at its
right end. `v.zoom` says how big the sheets are: at 1 they're as wide as the
room, and `ROOMY` times their own size at most.
"""
filling(v, p::Press, buttons...) = begin
  grow = GrowType.Grow
  s = part!(() -> Sheets(press=p), v, :sheets)
  scroll = part!(() -> Scroll(width(grow=grow), height(grow=grow)), v, :scroll)
  r = rect(v)
  room = r === nothing ? 900.0 : n(r.width)
  r === nothing && redraw_in!(v, 0.02)
  widest = isempty(p.sizes) ? A4[1] : maximum(first, p.sizes)
  fit = max(room - 2n(DESK_PAD) - (p.clear ? 2n(SHEET_PAD) : 0.0), 80.0)
  s.most, s.look = typemax(Int), p.clear ? :page : :paper
  s.wide = px(min(min(fit, widest * NATURAL * ROOMY) * v.zoom, fit))
  view = n(scroll.viewport)
  s.span = (n(scroll.offset) - n(DESK_PAD), n(scroll.offset) + (view > 0 ? view : 1400.0))
  said = trouble(p)
  bar = block_bar(Box(width(10px)), label(about(p), 12px, color=colours.dim), Box(width(grow=grow)),
                    block_button!(v, :smaller, :smaller, icon="zoom-out", tip="Make the pages smaller"),
                    block_button!(v, :bigger, :bigger, icon="zoom-in", tip="Make the pages bigger"),
                    buttons..., Box(width(4px)))
  desk = isempty(p.sizes) ? Box(width(grow=grow), height(grow=grow), padding(DESK_PAD), words_line(waiting_words(p), said == "" ? colours.dim : colours.accent)) :
         reuse!(scroll, Row(width(grow=grow), padding(DESK_PAD), Alignment.Start, justify=Alignment.Center, s))
  Column(width(grow=grow), height(grow=grow), Alignment.Start, background(colours.panel), name="Paper", bar, desk,
         (isempty(said) || isempty(p.sizes) ? () : (Box(width(grow=grow), background(colours.bg), words_line(said, colours.accent)),))...)
end

"Make the sheets of the view `v` bigger, with `by` over 1, or smaller"
zoom!(v, by::Real) = (v.zoom = clamp(v.zoom * by, ZOOMS...); v)

export NATURAL, ROOMY, typst_editor, Press, press!, finish!, close!, forget!, save!, saved!, trouble, about, paper_name, pictures_name, page_sizes,
       Sheets, sheet, in_page, filling, zoom!, part!, words_line, waiting_words, waits, n, ZOOM_STEP
