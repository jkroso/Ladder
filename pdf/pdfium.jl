# PDF files on Windows and Linux, read and drawn by PDFium, which is the PDF
# engine of Chrome. macOS has an engine of its own, so a Mac only uses this one
# when the variable LADDER_PDF says "pdfium", as the tests can.
#
# - `doc(path)` is an open file, `pages(path)` how many pages it has.
# - `size(path, n)` and `geometry(path, n)` say how big a page is and how it's turned.
# - `draw!(out, path, n, …)` draws a part of a page as pixels.
# - `lines(path, n)` gives the lines that a page draws, for a takeoff to snap to.
# - `words(path, n)` gives the letters of a page and where each is.
#
# The library isn't made for more than one thread, so one lock goes round every
# call. A slow drawing on another thread lets go of it between its steps, so the
# window never waits long.

@use Libdl
@use "../app/facts" caches_dir

const Object = Ptr{Cvoid}
const Box = NTuple{4,Float64}    # left, bottom, right, top, in the page's own points
const Line = NTuple{4,Float64}   # from one point to another
const Place = NTuple{6,Float64}  # how points are moved, turned and scaled, as a PDF file writes it

const LOCK = ReentrantLock()
const LIB = Ref{Object}(C_NULL)
const LOOKED = Ref(false)
const USED = Ref(!Sys.isapple())
const FUNCTIONS = Dict{Symbol,Object}()

"An open file: when it last changed, its bytes, which the library reads as it goes, and the library's document"
mutable struct Doc
  const at::Float64
  const bytes::Vector{UInt8}
  const handle::Object
  const pages::Dict{Int,Object}
  const order::Vector{Int}           # the open pages, the one used longest ago first
  const sizes::Dict{Int,NTuple{2,Float64}}
  users::Int                         # how many use it now: see `keep`
  over::Bool                         # it closes once nobody uses it
end

const DOCS = Dict{String,Union{Doc,Nothing}}()
const DOC_TIMES = Dict{String,Float64}()
const DOC_ORDER = String[]
const WHY = Dict{String,Int}()       # why a file couldn't be opened, as the library says it
const MOST_DOCS = 16
const MOST_PAGES = 12                # an open page holds all its parts, which a plan can have a million of
const PASSWORDS = Dict{String,String}()
const TEXTS = Dict{Tuple{String,Float64,Int},Any}()
const TEXT_ORDER = Tuple{String,Float64,Int}[]
const MOST_TEXTS = 3000

# The app's image is a saved process. Its pointers point at nothing in this one.
__init__() = begin
  LIB[] = C_NULL
  LOOKED[] = false
  USED[] = !Sys.isapple() || get(ENV, "LADDER_PDF", "") == "pdfium"
  foreach(empty!, (FUNCTIONS, DOCS, DOC_TIMES, DOC_ORDER, WHY, PASSWORDS, TEXTS, TEXT_ORDER))
  nothing
end

"Does this engine read the PDF files, and not macOS?"
used() = USED[]

"The version of the library that Ladder comes with. `app/pdfium.jl` downloads it."
const VERSION = "8244"
"What the library's file is called on this system"
const FILE = Sys.iswindows() ? "pdfium.dll" : Sys.isapple() ? "libpdfium.dylib" : "libpdfium.so"

"Where the library can be: where a variable says, in the app, and where Ladder keeps what it downloads"
places() = filter(!isempty, [
  get(ENV, "LADDER_PDFIUM", ""),
  joinpath(Sys.BINDIR, FILE),
  joinpath(Sys.BINDIR, "..", "lib", "pdfium", FILE),
  joinpath(caches_dir(), "pdfium-$VERSION", FILE)])

