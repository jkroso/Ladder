# What `pdf/bridge.swift` does on a Mac, done by PDFium for Windows and Linux.
#
# `answer(args)` takes the same commands as that program and gives what its JSON
# would be read as, so `pdf/bridge.jl` asks either one the same way. PDFium
# reads the file, its words and its pictures. What changes in a file is changed
# in its objects (see objects.jl), so forms, links and the outline stay as they
# were unless the command is about them.

@use "./pdfium" => P
@use "./objects" => O
@use "./objects" Name Ref_ Text Stream Dict_ look follow add! number
@use "../system/words_in" finder
@use "../image/io" decode_image_file
@use "../files/whole_file" write_beside
@use "github.com/jkroso/JSON.jl" parse_json write_json
@use "github.com/jkroso/MiniFB.jl/skia" => SkiaDraw
@use "github.com/jkroso/UI.jl" skia_font
@use Skia
@use Dates: DateTime, now, UTC, Minute, @dateformat_str, format

const Rect = NTuple{4,Float64}      # left, bottom, how wide, how tall

"A test's own way to find the words in a picture, in place of the system's: `(pixels, wide, tall)` gives (words, left, top, wide, tall) in pixels for each line"
const FIND_WORDS = Ref{Any}(nothing)
"What finds the words in a picture for `ocr`, or nothing when this system can't"
word_finder() = FIND_WORDS[] === nothing ? finder() : FIND_WORDS[]

fail(words) = error("error: " * words)

# --- commands -------------------------------------------------------------------------

"The plain words of a command and its settings, as `bridge.swift` reads them"
split_args(args, settings=("--password", "--pages", "--dpi", "--quality")) = begin
  plain, set = String[], Dict{String,String}()
  i, over = 1, false
  while i <= length(args)
    a = args[i]
    if !over && a == "--"
      over = true
    elseif !over && a in settings
      i < length(args) || fail("Missing value for flag $a")
      set[a] = args[i += 1]
    else
      push!(plain, a)
    end
    i += 1
  end
  plain, set
end

"Do the command that `args` are, and give its answer"
answer(args::Vector{String}) = begin
  P.available() || fail("The PDF engine is missing from this copy of Ladder")
  isempty(args) && fail("Missing subcommand")
  plain, set = split_args(args[2:end])
  word = get(set, "--password", "")
  c = args[1]
  c == "inspect" ? inspect(plain[1], word) :
  c == "text" ? page_text(plain[1], parse(Int, plain[2]), word) :
  c == "search" ? search(plain[1], plain[2], word) :
  c == "select" ? select(plain[1], parse(Int, plain[2]), parse.(Float64, plain[3:6]), word) :
  c == "save" ? save(plain[1], plain[2], orders(plain[3]), word) :
  c == "flatten" ? flatten(plain[1], plain[2], word) :
  c == "extract" ? extract(plain[1], plain[2], plain[3], word) :
  c == "ocr" ? ocr(plain[1], plain[2], get(set, "--pages", ""), word) :
  c == "compress" ? compress(plain[1], plain[2], parse(Float64, get(set, "--dpi", "150")), parse(Float64, get(set, "--quality", "0.72")), word) :
  c == "redact-fallback" ? redact(plain[1], plain[2], orders(plain[3]), word) :
  c == "edit-text-fallback" ? edit_text(plain[1], plain[2], orders(plain[3]), word) :
  c == "make-fixture" ? make_form(plain[1]) :
  c == "make-scanned-fixture" ? make_scan(plain[1]) :
  fail("Unknown subcommand: $c")
end

orders(path) = isfile(path) ? parse_json(read(path, String)) : fail("File not found: $path")

"""
Is the open file `d` of `path` one that `password` opens? It can be open with
another one: the drawing of the pages has the password that was given before.
"""
opens(d, path, password) = begin
  (!P.locked(d) || P.password(path) == password) && return true
  again = P.load(d.bytes, password)
  again === nothing && return false
  P.close!(again)
  P.password!(path, password)
  true
end

"The open file at `path`. It's nothing when it's locked and `maybe` says that's fine."
open_file(path, password; maybe=false) = begin
  isfile(path) || fail("File not found: $path")
  why = Ref(0)
  d = P.doc(path, password; why)
  d !== nothing && opens(d, path, password) && return d
  d !== nothing || why[] == P.WRONG_PASSWORD || fail("Could not load PDF: $path")
  maybe ? nothing : fail("PDF is password-protected and could not be unlocked: $path")
end

"The objects of the open file `d`"
objects(d) = (bytes = P.clean_copy(d); isempty(bytes) ? fail("The PDF engine couldn't read this file") : O.read_file(bytes))

# --- pages as objects --------------------------------------------------------------------

const PASSED_DOWN = ("Resources", "MediaBox", "CropBox", "Rotate")

"""
Every page of the file, in order. What a page takes from the groups that it's
in is put on the page itself. A page that's listed twice is two pages, as it is
when it shows, so what changes on one of them stays off the other.
"""
page_list(file) = begin
  out, seen, twice = Ref_[], Set{Int}(), false
  walk(ref, given) = begin
    d = follow(file, ref)
    d isa Dict_ || return
    kids = look(file, d, "Kids")
    again = ref isa Ref_ && ref.n in seen
    ref isa Ref_ && push!(seen, ref.n)
    if kids isa Vector
      again && return          # a group that's in itself
      given = merge(given, Dict_(k => d[k] for k in PASSED_DOWN if haskey(d, k)))
      foreach(k -> walk(k, given), kids)
    elseif again
      push!(out, twin!(file, ref))
      twice = true
    else
      merge!(d, merge(given, Dict_(k => d[k] for k in PASSED_DOWN if haskey(d, k))))
      push!(out, ref isa Ref_ ? ref : add!(file, d))
    end
  end
  walk(get(O.root(file), "Pages", nothing), Dict_())
  twice && set_pages!(file, out)
  out
end

"Stop when the library shows other pages of the open file `d` than `pages`, so that nothing is done to the wrong page"
same_pages(d, pages) = begin
  n, most = length(pages), P.count(d)
  # A file can say that it has more pages than there are
  n == most || (n < most && P.page(d, n + 1) == C_NULL) || fail("This PDF file lists its pages in a way that Ladder can't follow, so it stays as it was")
  nothing
end

"Make `pages` the pages of the file"
set_pages!(file, pages::Vector{Ref_}) = begin
  root = O.root(file)
  group = Dict_("Type" => Name("Pages"), "Kids" => Any[pages...], "Count" => length(pages))
  ref = get(root, "Pages", nothing)
  ref isa Ref_ ? (file.objects[ref.n] = group) : (ref = root["Pages"] = add!(file, group))
  foreach(p -> follow(file, p)["Parent"] = ref, pages)
  nothing
end

numbers(file, x, n) = (v = follow(file, x); v isa Vector && length(v) >= n ? Float64[(y = follow(file, y); y isa Real ? y : 0.0) for y in v[1:n]] : nothing)
"A box of the file, as left, bottom, wide and tall"
rect(file, x)::Union{Rect,Nothing} = (v = numbers(file, x, 4); v === nothing ? nothing : (min(v[1], v[3]), min(v[2], v[4]), abs(v[3] - v[1]), abs(v[4] - v[2])))
corners(r) = Any[r[1], r[2], r[1] + r[3], r[2] + r[4]]
meets(a::Rect, b::Rect) = a[1] < b[1] + b[3] && b[1] < a[1] + a[3] && a[2] < b[2] + b[4] && b[2] < a[2] + a[4]
grown(r::Rect, by) = (r[1] - by, r[2] - by, r[3] + 2by, r[4] + 2by)
around(a::Rect, b::Rect)::Rect = (l = min(a[1], b[1]); m = min(a[2], b[2]); (l, m, max(a[1] + a[3], b[1] + b[3]) - l, max(a[2] + a[4], b[2] + b[4]) - m))

paper_box(file, page)::Rect = something(rect(file, get(page, "MediaBox", nothing)), (0.0, 0.0, 612.0, 792.0))
"The box of the page that shows"
shown_box(file, page)::Rect = begin
  m = paper_box(file, page)
  c = rect(file, get(page, "CropBox", nothing))
  (c === nothing || !meets(c, m)) && return m
  l, b = max(c[1], m[1]), max(c[2], m[2])
  (l, b, min(c[1] + c[3], m[1] + m[3]) - l, min(c[2] + c[4], m[2] + m[4]) - b)
end
quarter(deg) = 90 * mod(round(Int, deg / 90), 4)
turned(file, page) = (r = look(file, page, "Rotate"); r isa Real ? quarter(r) : 0)
"How wide and tall the page shows"
shown_size(file, page) = (b = shown_box(file, page); turned(file, page) % 180 == 0 ? (b[3], b[4]) : (b[4], b[3]))

"How a point of the page gets to where it shows, measured from the bottom left of the shown page"
to_shown(file, page)::P.Place = begin
  l, b, w, h = shown_box(file, page)
  t = turned(file, page)
  t == 0 ? (1.0, 0.0, 0.0, 1.0, -l, -b) :
  t == 90 ? (0.0, -1.0, 1.0, 0.0, -b, l + w) :
  t == 180 ? (-1.0, 0.0, 0.0, -1.0, l + w, b + h) :
  (0.0, 1.0, -1.0, 0.0, b + h, -l)
end
back(m::P.Place)::P.Place = begin
  a, b, c, d, e, f = m
  k = a * d - b * c
  (d / k, -b / k, -c / k, a / k, (c * f - d * e) / k, (b * e - a * f) / k)
end
"The box that `r` is after `m`"
through(m::P.Place, r::Rect)::Rect = begin
  x1, y1 = P.through(m, r[1], r[2])
  x2, y2 = P.through(m, r[1] + r[3], r[2] + r[4])
  (min(x1, x2), min(y1, y2), abs(x2 - x1), abs(y2 - y1))
end

"The marks, links and fields that lie on a page: pointers to them, or the dictionaries themselves"
notes(file, page) = (a = look(file, page, "Annots"); a isa Vector ? Any[x for x in a if follow(file, x) isa Dict_] : Any[])
set_notes!(page, list) = (isempty(list) ? delete!(page, "Annots") : (page["Annots"] = list); nothing)
kind_of(file, d) = (s = look(file, d, "Subtype"); s isa Name ? s.text : "")

# --- reading colours, dates and JSON --------------------------------------------------------

two(x) = string(round(Int, clamp(x, 0, 1) * 255); base=16, pad=2)
"The colour of some numbers, as #rrggbb"
colour(v::Vector{Float64}) =
  length(v) == 1 ? "#" * two(v[1])^3 :
  length(v) == 3 ? "#" * join(two.(v)) :
  length(v) == 4 ? "#" * join(two.((1 .- v[1:3]) .* (1 - v[4]))) : ""
colour_at(file, d, key) = (v = look(file, d, key); v isa Vector ? colour(Float64[(y = follow(file, y); y isa Real ? y : 0.0) for y in v]) : "")

"`#rrggbb` as three numbers from 0 to 1, or nothing. A colour with eight digits has how solid it is last."
rgb(hex::AbstractString) = begin
  s = lstrip(strip(hex), '#')
  length(s) == 3 && (s = join(c^2 for c in s))
  n = length(s) in (6, 8) ? tryparse(UInt32, s; base=16) : nothing
  n === nothing && return nothing
  length(s) == 8 && (n >>= 8)
  ((n >> 16 & 0xff) / 255, (n >> 8 & 0xff) / 255, (n & 0xff) / 255)
end

