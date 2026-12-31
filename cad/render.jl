# Pictures of a SolidCraft design's bodies, lit as a photographer lights a part
#
# A `render` block shows some of a design's bodies, or all of them, as a
# photograph of the real part would: soft lights from the front and the
# side, a light behind that brings the edges out, reflections in metal and in
# paint, a shadow on the page under the part, and edges that catch the light
# as a real part's edges do. Nothing in it can be changed. It's a picture.
#
# Two things make it:
#
# 1. SolidCraft's own program (cad/engine.jl), which has no window, opens the
#    design, gives its parameters the page's numbers, and writes the bodies
#    that are asked for as a glTF file, with their colours and their materials.
# 2. Ladder's own ray tracer (cad/trace.jl) renders that file on the Mac's
#    graphics card: it follows each ray of light as it bounces. It works
#    apart from the window, which goes on drawing meanwhile.
#
#     j = start("bracket.sc"; bodies=["Bracket"], view=(-35, 22), size=(1600, 1067))
#     tick!(j)          # in each frame, until j.done
#     j.out             # the PNG, or "" with j.problem saying why
#
# The picture of a design goes into Ladder's cache folder under a name that
# says everything that it shows: the design's file as it is now, the bodies,
# the page's numbers, where the camera is and how big the picture is. So a
# page shows a picture at once when nothing it shows has changed, and Ladder
# renders one only when something has. Ladder also notes the last picture that
# a page showed of each set of bodies, so that the page shows it in its first
# frame when it opens again, before it has worked out its numbers: see
# `recall` at the end.
#
# Ladder renders one picture at a time. A picture that's asked for meanwhile
# waits for its turn.

@use "./engine" => Engines
@use "./design" => Designs
@use "./trace" => Tracer
@use "github.com/jkroso/JSON.jl" => JSON
@use "../app/facts" caches_dir
@use SHA: sha1

export start, tick!, settle!, close!, bodies, Live, step!, busy, model_path, cached, picture_path, listed, model_names, fits, STUDIO_VERSION, RAYS, remember!, recall, expire_parts!, design_materials

"Changes when the studio's look changes, so that pictures of the old studio are made again"
const STUDIO_VERSION = 10

"How many rays each pixel of a picture gets. With fewer, the shadows are speckled."
const RAYS = 512

# --- where pictures are kept ---------------------------------------------------------------

"A folder for the pictures, in place of Ladder's cache folder. A test names one of its own."
const FOLDER = Ref("")

"The folder where Ladder keeps the pictures that it rendered, and the bodies that SolidCraft wrote for them"
folder() = isempty(FOLDER[]) ? joinpath(caches_dir(), "renders") : FOLDER[]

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

const View = Union{NTuple{2,Float64},NTuple{3,Float64},Tracer.Quat}

"Canonical form of `view` for cache keys: 2-tuple when level, 3-tuple when rolled, or normalised quaternion"
canonical_view(v::NTuple{2,Real}) = (Float64(v[1]), Float64(v[2]))
canonical_view(v::NTuple{3,Real}) = v[3] == 0 ? (Float64(v[1]), Float64(v[2])) : (Float64(v[1]), Float64(v[2]), Float64(v[3]))
canonical_view(q::Tracer.Quat) = Tracer.qnorm(q)

const Light = Tuple{String,NTuple{3,Float32}}
canonical_lights(lights) = Light[(String(p), (Float32(c[1]), Float32(c[2]), Float32(c[3]))) for (p, c) in lights]
canonical_studio(studio) = studio === nothing ? nothing : max(0.0, Float64(studio))
"`zoom` as the tracer has it: see `Tracer.Zoom`"
canonical_zoom(z) = (Float64(z[1]), Float64(z[2]), Float64(z[3]))
"What a cache name adds for `zoom`: nothing for the picture that fits all, so that the names of those stay as they were"
zoom_key(z) = (z = canonical_zoom(z); z == Tracer.NO_ZOOM ? () : (z,))
const BodyMat = Pair{String,String}
canonical_materials(mats) = sort!(BodyMat[String(k) => String(v) for (k, v) in mats]; by=first)
design_materials(path::AbstractString) = isfile(path) ? Designs.file_materials(path) : BodyMat[]

