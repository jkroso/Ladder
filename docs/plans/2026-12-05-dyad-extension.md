# Dyad Extension (`Dyad.lad`) Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or superpowers:subagent-driven-development) to implement this plan task-by-task.

**Goal:** Build the standalone `Dyad.lad` Ladder extension (at `/Users/jake/Desktop/JuliaLang/Dyad.lad`, symlinked at `~/.kip/repos/jkroso/Dyad.lad`) and register it in Ladder's `KNOWN_EXTENSIONS`, providing a pure-Julia `.dyad` parser, 4-domain standard library, alias-eliminating equation flattener, variable-step TR-BDF2 implicit DAE solver, interactive Skia/SVG schematic canvas with click-to-probe & parameter scrubbing, live waveform plot pane, Split code editor, and full Ladder reactive integration.

**Architecture:**
1. Register `Dyad.lad` in Ladder core's `KNOWN_EXTENSIONS` (`window/startup_page.jl`)—all file-view, embed, syntax, and block hooks already exist in Ladder core.
2. Build a unified `.dyad` compilation pipeline in pure Julia (`ast.jl` → `parse.jl` → `library.jl` → `flatten.jl` → `solver.jl`) where standard library components (`ElectricalComponents`, `ThermalComponents`, `TranslationalComponents`, `RotationalComponents`, `BlockComponents`) and user `relations` equations compile through the exact same residual DAE flattener, union-find alias eliminator, and L-stable TR-BDF2 integrator (zero `eval`/JIT lag, sandbox-safe).
3. Render both `.dyad` files (`FS.File{:dyad}`), ` ```dyad ` Markdown blocks, and ` ```view ` embeds through a shared `DyadView` widget (`layout.jl`, `symbols.jl`, `canvas.jl`, `plot.jl`, `dyad_view.jl`) wired into Ladder via `view.jl` (`__init__()`) and `main.jl` (`start(Ladder)`).

**Tech Stack:** Pure Julia (Kip `@use`, `Prospects.jl`, `UI.jl`, `Skia`, `MiniFB`, `URI.jl/FS`, `Colors`, `LinearAlgebra`), Ladder's `ext_kit.jl`. Follow `@julia` skill conventions (2-space indent, no `_` prefixes on private functions, concise one-liners, always `--project=/Users/jake/Desktop/JuliaLang/Ladder` when running Julia).

---

### Task 1: Register `Dyad.lad` in Ladder Core & Scaffold `Dyad.lad` Repo

**Files:**
- Modify: `/Users/jake/Desktop/JuliaLang/Ladder/window/startup_page.jl:437-447`
- Modify: `/Users/jake/Desktop/JuliaLang/Ladder/test/extensions_dir_test.jl:127`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/.gitignore`
- Symlink: `~/.kip/repos/jkroso/Dyad.lad -> /Users/jake/Desktop/JuliaLang/Dyad.lad`

**Step 1: Update `test/extensions_dir_test.jl` to expect `"Dyad.lad"`**

In `test/extensions_dir_test.jl` line 127, add `"Dyad.lad"` to the expected `KNOWN_EXTENSIONS` list:
```julia
@test [c.name for c in K.KNOWN_EXTENSIONS] == [
  "Mail.lad", "Media.lad", "X.lad", "Centient.lad", "ArchLang.lad",
  "TSCircuit.lad", "Geo.lad", "Binary.lad", "Beam.lad", "Dyad.lad",
]
```

**Step 2: Run test to verify it fails**

Run: `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/extensions_dir_test.jl`
Expected: FAIL on `KNOWN_EXTENSIONS` comparison.

**Step 3: Add `Dyad.lad` to `KNOWN_EXTENSIONS` in `window/startup_page.jl`**

```julia
  ExtensionChoice("Beam.lad", "github.com/jkroso/Beam.lad", "beams, trusses and frames, with their forces and deflection"),
  ExtensionChoice("Dyad.lad", "github.com/jkroso/Dyad.lad", "physical system schematics & simulation"),
