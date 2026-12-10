# The 2D drawings of a SolidCraft design: the sheets that a workshop works
# from, with views of the part, its dimensions, a border and a title block.
#
# SolidCraft makes them. A design's file keeps its drawings, and SolidCraft's
# hidden program draws a sheet of one from the design as it is now, so a
# dimension always says what the model measures. Ladder asks the program for
# the sheet as SVG, reads the few kinds of mark that SolidCraft writes there,
# and draws them itself, so the sheet is sharp at any size and takes the
# colour of the page's text:
#
#     j = start("bracket.sc")        # the program opens the design and draws its first sheet
#     settle!(j)                     # a test waits. A window calls `tick!(j)` in each frame.
#     j.sheet                        # the Sheet, or nothing with `j.problem` saying why
#     paint!(ctx, j.sheet, (0, 0, 840, 594), colour)
#     free!(j.sheet)
#
# A design with no drawing of its own gets one that's made for the moment, on
# an A3 sheet with SolidCraft's standard views: front, top, right and a
# pictorial view. It's never saved.
#
# `start` can give the design's parameters other values first, as a page's
# numbers do for a design in a `view` block: see `Designs.changes`. The file
# keeps its own.
#
# A sheet's marks are in groups, each the marks of one thing: a view, a
# dimension, the border, the title block. `part(sheet, about, names)` gives
# only the groups of the views with those names, and the box round them, to
# show a view or two without the rest of the sheet.

@use "./engine" => Engines
@use "./design" => Designs
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/MiniFB.jl/skia" sk_color
@use Colors: Colorant, RGBA, red, green, blue, alpha
@use Base64: base64decode, base64encode
@use Skia

"A line or a filled shape of a sheet, as SVG writes its outline, in mm from the sheet's top left corner"
struct Mark
  d::String
  wide::Float32                   # how wide its line is in mm, or 0 for a shape that's filled
  evenodd::Bool                   # a filled shape with holes
  dash::Vector{Float32}           # the lengths of a dashed line's dashes and gaps, or none
  offset::Float32                 # how far into its dashes the line starts
  colour::Union{Nothing,RGBA{Float64}}   # nothing for black, which is drawn in the colour of the page's text
end

"A picture on a sheet, like a shaded view: the bytes of its file, and its left, top, width and height in mm"
struct Picture
  box::NTuple{4,Float64}
  bytes::Vector{UInt8}
end

"The marks of one thing on a sheet. `kind` is view, dimension, view_label, drawing_border, title_block and so on, and `object` is the thing's number."
struct Group
  kind::String
  object::String
  marks::Vector{Union{Mark,Picture}}
end

"A sheet of a drawing, read from SolidCraft's SVG"
mutable struct Sheet
  size::Tuple{Float64,Float64}        # its width and height in mm
  groups::Vector{Group}
  made::Vector{Vector{Ptr{Cvoid}}}    # Skia's path or picture of each mark, once it has been drawn
  boxes::Vector{Any}                  # the box round each group, in mm, or nothing for a group with no marks
  pid::Int                            # the process that made them. A built app starts with the sheets of its build, whose paths are gone.
end

Sheet(size, groups) = Sheet(size, groups, Vector{Ptr{Cvoid}}[], Any[], 0)

# --- reading the SVG -------------------------------------------------------------------
#
# SolidCraft writes a small part of SVG: groups with `data-kind` and
# `data-object`, paths, and pictures as data in the file. Words are outlines,
# as paths. A mark takes what it doesn't say from its group, and the group from
# the file's first tag.

"The attributes of the tag whose text, after its name, is `s[from:to]`"
attributes(s::AbstractString, from::Int, to::Int) = begin
  out = Dict{String,SubString{String}}()
  i = from
  while i <= to
    eq = findnext('=', s, i)
    (eq === nothing || eq > to) && break
    name = strip(SubString(s, i, prevind(s, eq)))
    open = nextind(s, eq)
    (open <= to && s[open] in ('"', '\'')) || break
    close = findnext(s[open], s, nextind(s, open))
    (close === nothing || close > to) && break
    out[String(name)] = SubString(s, nextind(s, open), prevind(s, close))
    i = nextind(s, close)
  end
  out