"A PDF file's date, as the ISO writes one"
iso_date(s) = begin
  m = match(r"^(?:D:)?(\d{4})(\d\d)?(\d\d)?(\d\d)?(\d\d)?(\d\d)?(?:([Zz+-])(?:(\d\d)'?(\d\d)?)?)?", s)
  m === nothing && return ""
  g(i, other) = m[i] === nothing ? other : parse(Int, m[i])
  t = try DateTime(g(1, 2000), g(2, 1), g(3, 1), g(4, 0), g(5, 0), g(6, 0)) catch; return "" end
  away = m[7] in ("+", "-") ? g(8, 0) * 60 + g(9, 0) : 0
  format(t - Minute(m[7] == "-" ? -away : away), dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"
end
"An ISO date, as a PDF file writes one. Anything else stays as it is."
pdf_date(s) = begin
  m = match(r"^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|[+-]\d\d:?\d\d)?$", s)
  m === nothing && return s
  z = m[7] === nothing || m[7] == "Z" ? "Z" : (d = replace(m[7], ':' => ""); d[1:3] * "'" * d[4:5] * "'")
  "D:" * join(m[i] for i in 1:6) * z
end

str(d, key, other="") = (v = get(d, key, nothing); v isa AbstractString ? String(v) : other)
num(d, key, other=0.0) = (v = get(d, key, nothing); v isa Real && !(v isa Bool) ? Float64(v) : other)
yes(d, key) = get(d, key, false) === true
list(d, key) = (v = get(d, key, nothing); v isa AbstractVector ? v : Any[])
floats(v) = Float64[x isa Real ? x : 0.0 for x in v]
box_of(v)::Union{Rect,Nothing} = v isa AbstractVector && length(v) == 4 ? Tuple(floats(v)) : nothing
"The same box with its sides the right way round"
upright(r::Rect)::Rect = (min(r[1], r[1] + r[3]), min(r[2], r[2] + r[4]), abs(r[3]), abs(r[4]))

# --- form fields ------------------------------------------------------------------------------

"What the field `w` has under `key`, or what the field that it's a part of has"
passed(file, w, key) = begin
  for _ in 1:32
    w isa Dict_ || return nothing
    v = follow(file, get(w, key, nothing))
    v === nothing || return v
    w = follow(file, get(w, "Parent", nothing))
  end
end
"The part of the form that holds a field's value: the one with its name"
holder(file, w::Dict_) = begin
  for _ in 1:32
    haskey(w, "T") && return w
    up = follow(file, get(w, "Parent", nothing))
    up isa Dict_ || return w
    w = up
  end
  w
end
field_name(file, w) = begin
  names = String[]
  for _ in 1:32
    w isa Dict_ || break
    t = follow(file, get(w, "T", nothing))
    t isa Text && pushfirst!(names, O.words(t))
    w = follow(file, get(w, "Parent", nothing))
  end
  join(names, '.')
end
field_bits(file, w) = (n = passed(file, w, "Ff"); n isa Int ? n : 0)
bit(n, i) = n >> (i - 1) & 1 == 1
field_kind(file, w) = begin
  t = passed(file, w, "FT")
  t = t isa Name ? t.text : ""
  bits = field_bits(file, w)
  t == "Ch" ? "choice" : t == "Sig" ? "signature" : t == "Btn" ? (bit(bits, 17) ? "button" : bit(bits, 16) ? "radio" : "checkbox") : "text"
end
"What a tick box or a radio button is called when it's on"
on_state(file, w) = begin
  shapes = look(file, w, "AP", "N")
  if shapes isa Dict_
    for k in sort!(collect(keys(shapes)))
      k == "Off" || isempty(k) || return k
    end
  end
  own = look(file, w, "Opt")
  own isa Vector && length(own) == 1 && (t = O.words(follow(file, own[1])); isempty(t) || t == "Off" || return t)
  s = look(file, w, "AS")
  s isa Name && s.text != "Off" ? s.text : "Yes"
end
is_on(file, w) = begin
  s = look(file, w, "AS")
  s isa Name && return s.text != "Off"
  v = passed(file, w, "V")
  v isa Name && v.text != "Off" && v.text == on_state(file, w)
end
"The font and the colour of a field's text: the name of the font, its size and the colour"
text_looks(file, w) = begin
  da = passed(file, w, "DA")
  da === nothing && (da = look(file, O.root(file), "AcroForm", "DA"))
  s = da isa Text ? O.words(da) : ""
  m = match(r"/(\S+)\s+([\d.]+)\s+Tf", s)
  c = match(r"((?:[\d.]+\s+){1,4})(g|rg|k)\b", s)
  shown = c === nothing ? "#000000" : colour(something.(tryparse.(Float64, split(c[1])), 0.0))
  size = m === nothing ? 0.0 : something(tryparse(Float64, m[2]), 0.0)
  (m === nothing ? "Helv" : String(m[1]), size, isempty(shown) ? "#000000" : shown)
end

"The choices of a field: what each shows, and what the file keeps for it"
choices(file, w) = begin
  v = passed(file, w, "Opt")
  v isa Vector || return Tuple{String,String}[]
  map(v) do o
    o = follow(file, o)
    o isa Vector && length(o) >= 2 ? (O.words(follow(file, o[2])), O.words(follow(file, o[1]))) : (O.words(o), O.words(o))
  end
end

field(file, w::Dict_, page::Int, i::Int) = begin
  kind = field_kind(file, w)
  name = field_name(file, w)
  said(key) = (v = look(file, w, key); v isa Text ? O.words(v) : "")
  nm, contents = said("NM"), said("Contents")
  button = kind in ("checkbox", "radio")
  on = button ? on_state(file, w) : "Yes"
  checked = button && is_on(file, w)
  v = passed(file, w, "V")
  v isa Vector && !isempty(v) && (v = follow(file, v[1]))
  value = button ? (kind == "radio" && checked ? on : "") : O.words(v)
  options = choices(file, w)
  if kind == "choice"
    j = findfirst(o -> o[2] == value, options)
    j === nothing || (value = options[j][1])
  end
  kind == "signature" && isempty(value) && (value = contents)
  tip = passed(file, w, "TU")
  # The caption of a tick box is the shape of its tick
  caption = button ? "" : O.words(look(file, w, "MK", "CA"))
  label = something(findfirst(!isempty, [O.words(tip), caption, contents]), 0)
  bits = field_bits(file, w)
  long, q = passed(file, w, "MaxLen"), passed(file, w, "Q")
  Dict{String,Any}("id" => isempty(nm) ? "f_$(page)_$i" : nm, "name" => name, "label" => label == 0 ? name : [O.words(tip), caption, contents][label],
    "kind" => kind, "page" => page, "rect" => Any[something(rect(file, get(w, "Rect", nothing)), (0.0, 0.0, 0.0, 0.0))...],
    "value" => value, "checked" => checked, "on_state" => on, "options" => Any[first(o) for o in options],
    "multiline" => kind == "text" && bit(bits, 13), "comb" => kind == "text" && bit(bits, 25), "max_len" => long isa Int ? long : 0,
    "font_size" => text_looks(file, w)[2], "align" => q == 1 ? "center" : q == 2 ? "right" : "left", "read_only" => bit(bits, 1))
end

# --- marks and notes ------------------------------------------------------------------------------

const OURS = ("Highlight", "Underline", "StrikeOut", "FreeText", "Text", "Ink", "Line", "Square", "Circle", "Stamp", "Redact")
const KINDS = Dict("Highlight" => "highlight", "Underline" => "underline", "StrikeOut" => "strikeout", "FreeText" => "freetext", "Text" => "note",
                   "Ink" => "ink", "Square" => "rect", "Circle" => "oval", "Stamp" => "stamp", "Redact" => "redact")

"What Ladder kept in a mark of its own, so that it comes back as it was"
kept(file, d) = begin
  t = look(file, d, "LadderMeta")
  t isa Text || return nothing
  v = try parse_json(O.words(t)) catch; nothing end
  v isa AbstractDict ? v : nothing
end
"Is this a mark that Ladder can change, and not a link or a field?"
ours(file, d) = (k = kind_of(file, d); !(k in ("Widget", "Popup", "Link", "")) && (k in OURS || kept(file, d) !== nothing))

note(file, d::Dict_, page::Int, i::Int) = begin
  sub = kind_of(file, d)
  sub in ("Widget", "Popup", "Link", "") && return nothing
  meta = something(kept(file, d), Dict{String,Any}())
  r = something(rect(file, get(d, "Rect", nothing)), (0.0, 0.0, 0.0, 0.0))
  kind = str(meta, "kind")
  if isempty(kind)
    ends = look(file, d, "LE")
    arrow = ends isa Vector && any(e -> (e = follow(file, e); e isa Name && e.text in ("ClosedArrow", "OpenArrow")), ends)
    kind = sub == "Line" ? (arrow ? "arrow" : "line") : get(KINDS, sub, "")
    isempty(kind) && return nothing
  end
  said(key) = (v = look(file, d, key); v isa Text ? O.words(v) : "")
  own(key, other) = (v = get(meta, key, nothing); v isa AbstractString && !isempty(v) ? String(v) : other)
  quads = Any[]
  q = look(file, d, "QuadPoints")
  if q isa Vector
    v = floats(follow.(Ref(file), q))
    for j in 1:8:length(v)-7
      xs, ys = v[j:2:j+7], v[j+1:2:j+7]
      push!(quads, Any[minimum(xs), minimum(ys), maximum(xs) - minimum(xs), maximum(ys) - minimum(ys)])
    end
  end
  isempty(list(meta, "quads")) || (quads = meta["quads"])
  strokes = Any[]
  ink = look(file, d, "InkList")
  if ink isa Vector
    for s in ink
      v = follow(file, s)
      v isa Vector || continue
      v = floats(follow.(Ref(file), v))
      push!(strokes, Any[Any[v[j], v[j+1]] for j in 1:2:length(v)-1])
    end
  end
  isempty(list(meta, "strokes")) || (strokes = meta["strokes"])
  ends = list(meta, "line_points")
  length(ends) == 4 || (ends = something(numbers(file, get(d, "L", nothing), 4), [0.0, 0.0, 0.0, 0.0]))
  free = kind == "freetext"
  looks = text_looks(file, d)
  c = free ? looks[3] : colour_at(file, d, "C")
  isempty(c) && (c = free ? "#000000" : "#ffeb3b")
  fill = free ? colour_at(file, d, "C") : colour_at(file, d, "IC")
  get(meta, "fill_color", nothing) isa AbstractString && (fill = meta["fill_color"])
  wide = look(file, d, "BS", "W")
  if !(wide isa Real)
    b = look(file, d, "Border")
    wide = b isa Vector && length(b) >= 3 && follow(file, b[3]) isa Real ? follow(file, b[3]) : 2.0
  end
  ca, align = look(file, d, "CA"), look(file, d, "Q")
  name = look(file, d, "Name")
  kept_text(key, other) = (v = get(meta, key, nothing); v isa AbstractString ? String(v) : other)
  nm = said("NM")
  Dict{String,Any}("id" => own("id", isempty(nm) ? "a_$(page)_$i" : nm), "kind" => kind, "page" => page, "rect" => Any[r...], "quads" => quads,
    "text" => kept_text("text", said("Contents")), "color" => own("color", c), "fill_color" => fill,
    "stroke_width" => num(meta, "stroke_width", Float64(wide)), "opacity" => num(meta, "opacity", ca isa Real ? Float64(ca) : 1.0),
    "font_name" => own("font_name", free && looks[1] != "Helv" ? looks[1] : "Helvetica"),
    "font_size" => num(meta, "font_size", free && looks[2] > 0 ? looks[2] : 12.0),
    "align" => own("align", align == 1 ? "center" : align == 2 ? "right" : "left"), "strokes" => strokes, "line_points" => Any[ends...],
    "stamp_label" => kept_text("stamp_label", sub == "Stamp" && name isa Name ? name.text : ""), "image_path" => str(meta, "image_path"),
    "author" => own("author", said("T")), "created" => kept_text("created", iso_date(said("CreationDate"))), "modified" => own("modified", iso_date(said("M"))))
end

# --- the outline -----------------------------------------------------------------------------------

"Where a name that a link or the outline uses is"
named_place(file, name::String) = begin
  old = look(file, O.root(file), "Dests")
  old isa Dict_ && haskey(old, name) && return follow(file, old[name])
  seen = Set{Int}()
  walk(ref, depth) = begin
    ref isa Ref_ && (ref.n in seen && return nothing; push!(seen, ref.n))
    node = follow(file, ref)
    node isa Dict_ && depth < 32 || return nothing
    names = look(file, node, "Names")
    if names isa Vector
      for i in 1:2:length(names)-1
        O.words(follow(file, names[i])) == name && return follow(file, names[i+1])
      end
    end
    kids = look(file, node, "Kids")
    kids isa Vector || return nothing
    for k in kids
      found = walk(k, depth + 1)
      found === nothing || return found
    end
  end
  walk(look(file, O.root(file), "Names", "Dests"), 0)
end
"The page that an entry of the outline goes to, as its list: a page and where on it. It's nothing when it goes to none."
goes_to(file, d) = begin
  to = look(file, d, "Dest")
  if to === nothing && (s = look(file, d, "A", "S"); s isa Name && s.text == "GoTo")
    to = look(file, d, "A", "D")
  end
  to isa Union{Name,Text} && (to = named_place(file, O.words(to)))
  to isa Dict_ && (to = look(file, to, "D"))
  to isa Vector && !isempty(to) ? to : nothing
end
"Each entry under `d` of the outline that isn't in `seen` yet. An entry can point back to one that it's in."
entries(file, d, seen::Set{Int}) = begin
  out = Ref_[]
  next = d isa Dict_ ? get(d, "First", nothing) : nothing
  while next isa Ref_ && !(next.n in seen)
    push!(seen, next.n)
    push!(out, next)
    e = follow(file, next)
    next = e isa Dict_ ? get(e, "Next", nothing) : nothing
  end
  out
end
outline(file, d, at::Dict{Int,Int}, depth=0, seen=Set{Int}())::Vector{Any} = map(filter(r -> follow(file, r) isa Dict_, entries(file, d, seen))) do r
  e = follow(file, r)
  to = goes_to(file, e)
  page = to === nothing ? 1 : to[1] isa Ref_ ? get(at, to[1].n, 1) : to[1] isa Int ? to[1] + 1 : 1
  Dict{String,Any}("title" => O.words(look(file, e, "Title")), "page" => page, "children" => depth < 32 ? outline(file, e, at, depth + 1, seen) : Any[])
end

"Take out the entries of the outline that go to a page which isn't in the file now. One with entries of its own that stay keeps them."
prune_outline!(file, pages::Vector{Ref_}) = begin
  top = look(file, O.root(file), "Outlines")
  top isa Dict_ || return
  there, seen = Set(p.n for p in pages), Set{Int}()
  prune(d, ref, depth) = begin
    stay = Ref_[]
    for r in entries(file, d, seen)
      e = follow(file, r)
      e isa Dict_ || continue
      inner = depth < 32 ? prune(e, r, depth + 1) : 0
      to = goes_to(file, e)
      if to !== nothing && to[1] isa Ref_ && !(to[1].n in there)
        inner == 0 && continue
        delete!(e, "Dest"); delete!(e, "A")
      end
      push!(stay, r)
    end
    foreach(k -> delete!(d, k), ("First", "Last", "Count"))
    isempty(stay) && return 0
    d["First"], d["Last"], d["Count"] = first(stay), last(stay), length(stay)
    for (i, r) in enumerate(stay)
      e = follow(file, r)
      e["Parent"] = ref
      i > 1 ? (e["Prev"] = stay[i-1]) : delete!(e, "Prev")
      i < length(stay) ? (e["Next"] = stay[i+1]) : delete!(e, "Next")
    end
    length(stay)
  end
  prune(top, O.root(file)["Outlines"], 0) == 0 && delete!(O.root(file), "Outlines")
  nothing
end

# --- what's in a file ----------------------------------------------------------------------------

about(file, key) = O.words(look(file, file.info, key))

inspect(path, password) = lock(P.LOCK) do
  d = open_file(path, password; maybe=true)
  d === nothing && return Dict{String,Any}("title" => "", "author" => "", "encrypted" => true, "locked" => true,
    "pages" => Any[], "fields" => Any[], "annotations" => Any[], "outline" => Any[], "page_texts" => Any[])
  file = objects(d)
  refs = page_list(file)
  pages, fields, marks = Any[], Any[], Any[]
  for (n, r) in enumerate(refs)
    page = follow(file, r)
    c = shown_box(file, page)
    push!(pages, Dict{String,Any}("index" => n, "width" => c[3], "height" => c[4], "rotation" => turned(file, page),
                                  "crop_box" => Any[c...], "media_box" => Any[paper_box(file, page)...]))
    i = j = 0
    for a in notes(file, page)
      a = follow(file, a)
      if kind_of(file, a) == "Widget"
        push!(fields, field(file, a, n, i += 1))
      else
        made = note(file, a, n, j += 1)
        made === nothing || push!(marks, made)
      end
    end
  end
  at = Dict(r.n => n for (n, r) in enumerate(refs))
  Dict{String,Any}("title" => about(file, "Title"), "author" => about(file, "Author"), "encrypted" => P.locked(d), "locked" => false,
    "pages" => pages, "fields" => fields, "annotations" => marks, "outline" => outline(file, look(file, O.root(file), "Outlines"), at),
    "page_texts" => Any[P.text(P.words(path, n)) for n in 1:length(refs)])
end

# --- words -----------------------------------------------------------------------------------------

"Which way the letter `i` is written: along the line, and up from it"
way(w::P.Words, i) = begin
  s, c = sincos(Float64(w.angles[i]))
  ((c, s), (-s, c))
end

"A few letters in a row of a line, and the box round them"
letters_box(w::P.Words, run) = begin
  found = nothing
  for i in run
    b = w.boxes[i]
    P.blank(b) && continue
    r = (b[1], b[2], b[3] - b[1], b[4] - b[2])
    found = found === nothing ? r : around(found, r)
  end
  found
end

"The runs of a line that belong together: two words with a wide gap between them are two runs, as in a table"
runs(w::P.Words, line) = begin
  out = UnitRange{Int}[]
  from, last_i = first(line), 0
  for i in line
    (P.blank(w.boxes[i]) || isspace(w.letters[i])) && continue
    if last_i != 0
      along, _ = way(w, i)
      a, b = w.boxes[last_i], w.boxes[i]
      gap = abs(along[1]) > abs(along[2]) ? max(b[1] - a[3], a[1] - b[3]) : max(b[2] - a[4], a[2] - b[4])
      if gap > 2.5 * max(w.sizes[i], 4)
        push!(out, from:last_i)
        from = i
      end
    end
    last_i = i
  end
  last_i == 0 || push!(out, from:last_i)
  out
end
said(w::P.Words, run) = strip(String(w.letters[run]))

page_text(path, n, password) = lock(P.LOCK) do
  d = open_file(path, password)
  1 <= n <= P.count(d) || fail("Page index $n out of range (1..$(P.count(d)))")
  w = P.words(path, n)
  found = [r for line in w.lines for r in runs(w, line) if !isempty(said(w, r)) && letters_box(w, r) !== nothing]
  first_letter(r) = something(findfirst(i -> !isspace(w.letters[i]) && !P.blank(w.boxes[i]), r), 1) + first(r) - 1
  looks = P.letter_looks(path, n, first_letter.(found))
  Dict{String,Any}("text" => P.text(w), "spans" => Any[Dict{String,Any}("page" => n, "rect" => Any[letters_box(w, r)...], "text" => said(w, r),
    "font_name" => font, "font_size" => type_size(w, first_letter(r)), "color" => "#" * string(c; base=16, pad=6)) for (r, (font, c)) in zip(found, looks)])
end
"How big a letter's type shows. A file can write type of size 1 and then scale it up, so the letter's box has a say."
type_size(w::P.Words, i) = begin
  s = Float64(w.sizes[i])
  b = w.boxes[i]
  tall = abs(way(w, i)[1][1]) > 0.7 ? b[4] - b[2] : b[3] - b[1]
  tall <= 0 ? max(s, 1.0) : s <= 0 || tall > 2.2s || tall < 0.5s ? round(tall / 1.15; digits=2) : round(s; digits=2)
end

"The boxes of some letters, one for each line that they're on"
line_boxes(w::P.Words, run) = Any[Any[b...] for line in w.lines for b in (letters_box(w, intersect(line, run)),) if b !== nothing && b[3] > 0 && b[4] > 0]

"The letter in lower case, for a search that doesn't mind which it is"
plain_letter(c::Char) = isspace(c) || c == '\u00a0' ? ' ' : c in ('‘', '’') ? '\'' : c in ('“', '”') ? '"' : lowercase(c)

search(path, query, password) = lock(P.LOCK) do
  d = open_file(path, password)
  look_for = [plain_letter(c) for c in query]
  hits = Any[]
  isempty(look_for) && return hits
  for n in 1:P.count(d)
    w = P.words(path, n)
    page = [plain_letter(c) for c in w.letters]
    at = 1
    while (found = findnext(look_for, page, at)) !== nothing
      boxes = line_boxes(w, found)
      if !isempty(boxes)
        from, to = max(1, first(found) - 30), min(length(w.letters), last(found) + 30)
        push!(hits, Dict{String,Any}("page" => n, "quads" => boxes, "snippet" => strip(replace(String(w.letters[from:to]), '\n' => ' '))))
      end
      at = last(found) + 1
    end
    # Let the window draw between two pages of a long file
    unlock(P.LOCK); yield(); lock(P.LOCK)
  end
  hits
end
Base.findnext(what::Vector{Char}, where::Vector{Char}, at::Int) = begin
  m = length(what)
  @inbounds for i in at:length(where)-m+1
    j = 1
    while j <= m && where[i+j-1] == what[j]; j += 1; end
    j > m && return i:i+m-1
  end
  nothing
end

"Where the point `p` is among the letters of a page: how many letters are before it"
place_of(w::P.Words, p) = begin
  best, found = Inf, 0
  for line in w.lines
    box = letters_box(w, line)
    box === nothing && continue
    i = something(findfirst(i -> !P.blank(w.boxes[i]), line), 1) + first(line) - 1
    along, up = way(w, i)
    # How far the point is from the line, which counts more than how far it is along it
    side(v) = (v[1] * p[1] + v[2] * p[2], minmax(v[1] * box[1] + v[2] * box[2], v[1] * (box[1] + box[3]) + v[2] * (box[2] + box[4]))...)
    off((x, lo, hi)) = max(lo - x, x - hi, 0.0)
    far = off(side(up)) * 1000 + off(side(along))
    far < best || continue
    best = far
    x = side(along)[1]
    found = first(line) - 1
    for j in line
      b = w.boxes[j]
      P.blank(b) && continue
      middle = along[1] * (b[1] + b[3]) / 2 + along[2] * (b[2] + b[4]) / 2
      middle < x && (found = j)
    end
  end
  found
end

select(path, n, at, password) = lock(P.LOCK) do
  d = open_file(path, password)
  1 <= n <= P.count(d) || fail("Page index $n out of range (1..$(P.count(d)))")
  w = P.words(path, n)
  a, b = minmax(place_of(w, (at[1], at[2])), place_of(w, (at[3], at[4])))
  run = a+1:b
  Dict{String,Any}("text" => String(w.letters[run]), "quads" => line_boxes(w, run))
end

# --- drawing on a page ---------------------------------------------------------------------------------

"What's shared by the things that one command draws in a file: its fonts, and how see-through things are"
struct Pen
  file::O.File
  fonts::Dict{String,Ref_}
  states::Dict{Any,Ref_}
end
Pen(file) = Pen(file, Dict(), Dict())

"Steps that draw something, and the fonts, pictures and states that they name"
struct Steps
  pen::Pen
  io::IOBuffer
  needs::Dict_
end
Steps(pen::Pen) = Steps(pen, IOBuffer(), Dict_())
Base.print(s::Steps, x...) = (for v in x; print(s.io, v isa Real && !(v isa Bool) ? number(v) : v); end; print(s.io, '\n'); s)
step!(s::Steps, name::AbstractString, n...) = (foreach(x -> print(s.io, number(x), ' '), n); print(s.io, name, '\n'); s)
need!(s::Steps, kind::String, key::String, ref) = (get!(() -> Dict_(), s.needs, kind)[key] = ref; key)

fill!_(s::Steps, c) = step!(s, "rg", c...)
line!_(s::Steps, c) = step!(s, "RG", c...)
"Everything after this is as solid as `solid` says, and darkens what's under it when `multiply` is true"
see_through!(s::Steps, solid::Real, multiply::Bool=false) = begin
  (solid >= 0.999 && !multiply) && return
  ref = get!(s.pen.states, (solid, multiply)) do
    add!(s.pen.file, Dict_("Type" => Name("ExtGState"), "ca" => solid, "CA" => solid, "BM" => Name(multiply ? "Multiply" : "Normal")))
  end
  print(s, '/', need!(s, "ExtGState", "G$(ref.n)", ref), " gs")
end
"The steps as a drawing of its own that covers the box `r`"
drawing(s::Steps, r::Rect) = O.stream(take!(s.io), Dict_("Type" => Name("XObject"), "Subtype" => Name("Form"), "BBox" => corners(r), "Resources" => s.needs))

"The name of the font that every PDF reader has which is most like the font called `name`"
usual_font(name::AbstractString) = begin
  n = lowercase(replace(name, r"^[A-Z]{6}\+" => ""))
  bold = occursin(r"bold|black|heavy|semibold|demi", n)
  lean = occursin(r"italic|oblique", n)
  n == "hebo" && return "Helvetica-Bold"
  occursin(r"courier|mono|menlo|monaco|consolas", n) || n == "cour" ? "Courier" * ("", "-Bold", "-Oblique", "-BoldOblique")[1+bold+2lean] :
  occursin(r"times|serif|georgia|garamond|palatino|cambria|roman", n) && !occursin("sans", n) || n == "tiro" ? "Times-" * ("Roman", "Bold", "Italic", "BoldItalic")[1+bold+2lean] :
  "Helvetica" * ("", "-Bold", "-Oblique", "-BoldOblique")[1+bold+2lean]
end
"How far above and below the line the letters of a font go, for type of size 1"
reach(font) = startswith(font, "Courier") ? (0.63, 0.16) : startswith(font, "Times") ? (0.69, 0.22) : (0.72, 0.21)

const WIDTHS = Dict{String,Vector{Float64}}()
"How wide each of a usual font's 256 letters is, for type of size 1"
widths(font::String) = get!(WIDTHS, font) do
  lock(P.LOCK) do
    doc = ccall(P.f(:FPDF_CreateNewDocument), P.Object, ())
    made = ccall(P.f(:FPDFText_LoadStandardFont), P.Object, (P.Object, Cstring), doc, font)
    letters = Dict{UInt8,Char}(b => c for (c, b) in O.WINDOWS_MARKS)
    out = map(0:255) do i
      made == C_NULL && return 0.55
      c = get(letters, UInt8(i), Char(i))
      w = Ref(Cfloat(0))
      ccall(P.f(:FPDFFont_GetGlyphWidth), Cint, (P.Object, Cuint, Cfloat, Ref{Cfloat}), made, c, 1000f0, w)
      Float64(w[]) / 1000
    end
    made == C_NULL || ccall(P.f(:FPDFFont_Close), Cvoid, (P.Object,), made)
    ccall(P.f(:FPDF_CloseDocument), Cvoid, (P.Object,), doc)
    out
  end
end

"The letters of another alphabet are drawn with this computer's own fonts"
own_font(font::String, size) = skia_font(OWN_FONTS[startswith(font, "Courier") ? 1 : startswith(font, "Times") ? 2 : 3], Float64(size),
                                         occursin("Bold", font) ? "Bold" : "Regular")
const OWN_FONTS = Sys.islinux() ? ("monospace", "serif", "sans-serif") : ("Courier New", "Times New Roman", "Arial")
wide(font::String, size, s::AbstractString) = begin
  b = O.plain(s)
  b === nothing ? Float64(SkiaDraw.measure_width(own_font(font, size), String(s))) : size * sum(x -> widths(font)[x+1], b; init=0.0)
end

"`s` cut into lines that are no wider than `room`"
lines_of(font, size, s::AbstractString, room::Real) = begin
  out = String[]
  for part in split(replace(s, "\r\n" => '\n', '\r' => '\n', '\t' => "    "), '\n')
    line = ""
    for word in split(part, ' ')
      long = isempty(line) ? String(word) : line * " " * word
      if wide(font, size, long) <= room
        line = long
        continue
      end
      isempty(line) || push!(out, line)
      line = ""
      # A word that's too long for a line goes on under itself
      for c in word
        if !isempty(line) && wide(font, size, line * c) > room
          push!(out, line)
          line = ""
        end
        line *= c
      end
    end
    push!(out, line)
  end
  out
end

font!(s::Steps, font::String) = begin
  ref = get!(s.pen.fonts, font) do
    add!(s.pen.file, Dict_("Type" => Name("Font"), "Subtype" => Name("Type1"), "BaseFont" => Name(font), "Encoding" => Name("WinAnsiEncoding")))
  end
  need!(s, "Font", "F$(ref.n)", ref)
end

"Write `text` in a colour, with its line starting at `x` and `y`. Without `keep`, the colour that's set stays."
write!(s::Steps, text::AbstractString, font::String, size::Real, x::Real, y::Real, c) = begin
  isempty(text) && return s
  bytes = O.plain(text)
  if bytes === nothing
    w, (up, down) = wide(font, size, text), reach(font) .* size .* 1.5
    ref = drawn_text!(s.pen.file, String(text), font, size, c, w + size, up + down, up)
    ref === nothing && return s
    print(s, "q 1 0 0 1 ", x, ' ', y - down, " cm /", need!(s, "XObject", "X$(ref.n)", ref), " Do Q")
  else
    fill!_(s, c)
    print(s, "BT /", font!(s, font), ' ', size, " Tf ", x, ' ', y, " Td <", bytes2hex(bytes), "> Tj ET")
  end
  s
end

"`draw(canvas)` as the bytes of a PDF file of one page, `w` by `h` points"
skia_page(draw, w, h) = begin
  stream = Skia.sk_dynamic_memory_wstream_new()
  try
    none = ""
    doc = GC.@preserve none begin
      never = Skia.sk_date_time_t(0, 0, 0, 0, 0, 0, 0, 0)
      about = Ref(Skia.sk_metadata_t(pointer(none), pointer(none), pointer(none), pointer(none), pointer(none), pointer(none), never, never, 72f0, 0f0, Cint(101)))
      GC.@preserve about Skia.sk_document_make_pdf(Skia.sk_dynamic_memory_wstream_as_wstream(stream), Base.unsafe_convert(Ptr{Skia.sk_metadata_t}, about))
    end
    draw(Skia.sk_document_begin_page(doc, Float32(w), Float32(h)))
    Skia.sk_document_end_page(doc)
    Skia.sk_document_close(doc)
    bytes = Vector{UInt8}(undef, Skia.sk_dynamic_memory_wstream_bytes_written(stream))
    Skia.sk_dynamic_memory_wstream_read(stream, bytes, Csize_t(0), Csize_t(length(bytes)))
    bytes
  finally
    Skia.sk_dynamic_memory_wstream_delete(stream)
  end
end

"Put the page that `draw` draws into `file` as a drawing that a page can show, and point to it"
foreign!(draw, file, w, h) = lock(P.LOCK) do
  d = P.load(skia_page(draw, w, h))
  d === nothing && return nothing
  other = try objects(d) finally P.close!(d) end
  page = follow(other, page_list(other)[1])
  steps = look(other, page, "Contents")
  steps isa Vector && (steps = follow(other, steps[1]))
  steps isa Stream || return nothing
  copier = Copier(file, other)
  about = Dict_(k => copied!(copier, v) for (k, v) in steps.about)
  merge!(about, Dict_("Type" => Name("XObject"), "Subtype" => Name("Form"), "BBox" => Any[0, 0, w, h], "Resources" => copied!(copier, get(page, "Resources", Dict_()))))
  add!(file, Stream(about, steps.bytes))
end

drawn_text!(file, text, font, size, c, w, h, top) = begin
  f = own_font(font, size)
  argb = 0xff000000 | UInt32(round(Int, 255c[1])) << 16 | UInt32(round(Int, 255c[2])) << 8 | UInt32(round(Int, 255c[3]))
  foreign!(file, w, h) do canvas
    paint = Skia.sk_paint_new()
    Skia.sk_paint_set_antialias(paint, true)
    Skia.sk_paint_set_color(paint, argb)
    blob = SkiaDraw.make_textblob(f, text)
    if blob != C_NULL
      Skia.sk_canvas_draw_text_blob(canvas, blob, 0f0, Float32(top), paint)
      Skia.sk_textblob_unref(blob)
    end
    Skia.sk_paint_delete(paint)
  end
end

"A font that shows nothing and can spell any word, for words that are there to be found and copied"
hidden_font!(s::Steps) = begin
  ref = get!(s.pen.fonts, "hidden") do
    spells = """
      /CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /Any def /CMapType 2 def
      1 begincodespacerange <0000> <FFFF> endcodespacerange
      1 beginbfrange <0000> <FFFF> <0000> endbfrange
      endcmap CMapName currentdict /CMap defineresource pop end end"""
    about = Dict_("Type" => Name("FontDescriptor"), "FontName" => Name("Hidden"), "Flags" => 4, "FontBBox" => Any[0, -210, 500, 720],
                  "ItalicAngle" => 0, "Ascent" => 720, "Descent" => -210, "CapHeight" => 700, "StemV" => 80)
    inner = Dict_("Type" => Name("Font"), "Subtype" => Name("CIDFontType2"), "BaseFont" => Name("Hidden"), "CIDToGIDMap" => Name("Identity"), "DW" => 500,
                  "CIDSystemInfo" => Dict_("Registry" => O.text("Adobe"), "Ordering" => O.text("Identity"), "Supplement" => 0),
                  "FontDescriptor" => add!(s.pen.file, about))
    add!(s.pen.file, Dict_("Type" => Name("Font"), "Subtype" => Name("Type0"), "BaseFont" => Name("Hidden"), "Encoding" => Name("Identity-H"),
                           "DescendantFonts" => Any[add!(s.pen.file, inner)], "ToUnicode" => add!(s.pen.file, O.stream(spells))))
  end
  need!(s, "Font", "F$(ref.n)", ref)
end

"""
Put `text` on the page where nobody sees it and a search finds it. It fills
the box `r`. `turn` is how many degrees its line is turned, anticlockwise.
"""
hide!(s::Steps, text::AbstractString, r::Rect, turn::Int=0) = begin
  long, tall = turn % 180 == 0 ? (r[3], r[4]) : (r[4], r[3])
  (long > 0.5 && tall > 0.5) || return s
  size = max(1.0, tall * 0.9)
  bytes = O.plain(text)
  if bytes === nothing
    units = transcode(UInt16, String(text))
    font, code, natural = hidden_font!(s), join(string(u; base=16, pad=4) for u in units), 0.5 * size * length(units)
  else
    font, code, natural = font!(s, "Helvetica"), bytes2hex(bytes), wide("Helvetica", size, text)
  end
  natural > 0 || return s
  k, low = long / natural, 0.21 * size
  m = turn == 90 ? (0, k, -1, 0, r[1] + r[3] - low, r[2]) : turn == 180 ? (-k, 0, 0, -1, r[1] + r[3], r[2] + r[4] - low) :
      turn == 270 ? (0, -k, 1, 0, r[1] + low, r[2] + r[4]) : (k, 0, 0, 1, r[1], r[2] + low)
  print(s, "BT 3 Tr /", font, ' ', size, " Tf ", join(number.(m), ' '), " Tm <", code, "> Tj 0 Tr ET")
end

# --- pictures in a file -----------------------------------------------------------------------------------

"Pixels in the library's order as red, green and blue bytes"
rgb_bytes(pixels::Vector{UInt32}) = begin
  out = Vector{UInt8}(undef, 3 * length(pixels))
  @inbounds for (i, c) in enumerate(pixels)
    out[3i-2], out[3i-1], out[3i] = (c >> 16) % UInt8, (c >> 8) % UInt8, c % UInt8
  end
  out
end
picture_dict(w, h) = Dict_("Type" => Name("XObject"), "Subtype" => Name("Image"), "Width" => w, "Height" => h, "ColorSpace" => Name("DeviceRGB"), "BitsPerComponent" => 8)
exact_picture(pixels, w, h) = O.stream(rgb_bytes(pixels), picture_dict(w, h))

"The bytes of a JPEG file of some pixels"
jpeg(pixels::Vector{UInt32}, w, h, quality) = encoded(image -> Skia.sk_encode_jpeg(C_NULL, image, Int32(round(clamp(100quality, 5, 100)))), pixels, w, h)
"The bytes of a PNG file of some pixels"
png(pixels::Vector{UInt32}, w, h) = encoded(image -> Skia.sk_encode_png(C_NULL, image, Int32(6)), pixels, w, h)

encoded(encode, pixels::Vector{UInt32}, w, h) = begin
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_OPAQUE, Int32(w), Int32(h)))
  image = GC.@preserve info pixels begin
    data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4 * length(pixels)))
    made = Skia.sk_image_new_raster_data(info, data, Csize_t(4w))
    Skia.sk_data_unref(data)
    made
  end
  image == C_NULL && return UInt8[]
  data = encode(image)
  Skia.sk_image_unref(image)
  data == C_NULL && return UInt8[]
  bytes = copy(unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(data)), Int(Skia.sk_data_get_size(data))))
  Skia.sk_data_unref(data)
  bytes
