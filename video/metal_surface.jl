# Shared offscreen Skia Metal context for video export. The bridge is built
# against the same Skia as the Julia canvas calls. Native handles are cached
# at runtime and cleared in __init__() so none live in precompiled images.
@use Libdl
@use Skia
@use "github.com/jkroso/UI.jl/Interface/objc" with_pool
@use "github.com/jkroso/MiniFB.jl/skia" metal_device metal_queue
@use "github.com/jkroso/MiniFB.jl/metal_bridge" OWN_SKIA

export active_context, active_canvas, wrap_texture

const LIBRARY = "libladder_skia_metal.dylib"
const SKIA_VERSION = v"0.40.1+0"
const CACHE = normpath(@__DIR__, "../build/skia-metal")

struct Symbols
  context::Ptr{Cvoid}
  surface_create::Ptr{Cvoid}
  surface_context::Ptr{Cvoid}
  surface_canvas::Ptr{Cvoid}
  surface_read::Ptr{Cvoid}
  surface_destroy::Ptr{Cvoid}
  wrap_texture::Ptr{Cvoid}
  movie_create::Ptr{Cvoid}
  movie_context::Ptr{Cvoid}
  movie_canvas::Ptr{Cvoid}
  movie_append::Ptr{Cvoid}
  movie_finish::Ptr{Cvoid}
  movie_destroy::Ptr{Cvoid}
end

const SYMBOL_NAMES = (
  :ladder_metal_context,
  :ladder_metal_create,
  :ladder_metal_surface_context,
  :ladder_metal_canvas,
  :ladder_metal_read,
  :ladder_metal_destroy,
  :ladder_metal_wrap_texture,
  :ladder_movie_create,
  :ladder_movie_context,
  :ladder_movie_canvas,
  :ladder_movie_append,
  :ladder_movie_finish,
  :ladder_movie_destroy,
)

const cached = Ref{Union{Nothing,Tuple{String,Ptr{Cvoid},Symbols}}}(nothing)
const RESOLVE_LOCK = ReentrantLock()
const SURFACE_LOCK = ReentrantLock()
const active_context = Base.ScopedValues.ScopedValue(Ptr{Skia.gr_direct_context_t}(C_NULL))
const active_canvas = Base.ScopedValues.ScopedValue(Ptr{Skia.sk_canvas_t}(C_NULL))

function reset!()
  lock(RESOLVE_LOCK) do
    cached[] = nothing
  end
  nothing
end

__init__() = reset!()

function library()
  Sys.isapple() || return nothing
  # The app builder already checked the version. A relocated image may no
  # longer have the Julia package metadata used to do that check.
  if Base.in_sysimage(Base.PkgId(Skia))
    return normpath(Sys.BINDIR, "../MacOS", LIBRARY)
  end
  # A bridge that was built for another Skia would corrupt memory, so each Skia has its own
  OWN_SKIA === nothing || return joinpath(CACHE, basename(OWN_SKIA), LIBRARY)
  Base.pkgversion(Skia.Skia_jll) == SKIA_VERSION || return nothing
  joinpath(CACHE, LIBRARY)
end

function resolve(path)
  path === nothing && return nothing
  p = String(path)
  entry = cached[]
  if entry !== nothing && entry[1] == p
    return entry[3]
  end
  lock(RESOLVE_LOCK) do
    entry = cached[]
    if entry !== nothing && entry[1] == p
      return entry[3]
    end
    lib = Libdl.dlopen_e(p)
    lib == C_NULL && return nothing
    ptrs = map(name -> Libdl.dlsym_e(lib, name), SYMBOL_NAMES)
    if C_NULL in ptrs
      Libdl.dlclose(lib)
      return nothing
    end
    s = Symbols(ptrs...)
    cached[] = (p, lib, s)
    s
  end
end

struct Surface
  handle::Ptr{Cvoid}
  canvas::Ptr{Skia.sk_canvas_t}
  read::Ptr{Cvoid}
  context::Ptr{Skia.gr_direct_context_t}
end

function context(; path=library())
  s = resolve(path)
  s === nothing && return Ptr{Skia.gr_direct_context_t}(C_NULL)
  lock(SURFACE_LOCK) do
    ccall(s.context, Ptr{Skia.gr_direct_context_t}, ())
  end
end

function wrap_texture(ctx::Ptr, mtl_texture::Ptr, w::Integer, h::Integer;
                      srgb::Bool=false, is_bgra::Bool=false, path=library())
  s = resolve(path)
  (s === nothing || ctx == C_NULL || mtl_texture == C_NULL) && return Ptr{Skia.sk_image_t}(C_NULL)
  lock(SURFACE_LOCK) do
    ccall(s.wrap_texture, Ptr{Skia.sk_image_t},
          (Ptr{Skia.gr_direct_context_t}, Ptr{Cvoid}, Cint, Cint, Bool, Bool),
          Ptr{Skia.gr_direct_context_t}(ctx), Ptr{Cvoid}(mtl_texture), Cint(w), Cint(h), srgb, is_bgra)
  end
