# Tests of where an installed program is, and of how a .cmd file of npm's is
# started. Run them with `julia --project=. test/programs_test.jl`.

@use Test: @test, @testset
@use "../programs" find_program program_words unix_shell end_program
@use "../programs" => Programs

const dir = realpath(mktempdir())
"A file at `names` in the test's folder that holds `text` and can run"
program(text, names...) = (path = joinpath(dir, names...); mkpath(dirname(path)); write(path, text); chmod(path, 0o755); path)

@testset "a program is found on the PATH, and then in its own folders" begin
  ending = Sys.iswindows() ? ".exe" : ""
  there = program("", "bin", "a-program" * ending)
  other = program("", "more", "another" * ending)
  @test find_program("a-program") === nothing && find_program("a-program", [dirname(other)]) === nothing
  @test find_program("a-program", [dirname(other), dirname(there)]) == there
  mark = Sys.iswindows() ? ";" : ":"
  withenv("PATH" => join([dirname(there), get(ENV, "PATH", "")], mark)) do
    @test find_program("a-program") == there && find_program("another", [dirname(other)]) == other
  end
end

@testset "a .cmd file of npm's gives the program that it starts" begin
  start(line) = "@ECHO off\r\nCALL :find_dp0\r\nIF EXIST \"%dp0%\\node.exe\" (\r\n  SET \"_prog=%dp0%\\node.exe\"\r\n)\r\n$line\r\n"
  # A file of JavaScript, with Node before it
  js = program("", "npm", "node_modules", "codex", "bin", "codex.js")
  cmd = program(start("endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & \"%_prog%\"  \"%dp0%\\node_modules\\codex\\bin\\codex.js\" %*"), "npm", "codex.cmd")
  if Sys.iswindows()
    @test last(program_words(cmd)) == js && length(program_words(cmd)) == 2 && occursin("node", first(program_words(cmd)))
    node = program("", "npm", "node.exe")
    @test program_words(cmd) == [node, js]
    # A program of its own
    exe = program("", "npm", "node_modules", "claude", "claude.exe")
    @test program_words(program(start("\"%dp0%\\node_modules\\claude\\claude.exe\"   %*"), "npm", "claude.cmd")) == [exe]
    @test find_program("claude", [joinpath(dir, "npm")]) == joinpath(dir, "npm", "claude.cmd")
  end
  # Any other file starts by itself
  other = program("@echo hello\r\n", "npm", "other.cmd")
  @test program_words(other) == [other] && program_words(js) == [js] && program_words(joinpath(dir, "npm", "claude")) == [joinpath(dir, "npm", "claude")]
end

@testset "a script of sh runs" begin
  script = program("#!/bin/sh\necho sent\n", "publish")
  if !Sys.iswindows() || find_program("git") !== nothing
    @test readchomp(`$(unix_shell()) -c 'exec "$0" 2>&1' $script`) == "sent"
  end
end

@testset "a program that ends takes what it started with it" begin
  # Each one waits for a minute in a program of its own, as npm's Codex waits for the one that does the work
  waits = Sys.iswindows() ? `cmd /c "ping -n 60 127.0.0.1"` : `sleep 60`
  quiet(cmd) = run(pipeline(Sys.iswindows() ? Cmd(cmd; windows_hide=true) : cmd, stdout=devnull, stderr=devnull), wait=false)
  one, other = quiet(waits), quiet(waits)
  below(p) = [child for (child, parent) in Programs.started_by() if parent == getpid(p)]
  if Sys.iswindows()
    from = time()
    while (isempty(below(one)) || isempty(below(other))) && time() - from < 10; sleep(0.05) end
    mine, others = below(one), below(other)
    @test !isempty(mine) && !isempty(others)
  end
  end_program(one)
  from = time()
  while process_running(one) && time() - from < 5; sleep(0.05) end
  @test !process_running(one) && process_running(other)
  if Sys.iswindows()
    alive = first.(Programs.started_by())
    @test !any(in(alive), mine) && all(in(alive), others)
  end
  end_program(other)
  end_program(one)   # one that has ended already is no fault
end
