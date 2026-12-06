# Tests for storing user extensions in settings/extensions, migrating them from
# Application Support/Ladder/source, Kip.fallback_repos integration, startup.md
# extension toggles, and the Install Extension command.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/extensions_dir_test.jl`.

using Test, Kip, LibGit2
include("../app/extensions.jl")
@use "../main" => K
@use "../code/guard" => Guard
@use "../window/update" => Update
@use "github.com/jkroso/UI.jl" frame
@use "github.com/jkroso/Font.jl/units" px

me() = LibGit2.Signature("Ladder", "ladder@example.com", round(Int, time()), 0)

function make_git_ext(dir::String, main_src::String)
  mkpath(dir)
  repo = LibGit2.init(dir)
  write(joinpath(dir, "main.jl"), main_src)
  LibGit2.add!(repo, "main.jl")
  LibGit2.commit(repo, "init"; author=me(), committer=me())
  LibGit2.close(repo)
  dir
end

@testset "migrate_extensions! moves clones and symlinks while leaving bundled sources behind" begin
  dir = mktempdir()
  source = joinpath(dir, "source")
  extensions = joinpath(dir, "Welcome", "settings", "extensions")
  mkpath(extensions)
  try
    # Bundled library unpacked by Ladder (plain directory, no .git)
    bundled = joinpath(source, "jkroso", "UI.jl")
    mkpath(bundled)
    write(joinpath(bundled, "main.jl"), "const ui = 1\n")

    # Cloned extension under the same owner as bundled libraries
    cloned = joinpath(source, "jkroso", "Media.lad")
    LibGit2.close(LibGit2.init(cloned))
    write(joinpath(cloned, "main.jl"), "const media = 1\n")

    # Symlinked local extension under the same owner
    local_ext = joinpath(dir, "dev", "Mail.lad")
    LibGit2.close(LibGit2.init(local_ext))
    write(joinpath(local_ext, "main.jl"), "const mail = 1\n")
    symlink(local_ext, joinpath(source, "jkroso", "Mail.lad"))

    # Dangling symlink under another owner whose folder becomes empty after migration
    mkpath(joinpath(source, "other"))
    symlink(joinpath(dir, "gone", "Old.lad"), joinpath(source, "other", "Old.lad"))

    # Extension that already exists at destination must not be overwritten
    dup_src = joinpath(source, "sam", "Keep.lad")
    LibGit2.close(LibGit2.init(dup_src))
    write(joinpath(dup_src, "main.jl"), "const version = :old\n")
    dup_dst = joinpath(extensions, "sam", "Keep.lad")
    LibGit2.close(LibGit2.init(dup_dst))
    write(joinpath(dup_dst, "main.jl"), "const version = :new\n")

    moved = migrate_extensions!(source, extensions)
    @test moved == ["jkroso/Mail.lad", "jkroso/Media.lad", "other/Old.lad"]

    # Bundled library stayed in source/
    @test isdir(bundled) && !ispath(joinpath(extensions, "jkroso", "UI.jl"))

    # Cloned extension moved to settings/extensions/
    @test !ispath(cloned)
    @test isdir(joinpath(extensions, "jkroso", "Media.lad", ".git"))
    @test read(joinpath(extensions, "jkroso", "Media.lad", "main.jl"), String) == "const media = 1\n"

    # Symlinked extension moved as a symlink with the same target
    moved_link = joinpath(extensions, "jkroso", "Mail.lad")
    @test !islink(joinpath(source, "jkroso", "Mail.lad"))
    @test islink(moved_link) && readlink(moved_link) == local_ext

    # Dangling symlink moved and empty owner directory cleaned up
    moved_dangling = joinpath(extensions, "other", "Old.lad")
    @test islink(moved_dangling) && readlink(moved_dangling) == joinpath(dir, "gone", "Old.lad")
    @test !ispath(joinpath(source, "other"))

    # Existing destination was not overwritten
    @test read(joinpath(dup_dst, "main.jl"), String) == "const version = :new\n"
    @test isdir(dup_src)

    # Update.clones finds only the extensions in settings/extensions/
    @test Update.clones(extensions) == [
      ("jkroso/Mail.lad", true),
      ("jkroso/Media.lad", false),
      ("sam/Keep.lad", false),
    ]

    # Running again is a no-op, and missing source dir is safe
    @test migrate_extensions!(source, extensions) == String[]
    @test migrate_extensions!(joinpath(dir, "missing"), extensions) == String[]
  finally
    rm(dir, recursive=true, force=true)
  end
