# KIP_FROZEN=1 julia -O0 --project=. test/folder_rows_test.jl
@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl" px rect frame_stats frame
@use "github.com/jkroso/UI.jl/Interface/abstract" version skipping
@use "./drive" drive middle

mktempdir() do dir
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  folder = mkdir(joinpath(dir, "notes"))
  # Exercise different icons while keeping names the same length for search.
  paths = [touch(joinpath(folder, "Note $(lpad(i, 3, '0'))" * (isodd(i) ? ".md" : ".jl"))) for i in 1:500]
  e = K.build_editor(first(paths))
  w = Window(e, size=(1200px, 800px))
  d = drive(w, frames=2)
  try
    K.open!(e, folder)
    d.frames(3)
    @test K.wait_calcs!(e)
    t = e.nodes[(:folder_table, folder)]
    t.every = true
    d.frames(3)
    row(i) = t.rows[(:item, t.shown[i])]
    @testset "A scroll reuses the overlapping rows and matches a full redraw" begin
      d.at((100, 400))
      for step in (84px, -84px, 8px, -8px, 12px, -12px, 28px, -28px, 96px, -96px)
        e.scroll.offset = 600px
        d.frames(3)
        e.scroll.offset += step
        moved = copy(frame(w))
        @test frame_stats(w).scroll_blitted
        @test frame_stats(w).dirty_area < 0.3
        saved = skipping[]
        try
          skipping[] = false
          @test count(moved .!= frame(w)) == 0
        finally
          skipping[] = saved
        end
      end
      e.scroll.offset = 0px
      d.frames()
    end
    @testset "A drag across an expanded folder keeps offscreen rows out of the layout" begin
      @test length(t.shown) == 500
      d.press(middle(row(2)))
      d.at(middle(row(7)))
      @test t.band && t.chosen == Set(t.shown[2:7])
      @test length(t.rows) < 100
      e.scroll.offset = 100 * K.PAGE_ROW_H
      d.frames()
      @test rect(row(2)) === nothing
      d.at(middle(row(108)))
      @test t.chosen == Set(t.shown[2:108])
      d.at(middle(row(105)))
      d.release()
      @test !t.band && t.chosen == Set(t.shown[2:105])
      @test length(t.rows) < 150
      d.key(Keys.escape)
      d.press(middle(row(108)), Keys.cmd)
      d.at(middle(row(102)))
      d.release(Keys.cmd)
      @test t.chosen == Set(t.shown[102:108])
      d.key(Keys.escape)
      for i in 120:20:480
        e.scroll.offset = i * K.PAGE_ROW_H
        d.frames()
      end
      @test rect(row(490)) !== nothing && length(t.rows) < 275
      e.scroll.offset = 0px
      d.frames()
    end
    @testset "Scrolling far from a rename keeps only the field and nearby rows" begin
      for (i, start, stop) in ((2, 0, 450), (480, 465, 0))
        e.scroll.offset = start * K.PAGE_ROW_H
        d.frames()
        path = t.shown[i]
        K.rename!(e, path, at=:table)
        d.frames()
        field = K.renamer(e)
        d.typed("draft")
        draft = field.text
        @test startswith(draft, "draft")
        y = rect(field).top
        e.scroll.offset = stop * K.PAGE_ROW_H
        d.frames(3)
        @test length(t.laid) < 60 && length(t.rows) < 275
        @test !haskey(t.rows, (:item, t.shown[240])) || rect(row(240)) === nothing
        @test rect(field).top == y + (start - stop) * K.PAGE_ROW_H
        @test w.focus === field && field.text == draft
        e.scroll.offset = start * K.PAGE_ROW_H
        d.frames()
        @test rect(field).top == y && w.focus === field && field.text == draft
        d.key(Keys.escape)
        @test isempty(K.renaming(e, :table)) && isfile(path)
      end
      e.scroll.offset = 0px
      d.frames()
    end
    @testset "A hover reuses the other rows and a search changes the highlights" begin
      d.at(middle(row(2)))
      old = version(row(5))
      @test old > 0
      d.at(middle(row(3)))
      @test version(row(5)) == old
      path = t.shown[5]
      d.typed("n")
      r = t.rows[(:item, path)]
      @test r === row(5) && rect(r) !== nothing
      @test version(r) != old && t.hits[path] == [1]
      bold = version(r)
      d.typed("o")
      @test version(r) != bold && t.hits[path] == [1, 2]
      @test length(t.hits) <= length(t.laid) < length(t.shown)
      far = t.shown[301]
      @test !haskey(t.hits, far)
      e.scroll.offset = 300 * K.PAGE_ROW_H
      d.frames(3)
      @test t.hits[far] == [1, 2]
    end
  finally
    close(w)
  end
end