```

**Step 4: Run test to verify it passes**

Run: `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/extensions_dir_test.jl`
Expected: PASS.

**Step 5: Scaffold `Dyad.lad` git repo & Kip symlink**

```bash
mkdir -p /Users/jake/Desktop/JuliaLang/Dyad.lad/test
cd /Users/jake/Desktop/JuliaLang/Dyad.lad && git init
printf ".DS_Store\n*.tmp\n" > /Users/jake/Desktop/JuliaLang/Dyad.lad/.gitignore
mkdir -p ~/.kip/repos/jkroso
ln -sfn /Users/jake/Desktop/JuliaLang/Dyad.lad ~/.kip/repos/jkroso/Dyad.lad
```

**Step 6: Commit both repos**

Commit `window/startup_page.jl` + `test/extensions_dir_test.jl` in `Ladder`, and `.gitignore` in `Dyad.lad`.

---

### Task 2: `.dyad` AST, Parser & Surgical Parameter Rewriter

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/ast.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/parse.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl`

**Step 1: Write the failing test (`Dyad.lad/test/parse_test.jl`)**

Cover:
- Parsing `connector Pin` with potential (`v::Voltage`) and `flow` (`flow i::Current`) declarations.
- Parsing `partial component` and `component` with `extends`, typed & default `parameter`s, `variable`s, child subcomponents (`r = Resistor(R = 100)`, `ElectricalComponents.Capacitor(C = 1e-3)`), `initial` equations/guesses, and `relations` blocks with `connect(a.p, b.n, c.p)` and `der(v) = i / C`.
- Parsing `metadata { "Dyad": { "placement": { "diagram": { "x1": 10, "y1": 20, "x2": 30, "y2": 40 } } } }` and connector hints `{^p}` without error.
- Parsing `analysis StepSim extends TransientAnalysis(stop = 0.05, abstol = 1e-6)` and `model = RC()`.
- Parsing expressions: arithmetic precedence (`+ - * / ^`), unary `-`, parenthesized expressions, function calls (`sin`, `exp`, `ifelse`, `der`), dotted references (`r1.p.v`), and Ladder `${name}` placeholders.
- Error spans: syntax error returns structured `ParseDiagnostic(message, line, col)` without throwing an unhandled exception.
- Surgical parameter rewrite (`rewrite_param(src, span, 250.0)`): replaces only the parameter's literal bytes, preserving comments, whitespace, units/metadata, and adjacent parameters.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl`
Expected: FAIL (`ast.jl` / `parse.jl` missing).

**Step 3: Implement `ast.jl` and `parse.jl`**

- `ast.jl`: `Span(start_byte, end_byte, line, col)`, `ParseDiagnostic`, `DyadExpr` (`NumLit`, `StrLit`, `BoolLit`, `VarRef`, `Placeholder`, `UnaryOp`, `BinOp`, `CallExpr`, `DerExpr`), `ConnectorField`, `ConnectorDef`, `ParamDecl`, `VarDecl`, `SubcompDecl`, `ConnectStmt`, `EqStmt`, `ComponentDef`, `AnalysisDef`, `DyadFileAST`.
- `parse.jl`:
  - Tokenizer supporting `#` and `//` line comments, `"""..."""` docstrings, `"..."` strings, numeric literals (including scientific notation `1e-3`, `2.5e6`), `${ident}` placeholders, identifiers, operators, punctuation, and exact byte/line/col spans.
  - Recursive-descent parser returning `(ast::DyadFileAST, diagnostics::Vector{ParseDiagnostic})`.
  - `rewrite_param(source::AbstractString, span::Span, value::Real)::String` formatting numbers cleanly (e.g. `format_param(value)`) and splicing only `[span.start_byte:span.end_byte]`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `ast.jl`, `parse.jl`, `test/parse_test.jl` in `Dyad.lad`.

