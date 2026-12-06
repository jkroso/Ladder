# Tests for openscad/agent.jl: Offer hooks (about/tools/status), settle,
# Customizer parameters/set!/reset!, presets/use_preset!/save_preset!,
# surgical apply!, bounds, console, see! camera & inspection flags, export!,
# and Repl sandbox integration.
# Run with `julia -O0 --project=. test/openscad_agent_test.jl`.

@use Test: @test, @testset, @test_throws
@use "../agent/for_agents" => Offer
@use "../agent/repl" => Repls
@use "../openscad/engine" => Engines
@use "../openscad/view" => Scads
@use "../openscad/view" ScadView close!
@use "../openscad/customizer" presets_path
@use "../openscad/agent" => ScadTools
@use "github.com/jkroso/JSON.jl" => JSON

"Create a valid `.3mf` archive with a closed manifold box of size `(w, d, h)` mm."
function make_box_3mf(out_path::AbstractString; w::Float64=40.0, d::Float64=20.0, h::Float64=30.0)
  stage = mktempdir()
  try
    mkpath(joinpath(stage, "3D"))
    xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
      <resources>
        <basematerials id="1">
          <base name="Yellow" displaycolor="#F9D72C"/>
        </basematerials>
        <object id="2" name="Box" type="model" pid="1" pindex="0">
          <mesh>
            <vertices>
              <vertex x="0" y="0" z="0"/>
              <vertex x="$w" y="0" z="0"/>
              <vertex x="$w" y="$d" z="0"/>
              <vertex x="0" y="$d" z="0"/>
              <vertex x="0" y="0" z="$h"/>
              <vertex x="$w" y="0" z="$h"/>
              <vertex x="$w" y="$d" z="$h"/>
              <vertex x="0" y="$d" z="$h"/>
            </vertices>
            <triangles>
              <triangle v1="0" v2="2" v3="1"/>
              <triangle v1="0" v2="3" v3="2"/>
              <triangle v1="4" v2="5" v3="6"/>
              <triangle v1="4" v2="6" v3="7"/>
              <triangle v1="0" v2="1" v3="5"/>
              <triangle v1="0" v2="5" v3="4"/>
              <triangle v1="1" v2="2" v3="6"/>
              <triangle v1="1" v2="6" v3="5"/>
              <triangle v1="2" v2="3" v3="7"/>
              <triangle v1="2" v2="7" v3="6"/>
              <triangle v1="3" v2="0" v3="4"/>
              <triangle v1="3" v2="4" v3="7"/>
            </triangles>
          </mesh>
        </object>
      </resources>
      <build>
        <item objectid="2"/>
      </build>
    </model>
    """
    write(joinpath(stage, "3D", "3dmodel.model"), xml)
    cd(() -> run(pipeline(`zip -q $out_path 3D/3dmodel.model`, stdout=devnull, stderr=devnull)), stage)
  finally
    rm(stage; force=true, recursive=true)
  end
  out_path
end

"Write an executable mock `openscad` CLI script into `bin_dir/openscad`."
function write_mock_openscad(bin_dir::AbstractString, fix40::AbstractString, fix80::AbstractString,
                             fix90::AbstractString, log_file::AbstractString)
  path = joinpath(bin_dir, "openscad")
  script = """
  #!/bin/sh
  set -u
  LOG_FILE="$log_file"
  for a in "\$@"; do
    if [ "\$a" = "--help" ]; then
      echo "Usage: openscad [options] file.scad"
      echo "  --backend arg  3D rendering backend to use: 'CGAL' or 'Manifold'"
      exit 0
    fi
  done

  printf 'ARGS=%s\\n' "\$*" >> "\$LOG_FILE"

  out=""
  fmt=""
  deps=""
  defs=""
  src=""
  while [ \$# -gt 0 ]; do
    case "\$1" in
      -o) out="\$2"; shift 2 ;;
      --export-format) fmt="\$2"; shift 2 ;;
      -d) deps="\$2"; shift 2 ;;
      --backend) shift 2 ;;
      -D) defs="\$defs \$2"; shift 2 ;;
      *) src="\$1"; shift ;;
    esac
  done

  if [ ! -f "\$src" ]; then
    echo "ERROR: Can't open input file '\$src'" >&2
    exit 1
  fi

  if grep -q '// ECHO' "\$src"; then
    echo 'ECHO: "width=", 40' >&2
  fi
  if grep -q '// WARN' "\$src"; then
    echo "WARNING: Deprecated call in file \$src, line 7" >&2
  fi
  if grep -q '// FAIL' "\$src"; then
    echo "ERROR: Syntax error in file \$src, line 11: unexpected token" >&2
    exit 1
  fi
  if grep -q '// 2D_ONLY' "\$src" && [ "\$fmt" != "svg" ] && [ "\$fmt" != "dxf" ]; then
    echo "ERROR: Current top level object is not a 3D object." >&2
    exit 1
  fi

  if [ -n "\$deps" ]; then
    printf '%s: %s\\n' "\$out" "\$src" > "\$deps"
  fi

  case "\$fmt" in
    3mf)
      if printf '%s' "\$defs" | grep -q 'width=90'; then
        cp "$fix90" "\$out"
      elif printf '%s' "\$defs" | grep -q 'width=80'; then
        cp "$fix80" "\$out"
      elif grep -q '^width = 90;' "\$src"; then
        cp "$fix90" "\$out"
      elif grep -q '^width = 80;' "\$src"; then
        cp "$fix80" "\$out"
      else
        cp "$fix40" "\$out"
      fi
      ;;
    svg)
      cat > "\$out" <<'SVG'
  <svg xmlns="http://www.w3.org/2000/svg" width="100" height="50" viewBox="0 0 100 50">
    <rect x="0" y="0" width="100" height="50" fill="#f9d72c"/>
  </svg>
  SVG
      ;;
    *)
      printf 'solid mock %s\\nendsolid mock\\n' "\$defs" > "\$out"
      ;;
  esac
  exit 0
  """
  write(path, script)
  chmod(path, 0o755)
  path
end

const OLD_PLACE = Engines.PLACE[]
const OLD_FOLDER = Engines.FOLDER[]

const TMP_ROOT = mktempdir()
const BIN_DIR = joinpath(TMP_ROOT, "bin")
const CACHE_DIR = joinpath(TMP_ROOT, "cache")
const WORK_DIR = joinpath(TMP_ROOT, "work")
const LOG_FILE = joinpath(TMP_ROOT, "openscad.log")

mkpath(BIN_DIR)
mkpath(CACHE_DIR)
mkpath(WORK_DIR)

const FIX_40 = make_box_3mf(joinpath(TMP_ROOT, "box40.3mf"); w=40.0, d=20.0, h=30.0)
const FIX_80 = make_box_3mf(joinpath(TMP_ROOT, "box80.3mf"); w=80.0, d=20.0, h=30.0)
const FIX_90 = make_box_3mf(joinpath(TMP_ROOT, "box90.3mf"); w=90.0, d=20.0, h=30.0)
write_mock_openscad(BIN_DIR, FIX_40, FIX_80, FIX_90, LOG_FILE)

const SAMPLE_SCAD = """
/* [Dimensions] */
// Overall width in mm
width = 40; // [10:1:120]
// Wall thickness
wall = 2.5; // 0.5
// Include snap lid
lid = false;
// Style choice
style = "round"; // [round:Rounded, square:Square]

