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
