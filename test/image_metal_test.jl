# Metal GPU vs CPU parity, GPU-resident preview, multi-format encoding, and
# multithreaded concurrency tests for Ladder's image editor compositor.
# Run with: `METAL_DEVICE_WRAPPER_TYPE=1 KIP_FROZEN=1 julia -O0 --threads=4 --project=. test/image_metal_test.jl`

@use Test: @test, @testset, @test_throws
@use Statistics: mean, quantile
@use Skia
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "../image/doc" => Docs
@use "../image/io" => ImageIO
@use "../files/whole_file" write_beside
@use "../image/filters" => Filters
@use "../image/render" => Render
@use "../image/view" => ImageViews

const TMP = mktempdir()

function channel_diff_stats(a::Vector{UInt8}, b::Vector{UInt8})
  @assert length(a) == length(b)
  diffs = abs.(Int.(a) .- Int.(b))
  (mean=mean(diffs), p99=quantile(diffs, 0.99), max=maximum(diffs))
end

function build_layered_test_art(src_png::String)
  art = Docs.default_art(320, 240; bg="#0f172a")
  push!(art.layers, Docs.Layer(id="backdrop", kind=:fill,
                               fill_spec="linear 135deg #1e293b #334155"))
  push!(art.layers, Docs.Layer(id="photo", kind=:image, src=src_png,
                               pos=(20.0, 20.0), size=(280.0, 200.0),
                               radius=14.0,
                               shadow=Docs.DropShadow(0.0, 6.0, 14.0, "#00000066")))
  # Color matrix + sharpen + vignette + non-linear tone pass (highlights/shadows/vibrance)
  push!(art.layers, Docs.Layer(id="tone", kind=:adjust, opacity=0.85,
                               adjust=Docs.Adjustments(
                                 exposure=0.15, contrast=1.08,
                                 highlights=-0.18, shadows=0.22,
                                 saturation=1.1, vibrance=0.25,
                                 warmth=0.1, sharpen=0.4, vignette=0.25,
                               )))
  # Masked Gaussian blur (100% GPU path)
  push!(art.layers, Docs.Layer(id="blur-box", kind=:effect,
                               effect_kind="blur", effect_amount=14.0,
                               mask=Docs.Mask(kind=:rect, rect=(30.0, 30.0, 110.0, 70.0), radius=8.0)))
  # Masked pixelate (hybrid readback path)
  push!(art.layers, Docs.Layer(id="pix-oval", kind=:effect,
                               effect_kind="pixelate", effect_amount=8.0,
                               mask=Docs.Mask(kind=:oval, rect=(180.0, 40.0, 90.0, 65.0))))
  # Vector polygon mask + blend mode + drop shadow
  push!(art.layers, Docs.Layer(id="poly-shape", kind=:shape, shape_kind="rect",
                               pos=(40.0, 120.0), size=(120.0, 80.0),
                               fill_color="#f97316cc", stroke_color="#ffffff", stroke_width=3.0,
                               blend="multiply", opacity=0.8,
                               shadow=Docs.DropShadow(2.0, 4.0, 8.0, "#00000055"),
                               mask=Docs.Mask(kind=:path, points=[(40.0, 120.0), (160.0, 120.0), (140.0, 200.0), (55.0, 195.0)])))
  push!(art.layers, Docs.Layer(id="arrow1", kind=:shape, shape_kind="arrow",
                               p1=(60.0, 180.0), p2=(180.0, 110.0),
                               stroke_color="#22c55e", stroke_width=4.0))
  push!(art.layers, Docs.Layer(id="step1", kind=:badge, badge="1",
                               pos=(250.0, 175.0), bg="#ef4444", color="#ffffff", badge_size=30.0))
  push!(art.layers, Docs.Layer(id="brush", kind=:stroke,
                               points=[(20.0, 210.0), (90.0, 195.0), (170.0, 220.0)],
                               stroke_color="#38bdf8", stroke_width=6.0, softness=0.4))
  art
end

