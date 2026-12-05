# Dyad Extension Design (`Dyad.lad`)

## Overview

Create a standalone Ladder extension (`Dyad.lad`, located at `/Users/jake/Desktop/JuliaLang/Dyad.lad` and symlinked at `~/.kip/repos/jkroso/Dyad.lad`) that brings **Dyad** (declarative, acausal multi-domain physical system modeling and simulation) into Ladder with an instant, zero-install pure-Julia solver and interactive schematic/plot views:

- **Standalone `.dyad` files** with full Ladder of Abstraction levels (`bits ↔ hex ↔ text ↔ schematic & simulation`), breadcrumb previews, and ` ```view ` embeds (`file_embed`, `embed_names`, `embed_tables`, `embed_html`).
- **Markdown fenced blocks** (` ```dyad `) with inline schematic + live waveform plots, fullscreen mode, sidebar outline entries, HTML SVG export, `${name}` parameter injection from page sums, and live integration with Ladder's sheets, inline sums, and charts.
- **Built-in pure-Julia DAE solver** covering `ElectricalComponents`, `ThermalComponents`, `TranslationalComponents`, `RotationalComponents`, `BlockComponents`, cross-domain couplings, and user-written `relations` equations—running in milliseconds with zero `eval`/JIT latency and clean MIT/BSD licensing.

## 1. Repository Layout & Ladder Core Integration

### `Dyad.lad` Structure

Follows Ladder's `.lad` precompile-cache contract (`main.jl` + `view.jl` with `__init__()`):

```text
Dyad.lad/
├── main.jl           # Entrypoint: exports `start(Ladder)`, loads submodules
├── view.jl           # `__init__()` / `start(Ladder)` registration: BLOCKS, DyadFile, file_embed, syntax, commands
├── ast.jl            # Source spans and AST nodes (`ComponentDef`, `ConnectorDef`, `AnalysisDef`, `DyadExpr`)
├── parse.jl          # Recursive-descent `.dyad` parser and surgical parameter rewrite helpers
├── library.jl        # Built-in Electrical, Thermal, Translational, Rotational & Block standard libraries
├── flatten.jl        # Hierarchy & `extends` expansion, `connect()` conservation laws, alias elimination
├── solver.jl         # Compiled bytecode/AST residual evaluator, consistent IC projection, variable-step TR-BDF2
├── layout.jl         # Metadata-preserving & layered auto-layout placement + orthogonal Manhattan wire routing
├── symbols.jl        # Native Skia + SVG vector component symbols and pin anchors across all 4 domains
├── canvas.jl         # Interactive 2D schematic canvas (pan/zoom, pin/wire hit-testing, hover/selection, scrub)
├── plot.jl           # Native Skia multi-trace waveform plot pane (crosshair, SI ticks, clickable legend)
├── dyad_view.jl      # Shared `DyadView` widget for `.dyad` files, ` ```dyad ` blocks, and ` ```view ` embeds
├── syntax.jl         # Dyad `Language` syntax highlighting definition
└── test/             # Unit, analytical solver benchmark, layout/SVG, and Ladder integration tests
```

### Ladder Core Touchpoint

All required extension hooks (`has_file_view`, `file_view_label`, `file_preview`, `file_embed`, `embed_names`, `embed_names_version`, `embed_tables`, `embed_html`, `register_language!`, `BLOCKS`, `EACH_FRAME`, `add_command!`) already exist in Ladder core. The only core change is registering `Dyad.lad` in `KNOWN_EXTENSIONS` (`window/startup_page.jl`):

```julia
ExtensionChoice("Dyad.lad", "github.com/jkroso/Dyad.lad", "physical system schematics & simulation")
```

### `.dyad` Language Subset (v1)

- **Declarations:** `connector` (potential and `flow` variables), `partial component`, `component` (supporting `extends`, typed/defaulted `parameter`s, `variable`s, child subcomponents such as `r = Resistor(R = 100)` or `ElectricalComponents.Resistor(R = 100)`, and `initial` values/equations).
- **Relations & Wiring:** `relations` blocks containing `connect(a.p, b.n, ...)` (multi-pin nets), `der(x)`, algebraic and nonlinear expressions (`+`, `-`, `*`, `/`, `^`, `sin`, `cos`, `tan`, `exp`, `log`, `sqrt`, `abs`, `min`, `max`, `clamp`, `ifelse`, `tanh`), and `initial` equations.
- **Metadata & Pin Hints:** `metadata { "Dyad": { "placement": ..., "icon": ..., "description": ... } }` and connector annotations (`{^p}`), parsed without error and preserved verbatim during surgical parameter edits.
- **Analysis & Auto-Run:** `analysis Name extends TransientAnalysis(stop = 10.0, ...)` (`start`, `stop`, `abstol`, `reltol`, `model`). When omitted, `Dyad.lad` selects the top-level (last) component in the file/block and auto-runs a default `TransientAnalysis(stop = 10.0)`.

## 2. Standard Component Libraries & Unified Solver

### Built-In Standard Libraries (`library.jl`)

Standard library components are expressed through the same declarative AST as user `.dyad` code (usable qualified or unqualified):

