# Tests for OpenSCAD Customizer parsing, literal formatting, coercion,
# surgical source rewriting, and JSON presets.
# Run with `julia -O0 --project=. test/openscad_customizer_test.jl`.

@use Test: @test, @testset, @test_throws
@use "github.com/jkroso/JSON.jl" => JSON
@use "../openscad/customizer" ScadParam ScadPresets parse_customizer scad_literal coerce_param apply_params presets_path load_presets save_presets! preset_values active_values param_sections

@testset "parse_customizer: literals, sections, descriptions, and special vars" begin
  src = """
  // Top-level default param
  // with two comment lines
  width = 50; // [10:100]

  // Blank line above resets old comments
  \$fn = 64; // [16:8:128]
  \$fa = 12.0;
  \$fs = 2;

  include <BOSL2/std.scad>
  // Comment attached to use is ignored
  use <helper.scad>

  /* [Dimensions] */
  // Thickness in mm
  wall = 2.5; // [0.5:0.5:10]
  height = +30; // [200]
  offset_x = -4.25; // 0.25
  tiny = 1e-2;
  plain = 42; // just a plain note

  /* [Hidden] */
  secret_num = 999;
  secret_str = "hidden";

  /* [Options] */
  rounded = true;
  hollow = false; // ignored annotation on bool
  label = "Hello \\"World\\"\\nLine2\\t\\\\"; // 32
  mode = "fast"; // [fast, medium, slow]
  finish = "matte"; // [matte:Matte Finish, gloss:Glossy Coat]
  size_class = 20; // [10:Small, 20:Medium, 30:Large]
  preset_steps = 1.5; // [0.5, 1.5, 2.5]

  /* [Vectors] */
  dims = [10, 20, 30]; // [0:100]
  scale_v = [1.0, 1.5]; // [0.1:0.1:5.0]
  step_v = [1, 2, 3, 4]; // 2
  flags = [true, false, true];

  /* [Global] */
  part = "all"; // [all:All Parts, lid:Lid Only]

  // Computed expressions are skipped without stopping
  area = width * height;
  computed_vec = [width / 2, 0];
  multi =
    width +
    height;
  too_many = [1, 2, 3, 4, 5];
  empty_vec = [];

  after_computed = 7;

  module box() {
    not_a_param = 123;
    cube([width, height, wall]);
  }
  trailing_after_module = 456;
  """

  params = parse_customizer(src)
  by_name = Dict(p.name => p for p in params)

  @test !haskey(by_name, "secret_num")
  @test !haskey(by_name, "secret_str")
  @test !haskey(by_name, "area")
  @test !haskey(by_name, "computed_vec")
  @test !haskey(by_name, "multi")
  @test !haskey(by_name, "too_many")
  @test !haskey(by_name, "empty_vec")
  @test !haskey(by_name, "not_a_param")
  @test !haskey(by_name, "trailing_after_module")
  @test haskey(by_name, "after_computed")

  # Default section & multi-line description
  w = by_name["width"]
  @test w.section == "Parameters"
  @test occursin("Top-level default param", w.description)
  @test occursin("with two comment lines", w.description)
  @test w.kind == :slider
  @test w.value_type == :int
  @test w.default === 50
  @test w.min === 10.0
  @test w.max === 100.0
  @test w.step === 1.0
  @test w.line == 3
  @test String(codeunits(src)[w.value_span]) == "50"

  # Special variables
  fn = by_name["\$fn"]
  @test fn.kind == :slider
  @test fn.value_type == :int
  @test fn.default === 64
  @test fn.min === 16.0 && fn.step === 8.0 && fn.max === 128.0
  @test by_name["\$fa"].value_type == :float
  @test by_name["\$fa"].default === 12.0
  @test by_name["\$fs"].value_type == :int
  @test by_name["\$fs"].default === 2

  # Dimensions section
  wall = by_name["wall"]
  @test wall.section == "Dimensions"
  @test wall.description == "Thickness in mm"
  @test wall.kind == :slider
  @test wall.value_type == :float
  @test wall.default === 2.5
  @test wall.min === 0.5 && wall.step === 0.5 && wall.max === 10.0

  h = by_name["height"]
  @test h.kind == :slider
  @test h.value_type == :int
  @test h.default === 30
  @test h.min === 0.0 && h.max === 200.0 && h.step === 1.0
  @test String(codeunits(src)[h.value_span]) == "+30"

  ox = by_name["offset_x"]
  @test ox.kind == :spinbox
  @test ox.value_type == :float
  @test ox.default === -4.25
  @test ox.step === 0.25

  @test by_name["tiny"].kind == :number
  @test by_name["tiny"].value_type == :float
  @test by_name["tiny"].default ≈ 0.01

  @test by_name["plain"].kind == :number
  @test by_name["plain"].value_type == :int
  @test by_name["plain"].default === 42

  # Booleans & strings & dropdowns
  @test by_name["rounded"].kind == :checkbox
  @test by_name["rounded"].value_type == :bool
  @test by_name["rounded"].default === true
  @test by_name["hollow"].kind == :checkbox
  @test by_name["hollow"].default === false

  lbl = by_name["label"]
  @test lbl.kind == :text
  @test lbl.value_type == :string
  @test lbl.default == "Hello \"World\"\nLine2\t\\"
  @test lbl.max_len === 32

  mode = by_name["mode"]
  @test mode.kind == :dropdown
  @test mode.value_type == :string
  @test mode.default == "fast"
  @test mode.options == Pair{Any,String}["fast" => "fast", "medium" => "medium", "slow" => "slow"]

  fin = by_name["finish"]
  @test fin.kind == :dropdown
  @test fin.options == Pair{Any,String}["matte" => "Matte Finish", "gloss" => "Glossy Coat"]

  sc = by_name["size_class"]
  @test sc.kind == :dropdown
  @test sc.value_type == :int
  @test sc.default === 20
  @test sc.options == Pair{Any,String}[10 => "Small", 20 => "Medium", 30 => "Large"]

  ps = by_name["preset_steps"]
  @test ps.kind == :dropdown
  @test ps.value_type == :float
  @test ps.options == Pair{Any,String}[0.5 => "0.5", 1.5 => "1.5", 2.5 => "2.5"]

  # Vectors
  dv = by_name["dims"]
  @test dv.kind == :vector
  @test dv.value_type == :vec_num
  @test dv.default == [10, 20, 30]
  @test dv.default isa Vector{Int}
  @test dv.min === 0.0 && dv.max === 100.0 && dv.step === 1.0

  sv = by_name["scale_v"]
  @test sv.kind == :vector
  @test sv.value_type == :vec_num
  @test sv.default == [1.0, 1.5]
  @test sv.default isa Vector{Float64}
  @test sv.min === 0.1 && sv.step === 0.1 && sv.max === 5.0

  stv = by_name["step_v"]
  @test stv.kind == :vector
  @test stv.step === 2.0

  fv = by_name["flags"]
  @test fv.kind == :vector
  @test fv.value_type == :vec_bool
  @test fv.default == [true, false, true]

  @test by_name["part"].section == "Global"
