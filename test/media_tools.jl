# What the tests of sound and video need on each system: a program that makes
# the files, and a way to let time go by while they're read.
@use "github.com/jkroso/UI.jl/Interface/media" by_ffmpeg can_play
@use "github.com/jkroso/UI.jl/Interface/media_libs" program

# A test makes no sound. On a Mac, each test turns its players' sound off by itself.
by_ffmpeg() && (ENV["UI_SOUND"] = "none")

"The program that makes the test's files, as a command: the computer's own on a Mac, and the one that comes with FFmpeg's libraries on Windows and Linux. It's nothing where there's none, and then the tests that need it are skipped."
const ffmpeg = by_ffmpeg() ? (can_play() ? program("ffmpeg") : nothing) :
  (found = something(Sys.which("ffmpeg"), "/opt/homebrew/bin/ffmpeg"); isfile(found) ? `$found` : nothing)
ffmpeg === nothing && println("The tests that play a video are skipped: this computer has no ffmpeg")

# H.264 on a Mac. The program that comes with the libraries makes MPEG-4 in place of it, on every system.
const H264 = by_ffmpeg() ? `-c:v mpeg4 -q:v 3` : `-c:v libx264`

const CoreFoundation = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"

"""
Let `seconds` go by. macOS reads a file while the app's event loop runs, and a
test has no window open, so this runs the loop. The other engine reads on
threads of its own.
"""
loop(seconds) = begin
  by_ffmpeg() && return sleep(seconds)
  ccall((:CFRunLoopRunInMode, CoreFoundation), Int32, (Ptr{Cvoid}, Float64, UInt8), unsafe_load(cglobal((:kCFRunLoopDefaultMode, CoreFoundation), Ptr{Cvoid})), seconds, 0)
  nothing
end
