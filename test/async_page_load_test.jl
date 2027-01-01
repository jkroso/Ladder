# Unit tests for core async page loading infrastructure (page/page_async.jl).
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/async_page_load_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../page/drag_number" => DragNumber
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px Column frame rect scene has_image forget_image!
@use "github.com/jkroso/UI.jl/Interface/draw" index_rects!
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use Skia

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

@testset "a calculation finishing during a frame must be consumed before the page settles" begin
  e = K.Editor()
  slot = K.calc_slot!(e, :frame_result)
  seen = Ref(:loading)
  function step()
    value, ready = K.calc_run!(slot, :theme, () -> :night, e; fallback=() -> :loading)
    seen[] = value
    # Finish after the frame has chosen its placeholder but before the
    # wait loop checks for running tasks. The next frame sees the result.
    ready || wait(slot.task)
  end
  @test K.wait_page_load!(e, step; timeout=5.0)
  @test seen[] == :night
  @test K.calc_done_count(slot) == 1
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

function make_rich_2000_md(path)
  io = IOBuffer()
  println(io, "# Large Rich Document\n")
  for s in 1:10
    println(io, "## Section $s — Overview\n")
    for p in 1:12
      println(io, "Paragraph $s.$p with **bold text**, *italic emphasis*, `inline_code($s, $p)`, and a [reference link](https://example.com/$s/$p). This sentence wraps across multiple lines in the prose column so layout exercises real text measurement.\n")
    end
    println(io, "```julia")
    println(io, "function compute_section_$s(xs)")
    println(io, "  acc = 0.0")
    println(io, "  for (i, x) in enumerate(xs); acc += x * i + $s; end")
    println(io, "  acc")
    println(io, "end")
    println(io, "```\n")
    println(io, "| Item | Quantity | Unit Cost | Notes |")
    println(io, "| :--- | ---: | ---: | :--- |")
    for row in 1:10
      println(io, "| Part $s-$row | $(row * 3) | \$$(row * 12).50 | Specification note for section $s row $row |")
    end
    println(io)
    for item in 1:10
      println(io, "- [ ] Action item $s.$item: verify measurements for assembly $s")
    end
    println(io)
  end
  lines = split(String(take!(io)), '\n')
  n = length(lines)
  extra = IOBuffer()
  write(extra, join(lines, '\n'))
  k = 1
  while n < 2000
    println(extra, "\n### Appendix Note $k\n")
    println(extra, "Additional prose line $k with **formatting** and `code($k)` to reach two thousand lines of rich Markdown.\n")
    println(extra, "- Bullet $k.a with details")
    println(extra, "- Bullet $k.b with more details")
    n += 7
    k += 1
  end
  write(path, String(take!(extra)))
  path
end

is_estimated(it) = it.content isa K.Flow && isempty(it.content.lines)

layout_shape(layout) = [(it.first, it.last, it.top, it.tall) for it in layout]

layout_contiguous(layout, nlines::Int) = begin
  isempty(layout) && return false
  layout[1].first == 1 || return false
  layout[end].last == nlines || return false
  for k in 2:length(layout)
    layout[k].first == layout[k - 1].last + 1 || return false
  end
  true
end

@testset "Progressive layout: 2,000-line doc and exact convergence vs sync" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = make_rich_2000_md(joinpath(dir, "rich_2000.md"))
  write(warm, "# Warmup\n\nShort paragraph.\n")

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  try
    # First measure sync reference layout
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(1000px, 700px))
    sync_shape = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      layout_shape(e_sync.layout)
    finally
      close(w_sync)
    end

    # Now open in progressive async mode with tight 6ms budget
    K.PAGE_ASYNC[] = true
    K.LAYOUT_BUDGET[] = 0.006
    e = K.build_editor(warm)
    w = Window(e, size=(1000px, 700px))
    try
      # Warm up rendering pipeline
      Base.invokelatest(frame, w)
      K.open!(e, doc)
      while K.page_pending(e)
        sleep(0.005)
        K.page_load_tick!(e)
      end
      t0 = time()
      Base.invokelatest(frame, w)
      dt1 = time() - t0

      nlines = length(e.buf.lines)
      @test nlines >= 2000
      @test dt1 < 0.12
      @test K.page_loading(e)
      @test !isempty(e.layout)
      @test layout_contiguous(e.layout, nlines)

      # Visible lines at top are real Flows with non-empty lines
      top_items = [it for it in e.layout if it.top <= 600px]
      @test !isempty(top_items)
      @test all(it -> !is_estimated(it), top_items)
      @test any(it -> it.content isa K.Flow && !isempty(it.content.lines), top_items)

      # Bottom of the 2,000-line doc is still estimated after frame 1
      @test is_estimated(e.layout[end])

      # Wait for progressive layout to converge
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      @test !K.page_loading(e)
      @test all(it -> !is_estimated(it), e.layout)

      # Exact convergence vs sync layout
      async_shape = layout_shape(e.layout)
      @test length(async_shape) == length(sync_shape)
      @test async_shape == sync_shape
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    K.LAYOUT_BUDGET[] = was_budget
    rm(dir; recursive=true, force=true)
  end
end

@testset "Progressive layout: scroll-jump priority and scroll stability" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = make_rich_2000_md(joinpath(dir, "scroll_2000.md"))
  write(warm, "# Warmup\n\nShort paragraph.\n")

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  K.PAGE_ASYNC[] = true
  K.LAYOUT_BUDGET[] = 0.006
  e = K.build_editor(warm)
  w = Window(e, size=(1000px, 700px))
  try
    Base.invokelatest(frame, w)
    K.open!(e, doc)
    Base.invokelatest(frame, w)
    @test K.page_loading(e)
    @test is_estimated(e.layout[end])

    # Jump scroll to ~75% down the document
    total_h = e.layout[end].top + e.layout[end].tall
    e.scroll.offset = total_h * 0.75
    Base.invokelatest(frame, w)

    # Items visible at the jumped scroll offset must be realized immediately
    vis_lo = e.scroll.offset - K.PAGE_TOP
    vis_hi = vis_lo + 650px
    vis_items = [it for it in e.layout if it.top + it.tall >= vis_lo && it.top <= vis_hi]
    @test !isempty(vis_items)
    @test all(it -> !is_estimated(it), vis_items)

    # Middle of the document (~40-50%) should still have estimated items
    mid_idx = length(e.layout) ÷ 2
    @test any(k -> is_estimated(e.layout[k]), max(1, mid_idx - 20):min(length(e.layout), mid_idx + 20))

    # Record anchored visible line's screen position before background completion
    anchor_item = first(vis_items)
    anchor_line = anchor_item.first
    screen_y_before = anchor_item.top - e.scroll.offset

    # Finish progressive layout and verify anchored line did not jump on screen
    @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
    @test !K.page_loading(e)
    after_item = K.item(e, anchor_line)
    screen_y_after = after_item.top - e.scroll.offset
    @test abs(K.num(screen_y_after - screen_y_before)) < 0.01
  finally
    K.PAGE_ASYNC[] = was_async
    K.LAYOUT_BUDGET[] = was_budget
    close(w)
    rm(dir; recursive=true, force=true)
  end
