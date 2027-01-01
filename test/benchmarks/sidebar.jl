# KIP_FROZEN=1 julia --project=. test/benchmarks/sidebar.jl
@use "../../main" => K
@use "../drive" drive
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl" px rect frame_stats
using Statistics, Printf

function sidebar_frames(dir, n)
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  folder = mkdir(joinpath(dir, "notes"))
  paths = [touch(joinpath(folder, "Notes $i.md")) for i in 1:n]
  e = K.build_editor(first(paths))
  w = Window(e, size=(1200px, 800px))
  d = drive(w, frames=1, slide=false)
  try
    d.frames(3)
    K.focus_panel!(e)
    sleep(K.SLIDE_TIME)
    d.frames(3)
    tree = K.file_tree(e)
    @assert rect(tree) !== nothing && length(tree.children) == n
    scroll = K.files_scroll(e)
    function report(label, action)
      runs = [@timed begin
        action()
        s = frame_stats(w)
        (; s.describe, s.layout, s.draw, s.dirty_area, s.scroll_blitted)
      end for _ in 1:13][3:end]
      times = [1000r.time for r in runs]
      med(key) = median(getproperty(r.value, key) for r in runs)
      @printf("%d files, %-12s median %.3f ms   p95 %.3f ms   %d bytes\n",
        n, label, median(times), quantile(times, 0.95), median(r.bytes for r in runs))
      @printf("  %.3f describe   %.3f layout   %.3f draw   %.1f%% painted   %d/%d blits\n",
        med(:describe), med(:layout), med(:draw), 100med(:dirty_area),
        count(r -> r.value.scroll_blitted, runs), length(runs))
    end
    report("down arrow", () -> d.key(Keys.down))
    @assert tree.focused.firstchild.path == e.listed[14]
    report("scroll", () -> (scroll.offset += 140px; d.frames()))
    @assert scroll.offset > 0px
  finally
    close(w)
  end
end

mktempdir(dir -> sidebar_frames(dir, isempty(ARGS) ? 2000 : parse(Int, first(ARGS))))
