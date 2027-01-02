# Builds Ladder as a standalone Mac app with JuliaC. build.jl includes this
# file and calls `Bundle.build_app`:
#
#     julia +nightly --project=. app/build.jl
#     julia +nightly --project=. app/build.jl --install
#
# It writes the app into build/, checks it with the app's self-test, and prints
# how much space each part takes. The app runs without Julia installed.
# `--install` then copies it into /Applications, in place of any copy already
# there. JuliaC must be in your global environment (`] add JuliaC`), and you need
# a C compiler, such as the one in Xcode's command line tools.
#
# These environment variables change how it's built:
#
#   APP_SIGN=...         who signs the app: the name of a certificate in your keychain, like
#                        "Developer ID Application". It's your Developer ID certificate if
#                        your keychain has one. `-` signs it for this Mac only, and each
#                        build is then a new app to macOS, so the Keychain asks for your
#                        password again before the app can read its email passwords.
#   APP_RELEASE=0        1 signs each program and library with a time stamp and the hardened
#                        runtime, as Apple needs before it notarises the app. release.jl sets
#                        this. Without it, the app is marked as built on this Mac, and it
#                        doesn't update itself. See update.jl.
#   APP_CPU=apple-m1     the CPUs to compile for. apple-m1 runs on every Apple Silicon Mac.
#   APP_STRIP=           what to leave out: `metadata` leaves out docstrings and line numbers,
#                        and `ir` the code Julia would need to compile anything new while
#                        the app runs. Ladder keeps both. The open box of a function or a
#                        module shows its documentation, and an error says where it happened.
#   APP_PRUNE=0          1 deletes the native libraries the self-test didn't load. It's 1 for
#                        APP_FORM=program.
#   APP_PROJECT=path     the Julia project to build from, if not Ladder's own.
#   APP_FORM=image       where the app's image is. `image` keeps it in a file of its own,
#                        lib/<program>.dylib, and the app's program is a small starter (starter.c) that
#                        loads it. That app can compile a cache of a package that it wasn't built with,
#                        as a plug-in is: Julia compiles a cache in a second process, which must start
#                        from the same image. `program` puts the image inside the app's program, as
#                        the apps up to 0.5.0 had it. That app is about 260 MB smaller, and loads only
#                        what it was built with.
#   APP_KIP=path         a folder of Kip to build with, in place of the Kip that Julia's own list of
#                        packages has.
#   APP_ANY_JULIA=0      1 builds with a Julia older than 1.15, which build.jl refuses otherwise.
#
# The app's entry point is app.jl, which starts with start.jl.

module Bundle

using JuliaC, Kip
import Pkg, TOML
@use "./facts" => Facts

option(name, default) = get(ENV, "APP_$name", default)

"The name of the Developer ID certificate in your keychain, or `-` when there's none"
developer_id() = Sys.isapple() ? try
  m = match(r"\"(Developer ID Application: [^\"]+)\"", read(`security find-identity -v -p codesigning`, String))
  m === nothing ? "-" : String(m[1])
catch
  "-"
end : "-"

"The certificate name to sign the app with, from APP_SIGN or the keychain"
default_signer() = option("SIGN", developer_id())

"True when building a release (APP_RELEASE=1)"
is_releasing() = option("RELEASE", "0") == "1"

"""
A new folder with a copy of `dir`'s project files and nothing else. JuliaC
copies all of the project folder it's given, and Ladder's holds build/, where
the app is.
"""
project_files(dir) = begin
  copy = mktempdir()
  for f in readdir(dir)
    occursin(r"^(Julia)?(Project|Manifest|LocalPreferences).*\.toml$", f) && cp(joinpath(dir, f), joinpath(copy, f))
  end
  copy
end

"""
Put the Skia that `project` loads in the app, if it has one of its own: see
build_skia.jl in MiniFB.jl. JuliaC copies the one that comes with the Skia
package, and the app loads the one that's in that place.
"""
use_own_skia(contents, project) = begin
  file = joinpath(project, "LocalPreferences.toml")
  own = get(get(isfile(file) ? TOML.parsefile(file) : Dict(), "Skia_jll", Dict()), "libskia_path", nothing)
  own === nothing && return
  places = filter(p -> basename(p) == "libskia.dylib", files_in(joinpath(contents, "share", "julia", "artifacts")))
  isempty(places) && error("JuliaC put no libskia.dylib in the app")
  foreach(p -> cp(own, p, force=true), places)
end

"Prepare a clean copy of the Julia project to build from, applying APP_PROJECT and APP_KIP"
prepare_project() = begin
  project = project_files(option("PROJECT", Facts.ROOT))
  # JuliaC hides Julia's own list of packages from the build, so the folder of Kip goes into the build's copy of the project
  kip = option("KIP", "")
  isempty(kip) || run(`$(Base.julia_cmd()) --startup-file=no --project=$project -e "using Pkg; Pkg.develop(path=ARGS[1])" $kip`)
  project
end

"Comma-separated UUIDs of packages in `project`'s Manifest.toml that a registry lists, so the built app doesn't have to scan registries on every start"
registered_manifest_uuids(project) = begin
  manifest = joinpath(project, "Manifest.toml")
  isfile(manifest) || return ""
  regs = try Pkg.Registry.reachable_registries() catch; return "" end
  isempty(regs) && return ""
  parsed = TOML.parsefile(manifest)
  deps = get(parsed, "deps", Dict())
  out = String[]
  for entries in values(deps), entry in entries
    u = get(entry, "uuid", nothing)
    u isa AbstractString || continue
    uuid = try Base.UUID(u) catch; continue end
    any(r -> haskey(r, uuid), regs) && push!(out, String(u))
  end
  for id in keys(Base.loaded_modules)
    id.uuid === nothing && continue
    any(r -> haskey(r, id.uuid), regs) && push!(out, string(id.uuid))
  end
  join(sort!(unique!(out)), ",")
