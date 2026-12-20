# Unit tests for core async page loading infrastructure (page/page_async.jl).
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/async_page_load_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px Column frame rect scene
@use "github.com/jkroso/UI.jl/Interface/draw" index_rects!
@use "github.com/jkroso/URI.jl/FSPath" FSPath

@testset "PAGE_ASYNC gating and budgets" begin
  @test K.LAYOUT_BUDGET[] == 0.012
  @test K.OPEN_INLINE_WAIT[] == 0.015

  was = K.PAGE_ASYNC[]
  try
    e = K.Editor()
    e.buf = K.Buffer(path="/tmp/test_page.md", lines=["# Hello"])
    sub = K.small_editor(e)
    K.host!(sub, e)

    # Default `nothing` is false in headless tests (not on screen)
    K.PAGE_ASYNC[] = nothing
    @test !K.page_async(e)
    @test !K.page_async(sub)

    # Explicit `true` enables async for top-level editor, never for hosted sub-editor
    K.PAGE_ASYNC[] = true
    @test K.page_async(e) == (Threads.nthreads(:default) >= 1)
    @test !K.page_async(sub)

    # Explicit `false` disables async everywhere
    K.PAGE_ASYNC[] = false
    @test !K.page_async(e)
    @test !K.page_async(sub)
  finally
    K.PAGE_ASYNC[] = was
  end
end

@testset "page_load_gen! and page_load_current" begin
  e = K.Editor()
  path = "/tmp/doc.md"
  e.buf = K.Buffer(path=path, lines=["# Doc"])

  st = K.page_load_state(e)
  @test st isa K.PageLoadState
  @test st.gen == 0

  g1 = K.page_load_gen!(e)
  @test g1 == 1
  @test K.page_load_current(e, path, g1)
  @test !K.page_load_current(e, path, 0)
  @test !K.page_load_current(e, "/tmp/other.md", g1)

  g2 = K.page_load_gen!(e)
  @test g2 == 2
  @test !K.page_load_current(e, path, g1)
  @test K.page_load_current(e, path, g2)

  # Closed editor is never current
  e.nodes[:closed] = true
  @test !K.page_load_current(e, path, g2)
end

@testset "page_pending, page_loading, wake_page!, and wait_page_load!" begin
  e = K.Editor()
  path = "/tmp/loading.md"
  e.buf = K.Buffer(path=path, lines=["# Loading"])

  @test !K.page_pending(e)
  @test !K.page_loading(e)
  @test K.wake_page!() === nothing

  st = K.page_load_state(e)
  dummy_task = @async nothing
  wait(dummy_task)

  # Pending file load matching current path
  st.pending_path = path
  st.pending_task = dummy_task
  @test K.page_pending(e)
  @test K.page_loading(e)

  # Mismatched pending path is not pending for current buffer
  st.pending_path = "/tmp/stale.md"
  @test !K.page_pending(e)
  @test !K.page_loading(e)

  # Progressive layout incomplete
  st.pending_path = ""
  st.pending_task = nothing
  st.layout_incomplete = true
  @test !K.page_pending(e)
  @test K.page_loading(e)

  # Pending folder listing
  st.layout_incomplete = false
  st.pending_list_task = dummy_task
  @test !K.page_pending(e)
  @test K.page_loading(e)

  # wait_page_load! pumps step_fn until settled
  steps = Ref(0)
  ok = K.wait_page_load!(e, () -> begin
    steps[] += 1
    steps[] >= 3 && (st.pending_list_task = nothing)
  end; timeout=2.0)
  @test ok
  @test steps[] == 3
  @test !K.page_loading(e)

  # Wait until background CalcSlot finishes too
  slot = K.calc_slot!(e, :test_wait_slot)
  was_calc = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    K.calc_run!(slot, :k1, () -> (sleep(0.05); 42), e; fallback=() -> 0)
    @test K.calcs_run(e)
    @test K.wait_page_load!(e, () -> nothing; timeout=2.0)
    @test !K.calcs_run(e)
    @test K.calc_done_count(slot) == 1
  finally
    K.CALC_ASYNC[] = was_calc
  end

  # wait_page_load! returns false on timeout when still loading
  st.layout_incomplete = true
  timed_out = K.wait_page_load!(e, () -> nothing; timeout=0.05)
  @test !timed_out
  st.layout_incomplete = false
end

@testset "LoadRing and LoadingBox render in a Window" begin
  ring = K.LoadRing(size=16px)
  box_plain = K.LoadingBox()
  box_labeled = K.LoadingBox(label="Loading page…", tall=80px)
  box_sized = K.LoadingBox(label="Loading image…", tall=120px, wide=240px)
  box_pos = K.LoadingBox("Loading block…", 72px)

  root = Column(ring, box_plain, box_labeled, box_sized, box_pos)
  w = Window(root, size=(600px, 480px))
  try
    frame(w)
    frame(w)
    @test rect(ring).width == 16px
    @test rect(ring).height == 16px
    @test rect(box_plain).height == 64px
    @test rect(box_labeled).height == 80px
    @test rect(box_sized).width == 240px
    @test rect(box_sized).height == 120px
    @test rect(box_pos).height == 72px
  finally
    close(w)
  end
end

has_loading_box(w) = begin
  index = IdDict{K.SemanticUI,K.ConcreteRect}()
  index_rects!(index, scene(w))
  any(x -> x isa K.LoadingBox, keys(index))
end

