# What a thing that a window shows says to an agent, and what it gives the
# agent to work with.
#
# An agent that works beside a page has a tool that runs Julia code inside
# Ladder: see repl.jl. In that code, `shown` is the thing that the agent's page
# shows now, like the editor of a SolidCraft design. The page is that of the
# agent's own tab, also while you look at another tab. An agent can't know every kind of
# thing that Ladder shows, so it asks the thing itself:
#
#     guide(shown)     # what it is, and the functions that read it and change it
#     status(shown)    # what it shows now: what's selected, what isn't saved
#     look()           # a picture of the page where the user has it, as a PNG file's path
#     look(120)        # a picture of the page from line 120 of its file down, which leaves the user's view where it is
#
# A kind of thing answers with three methods, in a file of its own that holds
# only what agents may call:
#
#     about(v::DesignView) = "A SolidCraft design, in Ladder's editor…"
#     status(v::DesignView) = "81 bodies. Nothing is selected."
#     tools(v::DesignView) = [Tool(bodies, "bodies(shown)", "The design's bodies, as a list"), …]
#
# Ladder gives the agent's code each function of `tools` by its name, so the
# agent calls `bodies(shown)`. `guide` is made from `about` and `tools`.
#
# The agent's code runs in a thread of its own, and in Ladder's sandbox
# (guard.jl). A function of `tools` isn't checked by the sandbox: it's
# Ladder's own code, and what it does is what the agent is offered. So it
# must do only that. It calls `on_main` for anything that touches a window,
# since a window's state is the main thread's alone, and it gives back
# values, like names and numbers, and never a part of the window that a later
# frame makes again.
#
# A page of text has no functions of its own: an agent changes its file. But
# the page can hold things that have, like a drawing, or a 3D design that a
# `view` block shows. Then `shown` is a `Page`, and the agent gets what's on
# the page:
#
#     parts(shown)                  # each part of the page that has functions, in the page's order
#     d = parts(shown)[2]           # the design that the second of them shows
#     bodies(d)                     # and one of that design's own functions
#
# A block of the page that offers `tools` is a part as it is. A file that a
# `view` block shows is a part when what the block shows of it offers `tools`,
# as a circuit's board does, or when its kind has a method of `part`, which
# gives the thing that an agent works with for the file. An agent changes any
# other file that a `view` block shows with its own tools.

"""
A function that a thing offers an agent. `use` shows how it's called, like
`bodies(shown)`, and `does` says what it does and gives, in a sentence or two.
The agent's code has `f` by its own name.
"""
struct Tool
  f::Function
  use::String
  does::String
end

"What `x` is and how an agent works with it, in a few sentences, or \"\" when Ladder has nothing to say of it"
about(x) = ""
about(::Nothing) = "The window shows text, or nothing that Ladder can say more of. Read and change its file with your own tools. A part of a page can bring functions of its own, like a 3D design that a `view` block shows: when the page has such a part, `guide(shown)` lists it, with its functions. A file that a `view` block shows and that isn't listed so has no functions here: change that file too with your own tools, and the page shows the change." *
                   (SKILL[] === nothing ? "" : " The file `$(SKILL[]())` says what a page can show and how to write each kind of part, from its heading \"What a page can have\" down.")

"What `x` is in a few words, like \"the SolidCraft design bracket.sc\", for the list of a page's parts"
title(x) = ""

"""
The thing that an agent works with for `file`, a file that a `view` block of
a page shows, or nothing when Ladder has no functions for a file of its kind.
A kind of file answers with a thing that has `title`, `about` and `tools`.
The file need not be there yet.
"""
part(file) = nothing

"The functions that `x` offers an agent: a list of `Tool`"
tools(x) = Tool[]

"What `x` shows now, in words: what's selected, what's open, what isn't saved. It goes to the agent with each thing that you say."
status(x) = ""

"What `x` is, how an agent works with it, and each function that it offers"
guide(x) = begin
  said = Base.invokelatest(about, x)
  offered = Base.invokelatest(tools, x)
  isempty(offered) && return isempty(said) ? "Ladder has no functions for this. Read and change its file with your own tools." : said
  list = join(("- `$(t.use)`: $(t.does)" for t in offered), "\n")
  (isempty(said) ? "" : said * "\n\n") * "Its functions:\n\n" * list
end

# --- a page of text, and its parts ---

"""
A page of text, as an agent has it: its file, and the parts of the page that
have functions of their own, in the page's order.
"""
struct Page
  path::String
  parts::Vector{Any}
end

"The parts of the page that have functions, in the page's order"
parts(p::Page) = copy(p.parts)

