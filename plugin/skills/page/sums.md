# Sums in a line of text

A sum can go in a line of text: a `!`, and then the sum between backticks. The page shows what the sum comes to. A sum that is only a number has a line of dashes under it. The user drags it to change it, or clicks it to type a new number. Each sum that uses its name follows. Use it to explain how numbers depend on each other, in sentences.

```
A wall that is !`l = 16m` long and !`h = 2.4m` high has an area of !`wall_area = l * h`.
Two coats of paint that covers !`per_litre = 16m²` a litre take !`wall_area * 2 / (per_litre / litre)`.
```

- A name of a sum is a Julia name, like `wall_area`. A sum further down the page uses it. A sum can't use a name that comes only further down: it then shows a red mark.
- A sum can use the rows of each sheet above it, with a `_` for each space: `` !`wall_length` ``. A sheet under the sum can use the sum's name, with a space for each `_`. Other blocks above a sum give it names too, and so can another page: see `code.md`.
- A sum can give words: `` !`farm_cost > 2e9USD ? "it needs more than one company" : "one company can pay"` ``.
- The units are those of Units.jl: `m`, `km`, `ft`, `inch`, `s`, `minute`, `hr`, `kg`, `tonne`, `litre`, `kL`, `ML`, `ha`, `kN`, `MN`, `kNm`, `kPa`, `MPa`, `GPa`, `kph`, `rpm`, `kW`, `GW`, `hp`, `kWh`, `TWh`, `kcal`, `V`, `mA`, `Ah`, `kΩ`, `μF`, `mH`, `T` (tesla), `mol`, and money like `USD`, `AUD` and `EUR`. Units that measure the same thing mix, like `12kPa + 5kN/m^2`. Write `5minute`, as `min` is Julia's function, and `50Percent`, not `50%`. A sum converts money at the European Central Bank's rate of the day, like `convert(AUD, 3.43USD)` or `3.43USD in AUD`. A sheet has the same units.
- To show a value in another unit, write `` !`convert(mV, 81mA * 1Ω)` ``. Julia reads `81mA * 1Ω in mV` as a test of whether the value is one of the things in `mV`, so Ladder writes such a sum again with `convert`.
- A cell of a table can hold a sum, and a `chart` of the table draws what the sums show.
- The scripts of a page in a `view` block can read the sums. `ladder.sums` has the value of each sum that gives a name, as a number in SI units: metres, kilograms, seconds and watts. A percentage is a share, so 98% is 0.98, and money is a number of its currency. `ladder.shown` has the text that the page shows for each sum. The page hears the event `sums` each time they change, as while the user drags a number. A script that waits for a module, like one that imports three.js, may find `ladder.sums` there already, so read it at the start too. Use it to draw what the sums describe, like a 3D model.
- The code of a `result` block gets the sums above it too, by their names and with their units: `span` is 70m for !`span = 70m`. The block holds the code, or the name of a Julia file beside the page, and shows what the last line comes to: the bytes of a .glb file as a 3D model, a UI.jl node as itself, a `Video` in a player (see `code.md`), or any other value as text. Ladder runs it again each time the sums change, but makes its functions, types and constants again only when the code changes. A file's code runs in a module of its own, with the sums' names. To get a number in SI units, write `convert(Float64, span)`, which is 70.0. A mass is the exception: Units.jl gives grams, so divide by `kg` instead.
