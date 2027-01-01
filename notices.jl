# Notifications of the Mac: the banner at the top right of the screen, which
# then stays in the Notification Centre, as Mail's do. Code from the startup
# page shows one with `notice!`, and says what a click on it does with
# `NOTICE_CLICKS`: see windows.jl. Mail.lad tells of a new email with one.
#
#     post!(kind, id, title, subtitle, text)   # show one. `kind` is what it's about, like :email, and `id` which one.
#     clicked!(front)                          # the kind and the id of each notification that you clicked since the last call
#     flush!()                                 # show the notifications that waited for the Mac's answer
#
# A kind of notification shows only while you leave it on, on the settings
# page, and plays the sound that you chose there for it: see "each kind of
# notification on the settings page".
#
# The Mac shows the notifications of an app, which it knows by the identifier
# of its bundle. The first time that an app asks to show one, the Mac asks
# you whether it may. Until you answer, the notifications wait, and `flush!`
# shows them once you have. Ladder from its .app has a bundle identifier.
# Ladder run by `julia`, as in a test, has none, so there `post!` shows
# nothing.
#
# On Windows and on Linux the system shows them too: see
# system/windows_notices.jl and system/linux_notices.jl. What's here about the
# kinds of notification, their sounds and the clicks is for each system. The
# rest is for the Mac.
#
# The Mac's UserNotifications framework does the work. Its functions are
# methods of Objective-C objects, so this file sends them messages with
# objc_msgSend, as Ladder does for the rest of the Mac. The Mac tells an
# object of Ladder's when a notification is about to show while Ladder is in
# front, and when you click one. That object's class is made here, in
# Objective-C's runtime. The Mac gives each of its methods a block: a function
# to call when the method is done. A block is a struct whose third field is a
# pointer to its function, so `call` runs it. The Mac's answer comes to a
# block of Ladder's, and `block` makes that.

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "./system/windows_notices" => Windows
@use "./system/linux_notices" => Linux
@use "./system/linux_sounds" => LinuxSounds
@use "./app/facts" support_dir
@use Libdl

const FRAMEWORK = "/System/Library/Frameworks/UserNotifications.framework/UserNotifications"
const CLASS = "LadderNotices"   # the class of the object that the Mac tells

# What Ladder asks to do, as UNAuthorizationOptions, and what a notification does while Ladder is in front,
# as UNNotificationPresentationOptions
const ASK_SOUND, ASK_ALERT = UInt(1 << 1), UInt(1 << 2)
const SOUND, LIST, BANNER = UInt(1 << 1), UInt(1 << 3), UInt(1 << 4)

"What shows a notification in place of the Mac, and keeps the Mac from being asked. A test puts a function here that keeps what would show."
const poster = Ref{Any}(nothing)

"What wakes Ladder's loop after a click, so that a window does what the click asks at once. A test puts a function of its own here."
const wake = Ref{Any}(nothing)

"Seconds that a click waits for the window in front, before another window takes it"
const LATE = Ref(0.5)

"The kind and the id of each notification that you clicked that no window has taken yet, and when the first of them was clicked"
const clicks = Tuple{Symbol,String}[]
const first_click = Ref(0.0)
const guard = ReentrantLock()

"The Mac's notification centre for Ladder, or C_NULL when Ladder can't show notifications"
const centre = Ref(C_NULL)
"The object that the Mac tells. The centre doesn't keep it, so it's kept here."
const listener = Ref(C_NULL)
const started = Ref(false)
"True once the Mac has answered whether Ladder may show notifications"
const answered = Threads.Atomic{Bool}(false)
"The notifications that wait for that answer: the id of each that the Mac has, its title, subtitle, text, group and the name of its sound"
const held = NTuple{6,String}[]

"""
A block, as clang makes one for a function that uses no variable from around
it. `invoke` is its function, which takes the block itself and then the
block's arguments.
"""
struct Block
  isa::Ptr{Cvoid}
  flags::Int32
  reserved::Int32
  invoke::Ptr{Cvoid}
  descriptor::Ptr{Cvoid}