end

"A number of an attribute, without its unit, or `otherwise`"
number(text, otherwise=0.0) = begin
  text === nothing && return otherwise
  m = match(r"^\s*(-?[\d.]+(?:e-?\d+)?)", text)
  m === nothing ? otherwise : something(tryparse(Float64, m[1]), otherwise)
end

"The colour that `text` says, like #000 or #1a2b3c: nothing for black and for a colour that this can't read, or :none"
colour_of(text) = begin
  t = lowercase(strip(text))
  t == "none" && return :none
  m = match(r"^#([0-9a-f]{3}|[0-9a-f]{6})$", t)
  m === nothing && return nothing
  h = length(m[1]) == 3 ? join(c^2 for c in m[1]) : m[1]
  r, g, b = (parse(Int, h[i:i+1], base=16) / 255 for i in (1, 3, 5))
  r == g == b == 0 ? nothing : RGBA{Float64}(r, g, b, 1.0)
end

"The marks that the tag `path` makes, with what it and the tags round it say in `a`: a filled shape, a line, or both"
marks_of(a) = begin
  d = get(a, "d", nothing)
  d === nothing && return Mark[]
  out = Mark[]
  fill = colour_of(get(a, "fill", "none"))
  fill === :none || push!(out, Mark(String(d), 0f0, get(a, "fill-rule", "") == "evenodd", Float32[], 0f0, fill))
  stroke = colour_of(get(a, "stroke", "none"))
  if stroke !== :none
    dash = Float32[x for x in (tryparse(Float32, t) for t in split(get(a, "stroke-dasharray", ""), r"[\s,]+", keepempty=false)) if x !== nothing]
    (isodd(length(dash)) || all(iszero, dash)) && empty!(dash)
    push!(out, Mark(String(d), Float32(number(get(a, "stroke-width", nothing), 1.0)), false, dash, Float32(number(get(a, "stroke-dashoffset", nothing))), stroke))
  end
  out
end

"The picture that the tag `image` makes, or nothing when its bytes aren't in the file"
picture_of(a) = begin
  href = get(a, "href", get(a, "xlink:href", nothing))
  href === nothing && return nothing
  at = findfirst(";base64,", href)
  (startswith(href, "data:image/") && at !== nothing) || return nothing
  bytes = try base64decode(SubString(href, last(at) + 1)) catch; return nothing end
  Picture((number(get(a, "x", nothing)), number(get(a, "y", nothing)), number(get(a, "width", nothing)), number(get(a, "height", nothing))), bytes)
end

"The sheet that `svg`, SolidCraft's SVG of it, draws, or nothing when it isn't SVG"
read_svg(svg::AbstractString) = begin
  s = String(svg)
  size = nothing
  groups = Group[]
  inherited = Dict{String,SubString{String}}[]
  current = nothing        # the group that marks go into, or nothing between groups
  depth = 0                # how many groups are open
  loose() = (push!(groups, Group("", "", Union{Mark,Picture}[])); last(groups))
  i = findfirst('<', s)
  while i !== nothing
    close = findnext('>', s, i)
    close === nothing && break
    if s[nextind(s, i)] == '/'
      # A closing tag: of a group, or of the file
      if startswith(SubString(s, i), "</g")
        depth -= 1
        isempty(inherited) || pop!(inherited)
        depth <= 0 && (current = nothing)
      end
    elseif !(s[nextind(s, i)] in ('?', '!'))
      stop = something(findnext(c -> isspace(c) || c == '>' || c == '/', s, nextind(s, i)), close)
      name = SubString(s, nextind(s, i), prevind(s, stop))
      own = attributes(s, stop, prevind(s, close))
      a = isempty(inherited) ? own : merge(last(inherited), own)
      if name == "svg"
        box = split(get(own, "viewBox", ""))
        length(box) == 4 && (size = (number(box[3]), number(box[4])))
        size === nothing && (size = (number(get(own, "width", nothing)), number(get(own, "height", nothing))))
        push!(inherited, own)
      elseif name == "g"
        depth += 1
        push!(inherited, a)
        if depth == 1
          push!(groups, Group(String(get(own, "data-kind", "")), String(get(own, "data-object", "")), Union{Mark,Picture}[]))
          current = last(groups)
        end
      elseif name == "path"
        made = marks_of(a)
        isempty(made) || append!((current === nothing ? loose() : current).marks, made)
      elseif name == "image"
        p = picture_of(a)
        p === nothing || push!((current === nothing ? loose() : current).marks, p)
      end
    end
    i = findnext('<', s, close)
  end
  (size === nothing || size[1] <= 0 || size[2] <= 0) && return nothing
  Sheet(size, filter(g -> !isempty(g.marks), groups))
