# The notifications of Windows, for notices.jl. Windows calls them toasts.
#
#     clicked[] = key -> …                                        # what a click does, on a thread of Windows'
#     start!()                                                    # have Windows tell this process of clicks
#     show!("email:a.eml", "email", ["Sam Lee", "Roof quote"])    # show one. A click gives its key back.
#
# Windows knows an app by its id. For an app that it didn't install itself,
# the app's name, its picture and the class that it tells of a click are in
# the registry, in the person's own part. This process says that it has that
# class: an object with one function, which Windows calls with the key of the
# notification that the person clicked, in the banner or in the list of
# notifications. When Ladder isn't open, Windows starts the program that the
# registry has for the class, and tells it then.

@use "./com" GUID guid IID_UNKNOWN @com ok check release! query factory activate start_com! wide wide_at with_hstring make_object
@use "../app/facts" APP_ID APP_NAME ICON_FILE PROGRAM

"Windows' number for the class of Ladder's object that it tells of a click"
const CLASS = "2f6c1d52-8a0e-4b7b-9d1f-6b3d1f0c7e41"

const MANAGER, MAKER = guid("50ac103f-d235-4598-bbef-98fe4d1a3ad4"), guid("04124b20-82c6-4229-b109-fd9ed4662b53")
const DOCUMENT, DOCUMENT_IO = guid("f7f3a506-1e87-42d6-bcfb-b8c809fa5494"), guid("6cd0e74e-ee65-4489-9ebf-ca43e87ba637")
const TAGGED = guid("9dfb9fd1-143a-490e-90bf-b9fba7132de7")      # a notification's tag and group
const ON_CLICK = guid("53e31837-6600-4a81-9395-75cffe746f94")    # INotificationActivationCallback
const MAKES_ONE = guid("00000001-0000-0000-c000-000000000046")   # IClassFactory

"What a click on a notification does with its key. It runs on a thread of Windows'."
const clicked = Ref{Any}(nothing)

# The object that Windows tells of a click, and the one that gives it to Windows
const teller, giver = Ref(C_NULL), Ref(C_NULL)
"Windows' object that shows the notifications of this app, or C_NULL before `start!` and where Windows has none"
const notifier = Ref(C_NULL)
const started = Threads.Atomic{Bool}(false)
const guard = ReentrantLock()

"Tell Windows which app this process is, so that the taskbar and the notifications know it. It must be before the first window."
name_process!() = (@ccall "shell32".SetCurrentProcessExplicitAppUserModelID(wide(APP_ID)::Ptr{UInt16})::Int32; nothing)

__init__() = begin
  teller[] = giver[] = notifier[] = C_NULL
  started[] = false
  Sys.iswindows() && name_process!()
  nothing
end

# --- a click ----------------------------------------------------------------------------------------

"The person clicked a notification that was made with the key `key`"
told(o::Ptr{Cvoid}, app::Ptr{UInt16}, key::Ptr{UInt16}, typed::Ptr{Cvoid}, count::UInt32) = begin
  try
    f = clicked[]
    f === nothing || Base.invokelatest(f, wide_at(key))
  catch
  end
  Int32(0)
end

"Windows asks for the object to tell"
give(o::Ptr{Cvoid}, outer::Ptr{Cvoid}, iid::Ptr{GUID}, out::Ptr{Ptr{Cvoid}}) =
  ccall(unsafe_load(unsafe_load(Ptr{Ptr{Ptr{Cvoid}}}(teller[]))), Int32, (Ptr{Cvoid}, Ptr{GUID}, Ptr{Ptr{Cvoid}}), teller[], iid, out)
stay(o::Ptr{Cvoid}, on::Int32) = Int32(0)

# --- the app, as Windows knows it ----------------------------------------------------------------

const PERSON = reinterpret(UInt, Int(reinterpret(Int32, 0x80000001)))   # the person's own part of the registry

"Write `value` in the person's part of the registry, under the name `name` of `key`"
register!(key, name, value) = begin
  data = wide(value)
  @ccall "advapi32".RegSetKeyValueW(PERSON::UInt, wide(key)::Ptr{UInt16}, wide(name)::Ptr{UInt16}, 1::UInt32, data::Ptr{UInt16}, (2 * length(data))::UInt32)::Int32
  nothing
end

"The program that Windows starts for a click when Ladder isn't open, or \"\" when Ladder runs from its source"
program() = (path = joinpath(Sys.BINDIR, PROGRAM * ".exe"); isfile(path) ? path : "")

