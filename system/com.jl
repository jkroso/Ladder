# Calling Windows through COM and the Windows Runtime, from Julia.
#
# A COM object is a pointer to a pointer to a table of functions. Each function
# is known by its place in the table, which Windows' headers give, and the
# first three are the same in every object. The Windows Runtime is the same,
# with its classes known by their names.
#
#     o = create(guid("7ab36653-…"), guid("8e018a9d-…"))    # an object of a class, as one of its interfaces
#     ok(@com o[4](text::Ptr{UInt16}, answer::Ref{Int32}))  # its function at place 4. Every function gives a number, under 0 when it failed.
#     release!(o)
#
#     f = factory("Windows.UI.Notifications.ToastNotificationManager", iid)   # the Windows Runtime's class of that name
#     with_hstring(h -> …, "text")                                           # text as the Windows Runtime takes it
#     make_object([iid], [f])                                                # an object of Ladder's own, for Windows to call
#
# This only works on Windows. Check `Sys.iswindows()` before you use it.

export GUID, guid, IID_UNKNOWN, IID_INSPECTABLE, IID_AGILE, method, @com, ok, check, release!, retain!, query, create, factory,
       activate, start_com!, wide, wide_at, take_text!, hstring, free_hstring, with_hstring, string_of, make_object

struct GUID
  a::UInt32
  b::UInt16
  c::UInt16
  d::NTuple{8,UInt8}
end

"The 128 bits that Windows knows a class or an interface by, from their usual spelling"
guid(text::AbstractString) = begin
  parts = split(strip(text, ['{', '}']), '-')
  GUID(parse(UInt32, parts[1], base=16), parse(UInt16, parts[2], base=16), parse(UInt16, parts[3], base=16), Tuple(hex2bytes(parts[4] * parts[5])))
end

const IID_UNKNOWN = guid("00000000-0000-0000-c000-000000000046")
const IID_INSPECTABLE = guid("af86e2e0-b12d-4c6a-9c5a-d7aa65101e90")
const IID_AGILE = guid("94ea2b94-e9cc-49e0-c0ff-ee64ca8f5b90")   # an object that any thread can use

"The function of the COM object `o` at `place` in its table, which starts at 0"
method(o::Ptr{Cvoid}, place::Integer) = unsafe_load(unsafe_load(Ptr{Ptr{Ptr{Cvoid}}}(o)), place + 1)

"""
Call a function of a COM object by its place in the object's table:
`@com o[4](text::Ptr{UInt16}, n::UInt32)`. It gives the number that the
function gives: 0 or more when it worked. Another thread can collect garbage
while it runs.
"""
macro com(call)
  place, args = call.args[1], call.args[2:end]
  o = gensym(:object)
  f = gensym(:method)
  quote
    $(esc(o)) = $(esc(place.args[1]))
    $(esc(f)) = method($(esc(o)), $(esc(place.args[2])))
    $(esc(:(@ccall gc_safe=true $(Expr(:$, f))($o::Ptr{Cvoid}, $(args...))::Int32)))
  end
end

"True when the number that a function gave says that it worked"
ok(code::Integer) = code >= 0
"Stop with an error when the number that a function gave says that it failed"
check(code::Integer, what="Windows") = (ok(code) || error("$what said no: 0x", string(reinterpret(UInt32, Int32(code)), base=16)); code)

release!(o::Ptr{Cvoid}) = (o == C_NULL || @ccall gc_safe=true $(method(o, 2))(o::Ptr{Cvoid})::UInt32; nothing)
retain!(o::Ptr{Cvoid}) = (@ccall $(method(o, 1))(o::Ptr{Cvoid})::UInt32; o)

"The object `o` as its interface `iid`, or C_NULL when it hasn't that one. `release!` it too."
query(o::Ptr{Cvoid}, iid::GUID) = begin
  out = Ref{Ptr{Cvoid}}(C_NULL)
  ok(@com o[0](iid::Ref{GUID}, out::Ref{Ptr{Cvoid}})) ? out[] : C_NULL
end

const begun = Threads.Atomic{Bool}(false)
__init__() = (begun[] = false; nothing)

"Let every thread of this process use COM and the Windows Runtime. A thread that has its own way already, as a window's may, keeps it."
start_com!() = begin
  Threads.atomic_cas!(begun, false, true) && return nothing
  cookie = Ref{Ptr{Cvoid}}(C_NULL)
  @ccall gc_safe=true "ole32".CoIncrementMTAUsage(cookie::Ref{Ptr{Cvoid}})::Int32
  nothing
end

"A new object of the class `class`, as its interface `iid`, or C_NULL when this computer lacks it. `where` says that another program may hold it."
create(class::GUID, iid::GUID; where=0x1 | 0x4) = begin
  start_com!()
  out = Ref{Ptr{Cvoid}}(C_NULL)
  made = @ccall gc_safe=true "ole32".CoCreateInstance(class::Ref{GUID}, C_NULL::Ptr{Cvoid}, where::UInt32, iid::Ref{GUID}, out::Ref{Ptr{Cvoid}})::Int32
  ok(made) ? out[] : C_NULL
end

