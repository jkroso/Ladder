# Julia can't save a task in the image of an app. When one is left, it says only
# "Task cannot be serialized", after minutes of compiling. This finds the tasks
# before that, and says what holds each of them.
#
#     find_tasks(modules)   # ["L/player.playing.film.task, which runs play_on"], or an empty list when no global of `modules`, or of a module in one, leads to a task

"""
How to get from a global of one of `modules` to each task, as the names on the
way there, with the function that the task runs. It doesn't look at the things in `but`.
"""
find_tasks(modules; but=()) = begin
  seen = Base.IdSet{Any}()
  foreach(x -> push!(seen, x), but)
  # Each thing to look in, with the place in `steps` of what it was found in
  steps = Tuple{Int,String}[]
  todo = Tuple{Any,Int}[]
  found = Tuple{Task,Int}[]
  meet(x, from, name) = begin
    (!isbits(x) && !(x isa Union{String,Symbol,Module,Type,Method,Core.MethodInstance,Core.CodeInstance,Core.CodeInfo,Core.TypeName,Core.MethodTable,Core.SimpleVector,Expr,BigInt})) || return
    x in seen && return
    push!(seen, x)
    push!(steps, (from, name))
    push!(x isa Task ? found : todo, (x, length(steps)))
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
  while !isempty(todo)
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
  map(found) do (task, at)
    way = String[]
    while at != 0
      at, name = steps[at]
      pushfirst!(way, name)
    end
    "$(join(way)), which runs $(task.code)$(istaskdone(task) ? " and has ended" : "")"
  end
end

export find_tasks