end

# --- the packages Kip gets from GitHub ------------------------------------------
#
# Ladder names UI.jl and other packages by their GitHub paths. When Ladder
# runs from its source, Kip loads a linked package from its folder if the
# folder has changes that aren't committed, and from a copy of its last commit
# if not. While Julia builds an app, Kip can't ask Git which of those to use,
# and it loads the newest copy it has of any commit. That copy can be older than
# what you've been running. So the build first asks Kip where each package is,
# and gives the build a folder of links to those places to use as Kip's own.

"Each `.jl` and `.md` file under `dir`, apart from those in hidden folders and build folders"
source_files(dir) = begin
  found = String[]
  for (folder, folders, files) in walkdir(dir)
    filter!(f -> !startswith(f, ".") && f != Facts.BUILD_DIR_NAME, folders)
    append!(found, joinpath(folder, f) for f in files if endswith(f, ".jl") || endswith(f, ".md"))
  end
  found
end

"""
Where a normal run finds each GitHub package that Ladder's code names, or that
one of those packages names. Each key is a `(user, repo)`.
"""
find_packages() = begin
  places = Dict{Tuple{String,String},String}()
  waiting = [Facts.ROOT]
  while !isempty(waiting)
    for file in source_files(pop!(waiting)), m in eachmatch(r"\"github\.com/([\w\-.]+)/([\w\-.]+)", read(file, String))
      key = (String(m[1]), String(m[2]))
      (haskey(places, key) || !isdir(joinpath(Kip.repos, key...))) && continue
      places[key] = try
        rstrip(Kip.checkout_repo(Kip.getrepo(key...), key..., nothing), ('/', '\\'))
      catch
        # Kip can't tell which commit to use, so use the folder as it is
        realpath(joinpath(Kip.repos, key...))
      end
      push!(waiting, places[key])
    end
  end
  places
end

"True when the repository at `place` has changes that aren't committed, or has no commits yet"
dirty(place) = try Kip.LibGit2.isdirty(Kip.LibGit2.GitRepo(place)) catch; true end

"The packages that the app would be built from a folder with changes that aren't committed"
uncommitted(packages=find_packages()) =
  sort!(["$user/$repo" for ((user, repo), place) in packages
         if isdir(joinpath(place, ".git")) && dirty(place)])

"Link directory `src` at `dst`, falling back to a directory junction on Windows"
link_dir(src, dst) = try
  symlink(src, dst)
catch
  Sys.iswindows() ? run(pipeline(`cmd /c mklink /J $dst $src`, stdout=devnull, stderr=devnull)) : rethrow()
end

"A folder to be Kip's own while the app is built. It holds a link to where each package is."
package_links(packages) = begin
  dir = mktempdir()
  for ((user, repo), place) in packages
    mkpath(joinpath(dir, "repos", user))
    link_dir(place, joinpath(dir, "repos", user, repo))
  end
  dir
end

