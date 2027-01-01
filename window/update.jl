# Ladder updates itself. The app asks GitHub which version of Ladder is the
# newest. It gets a newer version while you work, checks that Ladder's
# developer signed it, and puts it in the app's place when you quit. The
# settings page has a box that turns this off, and says how far an update has
# got.
#
#     u = own()               # the updater of the app that's running
#     tick!(u)                # call it in each frame. It gives the seconds until it wants the next call.
#     says(u), action(u)      # what the settings page shows, and what its button does
#     act!(u)                 # what happens when you click that button
#     quit!(u)                # call it when the last window has closed
#
# A release has two files. latest.txt names the newest version:
#
#     version=0.2.0
#     file=Ladder-0.2.0.zip
#     sha256=<the SHA-256 sum of the zip file>
#     macos=12.0
#
# `macos` is the oldest macOS that the version runs on. The zip file holds
# Ladder.app. release.jl makes both files, and publishes them in `REPO`.
#
# Only the Ladder app updates itself, and only a copy that release.jl made.
# Ladder run from its source doesn't, and nor does an app that app/build.jl
# built on this Mac. That one has `LadderBuiltHere` in its Info.plist, or is
# signed for one Mac.
#
# A new version must pass the designated requirement of the app that's
# running. That is the rule that macOS reads from an app's signature, and it
# says who signed the app. So an app that someone else made can't take
# Ladder's place, wherever it came from.
#
# The new version waits in Ladder's folder in ~/Library/Application Support,
# in `update`. It takes the app's place after Ladder has quit, because a
# program that's running reads its own files as it goes.
#
# Windows and Linux do the same in their own ways: see update_elsewhere.jl.
#
# LADDER_UPDATE_FEED gives the app another address for latest.txt, to try an
# update without a release. The new version must still pass the rule above.
#
# The app gets the new code of its extensions too, like Mail.lad: see "the
# extensions' updates", at the end of this file.

@use "github.com/jkroso/UI.jl/Interface/objc" cls msg nsstring jstring with_pool
@use LibGit2: LibGit2
@use SHA: sha256
@use "../app/facts" => Facts
@use "./store" => Store
@use "./update_elsewhere" => Elsewhere
@use "./developer" => Developer

"The GitHub repo whose releases the app looks at. release.jl publishes to it."
const REPO = Facts.REPO
"The file of a release that names the newest version"
const LATEST = "latest.txt"
"The Ladder app's name for macOS, as app/build.jl gives it"
const ID = Facts.APP_ID
const EVERY = 24 * 60 * 60.0   # seconds from one look for a newer version to the next
const RETRY = 60 * 60.0        # seconds until it looks again after it couldn't
const POLL = 1.0               # seconds between two looks at a download that's running
const LSREGISTER = Facts.LSREGISTER

"The address of latest.txt"
feed() = get(ENV, "LADDER_UPDATE_FEED", "https://github.com/$REPO/releases/latest/download/$LATEST")

mutable struct Updater
  app::String                             # the app that's running, or "" when Ladder runs from its source
  version::VersionNumber                  # the version that's running
  feed::String                            # the address of latest.txt
  dir::String                             # the folder where a new version waits
  rule::Union{Nothing,String}             # what a new version's signature must pass. "" when the app has no such rule. Nothing until it's asked for.
  register::String                        # the program that tells macOS about the new app
  auto::Bool                              # look for a newer version, and get it, without being asked
  stage::Symbol                           # :idle, :checking while it asks which version is the newest, or :fetching while it gets one
  process::Any                            # the program that's checking or fetching. On Windows and Linux it's a task.
  newest::Union{Nothing,VersionNumber}    # the newest version there is, once it has asked
  file::String                            # the name of that version's zip file
  sum::String                             # the SHA-256 sum of the zip file
  needs::VersionNumber                    # the oldest macOS, Windows or glibc that the newest version runs on
  staged::Union{Nothing,VersionNumber}    # the version that waits in `dir` to take the app's place
  looked::Bool                            # `dir` has been read for a version that waited there from the last run
  problem::String                         # why the last check or download failed, or ""
  next::Float64                           # the time of the next look, for `auto`
  again::Bool                             # open the app again once the new version is in its place
  changed::Int                            # goes up whenever what `says` and `action` give may have changed
end

"""
The updater of the app at `app`, which is version `version`. `rule` is the
requirement that a new version's signature must pass. Without one, it's the
designated requirement of `app`.
"""
Updater(app, version; feed=feed(), dir=waiting_room(), rule=nothing, register=LSREGISTER) =
  Updater(app, version, feed, dir, rule, register, true, :idle, nothing, nothing, "", "", v"0", nothing, false, "", 0.0, false, 0)

"The folder where a new version waits"
waiting_room() = joinpath(Facts.support_dir(), "update")

"The updater of the app that's running"
const mine = Ref{Union{Nothing,Updater}}(nothing)
own() = begin
  mine[] === nothing || return mine[]
  u = Updater(running()...)
  # While the app is built, this code runs in Julia's own program. The app must look again when it opens.
  ccall(:jl_generating_output, Cint, ()) == 1 || (mine[] = u)
  u
