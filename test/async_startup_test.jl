# Tests for asynchronous startup.md loading on a background worker thread.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/async_startup_test.jl`.

using Test, Kip
@use "../main" => K
@use "../page/page_layout" => PageLayout
@use "github.com/jkroso/UI.jl" frame SVGPath
@use "github.com/jkroso/Font.jl/units" px

dir = mktempdir()
page = joinpath(dir, "doc.md")
write(page, "# Hello\n\nA page.\n")

was_settings = K.SETTINGS_FILE[]
was_startup = K.STARTUP_FOLDER[]
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.STARTUP_FOLDER[] = joinpath(dir, "startup")
mkpath(K.STARTUP_FOLDER[])

try
  @testset "SyncDict is thread-safe under concurrent reads and writes" begin
    d = K.SyncDict{Symbol,Int}()
    t = Threads.@spawn begin
      for i in 1:500
        d[Symbol("k", i)] = i
      end
    end
    for _ in 1:500
      _ = length(d)
      _ = values(d)
      _ = get(d, :k1, 0)
    end
    wait(t)
    @test length(d) == 500 && d[:k500] == 500
  end

  @testset "start_startup_async! loads on a worker thread and flushes cleanly on thread 1" begin
    @test Threads.nthreads(:default) >= 2
    ran_on = Ref(0)
    seen = Ref(0)
    K.EACH_FRAME[:async_test] = e -> (seen[] += 1)
    delete!(K.EACH_FRAME, :async_test)

    write(K.startup_page(), """
    # Startup

    ```julia
    Ladder.EACH_FRAME[:async_test] = e -> (global _async_ticks = get(e.nodes, :async_ticks, 0) + 1; e.nodes[:async_ticks] = _async_ticks)
    Ladder.icon_cache["async-test-icon"] = (paths=[Ladder.SVGPath(d="M0 0 L1 1")], viewbox=(0f0, 0f0, 16f0, 16f0))
    Ladder.add_command!(e -> nothing, name=:async_test_cmd, title="Async test command")
    const _worker_tid = Threads.threadid()
    ```
    """)

    e = K.build_editor(page)
    w = K.window!(e, title="async test", size=(900px, 600px))
    frame(w)
    m = K.start_startup_async!(K.startup_page())
    t = K.STARTUP_TASK[]
    @test t !== nothing

    # Keep rendering on thread 1 while startup finishes on worker thread
    deadline = time() + 15
    while (K.STARTUP_LOADING[] || !istaskdone(t)) && time() < deadline
      frame(w)
      sleep(0.005)
    end
    wait(t)
    # Next frame on thread 1 flushes staged icons, commands, and enables EACH_FRAME
    frame(w)
    frame(w)

    @test !K.STARTUP_LOADING[]
    @test Base.invokelatest(getglobal, m, :_worker_tid) != 1
    @test haskey(K.icon_cache, "async-test-icon")
    @test haskey(K.COMMANDS, :async_test_cmd)
    @test get(e.nodes, :async_ticks, 0) >= 1
    @test isempty(K.STARTUP[][1])

    delete!(K.EACH_FRAME, :async_test)
    delete!(K.icon_cache, "async-test-icon")
    close(w)
  end

  @testset "start_startup_async! surfaces errors via toast on thread 1" begin
    write(K.startup_page(), """
    # Startup

    ```julia
    error("boom in async startup")
    ```
    """)
    e = K.build_editor(page)
    w = K.window!(e, title="async err test", size=(900px, 600px))
    K.start_startup_async!(K.startup_page())
    t = K.STARTUP_TASK[]
    t === nothing || wait(t)
    frame(w)
    @test occursin("boom in async startup", K.STARTUP[][1])
    @test any(it -> it.key == :startup && occursin("boom in async startup", it.words), K.TOASTS)
    K.untoast!(:startup)
    close(w)
  end

  @testset "startup_stanzas prioritizes the active folder's extension and falls back on custom code" begin
    write(K.startup_page(), """
    # Startup

    ```julia
    @use "github.com/jkroso/Mail.lad" => Mail
    Mail.start(Ladder)
    @use "github.com/jkroso/Centient.lad" => Books
    Books.start(Ladder)
    @use "github.com/jkroso/X.lad" => X
    X.start(Ladder)
    ```
    """)
    stanzas = K.startup_stanzas(K.startup_page())
    @test stanzas !== nothing && length(stanzas) == 3
    @test [s.name for s in stanzas] == ["Mail", "Centient", "X"]
    @test K.match_startup_stanza(stanzas, "/Users/jake/Mail/Inbox") == 1
    @test K.match_startup_stanza(stanzas, "/Users/jake/Centient/Acme") == 2
    @test K.match_startup_stanza(stanzas, "/Users/jake/web/x.com/home") == 3
    @test K.match_startup_stanza(stanzas, "/Users/jake/welcome/examples.md") === nothing

    # Custom code disables reordering
    write(K.startup_page(), """
    # Startup

    ```julia
    x = 1
    @use "github.com/jkroso/Mail.lad" => Mail
    Mail.start(Ladder)
    ```
    """)
    @test K.startup_stanzas(K.startup_page()) === nothing
  end

  @testset "async startup registering a block in BLOCKS never hits a world-age crash mid-frame" begin
    @test Threads.nthreads(:default) >= 2
    blk_page = joinpath(dir, "with_block.md")
    write(blk_page, "# Study\n\n```asyncblk\nline one\n```\n")
    write(K.startup_page(), """
    # Startup

    ```julia
    @eval Ladder begin
      @def mutable struct AsyncDemoBlock <: SemanticUI
        n::Int = 1
        first::Int = 0
        last::Int = 0
        lines::Vector{String} = String[]
        parts::Dict{Any,Any} = Dict{Any,Any}()
      end
      describe(v::AsyncDemoBlock) = Box(label(isempty(v.lines) ? "" : v.lines[1], 12px))
      block_name(::Type{AsyncDemoBlock}) = "Async Demo"
      block_icon(::Type{AsyncDemoBlock}) = "bounding-box"
      reread!(v::AsyncDemoBlock, lines) = (v.lines = copy(lines); v)
      BLOCKS["asyncblk"] = AsyncDemoBlock
    end
    ```
    """)

    e = K.build_editor(blk_page)
    w = K.window!(e, title="async block test", size=(900px, 600px))
    frame(w)
    K.start_startup_async!(K.startup_page())
    t = K.STARTUP_TASK[]
    @test t !== nothing

    # Keep calling `frame(w)` in a fixed world age while the worker defines and stages the block
    run_frames(win, task) = begin
      deadline = time() + 15
      while (K.STARTUP_LOADING[] || !istaskdone(task)) && time() < deadline
        frame(win)
        sleep(0.002)
      end
      wait(task)
      frame(win)
      frame(win)
    end
    run_frames(w, t)

    @test haskey(K.BLOCKS, "asyncblk")
    v = e.nodes[(:block, "asyncblk", blk_page, 1)]
    @test v.lines == ["line one"]
    @test isempty(K.STARTUP[][1])

    delete!(K.BLOCKS, "asyncblk")
    close(w)
  end

  @testset "extension block hooks do not invalidate compiled Editor UI methods" begin
    e = K.build_editor(page)
    w = K.window!(e, title="inval test", size=(900px, 600px))
    frame(w)
    frame(w)
    active_ci(f, tt) = begin
      mi = Base.method_instances(f, tt, Base.get_world_counter())[1]
      ci = isdefined(mi, :cache) ? mi.cache : nothing
      while ci !== nothing
        ci.max_world == typemax(UInt) && return ci
        ci = isdefined(ci, :next) ? ci.next : nothing
      end
      nothing
    end
    # layout! has a keyword, so its code is in the function that Julia makes for the form with the keyword
    layout_body = Base.bodyfunction(which(K.layout!, Tuple{K.Editor, px, px}))
    ci_layout = active_ci(layout_body, Tuple{Bool, typeof(K.layout!), K.Editor, px, px})
    ci_topbar = active_ci(K.describe, Tuple{K.TopBar})
    ci_title = active_ci(K.describe, Tuple{K.Title})
    ci_crumb_pins = active_ci(K.crumb_pins, Tuple{K.Editor})
    ci_page_edited = active_ci(K.page_edited, Tuple{K.Editor})
    ci_branch = active_ci(K.branch_list_tick!, Tuple{K.Editor})
    @test ci_layout !== nothing && ci_topbar !== nothing && ci_title !== nothing &&
          ci_crumb_pins !== nothing && ci_page_edited !== nothing && ci_branch !== nothing

    @eval K begin
      struct NoInvalDemoBlock <: SemanticUI end
      can_fill(::NoInvalDemoBlock) = true
      block_names_whole(::Type{NoInvalDemoBlock}) = true
      block_names_version(::Type{NoInvalDemoBlock}, e, n::Int) = UInt(1)
      block_file(::NoInvalDemoBlock) = ""
      before_save!(v::NoInvalDemoBlock) = v
      prepare_block!(e, v::NoInvalDemoBlock) = v
      corner_buttons(::NoInvalDemoBlock) = ()
      crumb_pins(e, ::FS.File{:noinvaldemo}) = true
      crumb_in_page(e, ::FS.File{:noinvaldemo}) = true
      page_edited(e, ::FS.File{:noinvaldemo}) = true
      page_covers(e, ::FS.File{:noinvaldemo}) = true
      page_fills(e, ::FS.File{:noinvaldemo}) = true
      page_view(e, ::FS.File{:noinvaldemo}) = nothing
      page_side(e, ::FS.File{:noinvaldemo}) = nothing
      pick_look(::NoInvalDemoBlock, high) = :own
      pick_room(::NoInvalDemoBlock, room) = room
    end

    @test ci_layout.max_world == typemax(UInt)
    @test ci_topbar.max_world == typemax(UInt)
    @test ci_title.max_world == typemax(UInt)
    @test ci_crumb_pins.max_world == typemax(UInt)
    @test ci_page_edited.max_world == typemax(UInt)
    @test ci_branch.max_world == typemax(UInt)
    close(w)
  end

  @testset "a built app's window keeps waking while the startup page loads" begin
    # A built app has a function that wakes its window. The task that loads calls it when it has
    # something to show. While that task waits for another process, only thread 1 moves Julia's
    # input and output along, so the window must not sleep until the load is done
    e = K.build_editor(page)
    w = K.window!(e, title="wake test", size=(900px, 600px))
    frame(w)
    was_wake, was_loading = K.STARTUP_WAKE[], K.STARTUP_LOADING[]
    K.STARTUP_WAKE[] = @cfunction(() -> nothing, Cvoid, ())
    K.STARTUP_LOADING[] = true
    try
      frame(w)
      @test 0.0 < w.wake <= 0.25
      # Once the load is done, the window sleeps as it did
      K.STARTUP_LOADING[] = false
      frame(w); frame(w)
      @test !(0.0 < w.wake <= 0.25)
    finally
      K.STARTUP_WAKE[], K.STARTUP_LOADING[] = was_wake, was_loading
    end
    close(w)
  end

  @testset "the window keeps waking while the extensions' caches are built" begin
    # The task that loads the startup page builds the caches after it hands the page over
    e = K.build_editor(page)
    w = K.window!(e, title="build test", size=(900px, 600px))
    frame(w)
    go = Channel{Nothing}(1)
    t = K.STARTUP_BUILDING[] = Threads.@spawn take!(go)
    try
      frame(w)
      @test 0.0 < w.wake <= 0.5
      put!(go, nothing)
      wait(t)
      frame(w); frame(w)
      @test K.STARTUP_BUILDING[] === nothing
      @test !(w.wake == 0.5)
    finally
      K.STARTUP_BUILDING[] = nothing
    end
    close(w)
  end

  @testset "deferred async startup waits until Frame 1 paints and Pixel math is type-stable" begin
    write(K.startup_page(), """
    # Startup

    ```julia
    const _deferred_started = true
    ```
    """)
    e = K.build_editor(page)
    w = K.window!(e, title="defer test", size=(900px, 600px))
    K.STARTUP_TASK[] = nothing
    K.STARTUP_PENDING[] = nothing
    try
      K.start_startup_async!(K.startup_page(); defer=true)
      @test K.STARTUP_TASK[] === nothing
      @test K.STARTUP_PENDING[] !== nothing
      # Frame 1 paints with no worker thread running yet and schedules Frame 2
      frame(w)
      @test K.STARTUP_TASK[] === nothing
      @test K.STARTUP_PENDING[] !== nothing
      @test haskey(e.nodes, :startup_painted)
      # Frame 2 launches the background startup worker
      frame(w)
      @test K.STARTUP_PENDING[] === nothing
      t = K.STARTUP_TASK[]
      @test t !== nothing
      deadline = time() + 15
      while (K.STARTUP_LOADING[] || !istaskdone(t)) && time() < deadline
        frame(w)
        sleep(0.005)
      end
      wait(t)
      frame(w)
      @test !K.STARTUP_LOADING[]
      # Type stability: menu_w, panel_w, and widen_part avoid dynamic Base.* / Base.- dispatch on Pixel
      ci_menu, rt_menu = code_typed(K.menu_w, (typeof(e),))[1]
      @test rt_menu == px
      @test !any(stmt -> occursin(":*(", string(stmt)) || occursin(":-(", string(stmt)), ci_menu.code)
      ci_panel, rt_panel = code_typed(K.panel_w, (typeof(e),))[1]
      @test rt_panel == px
      live = K.Live(nothing, 20px, 0px)
      ci_widen, rt_widen = code_typed(PageLayout.widen_part, (typeof(live), px, px))[1]
      @test rt_widen == K.Live
      @test !any(stmt -> occursin(":-(", string(stmt)) || occursin(":/(", string(stmt)), ci_widen.code)
    finally
      K.STARTUP_PENDING[] = nothing
      close(w)
    end
  end
finally
  K.SETTINGS_FILE[] = was_settings
  K.STARTUP_FOLDER[] = was_startup
  rm(dir, recursive=true, force=true)
end
