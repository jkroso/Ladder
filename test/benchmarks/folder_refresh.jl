# KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/folder_refresh.jl
@use "../../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px
using Statistics, Printf

function folders(dir, count)
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  folder = mkdir(joinpath(dir, "folder"))
  for i in 1:count
    touch(joinpath(folder, "Notes $i.md"))
  end
  e = K.build_editor(joinpath(folder, "Notes 1.md"))
  t = K.FolderTable(path=folder)
  w = Window(e, size=(1200px, 800px))
  was = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    for cold in (true, false)
      work, total = Float64[], Float64[]
      for i in 1:13
        cold && empty!(t.kindof)
        t.read = 0.0
        started = time_ns()
        elapsed = @elapsed K.folder_items!(e, t; defer=true)
        if t.pending !== nothing
          @assert K.wait_calcs!(e)
          elapsed += @elapsed K.folder_items!(e, t; defer=true)
        end
        @assert t.pending === nothing && length(t.items) == count
        i <= 2 && continue
        push!(work, elapsed * 1000)
        push!(total, (time_ns() - started) / 1e6)
      end
      @printf("%d files, %s   UI median %.3f ms   p95 %.3f ms   settled %.3f ms\n",
        count, cold ? "new" : "refresh", median(work), quantile(work, 0.95), median(total))
    end
  finally
    K.PAGE_ASYNC[] = was
    close(w)
  end
end

mktempdir(dir -> folders(dir, isempty(ARGS) ? 1000 : parse(Int, first(ARGS))))