"Is the library there? It's looked for once, and loaded then."
available() = begin
  LIB[] == C_NULL || return true
  LOOKED[] && return false
  lock(LOCK) do
    LOOKED[] && return LIB[] != C_NULL
    for file in places()
      isfile(file) || continue
      found = Libdl.dlopen(file; throw_error=false)
      found === nothing && continue
      LIB[] = found
      # Version 2 of its settings: no folders of fonts but the system's own, and no scripts
      settings = Ref((Cint(2), C_NULL, C_NULL, Cuint(0)))
      GC.@preserve settings ccall(f(:FPDF_InitLibraryWithConfig), Cvoid, (Object,), Base.unsafe_convert(Object, settings))
      break
    end
    LOOKED[] = true
    LIB[] != C_NULL
  end
end

"The library's function called `name`"
f(name::Symbol) = get!(() -> Libdl.dlsym(LIB[], name), FUNCTIONS, name)

# --- open files -----------------------------------------------------------------------

"Close the open file `d`, now or as soon as nobody uses it"
close!(d::Doc) = begin
  d.over = true
  d.users > 0 && return nothing
  foreach(p -> ccall(f(:FPDF_ClosePage), Cvoid, (Object,), p), values(d.pages))
  empty!(d.pages); empty!(d.order)
  ccall(f(:FPDF_CloseDocument), Cvoid, (Object,), d.handle)
  nothing
end

"""
Do `f` with the open file `d`. It stays open for that, also when `f` lets go of
the lock for a moment and another thread writes the file again meanwhile.
"""
keep(f, d::Doc) = begin
  lock(() -> d.users += 1, LOCK)
  try
    f()
  finally
    lock(() -> (d.users -= 1) == 0 && d.over && close!(d), LOCK)
  end
end

"Let go of the file at `path`. The next question about it reads it again."
forget!(path::AbstractString) = lock(LOCK) do
  path = abspath(path)
  d = pop!(DOCS, path, nothing)
  d === nothing || close!(d)
  delete!(DOC_TIMES, path)
  delete!(WHY, path)
  filter!(!=(path), DOC_ORDER)
  nothing
end

"""
Open the PDF file that `bytes` are, which must stay as they are while it's
open. It's nothing when the library can't read it, with why in `why`.
"""
load(bytes::Vector{UInt8}, password::AbstractString=""; why=Ref(0)) = begin
  handle = GC.@preserve bytes ccall(f(:FPDF_LoadMemDocument64), Object, (Ptr{UInt8}, Csize_t, Cstring), bytes, length(bytes), password)
  handle == C_NULL && (why[] = Int(ccall(f(:FPDF_GetLastError), Culong, ())); return nothing)
  Doc(0.0, bytes, handle, Dict(), Int[], Dict(), 0, false)
end

const WRONG_PASSWORD = 4

"""
The open file at `path`, or nothing when it isn't a PDF file that the library
can read. It stays open while the file doesn't change. A `password` that opens
it is remembered, so the pages can be drawn.
"""
doc(path::AbstractString, password::AbstractString=""; why=Ref(0))::Union{Doc,Nothing} = begin
  available() || return nothing
  path = abspath(path)
  lock(LOCK) do
    at = mtime(path)
    isempty(password) || get(PASSWORDS, path, "") == password || (haskey(DOCS, path) && DOCS[path] === nothing && forget!(path))
    if get(DOC_TIMES, path, NaN) == at
      found = DOCS[path]
      found === nothing && (why[] = get(WHY, path, 0))
      i = findfirst(==(path), DOC_ORDER)
      i === nothing || i == length(DOC_ORDER) || push!(deleteat!(DOC_ORDER, i), path)
      return found
    end
    forget!(path)
    isfile(path) || return nothing
    while length(DOC_ORDER) >= MOST_DOCS
      forget!(first(DOC_ORDER))
    end
    # Read into memory, so that another program can still write or replace the file
    bytes = try read(path) catch; return nothing end
    word = isempty(password) ? get(PASSWORDS, path, "") : String(password)
    made = load(bytes, word; why)
    if made === nothing && isempty(password) && !isempty(word)
      # Another file is there now, or its password went
      delete!(PASSWORDS, path)
      word = ""
      made = load(bytes, word; why)
    end
    made === nothing ? (WHY[path] = why[]) : isempty(word) || (PASSWORDS[path] = word)
    DOCS[path] = made === nothing ? nothing : Doc(at, made.bytes, made.handle, made.pages, made.order, made.sizes, 0, false)
    DOC_TIMES[path] = at
    push!(DOC_ORDER, path)
    DOCS[path]
  end
