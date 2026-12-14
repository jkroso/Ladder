# Tests for the project file the app writes, in app/env.jl. An extension must
# not be a dependency, and a package that no registry lists must name its
# folder. Otherwise Pkg stops when the startup page adds a package.
# Run with `julia -O0 --project=. test/env_project_test.jl`.

include("../app/env.jl")
using Test
import Pkg

const dates = "ade2ca70-3891-5945-98fb-dc099432e06a"
const ext = "8e59a23b-d1ef-5b43-a010-76e7ae578401"
const local_id = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"

"A package folder whose project names `name` and `uuid`"
package_at(dir, name, uuid) = begin
  mkpath(joinpath(dir, "src"))
  write(joinpath(dir, "Project.toml"), "name = \"$name\"\nuuid = \"$uuid\"\n")
  write(joinpath(dir, "src", "$name.jl"), "module $name\nend\n")
  dir
end

@testset "an extension is left out, and an unregistered package names its folder" begin
  dir = mktempdir()
  folder = package_at(joinpath(dir, "LocalPkg"), "LocalPkg", local_id)
  rows = [
    ("Dates", dates, nothing, nothing),
    ("LocalPkg", local_id, joinpath(folder, "src", "LocalPkg.jl"), folder),
    ("StaticArraysStatisticsExt", ext, joinpath(folder, "ext", "StaticArraysStatisticsExt.jl"), folder),
    ("Quoted", "bbbbbbbb-bbbb-4ccc-8ddd-eeeeeeeeeeee", joinpath(folder, "src", "Quoted.jl"), joinpath(dir, "say \"hi\"")),
  ]
  text = env_project(rows, Set{String}(), Set([dates]))
  @test occursin("Dates = \"$dates\"", text)
  @test occursin("LocalPkg = \"$local_id\"", text)
  @test !occursin("StaticArraysStatisticsExt", text)
  @test occursin("LocalPkg = {path = \"$folder\"}", text)
  @test !occursin("Dates = {path", text)
  @test occursin("say \\\"hi\\\"", text)

  env = joinpath(dir, "env")
  mkpath(env)
  write(joinpath(env, "Project.toml"), text)
  cache = Pkg.Types.EnvCache(joinpath(env, "Project.toml"))
  pkgs = Pkg.Operations.load_direct_deps(cache)
  Pkg.Operations.check_registered(Pkg.Registry.reachable_registries(), pkgs)
end

@testset "a package a registry lists does not name a folder" begin
  text = env_project([
    ("StaticArrays", "90137ffa-7385-5640-81b9-e52037218182", "/pkgs/StaticArrays/src/StaticArrays.jl", "/pkgs/StaticArrays"),
  ], Set(["90137ffa-7385-5640-81b9-e52037218182"]), Set{String}())
  @test occursin("[deps]", text)
  @test !occursin("[sources]", text)
end

@testset "packages already added to the project are kept, while stale extensions are removed" begin
  sqlite = "0aa819cd-b072-5ff4-a722-6bc24af294d9"
  custom = "cccccccc-dddd-4eee-8fff-111111111111"
  existing = """
  [deps]
  Dates = "$dates"
  SQLite = "$sqlite"
  CustomPkg = "$custom"
  StaticArraysStatisticsExt = "$ext"

  [sources]
  CustomPkg = {path = "/tmp/CustomPkg"}

  [compat]
  SQLite = "1.11"
  """
  rows = [
    ("Dates", dates, nothing, nothing),
    ("StaticArraysStatisticsExt", ext, "/pkgs/StaticArrays/ext/StaticArraysStatisticsExt.jl", "/pkgs/StaticArrays"),
  ]
  text = env_project(rows, Set{String}(), Set([dates]); existing)
  @test occursin("Dates = \"$dates\"", text)
  @test occursin("SQLite = \"$sqlite\"", text)
  @test occursin("CustomPkg = \"$custom\"", text)
  @test occursin("CustomPkg = {path = \"/tmp/CustomPkg\"}", text)
  @test occursin("[compat]", text)
  @test occursin("SQLite = \"1.11\"", text)
  @test !occursin("StaticArraysStatisticsExt", text)

  # Corrupt existing file falls back cleanly
  fallback = env_project(rows, Set{String}(), Set([dates]); existing="not valid = = toml [")
  @test occursin("Dates = \"$dates\"", fallback)
