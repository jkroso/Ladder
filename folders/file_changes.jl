# What changed in a file since the last commit, in a few words: how many of
# its lines are new and how many went, and the names of the parts of the file
# that changed, like the headings of a page or the functions of a file of code.
# A tab in the sidebar shows the counts after its file's name.
#
# It counts the file's text as the window has it, with the changes that aren't
# saved, as the diff button shows them. A page that shows something else, like
# the drawing of a DXF file, the tree of a JSON file or a file's bytes, doesn't
# have the file's text as its lines, so the text on the disk is counted there.
# A file that git says is the same as the last commit, and that has no changes
# that aren't saved, has nothing to count, and so has a file that isn't text,
# like a picture. Otherwise the last commit's text is read by a task, so git
# never holds up a frame. While you type, the count waits until the text has
# stayed the same for `QUIET` seconds, so a big file isn't compared at each key.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" redraw_in!
@use "../markdown" Kind classify
@use "../merge" changes
@use "./git" => Git
@use "./git_marks" git_top watch_git!
@use "../base" exports...

export FileChanges, file_changes, forget_changes!, changed_parts, part_start, QUIET, MOST_COUNTED

"What changed in a file since the last commit"
@def struct FileChanges
  added::Int = 0                       # how many lines are new, a changed line included
  removed::Int = 0                     # how many lines went, a changed line included
  parts::Vector{String} = String[]     # the names of the parts that changed, from the top of the file
  new::Bool = false                    # the last commit hasn't got the file
end

"How long the text stays the same, in seconds, before its changes are counted again"
const QUIET = 0.4

"The biggest file whose changes are counted, in bytes"
const MOST_COUNTED = 5_000_000

"What a window last found of one file's changes, and what it was found for"
@def mutable struct Counted
  key::Any = nothing                         # the text's version or when the file was saved, git's last commit and git's mark, when it was found
  found::Union{Nothing,FileChanges} = nothing
  running::Bool = false                      # a task counts them now
  seen::Any = nothing                        # the key that the last frame asked about
  since::Float64 = 0.0                       # when that key was first asked about
end

"What a window keeps of the changes of the files of its tabs, by their paths"
@def mutable struct ChangesCounted
  files::Dict{String,Counted} = Dict{String,Counted}()
end

"Drop cached change-count state for a closed tab `path`"
forget_changes!(e, path::AbstractString) = delete!(state_of(e, ChangesCounted).files, path)

const GIT_TOP_CACHE = Dict{String,Tuple{Float64,String}}()

git_top_cached(dir::String) = begin
  now = time()
  hit = get(GIT_TOP_CACHE, dir, nothing)
  hit !== nothing && now - hit[1] < 1.5 && return hit[2]
  length(GIT_TOP_CACHE) > 512 && empty!(GIT_TOP_CACHE)
  root = git_top(dir)
  GIT_TOP_CACHE[dir] = (now, root)
  root
end

"The lines of the file at `rel` in the commit `head`, or none when the commit hasn't got it"
const COMMITTED_TEXT = Dict{Tuple{String,String,String},Vector{String}}()

committed_text(root, rel, head) = begin
  length(COMMITTED_TEXT) > 100 && empty!(COMMITTED_TEXT)
  kept = get(COMMITTED_TEXT, (root, rel, head), nothing)
  kept === nothing || return kept
  # Before its first commit a repository's head is "(initial)", which is no commit
  text = isempty(head) || startswith(head, "(") ? nothing : Git.at_commit(root, head, rel)
  COMMITTED_TEXT[(root, rel, head)] = text === nothing ? String[] : String.(split(replace(text, "\r\n" => "\n"), '\n'))
end

