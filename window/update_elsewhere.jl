# What update.jl asks of Windows and of Linux. A Mac has codesign, plutil and
# ditto, and its app is one file to the person. Here Ladder is a folder:
#
#     Ladder/bin/ladder.exe, Ladder/lib/…          on Windows
#     Ladder/bin/ladder, Ladder/install.sh, …      on Linux
#
# `Resources/release` in it says which version it is, and is there only in a copy
# that came from a release. bundle.jl writes it.
#
# latest.txt has a line for each of these systems, beside the Mac's own lines:
#
#     windows=Ladder-Windows-0.14.0.zip <its SHA-256> 10.0
#     linux=Ladder-Linux-0.14.0.tar.gz <its SHA-256> 2.35
#     linux-arm=Ladder-Linux-ARM-0.14.0.tar.gz <its SHA-256> 2.35
#
# The number at the end is the oldest Windows, or the oldest C library of Linux
# (glibc), that the version runs on. latest.sig beside it is the signature of
# latest.txt by Ladder's developer: see developer.jl. So a file whose sum is in
# latest.txt is the developer's too.
#
# The swap is the same as a Mac's: once Ladder has quit, the new folder and the
# old one change places. Windows doesn't rename a folder while a program in it
# runs, or leaves half of it behind, so there the swap waits until none does.

@use SHA: sha256
@use "../app/facts" => Facts
@use "./developer" => Developer

"What this system is called in latest.txt"
const SYSTEM = Sys.iswindows() ? "windows" : Sys.ARCH === :aarch64 ? "linux-arm" : "linux"
const SIGNATURE = "latest.sig"
"The certificate that a signature must lead to. A test puts its own here."
const ROOT = Ref(Developer.APPLE_ROOT)

"The file in the app at `app` that says it's a release, and of which version"
release_file(app) = joinpath(app, "Resources", "release")
"The version of the release that's at `app`, or nothing when the folder there isn't one"
release_version(app) = try
  tryparse(VersionNumber, strip(read(release_file(app), String)))
catch
  nothing
end

"The folder of the Ladder app that's running, and its version. The folder is an empty string when Ladder runs from its source."
running() = begin
  app = normpath(Sys.BINDIR, "..")
  app = String(rstrip(app, Sys.iswindows() ? ['\\', '/'] : ['/']))
  image = Base.JLOptions().image_file
  built = image != C_NULL && startswith(basename(unsafe_string(image)), Facts.PROGRAM * ".")
  built || return ("", v"0")
  (app, something(release_version(app), v"0"))
end

"The program to start in the app at `app`"
program(app) = joinpath(app, "bin", Facts.PROGRAM * (Sys.iswindows() ? ".exe" : ""))

const writes = Dict{String,Bool}()
"Can Ladder make and delete files in the folder `dir`? It makes one to find out, once."
writes_in(dir) = get!(writes, dir) do
  try
    rm(mktempdir(dir; prefix=".ladder-", cleanup=false))
    true
  catch
    false
  end
end

"The version of Windows, or of the C library on Linux. It's nothing when Ladder can't tell."
system_version() = try
  Sys.iswindows() ? Sys.windows_version() : tryparse(VersionNumber, unsafe_string(ccall(:gnu_get_libc_version, Cstring, ())))
catch
  nothing
end

"What the newest version needs, in words: Windows 10.0 or later"
needs_words(v::VersionNumber) = Sys.iswindows() ? "Windows $(v.major).$(v.minor) or later" : "a Linux with glibc $(v.major).$(v.minor) or later"

"The address of the file called `name` beside `feed`"
beside(feed, name) = feed[1:findlast('/', feed)] * name

"Get what's at `url` into `file`, and say whether it came"
get_file(url, file; seconds=nothing) = begin
  limit = seconds === nothing ? `--speed-limit 1000 --speed-time 60` : `--max-time $seconds`
  success(run(pipeline(ignorestatus(`curl -fsSL --proto =https,file --proto-redir =https --connect-timeout 20 --retry 2 $limit -o $file $url`), stdin=devnull, stdout=devnull, stderr=devnull)))
end

"""
Get latest.txt into `file`, and say whether it came. It throws words for the
person when it came and the developer whose number is `team` didn't sign it.
"""
get_feed(feed, file, team) = begin
  sig = file * ".sig"
  rm(sig, force=true)
  get_file(feed, file; seconds=30) || return false
  signed = get_file(beside(feed, SIGNATURE), sig; seconds=30) && Developer.signed(read(file), read(sig, String), team; root=ROOT[])
  rm(sig, force=true)
  signed || (rm(file, force=true); error("Ladder's developer didn't sign the news of a newer version, so Ladder left it alone."))
  true