end
jpeg_picture(bytes, w, h) = Stream(merge(picture_dict(w, h), Dict_("Filter" => Name("DCTDecode"), "Length" => length(bytes))), bytes)

"The picture in the file at `path` as an object of a PDF file, with how see-through it is beside it. It's nothing when Ladder can't read it."
picture_file!(file, path) = begin
  isfile(path) || return nothing
  image = decode_image_file(path)
  image == C_NULL && return nothing
  w, h = Int(Skia.sk_image_get_width(image)), Int(Skia.sk_image_get_height(image))
  pixels = Vector{UInt32}(undef, w * h)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(w), Int32(h)))
  ok = GC.@preserve info pixels Skia.sk_image_read_pixels(image, Base.unsafe_convert(Ptr{Skia.sk_image_info_t}, info), pointer(pixels), Csize_t(4w), Cint(0), Cint(0), Skia.sk_image_caching_hint_t(0))
  Skia.sk_image_unref(image)
  ok || return nothing
  clear = any(c -> c >> 24 != 0xff, pixels)
  # A photo stays packed as a photo is
  head = open(io -> read(io, 12), path)
  photo = length(head) == 12 && (head[1:3] == UInt8[0xff, 0xd8, 0xff] || head[5:8] == b"ftyp")
  made = !clear && photo ? jpeg_picture(jpeg(pixels, w, h, 0.92), w, h) : exact_picture(pixels, w, h)
  if clear
    about = merge(picture_dict(w, h), Dict_("ColorSpace" => Name("DeviceGray")))
    made.about["SMask"] = add!(file, O.stream(UInt8[c >> 24 for c in pixels], about))
  end
  add!(file, made), w, h