---

### Task 3: Built-In 4-Domain Standard Component Libraries

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/library.jl`
- Modify: `/Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl` (add library completeness & lookup tests)

**Step 1: Write failing library lookup tests**

Test:
- `lookup_component("Resistor")` and `lookup_component("ElectricalComponents.Resistor")` resolve to the same `ComponentDef` with pins `p`, `n` and parameter `R`.
- All 5 libraries (`ElectricalComponents`, `ThermalComponents`, `TranslationalComponents`, `RotationalComponents`, `BlockComponents`) parse cleanly via `parse_dyad` and every referenced connector exists in `CONNECTORS`.
- Domain metadata (`symbol_kind`, `domain`, `pin_sides`, `default_probes`) is populated for every built-in component.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl`
Expected: FAIL.

**Step 3: Implement `library.jl`**

Define standard connectors (`Pin`, `Node`, `Flange` translational, `RotationalFlange`, `RealInput`, `RealOutput`) and curated components across all 5 libraries in declarative `.dyad` source parsed once into cached `ComponentDef` dicts (both qualified `Lib.Name` and unqualified `Name`, with domain-aware disambiguation where `Fixed`/`Spring`/`Damper` appear in both Translational and Rotational):
- `ElectricalComponents`: `Ground`, `Resistor`, `Conductor`, `Capacitor`, `Inductor`, `ConstantVoltage`, `StepVoltage`, `SineVoltage`, `VoltageSource`, `CurrentSource`, `Diode` (smooth Shockley with clamping for overflow safety), `VoltageSensor`, `CurrentSensor`, `EMF`.
- `ThermalComponents`: `FixedTemperature`, `PrescribedTemperature`, `FixedHeatFlow`, `PrescribedHeatFlow`, `HeatCapacitor`, `ThermalConductor`, `ThermalResistor`, `ConvectiveResistor`, `BodyRadiation`, `TemperatureSensor`, `HeatFlowSensor`.
- `TranslationalComponents`: `Fixed`, `Mass`, `Spring`, `Damper`, `Force`, `Position`, `PositionSensor`, `VelocitySensor`, `ForceSensor`.
- `RotationalComponents`: `Fixed`, `Inertia`, `Spring`, `Damper`, `Torque`, `IdealGear`, `AngleSensor`, `SpeedSensor`, `TorqueSensor`.
- `BlockComponents`: `Constant`, `Step`, `Ramp`, `Sine`, `Pulse`, `Gain`, `Add`, `Feedback`, `Product`, `Integrator`, `FirstOrder`, `SecondOrder`, `Limiter`, `PID`, `LimPID`.

Include `ComponentVisual` specs (symbol key, pin anchor directions `:left`/`:right`/`:top`/`:bottom`, parameter unit labels, and preferred probe variable).

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `library.jl` and updated tests in `Dyad.lad`.

---

### Task 4: Equation-Graph Flattener & Alias Elimination

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/flatten.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/test/flatten_test.jl`

**Step 1: Write the failing test (`Dyad.lad/test/flatten_test.jl`)**

Test:
- Flattening an RC circuit (`StepVoltage`, `Resistor`, `Capacitor`, `Ground`) resolves parameters, expands `connect(...)` into potential equalities + KCL flow sums, and alias elimination reduces the system cleanly (e.g. `<= 6` active unknowns) while preserving a full lookup table for `c.v`, `r.i`, `src.p.v`, etc.
- Hierarchical composition: a custom `LowPassFilter` component containing `Resistor` + `Capacitor` instantiated inside a top-level `TestBench` flattens recursively with scoped names (`lpf.c.v`).
- `extends` inheritance merges parent parameters, variables, subcomponents, and relations cleanly.
- `${R}` placeholder injection substitutes values from `given::Dict{String,Float64}`.
- Domain mismatch diagnostic: `connect(r.p, m.flange_a)` returns a structured diagnostic naming both domains (`Electrical Pin` vs `Translational Flange`).
- Unknown component / unknown pin returns a structured diagnostic with line number.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/flatten_test.jl`
Expected: FAIL.

