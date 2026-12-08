# Tests for OpenSCAD CLI discovery, backend probing, -d dependency parsing,
# stderr diagnostic parsing, async coalesced compilation & caching, fallbacks,
# and synchronous export_model.
# Run with `julia -O0 --project=. test/openscad_engine_test.jl`.

@use Test: @test, @testset
@use "../openscad/engine" => E
@use "../openscad/engine" PLACE FOLDER MOST_CACHED ScadMessage CompileResult program available supports_manifold backend_name parse_deps parse_messages compile_args compile_state pump! cancel! stop_all! export_model clear_cache!

"Write an executable mock `openscad` script into `bin_dir/name`."
function write_mock_openscad(bin_dir::AbstractString, log_file::AbstractString;
                             name::AbstractString="openscad", manifold::Bool=true)
  path = joinpath(bin_dir, name)
  help_backend = manifold ?
    "  --backend arg  3D rendering backend to use: 'CGAL' or 'Manifold'" :
    "  --render       Full CGAL render"
  script = """
  #!/bin/sh
  set -u
  LOG_FILE="$log_file"
  for a in "\$@"; do
    if [ "\$a" = "--help" ]; then
      echo "Usage: openscad [options] file.scad"
      echo "$help_backend"
      exit 0
    fi
  done

  printf 'PWD=%s ARGS=%s\\n' "\$(pwd)" "\$*" >> "\$LOG_FILE"

  out=""
  fmt=""
  deps=""
  backend=""
  defs=""
  src=""
  while [ \$# -gt 0 ]; do
    case "\$1" in
      -o) out="\$2"; shift 2 ;;
      --export-format) fmt="\$2"; shift 2 ;;
      -d) deps="\$2"; shift 2 ;;
      --backend) backend="\$2"; shift 2 ;;
      -D) defs="\$defs \$2"; shift 2 ;;
      *) src="\$1"; shift ;;
    esac
  done

  if [ ! -f "\$src" ]; then
    echo "ERROR: Can't open input file '\$src'" >&2
    exit 1
  fi

  content="\$(cat "\$src")"

  # Optional sleep directive: // SLEEP 0.5
  sleep_sec="\$(sed -n 's|^// SLEEP \\(.*\\)|\\1|p' "\$src" | head -n 1)"
  if [ -n "\$sleep_sec" ]; then
    sleep "\$sleep_sec"
  fi

  # Optional diagnostics
  if grep -q '// ECHO' "\$src"; then
    echo 'ECHO: "hello", 42' >&2
  fi
  if grep -q '// WARN' "\$src"; then
    echo "WARNING: Ignoring unknown variable 'foo' in file \$src, line 3" >&2
  fi
  if grep -q '// FAIL' "\$src"; then
    echo "ERROR: Assertion 'x > 0' failed in file \$src, line 7" >&2
    exit 1
  fi
  if grep -q '// SYNTAX_ERR' "\$src"; then
    echo "Parser error in file \$src, line 2: unexpected ';'" >&2
    exit 1
  fi
  if grep -q '// NO_3MF' "\$src" && [ "\$fmt" = "3mf" ]; then
    echo "ERROR: Invalid export format '3mf'" >&2
    exit 1
  fi
  if grep -q '// 2D_ONLY' "\$src" && [ "\$fmt" != "svg" ] && [ "\$fmt" != "dxf" ]; then
    echo "ERROR: Current top level object is not a 3D object." >&2
    exit 1
  fi

  # Handle simple include <file> directives and write -d makefile deps
  inc_payload=""
  inc_deps=""
  inc_list="\$(sed -n 's|^include <\\(.*\\)>|\\1|p' "\$src")"
  if [ -n "\$inc_list" ]; then
    while IFS= read -r inc; do
      [ -z "\$inc" ] && continue
      if [ -f "\$inc" ]; then
        inc_path="\$inc"
      elif [ -f "\$(dirname "\$src")/\$inc" ]; then
        inc_path="\$(dirname "\$src")/\$inc"
      else
        echo "ERROR: Can't open include file '\$inc' in file \$src, line 1" >&2
        exit 1
      fi
      inc_payload="\$inc_payload|\$(cat "\$inc_path")"
      esc_inc="\$(printf '%s' "\$inc_path" | sed 's/ /\\\\ /g')"
      inc_deps="\${inc_deps} \\\\
  \${esc_inc}"
    done <<EOF_INC
  \$inc_list
  EOF_INC
  fi

  if [ -n "\$deps" ]; then
    esc_out="\$(printf '%s' "\$out" | sed 's/ /\\\\ /g')"
    esc_src="\$(printf '%s' "\$src" | sed 's/ /\\\\ /g')"
    printf '%s: \\\\\n  %s%s\\n' "\$esc_out" "\$esc_src" "\$inc_deps" > "\$deps"
  fi

  if [ "\$fmt" = "svg" ]; then
    printf '<svg xmlns="http://www.w3.org/2000/svg" data-backend="%s" data-defs="%s"><rect width="10" height="10"/></svg>\\n' "\$backend" "\$defs" > "\$out"
  else
    printf 'MOCK_MODEL fmt=%s backend=%s defs=%s body=%s inc=%s\\n' "\$fmt" "\$backend" "\$defs" "\$content" "\$inc_payload" > "\$out"
  fi
  exit 0
  """
  write(path, script)
  chmod(path, 0o755)
  path
