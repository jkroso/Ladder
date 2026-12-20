# Tests for notices.jl: the notifications of the Mac. Run them with
# `julia -O0 -t 2 --project=. test/notices_test.jl`.
#
# Only an app with a bundle identifier can show a notification, and `julia`
# has none. So these tests check the parts that need no bundle: the block
# that the Mac calls, the object that the Mac tells, the request that holds a
# notification, and what's kept of a click. test/extend_test.jl has what a
# window does with a click.

@use Test: @test, @testset
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg jstring with_pool
@use "../notices" => Notices

"How many times the block of the first test set ran"
const ran = Threads.Atomic{Int}(0)
ran_once(b::Ptr{Cvoid}) = (Threads.atomic_add!(ran, 1); nothing)

"The options that the Mac's block for `presenting` was given"
const shown = Ref{UInt}(typemax(UInt))
took(b::Ptr{Cvoid}, o::UInt) = (shown[] = o; nothing)

@testset "a block that the Mac runs on a thread of its own" begin
  b = Notices.block(@cfunction(ran_once, Cvoid, (Ptr{Cvoid},)), "v@?")
  queue = ccall(:dispatch_get_global_queue, Ptr{Cvoid}, (Clong, Culong), 0, 0)
  ccall(:dispatch_async, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}), queue, b)
  started = time()
  while ran[] == 0 && time() - started < 5
    sleep(0.01)
  end
  @test ran[] == 1
  # The block is global, so a copy of it is itself, and it's never freed. (`@test` can't hold a `ccall`.)
  copied = ccall(:_Block_copy, Ptr{Cvoid}, (Ptr{Cvoid},), b)
  @test copied == b
  # It says the types of its function
  @test unsafe_string(ccall(:_Block_signature, Ptr{UInt8}, (Ptr{Cvoid},), b)) == "v@?"
end

@testset "the object that the Mac tells" begin
  l = Notices.make_listener()
  then = Notices.block(@cfunction(took, Cvoid, (Ptr{Cvoid}, UInt)), "v@?Q")
  ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
        l, sel("userNotificationCenter:willPresentNotification:withCompletionHandler:"), C_NULL, C_NULL, then)
  # While Ladder is in front, a notification shows as it shows while another app is
  @test shown[] == Notices.BANNER | Notices.LIST | Notices.SOUND
  # A second object, as after Ladder reloads this file, has the class of the first
  @test msg(Notices.make_listener(), "class") == msg(l, "class") == cls(Notices.CLASS)
  # The Mac asks the object whether it has each method, by its name
  has(name) = ccall((:class_respondsToSelector, libobjc), Bool, (Ptr{Cvoid}, Ptr{Cvoid}), cls(Notices.CLASS), sel(name))
  @test has("userNotificationCenter:willPresentNotification:withCompletionHandler:") &&
        has("userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:")
end

@testset "the request that holds a notification" begin
  with_pool() do
    r = Notices.request(Notices.mac_id(:email, "/Mail/Inbox/a.eml"), "Sam Lee", "Roof quote", "Hi Jake,\0 the quote", "you@example.com")
    c = msg(r, "content")
    @test jstring(msg(r, "identifier")) == "email:/Mail/Inbox/a.eml"
    @test (jstring(msg(c, "title")), jstring(msg(c, "subtitle")), jstring(msg(c, "body"))) == ("Sam Lee", "Roof quote", "Hi Jake, the quote")
    @test jstring(msg(c, "threadIdentifier")) == "you@example.com" && msg(c, "sound") != C_NULL
    @test msg(r, "trigger") == C_NULL   # it shows at once
  end
end

@testset "a click waits for the window in front" begin
  woke = Ref(0)
  Notices.wake[] = () -> (woke[] += 1)
  Notices.click!("email:/Mail/Inbox/a.eml")
  Notices.click!(:email, "/Mail/Inbox")
  @test woke[] == 2 && Notices.waiting()
  # A window that isn't in front doesn't get it at once. Ladder's loop wakes again when it can.
  @test isempty(Notices.clicked!(false))
  sleep(Notices.LATE[] + 0.2)
  @test woke[] == 4
  @test Notices.clicked!(false) == [(:email, "/Mail/Inbox/a.eml"), (:email, "/Mail/Inbox")]
  Notices.LATE[] = 0.01
  # Each click is given once
  @test isempty(Notices.clicked!(true)) && !Notices.waiting()
  # An id can have a colon in it, and a notification of the Mac's own has no kind
  Notices.click!(:web, "https://example.com")
  Notices.click!("something else")
  @test Notices.clicked!(true) == [(:web, "https://example.com"), (Symbol(""), "something else")]
  sleep(0.1)
  Notices.wake[] = nothing
end

@testset "a test sees what would show, and the Mac isn't asked" begin
  posted = []
  Notices.poster[] = (args...) -> push!(posted, args)
  Notices.post!(:email, "/Mail/Inbox/a.eml", "Sam Lee", "Roof quote", "Hi Jake", group="you@example.com")
  @test posted == [(:email, "/Mail/Inbox/a.eml", "Sam Lee", "Roof quote", "Hi Jake", "you@example.com")]
  @test !Notices.start!() && Notices.centre[] == C_NULL && isempty(Notices.held)
end