end

struct BlockDescriptor
  reserved::UInt
  size::UInt
  signature::Ptr{UInt8}   # the types of the block's function, as Objective-C writes them
end

const GLOBAL = Int32(1 << 28)   # BLOCK_IS_GLOBAL: the block is never copied or freed
const SIGNED = Int32(1 << 30)   # BLOCK_HAS_SIGNATURE

"""
A block whose function is the C function `f`, which has the types `types`, as
Objective-C writes them: "v@?B@" is a function of a BOOL and an object that
gives nothing. The block lasts as long as Ladder does.
"""
block(f::Ptr{Cvoid}, types::String) = begin
  text = Ptr{UInt8}(Libc.malloc(sizeof(types) + 1))
  unsafe_copyto!(text, pointer(types), sizeof(types))
  unsafe_store!(text + sizeof(types), 0x00)
  d = Ptr{BlockDescriptor}(Libc.malloc(sizeof(BlockDescriptor)))
  unsafe_store!(d, BlockDescriptor(0, sizeof(Block), text))
  b = Ptr{Block}(Libc.malloc(sizeof(Block)))
  isa = Libdl.dlsym(Libdl.dlopen("/usr/lib/libSystem.B.dylib"), :_NSConcreteGlobalBlock)
  unsafe_store!(b, Block(isa, GLOBAL | SIGNED, 0, f, Ptr{Cvoid}(d)))
  Ptr{Cvoid}(b)
end

"Run the block `b` that the Mac gave, with no argument, or with the options `o`"
call(b::Ptr{Cvoid}) = b == C_NULL || ccall(unsafe_load(Ptr{Ptr{Cvoid}}(b + 16)), Cvoid, (Ptr{Cvoid},), b)
call(b::Ptr{Cvoid}, o::UInt) = b == C_NULL || ccall(unsafe_load(Ptr{Ptr{Cvoid}}(b + 16)), Cvoid, (Ptr{Cvoid}, UInt), b, o)

"Wake Ladder's loop, from any thread"
wake!() = begin
  f = wake[]
  f === nothing ? MiniFB.wake!() : f()
  nothing
end

"The Mac answered whether Ladder may show notifications. It calls this on a thread of its own."
answer(b::Ptr{Cvoid}, yes::Bool, error::Ptr{Cvoid}) = (answered[] = true; try wake!() catch end; nothing)

"The block that the Mac calls with its answer"
const answering = Ref(C_NULL)

"""
A notification is about to show while Ladder is the app in front. The Mac
would show nothing then. Ladder holds many kinds of work, so it shows it as
it shows while another app is in front. Code that doesn't want a banner while
its page is in front doesn't show one. The notification plays its sound only
when you let sounds play while Ladder is in front: see `FRONT_SOUNDS`.
"""
presenting(self::Ptr{Cvoid}, cmd::Ptr{Cvoid}, centre::Ptr{Cvoid}, note::Ptr{Cvoid}, then::Ptr{Cvoid}) =
  (call(then, BANNER | LIST | (FRONT_SOUNDS[] ? SOUND : UInt(0))); nothing)

"You clicked a notification. A window does what its kind says: see `clicked!`."
responded(self::Ptr{Cvoid}, cmd::Ptr{Cvoid}, centre::Ptr{Cvoid}, response::Ptr{Cvoid}, then::Ptr{Cvoid}) = begin
  try
    click!(jstring(msg(msg(msg(response, "notification"), "request"), "identifier")))
  finally
    call(then)
  end
  nothing
end

"The id that the Mac has for the notification `id` of the kind `kind`, and back"
mac_id(kind::Symbol, id) = "$kind:$id"
split_id(text) = (parts = split(text, ':', limit=2); length(parts) == 2 ? (Symbol(parts[1]), String(parts[2])) : (Symbol(""), String(text)))

