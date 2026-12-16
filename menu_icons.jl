# The icons of Ladder's menus: small drawings in a few colours, as a CAD
# program has. Each has a dark outline, pale faces and one or two parts in
# blue, green or red.
#
#     MenuIcon(name="copy")            # a node that shows one
#     draw_menu_icon(ctx, "copy", 8, 8, 15, menu_look())
#
# An icon is a list of layers on a grid of 24 by 24, drawn in order. Each
# layer is an outline, written as SVG writes a path, with the name of its
# colour, and how wide its line is. A layer with no width is filled. The
# colours are in `menu_look`, so an icon goes with the page's theme. A name
# that this file doesn't draw is one of the Bootstrap icons that UI.jl has,
# like "calendar", in the colour of text.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" flt
@use "github.com/jkroso/MiniFB.jl/skia" sk_color
@use "github.com/jkroso/UI.jl" px SemanticUI ConcreteRect Box width height describe draw inputs load_icon render_svg
@use "./look" colours dark_page warm_page
@use Colors: @colorant_str, RGBA, Colorant
@use Skia

export MenuIcon, MENU_ICONS, menu_look, draw_menu_icon

"The colours of a menu and of its icons, which go with the page's theme: cream, white or dark"
menu_look() = dark_page() ?
  (frame=colours.float, edge=colorant"rgb(86,86,94)", rule=colours.line, pick=colours.active, label=colours.ink, dim=colours.dim, danger=colorant"rgb(240,120,110)",
   shade=RGBA(0, 0, 0, 0.45),
   ink=colorant"rgb(214,212,206)", pale=colorant"rgb(96,94,90)", tan=colorant"rgb(128,124,112)", deep=colorant"rgb(70,68,64)", white=colorant"rgb(58,58,62)", lit=colorant"rgb(232,230,224)",
   blue=colorant"rgb(116,162,255)", sky=colorant"rgb(50,68,108)", green=colorant"rgb(124,200,134)", mint=colorant"rgb(44,82,52)",
   red=colorant"rgb(240,120,110)", rose=colorant"rgb(122,54,48)", amber=colorant"rgb(232,184,84)") :
  (; (warm_page() ?
      (frame=colorant"rgb(249,247,241)", edge=colorant"rgb(205,197,176)", rule=colorant"rgb(225,220,203)", pick=colorant"rgb(236,230,214)",
       label=colorant"rgb(41,37,31)", dim=colorant"rgb(112,106,94)", shade=RGBA(60 / 255, 45 / 255, 20 / 255, 0.2)) :
      (frame=colorant"rgb(253,253,253)", edge=colorant"rgb(208,208,208)", rule=colorant"rgb(228,228,228)", pick=colorant"rgb(238,238,238)",
       label=colorant"rgb(30,30,30)", dim=colorant"rgb(108,108,108)", shade=RGBA(0, 0, 0, 0.16)))...,
   danger=colorant"rgb(181,52,48)",
   ink=colorant"rgb(41,37,31)", pale=colorant"rgb(233,229,217)", tan=colorant"rgb(183,177,161)", deep=colorant"rgb(134,127,110)", white=colorant"rgb(255,255,255)", lit=colorant"rgb(255,255,255)",
   blue=colorant"rgb(62,113,230)", sky=colorant"rgb(222,232,253)", green=colorant"rgb(81,140,89)", mint=colorant"rgb(194,250,200)",
   red=colorant"rgb(181,52,48)", rose=colorant"rgb(233,149,138)", amber=colorant"rgb(236,178,66)")

"One layer of an icon: the name of its colour, how wide its line is, or 0 for one that's filled, and its outline"
const Layer = Tuple{Symbol,Float64,String}

area(colour, d) = (colour, 0.0, d)
stroke(colour, d, wide=1.5) = (colour, Float64(wide), d)
"A shape that's filled and has a dark outline"
shape(colour, d, wide=1.3) = (area(colour, d), stroke(:ink, d, wide))
ring(x, y, r) = "M$(x - r) $y a$r $r 0 1 0 $(2r) 0 a$r $r 0 1 0 $(-2r) 0 Z"
icon(parts...) = Layer[l for p in parts for l in (p isa Layer ? (p,) : p)]