end

# --- the marks that Ladder makes ------------------------------------------------------------------------------

const SUBTYPES = Dict("highlight" => "Highlight", "underline" => "Underline", "strikeout" => "StrikeOut", "freetext" => "FreeText", "note" => "Text",
  "ink" => "Ink", "signature" => "Ink", "line" => "Line", "arrow" => "Line", "rect" => "Square", "redact" => "Square", "oval" => "Circle",
  "stamp" => "Stamp", "image" => "Stamp", "check" => "Ink", "cross" => "Ink", "dot" => "Circle")
const SUBJECTS = Dict("highlight" => "Highlight", "underline" => "Underline", "strikeout" => "Strikeout", "freetext" => "FreeText", "note" => "Note",
  "ink" => "Ink", "line" => "Line", "arrow" => "Arrow", "rect" => "Rectangle", "oval" => "Oval", "stamp" => "Stamp", "image" => "Image",
  "signature" => "Signature", "check" => "Checkmark", "cross" => "Cross", "dot" => "Dot", "redact" => "Redaction")

"Draw an oval that fills `r`"
oval!(s::Steps, r::Rect) = begin
  x, y, a, b = r[1] + r[3] / 2, r[2] + r[4] / 2, r[3] / 2, r[4] / 2
  k = 0.5522847498
  step!(s, "m", x + a, y)
  step!(s, "c", x + a, y + k * b, x + k * a, y + b, x, y + b)
  step!(s, "c", x - k * a, y + b, x - a, y + k * b, x - a, y)
  step!(s, "c", x - a, y - k * b, x - k * a, y - b, x, y - b)
  step!(s, "c", x + k * a, y - b, x + a, y - k * b, x + a, y)
  print(s, "h")
end
"Draw a box with round corners"
round_box!(s::Steps, r::Rect, c::Real) = begin
  x, y, w, h = r
  c = min(c, w / 2, h / 2)
  k = c * (1 - 0.5522847498)
  step!(s, "m", x + c, y)
  step!(s, "l", x + w - c, y); step!(s, "c", x + w - k, y, x + w, y + k, x + w, y + c)
  step!(s, "l", x + w, y + h - c); step!(s, "c", x + w, y + h - k, x + w - k, y + h, x + w - c, y + h)
  step!(s, "l", x + c, y + h); step!(s, "c", x + k, y + h, x, y + h - k, x, y + h - c)
  step!(s, "l", x, y + c); step!(s, "c", x, y + k, x + k, y, x + c, y)
  print(s, "h")
end
"Draw a line through `points`"
through!(s::Steps, points) = (for (i, p) in enumerate(points); step!(s, i == 1 ? "m" : "l", p[1], p[2]); end; step!(s, "S"))

"The box that `spec` gives, or one round what it draws when it gives none"
mark_box(spec, kind, quads, strokes, ends, thick)::Rect = begin
  r = something(box_of(get(spec, "rect", nothing)), (0.0, 0.0, 100.0, 24.0))
  (r[3] > 0 && r[4] > 0) && return r
  isempty(quads) || return foldl(around, quads)
  if !isempty(strokes)
    xs, ys = [p[1] for s in strokes for p in s], [p[2] for s in strokes for p in s]
    pad = max(2.0, thick)
    return (minimum(xs) - pad, minimum(ys) - pad, max(4.0, maximum(xs) - minimum(xs) + 2pad), max(4.0, maximum(ys) - minimum(ys) + 2pad))
  end
  if kind in ("line", "arrow")
    pad = max(4.0, 2thick)
    l, b = min(ends[1], ends[3]) - pad, min(ends[2], ends[4]) - pad
    return (l, b, max(8.0, max(ends[1], ends[3]) + pad - l), max(8.0, max(ends[2], ends[4]) + pad - b))
  end
  (r[1], r[2], max(12.0, r[3]), max(12.0, r[4]))
end

