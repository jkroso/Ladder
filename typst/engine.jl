# The runs of `typst`, the program that sets pages from Typst code. Each run
# is a program of its own: `typst` starts and sets a few pages in about a tenth
# of a second, so nothing stays open between two runs.
#
# `typst` is one file with nothing else to install. `find_typst` looks for it
# in the places that Homebrew, Cargo, WinGet and Snap put it. `ENV["TYPST"]` names another.
#
# A run gets its code as text, or as a file. Code that comes as text has no
# file of its own, so a path in it, like `image("plan.png")`, is read from the
# folder `root`. Code never reads a file outside `root`.

"How a person gets `typst`, as the end of a sentence. Each kind of Linux has its own way."
const INSTALL = Sys.isapple() ? "Install it with: brew install typst" :
                Sys.iswindows() ? "Install it with: winget install --id Typst.Typst" :
                "Install typst with your system's packages, or get it from github.com/typst/typst/releases and put it in ~/.local/bin"

const NO_TYPST = "Ladder needs typst, the program that sets the pages. $INSTALL"

"How many seconds a run may take, before the run is stopped. The first use of a package fetches it, which takes a few seconds."
const LIMIT = Ref(120.0)

"`typst`, the program that sets the pages, or nothing when the computer has none"
find_typst() = begin
  named = get(ENV, "TYPST", "")
  isempty(named) || return isfile(named) ? named : nothing
  home, name = homedir(), Sys.iswindows() ? "typst.exe" : "typst"
  places = Sys.iswindows() ? (joinpath(get(ENV, "LOCALAPPDATA", home), "Microsoft", "WinGet", "Links", name),) :
           Sys.isapple() ? ("/opt/homebrew/bin/typst", "/usr/local/bin/typst") : ("/usr/local/bin/typst", "/snap/bin/typst")
  for path in (Sys.which("typst"), places..., joinpath(home, ".cargo", "bin", name), joinpath(home, ".local", "bin", name))
    path !== nothing && isfile(path) && return path
  end
  nothing
end

"One piece of work that `typst` does in a thread of its own"
mutable struct Job
  task::Any         # the thread's task, whose value is what the work came to
  proc::Any         # the run of `typst` that it waits for now, or nothing
  stopped::Bool     # `stop!` was called: what it comes to is no use
  late::Bool        # it was stopped because it took more than `LIMIT[]` seconds
end
Job() = Job(nothing, nothing, false, false)

"Stop the work of `job`. Its task ends soon after, and comes to a failure."
stop!(job::Job) = begin
  job.stopped = true
  p = job.proc
  p === nothing || try kill(p) catch end
  job
end

"""
One thing that `typst` said of the code: what's wrong, and the file, the line
and the column that it's at. A fault with no place has an empty file and line
0. The file of code that came as text is \"\". A warning doesn't stop the
pages from being set.
"""
struct Fault
  words::String
  file::String
  line::Int
  column::Int
  warning::Bool
end

const PLACED = r"^(.*?):(\d+):(\d+): (error|warning): (.*)$"
const UNPLACED = r"^(error|warning): (.*)$"

"The file that `typst` names for code that came as text"
const TEXT_FILE = "<stdin>"

"""
The faults in what `typst` wrote, in the order that it wrote them. `typst`
counts a column from 0, and a fault's column is counted from 1.
"""
faults_of(said::AbstractString) = begin
  out = Fault[]
  for line in split(said, '\n')
    line = strip(line)
    m = match(PLACED, line)
    if m !== nothing
      # Code that came as text has a path that ends in <stdin>, with ../ before it
      file = endswith(m[1], TEXT_FILE) ? "" : String(m[1])
      push!(out, Fault(String(m[5]), file, parse(Int, m[2]), parse(Int, m[3]) + 1, m[4] == "warning"))
      continue
    end
    m = match(UNPLACED, line)
    m === nothing || push!(out, Fault(String(m[2]), "", 0, 0, m[1] == "warning"))
  end
  out
end

