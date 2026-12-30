# Tests that Ladder's app build preloads all Bootstrap icons from UI.jl's Icons
# folder so `.lad` extensions (like TSCircuit.lad using "cpu") and live blocks
# never touch UI.jl's build-time Icons directory at runtime.
# Run with `julia -O0 --project=. test/bundled_icons_test.jl`.

using Test, Kip
@use "../app/facts" => Facts
@use "github.com/jkroso/UI.jl/Interface/Semantic/Icon" => UIIcon

@testset "bundled_icons discovers and loads all UI.jl Bootstrap icons" begin
  names = Facts.bundled_icons(UIIcon.icons_dir)
  @test length(names) >= 2000
  @test !("bootstrap-icons" in names)
  # Icons used by `.lad` extensions that were missing from Ladder's manual icon lists
  for ext_icon in ("cpu", "bezier2", "sliders", "file-binary", "ethernet", "box-arrow-up", "ladder")
    @test ext_icon in names
  end
  foreach(UIIcon.load_icon, names)
  for ext_icon in ("cpu", "bezier2", "sliders", "file-binary", "ethernet", "box-arrow-up", "ladder")
    data = UIIcon.icon_cache[ext_icon]
    @test !isempty(data.paths)
  end
end

@testset "app/app.jl preloads all bundled icons and verifies them in self_test" begin
  src = read(Facts.ENTRY_FILE, String)
  @test occursin("Facts.bundled_icons(UIIcon.icons_dir)", src)
  @test occursin("load_icon(\"cpu\")", src)
end