end

@testset "parse_customizer: float step promotion and stop conditions" begin
  # Float step on integer literal promotes value_type to :float
  ps = parse_customizer("radius = 5; // [0:0.5:20]\n")
  @test length(ps) == 1
  @test ps[1].kind == :slider
  @test ps[1].value_type == :float
  @test ps[1].default === 5.0
  @test ps[1].step === 0.5

  # Float literal slider infers matching decimal precision
  ps2 = parse_customizer("tol = 0.25; // [0:1]\n")
  @test ps2[1].kind == :slider
  @test ps2[1].value_type == :float
  @test ps2[1].step === 0.01

  # Stops at function
  @test length(parse_customizer("a = 1;\nfunction f(x) = x + 1;\nb = 2;\n")) == 1
  # Stops at geometry calls & modifiers & control flow
  @test length(parse_customizer("a = 1;\ncube(10);\nb = 2;\n")) == 1
  @test length(parse_customizer("a = 1;\n#cube(10);\nb = 2;\n")) == 1
  @test length(parse_customizer("a = 1;\nunion() { cube(1); }\nb = 2;\n")) == 1
  @test length(parse_customizer("a = 1;\nfor (i = [0:3]) cube(i);\nb = 2;\n")) == 1
  @test length(parse_customizer("a = 1;\nif (true) cube(1);\nb = 2;\n")) == 1
  @test length(parse_customizer("a = 1;\nlet (k = 2) cube(k);\nb = 2;\n")) == 1

  # Semicolon inside string literal does not break parsing
  ps3 = parse_customizer("msg = \"a; b; c\"; // 20\n")
  @test length(ps3) == 1
  @test ps3[1].default == "a; b; c"
  @test ps3[1].max_len === 20
  @test String(codeunits("msg = \"a; b; c\"; // 20\n")[ps3[1].value_span]) == "\"a; b; c\""

  # Multi-line block comment ignored, including assignment after closing */
  src4 = "/*\nfake = 1;\n*/ real = 2;\n"
  ps4 = parse_customizer(src4)
  @test length(ps4) == 1
  @test ps4[1].name == "real"
  @test ps4[1].line == 3
  @test String(codeunits(src4)[ps4[1].value_span]) == "2"
  @test apply_params(src4, ps4, Dict("real" => 99)) == "/*\nfake = 1;\n*/ real = 99;\n"

  # UTF-8 BOM, negative ranges, invalid zero step, single-item labeled dropdown
  bom_src = "\ufeffangle = 0; // [-180:5:180]\nbad = 5; // [0:0:10]\none_opt = 10; // [10:Small]\n/* [] */\nkeep = 1;\n"
  ps5 = parse_customizer(bom_src)
  @test length(ps5) == 4
  @test ps5[1].kind == :slider && ps5[1].min === -180.0 && ps5[1].step === 5.0 && ps5[1].max === 180.0
  @test ps5[2].kind == :number
  @test ps5[3].kind == :dropdown && ps5[3].options == Pair{Any,String}[10 => "Small"]
  @test ps5[4].section == "Parameters"
  @test startswith(apply_params(bom_src, ps5, Dict("angle" => -45)), "\ufeffangle = -45;")