- **Connectors:** Electrical `Pin(v, flow i)`, Thermal `Node(T, flow Q)`, Translational `Flange(s, flow f)`, Rotational `Flange(phi, flow tau)`, and causal signal `RealInput` / `RealOutput`.
- **`ElectricalComponents`:** `Ground`, `Resistor`, `Conductor`, `Capacitor`, `Inductor`, `ConstantVoltage`, `StepVoltage`, `SineVoltage`, `VoltageSource`, `CurrentSource`, `Diode` (smooth exponential Shockley model), `VoltageSensor`, `CurrentSensor`, `EMF` (electrical ↔ rotational coupling).
- **`ThermalComponents`:** `FixedTemperature`, `PrescribedTemperature`, `FixedHeatFlow`, `PrescribedHeatFlow`, `HeatCapacitor`, `ThermalConductor`, `ThermalResistor`, `ConvectiveResistor`, `BodyRadiation` ($G_r(T_a^4 - T_b^4)$), `TemperatureSensor`, `HeatFlowSensor`.
- **`TranslationalComponents`:** `Fixed`, `Mass`, `Spring`, `Damper`, `Force`, `Position`, `PositionSensor`, `VelocitySensor`, `ForceSensor`.
- **`RotationalComponents`:** `Fixed`, `Inertia`, `Spring`, `Damper`, `Torque`, `IdealGear`, `AngleSensor`, `SpeedSensor`, `TorqueSensor`.
- **`BlockComponents`:** `Constant`, `Step`, `Ramp`, `Sine`, `Pulse`, `Gain`, `Add`, `Feedback`, `Product`, `Integrator`, `FirstOrder`, `SecondOrder`, `Limiter`, `PID` / `LimPID`.

### Flattening & Alias Elimination (`flatten.jl`)

1. Recursively expands `extends` chains and child components into dot-scoped variable names (`c1.v`, `r1.i`, `mass.s`), applying parameter overrides and any `${name}` values supplied by Ladder.
2. Expands each `connect(...)` net into potential equalities (`a.v = b.v = ...`) and one Kirchhoff/conservation flow-sum equation (`a.i + b.i + ... = 0`). Unconnected physical pins default to `flow = 0`. Causal `RealOutput → RealInput` connections emit direct scalar equality.
3. **Alias elimination:** Union-find collapses trivial `a = b`, `a = -b`, and `a = const` equations before numerical assembly. A typical 10-component network shrinks from ~60 raw variables to ~8–15 active unknowns, while a reconstruction table preserves read access to every original component variable and pin for probing and plotting.

### Implicit DAE Solver (`solver.jl`)

- **Zero-JIT Residual Evaluator:** Compiles flattened equations into a compact flat instruction/AST evaluator `F(t, y, y') = 0` over `Float64` arrays—no `eval`, instant on edit, and safe for untrusted pages (`block_safe = true`).
- **Consistent IC Projection ($t = 0$):** Seeds differential states from `initial` equations (defaulting to `0.0`, or `293.15` K for thermal nodes where specified) and solves the remaining algebraic constraints with damped Newton-Raphson and finite-difference Jacobians.
- **Variable-Step TR-BDF2 Integrator:** Two-stage L-stable, 2nd-order implicit Runge-Kutta/BDF method ($\gamma = 2 - \sqrt{2}$) with embedded error estimation and adaptive step sizing. Handles stiff multi-domain networks and sharp step inputs cleanly without Trapezoidal ringing.
- **Guardrails:** Singular-Jacobian detection diagnoses missing `Ground`/`Fixed`/`FixedTemperature` references or unsupported higher-index rigid constraints; a per-run step and time budget prevents runaway loops and returns any partial trajectory with a warning banner.

## 3. Interactive Schematic, Live Plot Pane, Probing & Parameter Scrubbing

### Shared `DyadView` Widget (`dyad_view.jl`)

Used for standalone `.dyad` files (`page_covers = true`), fenced ` ```dyad ` blocks (`can_fill = true`, `block_outline`), and ` ```view ` embeds (`file_embed`):

- **View Modes:** **Both** (default: schematic + live plot pane, side-by-side when wide and stacked when narrow) | **Schematic** | **Plot** | **Split** (live editable `.dyad` buffer with syntax highlighting synced bidirectionally with schematic & solver).
- **Toolbar:** Status/timing pill (`6 parts · 1.4 ms` or clickable error badge), stop-time indicator, zoom-fit, **Export…** (`SVG`, `PNG`, `CSV`), and fullscreen toggle for blocks.

### Schematic Layout & Symbols (`layout.jl`, `symbols.jl`, `canvas.jl`)