"Make the mark that `spec` says, and point to it. `page` is the page that it goes on."
make_mark!(pen::Pen, spec, page::Ref_) = begin
  file = pen.file
  kind = str(spec, "kind", "freetext")
  haskey(SUBTYPES, kind) || (kind = "freetext")
  thick, solid, size = num(spec, "stroke_width", 2.0), clamp(num(spec, "opacity", 1.0), 0.0, 1.0), max(4.0, num(spec, "font_size", 12.0))
  text, hex, fill_hex = str(spec, "text"), str(spec, "color", "#ffeb3b"), str(spec, "fill_color")
  quads = Rect[Tuple(floats(q)) for q in list(spec, "quads") if q isa AbstractVector && length(q) == 4]
  strokes = [[(Float64(p[1]), Float64(p[2])) for p in s if p isa AbstractVector && length(p) == 2] for s in list(spec, "strokes") if s isa AbstractVector]
  filter!(!isempty, strokes)
  ends = list(spec, "line_points")
  ends = length(ends) == 4 ? floats(ends) : zeros(4)
  r = mark_box(spec, kind, quads, strokes, ends, thick)
  c = something(rgb(hex), (1.0, 0.92, 0.23))
  fill = rgb(fill_hex)
  font = usual_font(str(spec, "font_name", "Helvetica"))
  s = Steps(pen)
  d = Dict_("Type" => Name("Annot"), "Subtype" => Name(SUBTYPES[kind]), "F" => 4, "P" => page, "Rect" => corners(r), "C" => Any[c...])
  isempty(text) || (d["Contents"] = O.text(text))
  see_through!(s, solid, kind == "highlight")
  edge(w) = (d["BS"] = Dict_("Type" => Name("Border"), "W" => w, "S" => Name("S")); d["Border"] = Any[0, 0, w]; step!(s, "w", w); line!_(s, c); w)
  inside(by) = (r[1] + by, r[2] + by, max(0.0, r[3] - 2by), max(0.0, r[4] - 2by))
  paint(has_edge, has_fill) = step!(s, has_edge && has_fill ? "B" : has_fill ? "f" : has_edge ? "S" : "n")
  if kind in ("highlight", "underline", "strikeout")
    isempty(quads) && (quads = [r])
    d["QuadPoints"] = Any[v for q in quads for v in (q[1], q[2] + q[4], q[1] + q[3], q[2] + q[4], q[1], q[2], q[1] + q[3], q[2])]
    fill!_(s, c)
    for q in quads
      w = max(0.8, q[4] * 0.07)
      kind == "highlight" ? step!(s, "re", q...) : step!(s, "re", q[1], q[2] + (kind == "underline" ? q[4] * 0.08 : q[4] * 0.42), q[3], w)
      step!(s, "f")
    end
  elseif kind == "freetext"
    fill === nothing ? delete!(d, "C") : (d["C"] = Any[fill...]; fill!_(s, fill); step!(s, "re", r...); step!(s, "f"))
    d["DA"] = O.text("/$font $(number(size)) Tf $(join(number.(c), ' ')) rg")
    align = str(spec, "align", "left")
    d["Q"] = align == "center" ? 1 : align == "right" ? 2 : 0
    d["BS"] = Dict_("W" => 0)
    write_lines!(s, text, font, size, c, (r[1] + 2, r[2], max(4.0, r[3] - 4), r[4] - 1), align)
  elseif kind == "note"
    d["Name"] = Name("Note")
    edge_c = c .* 0.55
    fill!_(s, c); line!_(s, edge_c)
    w = min(r[3], r[4])
    b = (r[1] + w * 0.06, r[2] + w * 0.06, r[3] - w * 0.12, r[4] - w * 0.12)
    step!(s, "w", max(0.6, w * 0.05))
    round_box!(s, b, w * 0.14); step!(s, "B")
    for (i, long) in enumerate((0.7, 0.7, 0.45))
      y = b[2] + b[4] * (1 - 0.25i)
      through!(s, ((b[1] + b[3] * 0.15, y), (b[1] + b[3] * (0.15 + long), y)))
    end
  elseif kind in ("ink", "signature")
    edge(max(0.5, thick))
    d["InkList"] = Any[Any[v for p in st for v in p] for st in strokes]
    print(s, "1 J 1 j")
    foreach(st -> through!(s, length(st) == 1 ? [st[1], st[1] .+ 0.5] : st), strokes)
  elseif kind in ("check", "cross")
    w = edge(max(1.5, thick))
    at(x, y) = (r[1] + r[3] * x, r[2] + r[4] * y)
    strokes = kind == "check" ? [[at(0.15, 0.48), at(0.42, 0.18), at(0.88, 0.85)]] : [[at(0.15, 0.15), at(0.85, 0.85)], [at(0.85, 0.15), at(0.15, 0.85)]]
    d["InkList"] = Any[Any[v for p in st for v in p] for st in strokes]
    print(s, "1 J 1 j")
    foreach(st -> through!(s, st), strokes)
  elseif kind in ("line", "arrow")
    w = edge(max(0.5, thick))
    d["L"] = Any[ends...]
    d["LE"] = Any[Name("None"), Name(kind == "arrow" ? "ClosedArrow" : "None")]
    a, b = (ends[1], ends[2]), (ends[3], ends[4])
    long = hypot(b[1] - a[1], b[2] - a[2])
    if kind == "arrow" && long > 0
      u = ((b[1] - a[1]) / long, (b[2] - a[2]) / long)
      head = min(long, max(6.0, 4.5w))
      foot = b .- u .* head
      side = (-u[2], u[1]) .* (head * 0.42)
      through!(s, (a, foot))
      fill!_(s, c)
      step!(s, "m", b...); step!(s, "l", (foot .+ side)...); step!(s, "l", (foot .- side)...); print(s, "h f")
    else
      through!(s, (a, b))
    end
  elseif kind == "rect" || kind == "redact"
    kind == "redact" && (fill = c)
    fill === nothing || (d["IC"] = Any[fill...]; fill!_(s, fill))
    w = kind == "redact" ? 0.0 : edge(max(0.5, thick))
    step!(s, "re", inside(w / 2)...)
    paint(w > 0, fill !== nothing)
  elseif kind in ("oval", "dot")
    kind == "dot" && (fill = c)
    fill === nothing || (d["IC"] = Any[fill...]; fill!_(s, fill))
    w = edge(kind == "dot" ? 1.0 : max(0.5, thick))
    oval!(s, inside(w / 2))
    paint(true, fill !== nothing)
  elseif kind == "stamp"
    label = str(spec, "stamp_label")
    label = isempty(label) ? (isempty(text) ? "STAMP" : text) : label
    d["Name"] = Name(label)
    w = max(2.0, min(r[3], r[4]) * 0.06)
    line!_(s, c); step!(s, "w", w)
    b = inside(w)
    round_box!(s, b, 6); step!(s, "S")
    big = max(10.0, min(b[4] * 0.55, b[3] * 0.85 / max(1.0, length(label) * 0.62)))
    up, down = reach("Helvetica-Bold") .* big
    write!(s, label, "Helvetica-Bold", big, b[1] + (b[3] - wide("Helvetica-Bold", big, label)) / 2, b[2] + (b[4] - up + down) / 2, c)
  elseif kind == "image"
    found = picture_file!(file, str(spec, "image_path"))
    found === nothing || print(s, "q ", r[3], " 0 0 ", r[4], ' ', r[1], ' ', r[2], " cm /", need!(s, "XObject", "I$(found[1].n)", found[1]), " Do Q")
  end
  d["AP"] = Dict_("N" => add!(file, drawing(s, kind == "highlight" ? foldl(around, quads; init=r) : r)))
  id, author, created, modified = str(spec, "id"), str(spec, "author"), str(spec, "created"), str(spec, "modified")
  isempty(id) || (d["NM"] = O.text(id))
  isempty(author) || (d["T"] = O.text(author))
  isempty(created) || (d["CreationDate"] = O.text(pdf_date(created)))
  isempty(modified) || (d["M"] = O.text(pdf_date(modified)))
  solid < 0.999 && (d["CA"] = solid)
  d["Subj"] = O.text(get(SUBJECTS, kind, "Annotation"))
  meta = Dict{String,Any}("id" => id, "kind" => kind, "color" => hex, "fill_color" => fill_hex, "stroke_width" => thick, "opacity" => solid,
    "font_name" => str(spec, "font_name", "Helvetica"), "font_size" => num(spec, "font_size", 12.0), "align" => str(spec, "align", "left"),
    "stamp_label" => str(spec, "stamp_label"), "image_path" => str(spec, "image_path"), "author" => author, "created" => created, "modified" => modified)
  isempty(text) || (meta["text"] = text)
  isempty(list(spec, "quads")) || (meta["quads"] = spec["quads"])
  isempty(list(spec, "strokes")) || (meta["strokes"] = spec["strokes"])
  kind in ("line", "arrow") && (meta["line_points"] = ends)
  d["LadderMeta"] = O.text(write_json(meta))
  add!(file, d)
end

"Write `text` from the top of the box `r` down, in lines no wider than it"
write_lines!(s::Steps, text, font, size, c, r::Rect, align) = begin
  up, down = reach(font) .* size
  y = r[2] + r[4] - up - 2
  for line in lines_of(font, size, text, r[3])
    w = wide(font, size, line)
    x = align == "center" ? r[1] + (r[3] - w) / 2 : align == "right" ? r[1] + r[3] - w : r[1]
    write!(s, line, font, size, x, y, c)
    y -= size * 1.2
  end
  s
end

# --- filling a form -----------------------------------------------------------------------------------------------

"Draw the field `w` again from its value, as every reader shows it"
draw_field!(pen::Pen, w::Dict_, kind::String) = begin
  file = pen.file
  r = rect(file, get(w, "Rect", nothing))
  (r === nothing || r[3] <= 0 || r[4] <= 0) && return
  looks = look(file, w, "MK")
  paper, edge = rgb(colour_at(file, looks, "BG")), rgb(colour_at(file, looks, "BC"))
  thick = look(file, w, "BS", "W")
  thick isa Real || (thick = (b = look(file, w, "Border"); b isa Vector && length(b) >= 3 && follow(file, b[3]) isa Real ? follow(file, b[3]) : 1.0))
  _, size, hex = text_looks(file, w)
  ink = something(rgb(hex), (0.0, 0.0, 0.0))
  ground(s, round_one) = begin
    b = (r[1] + thick / 2, r[2] + thick / 2, max(0.0, r[3] - thick), max(0.0, r[4] - thick))
    shape() = round_one ? oval!(s, b) : step!(s, "re", b...)
    paper === nothing || (fill!_(s, paper); shape(); step!(s, "f"))
    (edge === nothing || thick <= 0) || (line!_(s, edge); step!(s, "w", thick); shape(); step!(s, "S"))
  end
  if kind in ("checkbox", "radio")
    on, off = Steps(pen), Steps(pen)
    ground(on, kind == "radio"); ground(off, kind == "radio")
    side = min(r[3], r[4])
    l, b = r[1] + (r[3] - side) / 2, r[2] + (r[4] - side) / 2
    if kind == "radio"
      fill!_(on, ink); oval!(on, (l + side * 0.3, b + side * 0.3, side * 0.4, side * 0.4)); step!(on, "f")
    else
      line!_(on, ink); step!(on, "w", max(1.0, side * 0.11)); print(on, "1 J 1 j")
      through!(on, [(l + side * 0.22, b + side * 0.5), (l + side * 0.42, b + side * 0.27), (l + side * 0.79, b + side * 0.75)])
    end
    w["AP"] = Dict_("N" => Dict_(on_state(file, w) => add!(file, drawing(on, r)), "Off" => add!(file, drawing(off, r))))
    return
  end
  kind == "button" && return
  s = Steps(pen)
  ground(s, false)
  v = passed(file, w, "V")
  v isa Vector && !isempty(v) && (v = follow(file, v[1]))
  text = O.words(v)
  kind == "choice" && (i = findfirst(o -> o[2] == text, choices(file, w)); i === nothing || (text = choices(file, w)[i][1]))
  kind == "signature" && isempty(text) && (text = O.words(look(file, w, "Contents")))
  name = passed(file, w, "DA") isa Text ? text_looks(file, w)[1] : "Helv"
  base = look(file, O.root(file), "AcroForm", "DR", "Font", name, "BaseFont")
  font = kind == "signature" ? "Times-Italic" : usual_font(base isa Name ? base.text : name)
  bits, q = field_bits(file, w), passed(file, w, "Q")
  align = q == 1 ? "center" : q == 2 ? "right" : "left"
  pad = max(2.0, 2thick)
  room = (r[1] + pad, r[2] + thick, max(1.0, r[3] - 2pad), max(1.0, r[4] - 2thick))
  many = kind == "text" && bit(bits, 13)
  if !isempty(text)
    print(s, "q"); step!(s, "re", room[1] - 1, room[2], room[3] + 2, room[4]); print(s, "W n")
    if many
      if size <= 0
        # A field that leaves the size to the reader gets one that fits
        size = 12.0
        while size > 4 && length(lines_of(font, size, text, room[3])) * size * 1.2 > room[4]; size -= 0.5; end
      end
      write_lines!(s, text, font, size, ink, room, align)
    else
      size <= 0 && (size = clamp(min(room[4] * 0.75, 12.0), 4.0, 24.0); size = max(4.0, min(size, size * room[3] / max(1.0, wide(font, size, text)))))
      up, down = reach(font) .* size
      y = r[2] + (r[4] - up + down) / 2
      cells = passed(file, w, "MaxLen")
      if kind == "text" && bit(bits, 25) && cells isa Int && cells > 0
        cell = r[3] / cells
        for (i, c) in enumerate(first(text, cells))
          write!(s, string(c), font, size, r[1] + cell * (i - 0.5) - wide(font, size, string(c)) / 2, y, ink)
        end
      else
        line = replace(text, r"\s*[\r\n]+\s*" => " ")
        long = wide(font, size, line)
        write!(s, line, font, size, align == "center" ? room[1] + (room[3] - long) / 2 : align == "right" ? room[1] + room[3] - long : room[1], y, ink)
      end
    end
    print(s, "Q")
  end
  w["AP"] = Dict_("N" => add!(file, drawing(s, r)))
  nothing
end

far(a::Rect, b::Rect) = hypot(a[1] + a[3] / 2 - b[1] - b[3] / 2, a[2] + a[4] / 2 - b[2] - b[4] / 2)

"Which of `fields`, the form fields of a page, the field that `spec` says is"
find_field(file, fields::Vector, used::Set{Int}, spec) = begin
  id, name, kind = str(spec, "id"), str(spec, "name"), str(spec, "kind", "text")
  r = something(box_of(get(spec, "rect", nothing)), (0.0, 0.0, 0.0, 0.0))
  free = [i for i in eachindex(fields) if !(i in used)]
  at(i) = something(rect(file, get(fields[i], "Rect", nothing)), (0.0, 0.0, 0.0, 0.0))
  nearest(which) = isempty(which) ? nothing : argmin(i -> far(at(i), r), which)
  i = findfirst(i -> !isempty(id) && O.words(look(file, fields[i], "NM")) == id, free)
  i === nothing || return free[i]
  same = isempty(name) ? Int[] : [i for i in free if field_name(file, fields[i]) == name]
  if kind == "radio"
    on = nearest([i for i in same if on_state(file, fields[i]) == str(spec, "on_state", "Yes")])
    on === nothing || return on
  end
  isempty(same) || return nearest(same)
  (r[3] <= 0 || r[4] <= 0) && return nothing
  i = nearest(free)
  i !== nothing && far(at(i), r) < 10 ? i : nothing