end

"Where the Ladder app that's running is, and its version. The place is an empty string when Ladder runs from its source."
running() = begin
  Sys.isapple() || return Elsewhere.running()
  with_pool() do
    bundle = msg(cls("NSBundle"), "mainBundle")
    jstring(msg(bundle, "bundleIdentifier")) == ID || return ("", v"0")
    version = jstring(msg(bundle, "objectForInfoDictionaryKey:", nsstring("CFBundleShortVersionString")))
    (jstring(msg(bundle, "bundlePath")), something(tryparse(VersionNumber, version), v"0"))
  end
end

"""
The rule that a new version's signature must pass: the designated requirement
of the app that's running. It's an empty string for an app that app/build.jl
built on this Mac, so that a release doesn't take the place of the newer code
in it. It's an empty string for an app that's signed for one Mac too. The rule
of such an app names that one build, so no other build passes it.

On Windows and Linux it's the number of the developer who must sign a release,
and an empty string for an app that isn't from a release.
"""
rule(u::Updater) = begin
  u.rule === nothing || return u.rule
  Sys.isapple() || return u.rule = Elsewhere.release_version(u.app) === nothing ? "" : Developer.TEAM
  u.rule = try
    m = match(r"^designated => (.+)$"m, read(pipeline(`/usr/bin/codesign -d -r- $(u.app)`, stderr=devnull), String))
    (m === nothing || startswith(m[1], "cdhash") || built_here(u.app)) ? "" : String(m[1])
  catch
    ""
  end
end

"True when app/build.jl built the app at `app` on this Mac, and not for a release"
built_here(app) = success(pipeline(`plutil -extract $(Facts.BUILT_HERE_KEY) raw $(joinpath(app, "Contents", "Info.plist"))`, stdout=devnull, stderr=devnull))

"True when Ladder can change the file or folder at `path`"
writable(path) = Sys.iswindows() ? Elsewhere.writes_in(path) : ccall(:access, Cint, (Cstring, Cint), path, 2) == 0

"Why the app can't update itself, or an empty string when it can"
blocked(u::Updater) = begin
  isempty(u.app) && return "Ladder runs from its source here. Only the Ladder app updates itself."
  isempty(rule(u)) && return "This copy of Ladder was built on this $(Sys.isapple() ? "Mac" : "computer"). Only a copy from Ladder's releases updates itself."
  # macOS runs an app that's still in the folder it was downloaded to from a place that nothing can change
  (writable(u.app) && writable(dirname(u.app))) ||
    return "Ladder can't change its own files where it is. " *
           (Sys.isapple() ? "Move it to your Applications folder, then open it again." :
            Sys.iswindows() ? "Move its folder to one of your own, such as your user folder, then open it again." :
            "Run its install.sh, then open Ladder from your list of apps.")
  ""
end

"The version of macOS on this Mac, or nothing when Ladder can't tell. For Windows and Linux, see `system_version`."
macos() = !Sys.isapple() ? Elsewhere.system_version() : try
  m = match(r"<key>ProductVersion</key>\s*<string>([\d.]+)</string>", read("/System/Library/CoreServices/SystemVersion.plist", String))
  m === nothing ? nothing : tryparse(VersionNumber, m[1])
catch
  nothing
end

"True when this computer has the macOS, Windows or glibc that the newest version needs"
fits(u::Updater) = (has = macos(); has === nothing || has >= u.needs)

"""
What the text of latest.txt names: the version, its zip file, the file's
SHA-256 sum and the oldest macOS the version runs on. It's nothing when the
text doesn't name the first three. The file is a name beside latest.txt, never
a path or an address. `system` is a system other than the Mac. When a release
has nothing for it, the version is 0, so there's nothing newer.
"""
parse_feed(text, system=Sys.isapple() ? "" : Elsewhere.SYSTEM) = begin
  named = Dict{String,String}()
  for line in split(text, '\n')
    parts = split(strip(line), '=', limit=2)
    length(parts) == 2 && (named[parts[1]] = parts[2])
  end
  version = tryparse(VersionNumber, get(named, "version", ""))
  file, sum, needs = get(named, "file", ""), get(named, "sha256", ""), get(named, "macos", "")
  if !isempty(system)
    own = split(get(named, system, ""))
    isempty(own) && version !== nothing && return (v"0", "", "", v"0")
    length(own) >= 2 || return nothing
    file, sum, needs = own[1], own[2], get(own, 3, "")
  end
  sum = lowercase(sum)
  # The version is written the way Julia writes it, since the new app's own version is compared with these words
  (version === nothing || string(version) != named["version"]) && return nothing
  (occursin(r"^[\w\-][\w.\-]*$", file) && occursin(r"^[0-9a-f]{64}$", sum)) || return nothing
  (version, String(file), String(sum), something(tryparse(VersionNumber, needs), v"0"))
end

changed!(u::Updater) = (u.changed += 1; u)
feed_file(u::Updater) = joinpath(u.dir, LATEST)
problem_file(u::Updater) = joinpath(u.dir, "problem")
"Where the new version waits"
staged_app(u::Updater) = joinpath(u.dir, Sys.isapple() ? "staged.app" : "staged")
ready_file(u::Updater) = joinpath(u.dir, "ready")

