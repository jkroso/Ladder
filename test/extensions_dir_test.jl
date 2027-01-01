# Tests for storing user extensions in settings/extensions, migrating them from
# Application Support/Ladder/source, Kip.fallback_repos integration, startup.md
# extension toggles, and the Install Extension command.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/extensions_dir_test.jl`.

using Test, Kip, LibGit2
import Pkg, TOML
include("../app/extensions.jl")
include("../app/env.jl")
@use "../main" => K
@use "../code/guard" => Guard
@use "../window/update" => Update
@use "../window/startup_page" => StartupPage
@use "../window/toasts" => Toasts
@use "../app/facts" => Facts
@use "github.com/jkroso/UI.jl" frame
@use "github.com/jkroso/Font.jl/units" px

me() = LibGit2.Signature("Ladder", "ladder@example.com", round(Int, time()), 0)

function make_git_ext(dir::String, main_src::String; project_toml::Union{Nothing,String}=nothing)
  mkpath(dir)
  repo = LibGit2.init(dir)
  write(joinpath(dir, "main.jl"), main_src)
  LibGit2.add!(repo, "main.jl")
  if project_toml !== nothing
    write(joinpath(dir, "Project.toml"), project_toml)
    LibGit2.add!(repo, "Project.toml")
  end
  LibGit2.commit(repo, "init"; author=me(), committer=me())
  LibGit2.close(repo)
  dir
end

function make_mock_pkg(dir::String, name::String, uuid::String; version::String="1.0.0", body::String="value() = :ok")
  mkpath(joinpath(dir, "src"))
  write(joinpath(dir, "Project.toml"), "name = \"$name\"\nuuid = \"$uuid\"\nversion = \"$version\"\n")
  write(joinpath(dir, "src", "$name.jl"), "module $name\n$body\nend\n")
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
  @test [c.name for c in K.KNOWN_EXTENSIONS] == ["Mail.lad", "Media.lad", "X.lad", "News.lad", "ArchLang.lad", "TSCircuit.lad", "Geo.lad", "Binary.lad", "Beam.lad", "FEA.lad", "Dyad.lad", "WireViz.lad", "Wave.lad", "GCode.lad", "DXF.lad"]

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
  w = nothing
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
  finally
    t = K.INSTALL_TASK[]
    t === nothing || (try wait(t) catch end)
    K.INSTALL_TASK[] = nothing
    K.INSTALL_CLONE[] = was_clone
    w === nothing || close(w)
    K.untoast!(:install_extension)
    K.STARTUP_FOLDER[] = was_startup
    K.SETTINGS_FILE[] = was_settings
    empty!(Kip.checkouts)
    setglobal!(Kip, :repos, was_repos)
    setglobal!(Kip, :refs, was_refs)
    rm(dir, recursive=true, force=true)
  end
end

