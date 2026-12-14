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
@use SHA: sha1

export start, tick!, settle!, close!, look, cached, picture_path, listed, model_names, fits, STUDIO_VERSION, RAYS, remember!, recall

"Changes when the studio's look changes, so that pictures of the old studio are made again"
const STUDIO_VERSION = 5

"How many rays each pixel of a picture gets. With fewer, the shadows are speckled."
const RAYS = 512

# --- where pictures are kept ---------------------------------------------------------------

"A folder for the pictures, in place of Ladder's cache folder. A test names one of its own."
const FOLDER = Ref("")

"The folder where Ladder keeps the pictures that it rendered, and the bodies that SolidCraft wrote for them"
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

# --- the graphics card ----------------------------------------------------------------------

"The picture that Ladder renders now, or nothing. It renders one picture at a time."
const RENDERING = Ref{Any}(nothing)

"Held by the one task that uses the card"
const CARD = ReentrantLock()

"The bodies that the card holds, by their glTF file, the last used last. A turn of the camera then needs no new copy of them."
const PARTS = Pair{String,Tracer.Part}[]

"How many sets of bodies the card holds at most"
const MOST_PARTS = 3

"The bodies in the glTF file at `model`, on the card. The task that calls this holds `CARD`."
part_of(model) = begin
  i = findfirst(p -> p.first == model, PARTS)
  if i !== nothing
    had = PARTS[i]
    deleteat!(PARTS, i)
    push!(PARTS, had)
    return had.second
  end
  part = Tracer.Part(model)
  push!(PARTS, model => part)
  while length(PARTS) > MOST_PARTS
    Tracer.close!(popfirst!(PARTS).second)
  end
  part
end

# --- a picture ------------------------------------------------------------------------------

"One picture of some of a design's bodies, from asking SolidCraft for them to the PNG that Ladder renders"
mutable struct Job
  path::String                      # the design's file
  bodies::Vector{String}            # the bodies that the block names, as it writes them, or none for all that show
  changes::Dict{String,String}      # the values that the page's numbers give the design's parameters
  view::Tuple{Float64,Float64}      # where the camera is: degrees round the part from its front, and up from level
  size::Tuple{Int,Int}              # the picture's width and height in px
  samples::Int                      # rays to a pixel
  out::String                       # the PNG, once it's rendered
  stage::Symbol                     # :design while SolidCraft writes the bodies, :waiting for its turn, :render, or :done
  engine::Any                       # SolidCraft's program, while it works
  task::Any                         # the task that renders it, while it does
  kept::Bool                        # the picture goes into the cache folder. A quick one, while a drag turns the camera, doesn't.
  model::String                     # the bodies as a glTF file
  names::Vector{String}             # the bodies of the design, by their names in SolidCraft
  problem::String                   # why there's no picture, or ""
  said::String                      # what SolidCraft couldn't make with the page's numbers, or ""
  began::Float64                    # when it started
  rendering::Float64                # when its render started, or 0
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
start(path::AbstractString; bodies=String[], changes=Dict{String,String}(), view=(-35.0, 22.0), size=(1600, 1067), samples=RAYS, kept=true) = begin
  j = Job(String(path), String.(bodies), Dict{String,String}(changes), Float64.(view), Int.(size), Int(samples),
          "", :design, nothing, nothing, kept, "", String[], "", "", time(), 0.0, false)
  isfile(path) || return fail!(j, "$(basename(path)) isn't there.")
  # A quick picture, while a drag turns the camera, needs the bodies' file, so a job whose picture was kept knows it too
  j.model = model_path(path, j.bodies, j.changes)
  had = kept ? cached(path, j.bodies, j.changes, j.view, j.size, j.samples) : nothing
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
  # While the app is being built, Julia writes itself out, and can't keep a task that runs or what the card gave it
  Base.generating_output() && return fail!(j, "Ladder renders no picture while it's being built.")
  r = RENDERING[]
  r === nothing || r === j || r.done || return j
  RENDERING[] = j
  j.out = j.kept ? picture_path(j.path, j.bodies, j.changes, j.view, j.size, j.samples) : tempname() * ".png"
  j.stage = :render
  j.rendering = time()
  # The render is a task of its own, so the window goes on drawing while the card works
  j.task = Threads.@spawn picture!(j)
  j
end

"How many rays each pixel gets in one piece of the card's work. The card draws the window between the pieces."
const EACH = 8

"""
Render the picture of `j` and write it to `j.out`. It gives the card a few
rays at a time, and stops when `j` is done before its picture is, as it is
when the block that asked for it closes.
"""
picture!(j::Job) = lock(CARD) do
  j.done && return
  shot = Tracer.Shot(part_of(j.model); view=j.view, size=j.size)
  try
    while !j.done && Tracer.advance!(shot, j.samples; each=EACH)
      sleep(0.001)
    end
    j.done && return
    px = Tracer.pixels(shot)
    part = j.out * ".part.png"
    Tracer.save(part, px, j.size)
    mv(part, j.out, force=true)
  finally
    Tracer.close!(shot)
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
A quick picture of the bodies that `j` rendered, from the camera at `view`,
while a drag turns it: the same bodies, which the card still holds, with fewer
rays and fewer pixels. It's a Job of its own, whose picture isn't kept.
"""
look(j::Job, view; size=(j.size .÷ 2), samples=24) = begin
  q = Job(j.path, j.bodies, j.changes, Float64.(view), Int.(size), samples, "", :waiting, nothing, nothing, false, j.model,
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
recall(page, path, bodies, view, size; samples=RAYS) = begin
  isfile(path) || return nothing
  got = noted(note_path(page, path, bodies, view, size, samples))
  got === nothing && return nothing
  out, given = got
  Job(String(path), String.(bodies), given, Float64.(view), Int.(size), Int(samples), out, :done, nothing, nothing, true,
      model_path(path, bodies, given), String[], "", "", time(), 0.0, true)
end
