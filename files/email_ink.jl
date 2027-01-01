# The colours of an email that gives its page no colour
#
# An email that says nothing of what's behind it shows on the page of the
# theme. Its sender expected a white page, though, and wrote dark words. This
# file says which emails are like that, and gives what stands on the bare page
# the colours that look there as the sender's looked on white:
#
#     on_white(list)              # true when the email puts most of its words on white and pale boxes of its own
#     on_page!(list, page, ink)   # `list` is what's drawn of the email, as `Web.page` gives it
#
# On a dark page, black words get the colour of the theme's text. Grey words
# and lines stay fainter than black ones, and a colour keeps its hue. Words
# that were white on white, which a sender hides that way, stay hidden. What
# stands on a box, a picture or a gradient of the email's own keeps the colours
# that it has. A white box right on the page is part of the page, like the
# white that Outlook puts behind some words, so it isn't drawn. A see-through
# picture with dark parts, like a logo in dark letters, gets a white box behind
# it, since those parts would be lost on a dark page.

@use "github.com/jkroso/UI.jl/Interface/Web/paint" => Paint
@use Skia

const WHITE = 0xffffffff
const BLACKEST = 21.0      # the contrast of black with white, which is the most there is
const READS = 4.5          # the least contrast that small words need, by the rules of the web
const DARK_UNDER = 0.18    # a colour that gives less light than this is a dark one
const LINE_THICK = 3.0     # a box in one colour that's no thicker than this, in px, is a line
const DOT = 9.0            # and one that's no bigger than this each way is a dot, like the bullet of a list
const PALE = 0.7           # a colour that gives more light than this is a pale one
const PATCH = 2.0          # how far the white box behind a picture goes past it, in px
const FAINT = 1.75         # a faint colour needs more contrast on a dark page than on white to look as faint: this power of it

channel(c, k) = ((c >> k) & 0xff) / 255
linear(v) = v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055)^2.4
"A colour of the theme as one number, 0xffRRGGBB, as a page of the web has its colours"
packed(c) = (byte(v) = round(UInt32, 255clamp(Float64(v), 0, 1)); 0xff000000 | byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b))
"How much light the colour `c` gives, from 0 for black to 1 for white"
light(c::UInt32) = 0.2126linear(channel(c, 16)) + 0.7152linear(channel(c, 8)) + 0.0722linear(channel(c, 0))
"How far apart two colours are to the eye: 1 for the same light, and 21 for black and white"
contrast(a, b) = ((x, y) = minmax(light(a), light(b)); (y + 0.05) / (x + 0.05))

# A colour as the eye sees it, in Oklab: its lightness, and two numbers that say its hue and how strong it is. A colour
# that's made lighter there keeps its hue. See https://bottosson.github.io/posts/oklab
"The colour `c` in Oklab"
seen(c::UInt32) = begin
  r, g, b = linear(channel(c, 16)), linear(channel(c, 8)), linear(channel(c, 0))
  l = cbrt(0.4122214708r + 0.5363325363g + 0.0514459929b)
  m = cbrt(0.2119034982r + 0.6806995451g + 0.1073969566b)
  s = cbrt(0.0883024619r + 0.2817188376g + 0.6299787005b)
  (0.2104542553l + 0.7936177850m - 0.0040720468s, 1.9779984951l - 2.4285922050m + 0.4505937099s, 0.0259040371l + 0.7827717662m - 0.8086757660s)
end
"The colour that's `(light, a, b)` in Oklab, as near as a screen has it"
shown(light, a, b) = begin
  l, m, s = (light + 0.3963377774a + 0.2158037573b)^3, (light - 0.1055613458a - 0.0638541728b)^3, (light - 0.0894841775a - 1.2914855480b)^3
  byte(v) = (v = clamp(v, 0.0, 1.0); round(UInt32, 255 * (v <= 0.0031308 ? 12.92v : 1.055v^(1 / 2.4) - 0.055)))
  0xff000000 | byte(4.0767416621l - 3.3077115913m + 0.2309699292s) << 16 | byte(-1.2684380046l + 2.6097574011m - 0.3413193965s) << 8 |
    byte(-0.0041960863l - 0.7034186147m + 1.7076147010s)