"What a piece of work that failed comes to"
failed(words::AbstractString) = (ok=false, faults=[Fault(String(words), "", 0, 0, false)], out="")

"The kinds of file that `typst` writes, by their endings"
const ENDINGS = (".pdf", ".png", ".svg", ".html")

"""
Set the pages of Typst code, and write them to the file `out`, whose ending
says its kind: .pdf, .png or .svg. The code is the text `code`, or else the
file `file`. A PNG or SVG file holds one page, so for code that makes more
pages `out` has `{p}` in its name, where each page's number goes.

`root` is the folder that the code reads files from. `inputs` are the words
that the code gets as `sys.inputs`, by name. `ppi` is how many pixels a PNG
file has to the inch.

What it comes to has `ok`, `faults` and `out`. With `ok`, the faults are
warnings.
"""
run_typst(job::Job, out::AbstractString; code::Union{Nothing,AbstractString}=nothing, file::AbstractString="",
        root::AbstractString="", inputs=(), ppi::Real=144) = begin
  typst = find_typst()
  typst === nothing && return failed(NO_TYPST)
  job.stopped && return failed("Stopped.")
  ending = lowercase(splitext(out)[2])
  ending in ENDINGS || return failed("typst can't write a $(isempty(ending) ? "file with no ending" : ending * " file"). Give a name that ends in .pdf, .png or .svg.")
  args = String["compile", "--diagnostic-format", "short"]
  isempty(root) || append!(args, ["--root", String(root)])
  for (name, value) in inputs
    append!(args, ["--input", "$name=$value"])
  end
  ending == ".png" && append!(args, ["--ppi", string(round(Int, ppi))])
  ending == ".html" && append!(args, ["--features", "html"])
  push!(args, code === nothing ? String(file) : "-", String(out))
  said = tempname()
  # The run is in the code's folder, so that typst names a file of the code by a short path
  home = !isempty(root) && isdir(root) ? String(root) : code === nothing ? dirname(abspath(file)) : pwd()
  p = try
    open(pipeline(Cmd(`$typst $args`, dir=home), stdout=devnull, stderr=said), "w")
  catch err
    return failed("typst didn't start: " * sprint(showerror, err))
  end
  job.proc = p
  job.stopped && try kill(p) catch end
  guard = Timer(_ -> (job.late = true; try kill(p) catch end), LIMIT[])
  try
    code === nothing || try write(p, code) catch end
    try close(p.in) catch end
    wait(p)
  finally
    close(guard)
    job.proc = nothing
  end
  words = try read(said, String) catch; "" end
  rm(said, force=true)
  job.late && return failed("typst ran for more than $(round(Int, LIMIT[])) seconds, so Ladder stopped it.")
  job.stopped && return failed("Stopped.")
  faults = faults_of(words)
  if !success(p)
    isempty(faults) && push!(faults, Fault(isempty(strip(words)) ? "typst stopped and didn't say why." : String(strip(words)), "", 0, 0, false))
    return (ok=false, faults=faults, out="")
  end
  (ok=true, faults=faults, out=String(out))
end

run_typst(out::AbstractString; kw...) = run_typst(Job(), out; kw...)

"The first fault of `faults` that stops the pages, or nothing"
first_error(faults) = (k = findfirst(f -> !f.warning, faults); k === nothing ? nothing : faults[k])

"""
The folder that the file of Typst code at `path` reads files from: the nearest
folder above it that holds a `typst.toml` or is a git repository, or else the
file's own folder. So a file of a project can import a file that's beside its
folder, like `../template.typ`.
"""
root_of(path::AbstractString) = begin
  own = dirname(abspath(path))
  dir = own
  for _ in 1:12
    (isfile(joinpath(dir, "typst.toml")) || ispath(joinpath(dir, ".git"))) && return dir
    up = dirname(dir)
    (up == dir || up == homedir()) && break
    dir = up
  end
  own
end

export INSTALL, NO_TYPST, LIMIT, find_typst, Job, stop!, Fault, faults_of, failed, run_typst, first_error, root_of, ENDINGS