end

# --- Skia's paths ---------------------------------------------------------------------

"Skia's picture of the bytes of a picture's file, or a null pointer"
decoded(bytes::Vector{UInt8}) = begin
  isempty(bytes) && return C_NULL
  data = Skia.sk_data_new_with_copy(bytes, Csize_t(length(bytes)))
  image = Skia.sk_image_new_from_encoded(data)
  Skia.sk_data_unref(data)
  Ptr{Cvoid}(image)
end

"Make Skia's path of each line and shape of `s`, and its picture of each picture, if this process hasn't made them"
ready!(s::Sheet) = begin
  s.pid == getpid() && length(s.made) == length(s.groups) && return s
  s.made = map(s.groups) do g
    map(g.marks) do m
      m isa Picture && return decoded(m.bytes)
      p = Skia.sk_path_new()
      Skia.sk_path_parse_svg_string(p, m.d)
      m.evenodd && Skia.sk_path_set_filltype(p, Skia.SK_PATH_FILLTYPE_EVENODD)
      Ptr{Cvoid}(p)
    end
  end
  s.pid = getpid()
  s.boxes = map(eachindex(s.groups)) do k
    box = nothing
    for (m, p) in zip(s.groups[k].marks, s.made[k])
      b = if m isa Picture
        (m.box[1], m.box[2], m.box[1] + m.box[3], m.box[2] + m.box[4])
      else
        r = Ref(Skia.sk_rect_t(0f0, 0f0, 0f0, 0f0))
        Skia.sk_path_get_bounds(Ptr{Skia.sk_path_t}(p), r)
        half = m.wide / 2
        (r[].left - half, r[].top - half, r[].right + half, r[].bottom + half)
      end
      (b[3] > b[1] || b[4] > b[2]) || continue
      box = box === nothing ? Float64.(b) : (min(box[1], b[1]), min(box[2], b[2]), max(box[3], b[3]), max(box[4], b[4]))
    end
    box
  end
  s
end

"Give back what Skia keeps for `s`. The sheet can be drawn again: its paths are made again then."
free!(s::Sheet) = begin
  if s.pid == getpid()
    for (g, made) in zip(s.groups, s.made), (m, p) in zip(g.marks, made)
      p == C_NULL && continue
      m isa Picture ? Skia.sk_image_unref(Ptr{Skia.sk_image_t}(p)) : Skia.sk_path_delete(Ptr{Skia.sk_path_t}(p))
    end
  end
  s.made = Vector{Ptr{Cvoid}}[]
  s.boxes = Any[]
  s.pid = 0
  s
end
free!(::Nothing) = nothing

# --- a part of a sheet -----------------------------------------------------------------

"Some of the groups of a sheet, and the box round them: its left, top, width and height in mm"
struct Part
  groups::Vector{Int}
  box::NTuple{4,Float64}
end

"All of the sheet `s`"
whole(s::Sheet) = Part(collect(eachindex(s.groups)), (0.0, 0.0, s.size[1], s.size[2]))

const PART_ROOM = 4.0   # mm of room round the views of a part of a sheet

"The kinds of group that are of the sheet, and of none of its views"
const OF_SHEET = ("drawing_border", "title_block", "sheet_image", "parts_list", "revision_table", "revision_tag", "")

"The kinds of group that are of one view, which shows with it or not at all"
const OF_VIEWS = ("view", "dimension", "note", "balloon")

"True when the boxes `a` and `b`, each a left, a top, a right and a bottom, share some room"
overlap(a, b) = a[1] < b[3] && b[1] < a[3] && a[2] < b[4] && b[2] < a[4]

