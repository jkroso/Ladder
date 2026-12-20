# Benchmark for first-open page latency (open!, frame 1, max single-frame time, and full settle).
# From the repository root, run with:
#   KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/benchmarks/page_open.jl
# Pass `--sync` to force synchronous mode (`PAGE_ASYNC[] = false`) or `--async` for `PAGE_ASYNC[] = true`.

@use "../../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px frame forget_image!
@use Skia
@use Printf: @printf

"Write a real `w × h` PNG with a deterministic pattern via Skia raster encoding."
function write_png(path, w::Int, h::Int, idx::Int)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, w, h))
  GC.@preserve info begin
    surface = Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    surface == C_NULL && error("Failed to create Skia raster surface")
    try
      canvas = Skia.sk_surface_get_canvas(surface)
      r = UInt32((idx * 47) % 256)
      g = UInt32((idx * 97 + 60) % 256)
      b = UInt32((idx * 151 + 120) % 256)
      Skia.sk_canvas_clear(canvas, UInt32(0xff000000) | (r << 16) | (g << 8) | b)
      img = Skia.sk_surface_make_image_snapshot(surface)
      try
        encoded = Skia.sk_encode_png(C_NULL, img, Int32(3))
        encoded == C_NULL && error("Failed to encode PNG")
        try
          bytes = copy(unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(encoded)), Skia.sk_data_get_size(encoded)))
          write(path, bytes)
        finally
          Skia.sk_data_unref(encoded)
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

"Generate a ~2,000-line rich Markdown document with headings, prose, code blocks, and 10 tables."
function write_rich_markdown(path)
  io = IOBuffer()
  println(io, "# Large Rich Document\n")
  for s in 1:10
    println(io, "## Section $s — Overview\n")
    for p in 1:12
      println(io, "Paragraph $s.$p with **bold text**, *italic emphasis*, `inline_code($s, $p)`, and a [reference link](https://example.com/$s/$p). This sentence wraps across multiple lines in the prose column so layout exercises real text measurement and line breaking.\n")
    end
    println(io, "```julia")
    println(io, "function compute_section_$s(xs)")
    println(io, "  acc = 0.0")
    println(io, "  for (i, x) in enumerate(xs)")
    println(io, "    acc += x * i + $s")
    println(io, "  end")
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
      println(io, "- [ ] Action item $s.$item: verify measurements and tolerances for assembly $s")
    end
    println(io)
  end
  # Pad up to at least 2,000 lines with additional headings & prose
  lines = split(String(take!(io)), '\n')
  n = length(lines)
  extra = IOBuffer()
  write(extra, join(lines, '\n'))
  k = 1
  while n < 2000
    println(extra, "\n### Appendix Note $k\n")
    println(extra, "Additional prose line $k with **formatting** and `code($k)` to reach two thousand lines of rich Markdown content.\n")
    println(extra, "- Bullet $k.a with details")
    println(extra, "- Bullet $k.b with more details")
    n += 7
    k += 1
  end
  write(path, String(take!(extra)))
  path
end

"Generate a Markdown document referencing 12 local PNG images."
function write_images_markdown(dir)
  io = IOBuffer()
  println(io, "# Image Gallery Document\n")
  for i in 1:12
    name = "img_$(lpad(i, 2, '0')).png"
    write_png(joinpath(dir, name), 640, 480, i)
    println(io, "## Figure $i\n")
    println(io, "![Figure $i]($name)\n")
    println(io, "Caption prose describing figure $i in the benchmark document.\n")
  end
  path = joinpath(dir, "images_12.md")
  write(path, String(take!(io)))
  path
end

function bench_open(label, path; warmup_path, async_mode::Bool)
  was_page = K.PAGE_ASYNC[]
  was_calc = K.CALC_ASYNC[]
  K.PAGE_ASYNC[] = async_mode
  K.CALC_ASYNC[] = async_mode
  e = K.build_editor(warmup_path)
  w = Window(e, size=(1200px, 800px))
  try
    # Warm up the window on the small starting document
    Base.invokelatest(frame, w)
    Base.invokelatest(frame, w)

    t_start = time()
    open_ms = (@elapsed K.open!(e, path)) * 1000
    frame1_ms = (@elapsed Base.invokelatest(frame, w)) * 1000
    max_frame_ms = frame1_ms
    nframes = 1

    settled = if K.page_loading(e) || K.calcs_run(e)
      K.wait_page_load!(e, () -> begin
        dt = (@elapsed Base.invokelatest(frame, w)) * 1000
        max_frame_ms = max(max_frame_ms, dt)
        nframes += 1
      end; timeout=15.0)
    else
      true
    end
    settle_ms = (time() - t_start) * 1000

    @printf("%-24s | open: %7.2f ms | frame1: %7.2f ms | max_frame: %7.2f ms | settle: %7.2f ms (%2d frames%s)\n",
            label, open_ms, frame1_ms, max_frame_ms, settle_ms, nframes, settled ? "" : ", TIMEOUT")
    flush(stdout)
  finally
    close(w)
    K.PAGE_ASYNC[] = was_page
    K.CALC_ASYNC[] = was_calc
  end
end

function run_benchmark()
  mode_arg = isempty(ARGS) ? "--async" : ARGS[1]
  modes = mode_arg == "--both" ? [("sync", false), ("async", true)] :
          mode_arg == "--sync" ? [("sync", false)] : [("async", true)]

  dir = mktempdir()
  was_settings = K.SETTINGS_FILE[]
  was_place = K.PLACE_FILE[]
  was_sleep = K.SLEEP_FOLDER[]
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  K.SLEEP_FOLDER[] = joinpath(dir, "sleep")

  try
    warmup_path = joinpath(dir, "warmup.md")
    write(warmup_path, "# Warmup\n\nShort warmup paragraph.\n")
    rich_path = write_rich_markdown(joinpath(dir, "rich_2000.md"))
    images_dir = mktempdir(dir)
    images_path = write_images_markdown(images_dir)

    repo = normpath(joinpath(@__DIR__, "..", ".."))
    cases = [
      ("rich_2000.md", rich_path),
      ("images_12.md", images_path),
      ("pages/components.md", joinpath(repo, "pages", "components.md")),
      ("pages/schedule.md", joinpath(repo, "pages", "schedule.md")),
      ("pages/drawing-demo.md", joinpath(repo, "pages", "drawing-demo.md")),
    ]

    # One throwaway JIT warmup pass on a tiny window before measuring
    e0 = K.build_editor(warmup_path)
    w0 = Window(e0, size=(1200px, 800px))
    try
      Base.invokelatest(frame, w0)
      K.open!(e0, warmup_path)
      Base.invokelatest(frame, w0)
    finally
      close(w0)
    end

    for (mode_name, async_mode) in modes
      println("\n=== page_open benchmark (PAGE_ASYNC=$async_mode, threads=$(Threads.nthreads(:default))) ===")
      for (label, path) in cases
        # Clear image cache for generated PNGs between runs
        if label == "images_12.md"
          for i in 1:12
            p = joinpath(images_dir, "img_$(lpad(i, 2, '0')).png")
            try forget_image!(p) catch end
          end
        end
        bench_open(label, path; warmup_path, async_mode)
      end
    end
  finally
    K.SETTINGS_FILE[] = was_settings
    K.PLACE_FILE[] = was_place
    K.SLEEP_FOLDER[] = was_sleep
    rm(dir; recursive=true, force=true)
  end
end

run_benchmark()