end

"The password that opened the file at `path`, or that the next one there opens with: \"\" for none"
password(path::AbstractString) = get(PASSWORDS, abspath(path), "")
password!(path::AbstractString, word::AbstractString) = (isempty(word) ? delete!(PASSWORDS, abspath(path)) : (PASSWORDS[abspath(path)] = String(word)); nothing)

count(d::Doc) = Int(ccall(f(:FPDF_GetPageCount), Cint, (Object,), d.handle))

"How many pages the PDF file at `path` has, or 0 if the library can't read it"
pages(path::AbstractString) = lock(() -> (d = doc(path); d === nothing ? 0 : count(d)), LOCK)

"Page `n` of an open file, read whole. It stays open while it's used."
page(d::Doc, n::Integer) = begin
  n = Int(n)
  kept = get(d.pages, n, C_NULL)
  if kept != C_NULL
    last(d.order) == n || push!(filter!(!=(n), d.order), n)
    return kept
  end
  1 <= n <= count(d) || return C_NULL
  made = ccall(f(:FPDF_LoadPage), Object, (Object, Cint), d.handle, n - 1)
  made == C_NULL && return C_NULL
  while length(d.order) >= MOST_PAGES
    ccall(f(:FPDF_ClosePage), Cvoid, (Object,), pop!(d.pages, popfirst!(d.order)))
  end
  push!(d.order, n)
  d.pages[n] = made
end

"How wide and how tall page `n` shows, in points, without reading what it draws. It's nothing when there's no such page."
size(d::Doc, n::Integer) = begin
  n = Int(n)
  found = get(d.sizes, n, nothing)
  found === nothing || return found
  room = Ref((Cfloat(0), Cfloat(0)))
  ok = 1 <= n <= count(d) && ccall(f(:FPDF_GetPageSizeByIndexF), Cint, (Object, Cint, Ref{NTuple{2,Cfloat}}), d.handle, n - 1, room) != 0
  (ok && room[][1] > 0 && room[][2] > 0) || return nothing
  # The library's numbers are short ones, so 595.32 comes as 595.3200073
  d.sizes[n] = round.(Float64.(room[]); digits=3)
end
size(path::AbstractString, n::Integer) = lock(() -> (d = doc(path); d === nothing ? nothing : size(d, n)), LOCK)

"One of the boxes of a page, named as the library names it: CropBox, MediaBox. It's nothing when the page doesn't have that one itself."
box(p::Object, name::Symbol) = begin
  l, b, r, t = Ref(Cfloat(0)), Ref(Cfloat(0)), Ref(Cfloat(0)), Ref(Cfloat(0))
  ok = ccall(f(name), Cint, (Object, Ref{Cfloat}, Ref{Cfloat}, Ref{Cfloat}, Ref{Cfloat}), p, l, b, r, t) != 0
  ok ? (Float64(min(l[], r[])), Float64(min(b[], t[])), Float64(max(l[], r[])), Float64(max(b[], t[]))) : nothing
end

"The box of the page that shows, as left, bottom, right and top"
shown_box(p::Object) = begin
  # The library's own answer has counted the boxes that the page takes from its parents
  room = Ref((Cfloat(0), Cfloat(0), Cfloat(0), Cfloat(0)))
  ccall(f(:FPDF_GetPageBoundingBox), Cint, (Object, Ref{NTuple{4,Cfloat}}), p, room) != 0 || return (0.0, 0.0, 612.0, 792.0)
  l, t, r, b = round.(Float64.(room[]); digits=3)
  (l, b, r, t)
end

