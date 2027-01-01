# Tests for the extension store: signing in, the catalogue in Install
# Extension, buying an extension and installing it from the store, and the
# updater's fetch of an extension that came from the store. A fake store
# stands in for ladder.software, so nothing here uses the network or the
# Keychain.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/store_test.jl`.

using Test, Kip, LibGit2
@use "../main" => K
@use "../window/store" => Store
@use "../window/update" => Update
@use "github.com/jkroso/UI.jl" frame
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/JSON.jl" => JSON

me() = LibGit2.Signature("Ladder", "ladder@example.com", round(Int, time()), 0)

"The user name and the password of git's `credentials`"
said(credentials) = (b = copy(credentials.pass); text = read(b, String); Base.shred!(b); (credentials.user, text))

"A git repository at `dir` with one commit of `main.jl`"
make_git_ext(dir::String, main_src::String="const VALUE = 1\n") = begin
  mkpath(dir)
  repo = LibGit2.init(dir)
  write(joinpath(dir, "main.jl"), main_src)
  LibGit2.add!(repo, "main.jl")
  LibGit2.commit(repo, "init"; author=me(), committer=me())
  close(repo)
  dir
end

# --- the fake store ---------------------------------------------------------------------------

"What the fake store knows, and what it was asked"
mutable struct FakeStore
  asked::Vector{Tuple{String,String,Any,String}}   # (method, path, body, token) of each request
  codes::Dict{String,String}                       # the code that each address was sent
  owned::Set{String}                               # what the address that's signed in owns
  listings::Vector{Dict{String,Any}}
  checkout::Any                                    # what checkout gives: a Dict, or a status
end

const LISTINGS = [
  Dict{String,Any}("id" => "jkroso/Mail.lad", "name" => "Mail.lad", "spec" => "github.com/jkroso/Mail.lad", "title" => "Mail",
                   "about" => "Email for Ladder.", "maker" => "Jake Rosoman", "price" => 100, "currency" => "usd", "public" => false),
  Dict{String,Any}("id" => "jkroso/ArchLang.lad", "name" => "ArchLang.lad", "spec" => "github.com/jkroso/ArchLang.lad", "title" => "ArchLang",
                   "about" => "Floor plans as code.", "maker" => "Jake Rosoman", "price" => 0, "currency" => "usd", "public" => true),
  Dict{String,Any}("id" => "jkroso/FEA.lad", "name" => "FEA.lad", "spec" => "github.com/jkroso/FEA.lad", "title" => "FEA",
                   "about" => "The stress in a solid part.", "maker" => "Jake Rosoman", "price" => 100, "currency" => "usd", "public" => false),
  Dict{String,Any}("id" => "sam/Notes.lad", "name" => "Notes.lad", "spec" => "github.com/sam/Notes.lad", "title" => "Notes",
                   "about" => "Index cards for a folder of notes.", "maker" => "Sam", "price" => 250, "currency" => "usd", "public" => false),
]

# A package of the two that cost US$1, for US$1.50
const PACKAGE = Dict{String,Any}("id" => "engineers", "name" => "Engineers", "title" => "Engineers", "about" => "For engineers.",
                                 "maker" => "Ladder", "price" => 150, "currency" => "usd", "public" => false, "package" => true,
                                 "includes" => ["jkroso/Mail.lad", "jkroso/FEA.lad"], "value" => 200)

"What the fake catalogue says of the listing `l` to the address that's signed in. Each extension in a package costs US\$1."
as_seen(l, s) = begin
  get(l, "package", false) === true || return merge(l, Dict("owned" => l["id"] in s.owned))
  have = [i for i in l["includes"] if i in s.owned]
  left = l["value"] - 100 * length(have)
  merge(l, Dict("have" => have, "your_price" => round(Int, l["price"] * left / l["value"]),
                "owned" => length(have) == length(l["includes"])))
end

const FAKE = Ref{FakeStore}()
fresh_store!() = (FAKE[] = FakeStore([], Dict(), Set{String}(), deepcopy(LISTINGS),
                                      Dict("url" => "https://checkout.example/pay/1")); FAKE[])

json(status, value) = (status, sprint(JSON.write_json, value))