**Step 3: Implement `flatten.jl`**

- Build `FlatModel`:
  - `instances::Vector{CompInstance}` (id, type, domain, params with source spans, pins, metadata placement)
  - `nets::Vector{WireNet}` (id, domain, connected `(comp_id, pin_name)` endpoints, net potential variable name)
  - `active_vars::Vector{String}`, `is_diff::BitVector`, `init_vals::Vector{Float64}`
  - `alias_map::Dict{String,AliasRef}` (maps every original scoped variable to `(active_idx, sign, const_val)` or derived expression)
  - `equations::Vector{DyadExpr}` (residual `lhs - rhs = 0` rewritten in terms of `active_vars` and `der(active_var)`)
  - `diagnostics::Vector{ParseDiagnostic}`
- Implement union-find alias elimination on `a = b`, `a = -b`, and `a = const` equations (being careful never to eliminate a variable that appears inside `der(...)` into a constant unless consistent, and propagating `der(alias) → sign * der(rep)`).
- Return `FlatModel` even on partial errors so schematic rendering can still highlight problematic components/nets.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/flatten_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `flatten.jl` and `test/flatten_test.jl` in `Dyad.lad`.

---

### Task 5: Compiled Residual Evaluator & Variable-Step TR-BDF2 DAE Solver

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/solver.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/test/solver_test.jl`

**Step 1: Write the failing analytical benchmark test suite (`Dyad.lad/test/solver_test.jl`)**

Verify numerical accuracy (`atol`/`rtol` ~ `1e-3`) against closed-form analytical solutions across every domain:
1. **Electrical — RC step response:** $R = 1\text{ k}\Omega, C = 1\text{ mF}, V_0 = 5\text{ V}$ → $v_C(t) = 5(1 - e^{-t})$ at $t \in [0, 5]$.
2. **Electrical — Underdamped RLC oscillation:** $R = 1\ \Omega, L = 0.1\text{ H}, C = 0.01\text{ F}, V_0 = 1\text{ V}$ → matches analytical damped sinusoid $\omega_d = \sqrt{1/(LC) - (R/2L)^2}$.
3. **Electrical — Smooth Diode half-wave rectifier:** `SineVoltage` + `Diode` + `Resistor` + `Ground` → positive half-cycles pass, negative half-cycles blocked ($\approx 0$).
4. **Thermal — Lumped RC cooling & nonlinear $T^4$ `BodyRadiation`:**
   - `HeatCapacitor(C=100, T0=350)` + `ThermalConductor(G=10)` + `FixedTemperature(T=300)` → $T(t) = 300 + 50 e^{-0.1 t}$.
   - `FixedHeatFlow(Q=1000)` + `HeatCapacitor` + `BodyRadiation(Gr=5.67e-8)` + `FixedTemperature(T=3)` → settles to $T = (1000 / 5.67\times 10^{-8})^{1/4} \approx 364.4\text{ K}$.
5. **Mechanical — Translational harmonic oscillator & Rotational + EMF motor:**
   - `Mass(m=1)` + `Spring(c=4, s_rel0=1)` + `Fixed` → $s(t) = \cos(2t)$ over multiple periods.
   - `ConstantVoltage` + `Resistor` + `EMF` + `Inertia` + `Damper` → motor angular velocity approaches analytical steady-state $\omega_\infty$.
6. **Control — `BlockComponents` PID feedback loop:** `Step` → `Feedback` → `PID` → `FirstOrder` plant → tracks setpoint with steady-state error $< 0.02$.
7. **Custom `relations` component:** User-defined nonlinear ODE (`der(x) = y`, `der(y) = -x - 0.5*y`) and custom algebraic component wired to standard library parts.
8. **Diagnostics & Guardrails:**
   - Missing `Ground` returns clear singular-system diagnostic without crashing.
   - Non-zero `solve_ms`, `t` strictly increasing, `summary` contains `final`/`min`/`max` for every variable.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/solver_test.jl`
