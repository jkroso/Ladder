# What the editor of a SolidCraft design says to an agent, and the functions
# that it gives the agent's code: see for_agents.jl.
#
# An agent that's shown a `.sc` file knows nothing of it: the file is a zip
# archive, and the design that you see is held by SolidCraft's hidden program,
# with the changes that you haven't saved. So the agent never touches the
# file. In its code `shown` is the editor, and these functions read the
# design and run SolidCraft's own commands in the editor's program, so the
# design in the window changes as the agent works, and ⌘Z takes a change back.
#
#     bodies(shown)                                         # the names of the bodies
#     set!(shown, "altitude", "1200 km")                    # give a parameter another value
#     commands(shown, "fillet")                             # SolidCraft's commands that have that word
#     command(shown, "solid.fillet")                        # what one command takes
#     run!(shown, "solid.fillet"; edges=[[30, 22.5, 6]], radius=2)
#     script!(shown, """solid.box({length: 80, width: 50, height: 6})""")   # a TypeScript program: see cad/script.jl
#
# This file holds only what an agent may call. The sandbox takes this module
# as the agent's own, so each function here runs as it is. Each one does its
# work on the main thread, which owns the editor, and waits on the code's
# thread for SolidCraft's answer. Each gives back names, numbers and lists of
# the design as it was then, and never a part of the editor.
#
# A page of text can show a design too, in a `view` block. The block only
# shows the file, so the agent doesn't get the block: it gets a `Held`, the
# design of that file in a program of SolidCraft's that has no window. The
# same functions read it and change it, and `save!` writes the file, which
# the block then shows again:
#
#     d = parts(shown)[1]                                   # the design that the page's first such block shows
#     run!(d, "solid.box"; length="40 mm", width="20 mm", height="5 mm")
#     picture(d)                                            # a PNG file of the design as it is now
#     save!(d)

@use "../agent/for_agents" => Offer
@use "../agent/for_agents" Tool on_main
@use "./view" => Views
@use "./view" DesignView
@use "./design" => Designs
@use "./engine" => Engines
@use "./script" => Scripts
@use "./scene" => Scenes
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl"...

const LIMIT = 180                        # seconds that a function waits for SolidCraft's program

"The open design of `v`, or an error that says why there's none"
model(v::DesignView) = begin
  m = Views.load!(v)
  isempty(m.problem) || error(m.problem)
  m.engine === nothing && error("The design is closed.")
  m
end

"""
Wait, on the code's thread, until SolidCraft's program has answered all that
was asked of it, and the editor has the design's new lists. The main thread
takes the answers meanwhile, and draws.
"""
settle(v::DesignView) = begin
  from = time()
  while on_main(() -> waiting!(v))
    time() - from > LIMIT && error("SolidCraft's program didn't answer in $LIMIT seconds.")
    sleep(0.02)
  end
  nothing
end

"Take the answers that have come for the design of `v`, on the main thread, and say whether more are still to come"
waiting!(v::DesignView) = begin
  m = v.model
  m === nothing && return false
  Designs.tick!(m)
  window_of(v) === nothing || redraw_in!(v, 0.001)
  Designs.busy(m) || m.trying || !isempty(m.later)
end

"Ask SolidCraft's program with `start`, which is given the function that takes the answer and the problem, and wait for the answer. A problem is an error."
asked(start, v::DesignView) = begin
  got = Ref{Any}(nothing)
  on_main(() -> start(model(v), (answer, problem) -> (got[] = (answer, problem))))
  settle(v)
  got[] === nothing && error("SolidCraft's program gave no answer.")
  answer, problem = got[]
  problem === nothing || error(problem)
  answer
end

"`x` as SolidCraft's program takes it: a table with text for its keys, a list, text or a number"
plain(x::AbstractDict) = JSON.Object(String(string(k)) => plain(v) for (k, v) in x)
plain(x::NamedTuple) = JSON.Object(String(k) => plain(v) for (k, v) in pairs(x))
plain(x::Union{AbstractVector,Tuple}) = Any[plain(v) for v in x]
plain(x::Symbol) = String(x)
plain(x) = x