"""
Build `entry` into build/`name`.app, with the program in Contents/MacOS/`program`.
`id` is its bundle identifier and `version` its version, like "1.2.0". `threads` sets how many threads the app runs
with, in the form of Julia's `--threads` option. `icon` is a PNG 1024 pixels
square to show for the app. `plist` holds more keys for its Info.plist. `helpers`
are the paths of other programs to put in Contents/MacOS beside the app's own.
Returns the path to the app.
"""
build_app(; name, program, id, entry, version="1.0", threads=nothing, icon=nothing, plist="", helpers=String[], parts=Pair{String,String}[],
            releasing=is_releasing(), signer=default_signer(), packages=find_packages()) = begin
  # Every PC since 2009 has x86-64-v2, and Windows 11 needs it. It rounds a number with one instruction, which laying out a page does a lot.
  cpu = option("CPU", Sys.isapple() ? "apple-m1" : Sys.ARCH === :x86_64 ? "x86-64-v2" : "generic")
  strips = split(option("STRIP", ""), ',', keepempty=false)
  imaged = option("FORM", "image") == "image"
  # An app that can compile a cache keeps every library. A package that it loads later can need one
  # that Ladder itself never loads: Poppler's needs the libiconv that the image names and doesn't use.
  prune = Sys.isapple() && option("PRUNE", imaged ? "0" : "1") == "1"
  project = prepare_project()

  out = Facts.BUILD_DIR
  bundle = joinpath(out, program * "-bundle")
  app = Sys.isapple() ? joinpath(out, name * ".app") : joinpath(out, name)
  contents = Sys.isapple() ? joinpath(app, "Contents") : app
  rm(bundle, recursive=true, force=true)
  rm(app, recursive=true, force=true)

  # Kip normally keeps a compiled cache of each file it loads. Julia can't make
  # those while it builds an app, so Kip includes the files directly instead.
  kip_dir = package_links(packages)
  ENV["KIP_FROZEN"] = "1"
  ENV["KIP_DIR"] = kip_dir
  ENV["APP_REGISTERED"] = registered_manifest_uuids(project)
  bundle_stage = mktempdir()
  ENV["APP_BUNDLE_DIR"] = bundle_stage
  changed = uncommitted(packages)
  isempty(changed) || println("Building with the changes that aren't committed in ", join(changed, ", ", " and "))

  options = threads === nothing ? Dict{String,String}() : Dict("threads" => threads)
  img_ext = Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so"
  exe_ext = Sys.iswindows() ? ".exe" : ""
  build_time = try
    @elapsed begin
      image = ImageRecipe(output_type=imaged ? "--output-sysimage" : "--output-exe", file=entry, project=project, cpu_target=cpu,
                          trim_mode="no", julia_args=["--strip-$s" for s in strips], jl_options=imaged ? Dict{String,String}() : options)
      # On macOS the image goes in lib beside Julia's libraries; on Windows JuliaC puts libraries in bin
      link = LinkRecipe(image_recipe=image, outname=joinpath(bundle, imaged ? program * img_ext : program * exe_ext),
                        rpath=(imaged && !Sys.iswindows()) ? "." : "@bundle")
      compile_products(image)
      # JuliaC links in a few lines of C that set Julia's options again as the image loads. That drops the
      # program that the starter gave with -e, and the starter gives the options itself.
      imaged && filter!(o -> !occursin("jl-options", o), image.extra_objects)
      link_products(link)
      bundle_products(BundleRecipe(link_recipe=link, output_dir=bundle))
    end
  finally
    delete!(ENV, "APP_BUNDLE_DIR")
    delete!(ENV, "KIP_DIR")
    try rm(kip_dir, recursive=true, force=true) catch end
  end

  mkpath(contents)
  for part in readdir(bundle)
    dest = Sys.isapple() && part == "bin" ? "MacOS" : part
    mv(joinpath(bundle, part), joinpath(contents, dest); force=true)
  end
  rm(bundle)
  mkpath(joinpath(contents, "Resources"))
  if isdir(bundle_stage) && !isempty(readdir(bundle_stage))
    dest = joinpath(contents, "Resources", "bundle")
    try
      mv(bundle_stage, dest)
    catch
      cp(bundle_stage, dest; force=true)
      rm(bundle_stage, recursive=true, force=true)
    end
  else
    rm(bundle_stage, recursive=true, force=true)
  end

  if Sys.isapple()
    use_own_skia(contents, project)
    imaged && starter!(contents, program, threads)
    foreach(h -> cp(h, joinpath(contents, "MacOS", basename(h))), helpers)
    if icon !== nothing
      make_icns(icon, joinpath(contents, "Resources", "AppIcon.icns"))
      plist = "  <key>CFBundleIconFile</key><string>AppIcon</string>\n" * plist
    end
    write(joinpath(contents, "Info.plist"), """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>CFBundleName</key><string>$name</string>
        <key>CFBundleDisplayName</key><string>$name</string>
        <key>CFBundleIdentifier</key><string>$id</string>
        <key>CFBundleVersion</key><string>$version</string>
        <key>CFBundleShortVersionString</key><string>$version</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleExecutable</key><string>$program</string>
        <key>LSMinimumSystemVersion</key><string>$(Facts.MIN_MACOS)</string>
        <key>NSHighResolutionCapable</key><true/>
      $(plist)</dict>
      </plist>
      """)
  elseif Sys.iswindows()
    ico = nothing
    if icon !== nothing
      ico = joinpath(contents, "Resources", "AppIcon.ico")
      make_ico(icon, ico)
    end
    imaged && windows_starter!(contents, program, threads; icon=ico)
    bundle_windows_dlls!(joinpath(contents, "bin"))
    foreach(h -> cp(h, joinpath(contents, "bin", basename(h)); force=true), helpers)
    write_installer!(contents, name, program)
  else
    imaged && linux_starter!(contents, program, threads)
    bundle_script_engine!(joinpath(contents, "lib", "webkit"))
    icon === nothing || cp(icon, joinpath(contents, "Resources", program * ".png"); force=true)
    write_installer!(contents, name, program)
    println("Trimming what only a compiler reads saved ", mb(trim_artifacts(contents)))
  end

  for (place, from) in parts
    to = joinpath(contents, place)
    mkpath(dirname(to))
    cp(from, to; force=true)
  end

  executable = Sys.isapple() ? joinpath(contents, "MacOS", program) : joinpath(contents, "bin", program * exe_ext)
  loaded = self_test(contents, executable)
  own = count(p -> Sys.iswindows() ? startswith(lowercase(p), lowercase(contents)) : startswith(p, contents), loaded)
  println("The self-test loaded ", length(loaded), " libraries, ", own, " of them the app's own")
  if Sys.isapple()
    if prune
      println("Pruning removed ", mb(prune_libraries(contents, loaded; imaged)))
      println("Stand-ins for unused libraries saved ", mb(stub_unused_libraries(contents)))
      self_test(contents, executable)
    elseif imaged
      println("Trimming macOS-unused artifacts saved ", mb(trim_artifacts(contents)))
      self_test(contents, executable)
    end
    sign(app; signer, releasing)
  end

  println("\nBuilt in ", round(build_time / 60, digits=1), " minutes with cpu=$cpu strip=$(join(strips, ','))",
          prune ? " pruned" : "")
  println(app, ": ", mb(disk_size(app)))
  parts = Sys.isapple() ?
    ("MacOS/$program", "lib", "Resources", "share", (imaged ? ("lib/$program.dylib", "libexec") : ())...) :
    Sys.iswindows() ? ("bin/$program.exe", "bin", "Resources", "share", (imaged ? ("bin/$program.dll", "libexec") : ())...) :
    ("bin", "lib", "Resources", "share", (imaged ? ("lib/$program.so", "libexec") : ())...)
  for part in parts
    p = joinpath(contents, part)
    ispath(p) && println("  ", rpad(part, 18), lpad(mb(disk_size(p)), 10))
  end
  app
end

mb(n) = string(round(n / 1e6, digits=1), " MB")