end

@testset "Progressive layout: off-screen heavy block (mermaid) deferred on frame 1" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = joinpath(dir, "mermaid_bottom.md")
  write(warm, "# Warmup\n\nShort paragraph.\n")
  io = IOBuffer()
  println(io, "# Document with Off-Screen Diagram\n")
  for i in 1:300
    println(io, "Prose line $i with **bold** and *italic* words filling the top of the document.")
  end
  println(io, "\n```mermaid")
  println(io, "flowchart LR")
  println(io, "  A[Input] --> B[Process] --> C[Output]")
  println(io, "```\n")
  write(doc, String(take!(io)))

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  try
    # Sync reference height of mermaid block
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(1000px, 700px))
    sync_mermaid_h = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      m_it = e_sync.layout[findfirst(it -> it.content isa K.Live, e_sync.layout)]
      m_it.tall
    finally
      close(w_sync)
    end

    # Progressive async open at scroll.offset == 0px
    K.PAGE_ASYNC[] = true
    K.LAYOUT_BUDGET[] = 0.006
    e = K.build_editor(warm)
    w = Window(e, size=(1000px, 700px))
    try
      Base.invokelatest(frame, w)
      K.open!(e, doc)
      Base.invokelatest(frame, w)

      # Mermaid block at bottom must NOT have been laid out on frame 1
      @test K.page_loading(e)
      @test !any(k -> k isa Tuple && !isempty(k) && k[1] === :diagram, keys(e.nodes))

      # After settling, mermaid block IS realized and matches sync height
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      @test !K.page_loading(e)
      @test any(k -> k isa Tuple && !isempty(k) && k[1] === :diagram, keys(e.nodes))
      m_it = e.layout[findfirst(it -> it.content isa K.Live, e.layout)]
      @test m_it.tall == sync_mermaid_h
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    K.LAYOUT_BUDGET[] = was_budget
    rm(dir; recursive=true, force=true)
  end
end

function make_test_png(path, w::Int, h::Int, seed::Int=1)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
  GC.@preserve info begin
    surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    surface == C_NULL && error("Failed to create Skia surface")
    try
      canvas = Skia.sk_surface_get_canvas(surface)
      r = UInt32((seed * 53) % 256)
      g = UInt32((seed * 97 + 40) % 256)
      b = UInt32((seed * 131 + 80) % 256)
      Skia.sk_canvas_clear(canvas, UInt32(0xff000000) | (r << 16) | (g << 8) | b)
      img = Skia.sk_surface_make_image_snapshot(surface)
      try
        enc = Skia.sk_encode_png(C_NULL, img, Int32(3))
        enc == C_NULL && error("Failed to encode PNG")
        try
          bytes = copy(unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(enc)), Skia.sk_data_get_size(enc)))
          write(path, bytes)
        finally
          Skia.sk_data_unref(enc)
        end
      finally
        Skia.sk_image_unref(img)
      end
    finally
      Skia.sk_surface_unref(surface)
    end
  end
  path
end

