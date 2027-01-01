# The key with ▶︎⏸ on it, on a Linux desktop, for media_keys.jl. A program that
# plays something says so on D-Bus, by the rules that are called MPRIS. The
# desktop shows it on a card, and gives the key to the program that played last.
#
#     pressed[] = command -> …      # what a press does, on a thread of this file's
#     tell!(playing)                # say what Ladder plays. It never waits.
#     tell!(nothing)                # say that it plays nothing, so that the key goes to the program before
#
# The desktop calls Ladder for each press, and asks it what it plays. One
# thread has the connection to the desktop and answers. It starts when Ladder
# plays something, and ends when that's over. It isn't one of Julia's own
# threads, since those are for the work of pages.

@use "./dbus" Path Variant Refused signature open_bus close_bus bus_fd take_name! answer! signal! let_go_at_end!
@use "../app/facts" APP_NAME PROGRAM

const NAME, OBJECT = "org.mpris.MediaPlayer2.$PROGRAM", "/org/mpris/MediaPlayer2"
const APP, PLAYER, PROPERTIES = "org.mpris.MediaPlayer2", "org.mpris.MediaPlayer2.Player", "org.freedesktop.DBus.Properties"

"What a press does with its command: `:toggle`, `:play` or `:pause`"
const pressed = Ref{Any}(nothing)
const guard = ReentrantLock()
"What Ladder plays now, or nothing"
const now = Ref{Any}(nothing)
const running = Ref(false)
"The file that wakes the thread when Ladder plays something else"
const bell = Ref{Cint}(-1)

__init__() = (now[] = nothing; running[] = false; bell[] = -1; nothing)

"What the thread does, until Ladder plays nothing"
work(::Ptr{Cvoid}) = begin
  let_go_at_end!()
  try
    while true
      bus = open_bus()
      bus === nothing || try serve(bus) finally close_bus(bus) end
      # Ladder may have begun to play again as the connection closed
      lock(() -> bus === nothing || now[] === nothing ? (running[] = false; true) : false, guard) && break
    end
  catch e
    lock(() -> running[] = false, guard)
    try @warn "Ladder can't tell the desktop what it plays" exception=(e, catch_backtrace()) catch end
  end
  nothing
end

