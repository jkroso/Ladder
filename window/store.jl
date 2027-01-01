# The extension store
#
# ladder.software sells extensions: Jake's own, and those of other people. The
# store's server keeps who bought what, by email address. This file is
# Ladder's side of it: it signs in, reads the list of extensions on sale, asks
# for a payment page, and gets the code of an extension that you bought.
#
# - You sign in with your email address. The store emails a 6-digit code, and
#   you type it in the palette. The store then gives Ladder a token, which
#   Ladder keeps in the Mac's Keychain, under "Ladder Store". A file in
#   Ladder's folder in ~/Library/Application Support names the address.
# - The list of extensions on sale is the catalogue. It has packages too:
#   several of Ladder's extensions for one kind of work, for less than their
#   prices added up. Ladder keeps a copy of it
#   in the same folder, so Install Extension has it with no network. Ladder
#   reads it again from the store when Install Extension shows its list, at
#   most once in ten minutes, in a task of its own.
# - The code of a private extension comes from the store, not from GitHub.
#   Ladder clones it from `<store>/git/<owner>/<repo>.git`, with the token as
#   the password, into Kip's folder of repositories, where Kip finds it as it
#   finds a clone from GitHub. The updater fetches that clone with the token
#   too: see "the extensions' updates" in update.jl.
#
# The store's address is https://ladder.software, or `LADDER_STORE`. The
# server's own README (in the LadderStore repository) lists its routes.
#
# A test puts its own functions in `transport`, `cloner` and `browser`, a Dict
# in `vault`, and a folder in `place`. Then nothing here uses the network, the
# Keychain or the real folder.

@use "github.com/jkroso/UI.jl" open_url
@use LibGit2: LibGit2
@use Libdl
@use "github.com/jkroso/JSON.jl" => JSON
@use "../app/facts" => Facts
@use "../system/passwords" PLACE password keep_password! forget_password!

"The store's address, as ladder.software or `LADDER_STORE` gives it, without a / at its end"
base() = String(rstrip(get(ENV, "LADDER_STORE", "https://ladder.software"), '/'))

"A test names a folder of its own here, to keep out of the real one"
const place = Ref("")
"The folder where Ladder keeps what it knows of the store"
home() = isempty(place[]) ? joinpath(Facts.support_dir(), "store") : place[]
account_file() = joinpath(home(), "account")
catalogue_file() = joinpath(home(), "catalogue.json")

# --- asking the store ------------------------------------------------------------------------

"""
Ask the store with `curl`, and give the answer's status and text. The status
is 0 when curl couldn't reach the store. The token and the body go to curl on
its input, as a file of settings, so they're never in a command's words,
where any program could see them.
"""
curl(method, url, body, token) = begin
  quoted(s) = "\"" * replace(s, "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n", "\r" => "\\r", "\t" => "\\t") * "\""
  settings = IOBuffer()
  println(settings, "url = ", quoted(url))
  println(settings, "request = ", quoted(method))
  println(settings, "header = ", quoted("Accept: application/json"))
  isempty(token) || println(settings, "header = ", quoted("Authorization: Bearer $token"))
  if !isempty(body)
    println(settings, "header = ", quoted("Content-Type: application/json"))
    println(settings, "data-binary = ", quoted(body))
  end
  out = IOBuffer()
  cmd = `curl --silent --globoff --max-time 20 --config - --write-out "\n%{http_code}"`
  try
    run(pipeline(cmd, stdin=IOBuffer(take!(settings)), stdout=out, stderr=devnull))
  catch
    return (0, "")
  end
  text = String(take!(out))
  i = findlast('\n', text)
  i === nothing && return (0, "")
  (something(tryparse(Int, strip(text[i+1:end])), 0), text[1:i-1])
end

"What asks the store: `(method, url, body, token) -> (status, text)`. A test puts its own function here."
const transport = Ref{Function}(curl)

"A thing that the store said no to, or couldn't do, in words for a person"
struct StoreError <: Exception
  status::Int
  words::String
end
Base.showerror(io::IO, e::StoreError) = print(io, e.words)