const SHEET_OF_PAPER = "M5 2.5 H14.5 L19 7 V21.5 H5 Z"
const PLUS = stroke(:blue, "M18.5 14.5 V22.5 M14.5 18.5 H22.5", 2.2)
const FOLDER = "M2.5 5 H9.5 L12 7.5 H21.5 V19.5 H2.5 Z"
const BLOCK_TOP, BLOCK_LEFT, BLOCK_RIGHT = "M12 2.5 L20.5 7 L12 11.5 L3.5 7 Z", "M3.5 7 L12 11.5 V21.5 L3.5 17 Z", "M20.5 7 L12 11.5 V21.5 L20.5 17 Z"

"Each icon of a menu, by its name"
const MENU_ICONS = Dict{String,Vector{Layer}}(
  # What's copied and selected
  "cut" => icon(stroke(:ink, "M8.6 14.8 L16.8 2.8 M15.4 14.8 L7.2 2.8", 1.7), area(:sky, ring(6.6, 18, 3.2)), area(:sky, ring(17.4, 18, 3.2)),
                stroke(:blue, ring(6.6, 18, 3.2) * ring(17.4, 18, 3.2), 1.8)),
  "copy" => icon(shape(:pale, "M3.5 2.5 H14.5 V16 H3.5 Z"), shape(:sky, "M8.5 7.5 H20.5 V21.5 H8.5 Z"), stroke(:blue, "M11.5 12 H17.5 M11.5 15 H17.5 M11.5 18 H15")),
  "paste" => icon(shape(:tan, "M3.5 4.5 H20.5 V21.5 H3.5 Z"), shape(:white, "M6.5 8 H17.5 V19 H6.5 Z", 1.0), area(:ink, "M8.5 2 H15.5 V6.5 H8.5 Z"),
                  stroke(:blue, "M9 11.5 H15 M9 15 H13")),
  "duplicate" => icon(shape(:pale, "M3.5 2.5 H14 V15 H3.5 Z"), shape(:pale, "M7.5 6.5 H18 V19.5 H7.5 Z"), PLUS),
  "select" => icon(area(:sky, "M5 5 H19 V19 H5 Z"), stroke(:blue, "M4 7.5 V4 H7.5 M10.5 4 H13.5 M16.5 4 H20 V7.5 M20 10.5 V13.5 M20 16.5 V20 H16.5 M13.5 20 H10.5 M7.5 20 H4 V16.5 M4 13.5 V10.5", 1.6)),
  "pointer" => icon(area(:ink, "M6 2 V19 L10.2 15.2 L13 21.6 L16 20.3 L13.2 14.2 H19 Z")),
  "clear" => icon(stroke(:ink, "M5.5 5.5 L18.5 18.5 M18.5 5.5 L5.5 18.5", 2)),
  "check" => icon(stroke(:green, "M4 12.5 L9.5 18 L20 6", 2.6)),
  # Agents, notes and finding
  "ask" => icon(area(:blue, "M10 2 L12.4 8.6 L19 11 L12.4 13.4 L10 20 L7.6 13.4 L1 11 L7.6 8.6 Z"), area(:ink, "M19 14.5 L20.2 17.8 L23.5 19 L20.2 20.2 L19 23.5 L17.8 20.2 L14.5 19 L17.8 17.8 Z")),
  "comment" => icon(shape(:sky, "M2.5 3.5 H21.5 V16.5 H12 L7 21.5 V16.5 H2.5 Z"), stroke(:blue, "M6.5 8 H17.5 M6.5 12 H14")),
  "note" => icon(shape(:sky, "M3.5 3.5 H20.5 V20.5 H3.5 Z"), stroke(:blue, "M7 8 H17 M7 12 H17 M7 16 H13")),
  "find" => icon(shape(:sky, ring(10, 10, 7), 1.7), stroke(:ink, "M15.3 15.3 L21.5 21.5", 2.8)),
  "spell" => icon(stroke(:ink, "M3 15 L7.5 3.5 L12 15 M4.6 11 H10.4", 1.8), stroke(:red, "M3 20.5 q1.5 -2.5 3 0 t3 0 t3 0"), stroke(:green, "M14 16.5 L17 19.5 L22.5 11.5", 2.2)),
  # Files
  "page" => icon(shape(:pale, SHEET_OF_PAPER), stroke(:ink, "M14.5 2.5 V7 H19", 1.1), stroke(:blue, "M8 11.5 H16 M8 14.5 H16 M8 17.5 H13")),
  "page_new" => icon(shape(:pale, SHEET_OF_PAPER), stroke(:ink, "M14.5 2.5 V7 H19", 1.1), PLUS),
  "folder" => icon(shape(:tan, FOLDER), shape(:pale, "M2.5 10 H21.5 V19.5 H2.5 Z")),
  "folder_new" => icon(shape(:tan, FOLDER), shape(:pale, "M2.5 10 H21.5 V19.5 H2.5 Z"), PLUS),
  "terminal" => icon(shape(:deep, "M2.5 4 H21.5 V20 H2.5 Z"), stroke(:lit, "M6 8.5 L9.5 12 L6 15.5", 1.8), stroke(:lit, "M12 15.5 H17", 1.8)),
  "window" => icon(shape(:white, "M2.5 4 H21.5 V20 H2.5 Z"), shape(:sky, "M2.5 4 H21.5 V8.5 H2.5 Z"), stroke(:blue, "M8 16.5 L15.5 11.5 M11.5 11.3 H15.7 V15", 1.7)),
  "open" => icon(stroke(:ink, "M12 4 H4 V20 H12", 2.4), stroke(:blue, "M9.5 12 H21 M16.5 7.5 L21 12 L16.5 16.5", 2)),
  "export" => icon(shape(:tan, "M5 9.5 H19 V21.5 H5 Z"), shape(:pale, "M5 9.5 H12 V21.5 H5 Z"), area(:blue, "M12 0.8 L16.8 6.8 H13.6 V15 H10.4 V6.8 H7.2 Z")),
  "import" => icon(shape(:tan, "M5 9.5 H19 V21.5 H5 Z"), shape(:pale, "M5 9.5 H12 V21.5 H5 Z"), area(:blue, "M12 16 L16.8 10 H13.6 V1.5 H10.4 V10 H7.2 Z")),
  "print" => icon(shape(:white, "M6.5 2.5 H17.5 V9 H6.5 Z"), shape(:tan, "M2.5 8.5 H21.5 V17.5 H2.5 Z"), shape(:white, "M6.5 14 H17.5 V21.5 H6.5 Z"), stroke(:blue, "M9 17 H15 M9 19.3 H13", 1.1)),
  "delete" => icon(shape(:rose, "M6 7.5 H18 L17 21.5 H7 Z"), stroke(:lit, "M9.8 10.5 V18.5 M14.2 10.5 V18.5", 1.5), stroke(:ink, "M9 4.5 V2.5 H15 V4.5", 1.4), shape(:red, "M3.5 4.5 H20.5 V7.5 H3.5 Z")),
  "undo" => icon(stroke(:blue, "M8.5 3.5 L3.5 8.5 L8.5 13.5 M4 8.5 H14 a6 6 0 0 1 0 12 H8", 2.1)),
  "again" => icon(stroke(:blue, "M19.5 9 A8 8 0 1 0 20 13.5 M20 3.5 V9 H14.5", 2)),
  "edit" => icon(shape(:sky, "M3 21 L4.8 15 L15.8 4 L20 8.2 L9 19.2 Z"), shape(:tan, "M15.8 4 L17.8 2 L22 6.2 L20 8.2 Z"), area(:ink, "M3 21 L3.9 18 L6 20.1 Z")),
  "eye" => icon(shape(:white, "M1.8 12 C6 5 18 5 22.2 12 C18 19 6 19 1.8 12 Z", 1.8), area(:ink, ring(12, 12, 3.7))),
  "eye_off" => icon(shape(:white, "M1.8 12 C6 5 18 5 22.2 12 C18 19 6 19 1.8 12 Z", 1.8), area(:ink, ring(12, 12, 3.7)), stroke(:red, "M4.5 20.5 L19.5 3.5", 2.2)),
  "star" => icon(shape(:amber, "M12 2 L15 8.6 L22.2 9.4 L16.8 14.2 L18.3 21.3 L12 17.7 L5.7 21.3 L7.2 14.2 L1.8 9.4 L9 8.6 Z")),
  "star_off" => icon(shape(:pale, "M12 2 L15 8.6 L22.2 9.4 L16.8 14.2 L18.3 21.3 L12 17.7 L5.7 21.3 L7.2 14.2 L1.8 9.4 L9 8.6 Z")),
  "drop" => icon(area(:blue, "M12 1.8 C15 7 19.2 11 19.2 15 a7.2 7.2 0 0 1 -14.4 0 C4.8 11 9 7 12 1.8 Z"), area(:sky, "M12 4.8 C14.4 8.8 17.6 12 17.6 15 a5.6 5.6 0 0 1 -11.2 0 C6.4 12 9.6 8.8 12 4.8 Z"),
                 stroke(:blue, "M9 15.5 a3.2 3.2 0 0 0 3 3", 1.5)),
  "sort" => icon(stroke(:ink, "M11 5 H21 M11 10 H18.5 M11 15 H16 M11 20 H13.5", 1.8), stroke(:blue, "M5.5 3.5 V20 M2.5 17 L5.5 20 L8.5 17", 1.8)),
  "filter" => icon(shape(:sky, "M3 4 H21 L14.5 12 V20.5 L9.5 17.5 V12 Z")),
  "link" => icon(stroke(:ink, "M14 9.8 a4.6 4.6 0 0 0 -6.5 0 l-3 3 a4.6 4.6 0 0 0 6.5 6.5 l1.4 -1.4", 2.1), stroke(:blue, "M10 14.2 a4.6 4.6 0 0 0 6.5 0 l3 -3 a4.6 4.6 0 0 0 -6.5 -6.5 l-1.4 1.4", 2.1)),
  # Kinds of text
  "paragraph" => icon(stroke(:ink, "M4 5 H20 M4 10 H20 M4 15 H20 M4 20 H13", 1.7)),
  "heading" => icon(stroke(:ink, "M5.5 4 V20 M18.5 4 V20 M5.5 12 H18.5", 2.6)),
  "heading2" => icon(stroke(:ink, "M3 4 V20 M13 4 V20 M3 12 H13", 2.3), stroke(:blue, "M17 12 a2.5 2.5 0 0 1 5 0.5 C22 15 17 17 17 20 H22", 1.8)),
  "heading3" => icon(stroke(:ink, "M3 4 V20 M13 4 V20 M3 12 H13", 2.3), stroke(:blue, "M17 11 H22 L19 14.2 a3 3 0 1 1 -2.2 5", 1.8)),
  "bullets" => icon(area(:blue, ring(4.5, 5.5, 2) * ring(4.5, 12, 2) * ring(4.5, 18.5, 2)), stroke(:ink, "M10 5.5 H21 M10 12 H21 M10 18.5 H21", 1.7)),
  "numbers" => icon(stroke(:blue, "M3 4 L5 2.8 V9 M2.8 14.5 a1.8 1.6 0 0 1 3.6 0.2 C6.4 16.6 2.8 18 2.8 20.4 H6.6", 1.6), stroke(:ink, "M10 5.5 H21 M10 12 H21 M10 18.5 H21", 1.7)),
  "todo" => icon(shape(:mint, "M3.5 5.5 H18.5 V20.5 H3.5 Z"), stroke(:green, "M7 12 L11 16 L21 4", 2.6)),
  "untick" => icon(shape(:white, "M4 4.5 H19.5 V20 H4 Z", 1.6)),
  "quote" => icon(area(:blue, "M3.5 4 H6.5 V20 H3.5 Z"), stroke(:ink, "M10.5 6 H21 M10.5 12 H21 M10.5 18 H17", 1.7)),
  "callout" => icon(shape(:sky, "M3 4 H21 V20 H3 Z"), area(:blue, "M3 4 H6 V20 H3 Z"), stroke(:ink, "M13.5 11 V16", 2), area(:ink, ring(13.5, 7.8, 1.3))),
  "bold" => icon(stroke(:ink, "M7 4 V20 H13.5 a4.3 4.3 0 0 0 0 -8.6 H7 M7 4 H12.5 a3.7 3.7 0 0 1 0 7.4", 2.8)),
  "italic" => icon(stroke(:ink, "M10 4 H18.5 M5.5 20 H14 M14.5 4 L9.5 20", 2)),
  "highlight" => icon(area(:amber, "M2.5 18 H21.5 V22 H2.5 Z"), stroke(:ink, "M6.5 15.5 L12 3 L17.5 15.5 M8.6 11 H15.4", 2)),
  "code" => icon(stroke(:ink, "M7.5 6 L2 12 L7.5 18 M16.5 6 L22 12 L16.5 18", 2), stroke(:blue, "M13.8 3.5 L10.2 20.5", 1.9)),
  "sum" => icon(stroke(:ink, "M18.5 6.5 V4 H5.5 L12 12 L5.5 20 H18.5 V17.5", 2), area(:blue, ring(20, 12, 2))),
  "math" => icon(stroke(:ink, "M2 13 L5 11.5 L8.5 19.5 L12 4 H22", 1.8), stroke(:blue, "M14 10 L20 17 M20 10 L14 17", 1.8)),
  "divider" => icon(stroke(:tan, "M5 5 H19 M5 19 H19", 1.6), stroke(:blue, "M2 12 H22", 2.2)),
  # Tables and sheets
  "table" => icon(area(:white, "M2.5 4 H21.5 V20 H2.5 Z"), area(:sky, "M2.5 4 H21.5 V9.3 H2.5 Z"), stroke(:ink, "M2.5 4 H21.5 V20 H2.5 Z", 1.4), stroke(:ink, "M2.5 9.3 H21.5 M2.5 14.6 H21.5 M9 4 V20 M15.3 4 V20", 0.9)),
  "sheet" => icon(area(:white, "M2.5 4 H21.5 V20 H2.5 Z"), area(:mint, "M2.5 4 H9 V20 H2.5 Z"), stroke(:ink, "M2.5 4 H21.5 V20 H2.5 Z", 1.4), stroke(:green, "M2.5 9.3 H21.5 M2.5 14.6 H21.5 M9 4 V20", 1.2)),
  "row_above" => icon(shape(:pale, "M2.5 13.5 H21.5 V20.5 H2.5 Z"), stroke(:ink, "M9 13.5 V20.5 M15.3 13.5 V20.5", 0.9), stroke(:blue, "M12 2 V10 M8 6 H16", 2.2)),
  "row_below" => icon(shape(:pale, "M2.5 3.5 H21.5 V10.5 H2.5 Z"), stroke(:ink, "M9 3.5 V10.5 M15.3 3.5 V10.5", 0.9), stroke(:blue, "M12 14 V22 M8 18 H16", 2.2)),
  "col_left" => icon(shape(:pale, "M13.5 2.5 H20.5 V21.5 H13.5 Z"), stroke(:ink, "M13.5 9 H20.5 M13.5 15.3 H20.5", 0.9), stroke(:blue, "M2 12 H10 M6 8 V16", 2.2)),
  "col_right" => icon(shape(:pale, "M3.5 2.5 H10.5 V21.5 H3.5 Z"), stroke(:ink, "M3.5 9 H10.5 M3.5 15.3 H10.5", 0.9), stroke(:blue, "M14 12 H22 M18 8 V16", 2.2)),
  "row_delete" => icon(shape(:rose, "M2.5 8 H21.5 V16 H2.5 Z"), stroke(:ink, "M9 8 V16 M15.3 8 V16", 0.9), stroke(:red, "M4.5 20.5 L19.5 3.5 M4.5 3.5 L19.5 20.5", 2)),
  "col_delete" => icon(shape(:rose, "M8 2.5 H16 V21.5 H8 Z"), stroke(:ink, "M8 9 H16 M8 15.3 H16", 0.9), stroke(:red, "M4.5 20.5 L19.5 3.5 M4.5 3.5 L19.5 20.5", 2)),
  "left" => icon(stroke(:blue, "M3 3 V21", 1.8), stroke(:ink, "M7 6 H20 M7 12 H15 M7 18 H18", 1.8)),
  "center" => icon(stroke(:blue, "M12 2.5 V21.5", 1.8), stroke(:ink, "M4 6 H20 M7.5 12 H16.5 M5.5 18 H18.5", 1.8)),
  "right" => icon(stroke(:blue, "M21 3 V21", 1.8), stroke(:ink, "M4 6 H17 M9 12 H17 M6 18 H17", 1.8)),
  # Blocks
  "insert" => icon(shape(:sky, "M3.5 3.5 H20.5 V20.5 H3.5 Z"), stroke(:blue, "M12 7.5 V16.5 M7.5 12 H16.5", 2.4)),
  "turn" => icon(stroke(:blue, "M3.5 10 A8.5 8.5 0 0 1 19 7.5 M19.5 2.5 V8 H14", 1.9), stroke(:ink, "M20.5 14 A8.5 8.5 0 0 1 5 16.5 M4.5 21.5 V16 H10", 1.9)),
  "up" => icon(shape(:pale, "M2.5 16.5 H21.5 V21 H2.5 Z"), area(:blue, "M12 1.5 L17.5 8 H13.7 V14 H10.3 V8 H6.5 Z")),
  "down" => icon(shape(:pale, "M2.5 3 H21.5 V7.5 H2.5 Z"), area(:blue, "M12 22.5 L17.5 16 H13.7 V10 H10.3 V16 H6.5 Z")),
  "run" => icon(shape(:mint, "M5.5 3 L20.5 12 L5.5 21 Z"), stroke(:green, "M8 7.3 L16 12 L8 16.7", 1.3)),
  "run_all" => icon(shape(:mint, "M2.5 4 L12 12 L2.5 20 Z"), shape(:mint, "M11.5 4 L21.5 12 L11.5 20 Z")),
  "pause" => icon(shape(:sky, "M5 3.5 H10 V20.5 H5 Z"), shape(:sky, "M14 3.5 H19 V20.5 H14 Z")),
  "levels" => icon(stroke(:ink, "M6.5 1.5 V22.5 M17.5 1.5 V22.5", 2), stroke(:blue, "M6.5 5.5 H17.5 M6.5 10 H17.5 M6.5 14.5 H17.5 M6.5 19 H17.5", 1.7)),
  "fill" => icon(stroke(:ink, "M9 3.5 H3.5 V9 M15 20.5 H20.5 V15", 1.5), stroke(:blue, "M13.5 10.5 L20.5 3.5 M15 3.5 H20.5 V9 M10.5 13.5 L3.5 20.5 M3.5 15 V20.5 H9", 1.9)),
  "wide" => icon(shape(:pale, "M6.5 4 H17.5 V20 H6.5 Z"), stroke(:blue, "M1.5 12 H22.5 M4.5 9 L1.5 12 L4.5 15 M19.5 9 L22.5 12 L19.5 15", 1.8)),
  "slides" => icon(shape(:sky, "M2.5 4 H21.5 V15.5 H2.5 Z"), stroke(:ink, "M1.5 3.5 H22.5", 2.2), stroke(:ink, "M12 15.5 V18 M7.5 22 L12 17.5 L16.5 22", 1.6), stroke(:blue, "M6.5 8.5 H14 M6.5 11.8 H11")),
  "chart" => icon(shape(:pale, "M4.5 12 H8.8 V20 H4.5 Z", 1), shape(:blue, "M10.2 6 H14.5 V20 H10.2 Z", 1), shape(:mint, "M15.9 9 H20.2 V20 H15.9 Z", 1), stroke(:ink, "M2 20.5 H22", 1.7)),
  "picture" => icon(shape(:sky, "M2.5 4 H21.5 V20 H2.5 Z"), area(:amber, ring(7.5, 8.8, 2)), area(:green, "M3.2 19.3 L9.5 12 L13 16 L16 13 L20.8 19.3 Z"), stroke(:ink, "M2.5 4 H21.5 V20 H2.5 Z", 1.4)),
  "video" => icon(shape(:deep, "M2.5 4 H21.5 V20 H2.5 Z"), area(:lit, "M9.5 8 L16 12 L9.5 16 Z"), stroke(:lit, "M5 6.5 V7.5 M5 11.5 V12.5 M5 16.5 V17.5 M19 6.5 V7.5 M19 11.5 V12.5 M19 16.5 V17.5", 1.6)),
  "diagram" => icon(stroke(:ink, "M12 8 V12 M5.5 16 V12 H18.5 V16", 1.4), shape(:sky, "M8 2.5 H16 V8 H8 Z"), shape(:pale, "M2 16 H9 V21.5 H2 Z"), shape(:mint, "M15 16 H22 V21.5 H15 Z")),
  # Solids and their views
  "cube" => icon(shape(:pale, BLOCK_TOP), shape(:tan, BLOCK_LEFT), shape(:deep, BLOCK_RIGHT)),
  "look_at" => icon(stroke(:ink, "M14 4 H4 V20 H14", 2.4), stroke(:blue, "M22 12 H9.5 M14 7.5 L9.5 12 L14 16.5", 2)),
  "fit" => icon(stroke(:ink, "M3.5 8.5 V3.5 H8.5 M15.5 3.5 H20.5 V8.5 M20.5 15.5 V20.5 H15.5 M8.5 20.5 H3.5 V15.5", 1.7), shape(:sky, "M8 8 H16 V16 H8 Z")),
  "section" => icon(shape(:pale, BLOCK_TOP), shape(:sky, BLOCK_LEFT), shape(:deep, BLOCK_RIGHT), stroke(:blue, "M6 10.5 V16 M8.5 12 V17.3", 1.3)),
  "measure" => icon(shape(:pale, "M2.5 15.5 L15.5 2.5 L21.5 8.5 L8.5 21.5 Z"), stroke(:ink, "M6.5 11.5 l2 2 M9.5 8.5 l3 3 M12.5 5.5 l2 2", 1.3)),
  "properties" => icon(area(:blue, ring(5, 6, 2) * ring(5, 12, 2) * ring(5, 18, 2)), stroke(:ink, "M10 6 H21 M10 12 H21 M10 18 H17", 1.7)),
  "move" => icon(stroke(:blue, "M12 2.5 V21.5 M2.5 12 H21.5 M9.5 5 L12 2.5 L14.5 5 M9.5 19 L12 21.5 L14.5 19 M5 9.5 L2.5 12 L5 14.5 M19 9.5 L21.5 12 L19 14.5", 1.8)),
)

