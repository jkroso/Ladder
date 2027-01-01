# The sounds of a Linux desktop: the files of its sound themes, and what plays
# one. A sound theme has a file for each thing that can happen, like bell.oga
# and message-new-instant.oga, in the folder of its name.
#
#     folders()          # the folders that sounds are in, the person's own first
#     play!(path)        # play the file at `path`, or the sound of a new message for ""
#     bell!()            # play the theme's bell
#
# The desktop's own library for this, libcanberra, plays them, or a program of
# its sound server. With neither, they're silent.

using Libdl

# The theme's names of the sound of a new message, and of a bell
const MESSAGE, BELL = "message-new-instant", "bell-terminal"
"The kinds of file that a sound can be"
const TYPES = (".oga", ".ogg", ".wav")

const canberra, context = Ref(C_NULL), Ref(C_NULL)
const guard = ReentrantLock()
__init__() = (canberra[] = context[] = C_NULL; nothing)

"The folders that sounds are in: the person's own, then each theme's"
folders() = begin
  home = startswith(get(ENV, "XDG_DATA_HOME", ""), '/') ? ENV["XDG_DATA_HOME"] : joinpath(homedir(), ".local", "share")
  shared = filter(startswith('/'), split(get(ENV, "XDG_DATA_DIRS", "/usr/local/share:/usr/share"), ':'))
  out = [joinpath(home, "sounds")]
  for base in [home; shared]
    dir = joinpath(base, "sounds")
    isdir(dir) || continue
    # Every theme has what it lacks from the one called freedesktop, so that one is last
    themes = sort!(filter!(t -> isdir(joinpath(dir, t, "stereo")), readdir(dir)), by=t -> (t == "freedesktop", t))
    append!(out, [joinpath(dir, t, "stereo") for t in themes])
  end
  out
end

"The file of the theme's sound called `name`, or \"\" when there's none"
file(name) = begin
  for dir in folders(), ending in TYPES
    path = joinpath(dir, name * ending)
    isfile(path) && return path
  end
  ""
end

"Ask libcanberra to play the file at `path`. It's false when this computer hasn't got it, or it can't."
by_library(path) = lock(guard) do
  if canberra[] == C_NULL
    lib = Libdl.dlopen("libcanberra.so.0"; throw_error=false)
    lib === nothing && return false
    c = Ref{Ptr{Cvoid}}(C_NULL)
    (@ccall $(Libdl.dlsym(lib, :ca_context_create))(c::Ref{Ptr{Cvoid}})::Cint) == 0 || return false
    canberra[], context[] = lib, c[]
  end
  (@ccall gc_safe=true $(Libdl.dlsym(canberra[], :ca_context_play))(context[]::Ptr{Cvoid}, 1::UInt32; "media.filename"::Cstring, path::Cstring,
    "application.name"::Cstring, "Ladder"::Cstring, C_NULL::Ptr{Cvoid})::Cint) == 0
end

"Play the file at `path` with a program of the desktop's sound server"
by_program(path) = begin
  for name in ("pw-play", "paplay")
    program = Sys.which(name)
    program === nothing && continue
    run(pipeline(`$program $path`, stdin=devnull, stdout=devnull, stderr=devnull); wait=false)
    return true
  end
  false
end

"Play the sound in the file at `path`, or the sound of a new message when it's \"\" or gone. It isn't for the window's thread."
play!(path="") = begin
  isfile(path) || (path = file(MESSAGE))
  isempty(path) || try by_library(path) || by_program(path) catch end
  nothing
end

"Play the theme's bell, when it has one. It isn't for the window's thread."
bell!() = (path = file(BELL); isempty(path) && (path = file("bell")); isempty(path) || play!(path); nothing)