@testset "image_header_size fast header sniffing" begin
  dir = mktempdir()
  try
    png_path = make_test_png(joinpath(dir, "sample.png"), 320, 180, 1)
    gif_path = joinpath(dir, "sample.gif")
    write(gif_path, UInt8['G','I','F','8','9','a', 0x80, 0x02, 0xe0, 0x01, 0x00, 0x00, 0x00])  # 640 x 480
    jpg_path = joinpath(dir, "sample.jpg")
    write(jpg_path, UInt8[
      0xff, 0xd8,                                           # SOI
      0xff, 0xe0, 0x00, 0x06, 0x4a, 0x46, 0x49, 0x46,       # APP0 (len 6)
      0xff, 0xc0, 0x00, 0x0b, 0x08,                         # SOF0 (len 11, precision 8)
      0x01, 0x2c,                                           # height = 300
      0x01, 0xf4,                                           # width = 500
      0x01, 0x01, 0x11, 0x00,
      0xff, 0xd9                                            # EOI
    ])
    webp_path = joinpath(dir, "sample.webp")
    bits = UInt32(333 - 1) | (UInt32(222 - 1) << 14)
    write(webp_path, UInt8[
      'R','I','F','F', 0x18, 0x00, 0x00, 0x00, 'W','E','B','P',
      'V','P','8','L', 0x0c, 0x00, 0x00, 0x00,
      0x2f,
      UInt8(bits & 0xff), UInt8((bits >> 8) & 0xff), UInt8((bits >> 16) & 0xff), UInt8((bits >> 24) & 0xff),
      0x00, 0x00, 0x00, 0x00, 0x00
    ])
    bad_path = joinpath(dir, "not_an_image.png")
    write(bad_path, "definitely not a png")

    # Warm up before timing
    @test K.image_header_size(png_path) == (320, 180)
    t0 = time()
    dims = K.image_header_size(png_path)
    dt_ms = (time() - t0) * 1000
    @test dims == (320, 180)
    @test dt_ms < 1.0

    @test K.image_header_size(gif_path) == (640, 480)
    @test K.image_header_size(jpg_path) == (500, 300)
    @test K.image_header_size(webp_path) == (333, 222)
    @test K.image_header_size(bad_path) === nothing
    @test K.image_header_size(joinpath(dir, "missing.png")) === nothing
  finally
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async off-thread image decoding: LoadingBox aspect ratio and sync parity" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  warm_png = make_test_png(joinpath(dir, "warm.png"), 40, 20, 9)
  doc = joinpath(dir, "gallery.md")
  inline_png = make_test_png(joinpath(dir, "inline.png"), 64, 32, 7)
  write(warm, "# Warmup\n\n![Warm](warm.png)\n")
  specs = [("img1.png", 320, 120), ("img2.png", 200, 100), ("img3.png", 400, 100), ("img4.png", 240, 80)]
  paths = [make_test_png(joinpath(dir, name), iw, ih, idx) for (idx, (name, iw, ih)) in enumerate(specs)]
  write(doc, join(["# Images", "", ("![Pic $i]($(specs[i][1]))\n" for i in eachindex(specs))...,
                   "Inline picture ![badge](inline.png) in text."], "\n"))

  was_async = K.PAGE_ASYNC[]
  was_decoder = K.PIC_DECODER[]
  try
    # First obtain synchronous reference layout
    K.PAGE_ASYNC[] = false
    for p in (paths..., inline_png, warm_png); forget_image!(p); end
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(1000px, 900px))
    sync_pics = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      [(it.content.node.path, it.content.node.w, it.content.node.h, it.top, it.tall)
       for it in e_sync.layout if it.content isa K.Live && it.content.node isa K.Picture]
    finally
      close(w_sync)
    end
    @test length(sync_pics) == length(specs)

    # Clear cached images, warm up async image path on warm.md, then open doc with 100ms per-image delay
    for p in (paths..., inline_png, warm_png); forget_image!(p); end
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    w = Window(e, size=(1000px, 900px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      K.PIC_DECODER[] = (path, side, is_mac) -> (sleep(0.10); K.decode_imageio_bgra(path, side; is_mac=is_mac))

      K.open!(e, doc)
      while K.page_pending(e)
        sleep(0.005)
        K.page_load_tick!(e)
      end
      t0 = time()
      Base.invokelatest(frame, w)
      dt1 = time() - t0

      # Frame 1 must not wait for 4 × 100ms decodes
      @test dt1 < 0.06
      @test K.page_loading(e)
      @test K.pictures_busy()

      # LoadingBox placeholders preserve exact aspect ratio from image_header_size
      loading_boxes = [(it.first, it.content.node) for it in e.layout if it.content isa K.Live && it.content.node isa K.LoadingBox]
      @test !isempty(loading_boxes)
      for (idx, (_, box)) in enumerate(loading_boxes)
        _, iw, ih = specs[idx]
        expected_w = min(e.width, px(iw))
        expected_h = expected_w * ih / iw
        @test box.wide == expected_w
        @test abs(K.num(box.tall - expected_h)) < 0.01
      end

      # Wait for all off-thread decodes to register and settle
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      @test !K.page_loading(e)
      @test !K.pictures_busy()
      for p in (paths..., inline_png)
        @test has_image(p)
      end

      # Rendered Picture nodes match synchronous layout exactly
      async_pics = [(it.content.node.path, it.content.node.w, it.content.node.h, it.top, it.tall)
                    for it in e.layout if it.content isa K.Live && it.content.node isa K.Picture]
      @test length(async_pics) == length(sync_pics)
      @test async_pics == sync_pics
      @test !any(it -> it.content isa K.Live && it.content.node isa K.LoadingBox, e.layout)
      # Inline picture settled into an Inline Picture node in the last paragraph
      inline_flow = e.layout[end].content
      @test inline_flow isa K.Flow
      @test any(seg -> seg.node !== nothing && seg.node.node isa K.Picture && seg.node.node.path == inline_png,
                (seg for row in inline_flow.lines for seg in row.segs))
    finally
      close(w)
    end
  finally
    K.PIC_DECODER[] = was_decoder
    K.PAGE_ASYNC[] = was_async
    for p in (paths..., inline_png, warm_png); forget_image!(p); end
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async off-thread image decoding: missing and corrupt files settle cleanly" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = joinpath(dir, "broken.md")
  corrupt = joinpath(dir, "corrupt.png")
  write(warm, "# Warmup\n")
  write(corrupt, UInt8[0x89, 0x50, 0x4e, 0x47, 0x00, 0x01, 0x02, 0x03])  # truncated/corrupt PNG
  write(doc, "# Broken Images\n\n![Missing](does_not_exist.png)\n\n![Corrupt](corrupt.png)\n")

  was_async = K.PAGE_ASYNC[]
  K.PAGE_ASYNC[] = true
  e = K.build_editor(warm)
  w = Window(e, size=(900px, 600px))
  try
    Base.invokelatest(frame, w)
    K.open!(e, doc)
    Base.invokelatest(frame, w)
    @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
    @test !K.page_loading(e)
    @test !K.pictures_busy()
    @test !has_image(corrupt)
    @test !any(it -> it.content isa K.Live && it.content.node isa K.LoadingBox, e.layout)
  finally
    K.PAGE_ASYNC[] = was_async
    close(w)
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async folder-scanning blocks (board, calendar, find, gallery)" begin
  dir = mktempdir()
  notes = joinpath(dir, "notes")
  photos = joinpath(dir, "photos")
  mkpath(notes)
  mkpath(photos)
  warm = joinpath(dir, "warm.md")
  write(warm, "# Warmup\n")
  for i in 1:40
    day = lpad(mod1(i, 28), 2, '0')
    write(joinpath(notes, "note_$(lpad(i, 2, '0')).md"),
          "# Note $i\n\n- [ ] Task $i on 2026-06-$day\n- [x] Finished $i\n")
  end
  for i in 1:6
    make_test_png(joinpath(photos, "photo_$i.png"), 64, 64, i)
  end
  dashboard = joinpath(dir, "dashboard.md")
  write(dashboard, """
    # Folder Dashboard

    ```board
    in: notes
    ```

    ```calendar
    month: 2026-06
    in: notes
    ```

    ```find
    what: to-do items
    in: notes
    ```

    ```gallery
    in: photos
    ```
    """)

  find_live(e, T) = begin
    idx = findfirst(it -> it.content isa K.Live && it.content.node isa T, e.layout)
    idx === nothing ? nothing : (e.layout[idx].content.node, e.layout[idx].tall)
  end

  was_async = K.PAGE_ASYNC[]
  was_day = K.calendar_day[]
  was_freader = K.FOLDER_SCAN_READER[]
  was_greader = K.GALLERY_SCAN_READER[]
  K.calendar_day[] = K.Dates.Date(2026, 6, 1)
  try
    K.forget_folder_pages!()
    empty!(K.PAGE_TEXTS)

    # 1. Synchronous reference
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(1000px, 1600px))
    sync_ref = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, dashboard)
      Base.invokelatest(frame, w_sync)
      bv, bh = find_live(e_sync, K.BoardView)
      cv, ch = find_live(e_sync, K.CalendarView)
      fv, fh = find_live(e_sync, K.SearchView)
      gv, gh = find_live(e_sync, K.GalleryView)
      (board_cols=[[t.key for t in col] for col in K.columns!(bv)], board_h=bh,
       cal_days=Dict(d => [(t.kind, t.key, t.words) for t in list] for (d, list) in K.things!(cv)), cal_h=ch,
       find_matches=[(m.path, m.line, m.text, m.kind) for m in K.found!(fv).matches], find_h=fh,
       gal_paths=[p.path for p in K.found!(gv).items], gal_h=gh)
    finally
      close(w_sync)
    end
    @test sum(length, sync_ref.board_cols) == 80
    @test sum(length, values(sync_ref.cal_days)) == 40
    @test length(sync_ref.find_matches) == 40
    @test length(sync_ref.gal_paths) == 6

    # 2. Asynchronous run (warm up async paths, then measure non-blocking frame 1 with a 120ms scan)
    K.forget_folder_pages!()
    empty!(K.PAGE_TEXTS)
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    w = Window(e, size=(1000px, 1600px))
    try
      Base.invokelatest(frame, w)
      K.open!(e, dashboard)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      Base.invokelatest(frame, w)

      # Reset editor & caches, inject 120ms slow folder + gallery scans to verify non-blocking frame 1
      K.open!(e, warm)
      Base.invokelatest(frame, w)
      K.forget_folder_pages!()
      empty!(K.PAGE_TEXTS)
      for k in collect(keys(e.nodes))
        k isa Tuple && !isempty(k) && k[1] in (:folder_todos_async, :find_async, :gallery_async) && delete!(e.nodes, k)
      end
      delete!(e.nodes, :calc_slots)
      empty!(e.flows)
      for n in values(e.nodes)
        (n isa K.SearchView || n isa K.GalleryView || n isa K.BoardView || n isa K.CalendarView) && (n.shown = nothing)
      end

      K.FOLDER_SCAN_READER[] = (folder; ignored) -> (sleep(0.12); K.pages_under(folder; ignored))
      K.GALLERY_SCAN_READER[] = (data, dir; pictures, skip) -> (sleep(0.12); K.Galleries.items(data, dir; pictures, skip))

      K.open!(e, dashboard)
      t0 = time()
      Base.invokelatest(frame, w)
      dt1 = time() - t0

      @test dt1 < 0.08
      @test K.calcs_run(e)
      @test has_loading_box(w)

      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      @test !K.page_loading(e)
      @test !K.calcs_run(e)
      Base.invokelatest(frame, w)
      @test !has_loading_box(w)

      bv, bh = find_live(e, K.BoardView)
      cv, ch = find_live(e, K.CalendarView)
      fv, fh = find_live(e, K.SearchView)
      gv, gh = find_live(e, K.GalleryView)

      @test [[t.key for t in col] for col in K.columns!(bv)] == sync_ref.board_cols
      @test bh == sync_ref.board_h
      @test Dict(d => [(t.kind, t.key, t.words) for t in list] for (d, list) in K.things!(cv)) == sync_ref.cal_days
      @test ch == sync_ref.cal_h
      @test [(m.path, m.line, m.text, m.kind) for m in K.found!(fv).matches] == sync_ref.find_matches
      @test fh == sync_ref.find_h
      @test [p.path for p in K.found!(gv).items] == sync_ref.gal_paths
      @test gh == sync_ref.gal_h
    finally
      close(w)
    end
  finally
    K.FOLDER_SCAN_READER[] = was_freader
    K.GALLERY_SCAN_READER[] = was_greader
    K.calendar_day[] = was_day
    K.PAGE_ASYNC[] = was_async
    K.forget_folder_pages!()
    empty!(K.PAGE_TEXTS)
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async transclusion (![[other#Section]])" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  other = joinpath(dir, "other.md")
  host = joinpath(dir, "host.md")
  write(warm, "# Warmup\n")
  write(other, """
    # Intro

    Unrelated top text.

    ## Target Section

    First line of the transcluded section.
    Second line with **bold** and `code`.

    - [ ] Transcluded task item

    ## Another Section

    Not included.
    """)
  write(host, """
    # Host Page

    Before transclusion.

    ![[other#Target Section]]

    After transclusion.
    """)

  find_trans(e) = begin
    idx = findfirst(it -> it.content isa K.Live && it.content.node isa K.Transclusion, e.layout)
    idx === nothing ? nothing : (e.layout[idx].content.node, e.layout[idx].tall)
  end

  was_async = K.PAGE_ASYNC[]
  was_reader = K.PAGE_READER[]
  try
    # 1. Sync reference
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(900px, 700px))
    sync_ref = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, host)
      Base.invokelatest(frame, w_sync)
      tv, th = find_trans(e_sync)
      (path=tv.path, note=tv.note, tall=tv.tall, item_tall=th,
       lines=copy(tv.sub.buf.lines), sub_len=length(tv.sub.layout))
    finally
      close(w_sync)
    end
    @test sync_ref.path == other
    @test isempty(sync_ref.note)
    @test sync_ref.tall > 56px

    # 2. Async transclusion with 120ms simulated read delay on other.md
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    w = Window(e, size=(900px, 700px))
    try
      Base.invokelatest(frame, w)
      K.PAGE_READER[] = p -> (p == other && sleep(0.12); K.load(p))

      K.open!(e, host)
      t0 = time()
      Base.invokelatest(frame, w)
      dt1 = time() - t0

      @test dt1 < 0.08
      @test !haskey(e.buffers, other)
      @test K.calcs_run(e)
      @test has_loading_box(w)
      tv1, _ = find_trans(e)
      @test tv1.loading

      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      @test !K.page_loading(e)
      @test !K.calcs_run(e)
      Base.invokelatest(frame, w)
      @test !has_loading_box(w)
      @test haskey(e.buffers, other)

      tv, th = find_trans(e)
      @test !tv.loading
      @test tv.path == sync_ref.path
      @test tv.note == sync_ref.note
      @test tv.tall == sync_ref.tall
      @test th == sync_ref.item_tall
      @test tv.sub.buf.lines == sync_ref.lines
      @test length(tv.sub.layout) == sync_ref.sub_len
    finally
      close(w)
    end
  finally
    K.PAGE_READER[] = was_reader
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

collect_text(r, out=String[]) = begin
  if r isa K.ConcreteText
    push!(out, r.from.content)
  elseif hasproperty(r, :children)
    foreach(c -> collect_text(c, out), r.children)
  end
  out
end

@testset "Async ui blocks: non-blocking evaluation and sync parity" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = joinpath(dir, "slow_ui.md")
  write(warm, "# Warmup\n\n```ui\nText(\"Warm\")\n```\n")
  write(doc, """
    # Async UI Test

    ```ui
    sleep(0.15)
    Text("Ready from ui!")
    ```
    """)

  was_async = K.PAGE_ASYNC[]
  try
    # Sync reference
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(900px, 600px))
    sync_tall = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      idx = findfirst(it -> it.content isa K.Live && it.content.node isa K.Shown, e_sync.layout)
      @test idx !== nothing
      @test "Ready from ui!" in collect_text(scene(w_sync))
      e_sync.layout[idx].tall
    finally
      close(w_sync)
    end

    # Async run
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      K.open!(e, doc)
      while K.page_pending(e)
        sleep(0.005)
        K.page_load_tick!(e)
      end
      t0 = time()
      Base.invokelatest(frame, w)
      dt1 = time() - t0

      @test dt1 < 0.06
      @test has_loading_box(w)
      @test K.page_loading(e) || K.calcs_run(e)

      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      @test !has_loading_box(w)
      @test "Ready from ui!" in collect_text(scene(w))
      idx = findfirst(it -> it.content isa K.Live && it.content.node isa K.Shown, e.layout)
      @test idx !== nothing
      @test e.layout[idx].tall == sync_tall
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async ui blocks: the code knows its window" begin
  dir = mktempdir()
  doc = joinpath(dir, "picker.md")
  write(doc, """
    ```ui
    @use "$(joinpath(dirname(@__DIR__), "code/run_code.jl"))" RUNNING_WINDOW
    @use "$(joinpath(dirname(@__DIR__), "code/givers.jl"))" find_page_given
    sleep(0.1)
    p = RUNNING_WINDOW[]
    Text(p === nothing ? "No window" : "Picked " * find_page_given(p, "ship_model").expr)
    ```

    The model is !`ship_model = 4`.
    """)
  was_async = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(doc)
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=20.0)
      Base.invokelatest(frame, w)
      @test any(t -> startswith(t, "Picked") && occursin("4", t), collect_text(scene(w)))
      @test K.RUNNING_WINDOW[] === nothing
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async ui blocks: reads!(e, :theme) re-evaluates on theme! change" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = joinpath(dir, "theme_ui.md")
  write(warm, "# Warmup\n\n```ui\nText(\"Warm\")\n```\n")
  write(doc, """
    # Theme Reactive UI

    ```ui
    Text("Theme: " * page_theme())
    ```
    """)

  was_async = K.PAGE_ASYNC[]
  was_settings = K.SETTINGS_FILE[]
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    e.theme = :sepia
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      K.open!(e, doc)
      Base.invokelatest(frame, w)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      @test "Theme: Sepia" in collect_text(scene(w))

      # Direct worker-thread reads! tracking check too
      @test K.CURRENT_LIVE[] === nothing

      # Changing theme triggers rerun! and re-evaluates asynchronously to Night
      K.theme!(e, :night)
      Base.invokelatest(frame, w)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      @test "Theme: Night" in collect_text(scene(w))
    finally
      close(w)
    end
  finally
    K.SETTINGS_FILE[] = was_settings
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@use "github.com/jkroso/URI.jl/FS" => AsyncViewFS
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" SemanticUI describe Box width height background
@use Colors: RGBA

