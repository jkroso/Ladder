# Run the tests in one or more Julia processes that stay open, so that a change
# to a source file costs a reload of the changed code and not a new start of
# Julia. The script `test/hot` starts workers and sends them tests:
#
#     test/hot                          # start one worker in the foreground
#     test/hot start 3                  # start a pool of 3 background workers
#     test/hot add                      # start one extra worker in the foreground
#     test/hot status                   # list running workers and queued tests
#     test/hot test/board_view_test.jl  # run one test in an idle worker
#     test/hot all                      # run every test across all running workers
#     test/hot stop                     # end all running workers
#
# The first test that loads main.jl takes about half a minute, since Kip loads
# each file from its source here. After that a test takes seconds. Before each
# test, the worker loads what changed in the files that Kip has loaded. The
# code that reads a file and runs what changed in it is UI.jl's own, from its
# `examples/hot_reload.jl`, so a test sees a change the way the app does when
# you run it with hot reload.
#
# A request is a file in `<HOT_DIR>/req` whose name ends in `.req`, with three
# (or four) lines: the test file, the file for its output, the file to write
# when the test is done ("pass" or "fail"), and optionally a path to copy the
# finished log to (e.g. `<HOT_DIR>/logs/<name>.log`). Each worker atomically
# claims a `.req` file by moving it into `<HOT_DIR>/claimed/<id>.<pid>.req`, so
# multiple workers safely run different tests in parallel from the same queue.
#
# What to know:
#   - A struct with new fields makes its file, and the files that use it, run
#     again from the top. That takes longer, once.
#   - A method that you delete stays until the process starts again.
#   - Every test shares the one process. When a test ends, each Ref that its
#     text sets, like `K.SETTINGS_FILE[] = ...` or `K.AGENT_COMMAND[] = ...`,
#     gets back the value it had before the test, and so does the environment:
#     see put_back.jl. So do the toasts, the problems and the agents' changes
#     that every window shows. A window that the test left open closes. UI.jl
#     forgets the test's windows, so a later window doesn't get their popups.
#     Other things stay as the test left them: what's in another table of
#     Ladder's, a function that a test defined again with `@eval K`, a program
#     that it started. So a test can fail here and pass by itself. Run a test
#     that fails here once in a process of its own, and do the same with the
#     tests of what you changed before you call the work done:
#     `KIP_FROZEN=1 julia -O0 --project=. test/board_view_test.jl`.
#   - A test that saves pictures reads `LADDER_SHOTS` from this process, so
#     set it when you start the process.
#   - Julia counts the lines that run in Ladder's files (test/hot starts it with
#     `--code-coverage`). After each test the worker writes what the test ran to
#     `test/.hot/cover`, so that `test/hot changed` can pick the tests that run
#     the code you changed: see cover.jl and pick.jl.
#   - A worker that runs no test for HOT_IDLE seconds (30 minutes if you don't
#     say, 0 for never) stops, so that it gives its memory back.
#   - A worker grows with each test and never gives the memory back: on
#     2026-12-03 four workers held 10 to 11 GB each, and the Mac ran out. So
#     a worker that holds more than HOT_MEM GB (5 if you don't say, 0 for no
#     limit) after a test starts a new worker in the background and stops. The
#     figure is the one in the MEM column of `top`, compressed memory included.

using Kip, Logging
include("put_back.jl")
include("cover.jl")

ENV["KIP_FROZEN"] = "1"   # Kip loads each file from its source, so each has a module to load changes into
const HOT_DIR = abspath(get(ENV, "HOT_DIR", joinpath(@__DIR__, ".hot")))
const REQUESTS = joinpath(HOT_DIR, "req")
const CLAIMED = joinpath(HOT_DIR, "claimed")
const WORKERS = joinpath(HOT_DIR, "workers")
const WORKER_PID = getpid()
const WORKER_FILE = joinpath(WORKERS, string(WORKER_PID))

# UI.jl's folder is where Kip loads this small file of it from
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc
const UI = dirname(dirname(only(path for path in keys(Kip.modules) if endswith(path, joinpath("Interface", "objc.jl")))))

