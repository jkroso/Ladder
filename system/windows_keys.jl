# The key with ▶︎⏸ on it, on Windows, for media_keys.jl. Windows has one card
# for each app that plays something, which it shows with the volume, and it
# gives the key to the app that played last.
#
#     pressed[] = command -> …      # what a press does, on a thread of Windows'
#     tell!(playing, window)        # show what Ladder plays on its card. It never waits.
#     tell!(nothing, window)        # take the card away, so that the key goes to the app before
#
# Windows calls the card the transport controls of a window.

@use "./com" guid @com ok check release! factory with_hstring make_object

const CONTROLS = "Windows.Media.SystemMediaTransportControls"
const GIVES = guid("ddb0472d-c911-4a1f-86d9-dc3d71a95f5a")       # what gives the controls of a window
const CARD = guid("99fa3ff4-1742-42a6-902e-087d41f965ec")        # the controls themselves
const ON_BUTTON = guid("0557e996-7b23-5bae-aa81-ea0d671143a4")   # an object that hears of the buttons

"What a press does with its command: `:play` or `:pause`, as the card that Windows shows had one of them"
const pressed = Ref{Any}(nothing)

# The card, the window that it belongs to, and the object that Windows tells of a press
const card, owner, hearer = Ref(C_NULL), Ref(C_NULL), Ref(C_NULL)
"The number that Windows gave the object as it began to tell it"
const ticket = Ref{Int64}(0)
const guard = ReentrantLock()
"What the card should show next, and for which window, until `work` takes it"
const next = Ref{Any}(nothing)
const busy = Ref(false)

__init__() = (card[] = owner[] = hearer[] = C_NULL; next[] = nothing; busy[] = false; nothing)

const BUTTONS = Dict(0 => :play, 1 => :pause, 2 => :pause)   # a stop leaves the video where it is

"The person pressed the key, or a button of the card"
heard(o::Ptr{Cvoid}, from::Ptr{Cvoid}, about::Ptr{Cvoid}) = begin
  try
    button = Ref{Int32}(-1)
    ok(@com about[6](button::Ref{Int32})) || return Int32(0)
    command, f = get(BUTTONS, button[], nothing), pressed[]
    command === nothing || f === nothing || Base.invokelatest(f, command)
  catch
  end
  Int32(0)
end

"The card of `window`, which it gets once. It's C_NULL when this Windows has none."
card_of!(window::Ptr{Cvoid}) = begin
  card[] != C_NULL && owner[] == window && return card[]
  drop!()
  maker = factory(CONTROLS, GIVES)
  maker == C_NULL && return C_NULL
  out = Ref{Ptr{Cvoid}}(C_NULL)
  made = @com maker[6](window::Ptr{Cvoid}, CARD::Ref{typeof(CARD)}, out::Ref{Ptr{Cvoid}})
  release!(maker)
  ok(made) || return C_NULL
  card[], owner[] = out[], window
  hearer[] == C_NULL && (hearer[] = make_object([ON_BUTTON], [@cfunction(heard, Int32, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}))]))
  check(@com out[][32](hearer[]::Ptr{Cvoid}, ticket::Ref{Int64}))
  check(@com out[][13](1::UInt8))   # it has a button that plays
  check(@com out[][17](1::UInt8))   # and one that pauses
  out[]
end

"Take the card away"
drop!() = begin
  card[] == C_NULL && return nothing
  @com card[][7](0::Int32)    # it's closed
  @com card[][11](0::UInt8)
  @com card[][33](ticket[]::Int64)   # a window has one card, and the next one that Ladder gets for it is the same
  release!(card[])
  card[] = owner[] = C_NULL
  nothing
end

"Show `playing` on the card of `window`, or take the card away when it's nothing"
show!(playing, window) = begin
  playing === nothing && return drop!()
  c = card_of!(window)
  c == C_NULL && return nothing
  check(@com c[11](1::UInt8))
  face = Ref{Ptr{Cvoid}}(C_NULL)
  check(@com c[8](face::Ref{Ptr{Cvoid}}))
  check(@com face[][7]((playing.video ? 2 : 1)::Int32))
  words = Ref{Ptr{Cvoid}}(C_NULL)
  if playing.video
    check(@com face[][13](words::Ref{Ptr{Cvoid}}))
  else
    check(@com face[][12](words::Ref{Ptr{Cvoid}}))
  end
  with_hstring(h -> check(@com words[][7](h::Ptr{Cvoid})), playing.title)
  check(@com face[][17]())
  release!(words[])
  release!(face[])
  check(@com c[7]((playing.on ? 3 : 4)::Int32))
  nothing
end

"Show `playing` on the card of `window`, soon and on another thread: Windows can take some tens of milliseconds"
tell!(playing, window::Ptr{Cvoid}) = lock(guard) do
  next[] = (playing, window)
  busy[] && return nothing
  busy[] = true
  Threads.@spawn work()
  nothing
end
work() = while true
  job = lock(guard) do
    j = next[]
    next[] = nothing
    j === nothing && (busy[] = false)
    j
  end
  job === nothing && return nothing
  try
    show!(job...)
  catch e
    @warn "Windows can't show what Ladder plays" exception=(e, catch_backtrace())
  end
end