"""
Give an app whose image is a file of its own what starts it, and what it needs
to compile a cache of a package:

- its program, starter.c, which loads the image with Julia's own code
- Julia's own starter, as bin/julia. Julia runs that one, with the same image,
  each time it compiles a cache. Julia looks for it in the `bin` that's beside
  the `lib` its own library is in, not beside the app's program.
- Julia's own tools, in libexec/julia: its linker, which makes a cache's
  compiled code into a library, and the few programs its libraries run
- the source of Julia's standard libraries, for a package that needs one that
  the image doesn't hold, and the test helpers that one of them runs
"""
starter!(contents, program, threads) = begin
  macos = joinpath(contents, "MacOS")
  mkpath(macos)
  flags = threads === nothing ? String[] : ["-DTHREADS=\"$threads\""]
  run(`clang -O1 $(Facts.STARTER_FILE) -DIMAGE=\"$program.dylib\" $flags -o $(joinpath(macos, program))
       -L$(joinpath(contents, "lib")) -ljulia -Wl,-rpath,@executable_path/../lib`)
  mkpath(joinpath(contents, "bin"))
  cp(joinpath(Sys.BINDIR, "julia"), joinpath(contents, "bin", "julia"))
  # Julia's linker, and the 7z that Pkg runs as its own cache is compiled
  mkpath(joinpath(contents, "libexec"))
  cp(joinpath(Sys.BINDIR, Base.PRIVATE_LIBEXECDIR), joinpath(contents, "libexec", "julia"))
  # From Julia 1.14, the linker reads two files that it expects beside the app's image, and Pkg
  # works out which versions to install with libpicosat. JuliaC leaves all three out
  own = normpath(Sys.BINDIR, Base.PRIVATE_LIBDIR)
  for (file, to) in (("libSystem.tbd", "lib"), ("libclang_rt.osx.a", "lib"), ("libpicosat.dylib", joinpath("lib", "julia")))
    isfile(joinpath(own, file)) && cp(joinpath(own, file), joinpath(mkpath(joinpath(contents, to)), file); force=true)
  end
  stdlib = joinpath(contents, "share", "julia", "stdlib")
  mkpath(stdlib)
  cp(Sys.STDLIB, joinpath(stdlib, basename(Sys.STDLIB)))
  # The REPL library runs a few of Julia's test helpers as its cache is compiled, and JuliaInterpreter needs the REPL
  helpers = joinpath("share", "julia", "test", "testhelpers")
  mkpath(joinpath(contents, dirname(helpers)))
  cp(normpath(Sys.BINDIR, "..", helpers), joinpath(contents, helpers))
  nothing
end

"""
Build the Linux starter (`bin/<program>`), and give the app what it needs to
compile a cache of a package, as `starter!` does on a Mac.
"""
linux_starter!(contents, program, threads) = begin
  bindir, lib = joinpath(contents, "bin"), joinpath(contents, "lib")
  mkpath(bindir)
  flags = threads === nothing ? String[] : ["-DTHREADS=\"$threads\""]
  # RPATH and not RUNPATH: Julia's own libraries find each other with it too
  paths = "-Wl,--disable-new-dtags,-rpath,\$ORIGIN/../lib,-rpath,\$ORIGIN/../lib/julia,--allow-shlib-undefined"
  run(`cc -O1 $(Facts.STARTER_FILE) -DIMAGE=\"$program.so\" $flags -o $(joinpath(bindir, program)) -L$lib -ljulia $paths`)
  cp(joinpath(Sys.BINDIR, "julia"), joinpath(bindir, "julia"); force=true)
  mkpath(joinpath(contents, "libexec"))
  cp(joinpath(Sys.BINDIR, Base.PRIVATE_LIBEXECDIR), joinpath(contents, "libexec", "julia"); force=true)
  # What Julia's linker puts around a cache's code, and the library that Pkg works out versions with
  own = normpath(Sys.BINDIR, Base.PRIVATE_LIBDIR)
  for file in readdir(own)
    (endswith(file, r"\.[oa]") || startswith(file, "libpicosat.so")) && file != "libjulia-internal.a" || continue
    to = mkpath(joinpath(lib, "julia"))
    ispath(joinpath(to, file)) || cp(joinpath(own, file), joinpath(to, file); follow_symlinks=true)
  end
  stdlib = joinpath(contents, "share", "julia", "stdlib")
  mkpath(stdlib)
  cp(Sys.STDLIB, joinpath(stdlib, basename(Sys.STDLIB)); force=true)
  helpers = joinpath("share", "julia", "test", "testhelpers")
  mkpath(joinpath(contents, dirname(helpers)))
  cp(normpath(Sys.BINDIR, "..", helpers), joinpath(contents, helpers); force=true)
  nothing
end

"""
Copy the script engine that this computer has, WebKitGTK's JavaScriptCore, into
`dir`, with the ICU libraries that it was built for. Each release of a Linux
system has another version of ICU, so an app that only named the engine would
find it on few of them. jsc.jl in UI.jl loads it from there.
"""
bundle_script_engine!(dir) = begin
  named = Dict(String(m[1]) => String(m[2]) for m in eachmatch(r"^\s*(\S+) .*=> (\S+)$"m, read(`ldconfig -p`, String))
               if occursin(Sys.ARCH === :aarch64 ? "AArch64" : "x86-64", m.match))
  engine = "libjavascriptcoregtk-4.1.so.0"
  haskey(named, engine) || error("The build needs the script engine that the app takes with it. Install it with `apt install libjavascriptcoregtk-4.1-0`.")
  mkpath(dir)
  waiting, done = [engine], Set{String}()
  while !isempty(waiting)
    name = pop!(waiting)
    name in done && continue
    push!(done, name)
    to = joinpath(dir, name)
    write(to, read(named[name]))
    chmod(to, 0o755)
    run(`patchelf --set-rpath $("\$ORIGIN") $to`)   # so that it finds the others beside it
    append!(waiting, filter(startswith("libicu"), split(read(`patchelf --print-needed $to`, String))))
  end
  println("Took the script engine from this computer: ", join(sort!(collect(done)), ", "))
  nothing
