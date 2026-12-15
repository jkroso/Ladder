# KIP_FROZEN=1 julia -O0 --project=. test/benchmarks/regions.jl
@use "../../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "../drive" drive
using Statistics

function sample(label, f)
  f()
  runs = [@timed f() for _ in 1:25]
  println(label, "  ", round(median(t.time for t in runs)*1000, digits=3), " ms  ",
          Int(median(t.bytes for t in runs)), " bytes")
  flush(stdout)
end

function regions()
  dir = mktempdir()
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  cp("pdf/view.jl", joinpath(dir, "code.jl"))
  for i in 1:40
    write(joinpath(dir, "$i.md"), "# Section $i\n\nSome **formatted** words.\n")
  end
  write(joinpath(dir, "text.md"), join(["## Section $i\n\nA **paragraph** of *formatted* text and a [link](https://example.com).\n\n- Item $i\n" for i in 1:1500], "\n"))
  for name in ("text.md", "code.jl", "1.md")
    e = K.build_editor(joinpath(dir, name))
    w = Window(e, size=(1200px, 800px))
    d = drive(w, frames=1, slide=false)
    try
      d.frames(3)
      if name == "1.md"
        for i in 2:40
          K.open!(e, joinpath(dir, "$i.md"))
        end
        e.panel || K.toggle_panel!(e)
        while K.opened(e) != 1
          d.frames(1)
        end
        println("tabs ", length(K.tabs(e)))
      end
      K.focus(e)
      e.buf.caret = e.buf.anchor = (3, 0)
      d.frames(3)
      sample("$name layout", () -> K.layout!(e))
      sample("$name idle", () -> d.frames(1))
      sample("$name scroll", () -> (e.scroll.offset += 160px; d.frames(1)))
      e.scroll.offset = 0px
      d.frames(2)
      sample("$name typing pair", () -> (d.typed("a"); d.key(Keys.backspace)))
      K.open_palette!(e)
      d.frames(3)
      sample("$name palette", () -> d.frames(1))
    finally
      close(w)
    end
  end
end
regions()
