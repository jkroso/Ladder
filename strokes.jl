# Lines, shapes and words drawn straight onto a canvas of Skia's: what a takeoff's
# plan, a map, a sketch and a schedule draw with. Each one makes its paint and
# deletes it again.
#
#     trace(ctx, [(0, 0), (40, 20)], colours.ink, 2)   # a line through two places
#     round_box(ctx, 10, 10, 80, 24, 6, fill=colours.float)

@use "github.com/jkroso/MiniFB.jl/skia" sk_color
@use Skia
@use "github.com/jkroso/UI.jl"...
@use "./look" exports...

export plan_sampling, paint_picture, ink, path_through, trace, text_blob, write_ink, round_box, shadow_box, disc

"How a picture is drawn bigger or smaller than it is: by straight lines between its pixels"
const plan_sampling = Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                 Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_NONE)

const SCRATCH_FILL = Ref{Ptr{Skia.sk_paint_t}}(C_NULL)
const SCRATCH_STROKE = Ref{Ptr{Skia.sk_paint_t}}(C_NULL)
const SCRATCH_IMG_PAINT = Ref{Ptr{Skia.sk_paint_t}}(C_NULL)
const SCRATCH_PATH = Ref{Ptr{Skia.sk_path_t}}(C_NULL)
const SCRATCH_DASH = Ref{Ptr{Skia.sk_path_effect_t}}(C_NULL)
const SCRATCH_RECT_A = Ref{Skia.sk_rect_t}()
const SCRATCH_RECT_B = Ref{Skia.sk_rect_t}()
const PLAN_SAMPLING_REF = Ref(plan_sampling)

__init__() = begin
  SCRATCH_FILL[] = C_NULL
  SCRATCH_STROKE[] = C_NULL
  SCRATCH_IMG_PAINT[] = C_NULL
  SCRATCH_PATH[] = C_NULL
  SCRATCH_DASH[] = C_NULL
  nothing
end

scratch_fill(colour) = begin
  p = SCRATCH_FILL[]
  if p == C_NULL
    p = Skia.sk_paint_new()
    Skia.sk_paint_set_antialias(p, true)
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_FILL)
    SCRATCH_FILL[] = p
  end
  Skia.sk_paint_set_color(p, sk_color(colour))
  p
end

scratch_stroke(colour, wide; dashed::Bool=false) = begin
  p = SCRATCH_STROKE[]
  if p == C_NULL
    p = Skia.sk_paint_new()
    Skia.sk_paint_set_antialias(p, true)
    Skia.sk_paint_set_style(p, Skia.SK_PAINT_STYLE_STROKE)
    Skia.sk_paint_set_stroke_join(p, Skia.SK_STROKE_JOIN_ROUND)
    Skia.sk_paint_set_stroke_cap(p, Skia.SK_STROKE_CAP_ROUND)
    SCRATCH_STROKE[] = p
  end
  Skia.sk_paint_set_color(p, sk_color(colour))
  Skia.sk_paint_set_stroke_width(p, Float32(wide))
  if dashed
    ef = SCRATCH_DASH[]
    if ef == C_NULL
      ef = Skia.sk_path_effect_create_dash(Float32[6, 5], Cint(2), 0f0)
      SCRATCH_DASH[] = ef
    end
    Skia.sk_paint_set_path_effect(p, ef)
  else
    Skia.sk_paint_set_path_effect(p, C_NULL)
  end
  p
end

scratch_path() = begin
  p = SCRATCH_PATH[]
  if p == C_NULL
    p = Skia.sk_path_new()
    SCRATCH_PATH[] = p
  else
    Skia.sk_path_rewind(p)
  end
  p
end

