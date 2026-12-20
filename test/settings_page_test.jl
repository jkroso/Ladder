# Tests that every control on the settings pages and components page still changes
# its own setting after every `ui` block on the page has run in the shared page
# module. Run with `KIP_FROZEN=1 julia -O0 --project=. test/settings_page_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/UI.jl" RadioGroup Dropdown Checkbox

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.News.FILE[] = joinpath(dir, "news")

const TERM_FIELDS = fieldnames(K.TermSettings)
const TERM_WAS = Tuple(getfield(K.TERM_SETTINGS, f) for f in TERM_FIELDS)
const AUTO_WAS = (K.Update.own().auto, K.Update.extensions().every)
const FRONT_WAS = K.FRONT_WINDOW[]

"Every `ui` block of the Markdown page at `path`, in the order it appears"
ui_blocks(path) = [String(m[1]) for m in eachmatch(r"```ui\n(.*?)```"s, read(path, String))]

"Every node of type `T` inside `x`, including SemanticUI nodes lowered into a GeometricUI's `from`"
find_all(::Type{T}, x, out=T[], seen=IdDict()) where T = begin
  (x === nothing || haskey(seen, x)) && return out
  seen[x] = true
  x isa T && push!(out, x)
  hasproperty(x, :from) && find_all(T, x.from, out, seen)
  if hasproperty(x, :firstchild)
    c = x.firstchild
    while c !== nothing
      find_all(T, c, out, seen)
      c = c.nextsibling
    end
  end
  out
end

"Evaluate every `ui` block of `path` in `e` from top to bottom, returning their nodes"
eval_page(path) = begin
  e = K.build_editor(path)
  e.remember = false
  K.FRONT_WINDOW[] = e
  empty!(K.problems)
  nodes = [K.evaluate(e, code) for code in ui_blocks(path)]
  @test isempty(K.problems)
  e, nodes
end

"Pick choice `i` of a RadioGroup or Dropdown and fire its `onchange` callback"
pick!(control, i::Int) = (control.selected = i; control.onchange(control); control)

