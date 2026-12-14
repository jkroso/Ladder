# Pictures of a SolidCraft design's bodies, lit as a photographer lights a part
#
# A `render` block shows some of a design's bodies, or all of them, as a
# photograph of the real part would: soft lights from the front and the
# side, a light behind that brings the edges out, reflections in metal and in
# paint, a shadow on the page under the part, and edges that catch the light
# as a real part's edges do. Nothing in it can be changed. It's a picture.
#
# Two programs make it, each with no window:
#
# 1. SolidCraft's own program (cad/engine.jl) opens the design, gives its
#    parameters the page's numbers, and writes the bodies that are asked for
#    as a glTF file, with their colours and their materials.
# 2. Blender renders that file with Cycles, which follows each ray of light
#    as it bounces, on the Mac's graphics card. Ladder runs Blender through
#    Baku's program `ba`, which keeps a Blender open between pictures. The
#    program `STUDIO` below sets the scene up: it's JavaScript, which Baku
#    gives Blender's names to.
#
#     j = start("bracket.sc"; bodies=["Bracket"], view=(-35, 22), size=(1600, 1067))
#     tick!(j)          # in each frame, until j.done
#     j.out             # the PNG, or "" with j.problem saying why
#
# The picture of a design goes into Ladder's cache folder under a name that
# says everything that it shows: the design's file as it is now, the bodies,
# the page's numbers, where the camera is and how big the picture is. So a
# page shows a picture at once when nothing it shows has changed, and Blender
# renders one only when something has. Ladder also notes the last picture that
# a page showed of each set of bodies, so that the page shows it in its first
# frame when it opens again, before it has worked out its numbers: see
# `recall` at the end.
#
# Blender renders one picture at a time for Ladder. A picture that's asked
# for meanwhile waits for its turn.

@use "./engine" => Engines
@use "./design" => Designs
@use "github.com/jkroso/JSON.jl" => JSON
@use SHA: sha1
@use Skia

export start, tick!, settle!, close!, look, cached, picture_path, find_ba, listed, ba_missing, model_names, fits, STUDIO_VERSION,
       remember!, recall

"Changes when `STUDIO` changes, so that pictures of the old studio are made again"
const STUDIO_VERSION = 4

"How bright the sky is, as an even grey, to light the parts where no lamp does: 1 is as bright as the studio's picture is on average"
const EVEN = 0.6

