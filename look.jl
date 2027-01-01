# The look of Ladder's pages: their fonts, their colours in each theme, the
# room round the page's parts, and the words of a label. A `Face` says how a
# run of text is drawn, and `measure` says how wide it is. A character that a
# font lacks is drawn in a font that has it (see `runs`).
#
# main.jl and the views of the kinds of folder use it, so that a view can
# draw as the page does without main.jl.
#
#     label("Downloads", 13px, color=colours.dim)
#     measure(Face(SANS, "", 13px, colours.ink, false), "Downloads")
#     use!(NIGHT)                 # draw with the night theme's colours from now on

@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/abstract" skipping
@use "github.com/jkroso/MiniFB.jl/skia" measure_text text_offsets line sk_color srgb current_gpu_ctx
@use Skia
@use Colors: @colorant_str, RGB, RGBA, Colorant
import Base.Unicode: category_abbrev

export SANS, SERIF, MONO, CODE_FONT, CODE_STYLE, CODE_SLANT, CODE_SCALE, code_type, codefont, codestyle,
       codeslant, SYMBOL_FONT, Palette, SEPIA, PAPER, NIGHT, THEMES, colours, SITE, SITE_MEASURE, SITE_RULE,
       SITE_STARS, SITE_INK2, LABEL, copy_palette!, use!, TOPBAR_H, PANEL_W, PANEL_MIN, PANEL_MAX, PROSE_W, PAGE_X, PAGE_TOP,
       PAGE_BOTTOM, CODE_END, CHIP_X, BLOCK_X, QUOTE_X, CELL_X, CELL_Y, grow, clear, lifted, fixed, spacer,
       num, label, draw_underline, Face, measured, measure, width_in, letter_places, drawable, has, stand_ins, font_with, one_wide,
       one_width, stand_in_from, runs, hasall, spared_width, spared, LIVE_GAP, BLOCK_ICONS, removed_colour,
       added_colour, TIP_INK, key_tip, page_words, tip_label, dark_page, takeoff_back, elide, FLOAT_ROW, float_row, found_colours, FOUND, FOUND_PAD,
       rule, tint, wrapped, ROW_H, LISTING_W, PANEL_PAD, PREVIEW_LINES, LINE_H, TEXT_PAD, PAGE_W, ZOOM_STEP,
       FILL_SIDE, CHECK_BAD, MOST_CHOICES, MARK_FILL, THEME_ORDER, NOTE_GAP, SPELL_RED, OUTCOME_ROUND,
       MEMBERS_H, EDGE_W, SIDE_GAP, OMNI_FOOT, PICK_FAILED, CHIP_MARKS, QUEUED_LINE, RING_OUT,
       PAGE_SHADOW_BLUR, PAGE_SHADOW_Y, paint_shadow, shadow_beside, cached_overlay, make_offscreen_surface, device_scale

# --- look --------------------------------------------------------------------

# On Linux these are the fonts that the person's desktop gives the three plain names
const SANS = Sys.iswindows() ? "Segoe UI" : Sys.islinux() ? "sans-serif" : isfile("/System/Library/Fonts/SFNS.ttf") ? ".SF NS" : "Helvetica"
const SERIF = Sys.iswindows() ? "Georgia" : Sys.islinux() ? "serif" : "Charter"
const MONO = Sys.iswindows() ? "Consolas" : Sys.islinux() ? "monospace" : "Menlo"
# Code is drawn in the light weight of the Mac's own font with letters of one width, so it reads
# lighter than the page's text. Menlo has no light weight. A Mac without that font draws code in
# Menlo. A character that the font lacks, like ∈, is in the font that macOS picks for it.
const CODE_FONT, CODE_STYLE = !Sys.isapple() ? (MONO, "") : isfile("/System/Library/Fonts/SFNSMono.ttf") ? (".SF NS Mono", "Light") : (MONO, "")
const CODE_SLANT = String(strip(CODE_STYLE * " Italic"))   # the style of a comment
const CODE_SCALE = 0.86   # how big code is beside the page's text, until the settings page changes it

"""
The font of code and its weight, for the window that's being laid out and
drawn. Each window sets them from its settings as it starts a frame, so each
part of the window that shows code uses the font that the settings page chose.
"""
const code_type = Ref((CODE_FONT, CODE_STYLE))
codefont() = code_type[][1]
codestyle() = code_type[][2]
codeslant() = (s = codestyle(); isempty(s) ? "Italic" : s == CODE_STYLE ? CODE_SLANT : String(strip(s * " Italic")))   # the style of a comment
const SYMBOL_FONT = Sys.iswindows() ? "Segoe UI Symbol" : Sys.islinux() ? "sans-serif" : "Lucida Grande"

Base.@kwdef mutable struct Palette
  bg::RGB{Float64}        # the page
  ink::RGB{Float64}       # text
  dim::RGB{Float64}       # quotes, the title
  faint::RGB{Float64}     # markup characters like ** and #
  marker::RGB{Float64}    # bullets and list numbers
  line::RGB{Float64}      # table lines and rules
  chip::RGB{Float64}      # behind `code`
  chip_line::RGB{Float64}
  block::RGB{Float64}     # behind a code block
  head::RGB{Float64}      # a table's heading row
  stripe::RGB{Float64}    # every second row of a table
  accent::RGB{Float64}    # links
  select::RGBA{Float64}
  panel::RGB{Float64}     # the sidebar
  hover::RGB{Float64}
  active::RGB{Float64}    # the open file in the sidebar
  float::RGB{Float64}     # the file finder, and the other things that float over the page
  shade::RGBA{Float64}    # dims the window behind the file finder
  # In a code block
  comment::RGB{Float64}
  string::RGB{Float64}
  number::RGB{Float64}
  keyword::RGB{Float64}
  call::RGB{Float64}      # the name of a function being called
  type::RGB{Float64}
  # In a diff, and in a change that the page shows
  added::RGB{Float64} = RGB{Float64}(colorant"rgb(40,128,56)")     # a line that's added
  removed::RGB{Float64} = RGB{Float64}(colorant"rgb(186,52,40)")   # a line that's taken away
