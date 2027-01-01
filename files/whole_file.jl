# Writing a file that a person needs whole. Julia's own `write` empties the file
# first. When the disk is full, it then says nothing, and gives a number that's
# too small. These stop with a `DiskFull`, and the file is as it was.
#
#     write_whole("notes.md", "# Notes\n")     # the file stays where it is, with what the disk keeps beside it
#     write_beside("plan.pdf", bytes)          # a new file takes the place of the old one in one step

using Random: RandomDevice

export write_whole, write_beside, DiskFull

"There's no room on the disk for the file at `path`"
struct DiskFull <: Exception
  path::String
end
Base.showerror(io::IO, e::DiskFull) = print(io, "There's no room left on the disk for $(basename(e.path))")

bytes_of(x::AbstractString) = codeunits(x)
bytes_of(x::AbstractVector{UInt8}) = x

# A full disk, by each system's own number, and a person who has used all of their part of it
const NO_ROOM = (28, Sys.isapple() ? 69 : Sys.islinux() ? 122 : 28)
no_room(e) = e isa SystemError && e.errnum in NO_ROOM || e isa Base.IOError && (e.code == Base.UV_ENOSPC || -e.code in NO_ROOM)

"Do `f`, which gives how many bytes it wrote, and stop with a `DiskFull` when `n` of them weren't for the file at `path`"
all_of(f, path, n) = begin
  wrote = try f() catch e; no_room(e) ? throw(DiskFull(path)) : rethrow() end
  wrote == n || throw(DiskFull(path))
  n
end

"Have the system put what was written to `io` on the disk now, so that it's there after a power cut"
settle(io::IOStream) = begin
  flush(io)
  if Sys.iswindows()
    @ccall gc_safe=true "kernel32".FlushFileBuffers(Libc._get_osfhandle(RawFD(fd(io)))::Ptr{Cvoid})::Cint
  else
    n = fd(io)
    @ccall gc_safe=true fsync(n::Cint)::Cint
  end
  nothing
end

"A name for a file that stands beside the one at `path` for a moment"
beside(path) = joinpath(dirname(path), ".$(basename(path)).$(getpid()).$(string(rand(RandomDevice(), UInt32); base=16)).part")

"Write `x` as a file that stands beside the one at `path`, and give its path. None of it stays when it isn't all there."
part_of(path, x) = begin
  part = beside(path)
  try
    all_of(path, sizeof(x)) do
      open(io -> (n = write(io, x); settle(io); n), part, "w")
    end
  catch
    rm(part; force=true)
    rethrow()
  end
  part
end

"Has the disk of the file at `path` room for `n` bytes more, and a good deal over? A disk that can't say has."
roomy(path, n) = try diskstat(dirname(path)).available > n + 20_000_000 catch; true end

"""
Write `text`, or bytes, over all that the file at `path` holds. On Windows, a file
that's opened to be written anew loses what the disk keeps beside it, such as
the address of a page from the web. So there the new text goes over the old.
"""
write_whole(path::AbstractString, text) = begin
  path, x = abspath(path), bytes_of(text)
  there = isfile(path)
  # The file is emptied before it's written, so on a disk that's nearly full a file beside it finds out first
  if there && !roomy(path, sizeof(x))
    try rm(part_of(path, x)) catch e; e isa DiskFull && rethrow() end
  end
  all_of(path, sizeof(x)) do
    Sys.iswindows() && there ? open(io -> (n = write(io, x); truncate(io, position(io)); n), path, "r+") : open(io -> write(io, x), path, "w")
  end
end

"Write `text`, or bytes, as the file at `path` in one step, so that nobody meets half a file. Its folder is made when it isn't there."
write_beside(path::AbstractString, text) = begin
  path = abspath(path)
  mkpath(dirname(path))
  part = part_of(path, bytes_of(text))
  try
    mv(part, path; force=true)
  catch
    rm(part; force=true)
    rethrow()
  end
  path
end
