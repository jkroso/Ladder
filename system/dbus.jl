# Talking to the other programs of a Linux desktop over D-Bus, with the
# system's own libdbus. The program that shows notifications and the one that
# keeps passwords both listen on the person's bus.
#
#     with_bus() do bus
#       call(bus, "org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
#            "Notify", "Ladder", UInt32(0), "ladder", "Title", "Text", String[], Dict("urgency" => Variant(0x01)), Int32(-1))
#     end                                         # [0x0000000c]: the values that came back
#
# Julia's values are D-Bus's: a String, a Bool, a number of a size that it
# has, a `Path`, a `Variant`, and a vector, a tuple or a Dict of them. A call
# waits for its answer, so it isn't for the window's thread. A program that
# isn't there, or that says no, is an error of the kind `Refused`.
#
# Other programs can call Ladder too, by a name that it takes with `take_name!`:
# `answer!` gives each call to a function.
#
# Use a bus on one thread at a time. This only works on Linux.

using Libdl

export Path, Variant, Refused, open_bus, close_bus, with_bus, call, listen!, next_signal, bus_fd, has_owner, signature,
       take_name!, drop_name!, answer!, signal!, let_go_at_end!

"The path of an object in another program"
struct Path; text::String end
"A value whose type goes with it"
struct Variant; value::Any end
Base.:(==)(a::Variant, b::Variant) = a.value == b.value

"What another program said when it didn't do what it was asked. `name` is the error's own name, like org.freedesktop.DBus.Error.ServiceUnknown."
struct Refused <: Exception; name::String; words::String end
Base.showerror(io::IO, e::Refused) = print(io, isempty(e.words) ? e.name : e.words)

const handle = Ref(C_NULL)
__init__() = (handle[] = C_NULL; nothing)
"libdbus, or C_NULL when this computer hasn't got it"
lib() = begin
  Sys.islinux() || return C_NULL
  handle[] == C_NULL || return handle[]
  found = Libdl.dlopen("libdbus-1.so.3"; throw_error=false)
  found === nothing && return C_NULL
  # Each thread can have a bus of its own
  ccall(Libdl.dlsym(found, :dbus_threads_init_default), UInt32, ())
  handle[] = found
end
fn(name) = Libdl.dlsym(lib(), name)

# libdbus writes an error, and its place in a message, to room that it's given. It's more than it needs.
room() = zeros(UInt64, 32)
const Room = Vector{UInt64}
failed(e::Room) = (@ccall $(fn(:dbus_error_is_set))(e::Ptr{UInt64})::UInt32) != 0
"The error in `e` as Julia has it, and free it"
refused(e::Room) = begin
  name, words = GC.@preserve e (p = Ptr{Ptr{UInt8}}(pointer(e)); (unsafe_string(unsafe_load(p)), unsafe_string(unsafe_load(p, 2))))
  @ccall $(fn(:dbus_error_free))(e::Ptr{UInt64})::Cvoid
  Refused(name, words)
end

"""
A connection of this thread's own to the person's bus, or to the computer's
with `system`. It's nothing when there's no such bus, or no libdbus.
"""
open_bus(; system=false) = begin
  lib() == C_NULL && return nothing
  e = room()
  @ccall $(fn(:dbus_error_init))(e::Ptr{UInt64})::Cvoid
  bus = @ccall gc_safe=true $(fn(:dbus_bus_get_private))((system ? 1 : 0)::Cint, e::Ptr{UInt64})::Ptr{Cvoid}
  bus == C_NULL && (failed(e) && refused(e); return nothing)
  # Without this, libdbus ends Ladder when the bus goes away
  @ccall $(fn(:dbus_connection_set_exit_on_disconnect))(bus::Ptr{Cvoid}, 0::UInt32)::Cvoid
  bus
end
close_bus(bus::Ptr{Cvoid}) = begin
  @ccall $(fn(:dbus_connection_close))(bus::Ptr{Cvoid})::Cvoid
  @ccall $(fn(:dbus_connection_unref))(bus::Ptr{Cvoid})::Cvoid
  nothing
end

"Have Linux take back the memory of the thread that calls this once it ends. Nobody waits for a thread that talks to the desktop."
let_go_at_end!() = @ccall pthread_detach(@ccall(pthread_self()::Culong)::Culong)::Cint

"Do `f` with a bus, and close the bus. It's an error of the kind `Refused` when there's none."
with_bus(f; system=false) = begin
  bus = open_bus(; system)
  bus === nothing && throw(Refused("org.freedesktop.DBus.Error.NoServer", "This desktop has no D-Bus."))
  try f(bus) finally close_bus(bus) end
end