"""
Keep the click on the notification that the Mac knows as `text`, for a window,
and wake Ladder's loop. When no window is in front, the click waits `LATE[]`
seconds, so Ladder's loop wakes again then.
"""
click!(text::AbstractString) = begin
  lock(guard) do
    isempty(clicks) && (first_click[] = time())
    push!(clicks, split_id(text))
  end
  try wake!() catch end
  Threads.@spawn (sleep(LATE[] + 0.05); try wake!() catch end)
  nothing
end
click!(kind::Symbol, id) = click!(mac_id(kind, id))

"""
The kind and the id of each notification that you clicked since the last
call, for the window in front. With `front` false, a click is given only after
it has waited `LATE[]` seconds, as when no window of Ladder is in front.
"""
clicked!(front::Bool=true) = lock(guard) do
  (isempty(clicks) || !(front || time() - first_click[] >= LATE[])) && return Tuple{Symbol,String}[]
  out = copy(clicks)
  empty!(clicks)
  Sys.islinux() && time_click!()
  out
end

"""
Give X11 the time of the click on a notification, for the window that comes to
the front for it. A desktop keeps a window back that asks with the time of an
older click than the last one it knows.
"""
time_click!() = begin
  t, x = Linux.click_time[], MiniFB.X11.server[]
  (t == 0 || x === nothing) && return nothing
  (t - x.time % UInt32) % Int32 > 0 && (x.time = t)
  Linux.click_time[] = 0
  nothing
end

"True while a click waits for a window, or a notification that waited can show"
waiting() = !isempty(clicks) || (answered[] && !isempty(held))

"""
The object that the Mac tells. Its class has a method for each thing that it's
told. The methods are put in the class each time, so that after Ladder reloads
this file the Mac calls the new ones.
"""
make_listener() = begin
  Libdl.dlopen(FRAMEWORK)
  class = cls(CLASS)
  if class == C_NULL
    class = ccall((:objc_allocateClassPair, libobjc), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring, Csize_t), cls("NSObject"), CLASS, 0)
    # The Mac asks the object whether it has each method. Its kind of object is in the runtime only when some code uses it.
    protocol = ccall((:objc_getProtocol, libobjc), Ptr{Cvoid}, (Cstring,), "UNUserNotificationCenterDelegate")
    protocol == C_NULL || ccall((:class_addProtocol, libobjc), Bool, (Ptr{Cvoid}, Ptr{Cvoid}), class, protocol)
    ccall((:objc_registerClassPair, libobjc), Cvoid, (Ptr{Cvoid},), class)
  end
  told(name, f) = ccall((:class_replaceMethod, libobjc), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Cstring), class, sel(name), f, "v@:@@@?")
  told("userNotificationCenter:willPresentNotification:withCompletionHandler:",
       @cfunction(presenting, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid})))
  told("userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:",
       @cfunction(responded, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid})))
  msg(msg(class, "alloc"), "init")
end

"""
Get the Mac's notification centre for Ladder ready, once, and ask whether
Ladder may show notifications. The Mac asks you only the first time. After
that, you change your answer in the Notifications part of System Settings.
It's true when Ladder can show them, and false when Ladder has no bundle
identifier, or a test has a `poster`.
"""
start!() = begin
  started[] && return centre[] != C_NULL
  started[] = true
  (Sys.isapple() && poster[] === nothing) || return false
  try
    with_pool() do
      msg(msg(cls("NSBundle"), "mainBundle"), "bundleIdentifier") == C_NULL && return false
      Libdl.dlopen(FRAMEWORK)
      c = msg(cls("UNUserNotificationCenter"), "currentNotificationCenter")
      c == C_NULL && return false
      listener[] = make_listener()
      msg(c, "setDelegate:", listener[])
      answering[] = block(@cfunction(answer, Cvoid, (Ptr{Cvoid}, Bool, Ptr{Cvoid})), "v@?B@")
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, UInt, Ptr{Cvoid}),
            c, sel("requestAuthorizationWithOptions:completionHandler:"), ASK_ALERT | ASK_SOUND, answering[])
      centre[] = msg(c, "retain")
      true
    end
  catch e
    @warn "Ladder can't show notifications" exception=(e, catch_backtrace())
    false
  end
end