end

"""
Write `install.sh` into a Linux app, or `Install.cmd` into a Windows one: it puts
the app in the person's own folders, with an entry in the desktop's list of apps
or in the Start menu.
"""
write_installer!(contents, name, program) = begin
  file, from = Sys.iswindows() ? ("Install.cmd", "install.cmd") : ("install.sh", "install.sh")
  file = joinpath(contents, file)
  words = replace(read(joinpath(@__DIR__, from), String), "@NAME@" => name, "@PROGRAM@" => program,
                  "@ID@" => Facts.APP_ID, "@CLASS@" => Facts.CLICK_CLASS)
  write(file, Sys.iswindows() ? replace(words, "\r\n" => "\r\n", "\n" => "\r\n") : words)   # cmd.exe wants both ends of a line
  chmod(file, 0o755)
  nothing
end

"""
What `ladder.exe` tells Windows about itself: names of files that it gives to
Windows are in UTF-8. Without this, a C library such as Fontconfig can't open a
file in a folder like C:\\Users\\José. Windows has it since version 1903.
"""
const WINDOWS_MANIFEST = """
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application>
    <windowsSettings>
      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    </windowsSettings>
  </application>
</assembly>
"""

"Build the Windows GUI starter (`bin/<program>.exe`) and copy Julia's cache-compilation tools"
windows_starter!(contents, program, threads; icon=nothing) = begin
  bindir = joinpath(contents, "bin")
  mkpath(bindir)
  gcc = JuliaC.get_compiler_cmd()
  ccdir = dirname(first(gcc.exec))
  windres = joinpath(ccdir, "windres.exe")
  res_args = String[]
  tmp = mktempdir()
  try
    if isfile(windres)
      rc = joinpath(tmp, "app.rc")
      res = joinpath(tmp, "app.res")
      manifest = joinpath(tmp, "app.manifest")
      write(manifest, WINDOWS_MANIFEST)
      quoted(path) = "\"$(replace(abspath(path), '\\' => '/'))\""
      write(rc, "1 24 $(quoted(manifest))\n", icon !== nothing && isfile(icon) ? "1 ICON $(quoted(icon))\n" : "")
      run(`$windres $rc -O coff -o $res`)
      push!(res_args, res)
    end
    flags = String["-DIMAGE=\"$program.dll\""]
    threads === nothing || push!(flags, "-DTHREADS=\"$threads\"")
    run(`$gcc -O1 -mwindows $(Facts.STARTER_FILE) $res_args $flags -o $(joinpath(bindir, "$program.exe")) $(joinpath(bindir, "libjulia.dll"))`)
  finally
    rm(tmp, recursive=true, force=true)
  end
  cp(joinpath(Sys.BINDIR, "julia.exe"), joinpath(bindir, "julia.exe"); force=true)
  libexec = normpath(Sys.BINDIR, Base.PRIVATE_LIBEXECDIR)
  if isdir(libexec)
    mkpath(joinpath(contents, "libexec"))
    cp(libexec, joinpath(contents, "libexec", "julia"); force=true)
  end
  # Linker CRT objects and import libraries needed by lld.exe when compiling package/extension caches
  src_lib = normpath(Sys.BINDIR, "..", "lib")
  if isdir(src_lib)
    dst_lib = joinpath(contents, "lib")
    dst_jlib = joinpath(dst_lib, "julia")
    mkpath(dst_jlib)
    for f in readdir(src_lib)
      src = joinpath(src_lib, f)
      isfile(src) && cp(src, joinpath(dst_lib, f); force=true)
    end
    src_jlib = joinpath(src_lib, "julia")
    if isdir(src_jlib)
      for f in readdir(src_jlib)
        f == "sys.dll" && continue
        src = joinpath(src_jlib, f)
        isfile(src) || continue
        cp(src, joinpath(dst_jlib, f); force=true)
        endswith(f, ".o") && cp(src, joinpath(dst_lib, f); force=true)
      end
    end
  end
  stdlib = joinpath(contents, "share", "julia", "stdlib")
  mkpath(stdlib)
  cp(Sys.STDLIB, joinpath(stdlib, basename(Sys.STDLIB)); force=true)
  helpers = joinpath("share", "julia", "test", "testhelpers")
  src_helpers = normpath(Sys.BINDIR, "..", helpers)
  if isdir(src_helpers)
    mkpath(joinpath(contents, dirname(helpers)))
    cp(src_helpers, joinpath(contents, helpers); force=true)
  end
  nothing
end