Expected: FAIL.

**Step 3: Implement `solver.jl`**

- Compile each `FlatModel` residual `DyadExpr` into a flat stack-machine / typed bytecode `Op[]` evaluated directly over `(t, y, dy)` `Float64` arrays (zero allocations per residual evaluation, zero `eval`).
- **Consistent IC projection ($t = 0$):** Fix differential states to `init_vals` (and initial `dy` estimates), solve `F(t0, y, dy) = 0` for algebraic unknowns + differential derivatives via damped Newton-Raphson with finite-difference Jacobian (`LinearAlgebra.lu!` with singularity check).
- **TR-BDF2 ($\gamma = 2 - \sqrt{2}$):**
  - Stage 1 (Trapezoidal to $t_n + \gamma h$): $y_{n+\gamma} - y_n = \frac{\gamma h}{2}(y'_n + y'_{n+\gamma})$ solved implicitly via Newton on $F(t_{n+\gamma}, y_{n+\gamma}, y'_{n+\gamma}) = 0$.
  - Stage 2 (BDF-2 to $t_n + h$): $y'_{n+1} = \frac{1}{\omega h}(y_{n+1} - \alpha y_{n+\gamma} - \beta y_n)$ with $d = \frac{1-\gamma}{2-\gamma}$, solved implicitly via Newton on $F(t_{n+1}, y_{n+1}, y'_{n+1}) = 0$.
  - Embedded 3rd-order error estimate controls step size $h$ (`abstol`, `reltol`), clamping $h$ across step discontinuities (e.g. `Step.start_time`).
  - Wall-clock budget (500 ms default) & max-steps cap (10,000), returning partial `SimResult` + warning if hit.
- Reconstruct full trace dictionary via `alias_map` and compute `(final, min, max)` summary stats and default probes.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/solver_test.jl`
Expected: PASS (all analytical benchmarks within tolerance).

**Step 5: Commit**

Commit `solver.jl` and `test/solver_test.jl` in `Dyad.lad`.

---

### Task 6: Schematic Auto-Layout, Vector Symbols & SVG Exporter

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/layout.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/symbols.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/test/layout_svg_test.jl`

**Step 1: Write the failing test (`Dyad.lad/test/layout_svg_test.jl`)**

Test:
- Auto-layout places all components of an RC circuit and a multi-domain thermal/control model with **zero overlapping bounding boxes** and deterministic coordinates.
- Components with `metadata.Dyad.placement` keep their declared coordinates.
- Orthogonal wire router produces valid Manhattan polylines connecting every pin in each `WireNet` and emits junction dots where $\ge 3$ segments meet.
- Hit-testing (`hit_component`, `hit_wire`, `hit_param_label`) accurately selects components, wires, and parameter labels within pixel tolerance.
- `render_svg(layout, sim, palette)` produces well-formed `<svg ...>...</svg>` containing component symbols, labels, wires, and viewBox.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/layout_svg_test.jl`
Expected: FAIL.

**Step 3: Implement `layout.jl` and `symbols.jl`**

- `layout.jl`:
  - `PlacedComponent(id, type, domain, x, y, w, h, pins::Dict{String,Tuple{Float64,Float64}}, param_boxes)`
  - `RoutedWire(net_id, var_name, domain, segments::Vector{Tuple{Float64,Float64,Float64,Float64}}, junctions::Vector{Tuple{Float64,Float64}})`
  - `SchematicLayout(components, wires, bounds)`
  - Layered topological placement (sources → left columns, passive/dynamic → center, sensors/sinks → right, grounds/fixed → bottom rail) with non-overlap spacing, plus orthogonal Manhattan wire routing.
- `symbols.jl`:
  - Shared vector draw commands (`MoveTo`, `LineTo`, `Circle`, `Rect`, `Text`) for IEEE/IEC electrical, thermal, translational, rotational, and signal-block symbols—consumed by both Skia (`draw_symbol!`) and SVG (`svg_symbol`).
  - `render_svg(layout; probed_colors, theme)` and `render_plot_svg(sim, probed; theme)`.

**Step 4: Run test to verify it passes**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/layout_svg_test.jl`
Expected: PASS.