end

@testset "builtin_package_uuids returns UUID strings of loaded modules" begin
  uuids = builtin_package_uuids()
  @test uuids isa Set{String}
  @test "44cfe95a-1eb2-52ea-b672-e2afdf69b78f" in uuids # Pkg
  @test "fa267f1f-6049-4f14-aa54-33bafae1ed76" in uuids # TOML
  @test "8dfed614-e22c-5e08-85e1-65c5234f0b40" in uuids # Test
  expected = Set{String}(string(id.uuid) for id in keys(Base.loaded_modules) if id.uuid !== nothing)
  @test uuids == expected
end

@testset "strip_manifest_package! removes a named package from Manifest.toml" begin
  dir = mktempdir()
  manifest = joinpath(dir, "Manifest.toml")

  # Missing file returns false
  @test !strip_manifest_package!(manifest, "Kip")

  write(manifest, """
  julia_version = "1.11.5"
  manifest_format = "2.0"

  [[deps.JSON]]
  uuid = "682c06a0-de6a-54ab-a142-c8b1cf79cde6"
  version = "0.21.4"

  [[deps.Kip]]
  path = "/Applications/Ladder.app/Contents/Resources/Kip"
  uuid = "11111111-2222-4333-8444-555555555555"
  version = "0.1.0"
  """)

  @test !strip_manifest_package!(manifest, "NotPresent")
  @test strip_manifest_package!(manifest, "Kip")
  parsed = TOML.parsefile(manifest)
  @test parsed["manifest_format"] == "2.0"
  @test parsed["julia_version"] == "1.11.5"
  @test !haskey(parsed["deps"], "Kip")
  @test haskey(parsed["deps"], "JSON")
  @test parsed["deps"]["JSON"][1]["version"] == "0.21.4"

  # Second call is a no-op
  @test !strip_manifest_package!(manifest, "Kip")

  # Corrupt TOML returns false
  corrupt = joinpath(dir, "Corrupt.toml")
  write(corrupt, "not valid = = [ toml")
  @test !strip_manifest_package!(corrupt, "Kip")

  # Manifest without deps section returns false
  nodeps = joinpath(dir, "NoDeps.toml")
  write(nodeps, "manifest_format = \"2.0\"\n")
  @test !strip_manifest_package!(nodeps, "Kip")
end