try
  @testset "settings.md controls don't clobber each other's choices" begin
    e, nodes = eval_page(K.settings_page("settings.md"))
    radios = reduce(vcat, (find_all(RadioGroup, n) for n in nodes); init=RadioGroup[])
    drops = reduce(vcat, (find_all(Dropdown, n) for n in nodes); init=Dropdown[])

    # Colours RadioGroup (first ui block, must not read a later block's `names`)
    colours = only(find_all(RadioGroup, nodes[1]))
    @test colours.labels == ["Sepia", "Paper", "Night"]
    pick!(colours, 2)
    @test e.theme == :paper
    pick!(colours, 3)
    @test e.theme == :night
    pick!(colours, 1)
    @test e.theme == :sepia

    # Font Dropdown
    font_dd = only(find_all(Dropdown, nodes[2]))
    gi = findfirst(==("Georgia"), font_dd.options)
    @test gi !== nothing
    pick!(font_dd, gi)
    @test e.font == "Georgia"

    # Top bar Dropdown
    bar_dd = only(d for d in drops if "Always" in d.options && "Never" in d.options)
    pick!(bar_dd, findfirst(==("Always"), bar_dd.options))
    @test e.hide_bar == :always

    # Boards and designs Dropdown
    start_dd = only(d for d in drops if "At once" in d.options)
    pick!(start_dd, findfirst(==("At once"), start_dd.options))
    @test e.blocks_start == :at_once

    # Agent Dropdown
    agent_dd = only(d for d in drops if "Claude" in d.options)
    if length(agent_dd.options) >= 2
      pick!(agent_dd, 2)
      @test e.ai == agent_dd.options[2]
    end

    # News retention Dropdown & agent schedule RadioGroup
    days_dd = only(d for d in drops if "A day" in d.options)
    pick!(days_dd, findfirst(==("A day"), days_dd.options))
    @test K.News.keep_days() == 1

    news_rg = only(r for r in radios if "When I ask" in r.labels)
    pick!(news_rg, findfirst(==("When I ask"), news_rg.labels))
    @test K.News.agents() == :asked

    # Extension updates Dropdown (even after an earlier block re-evaluates)
    ext_dd = only(d for d in drops if "Once a week" in d.options)
    K.evaluate(e, first(ui_blocks(K.settings_page("settings.md"))))
    pick!(ext_dd, findfirst(==("Once a week"), ext_dd.options))
    @test e.extension_days == 7.0

    # The sound of each kind of notification: a Dropdown for each, and the sound plays as you choose it
    played = String[]
    K.Notices.player[] = name -> push!(played, name)
    sound_dds = [d for d in drops if "Mac default" in d.options]
    @test length(sound_dds) == length(K.Notices.KINDS) >= 2
    @test all(d -> d.options == K.Notices.sound_choices() && d.selected == 1, sound_dds)
    pick!(sound_dds[1], findfirst(==("Glass"), sound_dds[1].options))
    pick!(sound_dds[2], findfirst(==("None"), sound_dds[2].options))
    @test K.Notices.SOUNDS == Dict(first(K.Notices.KINDS[1]) => "Glass", first(K.Notices.KINDS[2]) => "None") && played == ["Glass", "None"]
    # A box on each kind's line turns it off
    boxes = reduce(vcat, (find_all(Checkbox, n) for n in nodes))
    finished = only(b for b in boxes if b.label == last(K.Notices.KINDS[1]))
    @test finished.checked
    finished.checked = false; finished.onchange(finished)
    @test K.Notices.OFF == Set([first(K.Notices.KINDS[1])])
    # ... and a box that says whether they play while Ladder is in front
    front = only(b for b in reduce(vcat, (find_all(Checkbox, n) for n in nodes)) if occursin("in front", b.label))
    @test front.checked
    front.checked = false; front.onchange(front)
    @test !K.Notices.FRONT_SOUNDS[]
    # The block shows what you chose when it runs again
    again = K.evaluate(e, only(c for c in ui_blocks(K.settings_page("settings.md")) if occursin("notice_kinds", c)))
    @test [d.options[d.selected] for d in find_all(Dropdown, again)][1:2] == ["Glass", "None"]
    @test [b.checked for b in find_all(Checkbox, again)][1:2] == [false, true]
    K.Notices.player[] = nothing
  end

  @testset "code-editor.md, terminal.md, key-bindings.md, and components.md controls work after full page eval" begin
    e, nodes = eval_page(K.settings_page("code-editor.md"))
    radios = reduce(vcat, (find_all(RadioGroup, n) for n in nodes); init=RadioGroup[])
    drops = reduce(vcat, (find_all(Dropdown, n) for n in nodes); init=Dropdown[])
    guide_rg = only(r for r in radios if "92" in r.labels)
    pick!(guide_rg, findfirst(==("92"), guide_rg.labels))
    @test e.guide == 92
    indent_rg = only(r for r in radios if "4 spaces" in r.labels)
    pick!(indent_rg, findfirst(==("4 spaces"), indent_rg.labels))
    @test e.indent == 4
    font_dd = first(drops)
    if length(font_dd.options) >= 2
      pick!(font_dd, 2)
      @test e.code_font == font_dd.options[2]
    end

    e, nodes = eval_page(K.settings_page("terminal.md"))
    radios = reduce(vcat, (find_all(RadioGroup, n) for n in nodes); init=RadioGroup[])
    caret_rg = only(r for r in radios if "Bar" in r.labels)
    pick!(caret_rg, findfirst(==("Bar"), caret_rg.labels))
    @test K.TERM_SETTINGS.caret == :bar
    bell_rg = only(r for r in radios if "Nothing" in r.labels)
    pick!(bell_rg, findfirst(==("Nothing"), bell_rg.labels))
    @test K.TERM_SETTINGS.bell == :none
    lines_rg = only(r for r in radios if "50,000" in r.labels)
    pick!(lines_rg, findfirst(==("50,000"), lines_rg.labels))
    @test K.TERM_SETTINGS.most == 50_000

    e, nodes = eval_page(K.settings_page("key-bindings.md"))
    bundle_rg = only(reduce(vcat, (find_all(RadioGroup, n) for n in nodes); init=RadioGroup[]))
    if length(bundle_rg.labels) >= 2
      pick!(bundle_rg, 2)
      @test e.bundle == bundle_rg.labels[2]
    end

    e, nodes = eval_page(joinpath(K.pages_dir[], "components.md"))
    radios = reduce(vcat, (find_all(RadioGroup, n) for n in nodes); init=RadioGroup[])
    drops = reduce(vcat, (find_all(Dropdown, n) for n in nodes); init=Dropdown[])
    colours = only(r for r in radios if "Paper" in r.labels)
    pick!(colours, 2)
    @test e.theme == :paper
    font_dd = only(d for d in drops if "Menlo" in d.options)
    pick!(font_dd, findfirst(==("Menlo"), font_dd.options))
    @test e.font == "Menlo"
  end
finally
  K.FRONT_WINDOW[] = FRONT_WAS
  empty!(K.Notices.SOUNDS)
  empty!(K.Notices.OFF)
  K.Notices.FRONT_SOUNDS[] = true
  K.Notices.player[] = nothing
  foreach((f, v) -> setfield!(K.TERM_SETTINGS, f, v), TERM_FIELDS, TERM_WAS)
  K.Update.own().auto, K.Update.extensions().every = AUTO_WAS
end
