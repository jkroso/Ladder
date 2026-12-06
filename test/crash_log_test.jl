# Unit tests for Ladder's top-level crash logger (`app/crash.jl`).
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/crash_log_test.jl`.

@use Test: @test, @testset
@use "../app/crash" => CrashLog

struct BrokenShowError <: Exception end
Base.showerror(::IO, ::BrokenShowError) = error("boom inside showerror")

@testset "crash_log_path" begin
  @test endswith(CrashLog.crash_log_path(), joinpath("Ladder", "crash.log"))
  @test CrashLog.crash_log_path("/tmp/demo") == "/tmp/demo/crash.log"
end

@testset "format_crash includes metadata, context, exception and backtrace" begin
  err = try
    error("something broke")
  catch e
    (e, catch_backtrace())
  end
  text = CrashLog.format_crash(err[1], err[2];
                               version="1.2.3",
                               args=["--paper", "/tmp/a.md"],
                               context="  window 1: path=\"/tmp/a.md\" folder=\"/tmp\" view=page")
  @test occursin("Ladder: 1.2.3", text)
  @test occursin("Julia: $(VERSION)", text)
  @test occursin("PID: $(getpid())", text)
  @test occursin("Args: --paper /tmp/a.md", text)
  @test occursin("State:\n  window 1: path=\"/tmp/a.md\"", text)
  @test occursin("something broke", text)
  @test occursin("Stacktrace:", text)
end

@testset "format_crash survives a throwing Base.showerror" begin
  err = try
    throw(BrokenShowError())
  catch e
    (e, catch_backtrace())
  end
  text = CrashLog.format_crash(err[1], err[2]; version="1.2.3")
  @test occursin("showerror failed", text)
  @test occursin("BrokenShowError", text)
  @test occursin("Stacktrace:", text)
end

@testset "crash_context summarises editors and ignores broken entries" begin
  ed1 = (buf=(path="/tmp/a.md", view=:page), folder="/tmp", popup=:none)
  ed2 = (buf=(path="/tmp/b.jlprof", view=:file), folder="/tmp", popup=:commands)
  ctx = CrashLog.crash_context(Any[ed1, ed2, 42])
  @test occursin("window 1: path=\"/tmp/a.md\" folder=\"/tmp\" view=page", ctx)
  @test !occursin("window 1: path=\"/tmp/a.md\" folder=\"/tmp\" view=page popup=", ctx)
  @test occursin("window 2: path=\"/tmp/b.jlprof\" folder=\"/tmp\" view=file popup=commands", ctx)
  @test occursin("window 3: path=\"\" folder=\"\" view=", ctx)
  @test CrashLog.crash_context(nothing) == ""
end

@testset "log_crash! creates dir, appends, rotates, and echoes to io" begin
  dir = mktempdir()
  log_file = joinpath(dir, "nested", "crash.log")
  buf = IOBuffer()

  out = CrashLog.log_crash!(ErrorException("first crash"), backtrace();
                            path=log_file, version="1.0.0", io=buf)
  @test out == log_file
  @test isfile(log_file)
  s1 = read(log_file, String)
  @test occursin("first crash", s1)
  echoed = String(take!(buf))
  @test occursin("first crash", echoed)
  @test occursin("Crash log written to $log_file", echoed)

  # Second crash appends
  CrashLog.log_crash!(ErrorException("second crash"), backtrace();
                      path=log_file, version="1.0.0", io=nothing)
  s2 = read(log_file, String)
  @test occursin("first crash", s2)
  @test occursin("second crash", s2)

  # Rotation to crash.prev.log when exceeding max_bytes
  CrashLog.log_crash!(ErrorException("third crash"), backtrace();
                      path=log_file, version="1.0.0", max_bytes=10, io=nothing)
  prev = joinpath(dir, "nested", "crash.prev.log")
  @test isfile(prev)
  @test occursin("first crash", read(prev, String))
  @test occursin("second crash", read(prev, String))
  s3 = read(log_file, String)
  @test occursin("third crash", s3)
  @test !occursin("first crash", s3)

  rm(dir; recursive=true)
end

@testset "log_crash! never throws when path is unwritable" begin
  dir = mktempdir()
  # Passing a directory as the file path forces open(..., "a") to fail
  buf = IOBuffer()
  out = CrashLog.log_crash!(ErrorException("cannot write"), backtrace();
                            path=dir, io=buf)
  @test out === nothing
  echoed = String(take!(buf))
  @test occursin("Failed to write crash log", echoed)
  @test occursin("cannot write", echoed)
  rm(dir; recursive=true)
end

@testset "run_logged handles success, errors, and InterruptException" begin
  dir = mktempdir()
  log_file = joinpath(dir, "crash.log")

  @test CrashLog.run_logged(() -> 42; path=log_file, io=nothing) == 0
  @test !isfile(log_file)

  @test CrashLog.run_logged(() -> throw(InterruptException()); path=log_file, io=nothing) == 130
  @test !isfile(log_file)

  @test CrashLog.run_logged(() -> error("top-level boom");
                            path=log_file, version="2.0.0",
                            args=["a.md"], context=() -> "  window 1: path=\"a.md\"",
                            io=nothing) == 1
  @test isfile(log_file)
  logged = read(log_file, String)
  @test occursin("top-level boom", logged)
  @test occursin("Ladder: 2.0.0", logged)
  @test occursin("Args: a.md", logged)
  @test occursin("window 1: path=\"a.md\"", logged)

  rm(dir; recursive=true)
end
