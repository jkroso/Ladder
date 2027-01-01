# Build Ladder as a standalone Mac app with JuliaC, with Julia 1.15 or later:
#
#     julia +nightly --project=. app/build.jl
#
# `+nightly` is juliaup's name for Julia 1.15 until 1.15 is released. Plain
# `julia` here is 1.13, and the build stops with a message if it's run with
# that, so that it doesn't put a 1.13 app in place of the 1.15 one. 1.15 keeps
# a cache of the code it compiles, so the app compiles far less as it starts.
#
# It writes build/Ladder.app, signed with your Developer ID certificate if your
# keychain has one. Add `--install` to copy it into /Applications too. See
# bundle.jl for what the build needs and the settings it takes. To make a
# release that other Macs open, run release.jl.
#
# Ladder isn't trimmed (JuliaC's trim_mode). A sheet and a live block run Julia
# code that the app has never seen, and a trimmed app can't compile new code.
#
# The app has the Skia that this project loads. That's Skia 136, from the Skia
# package, until you run this once in Ladder's folder, which gives it Skia 159:
#
#     julia --project=. ~/.kip/repos/jkroso/MiniFB.jl/build_skia.jl
#     julia --project=. video/build_metal.jl
#
# icon.jl draws the app's icon, icon.png.
#
# release.jl includes this file and calls `Build.build_ladder`.

module Build

using Kip
@use "./facts" => Facts
@use "../files/transcribe" => Transcribe
@use "../blocks/map" => Maps
@use "../web/hiddenpage" => Hidden
@use "../pdf/bridge" => PDFBridge
@use "./pdfium" => PdfiumFiles
@use "./linux_curl" => LinuxCurl
@use "./ffmpeg" => FfmpegFiles
@use "../video/build_metal" => MetalBuild
@use "github.com/jkroso/MiniFB.jl/build_metal" => MiniFBMetalBuild

include("bundle.jl")

"The file that says that an app for Windows or Linux is a release, and of which version: see window/update_elsewhere.jl"
release_mark(version) = begin
  file = joinpath(mktempdir(), "release")
  write(file, "$version\n")
  joinpath("Resources", "release") => file
end

"The oldest Julia that builds the app: see the top of this file"
const LEAST_JULIA = v"1.15.0-"

"""
Build Ladder into `build/Ladder.app` and return `(; app, version)`.
With `install=true`, copy the built app into /Applications.
`releasing`, `signer` and `packages` default to `Bundle`'s settings from the
`APP_*` environment variables and the packages Kip finds.
"""
function build_ladder(; install::Bool=false,
                        releasing::Bool=Bundle.is_releasing(),
                        signer::AbstractString=Bundle.default_signer(),
                        packages=Bundle.find_packages())
  VERSION >= LEAST_JULIA || Bundle.option("ANY_JULIA", "0") == "1" ||
    error("Ladder's app is built with Julia 1.15 or later, and this is Julia $VERSION. " *
          "Run `julia +nightly --project=. app/build.jl` instead. APP_ANY_JULIA=1 builds it with this Julia anyway.")
  version = Facts.app_version()
  # macOS asks before the app can read your Desktop, Documents and Downloads
  # folders, and shows this reason
  reason = "Ladder opens the Markdown files in it, and saves a file when you press ⌘S."
  # On macOS, compile the Swift helper programs that go beside Ladder's own.
  helpers = String[]
  if Sys.isapple()
    transcriber = joinpath(mktempdir(), "transcribe")
    Transcribe.compile(transcriber)
    mapper = joinpath(mktempdir(), "map")
    Maps.compile(mapper)
    hider = joinpath(mktempdir(), "hiddenpage")
    Hidden.compile(hider)
    pdf_bridge = joinpath(mktempdir(), "pdf-bridge")
    PDFBridge.compile(pdf_bridge)
    metal = joinpath(mktempdir(), MetalBuild.MetalSurface.LIBRARY)
    MetalBuild.compile(metal, bundled=true)
    minifb_metal = joinpath(mktempdir(), MiniFBMetalBuild.MetalBridge.LIBRARY)
    MiniFBMetalBuild.compile(minifb_metal, bundled=true)
    append!(helpers, (transcriber, mapper, hider, pdf_bridge, metal, minifb_metal))
  end
  # CFBundleDocumentTypes tells macOS that the app opens Markdown and PDF files, so the Finder lists it under Open With.
  # Its rank is Alternate, so it doesn't take files from another app until you ask it to on the settings page.
  app = Bundle.build_app(
    name=Facts.APP_NAME,
    program=Facts.PROGRAM,
    id=Facts.APP_ID,
    version=version,
    entry=Facts.ENTRY_FILE,
    # 4 worker threads and the window's own. Julia gives its garbage collector one thread for each worker. With 4,
    # its pauses, which stop the window too, were about half as long as with 1
    threads="4,1",
    icon=Facts.ICON_FILE,
    helpers=helpers,
    # A Mac has a PDF engine of its own. The mark of a release says to update.jl that this copy updates itself: on a Mac, Info.plist does.
    parts=Sys.isapple() ? Pair{String,String}[] : [PdfiumFiles.app_files(); FfmpegFiles.app_files(); Sys.islinux() ? LinuxCurl.app_files() : []; releasing ? [release_mark(version)] : Pair{String,String}[]],
    releasing=releasing,
    signer=signer,
    packages=packages,
    plist="""
            <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
            <key>NSDesktopFolderUsageDescription</key><string>$reason</string>
            <key>NSDocumentsFolderUsageDescription</key><string>$reason</string>
            <key>NSDownloadsFolderUsageDescription</key><string>$reason</string>
            <key>NSMicrophoneUsageDescription</key><string>Ladder records from the microphone when you insert a recording.</string>
            <key>CFBundleDocumentTypes</key>
            <array>
              <dict>
                <key>CFBundleTypeName</key><string>Markdown Document</string>
                <key>CFBundleTypeRole</key><string>Editor</string>
                <key>LSHandlerRank</key><string>Alternate</string>
                <key>LSItemContentTypes</key>
                <array><string>net.daringfireball.markdown</string></array>
              </dict>
              <dict>
                <key>CFBundleTypeName</key><string>PDF Document</string>
                <key>CFBundleTypeRole</key><string>Editor</string>
                <key>LSHandlerRank</key><string>Alternate</string>
                <key>LSItemContentTypes</key>
                <array><string>com.adobe.pdf</string></array>
              </dict>
            </array>
          $(releasing ? "" : "<key>$(Facts.BUILT_HERE_KEY)</key><true/>")
          """)
  install && Bundle.install(app)
  (; app, version)
end

end

if abspath(PROGRAM_FILE) == @__FILE__
  Build.build_ladder(install="--install" in ARGS)
end