"""
Ask the store at `path` with the `method`, and give the status and what it
said, as a Dict. `body` goes as JSON. The token goes with it as `key` when
you're signed in, unless `key` says otherwise.
"""
request(method, path; body=nothing, key=token()) = begin
  text = body === nothing ? "" : sprint(JSON.write_json, body)
  status, said = Base.invokelatest(transport[], String(method), base() * path, text, key)
  value = try JSON.parse_json(said) catch; nothing end
  (status, value isa AbstractDict ? value : Dict{String,Any}())
end

"The words for a person of what the store said with the `status`"
trouble(status, said) = begin
  status == 0 && return "Ladder couldn't reach the store at $(base())."
  words = get(said, "error", nothing)
  words isa AbstractString && !isempty(words) && return String(words)
  status == 401 ? "The store doesn't know this $COMPUTER. Run Sign In To Store." :
  status == 503 ? "The store can't do that yet." :
  "The store said no ($status)."
end

"Throw a `StoreError` unless the `status` is a success"
must(status, said) = (200 <= status < 300 || throw(StoreError(status, trouble(status, said))); said)

# --- who's signed in ------------------------------------------------------------------------

"A test puts a Dict here, and the tokens go in it, by email address. The Keychain is left alone."
const vault = Ref{Union{Nothing,Dict{String,String}}}(nothing)
const SERVICE = "Ladder Store"   # what the Keychain calls the token
# Windows and Linux keep the token in their own place for passwords: see system/passwords.jl
const COMPUTER = Sys.isapple() ? "Mac" : "computer"

const SECURITY = "/System/Library/Frameworks/Security.framework/Security"
const CORE = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"

"A named value of the Mac's Security or CoreFoundation library, like kSecClass"
named(lib, name) = unsafe_load(Ptr{Ptr{Cvoid}}(Libdl.dlsym(Libdl.dlopen(lib), name)))
cfstring(s) = ccall((:CFStringCreateWithCString, CORE), Ptr{Cvoid}, (Ptr{Cvoid}, Cstring, UInt32), C_NULL, s, 0x08000100)
cfdata(bytes) = ccall((:CFDataCreate, CORE), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{UInt8}, Clong), C_NULL, bytes, length(bytes))
release(x) = x == C_NULL || ccall((:CFRelease, CORE), Cvoid, (Ptr{Cvoid},), x)

"Call `use` with what the Keychain is asked for: the token of `address`, with `more` keys and values. Mail.lad asks for its passwords in the same way."
asking(use, address, more...) = begin
  made = Ptr{Cvoid}[]
  d = ccall((:CFDictionaryCreateMutable, CORE), Ptr{Cvoid}, (Ptr{Cvoid}, Clong, Ptr{Cvoid}, Ptr{Cvoid}), C_NULL, 0,
            Libdl.dlsym(Libdl.dlopen(CORE), :kCFTypeDictionaryKeyCallBacks), Libdl.dlsym(Libdl.dlopen(CORE), :kCFTypeDictionaryValueCallBacks))
  put(key, value) = ccall((:CFDictionarySetValue, CORE), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), d, named(SECURITY, key), value)
  hold(x) = (push!(made, x); x)
  put(:kSecClass, named(SECURITY, :kSecClassGenericPassword))
  put(:kSecAttrService, hold(cfstring(SERVICE)))
  put(:kSecAttrAccount, hold(cfstring(address)))
  foreach(((key, value),) -> put(key, value isa Ptr ? value : hold(value isa String ? cfstring(value) : cfdata(value))), more)
  try
    use(d)
  finally
    foreach(release, made)
    release(d)
  end
end

"The token that the Keychain has for `address`, or an empty string"
kept(address) = begin
  vault[] === nothing || return get(vault[], address, "")
  Sys.isapple() || return password(SERVICE, address)
  isempty(address) && return ""
  asking(address, :kSecReturnData => named(CORE, :kCFBooleanTrue), :kSecMatchLimit => named(SECURITY, :kSecMatchLimitOne)) do query
    found = Ref{Ptr{Cvoid}}(C_NULL)
    ccall((:SecItemCopyMatching, SECURITY), Int32, (Ptr{Cvoid}, Ptr{Ptr{Cvoid}}), query, found) == 0 || return ""
    n = ccall((:CFDataGetLength, CORE), Clong, (Ptr{Cvoid},), found[])
    text = unsafe_string(ccall((:CFDataGetBytePtr, CORE), Ptr{UInt8}, (Ptr{Cvoid},), found[]), n)
    release(found[])
    text
  end
