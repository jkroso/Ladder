# The entry point for the Ladder app. build.jl compiles it with JuliaC.
#
# The code at the top level runs once, while the app is being built. It loads
# UI.jl and Ladder, reads the icons the app uses, and types into a document
# off screen so that code is compiled ahead of time. `main` runs each time the
# app opens.
#
# The app holds a copy of its welcome pages and of the source of each file it
# loaded. When it opens it writes them into its folder in ~/Library/Application
# Support, so the pages and their live blocks work on a Mac without the source.

include("start.jl")
include("env.jl")
include("extensions.jl")

@use "./facts" => Facts
@use "./env" => AppEnv
@use "./crash" crash_log_path crash_context log_crash!
@use "./one_ladder" => OneLadder
@use "../io_thread" own_io!
@use ".." => LadderMod
@use ".." build_editor open_editor move_old_folders! run_startup! startup_page STARTUP_FOLDER STARTUP WELCOME restyle! problems pages_dir SIDEBAR_ICONS FILE_ICONS todo_at inbox Agent INSERTS PLAN_ICONS SCHEDULE_ICONS BLOCK_ICONS window! editors issettings theme! Update open! level! SOURCE_FILES kinds LAST_RUN work_ended Terms BROWSER_FOLDER sandboxed SANDBOX_ASKS made=>sum_shown forget_waiters! SETTINGS_FILE load_settings! save_settings! PLACE_FILE keep_place! take_place! place_editor put_place! STARTUP_WAKE on_main EXT_CACHE_PRELOAD EXT_CACHE_BUILD LEARNED_LOAD LEARN
@use NetworkOptions
@use "github.com/jkroso/MiniFB.jl" => MiniFB
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl" window_of focus popups frame load_icon rect register_image TextInput
@use "github.com/jkroso/UI.jl/Interface/Semantic/Icon" => UIIcon
@use "github.com/jkroso/UI.jl/Interface/abstract" => UIAbstract
@use "github.com/jkroso/UI.jl/Interface/fonts" => UIFonts
@use "github.com/jkroso/UI.jl/Interface/draw" => UIDraw
@use "github.com/jkroso/UI.jl/Interface/Specific" => UISpecific
@use "../editor_type" => EditorTypeMod
@use "../code/run_code" => RunCodeMod
@use "../code/guard" => GuardMod
@use "../code/sandbox" => SandboxMod
@use "../code/sum_functions" => SumFunctionsMod
@use "../code/code_names" => CodeNamesMod
@use "../window/last_place" => LastPlaceMod
@use "../window/toasts" => ToastsMod
@use "github.com/jkroso/UI.jl/Interface/Web/script" => WebScriptMod
@use "github.com/jkroso/UI.jl/Interface/Web/live" => WebLiveMod
@use "github.com/jkroso/UI.jl/Interface/Web/style" => WebStyle
@use "github.com/jkroso/UI.jl/Interface/Web/paint" => WebPaint
@use "github.com/jkroso/UI.jl/Interface/Web/main" => WebMain
@use "github.com/jkroso/UI.jl/Interface/Web/text" => WebText
@use "github.com/jkroso/UI.jl/Interface/Web/svg" => WebSvg
@use "../ext_kit" => ExtKitMod
@use "../files/pictures" => PicturesMod
@use "../files/media_view" => MediaViewMod
@use "../buffer" => BufferMod
@use "../blocks/sheet" => SheetMod
@use "../blocks/calc_async" => CalcAsyncMod
@use "../blocks/csv_view" => CsvViewMod
@use "../code/page_gave" => PageGaveMod
@use "../code/page_run" => PageRunMod
@use "../page/autosave" => AutosaveMod
@use "../blocks/find_view" => FindViewMod
@use "../blocks/view_block" => ViewBlockMod
@use "../blocks/math" => MathsMod
@use "../video/view" => VideoViewMod
@use "../video/playback" => VideoPlaybackMod
@use "../video/metal_surface" => VideoMetalSurfaceMod
@use "../video/scene" => VideoSceneMod
@use "../video/plane" => VideoPlaneMod
@use "../image/render" => ImageRenderMod
@use "../image/view" => ImageViewMod
@use "../files/database" => DatabaseMod
@use "../files/database_view" => DatabaseViewMod
@use "../page/page_extras" => PageExtrasMod
@use "../html" => HtmlMod
@use "../cad/render" => CadRenderMod
@use "../cad/trace" => CadTraceMod
@use "../cad/metal" => CadMetalMod
@use "../blocks/takeoff_view" => TakeoffViewMod
@use "../blocks/result_block" => ResultBlockMod
@use "../blocks/canvas_view" => CanvasViewMod
@use "../blocks/filter_view" => FilterViewMod
@use "../blocks/linkcard" => LinkCardMod
@use "../blocks/file_blocks" => FileBlocksMod
@use "../files/remote" => Remote
@use "../files/remote_page" => RemotePageMod
@use "../files/long_file" => LongFileMod
@use "../folder_page" => FolderPageMod
@use "../menu" => MenuMod
@use "../folders/git" => GitMod
@use "../folders/git_marks" => GitMarksMod
@use "../folders/git_page" => GitPageMod
@use "../agent/kinds" => AgentKindsMod
@use "../cad/gl" => CadGlMod
@use "../cad/stage_metal" => CadStageMetalMod
@use "../cad/ink" => CadInkMod
@use "../cad/view" => CadViewMod
@use "../cad/design_view" => DesignViewMod
@use "../cad/engine" => Engines
@use "../pdf/view" => PdfViewMod
@use "../pdf/pdf_view" => PdfPageMod
@use "../pdf/bridge" => PdfBridgeMod
@use "../pdf/pdfium" => PdfiumMod
@use "../window/developer" => DeveloperMod
@use "github.com/jkroso/MiniFB.jl/harfbuzz" => HarfBuzzMod
@use "./check_media" check_media
@use "./check_system" check_system
@use "./find_task" find_tasks
@use "../system/com" => ComMod
@use "../system/dbus" => DBusMod
@use "../system/dictionary" => DictionaryMod
@use "../system/windows_notices" => WindowsNoticesMod
@use "../system/linux_notices" => LinuxNoticesMod
@use "../system/linux_sounds" => LinuxSoundsMod
@use "../system/windows_words" => WindowsWordsMod
@use "../system/linux_words" => LinuxWordsMod
@use "../files/picture_words" => PictureWordsMod
@use "../notices" => NoticesMod
@use "github.com/jkroso/UI.jl/Interface/media_libs" => MediaLibsMod
@use "github.com/jkroso/UI.jl/Interface/media_ffmpeg" => FfmpegMod
@use "../system/media_keys" => MediaKeysMod
@use "github.com/jkroso/UI.jl/Interface/media_recorder" => MediaRecorderMod
@use "../video/programs" => VideoProgramsMod
@use "../term/view" => TermViewMod
@use "../strokes" => StrokesMod
@use "../spelling" => SpellingMod
@use "../code/kate" => KateMod
@use "../faces" => FacesMod
@use "../look" => LookMod
@use "../pasteboard" => PasteboardMod
@use "../blocks/json_view" => JsonViewMod
@use "../blocks/day_view" => DayViewMod
@use "../trace/profile" => TraceProfileMod
@use "../trace/logs" => TraceLogsMod
@use "github.com/jkroso/UI.jl/Interface/Web/browser" => WebBrowserMod
@use "../window/title_path" => TitlePathMod
@use "../folders/folder_table" => FolderTableMod
@use "../folders/desktop_page" => DesktopPageMod
@use "../window/tabs" => TabsMod
@use "../window/commands" => CommandsMod
@use "../window/file_menu" => FileMenuMod
@use "../files/email_head" => EmailHeadMod
@use "../files/email_view" => EmailViewMod
@use "../folders/macfolders_page" => MacFoldersMod
@use "../blocks/sketch_view" => SketchViewMod
@use "../blocks/form_view" => FormViewMod
@use "../blocks/schedule_view" => ScheduleViewMod
@use "../blocks/timelog_view" => TimelogViewMod
@use "../blocks/csv_grid" => CsvGridMod
@use "../blocks/sleep" => SleepMod
@use "../code/code_nav" => CodeNavMod
@use "../agent/recall" => AgentRecallMod
@use "../agent/session" => AgentSessionMod
@use "../agent/pane" => AgentPaneMod
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/URI.jl/FSPath" => FSPath
@use GeometryBasics: Vec2
# What the live blocks of the example pages load. A file that's loaded now is
# in the app. The app can't load a file that it hasn't seen.
@use "github.com/jkroso/UI.jl/Interface/Semantic" => Semantic
@use "github.com/jkroso/UI.jl/Interface/Semantic/ListTree" => ListTree
@use "../pages/widgets" => widgets
@use "../pages/progress" => progress_block
@use "../pages/wall" => wall_view
@use "../pages/car" => car_block
# The rest of Units.jl, for a page that works out costs in AUD or lengths in feet. Ladder loads only its
# main file. Money.jl needs FixedPointDecimals, so that package is in Ladder's Project.toml.
@use "github.com/jkroso/Units.jl/Money.jl" => money_units
@use "github.com/jkroso/Units.jl/Imperial.jl" => imperial_units
@use "github.com/jkroso/Units.jl/Colloquial.jl" => colloquial_units
@use "github.com/jkroso/Units.jl/Typography.jl" => typography_units
# Julia's own libraries and packages that code from the startup page uses, like
# SQLite and Tables for X.lad. Loading them before `warm_up` puts them in the
# image so they don't trigger Pkg or invalidate compiled methods at startup.
# DataFrames is for TSCircuit.lad. Loaded at startup instead, it and its
# packages (SentinelArrays, PooledArrays, DataStructures) made Julia throw away
# about 130,000 of the image's compiled methods, and the app then compiled for
# seconds after each start: 7 s over its first frames, 0.6 s to open the palette.
import LibCURL, NetworkOptions, Sockets, Dates, Base64, Random, Libdl, SQLite, Tables, SHA, DataFrames

building && start_packages()

# Icons are read from UI.jl's Icons folder the first time they're drawn. Reading
# every icon in that folder now keeps them all in the app (including any that
# `.lad` extensions or live blocks use), so it never needs that folder at runtime.
foreach(load_icon, Facts.bundled_icons(UIIcon.icons_dir))
foreach(load_icon, ["arrow-return-left", "check", "chevron-down", "chevron-right", "chevron-up", "copy", "file-earmark", "file-earmark-text", "folder", "eye", "bell-fill", "bell",
                    "ladder", "layout-sidebar", "pause-fill", "play-fill", "record-fill", "search", "stop-fill", "text-center", "text-left",
                    "text-paragraph", "text-right", "x-lg", SIDEBAR_ICONS..., FILE_ICONS..., PLAN_ICONS..., SCHEDULE_ICONS..., BLOCK_ICONS...])

# --- what the app needs on a Mac without the source ----------------------------
#
# A live block names the code it uses by path, like "github.com/jkroso/UI.jl/Interface/Semantic"
# or "./widgets.jl". Kip turns the path into a file and gives back the module it
# loaded from that file. The app has the modules, and keeps the welcome assets
# and compressed sources in Contents/Resources/bundle/ (outside ladder.dylib so
# they don't bloat the sysimage or stay resident in RAM on every launch). When
# the app opens for a new version it unpacks them and tells Kip which module
# goes with each file.

const PAGES = dirname(WELCOME)
const APP_VERSION = Facts.app_version()

"The `user/repo/file` that a file Kip got from GitHub has there, or nothing for any other file. A file of Ladder's own has a place too, so that the app can show the code that draws a thing."
place(path) = begin
  p = ispath(path) ? realpath(path) : path
  sep = Base.Filesystem.path_separator
  under(a, root) = begin
    prefix = rstrip(root, ('/', '\\')) * sep
    Sys.iswindows() ? startswith(lowercase(a), lowercase(prefix)) : startswith(a, prefix)
  end
  ladder = realpath(dirname(@__DIR__))
  under(p, ladder) && return joinpath(Facts.REPO, relpath(p, ladder))
  if isdir(Kip.refs)
    refs = realpath(Kip.refs)
    if under(p, refs)
      # Kip keeps a copy of each commit at refs/user/repo/commit
      user, repo, _, rest... = splitpath(relpath(p, refs))
      return joinpath(user, repo, rest...)
    end
  end
  # A repo that's linked to a folder on this machine is used from that folder
  isdir(Kip.repos) || return nothing
  for user in readdir(Kip.repos)
    udir = joinpath(Kip.repos, user)
    isdir(udir) || continue
    for repo in readdir(udir)
      dir = joinpath(udir, repo)
      ispath(dir) || continue
      dir = realpath(dir)
      under(p, dir) && return joinpath(user, repo, relpath(p, dir))
    end
  end
  nothing
end

"Each file Kip loaded from a GitHub repo: where it was on the build Mac and its place in the repo (contents live in Contents/Resources/bundle/sources.tar.gz)"
const source_map = Tuple{String,String}[(path, place(path)) for path in keys(Kip.modules)
                                        if isabspath(path) && isfile(path) && place(path) !== nothing]
"The registered packages that were loaded by a GitHub path, as `user/repo`"
const packages = [joinpath(m[1], m[2]) for m in (match(r"^github\.com/([^/]+)/([^/@]+)", k) for k in keys(Kip.modules)) if m !== nothing]
"The Julia files that the pages load, and where each one was when the app was built"
const code_files = Dict(name => realpath(joinpath(PAGES, name)) for name in Facts.WELCOME_CODE)

"The UUIDs of built-in loaded packages listed in a registry, captured at build time so startup doesn't scan registries"
const BUILTIN_REGISTERED = app_registered()
"The versions of built-in non-stdlib packages baked into the image, captured at build time for sysimage drift checks"
const BUILTIN_VERSIONS = loaded_package_versions()

"The text of the `ladder` command for the terminal, which shows a file or what a pipe sends: see plugin/bin/ladder"
const ladder_command = read(Facts.CLI_FILE, String)

"The text of each file of the page skill, by its name. The built app writes them to a folder, and Ladder tells each agent to read them: see `skill_file` in agent/session.jl"
const page_skill = Dict(name => LookMod.page_words(read(joinpath(Facts.SKILL_DIR, name), String)) for name in readdir(Facts.SKILL_DIR))

"SHA-256 stamp of all bundled sources, welcome pages, and CLI script; if dir/.unpacked matches, unpack skips all disk reads"
const UNPACK_STAMP = begin
  ctx = SHA.SHA256_CTX()
  for (old, at) in sort(source_map, by=last)
    SHA.update!(ctx, codeunits(at)); SHA.update!(ctx, UInt8[0])
    SHA.update!(ctx, read(old)); SHA.update!(ctx, UInt8[0])
  end
  for p in sort(packages)
    SHA.update!(ctx, codeunits(p)); SHA.update!(ctx, UInt8[0])
  end
  for name in sort!(collect(Facts.WELCOME_FILES))
    SHA.update!(ctx, codeunits(name)); SHA.update!(ctx, UInt8[0])
    SHA.update!(ctx, read(joinpath(PAGES, name))); SHA.update!(ctx, UInt8[0])
  end
  SHA.update!(ctx, codeunits(ladder_command))
  foreach(name -> SHA.update!(ctx, codeunits(name * "\0" * page_skill[name] * "\0")), sort!(collect(keys(page_skill))))
  bytes2hex(SHA.digest!(ctx))
end

"Where the app bundle's staged welcome files and sources live (Contents/Resources/bundle), or nothing outside a bundle"
bundle_dir() = begin
  app_res = normpath(joinpath(Sys.BINDIR, "..", "Resources", "bundle"))
  isdir(app_res) && return app_res
  env_res = get(ENV, "APP_BUNDLE_DIR", "")
  !isempty(env_res) && isdir(env_res) && return env_res
  nothing
end

"Read the raw bytes of a bundled welcome page or asset from Contents/Resources/bundle/welcome (or the source tree when unbundled)"
read_welcome_file(name) = begin
  res = bundle_dir()
  if res !== nothing
    f = joinpath(res, "welcome", name)
    isfile(f) && return read(f)
  end
  read(joinpath(PAGES, name))
end

"Copy welcome assets and pack bundled Kip sources as sources.tar.gz into `dest` for Contents/Resources/bundle"
stage_bundle!(dest) = begin
  welcome_dst = joinpath(dest, "welcome")
  for name in Facts.WELCOME_FILES
    out = joinpath(welcome_dst, name)
    mkpath(dirname(out))
    cp(joinpath(PAGES, name), out; force=true)
  end
  src_stage = mktempdir()
  try
    for (old, at) in source_map
      out = joinpath(src_stage, at)
      mkpath(dirname(out))
      cp(old, out; force=true)
    end
    tar = tar_program()
    run(`$tar -czf $(joinpath(dest, "sources.tar.gz")) -C $src_stage .`)
  finally
    rm(src_stage, recursive=true, force=true)
  end
  nothing