"""
Read `dir` for a new version that has waited there since the last run. What's
left of an update that stopped half way, or of one that's now the app, goes.
"""
look!(u::Updater) = begin
  u.looked = true
  version = isfile(ready_file(u)) ? tryparse(VersionNumber, strip(readline(ready_file(u)))) : nothing
  if version !== nothing && version > u.version && isdir(staged_app(u))
    u.staged = version
    return changed!(u)
  end
  rm(u.dir, recursive=true, force=true)
  u
end

"Ask which version is the newest. `tick!` takes the answer."
check!(u::Updater) = begin
  u.stage == :idle || return u
  u.looked || look!(u)   # before anything new goes into the folder
  u.problem = ""
  try
    mkpath(u.dir)
    rm(feed_file(u), force=true)
    u.process = Sys.isapple() ? run(pipeline(`/usr/bin/curl -fsSL --max-time 30 -o $(feed_file(u)) $(u.feed)`, stdout=devnull, stderr=devnull), wait=false) :
      (let (feed, file, rule) = (u.feed, feed_file(u), rule(u)); in_background(() -> Elsewhere.get_feed(feed, file, rule)) end)
    u.stage = :checking
  catch
    failed!(u, "Ladder couldn't look for a newer version.")
  end
  changed!(u)
end

# A check or a download is a program on a Mac, and a task elsewhere. What went wrong in a task is the words that it threw.
in_background(f) = Threads.@spawn try f() catch e; e isa ErrorException ? e.msg : "" end
ended(job) = job isa Task ? istaskdone(job) : process_exited(job)
went_well(job) = job isa Task ? !(fetch(job) isa String || fetch(job) === false) : success(job)
wrong(job) = job isa Task && fetch(job) isa String ? fetch(job) : ""

"Note that a check or a download failed, and why. Ladder tries again in an hour."
failed!(u::Updater, why) = (u.stage = :idle; u.problem = why; u.next = time() + RETRY; changed!(u))

"Take the answer to `check!`. With `auto`, start to get the version it names if that one is newer."
checked!(u::Updater) = begin
  named = went_well(u.process) && isfile(feed_file(u)) ? parse_feed(read(feed_file(u), String)) : nothing
  rm(feed_file(u), force=true)
  named === nothing && return failed!(u, isempty(wrong(u.process)) ? "Ladder couldn't look for a newer version." : wrong(u.process))
  u.stage = :idle
  u.newest, u.file, u.sum, u.needs = named
  u.next = time() + EVERY
  u.auto && wanted(u) && fetch!(u)
  changed!(u)
end

"""
Write latest.txt into `dir` for the release of `version`, whose zip file is
`zip`. `macos` is the oldest macOS that the version runs on. `others` has the
file for each other system, like `"windows" => "build/Ladder-Windows-1.2.0.zip"`.
Those systems also need latest.sig, which `sign` makes: a function of the path
of latest.txt. It returns the paths of the files that it wrote. release.jl
calls this.
"""
announce(dir, version, zip; macos=Facts.MIN_MACOS, others=Pair{String,String}[], sign=nothing) = begin
  sum(path) = bytes2hex(open(sha256, path))
  text = "version=$version\nfile=$(basename(zip))\nsha256=$(sum(zip))\nmacos=$macos\n"
  for (system, path) in others
    text *= "$system=$(basename(path)) $(sum(path)) $(startswith(system, "windows") ? Facts.MIN_WINDOWS : Facts.MIN_GLIBC)\n"
  end
  any(system -> parse_feed(text, system) === nothing, ["", first.(others)...]) &&
    error("Ladder can't read a latest.txt for version $version and the files $(join(basename.([zip, last.(others)...]), ", ", " and ")). ",
          "Write the version like 1.2.0, and give each file a name of letters, digits, dots and dashes.")
  file = joinpath(dir, LATEST)
  write(file, text)
  sign === nothing && return [file]
  signature = joinpath(dir, Elsewhere.SIGNATURE)
  write(signature, sign(file))
  [file, signature]
end

"True when the newest version is newer than the app, runs on this Mac and doesn't wait in `dir` already"
wanted(u::Updater) = u.newest !== nothing && u.newest > u.version && u.staged != u.newest && fits(u)

# Gets the zip file, and leaves the app that's in it in `dir` as staged.app, with its version in the file
# `ready`. The app stays only if it's the version that latest.txt named, and its signature passes the rule.
# The last line it prints says what went wrong.
const FETCH = raw"""
url="$1"; sum="$2"; dir="$3"; version="$4"; rule="$5"
new="$dir/new"
fail() { echo "$1" >&2; rm -rf "$new"; exit 1; }
rm -rf "$new" "$dir/ready" "$dir/staged.app"
mkdir -p "$new" || fail "Ladder couldn't make a folder for version $version."
/usr/bin/curl -fsSL --retry 2 -o "$new/app.zip" "$url" || fail "The download of Ladder $version stopped."
[ "$(/usr/bin/shasum -a 256 "$new/app.zip" | /usr/bin/cut -d' ' -f1)" = "$sum" ] || fail "The file that came isn't the one that was released."
/usr/bin/ditto -x -k "$new/app.zip" "$new/open" || fail "Ladder couldn't open the file of version $version."
set -- "$new/open"/*.app
{ [ $# = 1 ] && [ -d "$1" ]; } || fail "The file of version $version doesn't hold an app."
[ "$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist" 2>/dev/null)" = "$version" ] || fail "The app that came isn't version $version."
/usr/bin/codesign --verify --deep --strict -R="$rule" "$1" 2>/dev/null || fail "Ladder's developer didn't sign the app that came, so Ladder left it alone."
/bin/mv "$1" "$dir/staged.app" || fail "Ladder couldn't keep version $version."
echo "$version" > "$dir/ready"
rm -rf "$new"
"""