end

"How many files are in the folder `dir`, and how many bytes they have"
weight(dir) = begin
  files, bytes = 0, 0
  for (root, _, names) in walkdir(dir), n in names
    s = lstat(joinpath(root, n))
    files += 1
    bytes += islink(s) ? 0 : filesize(s)
  end
  "$files $bytes"
end

"""
Get the release file at `url` and leave the app that's in it in `dir`, as
`staged`, with its version in the file `ready`. The app stays only if the file
has the sum that latest.txt names, and the app is that version. It throws
words for the person.
"""
get_release(url, sum, dir, version) = begin
  new = joinpath(dir, "new")
  foreach(f -> rm(joinpath(dir, f), recursive=true, force=true), ("new", "ready", "staged"))
  try
    mkpath(joinpath(new, "open"))
    file = joinpath(new, "app")
    get_file(url, file) || error("The download of Ladder $version stopped.")
    bytes2hex(open(sha256, file)) == sum || error("The file that came isn't the one that was released.")
    unpack(file, joinpath(new, "open")) || error("Ladder couldn't open the file of version $version.")
    inside = readdir(joinpath(new, "open"); join=true)
    (length(inside) == 1 && isfile(program(inside[1]))) || error("The file of version $version doesn't hold an app.")
    release_version(inside[1]) == version || error("The app that came isn't version $version.")
    mv(inside[1], joinpath(dir, "staged"))
    to_disk(joinpath(dir, "staged"))
    write(joinpath(dir, "ready"), "$version\n$(weight(joinpath(dir, "staged")))\n")
  finally
    try rm(new, recursive=true, force=true) catch end   # Windows keeps a file that a virus scanner reads
  end
  nothing
end

"Unpack a release into the folder `to`. Windows has a tar of its own, which reads a zip file too. Git's tar doesn't, so this names the one of Windows."
unpack(file, to) = begin
  tar = Sys.iswindows() ? joinpath(get(ENV, "SystemRoot", "C:\\Windows"), "System32", "tar.exe") : "tar"
  success(run(pipeline(ignorestatus(Cmd(`$tar -xf $file`; dir=to)), stdin=devnull, stdout=devnull, stderr=devnull)))
end

