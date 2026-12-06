# Tests for openscad/view.jl: ScadView state, Customizer overrides, undo/redo,
# presets, surgical .scad save, camera & section cuts, async 3D/2D tick!,
# file/dependency change detection, export, snapshot, close!, and UI describe.
# Run with `julia -O0 --project=. test/openscad_view_test.jl`.

@use Test: @test, @testset, @test_throws
@use "../openscad/engine" => Engines
@use "../openscad/customizer" ScadParam ScadPresets load_presets presets_path
@use "../openscad/mesh" ScadMesh ScadStats
@use "../openscad/view" => Views
@use "../openscad/view" ScadView ScadCanvas RIBBON_ROW load! close! tick! edited set_override! set_overrides! reset_param! reset_all! undo! redo! save! apply_to_scad! select_preset! save_preset! delete_preset! set_camera! fit_camera! set_cut! refresh_if_changed! effective_overrides export_scad! scad_snapshot file_part corner_room button_line levels_button edge_rounds jump_to_line! choose_export_path
@use "../cad/scene" => Scenes
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove Typed
@use "github.com/jkroso/UI.jl" describe px theme handled MouseScroll Pinch
@use GeometryBasics: Vec2
@use Skia

"Wait until `tick!(v)` finishes compiling (or timeout)."
function wait_compiled!(v::ScadView; timeout::Float64=10.0)
  t0 = time()
  res = tick!(v; debounce=0.0)
  while res.compiling && time() - t0 < timeout
    sleep(0.02)
    res = tick!(v; debounce=0.0)
  end
  res
end

"Create a real valid .3mf archive with a box of size (w, d, h) mm."
function make_box_3mf(out_path::AbstractString; w::Float64=10.0, d::Float64=20.0, h::Float64=30.0)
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
function write_mock_openscad(bin_dir::AbstractString, fixture_3mf::AbstractString, fixture_3mf_alt::AbstractString, log_file::AbstractString)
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

  printf 'PWD=%s ARGS=%s\\n' "\$(pwd)" "\$*" >> "\$LOG_FILE"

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
    echo 'ECHO: "width=", 42' >&2
  fi
  if grep -q '// WARN' "\$src"; then
    echo "WARNING: Ignoring unknown variable 'foo' in file \$src, line 4" >&2
  fi
  if grep -q '// FAIL' "\$src"; then
    echo "ERROR: Syntax problem in file \$src, line 9" >&2
    exit 1
  fi
  if grep -q '// 2D_ONLY' "\$src" && [ "\$fmt" != "svg" ] && [ "\$fmt" != "dxf" ]; then
    echo "ERROR: Current top level object is not a 3D object." >&2
    exit 1
  fi

  inc_deps=""
  inc_list="\$(sed -n 's|^include <\\(.*\\)>|\\1|p' "\$src")"
  if [ -n "\$inc_list" ]; then
    while IFS= read -r inc; do
      [ -z "\$inc" ] && continue
      if [ -f "\$inc" ]; then
        inc_deps="\$inc_deps \$inc"
      elif [ -f "\$(dirname "\$src")/\$inc" ]; then
        inc_deps="\$inc_deps \$(dirname "\$src")/\$inc"
      fi
    done <<EOF
  \$inc_list
  EOF
  fi

  if [ -n "\$deps" ]; then
    printf '%s: %s%s\\n' "\$out" "\$src" "\$inc_deps" > "\$deps"
  fi

  case "\$fmt" in
    3mf)
      if printf '%s' "\$defs" | grep -q 'width=80'; then
        cp "$fixture_3mf_alt" "\$out"
      else
        cp "$fixture_3mf" "\$out"
      fi
      ;;
    svg)
      cat > "\$out" <<'SVG'
  <svg xmlns="http://www.w3.org/2000/svg" width="120" height="60" viewBox="0 0 120 60">
    <rect x="0" y="0" width="120" height="60" fill="#f9d72c" stroke="#222" stroke-width="2"/>
  </svg>
  SVG
      ;;
    png)
      printf '\\211PNG\\r\\n\\032\\nMOCKPNG' > "\$out"
      ;;
    *)
      printf 'solid mock\\nendsolid mock\\n' > "\$out"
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

