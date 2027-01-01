# Tests for the passwords that Windows and Linux keep: see system/passwords.jl.
# Run them with `julia -O0 --threads=4 --project=. test/passwords_test.jl`. On
# Windows they keep a password of their own in Credential Manager, and take it
# away. On Linux a program of the test's own stands in for the keyring. On a
# Mac nothing asks the Keychain.

@use Test: @test, @testset
@use "../system/passwords" => Passwords password keep_password! forget_password! has_place PLACE
@use "./desktop_bus" with_desktop_bus answer! DBus

@testset "the bytes of a password in Credential Manager" begin
  W = Passwords.Windows
  for secret in ("s3cret", "clé-ключ-鍵", "a", "鍵鍵", "x"^1280)
    @test W.text_of(W.bytes_of(secret)) == secret
  end
  @test W.bytes_of("ab") == [0x61, 0x00, 0x62, 0x00]
  # One that's too long for UTF-16 is UTF-8, which is also what some programs write
  @test length(W.bytes_of("x"^2000)) == 2000 && W.text_of(W.bytes_of("x"^2000)) == "x"^2000
  @test W.text_of(Vector{UInt8}("key")) == "key" && W.text_of(Vector{UInt8}("keys")) == "keys"
  @test W.address("Ladder Store", "a@b.c") == "Ladder Store: a@b.c" && W.address("shop", "") == "shop"
end

@test PLACE == (Sys.isapple() ? "your Keychain" : Sys.iswindows() ? "Credential Manager" : "your keyring")
Sys.isapple() && @test password("ladder-test") == "" && !keep_password!("ladder-test", "x") && !forget_password!("ladder-test")

if Sys.iswindows()
  @testset "a password in Credential Manager" begin
    name = "ladder-test-$(rand(UInt32))"
    @test has_place() && password(name) == "" && !forget_password!(name)
    try
      @test keep_password!(name, "s3cret é") && password(name) == "s3cret é"
      @test keep_password!(name, "another") && password(name) == "another"
      @test password(name, "a@b.c") == "" && keep_password!(name, "theirs", "a@b.c")
      @test password(name, "a@b.c") == "theirs" && password(name) == "another"
      @test !keep_password!(name, "x"^2561) && password(name) == "another"
      @test minimum(@elapsed(password(name)) for _ in 1:5) < 0.02
    finally
      @test forget_password!(name) && forget_password!(name, "a@b.c")
    end
    @test password(name) == "" && password(name, "a@b.c") == ""
  end
end

# A keyring with one collection, which a test can lock. It says yes to each question, unless `refuses`.
const held = Dict{String,Any}()      # each password by its path: its attributes, its label and its bytes
const locked = Ref(false)
const refuses = Ref(false)
const collection = Ref("/org/freedesktop/secrets/collection/login")
const asked = String[]               # what the keyring had to ask the person
const waits_for = Ref{Any}("" => nothing)   # what its question is about
prompt(paths...) = (waits_for[] = "unlock" => collect(DBus.Path, paths); DBus.Path("/org/freedesktop/secrets/prompt/p1"))
none = DBus.Path("/")
keyring(interface, name, args, signal) = begin
  is(those) = [DBus.Path(p) for (p, x) in held if all(a -> get(x.about, first(a), "") == last(a), those)]
  name == "ReadAlias" ? Any[isempty(collection[]) ? none : DBus.Path(collection[])] :
  name == "CreateCollection" ? (push!(asked, "new"); waits_for[] = "new" => DBus.Path("/org/freedesktop/secrets/collection/login"); Any[none, DBus.Path("/org/freedesktop/secrets/prompt/p1")]) :
  name == "SearchItems" ? (locked[] ? Any[DBus.Path[], is(args[1])] : Any[is(args[1]), DBus.Path[]]) :
  name == "Unlock" ? (locked[] ? (push!(asked, "unlock"); Any[DBus.Path[], prompt(args[1]...)]) : Any[args[1], none]) :
  name == "OpenSession" ? Any[DBus.Variant(""), DBus.Path("/org/freedesktop/secrets/session/s1")] :
  name == "GetSecret" ? Any[(args[1], UInt8[], first(values(held)).bytes, "text/plain")] :
  name == "CreateItem" ? begin
    about = args[1]["org.freedesktop.Secret.Item.Attributes"].value
    same = [p.text for p in is(about)]
    at = isempty(same) ? "/org/freedesktop/secrets/collection/login/$(length(held) + 1)" : same[1]
    held[at] = (about=about, label=args[1]["org.freedesktop.Secret.Item.Label"].value, bytes=args[2][3])
    Any[DBus.Path(at), none]
  end :
  name == "Delete" ? (empty!(held); Any[none]) :
  name == "Prompt" ? begin
    refuses[] || (first(waits_for[]) == "unlock" ? (locked[] = false) : (collection[] = last(waits_for[]).text))
    signal("/org/freedesktop/secrets/prompt/p1", "org.freedesktop.Secret.Prompt", "Completed", refuses[], DBus.Variant(refuses[] ? "" : last(waits_for[])))
    Any[]
  end : Any[]
end

Sys.islinux() && with_desktop_bus() do
  @testset "a Linux desktop with no keyring" begin
    @test !has_place() && password("shop") == "" && !keep_password!("shop", "x") && !forget_password!("shop")
  end
  @testset "a password in a desktop's keyring" begin
    there = answer!(keyring, "org.freedesktop.secrets")
    @test has_place() && password("shop") == ""
    @test keep_password!("shop", "s3cret é") && password("shop") == "s3cret é"
    item = only(values(held))
    @test item.label == "shop" && item.about == Dict("service" => "shop", "xdg:schema" => "org.freedesktop.Secret.Generic")
    @test keep_password!("shop", "another") && password("shop") == "another" && length(held) == 1
    @test isempty(asked)
    # A locked keyring asks the person, who can say no
    locked[] = true
    refuses[] = true
    @test password("shop") == "" && !keep_password!("shop", "x") && asked == ["unlock", "unlock"]
    refuses[] = false
    @test password("shop") == "another" && length(asked) == 3
    locked[] = true
    @test keep_password!("shop", "third") && password("shop") == "third"
    @test forget_password!("shop") && password("shop") == "" && !forget_password!("shop")
    # A desktop whose keyring has no collection yet makes one
    empty!(asked)
    collection[] = ""
    @test keep_password!("shop", "first", "a@b.c") && asked == ["new"] && password("shop", "a@b.c") == "first"
    @test only(values(held)).label == "shop: a@b.c" && password("shop", "x@y.z") == ""
    there.stop()
  end
end
withenv("DBUS_SESSION_BUS_ADDRESS" => "unix:path=/nothere") do
  Sys.islinux() && @test !has_place() && password("shop") == ""
end