"The file of Ladder's picture: the one in the app, or the one in the source"
icon() = begin
  for path in (joinpath(Sys.BINDIR, "..", "Resources", "AppIcon.ico"), ICON_FILE)
    isfile(path) && return normpath(path)
  end
  ""
end

"""
Get ready to show notifications, once: tell Windows the app's name and its
picture, and that this process hears of the clicks. It takes some tens of
milliseconds, so it isn't for the window's thread. It's true when Windows can
show them.
"""
start!() = lock(guard) do
  started[] && return notifier[] != C_NULL
  started[] = true
  app, class = "Software\\Classes\\AppUserModelId\\$APP_ID", "{$CLASS}"
  register!(app, "DisplayName", APP_NAME)
  isempty(icon()) || register!(app, "IconUri", icon())
  register!(app, "CustomActivator", class)
  isempty(program()) || register!("Software\\Classes\\CLSID\\$class\\LocalServer32", "", "\"$(program())\"")
  start_com!()
  teller[] = make_object([ON_CLICK], [@cfunction(told, Int32, (Ptr{Cvoid}, Ptr{UInt16}, Ptr{UInt16}, Ptr{Cvoid}, UInt32))])
  giver[] = make_object([MAKES_ONE], [@cfunction(give, Int32, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{GUID}, Ptr{Ptr{Cvoid}})), @cfunction(stay, Int32, (Ptr{Cvoid}, Int32))])
  cookie = Ref{UInt32}(0)
  check(@ccall gc_safe=true "ole32".CoRegisterClassObject(guid(CLASS)::Ref{GUID}, giver[]::Ptr{Cvoid}, 4::UInt32, 1::UInt32, cookie::Ref{UInt32})::Int32)
  manager = factory("Windows.UI.Notifications.ToastNotificationManager", MANAGER)
  manager == C_NULL && return false
  n = Ref{Ptr{Cvoid}}(C_NULL)
  made = with_hstring(h -> (@com manager[7](h::Ptr{Cvoid}, n::Ref{Ptr{Cvoid}})), APP_ID)
  release!(manager)
  ok(made) || return false
  notifier[] = n[]
  true
end

# --- the shortcuts of the app -----------------------------------------------------------------------
#
# A window of an app that says its id is in the taskbar under that id. A
# shortcut to the app that doesn't say it is another app to the taskbar, so a
# Ladder that the person pinned would show twice while it's open.

const PROPERTIES = guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")
struct PropertyKey; set::GUID; number::UInt32 end
# The id of the app that a shortcut is for, and the program that it opens
const SHORTCUT_APP = PropertyKey(guid("9f4c2855-9f79-4b39-a8d0-e1d42de1d5f3"), 5)
const SHORTCUT_PROGRAM = PropertyKey(guid("b9b4b3fc-2b51-4a42-b5d8-324146afcf25"), 2)
"A value of a property: what kind it is, and where its text is"
struct PropertyText; kind::UInt16; a::UInt16; b::UInt32; text::Ptr{UInt16}; more::UInt end
const TEXT = 0x001f

"The text of the property `key` of `store`, or \"\""
property(store, key) = begin
  value = Ref(PropertyText(0, 0, 0, C_NULL, 0))
  ok(@com store[5](key::Ref{PropertyKey}, value::Ref{PropertyText})) || return ""
  text = value[].kind == TEXT ? wide_at(value[].text) : ""
  @ccall "ole32".PropVariantClear(value::Ref{PropertyText})::Int32
  text
end

"Write Ladder's id in the shortcut at `path`, when it opens the program `exe` and doesn't say it yet. It's true when it did."
name_shortcut!(path, exe) = begin
  store = Ref{Ptr{Cvoid}}(C_NULL)
  open(how) = ok(@ccall gc_safe=true "shell32".SHGetPropertyStoreFromParsingName(wide(path)::Ptr{UInt16}, C_NULL::Ptr{Cvoid}, how::UInt32, PROPERTIES::Ref{GUID}, store::Ref{Ptr{Cvoid}})::Int32)
  open(0) || return false
  due = lowercase(property(store[], SHORTCUT_PROGRAM)) == lowercase(exe) && property(store[], SHORTCUT_APP) != APP_ID
  release!(store[])
  (due && open(2)) || return false
  id = wide(APP_ID)
  done = GC.@preserve id ok(@com store[][6](SHORTCUT_APP::Ref{PropertyKey}, PropertyText(TEXT, 0, 0, pointer(id), 0)::Ref{PropertyText})) && ok(@com store[][7]())
  release!(store[])
  done