"""
What changed in the file at `path` since the last commit of its repository,
or nothing: the file isn't in a repository, it's the same as the last commit,
or its changes haven't been counted yet. The window draws again when they have.
"""
file_changes(e, path::AbstractString) = begin
  (isempty(path) || isremote(path)) && return nothing
  root = git_top_cached(dirname(path))
  isempty(root) && return nothing
  isfile(path) || return nothing
  s = watch_git!(e, root)
  s.known || return nothing
  rel = relative(path, root)
  mark = Git.mark(s, rel)
  b = get(e.buffers, path, nothing)
  b === nothing || lines_of_file(b) || (b = nothing)   # its lines aren't the file's, so the file on the disk is what counts
  # git looks at the disk, so a change that isn't saved counts too
  (mark === nothing && !(b !== nothing && dirty(b))) && return nothing
  mark in (:deleted, :inside) && return nothing
  key = (b === nothing ? mtime(path) : b.version, s.head, mark)
  c = get!(Counted, state_of(e, ChangesCounted).files, path)
  c.key == key && return c.found
  c.seen == key || (c.seen = key; c.since = time())
  if c.running
    redraw_in!(e, 0.05)
  elseif (wait = QUIET - (time() - c.since)) > 0 && c.found !== nothing
    redraw_in!(e, wait)   # the text changed a moment ago, so more keys may come
  else
    c.running = true
    lines = b === nothing ? nothing : copy(b.lines)
    head = s.head
    @async try
      # A file that isn't text, like a picture or a PDF, has no lines to count, and nor has a very big one
      raw = filesize(path) > MOST_COUNTED ? UInt8[0] : read(path)
      if !isvalid(String, raw) || 0x00 in raw
        c.found = nothing
      else
        now = lines === nothing ? String.(split(replace(String(raw), "\r\n" => "\n"), '\n')) : lines
        old = committed_text(root, rel, head)
        c.found = count_changes(old, now, path, isempty(old) && mark in (:new, :added))
      end
    catch
      c.found = nothing
    finally
      c.key = key
      c.running = false
    end
    redraw_in!(e, 0.05)
  end
  c.found
end

"How the text `now` differs from `old`, which the file at `path` had in the last commit. With `new`, the commit hasn't got the file."
count_changes(old, now, path, new) = begin
  new && return FileChanges(added=length(now) - (!isempty(now) && isempty(now[end])), new=true)
  cs = changes(old, now)
  FileChanges(added=sum(c -> length(c[2]), cs; init=0), removed=sum(c -> length(c[1]), cs; init=0),
              parts=changed_parts(now, cs, path))
end

# --- the parts of a file that changed ----------------------------------------------------
#
# A page's parts are its headings: a line belongs to the nearest heading over
# it. A file of code's parts are the things that start at the left edge, like
# a function, a struct, a class or a rule of CSS, and the sections that a
# comment like `# --- name ---` starts. A line belongs to the nearest one over
# it, as `git diff` finds the function of a change. A line at the left edge
# that only goes on, like `end` or `}`, starts nothing. A file of another kind,
# like plain text or JSON, has no parts to name.

"The languages whose files have parts that start at the left edge, by the end of their names"
const CODE_LANGS = Set(["jl", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "rs", "go", "c", "h", "cc", "cpp", "cxx", "hpp",
                        "m", "mm", "java", "kt", "swift", "rb", "lua", "sh", "bash", "zsh", "css", "scss", "less", "ex",
                        "exs", "scala", "php", "zig", "nim", "toml", "yaml", "yml", "r", "lisp", "clj"])
"The languages whose functions start with the kind of value that they give, like `int main(void)`"
const TYPE_FIRST = Set(["c", "h", "cc", "cpp", "cxx", "hpp", "m", "mm", "java"])
const CSS_LANGS = Set(["css", "scss", "less"])

"The comment that starts a section of a file of code: three dashes or more, the section's name, and more dashes"
const SECTION_LINE = r"^(?:#+|//+)\s*-{3,}\s+(.+?)\s+-{3,}\s*$"
"Words that only go on with what's above them, at the left edge"
const GOES_ON = Set(["end", "else", "elseif", "elif", "except", "catch", "finally", "}", ")", "]", "fi", "done", "esac"])
"Words at the left edge that start code which isn't a part, like a loop at the top of a script"
const NOT_PARTS = Set(["if", "for", "while", "return", "try", "begin", "do", "with", "unless", "until", "case", "switch", "loop", "quote"])
"Words that can come before the name of what a line makes, like `export async function`"
const BEFORE_NAME = r"^(?:(?:export|public|pub(?:\([^)]*\))?|default|async|static|unsafe|extern|inline|abstract|mutable|primitive|private|protected|internal|override|final|open|sealed|data|local|global|const|let|var|function|fn|func|def|defp|defmodule|class|struct|type|interface|enum|union|trait|impl|object|module|baremodule|macro|fun|val|record|namespace|typedef|template\s*<[^>]*>)\s+)+"
"The macros before what a line makes, like `@def` or `@inline`"
const MACROS = r"^(?:[\w.]*@[\w.]+\s+)+"