end

"""
The colour that looks on the dark colour `under` as `c` looked on the light
colour `was`. Its contrast is as much less as the contrast of the theme's text
`ink` is less than that of black on white, but words that read well still do.
A colour that isn't a grey stays as it is when it reads that well already.
"""
turned(c::UInt32, was::UInt32, under::UInt32, ink::UInt32) = begin
  had, most = contrast(c, was), contrast(ink, under)
  want = min(most, max(min(had^FAINT, READS), had^(log(most) / log(BLACKEST))))
  _, a, b = seen(c)
  if hypot(a, b) < 0.03
    _, a, b = seen(ink)   # a grey takes the tint of the theme's text
  elseif had > 1.5 && light(c) > light(under) && contrast(c, under) >= want
    return c
  end
  lo, hi = 0.0, 1.0
  for _ in 1:12
    mid = (lo + hi) / 2
    p = shown(mid, a, b)
    light(p) > light(under) && contrast(p, under) >= want ? (hi = mid) : (lo = mid)
  end
  (c & 0xff000000) | (shown(hi, a, b) & 0x00ffffff)
end

"One thing that's drawn, in the colours that `f` gives for its own"
inked(i::Paint.Glyphs, f) = (i.color = f(i.color); i)
inked(i::Paint.Stroke, f) = Paint.Stroke(i.x, i.y, i.w, i.h, i.style, f(i.color))
inked(i::Paint.Fill, f) = Paint.Fill(i.x, i.y, i.w, i.h, i.radii, f(i.color))
inked(i::Paint.Edge, f) = Paint.Edge(i.x, i.y, i.w, i.h, i.radii, i.widths, map(f, i.colors), i.styles)

"The middle of what's drawn. Letters stand on their `y`."
middle(i) = (i.x + i.w / 2, i.y + i.h / 2)
middle(i::Paint.Glyphs) = (i.x + i.w / 2, i.y - 0.3i.font.size)

small(i::Paint.Fill) = min(i.w, i.h) <= LINE_THICK || max(i.w, i.h) <= DOT
"True for what's drawn on a box and isn't one: letters, lines and dots"
mark(i) = i isa Paint.Glyphs || i isa Paint.Stroke || i isa Paint.Edge || (i isa Paint.Fill && small(i))

"What's behind the point `(x, y)`, with `boxes` drawn on a white page and on one in the colour `page`: two colours, or 0 and 0 on a picture"
behind(boxes, (x, y), page) = begin
  was, under = WHITE, page
  for ((left, top, wide, tall), c) in boxes
    (left <= x <= left + wide && top <= y <= top + tall) || continue
    solid = c >> 24 == 0xff
    was, under = c == 0 || (was == 0 && !solid) ? (0x00000000, 0x00000000) : (Paint.over(was, c), Paint.over(under, c))
  end
  was, under
end

"""
Call `f(n, i, was, under)` for each picture of the email, and for each thing
that has a colour of its own, where `i` is number `n` of `list.items`. `was`
is the colour behind its middle on a white page, and `under` the one on a page
in the colour `page`. They're the same on a box of the email's own, and 0 on a
picture. When `f` says true, a box isn't counted as one that's behind what
comes after it.
"""
each_coloured(f, list::Paint.List, page::UInt32) = begin
  boxes = Tuple{NTuple{4,Float64},UInt32}[]   # where the boxes so far are, each with its colour, or 0 for a picture
  moves, m = NTuple{6,Float64}[], Paint.SAME
  for (n, i) in enumerate(list.items)
    if i isa Paint.Move
      push!(moves, m)
      m = Paint.times(m, i.m)
    elseif i isa Paint.Unmove
      isempty(moves) || (m = pop!(moves))
    elseif mark(i) || i isa Paint.Fill
      gone = f(n, i, behind(boxes, Paint.moved(m, middle(i)...), page)...) === true
      (gone || mark(i) || i.color >> 24 == 0) && continue
      area = Paint.placed_area(m, i.x, i.y, i.w, i.h)
      area === nothing || push!(boxes, (area, i.color))
    elseif i isa Paint.Backing || i isa Paint.Picture || i isa Paint.Moving || i isa Paint.Sketch || i isa Paint.Drawing
      i isa Paint.Picture && f(n, i, behind(boxes, Paint.moved(m, middle(i)...), page)...)
      area = Paint.placed_area(m, i.x, i.y, i.w, i.h)
      area === nothing || push!(boxes, (area, 0x00000000))
    end
  end