const SlowAsyncViewFile = AsyncViewFS.File{:slowasyncview}
const SLOW_VIEW_CALLS = Ref(0)
const SLOW_VIEW_DELAY = Ref(0.0)

@def mutable struct SlowAsyncEmbed <: SemanticUI
  path::String = ""
end
describe(d::SlowAsyncEmbed) = Box(width(grow=K.grow), height(96px), background(RGBA(0.2, 0.4, 0.6, 1.0)), K.label("Loaded slow embed", 12px))
K.has_file_view(::SlowAsyncViewFile) = true
K.file_embed(v, o::SlowAsyncViewFile) = begin
  SLOW_VIEW_CALLS[] += 1
  SLOW_VIEW_DELAY[] > 0 && sleep(SLOW_VIEW_DELAY[])
  SlowAsyncEmbed(path=string(o.path))
end

@testset "Progressive first-open uncached view blocks and async PDF rasterization" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  csv_path = joinpath(dir, "data.csv")
  slow_path = joinpath(dir, "widget.slowasyncview")
  pdf_src = normpath(joinpath(@__DIR__, "..", "pages", "plan.pdf"))
  pdf_path = joinpath(dir, "plan_copy.pdf")
  doc = joinpath(dir, "views.md")
  pdf_doc = joinpath(dir, "pdf_view.md")

  write(warm, "# Warmup\n\nProse.\n")
  write(csv_path, "Item,Qty\nBolt,10\nNut,20\n")
  write(slow_path, "slow view data\n")
  isfile(pdf_src) && cp(pdf_src, pdf_path; force=true)
  write(doc, """
    # Views Page

    Intro prose before uncached views.

    ```view
    widget.slowasyncview
    ```

    ```view
    data.csv
    ```
    """)
  write(pdf_doc, """
    # PDF View Page

    ```view
    plan_copy.pdf
    ```
    """)

  was_async = K.PAGE_ASYNC[]
  SLOW_VIEW_CALLS[] = 0
  SLOW_VIEW_DELAY[] = 0.0
  try
    # 1. Sync reference for 2-view document
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(900px, 800px))
    sync_view_talls = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      @test SLOW_VIEW_CALLS[] == 1
      [it.tall for it in e_sync.layout if it.content isa K.Live && it.content.node isa K.ViewBlock]
    finally
      close(w_sync)
    end
    @test length(sync_view_talls) == 2

    # 2. Async run: frame 1 defers BOTH views (does not call slow file_embed), then 1 per frame
    SLOW_VIEW_CALLS[] = 0
    SLOW_VIEW_DELAY[] = 0.12
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    w = Window(e, size=(900px, 800px))
    try
      Base.invokelatest(frame, w)
      K.open!(e, doc)
      while K.page_pending(e)
        sleep(0.005)
        K.page_load_tick!(e)
      end
      t0 = time()
      Base.invokelatest(frame, w)
      dt1 = time() - t0

      @test dt1 < 0.06
      @test SLOW_VIEW_CALLS[] == 0
      @test K.page_loading(e)
      @test has_loading_box(w)
      prose_line = findfirst(l -> occursin("Intro prose before uncached views.", l), e.buf.lines)
      prose_it = K.item(e, prose_line)
      @test prose_it.content isa K.Flow && !isempty(prose_it.content.lines)

      # Frame 2 initializes at most 1 view (the first one: slow_path), leaving the 2nd deferred
      SLOW_VIEW_DELAY[] = 0.0
      Base.invokelatest(frame, w)
      @test SLOW_VIEW_CALLS[] == 1
      @test K.page_loading(e)

      # Wait until remaining view(s) finish initializing
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      @test !K.page_loading(e)
      @test !has_loading_box(w)
      @test "Loaded slow embed" in collect_text(scene(w))

      async_view_talls = [it.tall for it in e.layout if it.content isa K.Live && it.content.node isa K.ViewBlock]
      @test async_view_talls == sync_view_talls

      # 3. Async PDF page rasterization inside a view block (macOS only)
      if Sys.isapple() && isfile(pdf_path)
        K.open!(e, pdf_doc)
        Base.invokelatest(frame, w)
        @test K.page_loading(e)
        @test has_loading_box(w)

        @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
        Base.invokelatest(frame, w)
        @test !K.page_loading(e)
        @test !K.pictures_busy()
        @test !has_loading_box(w)
        v_idx = findfirst(it -> it.content isa K.Live && it.content.node isa K.ViewBlock, e.layout)
        @test v_idx !== nothing
        vb = e.layout[v_idx].content.node
        @test vb.crumb !== nothing && vb.crumb.viewer isa K.Pages
        p = vb.crumb.viewer
        status, key = K.pdf_page_async(p.path, p.page, round(Int, 2K.num(p.wide)))
        @test status === :ready
        @test has_image(key)
      end
    finally
      close(w)
    end
  finally
    SLOW_VIEW_DELAY[] = 0.0
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Edge case: editing mid-load converges to exact sync layout" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = make_rich_2000_md(joinpath(dir, "edit_mid_load.md"))
  write(warm, "# Warmup\n\nShort paragraph.\n")
  edited_line = "## Edited Mid-Load Heading"

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  try
    # 1. Sync reference on the edited buffer
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(1000px, 700px))
    sync_shape = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      K.edit!(e_sync.buf, (3, 0), (3, length(e_sync.buf.lines[3])), edited_line)
      K.touch!(e_sync)
      Base.invokelatest(frame, w_sync)
      layout_shape(e_sync.layout)
    finally
      close(w_sync)
    end

    # 2. Async progressive open with tight budget, edit line 3 after frame 1
    K.PAGE_ASYNC[] = true
    K.LAYOUT_BUDGET[] = 0.005
    e = K.build_editor(warm)
    w = Window(e, size=(1000px, 700px))
    try
      Base.invokelatest(frame, w)
      K.open!(e, doc)
      while K.page_pending(e)
        sleep(0.005)
        K.page_load_tick!(e)
      end
      Base.invokelatest(frame, w)
      @test K.page_loading(e)
      @test is_estimated(e.layout[end])

      K.edit!(e.buf, (3, 0), (3, length(e.buf.lines[3])), edited_line)
      K.touch!(e)
      Base.invokelatest(frame, w)

      # Edited text must be realized and visible in the viewport on the very next frame
      it3 = K.item(e, 3)
      @test !is_estimated(it3)
      @test it3.content isa K.Flow
      @test it3.top <= 600px
      line3_text = join(seg.text for vl in it3.content.lines for seg in vl.segs)
      @test occursin("Edited Mid-Load Heading", line3_text)

      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      @test !K.page_loading(e)
      @test all(it -> !is_estimated(it), e.layout)
      @test layout_shape(e.layout) == sync_shape
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    K.LAYOUT_BUDGET[] = was_budget
    rm(dir; recursive=true, force=true)
  end
