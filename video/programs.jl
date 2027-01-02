# The programs `ffmpeg` and `ffprobe`, and the codec that they write an .mp4
# file with.
#
# The person's own programs come first. Where there are none, Ladder runs those
# that come with it on Windows and Linux. The Mac app has none, since Homebrew
# has them.
#
# Every player plays H.264, so that's what an .mp4 file has where the program
# can write it. The programs that come with Ladder have no x264, whose licence
# is the GPL. On Windows they write H.264 through Windows itself. Linux has
# nothing that every computer can write it with, so the video is VP9 there, and
# the page says so.

@use "github.com/jkroso/UI.jl/Interface/media" by_ffmpeg
@use "github.com/jkroso/UI.jl/Interface/media_libs" program

"Where Homebrew puts programs. An app that the Finder started doesn't have these on its PATH."
const HOMEBREW = ("/opt/homebrew/bin", "/usr/local/bin")

"""
The program `name` as a command: the person's own, or the one that comes with
Ladder. With `ours` the one that comes with Ladder is taken first, for work that
an older FFmpeg can't do.
"""
tool(name::AbstractString; ours=false)::Cmd = begin
  n = String(strip(name))
  isempty(n) && error("Binary name cannot be empty")
  # A Mac's tests can use FFmpeg's libraries too
  shipped() = (!Sys.isapple() || by_ffmpeg()) && n in ("ffmpeg", "ffprobe") ? program(n) : nothing
  first = ours ? shipped() : nothing
  first === nothing || return quiet(first)
  found = own(n)
  found === nothing || return quiet(`$found`)
  last = shipped()
  last === nothing || return quiet(last)
  error(Sys.isapple() ? "The video editor needs $n, and this Mac has none. Install it with: brew install ffmpeg" :
        "Ladder needs the program $n to work with videos, and can't find it. Install FFmpeg, or install Ladder again.")
end

"Where the person's own program `name` is, or nothing"
own(name) = begin
  found = Sys.which(name)
  found === nothing || return found
  Sys.iswindows() && return nothing
  i = findfirst(dir -> isfile(joinpath(dir, name)), HOMEBREW)
  i === nothing ? nothing : joinpath(HOMEBREW[i], name)
end

"Windows opens a black window for a program that an app starts, unless it's told not to"
quiet(cmd::Cmd) = Sys.iswindows() ? Cmd(cmd; windows_hide=true) : cmd

# --- the codec of an .mp4 file ----------------------------------------------------------------

# What each ffmpeg can write, by where it is and when it changed
const known = Dict{Tuple{String,Float64},Set{String}}()
const asking = ReentrantLock()

"The names of the encoders that the program `ffmpeg` has. It's asked once."
encoders(ffmpeg::Cmd) = begin
  file = ffmpeg.exec[1]
  key = (file, mtime(file))
  lock(asking) do
    get!(known, key) do
      text = read(pipeline(ignorestatus(`$ffmpeg -hide_banner -encoders`); stdin=devnull, stderr=devnull), String)
      Set(String(m[1]) for m in eachmatch(r"^ [VAS][A-Z.]{5} (\S+)"m, text))
    end
  end
end

"The best encoder of an .mp4 file for most players, from the names in `has`"
best_encoder(has; windows=Sys.iswindows()) =
  "libx264" in has ? "libx264" :
  windows && "h264_mf" in has ? "h264_mf" :
  "libopenh264" in has ? "libopenh264" :
  "libvpx-vp9" in has ? "libvpx-vp9" : "libx264"

"The encoder that an .mp4 file gets on Windows and Linux"
mp4_encoder(ffmpeg::Cmd=tool("ffmpeg")) = best_encoder(encoders(ffmpeg))

"What `ffmpeg` is told for a video of `w` by `h` pixels with the encoder `name`. `fine` keeps fine dithering, and makes a bigger file."
encoder_options(name; w=1920, h=1080, fps=30, fine=false) = begin
  keys = string(max(1, round(Int, 2fps)))     # a picture that needs no other, every two seconds, so that a player finds a place soon
  if name == "h264_mf"
    ["-c:v", name, "-rate_control", "quality", "-quality", fine ? "97" : "88", "-profile:v", "100", "-g", keys]
  elseif name == "libvpx-vp9"
    ["-c:v", name, "-crf", fine ? "14" : "23", "-b:v", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4", "-g", keys]
  elseif name == "libopenh264"
    ["-c:v", name, "-b:v", string(round(Int, clamp(w * h * fps * (fine ? 0.3 : 0.13), 1e6, 8e7))), "-g", keys]
  else
    ["-c:v", name]
  end
end

"What to tell a person of a video whose encoder isn't for H.264, or \"\""
about_encoder(name) = name == "libvpx-vp9" ?
  "The video is VP9. Web browsers and VLC play it, and some other players don't. If you install FFmpeg, Ladder writes H.264, which plays everywhere." : ""

const note = Ref{Union{Nothing,String}}(nothing)
const noting = Ref(false)

"What to tell a person of the .mp4 files that this computer writes. It's nothing until ffmpeg has answered, which takes a moment, so a page can ask at each frame."
mp4_note() = begin
  Sys.isapple() && return ""
  if note[] === nothing && !noting[]
    noting[] = true
    Threads.@spawn :default begin
      note[] = try about_encoder(mp4_encoder()) catch; "" end
    end
  end
  note[]
end

"What another computer had when the app was built says nothing of this one"
__init__() = (empty!(known); note[] = nothing; noting[] = false; nothing)

export tool, encoders, best_encoder, mp4_encoder, encoder_options, about_encoder, mp4_note