"A copy of what the program said, which no later answer changes"
kept(x::AbstractDict) = JSON.Object(k => kept(v) for (k, v) in x)
kept(x::AbstractVector) = Any[kept(v) for v in x]
kept(x) = x

"The names of the things in `list`, a list of the design"
names_of(list) = String[String(get(x, "name", "")) for x in list if x isa AbstractDict]

# --- a design with no window ---

"Seconds that the program of a design with no window stays open after an agent last used it, when it holds nothing that isn't saved. It holds hundreds of MB."
const REST = Ref(600.0)

"""
The SolidCraft design of a file that a `view` block of a page shows, for an
agent to work on. The block only shows the file, so SolidCraft's hidden
program holds the design here with no window, as it holds an editor's. The
program starts when a function first needs it. What the agent changes is in
the program alone until `save!` writes the file.
"""
mutable struct Held
  path::String
  engine::Any                    # SolidCraft's program, or nothing while none runs
  read::Float64                  # when the file had last changed, as the program opened it or saved it
  used::Float64                  # when an agent last called a function of the design
  rest::Any                      # the timer that ends the program when the design isn't used
  commands::Vector{Any}          # SolidCraft's commands, once they're asked for
end

"The designs that agents work on with no window, by their files. An agent gets the same one each time, with what it hasn't saved. It's the main thread's."
const HELD = Dict{String,Held}()

"The design of the file at `path` that agents work on with no window"
held(path::AbstractString) = get!(() -> Held(String(path), nothing, 0.0, 0.0, nothing, Any[]), HELD, String(path))

const DesignFile = Union{FS.File{:sc},FS.File{:SC},FS.File{:solidcraft}}
Offer.part(f::DesignFile) = held(string(f.path))

"The folder of the pictures that `picture` saves: the one that an agent's program may read without asking"
looks() = (f = Offer.LOOKS[]; mkpath(f === nothing ? joinpath(tempdir(), "Ladder agent looks") : f()))

"SolidCraft's program for `d`, started when none runs. Call it on the main thread, which the program's answers come to."
engine!(d::Held) = begin
  e = d.engine
  (e === nothing || !isempty(e.stopped)) || return e
  Engines.available() || error("SolidCraft isn't installed on this Mac. Ladder uses the program inside SolidCraft.app to open a design.")
  isdir(dirname(d.path)) || error("There's no folder $(dirname(d.path)) for the design.")
  d.read = mtime(d.path)
  d.engine = Engines.start(d.path, rooms=[looks()])
end

"End the program of `d`. What wasn't saved is lost, and the next function starts the program on the file again."
stop!(d::Held) = begin
  d.engine === nothing || Engines.stop!(d.engine)
  d.engine = nothing
  d.rest === nothing || close(d.rest)
  d.rest = nothing
  d
end

"""
Ask SolidCraft's program for the design `d` with `start`, which is given `d`
and the function that takes the answer and the problem. Wait for the answer
on the code's thread, while the main thread takes the program's lines. A
problem is an error.
"""
waited(start, d::Held) = begin
  got = Ref{Any}(nothing)
  e = on_main() do
    e = engine!(d)
    start(d, (answer, problem) -> (got[] = (answer, problem)))
    e
  end
  from = time()
  while got[] === nothing
    time() - from > LIMIT && error("SolidCraft's program didn't answer in $LIMIT seconds.")
    on_main(() -> Engines.pump!(e))
    got[] === nothing && sleep(0.01)
  end
  answer, problem = got[]
  problem === nothing || error(problem)
  answer
end

"The design's lists, as SolidCraft's program has them now: its steps, its bodies, its sketches, and whether it has changes that aren't saved"
lists(d::Held) = begin
  said = waited((d, then) -> Engines.run!(then, d.engine, "document.inspect", JSON.Object("timeline" => true, "bodies" => true, "sketch_counts" => true)), d)
  said isa AbstractDict ? said : JSON.Object()