"Start to get the newest version. `tick!` sees when it has come."
fetch!(u::Updater) = begin
  (u.stage == :idle && u.newest !== nothing) || return u
  u.looked || look!(u)
  u.problem = ""
  u.staged = nothing   # the download takes the place of a version that waits
  try
    mkpath(u.dir)
    url = Elsewhere.beside(u.feed, u.file)
    if Sys.isapple()
      cmd = `/bin/sh -c $FETCH sh $url $(u.sum) $(u.dir) $(string(u.newest)) $(rule(u))`
      u.process = run(pipeline(cmd, stdout=devnull, stderr=problem_file(u)), wait=false)
    else
      u.process = let (sum, dir, version) = (u.sum, u.dir, u.newest); in_background(() -> Elsewhere.get_release(url, sum, dir, version)) end
    end
    u.stage = :fetching
  catch
    failed!(u, "Ladder couldn't get version $(u.newest).")
  end
  changed!(u)
end

"Note how the download ended"
fetched!(u::Updater) = begin
  said = isfile(problem_file(u)) ? split(strip(read(problem_file(u), String)), '\n', keepempty=false) : SubString{String}[]
  rm(problem_file(u), force=true)
  isempty(said) && !isempty(wrong(u.process)) && (said = [wrong(u.process)])
  went_well(u.process) || return failed!(u, isempty(said) ? "Ladder couldn't get version $(u.newest)." : String(last(said)))
  u.stage = :idle
  u.staged = u.newest
  changed!(u)
end

"""
Do what's due now: take the answer of a check or the end of a download, and
with `auto`, look for a newer version when it's time. Each window calls this in
each frame. It returns the seconds until it wants the next call. That is
`Inf` when it only needs one after something else happens.
"""
tick!(u::Updater) = begin
  isempty(blocked(u)) || return Inf
  u.looked || look!(u)
  if u.stage == :checking
    ended(u.process) && checked!(u)
  elseif u.stage == :fetching
    ended(u.process) && fetched!(u)
  elseif u.auto && time() >= u.next
    check!(u)
  end
  u.stage == :idle ? Inf : POLL
end

"""
Take the end of a download that no frame has seen yet. A quit can come in the
second after the download ends, and the new version is ready then.
"""
settle!(u::Updater) = (u.stage == :fetching && ended(u.process) && fetched!(u); u)

"Wait until the check or the download that's running has ended, and take its answer. For a script or a test."
finish!(u::Updater) = begin
  while u.stage != :idle
    wait(u.process)
    tick!(u)
  end
  u
end

"One or two sentences on where the update has got to, for the settings page"
says(u::Updater) = begin
  no = blocked(u)
  isempty(no) || return no
  u.stage == :checking && return "Ladder is looking for a newer version…"
  u.stage == :fetching && return "Ladder is getting version $(u.newest)…"
  u.staged !== nothing &&
    return "Ladder $(u.staged) is ready." * (u.auto ? " It takes the place of version $(u.version) when you quit Ladder." : "")
  isempty(u.problem) || return u.problem * (u.auto ? " Ladder tries again in an hour." : "")
  u.newest === nothing && return "This is Ladder $(u.version)."
  u.newest <= u.version && return "This is Ladder $(u.version), the newest version."
  fits(u) || return "Ladder $(u.newest) needs $(Sys.isapple() ? "macOS $(u.needs.major).$(u.needs.minor) or later" : Elsewhere.needs_words(u.needs)). This is Ladder $(u.version)."
  "Ladder $(u.newest) is out. This is Ladder $(u.version)."
end

"""
What the button on the settings page does now: `:check` looks for a newer
version, `:get` gets the one that's out, and `:restart` puts the one that's
ready in the app's place and opens it. It's `:none` when there's nothing to do.
"""
action(u::Updater) = begin
  (isempty(blocked(u)) && u.stage == :idle) || return :none
  u.staged !== nothing && return :restart
  wanted(u) ? :get : :check
end

"What the button says for each `action`"
label(u::Updater) = begin
  a = action(u)
  a === :restart ? "Restart to update" : a === :get ? "Get Ladder $(u.newest)" : a === :check ? "Check now" : ""
end

"""
Do the `action`. After `:restart`, `u.again` is true: close every window, and
`quit!` then opens the new version.
"""
act!(u::Updater) = begin
  a = action(u)
  a === :check && check!(u)
  a === :get && fetch!(u)
  a === :restart && (u.again = true)
  u