"Copy Skia.dll and JavaScriptCore.dll (with its transitive DLL dependencies) into `bindir`"
bundle_windows_dlls!(bindir) = begin
  skias = filter(isfile, [
    get(ENV, "LADDER_SKIA_DLL", ""),
    joinpath(get(ENV, "WINDIR", "C:\\Windows"), "System32", "Skia.dll"),
  ])
  isempty(skias) || cp(first(skias), joinpath(bindir, "Skia.dll"); force=true)

  jsc_dir = get(ENV, "LADDER_JSC_DIR", "")
  if isempty(jsc_dir)
    env_dll = get(ENV, "LADDER_JSC_DLL", "")
    jsc_dir = isfile(env_dll) ? dirname(env_dll) : joinpath(homedir(), "ladder-win", "webkit")
  end
  isdir(jsc_dir) && isfile(joinpath(jsc_dir, "JavaScriptCore.dll")) || return nothing

  avail = Dict(lowercase(f) => f for f in readdir(jsc_dir) if endswith(lowercase(f), ".dll"))
  ccdir = dirname(first(JuliaC.get_compiler_cmd().exec))
  objdump = joinpath(ccdir, "objdump.exe")
  need = Set{String}()
  if isfile(objdump)
    queue = ["JavaScriptCore.dll"]
    while !isempty(queue)
      f = pop!(queue)
      lf = lowercase(f)
      haskey(avail, lf) || continue
      real = avail[lf]
      real in need && continue
      push!(need, real)
      out = read(`$objdump -p $(joinpath(jsc_dir, real))`, String)
      for m in eachmatch(r"DLL Name:\s*(\S+)", out)
        push!(queue, String(m[1]))
      end
    end
  else
    for (lf, real) in avail
      (lf == "javascriptcore.dll" || lf == "wtf.dll" || startswith(lf, "icu") ||
       startswith(lf, "msvcp") || startswith(lf, "vcruntime")) && push!(need, real)
    end
  end
  for f in sort!(collect(need))
    cp(joinpath(jsc_dir, f), joinpath(bindir, f); force=true)
  end
  println("Bundled ", length(need), " JavaScriptCore DLLs into ", bindir)
  nothing
end

"True when the file at `path` holds compiled code: a program or a library"
compiled(path) = begin
  magic = open(io -> read(io, 4), path)
  magic in ([0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe])
end

"""
Sign `app` as `signer`. `-` signs it for this Mac only, so macOS will open it
here. With a Developer ID certificate, other Macs open it too, once Apple has
notarised it. Apple only notarises an app if each program and library in it is
signed, with a time stamp and the hardened runtime. entitlements.plist lists
what the hardened runtime must still allow: Julia compiles code while the app
runs, and the app records from the microphone.

A build that isn't for a release gets no time stamp or hardened runtime, as only
Apple checks those. Its certificate still matters here: the Keychain and macOS's
privacy settings know an app by its signature. A certificate's signature names
the app and its developer, so each new build is the same app to them. A build
signed with `-` is known only by its own contents, so each one is a new app.
"""
sign(app; signer=default_signer(), releasing=is_releasing()) = begin
  # Every build has the entitlements, not only a release. JavaScriptCore compiles a page's scripts only in an app
  # that has com.apple.security.cs.allow-jit. Without it, it only interprets them, many times slower, and the
  # first run of a big page's scripts, like a three.js city, runs out of time.
  entitlements = Facts.ENTITLEMENTS_FILE
  signer == "-" && return run(`codesign --force --deep --entitlements $entitlements --sign - $app`)
  # Pruning deletes libraries and leaves the links that pointed to them. codesign refuses an app with a link to nothing.
  for (dir, _, names) in walkdir(app), name in names
    link = joinpath(dir, name)
    islink(link) && !ispath(link) && rm(link)
  end
  how = releasing ? `--force --timestamp --options runtime --entitlements $entitlements --sign $signer` :
                    `--force --timestamp=none --entitlements $entitlements --sign $signer`
  parts = filter(compiled, files_in(joinpath(app, "Contents")))
  println("Signing ", length(parts), " programs and libraries as ", signer)
  # The deepest first, since a folder's signature covers what's in it
  for part in sort(parts, by=p -> -count('/', p))
    run(pipeline(`codesign $how $part`, stderr=devnull))
  end
  run(`codesign $how $app`)
  run(`codesign --verify --deep --strict $app`)
end

"Make the .icns file `icns` from `png`, with each of the sizes macOS shows icons at"
make_icns(png, icns) = begin
  set = joinpath(mktempdir(), "AppIcon.iconset")
  mkpath(set)
  for points in (16, 32, 128, 256, 512), scale in (1, 2)
    file = joinpath(set, "icon_$(points)x$(points)$(scale == 2 ? "@2x" : "").png")
    run(pipeline(`sips -z $(points * scale) $(points * scale) $png --out $file`, stdout=devnull))
  end
  run(`iconutil -c icns $set -o $icns`)
end

"Make a multi-resolution Windows .ico file at `ico` from PNG `png`"
make_ico(png, ico) = begin
  sizes = (16, 32, 48, 256)
  tmp = mktempdir()
  try
    ps = joinpath(tmp, "resize.ps1")
    write(ps, """
      param([string]\$Src, [string]\$OutDir)
      Add-Type -AssemblyName System.Drawing
      \$img = [System.Drawing.Image]::FromFile(\$Src)
      foreach (\$s in @(16, 32, 48, 256)) {
        \$bmp = New-Object System.Drawing.Bitmap(\$s, \$s)
        \$g = [System.Drawing.Graphics]::FromImage(\$bmp)
        \$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        \$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        \$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        \$g.DrawImage(\$img, 0, 0, \$s, \$s)
        \$g.Dispose()
        \$bmp.Save((Join-Path \$OutDir "icon_\$s.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        \$bmp.Dispose()
      }
      \$img.Dispose()
      """)
    run(`powershell -NoProfile -ExecutionPolicy Bypass -File $ps -Src $(abspath(png)) -OutDir $tmp`)
    payloads = [read(joinpath(tmp, "icon_$s.png")) for s in sizes]
    mkpath(dirname(ico))
    open(ico, "w") do io
      write(io, htol(UInt16(0)), htol(UInt16(1)), htol(UInt16(length(sizes))))
      offset = UInt32(6 + 16 * length(sizes))
      for (s, bytes) in zip(sizes, payloads)
        dim = s == 256 ? UInt8(0) : UInt8(s)
        write(io, dim, dim, UInt8(0), UInt8(0), htol(UInt16(1)), htol(UInt16(32)),
              htol(UInt32(length(bytes))), htol(offset))
        offset += UInt32(length(bytes))
      end
      foreach(bytes -> write(io, bytes), payloads)
    end
  finally
    rm(tmp, recursive=true, force=true)
  end
  ico