end

@testset "Edge case: window resize mid-load converges to exact sync layout" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = make_rich_2000_md(joinpath(dir, "resize_mid_load.md"))
  write(warm, "# Warmup\n\nShort paragraph.\n")

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  try
    # 1. Sync reference at resized size (760px, 700px)
    K.PAGE_ASYNC[] = false
    e_sync = K.build_editor(warm)
    w_sync = Window(e_sync, size=(760px, 700px))
    sync_shape = try
      Base.invokelatest(frame, w_sync)
      K.open!(e_sync, doc)
      Base.invokelatest(frame, w_sync)
      layout_shape(e_sync.layout)
    finally
      close(w_sync)
    end

    # 2. Async progressive open at (1100px, 700px), resize to (760px, 700px) after frame 1
    K.PAGE_ASYNC[] = true
    K.LAYOUT_BUDGET[] = 0.005
    e = K.build_editor(warm)
    w = Window(e, size=(1100px, 700px))
    try
      Base.invokelatest(frame, w)
      K.open!(e, doc)
      while K.page_pending(e)
        sleep(0.005)
        K.page_load_tick!(e)
      end
      Base.invokelatest(frame, w)
      @test K.page_loading(e)
      @test is_estimated(e.layout[end])

      w.size = typeof(w.size)(760px, 700px)
      e.size = (760px, 700px)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      @test !K.page_loading(e)
      @test all(it -> !is_estimated(it), e.layout)
      @test layout_shape(e.layout) == sync_shape
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    K.LAYOUT_BUDGET[] = was_budget
    rm(dir; recursive=true, force=true)
  end