"What the part `x` of a page is, in a few words, with the name of its file when it has one"
named(x) = begin
  said = Base.invokelatest(title, x)
  isempty(said) || return said
  file = hasproperty(x, :path) && x.path isa AbstractString ? basename(x.path) : ""
  "a $(nameof(typeof(x)))" * (isempty(file) ? "" : " of $file")
end

about(p::Page) = "The window shows the page $(p.path), which is text: read and change it in its file with your own tools. $(length(p.parts) == 1 ? "One part of it has" : "Parts of it have") functions of their own, which you call through the julia tool. `parts(shown)` gives those parts in the page's order, and the <ladder> block of each message lists them. Where the line of a function below says `shown`, give it the part."

tools(p::Page) = begin
  offered = Tool[Tool(parts, "parts(shown)", "The parts of the page that have functions, in the page's order.")]
  for x in p.parts, t in Base.invokelatest(tools, x)
    any(o -> o.f === t.f, offered) || push!(offered, t)
  end
  offered
end

"The list of the parts of `p`, each with its place in `parts(shown)`"
listed(p::Page) = join(("$i. `parts(shown)[$i]`: $(named(x))" for (i, x) in enumerate(p.parts)), "\n")

status(p::Page) = "These parts of the page have functions through the julia tool:\n" * listed(p)

# Each kind of part says what it is once, however many of its kind the page has
guide(p::Page) = begin
  said = String[about(p), listed(p)]
  for T in unique(map(typeof, p.parts))
    of = findall(x -> typeof(x) === T, p.parts)
    push!(said, "$(length(of) == 1 ? "Part" : "Parts") $(join(of, ", ", " and ")):\n\n" * guide(p.parts[first(of)]))
  end
  join(said, "\n\n")
end

"""
Functions of several kinds of thing that have one name, like the `save!` of a
drawing and the `save!` of a design. A call goes to the first that takes what
it's given.
"""
struct Either
  fs::Vector{Any}
end
(e::Either)(given...; more...) = begin
  i = findfirst(f -> applicable(f, given...), e.fs)
  i === nothing && throw(MethodError(first(e.fs), given))
  e.fs[i](given...; more...)
end

# --- what the agent's code is given while it runs ---

"What the code that runs now prints with `print` and `println`. repl.jl gives each run its own."
const OUT = Base.ScopedValues.ScopedValue{Any}(nothing)

"What saves a picture of the page that the code's session is about, and gives the file's path. repl.jl gives each run its session's."
const LOOK = Base.ScopedValues.ScopedValue{Any}(nothing)

"Print `xs` for the agent to read, with what the code comes to"
say(xs...) = (io = OUT[]; io === nothing || print(io, xs...); nothing)
sayln(xs...) = say(xs..., '\n')

"""
Save a picture of the agent's page as it is now, and give the path of the PNG
file. An agent reads the file to see what the user sees there.

With a place, the picture is the agent's own view of a page of text: the page
from that place down, wherever the user has scrolled, and the user's view
stays where it is. The place is a line of the page's file, or words: the first
heading that has them, or else the first line that has them. `down` starts the
picture that many pixels further down, for a part that's taller than one
picture. What's printed says which lines the picture shows, and how to see
what comes after them.
"""
look(place::Union{Nothing,Integer,AbstractString}=nothing; down::Real=0) = begin
  f = LOOK[]
  f === nothing && error("No page shows beside this session, so there's nothing to take a picture of.")
  place === nothing ? f() : f(place, down)
end

"What gives the folder of the pictures that agents read, which an agent's program may read without asking. Set once the code of a session loads."
const LOOKS = Ref{Any}(nothing)

"What gives the file that says what a page can show: see `skill_file` in session.jl. Set once the code of a session loads."
const SKILL = Ref{Any}(nothing)

"What wakes the UI event loop when a background thread schedules work on the main thread. Set once the UI loads."
const WAKE_MAIN = Ref{Any}(nothing)
wake_main!() = (f = WAKE_MAIN[]; f === nothing || f(); nothing)

"""
Run `f` on the main thread, which draws the windows, and give what `f` gives.
The code of a page and the code of an agent each run in a thread of their
own, and anything that acts on a window calls this, since AppKit and the
state of a window are the main thread's alone. The main thread runs `f`
between two frames.
"""
on_main(f) = begin
  Threads.threadid() == 1 && return f()
  t = Task(f)
  t.sticky = true
  ccall(:jl_set_task_tid, Cint, (Any, Cint), t, 0)
  schedule(t)
  wake_main!()
  try
    fetch(t)
  catch err
    err isa TaskFailedException ? throw(err.task.exception) : rethrow()
  end
end