end

"""
Put the values that `specs` say in the form fields of the file. A field that has
its value already isn't touched, so what Ladder can't show of it stays, like the
second thing that's chosen in a list. One that Ladder found on a flat form
becomes text on the page.
"""
fill_form!(pen::Pen, pages::Vector{Ref_}, specs) = begin
  file = pen.file
  form = look(file, O.root(file), "AcroForm")
  # What each field says now. Two places can show one field, so this is read before any of them changes.
  was, drawn, new, filled = IdDict{Any,Any}(), Base.IdSet{Any}(), Base.IdSet{Any}(), false
  for p in pages, a in notes(file, follow(file, p))
    w = follow(file, a)
    kind_of(file, w) == "Widget" && (was[w] = field(file, w, 0, 0))
  end
  draw(w, kind) = (push!(drawn, w); draw_field!(pen, w, kind))
  asked = Dict{Int,Vector{Any}}()
  foreach(f -> push!(get!(() -> Any[], asked, round(Int, num(f, "page", 1.0))), f), specs)
  for (n, fs) in asked
    1 <= n <= length(pages) || continue
    page = follow(file, pages[n])
    fields = Dict_[follow(file, a) for a in notes(file, page) if kind_of(file, follow(file, a)) == "Widget"]
    used = Set{Int}()
    button(f) = str(f, "kind", "text") in ("radio", "checkbox")
    # The ones that are off go first, so that none of them clears the value that the one that's on sets
    for f in sort(fs; by=f -> !(button(f) && !yes(f, "checked")), alg=MergeSort)
      value, checked = str(f, "value"), yes(f, "checked")
      if yes(f, "synthetic")
        r = something(box_of(get(f, "rect", nothing)), (0.0, 0.0, 0.0, 0.0))
        made = button(f) ? (checked ? Dict{String,Any}("kind" => "check", "stroke_width" => 2.0) : nothing) :
               isempty(value) ? nothing : Dict{String,Any}("kind" => "freetext", "text" => value, "font_name" => "Helvetica", "font_size" => clamp(r[4] * 0.65, 9.0, 14.0))
        made === nothing && continue
        merge!(made, Dict{String,Any}("id" => str(f, "id"), "rect" => Any[r...], "color" => "#000000"))
        set_notes!(page, Any[notes(file, page); make_mark!(pen, made, pages[n])])
        continue
      end
      i = find_field(file, fields, used, f)
      i === nothing && continue
      push!(used, i)
      w = fields[i]
      top = holder(file, w)
      real = field_kind(file, w)
      if real in ("checkbox", "radio")
        was[w]["checked"] == checked && continue
        filled = true
        on = on_state(file, w)
        same_ap = look(file, w, "AP", "N") isa Dict_
        w["AS"] = Name(checked ? on : "Off")
        if checked
          top["V"] = Name(on)
        else
          v = look(file, top, "V")
          (v === nothing || v isa Name && v.text == on) && (top["V"] = Name("Off"))
        end
        same_ap || draw(w, real)
      elseif was[w]["value"] == value
        continue
      elseif real in ("text", "choice")
        filled = true
        kept = value
        if real == "choice"
          j = findfirst(o -> o[1] == value, choices(file, w))
          j === nothing || (kept = choices(file, w)[j][2])
          delete!(top, "I")
        end
        top["V"] = O.text(kept)
        delete!(top, "RV")
        push!(new, top)
        draw(w, real)
      elseif real == "signature" && !isempty(value) && !(passed(file, w, "V") isa Dict_)
        # Words in a signature's place. A real signature isn't a thing to write over.
        filled = true
        w["Contents"] = O.text(value)
        draw(w, real)
      end
    end
  end
  # The form can leave it to the reader to draw the fields. The ones that changed are drawn here, so the rest are too.
  waits = look(file, form, "NeedAppearances") === true
  for w in keys(was)
    kind = field_kind(file, w)
    kind in ("text", "choice") && !(w in drawn) || continue
    v = passed(file, w, "V")
    (waits && !(v isa Vector && length(v) > 1) || holder(file, w) in new) && draw(w, kind)
  end
  form isa Dict_ || return
  delete!(form, "NeedAppearances")
  filled && delete!(form, "XFA")        # the old form of the form would still show what it said before
  nothing
end

"""
Take the fields that aren't there any more out of the form. With `shown`, the
numbers of all that lies on the pages, a field that's on none of them goes too.
"""
prune_form!(file, shown=nothing) = begin
  form = look(file, O.root(file), "AcroForm")
  form isa Dict_ || return
  seen = Set{Int}()
  stays(r, depth) = begin
    r isa Ref_ && (r.n in seen && return false; push!(seen, r.n))
    d = follow(file, r)
    (d isa Dict_ && depth < 200) || return false
    kids = look(file, d, "Kids")
    if kids isa Vector && !isempty(kids)
      left = Any[k for k in kids if stays(k, depth + 1)]
      d["Kids"] = left
      isempty(left) || return true
    elseif shown === nothing || r isa Ref_ && r.n in shown
      return true
    end
    # Something else can still point to it, like the order that the fields are worked out in
    r isa Ref_ && (file.objects[r.n] = nothing)
    false
  end
  fields = look(file, form, "Fields")
  form["Fields"] = fields isa Vector ? Any[f for f in fields if stays(f, 0)] : Any[]
  nothing
end

"The numbers of all that lies on `pages`"
on_pages(file, pages) = Set{Int}(a.n for p in pages for a in notes(file, follow(file, p)) if a isa Ref_)

"""
Take the marks and fields with the numbers `gone` out of the file for good, with
the little windows of their notes. Something that stays can still point to one,
like an answer to a note.
"""
forget_marks!(file, pages, gone::Set{Int}) = begin
  isempty(gone) && return
  gone = copy(gone)
  for n in collect(gone)
    up = get(something(follow(file, Ref_(n)), Dict_()), "Popup", nothing)
    up isa Ref_ && push!(gone, up.n)
  end
  for p in pages
    page = follow(file, p)
    stay = filter(notes(file, page)) do a
      d = follow(file, a)
      up = get(d, "Parent", nothing)
      kind_of(file, d) == "Popup" && up isa Ref_ && up.n in gone && a isa Ref_ && push!(gone, a.n)
      to = get(d, "IRT", nothing)
      to isa Ref_ && to.n in gone && (delete!(d, "IRT"); delete!(d, "RT"))
      !(a isa Ref_ && a.n in gone)
    end
    set_notes!(page, convert(Vector{Any}, stay))
  end
  foreach(n -> file.objects[n] = nothing, gone)
end

"Put the form fields of the page `ref`, which came from another file, in the form"
join_form!(file, ref::Ref_, from::Dict_) = begin
  form = look(file, O.root(file), "AcroForm")
  form isa Dict_ || (form = Dict_("Fields" => Any[]); O.root(file)["AcroForm"] = add!(file, form))
  fields = look(file, form, "Fields")
  fields isa Vector || (fields = form["Fields"] = Any[])
  for a in notes(file, follow(file, ref))
    kind_of(file, follow(file, a)) == "Widget" && a isa Ref_ || continue
    top = a
    for _ in 1:32
      up = get(follow(file, top), "Parent", nothing)
      up isa Ref_ && follow(file, up) isa Dict_ || break
      top = up
    end
    top in fields || push!(fields, top)
  end
  haskey(from, "DR") && !haskey(form, "DR") && (form["DR"] = from["DR"])
  haskey(from, "DA") && !haskey(form, "DA") && (form["DA"] = from["DA"])
  nothing
end

# --- copying between files -------------------------------------------------------------------------------------

"Copies objects from one file to another, each once"
struct Copier
  to::O.File
  from::O.File
  done::Dict{Int,Any}
end
Copier(to, from) = Copier(to, from, Dict())

copied!(c::Copier, x::Ref_) = get!(c.done, x.n) do
  ref = add!(c.to, nothing)
  c.done[x.n] = ref            # an object can point back to one that it's in
  c.to.objects[ref.n] = copied!(c, O.object(c.from, x.n))
  ref
end
copied!(c::Copier, x::AbstractVector) = x isa AbstractVector{UInt8} ? x : Any[copied!(c, v) for v in x]
copied!(c::Copier, x::AbstractDict) = Dict_(k => copied!(c, v) for (k, v) in x)
copied!(c::Copier, x::Stream) = Stream(copied!(c, x.about), x.bytes)
copied!(c::Copier, x) = x

"Another file whose pages go into this one"
struct Guest
  copier::Copier
  pages::Vector{Ref_}
  form::Dict_
  taken::Set{Int}
end
Guest(file, other) = begin
  pages = page_list(other)
  c = Copier(file, other)
  # A link to a page that doesn't come along goes nowhere
  foreach(p -> c.done[p.n] = nothing, pages)
  form = look(other, O.root(other), "AcroForm")
  Guest(c, pages, form isa Dict_ ? Dict_(k => copied!(c, form[k]) for k in ("DR", "DA") if haskey(form, k)) : Dict_(), Set{Int}())
end
"Copy page `n` of the other file"
take_page!(file, g::Guest, n::Int) = begin
  1 <= n <= length(g.pages) || fail("Page index $n out of range (1..$(length(g.pages)))")
  # The same page twice is two pages, each with fields of its own
  c = n in g.taken ? Copier(file, g.copier.from, Dict(p.n => nothing for p in g.pages)) : g.copier
  push!(g.taken, n)
  page = add!(file, nothing)
  c.done[g.pages[n].n] = page
  from = follow(c.from, g.pages[n])
  file.objects[page.n] = Dict_(k => copied!(c, v) for (k, v) in from if !(k in ("Parent", "StructParents", "B")))
  join_form!(file, page, g.form)
  page
end
"The page `ref` again, with marks and fields of its own"
twin!(file, ref::Ref_) = begin
  page = copy(follow(file, ref))
  foreach(k -> delete!(page, k), ("StructParents", "B"))
  made = add!(file, page)
  stay = filter(a -> kind_of(file, follow(file, a)) != "Popup", notes(file, page))
  set_notes!(page, convert(Vector{Any}, map(stay) do a
    d = copy(follow(file, a))
    d["P"] = made
    delete!(d, "Popup")
    if kind_of(file, d) == "Widget" && haskey(d, "Parent")
      # It's a field of its own, with the name and the kind that it took from the one above
      for k in ("FT", "Ff", "V", "DA", "Q", "MaxLen", "Opt", "TU")
        v = passed(file, d, k)
        v === nothing || (d[k] = v)
      end
      d["T"] = O.text(field_name(file, d))
      delete!(d, "Parent")
    end
    add!(file, d)
  end))
  join_form!(file, made, Dict_())
  made
end

"An empty page"
blank_page!(file, w, h) = add!(file, Dict_("Type" => Name("Page"), "MediaBox" => Any[0, 0, w, h], "Resources" => Dict_(), "Contents" => add!(file, O.stream(""))))

"Take the pages that aren't among `pages` out of the file, with all that's only on them"
drop_others!(file, old::Vector{Ref_}, pages::Vector{Ref_}) = begin
  stay = Set(p.n for p in pages)
  away = [p for p in old if !(p.n in stay)]
  gone = setdiff!(on_pages(file, away), on_pages(file, pages))
  foreach(p -> file.objects[p.n] = nothing, away)
  set_pages!(file, pages)
  forget_marks!(file, pages, gone)
  isempty(gone) || prune_form!(file)
  prune_outline!(file, pages)
end

# --- saving ------------------------------------------------------------------------------------------------------

"The password that locks the open file `d` of `path`, or \"\" when it has none. It's asked before anything changes, as the file can be closed later."
lock_word(d, path) = P.locked(d) ? P.password(path) : ""

"Write the file at `path`, locked with the password `word` unless that's empty"
finish(file, path, word=""; owner="") = begin
  bytes = O.write_file(file; password=word, owner)
  write_beside(path, bytes)
  P.forget!(path)
  P.password!(path, word)      # the pages are drawn from the new file
  bytes
end

alike(a::Real, b::Real) = abs(a - b) <= 1e-6 * max(1, abs(a))
alike(a::AbstractVector, b::AbstractVector) = length(a) == length(b) && all(alike(x, y) for (x, y) in zip(a, b))
alike(a, b) = a == b
"What's different in `spec` from what the mark in the file says, `was`. Its name and its page don't count."
changed(was, spec) = [k for (k, v) in was if !(k in ("id", "page")) && !alike(v, get(spec, k, nothing))]

