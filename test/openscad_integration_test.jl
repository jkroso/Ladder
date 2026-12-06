# Integration tests for OpenSCAD in Ladder: `.scad` file view & Abstraction
# Ladder hooks, Markdown `scad` / `openscad` blocks, sheet & sum bindings,
# tables, names, HTML export, `view` embed & fullscreen zoom, commands,
# `pages/enclosure.scad`, and Kate syntax highlighting.
# Run with `julia -O0 --project=. test/openscad_integration_test.jl`.

@use Test: @test, @testset
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px
@use "../main" => K
@use "../openscad/engine" => Engines
@use "../openscad/customizer" parse_customizer param_sections
@use "../openscad/mesh" ScadStats
@use "../openscad/view" => Scads
@use "../code/kate" => Kate
@use "../code/highlight" => Highlight
@use "./drive" drive

"Create a valid `.3mf` archive containing a rectangular box of `(w, d, h)` mm."
make_box_3mf(out_path::AbstractString; w::Float64=40.0, d::Float64=30.0, h::Float64=20.0) = begin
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

"Write an executable mock `openscad` CLI into `bin_dir/openscad`."
write_mock_openscad(bin_dir::AbstractString, fixture_3mf::AbstractString, log_file::AbstractString) = begin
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
  src=""
  while [ \$# -gt 0 ]; do
    case "\$1" in
      -o) out="\$2"; shift 2 ;;
      --export-format) fmt="\$2"; shift 2 ;;
      -d) deps="\$2"; shift 2 ;;
      --backend) shift 2 ;;
      -D) shift 2 ;;
      *) src="\$1"; shift ;;
    esac
  done

  if [ ! -f "\$src" ]; then
    echo "ERROR: Can't open input file '\$src'" >&2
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
      cp "$fixture_3mf" "\$out"
      ;;
    svg)
      cat > "\$out" <<'SVG'
  <svg xmlns="http://www.w3.org/2000/svg" width="120" height="60" viewBox="0 0 120 60">
    <rect x="0" y="0" width="120" height="60" fill="#f9d72c" stroke="#222" stroke-width="2"/>
  </svg>
  SVG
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

"Poll `Scads.tick!(v)` until compilation settles."
wait_compiled!(v::Scads.ScadView; timeout::Float64=10.0) = begin
  t0 = time()
  res = Scads.tick!(v; debounce=0.0)
  while res.compiling && time() - t0 < timeout
    sleep(0.02)
    res = Scads.tick!(v; debounce=0.0)
  end
  res
end

const OLD_PLACE = Engines.PLACE[]
const OLD_FOLDER = Engines.FOLDER[]
const OLD_SETTINGS = K.SETTINGS_FILE[]

const TMP = mktempdir()
const BIN_DIR = joinpath(TMP, "bin")
const CACHE_DIR = joinpath(TMP, "cache")
const WORK_DIR = joinpath(TMP, "work")
const LOG_FILE = joinpath(TMP, "openscad.log")
const FIXTURE_3MF = joinpath(TMP, "box.3mf")

mkpath(BIN_DIR)
mkpath(CACHE_DIR)
mkpath(WORK_DIR)
make_box_3mf(FIXTURE_3MF; w=40.0, d=30.0, h=20.0)
write_mock_openscad(BIN_DIR, FIXTURE_3MF, LOG_FILE)

Engines.PLACE[] = BIN_DIR
Engines.FOLDER[] = CACHE_DIR
K.SETTINGS_FILE[] = joinpath(TMP, "settings")