"""
The program that sets Blender's scene up and renders it. Its `params`:

- `key` says what the scene is of. The scene stays in Blender between
  pictures, so a picture of the same bodies from another place needs only the
  camera and the lights to move.
- `glb` is the glTF file of the bodies, in SolidCraft's millimetres.
- `out`, `width` and `height` are the PNG and its size.
- `turn` and `tilt` are where the camera is, in radians: `turn` is round the
  part, 0 in front of it and more to the right, and `tilt` is how high, 0 level
  with it and π/2 straight above.
- `samples` is how many rays each pixel gets. Blender takes out the speckles
  that few rays leave.
- `hdr` is a picture of a photographer's studio that lights the part faintly
  and shows in its reflections, or "".
"""
const STUDIO = raw"""
let s = C.scene;
const fresh = (s['ladder_render'] ?? null) !== params.key;
if (fresh) {
  await ba.session.reset({width: params.width, height: params.height});
  s = C.scene;
  for (const o of Array.from(s.objects)) D.objects.remove(o);
  const before = new Set(Array.from(D.objects).map(o => o.name));
  bpy.ops.import_scene.gltf({filepath: params.glb});
  const parts = Array.from(D.objects).filter(o => !before.has(o.name) && o.type === 'MESH');
  if (!parts.length) throw new Error('The design gave no bodies to render');
  for (const o of parts) o['ladder_part'] = 1;
  C.view_layer.update();
  const box = bounds(parts);

  for (const mat of new Set(parts.flatMap(o => Array.from(o.material_slots)).map(m => m.material).filter(m => m && m.use_nodes))) {
    const nodes = mat.node_tree.nodes, links = mat.node_tree.links;
    const bsdf = Array.from(nodes).find(n => n.type === 'BSDF_PRINCIPLED');
    if (!bsdf) continue;
    // A real part's edges are a little round, and catch the light
    const bevel = nodes.new('ShaderNodeBevel');
    bevel.inputs.get('Radius').default_value = Math.min(0.0004, box.size * 0.004);
    bevel.samples = 8;
    links.new(bevel.outputs.get('Normal'), bsdf.inputs.get('Normal'));
    // A body that SolidCraft shows see-through lets light through as glass or plastic does, and bends it: a clear
    // one most of the light, and one that's nearly opaque, like the milky cover of a lamp, a little
    const alpha = bsdf.inputs.get('Alpha');
    if (!alpha.is_linked && alpha.default_value < 0.999) {
      bsdf.inputs.get('Transmission Weight').default_value = 1 - alpha.default_value;
      bsdf.inputs.get('IOR').default_value = 1.5;
      alpha.default_value = 1;
    }
  }

  // The ground shows only the shadows on it, so the page is behind the part
  const ground = D.objects.new('Ladder Ground', D.meshes.new('Ladder Ground'));
  s.collection.objects.link(ground);
  const g = box.size * 20;
  ground.data.from_pydata([[-g, -g, 0], [g, -g, 0], [g, g, 0], [-g, g, 0]], [], [[0, 1, 2, 3]]);
  ground.location = [box.centre[0], box.centre[1], box.lo[2]];
  ground.is_shadow_catcher = true;

  // Only the key light casts shadows, so the page has one soft shadow under the part, as a photograph has
  for (const name of ['Ladder Key', 'Ladder Fill', 'Ladder Rim']) {
    const l = D.objects.new(name, D.lights.new(name, 'AREA'));
    s.collection.objects.link(l);
    l.data.shape = 'DISK';
    l.data.use_shadow = name === 'Ladder Key';
  }

  const world = D.worlds.new('Ladder Studio');
  world.use_nodes = true;
  const wn = world.node_tree.nodes, wl = world.node_tree.links;
  const bg = wn.get('Background');
  bg.inputs.get('Strength').default_value = 0.12;
  if (params.hdr) {
    const env = wn.new('ShaderNodeTexEnvironment');
    env.name = 'Ladder Sky';
    env.image = D.images.load(params.hdr);
    const coords = wn.new('ShaderNodeTexCoord'), turn = wn.new('ShaderNodeMapping');
    turn.name = 'Ladder Turn';
    wl.new(coords.outputs.get('Generated'), turn.inputs.get('Vector'));
    wl.new(turn.outputs.get('Vector'), env.inputs.get('Vector'));
    // Reflections, in metal and paint, and what glass shows through it, are of the studio's picture. Other light from
    // the sky is an even grey: the picture's bright patches would else cast faint shadows away from the part.
    const path = wn.new('ShaderNodeLightPath'), either = wn.new('ShaderNodeMath'), mix = wn.new('ShaderNodeMix');
    either.operation = 'MAXIMUM';
    wl.new(path.outputs.get('Is Glossy Ray'), either.inputs[0]);
    wl.new(path.outputs.get('Is Transmission Ray'), either.inputs[1]);
    mix.data_type = 'RGBA';
    wl.new(either.outputs.get('Value'), mix.inputs.get('Factor'));
    mix.inputs[6].default_value = [params.even, params.even, params.even, 1];
    wl.new(env.outputs.get('Color'), mix.inputs[7]);
    wl.new(mix.outputs[2], bg.inputs.get('Color'));
  } else {
    bg.inputs.get('Color').default_value = [0.8, 0.8, 0.8, 1];
  }
  s.world = world;

  const cam = D.objects.new('Ladder Camera', D.cameras.new('Ladder Camera'));
  s.collection.objects.link(cam);
  s.camera = cam;
  cam.data.lens = 70;

  s.render.engine = 'CYCLES';
  s.cycles.device = 'GPU';
  s.cycles.use_adaptive_sampling = true;
  s.cycles.use_denoising = true;
  s.render.film_transparent = true;
  s.view_settings.view_transform = 'AgX';
  s.view_settings.look = 'AgX - Medium High Contrast';
  s['ladder_render'] = params.key;
}

function bounds(list) {
  const lo = [Infinity, Infinity, Infinity], hi = [-Infinity, -Infinity, -Infinity];
  for (const o of list) {
    const m = o.matrix_world;
    for (const c of Array.from(o.bound_box)) {
      const p = m.matmul(Vector(Array.from(c))).toArray();
      for (let i = 0; i < 3; i++) { lo[i] = Math.min(lo[i], p[i]); hi[i] = Math.max(hi[i], p[i]); }
    }
  }
  const centre = [0, 1, 2].map(i => (lo[i] + hi[i]) / 2);
  return {lo, hi, centre, size: Math.max(1e-6, Math.hypot(hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]))};
}

const parts = Array.from(s.objects).filter(o => o['ladder_part']);
const box = bounds(parts), r = box.size / 2, c = box.centre;
s.render.resolution_x = params.width;
s.render.resolution_y = params.height;
s.render.resolution_percentage = 100;
s.cycles.samples = params.samples;

// A place `far` from the middle of the part, `turn` round it and `tilt` up, as the camera's angles count
const round_ = (turn, tilt, far) => [c[0] + far * Math.sin(turn) * Math.cos(tilt), c[1] - far * Math.cos(turn) * Math.cos(tilt), c[2] + far * Math.sin(tilt)];
const aim = (o, at) => { o.location = at; o.rotation_euler = Vector(c).sub(Vector(at)).to_track_quat('-Z', 'Y').to_euler(); };

const cam = s.camera;
aim(cam, round_(params.turn, params.tilt, r * 6));
cam.data.clip_start = Math.max(1e-5, r / 100);
cam.data.clip_end = r * 400;
C.view_layer.update();
await ba.camera.fit({objects: parts.map(o => o.name), camera: cam.name, apply: true, fill: 0.82});
C.view_layer.update();

// The lights go round with the camera, so the part is lit as well from any side: a big soft light a little to the
// left of the camera and above, a dimmer one at the right, and one behind that makes a bright line along the edges
const power = 220 * r * r;
const lights = [['Ladder Key', -0.24, 0.84, 4.7, 3.0, 1.0], ['Ladder Fill', 1.82, 0.30, 4.0, 4.0, 0.2], ['Ladder Rim', -2.78, 0.60, 4.4, 2.0, 1.0]];
for (const [name, turn, tilt, far, wide, share] of lights) {
  const l = D.objects.get(name);
  aim(l, round_(params.turn + turn, tilt, r * far));
  l.data.size = r * wide;
  l.data.energy = power * share;
}
const sky = s.world.node_tree.nodes.get('Ladder Turn');
if (sky) sky.inputs.get('Rotation').default_value = [0, 0, params.turn];

// The ground is under the part, so it shows only when the camera is above the part's lowest point
const ground = D.objects.get('Ladder Ground');
ground.hide_render = cam.location.z <= box.lo[2] + r * 0.01;
C.view_layer.update();

const shot = await ba.render.frame({path: params.out, preset: 'scene', file_format: 'PNG'});
return {fresh, parts: parts.length, width: shot.width, height: shot.height, render_ms: shot.render_ms};
"""

