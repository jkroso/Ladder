# Tests for the notifications of Windows and of Linux: see
# system/windows_notices.jl and system/linux_notices.jl. Run them with
# `julia -O0 --threads=4 --project=. test/system_notices_test.jl`. On Windows
# they show a notification with no sound. On Linux they show none: a program of
# the test's own answers in place of the desktop.

@use Test: @test, @testset, @test_throws
@use "../notices" => Notices
@use "../system/com" create guid @com ok wide release!
@use "./desktop_bus" with_desktop_bus answer! DBus

"Wait until `f` is true, for at most five seconds"
comes(f) = timedwait(f, 5; pollint=0.01) == :ok

@testset "the words of a notification of Windows" begin
  W = Notices.Windows
  @test W.toast_xml("email:a<b>&\"c", ["A\x01 & B", "", "Two"], "") ==
    "<toast launch=\"email:a&lt;b&gt;&amp;&quot;c\"><visual><binding template=\"ToastGeneric\"><text>A &amp; B</text><text>Two</text></binding></visual></toast>"
  @test endswith(W.toast_xml("k", ["A"], nothing), "<audio silent=\"true\"/></toast>")
  @test endswith(W.toast_xml("k", ["A"], "C:\\Windows\\Media\\Windows Ding é.wav"), "<audio src=\"file:///C:/Windows/Media/Windows%20Ding%20%C3%A9.wav\"/></toast>")
  @test length(W.short("email:" * "a"^500)) <= 16 && W.short("a") != W.short("b")
end

if Sys.iswindows()
  @testset "Windows shows a notification, and tells Ladder of a click" begin
    W = Notices.Windows
    Notices.wake[] = () -> nothing
    Notices.SOUNDS[:silent_test] = "None"
    post() = Notices.post!(:email, "C:\\Mail\\a b.eml", "Sam Lee", "Roof quote", "A test of Ladder's"; setting=:silent_test)
    post()
    @test comes(() -> W.notifier[] != C_NULL && isempty(Notices.turns))
    # It asks Windows on another thread, so the window never waits
    @test minimum(@elapsed(post()) for _ in 1:3) < 0.001
    @test W.show!("email:x", "email", ["Another"], nothing)
    # Windows asks for Ladder's object by its class, and tells it which notification was clicked
    teller = create(guid(W.CLICK_CLASS), W.ON_CLICK, where=0x4)
    @test teller != C_NULL
    told = @com teller[3](wide(W.APP_ID)::Ptr{UInt16}, wide("email:C:\\Mail\\a b.eml")::Ptr{UInt16}, C_NULL::Ptr{Cvoid}, 0::UInt32)
    @test ok(told) && comes(Notices.waiting)
    @test Notices.clicked!(true) == [(:email, "C:\\Mail\\a b.eml")]
    release!(teller)
    W.clear!()
    empty!(Notices.SOUNDS)
    Notices.wake[] = nothing
  end
end

const shown = Any[]       # what the desktop of the test was asked to show
const closed = UInt32[]
const can = Ref(["actions", "body", "body-markup", "sound"])
desktop(interface, name, args, signal) = begin
  name == "GetCapabilities" && return Any[can[]]
  name == "CloseNotification" && (push!(closed, args[1]); return Any[])
  name == "Notify" || return Any[]
  push!(shown, args)
  Any[args[2] == 0 ? UInt32(length(shown) + 6) : args[2]]
end

