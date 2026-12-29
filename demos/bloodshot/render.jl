@use "../../video/video" Video over mix bezier
@use "../../video/plane" Plane Dot Line Label Circle RadialGradient
@use "../../video/scene" Scene Camera Material Lathe Fur Floor AreaLight
@use "../../video/video_draw" pixels
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/Units.jl" s
@use Colors: @colorant_str

# Ladder draws silent frames. Add the relay sounds at the page's beat times.
function soundtrack(video, output, release, contact)
  tick(t, hz) = t < 0 ? 0.0 : min(1, 1000t) * exp(-24t) *
    (sinpi(2hz*t) + 0.3sinpi(6hz*t))
  rise(t) = 0 < t < 0.28 ? (t/0.28)^2 * sinpi(2t*(180 + 900t)) : 0.0
  stereo = Float32[]
  for i in 0:round(Int, 48000 * 5release)-1
    t = i / 48000
    send = 0.24tick(t-release, 440)
    receive = 0.60tick(t-contact, 660)
    swell = 0.115rise(t-contact+0.28)
    push!(stereo, send + swell + 0.64receive, 0.64send + swell + receive)
  end
  open(`ffmpeg -v error -y -i $video -f f32le -ar 48000 -ac 2 -i pipe:0
        -c:v copy -c:a aac $output`, "w") do io
    write(io, stereo)
  end
end

out = mkpath(joinpath(@__DIR__, "../../build/bloodshot"))
for name in (isempty(ARGS) ? ["copper_relay", "celadon_3d", "fur_detail"] : ARGS)
  page = read(joinpath(@__DIR__, "$name.md"), String)
  code = only(eachmatch(r"^```result(?:[ \t]+wide)?[ \t]*\r?\n(.*?)^```[ \t]*\r?$"ms, page)).captures[1]
  film = include_string(Main, code, "$name.md")
  output = joinpath(out, "$name.mp4")
  if name == "copper_relay"
    mktempdir() do dir
      silent = joinpath(dir, "silent.mp4")
      Base.invokelatest(write, silent, film, fps=60, preserve_grain=true)
      soundtrack(silent, output, Float64(beat/s), Float64(contact/s))
    end
  else
    Base.invokelatest(write, output, film, fps=60, scale=name == "fur_detail" ? 1 : 2, preserve_grain=true)
  end
end