end

const SEPIA = Palette(bg=colorant"rgb(243,236,218)", ink=colorant"rgb(60,52,42)", dim=colorant"rgb(128,116,98)",
                      faint=colorant"rgb(176,164,140)", marker=colorant"rgb(150,136,112)",
                      line=colorant"rgb(212,203,180)", chip=colorant"rgb(234,227,206)",
                      chip_line=colorant"rgb(217,208,185)", block=colorant"rgb(236,229,209)",
                      head=colorant"rgb(234,227,207)", stripe=colorant"rgb(238,231,212)",
                      accent=colorant"rgb(156,86,38)", select=RGBA(0.72, 0.52, 0.2, 0.28),
                      panel=colorant"rgb(236,228,208)", hover=colorant"rgb(228,220,198)",
                      active=colorant"rgb(222,213,189)", float=colorant"rgb(248,243,229)",
                      shade=RGBA(0.2, 0.15, 0.05, 0.18),
                      comment=colorant"rgb(150,138,115)", string=colorant"rgb(84,116,44)",
                      number=colorant"rgb(170,98,20)", keyword=colorant"rgb(150,58,108)",
                      call=colorant"rgb(48,98,140)", type=colorant"rgb(36,116,110)")

const PAPER = Palette(bg=colorant"rgb(255,255,255)", ink=colorant"rgb(36,36,36)", dim=colorant"rgb(120,120,120)",
                      faint=colorant"rgb(178,178,178)", marker=colorant"rgb(140,140,140)",
                      line=colorant"rgb(224,224,224)", chip=colorant"rgb(243,243,243)",
                      chip_line=colorant"rgb(226,226,226)", block=colorant"rgb(246,246,246)",
                      head=colorant"rgb(244,244,244)", stripe=colorant"rgb(250,250,250)",
                      accent=colorant"rgb(22,100,210)", select=RGBA(0.26, 0.52, 0.96, 0.28),
                      panel=colorant"rgb(246,246,246)", hover=colorant"rgb(236,236,236)",
                      active=colorant"rgb(226,226,226)", float=colorant"rgb(255,255,255)",
                      shade=RGBA(0, 0, 0, 0.16),
                      comment=colorant"rgb(140,140,140)", string=colorant"rgb(30,120,60)",
                      number=colorant"rgb(180,95,0)", keyword=colorant"rgb(170,40,130)",
                      call=colorant"rgb(30,90,180)", type=colorant"rgb(0,120,130)")

const NIGHT = Palette(bg=colorant"rgb(30,30,32)", ink=colorant"rgb(222,220,214)", dim=colorant"rgb(150,148,142)",
                      faint=colorant"rgb(100,99,96)", marker=colorant"rgb(132,130,124)",
                      line=colorant"rgb(62,62,66)", chip=colorant"rgb(46,46,50)",
                      chip_line=colorant"rgb(66,66,72)", block=colorant"rgb(40,40,43)",
                      head=colorant"rgb(44,44,48)", stripe=colorant"rgb(36,36,39)",
                      accent=colorant"rgb(110,170,255)", select=RGBA(0.35, 0.58, 1.0, 0.35),
                      panel=colorant"rgb(38,38,41)", hover=colorant"rgb(52,52,56)",
                      active=colorant"rgb(62,62,68)", float=colorant"rgb(44,44,48)",
                      shade=RGBA(0, 0, 0, 0.4),
                      comment=colorant"rgb(112,112,118)", string=colorant"rgb(160,200,120)",
                      number=colorant"rgb(230,170,100)", keyword=colorant"rgb(200,130,220)",
                      call=colorant"rgb(120,170,250)", type=colorant"rgb(110,200,200)",
                      added=colorant"rgb(130,200,120)", removed=colorant"rgb(240,120,110)")

const THEMES = (sepia=SEPIA, paper=PAPER, night=NIGHT)
const colours = deepcopy(SEPIA)

# The colours of a page of a blog: the cream paper, warm ink and rubric red of
# the blog's site, as the canon tool makes jake.rosoman.info. Code keeps the
# colours of the sepia theme. See "the look of a blog's site".
const SITE = Palette(bg=colorant"rgb(245,239,225)", ink=colorant"rgb(43,38,32)", dim=colorant"rgb(110,99,82)",
                     faint=colorant"rgb(170,158,136)", marker=colorant"rgb(140,128,106)",
                     line=colorant"rgb(221,209,184)", chip=colorant"rgb(236,227,207)",
                     chip_line=colorant"rgb(221,209,184)", block=colorant"rgb(250,246,236)",
                     head=colorant"rgb(236,227,207)", stripe=colorant"rgb(240,233,216)",
                     accent=colorant"rgb(150,56,32)", select=RGBA(0.59, 0.22, 0.13, 0.2),
                     panel=colorant"rgb(237,230,213)", hover=colorant"rgb(231,223,204)",
                     active=colorant"rgb(224,215,194)", float=colorant"rgb(250,246,236)",
                     shade=RGBA(0.2, 0.15, 0.05, 0.18),
                     comment=SEPIA.comment, string=SEPIA.string, number=SEPIA.number,
                     keyword=SEPIA.keyword, call=SEPIA.call, type=SEPIA.type)
"How many times the size of its text a page of a blog is wide: the site's 52rem column at its 19px text"
const SITE_MEASURE = 43.8
"The colours that a site's rules draw darker, under the heading of a list, and the gold of a review's stars"
const SITE_RULE = colorant"rgb(196,179,145)"
const SITE_STARS = colorant"rgb(143,101,22)"
const SITE_INK2 = colorant"rgb(87,78,65)"   # the site's text that's a little lighter than its ink, like a description

# A component's label is 13/12 of its theme's size. This makes a label as tall as the page's text.
const LABEL = 12 / 13

