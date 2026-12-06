# Tests for a folder's own theme, in folders/folder_theme.jl: the line
# `theme: night` in the front matter of a folder's page, `.ladder`, gives the
# windows in that folder, and in each folder in it, those colours. The palette's
# Theme command and the folder's menu write that line. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/folder_theme_test.jl`. They draw a
# window that isn't on the screen, so the menus are the ones that Ladder draws.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/URI.jl/FSPath" FSPath
@use "./drive" drive middle

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.Folders.FILE[] = joinpath(dir, "home-list")
K.Folders.PAGE[] = () -> joinpath(dir, "ignored-files.md")

# notes has a theme of its own. notes/work has none, so it has the theme of notes. notes/work/late has its own.
const notes = mkpath(joinpath(dir, "notes"))
const work = mkpath(joinpath(notes, "work"))
const late = mkpath(joinpath(work, "late"))
const plain = mkpath(joinpath(dir, "plain"))
for (folder, name) in ((notes, "a.md"), (work, "b.md"), (late, "c.md"), (plain, "d.md"))
  write(joinpath(folder, name), "# $(name)\n\nThe colours are !`page_theme()`.\n")
end
page(folder) = joinpath(folder, ".ladder")
write(page(notes), "---\ntheme: night\n---\n")
write(page(late), "+++\ntheme = \"Paper\"\n+++\n")

const e = K.build_editor(joinpath(plain, "d.md"))
e.panel && K.toggle_panel!(e)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, key) = drive(w, frames=3, latest=true)
frames()

"Show the page at `path` in the window"
go!(path) = (K.open!(e, path); frames())
"The menu that Ladder drew, or nothing"
menu() = (ps = [p for p in popups(w) if p.key == :menu]; isempty(ps) ? nothing : only(ps).content)
"Choose the item called `name` in the menu that Ladder drew, with ↓ and Return"
choose(name) = (m = menu(); foreach(_ -> key(Keys.down), 1:findfirst(==(name), m.items)); key(Keys.enter))
right_click(place) = (at(place); onkey(w, KeyPress{Keys.mouse_right}(0, w)); frames())

@testset "a folder's page gives the folder and each folder in it its theme" begin
  @test K.own_theme(notes) == :night && K.own_theme(work) === nothing && K.own_theme(late) == :paper
  @test K.theme_from(notes) == (notes, :night)
  @test K.theme_from(work) == (notes, :night)          # the nearest folder up with a theme
  @test K.theme_from(late) == (late, :paper)           # TOML, and in capitals, counts too
  @test K.theme_from(late * "/") == (late, :paper)
  @test K.theme_from(plain) === nothing && K.theme_from("notes") === nothing   # a path that isn't whole has none
  # A theme that isn't Sepia, Paper or Night is none
  odd = mkpath(joinpath(plain, "odd"))
  write(page(odd), "---\ntheme: purple\n---\n")
  @test K.own_theme(odd) === nothing && K.theme_from(odd) === nothing
  rm(odd, recursive=true)
end

@testset "the line of the theme in a folder's page" begin
  @test K.with_theme_line("", :night) == "---\ntheme: night\n---\n"
  @test K.with_theme_line("---\ntheme: night\n---\n", nothing) == ""
  @test K.with_theme_line("---\ntheme: night\n---\n", :paper) == "---\ntheme: paper\n---\n"
  # Other lines of the front matter, and the text after it, stay
  @test K.with_theme_line("---\ntitle: Notes\nTheme: Night\n---\nHello\n", :sepia) == "---\ntitle: Notes\ntheme: sepia\n---\nHello\n"
  @test K.with_theme_line("---\ntitle: Notes\ntheme: night\n---\nHello\n", nothing) == "---\ntitle: Notes\n---\nHello\n"
  kind = "```julia\nLadder.DesktopDirectory\n```\n"
  @test K.with_theme_line(kind, :night) == "---\ntheme: night\n---\n" * kind
  @test K.with_theme_line("---\ntheme: night\n---\n" * kind, nothing) == kind
  @test K.with_theme_line("+++\ntheme = \"paper\"\n+++\n", :night) == "+++\ntheme = \"night\"\n+++\n"
  # A page whose front matter is new is a page that still says the kind
  @test K.kind_page_written("---\ntheme: night\n---\n" * K.kind_page(K.KindChoice("Desktop", K.DesktopDirectory)))