# --- values ---------------------------------------------------------------------------------------

"How D-Bus writes the type of a value: \"s\" is a String and \"a{sv}\" a Dict of Strings and Variants"
signature(::Type{UInt8}) = "y"
signature(::Type{Bool}) = "b"
signature(::Type{Int16}) = "n"
signature(::Type{UInt16}) = "q"
signature(::Type{Int32}) = "i"
signature(::Type{UInt32}) = "u"
signature(::Type{Int64}) = "x"
signature(::Type{UInt64}) = "t"
signature(::Type{Float64}) = "d"
signature(::Type{<:AbstractString}) = "s"
signature(::Type{Path}) = "o"
signature(::Type{Variant}) = "v"
signature(::Type{<:AbstractVector{T}}) where T = "a" * signature(T)
signature(::Type{<:AbstractDict{K,V}}) where {K,V} = "a{" * signature(K) * signature(V) * "}"
signature(::Type{T}) where T<:Tuple = "(" * join(signature(t) for t in fieldtypes(T)) * ")"
signature(::Type{T}) where T = error("D-Bus has no type for $T")
signature(x) = signature(typeof(x))

const Plain = Union{UInt8,Int16,UInt16,Int32,UInt32,Int64,UInt64,Float64}

"Add a plain value, which is at `p` and has the type `kind`, at the place `at`"
add_plain!(at::Room, kind::Char, p) = (@ccall($(fn(:dbus_message_iter_append_basic))(at::Ptr{UInt64}, Int32(kind)::Cint, p::Ptr{Cvoid})::UInt32); nothing)
add!(at::Room, x::Plain) = (r = Ref(x); GC.@preserve r add_plain!(at, only(signature(x)), Base.unsafe_convert(Ptr{Cvoid}, r)))
add!(at::Room, x::Bool) = (r = Ref(UInt32(x)); GC.@preserve r add_plain!(at, 'b', Base.unsafe_convert(Ptr{Cvoid}, r)))
add_text!(at::Room, kind::Char, s::String) = (r = Ref(Base.unsafe_convert(Cstring, s)); GC.@preserve s r add_plain!(at, kind, Base.unsafe_convert(Ptr{Cvoid}, r)))
add!(at::Room, x::AbstractString) = add_text!(at, 's', replace(isvalid(x) ? String(x) : map(c -> isvalid(c) ? c : '?', String(x)), '\0' => ""))
add!(at::Room, x::Path) = add_text!(at, 'o', x.text)

"Add what holds other values, of the type `kind`, and fill it with `f`. `inner` is the type of what's in it, when D-Bus asks for that."
add_within!(f, at::Room, kind::Char, inner=nothing) = begin
  sub = room()
  @ccall $(fn(:dbus_message_iter_open_container))(at::Ptr{UInt64}, Int32(kind)::Cint, (inner === nothing ? C_NULL : pointer(inner))::Ptr{UInt8}, sub::Ptr{UInt64})::UInt32
  f(sub)
  @ccall $(fn(:dbus_message_iter_close_container))(at::Ptr{UInt64}, sub::Ptr{UInt64})::UInt32
  nothing
end
add!(at::Room, x::Variant) = (s = signature(x.value); GC.@preserve s add_within!(sub -> add!(sub, x.value), at, 'v', s))
add!(at::Room, x::AbstractVector) = (s = signature(eltype(x)); GC.@preserve s add_within!(sub -> foreach(v -> add!(sub, v), x), at, 'a', s))
add!(at::Room, x::Tuple) = add_within!(sub -> foreach(v -> add!(sub, v), x), at, 'r')
add!(at::Room, x::AbstractDict) = begin
  s = chop(signature(x), head=1, tail=0) |> String
  GC.@preserve s add_within!(at, 'a', s) do sub
    for (k, v) in x
      add_within!(pair -> (add!(pair, k); add!(pair, v)), sub, 'e')
    end
  end
end

const KINDS = Dict('y' => UInt8, 'n' => Int16, 'q' => UInt16, 'i' => Int32, 'u' => UInt32, 'x' => Int64, 't' => UInt64, 'd' => Float64)

kind_at(at::Room) = Char(@ccall $(fn(:dbus_message_iter_get_arg_type))(at::Ptr{UInt64})::Cint)
next!(at::Room) = (@ccall($(fn(:dbus_message_iter_next))(at::Ptr{UInt64})::UInt32); nothing)

"The plain value at the place `at`, which Julia has as a `T`"
plain_at(at::Room, T) = begin
  r = Ref{UInt64}(0)
  @ccall $(fn(:dbus_message_iter_get_basic))(at::Ptr{UInt64}, r::Ref{UInt64})::Cvoid
  GC.@preserve r unsafe_load(Ptr{T}(Base.unsafe_convert(Ptr{UInt64}, r)))