end

@testset "guard and file blocks recognize repositories in Kip.fallback_repos" begin
  dir = mktempdir()
  ext_dir = joinpath(dir, "Welcome", "settings", "extensions")
  src_dir = joinpath(dir, "source")
  mkpath(joinpath(ext_dir, "jkroso", "Mail.lad"))
  mkpath(joinpath(src_dir, "jkroso", "Units.jl"))
  was_repos = Kip.repos
  was_fallbacks = copy(Kip.fallback_repos)
  try
    setglobal!(Kip, :repos, ext_dir)
    setglobal!(Kip, :fallback_repos, [src_dir])
    @test Guard.use_action("github.com/jkroso/Mail.lad") === nothing
    @test Guard.use_action("github.com/jkroso/Units.jl") === nothing
    @test Guard.use_action("github.com/jkroso/NotHere.lad") !== nothing
    @test K.here("jkroso/Mail.lad")
    @test K.here("jkroso/Units.jl")
    @test !K.here("jkroso/NotHere.lad")
  finally
    setglobal!(Kip, :repos, was_repos)
    setglobal!(Kip, :fallback_repos, was_fallbacks)
    rm(dir, recursive=true, force=true)
  end
end

@testset "ExtensionChoice palette parsing and suggestions" begin
  @test haskey(K.COMMANDS, :install_extension)
  @test K.askable(K.ExtensionChoice)
  @test [c.name for c in K.KNOWN_EXTENSIONS] == ["Mail.lad", "Media.lad", "X.lad", "Centient.lad", "ArchLang.lad", "TSCircuit.lad", "Geo.lad", "Binary.lad", "Beam.lad", "FEA.lad", "Dyad.lad", "WireViz.lad", "Wave.lad", "GCode.lad"]

  for text in ("jkroso/Mail.lad", "github.com/jkroso/Mail.lad", "https://github.com/jkroso/Mail.lad",
               "https://github.com/jkroso/Mail.lad.git", "github.com/jkroso/Mail.lad/")
    c = K.typed_as(K.ExtensionChoice, text)
    @test c !== nothing && c.spec == "github.com/jkroso/Mail.lad" && c.name == "Mail.lad"
  end

  custom = K.typed_as(K.ExtensionChoice, "sam/Notes.lad")
  @test custom !== nothing && custom.spec == "github.com/sam/Notes.lad" && custom.name == "sam/Notes.lad"
  @test K.typed_as(K.ExtensionChoice, "justaword") === nothing
  @test K.typed_as(K.ExtensionChoice, "https://example.com/a/b") === nothing

  dir = mktempdir()
  was_repos = Kip.repos
  try
    setglobal!(Kip, :repos, dir)
    @test !occursin("installed", K.sidenote(K.KNOWN_EXTENSIONS[1]))
    @test K.sidenote(custom) == "from GitHub"
    mkpath(joinpath(dir, "jkroso", "Mail.lad"))
    mkpath(joinpath(dir, "sam", "Notes.lad"))
    @test occursin("installed", K.sidenote(K.KNOWN_EXTENSIONS[1]))
    @test K.sidenote(custom) == "installed"
  finally
    setglobal!(Kip, :repos, was_repos)
    rm(dir, recursive=true, force=true)
  end
end

