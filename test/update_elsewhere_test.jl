# Tests for how Ladder updates itself on Windows and on Linux:
# window/update_elsewhere.jl and window/developer.jl. Run them with
# `julia -O0 --project=. test/update_elsewhere_test.jl`. On a Mac they test the
# signature and what latest.txt names, and leave out the swap.
#
# They make small folders in the place of the app, and a release of each. They
# make certificates too, with the openssl program: one in the place of Apple's,
# and one that it gives out, in the place of the developer's. The updater reads
# the release from a folder, so the tests use no network.

@use Test: @test, @testset
@use SHA: sha256
@use Base64: base64encode
@use "../window/update" => Update
@use "../window/update_elsewhere" => Elsewhere
@use "../window/developer" => Developer
@use "../app/facts" => Facts

const root = realpath(mktempdir())
const OPENSSL = something(Sys.which("openssl"), Sys.iswindows() && Sys.which("git") !== nothing ? joinpath(dirname(dirname(Sys.which("git"))), "usr", "bin", "openssl.exe") : "")
const TEAM = "TESTTEAM01"
quiet(cmd) = run(pipeline(cmd, stdout=devnull, stderr=devnull))

# --- certificates ---------------------------------------------------------------------

"Make a certificate that signs others, in the folder `name`"
authority(name) = begin
  dir = mkpath(joinpath(root, name))
  write(joinpath(dir, "settings"), "[req]\ndistinguished_name=n\nx509_extensions=e\n[n]\n[e]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n")
  quiet(Cmd(`$OPENSSL req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 30 -subj /CN=$name -config settings`; dir))
  quiet(Cmd(`$OPENSSL x509 -in cert.pem -outform DER -out cert.der`; dir))
  dir
end

"Make a certificate called `name` that `by` gives out, for the team `team`. `mark` is Apple's mark of one for apps."
certificate(by, name; team=TEAM, mark="1.2.840.113635.100.6.1.13=critical,DER:0500") = begin
  write(joinpath(by, "$name.settings"), "[req]\ndistinguished_name=n\n[n]\n")
  write(joinpath(by, "$name.marks"), "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n$mark\n")
  quiet(Cmd(`$OPENSSL req -newkey rsa:2048 -nodes -keyout $name.key -out $name.csr -subj /OU=$team/CN=$name -config $name.settings`; dir=by))
  quiet(Cmd(`$OPENSSL x509 -req -in $name.csr -CA cert.pem -CAkey key.pem -CAcreateserial -days 30 -extfile $name.marks -out $name.pem`; dir=by))
  joinpath(by, name)
end

"The list of sums of `bytes` that codesign would make"
directory(bytes; name=Developer.NAME, step=4096) = begin
  number(n) = reinterpret(UInt8, [hton(UInt32(n))])
  words = [codeunits(name); 0x00]
  sums = [sha256(bytes[i:min(i + step - 1, end)]) for i in 1:step:length(bytes)]
  at = 44 + length(words)
  out = UInt8[number(0xfade0c02); number(at + 32length(sums)); number(0x20001); number(2); number(at); number(44); number(0); number(length(sums)); number(length(bytes));
              32; 2; 0; trailing_zeros(step); number(0); words; reduce(vcat, sums; init=UInt8[])]
  out
end

"Sign the file at `path` as `Developer.sign` does on a Mac, with the certificate at `with`"
sign(path, with; list=directory(read(path))) = begin
  dir = mktempdir(root)
  write(joinpath(dir, "list"), list)
  quiet(Cmd(`$OPENSSL cms -sign -binary -in list -outform DER -out signature -md sha256 -signer $with.pem -inkey $with.key`; dir))
  signature = read(joinpath(dir, "signature"))
  blob = [reinterpret(UInt8, [hton(0xfade0b01), hton(UInt32(8 + length(signature)))]); signature]
  "directory=$(base64encode(list))\nsignature=$(base64encode(blob))\n"
