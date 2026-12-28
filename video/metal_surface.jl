# One offscreen Skia context per video export. The bridge is built against
# the same Skia as the Julia canvas calls. No native handles live in the image.
@use Libdl
@use Skia
@use "github.com/jkroso/UI.jl/Interface/objc" with_pool

const LIBRARY = "libladder_skia_metal.dylib"
const SKIA_VERSION = v"0.40.1+0"

function library()
  Sys.isapple() || return nothing
  # The app builder already checked the version. A relocated image may no
  # longer have the Julia package metadata used to do that check.
  if Base.in_sysimage(Base.PkgId(Skia))
    return normpath(Sys.BINDIR, "../MacOS", LIBRARY)
  end
  Base.pkgversion(Skia.Skia_jll) == SKIA_VERSION || return nothing
  normpath(@__DIR__, "../build/skia-metal", LIBRARY)
end

struct Surface
  handle::Ptr{Cvoid}
  canvas::Ptr{Skia.sk_canvas_t}
  read::Ptr{Cvoid}
end

# Only failure to set up the device allows a fallback. Replaying a frame
# after drawing has begun could run the page's code and callbacks twice.
function with_surface(f, raster, w, h, backend; path=library())
  backend in (:auto,:cpu,:metal) || throw(ArgumentError("Use backend=:auto, :cpu or :metal"))
  backend == :cpu && return raster(f,w,h)
  fallback() = backend == :auto ? raster(f,w,h) :
    error("Metal export needs a Metal device and the matching Skia bridge. Run julia --project=. video/build_metal.jl on macOS.")
  path === nothing && return fallback()
  lib = Libdl.dlopen_e(path)
  lib == C_NULL && return fallback()
  try
    symbols = (:ladder_metal_create, :ladder_metal_canvas, :ladder_metal_read, :ladder_metal_destroy)
    functions = map(name -> Libdl.dlsym_e(lib, name), symbols)
    C_NULL in functions && return fallback()
    create, canvas, read, destroy = functions
    handle = ccall(create, Ptr{Cvoid}, (Cint,Cint), w,h)
    handle == C_NULL && return fallback()
    try
      ctx = ccall(canvas, Ptr{Skia.sk_canvas_t}, (Ptr{Cvoid},), handle)
      f(Surface(handle,ctx,read))
    finally
      ccall(destroy, Cvoid, (Ptr{Cvoid},), handle)
    end
  finally
    Libdl.dlclose(lib)
  end
end

function draw!(paint, surface::Surface, bytes::Vector{UInt8})
  with_pool() do
    paint(surface.canvas)
    read = surface.read
    ccall(read, Bool, (Ptr{Cvoid},Ptr{UInt8},Csize_t), surface.handle,bytes,length(bytes)) ||
      error("Skia couldn't read the video frame from Metal")
  end
  bytes
end

# Return false only during setup, before any frames have been drawn.
function write_movie(draw, output, w, h, fps, count, grain, told, required; path=library())
  unavailable(reason) = required ? error("AVFoundation export failed: $reason") : false
  rebuild = "Build the Metal bridge with julia --project=. video/build_metal.jl on macOS."
  path === nothing && return unavailable(rebuild)
  lib = Libdl.dlopen_e(path)
  lib == C_NULL && return unavailable(rebuild)
  try
    names = (:ladder_movie_create, :ladder_movie_canvas, :ladder_movie_append,
             :ladder_movie_finish, :ladder_movie_destroy)
    functions = map(name -> Libdl.dlsym_e(lib,name), names)
    C_NULL in functions && return unavailable(rebuild)
    create, canvas, append_frame, finish, destroy = functions
    # Preserve fractional frame rates and give the movie clock enough
    # precision for other tracks even when the frame rate is very low.
    rate = rationalize(Int, Float64(fps), tol=1e-8)
    rate > 0 || return unavailable("unsupported frame rate $fps")
    factor = cld(6000, numerator(rate))
    scale, step = numerator(rate) * factor, denominator(rate) * factor
    0 < scale <= typemax(Cint) && 0 < step <= typemax(Cint) ||
      return unavailable("unsupported frame rate $fps")
    message = zeros(UInt8,1024)
    reason() = GC.@preserve message unsafe_string(pointer(message))
    mktempdir(dirname(abspath(output))) do dir
      movie = joinpath(dir,basename(output))
      handle = ccall(create, Ptr{Cvoid}, (Cstring,Cint,Cint,Cint,Cint,Bool,Ptr{UInt8}),
                     movie,w,h,scale,step,grain,message)
      handle == C_NULL && return unavailable(reason())
      try
        for i in 0:count-1
          with_pool() do
            ctx = ccall(canvas, Ptr{Skia.sk_canvas_t}, (Ptr{Cvoid},Ptr{UInt8}), handle,message)
            ctx == C_NULL && error(reason())
            draw(ctx,i)
            ccall(append_frame, Bool, (Ptr{Cvoid},Ptr{UInt8}), handle,message) || error(reason())
          end
          told === nothing || told((i+1)/count)
        end
        ccall(finish, Bool, (Ptr{Cvoid},Ptr{UInt8}), handle,message) || error(reason())
      finally
        ccall(destroy, Cvoid, (Ptr{Cvoid},), handle)
      end
      Base.Filesystem.rename(movie,abspath(output))
      true
    end
  finally
    Libdl.dlclose(lib)
  end
end
