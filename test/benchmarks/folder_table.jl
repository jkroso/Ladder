# KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/folder_table.jl [files] [mixed]
@use "../../main" => K
@use "../drive" drive middle
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px frame_stats
using Statistics, Printf

function report(label, action)
  runs = [@timed action(i) for i in 1:17][3:end]
  times = [1000r.time for r in runs]
  @printf("%-18s median %7.3f ms   p95 %7.3f ms   %9d bytes\n",
          label, median(times), quantile(times, 0.95), median(r.bytes for r in runs))
  flush(stdout)
end

# Large in-memory listings isolate the cost of the title from disk access.
# Batch reads because a single cache hit can take less than one clock tick.
function subtitle_reads(t)
  bytes = 0
  for _ in 1:100
    bytes += sizeof(K.holds_words(t))
  end
  bytes
end

function folder_subtitles()
  for n in (1000, 10_000, 100_000)
    t = K.FolderTable(items=[K.FolderItem(folder=i % 20 == 0) for i in 1:n], bytes=300n)
    @assert subtitle_reads(t) == 100 * sizeof(K.holds_words(t))
    runs = [@timed subtitle_reads(t) for _ in 1:31]
    @printf("%6d items, subtitle   median %7.3f μs   %.1f bytes per read\n",
            n, median(r.time for r in runs) * 1e4, median(r.bytes for r in runs) / 100)
  end
  flush(stdout)
end

function folder_frames(dir, n, mixed)
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  folder = mkdir(joinpath(dir, "notes"))
  extensions = mixed ? ("md", "jl", "jpg", "txt", "pdf", "json", "csv", "zip") : ("md",)
  paths = [touch(joinpath(folder, "Project notes $i." * extensions[mod1(i, length(extensions))])) for i in 1:n]
  e = K.build_editor(first(paths))
  w = Window(e, size=(1200px, 800px))
  d = drive(w, frames=1, slide=false)
  try
    K.open!(e, folder)
    d.frames(3)
    @assert K.wait_calcs!(e)
    t = e.nodes[(:folder_table, folder)]
    t.every = true
    d.frames(3)
    @assert length(t.shown) == n
    point(i) = middle(t.rows[(:item, t.shown[i])])
    println(n, " files, Show More")
    report("row metadata", _ -> foreach(i -> K.folder_item_row(t, e, t.view_items[i]), t.laid))
    report("idle", _ -> d.frames())
    report("hover", i -> d.at(point(3 + i % 2)))
    function scroll(step)
      e.scroll.offset += step
      d.frames()
      s = frame_stats(w)
      (; s.describe, s.layout, s.draw, s.elements, s.dirty_area, s.scroll_blitted)
    end
    report("scroll", _ -> scroll(84px))
    e.scroll.offset = 0px
    d.frames(3)
    d.press(point(2))
    report("drag selection", i -> d.at(point(7 + i % 2)))
    @assert t.band && t.chosen == Set(t.shown[2:8])
    d.release()
    println(length(t.rows), " rows retained")
    empty!(t.chosen)
    for step in (8px, 84px)
      e.scroll.offset = 600px
      d.frames(3)
      runs = [@timed scroll(step) for i in 1:33][3:end]
      med(key) = median(getproperty(r.value, key) for r in runs)
      @printf("%s scroll   %.3f ms   %.3f describe   %.3f layout   %.3f draw   %.0f elements   %.1f%% painted   %d/%d blits\n",
              step, median(1000r.time for r in runs), med(:describe), med(:layout), med(:draw),
              med(:elements), 100med(:dirty_area), count(r -> r.value.scroll_blitted, runs), length(runs))
    end
    e.scroll.offset = 0px
    d.frames(3)
    K.rename!(e, first(t.shown), at=:table)
    d.frames(2)
    e.scroll.offset = (n - 50) * K.PAGE_ROW_H
    d.frames(2)
    report("rename + scroll", _ -> scroll(8px))
    @assert w.focus === K.renamer(e)
    println(length(t.laid), " rows in the main layout during rename")
  finally
    close(w)
  end
end

folder_subtitles()
mktempdir(dir -> folder_frames(dir, isempty(ARGS) ? 1000 : parse(Int, first(ARGS)), "mixed" in ARGS))
