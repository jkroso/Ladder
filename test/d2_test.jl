# Tests of reading D2 code, its picture, and changing it where it's drawn: see
# d2/parse.jl, d2/picture.jl and d2/edits.jl. They need no window. Run them with
# `julia -O0 --project=. test/d2_test.jl`.

@use Test: @test, @testset
@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid/picture" Picture Problem Pen Shape Stroke Words Part
@use "github.com/jkroso/UI.jl/Interface/Semantic/Mermaid" => MM
@use "../d2/parse" parse_d2 container cut line_of wanted_names
@use "../d2/picture" d2_picture
@use "../d2/edits" d2_said d2_reword d2_tools d2_use d2_flow written removed

const pen = Pen("Helvetica", 13.0)
words(p::Picture) = [w.text for w in p.items if w isa Words]
kinds(p::Picture) = [s.kind for s in p.items if s isa Shape]
ids(code) = [s.id for s in parse_d2(code).shapes]
edges(code) = [(e.from, e.to, e.label) for e in parse_d2(code).edges]

@testset "reading" begin
  code = """
  # comment
  direction: right
  vars: { region: ap-southeast-2 }
  web: Web app
  cloud: AWS \${region} {
    api: API { shape: hexagon }
    db: Postgres {
      shape: cylinder
      style.fill: "#e0f0ff"
    }
    api -> db: reads
    api -> _.web: pushes
  }
  web -> cloud.api: HTTPS {style.stroke-dash: 3}
  users: {
    shape: sql_table
    id: int {constraint: primary_key}
    name: string
  }
  cloud.db -> users.id
  a -> b -> c: chain; x <-> y
  (a -> b)[0].style.stroke: red
  Title: |md # Hello **world** | { near: top-center; shape: text }
  """
  d = parse_d2(code)
  @test isempty(d.problems)
  @test d.direction == "right"
  @test ids(code) == ["web", "cloud", "cloud.api", "cloud.db", "users", "a", "b", "c", "x", "y", "title"]
  s(id) = d.shapes[d.index[id]]
  @test s("cloud").label == "AWS ap-southeast-2" && container(d, "cloud") && !container(d, "web")
  @test s("cloud.api").shape == "hexagon" && s("cloud.api").label == "API" && s("cloud.api").parent == "cloud"
  @test s("cloud.db").style["fill"] == "#e0f0ff"
  @test s("users").rows == [("id", "int", "primary_key"), ("name", "string", "")]
  @test s("title").label == "Hello world" && s("title").meta["near"] == "top-center" && s("title").label_at |> !isempty
  @test edges(code) == [("cloud.api", "cloud.db", "reads"), ("cloud.api", "web", "pushes"), ("web", "cloud.api", "HTTPS"),
                        ("cloud.db", "users", ""), ("a", "b", "chain"), ("b", "c", "chain"), ("x", "y", "")]
  @test d.edges[3].style["stroke-dash"] == "3"
  @test d.edges[5].style["stroke"] == "red" && !haskey(d.edges[6].style, "stroke")
  @test (d.edges[7].src, d.edges[7].dst) == (:arrow, :arrow)
  # Names don't care about case, and the label keeps it
  @test ids("API -> Db\napi.shape: circle") == ["api", "db"] && parse_d2("API -> Db\napi.shape: circle").shapes[1].shape == "circle"
  # Quoted names, and a label in quotes with a # in it
  let d = parse_d2("\"my box\": \"A # B\"\n'other' -> \"my box\"")
    @test [s.label for s in d.shapes] == ["A # B", "other"] && edges("\"my box\": \"A # B\"\n'other' -> \"my box\"") == [("other", "my box", "")]
  end
  # A class gives its shape and style to the shapes that name it
  let d = parse_d2("classes: { svc: { shape: hexagon; style.fill: red } }\na.class: svc\nb: { class: svc; shape: circle }")
    @test d.shapes[1].shape == "hexagon" && d.shapes[1].style["fill"] == "red" && d.shapes[2].shape == "circle"
  end
  # What can't be read says where
  @test parse_d2("a: {\n  b\n").problems == [(1, "This { has no } to close it")]
  @test parse_d2("a -> b\n}").problems == [(2, "This } closes nothing")]
  @test !isempty(parse_d2("a: \"open").problems)
  # Layers and globs are read past
  @test ids("a\nlayers: { x: { b -> c } }\n*.style.fill: red") == ["a"]
  # ${name} that the code doesn't give is a name that the page can give
  @test wanted_names("vars: {a: 1}\nx: \${a} and \${rps} and \${rps}") == ["rps"]
  @test parse_d2("x: \${rps} req/s"; given=Dict("rps" => "120")).shapes[1].label == "120 req/s"