"""
Make the marks on the page `ref` the ones that `specs` say, where `n` is which
page of the file it was. A mark that's as it was isn't touched, so one of
another program keeps its look and all that it says. A stamp of another program
that only moved keeps its picture.
"""
set_marks!(pen::Pen, ref::Ref_, n::Int, specs) = begin
  file = pen.file
  page = follow(file, ref)
  there = notes(file, page)
  spots, were, j = Int[], Any[], 0
  for (i, a) in enumerate(there)
    d = follow(file, a)
    kind_of(file, d) == "Widget" && continue
    said = note(file, d, n, j += 1)
    said === nothing || (push!(spots, i); push!(were, said))
  end
  made, free = Vector{Any}(nothing, length(specs)), trues(length(were))
  places = fill(typemax(Int), length(specs))       # where each goes, and a new one at the end
  named(k, i) = were[i]["id"] == str(specs[k], "id")
  take(which) = for k in eachindex(specs)
    made[k] === nothing || continue
    i = findfirst(i -> free[i] && which(k, i), eachindex(were))
    i === nothing && continue
    free[i] = false
    d = follow(file, there[spots[i]])
    # It keeps the name that the window has for it, as its place among the others can change
    haskey(d, "NM") || isempty(str(specs[k], "id")) || (d["NM"] = O.text(str(specs[k], "id")))
    made[k], places[k] = there[spots[i]], spots[i]
  end
  take((k, i) -> named(k, i) && isempty(changed(were[i], specs[k])))
  take((k, i) -> isempty(changed(were[i], specs[k])))
  next, taken = Dict{Int,Any}(), falses(length(were))
  for (k, spec) in enumerate(specs)
    made[k] === nothing || continue
    i = findfirst(i -> free[i] && !taken[i] && named(k, i), eachindex(were))
    old = i === nothing ? nothing : there[spots[i]]
    i === nothing || (places[k] = spots[i])
    d = follow(file, old)
    if d isa Dict_ && kind_of(file, d) == "Stamp" && kept(file, d) === nothing && look(file, d, "AP", "N") isa Stream &&
       changed(were[i], spec) ⊆ ("rect", "text", "modified") && (r = box_of(get(spec, "rect", nothing)); r !== nothing && r[3] > 0 && r[4] > 0)
      free[i] = false
      made[k] = old
      d["Rect"], d["Contents"] = corners(r), O.text(str(spec, "text"))
      isempty(str(spec, "modified")) || (d["M"] = O.text(pdf_date(str(spec, "modified"))))
      continue
    end
    made[k] = make_mark!(pen, spec, ref)
    i === nothing || (taken[i] = true)
    old isa Ref_ && (next[old.n] = made[k])
  end
  # Each stays over and under the same things, unless the person changed which is over which
  issorted(places) || (places = [get(spots, k, typemax(Int)) for k in eachindex(made)])
  out = copy(there)
  foreach((p, m) -> p <= length(there) ? (out[p] = m) : push!(out, m), places, made)
  deleteat!(out, sort!(setdiff(spots, places)))
  for a in out
    to = get(follow(file, a), "IRT", nothing)
    to isa Ref_ && haskey(next, to.n) && (follow(file, a)["IRT"] = next[to.n])
  end
  set_notes!(page, out)
  forget_marks!(file, [ref], Set{Int}(a.n for (i, a) in zip(free, there[spots]) if i && a isa Ref_))
end

save(from, to, orders, password) = lock(P.LOCK) do
  d = open_file(from, password)
  word = lock_word(d, from)
  file = objects(d)
  old = page_list(file)
  pages, used, guests = Ref_[], Set{Int}(), Dict{String,Guest}()
  specs = list(orders, "pages")
  isempty(specs) && append!(pages, old)
  for spec in specs
    n, path = round(Int, num(spec, "source_index")), str(spec, "source_path")
    page = if yes(spec, "blank") || n <= 0
      blank_page!(file, num(spec, "width", 612.0), num(spec, "height", 792.0))
    elseif !isempty(path) && abspath(path) != abspath(from)
      take_page!(file, get!(() -> Guest(file, objects(open_file(path, ""))), guests, abspath(path)), n)
    else
      1 <= n <= length(old) || fail("Page index $n out of range (1..$(length(old)))")
      n in used ? twin!(file, old[n]) : (push!(used, n); old[n])
    end
    about = follow(file, page)
    about["Rotate"] = quarter(num(spec, "rotation"))
    crop = box_of(get(spec, "crop_box", nothing))
    if crop !== nothing && crop[3] > 0 && crop[4] > 0
      about["CropBox"] = corners(crop)
    elseif yes(spec, "reset_crop")
      delete!(about, "CropBox")
    end
    push!(pages, page)
  end
  drop_others!(file, old, pages)
  for (key, name) in (("Title", "title"), ("Author", "author"))
    isempty(str(orders, name)) && continue
    look(file, file.info, key) isa Text || follow(file, file.info) isa Dict_ || (file.info = add!(file, Dict_()))
    follow(file, file.info)[key] = O.text(str(orders, name))
  end
  pen = Pen(file)
  if get(orders, "annotations", nothing) isa AbstractVector
    asked = Dict{Int,Vector{Any}}()
    foreach(a -> push!(get!(() -> Any[], asked, round(Int, num(a, "page", 1.0))), a), orders["annotations"])
    for (n, p) in enumerate(pages)
      set_marks!(pen, p, isempty(specs) ? n : round(Int, num(specs[n], "source_index")), get(asked, n, Any[]))
    end
  end
  fill_form!(pen, pages, list(orders, "fields"))
  user, owner = str(orders, "user_password"), str(orders, "owner_password")
  yes(orders, "remove_password") ? finish(file, to) : isempty(user) && isempty(owner) ? finish(file, to, word) : finish(file, to, user; owner)
  Dict{String,Any}("ok" => true, "pages" => length(pages))
end

flatten(from, to, password) = lock(P.LOCK) do
  d = open_file(from, password)
  file = objects(d)
  pages = page_list(file)
  pen = Pen(file)
  links = map(pages) do p
    page = follow(file, p)
    for a in notes(file, page)
      w = follow(file, a)
      kind_of(file, w) == "Widget" && look(file, w, "AP", "N") === nothing && draw_field!(pen, w, field_kind(file, w))
    end
    Any[a for a in notes(file, page) if kind_of(file, follow(file, a)) == "Link"]
  end
  # The library doesn't draw a link. It would drop it, so the links are put back on the flat pages.
  flat = P.load(O.write_file(file))
  flat === nothing && fail("The PDF engine couldn't read this file")
  out = try
    P.flatten!(flat)
    objects(flat)
  finally
    P.close!(flat)
  end
  made = page_list(out)
  c = Copier(out, file)
  foreach((a, b) -> c.done[a.n] = b, pages, made)
  for (p, l) in zip(made, links)
    set_notes!(follow(out, p), Any[copied!(c, a) for a in l])
  end
  delete!(O.root(out), "AcroForm")
  finish(out, to)
  Dict{String,Any}("ok" => true, "pages" => length(made))
end

"The page numbers that `csv` has, each from 1 to `most`"
page_numbers(csv, most) = begin
  out = map(filter(!isempty, strip.(split(csv, ',')))) do part
    n = tryparse(Int, part)
    (n !== nothing && 1 <= n <= most) ? n : fail("Invalid page number '$part' (valid range: 1..$most)")
  end
  isempty(out) ? fail("No page numbers specified") : out
end

extract(from, to, csv, password) = lock(P.LOCK) do
  d = open_file(from, password)
  file = objects(d)
  old = page_list(file)
  used = Set{Int}()
  pages = Ref_[n in used ? twin!(file, old[n]) : (push!(used, n); old[n]) for n in page_numbers(csv, length(old))]
  drop_others!(file, old, pages)
  finish(file, to)
  Dict{String,Any}("ok" => true, "pages" => length(pages))
end

# --- pages as pictures ----------------------------------------------------------------------------------------------

"Draw page `n` of an open file at `dpi` dots to the inch: its pixels, and how many go across and down"
raster(d, n, dpi; notes=true) = begin
  pw, ph = P.size(d, n)
  k = dpi / 72
  # A page as big as a wall would need more memory than the computer has
  k = min(k, sqrt(120_000_000 / (pw * ph)))
  w, h = max(1, ceil(Int, pw * k)), max(1, ceil(Int, ph * k))
  out = Vector{UInt32}(undef, w * h)
  P.draw!(out, d, n, w, h, 0, 0, w, h; notes) || fail("The PDF engine couldn't draw page $n")
  out, w, h
end

"The steps that lay a picture over all of the page that shows"
lay_picture!(s::Steps, file, page, ref::Ref_) = begin
  w, h = shown_size(file, page)
  m = P.times((w, 0.0, 0.0, h, 0.0, 0.0), back(to_shown(file, page)))
  print(s, "q ", join(number.(m), ' '), " cm /", need!(s, "XObject", "I$(ref.n)", ref), " Do Q")
end

"Make the steps of `s` all that the page draws. Only what says how big it is and how it's turned stays, and its `marks`."
replace_page!(file, ref::Ref_, s::Steps, marks) = begin
  page = follow(file, ref)
  made = Dict_(k => page[k] for k in ("Type", "Parent", "MediaBox", "CropBox", "Rotate") if haskey(page, k))
  made["Resources"] = s.needs
  made["Contents"] = add!(file, O.stream(take!(s.io)))
  set_notes!(made, marks)
  file.objects[ref.n] = made
end

"Draw the steps of `s` after what the page already draws"
add_to_page!(file, page::Dict_, s::Steps) = begin
  old = look(file, page, "Contents")
  old = old isa Vector ? old : haskey(page, "Contents") ? Any[page["Contents"]] : Any[]
  res = look(file, page, "Resources")
  res = res isa Dict_ ? copy(res) : Dict_()
  # The page can have a font or a picture with the same name already, so the new things are in a drawing of their own
  box = shown_box(file, page)
  ref = add!(file, drawing(s, box))
  xs = look(file, res, "XObject")
  res["XObject"] = merge(xs isa Dict_ ? xs : Dict_(), Dict_("LadderX$(ref.n)" => ref))
  page["Resources"] = res
  page["Contents"] = Any[add!(file, O.stream("q\n")); old; add!(file, O.stream("\nQ q /LadderX$(ref.n) Do Q\n"))]
  nothing
end

"The words of a page that a search finds, as runs and their boxes. `gone` says which letters aren't there any more."
hidden_words!(s::Steps, w::P.Words, gone=_ -> false) = begin
  for line in w.lines
    from = 0
    flush(to) = begin
      if from != 0
        words, box = said(w, from:to), letters_box(w, from:to)
        (isempty(words) || box === nothing) || hide!(s, words, box, 90 * mod(round(Int, rad2deg(w.angles[from]) / 90), 4))
      end
      from = 0
    end
    for i in line
      b = w.boxes[i]
      if !P.blank(b) && gone((b[1], b[2], b[3] - b[1], b[4] - b[2]))
        flush(i - 1)
      elseif from == 0
        from = i
      end
    end
    flush(last(line))
  end
  s
end

"""
Take out what the file would still say of a page that something was taken off: a
list of its words for screen readers. The outline can point into that list, so
each part of it goes.
"""
forget_structure!(file) = begin
  todo = Any[get(O.root(file), "StructTreeRoot", nothing)]
  while !isempty(todo)
    x = pop!(todo)
    d = follow(file, x)
    x isa Ref_ && (file.objects[x.n] = nothing)
    d isa Vector ? append!(todo, d) : d isa Dict_ && push!(todo, get(d, "K", nothing))
  end
  foreach(k -> delete!(O.root(file), k), ("StructTreeRoot", "MarkInfo"))
end

"""
The file with only the marks on its pages that `which(page number, box)` picks,
open in the library, so that they're drawn with the page and the others aren't
"""
with_marks(draw, file, pages, which) = begin
  were = [get(follow(file, p), "Annots", nothing) for p in pages]
  for (n, p) in enumerate(pages)
    page = follow(file, p)
    set_notes!(page, Any[a for a in notes(file, page) if which(n, something(rect(file, get(follow(file, a), "Rect", nothing)), (0.0, 0.0, 0.0, 0.0)))])
  end
  bytes = O.write_file(file)
  for (p, a) in zip(pages, were)
    a === nothing ? delete!(follow(file, p), "Annots") : (follow(file, p)["Annots"] = a)
  end
  d = P.load(bytes)
  d === nothing && fail("The PDF engine couldn't read this file")
  try
    P.flatten!(d)        # the library leaves a form field out of a drawing until it's a part of the page
    draw(d)
  finally
    P.close!(d)
  end
end

"The boxes that `items` ask for on each page"
by_page(items, most, what) = begin
  out = Dict{Int,Vector{Tuple{Rect,Any}}}()
  for item in items
    n = round(Int, num(item, "page"))
    1 <= n <= most || fail("$what page index $n out of range (1..$most)")
    r = box_of(get(item, "rect", nothing))
    r === nothing && continue
    r = upright(r)
    r[3] > 0 && r[4] > 0 && push!(get!(() -> Tuple{Rect,Any}[], out, n), (r, item))
  end
  out
end

"The pixels that the box `r` of the page covers in a picture of it, `w` by `h`"
pixels_of(file, page, r::Rect, w, h) = begin
  pw, ph = shown_size(file, page)
  b = through(to_shown(file, page), r)
  x(v) = v / pw * w
  y(v) = h - v / ph * h
  clamp(floor(Int, x(b[1])) + 1, 1, w):clamp(ceil(Int, x(b[1] + b[3])), 1, w), clamp(floor(Int, y(b[2] + b[4])) + 1, 1, h):clamp(ceil(Int, y(b[2])), 1, h)
end

redact(from, to, orders, password) = lock(P.LOCK) do
  isempty(str(orders, "password")) || (password = str(orders, "password"))
  d = open_file(from, password)
  word = lock_word(d, from)
  file = objects(d)
  pages = page_list(file)
  same_pages(d, pages)
  boxes = by_page(list(orders, "redactions"), length(pages), "Redaction")
  hit(n, r) = haskey(boxes, n) && any(b -> meets(b[1], r), boxes[n])
  pen = Pen(file)
  gone = Set{Int}()
  # One page after the other, as the picture of each takes 35 MB
  isempty(boxes) || with_marks(file, pages, hit) do with
    for n in sort!(collect(keys(boxes)))
      pixels, w, h = raster(with, n, 300.0)
      page = follow(file, pages[n])
      s = Steps(pen)
      for (r, item) in boxes[n]
        c = something(rgb(str(item, "color", "#000000")), (0.0, 0.0, 0.0))
        value = 0xff000000 | UInt32(round(Int, 255c[1])) << 16 | UInt32(round(Int, 255c[2])) << 8 | UInt32(round(Int, 255c[3]))
        xs, ys = pixels_of(file, page, r, w, h)
        for y in ys, x in xs
          pixels[(y-1)*w+x] = value
        end
      end
      lay_picture!(s, file, page, add!(file, exact_picture(pixels, w, h)))
      for (r, item) in boxes[n]
        label = String(strip(str(item, "label")))
        (isempty(label) || r[3] <= 4 || r[4] <= 4) && continue
        c = something(rgb(str(item, "color", "#000000")), (0.0, 0.0, 0.0))
        ink = 0.299c[1] + 0.587c[2] + 0.114c[3] < 0.5 ? (1.0, 1.0, 1.0) : (0.0, 0.0, 0.0)
        size = clamp(r[4] * 0.72, 4.0, 18.0)
        long = wide("Helvetica-Bold", size, label)
        long > 0.9r[3] && (size = max(4.0, size * 0.9r[3] / long))
        up, down = reach("Helvetica-Bold") .* size
        write!(s, label, "Helvetica-Bold", size, r[1] + (r[3] - wide("Helvetica-Bold", size, label)) / 2, r[2] + (r[4] - up + down) / 2, ink)
      end
      under(a) = hit(n, something(rect(file, get(follow(file, a), "Rect", nothing)), (0.0, 0.0, 0.0, 0.0)))
      union!(gone, (a.n for a in notes(file, page) if a isa Ref_ && under(a)))
      replace_page!(file, pages[n], s, Any[a for a in notes(file, page) if !under(a)])
    end
  end
  if !isempty(boxes)
    forget_structure!(file)
    forget_marks!(file, pages, gone)
    prune_form!(file, on_pages(file, pages))
    form = look(file, O.root(file), "AcroForm")
    form isa Dict_ && delete!(form, "XFA")
  end
  finish(file, to, word)
  Dict{String,Any}("ok" => true, "pages_redacted" => Any[sort!(collect(keys(boxes)))...])
