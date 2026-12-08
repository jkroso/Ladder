# Build the parametric Mk4 Drone Gimbal Yoke `gimbal-yoke.sc` using SolidCraft.
# Every key structural dimension (`span`, `arm_height`, `wall`, `gusset`, `bore`) is a
# live parameter so `review.md` can drive the 3D CAD model straight from its inline sums.
#
#     julia --project=. demos/usage-examples/build_gimbal.jl

@use "../../cad/engine" => Engines
@use "github.com/jkroso/JSON.jl" => JSON

const DESIGN = normpath(joinpath(@__DIR__, "..", "..", "pages", "usage examples", "drone-gimbal", "gimbal-yoke.sc"))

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
  mkpath(dirname(path))
  p = program(path; empty=true)
  try
    for (name, expr, unit) in [
      ("span",       "118 mm", "mm"),
      ("arm_height", "64 mm",  "mm"),
      ("wall",       "8 mm",   "mm"),
      ("depth",      "34 mm",  "mm"),
      ("gusset",     "12 mm",  "mm"),
      ("bore",       "24 mm",  "mm"),
    ]
      ask(p, "parameters.add", (name=name, expression=expr, unit=unit))
    end

    # 1. Main horizontal yoke crossbar (Z in [0, wall])
    ask(p, "solid.box", (
      length="span", width="depth", height="wall",
      center=(0, 0, "wall/2"),
      body_name="Yoke", name="Crossbar",
    ))

    # 2. Central yaw motor boss (above crossbar)
    ask(p, "solid.cylinder", (
      base=(0, 0, "wall"),
      height="14 mm",
      radius="17 mm",
      axis="Z",
      operation="join", targets=["Yoke"], name="Yaw boss",
    ))

    # 3. Top vibration-damper mounting plate
    ask(p, "solid.box", (
      length="58 mm", width="46 mm", height="5 mm",
      center=(0, 0, "wall + 14 mm + 2.5 mm"),
      operation="join", targets=["Yoke"], name="Damper plate",
    ))

    # 4. Left & right vertical fork arms
    ask(p, "solid.box", (
      length="wall", width="depth", height="arm_height",
      center=("-span/2 + wall/2", 0, "-arm_height/2"),
      operation="join", targets=["Yoke"], name="Left arm",
    ))
    ask(p, "solid.box", (
      length="wall", width="depth", height="arm_height",
      center=("span/2 - wall/2", 0, "-arm_height/2"),
      operation="join", targets=["Yoke"], name="Right arm",
    ))

    # 5. Rounded lower pitch bearing housings at the bottom of each fork arm
    ask(p, "solid.cylinder", (
      base=("-span/2", 0, "-arm_height"),
      height="wall",
      radius="depth/2",
      axis="X",
      operation="join", targets=["Yoke"], name="Left housing",
    ))
    ask(p, "solid.cylinder", (
      base=("span/2 - wall", 0, "-arm_height"),
      height="wall",
      radius="depth/2",
      axis="X",
      operation="join", targets=["Yoke"], name="Right housing",
    ))

    # 6. Parametric inner corner gusset fillets (the Rev C FEA reinforcement!)
    ask(p, "solid.fillet", (
      edges=[(-51.0, 0.0, 0.0), (51.0, 0.0, 0.0)],
      radius="gusset",
      body="Yoke", name="Corner gussets",
    ))

    # 7. Outer top shoulder fillets for smooth CNC toolpath
    ask(p, "solid.fillet", (
      edges=[(-59.0, 0.0, 8.0), (59.0, 0.0, 8.0)],
      radius="5 mm",
      body="Yoke", name="Shoulder fillets",
    ))

    # 8. Precision pitch bearing bores (24.00 +-0.015 mm) through both arms
    ask(p, "solid.cylinder", (
      base=("-span/2 - 1 mm", 0, "-arm_height"),
      height="wall + 2 mm",
      radius="bore/2",
      axis="X",
      operation="cut", targets=["Yoke"], name="Left bearing bore",
    ))
    ask(p, "solid.cylinder", (
      base=("span/2 - wall - 1 mm", 0, "-arm_height"),
      height="wall + 2 mm",
      radius="bore/2",
      axis="X",
      operation="cut", targets=["Yoke"], name="Right bearing bore",
    ))

    # 9. Central slip-ring wire pass-through bore along Z
    ask(p, "solid.cylinder", (
      base=(0, 0, "-1 mm"),
      height="wall + 21 mm",
      radius="6 mm",
      axis="Z",
      operation="cut", targets=["Yoke"], name="Slip-ring bore",
    ))

    # 10. Four M4 vibration-damper mounting holes in top plate
    for (idx, (dx, dy)) in enumerate([(-22, -16), (22, -16), (-22, 16), (22, 16)])
      ask(p, "solid.cylinder", (
        base=("$dx mm", "$dy mm", "wall + 13 mm"),
        height="7 mm",
        radius="2.2 mm",
        axis="Z",
        operation="cut", targets=["Yoke"], name="Damper hole $idx",
      ))
    end

    # 11. Anodised 7075-T6 aerospace slate finish
    ask(p, "appearance.assign", (
      bodies=["Yoke"],
      color="#4A6B8A",
      name="7075-T6 Anodised",
      pbr=(metallic=0.76, roughness=0.30, dielectric_ior=1.5),
    ))

    isfile(path) && rm(path)
    tool(p, "save", (path=abspath(path),))
    println("Saved ", path, " (", filesize(path), " bytes)")

    # Smoke-test dragging every exposed parameter!
    for changes in [
      Dict("span" => "136 mm"),
      Dict("arm_height" => "76 mm"),
      Dict("wall" => "10 mm"),
      Dict("gusset" => "18 mm"),
      Dict("gusset" => "6 mm"),
      Dict("bore" => "20 mm"),
      Dict("bore" => "28 mm"),
      Dict("span" => "118 mm", "arm_height" => "64 mm", "wall" => "8 mm", "gusset" => "12 mm", "bore" => "24 mm"),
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