# --- text -----------------------------------------------------------------------------------------

"`s` as Windows takes text: 16-bit units with a 0 after them"
wide(s::AbstractString) = push!(transcode(UInt16, String(s)), 0x0000)

"The text at `p`, which ends at a 0"
wide_at(p::Ptr{UInt16}) = begin
  p == C_NULL && return ""
  n = 0
  while unsafe_load(p, n + 1) != 0 n += 1 end
  transcode(String, copy(unsafe_wrap(Array, p, n)))
end

"The text at `p`, which a COM object made for whoever asked, and free it"
take_text!(p::Ptr{UInt16}) = (s = wide_at(p); @ccall("ole32".CoTaskMemFree(p::Ptr{UInt16})::Cvoid); s)

"`s` as the Windows Runtime takes text. Free it with `free_hstring`, or use `with_hstring`."
hstring(s::AbstractString) = begin
  units, out = transcode(UInt16, String(s)), Ref{Ptr{Cvoid}}(C_NULL)
  check(@ccall "combase".WindowsCreateString(units::Ptr{UInt16}, length(units)::UInt32, out::Ref{Ptr{Cvoid}})::Int32)
  out[]
end
free_hstring(h::Ptr{Cvoid}) = (@ccall("combase".WindowsDeleteString(h::Ptr{Cvoid})::Int32); nothing)
with_hstring(f, s::AbstractString) = (h = hstring(s); try f(h) finally free_hstring(h) end)

"The text of the Windows Runtime's string `h`"
string_of(h::Ptr{Cvoid}) = begin
  n = Ref{UInt32}(0)
  p = @ccall "combase".WindowsGetStringRawBuffer(h::Ptr{Cvoid}, n::Ref{UInt32})::Ptr{UInt16}
  n[] == 0 ? "" : transcode(String, copy(unsafe_wrap(Array, p, Int(n[]))))
end

# --- the Windows Runtime ---------------------------------------------------------------------------

"What makes the objects of the Windows Runtime's class called `name`, as its interface `iid`, or C_NULL when this Windows lacks it"
factory(name::AbstractString, iid::GUID) = begin
  start_com!()
  out = Ref{Ptr{Cvoid}}(C_NULL)
  found = with_hstring(h -> (@ccall gc_safe=true "combase".RoGetActivationFactory(h::Ptr{Cvoid}, iid::Ref{GUID}, out::Ref{Ptr{Cvoid}})::Int32), name)
  ok(found) ? out[] : C_NULL
end

"A new object of the Windows Runtime's class called `name`, as its interface `iid`, or C_NULL"
activate(name::AbstractString, iid::GUID) = begin
  start_com!()
  out = Ref{Ptr{Cvoid}}(C_NULL)
  ok(with_hstring(h -> (@ccall gc_safe=true "combase".RoActivateInstance(h::Ptr{Cvoid}, out::Ref{Ptr{Cvoid}})::Int32), name)) || return C_NULL
  o = query(out[], iid)
  release!(out[])
  o
end

# --- an object that Windows calls ---------------------------------------------------------------
#
# Windows tells a program of something by a function of an object that the
# program gave it. Such an object is a pointer to its table of functions, as
# all are. After that pointer, this keeps the interfaces that the object has.

const NO_INTERFACE = reinterpret(Int32, 0x80004002)

as_interface(o::Ptr{Cvoid}, iid::Ptr{GUID}, out::Ptr{Ptr{Cvoid}}) = begin
  want = unsafe_load(iid)
  for i in 1:unsafe_load(Ptr{Int}(o + 8))
    unsafe_load(Ptr{GUID}(o + 16), i) == want && (unsafe_store!(out, o); return Int32(0))
  end
  unsafe_store!(out, C_NULL)
  NO_INTERFACE
end
counted(o::Ptr{Cvoid}) = UInt32(1)   # the object lasts as long as Ladder does, so nothing counts who has it

"""
An object with the interfaces `iids`, whose functions after the first three are
the C functions `fs`. Any thread can call them. It lasts as long as Ladder does.
"""
make_object(iids, fs) = begin
  table = Ptr{Ptr{Cvoid}}(Libc.malloc(8 * (3 + length(fs))))
  unsafe_store!(table, @cfunction(as_interface, Int32, (Ptr{Cvoid}, Ptr{GUID}, Ptr{Ptr{Cvoid}})), 1)
  unsafe_store!(table, @cfunction(counted, UInt32, (Ptr{Cvoid},)), 2)
  unsafe_store!(table, @cfunction(counted, UInt32, (Ptr{Cvoid},)), 3)
  foreach((i, f) -> unsafe_store!(table, f, 3 + i), eachindex(fs), fs)
  all = [IID_UNKNOWN; IID_AGILE; iids]
  o = Ptr{Cvoid}(Libc.malloc(16 + sizeof(GUID) * length(all)))
  unsafe_store!(Ptr{Ptr{Ptr{Cvoid}}}(o), table)
  unsafe_store!(Ptr{Int}(o + 8), length(all))
  foreach((i, iid) -> unsafe_store!(Ptr{GUID}(o + 16), iid, i), eachindex(all), all)
  o
end