"The fake store's answer to one request, as `curl` gives it"
fake(method, url, body, token) = begin
  s = FAKE[]
  path = first(split(replace(url, Store.base() => ""), '?'))
  given = isempty(body) ? nothing : JSON.parse_json(body)
  push!(s.asked, (method, path, given, token))
  if path == "/api/store/signin"
    address = given["email"]
    s.codes[address] = "123456"
    json(200, Dict("ok" => true))
  elseif path == "/api/store/verify"
    get(s.codes, given["email"], "") == given["code"] || return json(400, Dict("error" => "wrong code"))
    given["client"] == "app" || return json(400, Dict("error" => "not the app"))
    json(200, Dict("ok" => true, "email" => given["email"], "token" => "tok-" * given["email"]))
  elseif path == "/api/store/signout"
    json(200, Dict("ok" => true))
  elseif path == "/api/store/catalogue"
    json(200, Dict("listings" => [isempty(token) ? l : as_seen(l, s) for l in s.listings]))
  elseif path == "/api/store/me"
    isempty(token) && return json(401, Dict("error" => "not signed in"))
    json(200, Dict("email" => "sam@example.com", "owned" => collect(s.owned), "seller" => false, "admin" => false))
  elseif path == "/api/store/checkout"
    isempty(token) && return json(401, Dict("error" => "not signed in"))
    given["listing"] in s.owned && return json(409, Dict("error" => "owned"))
    s.checkout isa Integer && return json(s.checkout, Dict("error" => "The store can't take payments yet."))
    json(200, s.checkout)
  else
    json(404, Dict("error" => "not found"))
  end
end

"Use the fake store, a vault for the Keychain and a folder of the test's own"
fake_store!(dir) = begin
  fresh_store!()
  Store.transport[] = fake
  Store.vault[] = Dict{String,String}()
  Store.place[] = joinpath(dir, "store")
  Store.pending[] = ""
  Store.forget!()
  FAKE[]
end

"Sign in as `address` without the palette"
signed_in!(address="sam@example.com") = begin
  Store.vault[][address] = "tok-$address"
  mkpath(Store.home())
  write(Store.account_file(), address * "\n")
  Store.forget!()
end

"Read the store's catalogue now, and wait for it"
read_catalogue!() = (t = Store.refresh!(now=true); t === nothing || wait(t); Store.catalogue())

choice(name) = (c = K.extension_choices(); c[findfirst(x -> x.name == name, c)])

"Run frames of `w` until `done()`, for 15 seconds at most"
frames_until(done, w) = begin
  deadline = time() + 15
  while !done() && time() < deadline
    frame(w)
    sleep(0.01)
  end
  frame(w)
  done()
end

# --- the tests --------------------------------------------------------------------------------

was = (transport=Store.transport[], cloner=Store.cloner[], browser=Store.browser[], fetcher=Store.fetcher[],
       repos=Kip.repos, refs=Kip.refs, startup=K.STARTUP_FOLDER[], settings=K.SETTINGS_FILE[], clone=K.INSTALL_CLONE[],
       poll=K.BUY_POLL[], wait=K.BUY_WAIT[])

restore!() = begin
  # A look at the catalogue that a test started must end first, or it changes the next test's catalogue
  r = Store.reading[]
  r === nothing || (try wait(r) catch end)
  Store.transport[], Store.cloner[], Store.browser[], Store.fetcher[] = was.transport, was.cloner, was.browser, was.fetcher
  Store.vault[], Store.place[], Store.pending[] = nothing, "", ""
  Store.forget!()
  setglobal!(Kip, :repos, was.repos)
  setglobal!(Kip, :refs, was.refs)
  empty!(Kip.checkouts)
  K.STARTUP_FOLDER[], K.SETTINGS_FILE[], K.INSTALL_CLONE[] = was.startup, was.settings, was.clone
  K.BUY_POLL[], K.BUY_WAIT[] = was.poll, was.wait
  K.AFTER_SIGN_IN[] = nothing
  b = K.BUYING[]
  b === nothing || (b.stop[] = true)
  K.BUYING[] = nothing
  empty!(K.INSTALL_QUEUE)
  t = K.INSTALL_TASK[]
  t === nothing || (try wait(t) catch end)
  K.INSTALL_TASK[] = nothing
  foreach(k -> K.untoast!(k), (:install_extension, :store_sign_in))
end

