# Tests for how Ladder gets new code for its extensions: update.jl, and the part
# of the settings page that shows it. Run them with
# `julia -O0 --project=. test/update_extensions_test.jl`.
#
# Each test makes a folder of repositories as Kip has it, with clones of
# repositories that stand in for GitHub. They're folders in the test's own
# folder, so the tests use no network.

@use Test: @test, @testset
@use LibGit2: LibGit2
@use "../window/update" => Update
@use "../main" => K
@use "github.com/jkroso/UI.jl"...

const root = mktempdir()

const SIGNER = LibGit2.Signature("Test", "test@example.com")

"Write `text` into `file` in the repository at `dir`, and commit it. It gives the commit."
commit!(dir, text; file="main.jl") = LibGit2.with(LibGit2.GitRepo(dir)) do repo
  write(joinpath(dir, file), text)
  LibGit2.add!(repo, file)
  LibGit2.commit(repo, "Write $text"; author=SIGNER, committer=SIGNER)
end

"A repository at `dir` that stands in for one on GitHub, with one commit"
origin(dir) = (LibGit2.close(LibGit2.init(dir)); commit!(dir, "one\n"); dir)

"The text of the extension's main file in the clone at `dir`"
code(dir) = replace(read(joinpath(dir, "main.jl"), String), "\r\n" => "\n")   # git on Windows gives a file Windows' line ends

"The commit that the repository at `dir` is at"
at(dir) = LibGit2.with(LibGit2.head_oid, LibGit2.GitRepo(dir))

"""
A folder of repositories, as Kip has it, with a clone of `Ext.lad` and of
`Other.lad`, a link to a folder of `Mine.lad`, and a folder that isn't a
clone. It gives the folder and the repository that each clone came from.
"""
repositories() = begin
  dir = mktempdir(root)
  hub = Dict(name => origin(joinpath(dir, "hub", name)) for name in ("Ext.lad", "Other.lad", "Mine.lad"))
  repos = joinpath(dir, "repos")
  for name in ("Ext.lad", "Other.lad")
    LibGit2.close(LibGit2.clone(hub[name], joinpath(repos, "sam", name)))
  end
  # An extension that you write, which Kip.link links to your own folder of it
  mine = joinpath(dir, "work", "Mine.lad")
  LibGit2.close(LibGit2.clone(hub["Mine.lad"], mine))
  symlink(mine, joinpath(repos, "sam", "Mine.lad"); dir_target=true)
  # The app writes its own code here too, which isn't a clone
  mkpath(joinpath(repos, "jkroso", "UI.jl"))
  write(joinpath(repos, "jkroso", "UI.jl", "Project.toml"), "name = \"UI\"\n")
  (repos, hub)
end

@testset "an extension is a clone in Kip's folder" begin
  repos, _ = repositories()
  @test Update.clones(repos) == [("sam/Ext.lad", false), ("sam/Mine.lad", true), ("sam/Other.lad", false)]
  @test Update.clones(joinpath(repos, "none")) == []
end

@testset "a clone moves up to the new commits that Ladder fetched" begin
  repos, hub = repositories()
  ext = joinpath(repos, "sam", "Ext.lad")
  was = at(ext)
  new = commit!(hub["Ext.lad"], "two\n")
  # Nothing waits until Ladder fetches
  @test Update.waiting(repos) == []
  @test Update.apply!(repos) == []
  @test Update.fetch_all(repos) == []
  @test Update.waiting(repos) == ["Ext.lad"]
  # The fetch changed nothing that a program loads
  @test at(ext) == was
  @test code(ext) == "one\n"
  @test Update.apply!(repos) == ["Ext.lad"]
  @test at(ext) == new
  @test code(ext) == "two\n"
  @test Update.waiting(repos) == []
  @test Update.apply!(repos) == []
end