# --- where pictures are kept ---------------------------------------------------------------

"A folder for the pictures, in place of Ladder's cache folder. A test names one of its own."
const FOLDER = Ref("")

"The folder where Ladder keeps the pictures that Blender rendered, and the bodies that SolidCraft wrote for them"
folder() = isempty(FOLDER[]) ? joinpath(homedir(), "Library", "Caches", "Ladder", "renders") : FOLDER[]

"The most pictures that the cache folder keeps. The oldest go first."
const MOST = 300

"A name for `parts`, which says what they are, for a file in the cache folder"
named(parts...) = bytes2hex(sha1(join(map(repr, parts), '|')))

"""
A name for the bodies `bodies` of the design at `path`, as the file is now,
with the parameters changed as `changes` says. The same bodies have the same
name, so SolidCraft writes them once.
"""
bodies_key(path, bodies, changes) = begin
  s = stat(path)
  named(abspath(path), s.mtime, s.size, sort(collect(bodies)), sort(collect(pairs(changes))))
end

"Where the picture of those bodies goes, from the camera at `view`, of `size`, with `samples` rays to a pixel"
picture_path(path, bodies, changes, view, size, samples) =
  joinpath(folder(), named(bodies_key(path, bodies, changes), view, size, samples, STUDIO_VERSION) * ".png")