// ECHO
// WARN
cube([width, 20, 30]);
"""

try
  Engines.PLACE[] = BIN_DIR
  Engines.FOLDER[] = CACHE_DIR
  Engines.clear_cache!()

  scad_file = joinpath(WORK_DIR, "enclosure.scad")
  write(scad_file, SAMPLE_SCAD)
  v = ScadView(path=scad_file)

  @testset "Offer protocol: about, tools, status" begin
    about_txt = Offer.about(v)
    @test about_txt isa String
    @test occursin("enclosure.scad", about_txt)
    @test occursin("apply!", about_txt)
    @test occursin("see!", about_txt)
    @test occursin("export!", about_txt)

    tools = Offer.tools(v)
    @test length(tools) == 11
    tool_names = Set(nameof(t.f) for t in tools)
    expected = Set((:parameters, :set!, :reset!, :presets, :use_preset!,
                    :save_preset!, :apply!, :bounds, :console, :see!, :export!))
    @test tool_names == expected
    @test all(t -> !isempty(t.use) && !isempty(t.does), tools)

    pre_status = Offer.status(v)
    @test occursin("enclosure.scad", pre_status)

    guide_txt = Offer.guide(v)
    @test occursin("parameters(shown)", guide_txt)
    @test occursin("export!(shown", guide_txt)
  end

  @testset "parameters returns plain JSON objects" begin
    ps = ScadTools.parameters(v)
    @test ps isa Vector{JSON.Object}
    @test length(ps) == 4
    w = only(filter(p -> p["name"] == "width", ps))
    @test w["section"] == "Dimensions"
    @test w["kind"] == "slider"
    @test w["value_type"] == "int"
    @test w["default"] == 40
    @test w["value"] == 40
    @test w["modified"] == false
    @test w["min"] == 10.0
    @test w["max"] == 120.0
    @test w["step"] == 1.0
    @test w["description"] == "Overall width in mm"
    @test w["line"] > 0
    @test w["options"] isa Vector

    st = only(filter(p -> p["name"] == "style", ps))
    @test st["kind"] == "dropdown"
    @test length(st["options"]) == 2
    @test st["options"][1]["value"] == "round"
    @test st["options"][1]["label"] == "Rounded"

    # Mutating returned JSON does not leak into ScadView internals
    w["value"] = 999
    @test only(filter(p -> p["name"] == "width", ScadTools.parameters(v)))["value"] == 40
  end

  @testset "bounds and console" begin
    b = ScadTools.bounds(v)
    @test b isa JSON.Object
    @test b["size_mm"] == [40.0, 20.0, 30.0]
    @test b["min_mm"] == [0.0, 0.0, 0.0]
    @test b["max_mm"] == [40.0, 20.0, 30.0]
    @test b["triangles"] == 12
    @test isapprox(b["volume_cm3"], 24.0; atol=1e-4)
    @test b["manifold"] == true
    @test b["boundary_edges"] == 0
    @test b["nonmanifold_edges"] == 0
    @test b["is2d"] == false
    @test b["backend"] == "Manifold"
    @test b["duration_s"] >= 0.0
    @test b["problem"] == ""

    msgs = ScadTools.console(v)
    @test msgs isa Vector{JSON.Object}
    @test length(msgs) == 2
    @test msgs[1]["kind"] == "echo"
    @test occursin("width=", msgs[1]["text"])
    @test msgs[2]["kind"] == "warning"
    @test msgs[2]["line"] == 7
    @test occursin("Deprecated", msgs[2]["text"])

    status_txt = Offer.status(v)
    @test occursin("enclosure.scad", status_txt)
    @test occursin("40.0×20.0×30.0 mm", status_txt)
    @test occursin("12 triangles", status_txt)
    @test occursin("manifold", status_txt)
    @test occursin("1 warning", status_txt)
  end

  @testset "set! and reset!" begin
    res1 = ScadTools.set!(v, "width", 80)
    @test res1 isa JSON.Object
    @test res1["overrides"]["width"] == 80
    @test res1["bounds"]["size_mm"] == [80.0, 20.0, 30.0]
    @test res1["problem"] == ""
    @test isempty(res1["errors"])
    w = only(filter(p -> p["name"] == "width", res1["parameters"]))
    @test w["value"] == 80
    @test w["modified"] == true

    @test occursin("1 modified", Offer.status(v))

    res2 = ScadTools.set!(v, Dict("width" => 90, "lid" => true))
    @test res2["overrides"]["width"] == 90
    @test res2["overrides"]["lid"] == true
    @test res2["bounds"]["size_mm"] == [90.0, 20.0, 30.0]
    @test occursin("2 modified", Offer.status(v))

    st_one = ScadTools.reset!(v, "width")
    @test st_one isa String
    @test ScadTools.bounds(v)["size_mm"] == [40.0, 20.0, 30.0]
    @test only(filter(p -> p["name"] == "lid", ScadTools.parameters(v)))["value"] == true
    @test occursin("1 modified", st_one)

    st_all = ScadTools.reset!(v)
    @test st_all isa String
    @test only(filter(p -> p["name"] == "lid", ScadTools.parameters(v)))["value"] == false
    @test !occursin("modified", st_all)

    ScadTools.set!(v, Dict("width" => 80, "lid" => true))
    st_nil = ScadTools.reset!(v, nothing)
    @test st_nil isa String
    @test isempty(v.overrides)
    @test ScadTools.bounds(v)["size_mm"] == [40.0, 20.0, 30.0]
    @test !occursin("modified", st_nil)
  end

  @testset "presets, save_preset!, use_preset!" begin
    p0 = ScadTools.presets(v)
    @test p0["active"] == ""
    @test isempty(p0["names"])
    @test isempty(p0["sets"])

    ScadTools.set!(v, Dict("width" => 80, "lid" => true))
    p1 = ScadTools.save_preset!(v, "Wide")
    @test p1["active"] == "Wide"
    @test p1["names"] == ["Wide"]
    @test p1["sets"]["Wide"]["width"] == 80
    @test p1["sets"]["Wide"]["lid"] == true
    @test isfile(presets_path(scad_file))
    @test occursin("preset \"Wide\"", Offer.status(v))

    b_def = ScadTools.use_preset!(v, "")
    @test b_def["size_mm"] == [40.0, 20.0, 30.0]
    @test ScadTools.presets(v)["active"] == ""

    b_wide = ScadTools.use_preset!(v, "Wide")
    @test b_wide["size_mm"] == [80.0, 20.0, 30.0]
    @test ScadTools.presets(v)["active"] == "Wide"
    @test only(filter(p -> p["name"] == "lid", ScadTools.parameters(v)))["value"] == true

    @test_throws Exception ScadTools.use_preset!(v, "DoesNotExist")
    @test_throws Exception ScadTools.save_preset!(v, "   ")
  end

  @testset "apply! surgically writes overrides to .scad file" begin
    ScadTools.set!(v, Dict("width" => 90, "lid" => true))
    applied = ScadTools.apply!(v)
    @test applied["path"] == scad_file
    @test applied["saved"] == true

    disk = read(scad_file, String)
    @test occursin("width = 90; // [10:1:120]", disk)
    @test occursin("lid = true;", disk)
    @test occursin("// Overall width in mm", disk)
    @test isempty(v.overrides)
    @test ScadTools.bounds(v)["size_mm"] == [90.0, 20.0, 30.0]
  end

  @testset "see! updates camera, inspection flags, and section cut" begin
    st = ScadTools.see!(v, "front"; ortho=true, xray=true, wireframe=false, edges=false, grid=false, cut=("z", 0.4))
    @test st isa JSON.Object
    @test st["side"] == "front"
    @test st["ortho"] == true
    @test st["xray"] == true
    @test st["wireframe"] == false
    @test st["edges"] == false
    @test st["grid"] == false
    @test st["cut"]["axis"] == "z"
    @test st["cut"]["pos"] == 0.4
    @test v.ortho == true
    @test v.xray == true
    @test v.show_edges == false
    @test v.show_grid == false
    @test v.cut_axis == :z
    @test v.cut_pos == 0.4
    @test v.eye.turn == -90.0
    @test v.eye.tilt == 0.0

    # Omitting cut keeps existing cut; passing cut="none" or cut=nothing disables it
    st_top = ScadTools.see!(v, "top")
    @test st_top["side"] == "top"
    @test st_top["cut"]["axis"] == "z"
    @test v.eye.tilt == 90.0

    st_off1 = ScadTools.see!(v, "iso"; cut="none")
    @test st_off1["cut"] === nothing
    @test v.cut_axis == :none

    ScadTools.see!(v, "right"; cut=(:x, 0.25))
    @test v.cut_axis == :x
    @test v.cut_pos == 0.25

    st_off2 = ScadTools.see!(v, "back"; cut=nothing)
    @test st_off2["cut"] === nothing
    @test v.cut_axis == :none

    @test_throws ArgumentError ScadTools.see!(v, "diagonal")

    eye_before = v.eye
    ortho_before = v.ortho
    xray_before = v.xray
    @test_throws ArgumentError ScadTools.see!(v, "front"; ortho=!ortho_before, xray=!xray_before, cut=("w", 0.5))
    @test v.eye == eye_before
    @test v.ortho == ortho_before
    @test v.xray == xray_before
    @test_throws ArgumentError ScadTools.see!(v, "top"; ortho=!ortho_before, xray=!xray_before, cut=("z", NaN))
    @test v.eye == eye_before
    @test v.ortho == ortho_before
    @test v.xray == xray_before
  end

  @testset "export! exports STL with active overrides" begin
    ScadTools.set!(v, "width", 80)
    out_stl = joinpath(WORK_DIR, "enclosure_wide.stl")
    ex = ScadTools.export!(v, out_stl)
    @test ex isa JSON.Object
    @test ex["ok"] == true
    @test ex["path"] == abspath(out_stl)
    @test ex["problem"] == ""
    @test ex["messages"] isa Vector{JSON.Object}
    @test isfile(out_stl)
    @test occursin("width=80", read(out_stl, String))

    bad_ex = ScadTools.export!(v, joinpath(WORK_DIR, "bad.xyz"))
    @test bad_ex["ok"] == false
    @test !isempty(bad_ex["problem"])

    out_fmt = joinpath(WORK_DIR, "enclosure_fmt.out")
    ex_fmt = ScadTools.export!(v, out_fmt; format="stl")
    @test ex_fmt["ok"] == true
    @test isfile(out_fmt)

    out_sym_stl = joinpath(WORK_DIR, "enclosure_sym_stl.out")
    @test ScadTools.export!(v, out_sym_stl; format=:STL)["ok"] == true
    @test isfile(out_sym_stl)

    out_sym_3mf = joinpath(WORK_DIR, "enclosure_sym_3mf.out")
    @test ScadTools.export!(v, out_sym_3mf; format=Symbol("3MF"))["ok"] == true
    @test isfile(out_sym_3mf)

    @test_throws ArgumentError ScadTools.export!(v, joinpath(WORK_DIR, "bad_fmt.stl"); format="xyz")
    @test_throws ArgumentError ScadTools.export!(v, joinpath(WORK_DIR, "bad_fmt.stl"); format=:xyz)
    @test_throws ArgumentError ScadTools.export!(v, joinpath(WORK_DIR, "bad_fmt.stl"); format=123)
  end

  @testset "compile errors, readonly guards, and default see!" begin
    verr = ScadView(code="// FAIL\ncube(10);\n", in_page=true)
    berr = ScadTools.bounds(verr)
    @test !isempty(berr["problem"])
    cerr = ScadTools.console(verr)
    @test any(m -> m["kind"] == "error" && m["line"] == 11, cerr)
    @test occursin("Compile error", Offer.status(verr))
    @test occursin("1 error", Offer.status(verr))
    close!(verr)

    vro = ScadView(path=scad_file, readonly=true)
    @test_throws Exception ScadTools.set!(vro, "width", 50)
    @test_throws Exception ScadTools.set!(vro, Dict("width" => 50))
    @test_throws Exception ScadTools.reset!(vro)
    @test_throws Exception ScadTools.reset!(vro, "width")
    @test_throws Exception ScadTools.save_preset!(vro, "Locked")
    @test_throws Exception ScadTools.apply!(vro)
    st_iso = ScadTools.see!(vro)
    @test st_iso["side"] == "iso"
    close!(vro)
  end

  @testset "2D model, inline block, and Repl sandbox integration" begin
    v2d = ScadView(code="// 2D_ONLY\nsquare([30, 15]);\n", in_page=true)
    @test occursin("inline OpenSCAD block", Offer.about(v2d))
    b2d = ScadTools.bounds(v2d)
    @test b2d["is2d"] == true
    @test b2d["problem"] == ""
    @test occursin("2D model", Offer.status(v2d))
    close!(v2d)

    r = Repls.Repl("Test", WORK_DIR; shown=() -> v, look=() -> "/tmp/shot.png", ask=(action, code) -> false)
    out1, failed1 = Repls.run_code(r, "bounds(shown)[\"size_mm\"]")
    @test !failed1
    @test occursin("80.0", out1)

    out2, failed2 = Repls.run_code(r, "length(parameters(shown))")
    @test !failed2
    @test out2 == "4"

    out_repl_stl = joinpath(WORK_DIR, "via_repl.stl")
    out3, failed3 = Repls.run_code(r, "export!(shown, $(repr(out_repl_stl)))[\"ok\"]")
    @test !failed3
    @test out3 == "true"
    @test isfile(out_repl_stl)
  end

  close!(v)
finally
  Engines.clear_cache!()
  Engines.PLACE[] = OLD_PLACE
  Engines.FOLDER[] = OLD_FOLDER
  rm(TMP_ROOT; force=true, recursive=true)
end
