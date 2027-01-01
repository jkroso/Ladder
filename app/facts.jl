# The facts about the Ladder app: its name, bundle identifier, paths and the
# files that go into it. Shared by app/bundle.jl, app/build.jl, app/icon.jl,
# app/app.jl, release.jl and update.jl.

const ROOT = normpath(joinpath(@__DIR__, ".."))

const APP_NAME = "Ladder"
const PROGRAM = "ladder"
const APP_ID = "com.jkroso.ladder"
"Windows' number for the part of the app that it tells of a click on a notification: see system/windows_notices.jl"
const CLICK_CLASS = "2f6c1d52-8a0e-4b7b-9d1f-6b3d1f0c7e41"
const REPO = "jkroso/Ladder"
const BUILT_HERE_KEY = "LadderBuiltHere"
const MIN_MACOS = "12.0"
const MIN_WINDOWS = "10.0"
"The oldest C library of Linux that the app runs with. install.sh looks for it too."
const MIN_GLIBC = "2.35"
const LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

const BUILD_DIR_NAME = "build"
const BUILD_DIR = get(ENV, "APP_BUILD_DIR", joinpath(ROOT, BUILD_DIR_NAME))
const VERSION_FILE = joinpath(ROOT, "VERSION")

# The files in app/ and plugin/ that go into the built app
const ENTRY_FILE = joinpath(@__DIR__, "app.jl")
const ICON_FILE = joinpath(@__DIR__, "icon.png")
const STARTER_FILE = joinpath(@__DIR__, "starter.c")
const ENTITLEMENTS_FILE = joinpath(@__DIR__, "entitlements.plist")
const CLI_FILE = joinpath(ROOT, "plugin", "bin", PROGRAM)
"The folder of the page skill, whose SKILL.md says what a page can show. Ladder tells each agent to read that file."
const SKILL_DIR = joinpath(ROOT, "plugin", "skills", "page")

# The welcome pages, live-block code files and assets packed into the app
const WELCOME_PAGES = (
  "welcome.md", "components.md", "julia.md",
  "settings/settings.md", "settings/code-editor.md", "settings/terminal.md", "settings/key-bindings.md",
  "schedule.md", "counter.md",
  "usage examples/usage examples.md",
  "usage examples/solar-quote/quote.md",
  "usage examples/drone-gimbal/review.md",
  "usage examples/wharf-inquiry/dossier.md",
  "usage examples/creek-audit/report.md",
  "usage examples/product-launch/launch.md",
  "usage examples/harbour-festival/ops.md",
)
const WELCOME_CODE = ("widgets.jl", "progress.jl", "wall.jl")
const WELCOME_ASSETS = (
  "knot.stl", "satellite.glb", "bracket.sc", "session.vt",
  "knot.mp4", "hello.m4a", "plan.pdf", "costs.csv", "orders.json", "shop.db", "bracket.step",
  "photos/1 footings.png", "photos/2 frame.png", "photos/3 roof.png",
  "photos/4 bricks.png", "photos/5 window.png", "photos/6 finished.png",
  "marketing-demo/.ladder", "marketing-demo/project.cut",
  "marketing-demo/clips/ladder-walkthrough.mp4", "marketing-demo/clips/3d-model.mp4",
  "marketing-demo/audio/bed.m4a", "marketing-demo/exports/ladder-demo.srt",
  "poster/.ladder", "poster/project.art", "poster/assets/house.png",
  "usage examples/solar-quote/roof-plan.pdf",
  "usage examples/solar-quote/materials.csv",
  "usage examples/solar-quote/site-photos/roof-north.png",
  "usage examples/solar-quote/site-photos/switchboard.png",
  "usage examples/solar-quote/site-photos/meter-box.png",
  # Uses the Geo.lad extension (unpacked with Welcome, not checked without extensions)
  "usage examples/earthworks-cutfill/estimate.md",
  "usage examples/earthworks-cutfill/plant-rates.csv",
  "usage examples/earthworks-cutfill/tip-quote.eml",
  "usage examples/drone-gimbal/gimbal-yoke.sc",
  "usage examples/drone-gimbal/bom.csv",
  "usage examples/drone-gimbal/supplier-quote.eml",
  "usage examples/wharf-inquiry/foi-14b.pdf",
  "usage examples/wharf-inquiry/tenders.db",
  "usage examples/wharf-inquiry/tip-off.eml",
  "usage examples/wharf-inquiry/hearing/.ladder",
  "usage examples/wharf-inquiry/hearing/project.cut",
  "usage examples/wharf-inquiry/hearing/clips/cam_chair.png",
  "usage examples/wharf-inquiry/hearing/clips/testimony.png",
  "usage examples/wharf-inquiry/hearing/clips/port_aerial.png",
  "usage examples/wharf-inquiry/hearing/audio/hansard.m4a",
  "usage examples/creek-audit/samples.csv",
  "usage examples/creek-audit/photos/station-1-weir.png",
  "usage examples/creek-audit/photos/station-2-bridge.png",
  "usage examples/creek-audit/photos/station-3-culvert.png",
  "usage examples/creek-audit/photos/station-4-outfall.png",
  "usage examples/product-launch/customer-call.m4a",
  "usage examples/product-launch/funnel.db",
  "usage examples/product-launch/architecture.d2",
  "usage examples/product-launch/promo/.ladder",
  "usage examples/product-launch/promo/project.cut",
  "usage examples/product-launch/promo/clips/intro.png",
  "usage examples/product-launch/promo/clips/dashboard.png",
  "usage examples/product-launch/promo/clips/workflow.png",
  "usage examples/product-launch/promo/audio/bed.m4a",
  "usage examples/product-launch/poster/.ladder",
  "usage examples/product-launch/poster/project.art",
  "usage examples/product-launch/poster/assets/hero.png",
  "usage examples/harbour-festival/site-plan.pdf",
  "usage examples/harbour-festival/vendors.csv",
  "usage examples/harbour-festival/poster/.ladder",
  "usage examples/harbour-festival/poster/project.art",
  "usage examples/harbour-festival/poster/assets/harbour.png",
)
const WELCOME_FILES = (WELCOME_PAGES..., WELCOME_CODE..., WELCOME_ASSETS...)