"Where SolidCraft writes the bodies for those pictures"
model_path(path, bodies, changes) = joinpath(folder(), bodies_key(path, bodies, changes) * ".glb")

"The picture of those bodies, when Ladder has it: its path, or nothing"
cached(path, bodies, changes, view, size, samples) = begin
  isfile(path) || return nothing
  out = picture_path(path, bodies, changes, view, size, samples)
  isfile(out) ? out : nothing
end

"Take the oldest files out of the cache folder, so that it keeps `MOST` pictures and their bodies at most"
trim!() = begin
  dir = folder()
  isdir(dir) || return
  files = [joinpath(dir, f) for f in readdir(dir) if endswith(f, ".png") || endswith(f, ".glb")]
  length(files) <= 2MOST && return
  sort!(files, by=mtime)
  foreach(f -> rm(f, force=true), files[1:end-2MOST])
  # A note of the last picture that a page showed goes with the picture
  for f in readdir(dir)
    endswith(f, ".last") || continue
    note = joinpath(dir, f)
    noted(note) === nothing && rm(note, force=true)
  end
end

# --- Baku -----------------------------------------------------------------------------------

"The command that installs `ba`, as Baku's own page gives it"
const INSTALL = "curl -fsSL https://anoma.ly/release/baku/cli/stable/install | sh"

"What the block says when the Mac has no Blender for it"
ba_missing() = "Ladder renders a design with Blender, which runs through Baku's program ba. Install it in a terminal with: $INSTALL"

"`ba`, the program of Baku, or nothing when the Mac has none. `ENV[\"BA\"]` names another one."
find_ba() = begin
  named = get(ENV, "BA", "")
  isempty(named) || return isfile(named) ? named : nothing
  home = homedir()
  for path in (joinpath(home, ".local", "bin", "ba"), joinpath(home, ".local", "share", "baku", "current", "bin", "ba"),
               "/usr/local/bin/ba", "/opt/homebrew/bin/ba")
    isfile(path) && return path
  end
  nothing
end

"""
The picture of a photographer's studio that Blender has among its own files,
which lights the part faintly and shows in its reflections, or "" when the
Blender that Baku runs has none
"""
studio_picture(ba) = begin
  lib = joinpath(dirname(dirname(realpath(ba))), "lib")
  isdir(lib) || return ""
  for v in sort(readdir(lib), rev=true)
    p = joinpath(lib, v, "datafiles", "studiolights", "world", "studio.exr")
    isfile(p) && return p
  end
  ""
end

"The name of the Blender that Baku keeps open for Ladder's pictures. It's this Ladder's own."
session() = "ladder-render-$(getpid())"

"The file that `STUDIO` is in, written the first time that it's asked for"
studio_file() = begin
  path = joinpath(tempdir(), "ladder-studio-$(STUDIO_VERSION)-$(getpid()).js")
  (isfile(path) && filesize(path) == sizeof(STUDIO)) || write(path, STUDIO)
  path
end

"The picture that Blender renders now, or nothing. Blender renders one picture at a time for Ladder."
const RENDERING = Ref{Any}(nothing)

"True once Julia has been told to close Ladder's Blender when Ladder quits"
const hooked = Ref(false)

"Close the Blender that Baku keeps open for Ladder's pictures. It doesn't wait for Blender to go."
close_blender!() = begin
  ba = find_ba()
  ba === nothing && return
  try run(pipeline(`$ba --session $(session()) --no-start session.shutdown`, stdout=devnull, stderr=devnull), wait=false) catch end
  nothing
