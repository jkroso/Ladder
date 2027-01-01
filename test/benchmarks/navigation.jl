# KIP_FROZEN=1 julia -t 4,1 --project=. test/benchmarks/navigation.jl
# Warm work per action. Only the final rows include layout and drawing.
@use "../../main" => K
@use "../../window/finder" finder_tree
@use "../../window/windows" page_load_tick!
@use "../../folders/folder_table" folder_view_items
@use "../drive" drive
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl" px TextInput
using Statistics, Printf

function measure(label, action; prepare=()->nothing, settle=()->nothing)
  times, bytes = Float64[], Int[]
  for i in 1:23
    prepare()
    run = @timed action()
    settle()
    i <= 2 && continue
    push!(times, 1000run.time)
    push!(bytes, run.bytes)
  end
  @printf("%-25s median %7.3f ms   p95 %7.3f ms   %9d bytes\n",
          label, median(times), quantile(times, 0.95), median(bytes))
  flush(stdout)
end

function navigation(dir, n)
  K.SETTINGS_FILE[] = joinpath(dir, "settings")
  K.PLACE_FILE[] = joinpath(dir, "place")
  folder = mkdir(joinpath(dir, "notes"))
  stride = gcd(7919, n) == 1 ? 7919 : 1
  paths = [joinpath(folder, "Project notes $(mod(i*stride, n)).md") for i in 1:n]
  foreach(touch, paths)
  e = K.build_editor(first(paths))
  w = Window(e, size=(1200px, 800px))
  recent = K.state_of(e, K.FinderRecent)
  function settle()
    task = K.page_load_state(e).pending_list_task
    task === nothing || wait(task)
    page_load_tick!(e)
    recent.tree_task === nothing || wait(recent.tree_task)
    finder_tree(e)
  end
  was = K.PAGE_ASYNC[]
  try
    K.PAGE_ASYNC[] = true
    measure("Open finder", () -> K.open_finder!(e); settle)
    @assert length(e.files) == n
    function prepare_listing()
      K.list_files!(e; wait_inline=false)
      task = K.page_load_state(e).pending_list_task
      task === nothing || wait(task)
    end
    measure("Publish sidebar", () -> page_load_tick!(e); prepare=prepare_listing)
    @assert length(e.listed) == n
    field = K.input(e)
    find(q) = (field.text = q; K.matches(e))
    measure("Finder first letter", () -> find("p"); prepare=()->find(""))
    measure("Finder next letter", () -> find("pr"); prepare=()->find("p"))
    @assert length(find("pr")) == n
    measure("Finder refine 12 to 123", () -> find("123"); prepare=()->find("12"))
    items = [K.FolderItem(path=p, object=e.entries[p], when=Float64(i)) for (i,p) in enumerate(paths)]
    t = K.FolderTable(items=items, search=TextInput())
    search(q) = (t.search.text = q; folder_view_items(t))
    for column in (:when, :name)
      t.sort = column
      measure("Folder by $column, type r", () -> search("pr"); prepare=()->search("p"))
      @assert length(search("pr")) == n
      measure("Folder refine 12 to 123", () -> search("123"); prepare=()->search("12"))
    end
    d = drive(w, frames=1, slide=false)
    K.open_finder!(e)
    settle()
    d.frames(3)
    d.typed("p")
    measure("Finder type + frame", () -> d.typed("r"); prepare=()->begin
      field.text == "pr" && d.key(Keys.backspace)
    end)
    @assert field.text == "pr"
    d.key(Keys.escape)
    K.open!(e, folder)
    d.frames(3)
    @assert K.wait_calcs!(e)
    d.frames(2)
    table = e.nodes[(:folder_table, folder)]
    d.typed("p")
    measure("Table type + frame", () -> d.typed("r"); prepare=()->begin
      K.search_text(table) == "pr" && d.key(Keys.backspace)
    end)
    @assert K.search_text(table) == "pr" && length(table.shown) == min(n, K.FOLDER_ROWS_FIRST)
  finally
    K.PAGE_ASYNC[] = was
    close(w)
  end
end

mktempdir(dir -> navigation(dir, isempty(ARGS) ? 4000 : parse(Int, first(ARGS))))