# The parts of hot_reload.jl that read a file's code and run what changed in it. The parts that
# are about its window stay out.
const WINDOW_PARTS = ("GLFW", "MiniFB", "ARGS", "started", "Threads.", "entry", "KIP_FROZEN", "while true", "using Kip")
for ex in Meta.parseall(read(joinpath(UI, "examples", "hot_reload.jl"), String)).args
  ex isa Expr || continue
  any(part -> occursin(part, string(ex)), WINDOW_PARTS) && continue
  Core.eval(@__MODULE__, ex)
end
const saved = Ref(false)
restart!() = (restart[] = true)

"Load every change since the last look. A struct with new fields makes its file and the files that use it run again."
reload_all!() = begin
  for _ in 1:20
    restart[] = false
    reload!()
    restart[] || break
  end
  isdefined(@__MODULE__, :UIAbstract) && (UIAbstract.epoch[] += 1)
end

# Ladder is loaded before the first test, so that its Refs are known, with their values, before
# a test sets them. Then the first test's Refs go back too.
@use "../main" => Ladder
# UI.jl's tables of what it keeps for each window: see `forget_windows!` in put_back.jl
@use "github.com/jkroso/UI.jl/Interface/draw" => Draw
@use "github.com/jkroso/UI.jl/Interface/abstract" => UIAbstract
track!()

"What a test file's own `exit()` throws here, so that the process stays open"
struct Ended <: Exception
  code::Int
end

"Run the test file at `path` in a module of its own, with its output in the file `log`. True when it passed."
run_test(path, log) = open(log, "w") do io
  redirect_stdio(stdout=io, stderr=io) do
    t = time()
    m = Module(:HotTest)
    before = left = nothing
    env = env_now()
    before_mods = Set(keys(Kip.modules))
    ok = try
      reload_all!()
      before = refs_now()
      left = left_now(Ladder)
      Core.eval(m, :(using Kip))
      isdefined(m, :include) || Core.eval(m, :(include(path) = Base.include($m, path)))
      Core.eval(m, :(exit(code=0) = throw($Ended(code))))
      Cover.cover_start!()
      Base.include(m, path)
      true
    catch e
      drop_half_loaded!(before_mods)
      # A file that ends with `exit()` is done. The error can come inside the one that says where it was thrown.
      while e isa LoadError
        e = e.error
      end
      e isa Ended ? e.code == 0 : (showerror(stderr, e, catch_backtrace()); println(stderr); false)
    end
    # What the test ran of Ladder's code, for `test/hot changed`. Not when the reload failed and the test never ran.
    if before !== nothing
      try Cover.cover_save!(path, ok) catch e; println(stderr, "Couldn't save what the test ran: ", sprint(showerror, e)) end
    end
    # The Refs that the test set go back to what they were, so the next test doesn't get them
    if before !== nothing
      try
        back = put_back!(before, path, m)
        isempty(back) || println("Put back: ", join(back, ", "))
      catch e
        println(stderr, "Couldn't put back the Refs that the test set: ", sprint(showerror, e))
      end
    end
    # So does the environment
    back = put_back_env!(env)
    isempty(back) || println("Put back in the environment: ", join(back, ", "))
    # So do the lists that every window shows from, and the windows that it left open close
    if left !== nothing
      try
        back = Base.invokelatest(clear_left!, Ladder, left)
        isempty(back) || println("Put back: ", join(back, ", "))
      catch e
        println(stderr, "Couldn't put back what the test left: ", sprint(showerror, e))
      end
    end
    # UI.jl forgets the test's windows, which the test is done with, so that a later window doesn't get their popups
    try forget_windows!(Draw) catch e; println(stderr, "Couldn't make UI.jl forget the test's windows: ", sprint(showerror, e)) end
    # Watch the files that this test loaded, as they are now, so that a change that's saved later is seen
    track!()
    println(ok ? "PASS " : "FAIL ", path, " in ", round(time() - t, digits=1), " s")
    flush(stdout); flush(stderr)
    ok
  end