end

"Keep `token` as the token of `address`. An empty one takes it away. True when the Keychain took it. Linux can ask the person to open their keyring, and this waits up to `patience` seconds for that."
keep!(address, token; patience=60) = begin
  if vault[] !== nothing
    isempty(token) ? delete!(vault[], address) : (vault[][address] = token)
    return true
  end
  Sys.isapple() || return elsewhere(() -> isempty(token) ? (forget_password!(SERVICE, address); true) : keep_password!(SERVICE, token, address), patience, false)
  isempty(address) && return false
  asking(query -> ccall((:SecItemDelete, SECURITY), Int32, (Ptr{Cvoid},), query), address)
  isempty(token) && return true
  asking(address, :kSecValueData => Vector{UInt8}(token)) do item
    ccall((:SecItemAdd, SECURITY), Int32, (Ptr{Cvoid}, Ptr{Cvoid}), item, C_NULL) == 0
  end
end

"""
The address and the token of who's signed in, or nothing. It's read once from
the file and the Keychain, since Install Extension's rows ask for it in each
frame, and kept until a sign-in or a sign-out changes it.
"""
const account = Ref{Union{Nothing,Tuple{String,String}}}(nothing)
const account_read = Ref(false)
signed(; patience=0) = begin
  if !account_read[]
    address = isfile(account_file()) ? String(strip(read(account_file(), String))) : ""
    t = isempty(address) ? "" : Sys.isapple() || vault[] !== nothing ? kept(address) : asked_for(address, patience)
    t === nothing && return nothing   # Windows or Linux hasn't said yet
    account[] = isempty(t) ? nothing : (address, t)
    account_read[] = true
  end
  account[]
end

"Do `f`, which asks Windows or Linux for a password, on another thread, and wait up to `seconds` for it. It gives `none` after that, or when it fails."
elsewhere(f, seconds, none) = begin
  job = Threads.@spawn f()
  timedwait(() -> istaskdone(job), seconds; pollint=0.005)
  istaskdone(job) && !istaskfailed(job) ? fetch(job) : none
end

"The task that asks Windows or Linux for the token of an address, while it runs"
const token_job = Ref{Any}(nothing)
"The token that Windows or Linux has for `address`. It's nothing until they have said, as a keyring can ask the person first. It waits up to `patience` seconds."
asked_for(address, patience) = begin
  token_job[] === nothing && (token_job[] = Threads.@spawn kept(address))
  job = token_job[]
  istaskdone(job) || patience == 0 || timedwait(() -> istaskdone(job), patience; pollint=0.005)
  istaskdone(job) || return nothing
  token_job[] = nothing
  istaskfailed(job) ? "" : fetch(job)
end

"Forget what was read of who's signed in, so that the next look reads it again. A test calls it after it changes `place` or `vault`."
forget!() = (account_read[] = false; account[] = nothing; token_job[] = nothing; listings[] = nothing; looked[] = 0.0; nothing)

"True when this Mac is signed in to the store"
signed_in() = signed() !== nothing
"The address that's signed in, or an empty string"
email() = (a = signed(); a === nothing ? "" : a[1])
"The token of the address that's signed in, or an empty string"
token() = (a = signed(patience=2); a === nothing ? "" : a[2])

"The address that the store emailed a code to, while you haven't typed it yet, or an empty string"
const pending = Ref("")

"The Mac's name, as the Sharing settings give it, which the store keeps beside the token so that you can tell your Macs apart"
mac_name() = if Sys.isapple()
  try
    readchomp(pipeline(`scutil --get ComputerName`, stderr=devnull))
  catch
    Libc.gethostname()
  end
else
  Libc.gethostname()
end

"""
Ask the store to email a sign-in code to `address`. It throws a `StoreError`
that says why when the store can't.
"""
send_code(address) = begin
  status, said = request("POST", "/api/store/signin", body=Dict("email" => address), key="")
  status == 429 && throw(StoreError(status, "The store has sent 5 codes to $address in the last hour. Try again later."))
  must(status, said)
  pending[] = String(address)
  nothing
end

