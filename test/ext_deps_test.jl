# Tests for .lad Project.toml dependency sync, rollback, and sysimage drift checks in app/env.jl.
# Run with `julia -O0 --project=. test/ext_deps_test.jl`.

include("../app/env.jl")
using Test
import Pkg, TOML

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
end