end

mkpath(REQUESTS)
mkpath(CLAIMED)
mkpath(WORKERS)
write(WORKER_FILE, string(WORKER_PID, "\n"))
atexit() do
  rm(WORKER_FILE, force=true)
  # Julia writes its line counts when it ends, to the file that test/hot names: keep it small
  Cover.counting() && ccall(:jl_clear_coverage_data, Cvoid, ())
end
const IDLE = parse(Float64, get(ENV, "HOT_IDLE", "1800"))
last_test = time()
const MEM_LIMIT = parse(Float64, get(ENV, "HOT_MEM", "5"))

"The memory that this process holds, in GB, as `top` shows it in its MEM column"
function footprint_gb()
  info = zeros(UInt64, 64)   # rusage_info_v2: a 16-byte uuid, then 64-bit fields
  ccall(:proc_pid_rusage, Cint, (Cint, Cint, Ptr{UInt64}), WORKER_PID, 2, info) == 0 || return 0.0
  info[10] / 2^30            # ri_phys_footprint
end

"Start a new worker in the background, in the same pool, to take this one's place"
start_replacement() =
  run(pipeline(detach(`$(joinpath(@__DIR__, "hot")) _worker`), stdin=devnull, stdout=devnull, stderr=devnull), wait=false)

"Atomically claim one `.req` file from `REQUESTS` for this worker, or return `nothing`."
function claim_request()
  names = try
    sort(filter(endswith(".req"), readdir(REQUESTS)))
  catch
    String[]
  end
  my_stop = "stop-$(WORKER_PID).req"
  for name in names
    startswith(name, "stop-") && name != my_stop && continue
    src = joinpath(REQUESTS, name)
    dst = joinpath(CLAIMED, "$(chop(name, tail=4)).$(WORKER_PID).req")
    try
      mv(src, dst)
      return (name, dst)
    catch
      # Another worker claimed it first
    end
  end
  nothing
end

"Write `text` to `dest` atomically via a sibling temp file."
function write_atomic(dest::String, text::String)
  tmp = "$(dest).tmp.$(WORKER_PID)"
  write(tmp, text)
  mv(tmp, dest; force=true)
end

say("Worker $(WORKER_PID) ready. Run a test from another terminal: test/hot test/board_view_test.jl")
while true
  claimed = claim_request()
  if claimed === nothing
    if IDLE > 0 && time() - last_test > IDLE
      say("[$(WORKER_PID)] No test for $(round(Int, IDLE / 60)) minutes. Stopping, to give back the memory.")
      exit(0)
    end
    sleep(0.2)
    continue
  end
  global last_test = time()
  name, claimed_path = claimed
  try
    lines = readlines(claimed_path)
    if name == "stop.req" || name == "stop-$(WORKER_PID).req"
      rm(claimed_path, force=true)
      exit(0)
    end
    length(lines) >= 3 || continue
    test, log, done = lines[1:3]
    latest_log = length(lines) >= 4 ? lines[4] : ""
    say("[$(WORKER_PID)] Running ", short(test))
    ok = Base.invokelatest(run_test, abspath(test), log)
    if !isempty(latest_log) && latest_log != log && isfile(log)
      try
        tmp = "$(latest_log).tmp.$(WORKER_PID)"
        cp(log, tmp; force=true)
        mv(tmp, latest_log; force=true)
      catch
      end
    end
    write_atomic(done, ok ? "pass" : "fail")
    say("[$(WORKER_PID)] ", ok ? "  passed" : "  FAILED")
  finally
    rm(claimed_path, force=true)
    global last_test = time()
  end
  gb = footprint_gb()
  if MEM_LIMIT > 0 && gb > MEM_LIMIT
    say("[$(WORKER_PID)] This worker holds $(round(gb, digits=1)) GB, more than HOT_MEM ($(MEM_LIMIT) GB). Starting a new worker in its place, and stopping.")
    try
      start_replacement()
    catch err
      say("[$(WORKER_PID)] The new worker didn't start: ", sprint(showerror, err))
    end
    exit(0)
  end
end