end

@testset "Edge case: theme switch mid-load re-evaluates in-flight ui block" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = joinpath(dir, "theme_mid_load.md")
  write(warm, "# Warmup\n\n```ui\nText(\"Warm\")\n```\n")
  io = IOBuffer()
  println(io, "# Theme Switch Mid-Load\n")
  println(io, "```ui")
  println(io, "t = page_theme()")
  println(io, "sleep(0.12)")
  println(io, "Text(\"Theme: \" * t)")
  println(io, "```\n")
  for i in 1:400
    println(io, "Prose paragraph $i with **bold** and *italic* words to keep progressive layout active.")
  end
  write(doc, String(take!(io)))

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  was_settings = K.SETTINGS_FILE[]
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  try
    K.PAGE_ASYNC[] = true
    K.LAYOUT_BUDGET[] = 0.005
    e = K.build_editor(warm)
    e.theme = :sepia
    w = Window(e, size=(900px, 700px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      K.open!(e, doc)
      Base.invokelatest(frame, w)
      @test K.page_loading(e)
      @test K.calcs_run(e)

      # Switch theme while both progressive layout and the ui block (reading :theme) are in flight
      K.theme!(e, :night)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)
      Base.invokelatest(frame, w)
      @test !K.page_loading(e)
      @test !K.calcs_run(e)
      @test e.theme == :night
      @test "Theme: Night" in collect_text(scene(w))
      @test !("Theme: Sepia" in collect_text(scene(w)))
    finally
      close(w)
    end
  finally
    K.SETTINGS_FILE[] = was_settings
    K.LAYOUT_BUDGET[] = was_budget
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Edge case: closing windows mid-load completes background tasks cleanly" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  slow_doc = joinpath(dir, "slow_open.md")
  media_doc = joinpath(dir, "slow_media_ui.md")
  png_path = make_test_png(joinpath(dir, "close_pic.png"), 200, 100, 11)
  write(warm, "# Warmup\n\n```ui\nText(\"Warm\")\n```\n")
  write(slow_doc, "# Slow File\n\nLoaded after close.\n")
  write(media_doc, """
    # Media and UI

    ![ClosePic](close_pic.png)

    ```ui
    sleep(0.12)
    Text("UI finished after close")
    ```
    """)

  was_async = K.PAGE_ASYNC[]
  was_reader = K.PAGE_READER[]
  was_decoder = K.PIC_DECODER[]
  reader_done = Threads.Atomic{Bool}(false)
  decoder_done = Threads.Atomic{Bool}(false)
  try
    K.PAGE_ASYNC[] = true
    forget_image!(png_path)

    # Window 1: slow PAGE_READER[] in flight when closed
    e1 = K.build_editor(warm)
    w1 = Window(e1, size=(900px, 600px))
    Base.invokelatest(frame, w1)
    K.PAGE_READER[] = p -> begin
      if p == slow_doc
        sleep(0.12)
        b = K.load(p)
        reader_done[] = true
        return b
      end
      K.load(p)
    end
    K.open!(e1, slow_doc)
    @test K.page_pending(e1)
    Base.invokelatest(frame, w1)
    close(w1)
    @test get(e1.nodes, :closed, false) == true

    # Window 2: slow PIC_DECODER[] + slow ui block in flight when closed
    e2 = K.build_editor(warm)
    w2 = Window(e2, size=(900px, 600px))
    @test K.wait_page_load!(e2, () -> Base.invokelatest(frame, w2); timeout=5.0)
    K.PAGE_READER[] = was_reader
    K.PIC_DECODER[] = (path, side, is_mac) -> begin
      if path == png_path
        sleep(0.12)
        res = K.decode_imageio_bgra(path, side; is_mac=is_mac)
        decoder_done[] = true
        return res
      end
      K.decode_imageio_bgra(path, side; is_mac=is_mac)
    end
    K.open!(e2, media_doc)
    Base.invokelatest(frame, w2)
    @test K.pictures_busy()
    @test K.calcs_run(e2)
    close(w2)
    @test get(e2.nodes, :closed, false) == true

    # Let all in-flight background workers complete after close(w)
    sleep(0.25)
    deadline = time() + 2.0
    while (!reader_done[] || !decoder_done[]) && time() < deadline
      sleep(0.01)
    end
    @test reader_done[]
    @test decoder_done[]
    @test get(e1.nodes, :closed, false) == true
    @test get(e2.nodes, :closed, false) == true
    @test isempty(e1.buffers)
    @test isempty(e2.buffers)
    @test isempty(e1.layout)
    @test isempty(e2.layout)
    @test length(e1.nodes) <= 2
    @test length(e2.nodes) <= 2
  finally
    K.PAGE_READER[] = was_reader
    K.PIC_DECODER[] = was_decoder
    K.PAGE_ASYNC[] = was_async
    forget_image!(png_path)
    rm(dir; recursive=true, force=true)
  end
end

@testset "with_sync_page, caret[1] == 0, and page_html sync export under PAGE_ASYNC" begin
  dir = mktempdir()
  note = joinpath(dir, "tasks.md")
  doc = joinpath(dir, "export.md")
  write(note, "# Tasks\n\n- [ ] Ship release alpha\n- [ ] Write changelog\n")
  write(doc, """
    # Export Page

    ```ui
    Text("EXPORTED_UI_MARKER")
    ```

    ```find
    todo
    ```

    ```board
    folder: .
    ```
    """)
  was_async = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(doc)
    # Gating checks
    @test K.page_async(e)
    @test !K.with_sync_page(() -> K.page_async(e))
    @test K.page_async(e)
    saved_caret = e.buf.caret
    e.buf.caret = (0, 0)
    @test !K.page_async(e)
    e.buf.caret = saved_caret
    @test K.page_async(e)

    # Export HTML directly with PAGE_ASYNC[] = true without pre-warming async slots
    out = K.page_html(e)
    @test occursin("EXPORTED_UI_MARKER", out)
    @test occursin("Ship release alpha", out)
    @test !occursin("Loading…", out)
    @test !occursin("Searching…", out)
  finally
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Async ui block invalidates and re-evaluates on page variable / giver change" begin
  dir = mktempdir()
  doc = joinpath(dir, "live_inval.md")
  write(doc, """
    # Invalidation Test

    Value !`my_val = 10`

    ```ui
    "val=" * string(isdefined(@__MODULE__, :my_val) ? my_val : :missing)
    ```
    """)
  was_async = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(doc)
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      code = "\"val=\" * string(isdefined(@__MODULE__, :my_val) ? my_val : :missing)"
      lkey = (:live, doc, code)
      @test haskey(e.nodes, lkey)
      @test e.nodes[lkey] isa K.Shown
      @test e.nodes[lkey].of == "val=10"

      # Remove the sum defining `my_val` -> gone_names! / inline_tick! calls invalidate_live!
      e.buf.lines[3] = "Value removed"
      e.buf.version += 1
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      @test haskey(e.nodes, lkey)
      @test e.nodes[lkey] isa K.Shown
      @test e.nodes[lkey].of == "val=missing"

      # Explicit invalidate_live! bumps :live_gen and forces re-evaluation
      gen_before = get(e.nodes, (:live_gen, doc, code), 0)
      K.invalidate_live!(e, lkey)
      @test !haskey(e.nodes, lkey)
      @test get(e.nodes, (:live_gen, doc, code), 0) == gen_before + 1
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      Base.invokelatest(frame, w)
      @test haskey(e.nodes, lkey)
      @test e.nodes[lkey].of == "val=missing"
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Pending slow open! clears e.layout and EMPTY_VLINES guards prevent BoundsError" begin
  dir = mktempdir()
  big = joinpath(dir, "big.md")
  slow = joinpath(dir, "slow_pending.md")
  write(big, join(["# Heading"; ["Line $i of big doc" for i in 1:40]], "\n"))
  write(slow, "# Slow Target\n\nBody.\n")
  was_async = K.PAGE_ASYNC[]
  was_reader = K.PAGE_READER[]
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(big)
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      @test !isempty(e.layout)

      K.PAGE_READER[] = p -> (p == slow && sleep(0.15); K.load(p))
      K.open!(e, slow)
      @test K.page_pending(e)
      @test isempty(e.layout)
      @test isempty(e.shown)
      # Mouse/note hit-testing on pending editor must not throw BoundsError
      @test K.note_at(e, (100px, 100px)) === nothing

      # Empty Flow (est_flow) guards must not throw BoundsError
      ef = K.Flow(K.VLine[], 0px, 0px, 24px, 0px, K.Kind.blank, false)
      @test DragNumber.number_in(ef, collect("hello"), 10px, 5px) === nothing

      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      @test !K.page_pending(e)
      @test !isempty(e.layout)
    finally
      close(w)
    end
  finally
    K.PAGE_READER[] = was_reader
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Typing in 150-line already-loaded doc completes in 1 frame under PAGE_ASYNC" begin
  dir = mktempdir()
  doc = joinpath(dir, "mid150.md")
  write(doc, join(["# Doc 150"; ["Paragraph line $i with some prose words." for i in 1:149]], "\n"))
  was_async = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(doc)
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      @test !K.page_loading(e)

      # Type a character on line 2 and render a single frame
      e.buf.caret = e.buf.anchor = (2, 0)
      K.edit!(e.buf, (2, 0), (2, 0), "X")
      Base.invokelatest(frame, w)
      @test !K.page_loading(e)
      @test !K.page_load_state(e).layout_incomplete
      @test startswith(e.buf.lines[2], "X")
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Tab close (evict_closed!) cleans async keys and dead CalcSlots" begin
  dir = mktempdir()
  keep = joinpath(dir, "keep.md")
  target = joinpath(dir, "target.md")
  tab2 = joinpath(dir, "tab2.md")
  pic = make_test_png(joinpath(dir, "evict_pic.png"), 120, 80, 7)
  write(keep, "# Keep\n")
  write(target, "# Target\n\nIncluded content.\n")
  write(tab2, """
    # Tab Two

    ![Pic](evict_pic.png)

    ![[target]]

    ```ui
    Text("TAB2_UI")
    ```

    ```find
    todo
    ```

    ```gallery
    .
    ```
    """)
  was_async = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(keep)
    w = Window(e, size=(900px, 600px))
    try
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      K.open!(e, tab2)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)

      # Confirm async keys and CalcSlots were created for tab2
      @test any(k -> k isa Tuple && length(k) >= 2 && k[1] === :live_async && k[2] == tab2, keys(e.nodes))
      @test any(k -> k isa Tuple && length(k) >= 2 && k[1] === :transclude_async && k[2] == tab2, keys(e.nodes))
      @test any(k -> k isa Tuple && k[1] === :find_async, keys(e.nodes))
      @test any(k -> k isa Tuple && k[1] === :gallery_async, keys(e.nodes))
      slots_before = length(get(e.nodes, :calc_slots, K.CalcSlot[]))
      @test slots_before >= 4

      # Close tab2 (which switches back to keep and runs evict_closed!(e, tab2))
      K.close_file!(e)
      @test e.buf.path == keep

      for tag in (:live_async, :live_loading, :live_gen, :pic_loading, :transclude_async)
        @test !any(k -> k isa Tuple && length(k) >= 2 && k[1] === tag && k[2] == tab2, keys(e.nodes))
      end
      @test !any(k -> k isa Tuple && k[1] === :find_async, keys(e.nodes))
      @test !any(k -> k isa Tuple && k[1] === :gallery_async, keys(e.nodes))
      slots_after = length(get(e.nodes, :calc_slots, K.CalcSlot[]))
      @test slots_after < slots_before
    finally
      close(w)
    end
  finally
    K.PAGE_ASYNC[] = was_async
    forget_image!(pic)
    rm(dir; recursive=true, force=true)
  end