"Say what Ladder plays. The window can call it: another thread tells the desktop."
tell!(playing) = lock(guard) do
  now[] = playing
  bell[] < 0 && (bell[] = @ccall eventfd(0::Cuint, 0x80800::Cint)::Cint)   # it doesn't wait, and programs that Ladder starts don't get it
  if running[]
    @ccall write(bell[]::Cint, Ref(UInt64(1))::Ref{UInt64}, 8::Csize_t)::Cssize_t
  elseif playing !== nothing
    running[] = true
    id, f = Ref{UInt}(0), @cfunction(work, Cvoid, (Ptr{Cvoid},))
    (@ccall uv_thread_create(id::Ref{UInt}, f::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Cint) == 0 || (running[] = false)
  end
  nothing
end

struct Polled; fd::Cint; wants::Cshort; got::Cshort end

"Answer the desktop until Ladder plays nothing. Closing the connection gives the name back."
serve(bus) = begin
  # Two Ladders can play at once, and then the second has its number in its name
  take_name!(bus, NAME) || take_name!(bus, "$NAME.instance$(getpid())") || return
  last = lock(() -> now[], guard)
  while (p = lock(() -> now[], guard)) !== nothing
    p === last || signal!(bus, OBJECT, PROPERTIES, "PropertiesChanged", PLAYER, changes(last, p), String[])
    last = p
    answer!(c -> answer(c, p), bus) || (lock(() -> now[] = nothing, guard); return)
    files = [Polled(bus_fd(bus), 1, 0), Polled(bell[], 1, 0)]
    @ccall gc_safe=true poll(files::Ptr{Polled}, 2::Culong, (-1)::Cint)::Cint
    @ccall read(bell[]::Cint, Ref(UInt64(0))::Ref{UInt64}, 8::Csize_t)::Cssize_t
  end
end

# --- what the desktop asks -----------------------------------------------------------------------------

const APP_FACTS = Dict{String,Variant}(
  "Identity" => Variant(APP_NAME), "DesktopEntry" => Variant(PROGRAM), "CanQuit" => Variant(false), "CanRaise" => Variant(false),
  "HasTrackList" => Variant(false), "SupportedUriSchemes" => Variant(String[]), "SupportedMimeTypes" => Variant(String[]))

micros(seconds) = round(Int64, 1e6 * (isfinite(seconds) ? max(0, seconds) : 0))
"How far through the file `p` is now"
place(p) = clamp(p.position + (p.on ? (time() - p.at) * p.speed : 0), 0, max(p.length, p.position))

"What `p` plays, by the names of MPRIS"
facts(p) = begin
  about = Dict{String,Variant}("mpris:trackid" => Variant(Path("$OBJECT/$PROGRAM/$(string(hash((p.title, p.length)), base=16))")))
  isempty(p.title) || (about["xesam:title"] = Variant(p.title))
  p.length > 0 && (about["mpris:length"] = Variant(micros(p.length)))
  out = Dict{String,Variant}("PlaybackStatus" => Variant(p.on ? "Playing" : "Paused"), "Metadata" => Variant(about), "Position" => Variant(micros(place(p))),
                             "Rate" => Variant(p.speed), "MinimumRate" => Variant(min(1.0, p.speed)), "MaximumRate" => Variant(max(1.0, p.speed)), "Volume" => Variant(1.0))
  for (name, can) in ("CanPlay" => true, "CanPause" => true, "CanControl" => true, "CanSeek" => false, "CanGoNext" => false, "CanGoPrevious" => false)
    out[name] = Variant(can)
  end
  out
end

"The facts of `p` that aren't those of `before`. Programs ask for the position when they want it."
changes(before, p) = begin
  was = facts(before)
  filter!(kv -> kv[1] != "Position" && !same(get(was, kv[1], nothing), kv[2]), facts(p))
end
same(a, b) = a == b
same(a::Variant, b::Variant) = a.value isa AbstractDict ? keys(a.value) == keys(b.value) && all(k -> same(a.value[k], b.value[k]), keys(a.value)) : a == b

const COMMANDS = Dict("PlayPause" => :toggle, "Play" => :play, "Pause" => :pause, "Stop" => :pause)   # a stop leaves the video where it is

"What Ladder says to the call `c`, while it plays `p`"
answer(c, p) = begin
  c.path == OBJECT || return nothing
  if c.interface == PLAYER
    command, f = get(COMMANDS, c.name, nothing), pressed[]
    command === nothing || f === nothing || Base.invokelatest(f, command)
    # Ladder has no next video, and its own window goes through this one
    return command !== nothing || c.name in ("Next", "Previous", "Seek", "SetPosition") ? () : nothing
  elseif c.interface == APP
    return c.name in ("Raise", "Quit") ? () : nothing
  elseif c.interface == PROPERTIES && !isempty(c.values)
    of = c.values[1] == PLAYER ? facts(p) : c.values[1] == APP ? APP_FACTS : Dict{String,Variant}()
    c.name == "GetAll" && return (of,)
    c.name == "Set" && throw(Refused("org.freedesktop.DBus.Error.PropertyReadOnly", "Only Ladder's own window changes that"))
    (c.name == "Get" && length(c.values) > 1) || return nothing
    haskey(of, c.values[2]) || throw(Refused("org.freedesktop.DBus.Error.UnknownProperty", "Ladder has no $(c.values[2])"))
    return (of[c.values[2]],)
  end
  c.interface == "org.freedesktop.DBus.Introspectable" && c.name == "Introspect" ? (outline(p),) : nothing
end

"What the object has, in the XML that a program reads to learn how to call it"
outline(p) = begin
  part(name, inner) = "<interface name=\"$name\">$inner</interface>"
  calls(names) = join("<method name=\"$n\"/>" for n in names)
  values(of) = join("<property name=\"$k\" type=\"$(signature(v.value))\" access=\"read\"/>" for (k, v) in sort!(collect(of), by=first))
  arg(name, kind, way="in") = "<arg name=\"$name\" type=\"$kind\" direction=\"$way\"/>"
  "<node>" * part(APP, calls(("Raise", "Quit")) * values(APP_FACTS)) *
    part(PLAYER, calls(("PlayPause", "Play", "Pause", "Stop", "Next", "Previous")) * values(facts(p))) *
    part(PROPERTIES, "<method name=\"Get\">$(arg("interface", "s"))$(arg("name", "s"))$(arg("value", "v", "out"))</method>" *
                     "<method name=\"GetAll\">$(arg("interface", "s"))$(arg("values", "a{sv}", "out"))</method>") * "</node>"
end