end

"The program that packs and unpacks tar files. Windows and a Mac have it in one place, and Linux in one of a few."
tar_program() = Sys.iswindows() ? joinpath(get(ENV, "SystemRoot", "C:\\Windows"), "System32", "tar.exe") :
                Sys.isapple() ? "/usr/bin/tar" : something(Sys.which("tar"), "/usr/bin/tar")

building && haskey(ENV, "APP_BUNDLE_DIR") && stage_bundle!(ENV["APP_BUNDLE_DIR"])

"Ladder's folder for its own files"
support() = Facts.support_dir()

"Write `text` to `file` unless it holds that already"
put(file, text) = (isfile(file) && read(file, String) == text) || (mkpath(dirname(file)); write(file, text))

"Write raw `bytes` to `file` unless it holds them already"
put_bytes(file, bytes::Vector{UInt8}) = (isfile(file) && read(file) == bytes) || (mkpath(dirname(file)); write(file, bytes))

"""
Write the pages and the source files into `dir`, and tell Kip to look there.
Returns the path of the welcome page. A page you changed is kept until a newer
version of the app has a page that's different from the one it wrote. A page
that an older version wrote, and this version doesn't have, is deleted unless
you changed it.

When `dir/.unpacked` already matches `UNPACK_STAMP` (normal launches after the
first launch of this version), skips reading and comparing the 350+ bundled
files on disk and only wires up Kip's in-memory paths.
"""
unpack(dir) = begin
  repos = joinpath(dir, "source")
  env = joinpath(dir, "env")
  builtin_env = joinpath(dir, "builtin-env")
  welcome = joinpath(dir, "Welcome")
  extensions = joinpath(welcome, "settings", "extensions")
  stamp = joinpath(dir, ".unpacked")
  fresh = isfile(stamp) && read(stamp, String) == UNPACK_STAMP &&
          isdir(repos) && isdir(welcome) &&
          isfile(joinpath(builtin_env, "Project.toml")) &&
          isfile(joinpath(welcome, "welcome.md"))
  if !fresh
    res = bundle_dir()
    tarball = res === nothing ? "" : joinpath(res, "sources.tar.gz")
    if isfile(tarball)
      mkpath(repos)
      # It gets no path, as the tar of Windows can't read one with letters that the system's old code page lacks
      run(pipeline(Cmd(`$(tar_program()) -xzf -`, dir=repos), stdin=tarball))
    else
      for (old, at) in source_map
        put_bytes(joinpath(repos, at), read(old))
      end
    end
    # Kip loads a registered package by name if its folder has a Project.toml with a name
    foreach(p -> put(joinpath(repos, p, "Project.toml"), "name = \"$(splitext(basename(p))[1])\"\n"), packages)
    # Kip gives the file's module `using Kip`, which looks for a package called Kip. `builtin-env`
    # lists Kip and every package baked into the app, while writable `env` stays clean for user
    # packages installed by extensions: see env.jl.
    put(joinpath(builtin_env, "Project.toml"), app_env_project(; registered=BUILTIN_REGISTERED))
    welcome_names = Set(Facts.WELCOME_FILES)
    for name in Facts.WELCOME_FILES
      data = read_welcome_file(name)
      Sys.isapple() || !endswith(name, ".md") || (data = Vector{UInt8}(LookMod.page_words(String(data))))
      file, was = joinpath(welcome, name), joinpath(dir, "written", name)
      # Leave a page alone if you changed it and this version's page is the one it wrote before
      (isfile(file) && isfile(was) && read(was) == data) && continue
      put_bytes(file, data)
      put_bytes(was, data)
    end
    # A page that moved, like a page of the settings, leaves the place that an older version wrote it to
    written_dir = joinpath(dir, "written")
    if isdir(written_dir)
      for (folder, _, names) in walkdir(written_dir), n in names
        was = joinpath(folder, n)
        name = replace(relpath(was, written_dir), '\\' => '/')
        name in welcome_names && continue
        file = joinpath(welcome, name)
        (!isfile(file) || read(file) == read(was)) && (rm(file, force=true); rm(was))
      end
    end
    # The command for the terminal is in a folder that the user's PATH can name, as the welcome page says
    command = joinpath(dir, "bin", Facts.PROGRAM)
    put(command, ladder_command)
    chmod(command, 0o755)
    # The page skill's files, which say what a page can show, are where Ladder tells each agent to read them
    foreach(name -> put(joinpath(Facts.skill_dir(dir), name), page_skill[name]), keys(page_skill))
    put(stamp, UNPACK_STAMP)
  end
  BUILTIN_PACKAGE_VERSIONS[] = BUILTIN_VERSIONS
  isdefined(@__MODULE__, :AppEnv) && (AppEnv.BUILTIN_PACKAGE_VERSIONS[] = BUILTIN_VERSIONS)
  mkpath(extensions)
  migrate_extensions!(repos, extensions)
  migrate_user_env!(env, builtin_package_uuids())
  repos_real = realpath(repos)
  for (old, at) in source_map
    file = joinpath(repos_real, at)
    Kip.modules[file] = Kip.modules[old]
    # A method names its file as it was on the Mac that built the app. This says where the file is here.
    SOURCE_FILES[old] = file
  end
  setglobal!(Kip, :repos, extensions)
  setglobal!(Kip, :fallback_repos, [repos])
  setglobal!(Kip, :refs, joinpath(dir, "refs"))
  # A file that the app wasn't built with, like one that defines a kind of block, is loaded from its
  # source. Kip compiles such a file with a Julia that the app doesn't have, so it's told not to try.
  ENV["KIP_FROZEN"] = "1"
  # Stack writable user `env` on top of read-only `builtin-env` so extensions can install community
  # packages without touching the built-in package list, and Kip resolves packages in `env`.
  activate_stacked_env!(env, builtin_env; include_global=false, kip_mod=Kip)
  welcome_real = realpath(welcome)
  for (name, file) in code_files
    real = joinpath(welcome_real, name)
    Kip.modules[real] = Kip.modules[file]
    # The code of a block of the welcome pages shows in the copy that's beside those pages, which a save loads again
    SOURCE_FILES[file] = real
  end
  pages_dir[] = welcome
  # The welcome page links to the page of your details for PDF forms
  PdfPageMod.profile_page!(joinpath(welcome, "settings", "pdf-profile.md"))
  joinpath(welcome, "welcome.md")
end

"""
Draw every part of each page in `dir`, and fail if a live block on one shows an
error. An editor only runs the blocks that are on screen, so this scrolls down
each page a screen at a time.
"""
check_pages(dir) = begin
  for name in Facts.WELCOME_PAGES
    empty!(problems)
    e = build_editor(joinpath(dir, name))
    w = if isempty(MiniFB.screens())
      Window(e; title="check", size=(1100px, 800px), screen=MiniFB.virtual_screen())
    else
      Window(e, title="check", size=(1100px, 800px))
    end
    try
      frame(w)
      for top in 0:600:ceil(Int, e.scroll.content_height.value)
        e.scroll.offset = px(top)
        frame(w); frame(w)
      end
      isempty(problems) || error("A live block in $name failed: ", join(unique(problems), "\n"))
    finally
      close(w)
    end
  end
  # A `result` block, like the welcome page's wall, runs its code in a task, and the last task
  # stays in LAST_RUN. Julia can't write a task into the app, so the build failed with "Task cannot be serialized".
  # The tasks of other work, like the note of a sleeping block, are in the list of `working!` till they've ended.
  work_ended(600) || error("The warm-up's code still ran after 10 minutes")
  LAST_RUN[] = nothing
  nothing
end

# An email for the warm-up, with the kinds of thing that email is made of: a table in a table, cells over two
# columns, a button, a float, a list, a picture that's written into it, and CSS for a narrow window
const WARM_EMAIL = """
<html><head><style>
body { margin: 0; background: #f4f4f4; font-family: -apple-system, 'Helvetica Neue', Arial, sans-serif }
.card { background: white; border: 1px solid #ddd; border-radius: 8px; box-shadow: 0 2px 6px rgba(0,0,0,.15) }
.btn { display: inline-block; background: linear-gradient(#2a7de1, #0a5cc2); color: white; padding: 10px 22px; border-radius: 6px; text-decoration: none }
h1 { font-size: 22px; margin: 0 0 12px } .muted { color: #777; font-size: 12px; line-height: 150% }
@media (max-width: 480px) { .wide { display: none } }
</style></head><body bgcolor="#f4f4f4">
<table width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding: 20px">
<table class="card" width="560" cellpadding="16" cellspacing="0" style="max-width: 100%"><tr><td colspan="2">
<h1>Your order has shipped 🎉</h1>
<p>Hello <b>Sam</b>, your order <a href="https://example.com/o/1">#1042</a> is on its way.<br>It should arrive by <i>Friday</i>, and you can <u>track it</u> at any time. <s>Thursday</s> <code>AB-12</code> x<sup>2</sup></p>
<img align="right" width="40" height="30" hspace="6" alt="A box" src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAIAAAA2iEnWAAAAFElEQVR4nGM8EaDBwMDAxAAGUAoAGLQBRuAULBsAAAAASUVORK5CYII=">
<ul><li>Timber screws, a box of 500</li><li>Decking oil, 4 L</li></ul><ol type="a"><li>First</li><li>Second</li></ol>
<blockquote style="border-left: 2px solid #ccc; margin: 0 0 0 8px; padding-left: 8px">A note from the shop, which is long enough to go onto a second line of the email when the window is narrow.</blockquote>
<pre>one  two</pre><hr></td></tr>
<tr bgcolor="#eef"><th align="left" width="70%">Item</th><th align="right">Price</th></tr>
<tr><td style="border-bottom: 1px dashed #ddd">Screws <span style="display:inline-block; padding: 2px 6px; background: #eee; border-radius: 3px">new</span></td><td align="right" valign="top">\$48.00</td></tr>
<tr><td colspan="2" align="center"><a class="btn" href="https://example.com/track">Track your order</a>
<div style="float: left; width: 80px; height: 20px; background: #cde"></div><div style="overflow: hidden; opacity: 0.8; position: relative">Beside it<span style="position: absolute; top: 0; right: 0">●</span></div>
<p class="muted wide" style="clear: both; text-align: center">You got this email because you ordered from us.</p></td></tr>
</table></td></tr></table></body></html>
"""

# And one that gives no background, so it gets colours for a dark theme: black words, a link, a list, words on white
# and a see-through picture with dark parts
const WARM_BARE = """
<p>Hi Jake, the <a href="https://example.com/quote">quote</a> is <span style="background: white">here</span>.</p><ul><li>One</li></ul>
<p style="color: #777; border-bottom: 1px solid #ddd">Sam</p><img width="40" height="30" src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEUlEQVR42mNgYGD4zwAFYAYAEv8B/7US0csAAAAASUVORK5CYII=">
"""

"The markup that makes a line of the warm-up's page draw another way: inline code that runs, inline code, a formula, links, a picture, bold, struck words, HTML, a table's cells and a to-do box"
const LINE_MARKS = ("!`", "`", "\$", "[[", "](", "![", "**", "~~", "<", "|", "[ ]", "[x]")

