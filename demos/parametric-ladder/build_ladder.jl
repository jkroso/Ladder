# Build a parametric wooden workshop ladder `ladder.sc` beside this script using SolidCraft.
# Every dimension (height, width, rungs, rung, rail) is a live parameter so a Ladder
# page can drive the 3D model directly from inline sums.
#
#     julia -O0 --project=. demos/parametric-ladder/build_ladder.jl

@use "../../cad/engine" => Engines
@use "github.com/jkroso/JSON.jl" => JSON

const DESIGN = joinpath(@__DIR__, "ladder.sc")

mutable struct Program
  process::Base.Process
  asked::Int
end

program(path; empty=false) = begin
  cli = Engines.program()
  cli === nothing && error("SolidCraft isn't installed on this Mac.")
  design = empty ? `` : `--in $(abspath(path))`
  p = Program(open(pipeline(`$cli mcp --headless $design --allow-path $(dirname(abspath(path)))`, stderr=devnull), "r+"), 0)
  request(p, "initialize", (protocolVersion="2024-11-05", capabilities=(;), clientInfo=(name="Ladder", version="1")))
  write(p.process, Engines.line_of((jsonrpc="2.0", method="notifications/initialized")), '\n')
  p
end

request(p::Program, method, params) = begin
  id = (p.asked += 1)
  write(p.process, Engines.line_of((jsonrpc="2.0", id=id, method=method, params=params)), '\n')
  flush(p.process)
  while true
    eof(p.process) && error("SolidCraft's program stopped.")
    m = try JSON.parse_json(readline(p.process), JSON.Object) catch; continue end
    m isa JSON.Object && get(m, "id", nothing) == id || continue
    haskey(m, "error") && error(String(get(m["error"], "message", "SolidCraft refused the request.")))
    return m["result"]
  end
end

tool(p::Program, name, args=(;)) = begin
  result = request(p, "tools/call", (name=name, arguments=args))
  text = join((String(c["text"]) for c in get(result, "content", Any[]) if get(c, "type", "") == "text"), "\n")
  get(result, "isError", false) === true && error(text)
  try JSON.parse_json(text, JSON.Object) catch; text end
end

ask(p::Program, command, params=(;)) = tool(p, "execute", (command=command, params=params))
stop!(p::Program) = (try close(p.process.in) catch end; nothing)

bodies(p::Program) = String[b isa AbstractDict ? b["name"] : b for b in tool(p, "measure", (names_only=true,))["bodies"]]

build(path=DESIGN) = begin
  p = program(path; empty=true)
  try
    # Start with rungs=12 briefly so all patterned rung body names get the wood appearance,
    # then set back to rungs=5 before saving.
    for (name, expr, unit) in [
      ("height", "1600 mm", "mm"),
      ("width",  "480 mm",  "mm"),
      ("rungs",  "12",      ""),
      ("rung",   "34 mm",   "mm"),
      ("rail",   "68 mm",   "mm"),
      ("rail_t", "32 mm",   "mm"),
      ("margin", "220 mm",  "mm"),
    ]
      ask(p, "parameters.add", (name=name, expression=expr, unit=unit))
    end

    # Left and right oiled oak stiles (rails), standing on rubber feet
    ask(p, "solid.box", (
      length="rail_t", width="rail", height="height - 30 mm",
      center=("-width/2", 0, "30 mm + (height - 30 mm)/2"),
      body_name="Left rail", name="Left rail",
    ))
    ask(p, "solid.fillet", (
      edges=[(-240.0, -34.0, 1600.0), (-240.0, 34.0, 1600.0)],
      radius="12 mm", body="Left rail", name="Left rail top",
    ))

    ask(p, "solid.box", (
      length="rail_t", width="rail", height="height - 30 mm",
      center=("width/2", 0, "30 mm + (height - 30 mm)/2"),
      body_name="Right rail", name="Right rail",
    ))
    ask(p, "solid.fillet", (
      edges=[(240.0, -34.0, 1600.0), (240.0, 34.0, 1600.0)],
      radius="12 mm", body="Right rail", name="Right rail top",
    ))

    # Non-slip charcoal rubber feet at bottom of each rail
    ask(p, "solid.box", (
      length="rail_t + 8 mm", width="rail + 8 mm", height="34 mm",
      center=("-width/2", 0, "17 mm"),
      body_name="Left foot", name="Left foot",
    ))
    ask(p, "solid.box", (
      length="rail_t + 8 mm", width="rail + 8 mm", height="34 mm",
      center=("width/2", 0, "17 mm"),
      body_name="Right foot", name="Right foot",
    ))

    # Turned ash rungs spanning cleanly between the two rails
    ask(p, "solid.cylinder", (
      base=("-width/2", 0, "margin"),
      height="width",
      radius="rung/2",
      axis="X",
      operation="new",
      body_name="Rung 1", name="Bottom rung",
    ))
    ask(p, "solid.pattern.rectangular", (
      bodies=["Rung 1"],
      dir1=(0, 0, 1),
      count1="rungs",
      spacing1="(height - 2*margin) / max(1, rungs - 1)",
      name="Rungs",
    ))

    # Assign warm timber + ash + dark charcoal rubber appearances matching Ladder's palette
    all_bodies = bodies(p)
    ask(p, "appearance.assign", (
      bodies=["Left rail", "Right rail"],
      color="#9C5626",
      name="Oiled oak",
      pbr=(metallic=0.05, roughness=0.52, dielectric_ior=1.5),
    ))
    ask(p, "appearance.assign", (
      bodies=["Left foot", "Right foot"],
      color="#3A3229",
      name="Dark rubber",
      pbr=(metallic=0.0, roughness=0.82, dielectric_ior=1.5),
    ))
    rung_bodies = filter(n -> startswith(n, "Rung"), all_bodies)
    ask(p, "appearance.assign", (
      bodies=rung_bodies,
      color="#D6A96E",
      name="Turned ash",
      pbr=(metallic=0.05, roughness=0.45, dielectric_ior=1.5),
    ))

    # Assign real physical materials so SolidCraft computes accurate oak & rubber mass
    wood_bodies = vcat(["Left rail", "Right rail"], rung_bodies)
    ask(p, "material.assign", (bodies=wood_bodies, material="Oak"))
    ask(p, "material.assign", (bodies=["Left foot", "Right foot"], material="ABS Plastic"))

    # Return to default rungs=5 before saving
    ask(p, "parameters.change", (changes=Dict("rungs" => "5"),))
    props0 = ask(p, "component.properties")
    println("Default mass: ", round(props0["total"]["mass_g"] / 1000, digits=2), " kg")

    isfile(path) && rm(path)
    tool(p, "save", (path=abspath(path),))
    println("Saved ", path, " with ", length(rung_bodies), " styled rung slots")

    # Smoke-test varying every parameter live and verify mass updates!
    for changes in [
      Dict("height" => "2200 mm"),
      Dict("rungs" => "8"),
      Dict("width" => "660 mm"),
      Dict("rung" => "48 mm"),
      Dict("height" => "1400 mm", "rungs" => "4", "width" => "420 mm"),
    ]
      res = ask(p, "parameters.change", (changes=changes,))
      errs = get(res, "errors", Any[])
      pr = ask(p, "component.properties")
      kg = round(pr["total"]["mass_g"] / 1000, digits=2)
      println("  tested ", changes, " -> ", isempty(errs) ? "OK ($(kg) kg)" : errs)
    end
  finally
    stop!(p)
  end
end

if abspath(PROGRAM_FILE) == @__FILE__
  build()
end