const PATHS = Dict{String,Vector{Tuple{Symbol,Float64,Ptr{Skia.sk_path_t}}}}()
__init__() = (empty!(PATHS); nothing)   # a path made while the app was built is gone

"The layers of the icon `name`, with each outline as Skia has it"
layers(name) = get!(PATHS, name) do
  map(MENU_ICONS[name]) do (colour, wide, d)
    p = Skia.sk_path_new()
    Skia.sk_path_parse_svg_string(p, d)
    (colour, wide, p)
  end
end

"Draw the icon `name` in a square of `side` px whose left top corner is at `(x, y)`, in the colours `look`. `faded` is one that can't be chosen now."
draw_menu_icon(ctx, name, x, y, side, look; faded=false) = begin
  clear(c) = (c = convert(RGBA{Float64}, c); faded ? RGBA(c.r, c.g, c.b, 0.35c.alpha) : c)
  if !haskey(MENU_ICONS, name)
    data = try load_icon(name) catch; nothing end
    data === nothing || render_svg(ctx, px(x + 0.04side), px(y + 0.04side), px(0.92side), px(0.92side), data.paths, data.viewbox, clear(look.ink))
    return nothing
  end
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_translate(ctx, Float32(x), Float32(y))
  Skia.sk_canvas_scale(ctx, Float32(side / 24), Float32(side / 24))
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_stroke_cap(paint, Skia.SK_STROKE_CAP_ROUND)
  Skia.sk_paint_set_stroke_join(paint, Skia.sk_stroke_join_t(1))
  for (colour, wide, path) in layers(name)
    Skia.sk_paint_set_color(paint, sk_color(clear(getfield(look, colour))))
    Skia.sk_paint_set_style(paint, Skia.sk_paint_style_t(wide > 0 ? 1 : 0))
    Skia.sk_paint_set_stroke_width(paint, Float32(wide))
    Skia.sk_canvas_draw_path(ctx, path, paint)
  end
  Skia.sk_paint_delete(paint)
  Skia.sk_canvas_restore(ctx)
  nothing
end

"An icon of a menu: one that `MENU_ICONS` draws, or one of the Bootstrap icons that UI.jl has"
@def mutable struct MenuIcon <: SemanticUI
  name::String = ""
  side::px = 15px
  faded::Bool = false
end
describe(i::MenuIcon) = Box(width(i.side), height(i.side))
inputs(i::MenuIcon) = (i.name, i.side, i.faded, dark_page(), warm_page())
draw(ctx, size, ui::ConcreteRect, i::MenuIcon) = draw_menu_icon(ctx, i.name, flt(ui.left), flt(ui.top), flt(ui.width), menu_look(); faded=i.faded)