end

"The value at the place `at` of a message, whose type is `kind`"
value_at(at::Room, kind::Char=kind_at(at)) = begin
  basic(T) = plain_at(at, T)
  kind == 'b' && return basic(UInt32) != 0
  haskey(KINDS, kind) && return basic(KINDS[kind])
  kind in "so" && return (s = unsafe_string(basic(Ptr{UInt8})); kind == 'o' ? Path(s) : s)
  kind == 'g' && return unsafe_string(basic(Ptr{UInt8}))
  kind in "avre" || return nothing
  held = values_in(at)
  kind == 'v' ? Variant(only(held)) : kind == 'r' ? Tuple(held) : kind == 'e' ? held[1] => held[2] :
    isempty(held) ? nothing_in(at) : first(held) isa Pair ? Dict(held) : identity.(held)
end
"An empty vector or Dict, for the one with nothing in it at the place `at`"
nothing_in(at::Room) = begin
  kind = Char(@ccall $(fn(:dbus_message_iter_get_element_type))(at::Ptr{UInt64})::Cint)
  kind == 'e' ? Dict{String,Variant}() : kind in "sg" ? String[] : kind == 'o' ? Path[] : kind == 'v' ? Variant[] : get(KINDS, kind, Any)[]
end

"All the values inside the one at the place `at`"
values_in(at::Room) = begin
  sub = room()
  @ccall $(fn(:dbus_message_iter_recurse))(at::Ptr{UInt64}, sub::Ptr{UInt64})::Cvoid
  all_at(sub)
end
all_at(at::Room) = begin
  out = Any[]
  while (kind = kind_at(at)) != '\0'
    push!(out, value_at(at, kind))
    next!(at)
  end
  out
end

"The values of the message `m`"
contents(m::Ptr{Cvoid}) = begin
  at = room()
  (@ccall $(fn(:dbus_message_iter_init))(m::Ptr{Cvoid}, at::Ptr{UInt64})::UInt32) == 0 ? Any[] : all_at(at)
end
forget(m::Ptr{Cvoid}) = (@ccall($(fn(:dbus_message_unref))(m::Ptr{Cvoid})::Cvoid); nothing)

# --- calls and signals ------------------------------------------------------------------------------

"""
Call the function `name` of the interface `interface` of the object at `path`
of the program `to`, with `args`, and give the values that come back. `wait` is
how many seconds it may take.
"""
call(bus::Ptr{Cvoid}, to, path, interface, name, args...; wait=10) = begin
  path isa Path && (path = path.text)
  m = @ccall $(fn(:dbus_message_new_method_call))(to::Cstring, path::Cstring, interface::Cstring, name::Cstring)::Ptr{Cvoid}
  m == C_NULL && error("D-Bus can't make a call of $name")
  e = room()
  @ccall $(fn(:dbus_error_init))(e::Ptr{UInt64})::Cvoid
  answer = try
    at = room()
    @ccall $(fn(:dbus_message_iter_init_append))(m::Ptr{Cvoid}, at::Ptr{UInt64})::Cvoid
    foreach(a -> add!(at, a), args)
    @ccall gc_safe=true $(fn(:dbus_connection_send_with_reply_and_block))(bus::Ptr{Cvoid}, m::Ptr{Cvoid}, round(Int32, 1000wait)::Cint, e::Ptr{UInt64})::Ptr{Cvoid}
  finally
    forget(m)
  end
  answer == C_NULL && throw(refused(e))
  try contents(answer) finally forget(answer) end
end

"True when a program called `name` is on the bus, or the bus can start one"
has_owner(bus::Ptr{Cvoid}, name) = begin
  desk = ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus")
  call(bus, desk..., "NameHasOwner", name)[1] || name in call(bus, desk..., "ListActivatableNames")[1]
end

