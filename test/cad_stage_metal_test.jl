@use Test...
@use Skia
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "../cad/scene" => Scenes
@use "../cad/stage_metal" => M
@use "../cad/gl" => GLs

quad(x0, x1, y0, y1, z, nx, ny, nz, face) = Float32[
  x0, y0, z, nx, ny, nz, face,  x1, y0, z, nx, ny, nz, face,  x1, y1, z, nx, ny, nz, face,
  x0, y0, z, nx, ny, nz, face,  x1, y1, z, nx, ny, nz, face,  x0, y1, z, nx, ny, nz, face,
]

vquad(x, y0, y1, z0, z1, nx, ny, nz, face) = Float32[
  x, y0, z0, nx, ny, nz, face,  x, y1, z0, nx, ny, nz, face,  x, y1, z1, nx, ny, nz, face,
  x, y0, z0, nx, ny, nz, face,  x, y1, z1, nx, ny, nz, face,  x, y0, z1, nx, ny, nz, face,
]

# Closed axis-aligned box with 6 distinct face IDs (1..6)
box_tris(x0, x1, y0, y1, z0, z1) = vcat(
  # face 1: +z (top)
  quad(x0, x1, y0, y1, z1, 0, 0, 1, 1),
  # face 2: -z (bottom)
  Float32[x0, y0, z0, 0, 0, -1, 2,  x1, y1, z0, 0, 0, -1, 2,  x1, y0, z0, 0, 0, -1, 2,
          x0, y0, z0, 0, 0, -1, 2,  x0, y1, z0, 0, 0, -1, 2,  x1, y1, z0, 0, 0, -1, 2],
  # face 3: +x
  vquad(x1, y0, y1, z0, z1, 1, 0, 0, 3),
  # face 4: -x
  vquad(x0, y0, y1, z0, z1, -1, 0, 0, 4),
  # face 5: +y
  Float32[x0, y1, z0, 0, 1, 0, 5,  x1, y1, z0, 0, 1, 0, 5,  x1, y1, z1, 0, 1, 0, 5,
          x0, y1, z0, 0, 1, 0, 5,  x1, y1, z1, 0, 1, 0, 5,  x0, y1, z1, 0, 1, 0, 5],
  # face 6: -y
  Float32[x0, y0, z0, 0, -1, 0, 6,  x1, y0, z1, 0, -1, 0, 6,  x1, y0, z0, 0, -1, 0, 6,
          x0, y0, z0, 0, -1, 0, 6,  x0, y0, z1, 0, -1, 0, 6,  x1, y0, z1, 0, -1, 0, 6],
)

px_at(px, w, x, y) = begin
  idx = 4 * ((y - 1) * w + (x - 1))
  (Int(px[idx+1]), Int(px[idx+2]), Int(px[idx+3]), Int(px[idx+4]))
end