"""
Open a copy of the welcome page in a throwaway folder and send input to a
window that isn't on screen. While the app is built this compiles the code it
runs. `--self-test` runs it again inside the finished app, to check that code
is all still there.
"""
warm_up() = begin
  dir = mktempdir()
  write(joinpath(dir, "welcome.md"), read_welcome_file("welcome.md"))
  write(joinpath(dir, "notes.md"), "# Notes\n\nSome text.\n")
  e = build_editor(joinpath(dir, "welcome.md"))
  # A word that's spelt wrong adds items to the page's menu, and the clicks below count on where its items are
  e.spelling = false
  w = window!(e, title="warm up", size=(1100px, 800px))
  hold(keys) = foreach(k -> (w.keys |= k), keys)
  release(keys) = foreach(k -> (w.keys ⊻= k), keys)
  plat(k) = !Sys.isapple() && k == Keys.cmd ? Keys.ctrl : k
  press(k, mods...) = begin
    if !Sys.isapple() && mods == (Keys.cmd,) && k in (Keys.up, Keys.down)
      k = k == Keys.up ? Keys.home : Keys._end
    end
    ms = map(plat, mods)
    hold(ms); onkey(w, KeyPress{k}(0, w)); onkey(w, KeyRelease{k}(0, w)); release(ms); frame(w)
  end
  mouse(x, y) = (pos = Vec2{px}(px(x), px(y)); onmouse(w, MouseMove(pos, w)); w.mouse = pos; frame(w))
  click(x, y) = begin
    mouse(x, y)
    hold((Keys.mouse_left,)); onkey(w, KeyPress{Keys.mouse_left}(0, w))
    release((Keys.mouse_left,)); onkey(w, KeyRelease{Keys.mouse_left}(0, w))
    frame(w)
  end
  right_click(x, y) = begin
    mouse(x, y)
    hold((Keys.mouse_right,)); onkey(w, KeyPress{Keys.mouse_right}(0, w))
    release((Keys.mouse_right,)); onkey(w, KeyRelease{Keys.mouse_right}(0, w))
    frame(w)
  end
  frame(w)
  # Each set of colours and each font
  for theme in (:paper, :night, :sepia), font in (Sys.iswindows() ? ("Segoe UI", "Georgia") : ("Helvetica Neue", "Charter"))
    e.theme, e.font = theme, font
    restyle!(e)
    frame(w)
  end
  # Down the whole page a line at a time: through the table, the code, the live blocks and the sheet
  typed = Set{Any}()
  for _ in 1:length(e.buf.lines)
    press(Keys.down)
    # Type, go to the next cell and back, select and undo, in whatever the caret is in. That's done in the first
    # line of each kind. Another line like it compiles nothing more, and the typing in every line was most of the
    # time that a build took, since a build runs this four times.
    i = e.buf.caret[1]
    line, text = kinds(e.buf)[i], e.buf.lines[i]
    like = (line.kind, line.level, line.lang, map(mark -> occursin(mark, text), LINE_MARKS))
    like in typed && continue
    push!(typed, like)
    press(Keys.a); press(Keys.backspace)
    press(Keys.tab); press(Keys.tab, Keys.shft)
    press(Keys.right, Keys.shft); press(Keys.left)
    press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd)
  end
  # A new line at the end, a list and a new sheet
  press(Keys.down, Keys.cmd); press(Keys.enter)
  foreach(press, (Keys.minus, Keys.space, Keys.a, Keys.enter, Keys.enter))
  foreach(press, (Keys.tilde, Keys.tilde, Keys.tilde, Keys.s, Keys.h, Keys.e, Keys.e, Keys.t, Keys.enter))
  foreach(press, (Keys.a, Keys.tab, Keys.var"2", Keys.enter, Keys.b, Keys.tab, Keys.a, Keys.enter, Keys.enter))
  # Select the words of the line, make them bold and undo
  press(Keys.a, Keys.cmd); press(Keys.b, Keys.cmd); press(Keys.z, Keys.cmd); press(Keys.escape)
  # Bigger and smaller text, the sidebar and the file finder
  press(Keys.equal, Keys.cmd); press(Keys.minus, Keys.cmd); press(Keys.var"0", Keys.cmd)
  press(Keys.backslash, Keys.cmd); press(Keys.backslash, Keys.cmd)
  # The sidebar with the keyboard: ⌘⇧\ opens the folder's files in the tab of the file that shows. Then Return on a file.
  press(Keys.backslash, Keys.cmd, Keys.shft)
  for _ in 1:2
    press(Keys.right); press(Keys.down); press(Keys.right); press(Keys.down); press(Keys.left); press(Keys.left); press(Keys.down)
  end
  press(Keys.up); press(Keys.right); press(Keys.down); press(Keys.enter)
  press(Keys.backslash, Keys.cmd, Keys.shft); press(Keys.up); press(Keys.enter)
  # `pick` clicks the item of the menu with the name it's given, where the item is. An item that a tall
  # menu has scrolled out of the window is chosen with no click.
  items() = LadderMod.menu_words(LadderMod.open_menu(w))
  pick(name) = begin
    menu = LadderMod.open_menu(w)
    k = findfirst(it -> it.name == name && !it.off, menu.entries)
    k === nothing && error("The menu has no item called $name. Its items are ", join(items(), ", "))
    r = rect(menu.lines[k])
    y = r === nothing ? -1 : round(Int, (r.top + r.height / 2).value)
    0 < y < w.size[2].value - 10 ? click(round(Int, r.left.value) + 60, y) : (LadderMod.choose_item!(menu, name); frame(w))
  end
  # A click on a name in the sidebar, and on its icon. The files go back to the top of their scroll first. The
  # files are in the tab of the file that shows (⌘⇧\ opened them), and a file that a click opens gets a tab,
  # so the row is found again before each click.
  first_file() = begin
    e.slid = 0.0
    LadderMod.state_of(e, LadderMod.TabsState).files_at = 0.0
    LadderMod.files_scroll(e).offset = 0px
    frame(w)
    row = rect(LadderMod.file_tree(e).children[1].firstchild)
    round(Int, (row.top + row.height / 2).value)
  end
  click(60, first_file()); click(19, first_file())
  # The menu of a file: open it and click away, then rename the file and change your mind
  right_click(60, first_file()); click(700, 500)
  right_click(60, first_file()); pick("Rename")
  press(Keys.a); press(Keys.escape); press(Keys.escape)
  # The menu of the page: open it and click away, then add a block of each kind from its Insert menu.
  # A recording is left out, since it would record from the microphone while the app is built.
  right_click(500, 300); click(900, 600)
  blocks = [x[1] for x in INSERTS if x isa Tuple]
  for block in blocks
    block == "Recording" && continue
    right_click(500, 300); pick("Insert")
    # Front Matter is grey in a page that has it
    block in items() || (click(900, 600); continue)
    pick(block)
    # Type in the new block, press Return and type again, then undo it all
    press(Keys.a); press(Keys.enter); press(Keys.b)
    press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd)
  end
  # A line that holds a sound file shows a player, with a button that transcribes it. Every Mac has this sound.
  press(Keys.down, Keys.cmd); press(Keys.enter)
  foreach(c -> ontype(e, Typed(c, w)), "![A sound](/System/Library/Sounds/Glass.aiff)")
  press(Keys.enter)
  press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd)
  # A to-do item, then a click on its box to tick it
  right_click(500, 300); pick("Insert"); pick("To-do")
  press(Keys.a); press(Keys.up, Keys.cmd)
  x = e.origin[1] + 6px
  y = findfirst(y -> todo_at(e, (x, px(y))) !== nothing, 80:4:780)
  y === nothing || click(x.value, (80:4:780)[y])
  press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd); press(Keys.z, Keys.cmd)
  # Select All from the menu. Nothing here cuts, copies or pastes, so the clipboard stays as it was.
  right_click(500, 300); pick("Select All"); press(Keys.escape)
  press(Keys.backslash, Keys.cmd)
  frame(w)
  press(Keys.o, Keys.cmd); press(Keys.n); press(Keys.escape)
  # The command palette: its list, then the chip of its first command, Autosave, which is a switch. Space turns the switch
  # and runs nothing. Esc empties the bar, and Esc again closes it, so the page and the settings are as they were.
  press(Keys.p, Keys.cmd, Keys.shft); press(Keys.down); press(Keys.up); press(Keys.enter); press(Keys.space); press(Keys.escape); press(Keys.escape)
  # The project picker, then the page drawn for paper. A window that isn't on the screen shows no print panel.
  press(Keys.p, Keys.cmd); press(Keys.escape)
  press(Keys.p, Keys.cmd, Keys.opt)
  # The settings, in a tab of the window. A setting changes there, and ⌘, again shows the page that showed.
  showed = e.buf.path
  press(Keys.comma, Keys.cmd)
  issettings(e) || error("⌘, didn't show the settings in the window")
  was = e.theme
  theme!(e, :night); frame(w)
  theme!(e, was); frame(w)
  press(Keys.comma, Keys.cmd)
  e.buf.path == showed || error("⌘, didn't close the tab of the settings")
  # The mouse over the top bar's buttons, and a click and a drag on the page
  foreach(x -> mouse(x, 22), (50, 550, 1000, 1075))
  press(Keys.up, Keys.cmd)
  click(400, 200); click(400, 200); click(500, 400)
  # Something else changes the file while the page has a change that isn't saved, and the page keeps both
  press(Keys.down, Keys.cmd); press(Keys.enter)
  file = e.buf.path
  write(file, "A line from outside\n\n" * read(file, String))
  frame(w)
  e.buf.lines[1] == "A line from outside" || error("The page didn't take a change that was made to its file")
  # An agent waits for the page, and ⌘Return sends it. This process stands in for the agent's
  # script, and the files that the two talk through go in a folder of their own.
  Agent.place[] = mktempdir()
  write(joinpath(Agent.place[], "$(getpid()).wait"), realpath(file) * "\nthe agent\n")
  forget_waiters!(e)
  frame(w)
  press(Keys.enter, Keys.cmd)
  isfile(joinpath(Agent.place[], "$(getpid()).sent")) || error("The page wasn't sent to the agent that waited for it")
  rm(Agent.place[], recursive=true)
  Agent.place[] = ""
  forget_waiters!(e)
  # The app's own update: a look for a newer version, and a download that finds no file. Both read this
  # folder, so nothing goes over a network, and they leave the app and its own folder alone.
  if Sys.isapple()
    write(joinpath(dir, "latest.txt"), "version=2.0.0\nfile=none.zip\nsha256=$(repeat('0', 64))\n")
    u = Update.Updater(dir, v"1.0.0", feed="file://" * joinpath(dir, "latest.txt"), dir=joinpath(dir, "update"), rule="anchor apple", register="/usr/bin/true")
    Update.tick!(u)
    Update.finish!(u)
    u.newest == v"2.0.0" || error("The app didn't read which version is the newest")
    (u.staged === nothing && startswith(Update.says(u), "The download of Ladder 2.0.0 stopped.")) || error("A download with no file didn't fail: ", Update.says(u))
    Update.label(u) == "Get Ladder 2.0.0" || error("The app didn't offer the newer version after its download failed")
    Update.quit!(u) && error("A quit started an update with no new version ready")
  else
    # Windows and Linux read the signature of latest.txt before they believe it, and this one has none
    DeveloperMod.works() || error("The app can't read the certificate that an update must have")
    write(joinpath(dir, "latest.txt"), "version=2.0.0\n")
    u = Update.Updater(dir, v"1.0.0", feed=(Sys.iswindows() ? "file:///" : "file://") * replace(joinpath(dir, "latest.txt"), '\\' => '/'), dir=joinpath(dir, "update"), rule=DeveloperMod.TEAM)
    Update.tick!(u)
    Update.finish!(u)
    (u.newest === nothing && occursin("didn't sign", Update.says(u))) || error("The app believed a latest.txt that nobody signed: ", Update.says(u))
    Update.quit!(u) && error("A quit started an update with no new version ready")
  end
  # An email as it was sent: its HTML laid out as a page, once as a page of today's kind and once as an old one,
  # with the mouse over it, a drag that selects its words, a bigger text size, and its words a level down. It
  # asks the web for nothing, and nothing is copied.
  for (name, doctype) in (("new.eml", "<!DOCTYPE html>"), ("old.eml", ""))
    mail = joinpath(dir, name)
    write(mail, "From: Sam Lee <sam@example.com>\r\nTo: you@example.com\r\nSubject: Warm up\r\nDate: Sat, 14 Nov 2026 09:32:00 +1100\r\n" *
                "MIME-Version: 1.0\r\nContent-Type: text/html; charset=utf-8\r\n\r\n" * doctype * WARM_EMAIL)
    open!(e, mail)
    e.plain && level!(e)
    frame(w); frame(w)
    sent = e.nodes[:sent_email]
    (sent.shown !== nothing && length(sent.shown.page.links) == 2 && !isempty(sent.shown.page.words)) || error("An email wasn't laid out as it was sent")
    mouse(400, 300); mouse(500, 420)
    hold((Keys.mouse_left,)); onkey(w, KeyPress{Keys.mouse_left}(0, w)); mouse(650, 470)
    release((Keys.mouse_left,)); onkey(w, KeyRelease{Keys.mouse_left}(0, w)); frame(w)
    press(Keys.a, Keys.cmd); press(Keys.escape)
    press(Keys.equal, Keys.cmd); press(Keys.var"0", Keys.cmd)
    level!(e); frame(w); level!(e); frame(w)
  end
  # An email that gives no background, on the page of the dark theme
  bare = joinpath(dir, "bare.eml")
  write(bare, "From: Sam Lee <sam@example.com>\r\nTo: you@example.com\r\nSubject: Warm up\r\nDate: Sat, 14 Nov 2026 09:32:00 +1100\r\n" *
              "MIME-Version: 1.0\r\nContent-Type: text/html; charset=utf-8\r\n\r\n" * WARM_BARE)
  theme!(e, :night)
  open!(e, bare)
  e.plain && level!(e)
  frame(w); frame(w)
  (e.nodes[:sent_email].shown !== nothing && e.nodes[:sent_email].shown.paper === nothing) || error("An email with no background wasn't on the theme's page")
  theme!(e, was); frame(w)
  # A page from the web, of a site that you don't trust: its sums, its sheet and its live block run in the sandbox,
  # which stops the live block's harmful call. The page is a file of a browser folder of the warm-up's own.
  BROWSER_FOLDER[] = joinpath(dir, "Browser")
  web = joinpath(mkpath(joinpath(BROWSER_FOLDER[], "warm.example.com")), "sums.md")
  victim = joinpath(dir, "keep.txt")
  write(victim, "keep")
  write(web, "# Sums\n\nSay !`n = 6` and so !`twice = 2n`.\n\n```sheet\nA = 1 to 3\nB = A * n\n```\n\n```ui\nrm($(repr(victim)))\n```\n\n```ui\ngone() = rm($(repr(victim)))\ngone()\n```\n\n```ui\n@use \"github.com/jkroso/UI.jl/Interface/save\" save_png\nsave_png($(repr(victim)), Text(\"a\"), (20, 20))\n```\n")
  open!(e, web)
  frame(w); frame(w)
  (sandboxed(web) && sum_shown(e, "twice = 2n", 1) == ("12", false)) || error("A page from the web didn't run its sums in the sandbox")
  isfile(victim) || error("The sandbox let a page from the web delete a file")
  read(victim, String) == "keep" || error("The sandbox let a page from the web change a file")
  # The app keeps each package under its commit, where the source has it in a folder of its own name
  outside = [p for (p, m) in Kip.modules if basename(p) in ("save.jl", "FS.jl", "Recorder.jl", "objc.jl", "fetch.jl") && GuardMod.open_module(m)]
  isempty(outside) || error("The sandbox lets a page from the web use ", join(outside, ", "))
  BROWSER_FOLDER[] = ""
  empty!(SANDBOX_ASKS)
  # Settings, pinned title path, and reopening the last place: all run on startup
  open!(e, joinpath(dir, "welcome.md"))
  was_settings = SETTINGS_FILE[]
  SETTINGS_FILE[] = joinpath(dir, "settings")
  e.remember = true
  save_settings!(e)
  load_settings!(e)
  e.remember = false
  SETTINGS_FILE[] = was_settings
  e.pinned = true; frame(w); frame(w); e.pinned = false; frame(w)
  was_place = PLACE_FILE[]
  PLACE_FILE[] = joinpath(dir, "place")
  keep_place!(e)
  kept = take_place!()
  PLACE_FILE[] = was_place
  if kept !== nothing
    e2 = place_editor(kept)
    w2 = window!(e2, title="warm place", size=(1100px, 800px))
    put_place!(e2, kept)
    frame(w2)
    close(w2)
  end
  # Warm up the crash logger so formatting and writing crash.log is compiled into the app
  crash_file = joinpath(dir, "crash.log")
  log_crash!(ErrorException("warm"), backtrace(); path=crash_file, version=APP_VERSION,
             args=["warm"], context=crash_context(editors), io=nothing)
  isfile(crash_file) || error("The crash logger didn't write a crash log")
  # The app is built with the list of windows as the warm-up leaves it, so it must leave none
  close(w)
  isempty(editors) || error("A window that closed is still in the list of the windows that are open")
  try rm(dir, recursive=true, force=true) catch end   # Windows keeps a file that something still reads
end

"""
Show a terminal's file in a window that isn't on screen. While the app is
built, the file has text and no shell runs, so this compiles the code that
reads the text and draws it. With `shell`, the file is empty, so a shell
starts in it, and this types a line and waits for what the shell writes.
`--self-test` does that inside the finished app, to check that a program runs
there and that its output is read.
"""
check_terminal(; shell=false) = begin
  dir = mktempdir()
  path = joinpath(dir, "work.vt")
  write(path, shell ? "" : "\e[1;31mred\e[0m \e[4munder\e[0m ╭─╮ ║ ░ 界 é\r\nplain")
  was = Terms.USUAL[]
  Terms.USUAL[] = Sys.iswindows() ? ["powershell.exe", "-NoLogo", "-NoProfile"] : ["/bin/sh"]   # a shell that reads none of the settings of whoever builds the app
  e = build_editor(path)
  w = window!(e, title="terminal", size=(700px, 400px))
  frame(w); frame(w)
  v = e.nodes[(:term, path)]
  wrote = !shell
  if shell
    foreach(c -> ontype(w, Typed(c, w)), "echo ok-\$((40+2))")
    onkey(w, KeyPress{Keys.enter}(0, w))
    began = time()
    while !wrote && time() - began < 30
      sleep(0.02)
      frame(w)
      wrote = occursin("ok-42", Terms.Screens.words(v.term))
    end
  end
  close(w)
  Terms.USUAL[] = was
  # Windows keeps the folder of a shell that hasn't ended yet
  try rm(dir, recursive=true, force=true) catch end
  wrote || error("A shell in a terminal's file wrote nothing")
  isempty(editors) || error("A window that closed is still in the list of the windows that are open")
end

"Check that Windows and Linux put letters together as their font says, with the libraries that come with the app"
check_letters() = begin
  Sys.isapple() && return
  HarfBuzzMod.open!() || error("The app didn't find its libraries for placing letters")
  font = MiniFBSkia.SkiaFont(Sys.iswindows() ? "Arial" : "sans-serif", 40f0)
  MiniFBSkia.measure_width(font, "AV") > 0 && MiniFBSkia.measure_width(font, "fi") > 0 || error("Letters have no width")
  nothing
end

"Check that the app reads a PDF file, draws it, fills in its form and locks it with a password. Windows and Linux do that with a library that comes with the app."
check_pdf() = begin
  dir = mktempdir()
  form, filled = joinpath(dir, "form.pdf"), joinpath(dir, "filled.pdf")
  PdfBridgeMod.make_test_form(form)
  doc = PdfBridgeMod.inspect(form)
  only(filter(f -> f.name == "full_name", doc.fields)).value = "Ada Lovelace"
  PdfBridgeMod.save_pdf(form, filled, doc; user_password="key")
  PdfBridgeMod.inspect(filled).locked || error("A PDF file with a password opened without it")
  again = PdfBridgeMod.inspect(filled; password="key")
  only(filter(f -> f.name == "full_name", again.fields)).value == "Ada Lovelace" || error("A PDF file doesn't have what was written in its form")
  PicturesMod.pdf_pages(form) == 2 || error("A PDF file of 2 pages has $(PicturesMod.pdf_pages(form))")
  drawn = PicturesMod.pdf_part(form, 1, 1.0, 0, 0, 612, 792)
  (drawn !== nothing && any(c -> c & 0xffffff == 0, drawn)) || error("The app drew no words on the page of a PDF file")
  try rm(dir, recursive=true, force=true) catch end
  nothing
end

"True in an app whose image is a file of its own (APP_FORM=image in bundle.jl), with Julia's own starter beside the app's. Only that app can compile a cache."
can_cache() = begin
  exe, ext = Sys.iswindows() ? ("julia.exe", ".dll") : ("julia", Sys.isapple() ? ".dylib" : ".so")
  isfile(joinpath(Sys.BINDIR, exe)) && endswith(unsafe_string(Base.JLOptions().image_file), ext)
end

include("ext_cache.jl")
include("learned.jl")

ext_cache_dir() = joinpath(support(), "ext-cache")
learned_dir() = joinpath(support(), "learned")

"The packages that hold the compiled extensions that the startup page's `code` loads"
ext_packages(code::AbstractString) = begin
  depot, out = joinpath(ext_cache_dir(), "depot"), Base.PkgId[]
  for dir in ext_dirs_in_code(code)
    resolved = resolve_ext_cache(dir, UNPACK_STAMP)
    resolved !== nothing && _has_ext_cache(depot, resolved[2]) && push!(out, resolved[2])
  end
  out
end

"Load the machine code that the app has learned, with the extensions that the startup page's `code` loads"
load_learned_code!(code::AbstractString) = load_learned!(learned_dir(), UNPACK_STAMP, ext_packages(code), ext_cache_dir())

"Compile what the app has learned since, in the background, and use it now when the extensions came from their caches"
learn_code!(code::AbstractString) = begin
  exts = ext_packages(code)
  learn!(learned_dir(), UNPACK_STAMP, exts, ext_cache_dir()) || return nothing
  all(x -> haskey(Base.loaded_modules, x), exts) || return nothing
  load_learned!(learned_dir(), UNPACK_STAMP, exts, ext_cache_dir())
  nothing