@testset "add_startup_extension! and startup_extensions manage Markdown toggles" begin
  dir = mktempdir()
  settings = joinpath(dir, "settings")
  ext_dir = joinpath(settings, "extensions")
  mkpath(ext_dir)
  page = joinpath(settings, "startup.md")
  was_repos = Kip.repos
  try
    setglobal!(Kip, :repos, ext_dir)
    write(page, K.startup_text())

    # Adds ## Extensions before ## Code that runs when Ladder starts
    line1 = K.add_startup_extension!(page, "github.com/jkroso/Mail.lad")
    @test line1 == "- [x] [Mail](extensions/jkroso/Mail.lad)"
    text1 = read(page, String)
    @test occursin("## Extensions\n\n- [x] [Mail](extensions/jkroso/Mail.lad)\n\n## Code that runs when Ladder starts", text1)

    # Second extension appends to the same section
    line2 = K.add_startup_extension!(page, "github.com/jkroso/X.lad")
    @test line2 == "- [x] [X](extensions/jkroso/X.lad)"
    exts = K.startup_extensions(page)
    @test [(x.name, x.spec) for x in exts] == [("Mail", "github.com/jkroso/Mail.lad"), ("X", "github.com/jkroso/X.lad")]

    # Unchecking disables an extension without deleting it, and unrelated to-dos outside ## Extensions are ignored
    write(page, replace(read(page, String),
                        "- [x] [X](extensions/jkroso/X.lad)" => "- [ ] [X](extensions/jkroso/X.lad)",
                        "# Home\n" => "# Home\n\n- [x] [Welcome](../welcome.md)\n"))
    exts2 = K.startup_extensions(page)
    @test [(x.name, x.spec) for x in exts2] == [("Mail", "github.com/jkroso/Mail.lad")]

    # Re-installing re-checks the existing toggle instead of adding a duplicate
    K.add_startup_extension!(page, "github.com/jkroso/X.lad")
    text3 = read(page, String)
    @test count("extensions/jkroso/X.lad", text3) == 1
    @test occursin("- [x] [X](extensions/jkroso/X.lad)", text3)

    # Cache code includes checked extensions for .lad precompilation
    cache_code = K.startup_cache_code(page)
    @test occursin("@use \"github.com/jkroso/Mail.lad\" => Mail", cache_code)
    @test occursin("@use \"github.com/jkroso/X.lad\" => X", cache_code)
  finally
    setglobal!(Kip, :repos, was_repos)
    rm(dir, recursive=true, force=true)
  end
end

