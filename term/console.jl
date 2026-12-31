# A program that runs in a terminal of Windows, for pty.jl. Windows calls the
# terminal a pseudo console, and it's had them since the end of 2018.
#
#     c = open_console(["powershell.exe", "-NoLogo"], env, dir, rows, cols)
#     readavailable(c.io)       # what the program wrote. Windows adds the codes that put it in its place.
#     write(c.io, "dir\r")
#     resize_console!(c.program, 30, 100)
#     process_running(c.program)
#     close_console!(c.program)
#
# Each end that Ladder has is one of Julia's own pipes, so its reading and
# writing wait as they do for any other program.

const Handle = Ptr{Cvoid}
const kernel32 = "kernel32"

"A program in a pseudo console. It answers what a `Base.Process` does."
mutable struct Program
  handle::Handle
  id::UInt32
  console::Handle            # C_NULL once it's closed
  exitcode::Int
  ended::Threads.Event
  lock::ReentrantLock
  children::Tuple{Float64,Bool}   # when Windows was last asked whether the program had started another, and what it said
end

"The two ends that Ladder has: one gives what the program wrote, and the other is what it reads"
struct Ends <: IO
  from::Base.PipeEndpoint
  to::Base.PipeEndpoint
end
Base.eof(e::Ends) = eof(e.from)
Base.readavailable(e::Ends) = readavailable(e.from)
Base.isopen(e::Ends) = isopen(e.from)
Base.unsafe_write(e::Ends, p::Ptr{UInt8}, n::UInt) = unsafe_write(e.to, p, n)
Base.write(e::Ends, bytes::Vector{UInt8}) = write(e.to, bytes)
Base.close(e::Ends) = (close(e.to); close(e.from))

Base.process_running(p::Program) = !p.ended.set
Base.getpid(p::Program) = p.id
Base.wait(p::Program) = wait(p.ended)
Base.kill(p::Program, _=nothing) = (process_running(p) && @ccall(kernel32.TerminateProcess(p.handle::Handle, 1::UInt32)::Cint); nothing)

os_handle(end_) = reinterpret(Handle, Base._fd(end_))
size_of(rows, cols) = UInt32(clamp(cols, 1, 32767)) | UInt32(clamp(rows, 1, 32767)) << 16
wide(s::AbstractString) = push!(transcode(UInt16, String(s)), 0x0000)

"What Windows says of the error that it just gave"
trouble(what) = (n = Libc.GetLastError(); error("$what: $(Libc.FormatMessage(n))"))

"The program to start for `command`, with a script of cmd.exe's started by cmd.exe"
started_by(command) = begin
  found = something(Sys.which(command[1]), command[1])
  lowercase(splitext(found)[2]) in (".cmd", ".bat") ? ["cmd.exe", "/d", "/c", found, command[2:end]...] : [found, command[2:end]...]
end