end

if !isfile(OPENSSL)
  @info "No openssl program here, so these tests didn't run"
  exit(0)
end

const apple = authority("apple")
const ours = certificate(apple, "developer")
Elsewhere.ROOT[] = read(joinpath(apple, "cert.der"))

@testset "who signed a file" begin
  file = joinpath(root, "words.txt")
  write(file, "version=1.2.0\n" ^ 700)     # more than one page of 4096 bytes
  bytes, test_root = read(file), Elsewhere.ROOT[]
  signature = sign(file, ours)
  signed(b=bytes, s=signature, team=TEAM; kw...) = Developer.signed(b, s, team; root=test_root, kw...)
  @test signed()
  @test signed(bytes, replace(signature, "\n" => "\r\n"))
  @test !signed([bytes; 0x0a])
  @test !signed([0x56; bytes[2:end]])
  @test !signed(bytes[1:end-1])
  @test !signed(bytes, signature, "TESTTEAM02")
  @test !signed(bytes, signature; name="com.example.other")
  @test !signed(bytes, "")
  @test !signed(bytes, "directory=AAAA\nsignature=AAAA\n")
  @test !Developer.signed(bytes, signature, TEAM)       # it doesn't lead to Apple's own certificate
  # A list of other bytes with the signature of this one
  other = "directory=$(base64encode(directory([bytes; 0x0a])))\n" * split(signature, '\n')[2] * "\n"
  @test !signed([bytes; 0x0a], other)
  # A certificate that somebody else gave out, with the same names
  fake = certificate(authority("fake"), "developer")
  @test !signed(bytes, sign(file, fake))
  # Apple gives out other kinds of certificate too, and ones for other developers
  @test !signed(bytes, sign(file, certificate(apple, "email"; mark="")))
  @test !signed(bytes, sign(file, certificate(apple, "stranger"; team="TESTTEAM02")))
end

@testset "what latest.txt names for each system" begin
  a, b = repeat("ab", 32), repeat("cd", 32)
  text = "version=0.14.0\nfile=Ladder-0.14.0.zip\nsha256=$a\nmacos=12.0\nwindows=Ladder-Windows-0.14.0.zip $b 10.0\nlinux-arm=Ladder-Linux-ARM-0.14.0.tar.gz $b 2.35\n"
  @test Update.parse_feed(text, "") == (v"0.14.0", "Ladder-0.14.0.zip", a, v"12")
  @test Update.parse_feed(text, "windows") == (v"0.14.0", "Ladder-Windows-0.14.0.zip", b, v"10")
  @test Update.parse_feed(text, "linux-arm") == (v"0.14.0", "Ladder-Linux-ARM-0.14.0.tar.gz", b, v"2.35")
  # A release with nothing for a system is no news there
  @test Update.parse_feed(text, "linux") == (v"0", "", "", v"0")
  @test Update.parse_feed("<html>Not Found</html>", "linux") === nothing
  @test Update.parse_feed(replace(text, "windows=" => "windows=../"), "windows") === nothing
  @test Update.parse_feed(replace(text, " $b 10.0" => ""), "windows") === nothing
end

# --- a release ------------------------------------------------------------------------------

const EXE = basename(Elsewhere.program(""))
"Make an app at `at` that says it's `version`. Its program writes the version that opened into a file beside the app."
make_app(at, version; mark=version) = begin
  mkpath(joinpath(at, "bin")); mkpath(joinpath(at, "lib")); mkpath(joinpath(at, "Resources"))
  write(joinpath(at, "lib", "words"), "the code of version $version")
  mark === nothing || write(Elsewhere.release_file(at), "$mark\n")
  if Sys.iswindows()
    cp(joinpath(get(ENV, "SystemRoot", "C:\\Windows"), "System32", "PING.EXE"), joinpath(at, "bin", EXE))   # with no words it says how it's used, and ends
  else
    write(joinpath(at, "bin", EXE), "#!/bin/sh\necho $version > \"\$(dirname \"\$0\")/../../opened\"\n")
    chmod(joinpath(at, "bin", EXE), 0o755)
  end
  at