end

"""
Run the app's self-test, and return the libraries it loaded. The test runs in a
sandbox that can't read ~/.julia, ~/.kip, Ladder's own files or UI.jl's, as on a Mac
without them. Without that, the app would find the libraries it wraps in
~/.julia, or icons in UI.jl's folder, and a missing one inside the app would go
unnoticed.

To the app, ~/.julia and ~/.kip look missing, not forbidden. Julia carries on when
a file is missing, and stops when it may not read one. From Julia 1.14 it looks
for each standard library's version in the Julia that built the app.

Some packages look for their files when the app starts, even though the app
never uses them. Git is one: Kip uses it to fetch code while the app is built.
Each of those gets an empty folder of the name it looks for.
"""
self_test(contents, executable) = begin
  depot = joinpath(contents, "share", "julia")
  elsewhere = mktempdir()   # a person who uses Julia can have JULIA_DEPOT_PATH name their own folder: see `own_folders` in starter.c
  sandbox = if Sys.isapple()
    # The app can still look at Ladder's folders, since it sits inside one, but it
    # can't read what's in them, or in a copy of UI.jl beside Ladder
    """(version 1)(allow default)
      (deny file-read* (subpath "$(joinpath(homedir(), ".julia"))") (subpath "$(joinpath(homedir(), ".kip"))") (with errno ENOENT))
      (deny file-read-data (subpath "$(rstrip(Facts.ROOT, '/'))") (subpath "$(joinpath(dirname(rstrip(Facts.ROOT, '/')), "UI.jl"))"))
      (allow file-read-data (subpath "$(Facts.BUILD_DIR)"))"""
  else
    ""
  end
  for _ in 1:20
    output, errors = IOBuffer(), IOBuffer()
    cmd = if Sys.isapple()
      addenv(`sandbox-exec -p $sandbox $executable --self-test --libraries`,
             "JULIA_DEPOT_PATH" => elsewhere, "KIP_DIR" => nothing, "KIP_FROZEN" => nothing)
    else
      addenv(`$executable --self-test --libraries`,
             "JULIA_DEPOT_PATH" => elsewhere,
             "KIP_DIR" => nothing, "KIP_FROZEN" => nothing,
             "LADDER_JSC_DLL" => nothing, "LADDER_JSC_DIR" => nothing,
             "LADDER_PDFIUM" => nothing, "UI_FFMPEG" => nothing, "APP_FFMPEG" => nothing)   # the app finds its own
    end
    if success(pipeline(ignorestatus(cmd), stdout=output, stderr=errors))
      lines = split(replace(String(take!(output)), '\r' => ""), '\n', keepempty=false)
      # What the test says comes first, then the libraries, each a path
      foreach(println, Iterators.takewhile(!ispath, lines))
      return Set(realpath(l) for l in lines[2:end] if ispath(l))
    end
    problem = String(take!(errors))
    # The error quotes the name, with a backslash before each quote, and lists the folders where it looked
    m = match(r"Artifact \W*(\w+)\W* was not found by looking in the path.*?artifacts\W+([0-9a-f]{40})"s, problem)
    m === nothing && error("The self-test failed:\n", first(problem, 2000))
    mkpath(joinpath(depot, "artifacts", m[2]))
    println("Gave ", m[1], " an empty folder. The app doesn't use it.")
  end
  error("The self-test kept finding missing folders")
end

"Every file under `dir`, apart from links"
files_in(dir) = [joinpath(d, f) for (d, _, fs) in walkdir(dir) for f in fs if !islink(joinpath(d, f))]
"Bytes used by the files under `path`"
disk_size(path) = isfile(path) ? filesize(path) : sum(filesize, files_in(path), init=0)

"""
Delete each library in the app that the self-test didn't load, and the folders
of data that only belong to those libraries. Returns how many bytes it freed.
"""
prune_libraries(contents, loaded; imaged=true) = begin
  removed = 0
  for path in vcat(files_in(joinpath(contents, "lib")), files_in(joinpath(contents, "share")))
    endswith(path, ".dylib") || occursin(".dylib.", path) || continue
    realpath(path) in loaded && continue
    occursin("libjulia", basename(path)) && continue
    # Julia's linker, which the self-test's own process doesn't load, links to these
    imaged && any(n -> startswith(basename(path), n), ("libLLVM", "libz.", "libzstd.")) && continue
    removed += filesize(path)
    rm(path)
  end
  for dir in readdir(joinpath(contents, "share", "julia", "artifacts"), join=true)
    isdir(dir) || continue
    any(endswith(".dylib"), files_in(dir)) && continue
    any(p -> startswith(p, dir), loaded) && continue
    # A folder with no library left holds data for one that's gone, like
    # keyboard layouts for Linux. Its package may still look for the folder when
    # the app starts, so the folder stays, empty.
    for f in readdir(dir, join=true)
      removed += isdir(f) ? sum(filesize, files_in(f), init=0) : filesize(f)
      rm(f, recursive=true)
    end
  end
  removed
end

# The libraries the app calls into. Each package that wraps a library loads all
# of that library's files when the app starts, so many more load than are used.
# ICU is one: Skia's package lists it, but Skia on macOS uses Apple's text APIs.
const called = ("libskia", "libglfw", "libfontconfig", "libsqlite3", "libtreesitter")

install_name(path) = String(strip(last(split(readchomp(`otool -D $path`), '\n'))))
links(path) = [String(first(split(strip(l)))) for l in split(readchomp(`otool -L $path`), '\n')[2:end]]

