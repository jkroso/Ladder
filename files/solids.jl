# STEP and IGES files: the solid shapes that CAD programs send each other
#
# Ladder shows a STEP or an IGES file as a model, in the viewer that shows an
# STL or a glTF file. It has no code of its own that reads one. SolidCraft's
# program does: `solidcraft-cli run --in part.step --out part.glb` writes the
# model as a glTF file, in metres, with its parts' names and colours. This file
# starts that program in the background, keeps what it writes, and gives it to
# the viewer:
#
#     s = solid_state("drill.step")       # what's known of the file's model now
#     s.glb                         # the model's file, or "" while it's being made
#     s.seconds, s.problem          # how long it has taken so far, and why it failed
#     solid!(viewer, "drill.step")  # the viewer with the model in it, or nothing yet
#
# SolidCraft takes from a few seconds to two minutes for a file, so a window
# never waits for it. A page shows how long it has taken until the model has
# come. Ladder keeps each model in its cache folder, so a file is converted
# only once, and again when it changes. Two files are converted at once at
# most. The others wait for a turn.
#
# The view keeps the STEP file's path, so the line under the model has its
# name. The model is the glTF file's, which `show!` gives to the viewer.

@use "github.com/jkroso/UI.jl" STLViewer Mesh show!
@use "../cad/engine" program
@use "../app/facts" caches_dir
@use SHA: sha1

export SolidModel, solid_state, solid!, solid_made, solid_folder, MOST_SOLIDS

"What's known of the model of a STEP or IGES file"
struct SolidModel
  glb::String       # the model as a glTF file, or "" when it isn't made yet
  seconds::Float64  # how long SolidCraft has taken so far, or 0 while the file waits for its turn
  problem::String   # why there's no model, or ""
  waiting::Bool     # the file waits for its turn, as SolidCraft converts others
end

"A conversion of one file, which runs or waits for its turn"
mutable struct Job
  path::String
  out::String       # where the model goes when it's made
  process::Any      # the program that converts it, or nothing while it waits
  started::Float64
  problem::String
end

"The conversions that run or wait, by the path of the file. A finished one leaves the list."
const JOBS = Dict{String,Job}()
"The paths of the files that failed, with when each had changed and why, so that Ladder doesn't try them again until they change"
const FAILED = Dict{String,Tuple{Float64,String}}()
"How many files SolidCraft converts at once"
const AT_ONCE = 2
"The most models that the cache folder keeps. The oldest go first."
const MOST_SOLIDS = 200

"A folder for the models, in place of Ladder's cache folder. A test names one of its own."
const FOLDER = Ref("")

"The folder where Ladder keeps the models that SolidCraft made"
solid_folder() = isempty(FOLDER[]) ? joinpath(caches_dir(), "solids") : FOLDER[]

"Where the model of the file at `path`, as it is now, goes"
model_path(path) = begin
  s = stat(path)
  joinpath(solid_folder(), bytes2hex(sha1(abspath(path) * "|" * string(s.mtime) * "|" * string(s.size))) * ".glb")
end

"""
What's known of the model of the STEP or IGES file at `path`. When Ladder
hasn't made it yet, this asks SolidCraft to make it, unless SolidCraft
already failed on the file as it is now.
"""
solid_state(path) = begin
  isfile(path) || return SolidModel("", 0, "There's no file at $path.", false)
  out = model_path(path)
  isfile(out) && return SolidModel(out, 0, "", false)
  failed = get(FAILED, path, nothing)
  failed !== nothing && failed[1] == mtime(path) && return SolidModel("", 0, failed[2], false)
  j = get(JOBS, path, nothing)
  # The file changed while it was being converted, so that conversion is no use
  j !== nothing && j.out != out && (stop!(j); j = nothing)
  if j === nothing
    program() === nothing && return SolidModel("", 0, Sys.isapple() ? "Ladder shows a STEP or IGES file with SolidCraft, which isn't on this Mac." : "Ladder shows a STEP or IGES file with SolidCraft, which runs only on a Mac.", false)
    j = JOBS[path] = Job(path, out, nothing, 0.0, "")
  end
  pump!()
  isfile(out) && return SolidModel(out, 0, "", false)
  j = get(JOBS, path, nothing)
  j === nothing && return SolidModel("", 0, get(FAILED, path, (0.0, "SolidCraft stopped."))[2], false)
  j.process === nothing ? SolidModel("", 0, "", true) : SolidModel("", time() - j.started, "", false)