end

# --- a picture ------------------------------------------------------------------------------

"One picture of some of a design's bodies, from asking SolidCraft for them to the PNG that Blender renders"
mutable struct Job
  path::String                      # the design's file
  bodies::Vector{String}            # the bodies that the block names, as it writes them, or none for all that show
  changes::Dict{String,String}      # the values that the page's numbers give the design's parameters
  view::Tuple{Float64,Float64}      # where the camera is: degrees round the part from its front, and up from level
  size::Tuple{Int,Int}              # the picture's width and height in px
  samples::Int                      # rays to a pixel
  out::String                       # the PNG, once it's rendered
  stage::Symbol                     # :design while SolidCraft writes the bodies, :waiting for Blender's turn, :render, or :done
  engine::Any                       # SolidCraft's program, while it works
  process::Any                      # Blender's run, while it renders
  said_file::String                 # where Baku writes what it says
  kept::Bool                        # the picture goes into the cache folder. A quick one, while a drag turns the camera, doesn't.
  model::String                     # the bodies as a glTF file
  names::Vector{String}             # the bodies of the design, by their names in SolidCraft
  problem::String                   # why there's no picture, or ""
  said::String                      # what SolidCraft couldn't make with the page's numbers, or ""
  began::Float64                    # when it started
  rendering::Float64                # when Blender started, or 0
  done::Bool
end

"Why SolidCraft gave nothing of the design of `j`, when it said `problem`"
cant(j::Job, problem) = "SolidCraft can't open $(basename(j.path)): $(rstrip(strip(string(problem)), '.'))."

"True when the body `name` is what `wanted` names: the same name in any capitals, where a `*` in `wanted` stands for any letters"
fits(name, wanted) = begin
  w = lowercase(strip(wanted))
  occursin('*', w) || return lowercase(name) == w
  pattern = Regex("^" * join(map(p -> replace(p, r"[\\^$.|?+()\[\]{}]" => s -> "\\" * s), split(w, '*')), ".*") * "\$")
  occursin(pattern, lowercase(name))
end

"""
The names of the bodies in the GLB file at `path`, which SolidCraft wrote: a
GLB holds a JSON part first, after a head of 20 bytes, and it names each mesh.
"""
model_names(path) = open(path) do io
  skip(io, 12)
  size = ltoh(read(io, UInt32))
  skip(io, 4)
  doc = JSON.parse_json(String(read(io, size)))
  String[m["name"] for m in get(doc, "meshes", []) if haskey(m, "name")]
end

"Names in a sentence: one, one and another, or the first three and how many more"
listed(names) = length(names) <= 3 ? join(names, ", ", " and ") : join(names[1:3], ", ") * " and $(length(names) - 3) more"