try
  @testset "OpenSCAD block & file registration" begin
    @test K.BLOCKS["scad"] === K.ScadBlock
    @test K.BLOCKS["openscad"] === K.ScadBlock
    @test K.block_name(K.ScadBlock) == "OpenSCAD model"
    @test K.block_icon(K.ScadBlock) == "box"
    @test K.block_safe(K.ScadBlock) == true
    @test K.block_table_kind(K.ScadBlock) == "OpenSCAD model"

    name, lines, caret = K.block_insert(K.ScadBlock)
    @test name == "OpenSCAD model"
    @test lines[1] == "```scad"
    @test lines[end] == "```"
    @test caret == (2, 0)

    blk = K.block_make(K.ScadBlock, 3)
    @test blk isa K.ScadBlock && blk.n == 3

    out_lines = ["```scad", "/* [Box Dimensions] */", "width = 40;", "cube(width);", "```"]
    entry = K.block_outline(K.ScadBlock, out_lines, 1, 5)
    @test entry.line == 1
    @test entry.title == "Box Dimensions"
    @test entry.icon == "box"

    plain_lines = ["```openscad", "cube(10);", "```"]
    entry2 = K.block_outline(K.ScadBlock, plain_lines, 1, 3)
    @test entry2.title == "OpenSCAD model"
  end

  @testset "ScadFile hooks, Abstraction Ladder, undo, unsaved & jump_to_line!" begin
    scad_path = joinpath(WORK_DIR, "widget.scad")
    write(scad_path, """
    /* [Dimensions] */
    width = 40; // [10:1:120]
    depth = 30; // [10:1:120]
    cube([width, depth, 20]);
    """)

    o = FS.File(scad_path)
    @test o isa K.ScadFile
    @test K.has_file_view(o)
    @test K.file_view_label(o) == "the model"
    @test K.entry_icon(o) == "box"

    e = K.build_editor(scad_path)
    @test e.buf.view == :file
    @test K.page_fills(e, o)
    @test K.page_covers(e, o)
    @test K.crumb_in_page(e, o)
    @test K.file_views(e.buf) == K.FILE_VIEWS

    doc = K.node!(K.Document, e, :document)
    @test K.levels(doc)[end] == "the model"

    v = K.page_view(e, o)
    @test v isa Scads.ScadView
    @test K.active_scad(e) === v
    @test K.works_here(e, Val(:export_openscad_stl))
    @test K.works_here(e, Val(:export_openscad_3mf))
    @test !K.page_edited(e, o)
    @test isempty(K.unsaved_scads(e))
    @test length(K.scads(e)) == 1

    # Editing a parameter marks view edited & unsaved, and page_undo! delegates undo/redo
    Scads.set_override!(v, "width", 80; debounce=0.0)
    @test K.page_edited(e, o)
    @test length(K.unsaved_scads(e)) == 1
    @test K.page_undo!(e, o, false) == true
    @test !K.page_edited(e, o)
    @test K.page_undo!(e, o, true) == true
    @test K.page_edited(e, o)

    # Stepping down to :text keeps unsaved edits alive; stepping back reloads disk changes
    K.file_level!(e, :text)
    @test e.buf.view == :text
    @test length(K.scads(e)) == 1
    write(scad_path, """
    /* [Dimensions] */
    width = 40; // [10:1:120]
    depth = 55; // [10:1:120]
    cube([width, depth, 20]);
    """)
    K.file_level!(e, :file)
    @test e.buf.view == :file
    @test occursin("depth = 55", v.code)

    # jump_to_line! switches to :text level and places caret on target line
    Scads.jump_to_line!(v, scad_path, 3)
    @test e.buf.view == :text
    @test e.buf.caret[1] == 3

    # Unmodified ScadView is cleaned up on leave_file_view!
    K.file_level!(e, :file)
    Scads.reset_all!(v)
    @test !Scads.edited(v)
    K.leave_file_view!(e, o)
    @test isempty(K.scads(e))

    # Recreate and verify close_scads! cleans up
    v2 = K.page_view(e, o)
    @test length(K.scads(e)) == 1
    K.close_scads!(e)
    @test isempty(K.scads(e))

    # file_preview & hush!
    crumb = K.Breadcrumb()
    notes = String[]
    pv = K.file_preview(crumb, o, s -> push!(notes, s))
    @test pv isa Scads.ScadView
    @test crumb.viewer === pv
    @test !isempty(notes) && occursin("parameter", notes[1])
    K.hush!(crumb)
  end

  @testset "substitute_scad, tables, names & HTML (2D SVG and 3D PNG)" begin
    raw = """
    /* [Box] */
    // Outer width
    width = \${w}; // [10:1:200]
    // Height
    height = 25; // [5:1:100]
    /* [Style] */
    lid = true;
    cube([width, \${depth}, height]);
    """
    sub = K.substitute_scad(raw, Dict("w" => 75, "depth" => 45.5))
    @test occursin("width = 75;", sub)
    @test occursin("cube([width, 45.5, height]);", sub)
    @test !occursin("\${w}", sub)
    @test K.substitute_scad("cube(\${missing});", Dict("w" => 10)) == "cube(\${missing});"

    prows = K.scad_param_rows(sub)
    @test prows[1] == ["Parameter", "Section", "Value", "Type", "Description"]
    @test length(prows) == 4
    @test prows[2][1] == "width" && prows[2][2] == "Box" && prows[2][3] == "75" && prows[2][4] == "slider"
    @test prows[4][1] == "lid" && prows[4][2] == "Style" && prows[4][3] == "true" && prows[4][4] == "checkbox"

    stats = ScadStats(low=(0.0, 0.0, 0.0), high=(40.0, 30.0, 20.0), size=(40.0, 30.0, 20.0),
                      triangles=12, volume_cm3=24.0, manifold=true)
    mrows = K.scad_metric_rows(stats)
    @test mrows[1] == ["Metric", "Value"]
    @test ["width_mm", "40.0"] in mrows
    @test ["depth_mm", "30.0"] in mrows
    @test ["height_mm", "20.0"] in mrows
    @test ["triangles", "12"] in mrows
    @test ["volume_cm3", "24.0"] in mrows
    @test ["manifold", "true"] in mrows
    @test length(K.scad_metric_rows(ScadStats())) == 1

    ns = K.scad_names(split(sub, '\n'))
    @test length(ns) == 1
    @test ns[1][1] == "model"
    @test ns[1][2] == "(parameters = 3, sections = 2)"

    ns_compiled = K.scad_names(split(sub, '\n'); stats=stats)
    @test occursin("width_mm = 40.0", ns_compiled[1][2])
    @test occursin("triangles = 12", ns_compiled[1][2])

    # 2D SVG HTML export
    v2d = Scads.load!(Scads.ScadView(code="// 2D_ONLY\nsquare([120, 60]);", in_page=true))
    wait_compiled!(v2d)
    @test v2d.is2d
    html2d = K.scad_html(v2d)
    @test html2d !== nothing
    @test occursin("<figure class=\"openscad\">", html2d)
    @test occursin("<svg", html2d)
    Scads.close!(v2d)

    # 3D PNG snapshot HTML export
    v3d = Scads.load!(Scads.ScadView(code="cube([40, 30, 20]);", in_page=true))
    wait_compiled!(v3d)
    @test !v3d.is2d && v3d.stats.triangles == 12
    html3d = K.scad_html(v3d)
    # Offscreen GL snapshot succeeds when OpenGL is available; if available, check data URI
    if Scads.scad_snapshot(v3d) !== nothing
      @test html3d !== nothing
      @test occursin("data:image/png;base64,", html3d)
    end
    Scads.close!(v3d)
  end

  @testset "Markdown page with scad/openscad blocks, view embed & commands" begin
    embed_path = joinpath(WORK_DIR, "part.scad")
    write(embed_path, "/* [Part] */\nsize = 25; // [10:1:50]\ncube(size);\n")

    md_path = joinpath(WORK_DIR, "design_notes.md")
    write(md_path, """
    # Enclosure Notes

    Target width is !`w = 64` mm.

    ## Main Body

    ```scad
    /* [Body] */
    width = \${w}; // [20:1:150]
    depth = 30; // [10:1:100]
    cube([width, depth, 20]);
    ```

    ## Embedded View

    ```view
    part.scad
    ```
    """)

    e = K.build_editor(md_path)
    w = Window(e, size=(1000px, 760px))
    (; frames) = drive(w, frames=3, latest=true)
    frames()

    # Locate the ScadBlock on the page
    blk = get(e.nodes, (:block, "scad", md_path, 1), nothing)
    @test blk isa K.ScadBlock
    @test blk.view isa Scads.ScadView
    @test blk.view.cwd == K.docdir(e)
    @test occursin("width = 64;", blk.view.code)
    wait_compiled!(blk.view)
    @test blk.view.stats.triangles == 12

    # scad_tables! emits both parameters and compiled metrics tables
    out = Any[]
    K.scad_tables!(e, blk.first, blk.last, "Main Body", out)
    @test length(out) == 2
    @test out[1].under == "Main Body parameters"
    @test out[2].under == "Main Body metrics"

    # active_scad & works_here when caret is inside the scad block
    e.buf.caret = e.buf.anchor = (blk.first + 1, 0)
    @test K.active_scad(e) === blk.view
    @test K.works_here(e, Val(:export_openscad_stl))
    @test K.works_here(e, Val(:export_openscad_3mf))

    # view block embedding part.scad creates a ScadView and supports ZoomView fullscreen
    vb = get(e.nodes, (:block, K.VIEW_BLOCK, md_path, 1), nothing)
    @test vb isa K.ViewBlock
    @test vb.crumb !== nothing && vb.crumb.viewer isa Scads.ScadView
    sv = vb.crumb.viewer
    @test sv.fill == false
    K.zoom_in!(e, (:node, sv), vb)
    frames()
    @test sv.fill == true
    K.zoom_out!(K.zooming(e))
    @test sv.fill == false

    # new_openscad_model! creates and opens a new .scad file beside the page
    created = K.new_openscad_model!(e, "bracket")
    @test isfile(created)
    @test endswith(created, "bracket.scad")
    @test e.buf.path == created
    @test e.buf.view == :file
    @test !isempty(parse_customizer(read(created, String)))

    close(w)
    @test isempty(K.scads(e))
  end

  @testset "pages/enclosure.scad Customizer parsing" begin
    enc_path = normpath(joinpath(@__DIR__, "..", "pages", "enclosure.scad"))
    @test isfile(enc_path)
    src = read(enc_path, String)
    params = parse_customizer(src)
    by_name = Dict(p.name => p for p in params)

    secs = [s.first for s in param_sections(params)]
    @test "Box Dimensions" in secs
    @test "Features" in secs
    @test "Detail" in secs

    @test haskey(by_name, "box_width") && by_name["box_width"].kind == :slider
    @test by_name["box_width"].min == 20.0 && by_name["box_width"].step == 1.0 && by_name["box_width"].max == 200.0
    @test haskey(by_name, "wall_thickness") && by_name["wall_thickness"].kind == :slider
    @test by_name["wall_thickness"].min == 0.8 && by_name["wall_thickness"].step == 0.2 && by_name["wall_thickness"].max == 5.0
    @test haskey(by_name, "lid_style") && by_name["lid_style"].kind == :dropdown
    @test length(by_name["lid_style"].options) == 3
    @test by_name["lid_style"].options[1] == (0 => "Open")
    @test by_name["lid_style"].options[2] == (1 => "Snap Lid")
    @test by_name["lid_style"].options[3] == (2 => "Screw Lid")
    @test haskey(by_name, "vent_slots") && by_name["vent_slots"].kind == :checkbox && by_name["vent_slots"].default === true
    @test haskey(by_name, "mount_holes") && by_name["mount_holes"].kind == :vector && by_name["mount_holes"].default == [3.2, 5.0, 1.0]
    @test haskey(by_name, "\$fn") && by_name["\$fn"].section == "Detail"

    @test occursin("echo(", src)
    @test occursin("color(", src)
  end

  @testset "Kate OpenSCAD syntax highlighting" begin
    @test Kate.iskate("scad")
    @test Kate.iskate("openscad")
    @test Highlight.bykate("scad")
    @test Highlight.bykate("openscad")

    toks_scad = Highlight.tokens("module box(w = 10) { cube([w, 20, 30]); } // comment", "scad")
    toks_open = Highlight.tokens("module box(w = 10) { cube([w, 20, 30]); } // comment", "openscad")
    @test any(t -> t.text == "module" && t.kind == :keyword, toks_scad)
    @test any(t -> t.kind == :comment, toks_scad)
    @test any(t -> t.kind == :number, toks_scad)
    @test toks_scad == toks_open
  end

  @testset "Window close prompt (closes! & CloseAsk) for unsaved OpenSCAD edits" begin
    close_path = joinpath(WORK_DIR, "unsaved_close.scad")
    write(close_path, """
    /* [Box] */
    width = 40; // [10:1:120]
    cube(width);
    """)
    e = K.build_editor(close_path)
    w = Window(e, size=(900px, 680px))
    (; frames) = drive(w, frames=2, latest=true)
    frames()

    v = K.active_scad(e)
    @test v isa Scads.ScadView
    @test K.closes!(e, w) == true

    # Unsaved Customizer override blocks window close and opens CloseAsk
    Scads.set_override!(v, "width", 95; debounce=0.0)
    @test !isempty(K.unsaved_scads(e))
    @test K.closes!(e, w) == false
    ask = K.CloseAsk(of=e, window=w)
    @test K.describe(ask) !== nothing

    # Saving clears unsaved state so closes! returns true
    Scads.save!(v)
    @test isempty(K.unsaved_scads(e))
    @test occursin("width = 95;", read(close_path, String))
    @test K.closes!(e, w) == true

    # save_and_close! saves unsaved ScadView edits to disk and closes cleanly
    Scads.set_override!(v, "width", 110; debounce=0.0)
    @test K.closes!(e, w) == false
    ask2 = K.CloseAsk(of=e, window=w)
    K.save_and_close!(ask2)
    @test isempty(ask2.problem)
    @test isempty(K.unsaved_scads(e))
    @test occursin("width = 110;", read(close_path, String))
    close(w)
  end

  @testset "scad and openscad blocks at the same n=1 do not collide in block_names / version" begin
    dual_md = joinpath(WORK_DIR, "dual_blocks.md")
    scad_lines = ["/* [First] */", "a = 10; // [1:1:50]", "cube(a);"]
    openscad_lines = ["/* [Second] */", "b = 20; // [1:1:50]", "c = 30; // [1:1:50]", "cube([b, c, 5]);"]
    write(dual_md, join(["# Dual", "", "```scad", scad_lines..., "```", "", "```openscad", openscad_lines..., "```", ""], "\n"))

    e = K.build_editor(dual_md)
    w = Window(e, size=(900px, 680px))
    (; frames) = drive(w, frames=2, latest=true)
    frames()

    b_scad = get(e.nodes, (:block, "scad", dual_md, 1), nothing)
    b_open = get(e.nodes, (:block, "openscad", dual_md, 1), nothing)
    @test b_scad isa K.ScadBlock && b_open isa K.ScadBlock
    @test b_scad !== b_open
    @test b_scad.view isa Scads.ScadView && b_open.view isa Scads.ScadView

    # Simulate only the `scad` block having compiled while `openscad` is not yet compiled
    b_scad.view.stats = ScadStats(low=(0.0, 0.0, 0.0), high=(10.0, 20.0, 30.0), size=(10.0, 20.0, 30.0),
                                  triangles=12, volume_cm3=6.0, manifold=true)
    b_scad.view.mesh_version = 1
    b_open.view.stats = ScadStats()
    b_open.view.mesh_version = 0

    names_scad = K.block_names(K.ScadBlock, e, scad_lines, 1)
    names_open_before = K.block_names(K.ScadBlock, e, openscad_lines, 1)
    @test occursin("width_mm = 10.0", names_scad[1][2])
    @test !occursin("width_mm", names_open_before[1][2])
    @test names_open_before[1][2] == "(parameters = 2, sections = 1)"

    ver_before = K.block_names_version(K.ScadBlock, e, 1)
    @test ver_before != UInt(0)

    # Compiling the `openscad` block at n=1 must change block_names_version and return its own stats
    b_open.view.stats = ScadStats(low=(0.0, 0.0, 0.0), high=(77.0, 88.0, 99.0), size=(77.0, 88.0, 99.0),
                                  triangles=24, volume_cm3=670.824, manifold=true)
    b_open.view.mesh_version = 1

    ver_after = K.block_names_version(K.ScadBlock, e, 1)
    @test ver_after != ver_before

    names_scad_after = K.block_names(K.ScadBlock, e, scad_lines, 1)
    names_open_after = K.block_names(K.ScadBlock, e, openscad_lines, 1)
    @test occursin("width_mm = 10.0", names_scad_after[1][2])
    @test occursin("width_mm = 77.0", names_open_after[1][2])
    @test occursin("triangles = 24", names_open_after[1][2])

    close(w)
  end
finally
  Engines.stop_all!()
  Engines.PLACE[] = OLD_PLACE
  Engines.FOLDER[] = OLD_FOLDER
  K.SETTINGS_FILE[] = OLD_SETTINGS
  rm(TMP; force=true, recursive=true)
end
