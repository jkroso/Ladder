# Unit tests for core async page loading infrastructure (page/page_async.jl).
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/async_page_load_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px Column frame rect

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