# Copy every colour from `src` into `dst` without runtime reflection
@eval copy_palette!(dst::Palette, src::Palette) = begin
  $((:(dst.$n = src.$n) for n in fieldnames(Palette))...)
  dst
end

"Draw with the colours in `p` from now on"
use!(p::Palette) = (copy_palette!(colours, p); nothing)

const TOPBAR_H = 44px
const PANEL_W = 230px     # how wide the sidebar is until you drag its edge
# The narrowest and widest that you can drag it. The narrowest still has room for the buttons of the top bar
# that are over it: 84px for the close, minimise and zoom buttons, 32px for each of the sidebar's two buttons,
# and 72px for the two arrows with 8px after them. So the arrows never stick out past the sidebar's edge.
const PANEL_MIN = 220px
const PANEL_MAX = 480px
const PROSE_W = 780px    # the widest the text gets, before zooming, until the settings page changes it
const PAGE_X = 32px      # the least space beside the text
const PAGE_TOP = 28px
const PAGE_BOTTOM = 160px
const CODE_END = 100px   # how much of a code file still shows at the top of the window when it's scrolled to the end
const CHIP_X = 5px       # space inside a `code` chip, left and right of its text
const BLOCK_X = 16px     # space inside a code block, left of its text
const QUOTE_X = 18px
const CELL_X = 14px
const CELL_Y = 9px

const grow = GrowType.Grow
const clear = RGBA(0, 0, 0, 0)
# The shadow under what floats over the page: a popup, a list of names, the bar over a table
const lifted = shadow(0, 8, 24, RGBA(0, 0, 0, 0.22))
fixed(w) = width(preferred=w, grow=GrowType.None)
spacer(h) = Box(width(grow=grow), height(h))
num(l) = Float64(convert(px, l).value)

"""
Words on one line in the sans-serif font. A character that the font lacks, like
the ⚡ at the end of an email's subject, is in a font that has it (see `spared`).
The words are then a row of parts, not one `Text`. `s` can be a `SubString`, like
what `strip` gives: `Text` takes only a `String`, and draws nothing for one.
"""
label(s, size=13px; color=colours.ink, weight="") = begin
  t = Text(string(s), size=size, family=SANS, subfamily=weight, color=color, wrap=WrapMode.none)
  isascii(t.content) && return t
  face = Face(SANS, weight, t.size, color, false)
  hasall(face, t.content) ? t : Row(Alignment.Start, spared(t.content, face)...)
end

"""
Draw a line under `words`, the laid-out words of a name in a path that the
mouse is over, as under a link. A `Text` is as tall as its capitals, so the
line is a little under their feet.
"""
draw_underline(ctx, words, colour) = begin
  y = words.top + words.height + 2px
  line(ctx, (words.left, y), (words.left + words.width, y), 1px, colour)
  nothing
end

# --- the page's shadow -------------------------------------------------------
#
# The page casts a little shadow on the panels beside it, the sidebar and the
# outline, all down the line at their edge, so the page looks lifted off them.

const PAGE_SHADOW_BLUR = 8f0   # how far it fades out, in pixels
const PAGE_SHADOW_Y = 1f0      # how far down it falls

const SHADOW_BLURS = Dict{Float32,Ptr{Skia.sk_mask_filter_t}}()
const SHADOW_PAINT = Ref{Ptr{Skia.sk_paint_t}}(C_NULL)

shadow_blur(sigma::Float32) = begin
  length(SHADOW_BLURS) > 32 && (foreach(Skia.sk_maskfilter_unref, values(SHADOW_BLURS)); empty!(SHADOW_BLURS))
  get!(SHADOW_BLURS, sigma) do
    Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, sigma, true)
  end
end

paint_shadow_path(p, ctx, c; blur=PAGE_SHADOW_BLUR, y=PAGE_SHADOW_Y) = begin
  main = Threads.threadid() == 1
  paint = if main
    sp = SHADOW_PAINT[]
    if sp == C_NULL
      sp = Skia.sk_paint_new()
      Skia.sk_paint_set_antialias(sp, true)
      SHADOW_PAINT[] = sp
    end
    sp
  else
    sp = Skia.sk_paint_new()
    Skia.sk_paint_set_antialias(sp, true)
    sp
  end
  Skia.sk_paint_set_color(paint, sk_color(c))
  sigma = Float32(blur) / 2
  soft = main ? shadow_blur(sigma) : Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, sigma, true)
  Skia.sk_paint_set_maskfilter(paint, soft)
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_translate(ctx, 0f0, Float32(y))
  Skia.sk_canvas_draw_path(ctx, p, paint)
  Skia.sk_canvas_restore(ctx)
  if !main
    Skia.sk_maskfilter_unref(soft)
    Skia.sk_paint_delete(paint)
  end
end

"Draw the shadow of the path that `f` makes in the colour `c`: it fades out over `blur` pixels and falls `y` pixels down"
paint_shadow(f, ctx, c; blur=PAGE_SHADOW_BLUR, y=PAGE_SHADOW_Y) = begin
  p = Skia.sk_path_new()
  f(p)
  paint_shadow_path(p, ctx, c; blur, y)
  Skia.sk_path_delete(p)
end

mutable struct OverlayImage
  key::Tuple
  img::Ptr{Skia.sk_image_t}
  px0::Int
  py0::Int
  pw::Int
  ph::Int
end

drop_overlay!(o::OverlayImage) = begin
  o.img != C_NULL && (Skia.sk_image_unref(o.img); o.img = C_NULL)
  nothing
end

const OVERLAY_CACHE = Dict{Tuple{Symbol,UInt},OverlayImage}()
const OVERLAY_SAMPLING = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                      Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))