end

# Puts staged.app in the app's place, once the Ladder that asked has quit. It leaves the app alone while
# another Ladder from the same app is open, since that one still reads the app's files. The new app must
# pass the rule again, in case a file of it was lost while it waited. `again` opens the app at the end,
# whichever version is there then.
const INSTALL = raw"""
pid="$1"; dir="$2"; app="$3"; rule="$4"; again="$5"; register="$6"
new="$dir/staged.app"
finish() { [ -n "$again" ] && /usr/bin/open "$app"; exit "$1"; }
n=0
while kill -0 "$pid" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done
{ [ -d "$app" ] && [ -f "$dir/ready" ] && [ -d "$new" ]; } || finish 1
if /bin/ps -axo comm= | /usr/bin/grep -qF "$app/Contents/MacOS/"; then finish 1; fi
rm -f "$dir/ready"
/usr/bin/codesign --verify --deep --strict -R="$rule" "$new" 2>/dev/null || { rm -rf "$new"; finish 1; }
place="$(/usr/bin/dirname "$app")"
beside="$place/.ladder-new-$$.app"
old="$place/.ladder-old-$$.app"
# First onto the app's disk, which can be another one. Then the two swap places, so the app is never half there.
/bin/mv "$new" "$beside" || { rm -rf "$beside" "$new"; finish 1; }
/bin/mv "$app" "$old" || { rm -rf "$beside"; finish 1; }
/bin/mv "$beside" "$app" || { /bin/mv "$old" "$app"; rm -rf "$beside"; finish 1; }
rm -rf "$old"
/usr/bin/touch "$app"
"$register" -f "$app" >/dev/null 2>&1
finish 0
"""

"""
The command that puts the new version in the app's place once the process
`pid` has ended
"""
install(u::Updater, pid) =
  `/bin/sh -c $INSTALL sh $pid $(u.dir) $(u.app) $(rule(u)) $(u.again ? "again" : "") $(u.register)`

"""
Call this when the last window has closed. It starts a program that outlives
Ladder, and puts the new version in the app's place once Ladder has quit. It
does that when a version is ready, and `auto` is on or you clicked Restart to
update. It's true when it started the program.
"""
quit!(u::Updater) = begin
  settle!(u)
  (u.staged !== nothing && (u.auto || u.again) && isempty(blocked(u))) || return false
  try
    if !Sys.isapple()
      Elsewhere.whole(u.dir) || (rm(u.dir, recursive=true, force=true); return false)   # the next run gets it again
      Elsewhere.start_swap!(u.app, u.dir, getpid(), u.again)
      return true
    end
    run(pipeline(detach(install(u, getpid())), stdin=devnull, stdout=devnull, stderr=devnull), wait=false)
    true
  catch
    false
  end
end

# --- the extensions' updates ----------------------------------------------------------------
#
# An extension is code that Ladder got from GitHub: a kind of folder, like
# github.com/jkroso/Media.lad, a kind of block, or code that the startup page
# uses. Kip clones each one into its folder of repositories, at `user/repo`,
# the first time that Ladder needs it. Kip never looks for new commits after
# that. So the app looks for them, as Ladder opens, when the time that the
# settings page sets has gone by since the last look: a day, unless you chose
# another. The file `extensions checked`, in Ladder's folder in ~/Library/
# Application Support, keeps the time of the last look that reached GitHub.
#
# The look comes before Ladder loads the extensions. A task on a thread that
# isn't the window's fetches each clone's new commits from GitHub, and moves
# each clone up to them. Kip then loads the new code. Ladder waits for the look
# for `PATIENCE` seconds at most. After that it loads the extensions as they
# are, and new commits that the look gets later wait in each clone's `.git`
# folder. Each clone moves up to them when you quit Ladder, and Kip loads them
# the next time that Ladder opens. While Ladder loads an extension that moved,
# a toast says so.
#
# Check now, on the settings page, looks while Ladder runs. Its new commits
# wait in the same way. Ladder can't load them while it runs, since the new
# code's types aren't the old code's types, and the old code's values use them.
# Kip loads an extension from a copy of the commit that its clone was at, so
# the code that's loaded now stays as it is.
#
# An extension that you bought from the store (see store.jl) is a clone of
# the store's copy of its repository. Ladder fetches it with the store's
# token. While this Mac isn't signed in to the store, Ladder leaves it as it
# is, and the settings page says to sign in.
#
# Ladder leaves these clones as they are:
#
# - a link to a folder on this Mac, as `Kip.link` makes for an extension that
#   you write. Ladder uses that folder as it is.
# - a clone with changes of its own, which a move to the new commits would lose
# - a clone that isn't on a branch, like one that a `@use` with a version holds at a tag
# - a clone with commits that GitHub doesn't have
#
#     x = extensions()      # the extensions' updater of the app that's running
#     task = opening!(x)    # as Ladder opens: start a look, if it's time for one
#     opened!(x, task)      # on the thread that loads the extensions, before it loads them
#     tick!(x)              # call it in each frame, as for the app's updater
#     opening_news!(x, loading)   # what the toast about the extensions that moved says now
#     says(x), action(x)    # what the settings page shows, and what its button does
#     act!(x)               # what happens when you click that button
#     quit!(x)              # call it when the last window has closed
#     reopen!(x)            # and this after it, to open Ladder again after Restart Ladder