end

@testset "parse_customizer & apply_params: CRLF and multi-byte UTF-8" begin
  src = "// Café — 45° angle ☕\r\nlabel = \"Üñîçødé\";\r\n// Размер\r\nwidth = 50; // [10:100]\r\ncube(width);\r\n"
  params = parse_customizer(src)
  @test length(params) == 2
  @test params[1].name == "label"
  @test params[1].line == 2
  @test params[1].default == "Üñîçødé"
  @test String(codeunits(src)[params[1].value_span]) == "\"Üñîçødé\""
  @test params[2].name == "width"
  @test params[2].line == 4
  @test params[2].default === 50
  @test String(codeunits(src)[params[2].value_span]) == "50"

  updated = apply_params(src, params, Dict("label" => "日本語", "width" => 75))
  @test updated == "// Café — 45° angle ☕\r\nlabel = \"日本語\";\r\n// Размер\r\nwidth = 75; // [10:100]\r\ncube(width);\r\n"

  # Re-parse round-trip
  params2 = parse_customizer(updated)
  @test params2[1].default == "日本語"
  @test params2[2].default === 75

  # Empty overrides preserves source byte-for-byte
  @test apply_params(src, params, Dict{String,Any}()) == src
end

@testset "scad_literal" begin
  @test scad_literal(true) == "true"
  @test scad_literal(false) == "false"
  @test scad_literal(42) == "42"
  @test scad_literal(-7) == "-7"
  @test scad_literal(1.5) == "1.5"
  @test scad_literal(-0.0) == "0.0"
  @test_throws ArgumentError scad_literal(NaN)
  @test_throws ArgumentError scad_literal(Inf)
  @test_throws ArgumentError scad_literal(-Inf)
  @test scad_literal("a\"b\\c\nd\re\tf") == "\"a\\\"b\\\\c\\nd\\re\\tf\""
  @test scad_literal([1, 2, 3]) == "[1, 2, 3]"
  @test scad_literal([true, false]) == "[true, false]"
  @test scad_literal([0.5, 1.25]) == "[0.5, 1.25]"
end