"""
Ask for a picture of the bodies `bodies` of the SolidCraft design at `path`,
or of all the bodies that show when `bodies` is empty. A body's name is what
SolidCraft calls it, in any capitals. `changes` gives the design's parameters
other values first, as `Designs.changes` makes them. `view` is where the
camera is, in degrees, and `size` how big the picture is, in px. Call `tick!`
in each frame until `j.done`.
"""
start(path::AbstractString; bodies=String[], changes=Dict{String,String}(), view=(-35.0, 22.0), size=(1600, 1067), samples=128, kept=true) = begin
  j = Job(String(path), String.(bodies), Dict{String,String}(changes), Float64.(view), Int.(size), Int(samples),
          "", :design, nothing, nothing, "", kept, "", String[], "", "", time(), 0.0, false)
  isfile(path) || return fail!(j, "$(basename(path)) isn't there.")
  # A quick picture, while a drag turns the camera, needs the bodies' file, so a job whose picture was kept knows it too
  j.model = model_path(path, j.bodies, j.changes)
  had = kept ? cached(path, j.bodies, j.changes, j.view, j.size, j.samples) : nothing
  had === nothing || (j.out = had; return finish!(j))
  Engines.available() ||
    return fail!(j, "SolidCraft isn't installed on this Mac. Ladder uses the program inside SolidCraft.app to open a design.")
  find_ba() === nothing && return fail!(j, ba_missing())
  mkpath(folder())
  # SolidCraft wrote these bodies for an earlier picture, from another place
  isfile(j.model) && return (j.stage = :waiting; tick!(j))
  e = try
    j.engine = Engines.start(path; rooms=[folder()])
  catch err
    return fail!(j, sprint(showerror, err))
  end
  isempty(j.changes) || Engines.run!(e, "parameters.change", JSON.Object("changes" => JSON.Object(j.changes))) do answer, problem
    j.said = problem === nothing ? Designs.unmade(answer) : String(problem)
  end
  Engines.run!(e, "document.inspect") do answer, problem
    j.done && return
    problem === nothing || return fail!(j, cant(j, problem))
    list = answer isa JSON.Object ? [b for b in get(answer, "bodies", Any[]) if b isa JSON.Object] : Any[]
    j.names = [string(b["name"]) for b in list]
    isempty(list) && return fail!(j, "$(basename(j.path)) has no bodies yet.")
    wanted = if isempty(j.bodies)
      String[string(b["name"]) for b in list if get(b, "visible", true) !== false]
    else
      found = [[n for n in j.names if fits(n, w)] for w in j.bodies]
      absent = [strip(w) for (w, f) in zip(j.bodies, found) if isempty(f)]
      isempty(absent) ||
        return fail!(j, "$(basename(j.path)) has no body called $(join(absent, ", ", " or ")). It has $(listed(j.names)).")
      unique(String[n for f in found for n in f])
    end
    isempty(wanted) && return fail!(j, "Every body of $(basename(j.path)) is hidden. Name the bodies to show, like bodies: $(first(j.names)).")
    part = j.model * ".part.glb"
    Engines.run!(e, "file.export", JSON.Object("path" => part, "format" => "glb", "quality" => "fine", "hierarchy" => false,
                                               "bodies" => wanted)) do _, trouble
      j.done && return
      trouble === nothing || return fail!(j, cant(j, trouble))
      isfile(part) || return fail!(j, "SolidCraft wrote none of the bodies of $(basename(j.path)).")
      mv(part, j.model, force=true)
      Engines.stop!(e)
      j.engine = nothing
      j.stage = :waiting
    end
  end
  finalizer(close!, j)
end

"Start Blender on the picture of `j`, when it's Blender's turn"
render!(j::Job) = begin
  r = RENDERING[]
  r === nothing || r === j || r.done || return j
  RENDERING[] = j
  ba = find_ba()
  ba === nothing && return fail!(j, ba_missing())
  # While the app is being built, Julia is already writing it out, and takes no quit hook
  if !hooked[] && !Base.generating_output()
    hooked[] = true
    atexit(close_blender!)
  end
  j.out = j.kept ? picture_path(j.path, j.bodies, j.changes, j.view, j.size, j.samples) : tempname() * ".png"
  # A new look of the studio builds the scene again, in a Blender that has the bodies from before
  params = Dict("key" => "$STUDIO_VERSION $(basename(j.model))", "glb" => j.model, "even" => EVEN, "out" => j.out * ".part.png", "width" => j.size[1], "height" => j.size[2],
                "turn" => deg2rad(j.view[1]), "tilt" => deg2rad(j.view[2]), "samples" => j.samples, "hdr" => studio_picture(ba))
  j.said_file = tempname()
  # Baku runs only the programs in its own folder from a file, so the program goes in as what `ba` reads
  try
    cmd = `$ba --session $(session()) script - --params $(JSON.json(params))`
    j.process = run(pipeline(cmd, stdin=studio_file(), stdout=j.said_file * ".out", stderr=j.said_file), wait=false)
  catch err
    return fail!(j, "Blender didn't start: $(sprint(showerror, err))")
  end
  j.stage = :render
  j.rendering = time()
  j
end

