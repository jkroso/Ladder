# Tests for .lad Project.toml dependency sync, rollback, sysimage drift checks (app/env.jl),
# and community-package extension precompilation/caching (app/ext_cache.jl).
# Run with `julia -O0 --project=. test/ext_deps_test.jl`.

using Kip
import Colors, Pkg, SHA, TOML
include("../app/env.jl")
include("../app/ext_cache.jl")
using Test

const dates_uuid = "ade2ca70-3891-5945-98fb-dc099432e06a"
const toml_uuid = "fa267f1f-6049-4f14-aa54-33bafae1ed76"

"Create a minimal local Julia package at `dir` with `name`, `uuid`, and `version`"
make_mock_pkg(dir, name, uuid; version="1.2.3", body="hello() = :hello_from_mock") = begin
  mkpath(joinpath(dir, "src"))
  write(joinpath(dir, "Project.toml"), """
  name = "$name"
  uuid = "$uuid"
  version = "$version"
  """)
  write(joinpath(dir, "src", "$name.jl"), """
  module $name
  $body
  end
  """)
  dir
end

@testset "read_ext_project parses extension Project.toml and JuliaProject.toml" begin
  dir = mktempdir()

  # No project file
  @test read_ext_project(dir) === nothing

  # Project.toml without [deps]
  nodeps = joinpath(dir, "nodeps")
  mkpath(nodeps)
  write(joinpath(nodeps, "Project.toml"), "name = \"NoDeps\"\n")
  @test read_ext_project(nodeps) === nothing

  # Project.toml with empty [deps]
  emptydeps = joinpath(dir, "emptydeps")
  mkpath(emptydeps)
  write(joinpath(emptydeps, "Project.toml"), "[deps]\n")
  @test read_ext_project(emptydeps) === nothing

  # Corrupt TOML returns nothing
  corrupt = joinpath(dir, "corrupt")
  mkpath(corrupt)
  write(joinpath(corrupt, "Project.toml"), "not valid = = [ toml")
  @test read_ext_project(corrupt) === nothing

  # Valid Project.toml with deps, compat (including invalid/non-string filtered out), sources
  valid = joinpath(dir, "valid")
  mkpath(valid)
  pkg_uuid = "11111111-2222-4333-8444-555555555555"
  write(joinpath(valid, "Project.toml"), """
  [deps]
  MockPkg = "$pkg_uuid"

  [compat]
  MockPkg = "1"
  BadSemver = "not-a-semver"
  BadType = 42

  [sources]
  MockPkg = {path = "../MockPkg"}
  """)
  info = read_ext_project(valid)
  @test info !== nothing
  @test info.path == joinpath(valid, "Project.toml")
  @test info.deps == Dict("MockPkg" => pkg_uuid)
  @test info.deps isa Dict{String,String}
  @test info.compat == Dict{String,Any}("MockPkg" => "1")
  @test !haskey(info.compat, "BadSemver")
  @test !haskey(info.compat, "BadType")
  @test info.sources == Dict{String,Any}("MockPkg" => Dict{String,Any}("path" => "../MockPkg"))

  # JuliaProject.toml takes precedence over Project.toml
  both = joinpath(dir, "both")
  mkpath(both)
  other_uuid = "22222222-3333-4444-8555-666666666666"
  write(joinpath(both, "Project.toml"), "[deps]\nFromProject = \"$pkg_uuid\"\n")
  write(joinpath(both, "JuliaProject.toml"), "[deps]\nFromJuliaProject = \"$other_uuid\"\n")
  info_jp = read_ext_project(both)
  @test info_jp !== nothing
  @test info_jp.path == joinpath(both, "JuliaProject.toml")
  @test info_jp.deps == Dict("FromJuliaProject" => other_uuid)
end

@testset "dep_satisfied checks direct LOAD_PATH resolution, loaded modules, and stdlibs" begin
  @test !dep_satisfied("BadUUID", "not-a-valid-uuid")
  @test dep_satisfied("Dates", dates_uuid)
  @test dep_satisfied("TOML", toml_uuid)
  @test !dep_satisfied("NonExistentExtPkg", "99999999-8888-4777-8666-555555555555")
  # Mismatched UUID for a real stdlib returns false
  @test !dep_satisfied("Dates", "99999999-8888-4777-8666-555555555555")

  # A loaded transitive module NOT directly listed on LOAD_PATH must NOT be treated as satisfied
  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  saved_depot = copy(DEPOT_PATH)
  saved_offline = Pkg.OFFLINE_MODE[]
  Pkg.offline(true)
  try
    dir = realpath(mktempdir())
    pushfirst!(DEPOT_PATH, joinpath(dir, "depot"))
    trans_uuid = "77777777-6666-4555-8444-333333333333"
    trans_dir = make_mock_pkg(joinpath(dir, "TransitiveOnlyPkg"), "TransitiveOnlyPkg", trans_uuid; version="0.1.0")
    loader_env = joinpath(dir, "loader_env")
    builtin_env = joinpath(dir, "builtin_env")
    mkpath(builtin_env)
    write(joinpath(builtin_env, "Project.toml"), "")
    activate_stacked_env!(loader_env, builtin_env)
    Pkg.develop([Pkg.PackageSpec(; name="TransitiveOnlyPkg", uuid=Base.UUID(trans_uuid), path=trans_dir)]; io=IOBuffer())
    ident = Base.identify_package("TransitiveOnlyPkg")
    @test ident == Base.PkgId(Base.UUID(trans_uuid), "TransitiveOnlyPkg")
    Base.require(ident)
    @test haskey(Base.loaded_modules, ident)
    @test dep_satisfied("TransitiveOnlyPkg", trans_uuid)

    # Switch to a fresh stacked env that does NOT list TransitiveOnlyPkg in [deps]
    empty_user = joinpath(dir, "empty_user")
    activate_stacked_env!(empty_user, builtin_env)
    @test haskey(Base.loaded_modules, ident)
    @test !dep_satisfied("TransitiveOnlyPkg", trans_uuid)
  finally
    copy!(LOAD_PATH, saved_load_path)
    Base.ACTIVE_PROJECT[] = saved_active
    copy!(DEPOT_PATH, saved_depot)
    Pkg.offline(saved_offline)
  end
end