@testset "Ladder leaves a link, a clone with changes, one at a tag and one with commits of its own" begin
  repos, hub = repositories()
  foreach(name -> commit!(hub[name], "two\n"), ("Ext.lad", "Other.lad", "Mine.lad"))
  # A link to your own folder isn't fetched
  mine = joinpath(repos, "sam", "Mine.lad")
  @test Update.fetch_all(repos) == []
  @test LibGit2.with(r -> LibGit2.GitHash(LibGit2.lookup_branch(r, "origin/" * LibGit2.branch(r), true)), LibGit2.GitRepo(mine)) == at(mine)
  # A change of your own, which a move would lose
  ext = joinpath(repos, "sam", "Ext.lad")
  write(joinpath(ext, "main.jl"), "mine\n")
  @test Update.newer(ext) === nothing
  # A clone that isn't on a branch, as Kip leaves one that a `@use` holds at a tag
  other = joinpath(repos, "sam", "Other.lad")
  LibGit2.with(r -> LibGit2.checkout!(r, string(at(other))), LibGit2.GitRepo(other))
  @test Update.newer(other) === nothing
  @test Update.waiting(repos) == []
  @test Update.apply!(repos) == []
  @test code(ext) == "mine\n"
  # A clone with a commit that GitHub doesn't have
  write(joinpath(ext, "main.jl"), "one\n")
  commit!(ext, "local\n")
  @test Update.newer(ext) === nothing
end

"An updater of the extensions in `repos`, for an app that isn't there. It keeps the time of its last look in a folder of its own."
updater(repos; stamp=joinpath(mktempdir(root), "extensions checked")) =
  Update.Extensions(joinpath(root, "Applications", "Fixture.app"), repos; stamp)

"Make the time of the file at `path` `ago` seconds before now"
aged!(path, ago) = begin
  file = Base.Filesystem.open(path, Base.Filesystem.JL_O_RDWR)
  try Base.Filesystem.futime(file, time() - ago, time() - ago) finally close(file) end
end

@testset "as Ladder opens, it gets new code before it loads the extensions" begin
  repos, hub = repositories()
  x = updater(repos)
  ext = joinpath(repos, "sam", "Ext.lad")
  new = commit!(hub["Ext.lad"], "two\n")
  # It has never looked, so it looks now
  @test Update.due(x)
  task = Update.opening!(x)
  @test task !== nothing
  @test startswith(Update.says(x), "Ladder is looking for new code for Ext.lad and Other.lad…")
  @test Update.action(x) === :none
  # The thread that loads the extensions waits for the look, and the clone has moved before Kip loads it
  Update.opened!(x, task)
  @test istaskdone(task) && x.loading
  @test at(ext) == new
  @test code(ext) == "two\n"
  @test Update.tick!(x) == Inf
  @test x.moved == ["Ext.lad"] && isempty(x.ready)
  @test Update.says(x) == "Ladder loaded new code for Ext.lad as it opened. Ext.lad and Other.lad have the newest code from GitHub. Ladder leaves Mine.lad as it is, since it's a link to a folder on this Mac."
  @test Update.label(x) == "Check now"
  # A toast says so while Ladder loads it, and once it has
  @test Update.opening_news!(x, true) == (title="Updating Ext.lad…", done=false)
  @test Update.opening_news!(x, true) === nothing
  @test Update.opening_news!(x, false) == (title="Updated Ext.lad.", done=true)
  @test Update.opening_news!(x, false) === nothing
  # The look reached GitHub, so the next time that Ladder opens, a day hasn't gone by
  @test time() - Update.last_look(x) < 60
  y = updater(repos; stamp=x.stamp)
  @test !Update.due(y)
  @test Update.opening!(y) === nothing
  @test y.task === nothing
  # Nothing moved, and nothing waits
  @test Update.quit!(x) == []
end

@testset "the toast at the bottom of the window says which extensions Ladder updates" begin
  was = Update.extensions_updater[]
  try
    repos, hub = repositories()
    x = updater(repos)
    Update.extensions_updater[] = x
    commit!(hub["Other.lad"], "two\n")
    Update.opened!(x, Update.opening!(x))
    Update.tick!(x)
    toast() = (i = findfirst(t -> t.key == :extension_update, K.TOASTS); i === nothing ? nothing : K.TOASTS[i])
    # While Ladder loads the extensions, the toast stays
    K.STARTUP_LOADING[] = true
    K.extension_news!()
    @test toast().title == "Updating Other.lad…" && toast().kind == :news && toast().until == Inf
    # Once it has loaded them, the toast says so, and goes by itself
    K.STARTUP_LOADING[] = false
    K.extension_news!()
    @test toast().title == "Updated Other.lad." && isfinite(toast().until)
    K.untoast!(:extension_update)
    K.extension_news!()
    @test toast() === nothing
  finally
    K.STARTUP_LOADING[] = false
    K.untoast!(:extension_update)
    Update.extensions_updater[] = was
  end
