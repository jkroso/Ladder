# Notifications of the Mac: the banner at the top right of the screen, which
# then stays in the Notification Centre, as Mail's do. Code from the startup
# page shows one with `notice!`, and says what a click on it does with
# `NOTICE_CLICKS`: see windows.jl. Mail.lad tells of a new email with one.
#
#     post!(kind, id, title, subtitle, text)   # show one. `kind` is what it's about, like :email, and `id` which one.
#     clicked!(front)                          # the kind and the id of each notification that you clicked since the last call
#     flush!()                                 # show the notifications that waited for the Mac's answer
#
# The Mac shows the notifications of an app, which it knows by the identifier
# of its bundle. The first time that an app asks to show one, the Mac asks
# you whether it may. Until you answer, the notifications wait, and `flush!`
# shows them once you have. Ladder from its .app has a bundle identifier.
# Ladder run by `julia`, as in a test, has none, so there `post!` shows
# nothing.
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
"The notifications that wait for that answer: the id of each that the Mac has, its title, subtitle, text and group"
const held = NTuple{5,String}[]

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
its page is in front doesn't show one.
"""
presenting(self::Ptr{Cvoid}, cmd::Ptr{Cvoid}, centre::Ptr{Cvoid}, note::Ptr{Cvoid}, then::Ptr{Cvoid}) =
  (call(then, BANNER | LIST | SOUND); nothing)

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
  out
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

"Text that the Mac can take: a NUL would end it"
mac_text(s) = replace(String(s), '\0' => "")

"""
Show a notification with `title`, `subtitle` and `text`, and the Mac's sound
for one. `kind` and `id` name it: a click on it gives them to `clicked!`, and
another notification with the same kind and id takes its place. The
notifications with the same `group` stack together in the Notification Centre.
"""
post!(kind::Symbol, id, title, subtitle="", text=""; group="") = begin
  f = poster[]
  f === nothing || return (f(kind, String(id), String(title), String(subtitle), String(text), String(group)); nothing)
  start!() || return nothing
  push!(held, (mac_id(kind, id), String(title), String(subtitle), String(text), String(group)))
  flush!()
end

"Show the notifications that waited for the Mac's answer, once it has answered. Without its yes, the Mac shows none of them."
flush!() = begin
  (isempty(held) || !answered[] || centre[] == C_NULL) && return nothing
  with_pool() do
    for (id, title, subtitle, text, group) in held
      ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
            centre[], sel("addNotificationRequest:withCompletionHandler:"), request(id, title, subtitle, text, group), C_NULL)
    end
  end
  empty!(held)
  nothing
end

"The Mac's request to show a notification. The pool that it's made in frees it: see `with_pool`."
request(id, title, subtitle, text, group) = begin
  Libdl.dlopen(FRAMEWORK)
  content = msg(msg(cls("UNMutableNotificationContent"), "alloc"), "init")
  msg(content, "setTitle:", nsstring(mac_text(title)))
  isempty(subtitle) || msg(content, "setSubtitle:", nsstring(mac_text(subtitle)))
  msg(content, "setBody:", nsstring(mac_text(text)))
  msg(content, "setSound:", msg(cls("UNNotificationSound"), "defaultSound"))
  isempty(group) || msg(content, "setThreadIdentifier:", nsstring(mac_text(group)))
  r = ccall((:objc_msgSend, libobjc), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
            cls("UNNotificationRequest"), sel("requestWithIdentifier:content:trigger:"), nsstring(mac_text(id)), content, C_NULL)
  msg(content, "release")
  r
end