const FIXTURE_3MF = make_box_3mf(joinpath(TMP_ROOT, "box10x20x30.3mf"); w=10.0, d=20.0, h=30.0)
const FIXTURE_3MF_ALT = make_box_3mf(joinpath(TMP_ROOT, "box80x20x30.3mf"); w=80.0, d=20.0, h=30.0)
write_mock_openscad(BIN_DIR, FIXTURE_3MF, FIXTURE_3MF_ALT, LOG_FILE)

const SAMPLE_SCAD = """
/* [Dimensions] */
// Overall width in mm
width = 40; // [10:1:100]
// Wall thickness
wall = 2.5; // 0.5
// Part shape
shape = "box"; // [box:Box, cyl:Cylinder]
// Add fillet
filleted = true;
// Label text
tag = "demo"; // 16
// Offset vector
offset_v = [1, 2, 3]; // [-10:10]

/* [Hidden] */
secret = 99;

// ECHO
// WARN
cube([width, 20, 30]);
"""

try
  Engines.PLACE[] = BIN_DIR
  Engines.FOLDER[] = CACHE_DIR
  Engines.clear_cache!()

  @testset "ScadView defaults, exports, and extension hooks" begin
    v = ScadView()
    @test v.path == ""
    @test v.code == ""
    @test v.fill == true
    @test v.readonly == false
    @test v.height == 360px
    @test v.ortho == false
    @test v.show_edges == true
    @test v.wireframe == false
    @test v.xray == false
    @test v.show_grid == true
    @test v.cut_axis == :none
    @test v.cut_pos == 0.5
    @test v.sidebar_tab == :params
    @test v.sidebar_open === nothing
    @test RIBBON_ROW == 38px
    @test corner_room(v) == 0px
    @test button_line(v) === nothing
    @test levels_button(v) === nothing
    @test edge_rounds(v) == (0px, 0px, 0px, 0px)
    @test jump_to_line!(v, "a.scad", 1) === nothing
    @test choose_export_path(v, "stl", "part") === nothing
    @test file_part(v, 200px, nothing) !== nothing
  end

  @testset "load! file mode, customizer parsing, presets, and 3D tick!" begin
    scad_path = joinpath(WORK_DIR, "box.scad")
    write(scad_path, SAMPLE_SCAD)
    write(presets_path(scad_path), """
    {
      "fileFormatVersion": "1",
      "parameterSets": {
        "Wide": { "width": 80, "filleted": false }
      }
    }
    """)

    v = ScadView(path=scad_path)
    load!(v)
    @test v.loaded == true
    @test length(v.params) == 6
    @test [p.name for p in v.params] == ["width", "wall", "shape", "filleted", "tag", "offset_v"]
    @test haskey(v.presets.sets, "Wide")
    @test !edited(v)

    res = wait_compiled!(v)
    @test !res.compiling
    @test isempty(res.problem)
    @test !res.is2d
    @test !v.is2d
    @test length(v.meshes) == 1
    @test v.stats.triangles == 12
    @test v.stats.size == (10.0, 20.0, 30.0)
    @test isapprox(v.stats.volume_cm3, 6.0; atol=1e-6)
    @test v.stats.manifold == true
    @test v.fitted == true
    @test v.mesh_version >= 1
    @test any(m -> m.kind == :echo, v.result.messages)
    @test any(m -> m.kind == :warning && m.line == 4, v.result.messages)
    close!(v)
  end

  @testset "load! inline block mode (in_page)" begin
    v = ScadView(code="r = 12; // [5:30]\ncube(r);", cwd=WORK_DIR, in_page=true, fill=false, height=280px)
    load!(v)
    @test v.loaded == true
    @test length(v.params) == 1
    @test v.params[1].name == "r"
    res = wait_compiled!(v)
    @test isempty(res.problem)
    @test length(v.meshes) == 1
    @test v.stats.triangles == 12
    close!(v)
  end

  @testset "effective_overrides merges page_given and user overrides" begin
    v = ScadView(code=SAMPLE_SCAD, cwd=WORK_DIR, in_page=true)
    load!(v)
    v.page_given = Dict{String,Any}("width" => "60", "wall" => 3.0)
    eff = effective_overrides(v)
    @test eff["width"] === 60
    @test eff["wall"] === 3.0

    # User override takes precedence over page_given
    set_override!(v, "width", 75; debounce=0.0)
    eff2 = effective_overrides(v)
    @test eff2["width"] === 75
    @test eff2["wall"] === 3.0

    # User overriding back to default still overrides page_given
    set_override!(v, "width", 40; debounce=0.0)
    eff3 = effective_overrides(v)
    @test eff3["width"] === 40
    close!(v)
  end

  @testset "overrides, edited, reset, undo, redo" begin
    scad_path = joinpath(WORK_DIR, "edits.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    load!(v)
    wait_compiled!(v)

    @test !edited(v)
    set_override!(v, "width", 80; debounce=0.0)
    @test v.overrides["width"] === 80
    @test edited(v)
    @test length(v.undo) == 1
    @test isempty(v.redo)

    res = wait_compiled!(v)
    @test isempty(res.problem)
    @test v.stats.size == (80.0, 20.0, 30.0)

    # Coercion + clamping
    set_override!(v, "width", 999; debounce=0.0)
    @test v.overrides["width"] === 100

    set_overrides!(v, Dict("wall" => 4.5, "filleted" => false); debounce=0.0)
    @test v.overrides["wall"] === 4.5
    @test v.overrides["filleted"] === false

    # Undo & redo
    undo!(v)
    @test !haskey(v.overrides, "wall")
    @test v.overrides["width"] === 100
    @test length(v.redo) == 1

    redo!(v)
    @test v.overrides["wall"] === 4.5
    @test v.overrides["filleted"] === false

    # Reset single param
    reset_param!(v, "wall")
    @test !haskey(v.overrides, "wall")
    @test haskey(v.overrides, "width")

    # Reset all
    reset_all!(v)
    @test isempty(v.overrides)
    @test !edited(v)

    # Readonly prevents edits
    v.readonly = true
    set_override!(v, "width", 55; debounce=0.0)
    @test isempty(v.overrides)
    @test !edited(v)
    close!(v)
  end

  @testset "presets: select_preset!, save_preset!, delete_preset!, and save!" begin
    scad_path = joinpath(WORK_DIR, "presets_test.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    load!(v)
    wait_compiled!(v)

    set_override!(v, "width", 72; debounce=0.0)
    set_override!(v, "shape", "cyl"; debounce=0.0)
    save_preset!(v, "Tall")
    @test v.active_preset == "Tall"
    @test !edited(v)
    @test isfile(presets_path(scad_path))

    # Reload presets from disk to verify persistence
    reloaded = load_presets(scad_path)
    @test "Tall" in reloaded.order
    @test reloaded.sets["Tall"]["width"] == 72
    @test reloaded.sets["Tall"]["shape"] == "cyl"

    # Modifying while preset active marks edited; save! updates preset (not .scad)
    set_override!(v, "width", 85; debounce=0.0)
    @test edited(v)
    before_scad = read(scad_path, String)
    save!(v)
    @test !edited(v)
    @test read(scad_path, String) == before_scad
    @test load_presets(scad_path).sets["Tall"]["width"] == 85

    # Selecting empty preset returns to design defaults
    select_preset!(v, "")
    @test v.active_preset == ""
    @test isempty(v.overrides)
    @test !edited(v)

    # Selecting saved preset restores coerced values
    select_preset!(v, "Tall")
    @test v.active_preset == "Tall"
    @test v.overrides["width"] === 85
    @test v.overrides["shape"] == "cyl"
    @test !edited(v)

    # Delete preset removes from memory and disk
    delete_preset!(v, "Tall")
    @test !haskey(v.presets.sets, "Tall")
    @test v.active_preset == ""
    @test !haskey(load_presets(scad_path).sets, "Tall")
    close!(v)
  end

  @testset "apply_to_scad! and save! on defaults surgically patch .scad" begin
    scad_path = joinpath(WORK_DIR, "patch.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    load!(v)
    wait_compiled!(v)

    set_override!(v, "width", 65; debounce=0.0)
    set_override!(v, "filleted", false; debounce=0.0)
    @test edited(v)
    save!(v)
    @test !edited(v)
    @test isempty(v.overrides)
    @test v.active_preset == ""

    disk = read(scad_path, String)
    @test occursin("width = 65; // [10:1:100]", disk)
    @test occursin("filleted = false;", disk)
    @test occursin("/* [Dimensions] */", disk)
    @test occursin("// Overall width in mm", disk)
    @test v.params[1].default === 65
    @test v.params[4].default === false

    # Direct apply_to_scad! works even when a preset is active
    set_override!(v, "wall", 3.5; debounce=0.0)
    save_preset!(v, "Thick")
    apply_to_scad!(v)
    @test v.active_preset == ""
    @test isempty(v.overrides)
    @test occursin("wall = 3.5; // 0.5", read(scad_path, String))
    close!(v)
  end

  @testset "camera controls and section cut" begin
    scad_path = joinpath(WORK_DIR, "cam.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    load!(v)
    wait_compiled!(v)

    for side in (:iso, :front, :back, :left, :right, :top, :bottom)
      set_camera!(v, side)
      @test v.eye.wide > 0.0
      @test v.eye.distance > 0.0
      @test v.eye.target == (5.0, 10.0, 15.0)
    end

    set_camera!(v, :front; ortho=true)
    @test v.ortho == true
    @test v.eye.wide == 0.0
    @test v.eye.turn == -90.0
    @test v.eye.tilt == 0.0

    set_camera!(v, :top; ortho=false)
    @test v.ortho == false
    @test v.eye.wide > 0.0
    @test v.eye.tilt == 90.0

    @test_throws ArgumentError set_camera!(v, :bogus)

    # Fit camera preserves direction and frames model
    v.eye = Scenes.Eye((999.0, 999.0, 999.0), -35.0, 28.0, 5.0, 32.0)
    fit_camera!(v)
    @test v.eye.target == (5.0, 10.0, 15.0)
    @test v.eye.distance > 20.0

    # Section cut clamping and validation
    set_cut!(v, :z, 0.25)
    @test v.cut_axis == :z
    @test v.cut_pos == 0.25
    set_cut!(v, :x, 1.5)
    @test v.cut_axis == :x
    @test v.cut_pos == 1.0
    set_cut!(v, :y, -0.3)
    @test v.cut_axis == :y
    @test v.cut_pos == 0.0
    set_cut!(v, :none)
    @test v.cut_axis == :none
    @test_throws ArgumentError set_cut!(v, :w)
    close!(v)
  end

  @testset "2D SVG fallback via tick!" begin
    scad_path = joinpath(WORK_DIR, "flat.scad")
    write(scad_path, "// 2D_ONLY\nsquare([120, 60]);\n")
    v = ScadView(path=scad_path)
    load!(v)
    res = wait_compiled!(v)
    @test isempty(res.problem)
    @test res.is2d == true
    @test v.is2d == true
    @test isempty(v.meshes)
    @test v.svg_doc !== nothing
    @test v.svg_doc.wide == 120.0
    @test v.svg_doc.high == 60.0

    # 2D fit resets pan & zoom
    v.pan2d = (50.0, -30.0)
    v.zoom2d = 2.5
    fit_camera!(v)
    @test v.pan2d == (0.0, 0.0)
    @test v.zoom2d == 1.0

    # 2D snapshot renders real PNG bytes via Skia
    snap2d = scad_snapshot(v; width=160, height=80)
    @test snap2d isa Vector{UInt8}
    @test length(snap2d) > 32
    @test snap2d[1:4] == UInt8[0x89, 0x50, 0x4e, 0x47]

    # End-to-end draw_2d_canvas on a raster Skia surface (verifies clip_rect_with_operation)
    info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, 160, 80))
    canvas_png = GC.@preserve info begin
      surf = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
      @test surf != C_NULL
      try
        ctx = Skia.sk_surface_get_canvas(surf)
        t = theme()
        Views.draw_2d_canvas(ctx, (0.0, 0.0, 160.0, 80.0), v, Views.view_palette(t), t)
        img = Skia.sk_surface_make_image_snapshot(surf)
        @test img != C_NULL
        try
          Views.skdata_to_bytes(Skia.sk_encode_png(C_NULL, img, Int32(6)))
        finally
          Skia.sk_image_unref(img)
        end
      finally
        Skia.sk_surface_unref(surf)
      end
    end
    @test length(canvas_png) > 32
    @test canvas_png[1:4] == UInt8[0x89, 0x50, 0x4e, 0x47]

    # 2D describe smoke test
    @test describe(v) !== nothing
    close!(v)
  end

  @testset "refresh_if_changed! detects .scad and -d dependency edits" begin
    lib_path = joinpath(WORK_DIR, "helper_lib.scad")
    main_path = joinpath(WORK_DIR, "with_inc.scad")
    write(lib_path, "module helper() { cube(10); }\n")
    write(main_path, "include <helper_lib.scad>\na = 10; // [1:50]\nb = 20; // [1:50]\nhelper();\n")

    v = ScadView(path=main_path)
    load!(v)
    wait_compiled!(v)
    @test haskey(v.dep_stamps, abspath(lib_path))

    set_override!(v, "a", 25; debounce=0.0)
    set_override!(v, "b", 35; debounce=0.0)
    wait_compiled!(v)

    # No change yet
    @test refresh_if_changed!(v; force=true) == false

    # Edit main .scad: remove param `b`, keep param `a`
    write(main_path, "include <helper_lib.scad>\na = 10; // [1:50]\nc = 5;\nhelper();\n")
    @test refresh_if_changed!(v; force=true) == true
    @test [p.name for p in v.params] == ["a", "c"]
    @test get(v.overrides, "a", nothing) === 25
    @test !haskey(v.overrides, "b")
    wait_compiled!(v)

    # Edit included dependency file (different size guarantees stamp change)
    write(lib_path, "module helper() { cube([12, 12, 12]); }\n")
    @test refresh_if_changed!(v; force=true) == true
    wait_compiled!(v)
    @test refresh_if_changed!(v; force=true) == false
    close!(v)
  end

  @testset "export_scad!, scad_snapshot, and close!" begin
    scad_path = joinpath(WORK_DIR, "export_me.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    load!(v)
    wait_compiled!(v)

    stl_out = joinpath(WORK_DIR, "out.stl")
    eres = export_scad!(v, stl_out)
    @test eres.ok == true
    @test isfile(stl_out)
    @test occursin("out.stl", v.status_note)

    # Snapshot should never throw (returns PNG bytes or nothing if headless GL unavailable)
    snap = scad_snapshot(v; width=160, height=120)
    @test snap === nothing || (snap isa Vector{UInt8} && length(snap) > 8 && snap[1:4] == UInt8[0x89, 0x50, 0x4e, 0x47])

    # close! cleans up GL stage and cancels active compile
    close!(v)
    @test v.stage === nothing
  end

  @testset "describe(ScadView) smoke tests" begin
    scad_path = joinpath(WORK_DIR, "ui_smoke.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    load!(v)
    wait_compiled!(v)

    # Full-window mode with params sidebar open (including adding preset & collapsed section)
    node_full = describe(v)
    @test node_full !== nothing
    v.parts[:adding_preset] = true
    @test describe(v) !== nothing
    v.parts[:adding_preset] = false
    push!(v.collapsed_sections, "Dimensions")
    @test describe(v) !== nothing
    delete!(v.collapsed_sections, "Dimensions")

    # Console tab
    v.sidebar_tab = :console
    v.sidebar_open = true
    @test describe(v) !== nothing

    # Section cut active
    set_cut!(v, :z, 0.5)
    @test describe(v) !== nothing

    # Compact inline mode with vector bool + plain number params
    v_inline = ScadView(code="plain_n = 7;\nflags = [true, false];\ncube(plain_n);", cwd=WORK_DIR, in_page=true, fill=false, height=300px)
    load!(v_inline)
    wait_compiled!(v_inline)
    v_inline.sidebar_open = true
    @test describe(v_inline) !== nothing
    v_inline.sidebar_open = false
    @test describe(v_inline) !== nothing

    close!(v)
    close!(v_inline)
  end

  @testset "review regression tests: shortcuts, debounce, card events, blur/enter, readonly presets, slider undo" begin
    scad_path = joinpath(WORK_DIR, "review_reg.scad")
    write(scad_path, SAMPLE_SCAD)
    v = ScadView(path=scad_path)
    w = Window(v, size=(900px, 600px))
    load!(v)
    wait_compiled!(v)
    describe(v)

    # 1. F / f shortcut fits camera when focused
    w.focus = v
    v.eye = Scenes.Eye((999.0, 999.0, 999.0), -35.0, 28.0, 5.0, 32.0)
    @test Views.ontype(v, Typed('f', w)) === handled
    @test v.eye.target == (5.0, 10.0, 15.0)
    v.eye = Scenes.Eye((-500.0, 200.0, 100.0), -35.0, 28.0, 5.0, 32.0)
    @test Views.ontype(v, Typed('F', w)) === handled
    @test v.eye.target == (5.0, 10.0, 15.0)

    # 2. ScadCard absorbs pointer, scroll, and pinch events
    card = Views.ScadCard()
    @test Views.onkey(card, KeyPress{Keys.mouse_left}(0, w)) === handled
    @test Views.onkey(card, KeyRelease{Keys.mouse_left}(0, w)) === handled
    @test Views.onkey(card, KeyPress{Keys.mouse_right}(0, w)) === handled
    @test Views.onkey(card, KeyRelease{Keys.mouse_right}(0, w)) === handled
    @test Views.onkey(card, KeyPress{Keys.mouse_middle}(0, w)) === handled
    @test Views.onkey(card, KeyRelease{Keys.mouse_middle}(0, w)) === handled
    @test Views.onmouse(card, MouseMove(Vec2{px}(10px, 10px), w)) === handled
    @test Views.onscroll(card, MouseScroll(Vec2{px}(0px, 2px), w, true)) === handled
    @test hasmethod(Views.onpinch, Tuple{Views.ScadCard, Pinch})

    # 3. Slider drag collapses into a single undo entry & preserves debounce until release
    undo_before = length(v.undo)
    sl = v.parts[(:slider, "width")]
    sl.on_start()
    sl.on_change(50)
    sl.on_change(55)
    sl.on_change(60)
    @test length(v.undo) == undo_before + 1
    @test v.overrides["width"] === 60

    # Debounced waiting compile is preserved across describe(v)
    set_override!(v, "width", 62; debounce=5.0, record_undo=false)
    @test v.result.waiting == true
    describe(v)
    @test v.result.waiting == true

    # Slider release with same value flushes debounce immediately
    sl.on_commit(62)
    @test !v.result.waiting
    wait_compiled!(v)

    # Single undo reverts entire slider drag back to default
    undo!(v)
    @test !haskey(v.overrides, "width")
    wait_compiled!(v)

    # 4. Focus blur commits once at top of describe(v), and Enter does not double-commit
    describe(v)
    ti = v.parts[(:slider_txt, "width")]
    w.focus = ti
    describe(v)
    @test v.parts[:last_focused_input] === ti
    ti.text = "77"
    w.focus = v
    describe(v)
    @test v.overrides["width"] === 77
    @test !haskey(v.parts, :last_focused_input)

    # Enter commits once and clears :last_focused_input so next describe(v) doesn't re-commit
    commit_calls = Ref(0)
    orig_commit = v.parts[:input_commits][ti]
    v.parts[:input_commits][ti] = txt -> (commit_calls[] += 1; orig_commit(txt))
    w.focus = ti
    v.parts[:last_focused_input] = ti
    ti.text = "66"
    @test Views.onkey(v, KeyPress{Keys.enter}(0, w)) === handled
    @test commit_calls[] == 1
    @test v.overrides["width"] === 66
    @test !haskey(v.parts, :last_focused_input)
    describe(v)
    @test commit_calls[] == 1

    # 5. Readonly guards save_preset! and delete_preset! and hides preset edit controls
    save_preset!(v, "Kept")
    @test haskey(v.presets.sets, "Kept")
    v.readonly = true
    save_preset!(v, "Blocked")
    @test !haskey(v.presets.sets, "Blocked")
    delete_preset!(v, "Kept")
    @test haskey(v.presets.sets, "Kept")
    delete!(v.parts, :preset_add)
    delete!(v.parts, :preset_del)
    delete!(v.parts, :preset_rst)
    describe(v)
    @test !haskey(v.parts, :preset_add)
    @test !haskey(v.parts, :preset_del)
    @test !haskey(v.parts, :preset_rst)

    close!(v)
  end

finally
  Engines.stop_all!()
  Engines.PLACE[] = OLD_PLACE
  Engines.FOLDER[] = OLD_FOLDER
  rm(TMP_ROOT; force=true, recursive=true)
end