**Step 5: Commit**

Commit `layout.jl`, `symbols.jl`, `test/layout_svg_test.jl` in `Dyad.lad`.

---

### Task 7: Interactive Schematic Canvas & Live Waveform Plot Pane

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/canvas.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/plot.jl`

**Step 1: Implement `canvas.jl` (Interactive Schematic Widget)**

Build `SchematicCanvas <: GeometricUI` (using `Ladder.fit_transform`, `Ladder.pan_viewport!`, `Ladder.zoom_viewport!`, `Ladder.SvgParseCache` from `ext_kit.jl`):
- Renders schematic background, Manhattan wires (tinted with trace color when probed, highlighted on hover), junction dots, Skia domain symbols (or `metadata.Dyad.icon` SVG if provided), component names, and clickable/draggable parameter value badges.
- Mouse interaction:
  - Drag background → pan; ⌘-scroll / pinch → zoom toward cursor; double-click → zoom fit.
  - Click wire → toggles wire's net variable in `probed_vars`.
  - Click component → selects component (invokes `onselect` to jump line in Split mode and shows floating inspector card with editable/scrubbable parameters and clickable probe pills like `c1.v`, `c1.i`).
  - Horizontal drag on a parameter badge (or inspector parameter slider) → smooth scrubbing (coarse by default, fine with `⇧`), live coalesced re-solve at 60 fps, calling `onparam_preview(span, val)` during drag and `onparam_commit(span, val)` once on release for a single undoable source rewrite.

**Step 2: Implement `plot.jl` (Native Skia Live Waveform Plot)**

Build `PlotPane <: GeometricUI`:
- Plots all `probed_vars` from `SimResult` with distinct theme-harmonized trace colors matching probed schematic wires.
- Auto-scales Y axis (with clean SI prefix formatting `m`, `μ`, `k`, `M`) and X axis (`s` / `ms`).
- Hover draws a vertical crosshair and crisp floating readout box showing `t` and exact interpolated values for every probed trace.
- Top legend row shows clickable color chips (`c1.v`, `r1.i`, ...) to remove or solo traces.

**Step 3: Smoke-test `canvas.jl` and `plot.jl` layout/draw**

Add render smoke tests (verifying `describe` + offscreen Skia draw of `SchematicCanvas` and `PlotPane` with a simulated RC circuit) to `test/layout_svg_test.jl` and run:
`julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/layout_svg_test.jl`
Expected: PASS.

**Step 4: Commit**

Commit `canvas.jl`, `plot.jl`, and updated tests in `Dyad.lad`.

---

### Task 8: `DyadView`, Syntax Highlighting, Ladder Registration & End-to-End Tests

**Files:**
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/syntax.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/dyad_view.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/view.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/main.jl`
- Create: `/Users/jake/Desktop/JuliaLang/Dyad.lad/test/integration_test.jl`

**Step 1: Write the failing end-to-end integration test (`Dyad.lad/test/integration_test.jl`)**