end

"True when Ladder has the model of the STEP or IGES file at `path`, as the file is now. This starts no conversion."
solid_made(path) = isfile(path) && isfile(model_path(path))

"Finish the conversions that ended, and start those that wait while fewer than `AT_ONCE` run"
pump!() = begin
  for j in collect(values(JOBS))
    j.process === nothing || process_exited(j.process) || continue
    j.process === nothing && continue
    finish!(j)
  end
  running = count(j -> j.process !== nothing, values(JOBS))
  for j in sort!(collect(values(JOBS)), by=j -> j.path)
    running >= AT_ONCE && break
    j.process === nothing || continue
    begin!(j)
    running += 1
  end
end

"The file that SolidCraft writes into, until it has finished"
part_path(j::Job) = j.out[1:end-4] * ".part.glb"
"The file that has what SolidCraft says when it fails"
said_path(j::Job) = j.out[1:end-4] * ".txt"

"True once Julia has been told to stop the conversions when Ladder quits"
const hooked = Ref(false)

"Start SolidCraft's program on the file of `j`"
begin!(j::Job) = begin
  # A conversion that runs when Ladder quits would run on by itself. Julia is told when the first one
  # starts, and not when this file loads: an app that's being built loads this file, and Julia takes no such hook then.
  !hooked[] && !Base.generating_output() && (hooked[] = true; atexit(() -> foreach(stop!, collect(values(JOBS)))))
  mkpath(solid_folder())
  cmd = Cmd([program(), "run", "--in", j.path, "--out", part_path(j), "--validation", "off", "--quiet"])
  j.started = time()
  j.process = try
    run(pipeline(cmd, stdin=devnull, stdout=devnull, stderr=said_path(j)), wait=false)
  catch err
    fail!(j, "Ladder couldn't start SolidCraft: $(sprint(showerror, err))")
    nothing
  end
end

"What to do when SolidCraft has ended on the file of `j`: keep its model, or say why there's none"
finish!(j::Job) = begin
  delete!(JOBS, j.path)
  if success(j.process) && isfile(part_path(j)) && filesize(part_path(j)) > 0
    mv(part_path(j), j.out, force=true)
    rm(said_path(j), force=true)
    trim!()
  else
    said = isfile(said_path(j)) ? read(said_path(j), String) : ""
    fail!(j, why(said, j.path))
  end
end

"Note that SolidCraft can't convert the file of `j`, and why"
fail!(j::Job, problem) = begin
  delete!(JOBS, j.path)
  rm(part_path(j), force=true)
  rm(said_path(j), force=true)
  isfile(j.path) && (FAILED[j.path] = (mtime(j.path), problem))
end

"""
Why SolidCraft couldn't read the file at `path`, from what it wrote: its first
line, without the words "Error:" and the file's path in front
"""
why(said, path) = begin
  line = something(findfirst(!isempty, strip.(split(said, '\n'))), 0)
  line == 0 && return "SolidCraft couldn't read $(basename(path))."
  text = String(strip(split(said, '\n')[line]))
  text = replace(text, r"^error:\s*"i => "")
  startswith(text, path * ": ") && (text = text[length(path)+3:end])
  "SolidCraft couldn't read $(basename(path)): $text"
end

"End the conversion of `j`"
stop!(j::Job) = begin
  delete!(JOBS, j.path)
  j.process === nothing || process_exited(j.process) || try kill(j.process) catch end
  rm(part_path(j), force=true)
  rm(said_path(j), force=true)
end

"Delete the oldest models of the cache folder while it has more than `MOST_SOLIDS`"
trim!() = begin
  kept = filter(f -> endswith(f, ".glb") && !endswith(f, ".part.glb"), readdir(solid_folder(), join=true))
  length(kept) > MOST_SOLIDS || return
  for f in sort(kept, by=mtime)[1:end-MOST_SOLIDS]
    rm(f, force=true)
  end
end

"""
The viewer `m` with the model of the STEP or IGES file at `path`, or nothing
while it isn't made, or when it can't be. The model goes into the viewer once,
and again when the file changes.
"""
solid!(m::STLViewer, path) = begin
  s = solid_state(path)
  isempty(s.glb) && return nothing
  at = mtime(s.glb)
  # A viewer that's given its model doesn't read its file, so `read` says which model it was given
  if !(m.given && m.read == at)
    show!(m, read(s.glb))
    m.read = at
  end
  m.model isa Mesh ? m : nothing
end