end

@def mutable struct HighBitDynBlock <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
end

K.reread!(v::HighBitDynBlock, lines) = (v.lines = String.(lines); v)
describe(v::HighBitDynBlock) = Box(width(grow=K.grow), height(24px))

const HIGH_BIT_DYN_VER = first(u for u in UInt(1):UInt(1000) if hash(("highbit_dyn", 1, u), UInt(0)) > UInt(typemax(Int)))
K.block_names_version(::Type{HighBitDynBlock}, e, n::Int) = HIGH_BIT_DYN_VER

@testset "ProgressiveLayout accepts high-bit UInt block_names_ver" begin
  dir = mktempdir()
  path = joinpath(dir, "highbit.md")
  write(path, join(vcat(
    ["# High-bit dyn_stamp", "", "```highbit_dyn", "x = 1", "```", ""],
    ["Paragraph line $i." for i in 1:90]
  ), "\n"))
  was_async = K.PAGE_ASYNC[]
  K.BLOCKS["highbit_dyn"] = HighBitDynBlock
  try
    K.PAGE_ASYNC[] = true
    e = K.build_editor(path)
    w = Window(e, size=(900px, 600px))
    try
      @test K.block_names_ver(e) > UInt(typemax(Int))
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=5.0)
      @test !K.page_load_state(e).layout_incomplete
    finally
      close(w)
    end
  finally
    delete!(K.BLOCKS, "highbit_dyn")
    K.PAGE_ASYNC[] = was_async
    rm(dir; recursive=true, force=true)
  end