- **Placement & Routing:** Honors `metadata.Dyad.placement` coordinates when specified; otherwise computes deterministic left-to-right layered auto-layout (sources on the left, dynamic/passive parts in the middle, grounds/sinks right/below) with orthogonal Manhattan wire routing and junction dots at 3+ wire tees.
- **Vector Symbols:** Native Skia domain symbols (IEEE/IEC electrical, thermal, 1D mechanical, signal blocks) rendered in Ladder's active theme palette (`Paper`, `Sepia`, `Night`), with matching SVG emission for export and `block_html`. Custom user components render as labeled boxes with pin stubs (and optionally draw `metadata.Dyad.icon` SVGs via `ext_kit.jl`'s `SvgParseCache`).
- **Navigation:** Reuses `ext_kit.jl` `fit_transform`, `pan_viewport!`, and `zoom_viewport!` (drag background to pan, ⌘-scroll/pinch to zoom, double-click to fit).

### Click-to-Probe & Live Parameter Scrubbing (`canvas.jl`, `plot.jl`)

- **Click-to-Probe:**
  - Clicking a **wire** toggles its net potential ($v$, $T$, $s$, $\phi$, or signal) in the live plot pane and tints the wire in that trace's color.
  - Clicking a **component** selects it (jumping to its source line in Split mode) and opens a compact floating inspector card showing its **parameters** and clickable **probe pills** (`c1.v`, `c1.i`, `r1.P`, etc.).
  - On first open, sensible default traces (sensor outputs, or up to 4 differential state variables) are auto-probed so the plot is immediately populated.
- **Parameter Scrubbing:** Dragging a parameter label on the schematic or in the inspector card scrubs its value (coarse by default, fine with `⇧`), coalesces live re-solves at 60 fps, surgically rewrites only that numeric literal in the `.dyad` source (preserving comments, formatting, and metadata), and commits one undoable edit on release.
- **Built-In Plot Pane (`plot.jl`):** Fast native Skia multi-trace waveform chart with auto-scaled SI-prefixed tick labels, hover crosshair showing exact `(t, value)` readouts for all probed traces, and clickable legend pills to remove or solo traces.

## 4. Reactive Ladder Integration, Error Handling & Testing

### Reactive Data & Commands (`view.jl`, `dyad_view.jl`)

- **`block_tables!` & `embed_tables`:** Contributes two live tables queryable by `chart`, `filter`, and `sheet` blocks:
  1. **Simulation trace table** (`t` + probed/state columns, cleanly resampled to ~250–400 points).
  2. **Parts table** (`Component`, `Type`, `Parameters`, `Final`, `Peak`).
- **`block_names`, `block_names_version`, `block_names_whole = true` & `embed_names`:** Exposes `<var>_final`, `<var>_min`, `<var>_max`, `component_count`, and `sim_stop` to Ladder's inline sums and `sheet` blocks anywhere on the page.
- **Page-to-Dyad Parameter Injection:** `${name}` placeholders in ` ```dyad ` blocks resolve against `page_given` (inline sums and sheets above the block), matching `D2View`.
- **HTML Export & Commands:** `block_html` / `embed_html` embed schematic (and plot) SVGs. `block_insert` adds `"Physical system (Dyad)"` to the Insert menu; palette commands register `new_dyad_model!`, `export_dyad_svg!`, `export_dyad_png!`, and `export_dyad_csv!`.

### Error Handling

- Parse/compile failures dim and retain the last valid schematic while showing line-numbered diagnostics in the toolbar banner (and gutter markers in Split mode).
- Explicit diagnostics for unknown component/pin names, cross-domain pin mismatches, singular Jacobians (missing `Ground`/`Fixed`/`FixedTemperature` or floating subnets), unsupported higher-index rigid constraints, and step/time-budget cutoffs (returning the partial trajectory up to failure).

### Testing Strategy

1. **`Dyad.lad/test/parse_test.jl`:** `.dyad` lexing/parsing (`component`, `extends`, `connect`, `relations`, `metadata`, `analysis`), error spans, and surgical parameter rewrites preserving comments/formatting.
2. **`Dyad.lad/test/solver_test.jl`:** Analytical accuracy benchmarks across all 4 domains + cross-domain + custom `relations`:
   - *Electrical:* RC step ($V(1 - e^{-t/RC})$), underdamped RLC oscillation, voltage divider, smooth diode rectifier.
   - *Thermal:* Lumped thermal RC cooling, nonlinear $T^4$ `BodyRadiation` steady-state equilibrium.
   - *Mechanical & Cross-Domain:* Translational spring-mass-damper ($x_0 \cos\omega t$), rotational `Inertia` + `Damper`, electromechanical `EMF` DC motor.
   - *Control & Custom:* `PID` feedback loop on `FirstOrder` plant; custom `relations` ODE/algebraic component wired to standard library parts.
   - *Diagnostics:* Missing ground, domain mismatch, invalid pin, singular system.
3. **`Dyad.lad/test/layout_svg_test.jl`:** Metadata placement preservation, auto-layout non-overlap, orthogonal wire routing, hit-testing, and SVG output validity.
4. **`Dyad.lad/test/integration_test.jl`:** End-to-end inside Ladder (`.dyad` levels `bits ↔ hex ↔ text ↔ file`, ` ```dyad ` block, ` ```view ` embed, `block_tables!`, `block_names`, `${name}` injection, `block_html`) plus Ladder's `test/extensions_dir_test.jl` verifying `KNOWN_EXTENSIONS`.
