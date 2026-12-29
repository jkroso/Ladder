# julia --project=. video/build_metal.jl
# Skia_jll ships the library without C++ headers. Use the exact source
# revision listed in its README and verify the archive before extracting it.
# A Skia that MiniFB's build_skia.jl built has its headers beside it.
@use Downloads
@use SHA: sha256
@use Skia
@use "./metal_surface" => MetalSurface

const REVISION = "482de011c920d85fdbe21a81c45852655df6a809"
const DIGEST = "679eacdde81006f83c2de91641180f6832968f57571af0fa801daf199372e6ec"

function headers()
  cache = mkpath(MetalSurface.CACHE)
  archive = joinpath(cache, "skia-$REVISION.tar.gz")
  if !isfile(archive)
    url = "https://codeload.github.com/google/skia/tar.gz/$REVISION"
    mktempdir(cache) do tmp
      path = Downloads.download(url, joinpath(tmp,"skia.tar.gz"))
      bytes2hex(open(sha256,path)) == DIGEST || error("Unexpected Skia archive checksum")
      mv(path, archive, force=true)
    end
  end
  bytes2hex(open(sha256,archive)) == DIGEST || error("Invalid Skia archive at $archive")
  archive
end

function compile(out=MetalSurface.library(); bundled=false)
  Sys.isapple() || error("Building the Metal bridge requires macOS")
  own = MetalSurface.OWN_SKIA
  own !== nothing || Base.pkgversion(Skia.Skia_jll) == MetalSurface.SKIA_VERSION ||
    error("Update the Metal bridge headers to match the installed Skia_jll")
  libdir = dirname(Skia.libskia)
  artifact = basename(Skia.Skia_jll.artifact_dir)   # a built app has either Skia in the package's folder
  rpath = bundled ? "@loader_path/../share/julia/artifacts/$artifact/lib" : libdir
  archive = own === nothing ? headers() : nothing
  source = joinpath(@__DIR__, "skia_metal.mm")
  mktempdir(mkpath(dirname(out))) do tmp
    own === nothing && run(`tar -xzf $archive -C $tmp --strip-components 1 skia-$REVISION/include skia-$REVISION/modules/skcms`)
    dylib = joinpath(tmp,MetalSurface.LIBRARY)
    run(`clang++ -std=$(own === nothing ? "c++17" : "c++20") -O2 -fobjc-arc -DNDEBUG -DSK_GANESH -DSK_METAL
         -mmacosx-version-min=12.0 -I$(something(own, tmp)) -dynamiclib $source -o $dylib
         -L$libdir -lskia -framework Foundation -framework Metal
         -framework AVFoundation -framework CoreVideo -framework CoreMedia -framework IOSurface
         -Wl,-rpath,$rpath -Wl,-install_name,@rpath/$(MetalSurface.LIBRARY)`)
    mv(dylib, out, force=true)
  end
  out
end

abspath(PROGRAM_FILE) == (@__FILE__) && println(compile())
