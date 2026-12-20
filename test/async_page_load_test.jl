# Unit tests for core async page loading infrastructure (page/page_async.jl).
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/async_page_load_test.jl`.

@use Test: @test, @testset
@use "../main" => K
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