"""
Sign in with the `code` that the store emailed to the address that's pending.
Ladder keeps the store's token in the Keychain, and the address in a file.
"""
verify(code; patience=60) = begin
  address = pending[]
  isempty(address) && throw(StoreError(400, "Run Sign In To Store first, so that the store emails you a code."))
  digits = filter(isdigit, String(code))
  status, said = request("POST", "/api/store/verify", key="",
                         body=Dict("email" => address, "code" => digits, "client" => "app", "device" => mac_name()))
  status == 400 && throw(StoreError(status, "That isn't the code that the store sent to $address, or it's more than 15 minutes old."))
  must(status, said)
  t = get(said, "token", nothing)
  (t isa AbstractString && !isempty(t)) || throw(StoreError(status, "The store didn't give Ladder a token."))
  given = String(get(said, "email", address))
  keep!(given, String(t); patience) || throw(StoreError(0, "$(Sys.isapple() ? "The Keychain" : uppercasefirst(PLACE)) didn't take the store's token."))
  mkpath(home())
  write(account_file(), given * "\n")
  pending[] = ""
  account[], account_read[] = (given, String(t)), true
  given
end

"Sign out of the store: the store forgets the token, and Ladder takes it out of the Keychain. Extensions that are installed stay."
sign_out!() = begin
  a = signed(patience=2)
  a === nothing && return nothing
  try request("POST", "/api/store/signout", key=a[2]) catch end
  keep!(a[1], "")
  rm(account_file(), force=true)
  account[], account_read[] = nothing, true
  # The catalogue said which extensions this address owns, and what each package costs it
  listings[] = [Listing(l.id, l.name, l.spec, l.title, l.about, l.maker, l.price, l.public, false) for l in catalogue()]
  package_list[] = [Package(p.id, p.title, p.about, p.price, p.value, p.includes, String[], p.price, false) for p in package_list[]]
  looked[] = 0.0
  nothing
end

# --- the catalogue -------------------------------------------------------------------------

"An extension that the store has on sale"
struct Listing
  id::String       # owner/repo, as "jkroso/FEA.lad"
  name::String     # the repository's name, as "FEA.lad"
  spec::String     # what Kip calls it: "github.com/jkroso/FEA.lad"
  title::String
  about::String
  maker::String
  price::Int       # in US cents. 0 is free.
  public::Bool     # the repository is public on GitHub, so it comes from there with no sign-in
  owned::Bool      # the address that's signed in bought it
end

text_of(d, k) = (v = get(d, k, ""); v isa AbstractString ? String(v) : "")

"The `Listing` that the store's JSON `d` gives, or nothing when it names no repository"
Listing(d::AbstractDict) = begin
  id = text_of(d, "id")
  occursin('/', id) || return nothing
  owner, name = split(id, '/', limit=2)
  spec = text_of(d, "spec")
  price = get(d, "price", 0)
  Listing(id, isempty(text_of(d, "name")) ? String(name) : text_of(d, "name"),
          isempty(spec) ? "github.com/$id" : spec, text_of(d, "title"), text_of(d, "about"), text_of(d, "maker"),
          price isa Real ? round(Int, price) : 0, get(d, "public", false) === true, get(d, "owned", false) === true)
end

listings_of(said) = begin
  rows = get(said, "listings", nothing)
  rows isa AbstractVector || return nothing
  Listing[l for l in (r isa AbstractDict ? Listing(r) : nothing for r in rows) if l !== nothing]
end

"""
A package that the store has on sale: several of Ladder's extensions for one
kind of work, for less than their prices added up. Someone who has some of
them already pays less, so they never pay twice for an extension.
"""
struct Package
  id::String                 # as "builders". A package's id has no /.
  title::String              # as "Builders"
  about::String
  price::Int                 # in US cents
  value::Int                 # what its extensions cost one by one, in US cents
  includes::Vector{String}   # the owner/repo of each extension in it
  have::Vector{String}       # the ones in it that the address that's signed in has
  yours::Int                 # what it costs the address that's signed in: `price` when nobody is
  owned::Bool                # the address that's signed in has each extension in it
end

ids_of(v) = v isa AbstractVector ? String[String(x) for x in v if x isa AbstractString] : String[]
cents_of(v, default) = v isa Real ? round(Int, v) : default