end

@testset "a window in a folder with a theme has its colours, and the settings stay" begin
  @test e.theme == :sepia && K.theme_shown(e) == :sepia && K.colours.bg == K.SEPIA.bg
  go!(joinpath(notes, "a.md"))
  @test K.theme_shown(e) == :night && e.theme == :sepia
  @test K.colours.bg == K.NIGHT.bg && K.look_key(e) == :night
  # The page's code sees the colours that the window shows
  @test K.run_code(e, "page_theme()")[1] == "Night"
  go!(joinpath(work, "b.md"))
  @test K.theme_shown(e) == :night
  go!(joinpath(late, "c.md"))
  @test K.theme_shown(e) == :paper && K.colours.bg == K.PAPER.bg
  # A folder that the window shows in its page has its own theme too
  go!(late)
  @test K.theme_shown(e) == :paper
  go!(joinpath(plain, "d.md"))
  @test K.theme_shown(e) == :sepia && K.colours.bg == K.SEPIA.bg
end

@testset "the settings' theme changes only the windows with no folder's theme" begin
  go!(joinpath(notes, "a.md"))
  K.theme!(e, :paper)
  frames()
  @test e.theme == :paper && K.theme_shown(e) == :night
  go!(joinpath(plain, "d.md"))
  @test K.theme_shown(e) == :paper
  K.theme!(e, :sepia)
  frames()
  @test K.theme_shown(e) == :sepia
end

@testset "Theme asks where: the folder that the window is in, or everywhere" begin
  go!(joinpath(work, "b.md"))
  # In a folder that has a theme from the folder that it's in, the place is that folder, and Theme starts there
  places = K.choices_for(K.ThemePlace, e)
  @test places == [K.ThemePlace(notes), K.ThemePlace("")] && K.worded.(places) == ["In notes", "Everywhere"]
  @test K.chip_start(K.ThemePlace, e) == K.ThemePlace(notes)
  # Theme in the folder writes the folder's page, and the settings stay
  K.theme!(e, K.ThemePlace(notes), K.Colours(:paper))
  frames()
  @test read(page(notes), String) == "---\ntheme: paper\n---\n" && K.theme_shown(e) == :paper && e.theme == :sepia
  # Everywhere changes the settings' theme. The folder keeps its own, and a toast says so.
  K.theme!(e, K.ThemePlace(""), K.Colours(:night))
  frames()
  @test e.theme == :night && K.theme_shown(e) == :paper && read(page(notes), String) == "---\ntheme: paper\n---\n"
  said = K.said_result(e)
  @test said !== nothing && occursin("Ladder's theme is Night now. notes keeps its own theme, Paper.", first(said))
  K.theme!(e, :sepia)
  # In a folder with no theme, the place is the page's folder, and Theme starts with Everywhere
  go!(joinpath(plain, "d.md"))
  @test K.choices_for(K.ThemePlace, e) == [K.ThemePlace(plain), K.ThemePlace("")]
  @test K.chip_start(K.ThemePlace, e) == K.ThemePlace("")
  # A page's own code changes the theme of the place that the window is in
  K.run_code(e, "page_theme!(\"Paper\")")
  frames()
  @test e.theme == :paper && !isfile(page(plain))
  K.theme!(e, :sepia)
  go!(joinpath(work, "b.md"))
  K.run_code(e, "page_theme!(\"Night\")")
  frames()
  @test e.theme == :sepia && K.own_theme(notes) == :night && K.theme_shown(e) == :night
end

@testset "the arrows of the palette show colours in the window and write nothing" begin
  go!(joinpath(work, "b.md"))
  was = read(page(notes), String)
  @test K.look_of(e, Val(:theme)) == :night
  K.look!(e, Val(:theme), K.theme!, e, K.ThemePlace(notes), K.Colours(:paper))
  frames()
  @test K.theme_shown(e) == :paper && K.colours.bg == K.PAPER.bg && read(page(notes), String) == was && e.theme == :sepia
  K.put_look!(e, Val(:theme), :night)
  frames()
  @test K.theme_shown(e) == :night && read(page(notes), String) == was