end

preload_startup_exts!(code::AbstractString) = begin
  cache_root = ext_cache_dir()
  for dir in ext_dirs_in_code(code)
    preload_ext_cache!(cache_root, dir, UNPACK_STAMP)
  end
  nothing
end

build_startup_exts!(code::AbstractString) = begin
  cache_root = ext_cache_dir()
  active = Set{String}()
  for dir in ext_dirs_in_code(code)
    build_ext_cache!(cache_root, dir, UNPACK_STAMP, LadderMod)
    resolved = resolve_ext_cache(dir, UNPACK_STAMP)
    resolved === nothing && continue
    push!(active, resolved[2].name)
  end
  isempty(active) || prune_stale_ext_caches!(cache_root, active)
  nothing
end

"""
Precompile what the window of `system`, MiniFB's module for Windows or for
Linux, does from its first frame on. Each kind of event has a method of its own.
"""
precompile_windows(system::Module) = begin
  shared = system.Shared
  native = shared.Native{system.System}
  for f in (:show!, :redraw, :shut!, :close!, :front!, :is_focused, :should_close, :framebuffer_size, :clipboard,
            :make_context_current, :drag_by_mouse!, :cursor_pos, :getscreen)
    precompile(getglobal(system, f), (Window,))
  end
  for f in (:init!, :screens, :primary_screen, :poll_events, :drain_events!, :wait_events, :has_pending_events, :clipboard,
            :wake!, :wait_animating, :terminate!, :cmd_sides)
    precompile(getglobal(system, f), ())
  end
  precompile(system.wait_events, (Float64,))
  precompile(system.set_dark!, (Window, Bool))
  precompile(system.set_animating!, (Bool,))
  precompile(system.clipboard!, (String,))
  precompile(system.apply_title!, (Window, String))
  precompile(system.apply_cursor!, (Window, MiniFB.Cursor))
  precompile(system.apply_size!, (Window, Vec2{px}))
  precompile(system.apply_position!, (Window, Vec2{px}))
  precompile(system.set_ime_rect!, (Window, px, px, px, px))
  precompile(shared.tell!, (shared.Event,))
  precompile(shared.tell_windows!, ())
  for kind in (:key, :text, :move, :button, :leave, :scroll, :pinch, :resize, :place, :scale, :focus, :close, :files, :stale)
    precompile(shared.tell!, (Window, native, shared.Event, Val{kind}))
  end
  if system === MiniFB.X11
    precompile(system.wait_for_input, (Float64,))
    precompile(system.hear!, (Ptr{UInt8},))
    for f in (:hear_place!, :hear_message!, :typed)
      precompile(getglobal(system, f), (system.Server, native, Ptr{UInt8}))
    end
    precompile(system.hear_key!, (system.Server, native, Ptr{UInt8}, Bool))
    precompile(system.hear_input!, (system.Server, Ptr{UInt8}))
  else
    precompile(system.wait_for_message, (UInt32, Bool))
    precompile(system.hear, (native, UInt32, UInt, Int))
  end
end

"""
Precompile the startup, real-window (MiniFB/Skia GPU), extension-cache,
and extension-registration paths that `warm_up()`'s headless window doesn't
reach, so the built app opens without first-launch JIT stalls.
"""
warm_up_startup() = begin
  # String/path/TOML helpers hit early in `open_ladder` and `open_editor`
  joinpath("a", "b", "c", "d")
  joinpath("a", "b", "c", "d", "e")
  joinpath("a", "b", "c", SubString("d"))
  toml_inline(Dict("a" => "1", "b" => "2"))
  filter(!isempty, ("a", "b"))
  join(("a", "b"), "\n")
  join(filter(!isempty, ("a", "b")), "\n")
  can_cache()
  # Exercise `ext_cache.jl` AST scanning, graph walking, cache-id hashing, and resolution on a mock `.lad`
  dir = mktempdir()
  try
    lad = joinpath(dir, "WarmExt.lad")
    mkpath(lad)
    write(joinpath(lad, "dep.jl"), "const VAL = 1\nexport VAL\n")
    write(joinpath(lad, "view.jl"), """
@use "./dep" exports...
@use "github.com/jkroso/MiniFB.jl"... onscroll
using Dates
warm_tick!(e) = nothing
start(L::Module) = (L.EACH_FRAME[:warm_ext] = warm_tick!; nothing)
export start
""")
    write(joinpath(lad, "main.jl"), "@use \"./view\" exports...\nexport start\n")
    write(joinpath(dir, "Project.toml"), "[deps]\n")
    write(joinpath(dir, "Manifest.toml"), "manifest_format = \"2.0\"\n[deps]\n")
    ext_cache_ready(lad)
    g = ext_graph(lad)
    g === nothing || ext_cache_id(g.dir, g.order, UNPACK_STAMP; pkgs=g.pkgs, user_env=dir, externals=g.externals)
    resolve_ext_cache(lad, UNPACK_STAMP; user_env=dir)
    preload_ext_cache!(joinpath(dir, "cache"), lad, UNPACK_STAMP; user_env=dir)
    precompile(preload_startup_exts!, (String,))
    precompile(build_startup_exts!, (String,))
    precompile(_extract_pkg_name, (Symbol,))
    precompile(_extract_pkg_name, (Expr,))
    precompile(AppEnv.ensure_ext_deps!, (String,))
    precompile(Core.kwcall, (NamedTuple{(:user_env, :pkg_lock, :on_status), Tuple{String, ReentrantLock, Nothing}}, typeof(AppEnv.ensure_ext_deps!), String))
    # Exercise startup page parsing, async startup, bar_parts, and extension registration helpers
    sp_mod = parentmodule(LadderMod.startup_extensions)
    sp_mod.extract_lad_specs("@use \"github.com/jkroso/Mail.lad\" => Mail\nMail.start(Ladder)\n")
    was_startup = STARTUP_FOLDER[]
    STARTUP_FOLDER[] = joinpath(dir, "startup")
    mkpath(STARTUP_FOLDER[])
    write(startup_page(), "# Home\n\n```julia\nconst _warm_ok = 1\n```\n")
    sp_mod.startup_cache_code(startup_page())
    LadderMod.Folders.write_page(joinpath(dir, "ignored.md"), String[])
    e = build_editor(startup_page())
    e.size = LadderMod.paper_window(LadderMod.screen_room(), e.side)
    w = window!(e, title="warm startup", size=e.size)
    LadderMod.BAR_PARTS[:_warm_bar] = _ -> ()
    try
      LadderMod.bar_parts(e)
      LadderMod.STARTUP_LOADING[] = true
      LadderMod.bar_parts(e)
      LadderMod.STARTUP_LOADING[] = false
      frame(w)
    finally
      LadderMod.STARTUP_LOADING[] = false
      delete!(LadderMod.BAR_PARTS, :_warm_bar)
    end
    # Exercise MiniFB.to_draw() and wait_for_input() generator paths with a real Window registered
    push!(MiniFB.windows, w)
    try
      MiniFB.to_draw()
      w.wake = 0.05
      now = time()
      minimum((get(MiniFB.drawn, objectid(win), now) + win.wake - now for win in MiniFB.windows if win.wake > 0), init=Inf)
      w.wake = 0.0
    finally
      filter!(!=(w), MiniFB.windows)
    end
    # Exercise extension registration hooks (`add_insert!`, `add_command!`, `register_language!`) and restore
    was_inserts = copy(INSERTS)
    cmd_mod = parentmodule(LadderMod.add_insert!)
    ins_menu = last(cmd_mod.PAGE_MENU[findfirst(x -> x isa Pair && first(x) == "Insert", cmd_mod.PAGE_MENU)])
    was_menu = copy(ins_menu)
    try
      LadderMod.add_insert!("_WarmBlock", ["```_warm", "", "```"], (2, 0))
    finally
      empty!(INSERTS); append!(INSERTS, was_inserts)
      empty!(ins_menu); append!(ins_menu, was_menu)
    end
    precompile(Core.kwcall, (NamedTuple{(:name, :group, :title), Tuple{Symbol, String, String}}, typeof(LadderMod.add_command!), Function))
    precompile(Core.kwcall, (NamedTuple{(:name, :title, :group), Tuple{Symbol, String, String}}, typeof(LadderMod.add_command!), Function))
    hl_mod = parentmodule(LadderMod.register_language!)
    warm_lang = LadderMod.Language("if", "")
    for names in ("_warm1", ("_warm2",), ("_warm3", "_warm4"), ("_warm5", "_warm6", "_warm7", "_warm8", "_warm9"))
      LadderMod.register_language!(names, warm_lang)
    end
    for k in ("_warm1", "_warm2", "_warm3", "_warm4", "_warm5", "_warm6", "_warm7", "_warm8", "_warm9")
      delete!(hl_mod.LANGUAGES, k)
    end
    # Exercise `run_startup!` and precompile `start_startup_async!` without spawning network/update tasks during build
    run_startup!(startup_page())
    precompile(LadderMod.start_startup_async!, (String,))
    precompile(Core.kwcall, (NamedTuple{(:active,), Tuple{String}}, typeof(LadderMod.start_startup_async!), String))
    precompile(Core.kwcall, (NamedTuple{(:active, :defer), Tuple{String, Bool}}, typeof(LadderMod.start_startup_async!), String))
    frame(w)
    LadderMod.STARTUP_TASK[] = nothing
    LadderMod.quit_editor(e)
    close(w)
    STARTUP_FOLDER[] = was_startup
    STARTUP[] = ("", 0.0)
  finally
    rm(dir; recursive=true, force=true)
  end
  # Precompile real-window MiniFB / Skia GPU / event-loop signatures without opening an onscreen window
  precompile(MiniFB.show!, (Window,))
  precompile(MiniFB.draw!, (Window,))
  precompile(MiniFB.redraw, (Window,))
  precompile(MiniFB.to_draw, ())
  precompile(MiniFB.wait_for_input, ())
  precompile(MiniFB.wait_events, (Float64,))
  precompile(MiniFB.wait_events, ())
  precompile(MiniFB.shut!, (Window,))
  precompile(MiniFB.drop_gpu!, (Window,))
  precompile(MiniFB.onopen, (Window,))
  precompile(MiniFB.onclose, (Window,))
  precompile(MiniFB.onbuffer_resize, (Window, Tuple{Int, Int}))
  precompile(MiniFB.onbuffer_resize, (Window, NamedTuple{(:width, :height), Tuple{Int32, Int32}}))
  precompile(MiniFB.initial_pos, (Vec2{px}, NamedTuple{(:left, :top, :right, :bottom), NTuple{4, Int32}}, NamedTuple{(:x, :y, :width, :height), NTuple{4, Int64}}, Tuple{Float32, Float32}))
  precompile(MiniFB.on_focus!, (Window, Function))
  precompile(MiniFB.on_closing!, (Window, Function))
  precompile(MiniFB.set_ime_rect!, (Window, px, px, px, px))
  precompile(MiniFB.cmd_sides, (Window,))
  precompile(MiniFB.is_focused, (Window,))
  precompile(MiniFB.front!, (Window,))
  if Sys.isapple()
    precompile(MiniFB.MacOS.show!, (Window,))
    precompile(MiniFB.MacOS.redraw, (Window,))
    precompile(MiniFB.MacOS.shut!, (Window,))
    precompile(MiniFB.MacOS.drain_events!, ())
    precompile(MiniFB.MacOS.dispatch_event!, (MiniFB.MacOS.MacEvent, String))
    precompile(MiniFB.MacOS.modifiers!, (Window, UInt32))
  else
    precompile_windows(Sys.iswindows() ? MiniFB.Win32 : MiniFB.X11)
  end
  precompile(MiniFBSkia.gpu!, (Window,))
  precompile(MiniFBSkia.make_gpu_surface!, (MiniFBSkia.GPU, Tuple{Int, Int}))
  precompile(MiniFBSkia.draw_with_gpu, (Function, MiniFBSkia.GPU, Window))
  precompile(Base.isopen, (Window,))
  precompile(Base.:(&), (Keys, Keys))
  precompile(Base.indexed_iterate, (Vec2{Float32}, Int))
  precompile(Base.indexed_iterate, (Vec2{Float32}, Int, Int))
  precompile(Libdl.dlsym, (Ptr{Cvoid}, Symbol))
  precompile(LadderMod.fills_screen, (Window,))
  precompile(UIDraw.emit, (EditorTypeMod.Editor, MouseMove))
  # Precompile KeyPress/KeyRelease dispatch across every mapped key so typing or pressing any shortcut
  # never JIT-stalls (~35-60ms/key) in Editor, TextInput, or interactive widgets.
  key_widgets = (
    EditorTypeMod.Editor, TextInput, TitlePathMod.TitleSearch, TermViewMod.TerminalView,
    FolderTableMod.FolderTable, ImageViewMod.ImageView, VideoViewMod.VideoView,
    WebBrowserMod.Browser, EmailViewMod.SentPage, PdfViewMod.PDFEditorView,
    JsonViewMod.JSONTree, MenuMod.MenuCard,
  )
  for k in unique!(vcat(collect(values(MiniFB.MacOS.MAC_KEYMAP)), collect(values(MiniFB.GLFWBackend.keymap))))
    precompile(KeyPress{k}, (Int, Window))
    precompile(KeyRelease{k}, (Int, Window))
    precompile(MiniFB.onkey, (Window, KeyPress{k}))
    precompile(MiniFB.onkey, (Window, KeyRelease{k}))
    for WT in key_widgets
      try precompile(UIDraw.on, (WT, KeyPress{k})) catch end
    end
  end
  precompile(UIDraw.emit, (EditorTypeMod.Editor, KeyPress{Keys.cmd}))
  precompile(UIDraw.emit, (EditorTypeMod.Editor, KeyRelease{Keys.cmd}))
  # The card of the words under the mouse while ⌘ is held. ⌘ and a number, to show a tab, reaches it too.
  precompile(LadderMod.peek!, (EditorTypeMod.Editor, Window, Tuple{Int,Int,Int}))
  # The line under a tab's name, while the tabs under one that closed slide up. Its folder and branch come
  # from fields that Julia doesn't know the type of, and ⌘W on a tab with a branch compiled it.
  for B in (LadderMod.GitBranch, Nothing), F in (LadderMod.TabFiles, Nothing)
    precompile(Core.kwcall, (NamedTuple{(:branch, :gone),Tuple{B,Float64}}, typeof(LadderMod.tab_line), EditorTypeMod.Editor, String, String, F))
  end
  # Precompile every registered command closure (`COMMANDS`) and built-in `BUTTONS` spec closure
  for c in values(LadderMod.COMMANDS)
    try precompile(c.run, (EditorTypeMod.Editor, Window, Bool)) catch end
  end
  for spec in values(LadderMod.BUTTONS)
    spec isa EditorTypeMod.ButtonSpec || continue
    for fn in (spec.run, spec.tip, spec.off, spec.on, spec.busy)
      try precompile(fn, (EditorTypeMod.Editor,)) catch end
    end
  end
  # Precompile all non-parametric widget key handlers once (instead of per-key)
  try
    precompile(VideoViewMod.video_key!, (VideoViewMod.VideoView, Window, Keys))
    precompile(ImageViewMod.image_key!, (ImageViewMod.ImageView, Window, Keys))
    precompile(WebBrowserMod.browser_keydown!, (WebBrowserMod.Browser, Window, Keys, Bool))
    precompile(WebBrowserMod.browser_keyup!, (WebBrowserMod.Browser, Window, Keys))
    precompile(TermViewMod.terminal_key!, (TermViewMod.TerminalView, Window, Keys))
    precompile(TitlePathMod.title_search_key!, (TitlePathMod.TitleSearch, Window, Keys))
    precompile(TitlePathMod.close_title_search!, (EditorTypeMod.Editor, Window))
    precompile(FolderTableMod.folder_table_key!, (FolderTableMod.FolderTable, Window, Keys))
    precompile(DesktopPageMod.desktop_key!, (DesktopPageMod.AbstractDesktop, Window, Keys))
    precompile(TabsMod.tabs_drop_key!, (TabsMod.TabsDrop, Window, Keys))
    precompile(CommandsMod.key_row_press!, (CommandsMod.KeyRow, Window, Keys))
    precompile(EmailHeadMod.email_head_key!, (EmailHeadMod.EmailHead, Window, Keys))
    precompile(EmailViewMod.sent_page_key!, (EmailViewMod.SentPage, Window, Keys))
    precompile(MacFoldersMod.filelist_key!, (MacFoldersMod.FileList, Window, Keys))
    precompile(MacFoldersMod.tiles_key!, (MacFoldersMod.TilesView, Window, Keys))
    precompile(SketchViewMod.sketch_area_key!, (SketchViewMod.SketchArea, Window, Keys))
    precompile(TakeoffViewMod.plan_area_key!, (TakeoffViewMod.PlanArea, Keys))
    precompile(FormViewMod.form_control_key, (Window, Keys))
    precompile(ScheduleViewMod.chart_area_key!, (ScheduleViewMod.ChartArea, Keys))
    precompile(CanvasViewMod.canvas_area_key!, (CanvasViewMod.CanvasArea, Window, Keys))
    precompile(CanvasViewMod.canvas_view_key!, (CanvasViewMod.CanvasView, Window, Keys))
    precompile(TimelogViewMod.time_field_key!, (TimelogViewMod.TimeField, Window, Keys))
  catch end
  # Precompile menu, sheet, terminal, agent recall/session, sleep, and common FS.File{:ext} paths
  try
    precompile(MenuMod.open_menu!, (Window, Vector{MenuMod.MenuItem}))
    precompile(MenuMod.menu_list, (Vector{Any},))
    precompile(SheetMod.assign!, (Module, Vector{Pair{Symbol, Any}}))
    precompile(SheetMod.setglobals!, (Module, Vector{Pair{Symbol, Any}}))
    for ET in (MethodError, UndefVarError, BoundsError, DomainError, DivideError, ArgumentError, ErrorException)
      precompile(SheetMod.problem, (ET,))
    end
    precompile(FileMenuMod.new_terminal!, (EditorTypeMod.Editor, FS.Directory))
    precompile(TermViewMod.caret_look, (TermViewMod.TerminalView, Terms.Screens.Terminal))
    precompile(UIAbstract.blur!, (TermViewMod.TerminalView,))
    precompile(UIAbstract.blur!, (PdfViewMod.PDFCanvas,))
    precompile(AgentRecallMod.said_before, (String, String))
    precompile(AgentRecallMod.keep_said!, (String, String, String))
    precompile(AgentSessionMod.by_turns, (String,))
    precompile(Core.kwcall, (NamedTuple{(:agent, :dir, :page, :turns, :model, :mode), NTuple{6, Any}}, typeof(AgentSessionMod.AgentSession)))
    precompile(Core.kwcall, (NamedTuple{(:agent, :dir, :page, :turns, :model, :mode), Tuple{String, String, String, Bool, String, String}}, typeof(AgentSessionMod.AgentSession)))
    precompile(EditorTypeMod.owner_key!, (AgentPaneMod.PaneField, EditorTypeMod.Editor, Window, Keys, Nothing, Bool))
    precompile(AgentPaneMod.on_edge, (EditorTypeMod.Editor, Int))
    precompile(CodeNavMod.definition, (EditorTypeMod.Editor, Tuple{Int, Int}))
    precompile(CodeNavMod.go_to_definition!, (EditorTypeMod.Editor,))
    precompile(SleepMod.note_path, (String, String, Int, String))
    precompile(SleepMod.picture_look, (EditorTypeMod.Editor,))
    precompile(SleepMod.read_note, (String,))
    precompile(SleepMod.wake!, (SleepMod.Sleeper, Symbol))
    precompile(SleepMod.forget_sleepers!, (EditorTypeMod.Editor, String))
    precompile(SleepMod.sleepers_tick!, (EditorTypeMod.Editor,))
    precompile(SleepMod.snap_blocks!, (EditorTypeMod.Editor, Window))
    precompile(SleepMod.start_name, (Symbol,))
    precompile(SleepMod.start_named, (String,))
    precompile(SleepMod.blocks_start!, (EditorTypeMod.Editor, Symbol))
    precompile(LadderMod.Folders.write_page, (String, Vector{String}))
    for ext in (:md, :jl, :txt, :json, :csv, :tsv, :pdf, :png, :jpg, :jpeg, :gif, :webp, :svg,
                :html, :css, :js, :ts, :tsx, :py, :rs, :go, :c, :h, :cpp, :swift, :sh, :zsh,
                :toml, :yml, :yaml, :xml, :log, :plist, :zip, :db, :eml, :vt, :sc, :typ, :mp4, :m4a)
      FT = FS.File{ext}
      precompile(FT, (FSPath.AbsolutePath, FS.Directory))
      precompile(FT, (FSPath.AbsolutePath, GitPageMod.GitDirectory))
      precompile(Base.getproperty, (FT, Symbol))
      precompile(Base.setindex!, (Dict{String, FS.FSObject}, FT, String))
    end
  catch end
  if isdefined(LadderMod, :OutlinePane)
    precompile(UIDraw.emit, (LadderMod.OutlinePane, MouseMove))
    precompile(UIDraw.ishovered, (LadderMod.OutlinePane,))
    precompile(UIAbstract.same, (LadderMod.OutlinePane, EditorTypeMod.TopBar))
  end
  # Precompile MiniFB event-loop closures (`to_draw`/`wait_for_input`) and autosave/startup closures
  world = Base.get_world_counter()
  for mod in unique((MiniFB, parentmodule(MiniFB.to_draw)))
    for nm in names(mod; all=true)
      s = String(nm)
      (startswith(s, "#to_draw##") || startswith(s, "#wait_for_input##")) || continue
      v = getfield(mod, nm)
      if v isa DataType && isconcretetype(v) && v <: Function
        for args in ((Window,),)
          sig = Tuple{v, args...}
          try !isempty(Base._methods_by_ftype(sig, 1, world)) && precompile(sig) catch end
        end
      end
    end
  end
  precompile(AutosaveMod.left!, (EditorTypeMod.Editor,))
  for nm in names(AutosaveMod; all=true)
    startswith(String(nm), "#watch_front!##") || continue
    v = getfield(AutosaveMod, nm)
    if v isa UnionAll
      ct = try v{EditorTypeMod.Editor, Window} catch; nothing end
      ct isa DataType && try precompile(Tuple{ct, Bool}) catch end
    end
  end
  # Precompile the async startup_page worker and MiniFB event-loop closures without triggering network update checks
  sp_mod2 = parentmodule(LadderMod.startup_extensions)
  if isdefined(sp_mod2, :run_startup_bg!)
    ext_vec = Vector{NamedTuple{(:name, :alias, :spec, :line), Tuple{String, String, String, Int}}}
    for looking_t in (Nothing, Task), first_t in (Nothing, Int)
      try precompile(sp_mod2.run_startup_bg!, (String, Nothing, Update.Extensions, looking_t, first_t, ext_vec, Module)) catch end
    end
    for nm in names(sp_mod2; all=true)
      startswith(String(nm), "#") || continue
      v = getfield(sp_mod2, nm)
      v isa UnionAll || continue
      for targs in (
        (Nothing, ext_vec, Nothing, Module, Nothing, String, Update.Extensions),
        (Task, ext_vec, Int, Module, Nothing, String, Update.Extensions),
      )
        ct = try v{targs...} catch; nothing end
        ct isa DataType || continue
        sig = Tuple{ct}
        try !isempty(Base._methods_by_ftype(sig, 1, world)) && precompile(sig) catch end
      end
    end
  end
  for nm in names(MiniFB; all=true)
    s = String(nm)
    startswith(s, "#") || continue
    v = getfield(MiniFB, nm)
    if v isa DataType && isconcretetype(v) && v <: Function
      for args in ((Window,), (Float64, Window))
        sig = Tuple{v, args...}
        try !isempty(Base._methods_by_ftype(sig, 1, world)) && precompile(sig) catch end
      end
    end
  end
  # Precompile `cad/render.jl`, `cad/trace.jl`, and `cad/metal.jl` (macOS Metal ray tracer) without spawning tasks or Metal devices
  if Sys.isapple()
    try
      precompile(CadRenderMod.start, (String,))
      precompile(CadRenderMod.render!, (CadRenderMod.Job,))
      precompile(CadRenderMod.picture!, (CadRenderMod.Job,))
      precompile(CadRenderMod.rendered!, (CadRenderMod.Job,))
      precompile(CadRenderMod.tick!, (CadRenderMod.Job,))
      precompile(CadRenderMod.close!, (CadRenderMod.Job,))
      precompile(CadRenderMod.Live, (String, Tuple{Int, Int}))
      precompile(CadRenderMod.busy, (CadRenderMod.Live,))
      precompile(CadRenderMod.close!, (CadRenderMod.Live,))
      precompile(CadRenderMod.remember!, (String, CadRenderMod.Job))
      precompile(CadRenderMod.recall, (String, String, Vector{String}, Tuple{Float64, Float64}, Tuple{Int, Int}))
      precompile(CadRenderMod.recall, (String, String, Vector{String}, Tuple{Float64, Float64, Float64}, Tuple{Int, Int}))
      for nm in names(CadRenderMod; all=true)
        startswith(String(nm), "#") || continue
        v = getfield(CadRenderMod, nm)
        if v isa UnionAll
          for targs in ((CadRenderMod.Job,), (Engines.Engine, CadRenderMod.Job), (String, Engines.Engine, CadRenderMod.Job))
            ct = try v{targs...} catch; nothing end
            ct isa DataType || continue
            for args in ((Dict{String, Any}, Nothing), (Dict{String, Any}, String), ())
              sig = Tuple{ct, args...}
              try !isempty(Base._methods_by_ftype(sig, 1, world)) && precompile(sig) catch end
            end
            try precompile(Engines.call!, (ct, Engines.Engine, String, Dict{String, Any})) catch end
          end
        end
      end
      precompile(CadTraceMod.outside, (Vector{Float32},))
      precompile(CadTraceMod.camera, (CadTraceMod.Part, Float64, Float64, Float64))
      precompile(CadTraceMod.camera, (CadTraceMod.Part, CadTraceMod.Quat, Float64))
      precompile(CadTraceMod.aim!, (CadTraceMod.Shot, Tuple{Float64, Float64}))
      precompile(CadTraceMod.aim!, (CadTraceMod.Shot, CadTraceMod.Quat))
      precompile(CadTraceMod.advance!, (CadTraceMod.Shot, Int))
      precompile(CadTraceMod.more!, (CadTraceMod.Shot, Int))
      precompile(CadTraceMod.pixels, (CadTraceMod.Shot,))
      precompile(CadTraceMod.save, (String, CadTraceMod.Shot))
      precompile(CadTraceMod.close!, (CadTraceMod.Shot,))
      precompile(CadTraceMod.close!, (CadTraceMod.Part,))
      precompile(CadMetalMod.card, ())
      precompile(CadMetalMod.traces, (CadMetalMod.Card,))
      precompile(CadMetalMod.program, (CadMetalMod.Card, String, String))
      precompile(CadMetalMod.triangles, (CadMetalMod.Card, Vector{Float32}))
      precompile(CadMetalMod.close!, (CadMetalMod.Card,))
    catch end
  end
  nothing