@testset "Metal Stage: Solid lighting, painted, lit, bare, through, Sheet, orientation" begin
  s = M.Stage()
  @test s !== nothing
  try
    w, h = 128, 128
    bg = (0.1f0, 0.2f0, 0.3f0)
    # Looking straight down -Z onto the XY plane: +X is right, +Y is top (row 1)
    eye = Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 40.0, 0.0)

    # Top half (y in [2, 14]) is face 1 (red), bottom half (y in [-14, -2]) is face 2 (painted blue)
    two_faces = vcat(
      quad(-10, 10, 2, 14, 0, 0, 0, 1, 1),
      quad(-10, 10, -14, -2, 0, 0, 0, 1, 2),
    )
    solid = M.Solid((:solid, :tf), two_faces, (0.9f0, 0.1f0, 0.1f0, 1f0);
                    painted=[2 => (0.1f0, 0.2f0, 0.9f0, 1f0)])
    px = M.picture!(s, w, h, eye, Any[solid], bg; read=true)
    # Top row sample (y = 32, near world y = +10) should be red; bottom sample (y = 96, near world y = -10) should be blue
    top_rgb = px_at(px, w, 64, 32)
    bot_rgb = px_at(px, w, 64, 96)
    mid_rgb = px_at(px, w, 64, 64)
    @test top_rgb[1] > 150 && top_rgb[3] < 50
    @test bot_rgb[3] > 150 && bot_rgb[1] < 50
    @test abs(mid_rgb[1] - 26) <= 2 && abs(mid_rgb[2] - 51) <= 2 && abs(mid_rgb[3] - 77) <= 2

    # `lit` blends over face 1 (green tint at 50% alpha)
    solid_lit = M.Solid((:solid, :tf), two_faces, (0.9f0, 0.1f0, 0.1f0, 1f0);
                        lit=[1 => (0.0f0, 1.0f0, 0.0f0, 0.5f0)])
    px_lit = M.picture!(s, w, h, eye, Any[solid_lit], bg; read=true)
    lit_top = px_at(px_lit, w, 64, 32)
    @test lit_top[2] > 100 && lit_top[1] > 70

    # `bare=true` draws ONLY `lit` faces (face 2 stays background!)
    solid_bare = M.Solid((:solid, :tf), two_faces, (0.9f0, 0.1f0, 0.1f0, 1f0);
                         lit=[1 => (0.0f0, 1.0f0, 0.0f0, 0.8f0)], bare=true)
    px_bare = M.picture!(s, w, h, eye, Any[solid_bare], bg; read=true)
    bare_top = px_at(px_bare, w, 64, 32)
    bare_bot = px_at(px_bare, w, 64, 96)
    @test bare_top[2] > 150
    @test abs(bare_bot[1] - 26) <= 2 && abs(bare_bot[2] - 51) <= 2 && abs(bare_bot[3] - 77) <= 2

    # `through=true` translucency shows opaque red plate behind green translucent plate
    back_plate = M.Solid((:solid, :back), quad(-10, 10, -10, 10, -2, 0, 0, 1, 1), (0.9f0, 0.1f0, 0.1f0, 1f0))
    front_glass = M.Solid((:solid, :glass), quad(-10, 10, -10, 10, 2, 0, 0, 1, 1), (0.1f0, 0.9f0, 0.1f0, 0.5f0); through=true)
    px_tr = M.picture!(s, w, h, eye, Any[back_plate, front_glass], bg; read=true)
    c_tr = px_at(px_tr, w, 64, 64)
    @test c_tr[1] > 70 && c_tr[2] > 70

    # `Sheet` is flat unlit colour and occluded by opaque solids in front
    sheet_data = Float32[-15, -15, -1,  15, -15, -1,  15, 15, -1,
                         -15, -15, -1,  15, 15, -1,  -15, 15, -1]
    sheet = M.Sheet((:sheet, :s1), sheet_data, (0.0f0, 1.0f0, 0.0f0, 1.0f0))
    front_opaque = M.Solid((:solid, :fop), quad(-5, 5, -5, 5, 1, 0, 0, 1, 1), (0.9f0, 0.1f0, 0.1f0, 1f0))
    px_sh = M.picture!(s, w, h, eye, Any[front_opaque, sheet], bg; read=true)
    # Center is occluded by front_opaque (red)
    c_mid = px_at(px_sh, w, 64, 64)
    @test c_mid[1] > 150 && c_mid[2] < 50
    # Outside front_opaque (e.g. x=32, y=64 -> world x=-10) shows flat unlit green (0, 255, 0)
    c_out = px_at(px_sh, w, 32, 64)
    @test c_out[1] == 0 && c_out[2] == 255 && c_out[3] == 0

    # Perspective orientation check (+Y is top row, +X is right)
    eye_p = Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 60.0, 35.0)
    px_p = M.picture!(s, w, h, eye_p, Any[solid], bg; read=true)
    @test px_at(px_p, w, 64, 32)[1] > 150
    @test px_at(px_p, w, 64, 96)[3] > 150
  finally
    M.drop!(s)
  end
end

