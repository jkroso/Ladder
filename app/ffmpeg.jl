# FFmpeg's libraries for the Windows and Linux apps, which play sound and video
# with them. A Mac plays both itself, so its app has none of this. They're of
# the package FFMPEG_nogpl_jll, which has no part that's under the GPL.
#
# build.jl puts them in one folder of the app, share/ffmpeg, where
# Interface/media_libs.jl of UI.jl looks for them. They aren't in the app's
# image, so an app that never plays anything never loads them. To have a Ladder
# that runs from its source use such a folder, run this and then set the
# variable UI_FFMPEG to the folder that it says:
#
#     julia --project=. app/ffmpeg.jl
#
# The programs `ffmpeg` and `ffprobe` are in it too. The video editor runs them
# to write a video, and to find out what's in a file, when the person has none.

@use "./facts" caches_dir

# The libraries that media_libs.jl opens. The programs need `avdevice` too.
const WANTED = r"^(lib)?(avutil|swresample|swscale|avcodec|avformat|avfilter)([-.]|\.so\.)\d+(\.dll)?$"
const PROGRAMS = Sys.iswindows() ? ("ffmpeg.exe", "ffprobe.exe") : ("ffmpeg", "ffprobe")

"The folders of the package and of every package that it needs: the one with its programs, and those with libraries. Then the package's version. It gets the package in a project of its own, so Ladder's has nothing new."
package_folders() = begin
  dir = mktempdir()
  # Kip reads a line that starts with `using` in a string too, and gives Ladder's project that package. So none does here.
  code = """
    using Pkg; Pkg.add("FFMPEG_nogpl_jll"; io=devnull); using FFMPEG_nogpl_jll
    println(pkgversion(FFMPEG_nogpl_jll))
    println(dirname(FFMPEG_nogpl_jll.ffmpeg_path))
    foreach(println, unique([FFMPEG_nogpl_jll.LIBPATH_list; FFMPEG_nogpl_jll.PATH_list]))
    """
  # Julia's own places are in the list as well. What's in them is in the app already.
  version, lines... = readlines(`$(Base.julia_cmd()) --startup-file=no --project=$dir -e $code`)
  own = realpath(dirname(Sys.BINDIR))
  first(lines), filter(d -> isdir(d) && !startswith(realpath(d), own), lines), version
end

"The names of the libraries that the program or library `file` can't start without"
needs(file) = Sys.iswindows() ? imports(read(file)) : readlines(`patchelf --print-needed $file`)

"The names of the libraries that a Windows program or library calls, from its bytes `b`"
imports(b::Vector{UInt8}) = begin
  at(T, i) = ltoh(only(reinterpret(T, b[i+1:i+sizeof(T)])))
  start = Int(at(UInt32, 0x3c))
  options = start + 24
  tables = options + (at(UInt16, options) == 0x020b ? 112 : 96)
  sections = options + Int(at(UInt16, start + 20))
  # A place in the file, for a place in the memory of a program that runs
  place(p) = begin
    for s in sections .+ 40 .* (0:Int(at(UInt16, start + 6))-1)
      from, long, in_file = Int(at(UInt32, s + 12)), Int(at(UInt32, s + 16)), Int(at(UInt32, s + 20))
      from <= p < from + long && return p - from + in_file
    end
    error("This isn't a Windows library")
  end
  names, i = String[], Int(at(UInt32, tables + 8))
  i == 0 && return names
  i = place(i)
  while (name = Int(at(UInt32, i + 12))) != 0
    from = place(name) + 1
    push!(names, String(b[from:findnext(==(0x00), b, from)-1]))
    i += 20
  end
  names
end

"""
Put the libraries, all that they need and the programs in `to`, which is a new
folder, and the licence of each in `licences`. It leaves out what the system or
Julia brings.
"""
gather(to, licences) = begin
  programs, folders, version = package_folders()
  name(n) = Sys.iswindows() ? lowercase(n) : n
  found = Dict(name(n) => joinpath(d, n) for d in reverse(folders) for n in readdir(d))
  left = [[joinpath(programs, n) for n in PROGRAMS]; [p for (n, p) in found if occursin(WANTED, n)]]
  length(left) == 8 || error("FFMPEG_nogpl_jll hasn't got the libraries that UI.jl opens, but ", join(basename.(left), ", "))
  mkpath(to)
  mkpath(licences)
  write(joinpath(licences, "SOURCE.txt"), """
    The files in this app's ffmpeg folder are FFmpeg and the libraries that it uses. Nothing in their code is changed.
    Ladder loads them as separate files, so you can put your own build of FFmpeg in their place.
    They come from the package FFMPEG_nogpl_jll $version. Its source code and how it's built are at
    https://github.com/JuliaPackaging/Yggdrasil/tree/master/F/FFMPEG and https://ffmpeg.org
    The other files here have the licence of each.
    """)
  while !isempty(left)
    from = pop!(left)
    copy = joinpath(to, basename(from))
    isfile(copy) && continue
    write(copy, read(from))   # cp would make it a file that only reads, as Julia's own copy is, and some shared disks don't let that change
    chmod(copy, 0o755)
    append!(left, [found[name(n)] for n in needs(copy) if haskey(found, name(n))])
    Sys.islinux() && pack!(copy)
    keep_licence(dirname(dirname(from)), licences)
  end
  to
end

"""
Have a Linux library or program look for the others beside it, and then where
the app has Julia's own. What only a debugger reads goes, which is a tenth of
it all. `strip` warns when it breaks a file whose parts `patchelf` has moved
before, as the package's programs for Intel are: they don't start after it. So
a file that it says anything about stays as it was.
"""
pack!(file) = begin
  if Sys.which("strip") !== nothing
    less, said = file * ".less", IOBuffer()
    ok = success(pipeline(`strip --strip-unneeded -o $less $file`, stdout=said, stderr=said))
    ok && position(said) == 0 && filesize(less) < filesize(file) && write(file, read(less))
    rm(less, force=true)
  end
  run(`patchelf --set-rpath $("\$ORIGIN:\$ORIGIN/../../lib/julia") $file`)
end

"Copy the licences of the package whose files are in `dir`"
keep_licence(dir, licences) = begin
  from = joinpath(dir, "share", "licenses")
  isdir(from) || return
  for n in readdir(from)
    cp(joinpath(from, n), joinpath(licences, n); force=true)
  end
end

"What goes into the app, each as its place there and the file or folder"
app_files() = begin
  dir = mktempdir()
  gather(joinpath(dir, "ffmpeg"), joinpath(dir, "licences"))
  ENV["APP_FFMPEG"] = joinpath(dir, "ffmpeg")   # for the Julia that makes the image: see check_media.jl
  [joinpath("share", "ffmpeg") => joinpath(dir, "ffmpeg"), joinpath("share", "licenses", "ffmpeg") => joinpath(dir, "licences")]
end

if abspath(PROGRAM_FILE) == @__FILE__()
  dir = isempty(ARGS) ? joinpath(caches_dir(), "ffmpeg") : abspath(ARGS[1])
  rm(dir; recursive=true, force=true)
  gather(joinpath(dir, "ffmpeg"), joinpath(dir, "licences"))
  for f in readdir(joinpath(dir, "ffmpeg"), join=true)
    println(lpad(round(filesize(f) / 1e6, digits=1), 6), " MB  ", basename(f))
  end
  println("FFmpeg is in ", joinpath(dir, "ffmpeg"), ": ", round(sum(filesize, readdir(joinpath(dir, "ffmpeg"), join=true)) / 1e6, digits=1), " MB")
end
