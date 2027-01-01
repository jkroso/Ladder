# The key with ▶︎⏸ on it, and the buttons of headphones, on Windows and Linux.
# A Mac's are in UI.jl's media_mac.jl, and this gives UI.jl's players the same
# on the other systems: see `key_service` in UI.jl's media.jl.
#
# A video or a sound that the person plays takes the key. The system shows what
# it's called on a card, with a button. Ladder gives the key back to the app
# that played before, like a music player, once it no longer shows the video or
# the video has played to its end.
#
# The system tells Ladder of a press on a thread of its own, and a player is the
# window's thread's. So a press waits for that thread, which it wakes.

@use "github.com/jkroso/UI.jl/Interface/media" key_service
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "./windows_keys" => Windows
@use "./linux_keys" => Linux

# What a press does, and whether there's still something for it to do. UI.jl's players give both.
const on_key, still = Ref{Any}(nothing), Ref{Any}(() -> true)
const listening = Ref(false)
"Looks once a second whether the key still has something to do, while Ladder has it"
const timer = Ref{Union{Nothing,Timer}}(nothing)

"Do `f` on the window's thread, as soon as it has a moment"
on_window(f) = begin
  t = Task() do
    try f() catch e; @error "The key that plays and stops went wrong" exception=(e, catch_backtrace()) end
  end
  t.sticky = true
  ccall(:jl_set_task_tid, Cint, (Any, Cint), t, 0)
  schedule(t)
  MiniFB.looping[] && MiniFB.wake!()
  nothing
end

"The person pressed the key. `command` is `:toggle`, `:play` or `:pause`. Any thread can call it."
pressed(command::Symbol) = on_window() do
  listening[] && on_key[] !== nothing && Base.invokelatest(on_key[], command)
end

"Take the key. `f(command)` runs for each press, and `holds()` says whether there's something for the key to do."
listen!(f; holds=() -> true) = begin
  on_key[], still[] = f, holds
  listening[] = true
  timer[] === nothing && (timer[] = Timer(_ -> on_window(look!), 1; interval=1))
  nothing
end

"Give the key back to the other apps"
let_go!() = begin
  timer[] === nothing || close(timer[])
  timer[] = nothing
  listening[] || return nothing
  listening[] = false
  tell!(nothing)
end
look!() = listening[] && !Base.invokelatest(still[]) ? let_go!() : nothing

"Tell the system what Ladder plays. It takes what UI.jl's `now_playing!` takes."
now_playing!(state::Symbol; title::AbstractString="", duration::Real=0, position::Real=0, speed::Real=1, video::Bool=false) =
  tell!(state == :stopped ? nothing : (on=state == :playing, title=replace(String(title), '\0' => ""), length=Float64(duration), position=Float64(position), at=time(), speed=Float64(speed), video=video))

tell!(playing) = begin
  Sys.iswindows() ? Windows.tell!(playing, window_of_card()) : Sys.islinux() && Linux.tell!(playing)
  nothing
end

"The window that Windows shows the card for: the one that has it while it's open, or the one in front"
window_of_card() = begin
  open = filter(isopen, copy(MiniFB.windows))
  isempty(open) && return C_NULL
  at = something(findfirst(w -> Ptr{Cvoid}(MiniFB.native_handle(w)) == Windows.owner[], open), findfirst(MiniFB.is_focused, open), 1)
  Ptr{Cvoid}(MiniFB.native_handle(open[at]))
end

__init__() = begin
  on_key[], listening[], timer[] = nothing, false, nothing
  Windows.pressed[] = Linux.pressed[] = pressed
  Sys.isapple() || (key_service[] = (; listen!, let_go!, taking=() -> listening[], now_playing!))
  nothing
end