end

"Poll `compile_state` until compiling finishes or timeout."
function wait_compile(slot::AbstractString; timeout::Float64=15.0, kwargs...)
  t0 = time()
  while time() - t0 < timeout
    r = compile_state(slot; kwargs...)
    !r.compiling && return r
    sleep(0.02)
  end
  compile_state(slot; kwargs...)
end

"Count logged invocations in `log_file`."
log_count(log_file::AbstractString) = isfile(log_file) ? length(readlines(log_file)) : 0

# --- Pure unit tests ---------------------------------------------------------

@testset "parse_deps: Makefile -d dependency parser" begin
  @test parse_deps("") == String[]
  @test parse_deps("no_colon_here") == String[]

  simple = "out.3mf: main.scad lib.scad\n"
  @test parse_deps(simple) == ["main.scad", "lib.scad"]

  multiline = """
  /tmp/my\\ out.3mf: \\
    /Users/me/My\\ Folder/main.scad \\
    /Users/me/lib/helper\\ file.scad \\
    /Users/me/My\\ Folder/main.scad
  """
  @test parse_deps(multiline) == [
    "/Users/me/My Folder/main.scad",
    "/Users/me/lib/helper file.scad",
  ]

  crlf = "out.stl: \\\r\n  a.scad \\\r\n  b\\ c.scad \\\r\n  a.scad\r\n"
  @test parse_deps(crlf) == ["a.scad", "b c.scad"]

  escaped_colon = "dir\\:1/out.3mf: src\\:a.scad plain.scad\n"
  @test parse_deps(escaped_colon) == ["src:a.scad", "plain.scad"]
end