Sys.islinux() && with_desktop_bus() do
  @testset "a Linux desktop shows a notification, and tells Ladder of a click" begin
    L = Notices.Linux
    at = ("/org/freedesktop/Notifications", "org.freedesktop.Notifications")
    Notices.wake[] = () -> nothing
    there = answer!(desktop, "org.freedesktop.Notifications")
    Notices.SOUNDS[:quiet] = "None"
    Notices.post!(:email, "/Mail/a b.eml", "Sam <Lee>", "Roof & gutters", "Hi, 1 < 2"; setting=:quiet)
    @test comes(() -> haskey(L.shown, "email:/Mail/a b.eml"))
    app, before, icon, title, body, actions, about, seconds = shown[1]
    @test (app, before, title, body) == ("Ladder", 0, "Sam <Lee>", "<b>Roof &amp; gutters</b>\nHi, 1 &lt; 2")
    @test actions == ["default", "Open"] && seconds == -1 && startswith(icon, "file:///")
    @test about["desktop-entry"].value == "ladder" && about["suppress-sound"].value === true
    # The same kind and id takes the place of the one before, with the desktop's own sound this time
    Notices.post!(:email, "/Mail/a b.eml", "Sam Lee")
    @test comes(() -> length(shown) == 2)
    @test shown[2][2] == 7 && shown[2][5] == "" && shown[2][7]["sound-name"].value == "message-new-instant"
    # A desktop that doesn't read markup gets the words as they are
    can[] = ["body"]
    Notices.post!(:agent, "a.md", "Claude has finished", "a.md", "1 < 2"; setting=:quiet)
    @test comes(() -> length(shown) == 3 && haskey(L.shown, "agent:a.md"))
    @test shown[3][5] == "a.md\n1 < 2" && isempty(shown[3][6])
    # A click. The desktop says when it was, for the window that comes to the front.
    there.signal(at..., "ActivationToken", UInt32(7), "shell-12-host_TIME123456")
    there.signal(at..., "ActionInvoked", UInt32(7), "default")
    there.signal(at..., "ActionInvoked", UInt32(99), "default")   # another program's
    @test comes(Notices.waiting)
    @test Notices.clicked!(true) == [(:email, "/Mail/a b.eml")]
    # The time of the click goes to X, when this computer has it, and waits until then
    x = Notices.MiniFB.X11.server[]
    @test (x === nothing ? L.click_time[] : x.time) == 123456
    @test comes(() -> closed == [7])
    there.signal(at..., "NotificationClosed", UInt32(7), UInt32(2))
    @test comes(() -> collect(keys(L.shown)) == ["agent:a.md"])
    # After a while with nothing to do, and a collection of garbage, it still works
    GC.gc(); sleep(0.2)
    Notices.post!(:email, "b", "Again"; setting=:quiet)
    @test comes(() -> length(shown) == 4) && shown[4][2] == 0
    there.stop()
    # With no program that shows notifications, nothing shows and nothing breaks
    @test minimum(@elapsed(Notices.post!(:email, "c", "Nobody"; setting=:quiet)) for _ in 1:3) < 0.001   # the window never waits
    sleep(0.3)
    @test !haskey(L.shown, "email:c")
    empty!(Notices.SOUNDS)
    Notices.wake[] = nothing
  end

  @testset "the values that D-Bus carries" begin
    got = Any[]
    there = answer!((interface, name, args, signal) -> (append!(got, args); args), "software.ladder.Echo")
    DBus.with_bus() do bus
      for x in Any["é", true, 0x01, Int32(-3), UInt32(3), Int64(-5), UInt64(5), 2.5, DBus.Path("/a/b"), ["a", "b"], [0x01, 0x02], Dict("a" => DBus.Variant("b")),
                   DBus.Variant(Dict("x" => "y")), (DBus.Path("/"), UInt8[1, 2], "text/plain"), DBus.Variant((Int32(1), [Int32(2)]))]
        @test DBus.call(bus, "software.ladder.Echo", "/", "a.b", "C", x) == [x]
      end
      @test DBus.call(bus, "software.ladder.Echo", "/", "a.b", "C") == []
      @test DBus.call(bus, "software.ladder.Echo", "/", "a.b", "C", String[], 1) == [[], 1]
      @test DBus.has_owner(bus, "software.ladder.Echo") && !DBus.has_owner(bus, "software.ladder.Nobody")
      @test_throws DBus.Refused DBus.call(bus, "software.ladder.Nobody", "/", "a.b", "C")
    end
    there.stop()
  end
end
withenv("DBUS_SESSION_BUS_ADDRESS" => "unix:path=/nothere") do
  @test DBus.open_bus() === nothing
end
