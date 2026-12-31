# Write unhandled top-level exceptions to ~/Library/Application Support/Ladder/crash.log
# so a crash in Ladder.app (whose stderr goes to /dev/null under Finder/Dock) leaves a
# full timestamped error and stacktrace on disk.

@use "../dates" time_text
@use "./facts" => Facts

export CRASH_LOG_MAX_BYTES, crash_log_path, crash_context, format_crash, log_crash!, run_logged, leave

const CRASH_LOG_MAX_BYTES = 512_000

"Path to Ladder's crash log in ~/Library/Application Support/Ladder."
crash_log_path(dir::AbstractString=Facts.support_dir()) = joinpath(dir, "crash.log")

"Collect safe diagnostic context from currently open Ladder editors without ever throwing."
crash_context(editors) = begin
  lines = String[]
  try
    for (i, e) in enumerate(editors)
      path = try string(e.buf.path) catch; "" end
      folder = try string(e.folder) catch; "" end
      view = try string(e.buf.view) catch; "" end
      popup = try string(e.popup) catch; "" end
      extra = (isempty(popup) || popup == "none") ? "" : " popup=$popup"
      push!(lines, "  window $i: path=$(repr(path)) folder=$(repr(folder)) view=$view$extra")
    end
  catch
  end
  join(lines, "\n")
end

"Format a crash record with timestamp, app version, process metadata, optional context, and backtrace."
format_crash(@nospecialize(e), bt;
             version::AbstractString="",
             args::AbstractVector{<:AbstractString}=String[],
             context::AbstractString="",
             when::Real=time()) = begin
  stamp = time_text("%Y-%m-%dT%H:%M:%S%z", Float64(when))
  io = IOBuffer()
  println(io, "=== ", stamp, " ===")
  isempty(version) || println(io, "Ladder: ", version)
  println(io, "Julia: ", VERSION, " (", Sys.MACHINE, ")  PID: ", getpid())
  isempty(args) || println(io, "Args: ", join(args, " "))
  if !isempty(context)
    println(io, "State:")
    println(io, context)
  end
  println(io)
  try
    Base.showerror(io, e, bt)
  catch fmt_err
    println(io, "ERROR (showerror failed with ", typeof(fmt_err), "): ", typeof(e))
    try Base.show_backtrace(io, bt) catch end
  end
  println(io)
  println(io)
  String(take!(io))
end

"""
Append a formatted crash record to `path` (rotating to `crash.prev.log` once
`path` exceeds `max_bytes`), and echo it to `io` when given. Never throws.
Returns the written path, or `nothing` if writing failed.
"""
log_crash!(@nospecialize(e), bt;
           path::AbstractString=crash_log_path(),
           version::AbstractString="",
           args::AbstractVector{<:AbstractString}=String[],
           context::AbstractString="",
           max_bytes::Int=CRASH_LOG_MAX_BYTES,
           io::Union{IO,Nothing}=stderr) = begin
  entry = format_crash(e, bt; version, args, context)
  written = false
  try
    mkpath(dirname(path))
    if isfile(path) && filesize(path) > max_bytes
      prev = joinpath(dirname(path), "crash.prev.log")
      mv(path, prev; force=true)
    end
    open(path, "a") do f
      write(f, entry)
      flush(f)
    end
    written = true
  catch log_err
    if io !== nothing
      try println(io, "Failed to write crash log to ", path, ": ", sprint(showerror, log_err)) catch end
    end
  end
  if io !== nothing
    try
      print(io, entry)
      written && println(io, "Crash log written to ", path)
      flush(io)
    catch
    end
  end
  written ? String(path) : nothing
end

"""
Run `f()` and return `0`. On `InterruptException`, return `130` without writing a
crash log. On any other unhandled exception, write a crash record via `log_crash!`
and return `1`.
"""
run_logged(f;
           path::AbstractString=crash_log_path(),
           version::AbstractString="",
           args::AbstractVector{<:AbstractString}=String[],
           context=()->"",
           max_bytes::Int=CRASH_LOG_MAX_BYTES,
           io::Union{IO,Nothing}=stderr) = begin
  try
    f()
    0
  catch e
    e isa InterruptException && return 130
    bt = catch_backtrace()
    ctx = try context isa AbstractString ? String(context) : String(context()) catch; "" end
    log_crash!(e, bt; path, version, args, context=ctx, max_bytes, io)
    1
  end
end

"""
End Ladder with the exit code `code`, as Julia's exit does but with no
finalizers. Julia's exit runs the finalizer of every object, even one that code
on another thread still uses, so that code crashes Ladder, as a regex that it
matches does. The `atexit` functions still run.
"""
leave(code::Integer) = begin
  try Base._atexit(Cint(code)) catch err; Core.println(Core.stderr, "An atexit function failed: ", err) end
  try flush(stdout); flush(stderr) catch end
  ccall(:_exit, Union{}, (Cint,), code)
end