@testset "parse_messages: stderr diagnostics parser" begin
  stderr_text = """
  Geometries in cache: 5
  ECHO: "hello", 42
  WARNING: Ignoring unknown variable 'foo' in file /tmp/my part.scad, line 12
  WARNING: No top level geometry to render
  ERROR: Assertion 'w > 0' failed in file box.scad, line 7
  ERROR: Current top level object is not a 3D object.
  Parser error in file a/b.scad, line 5: unexpected ';'
  Syntax error in file c.scad, line 9: invalid token
  ERROR: Parser error in file d.scad, line 3: syntax error
  Facets: 12
  Total rendering time: 0:00:00.012
  """
  msgs = parse_messages(stderr_text)
  @test length(msgs) == 8

  @test msgs[1] == ScadMessage(kind=:echo, text="\"hello\", 42", file="", line=0)
  @test msgs[2] == ScadMessage(kind=:warning, text="Ignoring unknown variable 'foo'", file="/tmp/my part.scad", line=12)
  @test msgs[3] == ScadMessage(kind=:warning, text="No top level geometry to render", file="", line=0)
  @test msgs[4] == ScadMessage(kind=:error, text="Assertion 'w > 0' failed", file="box.scad", line=7)
  @test msgs[5] == ScadMessage(kind=:error, text="Current top level object is not a 3D object.", file="", line=0)
  @test msgs[6] == ScadMessage(kind=:error, text="unexpected ';'", file="a/b.scad", line=5)
  @test msgs[7] == ScadMessage(kind=:error, text="invalid token", file="c.scad", line=9)
  @test msgs[8] == ScadMessage(kind=:error, text="syntax error", file="d.scad", line=3)

  @test isempty(parse_messages(""))
end

@testset "compile_args: CLI argument builder" begin
  args1 = compile_args("part.scad", "out.3mf", "out.d")
  @test args1 == ["-o", "out.3mf", "--export-format", "3mf", "-d", "out.d", "part.scad"]

  args2 = compile_args(
    "part.scad", "out.stl", "out.d";
    format = :stl,
    overrides = Dict{String,Any}("z_val" => [1, 2], "alpha" => "hi\"x", "flag" => true, "n" => 10),
    manifold = true,
  )
  @test args2 == [
    "-o", "out.stl",
    "--export-format", "binstl",
    "-d", "out.d",
    "--backend", "Manifold",
    "-D", "alpha=\"hi\\\"x\"",
    "-D", "flag=true",
    "-D", "n=10",
    "-D", "z_val=[1, 2]",
    "part.scad",
  ]

  @test compile_args("p.scad", "p.svg", "p.d"; format=:svg)[4] == "svg"
  @test compile_args("p.scad", "p.obj", "p.d"; format=:obj)[4] == "obj"
  @test compile_args("p.scad", "p.off", "p.d"; format=:off)[4] == "off"
  @test compile_args("p.scad", "p.dxf", "p.d"; format=:dxf)[4] == "dxf"
  @test compile_args("p.scad", "p.png", "p.d"; format=:png)[4] == "png"
end

# --- Subprocess & cache integration tests ------------------------------------

const prev_place = PLACE[]
const prev_folder = FOLDER[]