@testset "run_startup! and startup stanzas sync .lad Project.toml dependencies" begin
  dir = realpath(mktempdir())
  settings = joinpath(dir, "settings")
  ext_dir = joinpath(settings, "extensions")
  refs_dir = joinpath(dir, "refs")
  user_env = joinpath(dir, "user_env")
  builtin_env = joinpath(dir, "builtin_env")
  depot = joinpath(dir, "depot")
  mkpath(ext_dir)
  mkpath(refs_dir)
  mkpath(builtin_env)
  write(joinpath(builtin_env, "Project.toml"), app_env_project())

  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  saved_depot = copy(DEPOT_PATH)
  saved_offline = Pkg.OFFLINE_MODE[]
  was_repos = Kip.repos
  was_refs = Kip.refs
  was_initial_pwd = Kip.initial_pwd
  was_startup = K.STARTUP_FOLDER[]
  was_settings = K.SETTINGS_FILE[]

  Pkg.offline(true)
  try
    pushfirst!(DEPOT_PATH, depot)
    activate_stacked_env!(user_env, builtin_env; include_global=false, kip_mod=Kip)
    setglobal!(Kip, :repos, ext_dir)
    setglobal!(Kip, :refs, refs_dir)
    empty!(Kip.checkouts)
    K.STARTUP_FOLDER[] = settings
    K.SETTINGS_FILE[] = joinpath(dir, "settings.cfg")

    # 1. Checked toggle under ## Extensions with a relative [sources] path in Project.toml
    toggle_uuid = "a1000001-2222-4333-8444-555555550001"
    make_mock_pkg(joinpath(dir, "ExtMockTogglePkg"), "ExtMockTogglePkg", toggle_uuid;
                  body="greeting() = \"hello-from-toggle-pkg\"")
    make_git_ext(joinpath(ext_dir, "test", "PkgToggle.lad"), """
    using ExtMockTogglePkg
    const GREETING = ExtMockTogglePkg.greeting()
    start(L::Module) = (L.EACH_FRAME[:pkg_toggle_ext_test] = e -> nothing; nothing)
    """; project_toml="""
    [deps]
    ExtMockTogglePkg = "$toggle_uuid"

    [compat]
    ExtMockTogglePkg = "1"

    [sources]
    ExtMockTogglePkg = {path = "../../../../ExtMockTogglePkg"}
    """)

    write(K.startup_page(), """
    # Home

    ## Extensions

    - [x] [PkgToggle](extensions/test/PkgToggle.lad)
    """)

    m = K.run_startup!(K.startup_page())
    @test isempty(K.STARTUP[][1])
    @test haskey(K.EACH_FRAME, :pkg_toggle_ext_test)
    mod = Base.invokelatest(getglobal, m, :PkgToggle)
    @test Base.invokelatest(getglobal, mod, :GREETING) == "hello-from-toggle-pkg"
    proj = TOML.parsefile(joinpath(user_env, "Project.toml"))
    @test proj["deps"]["ExtMockTogglePkg"] == toggle_uuid
    @test proj["compat"]["ExtMockTogglePkg"] == "1"

    # 2. Legacy julia-block stanzas in startup.md (both run_startup! and async stanza path)
    stanza_uuid = "a1000002-2222-4333-8444-555555550002"
    make_mock_pkg(joinpath(dir, "ExtMockStanzaPkg"), "ExtMockStanzaPkg", stanza_uuid;
                  body="tag() = :hello_from_stanza_pkg")
    make_git_ext(joinpath(ext_dir, "test", "PkgStanza.lad"), """
    using ExtMockStanzaPkg
    const TAG = ExtMockStanzaPkg.tag()
    start(L::Module) = (L.EACH_FRAME[:pkg_stanza_ext_test] = e -> nothing; nothing)
    """; project_toml="""
    [deps]
    ExtMockStanzaPkg = "$stanza_uuid"

    [sources]
    ExtMockStanzaPkg = {path = "../../../../ExtMockStanzaPkg"}
    """)
    make_git_ext(joinpath(ext_dir, "test", "PkgOther.lad"), """
    start(L::Module) = nothing
    """)

    use_kw = "@" * "use"
    write(K.startup_page(), """
    # Home

    ```julia
    $use_kw "github.com/test/PkgStanza.lad" => PkgStanza
    PkgStanza.start(Ladder)
    $use_kw "github.com/test/PkgOther.lad" => PkgOther
    PkgOther.start(Ladder)
    ```
    """)

    m2 = K.run_startup!(K.startup_page())
    @test isempty(K.STARTUP[][1])
    @test haskey(K.EACH_FRAME, :pkg_stanza_ext_test)
    mod2 = Base.invokelatest(getglobal, m2, :PkgStanza)
    @test Base.invokelatest(getglobal, mod2, :TAG) == :hello_from_stanza_pkg
    proj2 = TOML.parsefile(joinpath(user_env, "Project.toml"))
    @test proj2["deps"]["ExtMockStanzaPkg"] == stanza_uuid

    # Also test run_startup_stanza! directly on a fresh package
    stanza_direct_uuid = "a1000005-2222-4333-8444-555555550005"
    make_mock_pkg(joinpath(dir, "ExtMockDirectStanzaPkg"), "ExtMockDirectStanzaPkg", stanza_direct_uuid;
                  body="flag() = :direct_stanza_ok")
    make_git_ext(joinpath(ext_dir, "test", "PkgDirect.lad"), """
    using ExtMockDirectStanzaPkg
    const FLAG = ExtMockDirectStanzaPkg.flag()
    start(L::Module) = (L.EACH_FRAME[:pkg_direct_stanza_test] = e -> nothing; nothing)
    """; project_toml="""
    [deps]
    ExtMockDirectStanzaPkg = "$stanza_direct_uuid"

    [sources]
    ExtMockDirectStanzaPkg = {path = "../../../../ExtMockDirectStanzaPkg"}
    """)
    write(K.startup_page(), """
    # Home

    ```julia
    $use_kw "github.com/test/PkgDirect.lad" => PkgDirect
    PkgDirect.start(Ladder)
    ```
    """)
    stanzas = K.startup_stanzas(K.startup_page())
    @test stanzas !== nothing && length(stanzas) == 1
    m3 = StartupPage.code_module!(K.startup_page())
    StartupPage.run_startup_stanza!(m3, K.startup_page(), stanzas[1])
    @test haskey(K.EACH_FRAME, :pkg_direct_stanza_test)
    mod3 = Base.invokelatest(getglobal, m3, :PkgDirect)
    @test Base.invokelatest(getglobal, mod3, :FLAG) == :direct_stanza_ok

    # extension_dir resolves GitHub specs (including @branch/@ref checkouts) and local paths without misclassifying ./Local.lad
    local_lad = mkpath(joinpath(settings, "LocalOnly.lad"))
    write(joinpath(local_lad, "main.jl"), "const X = 1\n")
    @test StartupPage.extension_dir("github.com/test/PkgToggle.lad", settings) == joinpath(ext_dir, "test", "PkgToggle.lad")
    @test StartupPage.extension_dir("./LocalOnly.lad", settings) == local_lad
    @test StartupPage.extension_dir("./LocalOnly.lad/main.jl", settings) == local_lad
    @test StartupPage.extension_dir("github.com/test/DoesNotExist.lad", settings) === nothing

    # @ref-pinned GitHub repo checks out that branch into Kip.refs so its Project.toml is read
    tagged_dir = joinpath(ext_dir, "test", "Tagged.lad")
    mkpath(tagged_dir)
    tagged_repo = LibGit2.init(tagged_dir)
    write(joinpath(tagged_dir, "main.jl"), "const VER = 1\n")
    write(joinpath(tagged_dir, "Project.toml"), "[deps]\nDates = \"ade2ca70-3891-5945-98fb-dc099432e06a\"\n")
    LibGit2.add!(tagged_repo, "main.jl", "Project.toml")
    oid1 = LibGit2.commit(tagged_repo, "v1"; author=me(), committer=me())
    head_ref = LibGit2.head(tagged_repo)
    default_branch = LibGit2.shortname(head_ref)
    close(head_ref)
    LibGit2.branch!(tagged_repo, "pinned", string(oid1))
    LibGit2.branch!(tagged_repo, default_branch)
    write(joinpath(tagged_dir, "main.jl"), "const VER = 2\n")
    LibGit2.add!(tagged_repo, "main.jl")
    LibGit2.commit(tagged_repo, "v2"; author=me(), committer=me())
    LibGit2.close(tagged_repo)
    # Kip.checkout for a tagged ref loads Git from @v#.# (source mode); enable global env briefly to exercise it
    activate_stacked_env!(user_env, builtin_env; include_global=true, kip_mod=Kip)
    pinned_dir = StartupPage.extension_dir("github.com/test/Tagged.lad@pinned", settings)
    activate_stacked_env!(user_env, builtin_env; include_global=false, kip_mod=Kip)
    @test pinned_dir !== nothing && startswith(pinned_dir, joinpath(refs_dir, "test", "Tagged.lad"))
    @test occursin("VER = 1", read(joinpath(pinned_dir, "main.jl"), String))

    # AST-based extract_lad_specs ignores block comments and multiline strings, handles @use(...), .git, @ref, and splats
    sample_code = """
    #=
    $use_kw "github.com/test/CommentedOut.lad" => CommentedOut
    =#
    const doc_str = \"\"\"
    $use_kw "github.com/test/InString.lad" => InString
    \"\"\"
    $use_kw("github.com/test/CallForm.lad.git")
    $use_kw "github.com/test/Pinned.lad@v1.0/main.jl" => Pinned
    $use_kw "./LocalOnly.lad"...
    $use_kw "github.com/jkroso/UI.jl" => UI
    """
    @test StartupPage.extract_lad_specs(sample_code) == [
      "github.com/test/CallForm.lad",
      "github.com/test/Pinned.lad@v1.0",
      "./LocalOnly.lad",
    ]
    # Block-commented broken extension must not trigger sync_code_ext_deps!
    broken_dir = mkpath(joinpath(settings, "BrokenCommented.lad"))
    write(joinpath(broken_dir, "Project.toml"), """
    [deps]
    GhostPkg = "cccccccc-dddd-4eee-8fff-000000000099"

    [sources]
    GhostPkg = {path = "../DoesNotExist"}
    """)
    commented_code = "#=\n$use_kw \"./BrokenCommented.lad\" => BrokenCommented\n=#\n1 + 1\n"
    @test !StartupPage.sync_code_ext_deps!(commented_code, settings; allow_clone=false)

    # sync_extension_deps! returns false cleanly when Kip.initial_pwd is empty and Base.active_project() is nothing
    saved_init_inner = Kip.initial_pwd
    saved_act_inner = Base.ACTIVE_PROJECT[]
    saved_lp_inner = copy(LOAD_PATH)
    try
      setglobal!(Kip, :initial_pwd, "")
      Base.ACTIVE_PROJECT[] = nothing
      empty!(LOAD_PATH)
      @test Base.active_project() === nothing
      @test !StartupPage.sync_extension_deps!("./BrokenCommented.lad", settings)
    finally
      copy!(LOAD_PATH, saved_lp_inner)
      setglobal!(Kip, :initial_pwd, saved_init_inner)
      Base.ACTIVE_PROJECT[] = saved_act_inner
    end

    delete!(K.EACH_FRAME, :pkg_toggle_ext_test)
    delete!(K.EACH_FRAME, :pkg_stanza_ext_test)
    delete!(K.EACH_FRAME, :pkg_direct_stanza_test)
  finally
    delete!(K.EACH_FRAME, :pkg_toggle_ext_test)
    delete!(K.EACH_FRAME, :pkg_stanza_ext_test)
    delete!(K.EACH_FRAME, :pkg_direct_stanza_test)
    K.untoast!(:startup)
    K.STARTUP_FOLDER[] = was_startup
    K.SETTINGS_FILE[] = was_settings
    empty!(Kip.checkouts)
    setglobal!(Kip, :repos, was_repos)
    setglobal!(Kip, :refs, was_refs)
    setglobal!(Kip, :initial_pwd, was_initial_pwd)
    copy!(LOAD_PATH, saved_load_path)
    Base.set_active_project(saved_active)
    copy!(DEPOT_PATH, saved_depot)
    Pkg.offline(saved_offline)
    rm(dir, recursive=true, force=true)
  end
