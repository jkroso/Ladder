# The notifications of a Linux desktop, for notices.jl. The desktop has a
# program that shows them, which listens on D-Bus: see dbus.jl.
#
#     clicked[] = key -> …                                # what a click does, on a thread of this file's
#     show!("email:a.eml", ["Sam Lee", "Roof quote"])     # show one. A click gives its key back. It never waits.
#
# One thread has the connection to the desktop. It sends each notification, and
# hears when the person clicks one. It starts with the first notification, and
# it sleeps until there's something to send or to hear. It isn't one of
# Julia's own threads, since those are for the work of pages.
#
# A desktop that can't play a sound with a notification leaves it to the
# program, so Ladder plays it: see linux_sounds.jl.

@use "./dbus" Variant open_bus close_bus call listen! next_signal bus_fd let_go_at_end!
@use "./linux_sounds" play! MESSAGE
@use "../app/facts" APP_NAME PROGRAM ICON_FILE

const SERVER = ("org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications")

"What a click on a notification does with its key. It runs on this file's own thread."
const clicked = Ref{Any}(nothing)
"When the click was, as the X server counts time, or 0 when the desktop doesn't say. A window that comes to the front says it."
const click_time = Threads.Atomic{UInt32}(0)

"A notification that waits to be sent. `sound` is the file of its sound, \"\" for the desktop's own, or nothing for none."
struct Post; key::String; lines::Vector{String}; sound::Union{Nothing,String} end

const guard = ReentrantLock()
const posts = Post[]
"The number that the desktop knows each notification by, which shows or is in its list, by its key"
const shown = Dict{String,UInt32}()
const running = Ref(false)
"The file that wakes the thread when there's something to send"
const bell = Ref{Cint}(-1)

__init__() = (empty!(posts); empty!(shown); running[] = false; bell[] = -1; click_time[] = 0; nothing)

"What the thread does. It ends when the desktop's bus goes away, and the next notification starts it again."
work(::Ptr{Cvoid}) = begin
  let_go_at_end!()
  try
    bus = open_bus()
    bus === nothing || try serve(bus) finally close_bus(bus) end
  catch e
    try @warn "Ladder can't show notifications" exception=(e, catch_backtrace()) catch end
  end
  lock(() -> (running[] = false; empty!(posts); empty!(shown)), guard)
  nothing
end

"""
Show a notification: `lines` are its heading, the line under it and its text.
The one before with the same `key` goes away. This only puts it in the list of
what the thread sends, so the window can call it.
"""
show!(key, lines, sound="") = lock(guard) do
  push!(posts, Post(String(key), String.(collect(lines)), sound))
  bell[] < 0 && (bell[] = @ccall eventfd(0::Cuint, 0x80800::Cint)::Cint)   # it doesn't wait, and programs that Ladder starts don't get it
  if running[]
    @ccall write(bell[]::Cint, Ref(UInt64(1))::Ref{UInt64}, 8::Csize_t)::Cssize_t
  else
    running[] = true
    id = Ref{UInt}(0)
    f = @cfunction(work, Cvoid, (Ptr{Cvoid},))
    (@ccall uv_thread_create(id::Ref{UInt}, f::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Cint) == 0 || (running[] = false)
  end
  true
end

struct Polled; fd::Cint; wants::Cshort; got::Cshort end

serve(bus) = begin
  listen!(bus, "type='signal',interface='org.freedesktop.Notifications'")
  while true
    while (p = lock(() -> isempty(posts) ? nothing : popfirst!(posts), guard)) !== nothing
      send(bus, p)
    end
    while (s = next_signal(bus)) !== nothing
      s === :closed && return
      hear(bus, s)
    end
    files = [Polled(bus_fd(bus), 1, 0), Polled(bell[], 1, 0)]
    @ccall gc_safe=true poll(files::Ptr{Polled}, 2::Culong, (-1)::Cint)::Cint
    @ccall read(bell[]::Cint, Ref(UInt64(0))::Ref{UInt64}, 8::Csize_t)::Cssize_t
  end
end

"`s` as a desktop that reads markup takes it"
markup(s) = replace(s, '&' => "&amp;", '<' => "&lt;", '>' => "&gt;")

"The file of Ladder's picture, as an address: the one in the app, or the one in the source"
icon() = begin
  for path in (joinpath(Sys.BINDIR, "..", "Resources", PROGRAM * ".png"), ICON_FILE)
    isfile(path) && return "file://" * normpath(path)
  end
  PROGRAM
end

"What the desktop is told of a notification, besides its words, and whether Ladder plays its sound"
hints(p::Post, can) = begin
  out = Dict{String,Variant}("desktop-entry" => Variant(PROGRAM), "urgency" => Variant(0x01))
  plays = "sound" in can
  if p.sound === nothing
    out["suppress-sound"] = Variant(true)
  elseif plays && isempty(p.sound)
    out["sound-name"] = Variant(MESSAGE)
  elseif plays
    out["sound-file"] = Variant(p.sound)
  end
  out, !plays && p.sound !== nothing
end

"The words under the heading: the line under it, heavier where the desktop reads markup, then the text"
body(p::Post, can) = begin
  under, text = get(p.lines, 2, ""), get(p.lines, 3, "")
  marks = "body-markup" in can
  marks && (under = isempty(under) ? "" : "<b>$(markup(under))</b>"; text = markup(text))
  join(filter!(!isempty, [under, text]), '\n')
end

send(bus, p::Post) = try
  can = call(bus, SERVER..., "GetCapabilities")[1]
  about, play = hints(p, can)
  before = lock(() -> get(shown, p.key, UInt32(0)), guard)
  id = call(bus, SERVER..., "Notify", APP_NAME, before, icon(), isempty(p.lines) ? "" : p.lines[1], body(p, can),
            "actions" in can ? ["default", "Open"] : String[], about, Int32(-1))[1]
  lock(() -> shown[p.key] = id, guard)
  play && !quiet(bus) && play!(p.sound)
catch
  # A desktop with no program for notifications shows none
end

"True while the person has told the desktop to be quiet, on a desktop that says so"
quiet(bus) = try
  call(bus, SERVER[1], SERVER[2], "org.freedesktop.DBus.Properties", "Get", SERVER[3], "Inhibited")[1].value === true
catch
  false
end

"What the desktop said: the person clicked a notification, or one is gone"
hear(bus, s) = begin
  s.interface == SERVER[3] && !isempty(s.values) || return
  id = s.values[1]
  key = lock(() -> findfirst(==(id), shown), guard)
  key === nothing && return
  if s.name == "ActivationToken"
    # It has the time of the click, as the X server counts it, which a desktop asks for before it puts a window in front
    t = match(r"_TIME(\d+)$", string(s.values[2]))
    t === nothing || (click_time[] = parse(UInt, t[1]) % UInt32)
  elseif s.name == "ActionInvoked"
    f = clicked[]
    f === nothing || Base.invokelatest(f, key)
    # As on a Mac, a notification that you clicked is done with
    try call(bus, SERVER..., "CloseNotification", id) catch end
  elseif s.name == "NotificationClosed"
    lock(() -> delete!(shown, key), guard)
  end
  nothing
end