"Create a matching offscreen Skia surface (GPU-resident on live GPU windows, raster on CPU)."
make_offscreen_surface(surface, pw::Int, ph::Int) = begin
  if current_gpu_ctx[] != C_NULL
    off = Skia.sk_surface_make_surface(surface, Int32(pw), Int32(ph))
    off != C_NULL && return off
  end
  info = Ref(Skia.sk_image_info_t(srgb[], Skia.SK_COLOR_TYPE_BGRA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(pw), Int32(ph)))
  GC.@preserve info Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
end

"Render `draw_fn(off_ctx)` into a cached device-pixel-aligned offscreen image for `(x, y, w, h)` keyed by `(tag, key)`."
cached_overlay(draw_fn::Function, ctx, tag::Symbol, x::Real, y::Real, w::Real, h::Real, key) = begin
  (w > 0 && h > 0) || return nothing
  surface = Skia.sk_canvas_get_surface(ctx)
  if surface == C_NULL
    draw_fn(ctx)
    return nothing
  end
  m = Ref{Skia.sk_matrix_t}()
  Skia.sk_canvas_get_total_matrix(ctx, m)
  sx, sy, tx, ty = Float64(m[].scaleX), Float64(m[].scaleY), Float64(m[].transX), Float64(m[].transY)
  (sx > 0 && sy > 0) || (draw_fn(ctx); return nothing)
  px0 = floor(Int, sx * x + tx)
  py0 = floor(Int, sy * y + ty)
  px1 = ceil(Int, sx * (x + w) + tx)
  py1 = ceil(Int, sx * (y + h) + ty)
  pw, ph = px1 - px0, py1 - py0
  (pw > 0 && ph > 0) || return nothing
  cache_slot = (tag, UInt(current_gpu_ctx[]))
  full_key = (sx, sy, tx - px0, ty - py0, pw, ph, key)
  hit = skipping[] ? get(OVERLAY_CACHE, cache_slot, nothing) : nothing
  fresh_img = C_NULL
  img = if hit !== nothing && hit.key == full_key && hit.img != C_NULL
    hit.img
  else
    off = make_offscreen_surface(surface, pw, ph)
    if off == C_NULL
      draw_fn(ctx)
      return nothing
    end
    off_ctx = Skia.sk_surface_get_canvas(off)
    Skia.sk_canvas_clear(off_ctx, 0x00000000)
    Skia.sk_canvas_translate(off_ctx, Float32(-px0 + tx), Float32(-py0 + ty))
    Skia.sk_canvas_scale(off_ctx, Float32(sx), Float32(sy))
    draw_fn(off_ctx)
    made = Skia.sk_surface_make_image_snapshot(off)
    Skia.sk_surface_unref(off)
    if made == C_NULL
      draw_fn(ctx)
      return nothing
    end
    if skipping[]
      prev = get(OVERLAY_CACHE, cache_slot, nothing)
      prev !== nothing && drop_overlay!(prev)
      if length(OVERLAY_CACHE) >= 24
        for old in values(OVERLAY_CACHE)
          drop_overlay!(old)
        end
        empty!(OVERLAY_CACHE)
      end
      ov = OverlayImage(full_key, made, px0, py0, pw, ph)
      finalizer(drop_overlay!, ov)
      OVERLAY_CACHE[cache_slot] = ov
    else
      fresh_img = made
    end
    made
  end
  src = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(pw), Float32(ph)))
  dst = Ref(Skia.sk_rect_t(Float32((px0 - tx) / sx), Float32((py0 - ty) / sy),
                           Float32((px0 + pw - tx) / sx), Float32((py0 + ph - ty) / sy)))
  Skia.sk_canvas_draw_image_rect(ctx, img, src, dst, OVERLAY_SAMPLING, C_NULL, Skia.SRC_RECT_CONSTRAINT_FAST)
  fresh_img != C_NULL && Skia.sk_image_unref(fresh_img)
  nothing
end

"How many of the screen's pixels a pixel of `ctx` has across: 2 on a Retina screen"
device_scale(ctx) = begin
  m = Ref{Skia.sk_matrix_t}()
  Skia.sk_canvas_get_total_matrix(ctx, m)
  m[].scaleX > 0 ? m[].scaleX : 1f0
end

"""
Draw the page's shadow on a panel beside it, in the part of the window from
`left` and `top`, `wide` and `tall`. `edge` adds the page's shape to a path.
The shadow is one shape, so it's as dark all along the page's edge. None of it
falls on the page's shape.
"""
shadow_beside(ctx, left, top, wide, tall, edge; tag=nothing, key=nothing) = begin
  draw_it(c) = with_clip(c, left, top, wide, tall) do
    shape = Skia.sk_path_new()
    edge(shape)
    Skia.sk_canvas_save(c)
    Skia.sk_canvas_clip_path_with_operation(c, shape, Skia.SK_CLIP_OP_DIFFERENCE, true)
    paint_shadow_path(shape, c, RGBA(0, 0, 0, dark_page() ? 0.3 : 0.08))
    Skia.sk_canvas_restore(c)
    Skia.sk_path_delete(shape)
  end
  tag === nothing ? draw_it(ctx) : cached_overlay(draw_it, ctx, tag, num(left), num(top), num(wide), num(tall), (left, top, wide, tall, key, dark_page()))
end

# --- fonts and measuring -------------------------------------------------------

"How a run of text is drawn. A chip is the box behind `code`."
struct Face
  family::String
  style::String
  size::px
  color::RGBA{Float64}
  chip::Bool
  lang::String    # the language of code whose parts each get a colour, or "" for text in one colour
  highlit::Bool   # true for ==words==, which have a highlighter's colour behind them
end

Face(family, style, size, color, chip, lang="") = Face(family, style, size, color, chip, lang, false)
Face(f::Face; style=f.style, size=f.size, color=f.color, family=f.family, chip=f.chip, lang=f.lang, highlit=f.highlit) =
  Face(family, style, size, color, chip, lang, highlit)

const measured = Dict{Tuple{String,String,Float32},Dict{String,px}}()
const measured_count = Ref(0)