"How far page `p` is turned, clockwise, in degrees"
turned(p::Object) = 90 * mod(Int(ccall(f(:FPDFPage_GetRotation), Cint, (Object,), p)), 4)

"The box of page `n` that shows, as where it starts and how big it is, and how far the page is turned. It's nothing when there's no such page."
geometry(path::AbstractString, n::Integer) = lock(LOCK) do
  d = doc(path)
  p = d === nothing ? C_NULL : page(d, n)
  p == C_NULL && return nothing
  l, b, r, t = shown_box(p)
  ((l, b, r - l, t - b), turned(p))
end

# --- drawing --------------------------------------------------------------------------

const BGRA = 4
const WITH_NOTES = 0x01            # draw the notes, marks and form fields that lie on the page too
const LESS_MEMORY = 0x200          # don't keep every picture of the page unpacked

# A slow drawing stops after each step, so that the window's thread can use the library
paused(::Object)::Cint = 1
const WAITS = Ref((Cint(1), C_NULL, C_NULL))

"""
Draw a part of page `n` of an open file into `out`, as pixels: blue in the
lowest byte, then green, red and alpha. The whole page would be `wide` by
`tall` pixels. The part starts `x` from its left and `y` from its top, and is `w`
by `h`. With `clear` there's no paper behind the page. With `notes`, the marks
on the page are drawn too. With `patient`, the drawing lets other threads in
between its steps, so call it with the lock held once.
"""
draw!(out::Vector{UInt32}, d::Doc, n::Integer, wide::Real, tall::Real, x::Real, y::Real, w::Integer, h::Integer;
      clear::Bool=false, notes::Bool=false, patient::Bool=false)::Bool = begin
  (w > 0 && h > 0 && wide > 0 && tall > 0 && length(out) >= Int(w) * Int(h)) || return false
  p = patient ? ccall(f(:FPDF_LoadPage), Object, (Object, Cint), d.handle, n - 1) : page(d, n)
  p == C_NULL && return false
  try
    GC.@preserve out begin
      paper = ccall(f(:FPDFBitmap_CreateEx), Object, (Cint, Cint, Cint, Ptr{UInt32}, Cint), w, h, BGRA, pointer(out), 4 * Int(w))
      paper == C_NULL && return false
      try
        ccall(f(:FPDFBitmap_FillRect), Cint, (Object, Cint, Cint, Cint, Cint, Culong), paper, 0, 0, w, h, clear ? 0 : 0xffffffff)
        flags = Cint(LESS_MEMORY | (notes ? WITH_NOTES : 0))
        if patient
          waits = Ref((Cint(1), @cfunction(paused, Cint, (Object,)), C_NULL))
          start = f(:FPDF_RenderPageBitmap_Start)
          go = f(:FPDF_RenderPage_Continue)
          GC.@preserve waits begin
            pause = Base.unsafe_convert(Object, waits)
            state = @ccall gc_safe=true $start(paper::Object, p::Object, round(Int, -x)::Cint, round(Int, -y)::Cint,
                                               round(Int, wide)::Cint, round(Int, tall)::Cint, 0::Cint, flags::Cint, pause::Object)::Cint
            since = time_ns()
            while state == 1    # there's more to draw
              if time_ns() - since > 4_000_000
                unlock(LOCK); yield(); lock(LOCK)
                since = time_ns()
              end
              state = @ccall gc_safe=true $go(p::Object, pause::Object)::Cint
            end
            ccall(f(:FPDF_RenderPage_Close), Cvoid, (Object,), p)
          end
        else
          pw, ph = size(d, n)
          scale = Ref((Cfloat(wide / pw), Cfloat(0), Cfloat(0), Cfloat(tall / ph), Cfloat(-x), Cfloat(-y)))
          clip = Ref((Cfloat(0), Cfloat(0), Cfloat(w), Cfloat(h)))
          render = f(:FPDF_RenderPageBitmapWithMatrix)
          @ccall gc_safe=true $render(paper::Object, p::Object, scale::Ref{NTuple{6,Cfloat}}, clip::Ref{NTuple{4,Cfloat}}, flags::Cint)::Cvoid
        end
      finally
        ccall(f(:FPDFBitmap_Destroy), Cvoid, (Object,), paper)
      end
    end
  finally
    patient && ccall(f(:FPDF_ClosePage), Cvoid, (Object,), p)
  end
  clear && premultiply!(out, Int(w) * Int(h))
  true
