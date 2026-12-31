# Hears of the changes in a folder at any depth, for folders.jl.
#
#     w = watch_deep("/home/sam")     # a watcher, or an error when the system won't watch
#     also!(w, "/home/sam/Code")      # on Linux, hear of what's right in this folder too
#     first(wait(w))                  # "Code/main.jl", the path of what changed from the folder's own
#     close(w)                        # who waits gets an error
#
# macOS and Windows tell of changes at every depth of a folder. Linux tells
# only of what's right in a folder that it was asked about, so there Ladder asks
# about each folder that it reads. All of those share one of Linux's handles.

@use FileWatching

"What stands between two names in a path: / on a Mac and on Linux, and \\ on Windows"
const BETWEEN = Base.Filesystem.path_separator

"What the path of each thing in the folder `root` starts with. The top of a disk, / or C:\\, ends with it already."
inside(root::AbstractString) = endswith(root, BETWEEN) ? String(root) : root * BETWEEN

"True when `child` is strictly inside the directory `parent`"
is_under(child::AbstractString, parent::AbstractString) = child != parent && startswith(child, inside(parent))

"libuv's flag that asks to hear of changes at every depth of a folder"
const UV_FS_EVENT_RECURSIVE = Cint(4)

"""
A watcher of the folder at `root` that hears of changes at any depth. Julia's
`FolderMonitor` only hears of the things in the folder itself, so its watch
starts again with libuv's flag for every depth. On a Mac, libuv asks
FSEvents, and a change's name is its path from `root`. On Linux it's a `Watches`.
"""
watch_deep(root::AbstractString) = begin
  Sys.islinux() && return Watches(root)
  cb = @cfunction(FileWatching.uv_fseventscb_folder, Cvoid, (Ptr{Cvoid}, Ptr{Int8}, Int32, Int32))
  Sys.iswindows() && return started_deep(root, cb)
  m = FileWatching.FolderMonitor(root)
  Base.iolock_begin()
  err = try
    ccall(:uv_fs_event_stop, Cint, (Ptr{Cvoid},), m.handle)
    ccall(:uv_fs_event_start, Cint, (Ptr{Cvoid}, Ptr{Cvoid}, Cstring, Cint), m.handle, cb, root, UV_FS_EVENT_RECURSIVE)
  finally
    Base.iolock_end()
  end
  err == 0 || (close(m); error("libuv couldn't watch $root at every depth: error $err"))
  m
end

# --- Windows ---

"What a field of Julia's `FolderMonitor` starts with: nothing heard, and nobody who waits"
empty_of(::Type{T}) where T = T <: Channel ? T(Inf) : T()

# A `FolderMonitor` for libuv's `handle`, which hasn't started. Julia's own way to make one starts it too.
@eval unstarted(handle::Ptr{Cvoid}) =
  $(Expr(:new, :(FileWatching.FolderMonitor), :handle,
         (:(empty_of(fieldtype(FileWatching.FolderMonitor, $i))) for i in 2:fieldcount(FileWatching.FolderMonitor))...))

"""
A `FolderMonitor` whose first start is for every depth. On Windows a watch
can't stop and start again: Windows answers the first start later, in the same
place in memory as the second, so a watch that closes soon after never ends,
and Windows can write in memory that Julia has given to something else.
"""
started_deep(root::AbstractString, cb::Ptr{Cvoid}) = begin
  handle = Libc.malloc(FileWatching._sizeof_uv_fs_event)
  m = unstarted(handle)
  Base.associate_julia_struct(handle, m)
  Base.iolock_begin()
  err = ccall(:uv_fs_event_init, Cint, (Ptr{Cvoid}, Ptr{Cvoid}), Base.eventloop(), handle)
  if err != 0
    Base.iolock_end()
    Base.disassociate_julia_struct(handle)
    Libc.free(handle)
    error("libuv gave no watch for $root: error $err")
  end
  finalizer(FileWatching.uvfinalize, m)
  err = ccall(:uv_fs_event_start, Cint, (Ptr{Cvoid}, Ptr{Cvoid}, Cstring, Cint), handle, cb, root, UV_FS_EVENT_RECURSIVE)
  Base.iolock_end()
  err == 0 || (close(m); error("libuv couldn't watch $root at every depth: error $err"))
  m
end

# --- every system ---

"Hear of what's right in the folder `dir` too. Only Linux has to be asked."
also!(watcher, dir::AbstractString) = nothing

# --- Linux ---