@testset "ext_package_spec builds PackageSpec honoring [sources]" begin
  root = realpath(mktempdir())
  ext_dir = joinpath(root, "real", "MyExt.lad")
  mkpath(ext_dir)
  uuid = "11111111-2222-4333-8444-555555555555"

  # Plain registry package
  s_reg = ext_package_spec("Foo", uuid, Dict{String,Any}(), ext_dir)
  @test s_reg.name == "Foo"
  @test s_reg.uuid == Base.UUID(uuid)
  @test s_reg.path === nothing
  @test s_reg.url === nothing

  # Relative path resolved against ext_dir
  s_rel = ext_package_spec("Foo", uuid, Dict("Foo" => Dict("path" => "../LocalFoo")), ext_dir)
  @test s_rel.path == normpath(joinpath(ext_dir, "../LocalFoo"))
  @test isabspath(s_rel.path)

  # Symlinked ext_dir resolves relative path against realpath(ext_dir)
  link_parent = joinpath(root, "links")
  mkpath(link_parent)
  symlink_ext = joinpath(link_parent, "Linked.lad")
  symlink(ext_dir, symlink_ext)
  s_sym = ext_package_spec("Foo", uuid, Dict("Foo" => Dict("path" => "../LocalFoo")), symlink_ext)
  @test s_sym.path == normpath(joinpath(ext_dir, "../LocalFoo"))

  # Absolute path preserved
  abs_p = joinpath(ext_dir, "AbsFoo")
  s_abs = ext_package_spec("Foo", uuid, Dict("Foo" => Dict("path" => abs_p)), ext_dir)
  @test s_abs.path == abs_p

  # URL with rev and subdir
  s_url = ext_package_spec("Foo", uuid, Dict("Foo" => Dict(
    "url" => "https://example.com/Foo.jl.git",
    "rev" => "v1.0.0",
    "subdir" => "packages/Foo",
  )), ext_dir)
  @test s_url.path === nothing
  @test s_url.url == "https://example.com/Foo.jl.git"
  @test s_url.rev == "v1.0.0"
  @test s_url.subdir == "packages/Foo"

  # URL without rev or subdir
  s_url_min = ext_package_spec("Foo", uuid, Dict("Foo" => Dict(
    "url" => "https://example.com/Foo.jl.git",
  )), ext_dir)
  @test s_url_min.url == "https://example.com/Foo.jl.git"
  @test s_url_min.rev === nothing
  @test s_url_min.subdir === nothing

  # rev / subdir without url (e.g. registered package pinned to branch/subdir)
  s_rev_only = ext_package_spec("Foo", uuid, Dict("Foo" => Dict("rev" => "main")), ext_dir)
  @test s_rev_only.url === nothing
  @test s_rev_only.rev == "main"
  @test s_rev_only.subdir === nothing

  s_rev_sub = ext_package_spec("Foo", uuid, Dict("Foo" => Dict("rev" => "dev", "subdir" => "sub")), ext_dir)
  @test s_rev_sub.url === nothing
  @test s_rev_sub.rev == "dev"
  @test s_rev_sub.subdir == "sub"
end

@testset "merge_ext_compat! validates semver and preserves existing compat entries" begin
  dir = mktempdir()
  proj = joinpath(dir, "Project.toml")
  write(proj, """
  [compat]
  Existing = "0.5"

  [deps]
  Existing = "11111111-1111-4111-8111-111111111111"
  Good = "22222222-2222-4222-8222-222222222222"
  BadStr = "33333333-3333-4333-8333-333333333333"
  BadNum = "44444444-4444-4444-8444-444444444444"
  """)
  needed = [
    ("Existing", "11111111-1111-4111-8111-111111111111"),
    ("Good", "22222222-2222-4222-8222-222222222222"),
    ("BadStr", "33333333-3333-4333-8333-333333333333"),
    ("BadNum", "44444444-4444-4444-8444-444444444444"),
  ]
  ext_compat = Dict{String,Any}(
    "Existing" => "9.0",
    "Good" => "^1.2, 2",
    "BadStr" => "not-a-valid-semver",
    "BadNum" => 123,
  )
  @test merge_ext_compat!(proj, needed, ext_compat)
  parsed = TOML.parsefile(proj)
  @test parsed["compat"] == Dict("Existing" => "0.5", "Good" => "^1.2, 2")
  # Project.toml remains valid for Pkg
  cache = Pkg.Types.EnvCache(proj)
  @test haskey(cache.project.compat, "Good")
  @test !haskey(cache.project.compat, "BadStr")
  @test !haskey(cache.project.compat, "BadNum")

  # Only invalid entries -> returns false and does not rewrite
  before = read(proj)
  @test !merge_ext_compat!(proj, [("BadStr", "33333333-3333-4333-8333-333333333333")], Dict("BadStr" => "nope", "BadNum" => 1))
  @test read(proj) == before
end

@testset "ensure_ext_deps! is a no-op without Project.toml or with only stdlib/builtin deps" begin
  dir = realpath(mktempdir())
  user_env = joinpath(dir, "user_env")

  # No Project.toml -> returns false, does not create user_env
  empty_ext = joinpath(dir, "Empty.lad")
  mkpath(empty_ext)
  called = String[]
  @test !ensure_ext_deps!(empty_ext; user_env, on_status=name -> push!(called, name))
  @test isempty(called)
  @test !isdir(user_env)

  # Only stdlib / built-in deps -> returns false, does not touch user_env
  stdlib_ext = joinpath(dir, "StdlibOnly.lad")
  mkpath(stdlib_ext)
  write(joinpath(stdlib_ext, "Project.toml"), """
  [deps]
  Dates = "$dates_uuid"
  TOML = "$toml_uuid"
  """)
  @test !ensure_ext_deps!(stdlib_ext; user_env, on_status=name -> push!(called, name))
  @test isempty(called)
  @test !isdir(user_env)
end