"""
How wide `s` is in `face`. It's kept, because the same words are measured every
frame. A character that the font lacks is as wide as it is in the font that
draws it (see `runs`), not as wide as the empty box that would stand for it.
"""
measure(face::Face, s::AbstractString) = begin
  isempty(s) && return 0px
  isempty(measured) && (measured_count[] = 0)
  fkey = (face.family, face.style, Float32(num(face.size)))
  bucket = get(measured, fkey, nothing)
  if bucket !== nothing
    hit = get(bucket, s, px(-1))
    hit >= 0px && return hit
  end
  if measured_count[] > 150_000
    # Drop half the buckets instead of wiping the entire cache at once
    ks = collect(keys(measured))
    for i in 1:2:length(ks)
      ks[i] == fkey && continue
      b = pop!(measured, ks[i], nothing)
      b === nothing || (measured_count[] -= length(b))
    end
    measured_count[] > 150_000 && (empty!(measured); measured_count[] = 0; bucket = nothing)
  end
  if bucket === nothing
    bucket = measured[fkey] = Dict{String,px}()
  end
  w = hasall(face, s) ? width_in(face, s) : sum(((t, f),) -> width_in(f, t), runs(s, face))
  bucket[String(s)] = w
  measured_count[] += 1
  w
end

"How wide `s` is in the font of `face`, with no other font for the characters that it lacks"
width_in(face::Face, s::AbstractString) = px(measure_text(skia_font(face.family, face.size, face.style), s)[1])

"""
How far along `s` each gap between its characters is in `face`, in px: before
the first, after the first, and so on to after the last. The width of the
characters before a gap isn't the same. The A of AV is wider when it's alone.
The gaps inside an emoji of many characters are all at its end.
"""
letter_places(face::Face, s::AbstractString) = begin
  places, at = Float32[], 0f0
  for (part, f) in (hasall(face, s) ? [(String(s), face)] : runs(s, face))
    along = text_offsets(skia_font(f.family, f.size, f.style), part)
    append!(places, at .+ (isempty(places) ? along : @view along[2:end]))
    at += Float32(num(measure(f, part)))
  end
  places
end

# --- the characters that a font lacks ----------------------------------------------

const drawable = Dict{Tuple{String,String,Char},Bool}()

"True when the font of `face` has a letter shape for `c`"
has(face::Face, c::Char) = begin
  length(drawable) > 32_768 && empty!(drawable)
  get!(drawable, (face.family, face.style, c)) do
    Skia.sk_font_unichar_to_glyph(skia_font(face.family, face.size, face.style).raw, Int32(c)) != 0
  end
end

const stand_ins = Dict{Tuple{String,Char},String}()
const LOOK_FONTMGR = Ref{Ptr{Skia.sk_font_mgr_t}}(C_NULL)

__init__() = (LOOK_FONTMGR[] = C_NULL; SHADOW_PAINT[] = C_NULL; empty!(SHADOW_BLURS); empty!(OVERLAY_CACHE); nothing)

look_fontmgr() = (LOOK_FONTMGR[] == C_NULL && (LOOK_FONTMGR[] = Skia.sk_fontmgr_ref_default()); LOOK_FONTMGR[])

"""
The name of a font on this Mac that has the character `c`, or "" when none
has. macOS picks it, as it does for the text of an app in the font `family`:
`family` when it has the character, and if not a font of symbols, of another
script or of emoji. Code asks with Menlo, which has most signs.
"""
font_with(c::Char, family::AbstractString=MONO) = begin
  length(stand_ins) > 8_192 && empty!(stand_ins)
  get!(stand_ins, (String(family), c)) do
    style = Skia.sk_fontstyle_new(Int32(400), Int32(Skia.SK_FONT_STYLE_WIDTH_NORMAL), Skia.SK_FONT_STYLE_SLANT_UPRIGHT)
    found = Skia.sk_fontmgr_match_family_style_character(look_fontmgr(), family, style, C_NULL, Int32(0), Int32(c))
    Skia.sk_fontstyle_delete(style)
    found == C_NULL && return ""
    name = Skia.sk_typeface_get_family_name(found)
    matched = unsafe_string(Skia.sk_string_get_c_str(name))
    Skia.sk_string_delete(name)
    Skia.sk_typeface_unref(found)
    # The font is asked for by its name from here on, so it has to answer to that name
    has(Face(matched, "", 12px, colours.ink, false), c) ? matched : ""
  end
end

const one_wide = Dict{Tuple{String,String},Bool}()

"True when each letter of the font of `face` is as wide as the others, as in a font of code"
one_width(face::Face) = get!(one_wide, (face.family, face.style)) do
  f = skia_font(face.family, 12px, face.style)
  measure_text(f, "i")[1] == measure_text(f, "M")[1]
end

"""
The font that macOS starts from to find a font for a character that `face`
lacks. Code and the symbols of keys start from Menlo, which has most signs.
Text starts from its own font, as in TextEdit.
"""
stand_in_from(face::Face) = one_width(face) || face.family == SYMBOL_FONT ? MONO : face.family

"""
`text` in runs, each with the face to draw it in. A character that the font of
`face` doesn't have is in a font that has it (see `stand_in_from`). In code,
that's Menlo for the raised minus of m⁻¹, and a font of symbols for the ⋮ in a
big matrix. Charter has no raised minus, so the minus of yr⁻¹ in a page's text
is Lucida Grande's. `from` is the font that macOS starts from instead.

A character that changes the one before it, like an accent or what joins the
people of 👨‍👩‍👧, stays in its run. ❤️ and 1️⃣ stay in the font of `face`, and
macOS draws them as emoji.
"""
runs(text::AbstractString, face::Face; from::AbstractString=stand_in_from(face)) = begin
  out = Tuple{String,Face}[]
  isempty(text) && return out
  run_start = firstindex(text)
  run_face = face
  started = false
  prev_i = run_start
  i = run_start
  last_i = lastindex(text)
  while i <= last_i
    c = text[i]
    f = if started && clings(c)
      run_face
    elseif isascii(c) || has(face, c) || (i < last_i && text[nextind(text, i)] == '\ufe0f')
      face
    else
      family = font_with(c, from)
      family == face.family || isempty(family) ? face : Face(face, family=family, style="")
    end
    if !started
      run_start = i
      run_face = f
      started = true
    elseif f !== run_face
      push!(out, (String(SubString(text, run_start, prev_i)), run_face))
      run_start = i
      run_face = f
    end
    prev_i = i
    i = nextind(text, i)
  end
  started && push!(out, (String(SubString(text, run_start, prev_i)), run_face))
  out