const PATIENCE = 10.0   # seconds that Ladder waits for GitHub as it opens, before it loads the extensions as they are

mutable struct Extensions
  app::String                  # the app that's running, or "" when Ladder runs from its source
  repos::String                # Kip's folder of repositories, which has a clone of each extension at `user/repo`
  every::Float64               # seconds from one look for new code to the next, as Ladder opens. 0 is each time, and Inf is only when you ask.
  stamp::String                # the file whose time is when the last look reached GitHub
  task::Union{Nothing,Task}    # the task that fetches the new commits, while it runs
  ready::Vector{String}        # the name of each extension whose new code waits, like "Mail.lad"
  moved::Vector{String}        # the name of each extension that moved up to its new code as Ladder opened
  said::Symbol                 # what the toast about those said last: :nothing, :updating or :updated
  loading::Bool                # Ladder has started to load the extensions, so a look that ends now moves no clone. `lock` guards it.
  lock::ReentrantLock
  looked::Bool                 # the clones have been read for new code that waited from the last run
  checked::Bool                # Ladder has looked on GitHub since it opened
  problem::String              # why the last look failed, or ""
  again::Bool                  # open the app again once Ladder has quit
  changed::Int                 # goes up whenever what `says` and `action` give may have changed
end

"The file whose time is when the extensions' last look reached GitHub"
checked_file() = joinpath(Facts.support_dir(), "extensions checked")

"The extensions' updater of the app at `app`, whose clones are in `repos`"
Extensions(app, repos; stamp=checked_file()) =
  Extensions(app, repos, EVERY, stamp, nothing, String[], String[], :nothing, false, ReentrantLock(), false, false, "", false, 0)

"The extensions' updater of the app that's running"
const extensions_updater = Ref{Union{Nothing,Extensions}}(nothing)
extensions() = begin
  extensions_updater[] === nothing || return extensions_updater[]
  x = Extensions(own().app, Kip.repos)
  # While the app is built, this code runs in Julia's own program. The app must look again when it opens.
  ccall(:jl_generating_output, Cint, ()) == 1 || (extensions_updater[] = x)
  x
end

changed!(x::Extensions) = (x.changed += 1; x)

"True when Ladder looks for the extensions' new code by itself, as it opens"
auto(x::Extensions) = isfinite(x.every)

"Why the app can't update its extensions, or an empty string when it can"
blocked(x::Extensions) = isempty(x.app) ? "Ladder runs from its source here. Only the Ladder app gets new code for its extensions." : ""

"""
Each extension in `repos` that has a clone, as `user/repo`, and whether it's a
link to a folder on this Mac. A folder of code that the app wrote there, which
isn't a clone, isn't an extension.
"""
clones(repos) = begin
  found = Tuple{String,Bool}[]
  isdir(repos) || return found
  for user in sort!(readdir(repos))
    folder = joinpath(repos, user)
    (isdir(folder) && !islink(folder)) || continue
    for name in sort!(readdir(folder))
      dir = joinpath(folder, name)
      isdir(joinpath(dir, ".git")) && push!(found, ("$user/$name", islink(dir)))
    end
  end
  found
end

"The name that the settings page gives an extension: its repository's, like Mail.lad"
named(clone) = basename(clone)

"The names of extensions, as a sentence lists them: Mail.lad, X.lad and Geo.lad"
listed(names) = join(names, ", ", " and ")

"""
The commit that the clone at `dir` can move up to: the newest commit of its
branch that Ladder has fetched from GitHub. It's nothing when the clone has
that commit already, has changes of its own, isn't on a branch, or has commits
that GitHub doesn't.
"""
newer(dir) = try
  LibGit2.with(LibGit2.GitRepo(dir)) do repo
    (LibGit2.isattached(repo) && !LibGit2.isdirty(repo)) || return nothing
    branch = LibGit2.lookup_branch(repo, "origin/" * LibGit2.headname(repo), true)
    branch === nothing && return nothing
    got, at = LibGit2.GitHash(branch), LibGit2.head_oid(repo)
    got != at && LibGit2.is_ancestor_of(string(at), string(got), repo) ? got : nothing
  end
catch
  nothing
end

"The name of each extension in `repos` whose new code waits"
waiting(repos) = [named(c) for (c, linked) in clones(repos) if !linked && newer(joinpath(repos, c)) !== nothing]

"""
Fetch the new commits of the clone at `dir`. It's false when Ladder couldn't.
A clone of an extension that you bought fetches from the store, with the
store's token. While you're not signed in Ladder doesn't ask, and that isn't
a failure: `signed_out` names those clones.
"""
fetched(dir) = try
  LibGit2.with(LibGit2.GitRepo(dir)) do repo
    from_store = Store.store_url(LibGit2.with(LibGit2.url, LibGit2.lookup_remote(repo, "origin")))
    from_store ? Store.fetch_from_store(repo) : LibGit2.fetch(repo)
  end
  true