@testset "ensure_ext_deps! installs local mock package offline into stacked user_env" begin
  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  saved_depot = copy(DEPOT_PATH)
  saved_offline = Pkg.OFFLINE_MODE[]
  Pkg.offline(true)
  try
    dir = realpath(mktempdir())
    pushfirst!(DEPOT_PATH, joinpath(dir, "depot"))

    user_env = joinpath(dir, "user_env")
    builtin_env = joinpath(dir, "builtin_env")
    mkpath(builtin_env)
    write(joinpath(builtin_env, "Project.toml"), "")
    activate_stacked_env!(user_env, builtin_env)

    mock_uuid = "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d"
    make_mock_pkg(joinpath(dir, "MockExtPkg"), "MockExtPkg", mock_uuid; version="1.2.3")

    ext_dir = joinpath(dir, "Demo.lad")
    mkpath(ext_dir)
    write(joinpath(ext_dir, "Project.toml"), """
    [deps]
    Dates = "$dates_uuid"
    MockExtPkg = "$mock_uuid"

    [compat]
    MockExtPkg = "1"
    Dates = "1.11"

    [sources]
    MockExtPkg = {path = "../MockExtPkg"}
    """)

    statuses = String[]
    @test ensure_ext_deps!(ext_dir * "/"; user_env, on_status=name -> push!(statuses, name))
    @test statuses == ["Demo.lad"]

    # Project.toml and Manifest.toml written, compat merged only for newly added pkg
    proj_path = joinpath(user_env, "Project.toml")
    manifest_path = joinpath(user_env, "Manifest.toml")
    @test isfile(proj_path)
    @test isfile(manifest_path)
    proj = TOML.parsefile(proj_path)
    @test proj["deps"]["MockExtPkg"] == mock_uuid
    @test !haskey(proj["deps"], "Dates")
    @test proj["compat"]["MockExtPkg"] == "1"
    @test !haskey(proj["compat"], "Dates")

    # Second call is a no-op (even before Base.require loads it into Base.loaded_modules)
    @test !ensure_ext_deps!(ext_dir; user_env, on_status=name -> push!(statuses, name))
    @test statuses == ["Demo.lad"]

    # Package resolves and loads cleanly
    ident = Base.identify_package("MockExtPkg")
    @test ident == Base.PkgId(Base.UUID(mock_uuid), "MockExtPkg")
    mod = Base.require(ident)
    @test Base.invokelatest(mod.hello) == :hello_from_mock

    # Third call (now in Base.loaded_modules) is still a no-op
    @test !ensure_ext_deps!(ext_dir; user_env, on_status=name -> push!(statuses, name))
    @test statuses == ["Demo.lad"]

    # Second extension into same user_env preserves existing deps/compat and does not overwrite existing compat
    mock2_uuid = "a2b3c4d5-e6f7-4a8b-8c9d-1e2f3a4b5c6d"
    make_mock_pkg(joinpath(dir, "MockExtPkgTwo"), "MockExtPkgTwo", mock2_uuid; version="2.1.0")
    # Pre-seed MockExtPkgTwo in Project.toml [deps] + [compat] without Manifest entry (simulating missing manifest)
    proj_cur = TOML.parsefile(proj_path)
    proj_cur["deps"]["MockExtPkgTwo"] = mock2_uuid
    proj_cur["compat"]["MockExtPkgTwo"] = "2.1"
    write(proj_path, sprint(io -> TOML.print(io, proj_cur; sorted=true)))

    ext2_dir = joinpath(dir, "DemoTwo.lad")
    mkpath(ext2_dir)
    write(joinpath(ext2_dir, "Project.toml"), """
    [deps]
    MockExtPkg = "$mock_uuid"
    MockExtPkgTwo = "$mock2_uuid"

    [compat]
    MockExtPkg = "99"
    MockExtPkgTwo = "2"

    [sources]
    MockExtPkg = {path = "../MockExtPkg"}
    MockExtPkgTwo = {path = "../MockExtPkgTwo"}
    """)
    custom_lock = ReentrantLock()
    @test ensure_ext_deps!(ext2_dir; user_env, pkg_lock=custom_lock, on_status=name -> push!(statuses, name))
    @test statuses == ["Demo.lad", "DemoTwo.lad"]
    proj_after = TOML.parsefile(proj_path)
    @test proj_after["compat"]["MockExtPkg"] == "1"
    @test proj_after["compat"]["MockExtPkgTwo"] == "2.1"
    @test Base.locate_package(Base.identify_package("MockExtPkgTwo")) !== nothing
  finally
    copy!(LOAD_PATH, saved_load_path)
    Base.ACTIVE_PROJECT[] = saved_active
    copy!(DEPOT_PATH, saved_depot)
    Pkg.offline(saved_offline)
  end
end

@testset "ensure_ext_deps! rolls back Project.toml and Manifest.toml on failure" begin
  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  saved_depot = copy(DEPOT_PATH)
  saved_offline = Pkg.OFFLINE_MODE[]
  Pkg.offline(true)
  try
    dir = realpath(mktempdir())
    pushfirst!(DEPOT_PATH, joinpath(dir, "depot"))

    # Case 1: Pre-existing Project.toml and Manifest.toml restored byte-for-byte
    user_env = joinpath(dir, "user_env")
    builtin_env = joinpath(dir, "builtin_env")
    mkpath(builtin_env)
    write(joinpath(builtin_env, "Project.toml"), "")
    activate_stacked_env!(user_env, builtin_env)

    existing_uuid = "b1b2b3b4-c5c6-4d7d-8e8e-9f9f0a0a1b1b"
    make_mock_pkg(joinpath(dir, "ExistingPkg"), "ExistingPkg", existing_uuid; version="1.0.0")
    ok_ext = joinpath(dir, "Ok.lad")
    mkpath(ok_ext)
    write(joinpath(ok_ext, "Project.toml"), """
    [deps]
    ExistingPkg = "$existing_uuid"

    [sources]
    ExistingPkg = {path = "../ExistingPkg"}
    """)
    @test ensure_ext_deps!(ok_ext; user_env)

    proj_path = joinpath(user_env, "Project.toml")
    manifest_path = joinpath(user_env, "Manifest.toml")
    # Append a comment so we verify exact byte-for-byte rollback, not just TOML equivalence
    write(proj_path, read(proj_path, String) * "# sentinel-comment\n")
    proj_before = read(proj_path)
    manifest_before = read(manifest_path)

    # Extension with a nonexistent local path
    broken_ext = joinpath(dir, "Broken.lad")
    mkpath(broken_ext)
    write(joinpath(broken_ext, "Project.toml"), """
    [deps]
    MissingLocalPkg = "cccccccc-dddd-4eee-8fff-000000000001"

    [compat]
    MissingLocalPkg = "1"

    [sources]
    MissingLocalPkg = {path = "../DoesNotExist"}
    """)

    active_before = Base.ACTIVE_PROJECT[]
    err = try
      ensure_ext_deps!(broken_ext; user_env)
      nothing
    catch e
      e
    end
    @test err isa ErrorException
    @test occursin("Broken.lad", err.msg)
    @test read(proj_path) == proj_before
    @test read(manifest_path) == manifest_before
    @test Base.ACTIVE_PROJECT[] == active_before

    # Case 2: Partial batch where dev_specs succeeds but add_specs fails offline -> full rollback
    good_uuid = "d1d2d3d4-e5e6-4f7f-8a8a-9b9b0c0c1d1d"
    make_mock_pkg(joinpath(dir, "GoodPkg"), "GoodPkg", good_uuid; version="1.0.0")
    partial_ext = joinpath(dir, "PartialFail.lad")
    mkpath(partial_ext)
    write(joinpath(partial_ext, "Project.toml"), """
    [deps]
    GoodPkg = "$good_uuid"
    UnregisteredGhost = "eeeeeeee-ffff-4aaa-8bbb-000000000002"

    [sources]
    GoodPkg = {path = "../GoodPkg"}
    """)

    err2 = try
      ensure_ext_deps!(partial_ext; user_env)
      nothing
    catch e
      e
    end
    @test err2 isa ErrorException
    @test occursin("PartialFail.lad", err2.msg)
    @test read(proj_path) == proj_before
    @test read(manifest_path) == manifest_before
    @test Base.ACTIVE_PROJECT[] == active_before

    # Case 3: Fresh user_env without Project.toml or Manifest.toml -> both removed on failure
    fresh_env = joinpath(dir, "fresh_user_env")
    mkpath(fresh_env)
    err3 = try
      ensure_ext_deps!(broken_ext; user_env=fresh_env)
      nothing
    catch e
      e
    end
    @test err3 isa ErrorException
    @test !isfile(joinpath(fresh_env, "Project.toml"))
    @test !isfile(joinpath(fresh_env, "Manifest.toml"))
    @test Base.ACTIVE_PROJECT[] == active_before
  finally
    copy!(LOAD_PATH, saved_load_path)
    Base.ACTIVE_PROJECT[] = saved_active
    copy!(DEPOT_PATH, saved_depot)
    Pkg.offline(saved_offline)
  end