end

"""
Build a minimal valid single-page PDF byte vector with exact xref offsets so
`warm_up_features()` can exercise `PdfViewMod` without CoreGraphics warnings.
"""
minimal_warm_pdf() = begin
  buf = IOBuffer()
  write(buf, "%PDF-1.4\n")
  offs = Int[]
  objs = (
    "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n",
    "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n",
    "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >> endobj\n",
    "4 0 obj << /Length 44 >> stream\nBT /F1 18 Tf 72 720 Td (Hello PDF) Tj ET\nendstream endobj\n",
  )
  for o in objs
    push!(offs, position(buf))
    write(buf, o)
  end
  xref_pos = position(buf)
  write(buf, "xref\n0 $(length(objs) + 1)\n0000000000 65535 f \n")
  for off in offs
    write(buf, lpad(off, 10, '0'), " 00000 n \n")
  end
  write(buf, "trailer << /Size $(length(objs) + 1) /Root 1 0 R >>\nstartxref\n", string(xref_pos), "\n%%EOF\n")
  take!(buf)
end

"""
Exercise everyday and newly-added built-in views at build time so opening tabs,
folders, CSV grids, wide code/tables, Typst, full-page CAD (3D + 2D), PDFs,
images, git folders, toasts, find, scroll, async page runs, and agent mode
don't JIT stall in the built app.
"""
warm_up_features() = begin
  dir = mktempdir()
  try
    md_file = joinpath(dir, "doc.md")
    write(md_file, """
    # Warm Doc

    Text with **bold**, *italic*, `code`, !`x = 10` and !`y = 2x`.

    ```sheet
    A = 1 to 4
    B = A * x
    ```

    ```julia
    z = x + 5
    ```

    ```result
    z * 2
    ```

    | Col1 | Col2 | Col3 |
    | --- | --- | --- |
    | a | b | c |
    | d | e | f |
    """)
    wide_md = joinpath(dir, "wide.md")
    write(wide_md, """
    # Wide

    ```julia wide
    function f(x)
      return x + 1
    end
    ```

    | A | B | C | D | E | F |
    | --- | --- | --- | --- | --- | --- |
    | 1 | 2 | 3 | 4 | 5 | 6 |
    """)
    csv_file = joinpath(dir, "data.csv")
    write(csv_file, "Name,Qty,Price\nBolts,100,0.25\nNuts,100,0.15\nWashers,200,0.05\n")
    jl_file = joinpath(dir, "sample.jl")
    write(jl_file, "module Sample\nexport add\nadd(x, y) = x + y\nend\n")
    typ_file = joinpath(dir, "note.typ")
    write(typ_file, "= Hello Typst\n\n*bold* and \$E = m c^2\$.\n")
    typ_md = joinpath(dir, "typ_blocks.md")
    write(typ_md, """
    # Typst

    ```typst
    = Heading
    Some *bold* text and \$a^2 + b^2 = c^2\$.
    ```

    ```typeset
    #set text(size: 11pt)
    A typeset block.
    ```
    """)
    sc_file = joinpath(dir, "part.sc")
    write(sc_file, "box(40, 30, 20)\n")
    pdf_file = joinpath(dir, "sample.pdf")
    write(pdf_file, minimal_warm_pdf())
    png_file = joinpath(dir, "icon.png")
    isfile(Facts.ICON_FILE) && cp(Facts.ICON_FILE, png_file; force=true)

    # Error-formatting hints hit when a live/result block references an undefined variable
    sprint(showerror, UndefVarError(:_warm_undef))

    e = build_editor(md_file)
    e.spelling = false
    w = window!(e, title="warm features", size=(1100px, 800px))
    plat(k) = !Sys.isapple() && k == Keys.cmd ? Keys.ctrl : k
    press(k, mods...) = begin
      ms = map(plat, mods)
      foreach(m -> (w.keys |= m), ms)
      onkey(w, KeyPress{k}(0, w)); onkey(w, KeyRelease{k}(0, w))
      foreach(m -> (w.keys ⊻= m), ms)
      frame(w)
    end
    mouse(x, y) = (pos = Vec2{px}(px(x), px(y)); onmouse(w, MouseMove(pos, w)); w.mouse = pos; frame(w))
    click(x, y; btn=Keys.mouse_left) = begin
      mouse(x, y)
      w.keys |= btn; onkey(w, KeyPress{btn}(0, w))
      w.keys ⊻= btn; onkey(w, KeyRelease{btn}(0, w))
      frame(w)
    end
    drag(x1, y1, x2, y2; btn=Keys.mouse_left) = begin
      mouse(x1, y1)
      w.keys |= btn; onkey(w, KeyPress{btn}(0, w))
      mouse((x1 + x2) / 2, (y1 + y2) / 2)
      mouse(x2, y2)
      w.keys ⊻= btn; onkey(w, KeyRelease{btn}(0, w))
      frame(w)
    end

    try
      # 1. Async page run (`page_run` + `calc_async`), scroll wheel, find/replace, spelling, SumError, hover, block ladder
      was_async = CalcAsyncMod.CALC_ASYNC[]
      CalcAsyncMod.CALC_ASYNC[] = true
      try
        frame(w); frame(w)
        PageRunMod.wait_page!(e)
        CalcAsyncMod.wait_calcs!(e)
        frame(w)
      finally
        CalcAsyncMod.CALC_ASYNC[] = was_async
      end
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, -120px), w)); frame(w)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, 120px), w)); frame(w)
      press(Keys.f, Keys.cmd)
      foreach(c -> ontype(w, Typed(c, w)), "bold")
      frame(w)
      press(Keys.enter); press(Keys.escape)
      press(Keys.f, Keys.cmd, Keys.opt); press(Keys.escape)

      # Spelling, inline sum error card, drag-select, double/triple click, hover, and block ladder (⌘E)
      spell_md = joinpath(dir, "spell_sum.md")
      write(spell_md, """
      # Heading One

      A paragraph with **bold**, *italic*, ~~struck~~, `code`, a [link](https://example.com), and a mispelled wrd here.

      - [ ] Todo one
      - [x] Todo two

      > A blockquote line.

      Inline sum !`n = 42` and error !`bad = _warm_undef_xyz`.

      ```julia
      foo(x) = x + 1
      ```
      """)
      open!(e, spell_md)
      e.spelling = true
      frame(w); frame(w)
      for y in (20, 90, 150, 220, 300, 380, 460)
        mouse(400, y)
      end
      drag(300, 150, 480, 150)
      click(350, 150); click(350, 150); click(350, 150)
      click(400, 150; btn=Keys.mouse_right); press(Keys.escape)
      # Trigger breadcrumb search button (TitleSearch)
      mouse(550, 20)
      click(550, 20)
      press(Keys.escape)
      press(Keys.e, Keys.cmd); press(Keys.e, Keys.cmd)
      e.spelling = false

      # ValueGrid result block (table returned by Julia result block) + WideButton + ResultBlock card selection
      vgrid_md = joinpath(dir, "vgrid.md")
      write(vgrid_md, """
      # Value Grid

      ```julia
      rows = [(Item="Bolt", Qty=10, Price=0.25), (Item="Nut", Qty=20, Price=0.15), (Item="Washer", Qty=50, Price=0.05)]
      ```

      ```result
      rows
      ```
      """)
      open!(e, vgrid_md)
      frame(w); frame(w)
      PageRunMod.wait_page!(e)
      CalcAsyncMod.wait_calcs!(e)
      frame(w); frame(w)
      mouse(450, 260); click(450, 260)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, -80px), w)); frame(w)

      # Rich built-in blocks (chart + hit, board, schedule, calendar, contact, timelog, columns, math, d2, form, check, spark, canvas, filter, sketch)
      blocks_md = joinpath(dir, "blocks.md")
      write(blocks_md, """
      # Rich Blocks

      ```chart
      type: bar
      data:
        - name: A
          value: 10
        - name: B
          value: 25
      ```

      ```board
      ## Todo
      - [ ] Task one
      ## Done
      - [x] Task two
      ```

      ```schedule
      - 09:00 1h Standup
      ```

      ```calendar
      2026-12-15 Release
      ```

      ```contact
      name: Jane Doe
      email: jane@example.com
      role: Engineer
      ```

      ```timelog
      2026-12-15 09:00-11:30 Jane Doe | Build release
      ```

      ```columns
      Left column text.
      ---
      Right column text.
      ```

      ```math
      \\int_0^1 x^2 \\, dx = \\frac{1}{3}
      ```

      ```d2
      a -> b: hello
      ```

      ```form
      title: Quick Form
      - Name: text
      - Count: number
      - Agree: check
      ```

      ```check
      - [ ] Item A
      - [x] Item B
      ```

      ```spark
      1, 4, 2, 8, 5, 7
      ```

      ```canvas
      - [10, 10, 120, 60] Box A
      ```

      ```filter
      folder: .
      ```

      ```sketch
      M 10 10 L 90 10 L 50 80 Z
      ```
      """)
      open!(e, blocks_md); frame(w)
      for top in 0:550:ceil(Int, e.scroll.content_height.value)
        e.scroll.offset = px(top)
        frame(w); frame(w)
        mouse(500, 300); click(500, 300)
      end

      # HTML export (no NSSavePanel)
      open!(e, md_file); frame(w)
      try
        HtmlMod.inline_pictures(PageExtrasMod.page_html(e), dir)
      catch end

      # 2. New tab, folder table, tab switching, closing tab
      press(Keys.t, Keys.cmd); frame(w)
      open!(e, wide_md); frame(w); frame(w)
      press(Keys.left_bracket, Keys.cmd, Keys.shft); frame(w)
      press(Keys.right_bracket, Keys.cmd, Keys.shft); frame(w)
      press(Keys.w, Keys.cmd); frame(w)

      # 3. Wide code/table, CSV grid, Julia code file, PNG image, Folder page, and built-in file viewers
      open!(e, wide_md); frame(w); frame(w)
      open!(e, csv_file); frame(w); frame(w); click(450, 220)
      open!(e, jl_file); frame(w); frame(w)
      isfile(png_file) && (open!(e, png_file); frame(w); frame(w))
      # Additional code languages for syntax highlighting
      for (ext, src) in (
        ("a.py", "def fib(n):\n  return n if n < 2 else fib(n-1)+fib(n-2)\n"),
        ("a.ts", "export interface Foo { bar: number }\nconst x: Foo = { bar: 1 };\n"),
        ("a.rs", "fn main() { println!(\"hello {}\", 42); }\n"),
        ("a.toml", "[package]\nname = \"demo\"\n"),
        ("a.sh", "#!/bin/bash\necho hi\n"),
        ("a.css", ".card { display: flex; color: #333; }\n"),
        ("a.c", "#include <stdio.h>\nint main() { return 0; }\n"),
      )
        cf = joinpath(dir, ext)
        write(cf, src)
        open!(e, cf); frame(w)
      end
      # HTML file + level toggle, and minimal valid ZIP archive
      html_file = joinpath(dir, "page.html")
      write(html_file, "<!DOCTYPE html><html><body><h1>Hi</h1><p>Warm</p><script>document.title='OK'</script></body></html>")
      open!(e, html_file); frame(w); frame(w)
      level!(e); frame(w); level!(e); frame(w)
      zip_file = joinpath(dir, "sample.zip")
      write(zip_file, UInt8[
        0x50,0x4b,0x03,0x04,0x0a,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x21,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x05,0x00,0x00,0x00,0x61,0x2e,0x74,0x78,0x74,
        0x50,0x4b,0x01,0x02,0x14,0x00,0x0a,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x21,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x05,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x61,0x2e,0x74,0x78,0x74,
        0x50,0x4b,0x05,0x06,0x00,0x00,0x00,0x00,0x01,0x00,0x01,0x00,0x33,0x00,0x00,0x00,0x23,0x00,0x00,0x00,0x00,0x00,
      ])
      open!(e, zip_file); frame(w); frame(w)
      # Bundled welcome assets: JSON, SQLite DB, 3D solids, D2, image editor (.art), video/audio players & video editor (.cut)
      for rel in ("orders.json", "shop.db", "knot.stl", "satellite.glb", "bracket.step",
                  "usage examples/product-launch/architecture.d2",
                  "poster/project.art", "knot.mp4", "hello.m4a", "marketing-demo/project.cut")
        p = joinpath(PAGES, rel)
        isfile(p) || continue
        try
          open!(e, p); frame(w); frame(w)
          mouse(500, 350); click(500, 350)
          if rel == "orders.json"
            level!(e); frame(w); level!(e); frame(w)
          elseif rel == "marketing-demo/project.cut"
            # Let any background probe/waveform/thumbnail tasks spawned during build finish cleanly
            t0 = time()
            while time() - t0 < 5.0
              busy = lock(() -> any(==(:making), values(VideoViewMod.FILMSTRIPS)) || any(==(:making), values(VideoViewMod.THUMBNAILS)), VideoViewMod.FILMSTRIP_LOCK)
              for (_, v) in e.nodes
                v isa VideoViewMod.VideoView || continue
                busy |= VideoViewMod._has_pending_probes(v) || VideoViewMod._has_pending_waveforms(v)
              end
              busy || break
              sleep(0.05)
              frame(w)
            end
          end
        catch end
      end
      open!(e, dir); frame(w); frame(w)

      # 4. Git folder view (tiny local repo so no external paths or network)
      if Sys.which("git") !== nothing
        git_dir = joinpath(dir, "repo")
        mkpath(git_dir)
        write(joinpath(git_dir, "README.md"), "# Repo\n")
        write(joinpath(git_dir, "main.jl"), "x = 1\n")
        write(joinpath(git_dir, "Project.toml"), "name = \"Warm\"\n")
        try
          run(pipeline(`git -C $git_dir init -q`, stdout=devnull, stderr=devnull))
          run(pipeline(`git -C $git_dir config user.email warm@example.com`, stdout=devnull, stderr=devnull))
          run(pipeline(`git -C $git_dir config user.name Warm`, stdout=devnull, stderr=devnull))
          run(pipeline(`git -C $git_dir add .`, stdout=devnull, stderr=devnull))
          run(pipeline(`git -C $git_dir commit -q -m init`, stdout=devnull, stderr=devnull))
          write(joinpath(git_dir, "main.jl"), "x = 2\n")
          open!(e, git_dir); frame(w); frame(w)
          # Tabs of files in a repository: each says its branch, and a changed file's tab its counts, which a
          # task works out. Then ⌘ and a number, the list of tabs that ⌥Tab drops, the palette in a repository
          # (its folder is a `GitDirectory`), and ⌘W on a tab with a branch. The app compiled each of these on first use.
          open!(e, joinpath(git_dir, "README.md")); frame(w)
          open!(e, joinpath(git_dir, "main.jl")); frame(w)
          for _ in 1:40
            sleep(0.05); frame(w)
          end
          press(Keys.var"1", Keys.cmd); press(Keys.var"2", Keys.cmd)
          press(Keys.tab, Keys.opt); press(Keys.down); press(Keys.escape)
          press(Keys.p, Keys.cmd, Keys.shft); press(Keys.escape); press(Keys.escape)
          open!(e, joinpath(git_dir, "main.jl")); frame(w)
          press(Keys.w, Keys.cmd); frame(w); frame(w)
        catch end
      end

      # 5. Typst file + typst/typeset blocks (synchronous during build so no tasks remain)
      was_wait = BufferMod.RUN_WAIT[]
      BufferMod.RUN_WAIT[] = Inf
      try
        open!(e, typ_file); frame(w); frame(w)
        open!(e, typ_md); frame(w); frame(w)
      finally
        BufferMod.RUN_WAIT[] = was_wait
      end

      # 6. Full-page CAD design (3D orbit drag + 2D drawing sheet)
      open!(e, sc_file)
      cad_view = nothing
      for _ in 1:60
        sleep(0.05)
        frame(w)
        if cad_view === nothing
          for (_, v) in e.nodes
            v isa CadViewMod.DesignView && (cad_view = v; break)
          end
        end
        cad_view !== nothing && cad_view.model !== nothing && break
      end
      frame(w); frame(w)
      mouse(550, 400)
      w.keys |= Keys.mouse_left; onkey(w, KeyPress{Keys.mouse_left}(0, w))
      mouse(620, 430); mouse(680, 450)
      w.keys ⊻= Keys.mouse_left; onkey(w, KeyRelease{Keys.mouse_left}(0, w))
      frame(w); frame(w)
      if cad_view !== nothing
        cad_view.sheet = true; frame(w); frame(w)
        cad_view.sheet = false; frame(w)
      end

      # 7. PDF viewer (zoom + find), Image zoom, JSONTree keyboard nav, Log viewer, binary file viewer (HexButton)
      open!(e, pdf_file); frame(w); frame(w)
      press(Keys.equal, Keys.cmd); press(Keys.minus, Keys.cmd); press(Keys.var"0", Keys.cmd)
      press(Keys.f, Keys.cmd)
      foreach(c -> ontype(w, Typed(c, w)), "Hello")
      frame(w); press(Keys.enter); press(Keys.escape)
      if isfile(png_file)
        open!(e, png_file); frame(w); frame(w)
        press(Keys.equal, Keys.cmd); press(Keys.minus, Keys.cmd); press(Keys.var"0", Keys.cmd)
      end
      json_warm = joinpath(PAGES, "orders.json")
      if isfile(json_warm)
        open!(e, json_warm); frame(w); frame(w)
        click(400, 220)
        press(Keys.down); press(Keys.right); press(Keys.left); press(Keys.enter); press(Keys.up)
      end
      log_file = joinpath(dir, "app.log")
      write(log_file, "2026-12-16 10:00:00 INFO Start\n2026-12-16 10:00:01 WARN Slow\n2026-12-16 10:00:02 ERROR Fail\n")
      open!(e, log_file); frame(w); frame(w)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, -80px), w)); frame(w)
      bin_file = joinpath(dir, "sample.bin")
      write(bin_file, UInt8[0x00, 0x01, 0x02, 0xff, 0xfe, 0x7f, 0x80, 0x41, 0x42, 0x43, 0x00, 0x00])
      open!(e, bin_file); frame(w); frame(w)

      # 7b. Long Markdown (≥256 lines, no columns -> PageLayout + DirectBlock Stage 7 + chunk edit + table edit + outline)
      long_md = joinpath(dir, "long_doc.md")
      let io = IOBuffer()
        for idx in 1:45
          println(io, "## Section ", idx, "\n")
          println(io, "Paragraph ", idx, " with **bold**, *italic*, and `sym_", idx, "` for chunked layout warmup.\n")
          if idx % 6 == 0
            println(io, "| Col1 | Col2 | Col3 |\n| --- | --- | --- |\n| v", idx, " | ", idx * 10, " | ok |\n")
          end
          if idx % 9 == 0
            println(io, "```julia\nf_", idx, "(x) = x + ", idx, "\n```\n")
          end
        end
        write(long_md, String(take!(io)))
      end
      open!(e, long_md); frame(w); frame(w)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, -450px), w)); frame(w)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, 200px), w)); frame(w)
      click(450, 260)
      foreach(c -> ontype(w, Typed(c, w)), "edit ")
      frame(w); press(Keys.enter); press(Keys.backspace); press(Keys.z, Keys.cmd)
      press(Keys.down, Keys.cmd); press(Keys.up, Keys.cmd)
      # Caret glide frame + outline hover/click
      press(Keys.down); press(Keys.down); frame(w)
      mouse(1060, 240); click(1060, 240)
      # Markdown table cell edit (`marked_things.item_table` / `row_name`)
      open!(e, md_file); frame(w)
      e.buf.caret = (3, 39); e.buf.anchor = (3, 39)
      foreach(c -> ontype(w, Typed(c, w)), "0")
      frame(w); PageRunMod.wait_page!(e); CalcAsyncMod.wait_calcs!(e); frame(w)
      press(Keys.z, Keys.cmd)
      tbl_line = findfirst(l -> startswith(l, "| a |"), e.buf.lines)
      if tbl_line !== nothing
        e.buf.caret = (tbl_line, 3); e.buf.anchor = (tbl_line, 3); frame(w)
        foreach(c -> ontype(w, Typed(c, w)), "9")
        frame(w); press(Keys.tab); press(Keys.tab, Keys.shft); press(Keys.z, Keys.cmd)
      end

      # 7c. Long Julia source file (≥512 lines -> FileLayout + file_bounds_async + comment edit + drag-select + go-to-definition)
      long_jl = joinpath(dir, "long_code.jl")
      let io = IOBuffer()
        println(io, "# Top comment line")
        println(io, "helper_warm(x) = x + 1")
        println(io, "caller_warm(y) = helper_warm(y) * 2")
        for idx in 1:185
          println(io, "# Section ", idx, " note")
          println(io, "fn_", idx, "(a, b) = a + b + ", idx)
          println(io, "")
        end
        write(long_jl, String(take!(io)))
      end
      open!(e, long_jl); frame(w); frame(w)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(0px, -600px), w)); frame(w)
      MiniFB.onscroll(w, UIDraw.MouseScroll(Vec2{px}(-30px, 0px), w)); frame(w)
      # Plain-comment edit (Stage 7 O(1) comment file_bounds / outline fast path)
      e.buf.caret = (1, 18); e.buf.anchor = (1, 18); frame(w)
      foreach(c -> ontype(w, Typed(c, w)), "s")
      frame(w); press(Keys.backspace)
      drag(320, 220, 480, 290)
      mouse(380, 240)
      e.buf.caret = (3, 22); e.buf.anchor = (3, 22); frame(w)
      try CodeNavMod.go_to_definition!(e); frame(w) catch end
      sleep(0.05); frame(w)

      # 7d. CSV grid cell editing, navigation, range selection, and column totals (`csv_grid.jl`)
      open!(e, csv_file); frame(w); frame(w)
      click(350, 200)
      press(Keys.right); press(Keys.down); press(Keys.tab)
      press(Keys.enter)
      foreach(c -> ontype(w, Typed(c, w)), "99")
      frame(w); press(Keys.enter); press(Keys.z, Keys.cmd)
      click(350, 150)
      for (_, v) in e.nodes
        v isa EditorTypeMod.FileView && v.table isa CsvViewMod.FileSheet || continue
        try CsvGridMod.total_text(v.table, 2, :sum) catch end
        try CsvGridMod.total_text(v.table, 2, :count) catch end
        break
      end

      # 7e. FolderTable interaction (hover, click, arrow keys, filter, open subfolder) + Sidebar tabs with varied extensions
      sub_dir = joinpath(dir, "sub")
      mkpath(sub_dir)
      write(joinpath(sub_dir, "nested.md"), "# Nested\n")
      open!(e, dir); frame(w); frame(w)
      click(400, 220)
      press(Keys.down); press(Keys.up); press(Keys.space)
      foreach(c -> ontype(w, Typed(c, w)), "sub")
      frame(w); press(Keys.backspace); press(Keys.escape)
      press(Keys.backslash, Keys.cmd); frame(w); frame(w)
      press(Keys.backslash, Keys.cmd); frame(w)

      # 7f. Backend-agnostic key dispatch + Sleeping blocks (`blocks/sleep.jl`) warmup in temp cache folder
      MiniFB.onkey(w, KeyPress{Keys.a}(0, w))
      MiniFB.onkey(w, KeyRelease{Keys.a}(0, w))
      w.keys |= Keys.cmd
      MiniFB.onkey(w, KeyPress{Keys.z}(0, w))
      MiniFB.onkey(w, KeyRelease{Keys.z}(0, w))
      w.keys ⊻= Keys.cmd
      frame(w)
      was_sleep_dir = SleepMod.SLEEP_FOLDER[]
      SleepMod.SLEEP_FOLDER[] = joinpath(dir, "sleep-cache")
      try
        SleepMod.start_name(:on_use); SleepMod.start_named("When I use them")
        np = SleepMod.note_path(md_file, "board", 1, SleepMod.picture_look(e))
        SleepMod.read_note(np)
        sl = SleepMod.Sleeper(lang="board", n=1, path=md_file, look=SleepMod.picture_look(e))
        sv = SleepMod.SleepView(picture=isfile(png_file) ? png_file : "", tall=120px, of=sl)
        sl.view = sv
        UIDraw.describe(sv)
        SleepMod.wake!(sl, :click)
        SleepMod.forget_sleepers!(e, md_file)
      finally
        SleepMod.SLEEP_FOLDER[] = was_sleep_dir
      end

      # 8. Command palette filter + command with arguments (`PaletteChip`), private-board cut/copy/paste, Toasts, and Agent mode
      open!(e, md_file); frame(w)
      if Sys.isapple()
        was_pb = PasteboardMod.other[]
        PasteboardMod.other[] = PasteboardMod.private_board()
        try
          press(Keys.a, Keys.cmd)
          press(Keys.c, Keys.cmd)
          press(Keys.x, Keys.cmd)
          press(Keys.v, Keys.cmd)
          press(Keys.z, Keys.cmd)
          press(Keys.escape)
        finally
          PasteboardMod.other[] = was_pb
          PasteboardMod.release!()
        end
      end
      press(Keys.p, Keys.cmd, Keys.shft)
      foreach(c -> ontype(w, Typed(c, w)), "export")
      frame(w); press(Keys.down); press(Keys.escape)
      # Exercise command-with-argument chips (`PaletteChip`, `askable_types`, `palette_items`, `chip_value`)
      press(Keys.p, Keys.cmd, Keys.shft)
      foreach(c -> ontype(w, Typed(c, w)), "go to line")
      frame(w); press(Keys.enter)
      foreach(c -> ontype(w, Typed(c, w)), "2")
      frame(w); press(Keys.escape); press(Keys.escape)
      # Exercise TitleSearch keyboard path (`title_search_key!`, `close_title_search!`)
      press(Keys.f, Keys.cmd)
      foreach(c -> ontype(w, Typed(c, w)), "Warm")
      frame(w); press(Keys.down); press(Keys.escape)
      LadderMod.toast!(:_warm_toast, "Warm", "Body text", lasts=5)
      frame(w); frame(w)
      empty!(ToastsMod.TOASTS)
      union!(AgentKindsMod.MODELS_ASKED, ("Claude", "Antigravity", "Grok", "Codex"))
      try
        LadderMod.agent_mode!(e); frame(w); frame(w)
        foreach(c -> ontype(w, Typed(c, w)), "hi")
        press(Keys.enter, Keys.shft)
        foreach(c -> ontype(w, Typed(c, w)), "line two")
        frame(w)
        click(200, 720; btn=Keys.mouse_right); press(Keys.escape)
        LadderMod.agent_mode!(e); frame(w)
      finally
        empty!(AgentKindsMod.MODELS_ASKED)
      end
    finally
      close(w)
      Engines.stop_all!()
      LadderMod.Folders.forget_times!()
    end
  finally
    rm(dir; recursive=true, force=true)
  end
  nothing