try
  root = mktempdir()
  empty_bin = mkpath(joinpath(root, "empty_bin"))
  bin_dir = mkpath(joinpath(root, "bin"))
  cap_bin = mkpath(joinpath(root, "cap_bin"))
  cache_dir = mkpath(joinpath(root, "cache"))
  work_dir = mkpath(joinpath(root, "work"))
  log_file = joinpath(root, "invocations.log")

  FOLDER[] = cache_dir

  @testset "CLI discovery & backend probing" begin
    # Empty PLACE[] directory simulates missing OpenSCAD deterministically
    PLACE[] = empty_bin
    @test program() === nothing
    @test !available()
    @test !supports_manifold()
    @test backend_name() == "CGAL"

    scad = joinpath(work_dir, "missing_cli.scad")
    write(scad, "cube(10);\n")
    res = compile_state("missing"; path=scad)
    @test !res.compiling && isempty(res.output)
    @test occursin("brew install --cask openscad@snapshot", res.problem)
    @test occursin("openscad.org", res.problem)

    # Mock with Manifold support
    mock_path = write_mock_openscad(bin_dir, log_file; manifold=true)
    PLACE[] = bin_dir
    @test program() == mock_path
    @test available()
    @test supports_manifold()
    @test backend_name() == "Manifold"

    # Swap mock script in-place to CGAL-only (different content/size/mtime -> no stale probe!)
    sleep(0.05)
    write_mock_openscad(bin_dir, log_file; manifold=false)
    @test !supports_manifold()
    @test backend_name() == "CGAL"

    # Swap back to Manifold for remaining tests
    sleep(0.05)
    write_mock_openscad(bin_dir, log_file; manifold=true)
    @test supports_manifold()
    @test backend_name() == "Manifold"

    # Capitalized OpenSCAD binary name
    cap_path = write_mock_openscad(cap_bin, log_file; name="OpenSCAD", manifold=true)
    PLACE[] = cap_bin
    @test program() == cap_path
    @test available()

    # Restore primary mock bin
    PLACE[] = bin_dir
  end

  @testset "async 3D compile, diagnostics, cache hit & cold-restart meta cache" begin
    clear_cache!()
    rm(log_file; force=true)

    scad = joinpath(work_dir, "box.scad")
    write(scad, "// ECHO\n// WARN\ncube(10);\n")

    r = wait_compile("slot_box"; path=scad)
    @test !r.compiling && !r.waiting
    @test isempty(r.problem)
    @test r.format == :threemf
    @test !r.is2d
    @test r.backend == "Manifold"
    @test isfile(r.output) && endswith(r.output, ".3mf")
    @test !isempty(r.key)
    @test scad in r.deps
    @test any(m -> m.kind == :echo && m.text == "\"hello\", 42", r.messages)
    @test any(m -> m.kind == :warning && m.line == 3, r.messages)
    @test log_count(log_file) == 1

    # Immediate cache hit: must NOT re-invoke OpenSCAD
    r2 = compile_state("slot_box"; path=scad)
    @test !r2.compiling
    @test r2.output == r.output
    @test r2.key == r.key
    @test r2.messages == r.messages
    @test log_count(log_file) == 1

    # Cold restart simulation: clear in-memory KNOWN_DEPS, still hits cache via .meta.json
    empty!(E.KNOWN_DEPS)
    r3 = compile_state("slot_box"; path=scad)
    @test !r3.compiling
    @test r3.output == r.output
    @test log_count(log_file) == 1

    # Changing -D overrides misses cache and passes overrides to binary
    r4 = wait_compile("slot_box"; path=scad, overrides=Dict("width" => 42, "label" => "A"))
    @test !r4.compiling && isempty(r4.problem)
    @test r4.output != r.output
    @test log_count(log_file) == 2
    model_txt = read(r4.output, String)
    @test occursin("label=\"A\"", model_txt)
    @test occursin("width=42", model_txt)
  end

  @testset "transitive -d dependency invalidation (edit & delete)" begin
    clear_cache!()
    rm(log_file; force=true)

    inc_dir = mkpath(joinpath(work_dir, "sub dir"))
    lib = joinpath(inc_dir, "my lib.scad")
    main_scad = joinpath(work_dir, "uses_lib.scad")
    write(lib, "module part() { cube(10); }\n")
    write(main_scad, "include <sub dir/my lib.scad>\npart();\n")

    r1 = wait_compile("slot_deps"; path=main_scad)
    @test !r1.compiling && isempty(r1.problem)
    @test isfile(r1.output)
    @test lib in r1.deps
    @test occursin("cube(10)", read(r1.output, String))
    @test log_count(log_file) == 1

    # Cache hit before edit
    @test compile_state("slot_deps"; path=main_scad).output == r1.output
    @test log_count(log_file) == 1

    # Edit dependency with exact same byte length (10 -> 20) immediately
    write(lib, "module part() { cube(20); }\n")
    r2 = wait_compile("slot_deps"; path=main_scad)
    @test !r2.compiling && isempty(r2.problem)
    @test r2.output != r1.output
    @test occursin("cube(20)", read(r2.output, String))
    @test log_count(log_file) == 2

    # Delete dependency -> cache invalidates and compile fails with error
    rm(lib)
    r3 = wait_compile("slot_deps"; path=main_scad)
    @test !r3.compiling && isempty(r3.output)
    @test !isempty(r3.problem)
    @test log_count(log_file) == 3
  end

  @testset "inline code compilation with cwd" begin
    clear_cache!()
    rm(log_file; force=true)

    cwd_dir = mkpath(joinpath(work_dir, "inline_cwd"))
    write(joinpath(cwd_dir, "helper.scad"), "module h() { sphere(5); }\n")

    code1 = "include <helper.scad>\nh();\n"
    r1 = wait_compile("slot_code"; code=code1, cwd=cwd_dir)
    @test !r1.compiling && isempty(r1.problem)
    @test isfile(r1.output)
    @test occursin("sphere(5)", read(r1.output, String))
    @test log_count(log_file) == 1

    # Cache hit on same code + cwd
    r2 = compile_state("slot_code"; code=code1, cwd=cwd_dir)
    @test !r2.compiling && r2.output == r1.output
    @test log_count(log_file) == 1

    # Different code recompiles
    code2 = "include <helper.scad>\ncube(99);\n"
    r3 = wait_compile("slot_code"; code=code2, cwd=cwd_dir)
    @test !r3.compiling && isempty(r3.problem)
    @test r3.output != r1.output
    @test log_count(log_file) == 2

    # Editing an included dependency invalidates inline code cache too
    write(joinpath(cwd_dir, "helper.scad"), "module h() { sphere(9); }\n")
    r4 = wait_compile("slot_code"; code=code1, cwd=cwd_dir)
    @test !r4.compiling && isempty(r4.problem)
    @test r4.output != r1.output
    @test occursin("sphere(9)", read(r4.output, String))
    @test log_count(log_file) == 3
  end

  @testset "2D SVG fallback and 3MF-unsupported STL fallback" begin
    clear_cache!()
    rm(log_file; force=true)

    scad_2d = joinpath(work_dir, "flat.scad")
    write(scad_2d, "// 2D_ONLY\nsquare(20);\n")

    r2d = wait_compile("slot_2d"; path=scad_2d)
    @test !r2d.compiling && isempty(r2d.problem)
    @test r2d.format == :svg
    @test r2d.is2d
    @test isfile(r2d.output) && endswith(r2d.output, ".svg")
    @test occursin("<svg", read(r2d.output, String))
    # Tried 3mf (failed) then svg (succeeded) = 2 invocations
    @test log_count(log_file) == 2

    # Subsequent lookup is a cache hit (no new invocations)
    r2d_hit = compile_state("slot_2d"; path=scad_2d)
    @test !r2d_hit.compiling && r2d_hit.output == r2d.output && r2d_hit.is2d && r2d_hit.format == :svg
    @test log_count(log_file) == 2

    # 3MF unsupported -> retries with :stl
    scad_no3mf = joinpath(work_dir, "old_scad.scad")
    write(scad_no3mf, "// NO_3MF\ncube(5);\n")

    rstl = wait_compile("slot_no3mf"; path=scad_no3mf)
    @test !rstl.compiling && isempty(rstl.problem)
    @test rstl.format == :stl
    @test !rstl.is2d
    @test isfile(rstl.output) && endswith(rstl.output, ".stl")
    @test occursin("fmt=binstl", read(rstl.output, String))
    @test log_count(log_file) == 4

    # Combined: 3MF unsupported + 2D-only -> 3mf fails -> stl fails (2D) -> svg succeeds
    scad_both = joinpath(work_dir, "old_2d.scad")
    write(scad_both, "// NO_3MF\n// 2D_ONLY\ncircle(8);\n")
    rboth = wait_compile("slot_both"; path=scad_both)
    @test !rboth.compiling && isempty(rboth.problem)
    @test rboth.format == :svg && rboth.is2d && isfile(rboth.output)
    @test log_count(log_file) == 7
  end

  @testset "error handling & failure caching" begin
    clear_cache!()
    rm(log_file; force=true)

    bad = joinpath(work_dir, "broken.scad")
    write(bad, "// SYNTAX_ERR\ncube(;\n")

    r1 = wait_compile("slot_bad"; path=bad)
    @test !r1.compiling && isempty(r1.output)
    @test !isempty(r1.problem)
    @test any(m -> m.kind == :error && m.line == 2 && m.text == "unexpected ';'", r1.messages)
    @test log_count(log_file) == 1

    # Failure is cached: second call does NOT re-invoke OpenSCAD
    r2 = compile_state("slot_bad"; path=bad)
    @test !r2.compiling && isempty(r2.output) && r2.problem == r1.problem
    @test log_count(log_file) == 1

    # Fixing the file clears failure and compiles cleanly
    write(bad, "cube(15);\n")
    r3 = wait_compile("slot_bad"; path=bad)
    @test !r3.compiling && isempty(r3.problem) && isfile(r3.output)
    @test log_count(log_file) == 2
  end

  @testset "debounce, coalescing, cancellation, and AT_ONCE concurrency" begin
    clear_cache!()
    rm(log_file; force=true)

    # Debounce waits before spawning
    deb_file = joinpath(work_dir, "deb.scad")
    write(deb_file, "cube(12);\n")
    r_wait = compile_state("slot_deb"; path=deb_file, debounce=0.25)
    @test r_wait.compiling && r_wait.waiting
    @test log_count(log_file) == 0
    sleep(0.05)
    pump!()
    @test log_count(log_file) == 0

    r_done = wait_compile("slot_deb"; path=deb_file, debounce=0.25)
    @test !r_done.compiling && isfile(r_done.output)
    @test log_count(log_file) == 1

    # Coalescing: slow job superseded by fast job on same slot
    slow = joinpath(work_dir, "slow.scad")
    fast = joinpath(work_dir, "fast.scad")
    write(slow, "// SLEEP 5\ncube(1);\n")
    write(fast, "cube(2);\n")

    r_slow = compile_state("slot_coal"; path=slow)
    @test r_slow.compiling && !r_slow.waiting
    t0 = time()
    r_fast = wait_compile("slot_coal"; path=fast)
    elapsed = time() - t0
    @test !r_fast.compiling && isempty(r_fast.problem) && isfile(r_fast.output)
    @test occursin("cube(2)", read(r_fast.output, String))
    @test elapsed < 3.0

    # Explicit cancel! and stop_all!
    r_slow2 = compile_state("slot_cancel"; path=slow)
    @test r_slow2.compiling
    cancel!("slot_cancel")
    @test !haskey(E.JOBS, "slot_cancel")

    # Concurrency limit AT_ONCE = 2: 3 slow jobs -> 2 running, 1 waiting
    slow_files = [joinpath(work_dir, "par_$i.scad") for i in 1:3]
    for (i, p) in enumerate(slow_files)
      write(p, "// SLEEP 0.4\ncube($i);\n")
    end
    states = [compile_state("par_$i"; path=slow_files[i]) for i in 1:3]
    @test count(s -> s.compiling && !s.waiting, states) == 2
    @test count(s -> s.compiling && s.waiting, states) == 1

    results = [wait_compile("par_$i"; path=slow_files[i]) for i in 1:3]
    @test all(r -> !r.compiling && isempty(r.problem) && isfile(r.output), results)

    # Cache hit on same slot cancels an obsolete running job
    r_run = compile_state("slot_hit_cancel"; path=slow)
    @test r_run.compiling && haskey(E.JOBS, "slot_hit_cancel")
    r_hit = compile_state("slot_hit_cancel"; path=fast)
    @test !r_hit.compiling && isfile(r_hit.output)
    @test !haskey(E.JOBS, "slot_hit_cancel")

    # Cache trimming removes oldest models and paired .meta.json
    E.trim!(2)
    remaining_models = filter(f -> (endswith(f, ".3mf") || endswith(f, ".stl") || endswith(f, ".svg")) &&
                                   !occursin(".part.", basename(f)), readdir(cache_dir; join=true))
    @test length(remaining_models) == 2

    stop_all!()
    @test isempty(E.JOBS)
  end

  @testset "clear_cache! removes cached files and resets maps" begin
    @test !isempty(readdir(cache_dir))
    clear_cache!()
    @test isempty(readdir(cache_dir))
    @test isempty(E.JOBS)
    @test isempty(E.KNOWN_DEPS)
    @test isempty(E.FAILED)
  end

  @testset "export_model: synchronous one-shot export" begin
    rm(log_file; force=true)
    exp_dir = mkpath(joinpath(work_dir, "exports"))
    src = joinpath(work_dir, "export_src.scad")
    write(src, "// ECHO\ncube(30);\n")

    # Format inferred from extension
    for (fname, expected_fmt) in [("out.stl", "binstl"), ("out.3mf", "3mf"), ("out.obj", "obj"), ("out.png", "png")]
      outp = joinpath(exp_dir, fname)
      res = export_model(outp; path=src, overrides=Dict("k" => 7))
      @test res.ok
      @test res.path == abspath(outp)
      @test isempty(res.problem)
      @test any(m -> m.kind == :echo, res.messages)
      @test isfile(outp)
      txt = read(outp, String)
      @test occursin("fmt=$expected_fmt", txt)
      @test occursin("k=7", txt)
    end

    # Inline code + cwd + .svg extension
    out_svg = joinpath(exp_dir, "shape.svg")
    res_svg = export_model(out_svg; code="// 2D_ONLY\ncircle(10);\n", cwd=work_dir)
    @test res_svg.ok && isfile(out_svg) && occursin("<svg", read(out_svg, String))

    # Failure returns ok=false with parsed messages
    fail_src = joinpath(work_dir, "exp_fail.scad")
    write(fail_src, "// FAIL\ncube(1);\n")
    res_fail = export_model(joinpath(exp_dir, "nope.stl"); path=fail_src)
    @test !res_fail.ok
    @test !isempty(res_fail.problem)
    @test any(m -> m.kind == :error && m.line == 7, res_fail.messages)

    # Unknown extension
    res_unk = export_model(joinpath(exp_dir, "bad.xyz"); path=src)
    @test !res_unk.ok && !isempty(res_unk.problem)

    # Timeout
    slow_exp = joinpath(work_dir, "slow_exp.scad")
    write(slow_exp, "// SLEEP 5\ncube(1);\n")
    t0 = time()
    res_to = export_model(joinpath(exp_dir, "timeout.stl"); path=slow_exp, timeout=0.25)
    @test !res_to.ok
    @test occursin("timed out", lowercase(res_to.problem))
    @test time() - t0 < 3.0

    # Missing CLI
    PLACE[] = empty_bin
    res_no = export_model(joinpath(exp_dir, "nocli.stl"); path=src)
    @test !res_no.ok && occursin("openscad", lowercase(res_no.problem))
    PLACE[] = bin_dir

    # export_model omits -d flag
    log_lines = readlines(log_file)
    @test !isempty(log_lines)
    @test all(line -> !occursin(" -d ", line), log_lines)
  end

  @testset "review regression cases: trim!, debounce flush, missing-file cancel, cold-restart dep invalidation, resolve_deps" begin
    clear_cache!()
    rm(log_file; force=true)

    # 1. Cold-restart dep invalidation (also exercises include filename containing 'n' for POSIX IFS)
    cold_dir = mkpath(joinpath(work_dir, "cold_deps"))
    common_lib = joinpath(cold_dir, "common plugin.scad")
    cold_main = joinpath(cold_dir, "entry.scad")
    write(common_lib, "module pin() { cube(11); }\n")
    write(cold_main, "include <common plugin.scad>\npin();\n")

    rc1 = wait_compile("slot_cold"; path=cold_main)
    @test !rc1.compiling && isempty(rc1.problem)
    @test common_lib in rc1.deps
    @test occursin("cube(11)", read(rc1.output, String))
    @test log_count(log_file) == 1

    # Simulate restart by clearing KNOWN_DEPS, then edit the dependency
    empty!(E.KNOWN_DEPS)
    write(common_lib, "module pin() { cube(22); }\n")
    rc2 = wait_compile("slot_cold"; path=cold_main)
    @test !rc2.compiling && isempty(rc2.problem)
    @test rc2.output != rc1.output
    @test occursin("cube(22)", read(rc2.output, String))
    @test log_count(log_file) == 2

    # 2. Debounce flush: queued with long debounce, flushed immediately with debounce=0.0
    flush_file = joinpath(work_dir, "flush_deb.scad")
    write(flush_file, "cube(33);\n")
    rf_wait = compile_state("slot_flush"; path=flush_file, debounce=5.0)
    @test rf_wait.compiling && rf_wait.waiting
    @test log_count(log_file) == 2
    t0 = time()
    rf_done = wait_compile("slot_flush"; path=flush_file, debounce=0.0)
    @test !rf_done.compiling && isempty(rf_done.problem) && isfile(rf_done.output)
    @test time() - t0 < 2.0
    @test log_count(log_file) == 3

    # 3. Missing-file & empty-path early returns cancel obsolete slot job
    slow_file = joinpath(work_dir, "slow_cancel.scad")
    write(slow_file, "// SLEEP 5\ncube(44);\n")
    rs1 = compile_state("slot_miss"; path=slow_file)
    @test rs1.compiling && haskey(E.JOBS, "slot_miss")
    rmiss = compile_state("slot_miss"; path=joinpath(work_dir, "does_not_exist.scad"))
    @test !rmiss.compiling && !isempty(rmiss.problem)
    @test !haskey(E.JOBS, "slot_miss")

    rs2 = compile_state("slot_empty"; path=slow_file)
    @test rs2.compiling && haskey(E.JOBS, "slot_empty")
    rempty = compile_state("slot_empty"; path="")
    @test !rempty.compiling && !isempty(rempty.problem)
    @test !haskey(E.JOBS, "slot_empty")

    # 4. resolve_deps matches build_cmd on nonexistent cwd
    missing_cwd = joinpath(work_dir, "no_such_dir")
    @test E.resolve_deps(["rel.scad"], missing_cwd) == [abspath("rel.scad")]
    @test E.resolve_deps(["rel.scad"], cold_dir) == [normpath(joinpath(cold_dir, "rel.scad"))]

    # 5. trim! prunes orphaned .meta.json and src_*.scad while protecting active jobs
    clear_cache!()
    for i in 1:5
      write(joinpath(cache_dir, "orphan_$(i).meta.json"), "{\"deps\":[]}")
      write(joinpath(cache_dir, "src_old_$(i).scad"), "cube($(i));\n")
      sleep(0.02)
    end
    # Start an active inline job whose src_*.scad must NOT be pruned even at limit=1
    r_active = compile_state("slot_trim_active"; code="// SLEEP 2\ncube(77);\n", cwd=work_dir)
    @test r_active.compiling && haskey(E.JOBS, "slot_trim_active")
    active_job = E.JOBS["slot_trim_active"]
    @test isfile(active_job.src)
    # Also create a meta file matching the active job's base_key to verify protection
    active_base_meta = E.meta_path(active_job.base_key)
    write(active_base_meta, "{\"deps\":[]}")

    E.trim!(2)
    remaining_orphans = filter(f -> startswith(basename(f), "orphan_") && endswith(f, ".meta.json"),
                               readdir(cache_dir; join=true))
    remaining_old_srcs = filter(f -> startswith(basename(f), "src_old_") && endswith(f, ".scad"),
                                readdir(cache_dir; join=true))
    @test length(remaining_orphans) == 2
    @test length(remaining_old_srcs) == 2
    @test isfile(active_job.src)
    @test isfile(active_base_meta)

    stop_all!()
    @test isempty(E.JOBS)
  end
finally
  stop_all!()
  PLACE[] = prev_place
  FOLDER[] = prev_folder
end