end

@testset "install_extension! installs Project.toml dependencies for cloned and local .lad repos" begin
  dir = realpath(mktempdir())
  settings = joinpath(dir, "settings")
  ext_dir = joinpath(settings, "extensions")
  refs_dir = joinpath(dir, "refs")
  user_env = joinpath(dir, "user_env")
  builtin_env = joinpath(dir, "builtin_env")
  depot = joinpath(dir, "depot")
  mkpath(ext_dir)
  mkpath(refs_dir)
  mkpath(builtin_env)
  write(joinpath(builtin_env, "Project.toml"), app_env_project())
  doc = joinpath(dir, "doc.md")
  write(doc, "# Doc\n")

  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  saved_depot = copy(DEPOT_PATH)
  saved_offline = Pkg.OFFLINE_MODE[]
  was_repos = Kip.repos
  was_refs = Kip.refs
  was_initial_pwd = Kip.initial_pwd
  was_startup = K.STARTUP_FOLDER[]
  was_settings = K.SETTINGS_FILE[]
  was_clone = K.INSTALL_CLONE[]
  w = nothing

  Pkg.offline(true)
  try
    pushfirst!(DEPOT_PATH, depot)
    activate_stacked_env!(user_env, builtin_env; include_global=false, kip_mod=Kip)
    setglobal!(Kip, :repos, ext_dir)
    setglobal!(Kip, :refs, refs_dir)
    empty!(Kip.checkouts)
    K.STARTUP_FOLDER[] = settings
    K.SETTINGS_FILE[] = joinpath(dir, "settings.cfg")

    e = K.build_editor(doc)
    w = K.window!(e, title="install deps test", size=(900px, 600px))
    frame(w)

    # 1. Async clone of a .lad repo with Project.toml dependency
    clone_uuid = "a1000003-2222-4333-8444-555555550003"
    clone_pkg_dir = make_mock_pkg(joinpath(dir, "ExtMockClonePkg"), "ExtMockClonePkg", clone_uuid;
                                  body="answer() = 42")
    remote_gamma = make_git_ext(joinpath(dir, "remote", "Gamma.lad"), """
    using ExtMockClonePkg
    const ANSWER = ExtMockClonePkg.answer()
    start(L::Module) = (L.EACH_FRAME[:gamma_deps_ext_test] = e -> nothing; nothing)
    """; project_toml="""
    [deps]
    ExtMockClonePkg = "$clone_uuid"

    [sources]
    ExtMockClonePkg = {path = "$(toml_string(clone_pkg_dir))"}
    """)

    K.INSTALL_CLONE[] = (user, repo) -> LibGit2.clone(remote_gamma, joinpath(Kip.repos, user, repo))
    K.install_extension!(e, K.ExtensionChoice("Gamma.lad", "github.com/test/Gamma.lad", ""))
    @test K.INSTALL_TASK[] !== nothing
    deadline = time() + 30
    while K.INSTALL_TASK[] !== nothing && time() < deadline
      frame(w)
      sleep(0.01)
    end
    frame(w)
    @test K.INSTALL_TASK[] === nothing
    @test isdir(joinpath(ext_dir, "test", "Gamma.lad", ".git"))
    @test haskey(K.EACH_FRAME, :gamma_deps_ext_test)
    @test occursin("- [x] [Gamma](extensions/test/Gamma.lad)", read(K.startup_page(), String))
    @test any(t -> t.key == :install_extension && t.kind == :news && startswith(t.words, "Installed Gamma.lad"), K.TOASTS)
    @test TOML.parsefile(joinpath(user_env, "Project.toml"))["deps"]["ExtMockClonePkg"] == clone_uuid

    # 2. Already-cloned extension with unsatisfied Project.toml deps runs dep sync in the background
    fast_uuid = "a1000004-2222-4333-8444-555555550004"
    fast_pkg_dir = make_mock_pkg(joinpath(dir, "ExtMockFastPkg"), "ExtMockFastPkg", fast_uuid;
                                 body="fast() = :fast_ok")
    make_git_ext(joinpath(ext_dir, "test", "Delta.lad"), """
    using ExtMockFastPkg
    const FAST = ExtMockFastPkg.fast()
    start(L::Module) = (L.EACH_FRAME[:delta_deps_ext_test] = e -> nothing; nothing)
    """; project_toml="""
    [deps]
    ExtMockFastPkg = "$fast_uuid"

    [sources]
    ExtMockFastPkg = {path = "$(toml_string(fast_pkg_dir))"}
    """)
    K.INSTALL_CLONE[] = (user, repo) -> error("cloner must not run for already-cloned repo")
    K.install_extension!(e, K.ExtensionChoice("Delta.lad", "github.com/test/Delta.lad", ""))
    @test K.INSTALL_TASK[] !== nothing
    deadline = time() + 30
    while K.INSTALL_TASK[] !== nothing && time() < deadline
      frame(w)
      sleep(0.01)
    end
    frame(w)
    @test K.INSTALL_TASK[] === nothing
    @test haskey(K.EACH_FRAME, :delta_deps_ext_test)
    @test occursin("- [x] [Delta](extensions/test/Delta.lad)", read(K.startup_page(), String))
    @test TOML.parsefile(joinpath(user_env, "Project.toml"))["deps"]["ExtMockFastPkg"] == fast_uuid

    # Re-installing Delta.lad now that deps are satisfied takes the synchronous fast path
    K.install_extension!(e, K.ExtensionChoice("Delta.lad", "github.com/test/Delta.lad", ""))
    @test K.INSTALL_TASK[] === nothing

    # 3. Dep-sync failure during install_extension! shows error toast, leaves startup.md untouched, and rolls back user_env
    startup_before = read(K.startup_page(), String)
    proj_before = read(joinpath(user_env, "Project.toml"))
    manifest_before = read(joinpath(user_env, "Manifest.toml"))
    remote_broken = make_git_ext(joinpath(dir, "remote", "BadDeps.lad"), """
    start(L::Module) = nothing
    """; project_toml="""
    [deps]
    MissingDepPkg = "cccccccc-dddd-4eee-8fff-000000000077"

    [sources]
    MissingDepPkg = {path = "/nonexistent/path/MissingDepPkg"}
    """)
    K.INSTALL_CLONE[] = (user, repo) -> LibGit2.clone(remote_broken, joinpath(Kip.repos, user, repo))
    K.install_extension!(e, K.ExtensionChoice("BadDeps.lad", "github.com/test/BadDeps.lad", ""))
    @test K.INSTALL_TASK[] !== nothing
    deadline = time() + 30
    while K.INSTALL_TASK[] !== nothing && time() < deadline
      frame(w)
      sleep(0.01)
    end
    frame(w)
    @test K.INSTALL_TASK[] === nothing
    @test any(t -> t.key == :install_extension && t.kind == :error && occursin("BadDeps.lad", t.words), K.TOASTS)
    @test read(K.startup_page(), String) == startup_before
    @test read(joinpath(user_env, "Project.toml")) == proj_before
    @test read(joinpath(user_env, "Manifest.toml")) == manifest_before

    delete!(K.EACH_FRAME, :gamma_deps_ext_test)
    delete!(K.EACH_FRAME, :delta_deps_ext_test)
  finally
    t = K.INSTALL_TASK[]
    t === nothing || (try wait(t) catch end)
    K.INSTALL_TASK[] = nothing
    K.INSTALL_CLONE[] = was_clone
    w === nothing || close(w)
    delete!(K.EACH_FRAME, :gamma_deps_ext_test)
    delete!(K.EACH_FRAME, :delta_deps_ext_test)
    K.untoast!(:install_extension)
    K.STARTUP_FOLDER[] = was_startup
    K.SETTINGS_FILE[] = was_settings
    empty!(Kip.checkouts)
    setglobal!(Kip, :repos, was_repos)
    setglobal!(Kip, :refs, was_refs)
    setglobal!(Kip, :initial_pwd, was_initial_pwd)
    copy!(LOAD_PATH, saved_load_path)
    Base.set_active_project(saved_active)
    copy!(DEPOT_PATH, saved_depot)
    Pkg.offline(saved_offline)
    rm(dir, recursive=true, force=true)
  end