end

"Does the program of `d` hold changes that aren't in the file?"
unsaved(d::Held) = get(lists(d), "dirty", false) === true

"""
End the program of `d` when something else has changed its file since the
program read it, so that the next function reads the file again. A program
that holds changes of its own stays: SolidCraft then refuses to save over
the file, and says so.
"""
renew!(d::Held) = begin
  e = d.engine
  (e === nothing || !isempty(e.stopped) || mtime(d.path) == d.read) && return d
  unsaved(d) || on_main(() -> stop!(d))
  d
end

"End the program of `d` after `REST[]` seconds in which no agent uses the design, unless it holds changes that aren't saved"
rest!(d::Held) = on_main() do
  d.rest === nothing || close(d.rest)
  at = d.used = time()
  d.rest = Timer(REST[]) do _
    (d.used == at && d.engine !== nothing) || return
    keeps = try unsaved(d) catch; false end
    d.used == at && !keeps && on_main(() -> stop!(d))
  end
  d
end

"Ask SolidCraft's program for the design `d`, as for an editor's, and wait for the answer"
asked(start, d::Held) = begin
  renew!(d)
  answer = waited(start, d)
  rest!(d)
  answer
end

# --- what an agent calls ---

"The names of the design's bodies"
bodies(v::DesignView) = on_main(() -> names_of(Designs.bodies(model(v))))

"Merge physical properties of the body `name` from `props` (`component.properties`) into `info`"
with_body_properties(info, props, name::AbstractString) = begin
  out = kept(info)
  (out isa Dict && props isa AbstractDict) || return out
  list = get(props, "bodies", nothing)
  list isa AbstractVector || return out
  j = findfirst(b -> b isa AbstractDict && get(b, "name", "") == name, list)
  j === nothing && return out
  for (k, val) in kept(list[j])
    haskey(out, k) || (out[k] = val)
  end
  out
end

"What SolidCraft says of the body called `name`: whether it shows, its feature, and its measured physical properties"
body(v::DesignView, name::AbstractString) = on_main() do
  m = model(v)
  list = Designs.bodies(m)
  i = findfirst(b -> b isa AbstractDict && get(b, "name", "") == name, list)
  i === nothing && error("The design has no body called $name.")
  with_body_properties(list[i], m.properties, name)
end

"The design's steps in order, as SolidCraft lists them: each has its `id`, its `name` and its `type`, like Sketch or Extrude"
steps(v::DesignView) = on_main(() -> kept(Designs.timeline(model(v))))

"The design's sketches, as SolidCraft lists them"
sketches(v::DesignView) = on_main(() -> kept(Designs.sketch_list(model(v))))

"The design's parameters: each has its `name`, its expression and what that comes to"
parameters(v::DesignView) = on_main(() -> (model(v); kept(Views.every_param(v))))

"What's selected in the editor: each thing's kind (body, face, edge, plane, step, point or curve), the name of what it's of, and a point on it"
selected(v::DesignView) = on_main(() -> Any[(kind=p.kind, of=p.of, at=p.at) for p in v.picked])

"""
SolidCraft's commands, each as its id and what it does. With `about`, only
those that have that word in their id or their words.
"""
commands(v::DesignView, about::AbstractString="") = on_main(() -> command_lines(values(model(v).commands), about))

"A line for each of the commands `list` that has the word `about` in its id or its words: its id and what it does"
command_lines(list, about::AbstractString) = begin
  word = lowercase(about)
  lines = String[]
  for c in list
    c isa AbstractDict && haskey(c, "id") || continue
    does = something(get(c, "description", nothing), get(c, "title", nothing), get(c, "label", nothing), get(c, "name", nothing), Some(""))
    line = isempty(string(does)) ? String(c["id"]) : "$(c["id"]): $does"
    (isempty(word) || occursin(word, lowercase(line))) && push!(lines, line)
  end
  sort!(lines)