"A folder with a startup page and a window on a page, for the tests that install"
install_setup(dir) = begin
  settings = joinpath(dir, "settings")
  ext_dir = joinpath(settings, "extensions")
  mkpath(ext_dir)
  mkpath(joinpath(dir, "refs"))
  setglobal!(Kip, :repos, ext_dir)
  setglobal!(Kip, :refs, joinpath(dir, "refs"))
  empty!(Kip.checkouts)
  K.STARTUP_FOLDER[] = settings
  K.SETTINGS_FILE[] = joinpath(dir, "settings.cfg")
  doc = joinpath(dir, "doc.md")
  write(doc, "# Doc\n")
  e = K.build_editor(doc)
  w = K.window!(e, title="store test", size=(900px, 600px))
  frame(w)
  (e, w, ext_dir)
end

K.KEYRING_ASKS[] = false   # each sign-in of these tests is done when its call returns, but for the one that says it isn't

@testset "signing in keeps the store's token in the Keychain" begin
  dir = mktempdir()
  w = nothing
  try
    s = fake_store!(dir)
    e, w, _ = install_setup(dir)
    @test !Store.signed_in()
    @test !K.works_here(e, Val(:store_code)) && !K.works_here(e, Val(:sign_out_of_store))
    @test_throws ErrorException K.sign_in_to_store!(e, "not an address")

    K.sign_in_to_store!(e, " sam@example.com ")
    @test s.asked[end][1:3] == ("POST", "/api/store/signin", Dict("email" => "sam@example.com"))
    @test Store.pending[] == "sam@example.com"
    # The palette asks for the code next
    @test e.popup == :commands && K.palette(e).command.name == :store_code
    @test K.works_here(e, Val(:store_code))
    @test any(t -> t.key == :store_sign_in && t.words == "The store emailed a code to sam@example.com.", K.TOASTS)
    K.close_palette!(e)

    # A wrong code says so, and signs nobody in
    err = try K.store_code!(e, "999999"); nothing catch x; x end
    @test err isa Store.StoreError && occursin("isn't the code", err.words)
    @test !Store.signed_in()

    K.store_code!(e, "123 456")
    @test Store.signed_in() && Store.email() == "sam@example.com" && Store.token() == "tok-sam@example.com"
    @test Store.vault[]["sam@example.com"] == "tok-sam@example.com"
    @test strip(read(Store.account_file(), String)) == "sam@example.com"
    verify = s.asked[findlast(a -> a[2] == "/api/store/verify", s.asked)][3]
    @test verify["code"] == "123456" && verify["client"] == "app" && !isempty(verify["device"])
    @test isempty(Store.pending[])
    # What's signed in is read again from the file and the vault
    Store.forget!()
    @test Store.signed_in() && Store.token() == "tok-sam@example.com"

    @test K.works_here(e, Val(:sign_out_of_store))
    K.sign_out_of_store!(e)
    @test !Store.signed_in() && !haskey(Store.vault[], "sam@example.com") && !isfile(Store.account_file())
    @test s.asked[end][2] == "/api/store/signout" && s.asked[end][4] == "tok-sam@example.com"

    # Where the system can ask the person first, the window goes on while it does, and then says how it went
    K.KEYRING_ASKS[] = true
    said() = (t = findfirst(t -> t.key == :store_sign_in, K.TOASTS); t === nothing ? "" : K.TOASTS[t].title * K.TOASTS[t].words)
    K.sign_in_to_store!(e, "sam@example.com")
    K.close_palette!(e)
    @test K.store_code!(e, "999999") === nothing
    @test frames_until(() -> occursin("isn't the code", said()), w) && !Store.signed_in()
    K.store_code!(e, "123456")
    @test frames_until(() -> said() == "Signed in to the store as sam@example.com.", w)
    @test Store.email() == "sam@example.com"
  finally
    K.KEYRING_ASKS[] = false
    w === nothing || close(w)
    restore!()
    rm(dir, recursive=true, force=true)
  end
end