"""
The name of the part of a file of code that the line `line` starts, `\"\"` for
a line that starts code that isn't a part, or nothing when it starts nothing.
`lang` is the end of the file's name, like jl.
"""
part_start(line::AbstractString, lang::AbstractString) = begin
  (isempty(line) || isspace(line[1])) && return nothing
  m = match(SECTION_LINE, line)
  m === nothing || return String(m[1])
  if lang in CSS_LANGS
    (startswith(line, "/*") || startswith(line, "*") || startswith(line, "//") || line[1] == '}') && return nothing
    i = findfirst('{', line)
    return i === nothing ? nothing : shorter(strip(line[1:prevind(line, i)]))
  end
  # A comment, a docstring or a string
  any(p -> startswith(line, p), ("#", "//", "/*", "*", "--", ";", "\"", "'", "`", "%", "<!--")) &&
    !startswith(line, "#include") && !startswith(line, "#import") && return nothing
  line[1] in ('}', ')', ']') && return nothing
  word = match(r"^[^\s(\[{;:,]+", line)
  first_word = word === nothing ? string(line[1]) : word.match
  first_word in GOES_ON && return nothing
  first_word in NOT_PARTS && return ""
  any(p -> startswith(line, p), ("@use ", "using ", "import ", "from ", "#include", "#import", "require", "include(", "use ")) && return "imports"
  made = String(strip(replace(line, MACROS => "")))
  # Julia's `export` lists names. JavaScript's comes before what the line makes.
  m = match(r"^(?:export|public)\s+(\S+)", made)
  m === nothing || match(BEFORE_NAME, m[1] * " ") !== nothing || return "exports"
  made = replace(made, BEFORE_NAME => "")
  isempty(made) && return nothing   # a macro on a line of its own, like a decorator of Python: the next line makes the part
  # A testset's or a test's words
  m = match(r"^\"([^\"]+)\"", made)
  m === nothing || return shorter(m[1])
  # A method of Go has its value first, like `func (t *Tab) Close()`
  startswith(made, "(") && (i = findfirst(')', made); i !== nothing && (made = String(strip(made[nextind(made, i):end]))))
  if lang in TYPE_FIRST && (m = match(r"([\w:~]+)\s*\(", made)) !== nothing
    return String(m[1])
  end
  m = match(r"^([\p{L}_$][\p{L}\p{N}_$!.]*)(\()?", made)
  m === nothing && return shorter(strip(split(made, r"[{=:]")[1]))
  name = String(m[1])
  # A method of Julia says the kind of its first value that has one, like `describe(::TabLabel)`, from its values only
  if m[2] !== nothing
    args = SubString(made, ncodeunits(m.match))
    shut = findfirst(')', args)
    t = match(r"::\s*([\p{L}_][\p{L}\p{N}_.]*)", shut === nothing ? args : args[1:shut])
    t === nothing || return "$name(::$(t[1]))"
  end
  name
end

"`s` as a String, cut to 40 characters with … at its end when it's longer"
shorter(s) = (s = String(s); length(s) <= 40 ? s : first(s, 39) * "…")

"""
The names of the parts of `lines` that `cs` changed, from the top: the
headings of a page, or the functions and the like of a file of code. Imports
and exports come after the rest. A change
that only took lines away counts for the line that's now where they were.
`path` is the file's, which says what kind of file it is.
"""
changed_parts(lines::AbstractVector{<:AbstractString}, cs, path::AbstractString) = begin
  (isempty(cs) || isempty(lines)) && return String[]
  starts, names = Int[], String[]   # where each part starts, and its name
  if ismarkdown(path)
    for (i, l) in enumerate(classify(lines))
      l.kind == Kind.heading && (push!(starts, i); push!(names, shorter(strip(rest(lines[i], l.prefix)))))
    end
  else
    lang = file_lang(path)
    lang in CODE_LANGS || return String[]
    for (i, line) in enumerate(lines)
      name = part_start(line, lang)
      name === nothing || (push!(starts, i); push!(names, name))
    end
  end
  out = String[]
  n = length(lines)
  for (_, new) in cs
    at = isempty(new) ? (clamp(first(new), 1, n):clamp(first(new), 1, n)) : new
    # The parts that the change's lines are in: the one over its first line, and each that starts in it
    first_part = searchsortedlast(starts, first(at))
    last_part = searchsortedlast(starts, last(at))
    for k in max(first_part, 1):last_part
      name = names[k]
      isempty(name) || name in out || push!(out, name)
    end
  end
  # The lines that bring names in or send them out say least of what changed, so they come last
  dull = ("imports", "exports")
  [filter(!in(dull), out); filter(in(dull), out)]
end