end

"The colour round a box of a picture: the middle one of what lies just outside it"
ground_colour(pixels, w, h, xs, ys) = begin
  found = UInt32[]
  see(x, y) = 1 <= x <= w && 1 <= y <= h && push!(found, pixels[(y-1)*w+x])
  for t in range(0, 1; length=7)
    x, y = round(Int, first(xs) + t * (length(xs) - 1)), round(Int, first(ys) + t * (length(ys) - 1))
    see(x, first(ys) - 3); see(x, last(ys) + 3); see(first(xs) - 3, y); see(last(xs) + 3, y)
  end
  isempty(found) && return 0xffffffff
  mid(shift) = sort!([(c >> shift) & 0xff for c in found])[length(found) ÷ 2 + 1]
  0xff000000 | mid(16) << 16 | mid(8) << 8 | mid(0)
end

edit_text(from, to, orders, password) = lock(P.LOCK) do
  isempty(str(orders, "password")) || (password = str(orders, "password"))
  d = open_file(from, password)
  word = lock_word(d, from)
  file = objects(d)
  pages = page_list(file)
  same_pages(d, pages)
  edits = by_page(list(orders, "edits"), length(pages), "Text edit")
  pen = Pen(file)
  for (n, items) in edits
    page = follow(file, pages[n])
    w = P.words(from, n)
    # The page's marks and fields stay on it, so the picture is of the page alone
    pixels, across, down = raster(d, n, 300.0; notes=false)
    spots = [pixels_of(file, page, grown(r, 0.5), across, down) for (r, _) in items]
    grounds = [ground_colour(pixels, across, down, s...) for s in spots]
    for ((xs, ys), c) in zip(spots, grounds), y in ys, x in xs
      pixels[(y-1)*across+x] = c
    end
    s = Steps(pen)
    lay_picture!(s, file, page, add!(file, exact_picture(pixels, across, down)))
    hidden_words!(s, w, b -> any(i -> meets(grown(i[1], 0.5), b), items))
    for (r, item) in items
      text = str(item, "replacement")
      isempty(text) && continue
      font, size = usual_font(str(item, "font_name", "Helvetica")), max(4.0, num(item, "font_size", 12.0))
      c = something(rgb(str(item, "color", "#000000")), (0.0, 0.0, 0.0))
      up, low = reach(font) .* size
      lines = split(replace(text, "\r\n" => '\n', '\r' => '\n', '\t' => "    "), '\n')
      y = length(lines) == 1 ? r[2] + low : r[2] + r[4] - up
      for (i, line) in enumerate(lines)
        write!(s, String(line), font, size, r[1], y - (i - 1) * size * 1.2, c)
      end
    end
    replace_page!(file, pages[n], s, notes(file, page))
  end
  isempty(edits) || forget_structure!(file)
  finish(file, to, word)
  Dict{String,Any}("ok" => true, "pages_edited" => Any[sort!(collect(keys(edits)))...])
end

"How many bytes of the file are there for the page `ref`, of what `seen` hasn't counted"
page_bytes(file, ref::Ref_, others::Set{Int}) = begin
  seen, todo, total = Set{Int}((ref.n,)), Int[ref.n], 0
  while !isempty(todo)
    x = O.object(file, pop!(todo))
    x isa Stream && (total += length(x.bytes))
    O.pointers(x isa Dict_ ? Dict_(k => v for (k, v) in x if k != "Parent" && k != "Annots") : x) do r
      r.n in seen || r.n in others || (push!(seen, r.n); push!(todo, r.n))
    end
  end
  total
end

compress(from, to, dpi, quality, password) = lock(P.LOCK) do
  d = open_file(from, password)
  word = lock_word(d, from)
  file = objects(d)
  pages = page_list(file)
  same_pages(d, pages)
  all = Set(p.n for p in pages)
  pen = Pen(file)
  for (n, p) in enumerate(pages)
    page = follow(file, p)
    pixels, w, h = raster(d, n, max(36.0, dpi); notes=false)
    bytes = jpeg(pixels, w, h, quality)
    (isempty(bytes) || length(bytes) + 1024 >= page_bytes(file, p, all)) && continue
    s = Steps(pen)
    lay_picture!(s, file, page, add!(file, jpeg_picture(bytes, w, h)))
    # The page is a picture now, and its words can still be found
    hidden_words!(s, P.words(from, n))
    replace_page!(file, p, s, notes(file, page))
  end
  was = filesize(from)
  bytes = finish(file, to, word)
  Dict{String,Any}("original_bytes" => was, "compressed_bytes" => length(bytes))
end

ocr(from, to, csv, password) = lock(P.LOCK) do
  find = word_finder()
  find === nothing && fail(Sys.islinux() ? "To find words in scanned pages, install the program tesseract. Most systems call its package tesseract-ocr." :
                           Sys.iswindows() ? "Windows has no language that it can read in pictures. Settings > Time & language > Language & region adds one." :
                                             "This system can't find words in pictures")
  d = open_file(from, password)
  word = lock_word(d, from)
  file = objects(d)
  pages = page_list(file)
  same_pages(d, pages)
  which = isempty(csv) ? collect(1:length(pages)) : page_numbers(csv, length(pages))
  pen = Pen(file)
  total, done = 0, Int[]
  P.keep(d) do; for n in which
    page = follow(file, pages[n])
    pixels, w, h = raster(d, n, 250.0)
    unlock(P.LOCK)          # finding the words takes a second or more, and the window draws meanwhile
    found = try find(pixels, w, h) finally lock(P.LOCK) end
    push!(done, n)
    isempty(found) && continue
    pw, ph = shown_size(file, page)
    s = Steps(pen)
    turn = turned(file, page)
    for (words, x, y, ww, hh) in found
      total += length(split(words))
      r = through(back(to_shown(file, page)), (x / w * pw, ph - (y + hh) / h * ph, ww / w * pw, hh / h * ph))
      hide!(s, words, r, turn)
    end
    add_to_page!(file, page, s)
  end; end
  finish(file, to, word)
  Dict{String,Any}("pages_ocr" => Any[done...], "words_found" => total)
end

# --- files for the tests ------------------------------------------------------------------------------------------------

make_form(path) = begin
  file = O.File()
  pen = Pen(file)
  black = (0.0, 0.0, 0.0)
  make(lines) = begin
    s = Steps(pen)
    fill!_(s, (1.0, 1.0, 1.0)); step!(s, "re", 0, 0, 612, 792); step!(s, "f")
    foreach(((t, font, size, x, y),) -> write!(s, t, font, size, x, y, black), lines)
    add!(file, Dict_("Type" => Name("Page"), "MediaBox" => Any[0, 0, 612, 792], "Resources" => s.needs, "Contents" => add!(file, O.stream(take!(s.io)))))
  end
  h, b = "Helvetica", "Helvetica-Bold"
  one = make([("Ladder Application Form", b, 20, 72, 730), ("Public Header", h, 12, 72, 700), ("CONFIDENTIAL SSN: 123-45-6789", h, 12, 72, 676),
    ("Invoice Total: \$100.00", h, 12, 72, 652), ("Full Name:", h, 12, 72, 586), ("Notes:", h, 12, 72, 544), ("Agree:", h, 12, 72, 454), ("Tier:", h, 12, 72, 414),
    ("Basic", h, 11, 174, 414), ("Pro", h, 11, 274, 414), ("Country:", h, 12, 72, 366), ("Signature:", h, 12, 72, 310)])
  two = make([("Page Two Terms and Conditions", b, 16, 72, 720), ("This second page exists for testing multi-page PDF operations.", h, 12, 72, 690)])
  set_pages!(file, [one, two])
  blue, edge = Any[0.96, 0.97, 1.0], Any[0, 0, 0]
  helv = add!(file, Dict_("Type" => Name("Font"), "Subtype" => Name("Type1"), "BaseFont" => Name("Helvetica"), "Encoding" => Name("WinAnsiEncoding")))
  form = Dict_("Fields" => Any[], "DA" => O.text("/Helv 0 Tf 0 g"), "DR" => Dict_("Font" => Dict_("Helv" => helv)))
  O.root(file)["AcroForm"] = add!(file, form)
  widget(r, more...; paper=true) = begin
    d = Dict_("Type" => Name("Annot"), "Subtype" => Name("Widget"), "F" => 4, "P" => one, "Rect" => corners(r), "MK" => Dict_("BC" => edge), "BS" => Dict_("W" => 1), more...)
    paper && (d["MK"]["BG"] = blue)
    d
  end
  size(n) = O.text("/Helv $n Tf 0 g")
  fields = [
    widget((150, 580, 260, 24), "FT" => Name("Tx"), "T" => O.text("full_name"), "TU" => O.text("Full Name"), "DA" => size(12)),
    widget((150, 490, 260, 72), "FT" => Name("Tx"), "T" => O.text("notes"), "TU" => O.text("Notes"), "DA" => size(11), "Ff" => 1 << 12),
    widget((150, 450, 18, 18), "FT" => Name("Btn"), "T" => O.text("agree"), "TU" => O.text("Agree to Terms"), "AS" => Name("Off"), "Opt" => Any[O.text("Yes")]; paper=false)]
  tier = Dict_("FT" => Name("Btn"), "Ff" => (1 << 15) | (1 << 14), "T" => O.text("tier"), "V" => Name("Off"), "Kids" => Any[])
  tier_ref = add!(file, tier)
  radios = [widget((x, 410, 18, 18), "TU" => O.text("$name Tier"), "AS" => Name("Off"), "Opt" => Any[O.text(name)], "Parent" => tier_ref; paper=false) for (x, name) in ((150, "Basic"), (250, "Pro"))]
  last = [
    widget((150, 360, 180, 24), "FT" => Name("Ch"), "T" => O.text("country"), "TU" => O.text("Country"), "DA" => size(12), "Ff" => 1 << 17,
           "Opt" => Any[O.text(c) for c in ("Australia", "Canada", "UK", "USA")]),
    widget((150, 290, 260, 50), "FT" => Name("Sig"), "T" => O.text("signature"), "TU" => O.text("Applicant Signature"); paper=false)]
  refs = IdDict(d => add!(file, d) for d in [fields; radios; last])
  foreach(d -> draw_field!(pen, d, field_kind(file, d)), [fields; radios; last])
  foreach(d -> delete!(d, "Opt"), [fields[3]; radios])
  append!(tier["Kids"], [refs[d] for d in radios])
  append!(form["Fields"], [refs[fields[1]], refs[fields[2]], refs[fields[3]], tier_ref, refs[last[1]], refs[last[2]]])
  follow(file, one)["Annots"] = Any[refs[d] for d in [fields; radios; last]]
  link = Dict_("Type" => Name("Annot"), "Subtype" => Name("Link"), "Rect" => Any[72, 650, 252, 670], "A" => Dict_("S" => Name("URI"), "URI" => O.text("https://julialang.org")))
  follow(file, two)["Annots"] = Any[add!(file, link)]
  top = Dict_("Type" => Name("Outlines"))
  top_ref = O.root(file)["Outlines"] = add!(file, top)
  a = Dict_("Title" => O.text("Page 1"), "Dest" => Any[one, Name("Fit")], "Parent" => top_ref)
  b2 = Dict_("Title" => O.text("Page 2"), "Dest" => Any[two, Name("Fit")], "Parent" => top_ref)
  top["First"], top["Last"] = a["_"], b2["_"] = add!(file, a), add!(file, b2)
  a["Next"], b2["Prev"] = pop!(b2, "_"), pop!(a, "_")
  top["Count"] = 2
  file.info = add!(file, Dict_("Title" => O.text("Ladder Test Form"), "Author" => O.text("Ladder")))
  write_beside(path, O.write_file(file))
  Dict{String,Any}("ok" => true, "path" => path)
end

make_scan(path) = begin
  file = O.File()
  s = Steps(Pen(file))
  write!(s, "SCANNED RECEIPT", "Helvetica-Bold", 36, 72, 620, (0.0, 0.0, 0.0))
  write!(s, "TOTAL 42.50", "Helvetica-Bold", 36, 72, 550, (0.0, 0.0, 0.0))
  page = add!(file, Dict_("Type" => Name("Page"), "MediaBox" => Any[0, 0, 612, 792], "Resources" => s.needs, "Contents" => add!(file, O.stream(take!(s.io)))))
  set_pages!(file, [page])
  lock(P.LOCK) do
    d = P.load(O.write_file(file))
    pixels, w, h = raster(d, 1, 200.0)
    P.close!(d)
    t = Steps(Pen(file))
    lay_picture!(t, file, follow(file, page), add!(file, exact_picture(pixels, w, h)))
    replace_page!(file, page, t, Any[])
  end
  write_beside(path, O.write_file(file))
  Dict{String,Any}("ok" => true, "path" => path)
end
