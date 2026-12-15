# From the repository root, run with
# KIP_FROZEN=1 julia -O0 --project=. test/benchmarks/source_layout.jl
@use "../../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "../drive" drive
using Statistics

function report(label, fn, samples=15)
  fn()
  runs = [@timed fn() for _ in 1:samples]
  ms = round(median(x.time for x in runs) * 1000, digits=3)
  println(label, "  ", ms, " ms  ", Int(median(x.bytes for x in runs)), " bytes allocated")
end

function source_layout()
  dir = mktempdir()
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  path = joinpath(dir, "probe.jl")
  cp("pdf/view.jl", path)
  e = K.build_editor(path)
  w = Window(e, size=(1200px, 800px))
  d = drive(w, frames=1)
  try
    d.frames(3)
    K.focus(e)
    e.buf.caret = e.buf.anchor = (10, 0)
    d.frames(2)
    for wrap in (false, true)
      e.wrap = wrap
      empty!(e.flows)
      d.frames(3)
      lines = e.buf.lines
      retained() = Base.summarysize((lines, e.layout, e.flows)) - Base.summarysize(lines)
      println("wrap = ", wrap, "  initial bytes = ", retained())
      report("layout", () -> (empty!(e.flows); K.layout!(e)))
      report("steady frame", () -> d.frames(1))
      steps = ceil(Int, K.num(last(e.layout).top) / 650)
      report("scroll frame", () -> (e.scroll.offset += 650px; d.frames(1)), steps)
      @assert last(e.shown) == length(lines)
      println("bytes after scroll = ", retained(), "  last row shown = ", last(e.shown))
      e.scroll.offset = 0px
      d.frames(2)
      report("type and delete", () -> (d.typed("a"); d.key(Keys.backspace)))
      report("first frame with empty layout cache", () -> (empty!(e.flows); d.frames(1)))
      width = e.width
      report("resize and restore", () -> (K.layout!(e, width / 2); K.layout!(e, width)))
      report("jump to last row and back", () -> begin
        e.scroll.offset = last(e.layout).top
        d.frames(1)
        e.scroll.offset = 0px
        d.frames(1)
      end)
    end
  finally
    close(w)
  end
end
source_layout()