@testset "Metal Stage: thin 2 mm sheet hides ribs and inner edges at grazing angles" begin
  s = M.Stage()
  @test s !== nothing
  try
    plate_tris = vcat(
      quad(-5000, 5000, -2000, 2000, 0, 0, 0, 1, 1),
      quad(-5000, 5000, -2000, 2000, -2, 0, 0, -1, 2),
    )
    rib_tris = vcat(
      quad(-50, 50, -2000, 2000, -2, 0, 0, 1, 1),
      vquad(-50, -2000, 2000, -300, -2, -1, 0, 0, 2),
      vquad(50, -2000, 2000, -300, -2, 1, 0, 0, 3),
      vquad(-400, -2000, 2000, -300, -2, 1, 0, 0, 4),
    )
    rib_edges = Float32[
      -50, -1800, -2, -50, 1800, -2,
       50, -1800, -2,  50, 1800, -2,
     -400, -1800, -2, -400, 1800, -2,
    ]
    rib_faces = Float32[1, 2, 1, 3, 4, 4]
    plate_inner_edge = Float32[-1000, -1800, -2, -1000, 1800, -2]
    plate_inner_faces = Float32[2, 3]
    plate_front_edge = Float32[1500, -1800, 0, 1500, 1800, 0]
    plate_front_faces = Float32[1, 4]

    plate_solid = M.Solid((:solid, :plate), plate_tris, (0.9f0, 0.2f0, 0.2f0, 1f0))
    rib_solid = M.Solid((:solid, :rib), rib_tris, (0.5f0, 0.5f0, 0.5f0, 1f0))
    black = (0.02f0, 0.02f0, 0.02f0, 1f0)
    green = (0.05f0, 0.95f0, 0.05f0, 1f0)
    things = Any[
      plate_solid,
      rib_solid,
      M.Lines((:edges, :rib), rib_edges, black, 3f0; owner=(:solid, :rib), faces=rib_faces),
      M.Lines((:edges, :plate_inner), plate_inner_edge, black, 3f0; owner=(:solid, :plate), faces=plate_inner_faces),
      M.Lines((:edges, :plate_front), plate_front_edge, green, 3f0; owner=(:solid, :plate), faces=plate_front_faces),
    ]

    w, h = 256, 256
    for wide in (35.0, 0.0)
      eye = Scenes.Eye((0.0, 0.0, 0.0), 0.0, 30.0, wide > 0 ? 25000.0 : 12000.0, wide)
      px = M.picture!(s, w, h, eye, things, (0.2f0, 0.4f0, 0.9f0); reach=15000.0, read=true)
      black_on_plate = 0
      green_on_plate = 0
      red_on_plate = 0
      for y in 1:h, x in 1:w
        idx = 4 * ((y - 1) * w + (x - 1))
        r, g, b = px[idx+1], px[idx+2], px[idx+3]
        if r > 120 && g < 80 && b < 80
          red_on_plate += 1
        elseif g > 150 && r < 100
          green_on_plate += 1
        elseif r < 40 && g < 40 && b < 40
          black_on_plate += 1
        end
      end
      @test red_on_plate > 500
      @test black_on_plate == 0
      @test green_on_plate > 15
    end
  finally
    M.drop!(s)
  end
end

