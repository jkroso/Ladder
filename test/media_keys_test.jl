# The key that plays and stops, on Windows and Linux: what a press does, when
# Ladder gives the key back, and what the desktop is told.
@use Test: @test, @testset
@use "../system/media_keys" => MediaKeys
@use "../system/windows_keys" => Windows
@use "../system/linux_keys" => Linux
@use "../system/dbus" Variant Refused Path open_bus close_bus call
@use "github.com/jkroso/UI.jl/Interface/media" key_service

until(f, seconds=5) = (t = time() + seconds; while !f() && time() < t; sleep(0.02) end; f())
film(; on=true, title="walk & talk", position=2.0, speed=1.0) = (; on, title, length=60.0, position, at=time(), speed, video=true)

@testset "a press does what the player says, on the window's thread, until the key goes back" begin
  came, shown = Any[], Ref(true)
  MediaKeys.listen!(c -> push!(came, (c, Threads.threadid())); holds=() -> shown[])
  @test MediaKeys.listening[]
  fetch(Threads.@spawn MediaKeys.pressed(:toggle))
  @test until(() -> !isempty(came)) && came == [(:toggle, 1)]
  MediaKeys.look!()
  @test MediaKeys.listening[]
  # Ladder no longer shows the video, and the timer finds that out
  shown[] = false
  @test until(() -> !MediaKeys.listening[]) && MediaKeys.timer[] === nothing
  MediaKeys.pressed(:toggle)
  sleep(0.1)
  @test length(came) == 1
  MediaKeys.let_go!()
  @test Sys.isapple() ? key_service[] === nothing : keys(key_service[]) == (:listen!, :let_go!, :taking, :now_playing!)
end

@testset "what a Linux desktop is told of a video" begin
  f = Linux.facts(film())
  @test f["PlaybackStatus"] == Variant("Playing") && f["Metadata"].value["xesam:title"] == Variant("walk & talk")
  @test f["Metadata"].value["mpris:length"] == Variant(60_000_000) && 2_000_000 <= f["Position"].value < 3_000_000
  @test Linux.place(film(position=59.99, speed=2.0)) <= 60 && Linux.place(film(on=false)) == 2
  # Only what changed is news
  @test isempty(Linux.changes(film(), film(position=9.0)))
  @test keys(Linux.changes(film(), film(on=false))) == Set(["PlaybackStatus"])
  @test keys(Linux.changes(film(), film(title="other"))) == Set(["Metadata"])
  came = Symbol[]
  before, Linux.pressed[] = Linux.pressed[], c -> push!(came, c)
  ask(interface, name, values...; path="/org/mpris/MediaPlayer2") = Linux.answer((; interface, name, path, values=collect(Any, values)), film())
  @test all(n -> ask("org.mpris.MediaPlayer2.Player", n) === (), ("PlayPause", "Play", "Pause", "Stop", "Next")) && came == [:toggle, :play, :pause, :pause]
  @test ask("org.freedesktop.DBus.Properties", "Get", "org.mpris.MediaPlayer2", "Identity") == (Variant("Ladder"),)
  @test ask("org.freedesktop.DBus.Properties", "GetAll", "org.mpris.MediaPlayer2.Player")[1]["CanPause"] == Variant(true)
  @test try ask("org.freedesktop.DBus.Properties", "Get", "org.mpris.MediaPlayer2", "Nose"); false catch e; e isa Refused end
  @test ask("org.mpris.MediaPlayer2.Player", "Dance") === nothing && ask("org.mpris.MediaPlayer2.Player", "Play"; path="/") === nothing
  @test occursin("<method name=\"PlayPause\"/>", ask("org.freedesktop.DBus.Introspectable", "Introspect")[1])
  Linux.pressed[] = before
end

# A desktop's own bus, and another program on it that presses the key
bus = Sys.islinux() ? open_bus() : nothing
bus === nothing || @testset "another program of the desktop presses the key" begin
  came = Symbol[]
  before, Linux.pressed[] = Linux.pressed[], c -> push!(came, c)
  name, object, player = "org.mpris.MediaPlayer2.ladder", "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player"
  there() = call(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner", name)[1]
  get(what) = call(bus, name, object, "org.freedesktop.DBus.Properties", "Get", player, what)[1].value
  @test !there()
  for round in 1:3
    Linux.tell!(film())
    @test until(there) && get("PlaybackStatus") == "Playing"
    call(bus, name, object, player, "PlayPause")
    @test until(() -> length(came) == round)
    Linux.tell!(film(on=false))
    @test until(() -> get("PlaybackStatus") == "Paused")
    Linux.tell!(nothing)
    @test until(() -> !there()) && until(() -> !Linux.running[])
  end
  # It plays again at once after it stopped
  foreach(i -> (Linux.tell!(nothing); Linux.tell!(film())), 1:20)
  @test until(there) && get("PlaybackStatus") == "Playing"
  @test try call(bus, name, object, player, "Dance"); false catch e; e isa Refused && endswith(e.name, "UnknownMethod") end
  Linux.tell!(nothing)
  @test until(() -> !there())
  Linux.pressed[] = before
  close_bus(bus)
end

# Windows' own card for a window, and its real key
Sys.iswindows() && @testset "the key comes to Ladder while Windows shows its card" begin
  came = Symbol[]
  before, Windows.pressed[] = Windows.pressed[], c -> push!(came, c)
  wide(s) = push!(transcode(UInt16, s), 0x0000)
  window = @ccall "user32".CreateWindowExW(0::UInt32, wide("STATIC")::Ptr{UInt16}, wide("keys")::Ptr{UInt16}, 0x10cf0000::UInt32, 50::Cint, 50::Cint, 200::Cint,
                                           100::Cint, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
  press() = foreach(up -> (@ccall "user32".keybd_event(0xb3::UInt8, 0::UInt8, (1 | up)::UInt32, 0::UInt)::Cvoid), (0, 2))
  for round in 1:2
    empty!(came)
    Windows.tell!(film(), window)
    @test until(() -> !Windows.busy[]) && Windows.card[] != C_NULL
    sleep(0.5)
    press()
    @test until(() -> !isempty(came)) && (sleep(0.3); came == [:pause])
    Windows.tell!(film(on=false), window)
    @test until(() -> !Windows.busy[])
    sleep(0.5)
    press()
    @test until(() -> length(came) > 1) && came == [:pause, :play]
    Windows.tell!(nothing, window)
    @test until(() -> !Windows.busy[]) && Windows.card[] == C_NULL
  end
  Windows.pressed[] = before
  @ccall "user32".DestroyWindow(window::Ptr{Cvoid})::Cint
end