"The `Package` that the store's JSON `d` gives, or nothing when `d` isn't a package"
Package(d::AbstractDict) = begin
  get(d, "package", false) === true || return nothing
  id = text_of(d, "id")
  (isempty(id) || occursin('/', id)) && return nothing
  price = cents_of(get(d, "price", 0), 0)
  Package(id, text_of(d, "title"), text_of(d, "about"), price, cents_of(get(d, "value", 0), 0),
          ids_of(get(d, "includes", nothing)), ids_of(get(d, "have", nothing)),
          cents_of(get(d, "your_price", nothing), price), get(d, "owned", false) === true)
end

packages_of(said) = begin
  rows = get(said, "listings", nothing)
  rows isa AbstractVector || return Package[]
  Package[p for p in (r isa AbstractDict ? Package(r) : nothing for r in rows) if p !== nothing]
end

"The extensions on sale, as Ladder knows them now. Nothing until the copy in the file is read."
const listings = Ref{Union{Nothing,Vector{Listing}}}(nothing)
"The packages on sale, read with `listings`"
const package_list = Ref(Package[])
"When Ladder last asked the store for the catalogue: 0 for never"
const looked = Ref(0.0)
"The task that asks the store for the catalogue, while it runs"
const reading = Ref{Union{Nothing,Task}}(nothing)
"Seconds from one look at the store's catalogue to the next"
const EVERY = 600.0

"The extensions on sale, from the copy that Ladder keeps. Empty until Ladder has read the store once."
catalogue() = begin
  if listings[] === nothing
    said = try JSON.parse_json(read(catalogue_file(), String)) catch; nothing end
    got = said isa AbstractDict ? listings_of(said) : nothing
    listings[] = got === nothing ? Listing[] : got
    package_list[] = got === nothing ? Package[] : packages_of(said)
  end
  listings[]
end

"The packages on sale, from the copy of the catalogue that Ladder keeps"
packages() = (catalogue(); package_list[])

"The package called `id`, like \"builders\", or nothing"
package(id) = (i = findfirst(p -> p.id == id, packages()); i === nothing ? nothing : package_list[][i])

"The listing of the extension that Kip calls `spec`, like \"github.com/jkroso/FEA.lad\", or nothing"
listing(spec) = begin
  want = lowercase(String(spec))
  i = findfirst(l -> lowercase(l.spec) == want, catalogue())
  i === nothing ? nothing : catalogue()[i]
end

"""
Ask the store for its catalogue, and keep a copy. It's true when the store
answered. It runs in a task of its own: see `refresh!`.
"""
read_catalogue() = begin
  status, said = request("GET", "/api/store/catalogue")
  200 <= status < 300 || return false
  got = listings_of(said)
  got === nothing && return false
  listings[], package_list[] = got, packages_of(said)
  try
    mkpath(home())
    write(catalogue_file(), sprint(JSON.write_json, said))
  catch
  end
  true
end

"""
Start to read the store's catalogue in a task of its own, when Ladder hasn't
read it in the last ten minutes, or at once with `now`. The rows of Install
Extension change when it ends.
"""
refresh!(; now=false) = begin
  (reading[] === nothing || istaskdone(reading[])) || return reading[]
  (now || time() - looked[] >= EVERY) || return nothing
  looked[] = time()
  reading[] = Threads.@spawn try read_catalogue() catch; false end
end

"""
Note that the address that's signed in owns the listing `id`, until the
store's catalogue says so itself. For a package, that's each extension in it.
"""
owns!(id) = begin
  p = package(id)
  ids = p === nothing ? [id] : [id; p.includes]
  listings[] = [l.id in ids ? Listing(l.id, l.name, l.spec, l.title, l.about, l.maker, l.price, l.public, true) : l for l in catalogue()]
  p === nothing || (package_list[] = [q.id == id ? Package(q.id, q.title, q.about, q.price, q.value, q.includes, q.includes, 0, true) : q
                                      for q in package_list[]])
  nothing
end

"""
What the store says of who's signed in: `(email, owned)`, where `owned` has
the `owner/repo` of each extension that the address bought. It's nothing when
the store doesn't know the token, and it throws when it can't be reached.
"""
me() = begin
  status, said = request("GET", "/api/store/me")
  status == 401 && return nothing
  must(status, said)
  owned = get(said, "owned", Any[])
  (email=text_of(said, "email"), owned=String[String(x) for x in (owned isa AbstractVector ? owned : ()) if x isa AbstractString])