@testset "coerce_param" begin
  p_int = ScadParam(name="w", kind=:slider, value_type=:int, default=50, min=10.0, max=100.0, step=1.0)
  @test coerce_param(p_int, "60") === 60
  @test coerce_param(p_int, 60.4) === 60
  @test coerce_param(p_int, 500) === 100
  @test coerce_param(p_int, -5) === 10
  @test coerce_param(p_int, "not a number") === 50

  p_flt = ScadParam(name="t", kind=:slider, value_type=:float, default=1.5, min=0.5, max=5.0, step=0.1)
  @test coerce_param(p_flt, "2.25") === 2.25
  @test coerce_param(p_flt, 10) === 5.0
  @test coerce_param(p_flt, 0.1) === 0.5

  p_bool = ScadParam(name="ok", kind=:checkbox, value_type=:bool, default=false)
  @test coerce_param(p_bool, true) === true
  @test coerce_param(p_bool, "true") === true
  @test coerce_param(p_bool, "FALSE") === false
  @test coerce_param(p_bool, "invalid") === false

  p_str = ScadParam(name="s", kind=:text, value_type=:string, default="abc", max_len=4)
  @test coerce_param(p_str, "hello world") == "hell"
  @test coerce_param(p_str, "αβγδε") == "αβγδ"

  p_vnum = ScadParam(name="v", kind=:vector, value_type=:vec_num, default=[1, 2, 3], min=0.0, max=10.0)
  @test coerce_param(p_vnum, "[2, 15, -3]") == [2, 10, 0]
  @test coerce_param(p_vnum, [4.0, 5.0, 6.0]) == [4, 5, 6]

  p_vflt = ScadParam(name="vf", kind=:vector, value_type=:vec_num, default=[1.0, 2.0])
  @test coerce_param(p_vflt, "[1.5, 2.5]") == [1.5, 2.5]

  p_vbool = ScadParam(name="vb", kind=:vector, value_type=:vec_bool, default=[true, false])
  @test coerce_param(p_vbool, "[false, true]") == [false, true]
  @test coerce_param(p_vbool, Any[true, true]) == [true, true]
end

@testset "presets_path, load_presets, save_presets!, preset_values, active_values, param_sections" begin
  @test presets_path("/tmp/demo/box.scad") == "/tmp/demo/box.json"
  @test presets_path("my.part.scad") == "my.part.json"

  dir = mktempdir()
  scad_file = joinpath(dir, "box.scad")
  json_file = presets_path(scad_file)

  # Missing file returns empty presets
  empty_p = load_presets(scad_file)
  @test empty_p.path == json_file
  @test isempty(empty_p.sets)
  @test isempty(empty_p.order)

  # Write OpenSCAD-style JSON with specific preset order and extra top-level keys
  write(json_file, """
  {
    "fileFormatVersion": "1",
    "parameterSets": {
      "Zebra": {
        "width": "80",
        "rounded": "false",
        "dims": "[5, 10, 15]",
        "unknown_key": "ignored"
      },
      "Alpha": {
        "width": 25,
        "rounded": true
      }
    },
    "customMeta": {
      "author": "jake"
    }
  }
  """)

  loaded = load_presets(scad_file)
  @test loaded.order == ["Zebra", "Alpha"]
  @test haskey(loaded.sets, "Zebra")
  @test haskey(loaded.sets, "Alpha")
  @test loaded.extra["customMeta"]["author"] == "jake"

  params = parse_customizer("""
  /* [Dimensions] */
  width = 50; // [10:100]
  dims = [1, 2, 3]; // [0:20]
  /* [Options] */
  rounded = true;
  /* [Global] */
  part = "all";
  /* [Dimensions] */
  depth = 40;
  """)

  zv = preset_values(loaded, "Zebra", params)
  @test zv == Dict{String,Any}("width" => 80, "rounded" => false, "dims" => [5, 10, 15])
  @test !haskey(zv, "unknown_key")
  @test isempty(preset_values(loaded, "Missing", params))

  av = active_values(params, zv)
  @test av["width"] === 80
  @test av["depth"] === 40
  @test av["part"] == "all"
  @test av["rounded"] === false

  # Save and reload preserves order, sets, fileFormatVersion, and extra keys
  loaded.sets["Middle"] = Dict{String,Any}("width" => "45")
  push!(loaded.order, "Middle")
  scad_file2 = joinpath(dir, "box2.scad")
  save_presets!(scad_file2, loaded)
  @test isfile(presets_path(scad_file2))
  raw_json = JSON.json_value(read(presets_path(scad_file2), String))
  @test "fileFormatVersion" in raw_json.keys
  reloaded = load_presets(scad_file2)
  @test reloaded.order == ["Zebra", "Alpha", "Middle"]
  @test reloaded.sets["Middle"]["width"] == "45"
  @test reloaded.extra["customMeta"]["author"] == "jake"

  # 1-arg save_presets!
  reloaded.sets["Alpha"]["width"] = "30"
  save_presets!(reloaded)
  reloaded2 = load_presets(scad_file2)
  @test reloaded2.sets["Alpha"]["width"] == "30"

  # param_sections: Global first, others in appearance order, repeated sections merged
  secs = param_sections(params)
  @test first.(secs) == ["Global", "Dimensions", "Options"]
  @test [p.name for p in secs[1][2]] == ["part"]
  @test [p.name for p in secs[2][2]] == ["width", "dims", "depth"]
  @test [p.name for p in secs[3][2]] == ["rounded"]
  @test isempty(param_sections(ScadParam[]))