"The changes to hear of: what's written, made, moved or gone, and the times and the rights of files. A folder only, and nothing of files that are gone but still open."
const HEARD = 0x05000000 | 0x0002 | 0x0004 | 0x0040 | 0x0080 | 0x0100 | 0x0200 | 0x0400
const MOVED_AWAY = 0x0040
const WATCH_OVER = 0x8000
const A_FOLDER = 0x40000000

"The folders that Linux tells Ladder of, for one folder and what's in it"
mutable struct Watches
  root::String
  fd::Cint
  ready::FileWatching.FDWatcher
  folders::Dict{Cint,String}      # the path of each folder, by Linux's number for its watch
  told::Vector{String}            # the changes that `wait` hasn't given yet, by their paths from `root`
  most::Int                       # the most folders to ask about
  lock::ReentrantLock
end

Watches(root::AbstractString) = begin
  fd = @ccall inotify_init1((0o4000 | 0o2000000)::Cint)::Cint     # its reads never wait, and no program that Ladder starts gets it
  fd < 0 && error("Linux gave no watch for $root: $(Libc.strerror())")
  w = Watches(root, fd, FileWatching.FDWatcher(RawFD(fd), true, false), Dict{Cint,String}(), String[], most_watches(), ReentrantLock())
  if !also!(w, root)
    why = Libc.strerror()
    close(w)
    error("Linux can't watch $root: $why")
  end
  w
end

"""
The most folders that Ladder asks Linux about for one folder: half of what
Linux gives a person's programs in all, so that other programs have the rest.
"""
most_watches() = begin
  all = try parse(Int, readline("/proc/sys/fs/inotify/max_user_watches")) catch; 8192 end
  clamp(all ÷ 2, 1, 50_000)
end

"Hear of what's right in the folder `dir` too, and say whether Linux agreed. Past the most that Ladder asks for, a folder keeps the time that it had when it was read."
also!(w::Watches, dir::AbstractString) = @lock w.lock begin
  (w.fd < 0 || length(w.folders) >= w.most) && return false
  n = @ccall inotify_add_watch(w.fd::Cint, dir::Cstring, HEARD::UInt32)::Cint
  n < 0 && return false
  w.folders[n] = String(dir)
  true
end

"Wait for a change, and give the path of what changed from the folder's own, with nothing after it, as `FolderMonitor` does"
Base.wait(w::Watches) = begin
  while true
    name = @lock w.lock isempty(w.told) ? nothing : popfirst!(w.told)
    name === nothing || return name => nothing
    wait(w.ready)
    hear!(w)
  end
end

"Read what Linux has to tell"
hear!(w::Watches) = @lock w.lock begin
  w.fd < 0 && throw(EOFError())
  room = zeros(UInt8, 64 * 1024)
  n = @ccall read(w.fd::Cint, room::Ptr{UInt8}, sizeof(room)::Csize_t)::Cssize_t
  at = 0
  while at + 16 <= n
    # A change is its folder's number, what happened, a number that pairs two halves of a move, and the length of the name that follows
    id, what, _, len = reinterpret(UInt32, room[at+1:at+16])
    name = String(first(split(String(room[at+17:at+16+len]), '\0')))
    at += 16 + len
    folder = get(w.folders, id % Cint, nothing)
    folder === nothing && continue     # a watch that's over, or Linux had too much to tell
    what & WATCH_OVER != 0 && (delete!(w.folders, id % Cint); continue)
    path = isempty(name) ? folder : joinpath(folder, name)
    # A folder that moved keeps its watches, which now have the wrong paths. The place that it went to is read as a new folder.
    what & MOVED_AWAY != 0 && what & A_FOLDER != 0 && leave_under!(w, path)
    (path == w.root ? "" : path[ncodeunits(inside(w.root))+1:end]) |> rel -> (isempty(w.told) || w.told[end] != rel) && push!(w.told, rel)
  end
end

"Stop hearing of the folder at `path`, and of each folder in it"
leave_under!(w::Watches, path) =
  for (n, dir) in collect(w.folders)
    dir == path || is_under(dir, path) || continue
    @ccall inotify_rm_watch(w.fd::Cint, n::Cint)::Cint
    delete!(w.folders, n)
  end

Base.close(w::Watches) = @lock w.lock begin
  w.fd < 0 && return nothing
  close(w.ready)
  @ccall close(w.fd::Cint)::Cint
  w.fd = -1
  empty!(w.folders)
  nothing
end