"""
Have the system write the files in the folder `dir` to the disk now. It keeps
them in memory for a while, and after a power cut in that time a file can have
its size and hold only zeros.
"""
to_disk(dir) = begin
  if Sys.iswindows()
    for (root, _, names) in walkdir(dir), n in names
      path = transcode(UInt16, "\\\\?\\" * abspath(root, n) * "\0")
      file = @ccall "kernel32".CreateFileW(path::Ptr{UInt16}, 0x40000000::UInt32, 7::UInt32, C_NULL::Ptr{Cvoid}, 3::UInt32, 0::UInt32, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
      file == Ptr{Cvoid}(-1) && continue
      @ccall gc_safe=true "kernel32".FlushFileBuffers(file::Ptr{Cvoid})::Cint
      @ccall "kernel32".CloseHandle(file::Ptr{Cvoid})::Cint
    end
  else
    folder = Base.Filesystem.open(dir, Base.Filesystem.JL_O_RDONLY)
    Sys.islinux() ? @ccall(gc_safe=true, syncfs(folder.handle::RawFD)::Cint) : @ccall(gc_safe=true, fsync(folder.handle::RawFD)::Cint)
    close(folder)
  end
  nothing
end

"Is the version that waits in `dir` whole? It can lose a file while it waits."
whole(dir) = begin
  said = split(read(joinpath(dir, "ready"), String), '\n'; keepempty=false)
  length(said) == 2 && said[2] == weight(joinpath(dir, "staged"))
end

# --- the swap -----------------------------------------------------------------------------

# Puts `staged` in the app's place once the Ladder that asked has quit. It leaves the app alone while
# another Ladder from the same folder is open. `again` opens the app at the end, whichever version is there then.
const INSTALL_LINUX = raw"""
pid="$1"; dir="$2"; app="$3"; again="$4"; program="$5"
new="$dir/staged"
finish() { [ -n "$again" ] && { cd "$HOME" || cd /; "$app/bin/$program" >/dev/null 2>&1 & }; exit "$1"; }
n=0
while kill -0 "$pid" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done
{ [ -d "$app" ] && [ -f "$dir/ready" ] && [ -f "$new/bin/$program" ]; } || finish 1   # not -x: no program may run from some home folders
for p in /proc/[0-9]*; do
  case "$(readlink "$p/exe" 2>/dev/null)" in "$app"/*) finish 1;; esac
done
rm -f "$dir/ready"
place="$(dirname "$app")"
beside="$place/.ladder-new-$$"
old="$place/.ladder-old-$$"
# A power cut in the middle of an earlier swap leaves these
rm -rf "$place"/.ladder-new-* "$place"/.ladder-old-*
# First onto the app's disk, which can be another one. Then the two swap places, so the app is never half there.
mv "$new" "$beside" || { rm -rf "$beside" "$new"; finish 1; }
mv "$app" "$old" || { rm -rf "$beside"; finish 1; }
mv "$beside" "$app" || { mv "$old" "$app"; rm -rf "$beside"; finish 1; }
# What the person keeps in Ladder's folder stays there
for f in "$old"/* "$old"/.[!.]*; do
  [ -e "$f" ] && [ ! -e "$app/${f##*/}" ] && mv "$f" "$app/"
done
rm -rf "$old"
# The entry in the desktop's list of apps can have changed
[ "$app" = "$HOME/.local/opt/$(basename "$app")" ] && [ -x "$app/install.sh" ] && "$app/install.sh" >/dev/null 2>&1
finish 0
"""

# The same for Windows. What it works on comes in the environment, where a path can have any letter. Nothing can write
# to a program that runs, so `>>` with nothing to add says whether one does. The script looks each second for a minute:
# that waits for the Ladder that quits, and leaves the app alone while another is open. `ping` is how a script without
# a window waits a second.
const INSTALL_WINDOWS = raw"""
@echo off
setlocal DisableDelayedExpansion
cd /d "%SystemRoot%"
set N=0
set HERE=
set "OLD=%LADDER_PLACE%\%LADDER_OLD%"
set "NEW=%LADDER_PLACE%\%LADDER_NEW%"
if not exist "%LADDER_UPDATE%\ready" goto fail
if not exist "%LADDER_UPDATE%\staged\bin\%LADDER_PROGRAM%" goto fail
:wait
2>nul (>>"%LADDER_APP%\bin\%LADDER_PROGRAM%" call ) || goto later
if exist "%LADDER_APP%\bin\julia.exe" 2>nul (>>"%LADDER_APP%\bin\julia.exe" call ) || goto later
if defined HERE goto turn
rem A power cut in the middle of an earlier swap leaves these
for /d %%d in ("%LADDER_PLACE%\.ladder-new-*" "%LADDER_PLACE%\.ladder-old-*") do rmdir /s /q "%%d" >nul 2>nul
rem First onto the app's drive, which can be another one. Then the two swap places, so the app is never half there.
move "%LADDER_UPDATE%\staged" "%NEW%" >nul 2>nul
if not errorlevel 1 goto here
robocopy "%LADDER_UPDATE%\staged" "%NEW%" /E /MT /R:5 /W:1 /NFL /NDL /NJH /NJS >nul 2>nul
if errorlevel 8 goto back
:here
set HERE=1
:turn
ren "%LADDER_APP%" "%LADDER_OLD%" >nul 2>nul
if errorlevel 1 goto later
ren "%NEW%" "%LADDER_NAME%" >nul 2>nul
if not errorlevel 1 goto done
rem Something still reads the new one, as a virus scanner does
ren "%OLD%" "%LADDER_NAME%" >nul 2>nul
:later
set /a N+=1
if %N% geq 60 goto back
ping -n 2 127.0.0.1 >nul
goto wait
:back
if exist "%LADDER_UPDATE%\staged" (
  rmdir /s /q "%NEW%" >nul 2>nul
) else (
  move "%NEW%" "%LADDER_UPDATE%\staged" >nul 2>nul
)
goto fail
:done
del /q "%LADDER_UPDATE%\ready" >nul 2>nul
rem What the person keeps in Ladder's folder stays there
for %%f in ("%OLD%\*") do if not exist "%LADDER_APP%\%%~nxf" move "%%f" "%LADDER_APP%\" >nul 2>nul
for /d %%f in ("%OLD%\*") do if not exist "%LADDER_APP%\%%~nxf" move "%%f" "%LADDER_APP%\" >nul 2>nul
rmdir /s /q "%OLD%" >nul 2>nul
rmdir /s /q "%LADDER_UPDATE%\staged" >nul 2>nul
if defined LADDER_AGAIN start "" "%LADDER_APP%\bin\%LADDER_PROGRAM%"
exit 0
:fail
if defined LADDER_AGAIN start "" "%LADDER_APP%\bin\%LADDER_PROGRAM%"
exit 1
"""

"""
Start the program that puts the version in `dir` in the place of the app at
`app` once the process `pid` has ended. It gives a function that waits for that
program and says whether it did it, for a test.
"""
start_swap!(app, dir, pid, again::Bool) = begin
  if Sys.iswindows()
    script = joinpath(dir, "swap.cmd")
    write(script, replace(strip(INSTALL_WINDOWS), "\n" => "\r\n") * "\r\n")
    hidden("\"$script\"",
           "LADDER_UPDATE" => dir, "LADDER_APP" => app, "LADDER_PLACE" => dirname(app), "LADDER_NAME" => basename(app),
           "LADDER_OLD" => ".ladder-old-$pid", "LADDER_NEW" => ".ladder-new-$pid", "LADDER_PROGRAM" => basename(program(app)), "LADDER_AGAIN" => again ? "1" : nothing)
  else
    p = run(pipeline(detach(`/bin/sh -c $INSTALL_LINUX sh $pid $dir $app $(again ? "again" : "") $(Facts.PROGRAM)`), stdin=devnull, stdout=devnull, stderr=devnull), wait=false)
    () -> success(p)
  end
end

"Open the app at `app` once the process `pid` has ended"
start_again!(app, pid) = begin
  if Sys.iswindows()
    # Windows lets a program open twice, so the wait is only for this one to put its files away
    words = "ping -n 3 127.0.0.1 >nul & start \"\" \"%LADDER_APP%\""
    hidden(words, "LADDER_APP" => program(app))
  else
    script = raw"""
      pid="$1"; n=0
      while kill -0 "$pid" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done
      cd "$HOME" || cd /
      exec "$2"
      """
    run(pipeline(detach(`/bin/sh -c $script sh $pid $(program(app))`), stdin=devnull, stdout=devnull, stderr=devnull), wait=false)
  end
  true
end

"""
Have cmd.exe do `words` on Windows, with no window, and go on when Ladder has
ended. Julia's own `run` ends each program that it started with Ladder, unless
it's detached, and then Windows opens a window for each thing that it runs.
"""
hidden(words::String, settings...) = begin
  root = get(ENV, "SystemRoot", "C:\\Windows")
  # With /s, cmd.exe takes off the quotes around the whole and nothing else, so a path in it can have an & or a bracket
  line = transcode(UInt16, "\"$root\\System32\\cmd.exe\" /d /s /c \"$words\"\0")
  startup = zeros(UInt8, 104)            # STARTUPINFOW: how long it is, and nothing else
  startup[1] = 104
  found = zeros(UInt8, 24)               # PROCESS_INFORMATION: two handles and two numbers
  folder = transcode(UInt16, root * "\0")
  # 0x08000000 is CREATE_NO_WINDOW. The new program takes Ladder's environment, with the settings in it.
  ok = withenv(settings...) do
    ccall((:CreateProcessW, "kernel32"), stdcall, Cint,
          (Ptr{Cvoid}, Ptr{UInt16}, Ptr{Cvoid}, Ptr{Cvoid}, Cint, UInt32, Ptr{Cvoid}, Ptr{UInt16}, Ptr{UInt8}, Ptr{UInt8}),
          C_NULL, line, C_NULL, C_NULL, 0, 0x08000000, C_NULL, folder, startup, found)
  end
  ok == 0 && error("Windows didn't start cmd.exe: error $(Base.Libc.GetLastError())")
  process, thread = reinterpret(Ptr{Cvoid}, found[1:16])
  ccall((:CloseHandle, "kernel32"), stdcall, Cint, (Ptr{Cvoid},), thread)
  () -> begin
    code = Ref(UInt32(1))
    @ccall gc_safe=true "kernel32".WaitForSingleObject(process::Ptr{Cvoid}, 120_000::UInt32)::UInt32
    ccall((:GetExitCodeProcess, "kernel32"), stdcall, Cint, (Ptr{Cvoid}, Ref{UInt32}), process, code)
    ccall((:CloseHandle, "kernel32"), stdcall, Cint, (Ptr{Cvoid},), process)
    code[] == 0
  end
end