end

"""
Ask the store to sell the listing `id` (`owner/repo`, or a package's id). It gives `(url=…)`, the
page where you pay, or `(owned=true,)` when the address has it already or it's
free.
"""
checkout(id) = begin
  status, said = request("POST", "/api/store/checkout", body=Dict("listing" => id, "from" => "app"))
  status == 409 && return (owned=true,)
  must(status, said)
  get(said, "owned", false) === true && return (owned=true,)
  url = text_of(said, "url")
  isempty(url) && throw(StoreError(status, "The store gave no page to pay on."))
  (url=url,)
end

"""
Send `words` about Ladder to its makers through the store, which emails them
on. `email` is an address to answer, and `version` and `macos` say which
Ladder and which macOS the words are about: each can be empty. It needs no
sign-in. It's true when the store took the words.
"""
feedback(words, email="", version="", macos="") = begin
  body = Dict{String,Any}("words" => String(words))
  for (name, value) in ("email" => email, "version" => version, "macos" => macos)
    isempty(value) || (body[name] = String(value))
  end
  status, _ = request("POST", "/api/store/feedback", body=body, key="")
  200 <= status < 300
end

"What opens an address with the Mac's app for it, like a web address in the browser. A test puts its own function here."
const browser = Ref{Function}(open_url)

"""
How a price shows: \"free\", \"US\$1\" or \"US\$2.50\", from US cents
"""
price_words(cents::Integer) = cents <= 0 ? "free" :
  cents % 100 == 0 ? "US\$$(cents ÷ 100)" : "US\$$(cents ÷ 100).$(lpad(cents % 100, 2, '0'))"

# --- the code of an extension ---------------------------------------------------------------

"Where Ladder clones the extension `owner/repo` from: the store's copy of its repository"
git_url(owner, repo) = "$(base())/git/$owner/$repo.git"

"True when `url` is a repository of the store's"
store_url(url) = startswith(String(url), base() * "/git/")

"The credentials that git gives the store: the token as the password. Nothing when you're not signed in."
credentials() = (t = token(); isempty(t) ? nothing : LibGit2.UserPasswordCredential("ladder", t))

"The address that the clone at `dir` fetches from, or an empty string"
origin(dir) = try
  LibGit2.with(LibGit2.GitRepo(dir)) do repo
    LibGit2.with(r -> LibGit2.url(r), LibGit2.lookup_remote(repo, "origin"))
  end
catch
  ""
end

"True when the clone at `dir` gets its code from the store"
from_store(dir) = store_url(origin(dir))

"Clone `url` into `dir` with `credentials`. A test puts its own function in `cloner`."
git_clone(url, dir, credentials) = (close(LibGit2.clone(url, dir; credentials=credentials)); dir)
const cloner = Ref{Function}(git_clone)

"""
Clone the extension `owner/repo` that you bought from the store into `dir`.
A clone that fails leaves no folder, so that the next try starts again.
"""
clone(owner, repo, dir) = begin
  c = credentials()
  c === nothing && throw(StoreError(401, "Sign in to the store first: run Sign In To Store."))
  mkpath(dirname(dir))
  try
    Base.invokelatest(cloner[], git_url(owner, repo), dir, c)
  catch err
    rm(dir, recursive=true, force=true)
    words = sprint(showerror, err)
    occursin(r"40[13]|authentication", words) &&
      throw(StoreError(403, "The store didn't let this $COMPUTER have $repo. Run Sign In To Store with the address that bought it."))
    rethrow()
  finally
    Base.shred!(c)
  end
  dir
end

"What fetches the clone `repo` with `credentials`. A test puts its own function here, to see the credentials."
const fetcher = Ref{Function}((repo, credentials) -> LibGit2.fetch(repo; credentials=credentials))

"""
Fetch the new commits of the clone `repo` from the store, with the token.
It's false when you're not signed in, and Ladder didn't ask.
"""
fetch_from_store(repo::LibGit2.GitRepo) = begin
  c = credentials()
  c === nothing && return false
  try
    Base.invokelatest(fetcher[], repo, c)
  finally
    Base.shred!(c)
  end
  true
end