end

@testset "how often Ladder looks as it opens" begin
  repos, _ = repositories()
  x = updater(repos)
  touch(x.stamp)
  @test !Update.due(x)
  aged!(x.stamp, 25 * 60 * 60)
  @test Update.due(x)
  # Once a week
  x.every = 7 * Update.EVERY
  @test !Update.due(x)
  aged!(x.stamp, 8 * 24 * 60 * 60)
  @test Update.due(x)
  # Each time that Ladder opens
  x.every = 0.0
  touch(x.stamp)
  @test Update.due(x)
  # Never: only Check now looks
  x.every = Inf
  rm(x.stamp)
  @test !Update.due(x)
  @test Update.opening!(x) === nothing
  @test startswith(Update.says(x), "Ladder hasn't looked for new code for Ext.lad and Other.lad yet.")
end

@testset "a look that ends after Ladder has started to load the extensions moves no clone" begin
  repos, hub = repositories()
  x = updater(repos)
  ext = joinpath(repos, "sam", "Ext.lad")
  new = commit!(hub["Ext.lad"], "two\n")
  # The look can't move a clone until the test lets it, and Ladder stops waiting for it at once
  lock(x.lock)
  task = Update.opening!(x)
  Update.opened!(x, task; patience=0.0)
  unlock(x.lock)
  wait(task)
  @test at(ext) != new
  Update.tick!(x)
  @test isempty(x.moved) && x.ready == ["Ext.lad"]
  @test startswith(Update.says(x), "New code for Ext.lad is ready. It loads the next time that Ladder opens.")
  @test Update.opening_news!(x, false) === nothing
  # The new code waits until Ladder quits
  @test Update.quit!(x) == ["Ext.lad"]
  @test at(ext) == new
end

@testset "Check now looks while Ladder runs, and the clones move when Ladder quits" begin
  repos, hub = repositories()
  x = updater(repos)
  touch(x.stamp)
  @test Update.opening!(x) === nothing
  # While Ladder runs, it doesn't look by itself
  @test Update.tick!(x) == Inf
  @test x.task === nothing
  @test startswith(Update.says(x), "Ladder last looked for new code for Ext.lad and Other.lad on ")
  @test Update.label(x) == "Check now"
  new = commit!(hub["Ext.lad"], "two\n")
  Update.act!(x)                     # Check now
  @test Update.tick!(x) == Update.POLL
  Update.finish!(x)
  @test x.ready == ["Ext.lad"] && isempty(x.moved)
  @test startswith(Update.says(x), "New code for Ext.lad is ready. It loads the next time that Ladder opens.")
  @test Update.label(x) == "Restart Ladder"
  # Ladder quits, and the clone moves up
  ext = joinpath(repos, "sam", "Ext.lad")
  @test at(ext) != new
  @test Update.quit!(x) == ["Ext.lad"]
  @test at(ext) == new
  @test !Update.reopen!(x)            # Ladder doesn't open again after a plain quit
end

@testset "set to Never, a clone moves only after Restart Ladder" begin
  repos, hub = repositories()
  x = updater(repos)
  x.every = Inf
  @test Update.tick!(x) == Inf
  @test x.task === nothing
  commit!(hub["Other.lad"], "two\n")
  Update.act!(x)                     # Check now
  Update.finish!(x)
  @test startswith(Update.says(x), "New code for Other.lad is ready. Ladder leaves")
  @test Update.quit!(x) == []
  @test Update.act!(x).again          # Restart Ladder
  @test Update.quit!(x) == ["Other.lad"]
end

@testset "new code that waited from the last run is ready when Ladder opens" begin
  repos, hub = repositories()
  commit!(hub["Ext.lad"], "two\n")
  Update.fetch_all(repos)
  x = updater(repos)
  x.every = Inf
  Update.tick!(x)
  @test x.ready == ["Ext.lad"]