end
version_of(app) = (words = joinpath(app, "lib", "words"); isfile(words) ? last(split(read(words, String))) : "")

"A folder with a release of `version`, signed with `with`. It gives the address of latest.txt."
release(version; with=ours, mark=version, spoil=dir -> nothing) = begin
  dir = mktempdir(root)
  make_app(joinpath(dir, "Ladder"), version; mark)
  file = Sys.iswindows() ? "Ladder-Windows-$version.zip" : "Ladder-Linux-$version.tar.gz"
  tar = Sys.iswindows() ? joinpath(ENV["SystemRoot"], "System32", "tar.exe") : "tar"
  run(Cmd(Sys.iswindows() ? `$tar -a -cf $file Ladder` : `$tar -czf $file Ladder`; dir))
  rm(joinpath(dir, "Ladder"), recursive=true)
  Update.announce(dir, version, joinpath(dir, file); others=[Elsewhere.SYSTEM => joinpath(dir, file)], sign=path -> sign(path, with))
  spoil(dir)
  address(dir) * "/latest.txt"
end
address(dir) = "file://" * (Sys.iswindows() ? "/" : "") * replace(dir, '\\' => '/')

"An app of `version` that's installed in a folder with a name that's hard to write, and its updater"
installed(version, feed; waits=nothing, kw...) = begin
  dir = mktempdir(root)
  app = make_app(joinpath(dir, "my é & apps", "Ladder (100%)"), version; kw...)
  Update.Updater(app, VersionNumber(version); feed, dir=something(waits, joinpath(dir, "update é & (1)")), rule=TEAM)
end
"Look for a newer version and get it, as the frames of a window do"
get!(u) = begin
  Update.tick!(u)
  for _ in 1:3000
    u.stage == :idle && break
    sleep(0.02)
    Update.tick!(u)
  end
  u
end
ended() = (p = run(`$(Base.julia_cmd()) --startup-file=no -e 0`, wait=false); pid = getpid(p); wait(p); pid)