end

"The library gives colours that aren't multiplied by how solid they are. Skia's pictures have them multiplied."
premultiply!(out::Vector{UInt32}, n::Int) = begin
  @inbounds for i in 1:n
    c = out[i]
    a = c >> 24
    (a == 0xff || c == 0) && continue
    m(s) = (v = ((c >> s) & 0xff) * a + 0x80; ((v + (v >> 8)) >> 8) << s)
    out[i] = (a << 24) | m(16) | m(8) | m(0)
  end
  out
end

"""
Draw a part of page `n` of the PDF file at `path` into `out`, `k` pixels to the
point. The part starts `x` pixels from the left of the page and `y` from its
top, and is `w` by `h` pixels.
"""
draw_part!(out::Vector{UInt32}, path::AbstractString, n::Integer, k::Real, x::Real, y::Real, w::Integer, h::Integer)::Bool = lock(LOCK) do
  d = doc(path)
  room = d === nothing ? nothing : size(d, n)
  room === nothing ? false : draw!(out, d, n, room[1] * k, room[2] * k, x, y, w, h)
end

"The whole of page `n` of the PDF file at `path`, `wide` pixels wide: its pixels, and how wide and tall they are. It's nothing when the page can't be drawn."
draw(path::AbstractString, n::Integer, wide::Integer; clear::Bool=false, patient::Bool=false) = lock(LOCK) do
  d = doc(path)
  room = d === nothing ? nothing : size(d, n)
  (room === nothing || wide <= 0) && return nothing
  tall = max(1, round(Int, wide * room[2] / room[1]))
  out = Vector{UInt32}(undef, Int(wide) * tall)
  keep(() -> draw!(out, d, n, wide, tall, 0, 0, wide, tall; clear, patient), d) ? (out, Int(wide), tall) : nothing
end

# --- the lines of a page ---------------------------------------------------------------

const MOST_LINES = 1_500_000   # a page with more lines than this gives its first ones
const CURVE_PIECES = 8         # the straight lines that stand for a curve
const TEXT, PATH, PICTURE, FORM = 1, 2, 3, 5        # kinds of the parts of a page

"`m`, then `n`"
times(m::Place, n::Place) = (m[1] * n[1] + m[2] * n[3], m[1] * n[2] + m[2] * n[4], m[3] * n[1] + m[4] * n[3], m[3] * n[2] + m[4] * n[4],
                               m[5] * n[1] + m[6] * n[3] + n[5], m[5] * n[2] + m[6] * n[4] + n[6])
through(m::Place, x, y) = (x * m[1] + y * m[3] + m[5], x * m[2] + y * m[4] + m[6])