@testset "migrate_user_env! strips builtins and Kip while preserving user packages" begin
  sqlite = "0aa819cd-b072-5ff4-a722-6bc24af294d9"
  csv = "336ed68f-0bac-5ca0-87d4-7b16caf5d00b"
  custom = "cccccccc-dddd-4eee-8fff-111111111111"
  kip_uuid = "11111111-2222-4333-8444-555555555555"
  builtins = Set([dates, sqlite])

  # Missing directory and Project.toml -> creates empty Project.toml, returns false
  dir = mktempdir()
  missing_env = joinpath(dir, "nested", "user_env")
  @test !migrate_user_env!(missing_env, builtins)
  @test isfile(joinpath(missing_env, "Project.toml"))
  @test read(joinpath(missing_env, "Project.toml"), String) == ""

  # Already-empty Project.toml -> returns false
  @test !migrate_user_env!(missing_env, builtins)

  # Corrupt Project.toml -> replaced with empty string, stale Manifest removed, returns true
  corrupt_env = joinpath(dir, "corrupt_env")
  mkpath(corrupt_env)
  write(joinpath(corrupt_env, "Project.toml"), "not valid = = toml [")
  write(joinpath(corrupt_env, "Manifest.toml"), "manifest_format = \"2.0\"\n")
  @test migrate_user_env!(corrupt_env, builtins)
  @test read(joinpath(corrupt_env, "Project.toml"), String) == ""
  @test !isfile(joinpath(corrupt_env, "Manifest.toml"))

  # Legacy env with ONLY builtins + Kip (Kip UUID not even in builtins) + Manifest.toml
  only_builtins_env = joinpath(dir, "only_builtins")
  mkpath(only_builtins_env)
  write(joinpath(only_builtins_env, "Project.toml"), """
  [deps]
  Dates = "$dates"
  Kip = "$kip_uuid"
  SQLite = "$sqlite"

  [sources]
  Kip = {path = "/app/Kip"}

  [compat]
  SQLite = "1.11"
  """)
  write(joinpath(only_builtins_env, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.Kip]]
  path = "/app/Kip"
  uuid = "$kip_uuid"

  [[deps.SQLite]]
  uuid = "$sqlite"
  """)
  @test migrate_user_env!(only_builtins_env, builtins)
  @test read(joinpath(only_builtins_env, "Project.toml"), String) == ""
  @test !isfile(joinpath(only_builtins_env, "Manifest.toml"))
  @test !migrate_user_env!(only_builtins_env, builtins)

  # Mixed legacy env: builtins + Kip + user deps + sources + compat + julia compat + extras + Manifest
  mixed_env = joinpath(dir, "mixed")
  mkpath(mixed_env)
  write(joinpath(mixed_env, "Project.toml"), """
  [deps]
  CSV = "$csv"
  CustomPkg = "$custom"
  Dates = "$dates"
  Kip = "$kip_uuid"
  SQLite = "$sqlite"

  [sources]
  CustomPkg = {path = "/tmp/CustomPkg"}
  Kip = {path = "/app/Kip"}
  StalePkg = {path = "/tmp/StalePkg"}

  [compat]
  CSV = "0.10"
  SQLite = "1.11"
  StaleCompat = "2.0"
  julia = "1.11"

  [extras]
  Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"
  """)
  write(joinpath(mixed_env, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.CSV]]
  uuid = "$csv"
  version = "0.10.14"

  [[deps.Kip]]
  path = "/app/Kip"
  uuid = "$kip_uuid"
  """)
  @test migrate_user_env!(mixed_env, builtins)
  proj_parsed = TOML.parsefile(joinpath(mixed_env, "Project.toml"))
  @test proj_parsed["deps"] == Dict("CSV" => csv, "CustomPkg" => custom)
  @test proj_parsed["sources"] == Dict("CustomPkg" => Dict("path" => "/tmp/CustomPkg"))
  @test proj_parsed["compat"] == Dict("CSV" => "0.10", "julia" => "1.11")
  @test proj_parsed["extras"] == Dict("Test" => "8dfed614-e22c-5e08-85e1-65c5234f0b40")

  @test isfile(joinpath(mixed_env, "Manifest.toml"))
  man_parsed = TOML.parsefile(joinpath(mixed_env, "Manifest.toml"))
  @test !haskey(man_parsed["deps"], "Kip")
  @test haskey(man_parsed["deps"], "CSV")

  # Migrated Project.toml and Manifest.toml are valid for Pkg
  cache = Pkg.Types.EnvCache(joinpath(mixed_env, "Project.toml"))
  @test haskey(cache.project.deps, "CSV")
  @test haskey(cache.project.deps, "CustomPkg")
  @test !haskey(cache.project.deps, "Kip")
  @test !haskey(cache.project.deps, "Dates")

  # Idempotent: second run does not rewrite
  before = read(joinpath(mixed_env, "Project.toml"), String)
  @test !migrate_user_env!(mixed_env, builtins)
  @test read(joinpath(mixed_env, "Project.toml"), String) == before

  # Clean user env without any builtins is not rewritten at all
  clean_env = joinpath(dir, "clean")
  mkpath(clean_env)
  original = "# keep my comment\n[deps]\nCSV = \"$csv\"\n"
  write(joinpath(clean_env, "Project.toml"), original)
  @test !migrate_user_env!(clean_env, builtins)
  @test read(joinpath(clean_env, "Project.toml"), String) == original

  # Builtins stripped without Kip leaves Manifest.toml untouched
  nokip_env = joinpath(dir, "nokip")
  mkpath(nokip_env)
  write(joinpath(nokip_env, "Project.toml"), "[deps]\nCSV = \"$csv\"\nDates = \"$dates\"\n")
  man_text = "manifest_format = \"2.0\"\n\n[[deps.CSV]]\nuuid = \"$csv\"\n"
  write(joinpath(nokip_env, "Manifest.toml"), man_text)
  @test migrate_user_env!(nokip_env, builtins)
  @test TOML.parsefile(joinpath(nokip_env, "Project.toml"))["deps"] == Dict("CSV" => csv)
  @test read(joinpath(nokip_env, "Manifest.toml"), String) == man_text

  # Only builtins in deps, but [compat] julia remains -> Project.toml preserves [compat]
  julia_compat_env = joinpath(dir, "julia_compat")
  mkpath(julia_compat_env)
  write(joinpath(julia_compat_env, "Project.toml"), """
  [deps]
  Dates = "$dates"

  [compat]
  julia = "1.11"
  Dates = "1.11"
  """)
  write(joinpath(julia_compat_env, "Manifest.toml"), "manifest_format = \"2.0\"\n")
  @test migrate_user_env!(julia_compat_env, builtins)
  jc_parsed = TOML.parsefile(joinpath(julia_compat_env, "Project.toml"))
  @test !haskey(jc_parsed, "deps")
  @test jc_parsed["compat"] == Dict("julia" => "1.11")
  @test !isfile(joinpath(julia_compat_env, "Manifest.toml"))

  # Top-level scalars are preserved above [deps] (not nested inside [deps])
  scalar_env = joinpath(dir, "scalar")
  mkpath(scalar_env)
  write(joinpath(scalar_env, "Project.toml"), """
  name = "MyUserEnv"
  version = "0.1.0"

  [deps]
  CSV = "$csv"
  Dates = "$dates"
  """)
  @test migrate_user_env!(scalar_env, builtins)
  scalar_text = read(joinpath(scalar_env, "Project.toml"), String)
  @test findfirst("name = \"MyUserEnv\"", scalar_text).start < findfirst("[deps]", scalar_text).start
  scalar_parsed = TOML.parsefile(joinpath(scalar_env, "Project.toml"))
  @test scalar_parsed["name"] == "MyUserEnv"
  @test scalar_parsed["version"] == "0.1.0"
  @test scalar_parsed["deps"] == Dict("CSV" => csv)