@testset "Install Extension lists the store's extensions with their prices" begin
  dir = mktempdir()
  try
    s = fake_store!(dir)
    setglobal!(Kip, :repos, joinpath(dir, "repos"))
    # With no copy of the catalogue, the rows are those that Ladder knows
    Store.looked[] = time()   # no look at the store yet
    @test [c.name for c in K.extension_choices()] == [c.name for c in K.KNOWN_EXTENSIONS]
    @test K.sidenote(choice("Mail.lad")) == "email client for ~/Mail"

    # The store's packages come first. A package has no repository, so it isn't a listing.
    pushfirst!(s.listings, deepcopy(PACKAGE))
    @test length(read_catalogue!()) == 4 && [p.id for p in Store.packages()] == ["engineers"]
    names = [c.name for c in K.extension_choices()]
    @test names[1] == "Engineers package"
    @test names[2:length(K.KNOWN_EXTENSIONS)+1] == [c.name for c in K.KNOWN_EXTENSIONS]
    @test K.sidenote(choice("Engineers package")) == "Mail and FEA · US\$1.50"
    @test choice("Engineers package").spec == "" && choice("Engineers package").package == "engineers"
    @test names[end] == "Notes.lad"   # the one that Ladder didn't know
    @test count(==("Mail.lad"), names) == 1
    @test K.sidenote(choice("Mail.lad")) == "email client for ~/Mail · US\$1"
    @test K.sidenote(choice("ArchLang.lad")) == "floor plans as code · free"
    @test K.sidenote(choice("Notes.lad")) == "index cards for a folder of notes · US\$2.50"
    @test K.typed_as(K.ExtensionChoice, "sam/Notes.lad").about == "index cards for a folder of notes"

    # Signed in, a row says what you own
    push!(s.owned, "jkroso/FEA.lad")
    signed_in!()
    read_catalogue!()
    @test K.sidenote(choice("FEA.lad")) == "the stress in a solid part, from a design, a STEP file or an STL file · owned"
    # A package that has some of yours costs less, and says why
    @test Store.package("engineers").yours == 75 && Store.package("engineers").have == ["jkroso/FEA.lad"]
    @test K.sidenote(choice("Engineers package")) == "Mail and FEA · US\$0.75 for you, as you have FEA"
    @test any(a -> a[2] == "/api/store/catalogue" && a[4] == "tok-sam@example.com", s.asked)
    mkpath(joinpath(Kip.repos, "jkroso", "FEA.lad"))
    @test endswith(K.sidenote(choice("FEA.lad")), " · installed")

    # Ladder keeps a copy, for when the store can't be reached
    Store.transport[] = (args...) -> (0, "")
    Store.forget!()
    Store.looked[] = 0.0
    @test [l.id for l in read_catalogue!()] == [l["id"] for l in LISTINGS] && [p.id for p in Store.packages()] == ["engineers"]
    @test K.sidenote(choice("Notes.lad")) == "index cards for a folder of notes · US\$2.50"
    @test Store.price_words(0) == "free" && Store.price_words(100) == "US\$1" && Store.price_words(1999) == "US\$19.99"
  finally
    restore!()
    rm(dir, recursive=true, force=true)
  end
end

@testset "buying an extension waits for the payment, then installs it from the store" begin
  dir = mktempdir()
  w = nothing
  try
    s = fake_store!(dir)
    e, w, ext_dir = install_setup(dir)
    signed_in!()
    read_catalogue!()
    opened, cloned = String[], []
    Store.browser[] = url -> push!(opened, url)
    Store.cloner[] = (url, into, credentials) -> begin
      push!(cloned, (url, said(credentials)...))
      make_git_ext(into, "start(L::Module) = (L.EACH_FRAME[:notes_store_test] = e -> nothing; nothing)\n")
    end
    K.BUY_POLL[] = 0.05

    K.install_extension!(e, choice("Notes.lad"))
    checkout = s.asked[findlast(a -> a[2] == "/api/store/checkout", s.asked)]
    @test checkout[3] == Dict("listing" => "sam/Notes.lad", "from" => "app") && checkout[4] == "tok-sam@example.com"
    @test opened == ["https://checkout.example/pay/1"]
    @test any(t -> t.key == :install_extension && t.words == "Finish paying in your browser. Ladder installs Notes.lad when the payment arrives.", K.TOASTS)
    @test K.BUYING[] !== nothing && K.INSTALL_TASK[] === nothing
    # It waits while the store says it isn't paid
    sleep(0.3); frame(w)
    @test K.BUYING[] !== nothing && isempty(cloned)

    push!(s.owned, "sam/Notes.lad")
    @test frames_until(() -> K.BUYING[] === nothing && K.INSTALL_TASK[] === nothing && haskey(K.EACH_FRAME, :notes_store_test), w)
    @test cloned == [("https://ladder.software/git/sam/Notes.lad.git", "ladder", "tok-sam@example.com")]
    @test isdir(joinpath(ext_dir, "sam", "Notes.lad", ".git"))
    @test occursin("- [x] [Notes](extensions/sam/Notes.lad)", read(K.startup_page(), String))
    @test any(t -> t.key == :install_extension && startswith(t.words, "Installed Notes.lad"), K.TOASTS)
    @test K.sidenote(choice("Notes.lad")) == "index cards for a folder of notes · installed"
    delete!(K.EACH_FRAME, :notes_store_test)
    K.untoast!(:install_extension)

    # One that's free, or yours already, installs with no payment
    s.checkout = Dict("owned" => true)
    K.install_extension!(e, choice("FEA.lad"))
    @test length(opened) == 1 && K.BUYING[] === nothing
    @test frames_until(() -> K.INSTALL_TASK[] === nothing && isdir(joinpath(ext_dir, "jkroso", "FEA.lad")), w)
    @test cloned[end][1] == "https://ladder.software/git/jkroso/FEA.lad.git"
    @test occursin("[FEA](extensions/jkroso/FEA.lad)", read(K.startup_page(), String))

    # A public one comes from GitHub, as before
    K.INSTALL_CLONE[] = (user, repo) -> (push!(cloned, ("github", user, repo)); make_git_ext(joinpath(Kip.repos, user, repo)))
    K.install_extension!(e, choice("ArchLang.lad"))
    @test frames_until(() -> K.INSTALL_TASK[] === nothing, w)
    @test cloned[end] == ("github", "jkroso", "ArchLang.lad")
    K.INSTALL_CLONE[] = was.clone

    # A store that can't take payments says why, in the palette
    s.checkout = 503
    err = try K.install_extension!(e, choice("Mail.lad")); nothing catch x; x end
    @test err isa Store.StoreError && err.words == "The store can't take payments yet."
    @test K.BUYING[] === nothing
  finally
    w === nothing || close(w)
    restore!()
    rm(dir, recursive=true, force=true)
  end
