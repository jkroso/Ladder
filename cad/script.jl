# SolidCraft's code mode. Since 0.67, SolidCraft's program runs one TypeScript
# program that builds or changes a design: each of SolidCraft's commands is a
# function that takes one object, and the program has its own sums, loops and
# checks round them.
#
#     solid.box({length: 80, width: 50, height: 6}, {expect: {bodies: 1, volume_mm3: 24000}});
#     for (let i = 0; i < 6; i++) solid.hole({position: [40 + 15 * Math.cos(i * Math.PI / 3), 25, 6], diameter: 4});
#     inspect.measure({}).total.volume_mm3
#
# The tool `run_script` of SolidCraft's program runs it. The run stops at the
# first step that goes wrong, and takes every step of it back. An agent runs
# such a program with `script!` (cad/agent.jl), and a `solidcraft` block of a
# page shows the design that one makes (cad/script_block.jl). This file has
# what both need: the words for a run that went wrong, and the page's numbers
# as names that a program can use.

@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/Units.jl" => Units

"""
What SolidCraft said of a run that went wrong, from the problem of its tool:
its answer, read from the text that the problem is, or that text when it
isn't JSON.
"""
said(problem) = problem isa AbstractString ? (try JSON.parse_json(problem, JSON.Object) catch; String(problem) end) : problem

"""
What went wrong in a run, in words, from `said`, SolidCraft's answer: the
line and column of the program, what went wrong there, and that the design
is as it was before the program, when SolidCraft took its steps back. This is
what an agent's code gets in its error.
"""
failure(said::AbstractString) = String(said)
failure(said::AbstractDict) = begin
  err = get(said, "error", nothing)
  words = err isa AbstractDict ? string(get(err, "message", "The program failed.")) : "The program failed."
  get(said, "rolled_back", false) === true || return words
  get(said, "dry_run", false) === true ? words : words * " SolidCraft took back every step of the program, so the design is as it was before it."
end
failure(said) = "The program failed."

"""
The line of the program that a run went wrong at, or 0, and what went wrong
there in a few words, from `said`, SolidCraft's answer. A `solidcraft` block
shows these under its model.
"""
failure_line(said::AbstractString) = (0, String(said))
failure_line(said::AbstractDict) = begin
  err = get(said, "error", nothing)
  err isa AbstractDict || return (0, "The program failed.")
  line = get(err, "line", 0)
  words = string(get(err, "message", "The program failed."))
  # SolidCraft's words start with where the program went wrong, which the block says by itself
  words = replace(words, r"^script (?:failed|does not parse|stopped): (?:line \d+, column \d+: )?" => "")
  words = replace(words, r"^step \d+ \(([\w.]+), line \d+\): " => s"\1: ")
  words = replace(words, r"^expect, line \d+: " => "")
  words = replace(words, r"^script does not parse: " => "")
  words = replace(words, r"^CheckFailed: " => "")
  # A command's id keeps its small letters
  (line isa Real ? Int(line) : 0, occursin(r"^[a-z_]+\.[a-z_]", words) ? words : uppercasefirst(words))
end
failure_line(said) = (0, "The program failed.")

# --- the page's numbers --------------------------------------------------------------------

"True for an amount whose only dimension is `D`, to the power of one"
is_a(x::Units.Unit, D) = begin
  dims = Units.dimensions(typeof(x))
  length(dims) == 1 && Units.unwrap(dims[1]) <: D && Units.power(dims[1]) == 1
end

"""
A value of the page as a program gets it, or nothing for a value that a
program can't take. A length is its millimetres, as SolidCraft counts, and an
angle its degrees. Any other amount is its number in the unit that the page
gives it. A value with fields, like `plate = (width = 80mm, …)`, is an object
of its fields, each as the program gets it, so the program reads
`plate.width`.
"""
js_value(x::Bool) = x
js_value(x::Integer) = Int(x)
js_value(x::Real) = isfinite(x) ? Float64(x) : nothing
js_value(x::AbstractString) = String(x)
js_value(x::Union{AbstractVector,Tuple}) = (ys = Any[js_value(y) for y in x]; any(isnothing, ys) ? nothing : ys)
js_value(x::NamedTuple) = Dict{String,Any}(String(k) => y for (k, y) in pairs(map(js_value, x)) if y !== nothing)
js_value(x::Units.Angle) = try Float64(convert(Units.Degree, x).value) catch; nothing end
js_value(x::Units.Unit) = try
  is_a(x, Units.Length) ? Float64(convert(Units.mm, x).value) : js_value(x.value)
catch
  nothing
end
js_value(x) = nothing

"""
The words of TypeScript, and the names that SolidCraft gives every program. A
name of the page with one of these names would hide the one of the program,
so it isn't given.
"""
const OWN_NAMES = Set{String}(split("""
  break case catch class const continue debugger default delete do else enum export extends false finally for function
  if import in instanceof let new null return super switch this throw true try typeof var void while with yield
  as async await of type interface implements declare readonly keyof namespace abstract any unknown never number
  string boolean object symbol bigint undefined NaN Infinity
  Math JSON Object Array String Number Boolean Date RegExp Error Map Set Promise Symbol BigInt globalThis console print
  cmd check expect solid sketch parameters inspect"""))

"""
The names that the program `code` could take from the page: each name that it
uses, but not one after a dot (a field), one before a `:` (a key of an
object), one in a string or a comment, or one that the program has of its own.
"""
takes(code::AbstractString) = begin
  plain = replace(code, r"//[^\n]*" => " ", r"/\*.*?\*/"s => " ")
  plain = replace(plain, r"\"(?:[^\"\\\n]|\\.)*\"" => "\"\"", r"'(?:[^'\\\n]|\\.)*'" => "''")
  # A template keeps the code in its `${…}`
  plain = replace(plain, r"`(?:[^`\\]|\\.)*`"s => t -> join((m.captures[1] for m in eachmatch(r"\$\{([^}]*)\}", t)), " "))
  out = Set{String}()
  for m in eachmatch(r"(?<![\w$.])([A-Za-z_][A-Za-z0-9_]*)(?![\w$])(?!\s*:(?!:))", plain)
    name = m.captures[1]
    name in OWN_NAMES || push!(out, name)
  end
  out
end

"""
What a program gets in front of its first line, so that it has the page's
numbers by their names: `values` has each name with its value, as JSON can
hold it. A name that the program already has, like one that SolidCraft gives
every program, keeps its own. It's one line, so every line of the program
keeps its number.
"""
preamble(values::AbstractDict) = begin
  isempty(values) && return ""
  given = JSON.json(Dict{String,Any}(String(k) => v for (k, v) in values))
  "Object.entries($given).forEach(([k, v]) => { if (!(k in globalThis)) globalThis[k] = v; }); "
end

"The program `code` with the page's numbers `values` in front of its first line"
with_values(code::AbstractString, values::AbstractDict) = preamble(values) * code
