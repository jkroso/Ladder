# Ladder's project has each package that its files name, and no file names one by
# accident. Kip looks for lines that start with `using`, `import` or `@use`, in
# strings too, and adds what they name to Project.toml. The app then has all that
# the package needs in it: FFmpeg went into the Mac app that way.
@use Test: @test
@use TOML
@use Kip

const ROOT = dirname(@__DIR__())
project = keys(TOML.parsefile(joinpath(ROOT, "Project.toml"))["deps"])
julias = readdir(Sys.STDLIB)
# The app's self-test makes the package SelfTestComm. Julia's own list of packages has JuliaC, for the build.
known = ("Base", "Core", "Main", "Kip", "SelfTestComm", "JuliaC")
ours(name) = name in project || name in julias || name in known

"The Julia files of Ladder that the app is made of"
files() = begin
  out = String[]
  for (dir, dirs, names) in walkdir(ROOT)
    filter!(d -> !startswith(d, ".") && !(dir == ROOT && d in ("build", "test", "demos", "pages", "site", "docs", "plugin")), dirs)
    append!(out, joinpath(dir, n) for n in names if endswith(n, ".jl"))
  end
  out
end

strange = ["$name in $(relpath(file, ROOT))" for file in files() for name in Kip.find_use_packages(read(file, String)) if !ours(name)]
foreach(println, strange)
@test length(files()) > 200
@test isempty(strange)