end

@testset "review regression cases" begin
  # 1. Inverted/degenerate slider bounds & float bound promotion in 3-part range
  ps_rng = parse_customizer("""
  inv2 = 50; // [100:10]
  deg2 = 10; // [10:10]
  inv3 = 50; // [100:1:10]
  deg3 = 10; // [10:1:10]
  flt_bounds = 5; // [0.5:1:10.5]
  """)
  @test length(ps_rng) == 5
  @test ps_rng[1].kind == :number
  @test ps_rng[2].kind == :number
  @test ps_rng[3].kind == :number
  @test ps_rng[4].kind == :number
  @test ps_rng[5].kind == :slider
  @test ps_rng[5].value_type == :float
  @test ps_rng[5].default === 5.0
  @test ps_rng[5].min === 0.5 && ps_rng[5].step === 1.0 && ps_rng[5].max === 10.5

  # 2. Single-line /* ... */ headers, trailing code, chained comments, and geometry stop
  src_bc = """
  /* [a] [b] */
  keep_sec = 1;
  /* [NotSec] */ inline_x = 5;
  /* note */ x = 5;
  /* a */ /* b */ y = 6;
  /* a */ /* multiline
  skipped = 99;
  */ z = 7;
  /* geom */ cube(10);
  after_geom = 8;
  """
  ps_bc = parse_customizer(src_bc)
  @test [p.name for p in ps_bc] == ["keep_sec", "inline_x", "x", "y", "z"]
  @test all(p -> p.section == "Parameters", ps_bc)
  @test String(codeunits(src_bc)[ps_bc[2].value_span]) == "5"
  @test String(codeunits(src_bc)[ps_bc[3].value_span]) == "5"
  @test String(codeunits(src_bc)[ps_bc[4].value_span]) == "6"
  @test String(codeunits(src_bc)[ps_bc[5].value_span]) == "7"
  rewritten = apply_params(src_bc, ps_bc, Dict("x" => 42, "y" => 60, "z" => 70))
  @test occursin("/* note */ x = 42;", rewritten)
  @test occursin("/* a */ /* b */ y = 60;", rewritten)
  @test occursin("*/ z = 70;", rewritten)

  # 3. Overflowing float coercion to Int falls back cleanly without InexactError
  p_int_unbounded = ScadParam(name="n", kind=:number, value_type=:int, default=7)
  @test coerce_param(p_int_unbounded, "1e30") === 7
  @test coerce_param(p_int_unbounded, 1e30) === 7
  @test coerce_param(p_int_unbounded, "-1e30") === 7
  @test coerce_param(p_int_unbounded, Float64(typemax(Int))) === 7

  p_vint_unbounded = ScadParam(name="v", kind=:vector, value_type=:vec_num, default=[1, 2])
  @test coerce_param(p_vint_unbounded, "[1, 1e30]") == [1, 2]
  @test coerce_param(p_vint_unbounded, [1.0, 1e30]) == [1, 2]

  # 4. Single-item numeric dropdown with quoted colon in label
  ps_dd = parse_customizer("ratio = 1; // [1:\"16:9\"]\n")
  @test length(ps_dd) == 1
  @test ps_dd[1].kind == :dropdown
  @test ps_dd[1].value_type == :int
  @test ps_dd[1].options == Pair{Any,String}[1 => "16:9"]
end