end

@testset "app/app.jl unpack creates builtin-env, clean env, and migrates legacy env" begin
  app_jl = joinpath(dirname(@__DIR__), "app", "app.jl")
  ast = Meta.parseall(read(app_jl, String); filename=app_jl)
  extract_fn(name::Symbol) = begin
    for ex in ast.args
      ex isa Expr || continue
      if ex.head == :macrocall && length(ex.args) >= 4 && ex.args[1] == GlobalRef(Core, Symbol("@doc"))
        ex = ex.args[4]
      end
      if ex isa Expr && ex.head == :(=) && ex.args[1] isa Expr && ex.args[1].head == :call && ex.args[1].args[1] == name
        return ex
      end
    end
    error("Could not find $name in $app_jl")
  end

  sandbox = Module(:UnpackEnvTest)
  Core.eval(sandbox, :(const Kip = $Kip))
  Base.include(sandbox, joinpath(dirname(@__DIR__), "app", "env.jl"))
  Base.include(sandbox, joinpath(dirname(@__DIR__), "app", "extensions.jl"))
  Core.eval(sandbox, quote
    const UNPACK_STAMP = "test-stamp-v1"
    const BUILTIN_REGISTERED = Set{String}()
    const BUILTIN_VERSIONS = Dict{Base.UUID,VersionNumber}(Base.UUID("11111111-2222-4333-8444-555555555555") => v"1.2.3")
    const source_map = Tuple{String,String}[]
    const packages = ["jkroso/Demo.jl"]
    const Facts = (WELCOME_FILES=("welcome.md",), PROGRAM="ladder", skill_dir=dir -> joinpath(dir, "skills", "page"))
    const ladder_command = "#!/bin/sh\n"
    const page_skill = Dict("SKILL.md" => "# Show a page\n")
    const SOURCE_FILES = Dict{String,String}()
    const code_files = Dict{String,String}()
    const pages_dir = Ref("")
    const PdfPageMod = (profile_page! = path -> (mkpath(dirname(path)); write(path, "# PDF Profile\n")),)
    bundle_dir() = nothing
    read_welcome_file(_) = Vector{UInt8}("# Welcome\n")
  end)
  Core.eval(sandbox, extract_fn(:put))
  Core.eval(sandbox, extract_fn(:put_bytes))
  Core.eval(sandbox, extract_fn(:unpack))

  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  was_repos = Kip.repos
  was_fallbacks = copy(Kip.fallback_repos)
  was_refs = Kip.refs
  was_initial_pwd = Kip.initial_pwd
  was_frozen = get(ENV, "KIP_FROZEN", nothing)

  dir = realpath(mktempdir())
  legacy_dir = realpath(mktempdir())
  try
    # 1. Fresh unpack creates builtin-env with Kip and clean env without Kip
    welcome = Base.invokelatest(sandbox.unpack, dir)
    @test welcome == joinpath(dir, "Welcome", "welcome.md")
    @test isfile(joinpath(dir, "Welcome", "settings", "pdf-profile.md"))   # the welcome page links to it
    @test sandbox.BUILTIN_PACKAGE_VERSIONS[] == sandbox.BUILTIN_VERSIONS
    builtin_proj_path = joinpath(dir, "builtin-env", "Project.toml")
    user_proj_path = joinpath(dir, "env", "Project.toml")
    @test isfile(builtin_proj_path)
    @test isfile(user_proj_path)
    # The page skill's file is where Ladder tells each agent to read it
    @test read(joinpath(dir, "skills", "page", "SKILL.md"), String) == "# Show a page\n"
    builtin_parsed = TOML.parsefile(builtin_proj_path)
    @test haskey(builtin_parsed["deps"], "Kip")
    user_text = read(user_proj_path, String)
    @test !occursin("Kip", user_text)
    @test LOAD_PATH == [abspath(joinpath(dir, "env")), abspath(joinpath(dir, "builtin-env")), "@stdlib"]
    @test Base.ACTIVE_PROJECT[] == abspath(user_proj_path)
    @test Kip.initial_pwd == abspath(joinpath(dir, "env"))

    # Stamped fast path succeeds on second call, even if user deleted env/ to reset extension packages
    rm(joinpath(dir, "env"); recursive=true, force=true)
    write(welcome, "# Custom user edit\n")
    @test Base.invokelatest(sandbox.unpack, dir) == welcome
    @test read(welcome, String) == "# Custom user edit\n"
    @test isfile(user_proj_path)
    @test LOAD_PATH == [abspath(joinpath(dir, "env")), abspath(joinpath(dir, "builtin-env")), "@stdlib"]

    # 2. Stamped legacy upgrade: .unpacked matches while builtin-env/Project.toml is missing -> creates builtin-env and migrates env
    dates_uuid = "ade2ca70-3891-5945-98fb-dc099432e06a"
    csv_uuid = "336ed68f-0bac-5ca0-87d4-7b16caf5d00b"
    kip_uuid = string(Base.PkgId(Kip).uuid)
    legacy_env = joinpath(legacy_dir, "env")
    mkpath(legacy_env)
    mkpath(joinpath(legacy_dir, "source"))
    mkpath(joinpath(legacy_dir, "Welcome"))
    write(joinpath(legacy_dir, "Welcome", "welcome.md"), "# Old\n")
    write(joinpath(legacy_dir, ".unpacked"), "test-stamp-v1")
    write(joinpath(legacy_env, "Project.toml"), """
    [deps]
    CSV = "$csv_uuid"
    Dates = "$dates_uuid"
    Kip = "$kip_uuid"

    [sources]
    Kip = {path = "/old/Kip"}
    """)
    write(joinpath(legacy_env, "Manifest.toml"), """
    manifest_format = "2.0"

    [[deps.CSV]]
    uuid = "$csv_uuid"
    version = "0.10.14"

    [[deps.Kip]]
    path = "/old/Kip"
    uuid = "$kip_uuid"
    """)

    Base.invokelatest(sandbox.unpack, legacy_dir)
    @test isfile(joinpath(legacy_dir, "builtin-env", "Project.toml"))
    @test haskey(TOML.parsefile(joinpath(legacy_dir, "builtin-env", "Project.toml"))["deps"], "Kip")
    migrated = TOML.parsefile(joinpath(legacy_env, "Project.toml"))
    @test migrated["deps"] == Dict("CSV" => csv_uuid)
    @test !haskey(migrated, "sources")
    migrated_man = TOML.parsefile(joinpath(legacy_env, "Manifest.toml"))
    @test haskey(migrated_man["deps"], "CSV")
    @test !haskey(migrated_man["deps"], "Kip")
  finally
    if was_frozen === nothing
      delete!(ENV, "KIP_FROZEN")
    else
      ENV["KIP_FROZEN"] = was_frozen
    end
    setglobal!(Kip, :repos, was_repos)
    setglobal!(Kip, :fallback_repos, was_fallbacks)
    setglobal!(Kip, :refs, was_refs)
    setglobal!(Kip, :initial_pwd, was_initial_pwd)
    copy!(LOAD_PATH, saved_load_path)
    Base.set_active_project(saved_active)
    rm(dir, recursive=true, force=true)
    rm(legacy_dir, recursive=true, force=true)
  end
