# The names that a page gives, and the module that its code runs in
#
# Each step of a page that gives names, a sum, a sheet or a block, leaves a
# `Gave`: each name with its value, or with none when the step went wrong. At a
# line of the page, a name has what the nearest step over the line gave it. When
# that step went wrong, the name has no value there, though a step further up
# gave it one: see `names_at`.
#
# The page's code reads its names from a module. Before each step runs,
# `fit!` makes the module match the names at the step's line. So nothing in the
# module depends on what ran before, on another window that shows the page, or
# on a run that was cut short. What a run puts there is kept in a `Scope`, so a
# name that the page's own code made is never taken for one of the run's.

@use "../blocks/sheet" Given NO_VALUE ident assign!

export Gave, Names, Has, names_at, add_names!, sheet_names, Scope, scope_of, fit!, gives_here!, own_value, forget!

"What one step of a page gave"
struct Gave
  sheets::Vector{Tuple{String,Any}}                    # what the sheets under it have from it: see `hand_down` in blocks/sheet.jl
  names::Vector{Pair{Symbol,Union{Nothing,Some}}}      # each name as Julia knows it, with its value, or nothing when it has none
  over::Bool                                           # a sum's name takes the place of one that the page's code made. A row's or a block's doesn't.
end
Gave() = Gave(Tuple{String,Any}[], Pair{Symbol,Union{Nothing,Some}}[], false)

"What a name has at a line of the page: its value, or nothing when the step that gives it went wrong"
struct Has
  value::Union{Nothing,Some}
  over::Bool
end

const Names = Dict{Symbol,Has}

"Add what a step gave to `names`, which has what the steps over it gave"
add_names!(names::Names, g::Gave) = (foreach(((n, v),) -> names[n] = Has(v, g.over), g.names); names)

"""
The names at the line `line` of the page: what the steps over it gave. `given`
has the first line of each step that ran, with what it gave, in the order that
they ran. A step can run before one that's over it on the page: see `run_order`.
"""
names_at(given, line::Int=typemax(Int)) = foldl(add_names!, (g for (_, g) in over_line(given, line)); init=Names())

"What the steps over the line `line` gave the sheets, in the order of the page"
sheet_names(given, line::Int=typemax(Int)) = Tuple{String,Any}[x for (_, g) in over_line(given, line) for x in g.sheets]

over_line(given, line::Int) = begin
  over = filter(((at, _),) -> at <= line, given)
  issorted(over, by=first) ? over : sort(over, by=first)
end

# --- the module --------------------------------------------------------------------------------

"What the runs of a page put in its module `m`"
struct Scope
  turn::ReentrantLock       # held by the run that has the module, for as long as its code takes
  lock::ReentrantLock       # held for a moment, while the names below are read or changed
  put::Dict{Symbol,Any}     # each name that a run gave a value, and that value
  under::Dict{Symbol,Any}   # what the page's own code gave a name that a sum gives a value too
  gone::Set{Symbol}         # names that `forget!` took out: see `GONE`
end

const SCOPES = WeakKeyDict{Module,Scope}()
scope_of(m::Module) = get!(() -> Scope(ReentrantLock(), ReentrantLock(), Dict{Symbol,Any}(), Dict{Symbol,Any}(), Set{Symbol}()), SCOPES, m)

# Code that ran a moment ago can have given a name its value in a newer world than the one that asks
value_in(m::Module, n::Symbol) = begin
  Base.invokelatest(isdefined, m, n) || return nothing
  value = Base.invokelatest(getglobal, m, n)
  value === GONE ? nothing : Some(value)
end

"""
What a name has just before `forget!` takes it from its module. Julia keeps the
last value of a name that's gone. Code like `bom = missing_name` gives the name
back with that value, though the code went wrong before it gave one. So the last value is
this, and such a name goes again: see `sweep!`.
"""
const GONE = gensym("gone")

"Take the names out of the module `m` again that code which went wrong brought back with no value"
sweep!(m::Module, s::Scope) =
  for n in collect(s.gone)
    Base.invokelatest(isdefined, m, n) || continue
    Base.invokelatest(getglobal, m, n) === GONE ? Base.delete_binding(m, n) : delete!(s.gone, n)
  end