end

"A design that an agent works with: the editor of one in a window, or one that's held with no window"
const Design = Union{DesignView,Held}

"What SolidCraft says of its command `id`, like `solid.fillet`: what it does and each thing that it takes"
command(v::Design, id::AbstractString) =
  kept(asked((m, then) -> Engines.call!(then, m.engine, "describe_command", JSON.Object("id" => String(id))), v))

"""
SolidCraft's own guides for agents. With no file, the guide to its commands:
how a face, an edge or a region of a sketch is named, and how a design is
built. "code-mode.md" is the guide to the programs that `script!` runs, and
"SKILL.md" the way to work. `skill` names another of SolidCraft's guides,
like "solidcraft-checking". They're long, so give one a name and read parts
of it.
"""
reference(v::Design, file::AbstractString="reference.md"; skill::AbstractString="solidcraft-modeling") = begin
  args = JSON.Object("skill" => String(skill), "file" => String(file))
  said = asked((m, then) -> Engines.call!(then, m.engine, "skill_reference", args), v)
  said isa AbstractString ? String(said) : kept(said)
end

"""
The TypeScript types of SolidCraft's commands `ids`, like "solid.box", for
the programs that `script!` runs: each thing that a command takes, with its
type and notes, and what it gives back. A family, like "solid", is every
command in it: hundreds of KB.
"""
script_types(v::Design, ids::AbstractString...) = begin
  isempty(ids) && error("Name the commands, like script_types(shown, \"solid.box\", \"sketch.rectangle\").")
  args = JSON.Object("command" => "engine.script_types", "params" => JSON.Object("commands" => Any[String(id) for id in ids]))
  said = asked((m, then) -> Engines.call!(then, m.engine, "execute", args), v)
  said isa AbstractDict ? String(get(said, "declarations", "")) : string(said)
end

"""
Run `source`, one TypeScript program, in SolidCraft: its code mode, which
builds or changes the design with many commands, its own sums, loops and
checks. Give SolidCraft's answer when the window has the new design: `value`
(the program's last expression), `output` (what it logged) and `steps`, each
step's line, command, and what it added, changed and took away. A program
that goes wrong is an error with SolidCraft's words and the line, and leaves
nothing. With `dry_run`, SolidCraft measures each step and then takes them
all back. ⌘Z takes back all of a program at once.
"""
script!(v::DesignView, source::AbstractString; dry_run::Bool=false) =
  kept(asked((m, then) -> Designs.script!(m, source; dry_run, quiet=true, then=then), v))

script!(d::Held, source::AbstractString; dry_run::Bool=false) = begin
  args = JSON.Object("source" => String(source))
  dry_run && (args["dry_run"] = true)
  start(d, then) = Engines.call!(d.engine, "run_script", args) do answer, problem
    problem === nothing ? then(answer, nothing) : then(nothing, Scripts.failure(Scripts.said(problem)))
  end
  kept(asked(start, d))
end

"""
Run SolidCraft's command `id` in the editor, and give its answer when the
design in the window has changed. What the command takes is `params`, a
table, or the names after the `;`. A command that SolidCraft can't do is an
error with SolidCraft's words. Each command that changes the design is a
step that ⌘Z takes back.
"""
run!(v::DesignView, id::AbstractString, params=(;); given...) = begin
  all = merge(plain(params isa NamedTuple ? params : Dict(params)), plain(values(given)))
  kept(asked((m, then) -> Designs.change!(m, String(id), all; quiet=true, then=then), v))
end

"Give the parameter `name` the expression `expression`, like \"1200 km\" or \"width / 2\", and give the steps that SolidCraft couldn't make with it, if any"
set!(v::Design, name::AbstractString, expression) =
  run!(v, "parameters.change"; name=String(name), expression=string(expression))