end

"""
Drop build-time runtime caches (decoded images, web style/paint/font caches,
PDF/video/file caches, leftover MiniFB window state) before JuliaC serialises
the sysimage, so dead framebuffers and build-machine paths aren't baked into
`ladder.dylib`'s `__DATA` segment. Bundled icons (`UI.icon_cache`) are kept.
"""
scrub_for_image!() = begin
  scrub!(x) = (empty!(x); x isa Dict && sizehint!(x, 0); nothing)
  scrub_names!(m, names) = for name in names; isdefined(m, name) && scrub!(getfield(m, name)); end
  img_mod = parentmodule(register_image)
  scrub_names!(img_mod, (:_images,))
  scrub_names!(UIFonts, (:_typefaces, :_skia_fonts, :_faces))
  scrub_names!(UISpecific, (:cap_heights,))
  scrub_names!(UIDraw, (:_popups, :_scenes, :_rects, :_layout_cache, :_tools, :_soon, :_hurried, :_stats,
                        :_hovered, :_cursor_shape, :_captured, :_clicks, :_scroll_drag, :_hovered_scroll, :_wheel))
  scrub_names!(EditorTypeMod, (:PAGE_WINDOWS,))
  isdefined(RunCodeMod, :FRONT_WINDOW) && (RunCodeMod.FRONT_WINDOW[] = nothing)
  isdefined(RunCodeMod, :RUNNING_WINDOW) && (RunCodeMod.RUNNING_WINDOW[] = nothing)
  isdefined(LastPlaceMod, :LAST_FRONT) && (LastPlaceMod.LAST_FRONT[] = nothing)
  scrub_names!(ToastsMod, (:TOASTS,))
  scrub_names!(WebScriptMod, (:ON_POST_FRAME,))
  scrub_names!(WebLiveMod, (:NO_IFRAMES, :LIVE_FRAMES, :FRAME_TO_PARENT, :FRAME_TO_CHILD, :STALE_EL, :STYLE_SNAP))
  scrub_names!(MiniFB, (:windows, :waiting, :stale, :drawn, :took, :behind, :timed,
                        :metal_windows, :focus_callbacks, :closing_callbacks))
  isdefined(MiniFB, :unused_cursors) && isdefined(MiniFB, :unused_lock) &&
    lock(() -> empty!(MiniFB.unused_cursors), MiniFB.unused_lock)
  isdefined(MiniFB, :default_cursor) && isassigned(MiniFB.default_cursor) &&
    (MiniFB.default_cursor[].handle = nothing)
  if isdefined(MiniFB, :MacOS)
    scrub_names!(MiniFB.MacOS, (:handle_to_window, :closing_windows))
    MiniFB.MacOS.__init__()
  end
  isdefined(MiniFB, :MetalBridge) && MiniFB.MetalBridge.reset!()
  scrub_names!(MiniFBSkia, (:buffers, :room, :cpu_valid, :gpus, :no_gpu, :no_gpu_reason,
                            :_textblob_cache, :_textwidth_cache))
  isdefined(MiniFBSkia, :metal_cache_initialized) && (MiniFBSkia.metal_cache_initialized[] = false)
  isdefined(MiniFBSkia, :current_gpu_ctx) && (MiniFBSkia.current_gpu_ctx[] = C_NULL)
  isdefined(MiniFBSkia, :src_paint) && (MiniFBSkia.src_paint[] = C_NULL)
  isdefined(MiniFBSkia, :_fill_paint) && (MiniFBSkia._fill_paint[] = C_NULL)
  isdefined(MiniFBSkia, :_stroke_paint) && (MiniFBSkia._stroke_paint[] = C_NULL)
  isdefined(MiniFBSkia, :MetalBridge) && MiniFBSkia.MetalBridge.reset!()
  isdefined(MiniFBSkia, :clear_gpu_cache_fns!) && MiniFBSkia.clear_gpu_cache_fns!()
  scrub_names!(AutosaveMod, (:FRONT_WATCHERS,))
  scrub_names!(DesignViewMod, (:CLOSE_WATCHERS,))
  scrub_names!(WebStyle, (:EXPAND_CACHE, :PROP_VALUE_CACHES, :USED_VARS_CACHE, :INLINE_USED_VARS, :INHERIT_NON_INH,
                          :LAST_CLEAN_ROOTS, :UNPAINTED_RUNS, :SHEET_CACHE, :SINGLE_SHEET_CACHE, :STARTING_INDEX_CACHE,
                          :ACTIVE_ANIMS, :PENDING_ANIMS, :TRACKED_DIRTY, :TRACKED_SELF, :TRACKED_ATTRS, :TRACKED_CHILDREN,
                          :ANC_ATTRS_CACHE, :ANC_WATCH_CACHE, :STYLE_MEMO, :PENDING_MEMO, :MEMO_CONTAINERS,
                          :PENDING_CONTAINERS, :ACTIVE_SHOWN, :POS_WATCH_CACHE))
  scrub!(WebMain.PAGE_CACHE)
  WebPaint.clear_gradient_cache!()
  WebPaint.__init__()
  scrub_names!(WebPaint, (:STICKY_PLACES, :STICKY_LINKS, :SVG_LOOK, :FRAME_LISTS))
  WebText.__init__()
  WebSvg.clear_cache!()
  WebSvg.__init__()
  scrub_names!(PicturesMod, (:none, :sizes, :open_pdfs, :open_pdf_order, :PICTURE_LRU, :PICTURE_SLOTS))
  PicturesMod.PICTURE_BYTES[] = 0
  scrub_names!(MediaViewMod, (:table_files, :downloads, :video_words, :recorders, :transcriptions, :transcribed, :HTML_RUNS))
  scrub_names!(BufferMod, (:READ, :TEXT_READ, :FOLDER_PAGES, :PAGE_MODULES, :fetches, :MATTER_TITLES, :MATTER_CARDS, :OPENS, :EDITABLE_TEXT_CACHE))
  GuardMod.reset_caches!()
  lock(() -> empty!(SandboxMod.SANDBOXES), SandboxMod.SANDBOXES_LOCK)
  scrub!(SumFunctionsMod.SUM_FUNCTIONS)
  isdefined(CodeNamesMod, :call_lines) && (CodeNamesMod.call_lines[] = (nothing, 0, nothing))
  scrub!(SheetMod.KEPT)
  scrub!(FindViewMod.PAGE_TEXTS)
  scrub!(ViewBlockMod.VIEW_COPIES)
  MathsMod.__init__()
  scrub_names!(MathsMod, (:set_formulas,))
  scrub_names!(VideoViewMod, (:FILMSTRIPS, :THUMBNAILS, :TOASTS))
  VideoPlaybackMod.__init__()
  MediaKeysMod.let_go!()   # its timer has a task
  FfmpegMod.leave_all!()   # a page that's still held can have a video, and its player a task
  foreach(m -> m.__init__(), (MediaLibsMod, FfmpegMod, MediaRecorderMod, VideoProgramsMod))
  VideoMetalSurfaceMod.reset!()
  lock(VideoSceneMod.drawing) do
    if VideoSceneMod.previous_shot[] !== nothing
      CadTraceMod.close!(VideoSceneMod.previous_shot[][4])
      VideoSceneMod.previous_shot[] = nothing
    end
    if VideoSceneMod.previous[] !== nothing
      CadTraceMod.close!(last(VideoSceneMod.previous[]))
      VideoSceneMod.previous[] = nothing
    end
    VideoSceneMod.last_shot_key[] = nothing
    VideoSceneMod.last_resolved_key[] = nothing
    VideoSceneMod.last_picture[] = nothing
  end
  VideoPlaneMod.clear_grain_cache!()
  ImageRenderMod.__init__()
  scrub_names!(ImageViewMod, (:_FINALIZED_IMAGE_VIEWS, :_PANEL_ANIMS, :_LAYERS_COLLAPSED_W))
  ImageViewMod._drain_retired_gpu_images!()
  lock(() -> empty!(ImageViewMod._RETIRED_GPU_IMAGES), ImageViewMod._RETIRED_GPU_LOCK)
  scrub_names!(DatabaseMod, (:SEEN, :SHAPES))
  scrub_names!(DatabaseViewMod, (:ER_CODES, :DB_UNDO, :DB_REDO))
  scrub_names!(TakeoffViewMod, (:plan_lines,))
  scrub_names!(ResultBlockMod, (:PAGE_RUNS, :RUNS_FOUND, :RESULT_MODULES))
  scrub_names!(PageGaveMod, (:SCOPES,))
  scrub_names!(CanvasViewMod, (:card_wraps, :page_glances))
  CanvasViewMod.__init__()
  scrub_names!(FilterViewMod, (:filter_files, :filter_file_ticks, :filter_found))
  scrub_names!(LinkCardMod, (:jobs, :tries, :cards))
  scrub_names!(FileBlocksMod, (:DEFINES, :PAGES_RUN))
  scrub_names!(RemotePageMod, (:COPY_ADDRESSES,))
  scrub_names!(LongFileMod, (:pitches,))
  scrub_names!(JsonViewMod, (:JSON_READ,))
  scrub_names!(DayViewMod, (:PAGE_HISTORY, :COMMIT_LINES))
  scrub_names!(TraceProfileMod, (:TRACE_JSON_CACHE, :TRACE_LOAD_CACHE))
  scrub_names!(TraceLogsMod, (:LOG_INDEX_CACHE,))
  scrub_names!(FolderPageMod, (:OPENERS, :not_pictures, :TRUE_PATHS))
  FolderPageMod.__init__()
  scrub_names!(GitMarksMod, (:GIT_TOPS,))
  LadderMod.Folders.forget_times!()
  GitMod.__init__()
  scrub_names!(GitPageMod, (:GIT_RUNS, :COMMITTED))
  scrub_names!(TabsMod, (:TAB_PLACE_CACHE,))
  SleepMod.SLEEP_FOLDER[] = ""
  scrub_names!(CsvViewMod, (:DB_CHOSEN, :DB_THINGS))
  scrub_names!(AgentKindsMod, (:AGENT_MODELS, :MODELS_ASKING, :MODELS_ASKED))
  CalcAsyncMod.CALC_ASYNC[] = nothing
  scrub_names!(CadGlMod, (:GONE, :GONE_STAGES, :GONE_FBOS, :PLACES))
  lock(() -> scrub!(CadStageMetalMod.PIPELINES), CadStageMetalMod.PIPELINES_LOCK)
  lock(() -> (CadTraceMod.TOOLS[] = nothing), CadTraceMod.MAKING)
  CadRenderMod.expire_parts!(0.0)
  CadInkMod.__init__()
  scrub_names!(CadViewMod, (:SHOWN_NAMES,))
  PdfViewMod.__init__()
  PdfiumMod.__init__()
  HarfBuzzMod.__init__()
  TermViewMod.__init__()
  StrokesMod.__init__()
  scrub!(SpellingMod.checked)
  # Each of these has pointers of the system's, or what this computer has, and the app finds its own when it starts
  foreach(m -> m.__init__(), (ComMod, DBusMod, DictionaryMod, WindowsNoticesMod, LinuxNoticesMod, LinuxSoundsMod, WindowsWordsMod, LinuxWordsMod,
                              PictureWordsMod, NoticesMod))
  KateMod.reset!()
  scrub!(FacesMod.capitals)
  scrub!(FacesMod.font_weights)
  scrub_names!(LookMod, (:measured, :drawable, :stand_ins, :one_wide))
  LookMod.measured_count[] = 0
  LookMod.__init__()
  empty!(problems)
  empty!(SANDBOX_ASKS)
  @lock EXT_RESOLVED_LOCK empty!(EXT_RESOLVED)
  LadderMod.STARTUP_TASK[] = nothing
  STARTUP[] = ("", 0.0)
  GC.gc(true)
  GC.gc(true)
  ImageViewMod._drain_retired_gpu_images!()
  lock(() -> empty!(ImageViewMod._RETIRED_GPU_IMAGES), ImageViewMod._RETIRED_GPU_LOCK)
  nothing