"Read Ladder's version from the VERSION file"
app_version() = strip(read(VERSION_FILE, String))

"The zip file for a release of `version`"
zip_file(version) = joinpath(BUILD_DIR, "$APP_NAME-$version.zip")

"The zip file for a Windows release of `version`"
windows_zip_file(version) = joinpath(BUILD_DIR, "$APP_NAME-Windows-$version.zip")

"The folder that the built app writes the page skill's files to, in `dir`, Ladder's folder for app data"
skill_dir(dir=support_dir()) = joinpath(dir, "skills", "page")

"The tar file for a Linux release of `version`, for an Intel or AMD processor or, with `arm=true`, an ARM one"
linux_tar_file(version; arm=false) = joinpath(BUILD_DIR, "$APP_NAME-Linux-$(arm ? "ARM-" : "")$version.tar.gz")

"Ladder's folder for app data: in Application Support on macOS, AppData\\Local on Windows and ~/.local/share on Linux"
support_dir() = joinpath(data_home(), APP_NAME)
data_home() = Sys.isapple() ? joinpath(homedir(), "Library", "Application Support") :
              Sys.iswindows() ? get(ENV, "LOCALAPPDATA", joinpath(homedir(), "AppData", "Local")) :
              startswith(get(ENV, "XDG_DATA_HOME", ""), '/') ? ENV["XDG_DATA_HOME"] : joinpath(homedir(), ".local", "share")

"""
Ladder's folder for what it can make again, like the small pictures of videos:
in Library/Caches on macOS, in the folder of its data on Windows, and in
~/.cache on Linux
"""
caches_dir() = Sys.isapple() ? joinpath(homedir(), "Library", "Caches", APP_NAME) :
               Sys.iswindows() ? joinpath(support_dir(), "Caches") :
               joinpath(startswith(get(ENV, "XDG_CACHE_HOME", ""), '/') ? ENV["XDG_CACHE_HOME"] : joinpath(homedir(), ".cache"), APP_NAME)

"Names of all Bootstrap SVG icons in UI.jl's Icons folder, excluding the combined sprite sheet"
bundled_icons(dir::AbstractString) =
  sort!([splitext(f)[1] for f in readdir(dir) if endswith(f, ".svg") && f != "bootstrap-icons.svg"])