@testset "Metal Stage: Lines depth modes (:less, :greater, :none), polyline dashing, fade, cut" begin
  @test M.Lines(:a, Float32[0, 0, 0, 1, 0, 0], (1f0, 1f0, 1f0, 1f0), 1f0; hidden=true).depth == :less
  @test M.Lines(:b, Float32[0, 0, 0, 1, 0, 0], (1f0, 1f0, 1f0, 1f0), 1f0; hidden=false).depth == :none
  s = M.Stage()
  @test s !== nothing
  try
    plate = M.Solid((:solid, :front), quad(-20, 20, -20, 20, 0, 0, 0, 1, 1), (0.85f0, 0.2f0, 0.2f0, 1f0))
    poly = Float32[]
    for i in 0:39
      append!(poly, (-10f0 + 0.5f0 * i, 0f0, -5f0, -10f0 + 0.5f0 * (i + 1), 0f0, -5f0))
    end
    poly_faces = fill(2f0, 80)
    eye = Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 40.0, 0.0)
    w, h = 200, 200
    count_green(px) = count(1:w) do x
      idx = 4 * ((h ÷ 2) * w + (x - 1))
      px[idx+2] > 170 && px[idx+1] < 100
    end
    green = (0.05f0, 0.95f0, 0.05f0, 1f0)
    # depth=:less hides the occluded polyline completely
    px_less = M.picture!(s, w, h, eye, Any[plate, M.Lines(:poly, poly, green, 3f0; depth=:less, owner=(:solid, :front), faces=poly_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
    @test count_green(px_less) == 0
    # depth=:none draws the full solid polyline unoccluded
    px_none = M.picture!(s, w, h, eye, Any[plate, M.Lines(:poly, poly, green, 3f0; depth=:none, owner=(:solid, :front), faces=poly_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
    n_solid = count_green(px_none)
    @test n_solid > 80
    # depth=:greater with dash draws the occluded polyline dashed continuously across its 40 tiny segments
    px_dash = M.picture!(s, w, h, eye, Any[plate, M.Lines(:poly, poly, green, 3f0; depth=:greater, dash=(6f0, 6f0), owner=(:solid, :front), faces=poly_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
    n_dash = count_green(px_dash)
    @test 0.30 * n_solid < n_dash < 0.70 * n_solid
    # A front visible edge on face 1 is drawn by :less and NOT double-drawn by :greater
    front_edge = Float32[-10, 5, 0, 10, 5, 0]
    front_faces = Float32[1, 3]
    px_front_less = M.picture!(s, w, h, eye, Any[plate, M.Lines(:fedge, front_edge, green, 3f0; depth=:less, owner=(:solid, :front), faces=front_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
    n_front_less = count(1:w) do x
      idx = 4 * ((h ÷ 2 - 25) * w + (x - 1))
      px_front_less[idx+2] > 170 && px_front_less[idx+1] < 100
    end
    @test n_front_less > 80
    px_front_greater = M.picture!(s, w, h, eye, Any[plate, M.Lines(:fedge, front_edge, green, 3f0; depth=:greater, dash=(6f0, 6f0), owner=(:solid, :front), faces=front_faces)], (0.1f0, 0.1f0, 0.1f0); read=true)
    n_front_greater = count(1:w) do x
      idx = 4 * ((h ÷ 2 - 25) * w + (x - 1))
      px_front_greater[idx+2] > 170 && px_front_greater[idx+1] < 100
    end
    @test n_front_greater == 0

    # Fade: line from x=-15 to x=15 fades out between distance 5 and 10 from origin
    fade_line = M.Lines(:fade, Float32[-15, 0, 0, 15, 0, 0], green, 4f0; depth=:none, fade=(0f0, 0f0, 0f0, 5f0, 10f0))
    px_fade = M.picture!(s, w, h, eye, Any[fade_line], (0f0, 0f0, 0f0); read=true)
    @test px_at(px_fade, w, 100, 100)[2] > 200   # center (x=0): full green
    @test px_at(px_fade, w, 165, 100)[2] == 0    # far right (x=13 > 10): faded out

    # Cut on lines: cut removes x > 0
    cut_line = M.Lines(:cutline, Float32[-15, 0, 0, 15, 0, 0], green, 4f0; depth=:none, cut=true)
    px_cut = M.picture!(s, w, h, eye, Any[cut_line], (0f0, 0f0, 0f0); cut=((0.0, 0.0, 0.0), (1.0, 0.0, 0.0)), read=true)
    @test px_at(px_cut, w, 60, 100)[2] > 200     # left side (x < 0): kept
    @test px_at(px_cut, w, 140, 100)[2] == 0     # right side (x > 0): cut away
  finally
    M.drop!(s)
  end
end

@testset "Metal Stage: single-plane and two-plane section cuts and hatched caps" begin
  s = M.Stage()
  @test s !== nothing
  try
    w, h = 160, 160
    bg = (0.05f0, 0.05f0, 0.08f0)
    eye = Scenes.Eye((0.0, 0.0, 0.0), -90.0, 90.0, 40.0, 0.0)

    # Solid cube [-8, 8]^3, cut by z = 0 (normal +z removes z > 0)
    cube = M.Solid((:solid, :cube), box_tris(-8, 8, -8, 8, -8, 8), (0.8f0, 0.4f0, 0.2f0, 1f0))
    cut1 = ((0.0, 0.0, 0.0), (0.0, 0.0, 1.0))

    # Unhatched cap: interior of cube at z=0 should be flat 0.8 * colour = (0.64, 0.32, 0.16) ≈ (163, 82, 41)
    px_cap = M.picture!(s, w, h, eye, Any[cube], bg; cut=cut1, capped=cut1, hatch=0.0, read=true)
    c_in = px_at(px_cap, w, 80, 80)
    c_out = px_at(px_cap, w, 15, 15)
    @test abs(c_in[1] - 163) <= 2 && abs(c_in[2] - 82) <= 2 && abs(c_in[3] - 41) <= 2
    @test abs(c_out[1] - 13) <= 2 && abs(c_out[2] - 13) <= 2 && abs(c_out[3] - 20) <= 2

    # Hatched cap (hatch = 6 px): interior has both dark hatch pixels (~0.62 * 163 ≈ 101) and bright cap pixels (~163)
    px_hatch = M.picture!(s, w, h, eye, Any[cube], bg; cut=cut1, capped=cut1, hatch=6.0, read=true)
    dark, bright = 0, 0
    for y in 65:95, x in 65:95
      r = px_at(px_hatch, w, x, y)[1]
      if 90 <= r <= 115
        dark += 1
      elseif 155 <= r <= 170
        bright += 1
      end
    end
    @test dark > 50 && bright > 200

    # Two-plane cut with two separate cubes: cut1 removes z > 0 (capped), cut2 removes x > 2
    cube_l = M.Solid((:solid, :cl), box_tris(-12, -2, -6, 6, -8, 8), (0.9f0, 0.2f0, 0.2f0, 1f0))
    cube_r = M.Solid((:solid, :cr), box_tris(-1, 10, -6, 6, -8, 8), (0.2f0, 0.9f0, 0.2f0, 1f0))
    cut2 = ((2.0, 0.0, 0.0), (1.0, 0.0, 0.0))
    px_2 = M.picture!(s, w, h, eye, Any[cube_l, cube_r], bg; cut=[cut1, cut2], capped=cut1, hatch=0.0, read=true)
    # Left cube (x = -7 -> px x = 80 - 7*4 = 52) capped red ≈ (184, 41, 41)
    c_l = px_at(px_2, w, 52, 80)
    @test abs(c_l[1] - 184) <= 2 && abs(c_l[2] - 41) <= 2
    # Right cube uncut half (x = 0.5 -> px x = 82) capped green ≈ (41, 184, 41)
    c_r_in = px_at(px_2, w, 82, 80)
    @test abs(c_r_in[2] - 184) <= 2 && abs(c_r_in[1] - 41) <= 2
    # Right cube cut-away half (x = 6 -> px x = 104) must be background!
    c_r_out = px_at(px_2, w, 104, 80)
    @test abs(c_r_out[1] - 13) <= 2 && abs(c_r_out[2] - 13) <= 2 && abs(c_r_out[3] - 20) <= 2

    # Edges inside the cube behind the section cap (z = -4, owned by cube) stay occluded because cap zeros msid & writes cap depth
    inner_edge = Float32[-6, 0, -4, 6, 0, -4]
    green = (0.05f0, 0.95f0, 0.05f0, 1f0)
    px_cap_edge = M.picture!(s, w, h, eye, Any[
      cube,
      M.Lines((:edges, :inner), inner_edge, green, 3f0; owner=(:solid, :cube), faces=Float32[2, 2], cut=true),
    ], bg; cut=cut1, capped=cut1, hatch=0.0, read=true)
    @test count(1:w) do x
      c = px_at(px_cap_edge, w, x, 80)
      c[2] > 170 && c[1] < 100
    end == 0
  finally
    M.drop!(s)
  end
end

@testset "Metal Stage: buffer caching, eviction, drop_keys!, resize, empty inputs" begin
  s = M.Stage(C_NULL)
  @test s !== nothing
  try
    tri = Float32[0, 0, 0, 0, 0, 1, 1,  10, 0, 0, 0, 0, 1, 1,  0, 10, 0, 0, 0, 1, 1]
    a = M.Solid((:solid, 1), tri, (0.7f0, 0.7f0, 0.7f0, 1f0))
    b = M.Solid((:solid, 2), tri, (0.7f0, 0.7f0, 0.7f0, 1f0))
    empty_s = M.Solid((:solid, 3), Float32[], (0.7f0, 0.7f0, 0.7f0, 1f0))
    eye = Scenes.Eye()

    # Frame 1: draws `a` with read=true; `s.pixels` populated and `a` cached
    px1 = M.picture!(s, 16, 16, eye, Any[a, empty_s], (0f0, 0f0, 0f0); read=true)
    @test length(px1) == 16 * 16 * 4
    @test haskey(s.kept, (:solid, 1)) && !isempty(s.pixels)
    buf1 = s.kept[(:solid, 1)].buffer
    @test buf1 != C_NULL

    # Frame 2: keeps `a`, adds `b` with read=false; reuses `a`'s MTLBuffer and drops `s.pixels`
    res2 = M.picture!(s, 16, 16, eye, Any[a, b], (0f0, 0f0, 0f0); read=false)
    @test res2 === nothing
    @test s.kept[(:solid, 1)].buffer == buf1
    @test haskey(s.kept, (:solid, 2)) && isempty(s.pixels)
    @test !haskey(s.kept, (:solid, 3))

    # Frame 3: drops `a` -> evicted immediately
    M.picture!(s, 16, 16, eye, Any[b], (0f0, 0f0, 0f0); read=false)
    @test !haskey(s.kept, (:solid, 1)) && haskey(s.kept, (:solid, 2))

    # `drop_keys!` immediately deletes matching cached entries
    M.drop_keys!(s, k -> k == (:solid, 2))
    @test isempty(s.kept)

    # Resizing updates textures and produces correct byte count
    px_big = M.picture!(s, 48, 32, eye, Any[a], (0.5f0, 0.25f0, 0.75f0); read=true)
    @test length(px_big) == 48 * 32 * 4
    @test s.wide == 48 && s.high == 32
  finally
    M.drop!(s)
  end
  # Double drop is safe
  @test M.drop!(s) === nothing
end

@testset "Metal Stage vs OpenGL Stage visual pixel parity" begin
  ms = M.Stage()
  gs = GLs.Stage()
  @test ms !== nothing
  if gs === nothing
    @info "macOS gave no OpenGL context, skipping GL-vs-Metal pixel diff"
  else
    try
      w, h = 160, 120
      bg = (0.15f0, 0.2f0, 0.28f0)
      cube = box_tris(-10, 10, -10, 10, -10, 10)
      edge_pts = Float32[
        -10, -10, 10,  10, -10, 10,
         10, -10, 10,  10,  10, 10,
         10,  10, 10, -10,  10, 10,
        -10,  10, 10, -10, -10, 10,
      ]
      edge_faces = Float32[1, 6, 1, 3, 1, 5, 1, 4]
      sheet_pts = Float32[-18, -18, -12,  18, -18, -12,  18, 18, -12,
                          -18, -18, -12,  18,  18, -12, -18, 18, -12]

      m_things = Any[
        M.Solid((:solid, 1), cube, (0.75f0, 0.45f0, 0.3f0, 1f0);
                painted=[1 => (0.3f0, 0.65f0, 0.85f0, 1f0)],
                lit=[3 => (0.95f0, 0.85f0, 0.2f0, 0.4f0)]),
        M.Lines((:edges, 1), edge_pts, (0.08f0, 0.08f0, 0.1f0, 1f0), 2f0; owner=(:solid, 1), faces=edge_faces),
        M.Sheet((:sheet, 1), sheet_pts, (0.2f0, 0.7f0, 0.4f0, 0.4f0)),
      ]
      g_things = Any[
        GLs.Solid((:solid, 1), cube, (0.75f0, 0.45f0, 0.3f0, 1f0);
                  painted=[1 => (0.3f0, 0.65f0, 0.85f0, 1f0)],
                  lit=[3 => (0.95f0, 0.85f0, 0.2f0, 0.4f0)]),
        GLs.Lines((:edges, 1), edge_pts, (0.08f0, 0.08f0, 0.1f0, 1f0), 2f0; owner=(:solid, 1), faces=edge_faces),
        GLs.Sheet((:sheet, 1), sheet_pts, (0.2f0, 0.7f0, 0.4f0, 0.4f0)),
      ]

      for wide in (32.0, 0.0)
        eye = Scenes.Eye((0.0, 0.0, 0.0), -35.0, 28.0, 60.0, wide)
        mpx = M.picture!(ms, w, h, eye, m_things, bg; reach=100.0, read=true)
        gpx = GLs.picture!(gs, w, h, eye, g_things, bg; reach=100.0, read=true)
        # Mean absolute channel difference across the whole image should be tiny (only slight MSAA sample pattern differences on silhouette edges)
        total_diff = 0
        close_pixels = 0
        for i in 1:4:length(mpx)
          d = max(abs(Int(mpx[i]) - Int(gpx[i])),
                  abs(Int(mpx[i+1]) - Int(gpx[i+1])),
                  abs(Int(mpx[i+2]) - Int(gpx[i+2])),
                  abs(Int(mpx[i+3]) - Int(gpx[i+3])))
          total_diff += d
          d <= 2 && (close_pixels += 1)
        end
        mean_diff = total_diff / (w * h)
        close_frac = close_pixels / (w * h)
        @test mean_diff < 2.5
        @test close_frac > 0.94
      end

      # Hatched section cut parity between Metal and OpenGL
      cut1 = ((0.0, 0.0, 2.0), (0.0, 0.0, 1.0))
      eye = Scenes.Eye((0.0, 0.0, 0.0), -35.0, 28.0, 60.0, 32.0)
      mpx = M.picture!(ms, w, h, eye, m_things[1:1], bg; reach=100.0, cut=cut1, capped=cut1, hatch=6.0, read=true)
      gpx = GLs.picture!(gs, w, h, eye, g_things[1:1], bg; reach=100.0, cut=cut1, capped=cut1, hatch=6.0, read=true)
      close_pixels = count(1:4:length(mpx)) do i
        max(abs(Int(mpx[i]) - Int(gpx[i])),
            abs(Int(mpx[i+1]) - Int(gpx[i+1])),
            abs(Int(mpx[i+2]) - Int(gpx[i+2])),
            abs(Int(mpx[i+3]) - Int(gpx[i+3]))) <= 2
      end
      @test close_pixels / (w * h) > 0.95
    finally
      M.drop!(ms)
      GLs.drop!(gs)
    end
  end
end

@testset "Metal Stage: zero-copy Skia wrap_metal_texture parity" begin
  @test MiniFBSkia.metal_available()
  s = M.Stage()
  @test s !== nothing
  try
    w, h = 64, 64
    bg = (0.12f0, 0.24f0, 0.48f0)
    eye = Scenes.Eye((0.0, 0.0, 0.0), -35.0, 28.0, 45.0, 32.0)
    cube = M.Solid((:solid, :box), box_tris(-8, 8, -8, 8, -8, 8), (0.85f0, 0.35f0, 0.25f0, 1f0);
                   painted=[1 => (0.2f0, 0.8f0, 0.4f0, 1f0)])
    edge_pts = Float32[-8, -8, 8, 8, -8, 8,  8, -8, 8, 8, 8, 8,  8, 8, 8, -8, 8, 8,  -8, 8, 8, -8, -8, 8]
    edges = M.Lines((:edges, :box), edge_pts, (0.05f0, 0.05f0, 0.05f0, 1f0), 2f0; owner=(:solid, :box))

    # Reference CPU readback via read=true
    ref_px = copy(M.picture!(s, w, h, eye, Any[cube, edges], bg; read=true))

    # Zero-copy GPU render (read=false) -> wrap s.colour directly in Skia on the shared Metal queue!
    @test M.picture!(s, w, h, eye, Any[cube, edges], bg; read=false) === nothing
    @test s.colour != C_NULL

    skia_px = Vector{UInt8}(undef, 4w * h)
    ok = MiniFBSkia.with_metal_surface(w, h; srgb=false) do off
      ctx = MiniFBSkia.metal_offscreen_context()
      img = MiniFBSkia.wrap_metal_texture(ctx, s.colour, w, h; srgb=false, is_bgra=false)
      @test img != C_NULL
      try
        from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
        to = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
        sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0),
                                                 Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))
        paint = Skia.sk_paint_new()
        Skia.sk_paint_set_blend_mode(paint, Skia.SK_BLEND_MODE_SRC)
        try
          Skia.sk_canvas_draw_image_rect(off.canvas, img, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
        finally
          Skia.sk_paint_delete(paint)
        end
      finally
        Skia.sk_image_unref(img)
      end
      MiniFBSkia.metal_offscreen_read!(off, skia_px; premul=false)
    end
    @test ok == true
    @test skia_px == ref_px
  finally
    M.drop!(s)
  end
end