end

was_keep_open = CadViewMod.KEEP_OPEN[]
CadViewMod.KEEP_OPEN[] = 0.01
# build.jl says where FFmpeg's libraries are until the app has them. They're looked for once, and a page here can be the first to ask.
const FFMPEG = get(ENV, "APP_FFMPEG", "")
isempty(FFMPEG) || (ENV["UI_FFMPEG"] = FFMPEG)
try
  check_letters()
  warm_up()
  warm_up_startup()
  warm_up_features()
  check_pages(PAGES)
  check_terminal()
  check_system()
  check_media()
  Sys.isapple() || OneLadder.check()
finally
  CadViewMod.KEEP_OPEN[] = was_keep_open
  isempty(FFMPEG) || delete!(ENV, "UI_FFMPEG")
end
# The welcome page shows a design, so SolidCraft's program runs, and the build waits for it forever
Engines.stop_all!()

if building
  relocate!()
  remember_order!()
  # Cleanly shut down the active windowing backend before saving the image.
  MiniFB.terminate!()
  scrub_for_image!()
  held = find_tasks([collect(values(Kip.modules)); collect(values(Base.loaded_modules))]; but=(Base.roottask, current_task()))
  isempty(held) || println("Each of these leads to a task. If Julia can't save the image now, one of them is why. Julia empties the ones of Base.\n  ", join(held, "\n  "))
