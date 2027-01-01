# Downloads PDFium, which reads and draws PDF files on Windows and Linux: see
# pdf/pdfium.jl. build.jl puts it in the app. To read PDF files in a Ladder that
# runs from its source there, run this once in Ladder's folder:
#
#     julia --project=. app/pdfium.jl
#
# Google writes PDFium and gives it no builds of its own. These are the ones of
# github.com/bblanchon/pdfium-binaries. Each download must have the SHA-256 that's
# written here. To move to a newer one, change `VERSION` in pdf/pdfium.jl and the
# sums here.

@use Downloads
@use SHA: sha256
@use "./facts" caches_dir
@use "../pdf/pdfium" => Pdfium

"The name of the download for each system, and the SHA-256 of it"
const DOWNLOADS = Dict(
  (:windows, :x86_64) => ("win-x64", "10b05c6add7e0cdc5d675321b794215356c3ec48bff410c673d62a83538b798b"),
  (:linux, :x86_64) => ("linux-x64", "ad5d71bf468039425f6022ddcb1e4e30059dba4f5b72c65a22cd1f9b4d9aff44"),
  (:linux, :aarch64) => ("linux-arm64", "b9337879acbcac2d0369d7ff4b8d55a8bb6a32bfa1a77736743bcb5c2c64bfda"),
  (:mac, :aarch64) => ("mac-arm64", "507d694c4da611fd9209459644ec85742db0f134baed0fd547f349fa55b334e7"))

const SYSTEM = (Sys.iswindows() ? :windows : Sys.isapple() ? :mac : :linux, Sys.ARCH)

"The folder that has the library for this computer, and its licences. It's downloaded if it isn't there yet."
get_pdfium() = begin
  dir = joinpath(caches_dir(), "pdfium-$(Pdfium.VERSION)")
  isfile(joinpath(dir, Pdfium.FILE)) && isdir(joinpath(dir, "licenses")) && return dir
  haskey(DOWNLOADS, SYSTEM) || error("There's no PDFium here for $(join(SYSTEM, ' '))")
  name, sum = DOWNLOADS[SYSTEM]
  tmp = mktempdir()
  archive = Downloads.download("https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F$(Pdfium.VERSION)/pdfium-$name.tgz", joinpath(tmp, "pdfium.tgz"))
  found = bytes2hex(open(sha256, archive))
  found == sum || error("The download of PDFium isn't the one that Ladder knows: its SHA-256 is $found")
  # Windows has a tar of its own. One from Git takes the C: of a path for the name of a computer.
  tar = Sys.iswindows() ? joinpath(get(ENV, "SystemRoot", "C:\\Windows"), "System32", "tar.exe") : "tar"
  run(Cmd(`$tar -xzf pdfium.tgz`; dir=tmp))
  mkpath(dir)
  cp(joinpath(tmp, "LICENSE"), joinpath(tmp, "licenses", "pdfium-binaries.txt"); force=true)
  cp(joinpath(tmp, "licenses"), joinpath(dir, "licenses"); force=true)
  cp(joinpath(tmp, Sys.iswindows() ? "bin" : "lib", Pdfium.FILE), joinpath(dir, Pdfium.FILE); force=true)
  dir
end

"What goes into the app, each as its place there and the file or folder"
app_files() = begin
  dir = get_pdfium()
  lib = Sys.iswindows() ? joinpath("bin", Pdfium.FILE) : joinpath("lib", "pdfium", Pdfium.FILE)
  [lib => joinpath(dir, Pdfium.FILE), joinpath("share", "licenses", "pdfium") => joinpath(dir, "licenses")]
end

abspath(PROGRAM_FILE) == @__FILE__() && println("PDFium is in ", get_pdfium())