catch
  false
end

"The name of each clone in `repos` whose code comes from the store, while this Mac isn't signed in to it. Ladder fetches none of them."
signed_out(repos) = Store.signed_in() ? String[] :
  [named(c) for (c, linked) in clones(repos) if !linked && Store.from_store(joinpath(repos, c))]

"""
Fetch the new commits of each clone in `repos` that isn't a link, all at once.
It gives the name of each extension whose commits Ladder couldn't get. It runs
in a task, so it changes nothing that the window reads.
"""
fetch_all(repos) = begin
  tasks = [(named(c), Threads.@spawn fetched(joinpath(repos, c))) for (c, linked) in clones(repos) if !linked]
  String[name for (name, t) in tasks if !fetch(t)]
end

"""
Fetch the new commits of each clone in `repos`, as `fetch_all` does. When
Ladder got them all, the time of `stamp` becomes now: the time of the last look.
"""
look_on_github(repos, stamp) = begin
  failed = fetch_all(repos)
  isempty(failed) && try
    mkpath(dirname(stamp))
    touch(stamp)
  catch
  end
  failed
end

"""
Move each clone in `repos` up to the new commits that wait in it. It gives the
name of each extension that moved. Kip loads each one's new code the next
time that a program needs it.
"""
apply!(repos) = begin
  moved = String[]
  for (c, linked) in clones(repos)
    linked && continue
    dir = joinpath(repos, c)
    to = newer(dir)
    to === nothing && continue
    try
      LibGit2.with(repo -> LibGit2.reset!(repo, to, LibGit2.Consts.RESET_HARD), LibGit2.GitRepo(dir))
      push!(moved, named(c))
    catch
    end
  end
  moved
end

"Read the clones for new code that waits in them since the last run, like one that a crash didn't let Ladder move up"
look!(x::Extensions) = (x.looked = true; x.ready = waiting(x.repos); changed!(x))

"The time of the last look that reached GitHub, or 0 when there was none"
last_look(x::Extensions) = mtime(x.stamp)

"True when it's time for a look as Ladder opens: the time that the settings page sets has gone by since the last one"
due(x::Extensions) = isempty(blocked(x)) && auto(x) && time() - last_look(x) >= x.every

"Start to fetch the new commits of every extension. `tick!` takes the end of it."
check!(x::Extensions) = begin
  (isempty(blocked(x)) && x.task === nothing) || return x
  x.looked || look!(x)
  x.problem = ""
  repos, stamp = x.repos, x.stamp
  x.task = Threads.@spawn (failed=look_on_github(repos, stamp), moved=String[])
  changed!(x)
end

"""
As Ladder opens, when it's time for a look: start a task that fetches the new
commits of every extension, and moves each clone up to them while Ladder
hasn't started to load the extensions. It gives the task, or nothing when it's
not time, or no extension is a clone.
"""
opening!(x::Extensions) = begin
  (due(x) && x.task === nothing && any(c -> !last(c), clones(x.repos))) || return nothing
  x.problem = ""
  x.task = Threads.@spawn begin
    failed = look_on_github(x.repos, x.stamp)
    moved = @lock x.lock (x.loading ? String[] : apply!(x.repos))
    (failed=failed, moved=moved)
  end
  changed!(x)
  x.task
end

"""
Call this on the thread that loads the extensions, before it loads them: wait
for the `task` that `opening!` started, for `patience` seconds at most. A look
that ends after that moves no clone, so the code that Kip loads doesn't change
under it.
"""
opened!(x::Extensions, task; patience=PATIENCE) = begin
  task === nothing || timedwait(() -> istaskdone(task), patience)
  @lock x.lock x.loading = true
  x
end

"""
What the settings page says of a look: the extensions whose new code Ladder
couldn't get (`failed`), from GitHub or from the store, and those that come
from the store while this Mac isn't signed in to it. It's empty when there
are none.
"""
problem(failed, repos) = begin
  store = Set(named(c) for (c, linked) in clones(repos) if !linked && Store.from_store(joinpath(repos, c)))
  github, bought = filter(n -> !(n in store), failed), filter(in(store), failed)
  unsigned = signed_out(repos)
  join(filter(!isempty, [
    isempty(github) ? "" : "Ladder couldn't get the new code of $(listed(github)) from GitHub.",
    isempty(bought) ? "" : "Ladder couldn't get the new code of $(listed(bought)) from the store.",
    isempty(unsigned) ? "" : "Run Sign In To Store, and Ladder gets the new code of $(listed(unsigned)) from the store."]), " ")
end

"Take the end of a look: which extensions have new code now, which moved up to it, and which Ladder couldn't reach"
fetched!(x::Extensions) = begin
  got = try
    fetch(x.task)
  catch
    (failed=[named(c) for (c, linked) in clones(x.repos) if !linked], moved=String[])
  end
  x.task = nothing
  x.checked = true
  isempty(got.moved) || (x.moved = got.moved)
  look!(x)
  x.problem = problem(got.failed, x.repos)
  changed!(x)
end