"""
The part of the sheet `s` that shows only the views `views`, of `all` the
views of the sheet: their lines, their dimensions, notes and balloons, their
names, and the marks that views made from them leave on them, like the circle
round a detail. Nothing when the sheet draws none of them.
"""
part(s::Sheet, views, all=views) = begin
  ready!(s)
  ids = Set{String}()
  for v in views
    push!(ids, v.object)
    union!(ids, v.with)
  end
  mine = Set(v.object for v in views)
  joined(a, b) = a === nothing ? b : b === nothing ? a : (min(a[1], b[1]), min(a[2], b[2]), max(a[3], b[3]), max(a[4], b[4]))
  # The box round the lines of the view whose number is `object`
  lines_of(object) = reduce(joined, (s.boxes[k] for (k, g) in enumerate(s.groups) if g.kind == "view" && g.object == object), init=nothing)
  # The views themselves, and what's measured on them
  core, chosen = nothing, Int[]
  for (k, g) in enumerate(s.groups)
    (g.object in ids && g.kind != "view_label" && s.boxes[k] !== nothing) || continue
    push!(chosen, k)
    core = joined(core, s.boxes[k])
  end
  core === nothing && return nothing
  box = core
  for (k, g) in enumerate(s.groups)
    b = s.boxes[k]
    (k in chosen || g.kind in OF_SHEET || b === nothing) && continue
    if g.kind == "view_label"
      # A view's name is beside it. The mark that a view leaves on the view that it was made from goes with that one.
      i = findfirst(v -> v.object == g.object, all)
      from = i === nothing || isempty(all[i].parent) ? nothing : lines_of(all[i].parent)
      on_parent = from !== nothing && overlap(from, b)
      (on_parent ? all[i].parent in mine : g.object in mine) || continue
      box = joined(box, b)
    else
      # A mark of the sheet's own, like a centre line, shows where it lies on these views
      (g.kind in OF_VIEWS || !(b[1] >= core[1] && b[2] >= core[2] && b[3] <= core[3] && b[4] <= core[4])) && continue
    end
    push!(chosen, k)
  end
  left, top = max(box[1] - PART_ROOM, 0.0), max(box[2] - PART_ROOM, 0.0)
  right, bottom = min(box[3] + PART_ROOM, s.size[1]), min(box[4] + PART_ROOM, s.size[2])
  Part(sort!(chosen), (left, top, right - left, bottom - top))
end

# --- drawing a sheet --------------------------------------------------------------------

const LEAST_LINE = 0.7   # the thinnest that a line is drawn, in pixels of the screen

"How many of the screen's pixels a px is wide on the canvas `ctx`"
density(ctx) = begin
  m = Ref(Skia.sk_matrix_t(1f0, 0f0, 0f0, 0f0, 1f0, 0f0, 0f0, 0f0, 1f0))
  Skia.sk_canvas_get_total_matrix(ctx, m)
  d = sqrt(abs(m[].scaleX * m[].scaleY - m[].skewX * m[].skewY))
  isfinite(d) && d > 0 ? Float64(d) : 1.0
end

const SAMPLING = Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0), Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_LINEAR)

