# The words in a picture, as the program tesseract finds them on Linux

const found, looked = Ref(""), Ref(0.0)
__init__() = (found[] = ""; looked[] = 0.0; nothing)

"Where the program tesseract is, or \"\". It can be installed while Ladder runs, so this looks again after some seconds."
program() = begin
  if isempty(found[]) && time() - looked[] > 5
    looked[] = time()
    found[] = something(Sys.which("tesseract"), "")
  end
  found[]
end

# tesseract's names of languages, by the first letters of the name that the system has for them
const LANGUAGES = Dict("ar" => "ara", "bg" => "bul", "ca" => "cat", "cs" => "ces", "da" => "dan", "de" => "deu", "el" => "ell", "es" => "spa", "et" => "est",
  "fi" => "fin", "fr" => "fra", "he" => "heb", "hi" => "hin", "hr" => "hrv", "hu" => "hun", "id" => "ind", "it" => "ita", "ja" => "jpn", "ko" => "kor",
  "lt" => "lit", "lv" => "lav", "nb" => "nor", "nl" => "nld", "nn" => "nor", "no" => "nor", "pl" => "pol", "pt" => "por", "ro" => "ron", "ru" => "rus",
  "sk" => "slk", "sl" => "slv", "sv" => "swe", "th" => "tha", "tr" => "tur", "uk" => "ukr", "vi" => "vie", "zh_CN" => "chi_sim", "zh_TW" => "chi_tra")

"The languages to look for, as tesseract takes them: the person's own, when tesseract has it, and English"
languages() = begin
  has = split(said(`$(program()) --list-langs`), '\n')
  names = filter!(!isempty, [get(ENV, k, "") for k in ("LC_ALL", "LC_MESSAGES", "LANG")])
  own = isempty(names) ? "" : first(names)
  want = [get(LANGUAGES, first(own, 5), get(LANGUAGES, first(own, 2), "")), "eng"]
  use = filter(in(has), unique(want))
  isempty(use) ? filter(l -> !isempty(l) && l != "osd" && !occursin(r"[^A-Za-z_]", l), has)[1:min(1, end)] : use
end

"""
What a program writes, or "" when it fails. Julia's own way to run a program
needs the window's thread to look at what comes, and that thread can wait for
a key. This waits only on the thread that it's called from.
"""
said(command::Cmd) = begin
  line = Base.shell_escape_posixly(command) * " 2>/dev/null"
  pipe = @ccall popen(line::Cstring, "r"::Cstring)::Ptr{Cvoid}
  pipe == C_NULL && return ""
  out, part = IOBuffer(), zeros(UInt8, 1 << 16)
  while true
    n = @ccall gc_safe=true fread(part::Ptr{UInt8}, 1::Csize_t, length(part)::Csize_t, pipe::Ptr{Cvoid})::Csize_t
    n == 0 && break
    write(out, view(part, 1:Int(n)))
  end
  (@ccall gc_safe=true pclose(pipe::Ptr{Cvoid})::Cint) == 0 ? String(take!(out)) : ""
end

"The words of a grey picture, a list for each line: `(text, left, top, wide, tall)`, in pixels"
lines(grey::Vector{UInt8}, wide, tall) = begin
  out = Vector{Tuple{String,Float64,Float64,Float64,Float64}}[]
  isempty(program()) && return out
  which = languages()
  isempty(which) && return out
  table = mktempdir() do dir   # a folder that only the person can read
    file = joinpath(dir, "picture.pgm")
    open(io -> (print(io, "P5\n$wide $tall\n255\n"); write(io, grey)), file, "w")
    # One thread: more of them only wait for each other
    said(`env OMP_THREAD_LIMIT=1 $(program()) $file stdout -l $(join(which, '+')) tsv`)
  end
  last = nothing
  for row in split(table, '\n')
    f = split(row, '\t')
    (length(f) == 12 && f[1] == "5" && !isempty(strip(f[12])) && something(tryparse(Float64, f[11]), 0.0) >= 20) || continue
    line = f[2:5]   # the page, the block, the paragraph and the line
    line == last || push!(out, eltype(out)())
    last = line
    push!(out[end], (String(strip(f[12])), (parse(Float64, f[k]) for k in 7:10)...))
  end
  out
end