end

@testset "picture" begin
  p = d2_picture("direction: right\nweb -> api: HTTPS\napi: API {shape: hexagon}\ncloud: { db: DB {shape: cylinder} }\napi -> cloud.db", pen)
  @test p isa Picture && p.w > 0 && p.h > 0
  @test kinds(p) == [:rect, :rect, :hexagon, :cylinder]   # the container first, then the shapes
  @test Set(words(p)) == Set(["HTTPS", "web", "API", "cloud", "DB"])
  @test [(pt.kind, pt.key) for pt in p.parts] == [(:box, "web"), (:box, "api"), (:box, "cloud.db"), (:line, 1), (:line, 2), (:group, "cloud")]
  # Going right, the shapes are in a row
  web, api = p.parts[1].box, p.parts[2].box
  @test api[1] > web[1] + web[3] && abs((api[2] + api[4] / 2) - (web[2] + web[4] / 2)) < 1
  # Each shape that D2 has gets drawn
  for (shape, kind) in ("person" => :person, "cloud" => :cloud, "queue" => :queue, "page" => :page, "document" => :document,
                        "package" => :package, "step" => :step, "callout" => :callout, "stored_data" => :stored_data,
                        "oval" => :circle, "circle" => :circle, "diamond" => :diamond, "parallelogram" => :lean_right)
    @test kind in kinds(d2_picture("x: X {shape: $shape}", pen))
  end
  @test isempty(kinds(d2_picture("x: Just words {shape: text}", pen))) && words(d2_picture("x: Just words {shape: text}", pen)) == ["Just words"]
  # A table has a header and a row for each column
  t = d2_picture("users: {shape: sql_table; id: int {constraint: primary_key}; name: string}", pen)
  @test words(t) == ["users", "id", "int", "PK", "name", "string"]
  # A colour that the code gives is that colour; the rest are the page's
  styled = d2_picture("a: {style.fill: \"#ff0000\"; style.stroke-dash: 3}", pen)
  @test styled.items[1].fill != :node && styled.items[1].dash == :dashed
  # A title near the top is over the diagram
  titled = d2_picture("title: Plan {shape: text; near: top-center}\na -> b", pen)
  title_part = titled.parts[findfirst(pt -> pt.key == "title", titled.parts)]
  @test all(pt -> pt.key == "title" || pt.box[2] > title_part.box[2] + title_part.box[4] - 1, titled.parts)
  # Code that can't be read is a Problem with its line
  wrong = try d2_picture("a: {", pen); nothing catch e; e end
  @test wrong isa Problem && wrong.line == 1
  @test d2_picture("", pen) isa Picture
end

@testset "the Mermaid component draws D2" begin
  MM.KINDS["d2"] = d2_picture
  @test MM.diagram("a -> b"; language="d2") isa Picture
  @test MM.diagram("a -> b") isa Problem   # without its language it's not a kind that Mermaid knows
  m = MM.Mermaid("a -> b"; language="d2")
  @test MM.kind(m) == "d2"
end