Loading Ladder (`@use "../Ladder/main" => K`) and `Dyad.lad` (`start(K)`):
- `.dyad` file (`FS.File{:dyad}`): `K.has_file_view(o) == true`, `K.file_view_label(o)` non-empty, `K.look(path).view == :file`, `K.file_views` returns all 4 levels (`bits ↔ hex ↔ text ↔ file`), `K.file_preview` returns a preview node with component count note.
- ` ```dyad ` Markdown block: registered in `K.BLOCKS["dyad"]`, `K.block_safe == true`, `K.block_names_whole == true`, `K.block_insert("dyad")` returns a valid starter RC circuit, `K.block_html` returns `<svg`.
- Reactive data:
  - `block_tables!` emits simulation trace table (`t`, `c1_v`, ...) and parts table (`Component`, `Type`, ...).
  - `block_names` exposes `c1_v_final`, `component_count`, `sim_stop` and updates when a parameter changes.
  - `${R}` placeholder in a ` ```dyad ` block resolves from page inline sums (`!`R = 2000``) and changes the simulation time constant accordingly.
- ` ```view ` embed: `file_embed`, `embed_names`, `embed_tables`, `embed_html` work for an embedded `.dyad` file.
- Syntax highlighting: `K.tokens("dyad", "component RC\n  parameter R::Resistance = 100\nend")` highlights keywords and types.
- Palette commands: `new_dyad_model`, `export_dyad_svg`, `export_dyad_png`, `export_dyad_csv` registered in `K.COMMANDS`.

**Step 2: Run test to verify it fails**

Run: `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/integration_test.jl`
Expected: FAIL.

**Step 3: Implement `syntax.jl`, `dyad_view.jl`, `view.jl`, and `main.jl`**

- `syntax.jl`: `DYAD_LANGUAGE = Ladder.Language(...)` covering Dyad keywords (`component`, `partial`, `connector`, `analysis`, `extends`, `parameter`, `variable`, `flow`, `relations`, `initial`, `connect`, `metadata`, `end`, `der`, `true`, `false`), domain types, and `#` / `//` comments.
- `dyad_view.jl`:
  - Shared `DyadView <: SemanticUI` managing mode (`:both`, `:schematic`, `:plot`, `:split`), parsed AST, `FlatModel`, `SimResult`, `SchematicLayout`, `probed_vars`, `selected_comp`, last-good fallback on error, SHA-256 simulation cache (`Ladder.lru_cache`), coalesced async/immediate re-solve, Split editable `Buffer` synced bidirectionally, toolbar, and Export (`SVG`, `PNG` via `Ladder.export_svg_png`, `CSV`).
  - `DyadBlock` wrapper implementing Ladder's `BLOCKS` protocol (`reread!`, `block_layout`, `block_names`, `block_names_version`, `block_names_whole`, `block_tables!`, `block_html`, `block_safe`, `block_insert`, `block_outline`, `can_fill`, `page_given` `${name}` resolution).
- `view.jl` (`__init__()`) & `main.jl` (`start(Ladder)`):
  - Registers `BLOCKS["dyad"] = DyadBlock`, `DyadFile = Union{FS.File{:dyad}, FS.File{:DYAD}}`, `has_file_view`, `file_view_label`, `file_preview`, `page_view`, `page_covers`, `page_edited`, `leave_file_view!`, `reload_file_view!`, `file_embed`, `embed_names`, `embed_names_version`, `embed_tables`, `embed_html`, `entry_icon`, `register_language!(("dyad",), DYAD_LANGUAGE)`, and `add_command!` entries.
  - Strictly follows Ladder's `.lad` precompile-cache rules (all global registrations happen in `__init__()` / `start(Ladder)`).

**Step 4: Run all test suites to verify everything passes**

Run in parallel:
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/parse_test.jl`
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/flatten_test.jl`
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/solver_test.jl`
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/layout_svg_test.jl`
- `julia -O0 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Dyad.lad/test/integration_test.jl`
- `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=/Users/jake/Desktop/JuliaLang/Ladder /Users/jake/Desktop/JuliaLang/Ladder/test/extensions_dir_test.jl`

Expected: All PASS.

**Step 5: Final commit**

Commit `syntax.jl`, `dyad_view.jl`, `view.jl`, `main.jl`, `test/integration_test.jl` in `Dyad.lad` and verify clean `git status` in both `Ladder` and `Dyad.lad`.