end

@testset "check_sysimage_drift and loaded_package_versions" begin
  # loaded_package_versions excludes stdlibs and returns Dict{Base.UUID,VersionNumber}
  loaded = loaded_package_versions()
  @test loaded isa Dict{Base.UUID,VersionNumber}
  @test !haskey(loaded, Base.UUID(dates_uuid))
  @test !haskey(loaded, Base.UUID(toml_uuid))

  dir = mktempdir()
  missing_manifest = joinpath(dir, "Missing.toml")
  loaded_mock = Dict(
    Base.UUID("11111111-1111-4111-8111-111111111111") => v"1.4.2",
    Base.UUID("22222222-2222-4222-8222-222222222222") => v"2.1.0",
    Base.UUID("33333333-3333-4333-8333-333333333333") => v"0.5.0",
  )

  # Missing manifest
  @test isempty(check_sysimage_drift(missing_manifest, loaded_mock))

  # Empty manifest
  empty_manifest = joinpath(dir, "Empty.toml")
  write(empty_manifest, "")
  @test isempty(check_sysimage_drift(empty_manifest, loaded_mock))

  # Corrupt manifest
  corrupt_manifest = joinpath(dir, "Corrupt.toml")
  write(corrupt_manifest, "not valid = = [ toml")
  @test isempty(check_sysimage_drift(corrupt_manifest, loaded_mock))

  # Manifest with same major (exact, minor diff, patch diff) -> no warnings
  same_major = joinpath(dir, "SameMajor.toml")
  write(same_major, """
  manifest_format = "2.0"

  [[deps.PkgExact]]
  uuid = "11111111-1111-4111-8111-111111111111"
  version = "1.4.2"

  [[deps.PkgMinorDiff]]
  uuid = "22222222-2222-4222-8222-222222222222"
  version = "2.9.5"

  [[deps.PkgZeroMinorDiff]]
  uuid = "33333333-3333-4333-8333-333333333333"
  version = "0.8.1"

  [[deps.UnloadedPkg]]
  uuid = "44444444-4444-4444-8444-444444444444"
  version = "9.0.0"
  """)
  @test isempty(check_sysimage_drift(same_major, loaded_mock))

  # Manifest with major-version mismatches -> emits clear warnings
  drift_manifest = joinpath(dir, "Drift.toml")
  write(drift_manifest, """
  manifest_format = "2.0"

  [[deps.AlphaPkg]]
  uuid = "11111111-1111-4111-8111-111111111111"
  version = "2.0.0"

  [[deps.BetaPkg]]
  uuid = "22222222-2222-4222-8222-222222222222"
  version = "2.3.4"

  [[deps.GammaPkg]]
  uuid = "33333333-3333-4333-8333-333333333333"
  version = "1.0.0"
  """)
  warnings = check_sysimage_drift(drift_manifest, loaded_mock)
  @test warnings == [
    "AlphaPkg: resolved v2.0.0 in user env, but Ladder's image has v1.4.2 loaded",
    "GammaPkg: resolved v1.0.0 in user env, but Ladder's image has v0.5.0 loaded",
  ]

  # BUILTIN_PACKAGE_VERSIONS merges into loaded_package_versions() and triggers check_sysimage_drift
  saved_builtin_vers = copy(BUILTIN_PACKAGE_VERSIONS[])
  try
    synth_uuid = Base.UUID("99998888-7777-4666-8555-444433332222")
    BUILTIN_PACKAGE_VERSIONS[] = Dict(synth_uuid => v"1.3.0")
    merged = loaded_package_versions()
    @test merged[synth_uuid] == v"1.3.0"
    synth_manifest = joinpath(dir, "SynthDrift.toml")
    write(synth_manifest, """
    manifest_format = "2.0"

    [[deps.BakedInPkg]]
    uuid = "$synth_uuid"
    version = "2.0.0"
    """)
    synth_warnings = check_sysimage_drift(synth_manifest, merged)
    @test synth_warnings == [
      "BakedInPkg: resolved v2.0.0 in user env, but Ladder's image has v1.3.0 loaded",
    ]
  finally
    BUILTIN_PACKAGE_VERSIONS[] = saved_builtin_vers
  end
end

# ---------------------------------------------------------------------------
# app/ext_cache.jl tests
# ---------------------------------------------------------------------------