end

"""
Run the code of a startup page that the app has never seen, and fail if it
fails. The code loads a file from its source, uses two of Julia's libraries
by their names, and reads Ladder itself, as code that adds to Ladder does.
It also loads a file of Units.jl that Ladder itself doesn't load, Money.jl.
"""
check_startup(dir) = begin
  was = STARTUP_FOLDER[]
  STARTUP_FOLDER[] = joinpath(dir, "startup")
  mkpath(STARTUP_FOLDER[])
  write(joinpath(STARTUP_FOLDER[], "more.jl"), "@use Dates: Date\nday() = Date(2026, 11, 18)\n")
  write(startup_page(), "# Home\n\n```julia\n@use \"./more\" day\n@use LibCURL: curl_version\n" *
                        "@use SQLite: DB, DBInterface\n@use Tables: columnnames, getcolumn\n" *
                        "@use \"github.com/jkroso/Units.jl\" week hr\n@use \"github.com/jkroso/Units.jl/Money.jl\" AUD\n" *
                        "db = DB()\n" *
                        "row = first(DBInterface.execute(db, \"SELECT 1 + 1 AS n\"))\n" *
                        "const said = (string(day()), unsafe_string(curl_version()), Ladder.startup_page(), string(convert(AUD/hr, 168AUD/week)), getcolumn(row, first(columnnames(row))))\n```\n")
  m = run_startup!()
  STARTUP_FOLDER[] = was
  isempty(STARTUP[][1]) || error("The code of a startup page failed: ", STARTUP[][1])
  said = Base.invokelatest(getglobal, m, :said)
  said[1] == "2026-11-18" || error("The code of a startup page gave the wrong day")
  said[4] == "1.00 AUD/hr" || error("The code of a startup page gave the wrong wage: ", said[4])
  said[5] == 2 || error("The code of a startup page gave the wrong SQLite answer: ", said[5])
end

"""
Compile a cache of a package that the app wasn't built with, and load the
package from it. Julia compiles a cache in a second process, which starts from
the app's own image, and Julia's linker makes the cache's compiled code into a
library. The package needs a standard library that the image may not hold.
The cache goes in `dir`, and an app that can't compile a cache does nothing.
"""
check_cache(dir) = begin
  can_cache() || return false
  pkg = joinpath(dir, "Rung")
  mkpath(joinpath(pkg, "src"))
  write(joinpath(pkg, "Project.toml"), "name = \"Rung\"\nuuid = \"5a1f0c1e-1111-4222-8333-0123456789ab\"\n\n" *
                                       "[deps]\nDates = \"ade2ca70-3891-5945-98fb-dc099432e06a\"\nCRC32c = \"8bf52ea8-c179-5cab-976a-9e18b702a9bc\"\n")
  write(joinpath(pkg, "src", "Rung.jl"), "module Rung\nusing Dates, CRC32c\nday() = Date(2026, 11, 26)\nsum() = crc32c(\"ladder\")\nprecompile(day, ())\nend\n")
  depot = joinpath(dir, "depot")
  pushfirst!(DEPOT_PATH, depot)
  pushfirst!(LOAD_PATH, pkg)
  try
    id = Base.PkgId(Base.UUID("5a1f0c1e-1111-4222-8333-0123456789ab"), "Rung")
    made = Kip.compilecache(id, joinpath(pkg, "src", "Rung.jl"))
    made isa Exception && error("The app didn't compile a cache: ", sprint(showerror, made))
    m = Base.require(id)
    origin = get(Base.pkgorigins, id, nothing)
    (origin !== nothing && origin.cachepath !== nothing && startswith(origin.cachepath, depot)) || error("The app loaded a package from its source, not from the cache it compiled")
    string(Base.invokelatest(m.day)) == "2026-11-26" || error("A package from a cache gave the wrong day")
  finally
    filter!(!=(depot), DEPOT_PATH)
    filter!(!=(pkg), LOAD_PATH)
  end
  # Also verify compiling and preloading a cache-ready `.lad` extension against LadderMod
  lad = joinpath(dir, "Demo.lad")
  mkpath(lad)
  write(joinpath(lad, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(lad, "view.jl"), """
@use "./host" ladder
const Ladder = ladder[]
const REGISTERED = Ref(false)
demo_register!() = (REGISTERED[] = true; nothing)
__init__() = demo_register!()
Base.generating_output() || demo_register!()
""")
  write(joinpath(lad, "main.jl"), """
@use "./host" ladder
start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
""")
  ext_root = joinpath(dir, "ext-cache")
  build_ext_cache!(ext_root, lad, UNPACK_STAMP, LadderMod) || error("The app didn't compile a `.lad` extension cache")
  preload_ext_cache!(ext_root, lad, UNPACK_STAMP) || error("The app didn't preload the `.lad` extension cache")
  v = Base.invokelatest(Kip.require(joinpath(lad, "main.jl"), lad).start, LadderMod)
  Base.invokelatest(getglobal, v, :REGISTERED)[] || error("A cached `.lad` extension didn't run `__init__()`")
  # Also verify offline installation, compilation, and preloading of a community-package `.lad` extension
  comm_pkg = joinpath(dir, "SelfTestComm")
  mkpath(joinpath(comm_pkg, "src"))
  write(joinpath(comm_pkg, "Project.toml"),
        "name = \"SelfTestComm\"\nuuid = \"5a1f0c1e-2222-4333-8444-0123456789ab\"\nversion = \"0.1.0\"\n")
  write(joinpath(comm_pkg, "src", "SelfTestComm.jl"),
        "module SelfTestComm\ngreeting() = \"community-ok\"\nend\n")
  comm_lad = joinpath(dir, "DemoComm.lad")
  mkpath(comm_lad)
  write(joinpath(comm_lad, "Project.toml"),
        "[deps]\nSelfTestComm = \"5a1f0c1e-2222-4333-8444-0123456789ab\"\n\n[sources]\nSelfTestComm = {path = \"../SelfTestComm\"}\n")
  write(joinpath(comm_lad, "host.jl"), "const ladder = Ref{Module}()\n")
  write(joinpath(comm_lad, "helper.jl"), "@use SelfTestComm: greeting\ncomm_greeting() = greeting()\n")
  write(joinpath(comm_lad, "view.jl"), """
@use "./host" ladder
@use "./helper" comm_greeting
using SelfTestComm
const Ladder = ladder[]
const REGISTERED = Ref(false)
const SAID = Ref(("", ""))
demo_comm_register!() = (REGISTERED[] = true; SAID[] = (SelfTestComm.greeting(), comm_greeting()); nothing)
__init__() = demo_comm_register!()
Base.generating_output() || demo_comm_register!()
""")
  write(joinpath(comm_lad, "main.jl"), """
@use "./host" ladder
start(L::Module) = (ladder[] = L; Kip.require("./view", @__DIR__))
""")
  old_offline = Pkg.OFFLINE_MODE[]
  comm_depot = joinpath(dir, "comm-depot")
  mkpath(comm_depot)
  Pkg.offline(true)
  pushfirst!(DEPOT_PATH, comm_depot)
  try
    user_env = joinpath(dir, "env")
    build_ext_cache!(ext_root, comm_lad, UNPACK_STAMP, LadderMod; user_env) ||
      error("The app didn't compile a community-package `.lad` extension cache")
    preload_ext_cache!(ext_root, comm_lad, UNPACK_STAMP; user_env) ||
      error("The app didn't preload the community-package `.lad` extension cache")
    vc = Base.invokelatest(Kip.require(joinpath(comm_lad, "main.jl"), comm_lad).start, LadderMod)
    Base.invokelatest(getglobal, vc, :REGISTERED)[] ||
      error("A cached community-package `.lad` extension didn't run `__init__()`")
    Base.invokelatest(getglobal, vc, :SAID)[] == ("community-ok", "community-ok") ||
      error("A cached community-package `.lad` extension returned the wrong value")
  finally
    filter!(!=(comm_depot), DEPOT_PATH)
    Pkg.offline(old_offline)
  end
  true
end

"Each global that `code` reads, into `out`"
globals_in!(out, code) = begin
  code isa GlobalRef && push!(out, code)
  code isa Expr && foreach(a -> globals_in!(out, a), code.args)
  code isa Core.GotoIfNot && globals_in!(out, code.cond)
  code isa Core.ReturnNode && isdefined(code, :val) && globals_in!(out, code.val)
  out
end

"""
Look for a name that the code of the app or Ladder reads and nothing defines,
like one that a file's `@use` line leaves out. Julia says nothing about it until
that line of code runs, which can be when the app opens. Names with a # are
Julia's own.
"""
check_names() = begin
  looked, gone = Ref(0), Set{String}()
  Base.visit(Core.methodtable) do m
    ours = m.module === Main || startswith(string(nameof(m.module)), "L/")
    (ours && isdefined(m, :source) && m.source !== nothing) || return
    looked[] += 1
    for r in foldl(globals_in!, Base.uncompressed_ir(m).code; init=GlobalRef[])
      isdefined(r.mod, r.name) || '#' in string(r.name) || push!(gone, "$(r.name) in $(m.name) of $(m.module)")
    end
  end
  isempty(gone) || error("The app's code uses names that nothing defines: ", join(sort!(collect(gone)), ", "))
  looked[]
end

"Check that the app can have Julia write down in the folder `dir` what it compiles"
check_learning(dir) = begin
  use_caches!(dir) || error("The app can't write down what Julia compiles")
  Base.invokelatest(Core.eval(Module(), :(x -> x + 1)), 1)   # Julia has to compile this, and keeps the file open from here on
  any(f -> filesize(f) > 0, readdir(dir; join=true)) || error("Julia didn't write down what it compiled")
end

"The app's self-test: the pages as the app writes them out, the code of a startup page, a cache of a package if the app can compile one, then some typing, then a shell in a terminal's file"
self_test() = begin
  occursin(".app/Contents/Resources", pwd()) && error("GLFW moved the working folder inside the app bundle: ", pwd())
  Sys.isapple() && Base.invokelatest(check_names)   # code for another system can name what only it has
  dir = mktempdir()
  welcome = unpack(dir)
  extensions = joinpath(dirname(welcome), "settings", "extensions")
  Kip.repos == extensions || error("Kip.repos was not set to settings/extensions")
  Kip.fallback_repos == [joinpath(dir, "source")] || error("Kip.fallback_repos was not set to source")
  builtin_proj = joinpath(dir, "builtin-env", "Project.toml")
  isfile(builtin_proj) || error("builtin-env/Project.toml was not created")
  occursin("Kip =", read(builtin_proj, String)) || error("builtin-env/Project.toml does not list Kip")
  user_proj = joinpath(dir, "env", "Project.toml")
  isfile(user_proj) || error("env/Project.toml was not created")
  isempty(strip(read(user_proj, String))) || error("fresh env/Project.toml should be empty")
  # Run unpack a second time to exercise the stamped fast path too
  unpack(dir) == welcome || error("Stamped unpack returned a different welcome path")
  # Extensions and live blocks can draw any Bootstrap icon without reading UI.jl's build-time Icons folder
  (length(UIIcon.icon_cache) >= 2000 && haskey(UIIcon.icon_cache, "cpu")) ||
    error("UI.icon_cache is missing bundled Bootstrap icons (has $(length(UIIcon.icon_cache)))")
  load_icon("cpu")
  check_pages(dirname(welcome))
  check_startup(dir)
  isempty(readdir(extensions)) || error("Bundled packages leaked into settings/extensions: ", join(readdir(extensions), ", "))
  check_cache(dir) && Core.println(Core.stdout, "The app compiled a cache of a package and loaded it.")
  warm_up()
  check_pdf()
  check_letters()
  check_media()
  check_system()
  Sys.isapple() || OneLadder.check()
  check_terminal(shell=true)
  Engines.stop_all!()
  # Last, since a startup page would use the caches of the person's own Ladder from here on
  can_cache() && check_learning(joinpath(dir, "learned"))
  # On Windows, DLL caches loaded during check_cache stay open until exit, so rm can return ENOTEMPTY
  try rm(dir, recursive=true, force=true) catch end
end

"Have the startup page load compiled code and compile what's missing, and write down in the folder `learned` what Julia compiles in use"
use_caches!(learned) = begin
  EXT_CACHE_PRELOAD[] = preload_startup_exts!
  EXT_CACHE_BUILD[] = build_startup_exts!
  LEARNED_LOAD[] = load_learned_code!
  LEARN[] = learn_code!
  trace_compiles!(learned)
end

"Open the file or folder named in `args`, or the startup page"
open_ladder(args) = begin
  move_old_folders!()   # before the pages are written into the app's folder
  unpack(support())     # the startup page links to these pages
  can_cache() && use_caches!(learned_dir())
  # The window opens the files that macOS asks for: one you double-clicked to start the app, and any after that
  Opened.listen()
  inbox[] = Opened.files
  # MiniFB's wake says that the window has something new, so it draws all of itself, not just its turning rings
  Opened.wake[] = @cfunction(MiniFB.wake!, Cvoid, ())
  STARTUP_WAKE[] = Opened.wake[]
  Sys.isapple() && return open_editor(args)
  # Windows and Linux start another Ladder for each file. That one gives its files to this one, while this one has a window.
  began = Ref(false)
  has_window() = any(isopen, copy(MiniFB.windows)) ? (began[] = true) : !began[]
  OneLadder.take!(takes=has_window) do files
    # It answers at once. The window can be busy, as while it opens.
    Threads.@spawn on_main() do
      append!(Opened.files, isempty(files) ? [""] : files)
      MiniFB.wake!()
    end
  end
  try
    open_editor(args)
  finally
    OneLadder.stop!()
  end
end

"""
True when the app's own starter started this process. It gives Julia an empty
program to run (starter.c). Julia also starts itself with the app's image, to
run code of its own. On Windows, a Julia that ends does so when it couldn't
delete a temporary file, and each of those would open a window of Ladder.
"""
is_app() = isempty(PROGRAM_FILE) && all(c -> isempty(c[2]), Base.unsafe_load_commands(Base.JLOptions().commands))

"""
Say in a window that Ladder had to close, with the error `e` and where its
record is. Only Windows needs it, where a program that ends by itself leaves
nothing on the screen.
"""
say_crash(e, record) = begin
  Sys.iswindows() || return nothing
  why = replace(first(sprint(showerror, e), 400), '\0' => ' ')
  words = "Ladder had to close.\n\n$why\n\nThe record of it is in $record"
  ccall((:MessageBoxW, "user32"), Cint, (Ptr{Cvoid}, Cwstring, Cwstring, UInt32), C_NULL, words, "Ladder", 0x00010010)   # a red cross, in front of the other windows
  nothing
end

"""
On a Linux computer with no curl, have Ladder use the one in the app. That one
doesn't know where the computer keeps its list of who to trust on the web.
"""
use_own_curl!(tools=normpath(Sys.BINDIR, "..", "lib", "tools")) = begin
  (Sys.islinux() && Sys.which("curl") === nothing && isfile(joinpath(tools, "curl"))) || return nothing
  ENV["PATH"] = get(ENV, "PATH", "/usr/bin:/bin") * ":" * tools
  list = NetworkOptions.ca_roots_path()
  haskey(ENV, "CURL_CA_BUNDLE") || !isfile(list) || (ENV["CURL_CA_BUNDLE"] = list)
  nothing
end

"""
On Windows, have Ladder work in the home folder, and run only programs that are
installed. The File Explorer starts Ladder in the folder of the file that you
open. Windows looks for a program like curl there first, so a curl.exe that
came in your Downloads folder would run.
"""
work_at_home!() = begin
  Sys.iswindows() || return nothing
  get!(ENV, "NoDefaultCurrentDirectoryInExePath", "Ladder")
  try cd(homedir()) catch end
  nothing
end

function (@main)(args::Vector{String})
  is_app() || return 0
  args = [startswith(a, '-') ? a : Remote.named_place(a) for a in args]
  Sys.isapple() || "--self-test" in args || OneLadder.first!(args) || return 0   # another Ladder is open, and has the files now
  # The next Ladder to start gets its answer while the window waits for a key. macOS gives files to Ladder itself.
  Sys.isapple() || own_io!()
  work_at_home!()
  use_own_curl!()
  run_app(open_ladder, args, self_test;
          on_crash=(e, bt, a) -> begin
            record = crash_log_path(support())
            log_crash!(e, bt; path=record, version=APP_VERSION, args=a, context=crash_context(editors))
            say_crash(e, record)
          end)
end