"Where the picture of those bodies goes, from the camera at `view` with its `zoom`, of `size`, with `samples` rays to a pixel"
picture_path(path, bodies, changes, view, size, samples; lights=Light[], studio=nothing, zoom=Tracer.NO_ZOOM) = begin
  ls, st = canonical_lights(lights), canonical_studio(studio)
  base = (bodies_key(path, bodies, changes), canonical_view(view), size, samples, STUDIO_VERSION)
  key = isempty(ls) && st === nothing ? named(base..., zoom_key(zoom)...) : named(base..., ls, st, zoom_key(zoom)...)
  joinpath(folder(), key * ".png")
end

"Where SolidCraft writes the bodies for those pictures"
model_path(path, bodies, changes) = joinpath(folder(), bodies_key(path, bodies, changes) * ".glb")

"The picture of those bodies, when Ladder has it: its path, or nothing"
cached(path, bodies, changes, view, size, samples; lights=Light[], studio=nothing, zoom=Tracer.NO_ZOOM) = begin
  isfile(path) || return nothing
  out = picture_path(path, bodies, changes, view, size, samples; lights, studio, zoom)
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

# --- the graphics card ----------------------------------------------------------------------

"The picture that Ladder renders now, or nothing. It renders one picture at a time."
const RENDERING = Ref{Any}(nothing)

"Held by the one task that renders a whole picture"
const CARD = ReentrantLock()

"The bodies that the card holds, by their glTF file, the last used last. A turn of the camera then needs no new copy of them."
const PARTS = Pair{String,Tracer.Part}[]

"How many pictures are being made of each set of bodies now, by the glTF file"
const HELD = Dict{String,Int}()

"Held for a moment by a task that reads or changes `PARTS` or `HELD`"
const PARTS_LOCK = ReentrantLock()

"How many sets of bodies the card holds at most, but for those that a picture is being made of"
const MOST_PARTS = 2

"Seconds that an unheld set of bodies stays on the card after its last picture finishes"
const PART_IDLE = Ref(60.0)

"When each cached set of bodies was last used or released, by its glTF file"
const PART_USED = Dict{String,Float64}()

"Timer that drops idle unheld bodies off the card, or nothing"
const PART_TIMER = Ref{Any}(nothing)

"Drop unheld bodies that have sat idle on the card for at least `idle` seconds"
expire_parts!(idle::Real=PART_IDLE[]) = lock(PARTS_LOCK) do
  now = time()
  i = 1
  while i <= length(PARTS)
    model, part = PARTS[i]
    if !haskey(HELD, model) && now - get(PART_USED, model, 0.0) >= idle
      Tracer.close!(part)
      deleteat!(PARTS, i)
      delete!(PART_USED, model)
    else
      i += 1
    end
  end
  schedule_expire!()
  nothing
end

"Ensure a timer is armed to expire idle unheld parts when any are cached. Caller holds `PARTS_LOCK`."
schedule_expire!() = begin
  t = PART_TIMER[]
  if t !== nothing
    try close(t) catch end
    PART_TIMER[] = nothing
  end
  (Base.generating_output() || PART_IDLE[] <= 0) && return nothing
  any(p -> !haskey(HELD, p.first), PARTS) || return nothing
  now = time()
  wait_s = minimum(max(0.1, PART_IDLE[] - (now - get(PART_USED, p.first, now))) for p in PARTS if !haskey(HELD, p.first))
  PART_TIMER[] = Timer(wait_s + 0.1) do _
    try expire_parts!() catch end
  end
  nothing
end

"Key under which a model (with optional per-body lights and physical materials) is held on the card"
part_key(model, lights, materials=BodyMat[]) = isempty(lights) && isempty(materials) ? String(model) : named(String(model), canonical_lights(lights), canonical_materials(materials))

"""
The bodies in the glTF file at `model`, on the card, to make a picture of.
The card keeps them until `release!` says that the picture is made. A task
calls this, not a window: bodies that the card hasn't got take it a moment.
"""
hold!(model; lights=Light[], materials=BodyMat[]) = begin
  ls, ms = canonical_lights(lights), canonical_materials(materials)
  key = part_key(model, ls, ms)
  had = lock(PARTS_LOCK) do
    i = findfirst(p -> p.first == key, PARTS)
    i === nothing && return nothing
    found = PARTS[i]
    deleteat!(PARTS, i)
    push!(PARTS, found)
    HELD[key] = get(HELD, key, 0) + 1
    PART_USED[key] = time()
    found.second
  end
  had === nothing || return had
  made = Tracer.Part(model; lights=ls, materials=ms)
  lock(PARTS_LOCK) do
    # Another task may have put the same bodies on the card meanwhile
    i = findfirst(p -> p.first == key, PARTS)
    i === nothing ? push!(PARTS, key => made) : (Tracer.close!(made); made = PARTS[i].second)
    HELD[key] = get(HELD, key, 0) + 1
    PART_USED[key] = time()
    spare!()
    made
  end