end

# A test script once loaded the caches of three extensions from /tmp, and the
# app wrote them into the user's project. After a restart emptied /tmp, Pkg
# stopped each time an extension added a package: "expected package
# `LadExt_Mail_c0abf309` to exist at path /tmp/...".
@testset "the package of an extension's cache leaves the user's project and manifest" begin
  csv = "336ed68f-0bac-5ca0-87d4-7b16caf5d00b"
  mail = "c0abf309-77f3-432b-81a0-d9ddb8c4068b"
  x = "df90a445-25b0-4dbd-855d-968655a02099"
  builtins = Set([dates])
  dir = mktempdir()

  # The project and manifest as they were on the Mac where Pkg stopped
  only_caches = joinpath(dir, "only_caches")
  mkpath(only_caches)
  write(joinpath(only_caches, "Project.toml"), """
  [deps]
  LadExt_Mail_c0abf309 = "$mail"
  LadExt_X_df90a445 = "$x"

  [sources.LadExt_Mail_c0abf309]
  path = "/tmp/test-b4-cache/ext-cache/pkgs/LadExt_Mail_c0abf309"

  [sources.LadExt_X_df90a445]
  path = "/tmp/test-b4-cache/ext-cache/pkgs/LadExt_X_df90a445"
  """)
  write(joinpath(only_caches, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.LadExt_Mail_c0abf309]]
  path = "/tmp/test-b4-cache/ext-cache/pkgs/LadExt_Mail_c0abf309"
  uuid = "$mail"
  """)
  @test migrate_user_env!(only_caches, builtins)
  @test read(joinpath(only_caches, "Project.toml"), String) == ""
  @test !isfile(joinpath(only_caches, "Manifest.toml"))
  @test !migrate_user_env!(only_caches, builtins)

  # A package that the user added stays, in the project and in the manifest
  mixed = joinpath(dir, "mixed")
  mkpath(mixed)
  write(joinpath(mixed, "Project.toml"), """
  [deps]
  CSV = "$csv"
  LadExt_Mail_c0abf309 = "$mail"

  [sources.LadExt_Mail_c0abf309]
  path = "/tmp/test-b4-cache/ext-cache/pkgs/LadExt_Mail_c0abf309"
  """)
  write(joinpath(mixed, "Manifest.toml"), """
  manifest_format = "2.0"

  [[deps.CSV]]
  uuid = "$csv"
  version = "0.10.14"

  [[deps.LadExt_Mail_c0abf309]]
  path = "/tmp/test-b4-cache/ext-cache/pkgs/LadExt_Mail_c0abf309"
  uuid = "$mail"
  """)
  @test migrate_user_env!(mixed, builtins)
  parsed = TOML.parsefile(joinpath(mixed, "Project.toml"))
  @test parsed["deps"] == Dict("CSV" => csv)
  @test !haskey(parsed, "sources")
  man = TOML.parsefile(joinpath(mixed, "Manifest.toml"))
  @test haskey(man["deps"], "CSV")
  @test !haskey(man["deps"], "LadExt_Mail_c0abf309")

  # The app's own project file never lists a cache, loaded or written before
  text = env_project([
    ("LadExt_X_df90a445", x, "/cache/pkgs/LadExt_X_df90a445/src/LadExt_X_df90a445.jl", "/cache/pkgs/LadExt_X_df90a445"),
  ], Set{String}(), Set{String}(); existing="[deps]\nLadExt_Mail_c0abf309 = \"$mail\"\n\n[sources]\nLadExt_Mail_c0abf309 = {path = \"/tmp/gone\"}\n")
  @test !occursin("LadExt_", text)
end

module FakeKipForEnvTest
  initial_pwd = ""
end

@testset "activate_stacked_env! configures LOAD_PATH, active project, and Kip" begin
  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  try
    dir = realpath(mktempdir())
    user_env = joinpath(dir, "user_env")
    builtin_env = joinpath(dir, "builtin_env")
    mkpath(builtin_env)
    write(joinpath(builtin_env, "Project.toml"), "[deps]\nLocalPkg = \"$local_id\"\n")

    # Default: creates user_env and empty Project.toml, excludes @v#.#
    proj = activate_stacked_env!(user_env, builtin_env)
    @test proj == joinpath(abspath(user_env), "Project.toml")
    @test isfile(proj)
    @test read(proj, String) == ""
    @test LOAD_PATH == [abspath(user_env), abspath(builtin_env), "@stdlib"]
    @test Base.ACTIVE_PROJECT[] == proj

    # Real stacked resolution: builtin_env package resolves while user_env stays empty
    @test Base.identify_package("LocalPkg") == Base.PkgId(Base.UUID(local_id), "LocalPkg")

    # Existing Project.toml is preserved, include_global adds @v#.#, kip_mod sets initial_pwd
    csv_id = "336ed68f-0bac-5ca0-87d4-7b16caf5d00b"
    write(proj, "[deps]\nCSV = \"$csv_id\"\n")
    proj2 = cd(dir) do
      activate_stacked_env!("user_env", "builtin_env"; include_global=true, kip_mod=FakeKipForEnvTest)
    end
    @test proj2 == proj
    @test occursin("CSV", read(proj, String))
    @test LOAD_PATH == [abspath(user_env), abspath(builtin_env), "@v#.#", "@stdlib"]
    @test Base.ACTIVE_PROJECT[] == proj
    @test FakeKipForEnvTest.initial_pwd == abspath(user_env)
    @test Base.identify_package("LocalPkg") == Base.PkgId(Base.UUID(local_id), "LocalPkg")
    @test Base.identify_package("CSV") == Base.PkgId(Base.UUID(csv_id), "CSV")
  finally
    copy!(LOAD_PATH, saved_load_path)
    Base.set_active_project(saved_active)
  end
end