end

@testset "a folder with no page gets one for its theme, and loses it with the theme" begin
  @test !isfile(page(plain))
  K.folder_theme!(plain, :night)
  @test read(page(plain), String) == "---\ntheme: night\n---\n"
  go!(joinpath(plain, "d.md"))
  @test K.theme_shown(e) == :night
  K.folder_theme!(plain, nothing)
  frames()
  @test !isfile(page(plain)) && K.theme_shown(e) == :sepia
  # A page that gives the folder a kind keeps it
  kind = "Ladder shows this folder as a kind of its own: Notes.\n\n```julia\nLadder.NotesDirectory\n```\n"
  write(page(plain), kind)
  K.folder_theme!(plain, :paper)
  @test read(page(plain), String) == "---\ntheme: paper\n---\n" * kind
  K.folder_theme!(plain, nothing)
  @test read(page(plain), String) == kind
  rm(page(plain))
end

@testset "Show Folder As keeps the folder's theme" begin
  folder() = K.FS.get(FSPath(plain))
  K.folder_theme!(plain, :night)
  notes_kind = only(filter(k -> k.name == "Notes", K.choices_for(K.KindChoice, e)))
  Base.invokelatest(K.show_folder_as!, e, folder(), notes_kind); frames()
  @test read(page(plain), String) == "---\ntheme: night\n---\n" * K.kind_page(notes_kind)
  Base.invokelatest(K.show_folder_as!, e, folder(), only(filter(k -> k.name == "Plain", K.choices_for(K.KindChoice, e)))); frames()
  @test read(page(plain), String) == "---\ntheme: night\n---\n"
  K.folder_theme!(plain, nothing)
  @test !isfile(page(plain))
end

@testset "a page of the settings has the settings' theme, wherever its folder is" begin
  go!(joinpath(notes, "a.md"))
  @test K.theme_shown(e) == :night
  # A folder with a theme of its own whose pages are pages of the settings, as an extension can add
  K.SETTINGS_FOLDERS[:notes_test] = notes
  try
    frames()
    @test K.theme_shown(e) == :sepia && K.window_theme(e) === nothing
    @test K.choices_for(K.ThemePlace, e) == [K.ThemePlace("")]
  finally
    delete!(K.SETTINGS_FOLDERS, :notes_test)
  end
  frames()
  @test K.theme_shown(e) == :night
end

@testset "a folder's menu has Theme, with a tick by the folder's own" begin
  @test K.theme_item(notes) == ("Theme" => ["Sepia", "Paper", "Night", "Same as Everywhere"])
  @test K.theme_item(work) == ("Theme" => ["Sepia", "Paper", "Night", "Same as notes"])
  @test K.theme_ticked(notes) == 3 && K.theme_ticked(work) == 4
  @test any(i -> i isa Pair && first(i) == "Theme", K.file_menu(work)) && !any(i -> i isa Pair, K.file_menu(joinpath(work, "b.md")))
  # Several folders chosen together have no Theme
  @test !any(i -> i isa Pair, K.several_menu([work, late]))
  # The menu of the folder of a folder's page, for a right-click where no row is
  go!(work)
  t = e.nodes[(:folder_table, work)]
  r = rect(t)
  right_click((K.num(r.left) + 200, K.num(r.top) + K.num(r.height) + 120))
  @test menu() !== nothing && "Theme  ›" in menu().items
  choose("Theme  ›")
  @test menu() !== nothing && menu().items == ["Sepia", "Paper", "Night", "✓ Same as notes"]
  choose("Paper")
  frames()
  @test K.own_theme(work) == :paper && K.theme_shown(e) == :paper
  right_click((K.num(r.left) + 200, K.num(r.top) + K.num(r.height) + 120))
  choose("Theme  ›")
  @test menu().items == ["Sepia", "✓ Paper", "Night", "Same as notes"]
  choose("Same as notes")
  frames()
  @test !isfile(page(work)) && K.theme_shown(e) == :night
end

close(w)