# --- a notification on Windows and on Linux --------------------------------------------

"""
Show a notification on Windows or on Linux. It asks the system on another
thread, so it never holds up a frame.
"""
post_elsewhere!(key, kind, lines, sound) = begin
  # The Mac asks as the notification shows. Here Ladder decides as it sends it.
  sound == SILENT || FRONT_SOUNDS[] || !in_front() || (sound = SILENT)
  file = sound == SILENT ? nothing : sound_file(sound)
  hear_clicks!()
  Sys.iswindows() ? in_turn(() -> Windows.show!(key, kind, lines, file)) :
  Sys.islinux() && Linux.show!(key, lines, file)
  nothing
end

"True while one of Ladder's windows is the one that you type in"
in_front() = any(w -> isopen(w) && MiniFB.is_focused(w), copy(MiniFB.windows))

const turns = Any[]
const turn = ReentrantLock()
"Do `f` on another thread, after what was given to this before"
in_turn(f) = begin
  lock(() -> push!(turns, f), guard)
  Threads.@spawn lock(turn) do
    g = lock(() -> popfirst!(turns), guard)
    try g() catch e; @warn "Ladder can't show notifications" exception=(e, catch_backtrace()) end
  end
  nothing
end

"Keep the clicks on the notifications of Windows and Linux, as `responded` keeps those on the Mac's"
hear_clicks!() = (Windows.clicked[] = Linux.clicked[] = click!; nothing)

"True once Windows was told that this Ladder hears the clicks"
const listens = Ref(false)
# The app is a saved image of a Ladder that ran some frames
__init__() = (listens[] = false; empty!(turns); nothing)

"""
Have Windows tell this Ladder of a click on a notification from the last time
that it was open. Windows starts Ladder for such a click when it isn't open.
"""
listen!() = begin
  (listens[] || !Sys.iswindows()) && return nothing
  listens[] = true
  (poster[] === nothing && !isempty(Windows.program())) || return nothing
  hear_clicks!()
  in_turn(() -> (Windows.start!(); Windows.name_shortcuts!()))
end

"Text that the Mac can take: a NUL would end it"
mac_text(s) = replace(String(s), '\0' => "")

"""
Show a notification with `title`, `subtitle` and `text`. `kind` and `id` name
it: a click on it gives them to `clicked!`, and another notification with the
same kind and id takes its place. The notifications with the same `group`
stack together in the Notification Centre.

`setting` is the kind whose line on the settings page says whether it shows
and the sound that it plays. It's `kind` unless the code says another, as an
agent's notification does. A kind that you turned off shows nothing: see `OFF`.
"""
post!(kind::Symbol, id, title, subtitle="", text=""; group="", setting::Symbol=kind) = begin
  setting in OFF && return nothing
  f = poster[]
  f === nothing || return (f(kind, String(id), String(title), String(subtitle), String(text), String(group), setting); nothing)
  Sys.isapple() || return post_elsewhere!(mac_id(kind, id), string(kind), [String(title), String(subtitle), String(text)], sound_of(setting))
  start!() || return nothing
  push!(held, (mac_id(kind, id), String(title), String(subtitle), String(text), String(group), sound_of(setting)))
  flush!()
end

"Show the notifications that waited for the Mac's answer, once it has answered. Without its yes, the Mac shows none of them."
flush!() = begin
  Sys.isapple() || return listen!()
  (isempty(held) || !answered[] || centre[] == C_NULL) && return nothing
  with_pool() do
    for (id, title, subtitle, text, group, sound) in held
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
            centre[], sel("addNotificationRequest:withCompletionHandler:"), request(id, title, subtitle, text, group, sound), C_NULL)
    end
  end
  empty!(held)
  nothing
end

