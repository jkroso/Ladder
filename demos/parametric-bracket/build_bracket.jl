# Build the parametric shelf bracket `bracket.sc` beside this script using SolidCraft.
# Every dimension (width, height, depth, thick, hole, holes) is a live parameter so a
# Ladder page can drive the 3D part directly from its inline sums or sheet.
#
#     julia --project=. demos/parametric-bracket/build_bracket.jl

@use "../../cad/engine" => Engines
@use "github.com/jkroso/JSON.jl" => JSON

const DESIGN = joinpath(@__DIR__, "bracket.sc")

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

build(path=DESIGN) = begin
  p = program(path; empty=true)
  try
    for (name, expr, unit) in [
      ("width",  "120 mm", "mm"),
      ("height", "80 mm",  "mm"),
      ("depth",  "70 mm",  "mm"),
      ("thick",  "6 mm",   "mm"),
      ("hole",   "8 mm",   "mm"),
      ("holes",  "3",      ""),
    ]
      ask(p, "parameters.add", (name=name, expression=expr, unit=unit))
    end

    # Horizontal shelf flange (centered on X, Y in [0, depth], Z in [0, thick])
    ask(p, "solid.box", (
      length="width", width="depth", height="thick",
      center=(0, "depth/2", "thick/2"),
      body_name="Bracket", name="Base plate",
    ))

    # Vertical wall flange (centered on X, Y in [0, thick], Z in [thick, height])
    ask(p, "solid.box", (
      length="width", width="thick", height="height - thick",
      center=(0, "thick/2", "thick + (height - thick)/2"),
      operation="join", targets=["Bracket"], name="Wall plate",
    ))

    # Inside bend fillet along the crease at Y = thick, Z = thick
    ask(p, "solid.fillet", (
      edges=[(0.0, 6.0, 6.0)],
      radius="min(thick, 8 mm)",
      body="Bracket", name="Inner fillet",
    ))

    # Outer corners rounded cleanly
    ask(p, "solid.fillet", (
      edges=[(-60.0, 70.0, 3.0), (60.0, 70.0, 3.0), (-60.0, 3.0, 80.0), (60.0, 3.0, 80.0)],
      radius="8 mm",
      body="Bracket", name="Corner fillets",
    ))

    # Bolt holes in the horizontal shelf plate, evenly spaced across `width`
    ask(p, "solid.cylinder", (
      base=("-width/2 + width/(2*holes)", "(depth + thick)/2", "-1 mm"),
      height="thick + 2 mm",
      radius="hole/2",
      axis="Z",
      operation="cut", targets=["Bracket"], name="Base hole",
    ))
    ask(p, "solid.pattern.rectangular", (
      features=["Base hole"],
      dir1=(1, 0, 0),
      count1="holes",
      spacing1="width/holes",
      name="Base holes",
    ))

    # Bolt holes in the vertical wall plate, evenly spaced across `width`
    ask(p, "solid.cylinder", (
      base=("-width/2 + width/(2*holes)", "-1 mm", "(height + thick)/2"),
      height="thick + 2 mm",
      radius="hole/2",
      axis="Y",
      operation="cut", targets=["Bracket"], name="Wall hole",
    ))
    ask(p, "solid.pattern.rectangular", (
      features=["Wall hole"],
      dir1=(1, 0, 0),
      count1="holes",
      spacing1="width/holes",
      name="Wall holes",
    ))

    # Clean brushed blue-steel / anodised aluminium look
    ask(p, "appearance.assign", (
      bodies=["Bracket"],
      color="#4F7FB5",
      name="Anodised aluminium",
      pbr=(metallic=0.72, roughness=0.32, dielectric_ior=1.5),
    ))

    isfile(path) && rm(path)
    tool(p, "save", (path=abspath(path),))
    println("Saved ", path)

    # Smoke-test varying every parameter live!
    for changes in [
      Dict("width" => "180 mm"),
      Dict("height" => "110 mm"),
      Dict("thick" => "10 mm"),
      Dict("hole" => "12 mm"),
      Dict("holes" => "5"),
      Dict("width" => "80 mm", "holes" => "2", "height" => "50 mm", "thick" => "5 mm", "hole" => "6 mm"),
    ]
      res = ask(p, "parameters.change", (changes=changes,))
      errs = get(res, "errors", Any[])
      println("  tested ", changes, " -> ", isempty(errs) ? "OK" : errs)
    end
  finally
    stop!(p)
  end
end

if abspath(PROGRAM_FILE) == @__FILE__
  build()
end