"""
Draw the part `p` of the sheet `s` on the canvas `ctx`, to fill the box `to`:
a left, a top, a width and a height in px. What the sheet has in black is
drawn in `ink`, the colour of the page's text. A line is never thinner than
`LEAST_LINE` pixels of the screen, so a big sheet that's drawn small keeps
its thin lines.
"""
paint!(ctx, s::Sheet, to, ink::Colorant, p::Part=whole(s)) = begin
  ready!(s)
  (p.box[3] > 0 && p.box[4] > 0 && to[3] > 0 && to[4] > 0) || return nothing
  k = Float64(to[3]) / p.box[3]
  least = Float32(LEAST_LINE / (k * density(ctx)))
  black = sk_color(convert(RGBA{Float64}, ink))
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
  Skia.sk_paint_set_stroke_join(paint, Skia.sk_stroke_join_t(1))
  Skia.sk_canvas_save(ctx)
  try
    Skia.sk_canvas_translate(ctx, Float32(to[1]), Float32(to[2]))
    Skia.sk_canvas_scale(ctx, Float32(k), Float32(Float64(to[4]) / p.box[4]))
    Skia.sk_canvas_translate(ctx, -Float32(p.box[1]), -Float32(p.box[2]))
    for g in p.groups, (m, made) in zip(s.groups[g].marks, s.made[g])
      made == C_NULL && continue
      if m isa Picture
        from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(Skia.sk_image_get_width(Ptr{Skia.sk_image_t}(made))), Float32(Skia.sk_image_get_height(Ptr{Skia.sk_image_t}(made)))))
        onto = Ref(Skia.sk_rect_t(Float32(m.box[1]), Float32(m.box[2]), Float32(m.box[1] + m.box[3]), Float32(m.box[2] + m.box[4])))
        Skia.sk_paint_set_color(paint, 0xff000000)
        Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(0))
        Skia.sk_canvas_draw_image_rect(ctx, Ptr{Skia.sk_image_t}(made), from, onto, Ref(SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_FAST)
        continue
      end
      Skia.sk_paint_set_color(paint, m.colour === nothing ? black : sk_color(m.colour))
      if m.wide > 0
        Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(1))
        Skia.sk_paint_set_stroke_width(paint, max(m.wide, least))
        if !isempty(m.dash)
          effect = Skia.sk_path_effect_create_dash(m.dash, Int32(length(m.dash)), m.offset)
          Skia.sk_paint_set_path_effect(paint, effect)
          Skia.sk_path_effect_unref(effect)
        end
      else
        Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(0))
      end
      Skia.sk_canvas_draw_path(ctx, Ptr{Skia.sk_path_t}(made), paint)
      isempty(m.dash) || Skia.sk_paint_set_path_effect(paint, C_NULL)
    end
  finally
    Skia.sk_canvas_restore(ctx)
    Skia.sk_paint_delete(paint)
  end
  nothing
end

"""
A picture of the part `p` of the sheet `s`, `wide` by `high` pixels, drawn in
`ink` on nothing: Skia's picture, which the caller gives back with
`Skia.sk_image_unref`, or a null pointer when there's no room for it. A page
draws this in each frame in place of the sheet's thousands of lines.
"""
picture(s::Sheet, p::Part, wide::Int, high::Int, ink::Colorant) = begin
  (wide > 0 && high > 0) || return C_NULL
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, wide, high))
  GC.@preserve info begin
    surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    surface == C_NULL && return C_NULL
    canvas = Skia.sk_surface_get_canvas(surface)
    Skia.sk_canvas_clear(canvas, 0x00000000)
    paint!(canvas, s, (0, 0, wide, high), ink, p)
    image = Skia.sk_surface_make_image_snapshot(surface)
    Skia.sk_surface_unref(surface)
    Ptr{Cvoid}(image)
  end
end

# --- the lines under the mouse -----------------------------------------------------------

"""
The mark of the group `g` of the sheet `s` that's a line within `reach` mm of
the point `(x, y)`, in mm from the sheet's top left corner: its number in the
group, or nothing. Of several, it's the one that's nearest.
"""
near_mark(s::Sheet, g::Int, x, y, reach) = begin
  ready!(s)
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(1))
  Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
  best, nearest = nothing, Inf
  try
    for (k, (m, p)) in enumerate(zip(s.groups[g].marks, s.made[g]))
      (m isa Mark && m.wide > 0 && p != C_NULL) || continue
      r = Ref(Skia.sk_rect_t(0f0, 0f0, 0f0, 0f0))
      Skia.sk_path_get_bounds(Ptr{Skia.sk_path_t}(p), r)
      b = r[]
      (b.left - reach <= x <= b.right + reach && b.top - reach <= y <= b.bottom + reach) || continue
      # The nearest of those that the point is in, when each is drawn as wide as `reach` on each side, then half that, and so on
      for wide in (2reach, reach, reach / 2, reach / 4)
        Skia.sk_paint_set_stroke_width(paint, Float32(wide))
        out = Skia.sk_path_new()
        inside = Skia.sk_paint_get_fill_path(paint, Ptr{Skia.sk_path_t}(p), out, C_NULL, 1f0) && Skia.sk_path_contains(out, Float32(x), Float32(y))
        Skia.sk_path_delete(out)
        inside || break
        wide / 2 < nearest && ((best, nearest) = (k, wide / 2))
      end
    end
  finally
    Skia.sk_paint_delete(paint)
  end
  best