"Draw the part `from` of a picture of Skia's into the part `to` of the window. Each is a left, a top, a width and a height."
paint_picture(ctx, image, from, to) = begin
  if Threads.threadid() == 1
    p = SCRATCH_IMG_PAINT[]
    if p == C_NULL
      p = Skia.sk_paint_new()
      Skia.sk_paint_set_antialias(p, true)
      SCRATCH_IMG_PAINT[] = p
    end
    return paint_picture(ctx, image, from, to, p)
  end
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  paint_picture(ctx, image, from, to, paint)
  Skia.sk_paint_delete(paint)
end

"The same, drawn with `paint`, which the caller deletes"
paint_picture(ctx, image, from, to, paint) = begin
  if Threads.threadid() == 1
    SCRATCH_RECT_A[] = Skia.sk_rect_t(Float32(from[1]), Float32(from[2]), Float32(from[1] + from[3]), Float32(from[2] + from[4]))
    SCRATCH_RECT_B[] = Skia.sk_rect_t(Float32(to[1]), Float32(to[2]), Float32(to[1] + to[3]), Float32(to[2] + to[4]))
    Skia.sk_canvas_draw_image_rect(ctx, image, SCRATCH_RECT_A, SCRATCH_RECT_B, PLAN_SAMPLING_REF, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
    return
  end
  a = Ref(Skia.sk_rect_t(Float32(from[1]), Float32(from[2]), Float32(from[1] + from[3]), Float32(from[2] + from[4])))
  b = Ref(Skia.sk_rect_t(Float32(to[1]), Float32(to[2]), Float32(to[1] + to[3]), Float32(to[2] + to[4])))
  Skia.sk_canvas_draw_image_rect(ctx, image, a, b, PLAN_SAMPLING_REF, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
end

"A paint for lines `wide` px wide, or for filling when `wide` is 0"
ink(colour, wide=0.0) = begin
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, sk_color(colour))
  Skia.sk_paint_set_style(paint, wide > 0 ? Skia.SK_PAINT_STYLE_STROKE : Skia.SK_PAINT_STYLE_FILL)
  if wide > 0
    Skia.sk_paint_set_stroke_width(paint, Float32(wide))
    Skia.sk_paint_set_stroke_join(paint, Skia.SK_STROKE_JOIN_ROUND)
    Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
  end
  paint
end

fill_path!(shape, ps, closed) = begin
  for (i, (x, y)) in enumerate(ps)
    i == 1 ? Skia.sk_path_move_to(shape, Float32(x), Float32(y)) : Skia.sk_path_line_to(shape, Float32(x), Float32(y))
  end
  closed && Skia.sk_path_close(shape)
  shape
end

"Skia's path through the places `ps`. `closed` joins its end to its start."
path_through(ps, closed) = fill_path!(Skia.sk_path_new(), ps, closed)

"""
Draw a line through the places `ps`. `fill` colours what's inside it, but not
what's inside one of the outlines `holes`. `closed` joins its end to its start.
`dashed` draws it in dashes.
"""
trace(ctx, ps, colour, wide; fill=nothing, closed=false, holes=(), dashed=false) = begin
  length(ps) < 2 && return
  main = Threads.threadid() == 1
  shape = main ? fill_path!(scratch_path(), ps, closed) : path_through(ps, closed)
  if fill !== nothing
    paint = main ? scratch_fill(fill) : ink(fill)
    Skia.sk_canvas_save(ctx)
    for hole in holes
      length(hole) < 3 && continue
      cut = path_through(hole, true)
      Skia.sk_canvas_clip_path_with_operation(ctx, cut, Skia.SK_CLIP_OP_DIFFERENCE, true)
      Skia.sk_path_delete(cut)
    end
    Skia.sk_canvas_draw_path(ctx, shape, paint)
    Skia.sk_canvas_restore(ctx)
    main || Skia.sk_paint_delete(paint)
  end
  if main
    Skia.sk_canvas_draw_path(ctx, shape, scratch_stroke(colour, wide; dashed))
  else
    paint = ink(colour, wide)
    if dashed
      dashes = Float32[6, 5]
      effect = Skia.sk_path_effect_create_dash(dashes, Cint(2), 0f0)
      Skia.sk_paint_set_path_effect(paint, effect)
      Skia.sk_path_effect_unref(effect)
    end
    Skia.sk_canvas_draw_path(ctx, shape, paint)
    Skia.sk_paint_delete(paint)
    Skia.sk_path_delete(shape)
  end
end

"""
A Skia text blob of `words` in `font`, a raw Skia font. Skia is told how many
bytes the words have. A SubString has no zero byte at its end, so Skia would
read on to the end of the whole string if it looked for one.
"""
text_blob(words::Union{String,SubString{String}}, font) =
  GC.@preserve words Skia.sk_textblob_make_from_text(pointer(words), Csize_t(ncodeunits(words)), font, Skia.SK_TEXT_ENCODING_UTF8)
text_blob(words::AbstractString, font) = text_blob(String(words), font)

"Write `words` on the canvas, with their left end at `x` and the line that they stand on at `y`"
write_ink(ctx, words, x, y, face::Face) = begin
  main = Threads.threadid() == 1
  paint = main ? scratch_fill(face.color) : ink(face.color)
  blob = text_blob(words, skia_font(face.family, face.size, face.style).raw)
  Skia.sk_canvas_draw_text_blob(ctx, blob, Float32(x), Float32(y), paint)
  Skia.sk_textblob_unref(blob)
  main || Skia.sk_paint_delete(paint)
end

"Draw a box whose corners have the radius `r`. `fill` colours it in, and `line` draws its edge, `wide` px wide."
round_box(ctx, x, y, w, h, r; fill=nothing, line=nothing, wide=1.0) = begin
  (fill === nothing && line === nothing) && return
  main = Threads.threadid() == 1
  rect = main ? (SCRATCH_RECT_A[] = Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)); SCRATCH_RECT_A) :
                Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  rf = Float32(r)
  if fill !== nothing
    paint = main ? scratch_fill(fill) : ink(fill)
    rf == 0f0 ? Skia.sk_canvas_draw_rect(ctx, rect, paint) : Skia.sk_canvas_draw_round_rect(ctx, rect, rf, rf, paint)
    main || Skia.sk_paint_delete(paint)
  end
  if line !== nothing
    paint = main ? scratch_stroke(line, wide) : ink(line, wide)
    rf == 0f0 ? Skia.sk_canvas_draw_rect(ctx, rect, paint) : Skia.sk_canvas_draw_round_rect(ctx, rect, rf, rf, paint)
    main || Skia.sk_paint_delete(paint)
  end