"Take back the last change to the design, as ⌘Z does"
undo!(v::DesignView) = (on_main(() -> (model(v); Views.undo!(v))); settle(v))

"Do again the change that was last taken back"
redo!(v::DesignView) = (on_main(() -> (model(v); Views.redo!(v))); settle(v))

"Write the design to its file. Do it only when the user asks: until then the changes are in the window alone, as the user's own are."
save!(v::DesignView) = (on_main(() -> (model(v); Views.save!(v))); settle(v))

const SIDES = Dict("front" => (-90.0, 0.0), "top" => (-90.0, 90.0), "right" => (0.0, 0.0), "home" => (-35.0, 28.0))

"Map a visual style name or label to its canonical symbol in `Views.VISUAL_STYLES`, or nothing"
parse_style(name::AbstractString) = begin
  key = replace(lowercase(strip(name)), r"[\s-]+" => "_")
  for (mode, _, label) in Views.VISUAL_STYLES
    (key == String(mode) || key == replace(lowercase(label), r"[\s-]+" => "_")) && return mode
  end
  nothing
end

"Turn the design in the window to be seen from `side`: \"front\", \"top\", \"right\" or \"home\", with all of it in view. Call it before `look()` to see another side."
see!(v::DesignView, side::AbstractString) = on_main() do
  model(v)
  haskey(SIDES, lowercase(side)) || error("A side is one of front, top, right and home.")
  turn, tilt = SIDES[lowercase(side)]
  v.eye = Scenes.fit(Scenes.Eye(v.eye.target, turn, tilt, v.eye.distance, v.eye.wide), Scenes.box(Views.showing(v)), (max(v.area[3], 100.0), max(v.area[4], 100.0)))
  window_of(v) === nothing || redraw_in!(v, 0.001)
  nothing
end

"Switch the viewport's visual style: \"shaded_edges\", \"shaded\", \"wireframe\", \"shaded_hidden\", or \"translucent\" (or their menu labels). Call before `look()`."
style!(v::DesignView, name::AbstractString) = on_main() do
  mode = parse_style(name)
  mode === nothing && error("A visual style is one of: " * join([label for (_, _, label) in Views.VISUAL_STYLES], ", ") * ".")
  Views.visual_style!(v, mode)
  window_of(v) === nothing || redraw_in!(v, 0.001)
  String(mode)
end

# --- what an agent calls for a design with no window ---

bodies(d::Held) = names_of(asked_list(d, "bodies"))

body(d::Held, name::AbstractString) = begin
  all = asked_list(d, "bodies")
  i = findfirst(b -> b isa AbstractDict && get(b, "name", "") == name, all)
  i === nothing && error("The design has no body called $name.")
  props = try asked((d, then) -> Engines.run!(then, d.engine, "component.properties"), d) catch; nothing end
  with_body_properties(all[i], props, name)
end

steps(d::Held) = kept(asked_list(d, "timeline"))
sketches(d::Held) = kept(asked_list(d, "sketches"))

"The list `key` of the design `d`, asked for as an agent's function asks"
asked_list(d::Held, key) = begin
  said = asked((d, then) -> Engines.run!(then, d.engine, "document.inspect", JSON.Object("timeline" => true, "bodies" => true, "sketch_counts" => true)), d)
  l = said isa AbstractDict ? get(said, key, nothing) : nothing
  l isa Vector ? l : Any[]
end

parameters(d::Held) = begin
  said = asked((d, then) -> Engines.run!(then, d.engine, "parameters.list"), d)
  l = said isa AbstractDict ? get(said, "parameters", nothing) : nothing
  l isa Vector ? kept(l) : Any[]
end

commands(d::Held, about::AbstractString="") = begin
  if isempty(d.commands)
    said = try
      asked((d, then) -> Engines.call!(then, d.engine, "list_commands", JSON.Object("compact" => true)), d)
    catch
      asked((d, then) -> Engines.call!(then, d.engine, "list_commands"), d)
    end
    said isa Vector && (d.commands = said)
  end
  command_lines(d.commands, about)