end

@testset "Progressive layout: pane resize keeps heights, viewport, and scroll stable" begin
  dir = mktempdir()
  warm = joinpath(dir, "warm.md")
  doc = joinpath(dir, "shapes.md")
  write(warm, "# Warmup\n\nShort.\n")
  io = IOBuffer()
  println(io, "# Shapes\n")
  for s in 1:8
    println(io, "## Section $s: Part $s\n")
    println(io, "```chart")
    println(io, "kind: bars")
    println(io, "")
    println(io, "Part | Force")
    println(io, "B1 | $(10 * s)")
    println(io, "B2 | $(15 * s)")
    println(io, "```\n")
    println(io, "Step 1: bend B1 to 90°, sheet as drawn, B1 side to the back gauge. The gauge finger touches the cut edge of the long flange, at X = 23.8 mm.\n")
    println(io, "| Step | Bend | Angle | Against the gauge finger | Back gauge |")
    println(io, "|------|------|-------|--------------------------|------------|")
    println(io, "| 1 | B1 | 90° | cut edge of the long flange | 23.8 mm |")
    println(io, "| 2 | B2 | 90° | cut edge of the opposite long flange | 23.8 mm |\n")
  end
  write(doc, String(take!(io)))

  was_async = K.PAGE_ASYNC[]
  was_budget = K.LAYOUT_BUDGET[]
  was_settings = K.SETTINGS_FILE[]
  was_cmd = K.SESSION_COMMAND[]
  was_card = K.PAGE_CARD_CHOSEN[]
  try
    K.SETTINGS_FILE[] = joinpath(dir, "settings")
    K.SESSION_COMMAND[] = Cmd(["/usr/bin/true"])
    K.PAGE_ASYNC[] = true
    e = K.build_editor(warm)
    w = Window(e, size=(1500px, 900px))
    try
      Base.invokelatest(frame, w)
      K.open!(e, doc)
      K.agent_mode!(e)
      Base.invokelatest(frame, w)
      @test K.agent_shows(e)
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=10.0)

      sec5_line = findfirst(l -> startswith(l, "## Section 5:"), e.buf.lines)
      sec5_item = K.item(e, sec5_line)
      e.scroll.offset = sec5_item.top
      Base.invokelatest(frame, w)
      screen_y0 = K.item(e, sec5_line).top - e.scroll.offset
      total_h0 = e.layout[end].top + e.layout[end].tall

      start_w = K.num(K.page_card_wide(e))
      for step in 1:6
        K.page_card!(e, px(start_w - step * 16))
        Base.invokelatest(frame, w)
        total_h = e.layout[end].top + e.layout[end].tall
        # Total height must never collapse to placeholder estimates
        @test K.num(total_h) >= K.num(total_h0) * 0.9
        # Visible items must all be realized immediately (no blank placeholder flash)
        vis_lo = e.scroll.offset - K.PAGE_TOP
        vis_hi = vis_lo + 900px
        vis = [it for it in e.layout if it.top + it.tall >= vis_lo && it.top <= vis_hi]
        @test !isempty(vis) && all(it -> !is_estimated(it), vis)
        # Anchored heading must stay at the same screen Y across every resize frame
        screen_y = K.item(e, sec5_line).top - e.scroll.offset
        @test abs(K.num(screen_y - screen_y0)) < 1.0
      end

      # Multi-frame seeded resize on a 2,000-line doc under a tight budget stays anchored and realizes visible items immediately
      long_doc = make_rich_2000_md(joinpath(dir, "resize_2000.md"))
      K.open!(e, long_doc)
      K.agent_mode!(e)
      K.LAYOUT_BUDGET[] = 0.012
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=15.0)
      mid_line = length(e.buf.lines) ÷ 2
      e.scroll.offset = K.item(e, mid_line).top
      Base.invokelatest(frame, w)
      mid_y0 = K.item(e, mid_line).top - e.scroll.offset
      mid_total0 = e.layout[end].top + e.layout[end].tall

      K.LAYOUT_BUDGET[] = 0.002
      cur_w = K.num(K.page_card_wide(e))
      for step in 1:4
        K.page_card!(e, px(cur_w - step * 20))
        Base.invokelatest(frame, w)
        total_h = e.layout[end].top + e.layout[end].tall
        @test K.num(total_h) >= K.num(mid_total0) * 0.9
        vis_lo = e.scroll.offset - K.PAGE_TOP
        vis_hi = vis_lo + 900px
        vis = [it for it in e.layout if it.top + it.tall >= vis_lo && it.top <= vis_hi]
        @test !isempty(vis) && all(it -> !is_estimated(it), vis)
        @test abs(K.num((K.item(e, mid_line).top - e.scroll.offset) - mid_y0)) < 1.0
      end
      K.LAYOUT_BUDGET[] = 0.012
      @test K.wait_page_load!(e, () -> Base.invokelatest(frame, w); timeout=15.0)
      @test abs(K.num((K.item(e, mid_line).top - e.scroll.offset) - mid_y0)) < 1.0
    finally
      close(w)
    end
  finally
    K.PAGE_CARD_CHOSEN[] = was_card
    K.PAGE_ASYNC[] = was_async
    K.LAYOUT_BUDGET[] = was_budget
    K.SETTINGS_FILE[] = was_settings
    K.SESSION_COMMAND[] = was_cmd
    rm(dir; recursive=true, force=true)
  end
end