end

"True when `c` changes the character before it, or joins it to the next, and isn't a letter of its own"
clings(c::Char) = !isascii(c) && category_abbrev(c) in ("Mn", "Mc", "Me", "Cf")

"True when the font of `face` has every character of `text`"
hasall(face::Face, text::AbstractString) = isascii(text) || all(c -> isascii(c) || has(face, c), text)

"How wide `text` is in the face `f`, with each character that the font lacks in a font that has it (see `runs`)"
spared_width(text::AbstractString, f::Face; from::AbstractString=stand_in_from(f)) =
  isempty(text) ? 0px : sum(measure(pf, part) for (part, pf) in runs(text, f; from))

"`text` in the face `f`, as the parts of a row. A character that the font lacks is in a font that has it (see `runs`)."
spared(text::AbstractString, f::Face; from::AbstractString=stand_in_from(f)) =
  [Box(fixed(measure(pf, part)), Alignment.Start,
     Text(part, size=pf.size, family=pf.family, subfamily=pf.style, color=pf.color, wrap=WrapMode.none)) for (part, pf) in runs(text, f; from)]

# --- what every block of a page has ---------------------------------------------------

const LIVE_GAP = 8px   # above and below what a live block shows
const RING_OUT = 10.0   # px from the page's text to the line round a part that the caret is on

"Every icon that a block can show. The built app reads them all when it's made."
const BLOCK_ICONS = String["bar-chart", "graph-up", "pie-chart"]

"The colour of a line that a change takes away, and of the count of those lines"
removed_colour() = colours.removed

"The colour of a line that a change adds"
added_colour() = colours.added

const TIP_INK = colorant"rgb(240,240,240)"   # on the dark grey that every tooltip has

# What Windows and Linux call the Finder and the Trash
const PLACES = Sys.iswindows() ? ("the Finder" => "File Explorer", "Finder" => "File Explorer", "Trash" => "Recycle Bin") :
                                 ("the Finder" => "the file manager", "in Finder" => "in Files", "Finder" => "file manager")

"Adapt the Mac's words in UI copy, its shortcut glyphs (⌘, ⌥, ⇧, ⌃) and the names of the Finder and the Trash, to Windows and Linux when not on macOS"
key_tip(words::AbstractString) = begin
  Sys.isapple() && return words
  occursin("Finder", words) || occursin("Trash", words) ? (words = replace(words, PLACES...)) : nothing
  occursin(r"[⌘⌥⇧⌃]", words) || return words
  replace(words, r"([⌘⌥⇧⌃]+)(Return|Tab|Enter|Space|Esc|-(?![A-Za-z])|[A-Za-z0-9\[\],.=/\\+←→↑↓⌫↩])?" => m -> begin
    mm = match(r"^([⌘⌥⇧⌃]+)(.*)$", m)
    mods_raw, key = mm[1], mm[2]
    mods = String[]
    for ch in mods_raw
      ch == '⌘' || ch == '⌃' ? push!(mods, "Ctrl") :
      ch == '⌥' ? push!(mods, "Alt") :
      ch == '⇧' && push!(mods, "Shift")
    end
    unique!(mods)
    sort!(mods, by=x -> x == "Ctrl" ? 1 : x == "Alt" ? 2 : 3)
    isempty(key) ? join(mods, '+') : join(mods, '+') * "+" * (key in ("Return", "↩") ? "Enter" : key == "⌫" ? "Backspace" : key)
  end)
end

# The keys that aren't the Mac's with Ctrl for ⌘ there: see `NON_APPLE_DEFAULTS` in window/commands.jl
const OWN_KEYS = ("⌃⇧-" => "Alt+→", "⌃-" => "Alt+←", "⌘⌥←" => "Alt+←", "⌘⌥→" => "Alt+→", "⌘←" => "Home", "⌘→" => "End",
                  "⌥←" => "Ctrl+←", "⌥→" => "Ctrl+→", "⌥⌫" => "Ctrl+Backspace", "⌥Tab" => "Ctrl+Tab", "your Mac" => "your computer")