@testset "install_extension! and startup.md toggles load and start extensions" begin
  dir = mktempdir()
  settings = joinpath(dir, "settings")
  ext_dir = joinpath(settings, "extensions")
  refs_dir = joinpath(dir, "refs")
  mkpath(ext_dir)
  mkpath(refs_dir)
  doc = joinpath(dir, "doc.md")
  write(doc, "# Doc\n")

  was_repos = Kip.repos
  was_refs = Kip.refs
  was_startup = K.STARTUP_FOLDER[]
  was_settings = K.SETTINGS_FILE[]
  was_clone = K.INSTALL_CLONE[]
  try
    setglobal!(Kip, :repos, ext_dir)
    setglobal!(Kip, :refs, refs_dir)
    empty!(Kip.checkouts)
    K.STARTUP_FOLDER[] = settings
    K.SETTINGS_FILE[] = joinpath(dir, "settings.cfg")

    # 1. Sync install of an extension already on disk (defines start(Ladder))
    make_git_ext(joinpath(ext_dir, "test", "Alpha.lad"), """
    const STARTED = Ref(0)
    start(L::Module) = (STARTED[] += 1; L.EACH_FRAME[:alpha_ext_test] = e -> nothing; nothing)
    """)
    e = K.build_editor(doc)
    w = K.window!(e, title="install test", size=(900px, 600px))
    frame(w)

    K.install_extension!(e, K.ExtensionChoice("Alpha.lad", "github.com/test/Alpha.lad", ""))
    frame(w)
    @test haskey(K.EACH_FRAME, :alpha_ext_test)
    @test occursin("- [x] [Alpha](extensions/test/Alpha.lad)", read(K.startup_page(), String))
    @test any(t -> t.key == :install_extension && t.kind == :news && startswith(t.words, "Installed Alpha.lad"), K.TOASTS)

    # 2. Extension without start(Ladder) installs cleanly and adds its toggle
    make_git_ext(joinpath(ext_dir, "test", "Passive.lad"), "const VALUE = 42\n")
    K.install_extension!(e, K.ExtensionChoice("Passive.lad", "github.com/test/Passive.lad", ""))
    frame(w)
    @test occursin("- [x] [Passive](extensions/test/Passive.lad)", read(K.startup_page(), String))
    # The only toast is the news that it's installed
    @test [(t.kind, t.words) for t in K.TOASTS] == [(:news, "Installed Passive.lad in settings/extensions.")]

    # 3. Async clone path using a local bare/source git repo standing in for GitHub
    remote_beta = make_git_ext(joinpath(dir, "remote", "Beta.lad"), """
    start(L::Module) = (L.EACH_FRAME[:beta_ext_test] = e -> nothing; nothing)
    """)
    K.INSTALL_CLONE[] = (user, repo) -> LibGit2.clone(remote_beta, joinpath(Kip.repos, user, repo))
    K.install_extension!(e, K.ExtensionChoice("Beta.lad", "github.com/test/Beta.lad", ""))
    @test K.INSTALL_TASK[] !== nothing
    deadline = time() + 15
    while K.INSTALL_TASK[] !== nothing && time() < deadline
      frame(w)
      sleep(0.01)
    end
    frame(w)
    @test K.INSTALL_TASK[] === nothing
    @test isdir(joinpath(ext_dir, "test", "Beta.lad", ".git"))
    @test haskey(K.EACH_FRAME, :beta_ext_test)
    @test occursin("- [x] [Beta](extensions/test/Beta.lad)", read(K.startup_page(), String))

    # 4. Async clone error surfaces an error toast without modifying startup.md
    before_text = read(K.startup_page(), String)
    K.INSTALL_CLONE[] = (user, repo) -> error("network offline")
    K.install_extension!(e, K.ExtensionChoice("Broken.lad", "github.com/test/Broken.lad", ""))
    deadline = time() + 15
    while K.INSTALL_TASK[] !== nothing && time() < deadline
      frame(w)
      sleep(0.01)
    end
    frame(w)
    @test any(t -> t.key == :install_extension && occursin("network offline", t.words), K.TOASTS)
    @test read(K.startup_page(), String) == before_text
    K.untoast!(:install_extension)

    # 5. run_startup! runs checked toggles and skips unchecked ones
    delete!(K.EACH_FRAME, :alpha_ext_test)
    delete!(K.EACH_FRAME, :beta_ext_test)
    write(K.startup_page(), replace(read(K.startup_page(), String),
                                    "- [x] [Beta](extensions/test/Beta.lad)" => "- [ ] [Beta](extensions/test/Beta.lad)"))
    m = K.run_startup!(K.startup_page())
    @test isempty(K.STARTUP[][1])
    @test haskey(K.EACH_FRAME, :alpha_ext_test)
    @test !haskey(K.EACH_FRAME, :beta_ext_test)
    @test isdefined(m, :Alpha) && !isdefined(m, :Beta)

    # 6. start_startup_async! also loads checked toggles on worker thread
    delete!(K.EACH_FRAME, :alpha_ext_test)
    K.start_startup_async!(K.startup_page(); active="/Users/test/Alpha/Inbox")
    t = K.STARTUP_TASK[]
    t === nothing || wait(t)
    frame(w); frame(w)
    @test isempty(K.STARTUP[][1])
    @test haskey(K.EACH_FRAME, :alpha_ext_test)
    @test !haskey(K.EACH_FRAME, :beta_ext_test)

    delete!(K.EACH_FRAME, :alpha_ext_test)
    delete!(K.EACH_FRAME, :beta_ext_test)
    close(w)
  finally
    K.INSTALL_CLONE[] = was_clone
    K.INSTALL_TASK[] = nothing
    K.untoast!(:install_extension)
    K.STARTUP_FOLDER[] = was_startup
    K.SETTINGS_FILE[] = was_settings
    empty!(Kip.checkouts)
    setglobal!(Kip, :repos, was_repos)
    setglobal!(Kip, :refs, was_refs)
    rm(dir, recursive=true, force=true)
  end
end