end

@testset "a fetch that fails" begin
  repos, hub = repositories()
  rm(hub["Other.lad"], recursive=true)
  new = commit!(hub["Ext.lad"], "two\n")
  x = updater(repos)
  Update.opened!(x, Update.opening!(x))
  Update.tick!(x)
  # The clone that Ladder could reach moved all the same
  @test x.moved == ["Ext.lad"] && at(joinpath(repos, "sam", "Ext.lad")) == new
  @test startswith(Update.says(x), "Ladder couldn't get the new code of Other.lad from GitHub. Ladder tries again the next time that it opens.")
  # The look didn't reach GitHub for every extension, so it's no last look
  @test Update.last_look(x) == 0
  @test Update.due(x)
end

@testset "only the app updates its extensions" begin
  repos, _ = repositories()
  x = Update.Extensions("", repos; stamp=joinpath(mktempdir(root), "extensions checked"))
  @test Update.opening!(x) === nothing
  @test Update.tick!(x) == Inf
  @test x.task === nothing
  @test Update.says(x) == "Ladder runs from its source here. Only the Ladder app gets new code for its extensions."
  @test Update.action(x) === :none
  @test Update.quit!(x) == []
  @test Update.extensions().app == ""
end

@testset "with no extensions" begin
  x = updater(mktempdir(root))
  @test Update.opening!(x) === nothing
  Update.tick!(x)
  @test Update.says(x) == "Ladder has no extensions from GitHub."
  @test Update.action(x) === :none
end

@testset "the settings page shows the extensions' new code and offers the button" begin
  was = Update.extensions_updater[]
  try
    repos, hub = repositories()
    x = updater(repos)
    x.every = Inf
    Update.extensions_updater[] = x
    e = K.build_editor(K.settings_page())
    e.remember = false
    w = K.window!(e, title="test", size=(720px, 2400px))
    frame(w)
    ask(name, args...) = Base.invokelatest(getglobal(K.sandbox(e), name), args...)
    @test startswith(ask(:extension_news), "Ladder hasn't looked for new code for Ext.lad and Other.lad")
    @test ask(:extension_offer) == "Check now"
    commit!(hub["Ext.lad"], "two\n")
    ask(:update_extensions!)           # Check now
    Update.finish!(x)
    @test startswith(ask(:extension_news), "New code for Ext.lad is ready.")
    @test ask(:extension_offer) == "Restart Ladder"
    # The menu sets how often Ladder looks as it opens, and the box of the app's own updates doesn't change it
    @test ask(:extension_check_choices) == ["Each time Ladder opens", "Once a day", "Once a week", "Never"]
    @test ask(:extension_checks) == "Once a day"
    ask(:extension_checks!, "Once a week")
    @test e.extension_days == 7 && x.every == 7 * Update.EVERY
    ask(:extension_checks!, "Each time Ladder opens")
    @test e.extension_days == 0 && x.every == 0
    ask(:extension_checks!, "Sometimes")
    @test x.every == 0
    ask(:app_updates!, false)
    @test x.every == 0
    ask(:extension_checks!, "Never")
    @test ask(:extension_checks) == "Never" && x.every == Inf
    # A page with changes that aren't saved stops the restart
    page = joinpath(mktempdir(root), "notes.md")
    write(page, "# Notes\n")
    o = K.build_editor(page)
    ow = K.window!(o, title="test", size=(800px, 600px))
    frame(ow)
    K.ontype(o, K.Typed('a', ow))
    ask(:update_extensions!)
    @test !x.again
    @test startswith(ask(:extension_news), "Save your changes first.")
    K.save!(o.buf)
    K.state_of(e, K.UpdatesState).extensions_held = false
    # With them saved, every window closes, and the quit that follows moves the clone and opens Ladder again
    ask(:update_extensions!)
    @test x.again
    @test isempty(K.editors)
  finally
    Update.extensions_updater[] = was
    foreach(o -> close(K.window_of(o)), copy(K.editors))
  end
end

rm(root, recursive=true, force=true)