end

@testset "buying a package installs each extension in it, one after another" begin
  dir = mktempdir()
  w = nothing
  try
    s = fake_store!(dir)
    pushfirst!(s.listings, deepcopy(PACKAGE))
    e, w, ext_dir = install_setup(dir)
    signed_in!()
    read_catalogue!()
    opened, cloned = String[], String[]
    Store.browser[] = url -> push!(opened, url)
    Store.cloner[] = (url, into, credentials) -> (push!(cloned, url); make_git_ext(into))
    K.BUY_POLL[] = 0.05

    K.install_extension!(e, choice("Engineers package"))
    checkout = s.asked[findlast(a -> a[2] == "/api/store/checkout", s.asked)]
    @test checkout[3] == Dict("listing" => "engineers", "from" => "app")
    @test opened == ["https://checkout.example/pay/1"]
    @test any(t -> t.key == :install_extension &&
                   t.words == "Finish paying in your browser. Ladder installs the extensions in the Engineers package when the payment arrives.", K.TOASTS)
    @test K.BUYING[] !== nothing && isempty(cloned)

    # Paid: the store gives the package, and each extension in it
    union!(s.owned, ["engineers", "jkroso/Mail.lad", "jkroso/FEA.lad"])
    installed(name) = isfile(K.startup_page()) && occursin("[$name](extensions/jkroso/$name.lad)", read(K.startup_page(), String))
    @test frames_until(() -> K.BUYING[] === nothing && installed("Mail") && installed("FEA") &&
                             K.INSTALL_TASK[] === nothing && isempty(K.INSTALL_QUEUE), w)
    @test cloned == ["https://ladder.software/git/jkroso/Mail.lad.git", "https://ladder.software/git/jkroso/FEA.lad.git"]
    @test length(opened) == 1   # one payment, for the package
    @test K.sidenote(choice("Engineers package")) == "Mail and FEA · installed"

    # Chosen again, there's nothing to install, and it says so
    K.install_extension!(e, choice("Engineers package"))
    @test any(t -> t.key == :install_extension && t.words == "Each extension in the Engineers package is installed.", K.TOASTS)
    @test length(cloned) == 2

    # Signed out, Ladder forgets what the package cost you
    Store.sign_out!()
    @test Store.package("engineers").yours == 150 && !Store.package("engineers").owned
  finally
    w === nothing || close(w)
    restore!()
    rm(dir, recursive=true, force=true)
  end
end