end

run!(d::Held, id::AbstractString, params=(;); given...) = begin
  all = merge(plain(params isa NamedTuple ? params : Dict(params)), plain(values(given)))
  kept(asked((d, then) -> Engines.run!(then, d.engine, String(id), all), d))
end

undo!(d::Held) = (asked((d, then) -> Engines.call!(then, d.engine, "undo"), d); nothing)
redo!(d::Held) = (asked((d, then) -> Engines.call!(then, d.engine, "redo"), d); nothing)

"Write the design to its file, which the page's `view` block then shows again"
save!(d::Held) = begin
  asked((d, then) -> Engines.run!(then, d.engine, "file.save", JSON.Object("path" => d.path)), d)
  d.read = mtime(d.path)
  "The design is in $(d.path)."
end

"""
Save a picture of the design as SolidCraft's program has it now, with what
isn't saved, and give the PNG file's path. `view` is iso, home, front, back,
top, bottom, left or right.
"""
picture(d::Held, view::AbstractString="iso"; width::Integer=1200, height::Integer=800) = begin
  file = joinpath(on_main(looks), "design $(first(splitext(basename(d.path)))).png")
  asked((d, then) -> Engines.call!(then, d.engine, "screenshot", JSON.Object("path" => file, "view" => String(view), "width" => Int(width), "height" => Int(height))), d)
  file
end

"Start the design again from nothing: every step, body and parameter goes. The file keeps what it has until `save!`."
clear!(d::Held) = (asked((d, then) -> Engines.call!(then, d.engine, "new_design"), d); nothing)

"Forget what isn't saved: the design is as its file has it again"
revert!(d::Held) = (on_main(() -> stop!(d)); nothing)

Offer.title(d::Held) = "the SolidCraft design $(basename(d.path)), which a `view` block of the page shows" * (isfile(d.path) ? "" : ". Its file isn't made yet")

Offer.about(d::Held) = "A SolidCraft design is a 3D model made of steps like sketches and extrudes. The page shows a design's file in a `view` block. The file is a zip archive: never read it or change it, and don't run SolidCraft's programs in a shell. Ladder holds the design for you in SolidCraft's own program, with no window, and the functions below read it and change it, where `d` is the part. What you change is in that program alone until `save!(d)` writes the file: then the page shows the new design. A length or an angle is an expression in text, like \"12 mm\" or \"width / 2\", which can use the design's parameters by name. A point is [x, y, z] in mm. Find a command with `commands(d, \"word\")`, and read what it takes with `command(d, id)` before you run it. For more than a few steps, write one TypeScript program and run it with `script!(d, source)`, SolidCraft's code mode: read `reference(d, \"code-mode.md\")` first. After a change, call `picture(d)` and read the PNG file to check the shape. Where the page shows the design, a parameter that has the name of a sum of the page takes the sum's value. The file keeps its own value, and that's the one you read here. To make a new design, write a `view` block in the page's file with a new file's name, like `bracket.sc`: the design is then a part of the page, empty until you build it and save it."