if !Sys.isapple()
  swap!(u; again=false) = Elsewhere.start_swap!(u.app, u.dir, ended(), again)()

  @testset "a newer version comes, waits, and takes the app's place" begin
    u = installed("1.0.0", release("1.1.0"))
    @test Update.says(u) == "This is Ladder 1.0.0."
    @test Update.tick!(u) == Update.POLL && u.stage === :checking
    get!(u)
    @test u.problem == ""
    @test u.newest == v"1.1.0" && u.staged == v"1.1.0"
    @test Update.says(u) == "Ladder 1.1.0 is ready. It takes the place of version 1.0.0 when you quit Ladder."
    @test Update.label(u) == "Restart to update"
    @test version_of(u.app) == "1.0.0"
    @test Elsewhere.whole(u.dir)
    @test swap!(u)
    @test version_of(u.app) == "1.1.0"
    @test !ispath(Update.staged_app(u)) && !ispath(Update.ready_file(u))
    @test readdir(dirname(u.app)) == [basename(u.app)]
  end

  @testset "what's in Ladder's folder besides Ladder stays, and what an earlier swap left goes" begin
    u = get!(installed("1.0.0", release("1.1.0")))
    write(joinpath(u.app, "My notes & more.md"), "mine")
    mkpath(joinpath(u.app, "Letters (2026) é"))
    write(joinpath(u.app, "Letters (2026) é", "a.md"), "a letter")
    place = dirname(u.app)
    foreach(n -> write(joinpath(mkpath(joinpath(place, n)), "half"), "x"), (".ladder-new-1", ".ladder-old-2"))
    write(joinpath(mkpath(joinpath(place, "Another app")), "its file"), "x")
    @test swap!(u)
    @test version_of(u.app) == "1.1.0"
    @test read(joinpath(u.app, "My notes & more.md"), String) == "mine"
    @test read(joinpath(u.app, "Letters (2026) é", "a.md"), String) == "a letter"
    @test Set(readdir(place)) == Set([basename(u.app), "Another app"])
  end

  @testset "the app is on another disk than the version that waits" begin
    # Another letter for a folder is another drive to Windows' `move`
    letter = Sys.iswindows() ? findfirst(c -> !ispath("$c:\\"), 'F':'Z') : nothing
    other = Sys.iswindows() ? "$(('F':'Z')[letter]):" : isdir("/dev/shm") ? mktempdir("/dev/shm") : mktempdir(root)
    Sys.iswindows() && run(`subst $other $(mktempdir(root))`)
    try
      u = get!(installed("1.0.0", release("1.1.0"); waits=joinpath(Sys.iswindows() ? other * "\\" : other, "update")))
      @test u.staged == v"1.1.0"
      @test swap!(u)
      @test version_of(u.app) == "1.1.0" && readdir(dirname(u.app)) == [basename(u.app)]
      @test !ispath(Update.staged_app(u)) && !ispath(Update.ready_file(u))
    finally
      Sys.iswindows() && run(`subst $other /d`)
    end
  end

  @testset "a version that waited since the last run" begin
    u = get!(installed("1.0.0", release("1.1.0")))
    again = Update.Updater(u.app, v"1.0.0"; feed=u.feed, dir=u.dir, rule=TEAM)
    again.auto = false
    Update.tick!(again)
    @test again.staged == v"1.1.0"
    @test Update.label(again) == "Restart to update"
    # It lost a file while it waited, so it doesn't take the app's place, and the next run gets it again
    rm(joinpath(Update.staged_app(u), "lib", "words"))
    again.again = true
    @test !Update.quit!(again)
    @test version_of(u.app) == "1.0.0" && !ispath(u.dir)
  end

  @testset "what somebody else made is left alone" begin
    fake = certificate(authority("another"), "developer")
    u = get!(installed("1.0.0", release("1.1.0"; with=fake)))
    @test u.staged === nothing && u.newest === nothing
    @test Update.says(u) == "Ladder's developer didn't sign the news of a newer version, so Ladder left it alone. Ladder tries again in an hour."
    # There's no signature, or latest.txt changed after it was signed
    u = get!(installed("1.0.0", release("1.1.0"; spoil=dir -> rm(joinpath(dir, "latest.sig")))))
    @test u.staged === nothing && occursin("didn't sign", Update.says(u))
    change(dir) = (f = joinpath(dir, "latest.txt"); write(f, replace(read(f, String), "version=1.1.0" => "version=1.3.0")))
    u = get!(installed("1.0.0", release("1.1.0"; spoil=change)))
    @test u.staged === nothing && occursin("didn't sign", Update.says(u))
    # The file isn't the one that latest.txt names
    more(dir) = open(io -> write(io, "more"), joinpath(dir, only(filter(f -> occursin(r"zip|gz", f), readdir(dir)))), "a")
    u = get!(installed("1.0.0", release("1.1.0"; spoil=more)))
    @test u.newest == v"1.1.0" && u.staged === nothing
    @test startswith(Update.says(u), "The file that came isn't the one that was released.")
    @test !ispath(Update.staged_app(u)) && !ispath(joinpath(u.dir, "new"))
    # The app in it is another version
    u = get!(installed("1.0.0", release("1.1.0"; mark="1.0.5")))
    @test startswith(Update.says(u), "The app that came isn't version 1.1.0.")
  end

  @testset "no answer, and no newer version" begin
    u = get!(installed("1.0.0", address(joinpath(root, "nowhere")) * "/latest.txt"))
    @test Update.says(u) == "Ladder couldn't look for a newer version. Ladder tries again in an hour."
    u = get!(installed("1.1.0", release("1.1.0")))
    @test u.staged === nothing && Update.says(u) == "This is Ladder 1.1.0, the newest version."
  end

  @testset "the app stays while another Ladder from it is open" begin
    u = get!(installed("1.0.0", release("1.1.0")))
    # A program that runs from inside the app, as a second Ladder would
    inside = Sys.iswindows() ? Elsewhere.program(u.app) : joinpath(u.app, "bin", "second")
    Sys.iswindows() || cp(realpath(Sys.which("sleep")), inside)
    second = run(pipeline(Sys.iswindows() ? `$inside -n 100 127.0.0.1` : `$inside 100`, stdout=devnull), wait=false)
    sleep(0.5)
    if Sys.iswindows()
      # There it tries for a minute, so the other Ladder ends while it does
      done = Elsewhere.start_swap!(u.app, u.dir, ended(), false)
      sleep(3)
      @test version_of(u.app) == "1.0.0"
      kill(second); wait(second)
      @test done()
    else
      @test !swap!(u)
      @test version_of(u.app) == "1.0.0"
      @test isdir(Update.staged_app(u)) && isfile(Update.ready_file(u))   # it waits for the next quit
      kill(second); wait(second)
      @test swap!(u)
    end
    @test version_of(u.app) == "1.1.0"
  end

  @testset "a quit starts the swap, which goes on when the program that quit has ended, and opens the new version" begin
    u = get!(installed("1.0.0", release("1.1.0")))
    script = """
      using Kip
      @use "$(escape_string(normpath(joinpath(@__DIR__, "..", "window", "update"))))" => Update
      u = Update.Updater("$(escape_string(u.app))", v"1.0.0"; feed="$(u.feed)", dir="$(escape_string(u.dir))", rule="$TEAM")
      u.next = Inf
      Update.tick!(u)
      u.again = true
      Update.quit!(u) || exit(1)
      """
    @test success(run(ignorestatus(`$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) -e $script`)))
    opened = joinpath(dirname(u.app), "opened")
    for _ in 1:300
      version_of(u.app) == "1.1.0" && (Sys.iswindows() || isfile(opened)) && break
      sleep(0.1)
    end
    @test version_of(u.app) == "1.1.0"
    Sys.iswindows() || @test isfile(opened) && strip(read(opened, String)) == "1.1.0"
  end

  @testset "why a copy of Ladder can't update itself" begin
    # One that app/build.jl built here has no mark of a release
    u = installed("1.0.0", release("1.1.0"); mark=nothing)
    u.rule = nothing
    @test Update.says(u) == "This copy of Ladder was built on this computer. Only a copy from Ladder's releases updates itself."
    @test Update.tick!(u) == Inf
    u = installed("1.0.0", release("1.1.0"))
    u.rule = nothing
    @test Update.rule(u) == Developer.TEAM
    if !Sys.iswindows() && ccall(:getuid, Cuint, ()) != 0
      u = installed("1.0.0", release("1.1.0"))
      chmod(dirname(u.app), 0o555)
      @test startswith(Update.says(u), "Ladder can't change its own files where it is.")
      chmod(dirname(u.app), 0o755)
    end
    @test Update.running() == ("", v"0")
  end

  @testset "a version for a newer system stays where it is" begin
    u = installed("1.0.0", "")
    u.newest, u.needs = v"1.1.0", v"99.0"
    @test !Update.fits(u) && Update.action(u) === :check
    @test Update.says(u) == "Ladder 1.1.0 needs $(Sys.iswindows() ? "Windows 99.0 or later" : "a Linux with glibc 99.0 or later"). This is Ladder 1.0.0."
    u.needs = Sys.iswindows() ? VersionNumber(Facts.MIN_WINDOWS) : VersionNumber(Facts.MIN_GLIBC)
    @test Update.fits(u)
  end
end