end

"""
Draw the marks `which` of the sheet `s`, each `(group, mark)`, on the canvas
`ctx` as `paint!` draws the sheet in the box `to`, in `ink` and `more` px
wider, so that they stand out over the sheet.
"""
paint_marks!(ctx, s::Sheet, which, to, ink::Colorant; more=2.0) = begin
  ready!(s)
  isempty(which) && return nothing
  k = Float64(to[3]) / s.size[1]
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
  Skia.sk_paint_set_stroke_join(paint, Skia.sk_stroke_join_t(1))
  Skia.sk_paint_set_color(paint, sk_color(convert(RGBA{Float64}, ink)))
  Skia.sk_canvas_save(ctx)
  try
    Skia.sk_canvas_translate(ctx, Float32(to[1]), Float32(to[2]))
    Skia.sk_canvas_scale(ctx, Float32(k), Float32(k))
    for (g, i) in which
      (1 <= g <= length(s.groups) && 1 <= i <= length(s.groups[g].marks)) || continue
      m, p = s.groups[g].marks[i], s.made[g][i]
      (m isa Mark && p != C_NULL) || continue
      Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(m.wide > 0 ? 1 : 0))
      m.wide > 0 && Skia.sk_paint_set_stroke_width(paint, Float32(m.wide + more / k))
      Skia.sk_canvas_draw_path(ctx, Ptr{Skia.sk_path_t}(p), paint)
    end
  finally
    Skia.sk_canvas_restore(ctx)
    Skia.sk_paint_delete(paint)
  end
  nothing
end

# --- a sheet as SVG ---------------------------------------------------------------------------

"A number as SVG writes it, to a thousandth of a mm"
written(x) = (r = round(Float64(x), digits=3); isinteger(r) ? string(Int(r)) : string(r))

"A colour as SVG writes it, like #2a78d6"
hex(c::RGBA) = "#" * join(string(round(Int, 255x), base=16, pad=2) for x in (c.r, c.g, c.b))

"What kind of picture `bytes` are the file of, as a web page names it"
mime(bytes) = length(bytes) > 2 && bytes[1] == 0xff && bytes[2] == 0xd8 ? "image/jpeg" : "image/png"

"""
The part `p` of the sheet `s` as SVG, for a web page: as wide as the room that
it's given, with what the sheet has in black drawn in the colour of the text
round it
"""
svg(s::Sheet, p::Part=whole(s)) = begin
  io = IOBuffer()
  print(io, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"", join(written.(p.box), " "),
        "\" style=\"display:block;width:100%;height:auto\" fill=\"none\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\">")
  for g in p.groups, m in s.groups[g].marks
    if m isa Picture
      print(io, "<image x=\"", written(m.box[1]), "\" y=\"", written(m.box[2]), "\" width=\"", written(m.box[3]), "\" height=\"", written(m.box[4]),
            "\" preserveAspectRatio=\"none\" href=\"data:", mime(m.bytes), ";base64,", base64encode(m.bytes), "\"/>")
      continue
    end
    ink = m.colour === nothing ? "currentColor" : hex(m.colour)
    print(io, "<path d=\"", m.d, "\"")
    if m.wide > 0
      print(io, " stroke-width=\"", written(m.wide), "\"")
      m.colour === nothing || print(io, " stroke=\"", ink, "\"")
      isempty(m.dash) || print(io, " stroke-dasharray=\"", join(written.(m.dash), " "), "\" stroke-dashoffset=\"", written(m.offset), "\"")
    else
      print(io, " fill=\"", ink, "\" stroke=\"none\"", m.evenodd ? " fill-rule=\"evenodd\"" : "")
    end
    print(io, "/>")
  end
  print(io, "</svg>")
  String(take!(io))
end

# --- asking SolidCraft for a sheet -----------------------------------------------------------

