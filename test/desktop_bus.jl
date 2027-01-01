# A D-Bus of a test's own, and a program on it that answers as a desktop's
# would. A test on Linux uses it, so that it needs no desktop:
#
#     with_desktop_bus() do
#       stop = answer!("org.freedesktop.Notifications", (interface, name, args, signal) -> Any[UInt32(1)])
#       …
#       stop()
#     end

@use "../system/dbus" => DBus

"Do `f` with the person's bus as one that nothing else is on. It's false when this computer has no dbus-daemon."
with_desktop_bus(f) = begin
  program = Sys.islinux() ? Sys.which("dbus-daemon") : nothing
  program === nothing && return false
  out = Pipe()
  # A bus that starts no program by itself, as the computer's own would start its desktop's
  settings = tempname()
  write(settings, """
    <busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen>
    <policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>
    """)
  p = run(pipeline(`$program --config-file=$settings --nofork --nopidfile --print-address=1`, stdout=out, stderr=devnull); wait=false)
  close(out.in)
  try
    withenv(f, "DBUS_SESSION_BUS_ADDRESS" => strip(readline(out)))
  finally
    kill(p)
  end
  true
end

"""
Be the program called `name` on the bus, which gives each call the values that
`f` gives for it. `f` can send a signal with `signal(path, interface, name,
values...)`. Call what this gives to stop.
"""
answer!(f, name) = begin
  bus = DBus.open_bus()
  DBus.call(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName", name, UInt32(0))
  fn, on = DBus.fn, Ref(true)
  waiting = Any[]
  part(m, which) = DBus.text_at(@ccall $(fn(which))(m::Ptr{Cvoid})::Ptr{UInt8})
  send(m, values) = begin
    at = DBus.room()
    @ccall $(fn(:dbus_message_iter_init_append))(m::Ptr{Cvoid}, at::Ptr{UInt64})::Cvoid
    foreach(v -> DBus.add!(at, v), values)
    @ccall $(fn(:dbus_connection_send))(bus::Ptr{Cvoid}, m::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::UInt32
    @ccall gc_safe=true $(fn(:dbus_connection_flush))(bus::Ptr{Cvoid})::Cvoid
    DBus.forget(m)
  end
  signal(path, interface, name, values...) = push!(waiting, (path, interface, name, values))
  work = errormonitor(Threads.@spawn while on[]
    @ccall gc_safe=true $(fn(:dbus_connection_read_write))(bus::Ptr{Cvoid}, 20::Cint)::UInt32
    while (m = @ccall $(fn(:dbus_connection_pop_message))(bus::Ptr{Cvoid})::Ptr{Cvoid}) != C_NULL
      if (@ccall $(fn(:dbus_message_get_type))(m::Ptr{Cvoid})::Cint) == 1
        values = Base.invokelatest(f, part(m, :dbus_message_get_interface), part(m, :dbus_message_get_member), DBus.contents(m), signal)
        values === nothing || send((@ccall $(fn(:dbus_message_new_method_return))(m::Ptr{Cvoid})::Ptr{Cvoid}), values)
      end
      DBus.forget(m)
    end
    while !isempty(waiting)
      path, interface, name, values = popfirst!(waiting)
      send((@ccall $(fn(:dbus_message_new_signal))(path::Cstring, interface::Cstring, name::Cstring)::Ptr{Cvoid}), values)
    end
  end)
  (; signal, stop=() -> (on[] = false; wait(work); DBus.close_bus(bus)))
end

export with_desktop_bus, answer!, DBus
