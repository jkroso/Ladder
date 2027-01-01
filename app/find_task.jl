# Julia can't save a task in the image of an app. When one is left, it says only
# "Task cannot be serialized", after minutes of compiling. This finds the task
# before that, and says what holds it.
#
#     find_task(modules)   # "L/player.playing.film.task", or nothing when no global of `modules`, or of a module in one, leads to a task

"""
How to get from a global of one of `modules` to a task, as the names on the
way there, or nothing when there's no such way
"""
find_task(modules) = begin
  seen = Base.IdSet{Any}()
  # Each thing to look in, with the place in `steps` of what it was found in
  steps = Tuple{Int,String}[]
  todo = Tuple{Any,Int}[]
  found = 0
  meet(x, from, name) = begin
    (found == 0 && !isbits(x) && !(x isa Union{String,Symbol,Module,Type,Method,Core.MethodInstance,Core.CodeInstance,Core.CodeInfo,Core.TypeName,Core.MethodTable,Core.SimpleVector,Expr,BigInt})) || return
    x in seen && return
    push!(seen, x)
    push!(steps, (from, name))
    x isa Task ? (found = length(steps)) : push!(todo, (x, length(steps)))
    nothing
  end
  left = Module[modules...]
  looked = Base.IdSet{Module}()
  while !isempty(left)
    m = pop!(left)
    m in looked && continue
    push!(looked, m)
    for name in Base.invokelatest(names, m; all=true)
      # A name that only another module gives is found there
      (Base.invokelatest(isdefinedglobal, m, name) && Base.binding_module(m, name) === m) || continue
      x = Base.invokelatest(getglobal, m, name)
      x isa Module ? parentmodule(x) === m && push!(left, x) : meet(x, 0, "$(m).$name")
    end
  end
  while found == 0 && !isempty(todo)
    x, at = pop!(todo)
    if x isa Union{Array,Memory}
      isbitstype(eltype(x)) && continue
      for i in eachindex(x)
        isassigned(x, i) && meet(x[i], at, "[$i]")
      end
    else
      for i in 1:nfields(x)
        isdefined(x, i) && meet(getfield(x, i), at, ".$(fieldname(typeof(x), i))")
      end
    end
  end
  found == 0 && return nothing
  way = String[]
  while found != 0
    found, name = steps[found]
    pushfirst!(way, name)
  end
  join(way)
end

export find_task