"""
A view of a sheet: its name, its number among the sheet's groups, the numbers
of what's measured and noted on it, and the number of the view that it was
made from, like the view that a detail is of, or ""
"""
const View = @NamedTuple{name::String, object::String, with::Vector{String}, parent::String}

"A sheet that SolidCraft's program is asked for, and the sheet once it has come"
mutable struct Job
  path::String                        # the design's file
  read::Float64                       # when the file was last changed, as it was when this started
  engine::Any                         # SolidCraft's program, until the sheet has come
  sheet::Union{Sheet,Nothing}
  problem::String                     # why there's no sheet, or ""
  said::String                        # what SolidCraft couldn't make with the numbers that it was given, or ""
  drawing::String                     # the name of the drawing that the sheet is of
  name::String                        # the sheet's name
  sheets::Vector{String}              # the names of the drawing's sheets
  views::Vector{View}                 # the views of the sheet
  own::Bool                           # the design has the drawing in its file. False for one that was made for the moment.
  done::Bool
end

"The letters of the numbers that SolidCraft names its things with, like 1j3bnw8by4s66"
const DIGITS = "0123456789abcdefghjkmnpqrstvwxyz"

"The number that SolidCraft's name `id` for a thing stands for, as the SVG of a sheet writes it, or \"\" for a name that's none"
object_of(id::AbstractString) = begin
  n = UInt128(0)
  for c in lowercase(id)
    k = findfirst(c, DIGITS)
    k === nothing && return ""
    n = n * 32 + (k - 1)
    n > typemax(UInt64) && return ""
  end
  string(n)
end

"""
SolidCraft's name for the thing whose number the SVG of a sheet writes as
`object`: the 13 letters of `DIGITS` that `object_of` reads. "" for a number
that's none.
"""
id_of(object::AbstractString) = begin
  n = tryparse(UInt128, object)
  n === nothing && return ""
  out = Char[]
  while n > 0
    push!(out, DIGITS[Int(n % 32) + 1])
    n ÷= 32
  end
  lpad(String(reverse(out)), 13, '0')
end

"""
Ask SolidCraft's program for a sheet of the design at `path`. `drawing` names
one of the design's drawings, and `sheet` one of its sheets, by its name or
by its place, like 2: with neither, it's the first sheet of the first
drawing. `changes` gives the design's parameters other values first, as
`Designs.changes` makes them. Call `tick!` in each frame until `j.done`.
"""
start(path::AbstractString; drawing::AbstractString="", sheet::AbstractString="", changes=Dict{String,String}()) = begin
  j = Job(String(path), isfile(path) ? mtime(path) : 0.0, nothing, nothing, "", "", "", "", String[], View[], true, false)
  Engines.available() ||
    return fail!(j, "SolidCraft isn't installed on this Mac. Ladder uses the program inside SolidCraft.app to draw a design.")
  isfile(path) || return fail!(j, "$(basename(path)) isn't there.")
  e = try
    j.engine = Engines.start(path)
  catch err
    return fail!(j, sprint(showerror, err))
  end
  isempty(changes) || Engines.run!(e, "parameters.change", JSON.Object("changes" => JSON.Object(changes))) do answer, problem
    j.said = problem === nothing ? Designs.unmade(answer) : String(problem)
  end
  Engines.run!(e, "drawing.list") do answer, problem
    j.done && return
    problem === nothing || return fail!(j, cant_draw(j, problem))
    list = answer isa JSON.Object ? get(answer, "drawings", Any[]) : Any[]
    list = [d for d in list if d isa JSON.Object]
    if isempty(list)
      isempty(drawing) || return fail!(j, "$(basename(path)) has no drawing called $drawing. It has none yet.")
      # The design has no drawing, so one is made for the moment, with SolidCraft's standard views
      j.own = false
      Engines.run!((a, p) -> opened!(j, a, p, sheet), e, "drawing.create", JSON.Object("standard_views" => true))
    else
      k = isempty(drawing) ? 1 : findfirst(d -> lowercase(string(get(d, "name", ""))) == lowercase(strip(drawing)), list)
      k === nothing &&
        return fail!(j, "$(basename(path)) has no drawing called $drawing. It has $(listed([string(get(d, "name", "")) for d in list])).")
      Engines.run!((a, p) -> opened!(j, a, p, sheet), e, "drawing.open", JSON.Object("drawing" => string(list[k]["id"])))
    end
  end
  finalizer(close!, j)