"Hear the signals that `rule` is about, like \"type='signal',interface='org.freedesktop.Notifications'\", from `next_signal`"
listen!(bus::Ptr{Cvoid}, rule) = (call(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", rule); nothing)

text_at(p::Ptr{UInt8}) = p == C_NULL ? "" : unsafe_string(p)
"What the message `m` is: its interface, its name, the path of the object that it's about and its values"
told(m::Ptr{Cvoid}) = begin
  part(name) = text_at(@ccall $(fn(name))(m::Ptr{Cvoid})::Ptr{UInt8})
  (interface=part(:dbus_message_get_interface), name=part(:dbus_message_get_member), path=part(:dbus_message_get_path), values=contents(m))
end
kind_of(m::Ptr{Cvoid}) = @ccall $(fn(:dbus_message_get_type))(m::Ptr{Cvoid})::Cint   # 1 is a call, and 4 a signal

"""
The next signal that came: its interface, its name, the path of the object that
it's about and its values. It waits up to `wait` seconds for one, and it's
nothing when none came. It's `:closed` when the bus is gone.
"""
next_signal(bus::Ptr{Cvoid}; wait=0) = begin
  until = time() + wait
  while true
    m = @ccall $(fn(:dbus_connection_pop_message))(bus::Ptr{Cvoid})::Ptr{Cvoid}
    if m == C_NULL
      left = until - time()
      on = @ccall gc_safe=true $(fn(:dbus_connection_read_write))(bus::Ptr{Cvoid}, max(0, round(Int32, 1000left))::Cint)::UInt32
      m = @ccall $(fn(:dbus_connection_pop_message))(bus::Ptr{Cvoid})::Ptr{Cvoid}
      m == C_NULL && on == 0 && return :closed
      m == C_NULL && left <= 0 && return nothing
      m == C_NULL && continue
    end
    try
      kind_of(m) == 4 && return told(m)
    finally
      forget(m)
    end
  end
end

"The number of the file that the bus is read from, for `poll`"
bus_fd(bus::Ptr{Cvoid}) = (fd = Ref{Cint}(-1); @ccall($(fn(:dbus_connection_get_unix_fd))(bus::Ptr{Cvoid}, fd::Ref{Cint})::UInt32); fd[])

# --- calls from other programs ------------------------------------------------------------------------

const DESK = ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus")
"Be the program called `name` on the bus. It's false when another program has that name."
take_name!(bus::Ptr{Cvoid}, name) = call(bus, DESK..., "RequestName", name, UInt32(4))[1] in (1, 4)
drop_name!(bus::Ptr{Cvoid}, name) = (call(bus, DESK..., "ReleaseName", name); nothing)

"Put `args` in the message `m`, send it, and free it"
send!(bus::Ptr{Cvoid}, m::Ptr{Cvoid}, args=()) = begin
  at = room()
  @ccall $(fn(:dbus_message_iter_init_append))(m::Ptr{Cvoid}, at::Ptr{UInt64})::Cvoid
  foreach(a -> add!(at, a), args)
  @ccall $(fn(:dbus_connection_send))(bus::Ptr{Cvoid}, m::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::UInt32
  forget(m)
end

"Tell every program that listens of the signal `name` of `interface`, about Ladder's object at `path`"
signal!(bus::Ptr{Cvoid}, path, interface, name, args...) =
  send!(bus, (@ccall $(fn(:dbus_message_new_signal))(path::Cstring, interface::Cstring, name::Cstring)::Ptr{Cvoid}), args)

"""
Answer each call that came from another program, and send what waits to be
sent. `f(call)` gets what `next_signal` gives for a signal, and gives a tuple of
the values to send back. An error of the kind `Refused` goes back as it is, and
nothing says that there's no such function. It doesn't wait, and it's false
when the bus is gone.
"""
answer!(f, bus::Ptr{Cvoid}) = begin
  flush() = @ccall $(fn(:dbus_connection_flush))(bus::Ptr{Cvoid})::Cvoid
  pop() = @ccall $(fn(:dbus_connection_pop_message))(bus::Ptr{Cvoid})::Ptr{Cvoid}
  flush()
  on = @ccall $(fn(:dbus_connection_read_write))(bus::Ptr{Cvoid}, 0::Cint)::UInt32
  m = pop()
  while m != C_NULL
    try
      kind_of(m) == 1 && answer_one!(f, bus, m)
    finally
      forget(m)
    end
    # To send the answers can also read more calls
    (m = pop()) == C_NULL && (flush(); m = pop())
  end
  on != 0
end
answer_one!(f, bus::Ptr{Cvoid}, m::Ptr{Cvoid}) = begin
  c = told(m)
  values = try
    something(f(c), Refused("org.freedesktop.DBus.Error.UnknownMethod", "There's no $(c.interface).$(c.name) at $(c.path)"))
  catch e
    e isa Refused ? e : Refused("org.freedesktop.DBus.Error.Failed", "That went wrong")
  end
  if values isa Refused
    send!(bus, @ccall $(fn(:dbus_message_new_error))(m::Ptr{Cvoid}, values.name::Cstring, values.words::Cstring)::Ptr{Cvoid})
  else
    send!(bus, (@ccall $(fn(:dbus_message_new_method_return))(m::Ptr{Cvoid})::Ptr{Cvoid}), values)
  end
end