end

"Write Ladder's id in each shortcut to this program: in the Start menu, on the desktop and in the taskbar"
name_shortcuts!() = begin
  exe, roaming = program(), get(ENV, "APPDATA", joinpath(homedir(), "AppData", "Roaming"))
  isempty(exe) && return
  for dir in (joinpath(roaming, "Microsoft", "Windows", "Start Menu", "Programs"), joinpath(homedir(), "Desktop"),
              joinpath(roaming, "Microsoft", "Internet Explorer", "Quick Launch", "User Pinned", "TaskBar"))
    isdir(dir) || continue
    foreach(name -> endswith(lowercase(name), ".lnk") && name_shortcut!(joinpath(dir, name), exe), readdir(dir))
  end
end

# --- a notification ------------------------------------------------------------------------------

"`s` as XML takes it, without the characters that XML can't have"
xml(s) = replace(filter(c -> c >= ' ' || c in "\n\t", String(s)), '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '"' => "&quot;")

"The address of the file at `path`"
address(path) = "file:///" * join((c in "%#? " || c > '~' ? join('%' * uppercase(string(b, base=16, pad=2)) for b in codeunits(string(c))) : string(c)
                                   for c in replace(String(path), '\\' => '/')))

"""
What Windows calls a notification: `lines` are the lines of its text, the
first one heavier, and `key` comes back with a click. `sound` is the file of
the sound that it plays, "" for Windows' own, or nothing for none. Windows
plays its own when it can't find the file.
"""
toast_xml(key, lines, sound) =
  "<toast launch=\"$(xml(key))\"><visual><binding template=\"ToastGeneric\">" *
  join("<text>$(xml(line))</text>" for line in lines if !isempty(line)) * "</binding></visual>" *
  (sound === nothing ? "<audio silent=\"true\"/>" : isempty(sound) ? "" : "<audio src=\"$(xml(address(sound)))\"/>") * "</toast>"

"A short name for `key`: Windows takes at most 64 letters"
short(key) = string(hash(String(key)), base=16)

"""
Show a notification. The one before with the same `key` and `group` goes away.
It can take some tens of milliseconds, so it isn't for the window's thread.
"""
show!(key, group, lines, sound="") = begin
  start!() || return false
  io = activate("Windows.Data.Xml.Dom.XmlDocument", DOCUMENT_IO)
  check(with_hstring(h -> (@com io[6](h::Ptr{Cvoid})), toast_xml(key, lines, sound)))
  document, maker = query(io, DOCUMENT), factory("Windows.UI.Notifications.ToastNotification", MAKER)
  toast = Ref{Ptr{Cvoid}}(C_NULL)
  check(@com maker[6](document::Ptr{Cvoid}, toast::Ref{Ptr{Cvoid}}))
  tagged = query(toast[], TAGGED)
  with_hstring(h -> (@com tagged[6](h::Ptr{Cvoid})), short(key))
  with_hstring(h -> (@com tagged[8](h::Ptr{Cvoid})), short(group))
  shown = @com notifier[][6](toast[]::Ptr{Cvoid})
  foreach(release!, (tagged, toast[], maker, document, io))
  ok(shown)
end

const KEEPS, HISTORY = guid("7ab93c52-0e48-4750-ba9d-1a4113981847"), guid("5caddc63-01d3-4c97-986f-0533483fee14")
"Take this app's notifications away: the ones that show, the ones that wait and the ones in the list. Tests use it."
clear!() = begin
  manager = factory("Windows.UI.Notifications.ToastNotificationManager", KEEPS)
  manager == C_NULL && return
  history = Ref{Ptr{Cvoid}}(C_NULL)
  ok(@com manager[6](history::Ref{Ptr{Cvoid}})) && with_hstring(h -> (@com history[][12](h::Ptr{Cvoid})), APP_ID)
  release!(history[])
  release!(manager)
end

"Play the sound in the file at `path`, without waiting for its end"
play!(path) = (@ccall gc_safe=true "winmm".PlaySoundW(wide(path)::Ptr{UInt16}, C_NULL::Ptr{Cvoid}, 0x00020003::UInt32)::Int32; nothing)