end

"""
True when most of the email's letters stand on pale boxes of its own, and a
quarter or more of them on white ones. Its sender did choose a page then: a
white one. One pale card with no white in it isn't a page.
"""
on_white(list::Paint.List) = begin
  all, pale, white = 0, 0, 0
  each_coloured(list, 0xff000000) do _, i, _, under
    i isa Paint.Glyphs || return false
    n = length(i.ids)
    all += n
    light(under) > PALE && (pale += n)
    under == WHITE && (white += n)
    false
  end
  2pale > all && 4white >= all
end

"""
True when the picture `i` is partly see-through and a good part of what it
shows is too dark to see on the dark colour `under`. It's looked at in a small
copy, up to 64 px each way.
"""
lost(i::Paint.Picture, under::UInt32) = begin
  (i.image == C_NULL || i.w < 1 || i.h < 1 || Skia.sk_image_get_alpha_type(i.image) == Skia.SK_ALPHA_TYPE_OPAQUE) && return false
  w, h = clamp(ceil(Int, i.w), 1, 64), clamp(ceil(Int, i.h), 1, 64)
  dots = zeros(UInt32, w * h)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
  GC.@preserve info dots begin
    surface = Skia.sk_surface_make_raster_direct(pointer_from_objref(info), pointer(dots), Csize_t(4w), C_NULL)
    surface == C_NULL && return false
    canvas = Skia.sk_surface_get_canvas(surface)
    Skia.sk_canvas_scale(canvas, Float32(w / i.w), Float32(h / i.h))
    Skia.sk_canvas_translate(canvas, Float32(-i.x), Float32(-i.y))
    Paint.paint!(canvas, i)
    Skia.sk_surface_unref(surface)
  end
  clear, drawn, dark = 0, 0, 0
  for d in dots
    share = (d >> 24) / 255
    share < 0.1 && (clear += 1)
    share > 0.5 || continue
    drawn += 1
    # The colours of `dots` are multiplied by how solid they are
    byte(k) = min(0xff, round(UInt32, ((d >> k) & 0xff) + ((under >> k) & 0xff) * (1 - share))) << k
    contrast(0xff000000 | byte(16) | byte(8) | byte(0), under) < 1.6 && (dark += 1)
  end
  20clear > length(dots) && 7dark > drawn
end

"""
Give what stands on the bare page of an email the colours that suit the page's
colour `page`, where the theme's text is `ink`. It changes `list` and gives it
back. On a light page, it only takes away the white boxes.
"""
on_page!(list::Paint.List, page::UInt32, ink::UInt32) = begin
  page == WHITE && return list
  known = Dict{NTuple{3,UInt32},UInt32}()
  patches = Pair{Int,Paint.Fill}[]
  each_coloured(list, page) do n, i, was, under
    if i isa Paint.Picture
      was != under && light(under) < DARK_UNDER && lost(i, under) &&
        push!(patches, n => Paint.Fill(i.x - PATCH, i.y - PATCH, i.w + 2PATCH, i.h + 2PATCH, ntuple(_ -> PATCH, 8), WHITE))
      return false
    elseif !mark(i)
      (i.color == WHITE && was == WHITE && under == page) || return false
      list.items[n] = inked(i, _ -> 0x00000000)
      return true
    end
    (was == under || light(under) >= DARK_UNDER) && return false
    list.items[n] = inked(i, c -> c >> 24 == 0 ? c : get!(() -> turned(c, was, under, ink), known, (c, was, under)))
    false
  end
  for (n, box) in Iterators.reverse(patches)
    insert!(list.items, n, box)
  end
  list
end