# What Ladder's own pages say of the Mac's dictionary, notifications, sounds and Keychain, and what's so on this system
const OWN_SENTENCES = (
  "the Mac's dictionary" => "your dictionary",
  "Ladder shows a notification at the top right of the screen" => Sys.iswindows() ? "Ladder shows a notification at the bottom right of the screen" : "Ladder shows a notification",
  "- Mac default is the sound that your Mac plays for most apps' notifications." =>
    Sys.iswindows() ? "- Windows default is the sound that Windows plays for most apps' notifications." : "- System default is the sound that your desktop's sound theme has for a new message.",
  "put its file in the Sounds folder of your Library: `~/Library/Sounds`. An AIFF, CAF or WAV file can be a choice." =>
    Sys.iswindows() ? "put its WAV file in the folder `%LOCALAPPDATA%\\Ladder\\Sounds`." : "put its file in the folder `~/.local/share/sounds`. An OGG or WAV file can be a choice.",
  "The Mac can turn off Ladder's notifications, or their sounds, for all kinds. In System Settings, click Notifications, then Ladder. Focus and Do Not Disturb also silence them." =>
    Sys.iswindows() ? "Windows can turn off Ladder's notifications, or their sounds, for all kinds. In Settings, click System, then Notifications, then Ladder. Do Not Disturb also silences them." :
                      "Your desktop can turn off Ladder's notifications for all kinds, in the Notifications part of its settings. Its Do Not Disturb also silences them.",
  "The alert sound is the one that you chose in the Sound settings of your Mac." =>
    Sys.iswindows() ? "The alert sound is the one that Windows has for Default Beep, in the Sound settings." : "The alert sound is the bell of your desktop's sound theme.",
  "Put the Ladder app in your Applications folder, then come back to this page." =>
    Sys.iswindows() ? "Run Install.cmd in Ladder's folder, then come back to this page." : "Run install.sh in Ladder's folder, then come back to this page.",
  "The default app is the one that opens a Markdown file when you double-click it in the Finder. macOS asks you to confirm the change." =>
    "The default app is the one that opens a Markdown file when you double-click it." *
    (Sys.iswindows() ? " The button opens the settings of Windows, where you choose Ladder for .md files." : ""),
  "**Open in Maps** opens the Maps app at the place. The address under the map is the one that Apple has for the place." =>
    "Ladder gets its maps from macOS, so the map itself shows only on a Mac. **Open in Maps** shows the place in your browser.",
  "Install it with `brew install typst`." => Sys.iswindows() ? "Install it with `winget install --id Typst.Typst`." :
    "Install it with your system's packages, or get it from [Typst's releases](https://github.com/typst/typst/releases).",
  "It needs ffmpeg: `brew install ffmpeg`." => Sys.iswindows() ? "It uses your own ffmpeg, or the one that comes with Ladder." :
    "It uses your own ffmpeg, or the one that comes with Ladder. That one writes an .mp4 file as VP9, which web browsers and VLC play. Yours writes H.264, which plays everywhere.",
  "macOS plays the files, so the players take what QuickTime takes: MP3, M4A, WAV, AIFF and FLAC sound, and MP4 and MOV video." =>
    "They take most kinds of sound and video, like MP3, M4A, WAV, OGG and FLAC, and MP4, MOV, WebM and MKV.",
  " The first time, macOS asks whether Ladder may use the microphone." => "",
  "The first time a recorder starts, macOS asks whether the app may use the microphone. The" => "The",
  "To read what was said in the video, move the mouse over it, and click the button under the one that makes it fill the window. The first time, macOS writes down what's said in the file. A line that plays part of a file shows what was said in that part. A button in the drop-down copies the words." =>
    "On a Mac, Ladder can also write down what's said in the video.",
  "Right-click a clip and choose Transcribe, and macOS writes down what's said in it. Show Transcript, in the same menu, lists the phrases with their times." =>
    "On a Mac, Ladder can write down what's said in a clip. In a video that has such a transcript, right-click the clip and choose Show Transcript to list the phrases with their times.",
  "Move the mouse over the player and click the button beside its top right corner, and macOS writes down what's said in the file. While macOS works, a note under the player says how far it has got. The words go into a paragraph under the player, and you can change them as you would any text. macOS does this on your Mac, so the sound stays there. It needs macOS 26 or later." =>
    "On a Mac, Ladder can also write down what's said in the file.",
  " When photos say where they were taken, as a phone's photos do, a map over the grid has a dot for each one. Click a dot to go to its photo." => "",
  "- **The Trash.** Your home folder lists it. Each thing has the folder that it was in. Choose one and press ⌘⌫, or right-click it and choose Put Back, to move it back there. Ladder never empties the Trash. The Finder does that.\n" => "",
  "In Downloads, Pictures and the Trash, click" => "In Downloads and Pictures, click",
  "For more room for the page, choose" => "Press F11 to have the window fill the screen, and F11 again to put it back. For more room for the page, choose",
  "the version of your macOS" => Sys.iswindows() ? "the version of your Windows" : "the name of your system",
  "Ladder's layout is its own: macOS doesn't let another app move the icons of the Mac's desktop, so those stay where they are." =>
    "Ladder's layout is its own, so the icons of your computer's own desktop stay where they are.",
  "With the Mac's appearance on Auto, that's at night. " => "",
  "Ladder renders it on the Mac's graphics card, with" => "Ladder renders it on the graphics card of a Mac, so on this computer the block only says so. A render has",
  "or in the Mac's app for it" => "or in your usual app for it",
  "The Mac's print panel shows the page as it's drawn for paper." => "The page opens as a PDF file in the app that you read those with, and that app prints it.",
  "on this Mac" => "on this computer",
  "your Keychain" => Sys.iswindows() ? "Credential Manager" : "your keyring", "the Keychain" => Sys.iswindows() ? "Credential Manager" : "the keyring")

"""
The text of one of Ladder's own pages, with the keys, the Finder and the Trash
as Windows and Linux know them when it isn't a Mac. A sign with the full stop
or the comma of a sentence after it is a key by itself: "hold ⌘, and click".
"""
page_words(text::AbstractString) = begin
  Sys.isapple() && return text
  text = replace(text, OWN_SENTENCES...)
  text = replace(text, OWN_KEYS...)
  text = replace(text, r"(?<=[Hh]old )[⌘⌥⇧⌃](?=[,.])|(?<![⌘⌥⇧⌃])[⌘⌥⇧⌃](?=\.(\s|$))"m => m -> m == "⌥" ? "Alt" : m == "⇧" ? "Shift" : "Ctrl")
  key_tip(text)
end

"What a tooltip shows: `words`, with room around them"
tip_label(words) = Box(padding(10px, 7px), label(key_tip(words), 12px, color=TIP_INK))

# --- lists that float over the page, and a few more looks ---------------------------

"True when the page's theme is a dark one"
dark_page() = RGBA(colours.bg).r < 0.5

"True when the page's theme is a warm cream one, like sepia"
warm_page() = (c = RGBA(colours.bg); c.r >= 0.5 && c.r - c.b > 0.02)

