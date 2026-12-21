# The menu of a right-click on a design
#
# A right-click picks what's under the mouse, as a left click does, and the
# menu has the commands that go on it: a face can be extruded, an edge can be
# rounded, and a body can be hidden. With nothing under the mouse, the menu is
# the design's own. A drag of the right button still turns the design: view.jl
# shows the menu when the button comes up where it went down.
#
# A design that only shows, in a page, has the items that change how it's seen.
# The page's menu adds the block's own items under them.

@use "../menu" MenuItem menu_items
@use "./view" => Views
@use "./view" DesignView command_icon design_icon fit! start! sketch look_at! showing leave! delete_picked! rename_body! apply! mass_centre undo! redo! section_cut show_section!
@use "./design" => Designs
@use "./scene" => Scenes

"The item of the command `id`, or nothing when this SolidCraft has no such command"
command(v, id; w=Views.window_of(v)) =
  haskey(v.model.commands, id) ? MenuItem(Views.command_name(v, id), () -> start!(v, id, w), icon=design_icon(command_icon(v, id)), keys=get(Views.KEYS_OF, id, "")) :
  id == "parameters" ? MenuItem("Parameters", () -> start!(v, id, w), icon="sum") : nothing

"The items of `list` that are there, with a line between two groups and none at the ends"
grouped(groups) = begin
  out = Any[]
  for g in groups
    there = filter(!isnothing, g)
    isempty(there) && continue
    isempty(out) || push!(out, "-")
    append!(out, there)
  end
  out
end

"Turn the eye of `v` to look straight at the face `n` of the body `name`"
look_at_face!(v::DesignView, name, n) = begin
  i = findfirst(s -> s.name == name, v.model.shapes)
  i === nothing && return v
  shape = v.model.shapes[i]
  k = findfirst(==(n), shape.face)
  k === nothing && return v
  d = shape.normals[3k-2]
  tilt = asind(clamp(d[3], -1.0, 1.0))
  turn = abs(d[3]) > 0.999 ? -90.0 : atand(d[2], d[1])
  v.eye = Scenes.fit(Scenes.Eye(v.eye.target, turn, tilt, v.eye.distance, v.eye.wide), Scenes.box(showing(v)), (v.area[3], v.area[4]))
  v
end

"Show only the bodies `names`"
isolate!(v::DesignView, names) = begin
  others = Any[String(b["name"]) for b in Designs.bodies(v.model) if !(String(b["name"]) in names)]
  isempty(others) || Designs.show!(v.model, false; items=others)
  Designs.show!(v.model, true; items=Any[names...])
end

"The items that change how the design is seen"
seen_items(v) = begin
  look(turn, tilt) = () -> (v.eye = Scenes.fit(Scenes.Eye(v.eye.target, turn, tilt, v.eye.distance, v.eye.wide), Scenes.box(showing(v)), (v.area[3], v.area[4])))
  now = Views.visual_style(v)
  [MenuItem("Show All of It", () -> fit!(v), icon="fit"),
   MenuItem("View", icon="eye", items=[MenuItem("First View", look(-35.0, 28.0), icon="house"), "-", "Front" => look(-90.0, 0.0), "Back" => look(90.0, 0.0),
                                       "Left" => look(180.0, 0.0), "Right" => look(0.0, 0.0), "Top" => look(-90.0, 90.0), "Bottom" => look(-90.0, -90.0)]),
   MenuItem("Visual Style", icon=design_icon(Views.style_icon(now)),
            items=[MenuItem(label, () -> Views.visual_style!(v, mode), icon=design_icon(icon), ticked=(mode == now)) for (mode, icon, label) in Views.VISUAL_STYLES])]
end

"The items of a sketch that's open, with what's selected in it"
sketch_items(v, s) = begin
  on = !isempty(v.picked)
  grouped([
    on ? [command(v, id) for id in ("sketch.dimension", "sketch.construction", "sketch.offset", "sketch.fillet")] :
         [command(v, id) for id in ("sketch.line", "sketch.rectangle.two_point", "sketch.circle.center", "sketch.dimension", "sketch.trim")],
    [MenuItem("Look At", () -> look_at!(v, s), icon="look_at"), command(v, "sketch.finish"), command(v, "sketch.cancel")],
    on ? [MenuItem("Clear Selection", () -> empty!(v.picked), icon="clear"), MenuItem("Delete", () -> delete_picked!(v), danger=true)] : []])
end

menu_items(v::DesignView) = begin
  m = v.model
  (m === nothing || v.sheet) && return ()
  v.readonly && return seen_items(v)
  # While a command's form is open, the menu ends it or leaves it
  v.form === nothing || return grouped([[MenuItem("Apply", () -> apply!(v), icon="check"), MenuItem("Cancel", () -> (leave!(v); empty!(v.picked)), icon="clear")], seen_items(v)])
  s = sketch(v)
  s === nothing || return sketch_items(v, s)
  picked = v.picked
  isempty(picked) && return grouped([
    [command(v, id) for id in ("sketch.create", "solid.box", "solid.cylinder")],
    [command(v, id) for id in ("inspect.measure", "inspect.section", "component.properties", "parameters")],
    [any(b -> get(b, "visible", true) !== true, Designs.bodies(m)) ? MenuItem("Show All Bodies", () -> Designs.show!(m, true; folder="bodies"), icon="eye") : nothing, seen_items(v)...],
    [MenuItem("Undo", () -> undo!(v), icon="undo", keys="⌘Z"), MenuItem("Redo", () -> redo!(v), icon="again", keys="⇧⌘Z")]])
  kind = last(picked).kind
  bodies = unique(String[p.of for p in picked if p.kind in (:face, :edge, :body)])
  w = Views.window_of(v)
  ids = kind == :face ? ("sketch.create", "solid.extrude", "solid.press_pull", "construct.plane.offset", "solid.shell", "solid.draft", "solid.hole") :
        kind == :edge ? ("solid.fillet", "solid.chamfer") :
        kind == :plane ? ("sketch.create", "construct.plane.offset", "solid.mirror") :
        kind == :body ? ("solid.move", "solid.mirror", "solid.scale", length(bodies) > 1 ? "solid.combine" : "solid.split_body", "solid.pattern.rectangular") : ()
  grouped([
    [command(v, id) for id in ids],
    [kind == :face ? MenuItem("Look At", () -> look_at_face!(v, last(picked).of, last(picked).n), icon="look_at") : nothing,
     command(v, "inspect.measure"), isempty(bodies) ? nothing : command(v, "component.properties"), isempty(bodies) ? nothing : command(v, "appearance.assign")],
    isempty(bodies) ? [] :
      [MenuItem(length(bodies) > 1 ? "Hide Bodies" : "Hide Body", () -> (Designs.show!(m, false; items=Any[bodies...]); empty!(v.picked)), icon="eye_off"),
       length(Designs.bodies(m)) > length(bodies) ? MenuItem("Show Only This", () -> isolate!(v, bodies), icon="cube") : nothing,
       length(bodies) == 1 ? MenuItem("Rename Body", () -> rename_body!(v, bodies[1]), icon="edit") : nothing],
    [MenuItem("Clear Selection", () -> empty!(v.picked), icon="clear"), seen_items(v)...],
    kind == :face ? [command(v, "face.delete")] : kind in (:body, :step) ? [MenuItem("Delete", () -> delete_picked!(v), danger=true)] : []])
end