end

# Only failure to set up the device allows a fallback. Replaying a frame
# after drawing has begun could run the page's code and callbacks twice.
function with_surface(f, raster, w, h, backend; path=library())
  backend in (:auto,:cpu,:metal) || throw(ArgumentError("Use backend=:auto, :cpu or :metal"))
  backend == :cpu && return raster(f,w,h)
  fallback() = backend == :auto ? raster(f,w,h) :
    error("Metal export needs a Metal device and the matching Skia bridge. Run julia --project=. video/build_metal.jl on macOS.")
  s = resolve(path)
  s === nothing && return fallback()
  dev, queue = metal_device(), metal_queue()
  result = lock(SURFACE_LOCK) do
    handle = ccall(s.surface_create, Ptr{Cvoid}, (Cint,Cint,Ptr{Cvoid},Ptr{Cvoid}), w, h, dev, queue)
    handle == C_NULL && return :fallback
    try
      canvas = ccall(s.surface_canvas, Ptr{Skia.sk_canvas_t}, (Ptr{Cvoid},), handle)
      gpu_ctx = ccall(s.surface_context, Ptr{Skia.gr_direct_context_t}, (Ptr{Cvoid},), handle)
      Base.ScopedValues.with(active_context => gpu_ctx, active_canvas => canvas) do
        Some(f(Surface(handle, canvas, s.surface_read, gpu_ctx)))
      end
    finally
      ccall(s.surface_destroy, Cvoid, (Ptr{Cvoid},), handle)
    end
  end
  result === :fallback ? fallback() : something(result)
end

function draw!(paint, surface::Surface, bytes::Vector{UInt8})
  with_pool() do
    paint(surface.canvas)
    read = surface.read
    ccall(read, Bool, (Ptr{Cvoid},Ptr{UInt8},Csize_t), surface.handle, bytes, length(bytes)) ||
      error("Skia couldn't read the video frame from Metal")
  end
  bytes
end

# Return false only during setup, before any frames have been drawn.
function write_movie(draw, output, w, h, fps, count, grain, told, required; path=library())
  unavailable(reason) = required ? error("AVFoundation export failed: $reason") : false
  rebuild = "Build the Metal bridge with julia --project=. video/build_metal.jl on macOS."
  s = resolve(path)
  s === nothing && return unavailable(rebuild)
  # Preserve fractional frame rates and give the movie clock enough
  # precision for other tracks even when the frame rate is very low.
  rate = rationalize(Int, Float64(fps), tol=1e-8)
  rate > 0 || return unavailable("unsupported frame rate $fps")
  factor = cld(6000, numerator(rate))
  scale, step = numerator(rate) * factor, denominator(rate) * factor
  0 < scale <= typemax(Cint) && 0 < step <= typemax(Cint) ||
    return unavailable("unsupported frame rate $fps")
  message = zeros(UInt8, 1024)
  reason() = GC.@preserve message unsafe_string(pointer(message))
  dev, queue = metal_device(), metal_queue()
  mktempdir(dirname(abspath(output))) do dir
    movie = joinpath(dir, basename(output))
    ok = lock(SURFACE_LOCK) do
      handle = ccall(s.movie_create, Ptr{Cvoid},
                     (Cstring,Cint,Cint,Cint,Cint,Bool,Ptr{Cvoid},Ptr{Cvoid},Ptr{UInt8}),
                     movie, w, h, scale, step, grain, dev, queue, message)
      handle == C_NULL && return false
      try
        gpu_ctx = ccall(s.movie_context, Ptr{Skia.gr_direct_context_t}, (Ptr{Cvoid},), handle)
        Base.ScopedValues.with(active_context => gpu_ctx) do
          for i in 0:count-1
            with_pool() do
              ctx = ccall(s.movie_canvas, Ptr{Skia.sk_canvas_t}, (Ptr{Cvoid},Ptr{UInt8}), handle, message)
              ctx == C_NULL && error(reason())
              Base.ScopedValues.with(active_canvas => ctx) do
                draw(ctx, i)
              end
              ccall(s.movie_append, Bool, (Ptr{Cvoid},Ptr{UInt8}), handle, message) || error(reason())
            end
            told === nothing || told((i+1)/count)
          end
          ccall(s.movie_finish, Bool, (Ptr{Cvoid},Ptr{UInt8}), handle, message) || error(reason())
        end
      finally
        ccall(s.movie_destroy, Cvoid, (Ptr{Cvoid},), handle)
      end
      true
    end
    ok || return unavailable(reason())
    Base.Filesystem.rename(movie, abspath(output))
    true
  end
end