"""
Take the end of a look, when it has ended. Each window calls this in each
frame. It gives the seconds until it wants the next call, which is `Inf` while
no look runs.
"""
tick!(x::Extensions) = begin
  isempty(blocked(x)) || return Inf
  # While a look runs, it reads the clones itself when it ends
  x.looked || x.task !== nothing || look!(x)
  x.task !== nothing && istaskdone(x.task) && fetched!(x)
  x.task === nothing ? Inf : POLL
end

"Wait until the look that's running has ended, and take its end. For a script or a test."
finish!(x::Extensions) = (x.task === nothing || (wait(x.task); fetched!(x)); x)

"""
What the toast about the extensions that moved up as Ladder opened says now,
when it changes: `title`, and `done`, which is true once Ladder has loaded
them. `loading` is true while Ladder loads the extensions. It's nothing when
the toast stays as it is.
"""
opening_news!(x::Extensions, loading::Bool) = begin
  (isempty(x.moved) || x.said === :updated) && return nothing
  if loading
    x.said === :updating && return nothing
    x.said = :updating
    (title="Updating $(listed(x.moved))…", done=false)
  else
    x.said = :updated
    (title="Updated $(listed(x.moved)).", done=true)
  end
end

"When the last look reached GitHub, as the settings page says it: on 6 December at 9:14 am"
looked_when(t) = begin
  day, month, hour, minute, half = split(Libc.strftime("%d %B %I %M %p", t))
  "on $(parse(Int, day)) $month at $(parse(Int, hour)):$minute $(lowercase(half))"
end

"One or two sentences on the extensions' new code, for the settings page"
says(x::Extensions) = begin
  no = blocked(x)
  isempty(no) || return no
  found = clones(x.repos)
  cloned = [named(c) for (c, linked) in found if !linked]
  links = [named(c) for (c, linked) in found if linked]
  left = isempty(links) ? "" :
    " Ladder leaves $(listed(links)) as $(length(links) == 1 ? "it is, since it's a link" : "they are, since each is a link") to a folder on this Mac."
  isempty(cloned) && return (isempty(links) ? "Ladder has no extensions from GitHub." : String(lstrip(left)))
  said = if x.task !== nothing
    "Ladder is looking for new code for $(listed(cloned))…"
  elseif !isempty(x.ready)
    "New code for $(listed(x.ready)) is ready." * (auto(x) ? " It loads the next time that Ladder opens." : "")
  elseif !isempty(x.problem)
    x.problem * (auto(x) ? " Ladder tries again the next time that it opens." : "")
  elseif x.checked
    (isempty(x.moved) ? "" : "Ladder loaded new code for $(listed(x.moved)) as it opened. ") *
      (length(cloned) == 1 ? "$(cloned[1]) has the newest code from GitHub." : "$(listed(cloned)) have the newest code from GitHub.")
  else
    t = last_look(x)
    t == 0 ? "Ladder hasn't looked for new code for $(listed(cloned)) yet." :
      "Ladder last looked for new code for $(listed(cloned)) $(looked_when(t))."
  end
  said * left
end

"""
What the button on the settings page does now: `:check` looks for new code,
and `:restart` closes Ladder and opens it again, with the new code. It's
`:none` when there's nothing to do.
"""
action(x::Extensions) = begin
  (isempty(blocked(x)) && x.task === nothing) || return :none
  any(c -> !last(c), clones(x.repos)) || return :none
  isempty(x.ready) ? :check : :restart
end

"What the button says for each `action`"
label(x::Extensions) = (a = action(x); a === :restart ? "Restart Ladder" : a === :check ? "Check now" : "")

"Do the `action`. After `:restart`, `x.again` is true: close every window, and `quit!` and `reopen!` do the rest."
act!(x::Extensions) = begin
  a = action(x)
  a === :check && check!(x)
  a === :restart && (x.again = true)
  x
end

"""
Call this when the last window has closed. When Ladder looks by itself, or
after you clicked Restart Ladder, each clone moves up to the new commits that
wait in it. It gives the name of each extension that moved.
"""
quit!(x::Extensions) = begin
  # A look as Ladder opened that hasn't ended moves no clone after this
  @lock x.lock x.loading = true
  x.task !== nothing && istaskdone(x.task) && fetched!(x)
  (isempty(blocked(x)) && (auto(x) || x.again)) || return String[]
  apply!(x.repos)
end

# Opens the app once the Ladder that asked has quit
const REOPEN = raw"""
pid="$1"; app="$2"; n=0
while kill -0 "$pid" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done
/usr/bin/open "$app"
"""

"""
After Restart Ladder, start a program that outlives Ladder and opens the app
again once Ladder has quit. Call it when the app's own `quit!` didn't start a
program that does that. It's true when it started the program.
"""
reopen!(x::Extensions) = begin
  (x.again && isempty(blocked(x))) || return false
  try
    Sys.isapple() || return Elsewhere.start_again!(x.app, getpid())
    run(pipeline(detach(`/bin/sh -c $REOPEN sh $(getpid()) $(x.app)`), stdin=devnull, stdout=devnull, stderr=devnull), wait=false)
    true
  catch
    false
  end
end