"How the part `o` of a page is moved, turned and scaled"
place(o::Object) = begin
  m = Ref(ntuple(_ -> Cfloat(0), 6))
  ccall(f(:FPDFPageObj_GetMatrix), Cint, (Object, Ref{NTuple{6,Cfloat}}), o, m) != 0 ? Float64.(m[]) : (1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
end

"How a point of page `p` gets to where the page shows it, measured in points from its top left"
upright(p::Object) = begin
  l, b, r, t = shown_box(p)
  turn = turned(p)
  turn == 0 ? (1.0, 0.0, 0.0, -1.0, -l, t) :
  turn == 90 ? (0.0, 1.0, 1.0, 0.0, -b, -l) :
  turn == 180 ? (-1.0, 0.0, 0.0, 1.0, r, -b) :
  (0.0, -1.0, -1.0, 0.0, t, r)
end

"The functions that the lines of a path are read with, looked up once for a page's million calls"
struct PathReader
  segments::Object; segment::Object; kind::Object; point::Object; closes::Object; drawn::Object
end
PathReader() = PathReader(f.((:FPDFPath_CountSegments, :FPDFPath_GetPathSegment, :FPDFPathSegment_GetType, :FPDFPathSegment_GetPoint,
                              :FPDFPathSegment_GetClose, :FPDFPath_GetDrawMode))...)

"Add the lines of the path `o` to `lines`, and which of their ends are corners to `ends`"
path_lines!(lines::Vector{Line}, ends::Vector{UInt8}, r::PathReader, o::Object, m::Place) = begin
  fill, stroke = Ref(Cint(0)), Ref(Cint(0))
  ccall(r.drawn, Cint, (Object, Ref{Cint}, Ref{Cint}), o, fill, stroke)
  # A path that isn't painted only says where the next things may show
  (fill[] == 0 && stroke[] == 0) && return
  start = at = (0.0, 0.0)
  a = b = at          # the two points that pull a curve
  bend = 0
  x, y = Ref(Cfloat(0)), Ref(Cfloat(0))
  for i in 0:ccall(r.segments, Cint, (Object,), o) - 1
    s = ccall(r.segment, Object, (Object, Cint), o, i)
    ccall(r.point, Cint, (Object, Ref{Cfloat}, Ref{Cfloat}), s, x, y)
    to = through(m, Float64(x[]), Float64(y[]))
    kind = ccall(r.kind, Cint, (Object,), s)
    if kind == 2        # go there
      start = at = to
      bend = 0
    elseif kind == 1    # a curve comes as three points
      bend += 1
      if bend == 1
        a = to
      elseif bend == 2
        b = to
      else
        p = at
        for k in 1:CURVE_PIECES
          t = k / CURVE_PIECES
          u = 1 - t
          next = (u^3 * p[1] + 3u^2 * t * a[1] + 3u * t^2 * b[1] + t^3 * to[1], u^3 * p[2] + 3u^2 * t * a[2] + 3u * t^2 * b[2] + t^3 * to[2])
          push!(lines, (at..., next...))
          push!(ends, k == 1 ? 0x01 : k == CURVE_PIECES ? 0x02 : 0x00)
          at = next
        end
        bend = 0
      end
    else
      push!(lines, (at..., to...))
      push!(ends, 0x03)
      at = to
      bend = 0
    end
    if ccall(r.closes, Cint, (Object,), s) != 0 && at != start
      push!(lines, (at..., start...))
      push!(ends, 0x03)
      at = start
    end
  end
  nothing
end

"Add the lines of every part of a page, or of a drawing inside it"
parts_lines!(lines, ends, r::PathReader, kind::Object, count::Int, get, m::Place, depth::Int) = begin
  for i in 0:count-1
    length(lines) < MOST_LINES || return
    o = get(i)
    o == C_NULL && continue
    k = ccall(kind, Cint, (Object,), o)
    if k == PATH
      path_lines!(lines, ends, r, o, times(place(o), m))
    elseif k == FORM && depth < 12
      n = Int(ccall(f(:FPDFFormObj_CountObjects), Cint, (Object,), o))
      n > 0 && parts_lines!(lines, ends, r, kind, n, j -> ccall(f(:FPDFFormObj_GetObject), Object, (Object, Culong), o, j), times(place(o), m), depth + 1)
    end
  end
end

"""
The lines that page `n` of the PDF file at `path` draws, and which ends of each
are corners: 1 is its start, 2 its end and 3 both. Each is measured in points
from the top left of the page as it shows. It's nothing when there's no such page.
"""
lines(path::AbstractString, n::Integer) = lock(LOCK) do
  d = doc(path)
  p = d === nothing ? C_NULL : page(d, n)
  p == C_NULL && return nothing
  found, ends = Line[], UInt8[]
  get = f(:FPDFPage_GetObject)
  parts_lines!(found, ends, PathReader(), f(:FPDFPageObj_GetType), Int(ccall(f(:FPDFPage_CountObjects), Cint, (Object,), p)),
               i -> ccall(get, Object, (Object, Cint), p, i), upright(p), 0)
  (found, ends)
end

# --- the words of a page ---------------------------------------------------------------

"""
The letters of a page, in the order they're read. Each has its box, as left,
bottom, right and top in the page's own points, how big its type is, and which
way it's written. `\\n` ends a line.
"""
struct Words
  letters::Vector{Char}
  boxes::Vector{Box}
  sizes::Vector{Float32}
  angles::Vector{Float32}
  lines::Vector{UnitRange{Int}}     # the letters of each line, without its end
end

const NO_BOX = (0.0, 0.0, 0.0, 0.0)
blank(b::Box) = b[3] <= b[1] && b[4] <= b[2]

"Read the letters of the page `p`"
read_words(p::Object) = begin
  t = ccall(f(:FPDFText_LoadPage), Object, (Object,), p)
  out = Words(Char[], Box[], Float32[], Float32[], UnitRange{Int}[])
  t == C_NULL && return out
  letter, loose, type_size, angle = f(:FPDFText_GetUnicode), f(:FPDFText_GetLooseCharBox), f(:FPDFText_GetFontSize), f(:FPDFText_GetCharAngle)
  room = Ref(ntuple(_ -> Cfloat(0), 4))
  add(c, b, s, a) = (push!(out.letters, c); push!(out.boxes, b); push!(out.sizes, s); push!(out.angles, a))
  first = 1
  turn_line() = begin
    first <= length(out.letters) && push!(out.lines, first:length(out.letters))
    add('\n', NO_BOX, 0f0, 0f0)
    first = length(out.letters) + 1
  end
  high = UInt32(0)
  for i in 0:ccall(f(:FPDFText_CountChars), Cint, (Object,), t) - 1
    c = ccall(letter, Cuint, (Object, Cint), t, i)
    (c == 0x0d || c == 0 || c == 0xfffe || c == 0xffff) && continue
    if c == 0x0a
      turn_line()
      continue
    end
    # A letter outside the first 65,536 can come as two
    0xd800 <= c < 0xdc00 && (high = c; continue)
    0xdc00 <= c < 0xe000 && (high == 0 && continue; c = 0x10000 + ((high - 0xd800) << 10) + (c - 0xdc00))
    high = UInt32(0)
    c == 0x02 && (c = UInt32('-'))       # how the library marks a word that a line's end cut
    isvalid(Char, c) || continue
    ccall(loose, Cint, (Object, Cint, Ref{NTuple{4,Cfloat}}), t, i, room)
    l, tp, r, b = Float64.(room[])       # its boxes go left, top, right, bottom
    add(Char(c), (min(l, r), min(b, tp), max(l, r), max(b, tp)), Float32(ccall(type_size, Cdouble, (Object, Cint), t, i)),
        Float32(ccall(angle, Cfloat, (Object, Cint), t, i)))
  end
  first <= length(out.letters) && push!(out.lines, first:length(out.letters))
  ccall(f(:FPDFText_ClosePage), Cvoid, (Object,), t)
  out
end

"The letters of page `n` of the PDF file at `path`, kept until the file changes. A page that isn't there has none."
words(path::AbstractString, n::Integer)::Words = lock(LOCK) do
  d = doc(path)
  d === nothing && return Words(Char[], Box[], Float32[], Float32[], UnitRange{Int}[])
  key = (abspath(path), d.at, Int(n))
  get(TEXTS, key, nothing) === nothing || return TEXTS[key]::Words
  # A page that isn't open is opened for this only: a search goes through all of them
  open = haskey(d.pages, Int(n))
  p = open ? d.pages[Int(n)] : 1 <= n <= count(d) ? ccall(f(:FPDF_LoadPage), Object, (Object, Cint), d.handle, n - 1) : C_NULL
  p == C_NULL && return Words(Char[], Box[], Float32[], Float32[], UnitRange{Int}[])
  found = read_words(p)
  open || ccall(f(:FPDF_ClosePage), Cvoid, (Object,), p)
  while length(TEXT_ORDER) >= MOST_TEXTS
    delete!(TEXTS, popfirst!(TEXT_ORDER))
  end
  push!(TEXT_ORDER, key)
  TEXTS[key] = found
end

"All the words of a page as text"
text(w::Words) = rstrip(String(w.letters), '\n') |> String

"""
What the font of letter `i` of a page is called and its colour as 0xRRGGBB,
asked of the library. `i` counts the letters of `words`, so the letter is
found by its box.
"""
letter_looks(path::AbstractString, n::Integer, at::Vector{Int}) = lock(LOCK) do
  d = doc(path)
  p = d === nothing ? C_NULL : page(d, n)
  none = fill(("", 0x000000), length(at))
  p == C_NULL && return none
  w = words(path, n)
  t = ccall(f(:FPDFText_LoadPage), Object, (Object,), p)
  t == C_NULL && return none
  name = Vector{UInt8}(undef, 256)
  found = map(at) do i
    l, b, r, tp = w.boxes[i]
    j = ccall(f(:FPDFText_GetCharIndexAtPos), Cint, (Object, Cdouble, Cdouble, Cdouble, Cdouble), t, (l + r) / 2, (b + tp) / 2, 2.0, 2.0)
    j < 0 && return ("", 0x000000)
    flags = Ref(Cint(0))
    len = Int(ccall(f(:FPDFText_GetFontInfo), Culong, (Object, Cint, Ptr{UInt8}, Culong, Ref{Cint}), t, j, name, length(name), flags))
    font = 1 < len <= length(name) ? String(name[1:len-1]) : ""
    c = ntuple(_ -> Ref(Cuint(0)), 4)
    ok = ccall(f(:FPDFText_GetFillColor), Cint, (Object, Cint, Ref{Cuint}, Ref{Cuint}, Ref{Cuint}, Ref{Cuint}), t, j, c[1], c[2], c[3], c[4]) != 0
    (isvalid(font) ? font : "", ok ? (c[1][] << 16 | c[2][] << 8 | c[3][]) : 0x000000)
  end
  ccall(f(:FPDFText_ClosePage), Cvoid, (Object,), t)
  found
end

# --- a clean copy of a file --------------------------------------------------------------

const SAVED = Ref{Vector{UInt8}}(UInt8[])
save_block(::Object, data::Ptr{UInt8}, n::Culong)::Cint = (append!(SAVED[], unsafe_wrap(Array, data, Int(n))); Cint(1))

"""
The bytes of an open file, written again by the library with every object on
its own, nothing locked and nothing mended by hand. `pdf/objects.jl` reads it.
"""
clean_copy(d::Doc) = lock(LOCK) do
  SAVED[] = sizehint!(UInt8[], length(d.bytes) + 4096)
  to = Ref((Cint(1), @cfunction(save_block, Cint, (Object, Ptr{UInt8}, Culong))))
  ok = GC.@preserve to ccall(f(:FPDF_SaveAsCopy), Cint, (Object, Object, Culong), d.handle, Base.unsafe_convert(Object, to), 2 | 4)
  out = SAVED[]
  SAVED[] = UInt8[]
  ok != 0 ? out : UInt8[]
end

"Turn what lies on each page, such as its marks and form fields, into parts of the page itself"
flatten!(d::Doc) = lock(LOCK) do
  for n in 1:count(d)
    p = ccall(f(:FPDF_LoadPage), Object, (Object, Cint), d.handle, n - 1)
    p == C_NULL && continue
    ccall(f(:FPDFPage_Flatten), Cint, (Object, Cint), p, 0)
    ccall(f(:FPDF_ClosePage), Cvoid, (Object,), p)
  end
end

locked(d::Doc) = Int(ccall(f(:FPDF_GetSecurityHandlerRevision), Cint, (Object,), d.handle)) >= 0