end

"The picture of the bodies in `model` that `hold!` was called for is made"
release!(model; lights=Light[], materials=BodyMat[]) = lock(PARTS_LOCK) do
  key = part_key(model, canonical_lights(lights), canonical_materials(materials))
  n = get(HELD, key, 0) - 1
  n > 0 ? (HELD[key] = n) : delete!(HELD, key)
  PART_USED[key] = time()
  spare!()
  schedule_expire!()
  nothing
end

"Take the bodies that were used longest ago off the card, when it holds too many. The caller holds `PARTS_LOCK`."
spare!() = begin
  while length(PARTS) > MOST_PARTS
    i = findfirst(p -> !haskey(HELD, p.first), PARTS)
    i === nothing && break
    model, part = PARTS[i]
    Tracer.close!(part)
    deleteat!(PARTS, i)
    delete!(PART_USED, model)
  end
end

# --- a picture ------------------------------------------------------------------------------

"One picture of some of a design's bodies, from asking SolidCraft for them to the PNG that Ladder renders"
mutable struct Job
  path::String                      # the design's file
  bodies::Vector{String}            # the bodies that the block names, as it writes them, or none for all that show
  changes::Dict{String,String}      # the values that the page's numbers give the design's parameters
  view::View                        # where the camera is: `(turn, tilt)`, `(turn, tilt, roll)` in degrees, or a unit quaternion
  size::Tuple{Int,Int}              # the picture's width and height in px
  samples::Int                      # rays to a pixel
  out::String                       # the PNG, once it's rendered
  stage::Symbol                     # :design while SolidCraft writes the bodies, :waiting for its turn, :render, or :done
  engine::Any                       # SolidCraft's program, while it works
  task::Any                         # the task that renders it, while it does
  kept::Bool                        # the picture goes into the cache folder. A job that's only for the bodies has none.
  model::String                     # the bodies as a glTF file
  names::Vector{String}             # the bodies of the design, by their names in SolidCraft
  problem::String                   # why there's no picture, or ""
  said::String                      # what SolidCraft couldn't make with the page's numbers, or ""
  began::Float64                    # when it started
  rendering::Float64                # when its render started, or 0
  done::Bool
  lights::Vector{Light}             # per-body light overrides `(pattern, linear_rgb)`
  studio::Union{Float64,Nothing}    # studio brightness multiplier, or nothing for default
  zoom::Tracer.Zoom                 # the camera's zoom: see `Tracer.Zoom`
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
camera is, in degrees, `zoom` how it zooms (see `Tracer.Zoom`), and `size`
how big the picture is, in px. Call `tick!` in each frame until `j.done`.
"""
start(path::AbstractString; bodies=String[], changes=Dict{String,String}(), view=(-35.0, 22.0), size=(1600, 1067), samples=RAYS, kept=true,
      lights=Light[], studio=nothing, zoom=Tracer.NO_ZOOM) = begin
  ls, st = canonical_lights(lights), canonical_studio(studio)
  j = Job(String(path), String.(bodies), Dict{String,String}(changes), canonical_view(view), Int.(size), Int(samples),
          "", :design, nothing, nothing, kept, "", String[], "", "", time(), 0.0, false, ls, st, canonical_zoom(zoom))
  isfile(path) || return fail!(j, "$(basename(path)) isn't there.")
  # A picture that follows the camera needs the bodies' file, so a job whose picture was kept knows it too
  j.model = model_path(path, j.bodies, j.changes)
  had = kept ? cached(path, j.bodies, j.changes, j.view, j.size, j.samples; lights=ls, studio=st, zoom=j.zoom) : nothing
  had === nothing || (j.out = had; return finish!(j))
  Engines.available() ||
    return fail!(j, "SolidCraft isn't installed on this Mac. Ladder uses the program inside SolidCraft.app to open a design.")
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

"Start the render of the picture of `j`, when it's its turn"
render!(j::Job) = begin
  # A job that was only for the bodies has them now
  j.samples == 0 && return finish!(j)
  # While the app is being built, Julia writes itself out, and can't keep a task that runs or what the card gave it
  Base.generating_output() && return fail!(j, "Ladder renders no picture while it's being built.")
  r = RENDERING[]
  r === nothing || r === j || r.done || return j
  RENDERING[] = j
  j.out = j.kept ? picture_path(j.path, j.bodies, j.changes, j.view, j.size, j.samples; lights=j.lights, studio=j.studio, zoom=j.zoom) : tempname() * ".png"
  j.stage = :render
  j.rendering = time()
  # The render is a task of its own, so the window goes on drawing while the card works
  out = j.out
  j.task = Threads.@spawn picture!(j, out)
  j
end

"How many rays each pixel gets in one piece of the card's work. The card draws the window between the pieces."
const EACH = 8

"""
Render the picture of `j` and write it to `out`. It gives the card a few
rays at a time, and stops when `j` is done before its picture is, as it is
when the block that asked for it closes or its camera moves. `out` is
`j.out` as the render starts: a job that stops has none.
"""
picture!(j::Job, out::String) = lock(CARD) do
  j.done && return
  mats = design_materials(j.path)
  shot = Tracer.Shot(hold!(j.model; lights=j.lights, materials=mats); view=j.view, zoom=j.zoom, size=j.size, studio=j.studio)
  try
    while !j.done
      # A picture that follows the camera has the card first, so that the camera moves at full speed
      following() && (sleep(0.02); continue)
      Tracer.advance!(shot, j.samples; each=EACH) || break
      sleep(0.001)
    end
    j.done && return
    px = Tracer.pixels(shot)
    part = out * ".part.png"
    Tracer.save(part, px, j.size)
    mv(part, out, force=true)
  finally
    Tracer.close!(shot)
    release!(j.model; lights=j.lights, materials=mats)
  end
  nothing
end

"The render of `j` has ended: it has its picture, or the reason why it has none"
rendered!(j::Job) = begin
  t = j.task
  j.task = nothing
  if istaskfailed(t)
    rm(j.out * ".part.png", force=true)
    err = try fetch(t) catch e; e isa TaskFailedException ? e.task.result : e end
    why = rstrip(first(split(sprint(showerror, err), '\n')), '.')
    return fail!(j, "Ladder couldn't render $(basename(j.path)): $why.")
  end
  j.done && return j
  isfile(j.out) || return fail!(j, "Ladder couldn't render $(basename(j.path)).")
  j.kept && trim!()
  finish!(j)
end

"`j` has its picture, or never will"
finish!(j::Job) = begin
  j.done = true
  j.stage = :done
  j.engine === nothing || Engines.stop!(j.engine)
  j.engine = nothing
  # A render that hasn't ended sees that the job is done, and stops
  RENDERING[] === j && (RENDERING[] = nothing)
  j
end

fail!(j::Job, why) = (j.problem = String(why); j.out = ""; finish!(j))

"Move `j` on: take SolidCraft's answers, start the render when it's its turn, and see whether the render has ended"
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
  j.stage == :render && j.task !== nothing && istaskdone(j.task) && rendered!(j)
  j
end

"Wait until `j` is done. A test and a script call this. A window never does."
settle!(j::Job; limit=600) = begin
  from = time()
  while !j.done
    time() - from > limit && (fail!(j, "Ladder didn't render $(basename(j.path)) in $limit seconds."); break)
    tick!(j)
    j.done || sleep(0.01)
  end
  j
end

"Stop `j`, whether its picture has come or not"
close!(j::Job) = (j.done || fail!(j, "Stopped."); j)

"""
Ask SolidCraft for the bodies `bodies` of the design at `path`, and for no
picture of them. The job is done when their glTF file, `j.model`, is there, or
when `j.problem` says why it can't be.
"""
bodies(path::AbstractString; bodies=String[], changes=Dict{String,String}()) = start(path; bodies, changes, samples=0, kept=false)

# --- a picture that follows the camera ------------------------------------------------------
#
# While a drag turns the camera, and in a block's motion mode, the picture
# comes straight from the card to the window, with no file between them. Each
# picture gets the few rays that the card can send in the time of one of the
# window's frames, so the camera moves at the window's full speed and the
# picture is a little grainy. A camera that stands still gets more rays in
# each frame, as a whole picture does, until the picture is as clean.
#
# The card takes about a thousandth of a second for one ray of each pixel of a
# whole picture, and four times that for a design with glass in it. When it
# can't send two rays in a frame's time, the picture has a half or a quarter
# of the pixels each way while the camera moves, and all of them again once
# it stands still.

"When a picture that follows the camera last gave the card rays"
const FOLLOWING = Ref(0.0)

"True while a picture follows the camera. A whole picture waits meanwhile."
following() = time() - FOLLOWING[] < 0.2

"How many seconds the card may take for one picture while the camera moves, so that the window draws 60 a second"
const FRAME = 0.008

"The most rays that a pixel gets in one piece of the card's work while a picture follows the camera"
const MOST_EACH = 16

"How many seconds the camera stands still before a picture with fewer pixels is made again with all of them"
const STILL = 0.25

"A picture of the bodies of a glTF file that follows the camera"
mutable struct Live
  model::String                    # the bodies as a glTF file
  size::Tuple{Int,Int}             # the whole picture's width and height in px
  loading::Any                     # the task that puts the bodies on the card, until the picture has them
  part::Any                        # the bodies on the card
  shots::Dict{Int,Tracer.Shot}     # the active shot, by how many px of the whole picture one of its px covers each way
  scale::Int                       # which of them the card works on
  view::Any                        # where its camera is
  zoom::Tracer.Zoom                # how its camera zooms
  cost::Float64                    # seconds that the card takes for one ray of each px of the whole picture, or 0 before it's known
  moved::Float64                   # when the camera last moved
  problem::String                  # why there's no picture, or ""
  done::Bool                       # true once the current view has reached RAYS and its shot buffers have been released
  closed::Bool
  lights::Vector{Light}
  studio::Union{Float64,Nothing}
  materials::Vector{BodyMat}
end

"""
A picture, `size` px, of the bodies in the glTF file at `model`, that follows
the camera. Call `step!` in each frame, and `close!` when it's no more shown.
"""
Live(model::AbstractString, size; lights=Light[], studio=nothing, materials=BodyMat[]) = begin
  ls, st, ms = canonical_lights(lights), canonical_studio(studio), canonical_materials(materials)
  l = Live(String(model), Int.(size), nothing, nothing, Dict{Int,Tracer.Shot}(), 1, nothing, Tracer.NO_ZOOM, 0.0, 0.0, "", false, false, ls, st, ms)
  # While the app is being built, Julia writes itself out, and can't keep a task that runs or what the card gave it
  Base.generating_output() && (l.problem = "Ladder renders no picture while it's being built."; return l)
  # The bodies go on the card in a task of their own, and the shader that sends rays at them is made there too
  l.loading = Threads.@spawn begin
    part = hold!(l.model; lights=l.lights, materials=l.materials)
    Tracer.tracer(Tracer.tools(), part)
    part
  end
  finalizer(x -> !x.closed && Threads.@spawn(try close!(x) catch end), l)
end

"Close every `Tracer.Shot` in `l.shots` except `keep` (0 to close all)"
drop_shots!(l::Live, keep::Int=0) = begin
  for (k, shot) in collect(l.shots)
    k == keep && continue
    Tracer.close!(shot)
    delete!(l.shots, k)
  end
  nothing
end

"True while the card works for `l`, or will: the window then draws again soon"
busy(l::Live) = !l.closed && isempty(l.problem) && (l.part === nothing || any(s -> s.work !== nothing, values(l.shots)))

"How many px of the whole picture one px covers each way, for the card to send two rays in a frame's time"
scale_for(l::Live) = l.cost == 0 ? l.scale : 2l.cost <= FRAME ? 1 : 2l.cost / 4 <= FRAME ? 2 : 4

"""
Move the picture `l` on, with the camera at `view`: degrees round the part
and up, as a block's line `view:` has them, and zoomed as `zoom` says (see
`Tracer.Zoom`). It never waits for the card.
When the card has made a new picture, `take` gets its pixels, as
`Tracer.pixels` gives them but in the card's own memory, its width and height,
and how many rays each pixel has had. `take` copies the pixels: the card
writes the next picture there after it.
"""
step!(take, l::Live, view, zoom=Tracer.NO_ZOOM) = begin
  (l.closed || !isempty(l.problem)) && return l
  if l.part === nothing
    t = l.loading
    istaskdone(t) || return l
    l.loading = nothing
    if istaskfailed(t)
      err = try fetch(t) catch e; e isa TaskFailedException ? e.task.result : e end
      l.problem = "Ladder couldn't read the bodies: $(rstrip(first(split(sprint(showerror, err), '\n')), '.'))."
      return l
    end
    l.part = fetch(t)
  end
  s = get(l.shots, l.scale, nothing)
  if s !== nothing && s.work !== nothing
    Tracer.ready!(s) || return l
    whole = s.spent / s.last * l.scale^2
    l.cost = l.cost == 0 ? whole : 0.7l.cost + 0.3whole
    take(Tracer.picture(s), s.size, s.rays)
  end
  q, z = Tracer.orient(view), canonical_zoom(zoom)
  turned = q != l.view || z != l.zoom
  if turned
    l.view, l.zoom, l.moved, l.done = q, z, time(), false
    l.scale = scale_for(l)
  elseif l.done
    return l
  elseif l.scale > 1 && time() - l.moved > STILL
    l.scale = 1
  end
  # Keep only the active scale's GPU buffers on the card
  drop_shots!(l, l.scale)
  now = get!(() -> Tracer.Shot(l.part; view=q, zoom=z, size=max.(l.size .÷ l.scale, 8), studio=l.studio), l.shots, l.scale)
  # Each picture has random numbers of its own, so the eye sees the grain of many pictures as less grain
  (turned || now !== s) && Tracer.aim!(now, q; zoom=z, salt=rand(UInt16))
  if now.rays < RAYS
    per = l.cost / l.scale^2
    each = per == 0 ? 2 : clamp(floor(Int, FRAME / per), 1, MOST_EACH)
    Tracer.advance!(now, RAYS; each, show=true)
    FOLLOWING[] = time()
  elseif l.scale == 1
    # All rays for this view are delivered to `take`; release the GPU shot buffers until the camera moves again
    l.done = true
    drop_shots!(l, 0)
  end
  l
end

"`l` is shown no more: the card gives back its pictures, and its bodies if no other picture is made of them"
close!(l::Live) = begin
  l.closed && return l
  l.closed = true
  foreach(Tracer.close!, values(l.shots))
  empty!(l.shots)
  t = l.loading
  l.loading = nothing
  if l.part !== nothing
    l.part = nothing
    release!(l.model; lights=l.lights, materials=l.materials)
  elseif t !== nothing
    # The task that reads the bodies holds them when it ends
    ls, ms = l.lights, l.materials
    Threads.@spawn (try wait(t) catch end; istaskfailed(t) || release!(l.model; lights=ls, materials=ms))
  end
  l
end

# --- the last picture that a page showed ----------------------------------------------------
#
# A page that opens again shows each of its pictures in its first frame. Until
# the page has worked its numbers out, it can't know the name that its
# picture has in the cache folder, as the numbers are in that name. So Ladder
# notes, for each page, the picture of each set of bodies that it showed last,
# under a name that leaves the numbers and the design's file out.

"Where Ladder notes the picture of the bodies `bodies` of the design at `path`, from `view` with its `zoom`, of `size`, that the page at `page` showed last"
note_path(page, path, bodies, view, size, samples; lights=Light[], studio=nothing, zoom=Tracer.NO_ZOOM) = begin
  ls, st = canonical_lights(lights), canonical_studio(studio)
  base = (abspath(page), abspath(path), sort(String.(bodies)), canonical_view(view), Int.(size), samples, STUDIO_VERSION)
  key = isempty(ls) && st === nothing ? named(base..., zoom_key(zoom)...) : named(base..., ls, st, zoom_key(zoom)...)
  joinpath(folder(), key * ".last")
end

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
  file = note_path(page, j.path, j.bodies, j.view, j.size, j.samples; lights=j.lights, studio=j.studio, zoom=j.zoom)
  text = JSON.json(Dict("picture" => basename(j.out), "changes" => j.changes))
  try
    (isfile(file) && read(file, String) == text) || (mkpath(dirname(file)); write(file, text))
  catch
  end
  j
end

"""
The picture of the bodies `bodies` of the design at `path` that the page at
`page` showed last, from `view` with its `zoom`, of `size`, as a finished
`Job`, or nothing. The design or the page's numbers may have changed since.
"""
recall(page, path, bodies, view, size; samples=RAYS, lights=Light[], studio=nothing, zoom=Tracer.NO_ZOOM) = begin
  isfile(path) || return nothing
  ls, st = canonical_lights(lights), canonical_studio(studio)
  got = noted(note_path(page, path, bodies, view, size, samples; lights=ls, studio=st, zoom))
  got === nothing && return nothing
  out, given = got
  Job(String(path), String.(bodies), given, canonical_view(view), Int.(size), Int(samples), out, :done, nothing, nothing, true,
      model_path(path, bodies, given), String[], "", "", time(), 0.0, true, ls, st, canonical_zoom(zoom))
end
