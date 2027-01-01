# Tests for notices.jl: the notifications of the system, and their sounds. Run
# them with `julia -O0 -t 2 --project=. test/notices_test.jl`. What's only for
# Windows or for Linux is in test/system_notices_test.jl.
#
# On a Mac, only an app with a bundle identifier can show a notification, and `julia`
# has none. So these tests check the parts that need no bundle: the block
# that the Mac calls, the object that the Mac tells, the request that holds a
# notification, and what's kept of a click. test/extend_test.jl has what a
# window does with a click.

@use Test: @test, @testset, @test_throws
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg jstring with_pool
@use "../notices" => Notices

"How many times the block of the first test set ran"
const ran = Threads.Atomic{Int}(0)
ran_once(b::Ptr{Cvoid}) = (Threads.atomic_add!(ran, 1); nothing)

"The options that the Mac's block for `presenting` was given"
const shown = Ref{UInt}(typemax(UInt))
took(b::Ptr{Cvoid}, o::UInt) = (shown[] = o; nothing)

if Sys.isapple()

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
  # ... with no sound, when you chose that sounds don't play while Ladder is in front
  Notices.FRONT_SOUNDS[] = false
  ccall((:objc_msgSend, libobjc), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
        l, sel("userNotificationCenter:willPresentNotification:withCompletionHandler:"), C_NULL, C_NULL, then)
  @test shown[] == Notices.BANNER | Notices.LIST
  Notices.FRONT_SOUNDS[] = true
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
    # It plays the Mac's own sound, which has no file. `toneFileName` is the Mac's own name for the file, not one that it documents.
    @test jstring(msg(msg(c, "sound"), "toneFileName")) == ""
    # A sound of the Mac's Sounds folders, by the name of its file
    tone(sound) = (s = msg(msg(Notices.request("x:1", "T", "", "", "", sound), "content"), "sound"); s == C_NULL ? nothing : jstring(msg(s, "toneFileName")))
    @test tone("Glass") == "Glass.aiff" && tone("Submarine") == "Submarine.aiff"
    @test tone("None") === nothing   # no sound
    @test tone("No Such Sound") == ""   # a sound whose file is gone plays the Mac's own
  end
end

end

"The system's own sound, and two of the sounds that it has files for"
const USUAL = Sys.isapple() ? "Mac default" : Sys.iswindows() ? "Windows default" : "System default"
const NAMES = Sys.isapple() ? ("Glass", "Ping") : Sys.iswindows() ? ("ding", "tada") : ("bell", "complete")
# A Linux with no sound theme has no sounds but the ones that a person puts there
const HAS = !isempty(Notices.sound_file(NAMES[1]))