@testset "changing" begin
  code = "direction: right\n# the web\nweb: Web app\napi\nweb -> api: calls\ndb: { shape: cylinder }\napi -> db\n"
  @test d2_said(code, :box, "web") == "Web app" && d2_said(code, :box, "api") == "api" && d2_said(code, :line, 1) == "calls"
  # A label is changed where it's written, and given where the shape is first named alone
  @test d2_reword(code, :box, "web", "Website") == replace(code, "web: Web app" => "web: Website")
  @test d2_reword(code, :box, "api", "API") == replace(code, "\napi\n" => "\napi: API\n")
  @test d2_reword(code, :box, "db", "Postgres") == replace(code, "db: { shape" => "db: Postgres { shape")
  @test d2_reword(code, :line, 1, "reads; writes") == replace(code, "calls" => "\"reads; writes\"")
  @test d2_reword(code, :line, 2, "SQL") == replace(code, "api -> db\n" => "api -> db: SQL\n")
  @test d2_reword(code, :line, 1, "") == replace(code, "web -> api: calls" => "web -> api")
  # Tools
  @test [t.name for t in d2_tools(code, :box, "web")] == [:add, :join, :shape, :fill, :delete]
  @test [t.name for t in d2_tools(code, :none, nothing)] == [:add, :way]
  new, picked, typing = d2_use(code, :add, :box, "web", nothing)
  @test endswith(new, "shape1: New shape\nweb -> shape1\n") && picked == (:box, "shape1") && typing
  @test d2_use(code, :join, :box, "db", (:box, "web"))[1] == code * "db -> web\n"
  @test d2_use(code, :shape, :box, "web", "person")[1] == code * "web.shape: person\n"
  @test d2_use(code, :shape, :box, "db", "queue")[1] == replace(code, "shape: cylinder" => "shape: queue")
  @test d2_use(code, :fill, :box, "api", "#dbeafe")[1] == code * "api.style.fill: \"#dbeafe\"\n"
  @test d2_use(code, :look, :line, 1, "<->")[1] == replace(code, "web -> api" => "web <-> api")
  @test d2_use(code, :turn, :line, 1, nothing)[1] == replace(code, "web -> api" => "web <- api")
  @test d2_use(code, :dash, :line, 2, nothing)[1] == code * "(api -> db)[0].style.stroke-dash: 4\n"
  @test d2_use(code, :way, :none, nothing, "down")[1] == replace(code, "direction: right" => "direction: down")
  @test d2_use("a -> b", :way, :none, nothing, "left")[1] == "direction: left\na -> b"
  # Taking a shape away takes its lines and its connections, and leaves the rest as written
  @test d2_use(code, :delete, :box, "api", nothing)[1] == "direction: right\n# the web\nweb: Web app\ndb: { shape: cylinder }\n"
  @test d2_use(code, :delete, :line, 1, nothing)[1] == replace(code, "web -> api: calls\n" => "")
  # In a chain, the shapes on each side stay
  @test d2_use("a -> b -> c: x\n", :delete, :box, "b", nothing)[1] == "a; c\n"
  @test d2_use("a -> b -> c: x\n", :delete, :line, 1, nothing)[1] == "a; b -> c: x\n"
  @test d2_use("a -> b -> c -> d\n", :delete, :line, 2, nothing)[1] == "a -> b; c -> d\n"
  # A container goes with what's in it
  boxed = "cloud: {\n  api -> db\n}\nweb -> cloud.api\nweb.shape: person\n"
  @test d2_use(boxed, :delete, :group, "cloud", nothing)[1] == "web.shape: person\n"
  @test d2_use(boxed, :add, :group, "cloud", nothing)[1] == boxed * "cloud.shape1: New shape\n"
  # A new label in a chain of many connections names the connection
  @test d2_reword("a -> b -> c\n", :line, 2, "two") == "a -> b -> c\n(b -> c)[0].label: two\n"
  # Each change can still be read, and draws
  for (tool, kind, key, arg) in [(:add, :none, nothing, nothing), (:delete, :box, "web", nothing), (:turn, :line, 2, nothing)]
    @test d2_picture(d2_use(code, tool, kind, key, arg)[1], pen) isa Picture
  end
  @test d2_flow(code) == :right && d2_flow("a") == :down
  @test written("plain words") == "plain words" && written("a;b") == "\"a;b\"" && written("two\nlines") == "\"two\\nlines\""
  @test removed("a\nb; c\nd", [3:3]) == "a\nc\nd"
end