"Start `command` in a pseudo console of `rows` lines and `cols` cells, and give the ends of its pipes and the program"
open_console(command::Vector{String}, env, dir, rows, cols) = begin
  output, input = Pipe(), Pipe()
  # Windows' own ends wait for each read and write, and Ladder's don't
  Base.link_pipe!(output; reader_supports_async=true, writer_supports_async=false)
  Base.link_pipe!(input; reader_supports_async=false, writer_supports_async=true)
  made = Ref{Handle}(C_NULL)
  went = @ccall kernel32.CreatePseudoConsole(size_of(rows, cols)::UInt32, os_handle(input.out)::Handle, os_handle(output.in)::Handle, 0::UInt32, made::Ref{Handle})::Int32
  close(input.out)     # the console has its own copies
  close(output.in)
  if went != 0
    close(input); close(output)
    error("Windows gave no terminal (error $(string(went % UInt32, base=16))).")
  end
  console = made[]
  # Say which console the program is in
  room = Ref{Csize_t}(0)
  @ccall kernel32.InitializeProcThreadAttributeList(C_NULL::Handle, 1::UInt32, 0::UInt32, room::Ref{Csize_t})::Cint
  list = zeros(UInt8, room[])
  start, about = zeros(UInt8, 112), zeros(UInt8, 24)     # a STARTUPINFOEXW and a PROCESS_INFORMATION
  line = wide(Base.escape_microsoft_c_args(started_by(command)...))
  names = sort!(collect(env), by=uppercase ∘ first)
  block = push!(reduce(vcat, (wide("$k=$v") for (k, v) in names); init=UInt16[]), 0x0000)
  folder = wide(dir)
  ok = GC.@preserve list start about begin
    @ccall kernel32.InitializeProcThreadAttributeList(pointer(list)::Handle, 1::UInt32, 0::UInt32, room::Ref{Csize_t})::Cint
    @ccall kernel32.UpdateProcThreadAttribute(pointer(list)::Handle, 0::UInt32, 0x00020016::Csize_t, console::Handle, sizeof(Handle)::Csize_t, C_NULL::Handle, C_NULL::Handle)::Cint
    unsafe_store!(Ptr{UInt32}(pointer(start)), UInt32(112))
    unsafe_store!(Ptr{UInt32}(pointer(start) + 60), 0x00000100)     # it has no input and output but the console's, whatever Ladder has
    unsafe_store!(Ptr{Handle}(pointer(start) + 104), Handle(pointer(list)))
    done = @ccall kernel32.CreateProcessW(C_NULL::Handle, line::Ptr{UInt16}, C_NULL::Handle, C_NULL::Handle, 0::Cint, 0x00080400::UInt32,
                                          block::Ptr{UInt16}, folder::Ptr{UInt16}, pointer(start)::Handle, pointer(about)::Handle)::Cint
    why = done == 0 ? Libc.GetLastError() : UInt32(0)
    @ccall kernel32.DeleteProcThreadAttributeList(pointer(list)::Handle)::Cvoid
    done == 0 ? why : nothing
  end
  if ok !== nothing
    @ccall kernel32.ClosePseudoConsole(console::Handle)::Cvoid
    close(input); close(output)
    error("$(command[1]) didn't start: $(Libc.FormatMessage(ok))")
  end
  process, thread = reinterpret(Handle, about[1:16])
  @ccall kernel32.CloseHandle(thread::Handle)::Cint
  p = Program(process, reinterpret(UInt32, about[17:20])[1], console, 0, Threads.Event(), ReentrantLock(), (0.0, false))
  Threads.@spawn await_end!(p)
  (io=Ends(output.out, input.in), program=p)
end

"Wait for the program to end, and then close its console: its output ends only then"
await_end!(p::Program) = begin
  over = Base.AsyncCondition()
  waiting = Ref{Handle}(C_NULL)
  @ccall kernel32.RegisterWaitForSingleObject(waiting::Ref{Handle}, p.handle::Handle, cglobal(:uv_async_send)::Handle, over.handle::Handle,
                                              0xffffffff::UInt32, 8::UInt32)::Cint     # once
  wait(over)
  @ccall kernel32.UnregisterWait(waiting[]::Handle)::Cint
  close(over)
  code = Ref{UInt32}(0)
  @ccall kernel32.GetExitCodeProcess(p.handle::Handle, code::Ref{UInt32})::Cint
  p.exitcode = Int(code[] % Int32)
  notify(p.ended)
  close_console!(p)
  @ccall kernel32.CloseHandle(p.handle::Handle)::Cint
end

"Close the console of `p`. Windows ends each program in it, and gives the last of what they wrote."
close_console!(p::Program) = begin
  console = @lock p.lock begin
    c = p.console
    p.console = C_NULL
    c
  end
  console == C_NULL || @ccall gc_safe=true kernel32.ClosePseudoConsole(console::Handle)::Cvoid
  nothing
end

resize_console!(p::Program, rows, cols) =
  @lock p.lock (p.console == C_NULL || @ccall kernel32.ResizePseudoConsole(p.console::Handle, size_of(rows, cols)::UInt32)::Int32)

"True when a program that `p` started runs, as Windows said in the last fifth of a second"
has_child(p::Program) = begin
  at, was = p.children
  time() - at < 0.2 && return was
  now = asked_child(p.id)
  p.children = (time(), now)
  now
end

asked_child(id::UInt32) = begin
  list = @ccall kernel32.CreateToolhelp32Snapshot(2::UInt32, 0::UInt32)::Handle     # every process
  list == Handle(-1 % UInt) && return false
  entry = zeros(UInt8, 568)
  try
    GC.@preserve entry begin
      unsafe_store!(Ptr{UInt32}(pointer(entry)), UInt32(568))
      more = @ccall kernel32.Process32FirstW(list::Handle, pointer(entry)::Handle)::Cint
      while more != 0
        if unsafe_load(Ptr{UInt32}(pointer(entry) + 32)) == id
          # The window of the console itself is a program too
          name = transcode(String, [unsafe_load(Ptr{UInt16}(pointer(entry) + 44), i) for i in 1:12])
          startswith(lowercase(name), "conhost.exe") || return true
        end
        more = @ccall kernel32.Process32NextW(list::Handle, pointer(entry)::Handle)::Cint
      end
    end
    false
  finally
    @ccall kernel32.CloseHandle(list::Handle)::Cint
  end
end