Offer.tools(::Held) = Tool[
  Tool(bodies, "bodies(d)", "The names of the design's bodies, as a list."),
  Tool(body, "body(d, name)", "What SolidCraft says of one body."),
  Tool(steps, "steps(d)", "The design's steps in order: each has its id, name and type."),
  Tool(sketches, "sketches(d)", "The design's sketches."),
  Tool(parameters, "parameters(d)", "The design's parameters: each has its name, its expression and its value."),
  Tool(set!, "set!(d, name, expression)", "Give a parameter another expression, like set!(d, \"length\", \"1200 mm\"). The design is made again with it."),
  Tool(commands, "commands(d, about=\"\")", "SolidCraft's commands, each as `id: what it does`. With a word, only the commands that have it. There are about a thousand, so give a word."),
  Tool(command, "command(d, id)", "What one command does and each thing that it takes."),
  Tool(run!, "run!(d, id; name=value, …)", "Run a command of SolidCraft on the design, like run!(d, \"solid.fillet\"; edges=[[30, 22.5, 6]], radius=\"2 mm\"), and give its answer. A command that fails is an error with SolidCraft's words. A command that writes a file, like an export, writes only in the design's folder."),
  Tool(script!, "script!(d, source; dry_run=false)", "Run one TypeScript program in SolidCraft that builds or changes the design: SolidCraft's code mode. Each command is a function that takes one object, like solid.box({length: 80, width: 50, height: 6}), and a second argument like {expect: {bodies: 1, volume_mm3: 24000}} checks the design after that step. The program has its own sums, loops and check(ok, \"what\"). It stops at the first wrong step, and SolidCraft takes back every step of it. Gives SolidCraft's answer: value (the last expression), output (console.log) and steps (each step's line, command and what it changed). With dry_run=true, SolidCraft takes the steps back after it measures them. Each step of a program is one step for undo!(d)."),
  Tool(script_types, "script_types(d, ids...)", "The TypeScript types of the commands that a program calls, like script_types(d, \"solid.box\", \"sketch.rectangle\"): each thing that a command takes, with its type and notes, and what it gives back."),
  Tool(undo!, "undo!(d)", "Take back the last change."),
  Tool(redo!, "redo!(d)", "Do again the change that was taken back."),
  Tool(picture, "picture(d, view=\"iso\")", "Save a picture of the design as it is now, and give the PNG file's path, for you to read. A view is iso, home, front, back, top, bottom, left or right."),
  Tool(save!, "save!(d)", "Write the design to its file. The page's `view` block then shows it."),
  Tool(clear!, "clear!(d)", "Start the design again from nothing. The file keeps what it has until save!(d)."),
  Tool(revert!, "revert!(d)", "Forget what isn't saved: the design is as its file has it again."),
  Tool(reference, "reference(d, file=\"reference.md\")", "SolidCraft's own long guides: reference(d) to its commands, reference(d, \"code-mode.md\") to the programs of script!, reference(d, \"SKILL.md\") to the way to work. Give one a name, and read parts of it.")]

# --- what the editor says of itself ---

Offer.about(v::DesignView) = "The window shows a SolidCraft design, a 3D model made of steps like sketches and extrudes, in Ladder's editor of designs. Its file, $(v.path), is a zip archive: never read it or change it. The editor holds the design, with the user's changes that aren't saved. Read the design and change it with the functions below, through the julia tool. A change shows in the user's window at once, and the user takes it back with ⌘Z. A length or an angle is an expression in text, like \"12 mm\" or \"width / 2\", which can use the design's parameters by name. A point is [x, y, z] in mm. Find a command with `commands(shown, \"word\")`, and read what it takes with `command(shown, id)` before you run it. For more than a few steps, write one TypeScript program and run it with `script!(shown, source)`, SolidCraft's code mode: read `reference(shown, \"code-mode.md\")` first. After a change, call `look()` and read the picture to check what the user sees."