"""
What's behind the plan's paper, round the table of measures and at the foot of
a takeoff: the theme's colour for things that float over the page, which is a
little lighter than the page. In a dark page it's the page's own colour.
"""
takeoff_back() = dark_page() ? colours.bg : colours.float

"""
`s` cut short with … so that it's no wider than `wide` at `size`, in the
`weight` of the font, like "Semibold". It's all of `s` when it fits, and when
there's no width to fit it to yet.
"""
elide(s::AbstractString, size, wide; weight="") = begin
  face = Face(SANS, weight, size, colours.ink, false)
  (wide <= 0px || measure(face, s) <= wide) && return String(s)
  # The most letters that fit with the … after them
  cs = collect(s)
  lo, hi = 0, length(cs)
  while lo < hi
    mid = (lo + hi + 1) ÷ 2
    measure(face, rstrip(String(cs[1:mid])) * "…") <= wide ? (lo = mid) : (hi = mid - 1)
  end
  rstrip(String(cs[1:lo])) * "…"
end

const FLOAT_ROW = 28px   # how tall a row of such a list is

"""
A row of such a list. `picked` is the row that Return takes, and `on` is the
one that's chosen now, which is in bold. `short` is a word at its right.
`icon` goes at its left, in the colour `tint` when it has one. `after` holds
the nodes that go at its right end, like the square of a chart column's colour.
"""
float_row(name, short=""; picked=false, on=false, icon="", tint=nothing, after=()) = begin
  c = found_colours()
  Row(width(grow=grow), height(FLOAT_ROW), padding(8px, 0px), radius(6px), child_gap=8px, Alignment.Center,
      background(picked ? c.pick : c.frame),
    (isempty(icon) ? () : (Icon(icon, size=14px, color=something(tint, on ? c.ink : c.dim)),))...,
    Row(width(grow=grow), height(grow=grow), Alignment.Center, clip=true, label(name, 13px, color=c.ink, weight=on ? "Semibold" : "")),
    (isempty(short) ? () : (Box(label(short, 12px, color=c.dim)),))..., after...)
end

const FOUND = RGBA(1.0, 0.78, 0.16, 0.45)   # the colour of the mark over words that a search found: in the page, in a list of what it found
const FOUND_PAD = (1px, 2px)                 # the room round the words that such a mark is over: at each side, and over and under them

"The colours of the list: Centient's cream in a warm light page, grey in a paper one, and the page's own in a dark one"
found_colours() = dark_page() ?
  (frame=colours.float, pick=colours.active, ink=colours.ink, dim=colours.dim, line=colorant"rgb(86,86,94)", rule=colours.line,
   shade=RGBA(0, 0, 0, 0.4)) :
  warm_page() ?
  (frame=colorant"rgb(233,224,202)", pick=colorant"rgb(224,212,185)", ink=colorant"rgb(27,23,16)", dim=colorant"rgb(110,104,88)",
   line=colorant"rgb(176,164,136)", rule=colorant"rgb(221,212,192)", shade=RGBA(60 / 255, 45 / 255, 20 / 255, 0.2)) :
  (frame=colorant"rgb(245,245,245)", pick=colorant"rgb(233,233,233)", ink=colorant"rgb(23,23,23)", dim=colorant"rgb(104,104,104)",
   line=colorant"rgb(174,174,174)", rule=colorant"rgb(222,222,222)", shade=RGBA(0, 0, 0, 0.14))

"A thin line between two groups of buttons"
rule() = Box(width(9px), height(16px), Alignment.Center, Box(width(1px), height(16px), background(colours.line)))

"`c` with `alpha` of its colour, from 0 for none to 1 for all"
tint(c, alpha) = (k = convert(RGBA{Float64}, c); RGBA(k.r, k.g, k.b, alpha))

"The lines that `words` take in `face` when they have `room` px across"
wrapped(face::Face, words, room) = begin
  out = String[]
  line = ""
  for word in split(words)
    longer = isempty(line) ? String(word) : line * " " * word
    if isempty(line) || num(measure(face, longer)) <= room
      line = longer
    else
      push!(out, line)
      line = String(word)
    end
  end
  push!(out, line)
end

const ROW_H = 24px

const LISTING_W = 340px

const PANEL_PAD = 6px

const PREVIEW_LINES = 12

const LINE_H = 18px          # the height of a line of a file's text

const TEXT_PAD = 8px         # above the first line and under the last

const PAGE_W = 420px   # how wide a page of a PDF file shows

const ZOOM_STEP = 1.25   # how much bigger the + button, and ⌘+, make a picture

const FILL_SIDE = 24px   # how wide and how tall the button is that makes a picture fill the window

const CHECK_BAD = colorant"rgb(200,60,50)"

const MOST_CHOICES = 8     # the rows that such a list shows before it scrolls

const MARK_FILL = 0.13   # how strong the accent colour is behind a thing that's marked

const THEME_ORDER = (:sepia, :paper, :night)

const NOTE_GAP = 18px    # the least room between a name and what it is

const SPELL_RED = colorant"rgb(222,70,56)"

const OUTCOME_ROUND = 7px       # how round the corners of an open box are, and of the rest under it

const MEMBERS_H = 430px         # the tallest that the list is. The wheel moves through the rest.

const EDGE_W = 8px   # how wide the strip is. Half of it is over the sidebar and half over the page.

const SIDE_GAP = 8px     # the room over the sidebar's list, and over the panel at the right, while the bar hides

const OMNI_FOOT = 12.0         # how far the foot of the commands' list flares out onto the bar

const PICK_FAILED = colorant"rgb(200,60,50)"

"The colours of the chips for things that show in the window, in their order. A chip and the line round its thing have the same colour."
const CHIP_MARKS = [colorant"rgb(48,128,236)", colorant"rgb(226,112,28)", colorant"rgb(36,150,84)", colorant"rgb(148,76,206)"]

const QUEUED_LINE = colorant"rgb(128,146,176)"   # the line round a thing whose request waits