"What Baku said when the render of `j` ended: the picture, or why there's none"
rendered!(j::Job) = begin
  out = try read(j.said_file * ".out", String) catch; "" end
  said = try read(j.said_file, String) catch; "" end
  rm(j.said_file, force=true)
  rm(j.said_file * ".out", force=true)
  j.process = nothing
  last_line(t) = (t = strip(t); isempty(t) ? "" : String(strip(last(split(t, '\n')))))
  d = try JSON.parse_json(last_line(out), JSON.Object) catch; nothing end
  d isa JSON.Object || (d = try JSON.parse_json(last_line(said), JSON.Object) catch; nothing end)
  part = j.out * ".part.png"
  if d isa JSON.Object && get(d, "ok", true) !== false && isfile(part)
    fade_edges!(part)
    mv(part, j.out, force=true)
    j.kept && trim!()
    return finish!(j)
  end
  rm(part, force=true)
  err = d isa JSON.Object ? get(d, "error", nothing) : nothing
  words = err isa JSON.Object ? String(get(err, "message", "")) : last_line(said)
  words = replace(words, r"^.*?:\d+:\d+:\s*" => "", r"^(?:Error|TypeError|ExecutionFailure):\s*" => "")
  fail!(j, isempty(words) ? "Blender stopped and didn't say why." : "Blender couldn't render $(basename(j.path)): $(rstrip(words, '.')).")
end

"""
Make the picture at `path` fade to clear at its edges. The part is well
inside them, but the faint shadow that the studio's sky casts reaches them,
and would else stop in a straight line on the page.
"""
fade_edges!(path; band=0.06) = begin
  bytes = read(path)
  data = Skia.sk_data_new_with_copy(pointer(bytes), UInt64(length(bytes)))
  image = Skia.sk_image_new_from_encoded(data)
  Skia.sk_data_unref(data)
  image == C_NULL && return path
  w, h = Int(Skia.sk_image_get_width(image)), Int(Skia.sk_image_get_height(image))
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(w), Int32(h)))
  pixels = zeros(UInt8, 4w * h)
  ok = GC.@preserve info pixels Skia.sk_image_read_pixels(image, pointer_from_objref(info), pointer(pixels), Csize_t(4w), Cint(0), Cint(0), Skia.sk_image_caching_hint_t(0))
  Skia.sk_image_unref(image)
  ok || return path
  edge = max(1.0, band * min(w, h))
  wide = ceil(Int, edge)
  for y in 0:h-1
    # A row in the band at the top or the bottom fades all along, and any other row only at its two ends
    xs = y < wide || y >= h - wide ? (0:w-1) : Iterators.flatten((0:wide-1, w-wide:w-1))
    for x in xs
      d = min(x + 0.5, w - x - 0.5, y + 0.5, h - y - 0.5)
      d >= edge && continue
      t = d / edge
      i = 4(y * w + x) + 4
      pixels[i] = round(UInt8, pixels[i] * t * t * (3 - 2t))
    end
  end
  GC.@preserve info pixels begin
    data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4w * h))
    faded = Skia.sk_image_new_raster_data(info, data, Csize_t(4w))
    Skia.sk_data_unref(data)
  end
  faded == C_NULL && return path
  encoded = Skia.sk_encode_png(C_NULL, faded, Int32(6))
  Skia.sk_image_unref(faded)
  encoded == C_NULL && return path
  write(path, unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(encoded)), Skia.sk_data_get_size(encoded)))
  Skia.sk_data_unref(encoded)
  path
end

"`j` has its picture, or never will"
finish!(j::Job) = begin
  j.done = true
  j.stage = :done
  j.engine === nothing || Engines.stop!(j.engine)
  j.engine = nothing
  p = j.process
  j.process = nothing
  p === nothing || process_exited(p) || try kill(p) catch end
  RENDERING[] === j && (RENDERING[] = nothing)
  j
end

fail!(j::Job, why) = (j.problem = String(why); j.out = ""; finish!(j))

