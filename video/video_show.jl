# A Video and a Frame in a page
#
# Code of a page that comes to a Video shows a player, and code that comes to
# a Frame shows a picture: in a `result` block, a `ui` block or a sum.
#
#     ```result
#     Video((960px, 540px), rise=2s, rest=1s) do at
#       Plane(x=(0, 7), y=(-1.4, 1.4), width=800px, Axes(), Graph(sin, draw=at.rise))
#     end
#     ```
#
# The player is UI.jl's VideoPlayer, with the controls that a video file has.
# Ladder draws the frame of each moment as the video plays, so nothing is
# rendered first. When a number of the page changes, the code makes the video
# again, and the player carries on at the time where it was.
#
# The code of a page has `Video`, `Frame` and the names of `NAMES` with no
# line that loads them: see `sandbox` in code/page_names.jl.

@use Skia
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" Stack Box padding Image Text width height GrowType radius background SemanticUI ConcreteRect describe draw VideoPlayer
@use "github.com/jkroso/UI.jl/Interface/media" Drawn
@use Colors: @colorant_str
@use "../blocks/live_view" present present_outcome bare
@use "../window/fill_view" fill_wide
@use "./video" => Videos
@use "./video" Video Frame part looked
@use "./video_draw" => Drawing
@use "./video_draw" paint
@use "./plane" => Planes
@use "./scene" => Scenes

export NAMES, named, drawn, Still, TALLEST, CORNERS

"The most that the picture of a video is tall in a page. A video that's bigger is shown smaller."
const TALLEST = 520px

"How round the corners of a frame's picture are: as round as a video's"
const CORNERS = 8px

num(x) = Float64(x isa Real ? x : x.value)

"What a video shows for a moment whose part the page's code couldn't make: what Julia said"
failed(err) = looked() do
  said = replace(first(split(sprint(showerror, err), '\n')), r" in `Main\.[^`]*`" => "")
  Box(width(grow=GrowType.Grow), padding(32px), Text("This frame went wrong: " * said, size=16px, color=colorant"#FC6255"))
end

"The pictures of `v` as UI.jl's player takes them: Ladder draws the frame of each moment"
drawn(v::Video) = Drawn(num(v.wide), num(v.high), v.long) do ctx, left, top, wide, high, at
  # The part comes from the page's code, which can go wrong at one time and not at another. Drawing it is Ladder's.
  shown = try part(v, at) catch err; failed(err) end
  Base.ScopedValues.with(Scenes.preview => true) do
    paint(ctx, Frame(shown, v.wide, v.high), left, top, wide, high)
  end
end

present(v::Video) = VideoPlayer(source=drawn(v), height=min(v.high, TALLEST))

"The picture of a frame, as wide as its room and no wider than the frame"
@def mutable struct Still <: SemanticUI
  frame::Frame
end

present(f::Frame) = Still(frame=f)
bare(::Still) = true
fill_wide(s::Still) = s.frame.wide

# The box of a piece of code that ⌘Return ran shows a video in its player too, and a frame as its picture
present_outcome(v::Video) = present(v)
present_outcome(f::Frame) = present(f)

describe(s::Still) =
  Stack(width(grow=GrowType.Grow, max=s.frame.wide), radius(CORNERS), background(colorant"black"),
    Image(width(grow=GrowType.Grow), aspect=num(s.frame.wide) / num(s.frame.high)))

draw(ctx, size, ui::ConcreteRect, s::Still) = begin
  left, top, wide, high = Float32(num(ui.left)), Float32(num(ui.top)), Float32(num(ui.width)), Float32(num(ui.height))
  clip = Skia.sk_path_new()
  Skia.sk_path_add_rounded_rect(clip, Ref(Skia.sk_rect_t(left, top, left + wide, top + high)), Float32(num(CORNERS)), Float32(num(CORNERS)), Skia.SK_PATH_DIRECTION_CW)
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_path_with_operation(ctx, clip, Skia.SK_CLIP_OP_INTERSECT, true)
  paint(ctx, s.frame, left, top, wide, high)
  Skia.sk_canvas_restore(ctx)
  Skia.sk_path_delete(clip)
end

"""
The names that the code of every page has for videos, each with the module
that makes it. `pixels` gives the pixels of a frame, and the rest are in
video.jl, plane.jl and scene.jl.
"""
const NAMES = (
  (Scenes, (:Scene, :Camera, :Material, :Lathe, :Fur, :Floor, :AreaLight)),
  (Videos, (:Video, :Frame, :early, :bezier, :over, :mix, :smooth)),
  (Drawing, (:pixels,)),
  (Planes, (:Plane, :RadialGradient, :Axes, :Grid, :Graph, :Curve, :Area, :Bars, :Line, :Arrow, :Dot, :Circle, :Polygon, :Label, :Maths, :riemann)))

"What the name `name` of `NAMES` is"
named(name::Symbol) = begin
  for (from, names) in NAMES
    name in names && return getfield(from, name)
  end
  error("$name is no name for videos")
end