Offer.tools(v::DesignView) = Tool[
  Tool(bodies, "bodies(shown)", "The names of the design's bodies, as a list."),
  Tool(body, "body(shown, name)", "What SolidCraft says of one body."),
  Tool(steps, "steps(shown)", "The design's steps in order: each has its id, name and type."),
  Tool(sketches, "sketches(shown)", "The design's sketches."),
  Tool(parameters, "parameters(shown)", "The design's parameters: each has its name, its expression and its value."),
  Tool(selected, "selected(shown)", "What the user has selected in the editor: each thing's kind, what it's of, and a point on it."),
  Tool(set!, "set!(shown, name, expression)", "Give a parameter another expression, like set!(shown, \"altitude\", \"1200 km\"). The design is made again with it."),
  Tool(commands, "commands(shown, about=\"\")", "SolidCraft's commands, each as `id: what it does`. With a word, only the commands that have it. There are hundreds, so give a word."),
  Tool(command, "command(shown, id)", "What one command does and each thing that it takes."),
  Tool(run!, "run!(shown, id; name=value, …)", "Run a command of SolidCraft in the editor, like run!(shown, \"solid.fillet\"; edges=[[30, 22.5, 6]], radius=\"2 mm\"), and give its answer. A command that fails is an error with SolidCraft's words."),
  Tool(script!, "script!(shown, source; dry_run=false)", "Run one TypeScript program in SolidCraft that builds or changes the design: SolidCraft's code mode. Each command is a function that takes one object, like solid.box({length: 80, width: 50, height: 6}), and a second argument like {expect: {bodies: 1, volume_mm3: 24000}} checks the design after that step. The program has its own sums, loops and check(ok, \"what\"). It stops at the first wrong step, and SolidCraft takes back every step of it. Gives SolidCraft's answer when the window shows the new design: value (the last expression), output (console.log) and steps (each step's line, command and what it changed). With dry_run=true, SolidCraft takes the steps back after it measures them. ⌘Z takes back all of a program at once."),
  Tool(script_types, "script_types(shown, ids...)", "The TypeScript types of the commands that a program calls, like script_types(shown, \"solid.box\", \"sketch.rectangle\"): each thing that a command takes, with its type and notes, and what it gives back."),
  Tool(undo!, "undo!(shown)", "Take back the last change."),
  Tool(redo!, "redo!(shown)", "Do again the change that was taken back."),
  Tool(save!, "save!(shown)", "Write the design to its file. Only when the user asks."),
  Tool(see!, "see!(shown, side)", "Turn the design to be seen from \"front\", \"top\", \"right\" or \"home\", for the next look()."),
  Tool(style!, "style!(shown, style)", "Switch the viewport's visual style: \"shaded_edges\" (Shaded with edges), \"shaded\", \"wireframe\", \"shaded_hidden\" (Shaded with hidden edges), or \"translucent\"."),
  Tool(reference, "reference(shown, file=\"reference.md\")", "SolidCraft's own long guides: reference(shown) to its commands, reference(shown, \"code-mode.md\") to the programs of script!, reference(shown, \"SKILL.md\") to the way to work. Give one a name, and read parts of it.")]

"How many of something, in words: 1 body, 3 bodies"
count_words(n, one, many) = "$n $(n == 1 ? one : many)"

"What's selected in `v`, in words"
picked_words(v::DesignView) = begin
  isempty(v.picked) && return "Nothing is selected in it."
  things = String[p.kind in (:face, :edge) ? "$(p.kind == :face ? "a face" : "an edge") of the body \"$(p.of)\" at $(round.(collect(p.at), digits=2))" :
                  "the $(p.kind) \"$(p.of)\"" for p in v.picked]
  "Selected in it: " * join(things, ", ") * "."
end

Offer.status(v::DesignView) = on_main() do
  m = v.model
  m === nothing && return "The window shows a SolidCraft design, which isn't open yet."
  isempty(m.problem) || return "The window shows a SolidCraft design that Ladder couldn't open: $(m.problem)"
  lines = String["The window shows a SolidCraft design with " * join([count_words(length(Designs.bodies(m)), "body", "bodies"),
                   count_words(length(Designs.timeline(m)), "step", "steps"), count_words(length(Designs.sketch_list(m)), "sketch", "sketches"),
                   count_words(length(Views.every_param(v)), "parameter", "parameters")], ", ", " and ") * ".", picked_words(v)]
  open = Designs.editing(m)
  open === nothing || push!(lines, "The sketch of step $open is open for editing.")
  v.form === nothing || push!(lines, "The form of the command $(v.form.spec.command) is open.")
  Designs.edited(m) && push!(lines, "The design has changes that aren't in its file.")
  isempty(m.said) || push!(lines, "SolidCraft said of the last change: $(m.said)")
  join(lines, "\n")
end