"""
The Mac's request to show a notification that plays the sound called `sound`.
The pool that it's made in frees it: see `with_pool`.
"""
request(id, title, subtitle, text, group, sound=USUAL) = begin
  Libdl.dlopen(FRAMEWORK)
  content = msg(msg(cls("UNMutableNotificationContent"), "alloc"), "init")
  msg(content, "setTitle:", nsstring(mac_text(title)))
  isempty(subtitle) || msg(content, "setSubtitle:", nsstring(mac_text(subtitle)))
  msg(content, "setBody:", nsstring(mac_text(text)))
  s = mac_sound(sound)
  s == C_NULL || msg(content, "setSound:", s)
  isempty(group) || msg(content, "setThreadIdentifier:", nsstring(mac_text(group)))
  r = ccall((:objc_msgSend, libobjc), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
            cls("UNNotificationRequest"), sel("requestWithIdentifier:content:trigger:"), nsstring(mac_text(id)), content, C_NULL)
  msg(content, "release")
  r
end

# --- each kind of notification on the settings page ------------------------------------
#
# The settings page has a line for each kind of notification in `KINDS`,
# which code adds a kind to with `kind!`. On it, a box turns the kind on or
# off. A kind that you turned off is in `OFF`, and shows no notification at
# all. A menu chooses the sound that the kind plays. It can be the Mac's own
# sound for a notification, one of the sounds in the Sounds folders of the
# Mac, like Glass, or none. `SOUNDS` keeps what you chose for each kind, like
# :agent_done. A kind that you chose nothing for plays the Mac's own. The
# settings file keeps your choices: see `file_text`.
#
# The Mac's Sounds folders are the Library/Sounds folder of your home folder,
# /Library/Sounds and /System/Library/Sounds. A sound file that you put in the
# first one is a choice too. On Windows they're the Sounds folder in Ladder's
# own folder, and the folder of Windows' sounds. On Linux they're your own
# folder of sounds, and those of the sound themes: see system/linux_sounds.jl.

"The names that the choice of the system's own sound has on each system. A settings file from another system can have another's."
const USUALS = ("Mac default", "Windows default", "System default")
"The name of the choice of the system's own sound for a notification"
const USUAL = Sys.isapple() ? USUALS[1] : Sys.iswindows() ? USUALS[2] : USUALS[3]
"The name of the choice of no sound"
const SILENT = "None"

"The kinds of file that a sound of the Mac can be"
const SOUND_TYPES = Sys.isapple() ? (".aiff", ".aif", ".caf", ".wav") : Sys.iswindows() ? (".wav",) : LinuxSounds.TYPES

"The folders that the system has sounds in, yours first"
sound_dirs() = Sys.isapple() ? [joinpath(homedir(), "Library", "Sounds"), "/Library/Sounds", "/System/Library/Sounds"] :
               Sys.iswindows() ? [joinpath(support_dir(), "Sounds"), joinpath(get(ENV, "SystemRoot", "C:\\Windows"), "Media")] : LinuxSounds.folders()

"The sound that you chose for each kind of notification, by its name. A kind that isn't here plays the Mac's own sound."
const SOUNDS = Dict{Symbol,String}()

"The kinds of notification that you turned off. None of them shows."
const OFF = Set{Symbol}()

"True when a notification plays its sound while Ladder is the app in front. The Mac reads it on a thread of its own."
const FRONT_SOUNDS = Threads.Atomic{Bool}(true)

"Each kind of notification that the settings page lists, with the words that it shows for the kind"
const KINDS = Pair{Symbol,String}[]

"Give the kind of notification `kind` a line on the settings page, where you turn it off or choose its sound. `label` is the line's words."
kind!(kind::Symbol, label) = begin
  i = findfirst(k -> first(k) == kind, KINDS)
  i === nothing ? push!(KINDS, kind => String(label)) : (KINDS[i] = kind => String(label))
  nothing
end

"The file of the sound called `name` in the system's folders of sounds, or \"\" when none has that name"
sound_file(name) = begin
  (name in USUALS || name == SILENT) && return ""
  for dir in sound_dirs(), ext in SOUND_TYPES
    path = joinpath(dir, name * ext)
    isfile(path) && return path
  end
  ""
end