@testset "Async open!: fast path, slow path, and mid-load tab switch cancellation" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  fast = joinpath(dir, "fast.md")
  slow = joinpath(dir, "slow.md")
  slow1 = joinpath(dir, "slow1.md")
  fast2 = joinpath(dir, "fast2.md")
  write(warm, "# Warm\n")
  write(fast, "# Fast Title\nBody line.\n")
  write(slow, "# Slow Title\nLoaded asynchronously.\n")
  write(slow1, "# Slow One\nShould be cancelled.\n")
  write(fast2, "# Fast Two\nWinner.\n")

  was_async = K.PAGE_ASYNC[]
  was_reader = K.PAGE_READER[]
  K.PAGE_ASYNC[] = true
  e = K.build_editor(warm)
  w = Window(e, size=(900px, 600px))
  try
    # Warm up frame/open! compilation before timing assertions
    frame(w)
    @test !K.page_pending(e)
    @test e.buf.lines == ["# Warm", ""]

    # 1. Fast local file open (< 15ms): real lines on frame 1, not pending
    K.open!(e, fast)
    @test !K.page_pending(e)
    @test e.buf.path == fast
    @test e.buf.lines[1] == "# Fast Title"
    frame(w)
    @test !has_loading_box(w)

    # 2. Slow local file open: returns quickly, shows LoadingBox, then swaps in real buffer
    K.PAGE_READER[] = p -> (p == slow && sleep(0.12); K.load(p))
    t0 = time()
    K.open!(e, slow)
    dt_open = time() - t0
    @test dt_open < 0.06
    @test K.page_pending(e)
    @test K.page_loading(e)
    @test e.buf.path == slow
    @test !haskey(e.buffers, slow)

    t1 = time()
    frame(w)
    dt_frame = time() - t1
    @test dt_frame < 0.06
    @test has_loading_box(w)

    @test K.wait_page_load!(e, () -> frame(w); timeout=5.0)
    @test !K.page_pending(e)
    @test !K.page_loading(e)
    @test e.buf.path == slow
    @test e.buf.lines[1] == "# Slow Title"
    @test haskey(e.buffers, slow)
    frame(w)
    @test !has_loading_box(w)

    # 3. Mid-load tab switch cancellation: slow1.md replaced by fast2.md
    slow1_done = Ref(false)
    K.PAGE_READER[] = p -> begin
      if p == slow1
        sleep(0.12)
        b = K.load(p)
        slow1_done[] = true
        return b
      end
      K.load(p)
    end
    K.open!(e, slow1)
    @test K.page_pending(e)
    @test e.buf.path == slow1

    K.open!(e, fast2)
    @test !K.page_pending(e)
    @test e.buf.path == fast2
    @test e.buf.lines[1] == "# Fast Two"

    # Wait until slow1's background worker has definitely completed
    deadline = time() + 3.0
    while !slow1_done[] && time() < deadline
      sleep(0.01)
    end
    @test slow1_done[]
    frame(w)
    frame(w)
    @test e.buf.path == fast2
    @test e.buf.lines[1] == "# Fast Two"
    @test !haskey(e.buffers, slow1)
  finally
    K.PAGE_READER[] = was_reader
    K.PAGE_ASYNC[] = was_async
    close(w)
  end
end

@testset "Async list_files!: slow directory scan does not block open!" begin
  dir1 = mktempdir()
  dir2 = mktempdir()
  f1 = joinpath(dir1, "one.md")
  f2 = joinpath(dir2, "two.md")
  f3 = joinpath(dir2, "three.md")
  write(f1, "# One\n")
  write(f2, "# Two\n")
  write(f3, "# Three\n")

  was_async = K.PAGE_ASYNC[]
  was_list = K.LIST_READER[]
  K.PAGE_ASYNC[] = true
  e = K.build_editor(f1)
  w = Window(e, size=(900px, 600px))
  try
    frame(w)
    K.LIST_READER[] = (folder, hidden) -> (folder == dir2 && sleep(0.12); readdir(folder))

    t0 = time()
    K.open!(e, f2)
    dt = time() - t0
    @test dt < 0.06
    @test K.page_loading(e)

    @test K.wait_page_load!(e, () -> frame(w); timeout=5.0)
    @test !K.page_loading(e)
    @test f2 in e.listed
    @test f3 in e.listed
  finally
    K.LIST_READER[] = was_list
    K.PAGE_ASYNC[] = was_async
    close(w)
  end
end

@testset "Async .ladder folder page does not block frame(w)" begin
  root = mktempdir()
  sub = joinpath(root, "slow_folder")
  mkpath(sub)
  page = joinpath(root, "note.md")
  write(page, "# Note\n")
  was_async = K.PAGE_ASYNC[]
  K.PAGE_ASYNC[] = true
  e = K.build_editor(page)
  w = Window(e, size=(900px, 600px))
  try
    # Warm up frame rendering before introducing the slow .ladder page
    Base.invokelatest(frame, w)
    write(joinpath(sub, ".ladder"), """
      Slow folder kind.

      ```julia
      sleep(0.15)
      Ladder.@def struct AsyncSlowDir <: Ladder.AbstractDirectory end
      AsyncSlowDir
      ```
      """)
    K.list_files!(e)
    # First frame(w) should kick off async .ladder without blocking for 0.15s
    t0 = time()
    Base.invokelatest(frame, w)
    dt = time() - t0
    @test dt < 0.06
    @test K.folder_pages_busy()

    @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
    @test !K.folder_pages_busy()
    @test haskey(K.FOLDER_PAGE_KINDS, sub)
    d = Base.invokelatest(() -> K.FS.get(FSPath(sub)))
    @test nameof(typeof(d)) == :AsyncSlowDir
  finally
    K.PAGE_ASYNC[] = was_async
    close(w)
  end
end