end

@testset "setup_source_env! stacks user env over Ladder root with global env and migrates legacy env" begin
  saved_load_path = copy(LOAD_PATH)
  saved_active = Base.ACTIVE_PROJECT[]
  was_initial_pwd = Kip.initial_pwd
  dir = realpath(mktempdir())
  try
    user_env = joinpath(dir, "env")
    other_env = joinpath(dir, "other")
    mkpath(user_env)
    mkpath(other_env)
    write(joinpath(other_env, "Project.toml"), "")

    csv_uuid = "336ed68f-0bac-5ca0-87d4-7b16caf5d00b"
    kip_uuid = string(Base.PkgId(Kip).uuid)
    write(joinpath(user_env, "Project.toml"), "[deps]\nCSV = \"$csv_uuid\"\nKip = \"$kip_uuid\"\n")

    # Falls back to Facts.ROOT when Base.active_project() is nothing
    Base.ACTIVE_PROJECT[] = nothing
    empty!(LOAD_PATH)
    @test Base.active_project() === nothing
    Toasts.setup_source_env!(; user_env)
    @test LOAD_PATH == [abspath(user_env), abspath(Facts.ROOT), "@v#.#", "@stdlib"]
    @test Base.ACTIVE_PROJECT[] == joinpath(abspath(user_env), "Project.toml")
    @test Kip.initial_pwd == abspath(user_env)
    @test TOML.parsefile(joinpath(user_env, "Project.toml"))["deps"] == Dict("CSV" => csv_uuid)

    # Falls back to Facts.ROOT when Base.ACTIVE_PROJECT[] points to an unrelated project
    Base.set_active_project(joinpath(other_env, "Project.toml"))
    Toasts.setup_source_env!(; user_env)
    @test LOAD_PATH == [abspath(user_env), abspath(Facts.ROOT), "@v#.#", "@stdlib"]
    @test Base.ACTIVE_PROJECT[] == joinpath(abspath(user_env), "Project.toml")

    # Idempotent when called again while active project is already user_env
    Toasts.setup_source_env!(; user_env)
    @test LOAD_PATH == [abspath(user_env), abspath(Facts.ROOT), "@v#.#", "@stdlib"]
  finally
    setglobal!(Kip, :initial_pwd, was_initial_pwd)
    copy!(LOAD_PATH, saved_load_path)
    Base.set_active_project(saved_active)
    rm(dir, recursive=true, force=true)
  end
end