if Sys.isapple() && MiniFBSkia.metal_available()
  # Create a high-contrast patterned source image
  src_art = Docs.default_art(240, 180; bg="#2563eb")
  push!(src_art.layers, Docs.Layer(id="r1", kind=:shape, shape_kind="rect",
                                   pos=(0.0, 0.0), size=(120.0, 90.0),
                                   fill_color="#ef4444", stroke_color=""))
  push!(src_art.layers, Docs.Layer(id="r2", kind=:shape, shape_kind="rect",
                                   pos=(120.0, 90.0), size=(120.0, 90.0),
                                   fill_color="#22c55e", stroke_color=""))
  push!(src_art.layers, Docs.Layer(id="c1", kind=:shape, shape_kind="oval",
                                   pos=(70.0, 40.0), size=(100.0, 100.0),
                                   fill_color="#facc15", stroke_color="#111827", stroke_width=4.0))
  src_png = joinpath(TMP, "pattern.png")
  Render.export_art(src_art, src_png; backend=:cpu)

  @testset "Metal vs CPU compositor parity (filters, blur, tone pass, masks, shadows)" begin
    art = build_layered_test_art(src_png)

    rgba_cpu, wc, hc = Render.render_art_rgba(art; backend=:cpu)
    rgba_mtl, wm, hm = Render.render_art_rgba(art; backend=:metal)
    @test (wm, hm) == (wc, hc) == (320, 240)
    st = channel_diff_stats(rgba_mtl, rgba_cpu)
    @test st.mean < 1.5
    @test st.p99 <= 8.0

    # Two-pass crop + rotate + flip + max_side downscale parity (GPU-to-GPU)
    art_xform = deepcopy(art)
    art_xform.crop = (20.0, 15.0, 260.0, 190.0)
    art_xform.rotate = 12.5
    art_xform.flip_h = true
    x_cpu, xwc, xhc = Render.render_art_rgba(art_xform; max_side=200, backend=:cpu)
    x_mtl, xwm, xhm = Render.render_art_rgba(art_xform; max_side=200, backend=:metal)
    @test (xwm, xhm) == (xwc, xhc)
    @test max(xwm, xhm) == 200
    xst = channel_diff_stats(x_mtl, x_cpu)
    @test xst.mean < 2.0
    @test xst.p99 <= 10.0

    # Pure GPU blur + sharpen + vignette (no CPU tone-pass readback)
    pure_gpu_art = Docs.default_art(240, 180; bg="#0f172a")
    push!(pure_gpu_art.layers, Docs.Layer(id="img", kind=:image, src=src_png,
                                          pos=(0.0, 0.0), size=(240.0, 180.0)))
    push!(pure_gpu_art.layers, Docs.Layer(id="blur", kind=:effect, effect_kind="blur", effect_amount=12.0))
    push!(pure_gpu_art.layers, Docs.Layer(id="adj", kind=:adjust,
                                          adjust=Docs.Adjustments(exposure=0.1, contrast=1.1, sharpen=0.5, vignette=0.3)))
    pg_cpu, _, _ = Render.render_art_rgba(pure_gpu_art; backend=:cpu)
    pg_mtl, _, _ = Render.render_art_rgba(pure_gpu_art; backend=:metal)
    pgst = channel_diff_stats(pg_mtl, pg_cpu)
    @test pgst.mean < 1.5
    @test pgst.p99 <= 6.0
  end

  @testset "portable raster SkImage vs Metal GPU-resident SkImage & downscale_rgba" begin
    art = build_layered_test_art(src_png)

    # Default keep_gpu=false returns a portable raster SkImage that works on CPU canvas & encoders
    portable = Render.render_art_to_skimage(art; backend=:metal, keep_gpu=false)
    @test portable != C_NULL
    try
      rgba_p, wp, hp = ImageIO.read_rgba_bytes(portable)
      @test (wp, hp) == (320, 240)
      px_p = ImageIO.read_rgba_pixel(portable, 160, 120)
      @test px_p !== nothing
      png_p = ImageIO.encode_skimage(portable, "png")
      @test !isempty(png_p)

      # Can draw onto a CPU raster SkCanvas
      cpu_surf = Render._make_raster_surface(320, 240)
      try
        cc = Skia.sk_surface_get_canvas(cpu_surf)
        Skia.sk_canvas_clear(cc, UInt32(0))
        paint = Skia.sk_paint_new()
        try
          Render._draw_img_rect!(cc, portable, Render._skrect(0, 0, 320, 240), paint)
        finally
          Skia.sk_paint_delete(paint)
        end
        drawn_rgba, _, _ = Render._read_surface_rgba(cpu_surf, nothing, 320, 240)
        @test channel_diff_stats(drawn_rgba, rgba_p).max <= 2
      finally
        Skia.sk_surface_unref(cpu_surf)
      end

      # downscale_rgba Metal vs CPU parity on portable SkImage
      ds_cpu, dwc, dhc = Render.downscale_rgba(portable, 128; backend=:cpu)
      ds_mtl, dwm, dhm = Render.downscale_rgba(portable, 128; backend=:metal)
      @test (dwm, dhm) == (dwc, dhc)
      @test channel_diff_stats(ds_mtl, ds_cpu).mean < 2.0
    finally
      Skia.sk_image_unref(portable)
    end

    # keep_gpu=true with use_window_ctx=false is rejected
    @test_throws ArgumentError Render.render_art_to_skimage(art; backend=:metal, keep_gpu=true, use_window_ctx=false)
    @test_throws ArgumentError Render.render_art_to_skimage_with_flag(art; backend=:metal, keep_gpu=true, use_window_ctx=false)

    # render_art_to_skimage_with_flag accurately reports CPU fallback vs GPU residency
    cpu_f, is_gpu_cpu = Render.render_art_to_skimage_with_flag(art; backend=:cpu, keep_gpu=true)
    try
      @test cpu_f != C_NULL && !is_gpu_cpu
    finally
      Skia.sk_image_unref(cpu_f)
    end

    # keep_gpu=true returns a Metal GPU-resident SkImage on window_context
    gpu_img, is_gpu_mtl = Render.render_art_to_skimage_with_flag(art; backend=:metal, keep_gpu=true)
    @test gpu_img != C_NULL && is_gpu_mtl
    try
      @test Int(Skia.sk_image_get_width(gpu_img)) == 320
      @test Int(Skia.sk_image_get_height(gpu_img)) == 240

      # GPU-to-GPU readback, single-pixel read, and GPU-to-GPU downscale
      rgba_g, wg, hg = Render.read_skimage_rgba(gpu_img; use_window_ctx=true)
      rgba_ref, _, _ = Render.render_art_rgba(art; backend=:metal)
      @test (wg, hg) == (320, 240)
      @test channel_diff_stats(rgba_g, rgba_ref).max <= 1

      px_g = Render.read_skimage_pixel(gpu_img, 160, 120; use_window_ctx=true)
      @test px_g !== nothing
      idx = (120 * 320 + 160) * 4 + 1
      @test px_g == (rgba_g[idx], rgba_g[idx+1], rgba_g[idx+2], rgba_g[idx+3])

      # Downscale both smaller than image and larger than image (no-scale path)
      ds_g, dwg, dhg = Render.downscale_rgba(gpu_img, 128; use_window_ctx=true)
      cpu_img = Render.render_art_to_skimage(art; backend=:cpu)
      ds_c, dwc, dhc = try
        Render.downscale_rgba(cpu_img, 128; backend=:cpu)
      finally
        Skia.sk_image_unref(cpu_img)
      end
      @test (dwg, dhg) == (dwc, dhc)
      @test channel_diff_stats(ds_g, ds_c).mean < 2.5

      nos_g, nwg, nhg = Render.downscale_rgba(gpu_img, 512; use_window_ctx=true)
      @test (nwg, nhg) == (320, 240)
      @test channel_diff_stats(nos_g, rgba_g).max == 0
    finally
      Skia.sk_image_unref(gpu_img)
    end
  end

  @testset "Metal direct multi-format encoding (png, jpg, webp, heic, tiff, bmp)" begin
    art = build_layered_test_art(src_png)
    for fmt in ("png", "jpg", "webp", "heic", "tiff", "bmp")
      bytes = Render.encode_art_bytes(art; format=fmt, quality=88, backend=:metal)
      @test !isempty(bytes)
      out_path = joinpath(TMP, "mtl_out.$(fmt)")
      write_beside(out_path, bytes)
      pr = ImageIO.probe_image(out_path)
      @test pr == (320, 240, fmt)
    end
  end

  @testset "concurrent background Metal renders and exports" begin
    art = build_layered_test_art(src_png)
    ref_rgba, _, _ = Render.render_art_rgba(art; backend=:metal)
    tasks = map(1:6) do i
      Threads.@spawn begin
        a = deepcopy(art)
        if iseven(i)
          rgba, w, h = Render.render_art_rgba(a; backend=:metal)
          (w, h) == (320, 240) && channel_diff_stats(rgba, ref_rgba).max <= 1
        else
          png = Render.encode_art_bytes(a; format="png", backend=:metal)
          !isempty(png)
        end
      end
    end
    @test all(fetch, tasks)
  end

  @testset "ImageView GPU preview cache, eyedropper/histogram/rgba reuse, and GPU<->CPU mode switch" begin
    v = ImageViews.ImageView(path=src_png)
    try
      # Simulate live Metal window draw populating GPU-resident preview
      gpu_prev = ImageViews._ensure_preview!(v; before=false, gpu=true)
      @test gpu_prev != C_NULL
      @test ImageViews._preview_is_gpu(v)

      # Non-draw callers (eyedropper, histogram, rgba cache) reuse GPU preview without thrashing
      same_prev = ImageViews._ensure_preview!(v; before=false)
      @test same_prev == gpu_prev
      @test ImageViews._preview_is_gpu(v)

      rgba_v, wv, hv = ImageViews._ensure_rgba_cache!(v)
      @test (wv, hv) == (240, 180) && length(rgba_v) == 4 * 240 * 180
      @test v.preview_img == gpu_prev  # still GPU-resident

      hist = ImageViews._ensure_histogram!(v)
      @test hist !== nothing && hist.pixels > 0
      @test v.preview_img == gpu_prev  # still GPU-resident

      # Truly GPU-backed: bare sk_encode_png(C_NULL, ...) returns empty, while GPU pixel read succeeds
      @test isempty(ImageIO.encode_skimage(v.preview_img, "png"))
      px = Render.read_skimage_pixel(v.preview_img, 10, 10; use_window_ctx=ImageViews._preview_is_gpu(v))
      @test px == (0xef, 0x44, 0x44, 0xff)

      # Switching to CPU canvas invalidates cache key and produces a portable raster SkImage
      cpu_prev = ImageViews._ensure_preview!(v; before=false, gpu=false)
      @test cpu_prev != C_NULL
      @test !ImageViews._preview_is_gpu(v)
      @test !v.preview_gpu
      @test !isempty(ImageIO.encode_skimage(cpu_prev, "png"))
      @test ImageIO.read_rgba_pixel(cpu_prev, 10, 10) == (0xef, 0x44, 0x44, 0xff)
    finally
      ImageViews.close!(v)
    end

    # GC finalizer retires GPU-backed SkImages to the main-thread queue instead of unreffing directly
    ImageViews._drain_retired_gpu_images!()
    v2 = ImageViews.ImageView(path=src_png)
    gpu_p = ImageViews._ensure_preview!(v2; before=false, gpu=true)
    gpu_b = ImageViews._ensure_preview!(v2; before=true, gpu=true)
    @test gpu_p != C_NULL && v2.preview_gpu
    @test gpu_b != C_NULL && v2.before_gpu
    ImageViews._finalize_cached_images!(v2)
    @test v2.preview_img == C_NULL && !v2.preview_gpu
    @test v2.before_img == C_NULL && !v2.before_gpu
    @test length(ImageViews._RETIRED_GPU_IMAGES) == 2
    @test ImageViews._drain_retired_gpu_images!() == 2
    @test isempty(ImageViews._RETIRED_GPU_IMAGES)
    @test ImageViews._drain_retired_gpu_images!() == 0
    ImageIO.clear!(v2.img_cache)
  end
else
  @testset "Metal unavailable fallback" begin
    @test !MiniFBSkia.metal_available()
  end
end