@testset "Install Extension signs in first, then goes on" begin
  dir = mktempdir()
  w = nothing
  try
    s = fake_store!(dir)
    e, w, ext_dir = install_setup(dir)
    read_catalogue!()
    cloned = []
    Store.cloner[] = (url, into, credentials) -> (push!(cloned, url); make_git_ext(into))
    push!(s.owned, "jkroso/Mail.lad")   # bought on the website, on another day

    K.install_extension!(e, choice("Mail.lad"))
    @test K.AFTER_SIGN_IN[] !== nothing && K.AFTER_SIGN_IN[].name == "Mail.lad"
    @test e.popup == :commands && K.palette(e).command.name == :sign_in_to_store
    @test isempty(cloned)
    K.close_palette!(e)

    K.sign_in_to_store!(e, "sam@example.com")
    K.close_palette!(e)
    K.store_code!(e, "123456")
    @test K.AFTER_SIGN_IN[] === nothing
    # The store says it's owned already, so Ladder clones it with no payment
    @test frames_until(() -> K.INSTALL_TASK[] === nothing && isdir(joinpath(ext_dir, "jkroso", "Mail.lad")), w)
    @test cloned == ["https://ladder.software/git/jkroso/Mail.lad.git"]
  finally
    w === nothing || close(w)
    restore!()
    rm(dir, recursive=true, force=true)
  end
end

@testset "a payment that never comes" begin
  dir = mktempdir()
  w = nothing
  try
    fake_store!(dir)
    e, w, _ = install_setup(dir)
    signed_in!()
    read_catalogue!()
    Store.browser[] = url -> nothing
    K.BUY_POLL[], K.BUY_WAIT[] = 0.05, 0.2
    K.install_extension!(e, choice("Notes.lad"))
    @test frames_until(() -> K.BUYING[] === nothing, w)
    @test any(t -> t.key == :install_extension && t.title == "Ladder stopped waiting for the payment for Notes.lad", K.TOASTS)
    @test !isdir(joinpath(Kip.repos, "sam", "Notes.lad"))
  finally
    w === nothing || close(w)
    restore!()
    rm(dir, recursive=true, force=true)
  end
end

@testset "the updater fetches an extension from the store with the token" begin
  dir = mktempdir()
  was_store = get(ENV, "LADDER_STORE", nothing)
  try
    fake_store!(dir)
    # The store's copy of the repository is a folder here, so git needs no server
    shop = replace(joinpath(dir, "shop"), '\\' => '/')
    ENV["LADDER_STORE"] = Sys.iswindows() ? "file:///$shop" : "file://$shop"
    remote = make_git_ext(joinpath(dir, "shop", "git", "sam", "Notes.lad.git"))
    repos = joinpath(dir, "repos")
    close(LibGit2.clone(Store.git_url("sam", "Notes.lad"), joinpath(repos, "sam", "Notes.lad")))
    other = make_git_ext(joinpath(dir, "github", "Other.lad"))
    close(LibGit2.clone(other, joinpath(repos, "jkroso", "Other.lad")))
    @test Store.from_store(joinpath(repos, "sam", "Notes.lad")) && !Store.from_store(joinpath(repos, "jkroso", "Other.lad"))
    # A new commit waits in the store
    write(joinpath(remote, "main.jl"), "const VALUE = 2\n")
    LibGit2.with(r -> (LibGit2.add!(r, "main.jl"); LibGit2.commit(r, "two"; author=me(), committer=me())), LibGit2.GitRepo(remote))

    given = []
    Store.fetcher[] = (repo, credentials) -> (push!(given, said(credentials)); LibGit2.fetch(repo))

    # Signed out, Ladder doesn't ask the store, and that isn't a failure
    @test Update.fetch_all(repos) == []
    @test isempty(given) && Update.newer(joinpath(repos, "sam", "Notes.lad")) === nothing
    @test Update.signed_out(repos) == ["Notes.lad"]
    @test Update.problem(String[], repos) == "Run Sign In To Store, and Ladder gets the new code of Notes.lad from the store."
    @test Update.problem(["Other.lad", "Notes.lad"], repos) ==
          "Ladder couldn't get the new code of Other.lad from GitHub. Ladder couldn't get the new code of Notes.lad from the store. Run Sign In To Store, and Ladder gets the new code of Notes.lad from the store."

    # Signed in, it fetches with the token
    signed_in!()
    @test Update.fetch_all(repos) == []
    @test given == [("ladder", "tok-sam@example.com")]
    @test Update.newer(joinpath(repos, "sam", "Notes.lad")) !== nothing
    @test Update.signed_out(repos) == [] && Update.problem(String[], repos) == ""
  finally
    was_store === nothing ? delete!(ENV, "LADDER_STORE") : (ENV["LADDER_STORE"] = was_store)
    restore!()
    rm(dir, recursive=true, force=true)
  end
end