"""
Keep the libraries the app calls and everything they link to. Swap each other
library for an empty one with the same name, which still loads but holds no
code. Then delete what only command line tools and compilers use. Returns how
many bytes it freed.
"""
stub_unused_libraries(contents) = begin
  artifacts = joinpath(contents, "share", "julia", "artifacts")
  dylibs = filter(p -> endswith(p, ".dylib"), files_in(artifacts))
  by_name = Dict(install_name(p) => p for p in dylibs)
  keep = Set{String}()
  queue = filter(p -> any(c -> startswith(basename(p), c), called), dylibs)
  while !isempty(queue)
    p = pop!(queue)
    p in keep && continue
    push!(keep, p)
    append!(queue, (by_name[l] for l in links(p) if haskey(by_name, l)))
  end
  before = disk_size(artifacts)
  for p in dylibs
    p in keep && continue
    stub = p * ".stub"
    run(`clang -dynamiclib -x c /dev/null -install_name $(install_name(p)) -o $stub`)
    mv(stub, p, force=true)
  end
  for dir in readdir(artifacts, join=true)
    for part in ("bin", "include", "lib/pkgconfig", "lib/cmake", "share/man", "share/doc", "share/info", "logs")
      rm(joinpath(dir, part), recursive=true, force=true)
    end
    foreach(rm, filter(endswith(".a"), files_in(dir)))
  end
  before - disk_size(artifacts)
end

"""
For `APP_FORM=image` builds (which keep plugin libraries like libiconv intact):
on a Mac, replace unused ICU dylibs (~44 MB, eagerly dlopened by ICU_jll even though
Skia uses Apple's CoreText) with empty stubs, and remove non-runtime build files
(headers, static archives, docs, pkgconfig/cmake). Returns how many bytes it freed.
"""
trim_artifacts(contents) = begin
  artifacts = joinpath(contents, "share", "julia", "artifacts")
  isdir(artifacts) || return 0
  before = disk_size(artifacts)
  for p in filter(p -> endswith(p, ".dylib") && startswith(basename(p), "libicu"), files_in(artifacts))
    stub = p * ".stub"
    run(`clang -dynamiclib -x c /dev/null -install_name $(install_name(p)) -o $stub`)
    mv(stub, p, force=true)
  end
  for dir in readdir(artifacts, join=true)
    isdir(dir) || continue
    for part in ("include", "lib/pkgconfig", "lib/cmake", "share/man", "share/doc", "share/info", "logs",
                 "share/locale", "share/aclocal", "share/bash-completion", "share/gdb", "share/gettext", "share/gtk-doc")
      rm(joinpath(dir, part), recursive=true, force=true)
    end
    foreach(rm, filter(endswith(".a"), files_in(dir)))
  end
  before - disk_size(artifacts)
end

"""
Install `app`: into /Applications on macOS, into the person's own folders with the app's install.sh on Linux, or `%LOCALAPPDATA%\\Programs\\<Name>`
with Start Menu and Desktop shortcuts on Windows.
"""
install(app) = begin
  if Sys.islinux()
    run(`$(joinpath(app, "install.sh"))`)
  elseif Sys.iswindows()
    name = basename(app)
    local_app = get(ENV, "LOCALAPPDATA", joinpath(homedir(), "AppData", "Local"))
    roaming = get(ENV, "APPDATA", joinpath(homedir(), "AppData", "Roaming"))
    target = joinpath(local_app, "Programs", name)
    exe = joinpath(target, "bin", Facts.PROGRAM * ".exe")
    ico = joinpath(target, "Resources", "AppIcon.ico")
    tmp = mktempdir()
    try
      stop_ps = joinpath(tmp, "stop.ps1")
      write(stop_ps, """
        param([string]\$Exe)
        Get-Process -ErrorAction SilentlyContinue | Where-Object { \$_.Path -eq \$Exe } | Stop-Process -Force -ErrorAction SilentlyContinue
        """)
      run(ignorestatus(`powershell -NoProfile -ExecutionPolicy Bypass -File $stop_ps -Exe $exe`))
      rm(target, recursive=true, force=true)
      mkpath(dirname(target))
      cp(app, target; force=true)
      links = [
        joinpath(roaming, "Microsoft", "Windows", "Start Menu", "Programs", "$name.lnk"),
        joinpath(homedir(), "Desktop", "$name.lnk"),
      ]
      link_ps = joinpath(tmp, "shortcut.ps1")
      write(link_ps, """
        param([string]\$LinkPath, [string]\$Target, [string]\$Icon, [string]\$WorkDir)
        \$dir = Split-Path -Parent \$LinkPath
        if (\$dir -and !(Test-Path \$dir)) { New-Item -ItemType Directory -Path \$dir -Force | Out-Null }
        \$ws = New-Object -ComObject WScript.Shell
        \$sc = \$ws.CreateShortcut(\$LinkPath)
        \$sc.TargetPath = \$Target
        \$sc.WorkingDirectory = \$WorkDir
        if (\$Icon -and (Test-Path \$Icon)) { \$sc.IconLocation = "\$Icon,0" }
        \$sc.Save()
        """)
      for lnk in links
        run(`powershell -NoProfile -ExecutionPolicy Bypass -File $link_ps -LinkPath $lnk -Target $exe -Icon $ico -WorkDir $(homedir())`)
      end
    finally
      rm(tmp, recursive=true, force=true)
    end
    println("Installed ", target)
    return target
  end
  target = joinpath("/Applications", basename(app))
  rm(target, recursive=true, force=true)
  run(`ditto $app $target`)
  run(`$(Facts.LSREGISTER) -f $target`)
  println("Installed ", target)
end

end