end

"Names in a sentence: one, one and another, or the first three and how many more"
listed(names) = length(names) <= 3 ? join(names, ", ", " and ") : join(names[1:3], ", ") * " and $(length(names) - 3) more"

"Why SolidCraft drew nothing of the design of `j`, when it said `problem`"
cant_draw(j::Job, problem) = "SolidCraft can't draw $(basename(j.path)): $(rstrip(strip(string(problem)), '.'))."

"The drawing is open, as `answer` describes it: ask for the sheet that `wanted` names"
opened!(j::Job, answer, problem, wanted) = begin
  j.done && return
  problem === nothing || return fail!(j, cant_draw(j, problem))
  sheets = answer isa JSON.Object ? [s for s in get(answer, "sheets", Any[]) if s isa JSON.Object] : Any[]
  isempty(sheets) && return fail!(j, "The drawing of $(basename(j.path)) has no sheet.")
  j.drawing = string(get(answer, "name", ""))
  j.sheets = [string(get(s, "name", "")) for s in sheets]
  want = lowercase(strip(wanted))
  place = tryparse(Int, want)
  k = isempty(want) ? 1 : something(findfirst(n -> lowercase(n) == want, j.sheets), place !== nothing && 1 <= place <= length(sheets) ? place : nothing, Some(nothing))
  k === nothing && return fail!(j, "$(basename(j.path)) has no sheet called $(strip(wanted)). It has $(listed(j.sheets)).")
  s = sheets[k]
  j.name = j.sheets[k]
  ids(v, key) = String[object_of(string(x)) for x in get(v, key, Any[]) if x isa AbstractString]
  j.views = View[(name=string(get(v, "label", "")), object=object_of(string(get(v, "id", ""))),
                  with=vcat(ids(v, "dimensions"), ids(v, "notes"), ids(v, "balloons")),
                  parent=(p = get(v, "parent", nothing); p isa AbstractString ? object_of(p) : ""))
                 for v in get(s, "views", Any[]) if v isa JSON.Object]
  Engines.run!(j.engine, "drawing.export", JSON.Object("sheet" => string(s["id"]), "format" => "svg")) do drawn, trouble
    j.done && return
    trouble === nothing || return fail!(j, cant_draw(j, trouble))
    svg = drawn isa JSON.Object ? get(drawn, "svg", nothing) : nothing
    sheet = svg isa AbstractString ? read_svg(svg) : nothing
    sheet === nothing && return fail!(j, "SolidCraft gave no picture of $(basename(j.path)).")
    j.sheet = sheet
    finish!(j)
  end
end

"End the program of `j`: its sheet has come, or it never will"
finish!(j::Job) = begin
  j.done = true
  j.engine === nothing || Engines.stop!(j.engine)
  j.engine = nothing
  j
end

fail!(j::Job, why) = (j.problem = String(why); finish!(j))

"Take the answers that have come from the program of `j`"
tick!(j::Job) = begin
  e = j.engine
  e === nothing && return j
  Engines.pump!(e)
  # A program that ended by itself gives no sheet
  j.done || isempty(e.stopped) || Engines.busy(e) > 0 || fail!(j, "SolidCraft's program stopped before it drew $(basename(j.path)).")
  j
end

"Wait until the sheet of `j` has come. A test and a script call this. A window never does."
settle!(j::Job; limit=120) = begin
  from = time()
  while !j.done
    time() - from > limit && (fail!(j, "SolidCraft didn't draw $(basename(j.path)) in $limit seconds."); break)
    tick!(j)
    j.done || sleep(0.002)
  end
  j
end

"End the program of `j`, whether its sheet has come or not. The sheet stays."
close!(j::Job) = (j.done || finish!(j); j)

"The views of the sheet of `j` whose names are in `names`, whatever their capitals, in the order of `names`"
views_named(j::Job, names) = View[j.views[k] for n in names for k in (findfirst(v -> lowercase(v.name) == lowercase(strip(n)), j.views),) if k !== nothing]