end

"""
Draw a soft shadow of `colour` round the box whose corners have the radius `r`.
It falls `fall` pixels down and fades out over `blur` pixels. None of it falls
on the box, so what's in the box shows as it is.
"""
shadow_box(ctx, x, y, w, h, r, colour; blur=10.0, fall=0.0) = begin
  rect = Ref(Skia.sk_rect_t(Float32(x), Float32(y), Float32(x + w), Float32(y + h)))
  add(p) = Skia.sk_path_add_rounded_rect(p, rect, Float32(r), Float32(r), Skia.SK_PATH_DIRECTION_CW)
  shape = Skia.sk_path_new()
  add(shape)
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_path_with_operation(ctx, shape, Skia.SK_CLIP_OP_DIFFERENCE, true)
  paint_shadow(add, ctx, colour; blur=Float32(blur), y=Float32(fall))
  Skia.sk_canvas_restore(ctx)
  Skia.sk_path_delete(shape)
end

"Draw a filled circle"
disc(ctx, x, y, r, colour) = begin
  main = Threads.threadid() == 1
  paint = main ? scratch_fill(colour) : ink(colour)
  Skia.sk_canvas_draw_circle(ctx, Float32(x), Float32(y), Float32(r), paint)
  main || Skia.sk_paint_delete(paint)
end