"Move `j` on: take SolidCraft's answers, start Blender when it's free, and see whether Blender has finished"
tick!(j::Job) = begin
  j.done && return j
  if j.stage == :design
    e = j.engine
    e === nothing && return j
    Engines.pump!(e)
    j.done || j.stage != :design || isempty(e.stopped) || Engines.busy(e) > 0 ||
      fail!(j, "SolidCraft's program stopped before it gave the bodies of $(basename(j.path)).")
  end
  j.stage == :waiting && render!(j)
  j.stage == :render && j.process !== nothing && process_exited(j.process) && rendered!(j)
  j
end

"Wait until `j` is done. A test and a script call this. A window never does."
settle!(j::Job; limit=600) = begin
  from = time()
  while !j.done
    time() - from > limit && (fail!(j, "Blender didn't render $(basename(j.path)) in $limit seconds."); break)
    tick!(j)
    j.done || sleep(0.01)
  end
  j
end

"Stop `j`, whether its picture has come or not"
close!(j::Job) = (j.done || fail!(j, "Stopped."); j)

"""
A small, quick picture of the bodies that `j` rendered, from the camera at
`view`, while a drag turns it: the same scene in Blender, with fewer rays and
fewer pixels. It's a Job of its own, whose picture isn't kept.
"""
look(j::Job, view; size=(j.size .÷ 4), samples=12) = begin
  q = Job(j.path, j.bodies, j.changes, Float64.(view), Int.(size), samples, "", :waiting, nothing, nothing, "", false, j.model,
          j.names, "", "", time(), 0.0, false)
  # The folder of kept pictures may have dropped the bodies' file since: SolidCraft then writes it again
  isfile(q.model) || return start(j.path; bodies=j.bodies, changes=j.changes, view, size, samples, kept=false)
  tick!(q)
end

# --- the last picture that a page showed ----------------------------------------------------
#
# A page that opens again shows each of its pictures in its first frame. Until
# the page has worked its numbers out, it can't know the name that its
# picture has in the cache folder, as the numbers are in that name. So Ladder
# notes, for each page, the picture of each set of bodies that it showed last,
# under a name that leaves the numbers and the design's file out.

"Where Ladder notes the picture of the bodies `bodies` of the design at `path`, from `view`, of `size`, that the page at `page` showed last"
note_path(page, path, bodies, view, size, samples) =
  joinpath(folder(), named(abspath(page), abspath(path), sort(String.(bodies)), Float64.(view), Int.(size), samples, STUDIO_VERSION) * ".last")

"What the note at `file` says: the picture's whole path and the values that the page's numbers gave the parameters, or nothing when either is gone"
noted(file) = begin
  isfile(file) || return nothing
  d = try JSON.parse_json(read(file, String), JSON.Object) catch; nothing end
  d isa JSON.Object || return nothing
  name, given = get(d, "picture", nothing), get(d, "changes", nothing)
  (name isa AbstractString && given isa AbstractDict) || return nothing
  out = joinpath(folder(), name)
  isfile(out) ? (out, Dict{String,String}(String(k) => string(v) for (k, v) in given)) : nothing
end

"Note that the page at `page` showed the picture of `j`, so that it shows it at once when it opens again"
remember!(page, j::Job) = begin
  (j.kept && !isempty(j.out) && isfile(j.out)) || return j
  file = note_path(page, j.path, j.bodies, j.view, j.size, j.samples)
  text = JSON.json(Dict("picture" => basename(j.out), "changes" => j.changes))
  try
    (isfile(file) && read(file, String) == text) || (mkpath(dirname(file)); write(file, text))
  catch
  end
  j
end

"""
The picture of the bodies `bodies` of the design at `path` that the page at
`page` showed last, from `view`, of `size`, as a finished `Job`, or nothing.
The design or the page's numbers may have changed since.
"""
recall(page, path, bodies, view, size; samples=128) = begin
  isfile(path) || return nothing
  got = noted(note_path(page, path, bodies, view, size, samples))
  got === nothing && return nothing
  out, given = got
  Job(String(path), String.(bodies), given, Float64.(view), Int.(size), Int(samples), out, :done, nothing, nothing, "", true,
      model_path(path, bodies, given), String[], "", "", time(), 0.0, true)
end