@testset "ext_graph scans @use, using, and import while skipping relative and builtin modules" begin
  dir = realpath(mktempdir())
  ext_dir = joinpath(dir, "ScanDemo.lad")
  mkpath(ext_dir)
  write(joinpath(ext_dir, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(ext_dir, "helper.jl"), """
  @use Dates: Date
  using Alpha
  using Beta: x, y
  using Gamma, Delta
  using Epsilon.Sub: thing
  import Zeta as Z
  import Eta.Sub as ES
  import Qux.Sub: item
  import Theta, Iota as I
  module InnerSub
    using SubPkg
  end
  const QUOTED_EX = :(using QuotedExamplePkg)
  const QUOTED_BLK = quote
    using QuotedBlockPkg
  end
  using .Host
  using ..Parent
  using .Host: f
  import .Mod: g
  import ..Mod as M
  using Base, Core, Main, Kip
  import Base: show
  """)
  write(joinpath(ext_dir, "view.jl"), """
  @use "./host" ladder
  @use "./helper"
  @use Colors
  @use Base
  @use Kip
  __init__() = nothing
  """)
  write(joinpath(ext_dir, "main.jl"), """
  @use "./host" ladder
  start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
  """)

  g = ext_graph(ext_dir)
  @test g !== nothing
  @test g.pkgs == sort!(["Alpha", "Beta", "Colors", "Dates", "Delta", "Epsilon", "Eta", "Gamma", "Iota", "Qux", "SubPkg", "Theta", "Zeta"])
  for skipped in ("Host", "Parent", "Mod", "Base", "Core", "Main", "Kip", ".", "QuotedExamplePkg", "QuotedBlockPkg")
    @test !(skipped in g.pkgs)
  end
end

@testset "_ext_pkg_uuid resolves across loaded modules, LOAD_PATH, user_env, and builtin_env" begin
  dir = realpath(mktempdir())
  user_env = joinpath(dir, "user_env")
  builtin_env = joinpath(dir, "builtin_env")
  mkpath(user_env)
  mkpath(builtin_env)

  user_uuid = "11112222-3333-4444-8555-666677778888"
  manifest_only_uuid = "22223333-4444-4555-8666-777788889999"
  builtin_only_uuid = "33334444-5555-4666-8777-888899990000"

  write(joinpath(user_env, "Project.toml"), """
  [deps]
  UserOnlyPkg = "$user_uuid"
  """)
  write(joinpath(user_env, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.ManifestOnlyPkg]]
  uuid = "$manifest_only_uuid"
  version = "0.1.0"
  """)
  write(joinpath(builtin_env, "Project.toml"), """
  [deps]
  BuiltinOnlyPkg = "$builtin_only_uuid"
  """)

  @test _ext_pkg_uuid("Dates"; user_env, builtin_env) == dates_uuid
  @test _ext_pkg_uuid("UserOnlyPkg"; user_env, builtin_env) == user_uuid
  @test _ext_pkg_uuid("ManifestOnlyPkg"; user_env, builtin_env) == manifest_only_uuid
  @test _ext_pkg_uuid("BuiltinOnlyPkg"; user_env, builtin_env) == builtin_only_uuid
  @test _ext_pkg_uuid("CompletelyMissingPkg"; user_env, builtin_env) === nothing

  # Corrupt TOML in user_env is handled gracefully without throwing
  corrupt_env = joinpath(dir, "corrupt_env")
  mkpath(corrupt_env)
  write(joinpath(corrupt_env, "Project.toml"), "invalid = = [ toml")
  write(joinpath(corrupt_env, "Manifest.toml"), "invalid = = [ toml")
  @test _ext_pkg_uuid("BuiltinOnlyPkg"; user_env=corrupt_env, builtin_env) == builtin_only_uuid
  @test _ext_pkg_uuid("CompletelyMissingPkg"; user_env=corrupt_env, builtin_env) === nothing
end

@testset "ext_cache_id and resolve_ext_cache scope invalidation to Project.toml and community Manifest.toml" begin
  dir = realpath(mktempdir())
  user_env = joinpath(dir, "user_env")
  mkpath(user_env)
  comm_uuid = "44445555-6666-4777-8888-9999aaaabbbb"
  write(joinpath(user_env, "Project.toml"), """
  [deps]
  SomeCommPkg = "$comm_uuid"
  """)
  manifest_path = joinpath(user_env, "Manifest.toml")
  write(manifest_path, """
  manifest_format = "2.0"

  [[deps.SomeCommPkg]]
  uuid = "$comm_uuid"
  version = "1.0.0"
  """)

  # 1. Built-in-only extension (Dates, Colors)
  builtin_ext = joinpath(dir, "BuiltinOnly.lad")
  mkpath(builtin_ext)
  write(joinpath(builtin_ext, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(builtin_ext, "view.jl"), """
  @use "./host" ladder
  using Dates, Colors
  __init__() = nothing
  """)
  write(joinpath(builtin_ext, "main.jl"), """
  @use "./host" ladder
  start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
  """)

  # 2. Community-package extension
  comm_ext = joinpath(dir, "CommExt.lad")
  mkpath(comm_ext)
  write(joinpath(comm_ext, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(comm_ext, "view.jl"), """
  @use "./host" ladder
  using Dates, SomeCommPkg
  __init__() = nothing
  """)
  write(joinpath(comm_ext, "main.jl"), """
  @use "./host" ladder
  start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
  """)
  comm_proj = joinpath(comm_ext, "Project.toml")
  write(comm_proj, """
  [deps]
  SomeCommPkg = "$comm_uuid"
  """)

  g_builtin = ext_graph(builtin_ext)
  g_comm = ext_graph(comm_ext)
  stamp = "test-stamp-v1"

  # Backward-compatible 3-arg call still works
  id_3arg = ext_cache_id(g_builtin.dir, g_builtin.order, stamp)
  @test id_3arg isa Base.PkgId

  id_builtin_1 = ext_cache_id(g_builtin.dir, g_builtin.order, stamp; pkgs=g_builtin.pkgs, user_env)
  id_comm_1 = ext_cache_id(g_comm.dir, g_comm.order, stamp; pkgs=g_comm.pkgs, user_env)

  res_builtin_1 = resolve_ext_cache(builtin_ext, stamp; user_env)
  res_comm_1 = resolve_ext_cache(comm_ext, stamp; user_env)
  @test res_builtin_1[2] == id_builtin_1
  @test res_comm_1[2] == id_comm_1

  # Mutate user_env/Manifest.toml (different size + contents so mtime/size check triggers)
  write(manifest_path, """
  manifest_format = "2.0"

  [[deps.SomeCommPkg]]
  uuid = "$comm_uuid"
  version = "1.1.0-updated"
  """)

  id_builtin_2 = ext_cache_id(g_builtin.dir, g_builtin.order, stamp; pkgs=g_builtin.pkgs, user_env)
  id_comm_2 = ext_cache_id(g_comm.dir, g_comm.order, stamp; pkgs=g_comm.pkgs, user_env)

  # Built-in-only extension cache ID is UNCHANGED; community extension cache ID CHANGES
  @test id_builtin_2 == id_builtin_1
  @test id_comm_2 != id_comm_1

  # resolve_ext_cache also reflects the invalidation for comm_ext and stability for builtin_ext
  res_builtin_2 = resolve_ext_cache(builtin_ext, stamp; user_env)
  res_comm_2 = resolve_ext_cache(comm_ext, stamp; user_env)
  @test res_builtin_2[2] == id_builtin_1
  @test res_comm_2[2] == id_comm_2

  # Changing ext_dir/Project.toml changes ext_cache_id and invalidates resolve_ext_cache
  write(comm_proj, """
  [deps]
  SomeCommPkg = "$comm_uuid"

  [compat]
  SomeCommPkg = "1"
  """)
  id_comm_3 = ext_cache_id(g_comm.dir, g_comm.order, stamp; pkgs=g_comm.pkgs, user_env)
  @test id_comm_3 != id_comm_2
  res_comm_3 = resolve_ext_cache(comm_ext, stamp; user_env)
  @test res_comm_3[2] == id_comm_3

  # Distinct user_env gets a distinct EXT_RESOLVED entry
  other_env = joinpath(dir, "other_user_env")
  mkpath(other_env)
  write(joinpath(other_env, "Project.toml"), "[deps]\nSomeCommPkg = \"$comm_uuid\"\n")
  write(joinpath(other_env, "Manifest.toml"), "manifest_format = \"2.0\"\n\n[[deps.SomeCommPkg]]\nuuid = \"$comm_uuid\"\nversion = \"2.0.0\"\n")
  res_other = resolve_ext_cache(comm_ext, stamp; user_env=other_env)
  @test res_other[2] != res_comm_3[2]

  # JuliaProject.toml takes precedence and also changes ext_cache_id
  write(joinpath(comm_ext, "JuliaProject.toml"), "[deps]\nSomeCommPkg = \"$comm_uuid\"\n")
  id_comm_jp = ext_cache_id(g_comm.dir, g_comm.order, stamp; pkgs=g_comm.pkgs, user_env)
  @test id_comm_jp != id_comm_3
  res_comm_jp = resolve_ext_cache(comm_ext, stamp; user_env)
  @test res_comm_jp[2] == id_comm_jp

  # Zero-boilerplate `@use MockPkg` extension (no extension Project.toml):
  # resolve_ext_cache before MockPkg is installed, then after MockPkg is added to user_env ->
  # EXT_RESOLVED invalidates and returns a new pkg_id that hashes Manifest.toml.
  zb_env = joinpath(dir, "zb_user_env")
  mkpath(zb_env)
  write(joinpath(zb_env, "Project.toml"), "")
  zb_ext = joinpath(dir, "ZeroBoilerplate.lad")
  mkpath(zb_ext)
  write(joinpath(zb_ext, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(zb_ext, "view.jl"), "@use \"./host\" ladder\n@use ZeroBpMockPkg: greet\n__init__() = nothing\n")
  write(joinpath(zb_ext, "main.jl"), "@use \"./host\" ladder\nstart(L::Module) = (ladder[] = L; Kip.require(\"./view\", @__DIR__))\n")

  zb_res_before = resolve_ext_cache(zb_ext, stamp; user_env=zb_env)
  @test zb_res_before !== nothing
  zb_id_before = zb_res_before[2]
  @test !uses_community_pkgs(zb_res_before[1].pkgs, zb_env; dir=zb_res_before[1].dir, externals=zb_res_before[1].externals)

  zb_uuid = "55554444-3333-4222-8111-000011112222"
  write(joinpath(zb_env, "Project.toml"), "[deps]\nZeroBpMockPkg = \"$zb_uuid\"\n")
  write(joinpath(zb_env, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.ZeroBpMockPkg]]
  uuid = "$zb_uuid"
  version = "0.2.0"
  """)

  zb_res_after = resolve_ext_cache(zb_ext, stamp; user_env=zb_env)
  @test zb_res_after !== nothing
  @test uses_community_pkgs(zb_res_after[1].pkgs, zb_env; dir=zb_res_after[1].dir, externals=zb_res_after[1].externals)
  @test zb_res_after[2] != zb_id_before
  @test zb_res_after[2] == ext_cache_id(zb_res_after[1].dir, zb_res_after[1].order, stamp;
                                        pkgs=zb_res_after[1].pkgs, user_env=zb_env, externals=zb_res_after[1].externals)

  # g.externals GitHub community deps are detected by uses_community_pkgs and watched by resolve_ext_cache
  ext_dep_uuid = "66665555-4444-4333-8222-111122223333"
  ext_spec_env = joinpath(dir, "ext_spec_env")
  mkpath(ext_spec_env)
  write(joinpath(ext_spec_env, "Project.toml"), "")
  gh_ext = joinpath(dir, "GitHubDep.lad")
  mkpath(gh_ext)
  write(joinpath(gh_ext, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(gh_ext, "view.jl"), "@use \"./host\" ladder\n@use \"github.com/example/SomeGhPkg.jl\" foo\n__init__() = nothing\n")
  write(joinpath(gh_ext, "main.jl"), "@use \"./host\" ladder\nstart(L::Module) = (ladder[] = L; Kip.require(\"./view\", @__DIR__))\n")

  gh_res_before = resolve_ext_cache(gh_ext, stamp; user_env=ext_spec_env)
  @test gh_res_before !== nothing
  @test !uses_community_pkgs(gh_res_before[1].pkgs, ext_spec_env; dir=gh_res_before[1].dir, externals=gh_res_before[1].externals)

  write(joinpath(ext_spec_env, "Project.toml"), "[deps]\nSomeGhPkg = \"$ext_dep_uuid\"\n")
  write(joinpath(ext_spec_env, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.SomeGhPkg]]
  uuid = "$ext_dep_uuid"
  version = "1.0.0"
  """)
  gh_res_after = resolve_ext_cache(gh_ext, stamp; user_env=ext_spec_env)
  @test gh_res_after !== nothing
  @test uses_community_pkgs(gh_res_after[1].pkgs, ext_spec_env; dir=gh_res_after[1].dir, externals=gh_res_after[1].externals)
  @test gh_res_after[2] != gh_res_before[2]
end

@testset "write_ext_wrapper writes community UUID and symlinks user_env/Manifest.toml" begin
  dir = realpath(mktempdir())
  user_env = joinpath(dir, "user_env")
  mkpath(user_env)
  comm_uuid = "55556666-7777-4888-8999-aaaabbbbcccc"
  write(joinpath(user_env, "Project.toml"), """
  [deps]
  WrapCommPkg = "$comm_uuid"
  """)
  manifest_path = joinpath(user_env, "Manifest.toml")
  write(manifest_path, """
  manifest_format = "2.0"

  [[deps.WrapCommPkg]]
  uuid = "$comm_uuid"
  version = "1.0.0"
  """)

  ext_dir = joinpath(dir, "WrapDemo.lad")
  mkpath(ext_dir)
  write(joinpath(ext_dir, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(ext_dir, "view.jl"), """
  @use "./host" ladder
  using Dates, WrapCommPkg
  __init__() = nothing
  """)
  write(joinpath(ext_dir, "main.jl"), """
  @use "./host" ladder
  start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
  """)

  g = ext_graph(ext_dir)
  pkg_id = ext_cache_id(g.dir, g.order, "wrap-stamp"; pkgs=g.pkgs, user_env)
  pkg_dir = joinpath(dir, "pkgs", pkg_id.name)

  # Pre-create a stale Manifest.toml to verify replacement
  mkpath(pkg_dir)
  dest_manifest = joinpath(pkg_dir, "Manifest.toml")
  write(dest_manifest, "stale")

  src_path = write_ext_wrapper(pkg_dir, pkg_id, g, Main; user_env)
  @test isfile(src_path)

  proj = TOML.parsefile(joinpath(pkg_dir, "Project.toml"))
  @test proj["deps"]["WrapCommPkg"] == comm_uuid
  @test proj["deps"]["Dates"] == dates_uuid
  @test proj["deps"]["Kip"] == string(Base.PkgId(Kip).uuid)
  @test islink(dest_manifest)
  @test readlink(dest_manifest) == abspath(manifest_path)

  # If user_env has no Manifest.toml, existing symlink is removed cleanly
  empty_env = joinpath(dir, "empty_env")
  mkpath(empty_env)
  write(joinpath(empty_env, "Project.toml"), "[deps]\nWrapCommPkg = \"$comm_uuid\"\n")
  write_ext_wrapper(pkg_dir, pkg_id, g, Main; user_env=empty_env)
  @test !isfile(dest_manifest) && !islink(dest_manifest)

  # Built-in-only extension must NOT get a Manifest.toml symlink (and any stale one is removed)
  builtin_ext = joinpath(dir, "WrapBuiltin.lad")
  mkpath(builtin_ext)
  write(joinpath(builtin_ext, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(builtin_ext, "view.jl"), """
  @use "./host" ladder
  using Dates, Colors
  __init__() = nothing
  """)
  write(joinpath(builtin_ext, "main.jl"), """
  @use "./host" ladder
  start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
  """)
  g_bi = ext_graph(builtin_ext)
  bi_id = ext_cache_id(g_bi.dir, g_bi.order, "wrap-stamp"; pkgs=g_bi.pkgs, user_env)
  bi_pkg_dir = joinpath(dir, "pkgs", bi_id.name)
  mkpath(bi_pkg_dir)
  bi_dest = joinpath(bi_pkg_dir, "Manifest.toml")
  write(bi_dest, "stale-builtin")
  write_ext_wrapper(bi_pkg_dir, bi_id, g_bi, Main; user_env)
  @test !isfile(bi_dest) && !islink(bi_dest)
end

@testset "build_ext_cache! and preload_ext_cache! round-trip an extension using a community package" begin
  saved_depot = copy(DEPOT_PATH)
  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  saved_initial_pwd = Kip.initial_pwd
  saved_offline = Pkg.OFFLINE_MODE[]
  saved_kip_modules = copy(Kip.modules)
  Pkg.offline(true)
  try
    dir = realpath(mktempdir())
    # Prepend a temp depot for community pkg cache compilation so user's ~/.julia stays clean
    pkg_depot = joinpath(dir, "pkg_depot")
    mkpath(pkg_depot)
    pushfirst!(DEPOT_PATH, pkg_depot)

    user_env = joinpath(dir, "user_env")
    builtin_env = joinpath(dir, "builtin_env")
    mkpath(builtin_env)
    write(joinpath(builtin_env, "Project.toml"), "")
    # include_global=true so the compilecache subprocess can locate Kip from @v#.#
    activate_stacked_env!(user_env, builtin_env; include_global=true, kip_mod=Kip)

    mock_uuid = "66667777-8888-4999-8aaa-bbbbccccdddd"
    make_mock_pkg(joinpath(dir, "MockCachePkg"), "MockCachePkg", mock_uuid;
                  version="1.0.0", body="hello() = :hello_from_mock_cache")

    ext_dir = joinpath(dir, "DemoComm.lad")
    mkpath(ext_dir)
    write(joinpath(ext_dir, "Project.toml"), """
    [deps]
    MockCachePkg = "$mock_uuid"

    [sources]
    MockCachePkg = {path = "../MockCachePkg"}
    """)
    write(joinpath(ext_dir, "host.jl"), "const ladder = Ref{Module}()\n")
    write(joinpath(ext_dir, "helper.jl"), "@use MockCachePkg: hello\ncomm_hello() = hello()\n")
    write(joinpath(ext_dir, "view.jl"), """
    @use "./host" ladder
    @use "./helper" comm_hello
    using MockCachePkg
    const REGISTERED = Ref(false)
    register!() = (REGISTERED[] = true; nothing)
    greet() = (MockCachePkg.hello(), comm_hello())
    __init__() = register!()
    Base.generating_output() || register!()
    """)
    write(joinpath(ext_dir, "main.jl"), """
    @use "./host" ladder
    start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
    """)

    cache_root = joinpath(dir, "ext-cache")
    stamp = "roundtrip-stamp-v1"

    # Pre-resolve BEFORE ensure_ext_deps! syncs (stale resolved kwarg); build_ext_cache! must
    # sync deps, invalidate EXT_RESOLVED, re-resolve post-sync, and compile the post-sync pkg_id.
    stale_resolved = resolve_ext_cache(ext_dir, stamp; user_env)
    @test stale_resolved !== nothing
    stale_pkg_id = stale_resolved[2]
    @test !uses_community_pkgs(stale_resolved[1].pkgs, user_env; dir=stale_resolved[1].dir)

    # build_ext_cache! syncs Project.toml deps, preloads MockCachePkg, writes wrapper + Manifest symlink, and compiles .ji
    @test build_ext_cache!(cache_root, ext_dir, stamp, Main; resolved=stale_resolved, user_env)

    resolved = resolve_ext_cache(ext_dir, stamp; user_env)
    @test resolved !== nothing
    _, pkg_id = resolved
    @test pkg_id != stale_pkg_id

    # uses_community_pkgs is deterministic both before and after MockCachePkg is in Base.loaded_modules
    mock_pkg_id = Base.PkgId(Base.UUID(mock_uuid), "MockCachePkg")
    @test haskey(Base.loaded_modules, mock_pkg_id)
    @test uses_community_pkgs(resolved[1].pkgs, user_env; dir=resolved[1].dir)
    @test !uses_community_pkgs(["Dates", "Colors"], user_env)

    pkg_dir = joinpath(cache_root, "pkgs", pkg_id.name)
    @test islink(joinpath(pkg_dir, "Manifest.toml"))
    @test readlink(joinpath(pkg_dir, "Manifest.toml")) == abspath(joinpath(user_env, "Manifest.toml"))

    depot = joinpath(cache_root, "depot")
    @test _has_ext_cache(depot, pkg_id)

    # Preload the compiled cache into Kip.modules
    @test preload_ext_cache!(cache_root, ext_dir, stamp; user_env)
    origin = get(Base.pkgorigins, pkg_id, nothing)
    @test origin !== nothing && origin.cachepath !== nothing && startswith(origin.cachepath, depot)

    view_path = realpath(joinpath(ext_dir, "view.jl"))
    main_path = realpath(joinpath(ext_dir, "main.jl"))
    @test haskey(Kip.modules, view_path)
    @test haskey(Kip.modules, main_path)

    view_mod = Kip.modules[view_path]
    @test Base.invokelatest(getglobal, view_mod, :REGISTERED)[]
    @test Base.invokelatest(getglobal(view_mod, :greet)) == (:hello_from_mock_cache, :hello_from_mock_cache)

    # Mutating user_env/Manifest.toml invalidates the cache so preload_ext_cache! returns false
    manifest_path = joinpath(user_env, "Manifest.toml")
    write(manifest_path, read(manifest_path, String) * "\n# updated-manifest-sentinel\n")
    @test !preload_ext_cache!(cache_root, ext_dir, stamp; user_env)

    # uses_community_pkgs and ext_cache_id are identical before and after loading a community package
    determ_uuid = "77778888-9999-4aaa-8bbb-ccccddddeeee"
    make_mock_pkg(joinpath(dir, "MockDetermPkg"), "MockDetermPkg", determ_uuid; version="1.0.0")
    determ_ext = joinpath(dir, "DetermDemo.lad")
    mkpath(determ_ext)
    write(joinpath(determ_ext, "Project.toml"), """
    [deps]
    MockDetermPkg = "$determ_uuid"

    [sources]
    MockDetermPkg = {path = "../MockDetermPkg"}
    """)
    write(joinpath(determ_ext, "host.jl"), "const ladder = Ref{Module}()\n")
    write(joinpath(determ_ext, "view.jl"), "@use \"./host\" ladder\nusing MockDetermPkg\n__init__() = nothing\n")
    write(joinpath(determ_ext, "main.jl"), "@use \"./host\" ladder\nstart(L::Module) = (ladder[] = L; Kip.require(\"./view\", @__DIR__))\n")
    @test ensure_ext_deps!(determ_ext; user_env)
    determ_id = Base.PkgId(Base.UUID(determ_uuid), "MockDetermPkg")
    g_determ = ext_graph(determ_ext)
    @test !haskey(Base.loaded_modules, determ_id)
    @test uses_community_pkgs(g_determ.pkgs, user_env; dir=g_determ.dir)
    cid_before_load = ext_cache_id(g_determ.dir, g_determ.order, stamp; pkgs=g_determ.pkgs, user_env)
    Base.require(determ_id)
    @test haskey(Base.loaded_modules, determ_id)
    @test uses_community_pkgs(g_determ.pkgs, user_env; dir=g_determ.dir)
    cid_after_load = ext_cache_id(g_determ.dir, g_determ.order, stamp; pkgs=g_determ.pkgs, user_env)
    @test cid_after_load == cid_before_load

    # build_ext_cache! with user_env="" skips ensure_ext_deps! (never touches pwd()) and still caches a built-in ext
    bi_ext = joinpath(dir, "EmptyUserEnvDemo.lad")
    mkpath(bi_ext)
    write(joinpath(bi_ext, "host.jl"), "const ladder = Ref{Module}()\n")
    write(joinpath(bi_ext, "view.jl"), """
    @use "./host" ladder
    using Dates
    __init__() = nothing
    """)
    write(joinpath(bi_ext, "main.jl"), """
    @use "./host" ladder
    start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
    """)
    write(joinpath(bi_ext, "Project.toml"), """
    [deps]
    UnreachableFakePkg = "ffffffff-eeee-4ddd-8ccc-bbbbbbbbbbbb"
    """)
    @test build_ext_cache!(cache_root, bi_ext, stamp, Main; user_env="")
    @test preload_ext_cache!(cache_root, bi_ext, stamp; user_env="")

    # Runtime-registered `start(L::Module)` extensions with splats and function `ladder()` cache cleanly,
    # while legacy extensions reading `ladder[]` at top level without `__init__()` are skipped.
    legacy_ext = joinpath(dir, "LegacyNoInit.lad")
    mkpath(legacy_ext)
    write(joinpath(legacy_ext, "host.jl"), "const ladder = Ref{Module}()\n")
    write(joinpath(legacy_ext, "view.jl"), "const Ladder = ladder[]\n")
    write(joinpath(legacy_ext, "main.jl"), "start(L::Module) = (ladder[] = L; nothing)\n")
    @test !ext_cache_ready(legacy_ext)

    modern_ext = joinpath(dir, "ModernSplat.lad")
    mkpath(modern_ext)
    write(joinpath(modern_ext, "host.jl"), """
    const LADDER = Ref{Any}(nothing)
    set_ladder!(L) = (LADDER[] = L)
    ladder() = LADDER[]
    export set_ladder!, ladder
    """)
    write(joinpath(modern_ext, "helper.jl"), """
    magic_answer() = 42
    export magic_answer
    """)
    write(joinpath(modern_ext, "view.jl"), """
    @use "./host" exports...
    @use "./helper" exports...
    struct WorkerState
      n::Int
    end
    modern_work!(e, xs::Vector{WorkerState}) = sum(x -> x.n, xs; init=0)
    function spawn_worker(w::WorkerState)
      @async (w.n + 1)
    end
    modern_tick!(e) = begin
      xs = WorkerState[WorkerState(1)]
      Base.invokelatest(modern_work!, e, xs)
      spawn_worker(xs[1])
      nothing
    end
    register!(L::Module) = (set_ladder!(L); nothing)
    function _hook_example(L)
      L.EACH_FRAME[:modern] = modern_tick!
      L.EACH_FRAME[:modern_closure] = e -> (modern_tick!(e); nothing)
    end
    export register!, magic_answer, modern_tick!, modern_work!, WorkerState
    """)
    write(joinpath(modern_ext, "main.jl"), """
    @use "./view" exports...
    start(L::Module) = (register!(L); magic_answer())
    export start
    """)
    # Define Editor on Main so the generated wrapper exercises _ED hook precompilation,
    # Core.Compiler.widenconst, invokelatest following, and @async closure precompilation.
    isdefined(Main, :Editor) || Core.eval(Main, :(struct Editor end))
    @test ext_cache_ready(modern_ext)
    g_mod = ext_graph(modern_ext)
    @test g_mod !== nothing && length(g_mod.order) == 4
    mod_id = ext_cache_id(g_mod.dir, g_mod.order, stamp; pkgs=g_mod.pkgs, user_env="")
    mod_pkg_dir = joinpath(dir, "modern_wrap", mod_id.name)
    src_path = write_ext_wrapper(mod_pkg_dir, mod_id, g_mod, Main; user_env="")
    src_text = read(src_path, String)
    @test occursin("getfield(", src_text) && occursin("isa Ref", src_text)
    @test occursin("precompile(_sig)", src_text)
    @test occursin(":modern_tick!", src_text)
    @test occursin(":start)), Module", src_text)
    @test build_ext_cache!(cache_root, modern_ext, stamp, Main; user_env="")
    @test preload_ext_cache!(cache_root, modern_ext, stamp; user_env="")
    mod_main = Kip.require(joinpath(modern_ext, "main.jl"), modern_ext)
    @test Base.invokelatest(mod_main.start, Main) == 42
  finally
    copy!(DEPOT_PATH, saved_depot)
    copy!(LOAD_PATH, saved_load_path)
    Base.ACTIVE_PROJECT[] = saved_active
    setglobal!(Kip, :initial_pwd, saved_initial_pwd)
    Pkg.offline(saved_offline)
    empty!(Kip.modules)
    merge!(Kip.modules, saved_kip_modules)
  end
end