"The names of the sounds in the system's folders of sounds, in order, with no name twice. Linux has some that only test a speaker."
mac_sounds() = begin
  names = String[]
  for dir in sound_dirs()
    isdir(dir) || continue
    for file in readdir(dir)
      name, ext = splitext(file)
      startswith(file, '.') || !(lowercase(ext) in SOUND_TYPES) || (Sys.islinux() && startswith(name, "audio-")) || push!(names, name)
    end
  end
  sort!(unique!(filter!(n -> !(n in USUALS || n == SILENT), names)), by=lowercase)
end

"The sounds that you can choose for a kind of notification, as the settings page lists them: the system's own, none, then each of the system's sounds"
sound_choices() = [USUAL; SILENT; mac_sounds()]

"The name of the sound that a notification of the kind `kind` plays"
sound_of(kind::Symbol) = get(SOUNDS, kind, USUAL)

"True unless you turned off the notifications of the kind `kind`"
shows(kind::Symbol) = !(kind in OFF)

"Turn the notifications of the kind `kind` on, or off"
show!(kind::Symbol, on::Bool) = (on ? delete!(OFF, kind) : push!(OFF, kind); nothing)

"""
Choose the sound called `name` for the notifications of the kind `kind`. A
name that isn't one of `sound_choices` is an error.
"""
choose_sound!(kind::Symbol, name) = begin
  name = String(name)
  choices = sound_choices()
  name in choices || error("A notification's sound can be $(join(choices, ", ", " or ")), not $(repr(name)).")
  name == USUAL ? delete!(SOUNDS, kind) : (SOUNDS[kind] = name)
  nothing
end

"""
The Mac's object for the sound called `name`, which a notification plays, or
C_NULL for none. A sound whose file is gone plays the Mac's own. The Mac finds
the file by its name in its Sounds folders.
"""
mac_sound(name) = begin
  name == SILENT && return C_NULL
  file = sound_file(name)
  isempty(file) && return msg(cls("UNNotificationSound"), "defaultSound")
  msg(cls("UNNotificationSound"), "soundNamed:", nsstring(basename(file)))
end

"What plays a sound as you choose it, in place of the Mac. A test puts a function here that keeps the sound's name."
const player = Ref{Any}(nothing)

"""
Play the sound called `name`, so that you hear it as you choose it. The
choices of the Mac's own sound and of none play nothing.
"""
play!(name) = begin
  f = player[]
  f === nothing || return (f(String(name)); nothing)
  file = sound_file(name)
  isempty(file) && return nothing
  Sys.isapple() || return (Threads.@spawn Sys.iswindows() ? Windows.play!(file) : LinuxSounds.play!(file); nothing)
  with_pool() do
    s = msg(cls("NSSound"), "soundNamed:", nsstring(splitext(basename(file))[1]))
    s == C_NULL && return
    msg(s, "stop")
    msg(s, "play")
  end
  nothing
end

"""
Your choices as the settings file has them: the kinds that you turned off,
with commas between them, like noticesoff=agent_done,email, whether sounds
play while Ladder is in front, like frontsounds=true, then a line for each
kind that you chose a sound for, like sound.agent_done=Glass.
"""
file_text() = "noticesoff=$(join(sort!(string.(collect(OFF))), ','))\nfrontsounds=$(FRONT_SOUNDS[])\n" *
  join("sound.$kind=$(SOUNDS[kind])\n" for kind in sort!(collect(keys(SOUNDS))))

"""
Take the line of the settings file called `name`, when `file_text` writes it:
true when it does. A sound's name stays when no file has it now, and the
Mac's own sound plays for it.
"""
read_line!(name, value) = begin
  if name == "noticesoff"
    empty!(OFF)
    foreach(kind -> isempty(kind) || push!(OFF, Symbol(kind)), split(value, ','))
  elseif name == "frontsounds"
    FRONT_SOUNDS[] = value != "false"
  elseif startswith(name, "sound.") && length(name) > 6
    kind = Symbol(chopprefix(name, "sound."))
    isempty(value) || value in USUALS ? delete!(SOUNDS, kind) : (SOUNDS[kind] = String(value))
  else
    return false
  end
  true
end