"""
Make the module `m` of a page have the values of `names`, as `names_at` gives
them. A name that a run put there before and that isn't in `names`, or that
has no value there, goes from the module, or gets back what the page's own
code gave it. With `only`, just those names are looked at.

A row of a sheet or a name of a block leaves a name alone that the module has
from elsewhere, like `sum`, or a function of a `julia` block. A sum takes its
place. It gives the names that the module can't take, like a constant, each
with what Julia says.
"""
fit!(m::Module, names::Names, only=nothing) = begin
  s = scope_of(m)
  lock(s.lock) do
    sweep!(m, s)
    set = Pair{Symbol,Any}[]
    # What the module has for a name is the run's only while it's what the run put there. The page's code can have changed it since.
    ours(n) = haskey(s.put, n) && (had = value_in(m, n); had !== nothing && something(had) === s.put[n])
    for n in (only === nothing ? collect(keys(s.put)) : filter(n -> haskey(s.put, n), only))
      x = get(names, n, nothing)
      x !== nothing && x.value !== nothing && continue
      if ours(n)
        haskey(s.under, n) ? push!(set, n => s.under[n]) : forget!(m, n)
      end
      delete!(s.put, n)
      delete!(s.under, n)
    end
    back = length(set)   # the names that get their old values back aren't the run's
    for n in (only === nothing ? keys(names) : only)
      x = get(names, n, nothing)
      (x === nothing || x.value === nothing) && continue
      value = something(x.value)
      if ours(n)
        s.put[n] === value && continue
      else
        delete!(s.put, n)
        delete!(s.under, n)
        had = value_in(m, n)
        if had !== nothing
          x.over || continue
          Base.invokelatest(Base.binding_module, m, n) === m && (s.under[n] = something(had))
        end
      end
      push!(set, n => value)
    end
    refused = Dict{Symbol,Any}()
    isempty(set) && return refused
    try
      assign!(m, set)
    catch
      for pair in set
        try assign!(m, Pair{Symbol,Any}[pair]) catch err; refused[pair.first] = err end
      end
    end
    for (i, (n, value)) in enumerate(set)
      i <= back || haskey(refused, n) || (s.put[n] = value)
    end
    refused
  end
end

"""
Run `f`, which runs code of a block that gives `names` a value in the module
`m`, as `bom = …` does, and take those names as the run's: they go from the
module, as a sum's do, before the block runs again.
"""
gives_here!(f, m::Module, names) = begin
  s = scope_of(m)
  before = Dict{Symbol,Any}()
  for n in names
    had = own_value(m, n)
    had !== nothing && Base.invokelatest(Base.binding_module, m, n) === m && (before[n] = something(had))
  end
  try
    f()   # it can take long, so the window can read the module's names meanwhile
  finally
    lock(s.lock) do
      sweep!(m, s)
      for n in names
        had = value_in(m, n)
        had === nothing && continue
        # Code that went wrong before it came to the name leaves it as it was
        haskey(before, n) && something(had) === before[n] && continue
        s.put[n] = something(had)
        haskey(before, n) && (s.under[n] = before[n])
      end
    end
  end
end

"What the page's own code gave the name `n` in its module `m`, as `Some`, or nothing when only a run of the page gave it a value"
own_value(m::Module, n::Symbol) = begin
  s = scope_of(m)
  lock(s.lock) do
    haskey(s.under, n) && return Some(s.under[n])
    had = value_in(m, n)
    had !== nothing && haskey(s.put, n) && something(had) === s.put[n] ? nothing : had
  end
end

"""
Take the name `n` out of the module `m` of a page, so that code that uses it
fails, as it would in a new module. A name that a module that `m` uses also
gives, like the unit `m` or a name of the window, gets that value back. A name
that `m` has from another module stays. True when `m` had a value of its own.
"""
forget!(m::Module, n::Symbol) = begin
  (n in (:Usual, :Kip, :eval, :include) || !Base.invokelatest(isdefined, m, n)) && return false
  kind = Base.invokelatest(Base.binding_kind, m, n)
  Base.is_some_imported(kind) && return false
  from = Base.invokelatest(() -> unique(objectid, [getglobal(u, n) for u in ccall(:jl_module_usings, Any, (Any,), m)
                                                   if Base.isexported(u, n) && isdefined(u, n)]))
  # A name that two of the modules give, with two values, has none in a new module
  s = scope_of(m)
  lock(s.lock) do
    delete!(s.put, n)
    delete!(s.under, n)
    if length(from) != 1 || Base.is_defined_const_binding(kind)
      # A constant, and a global with a type, can't have another value
      try
        Base.is_defined_const_binding(kind) || (Base.invokelatest(setglobal!, m, n, GONE); push!(s.gone, n))
      catch
      end
      Base.delete_binding(m, n)
    end
  end
  length(from) == 1 && Core.eval(m, Expr(:global, Expr(:(=), n, QuoteNode(only(from)))))
  true
end