@testset "the sound of each kind of notification" begin
  # The choices: the system's own, none, and each sound of the system's folders of sounds, in order
  choices = Notices.sound_choices()
  @test choices[1:2] == [USUAL, "None"]
  @test allunique(choices) && issorted(choices[3:end], by=lowercase) && !any(startswith("audio-"), choices)
  @test !HAS || issubset(NAMES, choices)
  @test !HAS || isfile(Notices.sound_file(NAMES[1])) && splitext(basename(Notices.sound_file(NAMES[1])))[1] == NAMES[1]
  @test Notices.sound_file(USUAL) == Notices.sound_file("None") == Notices.sound_file("No Such Sound") == ""
  Sys.isapple() && @test issubset(["Basso", "Glass", "Ping", "Submarine", "Tink"], choices) && Notices.sound_file("Glass") == "/System/Library/Sounds/Glass.aiff"
  # A sound file of your own is a choice too, and comes before the system's of the same name
  home = mktempdir()
  withenv("HOME" => home, "LOCALAPPDATA" => home, "XDG_DATA_HOME" => home) do
    mine = first(Notices.sound_dirs())
    @test startswith(mine, home)
    mkpath(mine)
    kind = last(Notices.SOUND_TYPES)
    foreach(name -> write(joinpath(mine, name), ""), ("Chime.wav", NAMES[1] * kind, "notes.txt", ".hidden.wav", "None" * kind))   # the name None is a choice already
    @test "Chime" in Notices.sound_choices() && count(==(NAMES[1]), Notices.sound_choices()) == 1
    @test count(==("None"), Notices.sound_choices()) == 1
    @test !("notes" in Notices.sound_choices()) && !(".hidden" in Notices.sound_choices())
    @test Notices.sound_file(NAMES[1]) == joinpath(mine, NAMES[1] * kind)
  end
  # With no sound in the system's folders, a sound of the person's own takes the place of one
  NAME = HAS ? NAMES[1] : "Chime"
  HAS || (mkpath(first(Notices.sound_dirs())); write(joinpath(first(Notices.sound_dirs()), "Chime.wav"), ""))
  # Each kind plays the system's own until you choose
  empty!(Notices.SOUNDS)
  @test Notices.sound_of(:email) == USUAL
  Notices.choose_sound!(:email, NAME)
  Notices.choose_sound!(:agent_done, "None")
  @test Notices.sound_of(:email) == NAME && Notices.sound_of(:agent_done) == "None" && Notices.sound_of(:agent_asks) == USUAL
  @test_throws ErrorException Notices.choose_sound!(:email, "No Such Sound")
  @test Notices.sound_of(:email) == NAME
  # The settings file keeps each kind that you chose a sound for
  @test Notices.file_text() == "noticesoff=\nfrontsounds=true\nsound.agent_done=None\nsound.email=$NAME\n"
  # Choosing the system's own again takes the kind's line away
  Notices.choose_sound!(:email, USUAL)
  @test Notices.file_text() == "noticesoff=\nfrontsounds=true\nsound.agent_done=None\n"
  # ... and reading the file gives the choices back
  empty!(Notices.SOUNDS)
  @test Notices.read_line!("sound.agent_asks", "Ping") && Notices.read_line!("frontsounds", "false")
  @test Notices.read_line!("sound.email", "Gone Away")   # a sound whose file is gone stays, and plays the system's own
  # The system's own by its name on each system, as the file can come from another computer
  for name in ("Mac default", "Windows default", "System default")
    Notices.read_line!("sound.agent_asks", "Ping")
    @test Notices.read_line!("sound.agent_asks", name) && !haskey(Notices.SOUNDS, :agent_asks)
  end
  @test Notices.read_line!("sound.agent_asks", USUAL) && !haskey(Notices.SOUNDS, :agent_asks)
  @test Notices.read_line!("sound.agent_done", "") && !haskey(Notices.SOUNDS, :agent_done)
  @test !Notices.read_line!("sound.", "Ping") && !Notices.read_line!("sounds", "Ping") && !Notices.read_line!("theme", "night")
  @test Notices.SOUNDS == Dict(:email => "Gone Away") && !Notices.FRONT_SOUNDS[]
  @test Notices.file_text() == "noticesoff=\nfrontsounds=false\nsound.email=Gone Away\n"
  Notices.read_line!("frontsounds", "true")
  empty!(Notices.SOUNDS)
  # A sound plays as you choose it. The system's own and none play nothing.
  played = String[]
  Notices.player[] = name -> push!(played, name)
  Notices.play!(NAME)
  @test played == [NAME]
  Notices.player[] = nothing
  # The settings page lists each kind that code gave a line, once, with the words that it gave last
  was = copy(Notices.KINDS)
  Notices.kind!(:email, "Email")
  Notices.kind!(:email, "New email")
  @test count(k -> first(k) == :email, Notices.KINDS) == 1 && Notices.KINDS[end] == (:email => "New email")
  empty!(Notices.KINDS); append!(Notices.KINDS, was)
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
  # The last is the kind whose sound it plays: its own kind, unless the code says another
  @test posted == [(:email, "/Mail/Inbox/a.eml", "Sam Lee", "Roof quote", "Hi Jake", "you@example.com", :email)]
  Notices.post!(:agent, "a.md", "Claude has finished", setting=:agent_done)
  @test posted[2] == (:agent, "a.md", "Claude has finished", "", "", "", :agent_done)
  # A kind that you turned off shows nothing, by its line on the settings page
  Notices.show!(:agent_done, false)
  @test !Notices.shows(:agent_done) && Notices.shows(:agent) && Notices.shows(:email)
  Notices.post!(:agent, "a.md", "Claude has finished", setting=:agent_done)
  @test length(posted) == 2
  Notices.post!(:agent, "a.md", "Claude asks to do this", setting=:agent_asks)   # another kind still shows
  @test length(posted) == 3
  Notices.show!(:email, false)
  Notices.post!(:email, "/Mail/Inbox/b.eml", "Sam Lee", "Again")
  @test length(posted) == 3
  # The settings file keeps the kinds that are off
  @test Notices.file_text() == "noticesoff=agent_done,email\nfrontsounds=true\n"
  Notices.show!(:email, true)
  Notices.post!(:email, "/Mail/Inbox/b.eml", "Sam Lee", "Again")
  @test length(posted) == 4 && Notices.OFF == Set([:agent_done])
  # ... and reading the file gives them back. Its line names all of them, so a kind it leaves out is on.
  @test Notices.read_line!("noticesoff", "email,,agent_asks")
  @test Notices.OFF == Set([:email, :agent_asks])
  @test Notices.read_line!("noticesoff", "") && isempty(Notices.OFF)
  @test !Notices.start!() && Notices.centre[] == C_NULL && isempty(Notices.held)
end
