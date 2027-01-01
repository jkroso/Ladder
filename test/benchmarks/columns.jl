# KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/columns.jl 60
@use "../../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "../drive" drive
using Statistics, Printf

function measure_columns(label, f)
  f()
  runs = [@timed f() for _ in 1:31]
  times = [1000t.time for t in runs]
  @printf("%-22s median %9.5f ms   p95 %9.5f ms   %9d bytes\n",
          label, median(times), quantile(times, 0.95), median(t.bytes for t in runs))
  for (i, t) in enumerate(runs)
    t.time > 0.012 || continue
    @printf("  sample %2d  %7.2f ms  GC %6.2f ms  compilation %6.2f ms\n",
            i, times[i], 1000t.gctime, 1000t.compile_time)
  end
  flush(stdout)
end

function column_frames(dir)
  n = isempty(ARGS) ? 60 : parse(Int, first(ARGS))
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  path = joinpath(dir, "columns.md")
  write(path, join(("""
    ## Section $i

    ```columns
    2
    ```

    A **paragraph** with *formatted* text and enough words to wrap inside the left column.

    - A short list
    - In the other column

    After section $i.
    """ for i in 1:n), "\n"))
  e = K.build_editor(path)
  w = Window(e, size=(1200px, 800px))
  d = drive(w, frames=1, slide=false)
  try
    d.frames(3)
    K.focus(e)
    e.buf.caret = e.buf.anchor = (1, 0)
    d.frames(3)
    @assert length(K.laid_columns(e).groups) == n
    @assert all(g -> g.tall > 0px, K.laid_columns(e).groups)
    measure_columns("Unchanged layout", () -> K.layout!(e))
    measure_columns("Idle frame", () -> d.frames(1))
    measure_columns("Scroll frame", () -> (e.scroll.offset += 80px; d.frames(1)))
    e.scroll.offset = 0px
    d.frames(3)
    measure_columns("Repeat scroll", () -> (e.scroll.offset += 80px; d.frames(1)))
    s = K.laid_columns(e)
    measure_columns("Look up all lines", () -> count(i -> K.group_for_line(s, i) !== nothing, eachindex(e.buf.lines)))
    measure_columns("Caret within line", () -> begin
      e.buf.caret = e.buf.anchor = e.buf.caret == (7, 0) ? (7, 1) : (7, 0)
      K.layout!(e)
    end)
    measure_columns("Caret between lines", () -> begin
      e.buf.caret = e.buf.anchor = e.buf.caret == (7, 0) ? (12, 0) : (7, 0)
      K.layout!(e)
    end)
    # Include event handling, scroll adjustment, layout and painting.
    e.scroll.offset = 0px
    e.buf.caret = e.buf.anchor = (7, 0)
    d.frames(3)
    d.key(Keys.right)
    @assert e.buf.caret == (7, 1)
    d.key(Keys.left)
    measure_columns("Arrow key + frame", () -> d.key(e.buf.caret == (7, 0) ? Keys.right : Keys.left))
    @assert e.buf.caret == (7, 0)
  finally
    close(w)
  end
end

mktempdir(column_frames)
