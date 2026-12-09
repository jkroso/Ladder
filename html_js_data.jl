# On-demand CSS and vanilla JS runtime modules for data, formula, chart, and planning components:
# :formula, :sheet, :spreadsheet, :sum, :table, :form, :save, :sparkline, :chart,
# :board, :calendar, :schedule, :day, :timelog

export DATA_CSS, DATA_JS

# A sheet, as the editor draws it: names at the left of a line, each expression with its chips, and what it comes to at the right
const CSS_SHEET = raw"""
.ld-sheet { display: grid; grid-template-columns: fit-content(40%) minmax(0, 1fr); margin: 1.5em 0; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); font: 300 0.86em/1.7 var(--ld-mono); }
.ld-sheet.ld-wide { grid-template-columns: max-content minmax(0, 1fr); margin-left: calc(-1 * min(var(--names) * 1ch + 24px, max(0px, (100vw - var(--ld-width)) / 2 - 14px))); }
.ld-sheet.ld-wide .ld-sh-name { white-space: pre; }
.ld-sh-row { display: contents; }
.ld-sh-name { padding: 0 12px 0 10px; border-right: 1px solid var(--ld-line); white-space: pre-wrap; min-height: 1.7em; }
.ld-sh-cell { display: flex; align-items: flex-start; gap: 12px; padding: 0 10px 0 12px; min-width: 0; }
.ld-sh-expr { flex: 1; min-width: 0; white-space: pre-wrap; overflow-wrap: break-word; }
.ld-sh-res { flex: none; margin: 0.16em 0; padding: 0 9px; border-radius: 5px; background: var(--ld-chip); line-height: 1.38; white-space: nowrap; }
.ld-sh-bad { color: var(--ld-bad); font-weight: 600; cursor: help; }
.ld-sh-row:first-child > div { padding-top: 7px; }
.ld-sh-row:last-child > div { padding-bottom: 7px; }
.ld-chip { padding: 0.06em 5px; border: 1px solid var(--ld-chip-line); border-radius: 9px; background: var(--ld-chip); -webkit-box-decoration-break: clone; box-decoration-break: clone; }
.ld-tok-comment { color: var(--ld-comment); } .ld-tok-string { color: var(--ld-string); } .ld-tok-number { color: var(--ld-number); }
.ld-tok-keyword { color: var(--ld-keyword); } .ld-tok-call { color: var(--ld-call); } .ld-tok-type { color: var(--ld-type); }
"""

const CSS_SPREADSHEET = raw"""
.ladder-spreadsheet .ld-ss-wrap { overflow-x: auto; border: 1px solid var(--ld-line); border-radius: 0 0 8px 8px; background: var(--ld-surface); }
.ladder-spreadsheet table { width: 100%; border-collapse: collapse; margin: 0; font-family: var(--ld-mono); font-size: 12.5px; }
.ladder-spreadsheet th { background: var(--ld-block); color: var(--ld-dim); font-weight: 600; text-align: center; padding: 4px 8px; min-width: 68px; border: 1px solid var(--ld-line); user-select: none; }
.ladder-spreadsheet th.ld-ss-rn { min-width: 32px; width: 32px; }
.ladder-spreadsheet td { padding: 0; border: 1px solid var(--ld-line); position: relative; }
.ladder-spreadsheet td .ld-ss-cell { display: block; width: 100%; box-sizing: border-box; padding: 5px 8px; min-height: 28px; border: 0; background: transparent; color: var(--ld-ink); font: inherit; outline: none; }
.ladder-spreadsheet td.num .ld-ss-cell { text-align: right; }
.ladder-spreadsheet td.sel { outline: 2px solid var(--ld-accent); outline-offset: -2px; background: var(--ld-hover); }
.ladder-spreadsheet td.err .ld-ss-cell { color: var(--ld-bad); }
.ladder-spreadsheet .ld-ss-fx { flex: 1; min-width: 140px; font-family: var(--ld-mono); }
"""

# The table of a file or of a filter, as the editor draws it: in a card, in the font of a sheet, with no lines between its cells
const CSS_TABLE = raw"""
.ld-data .ld-block-bar { background: none; font-weight: 500; gap: 7px; }
.ld-data .ld-block-bar .ld-icon { color: var(--ld-dim); }
.ld-data .ld-note { color: var(--ld-dim); font-weight: 400; padding-left: 10px; margin-left: 3px; border-left: 1px solid var(--ld-line); }
.ld-data-scroll { overflow-x: auto; }
.ld-data table { width: 100%; margin: 0; border: 0; border-radius: 0; font: 300 13px/1.55 var(--ld-mono); white-space: nowrap; }
.ld-data th { background: none; font-weight: 300; color: var(--ld-dim); border-width: 0 0 1px 0; padding: 3px 14px 4px; cursor: pointer; user-select: none; }
.ld-data td { border: 0; padding: 2px 14px; }
.ld-data tbody tr:nth-child(even) > td { background: none; }
.ld-data tbody tr:first-child > td { padding-top: 6px; }
.ld-data tbody tr:last-child > td { padding-bottom: 8px; }
.ld-data tbody tr:hover > td { background: var(--ld-hover); }
.ld-data .num { text-align: right; }
.ld-data th.asc::after { content: " ▲"; font-size: 8px; vertical-align: 1px; }
.ld-data th.desc::after { content: " ▼"; font-size: 8px; vertical-align: 1px; }
.ld-data > p { margin: 0; padding: 6px 14px 10px; color: var(--ld-dim); }
"""

const CSS_FORM = raw"""
.ladder-form .ld-form-body { border: 1px solid var(--ld-line); border-radius: 0 0 8px 8px; background: var(--ld-surface); padding: 12px 14px; display: grid; gap: 10px; }
.ladder-form .ld-field { display: grid; grid-template-columns: minmax(90px, 140px) 1fr; align-items: center; gap: 10px; }
.ladder-form .ld-field label { font-size: 12.5px; color: var(--ld-dim); font-weight: 500; }
.ladder-form .ld-form-foot { display: flex; align-items: center; justify-content: space-between; gap: 10px; padding-top: 4px; }
.ladder-form .ld-form-msg { font-size: 12px; color: var(--ld-dim); }
@media (max-width: 34em) { .ladder-form .ld-field { grid-template-columns: 1fr; gap: 4px; } }
"""

const CSS_SAVE = raw"""
.ladder-save .ld-save-row { display: flex; align-items: center; justify-content: space-between; gap: 10px; padding: 10px 12px; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); }
.ladder-save .ld-save-desc { margin: 0; font-size: 13px; color: var(--ld-dim); }
"""

const CSS_SPARKLINE = raw"""
.ladder-sparkline { display: inline-flex; align-items: center; vertical-align: middle; cursor: crosshair; }
.ladder-sparkline svg { display: inline-block; overflow: visible; }
"""

# A chart is the editor's own drawing. While the mouse is on a bar or a slice, the others are pale, as in the editor.
const CSS_CHART = raw"""
.ld-chart .ld-mark { transition: opacity 0.12s; }
.ld-chart svg:has(.ld-mark-bar:hover) .ld-mark-bar:not(:hover), .ld-chart svg:has(.ld-mark-slice:hover) .ld-mark-slice:not(:hover) { opacity: 0.4; }
"""

const CSS_BOARD = raw"""
.ladder-board .ld-board-cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 10px; }
.ladder-board .ld-col { background: var(--ld-block); border: 1px solid var(--ld-line); border-radius: 8px; padding: 8px; min-height: 90px; display: flex; flex-direction: column; gap: 6px; transition: background 0.12s, border-color 0.12s; }
.ladder-board .ld-col.over { border-color: var(--ld-accent); background: var(--ld-hover); }
.ladder-board .ld-col-head { font-size: 12px; font-weight: 600; color: var(--ld-dim); display: flex; justify-content: space-between; padding: 2px 4px; }
.ladder-board .ld-card { background: var(--ld-surface); border: 1px solid var(--ld-line); border-radius: 6px; padding: 7px 9px; font-size: 13px; cursor: grab; display: flex; align-items: flex-start; gap: 7px; box-shadow: 0 1px 2px rgba(0,0,0,0.04); }
.ladder-board .ld-card:active { cursor: grabbing; }
.ladder-board .ld-card.done span { text-decoration: line-through; color: var(--ld-dim); }
.ladder-board .ld-card input { margin-top: 2px; accent-color: var(--ld-accent); cursor: pointer; }
.ladder-board .ld-fallback { display: none; }
"""

const CSS_CALENDAR = raw"""
.ladder-calendar .ld-cal-grid { width: 100%; table-layout: fixed; border-collapse: collapse; margin: 0; background: var(--ld-surface); border: 1px solid var(--ld-line); border-top: 0; }
.ladder-calendar .ld-cal-grid th { font-size: 11px; color: var(--ld-dim); padding: 5px; text-align: center; }
.ladder-calendar .ld-cal-grid td { vertical-align: top; height: 74px; padding: 4px 5px; font-size: 12px; border: 1px solid var(--ld-line); }
.ladder-calendar .ld-cal-grid td.out { color: var(--ld-faint); background: color-mix(in srgb, var(--ld-block) 45%, transparent); }
.ladder-calendar .ld-cal-grid td.today { background: var(--ld-hover); }
.ladder-calendar .ld-cal-grid td.picked { outline: 2px solid var(--ld-accent); outline-offset: -2px; }
.ladder-calendar .ld-cal-num { font-weight: 600; font-size: 11.5px; margin-bottom: 3px; }
.ladder-calendar .ld-cal-item { display: block; padding: 1px 4px; margin: 2px 0; border-radius: 4px; background: var(--ld-block); font-size: 11px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; cursor: pointer; }
.ladder-calendar .ld-cal-item.done { opacity: 0.55; text-decoration: line-through; }
.ladder-calendar .ld-cal-item:hover { background: var(--ld-active); }
.ladder-calendar .ld-fallback { display: none; }
"""

# A schedule, as the editor draws it. The colours of its drawing are the page's, so a tick in a to-do box can turn a bar.
const CSS_SCHEDULE = raw"""
.ld-schedule .ld-block-bar { font-weight: 400; font-size: 12px; gap: 6px; }
.ld-schedule .ld-block-bar .ld-icon { color: var(--ld-dim); }
.ld-rule { width: 1px; height: 16px; margin: 0 6px; background: var(--ld-line); }
.ld-sch-body { display: flex; align-items: flex-start; }
.ld-sch-names { flex: none; border-right: 1px solid var(--ld-line); box-sizing: border-box; }
.ld-sch-head { height: 46px; box-sizing: border-box; padding: 0 12px 8px; display: flex; align-items: flex-end; font-size: 11px; color: var(--ld-dim); border-bottom: 1px solid var(--ld-line); }
.ld-sch-task { height: 30px; display: flex; align-items: center; gap: 6px; padding-right: 12px; box-sizing: border-box; font-size: 13px; }
.ld-sch-task span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ld-sch-task .ld-icon { display: none; flex: none; color: var(--ld-string); }
.ld-sch-task.done { color: var(--ld-dim); }
.ld-sch-task.done .ld-icon { display: block; }
.ld-sch-days { flex: 1; min-width: 0; overflow-x: auto; }
.ld-sch-days svg { display: block; font-family: var(--ld-sans); }
.ld-sch-days .off { fill: var(--ld-ink); fill-opacity: 0.05; }
.ld-sch-days line { stroke: var(--ld-ink); stroke-width: 1; shape-rendering: crispEdges; }
.ld-sch-days .month { stroke-opacity: 0.16; } .ld-sch-days .week { stroke-opacity: 0.1; } .ld-sch-days .day { stroke-opacity: 0.05; }
.ld-sch-days .top { stroke: var(--ld-line); } .ld-sch-days .row { stroke: var(--ld-line); stroke-opacity: 0.6; }
.ld-sch-days .num { font-size: 11px; fill: var(--ld-dim); } .ld-sch-days .rest { fill: var(--ld-faint); }
.ld-sch-days .name { font-size: 12px; font-weight: 500; fill: var(--ld-ink); }
.ld-sch-days .today line { stroke-opacity: 0.6; }
.ld-sch-days .today rect { fill: var(--ld-ink); }
.ld-sch-days .today text { font-size: 10.5px; font-weight: 600; fill: var(--ld-bg); }
.ld-sch-days .link { fill: none; stroke: var(--ld-dim); stroke-opacity: 0.9; stroke-width: 1.2; }
.ld-sch-days .head { fill: var(--ld-dim); fill-opacity: 0.9; }
.ld-sch-days .bar { --hue: var(--ld-accent); }
.ld-sch-days .bar.done { --hue: var(--ld-string); }
.ld-sch-days .bar rect { fill: var(--hue); fill-opacity: 0.17; stroke: var(--hue); stroke-opacity: 0.9; }
.ld-sch-days .bar:hover rect { fill-opacity: 0.32; }
.ld-sch-days .tick { display: none; fill: none; stroke: var(--hue); stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.ld-sch-days .bar.done .tick { display: inline; }
.ld-sch-days .days { font-size: 10.5px; font-weight: 500; fill: var(--hue); }
.ld-sch-days .bar.done .days { transform: translateX(12px); }
.ld-sch-days .bar.done .days.tight { display: none; }
"""

const CSS_DAY = raw"""
.ladder-day .ld-day-box { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding: 9px 12px; border: 1px solid var(--ld-line); border-radius: 8px; background: var(--ld-surface); }
.ladder-day input[type="range"] { flex: 1; min-width: 140px; accent-color: var(--ld-accent); }
.ladder-day .ld-day-lbl { font-weight: 600; min-width: 150px; }
"""

const CSS_TIMELOG = raw"""
.ladder-timelog .ld-tl-clock { font-family: var(--ld-mono); font-weight: 600; color: var(--ld-accent); min-width: 68px; text-align: right; }
.ladder-timelog table { margin-top: 0; border-radius: 0 0 8px 8px; }
.ladder-timelog .num { text-align: right; }
.ladder-timelog caption { text-align: left; font-weight: 600; padding: 8px 10px; }
.ladder-timelog .ld-tl-done { color: var(--ld-accent); }
.ladder-timelog .ld-tl-when { color: var(--ld-dim); font-weight: 400; margin-left: 12px; }
"""

# --- JavaScript modules ------------------------------------------------------------------

const JS_FORMULA = raw"""
window.LadderFormula = (() => {
  const normId = s => String(s || "").trim().toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "");
  const colIdx = letters => { let n = 0; for (const ch of letters.toUpperCase()) n = n * 26 + (ch.charCodeAt(0) - 64); return n; };
  const parseUnitNum = s => {
    const t = String(s ?? "").trim();
    if (!t) return null;
    const mCur = t.match(/^([-+]?)\$([0-9,]+(?:\.[0-9]*)?|\.[0-9]+)$/);
    if (mCur) { const n = parseFloat(mCur[2].replace(/,/g, "")); return { v: mCur[1] === "-" ? -n : n, prefix: "$", unit: "" }; }
    const mPct = t.match(/^([-+]?(?:[0-9,]+(?:\.[0-9]*)?|\.[0-9]+))%$/);
    if (mPct) { return { v: parseFloat(mPct[1].replace(/,/g, "")) / 100, prefix: "", unit: "%" }; }
    const mUnit = t.match(/^([-+]?(?:[0-9,]+(?:\.[0-9]*)?|\.[0-9]+))\s*([a-zA-Z°µ²³][a-zA-Z0-9°µ²³⁻¹\/^*·]*)?$/);
    if (mUnit) {
      const n = parseFloat(mUnit[1].replace(/,/g, ""));
      if (!Number.isNaN(n)) return { v: n, prefix: "", unit: mUnit[2] || "" };
    }
    return null;
  };
  const fmt = (val, hint) => {
    if (val === null || val === undefined) return "";
    if (typeof val === "string") return val;
    if (typeof val === "boolean") return val ? "true" : "false";
    if (typeof val === "object" && "v" in val) {
      const n = val.v;
      if (!Number.isFinite(n)) return String(n);
      if (val.unit === "%") return (Math.round(n * 10000) / 100) + "%";
      const s = Number.isInteger(n) ? n.toLocaleString() : (Math.abs(n) >= 1000 ? n.toLocaleString(undefined, { maximumFractionDigits: 2 }) : String(Math.round(n * 10000) / 10000));
      if (val.prefix) return (n < 0 ? "-" + val.prefix + s.replace(/^-/, "") : val.prefix + s);
      return val.unit ? s + val.unit : s;
    }
    if (typeof val === "number") return fmt({ v: val, prefix: hint?.prefix || "", unit: hint?.unit || "" });
    return String(val);
  };
  const numVal = x => (x && typeof x === "object" && "v" in x) ? x.v : (typeof x === "number" ? x : NaN);
  const unitOf = x => (x && typeof x === "object") ? { prefix: x.prefix || "", unit: x.unit || "" } : { prefix: "", unit: "" };
  const combineUnit = (op, a, b) => {
    const ua = unitOf(a), ub = unitOf(b);
    if (op === "+" || op === "-") return ua.unit || ua.prefix ? ua : ub;
    if (op === "*") {
      if (ua.prefix && !ub.prefix) return { prefix: ua.prefix, unit: ub.unit };
      if (ub.prefix && !ua.prefix) return { prefix: ub.prefix, unit: ua.unit };
      if (ua.unit && ub.unit && ua.unit === ub.unit) return { prefix: "", unit: ua.unit + "²" };
      return { prefix: "", unit: ua.unit || ub.unit };
    }
    if (op === "/") {
      if (ua.unit && ub.unit && ua.unit === ub.unit) return { prefix: ua.prefix, unit: "" };
      return ua;
    }
    return ua;
  };
  const tokenize = (expr, varNames) => {
    // Replace multi-word variable names longest-first when followed by non-ident boundary
    let src = String(expr || "").trim();
    if (src.startsWith("=")) src = src.slice(1).trim();
    const sorted = (varNames || []).slice().filter(v => v.includes(" ")).sort((a, b) => b.length - a.length);
    for (const vn of sorted) {
      const id = normId(vn);
      const re = new RegExp("(?<![a-zA-Z0-9_])" + vn.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "(?![a-zA-Z0-9_])", "gi");
      src = src.replace(re, id);
    }
    const toks = []; let i = 0;
    while (i < src.length) {
      const c = src[i];
      if (/\s/.test(c)) { i++; continue; }
      if (c === '"' || c === "'") {
        let j = i + 1, out = "";
        while (j < src.length && src[j] !== c) { if (src[j] === "\x5c" && j + 1 < src.length) { out += src[j+1]; j += 2; } else { out += src[j++]; } }
        toks.push({ t: "str", v: out }); i = j + 1; continue;
      }
      if (c === "$" && /[0-9.]/.test(src[i+1] || "")) {
        let j = i + 1; while (j < src.length && /[0-9.,]/.test(src[j])) j++;
        toks.push({ t: "num", v: { v: parseFloat(src.slice(i + 1, j).replace(/,/g, "")), prefix: "$", unit: "" } }); i = j; continue;
      }
      if (/[0-9]/.test(c) || (c === "." && /[0-9]/.test(src[i+1] || ""))) {
        let j = i;
        while (j < src.length && /[0-9_]/.test(src[j])) j++;
        if (src[j] === "." && /[0-9]/.test(src[j+1] || "")) { j++; while (j < src.length && /[0-9_]/.test(src[j])) j++; }
        if ((src[j] === "e" || src[j] === "E") && /[0-9+-]/.test(src[j+1] || "")) {
          j++; if (src[j] === "+" || src[j] === "-") j++; while (j < src.length && /[0-9]/.test(src[j])) j++;
        }
        let n = parseFloat(src.slice(i, j).replace(/_/g, ""));
        let unit = "";
        if (src[j] === "%") { n /= 100; unit = "%"; j++; }
        else if (/[a-zA-Z°µ]/.test(src[j] || "")) {
          let u = j; while (u < src.length && /[a-zA-Z0-9°µ²³]/.test(src[u])) u++;
          const cand = src.slice(j, u);
          // Treat as unit unless followed by ( or it's an operator keyword like 'in'
          if (src[u] !== "(" && cand !== "in") { unit = cand; j = u; }
        }
        toks.push({ t: "num", v: { v: n, prefix: "", unit } }); i = j; continue;
      }
      if (/[a-zA-Z_]/.test(c)) {
        let j = i; while (j < src.length && /[a-zA-Z0-9_]/.test(src[j])) j++;
        toks.push({ t: "id", v: src.slice(i, j) }); i = j; continue;
      }
      const two = src.slice(i, i + 2);
      if (["==", "!=", "<=", ">=", "&&", "||", "**"].includes(two)) { toks.push({ t: "op", v: two }); i += 2; continue; }
      if ("+-*/^%()?:,<>!:".includes(c)) { toks.push({ t: "op", v: c }); i++; continue; }
      i++;
    }
    return toks;
  };
  const evalExpr = (expr, ctx = {}) => {
    const vars = ctx.vars || {};
    const cell = ctx.cell || null;
    const range = ctx.range || null;
    const toks = tokenize(expr, ctx.varNames || Object.keys(vars));
    if (!toks.length) return { v: "", ok: true };
    let pos = 0;
    const peek = () => toks[pos];
    const next = () => toks[pos++];
    const matchOp = op => peek()?.t === "op" && peek().v === op ? (pos++, true) : false;
    const flattenNums = args => {
      const out = [];
      const add = x => {
        if (Array.isArray(x)) x.forEach(add);
        else { const n = numVal(x); if (Number.isFinite(n)) out.push(x && typeof x === "object" ? x : { v: n, prefix: "", unit: "" }); }
      };
      args.forEach(add);
      return out;
    };
    const FNS = {
      sum: args => { const xs = flattenNums(args); if (!xs.length) return { v: 0, prefix: "", unit: "" }; return { v: xs.reduce((a, b) => a + b.v, 0), ...unitOf(xs[0]) }; },
      mean: args => { const xs = flattenNums(args); if (!xs.length) return { v: 0, prefix: "", unit: "" }; return { v: xs.reduce((a, b) => a + b.v, 0) / xs.length, ...unitOf(xs[0]) }; },
      average: args => FNS.mean(args), avg: args => FNS.mean(args),
      min: args => { const xs = flattenNums(args); if (!xs.length) return { v: 0, prefix: "", unit: "" }; return xs.reduce((a, b) => b.v < a.v ? b : a); },
      max: args => { const xs = flattenNums(args); if (!xs.length) return { v: 0, prefix: "", unit: "" }; return xs.reduce((a, b) => b.v > a.v ? b : a); },
      count: args => ({ v: flattenNums(args).length, prefix: "", unit: "" }),
      round: args => { const a = numVal(args[0]), d = args[1] !== undefined ? numVal(args[1]) : 0, p = Math.pow(10, d); return { v: Math.round(a * p) / p, ...unitOf(args[0]) }; },
      floor: args => ({ v: Math.floor(numVal(args[0])), ...unitOf(args[0]) }),
      ceil: args => ({ v: Math.ceil(numVal(args[0])), ...unitOf(args[0]) }),
      abs: args => ({ v: Math.abs(numVal(args[0])), ...unitOf(args[0]) }),
      sqrt: args => ({ v: Math.sqrt(numVal(args[0])), prefix: "", unit: "" }),
      log: args => ({ v: Math.log(numVal(args[0])), prefix: "", unit: "" }),
      log10: args => ({ v: Math.log10(numVal(args[0])), prefix: "", unit: "" }),
      exp: args => ({ v: Math.exp(numVal(args[0])), prefix: "", unit: "" }),
      pow: args => ({ v: Math.pow(numVal(args[0]), numVal(args[1])), prefix: "", unit: "" }),
      sin: args => ({ v: Math.sin(numVal(args[0])), prefix: "", unit: "" }),
      cos: args => ({ v: Math.cos(numVal(args[0])), prefix: "", unit: "" }),
      tan: args => ({ v: Math.tan(numVal(args[0])), prefix: "", unit: "" }),
      clamp: args => ({ v: Math.min(Math.max(numVal(args[0]), numVal(args[1])), numVal(args[2])), ...unitOf(args[0]) }),
      mod: args => ({ v: ((numVal(args[0]) % numVal(args[1])) + numVal(args[1])) % numVal(args[1]), ...unitOf(args[0]) }),
      if: args => numVal(args[0]) ? args[1] : args[2],
    };
    const parseTernary = () => {
      let c = parseOr();
      if (matchOp("?")) { const a = parseTernary(); matchOp(":"); const b = parseTernary(); return numVal(c) ? a : b; }
      return c;
    };
    const parseOr = () => { let l = parseAnd(); while (matchOp("||")) { const r = parseAnd(); l = numVal(l) ? l : r; } return l; };
    const parseAnd = () => { let l = parseCmp(); while (matchOp("&&")) { const r = parseCmp(); l = numVal(l) ? r : l; } return l; };
    const parseCmp = () => {
      let l = parseAdd();
      while (peek()?.t === "op" && ["==", "!=", "<", "<=", ">", ">="].includes(peek().v)) {
        const op = next().v, r = parseAdd(), a = numVal(l), b = numVal(r);
        l = { v: (op === "==" ? a === b : op === "!=" ? a !== b : op === "<" ? a < b : op === "<=" ? a <= b : op === ">" ? a > b : a >= b) ? 1 : 0, prefix: "", unit: "" };
      }
      return l;
    };
    const parseAdd = () => {
      let l = parseMul();
      while (peek()?.t === "op" && (peek().v === "+" || peek().v === "-")) {
        const op = next().v, r = parseMul();
        l = { v: op === "+" ? numVal(l) + numVal(r) : numVal(l) - numVal(r), ...combineUnit(op, l, r) };
      }
      return l;
    };
    const parseMul = () => {
      let l = parsePow();
      while (peek()?.t === "op" && ["*", "/", "%"].includes(peek().v)) {
        const op = next().v, r = parsePow();
        const a = numVal(l), b = numVal(r);
        l = { v: op === "*" ? a * b : op === "/" ? a / b : a % b, ...combineUnit(op, l, r) };
      }
      return l;
    };
    const parsePow = () => {
      let l = parseUnary();
      if (peek()?.t === "op" && (peek().v === "^" || peek().v === "**")) {
        next(); const r = parsePow();
        l = { v: Math.pow(numVal(l), numVal(r)), prefix: "", unit: "" };
      }
      return l;
    };
    const parseUnary = () => {
      if (matchOp("-")) { const x = parseUnary(); return { v: -numVal(x), ...unitOf(x) }; }
      if (matchOp("+")) return parseUnary();
      if (matchOp("!")) { const x = parseUnary(); return { v: numVal(x) ? 0 : 1, prefix: "", unit: "" }; }
      return parsePrimary();
    };
    const parsePrimary = () => {
      const tk = peek();
      if (!tk) throw new Error("Unexpected end");
      if (tk.t === "num") { next(); return tk.v; }
      if (tk.t === "str") { next(); return tk.v; }
      if (matchOp("(")) { const x = parseTernary(); matchOp(")"); return x; }
      if (tk.t === "id") {
        next();
        const name = tk.v, low = name.toLowerCase();
        if (matchOp("(")) {
          const args = [];
          if (!matchOp(")")) {
            do { args.push(parseTernary()); } while (matchOp(","));
            matchOp(")");
          }
          const fn = FNS[low];
          if (!fn) throw new Error("Unknown function " + name);
          return fn(args);
        }
        // Cell range A1:B4
        if (range && /^[A-Za-z]{1,2}[1-9][0-9]*$/.test(name) && matchOp(":")) {
          const end = next();
          if (end?.t === "id" && /^[A-Za-z]{1,2}[1-9][0-9]*$/.test(end.v)) return range(name, end.v);
        }
        if (low === "pi") return { v: Math.PI, prefix: "", unit: "" };
        if (low === "e" && !cell) return { v: Math.E, prefix: "", unit: "" };
        if (low === "true") return { v: 1, prefix: "", unit: "" };
        if (low === "false") return { v: 0, prefix: "", unit: "" };
        const id = normId(name);
        if (id in vars) return vars[id];
        if (cell && /^[A-Za-z]{1,2}[1-9][0-9]*$/.test(name)) return cell(name);
        throw new Error("Unknown name " + name);
      }
      throw new Error("Unexpected token " + tk.v);
    };
    try {
      const out = parseTernary();
      return { v: out, text: fmt(out), ok: true };
    } catch (err) {
      return { v: NaN, text: String(err.message || err), ok: false };
    }
  };
  return { normId, colIdx, parseUnitNum, fmt, numVal, evalExpr };
})();
"""

const JS_SPREADSHEET = raw"""
(() => {
  const L = window.Ladder, F = window.LadderFormula;
  L.register("spreadsheet", (el, data) => {
    if (!data || !Array.isArray(data.cells)) return;
    const raw = data.cells.map(r => r.slice());
    const nRows = raw.length, nCols = Math.max(1, ...raw.map(r => r.length));
    const colName = c => { let s = "", n = c; while (n > 0) { s = String.fromCharCode(65 + ((n - 1) % 26)) + s; n = Math.floor((n - 1) / 26); } return s; };
    const tableName = data.table || el.id;
    let sel = { r: 0, c: 0 };
    el.innerHTML = "";
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const refLbl = document.createElement("strong"); refLbl.textContent = "A1";
    const fx = document.createElement("input"); fx.className = "ladder-input ld-ss-fx"; fx.placeholder = "Cell value or =formula";
    bar.append(refLbl, fx);
    const wrap = document.createElement("div"); wrap.className = "ld-ss-wrap";
    const tbl = document.createElement("table");
    const thead = document.createElement("thead");
    const htr = document.createElement("tr");
    const corner = document.createElement("th"); corner.className = "ld-ss-rn"; htr.appendChild(corner);
    for (let c = 1; c <= nCols; c++) { const th = document.createElement("th"); th.textContent = colName(c); htr.appendChild(th); }
    thead.appendChild(htr); tbl.appendChild(thead);
    const tbody = document.createElement("tbody");
    const cellEls = [];
    for (let r = 0; r < nRows; r++) {
      const tr = document.createElement("tr");
      const rth = document.createElement("th"); rth.className = "ld-ss-rn"; rth.textContent = String(r + 1); tr.appendChild(rth);
      const rowEls = [];
      for (let c = 0; c < nCols; c++) {
        const td = document.createElement("td");
        const inp = document.createElement("input"); inp.className = "ld-ss-cell"; inp.type = "text";
        td.appendChild(inp); tr.appendChild(td); rowEls.push({ td, inp });
        inp.addEventListener("focus", () => {
          sel = { r, c };
          el.querySelectorAll("td.sel").forEach(x => x.classList.remove("sel"));
          td.classList.add("sel");
          refLbl.textContent = colName(c + 1) + (r + 1);
          inp.value = raw[r][c] || "";
          fx.value = raw[r][c] || "";
        });
        inp.addEventListener("input", () => { raw[r][c] = inp.value; fx.value = inp.value; recalc(); });
        inp.addEventListener("blur", () => { raw[r][c] = inp.value; recalc(); });
        inp.addEventListener("keydown", ev => {
          if (ev.key === "Enter") { ev.preventDefault(); raw[r][c] = inp.value; recalc(); const nr = Math.min(nRows - 1, r + 1); cellEls[nr][c].inp.focus(); }
          else if (ev.key === "Escape") { inp.blur(); }
        });
      }
      tbody.appendChild(tr); cellEls.push(rowEls);
    }
    fx.addEventListener("input", () => { raw[sel.r][sel.c] = fx.value; cellEls[sel.r][sel.c].inp.value = fx.value; });
    fx.addEventListener("keydown", ev => { if (ev.key === "Enter") { recalc(); cellEls[sel.r][sel.c].inp.focus(); } });
    tbl.appendChild(tbody); wrap.appendChild(tbl); el.append(bar, wrap);
    const recalc = () => {
      const memo = new Map(), visiting = new Set();
      const evalCell = (r, c) => {
        const key = r + "," + c;
        if (memo.has(key)) return memo.get(key);
        if (visiting.has(key)) return { v: NaN, text: "#CYCLE", ok: false };
        visiting.add(key);
        const s = String((raw[r] && raw[r][c]) || "").trim();
        let out;
        if (!s) out = { v: "", text: "", ok: true };
        else if (s.startsWith("=")) {
          out = F.evalExpr(s, {
            cell: ref => {
              const m = ref.match(/^([A-Za-z]{1,2})([1-9][0-9]*)$/);
              if (!m) return { v: NaN, prefix: "", unit: "" };
              const rr = parseInt(m[2], 10) - 1, cc = F.colIdx(m[1]) - 1;
              if (rr < 0 || rr >= nRows || cc < 0 || cc >= nCols) return { v: NaN, prefix: "", unit: "" };
              return evalCell(rr, cc).v;
            },
            range: (a, b) => {
              const m1 = a.match(/^([A-Za-z]{1,2})([1-9][0-9]*)$/), m2 = b.match(/^([A-Za-z]{1,2})([1-9][0-9]*)$/);
              if (!m1 || !m2) return [];
              const r1 = Math.min(parseInt(m1[2], 10), parseInt(m2[2], 10)) - 1, r2 = Math.max(parseInt(m1[2], 10), parseInt(m2[2], 10)) - 1;
              const c1 = Math.min(F.colIdx(m1[1]), F.colIdx(m2[1])) - 1, c2 = Math.max(F.colIdx(m1[1]), F.colIdx(m2[1])) - 1;
              const vals = [];
              for (let rr = r1; rr <= r2; rr++) for (let cc = c1; cc <= c2; cc++) {
                if (rr >= 0 && rr < nRows && cc >= 0 && cc < nCols) vals.push(evalCell(rr, cc).v);
              }
              return vals;
            }
          });
        } else {
          const p = F.parseUnitNum(s);
          out = p ? { v: p, text: s, ok: true } : { v: s, text: s, ok: true };
        }
        visiting.delete(key); memo.set(key, out); return out;
      };
      const outRows = [];
      for (let r = 0; r < nRows; r++) {
        const rowVals = [];
        for (let c = 0; c < nCols; c++) {
          const res = evalCell(r, c), ce = cellEls[r][c];
          const focused = document.activeElement === ce.inp;
          if (!focused) ce.inp.value = res.ok ? res.text : ((data.shown && data.shown[r] && data.shown[r][c]) || res.text);
          ce.td.classList.toggle("err", !res.ok && !(data.shown && data.shown[r] && data.shown[r][c]));
          ce.td.classList.toggle("num", res.ok && typeof res.v === "object" && Number.isFinite(res.v.v));
          rowVals.push(ce.inp.value);
        }
        outRows.push(rowVals);
      }
      L.setTable(tableName, outRows, el);
    };
    recalc();
  });
})();
"""

# The table stays as the page drew it. A click on a heading puts its rows in that column's order, a second click
# turns the order round, and a third puts the rows back. A form on the page can add a row to it.
const JS_TABLE = raw"""
(() => {
  const L = window.Ladder;
  const num = s => { const t = String(s || "").replace(/[\$,%\s]/g, ""); return /^[-+]?(?:\d+\.?\d*|\.\d+)$/.test(t) ? parseFloat(t) : NaN; };
  const cells = tr => Array.from(tr.children).map(td => td.textContent.trim());
  L.register("table", el => {
    const tbl = el.querySelector("table");
    if (!tbl) return;
    const name = el.dataset.name || el.id;
    const heads = Array.from(tbl.querySelectorAll("thead th"));
    const tbody = tbl.querySelector("tbody");
    const first = Array.from(tbody.children);   // the rows in the order that the page has them
    let col = -1, dir = 0;
    heads.forEach((th, c) => th.addEventListener("click", () => {
      if (col === c) dir = dir === 1 ? -1 : 0; else { col = c; dir = 1; }
      if (dir === 0) col = -1;
      heads.forEach((h, k) => { h.classList.toggle("asc", k === col && dir === 1); h.classList.toggle("desc", k === col && dir === -1); });
      const rows = first.slice();
      if (dir !== 0) rows.sort((a, b) => {
        const x = (a.children[c] || {}).textContent || "", y = (b.children[c] || {}).textContent || "";
        const p = num(x), q = num(y);
        return (Number.isNaN(p) || Number.isNaN(q) ? x.localeCompare(y, undefined, { numeric: true, sensitivity: "base" }) : p - q) * dir;
      });
      rows.forEach(r => tbody.appendChild(r));
    }));
    first.forEach(tr => {
      tr.addEventListener("mouseenter", () => tr.dataset.markKey && L.setHover(tr.dataset.markKey, el));
      tr.addEventListener("mouseleave", () => L.setHover(null, el));
    });
    L.setTable(name, [heads.map(th => th.textContent.trim())].concat(first.map(cells)), el);
    L.on("table", ev => {
      if (ev.source === el || ev.key !== L.norm(name) || !ev.appended) return;
      const tr = document.createElement("tr");
      ev.appended.forEach((cell, c) => { const td = document.createElement("td"); td.textContent = String(cell ?? ""); if (heads[c] && heads[c].classList.contains("num")) td.className = "num"; tr.appendChild(td); });
      tbody.appendChild(tr); first.push(tr);
    });
  });
})();
"""

const JS_FORM = raw"""
(() => {
  const L = window.Ladder;
  L.register("form", (el, data) => {
    const form = el.querySelector("form");
    if (!form || !data) return;
    const msg = el.querySelector(".ld-form-msg");
    form.addEventListener("submit", ev => {
      ev.preventDefault();
      const row = (data.fields || []).map((f, i) => {
        const inp = form.elements["f" + i];
        if (!inp) return "";
        if (f.kind === "tick") return inp.checked ? (f.yes || "yes") : (f.no || "no");
        let val = String(inp.value || "").trim();
        if (val && f.kind === "number") {
          if (f.before && !val.startsWith(f.before)) val = f.before + val;
          if (f.after && !val.endsWith(f.after)) val = val + f.after;
        }
        return val;
      });
      if (row.every(x => !x)) { if (msg) msg.textContent = "Fill in at least one field first."; return; }
      const ok = L.appendRow(data.target, row, el);
      form.reset();
      if (msg) msg.textContent = ok ? ("Added row to " + data.target + ".") : ("Recorded row (target table not on page).");
      L.toast("Added row to " + (data.target || "table"));
    });
  });
})();
"""

const JS_SAVE = raw"""
(() => {
  const L = window.Ladder;
  L.register("save", (el, data) => {
    const btn = el.querySelector(".ld-save-btn");
    if (!btn || !data) return;
    btn.addEventListener("click", () => {
      const live = data.source ? L.getTable(data.source) : null;
      const rows = (live && Array.isArray(live.rows) && live.rows.length) ? live.rows : (data.rows || []);
      const fname = data.filename || "data.csv";
      const isJson = fname.toLowerCase().endsWith(".json");
      if (isJson) {
        const heads = rows[0] || [];
        const objs = rows.slice(1).map(r => { const o = {}; heads.forEach((h, i) => o[h || ("col" + (i + 1))] = r[i] ?? ""); return o; });
        L.download(fname, JSON.stringify(objs, null, 2) + "\n", "application/json;charset=utf-8");
      } else {
        const escCsv = v => { const s = String(v ?? ""); return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; };
        const text = rows.map(r => r.map(escCsv).join(",")).join("\n") + "\n";
        L.download(fname, text, "text/csv;charset=utf-8");
      }
      L.toast("Downloaded " + fname);
    });
  });
})();
"""

const JS_SPARKLINE = raw"""
(() => {
  const L = window.Ladder;
  L.register("sparkline", (el, data) => {
    if (!data || !Array.isArray(data.values)) return;
    const svg = el.querySelector("svg"); if (!svg) return;
    const vals = data.values, labels = data.labels || vals.map((_, i) => String(i + 1));
    const xs = data.xs || [], ys = data.ys || [];
    const dot = svg.querySelector(".ld-spark-hover");
    const fmt = v => (data.before || "") + (Number.isInteger(v) ? v : Math.round(v * 100) / 100) + (data.after || "");
    const showAt = idx => {
      if (!dot) return;
      if (idx >= 0 && idx < xs.length && xs[idx] !== null) {
        dot.setAttribute("cx", xs[idx]); dot.setAttribute("cy", ys[idx]); dot.style.display = "";
      } else dot.style.display = "none";
    };
    el.addEventListener("mousemove", ev => {
      const r = svg.getBoundingClientRect();
      const mx = (ev.clientX - r.left) / Math.max(1, r.width) * (data.w || 68);
      let best = -1, bestD = Infinity;
      xs.forEach((x, i) => { if (x === null) return; const d = Math.abs(x - mx); if (d < bestD) { bestD = d; best = i; } });
      showAt(best);
      if (best >= 0) {
        L.tip("<strong>" + L.esc(labels[best]) + "</strong>: " + L.esc(fmt(vals[best])), ev.clientX, ev.clientY);
        L.setHover(labels[best], el);
      }
    });
    el.addEventListener("mouseleave", () => { showAt(-1); L.hideTip(); L.setHover(null, el); });
    L.on("hover", ev => {
      if (ev.source === el) return;
      if (!ev.key) { showAt(-1); return; }
      const idx = labels.findIndex(l => L.norm(l) === ev.key);
      showAt(idx);
    });
  });
})();
"""

const JS_BOARD = raw"""
(() => {
  const L = window.Ladder;
  L.register("board", (el, data) => {
    if (!data || !Array.isArray(data.columns)) return;
    const cols = data.columns.slice();
    const cards = (data.cards || []).map(c => Object.assign({}, c));
    const wrap = document.createElement("div"); wrap.className = "ld-board-cols";
    el.querySelectorAll("table").forEach(t => t.classList.add("ld-fallback"));
    el.appendChild(wrap);
    let dragId = null;

    const render = () => {
      wrap.innerHTML = "";
      cols.forEach((colName, ci) => {
        const colEl = document.createElement("div"); colEl.className = "ld-col";
        const inCol = cards.filter(c => c.col === ci);
        colEl.innerHTML = '<div class="ld-col-head"><span>' + L.esc(colName) + '</span><span>' + inCol.length + "</span></div>";
        colEl.addEventListener("dragover", ev => { ev.preventDefault(); colEl.classList.add("over"); });
        colEl.addEventListener("dragleave", () => colEl.classList.remove("over"));
        colEl.addEventListener("drop", ev => {
          ev.preventDefault(); colEl.classList.remove("over");
          const card = cards.find(c => c.id === dragId); if (!card) return;
          card.col = ci;
          const isDone = ci === cols.length - 1;
          card.done = isDone;
          L.setTodo(card.name, { done: isDone, col: ci }, el);
          render();
        });
        inCol.forEach(card => {
          const cEl = document.createElement("div");
          cEl.className = "ld-card" + (card.done ? " done" : "");
          cEl.draggable = true; cEl.dataset.markKey = card.name;
          const cb = document.createElement("input"); cb.type = "checkbox"; cb.checked = !!card.done;
          cb.addEventListener("change", () => {
            card.done = cb.checked;
            card.col = cb.checked ? cols.length - 1 : Math.min(card.col, Math.max(0, cols.length - 2));
            L.setTodo(card.name, { done: card.done, col: card.col }, el);
            render();
          });
          const sp = document.createElement("span"); sp.textContent = card.name;
          cEl.append(cb, sp);
          cEl.addEventListener("dragstart", () => { dragId = card.id; });
          cEl.addEventListener("mouseenter", () => L.setHover(card.name, el));
          cEl.addEventListener("mouseleave", () => L.setHover(null, el));
          colEl.appendChild(cEl);
        });
        wrap.appendChild(colEl);
      });
    };
    L.on("todo", ev => {
      if (ev.source === el) return;
      let changed = false;
      cards.forEach(c => {
        if (L.norm(c.name) !== ev.key) return;
        if (typeof ev.state.done === "boolean" && c.done !== ev.state.done) {
          c.done = ev.state.done;
          c.col = c.done ? cols.length - 1 : Math.min(c.col, Math.max(0, cols.length - 2));
          changed = true;
        }
      });
      if (changed) render();
    });
    render();
  });
})();
"""

const JS_CALENDAR = raw"""
(() => {
  const L = window.Ladder;
  const MONTHS = ["January","February","March","April","May","June","July","August","September","October","November","December"];
  const DAYS = ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"];
  const iso = d => d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
  L.register("calendar", (el, data) => {
    if (!data) return;
    let year = data.year || new Date().getFullYear(), month = (data.month || (new Date().getMonth() + 1)) - 1;
    const items = (data.items || []).map(x => Object.assign({}, x));
    let activeDay = null;
    el.querySelectorAll("table").forEach(t => t.classList.add("ld-fallback"));

    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const prev = document.createElement("button"); prev.className = "ladder-btn"; prev.type = "button"; prev.textContent = "‹";
    const title = document.createElement("strong"); title.style.color = "var(--ld-ink)"; title.style.minWidth = "130px"; title.style.textAlign = "center";
    const next = document.createElement("button"); next.className = "ladder-btn"; next.type = "button"; next.textContent = "›";
    const todayBtn = document.createElement("button"); todayBtn.className = "ladder-btn"; todayBtn.type = "button"; todayBtn.textContent = "Today"; todayBtn.style.marginLeft = "auto";
    bar.append(prev, title, next, todayBtn);
    const tbl = document.createElement("table"); tbl.className = "ld-cal-grid";
    el.append(bar, tbl);

    const render = () => {
      title.textContent = MONTHS[month] + " " + year;
      const first = new Date(year, month, 1);
      const startOff = (first.getDay() + 6) % 7; // Mon=0
      const start = new Date(year, month, 1 - startOff);
      const todayIso = iso(new Date());
      const byDay = Object.create(null);
      items.forEach(it => { (byDay[it.day] ||= []).push(it); });
      let html = "<thead><tr>" + DAYS.map(d => "<th>" + d + "</th>").join("") + "</tr></thead><tbody>";
      const cur = new Date(start);
      for (let w = 0; w < 6; w++) {
        html += "<tr>";
        for (let wd = 0; wd < 7; wd++) {
          const k = iso(cur);
          const out = cur.getMonth() !== month ? " out" : "";
          const tdCls = (k === todayIso ? " today" : "") + (k === activeDay ? " picked" : "") + out;
          html += '<td class="' + tdCls.trim() + '" data-day="' + k + '"><div class="ld-cal-num">' + cur.getDate() + "</div>";
          (byDay[k] || []).forEach(it => {
            html += '<span class="ld-cal-item' + (it.done ? " done" : "") + '" data-idx="' + items.indexOf(it) + '" data-mark-key="' + L.esc(it.key || it.words) + '">' + (it.done ? "✓ " : "") + L.esc(it.words) + "</span>";
          });
          html += "</td>";
          cur.setDate(cur.getDate() + 1);
        }
        html += "</tr>";
      }
      tbl.innerHTML = html + "</tbody>";
      tbl.querySelectorAll(".ld-cal-item").forEach(sp => {
        const it = items[parseInt(sp.dataset.idx, 10)];
        sp.addEventListener("click", () => {
          it.done = !it.done;
          L.setTodo(it.key || it.words, { done: it.done }, el);
          render();
        });
        sp.addEventListener("mouseenter", ev => { L.tip(L.esc(it.words), ev.clientX, ev.clientY); L.setHover(it.key || it.words, el); });
        sp.addEventListener("mouseleave", () => { L.hideTip(); L.setHover(null, el); });
      });
    };
    prev.addEventListener("click", () => { month--; if (month < 0) { month = 11; year--; } render(); });
    next.addEventListener("click", () => { month++; if (month > 11) { month = 0; year++; } render(); });
    todayBtn.addEventListener("click", () => { const n = new Date(); year = n.getFullYear(); month = n.getMonth(); render(); });
    L.on("todo", ev => {
      if (ev.source === el) return;
      let ch = false;
      items.forEach(it => {
        if (L.norm(it.key || it.words) === ev.key && typeof ev.state.done === "boolean" && it.done !== ev.state.done) { it.done = ev.state.done; ch = true; }
      });
      if (ch) render();
    });
    L.on("day", ev => {
      if (!ev.day) return;
      activeDay = ev.day;
      const p = ev.day.split("-");
      if (p.length === 3) { year = parseInt(p[0], 10); month = parseInt(p[1], 10) - 1; }
      render();
    });
    render();
  });
})();
"""

# The schedule stays as the page drew it. A tick in a to-do box turns its task's bar, and "Today" moves to the day that it is.
const JS_SCHEDULE = raw"""
(() => {
  const L = window.Ladder;
  const days = s => { const p = s.split("-").map(Number); return Math.round(Date.UTC(p[0], p[1] - 1, p[2]) / 86400000); };
  const boot = () => document.querySelectorAll(".ld-schedule").forEach(el => {
    el.querySelectorAll(".ld-sch-days svg").forEach(svg => {
      const mark = svg.querySelector(".today[data-today]");
      if (!mark) return;
      const now = new Date(), today = Math.round(Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()) / 86400000);
      const by = (today - days(mark.dataset.today)) * parseFloat(svg.dataset.day);
      const x = (days(mark.dataset.today) - days(svg.dataset.zero) - parseFloat(svg.dataset.at) + 0.5) * parseFloat(svg.dataset.day) + by;
      if (by !== 0) { mark.setAttribute("transform", "translate(" + by + " 0)"); mark.setAttribute("display", x >= 0 && x <= svg.viewBox.baseVal.width ? "inline" : "none"); }
    });
    L.on("todo", ev => {
      if (typeof ev.state.done !== "boolean") return;
      el.querySelectorAll("[data-todo]").forEach(part => { if (L.norm(part.dataset.todo) === ev.key) part.classList.toggle("done", ev.state.done); });
    });
  });
  document.readyState === "loading" ? document.addEventListener("DOMContentLoaded", boot) : boot();
})();
"""

const JS_DAY = raw"""
(() => {
  const L = window.Ladder;
  const parseIso = s => { const p = s.split("-").map(Number); return new Date(p[0], p[1] - 1, p[2]); };
  const iso = d => d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
  L.register("day", (el, data) => {
    if (!data || !data.day) return;
    const base = parseIso(data.day);
    let offset = 0;
    const minOff = data.minOffset ?? -30, maxOff = data.maxOffset ?? 30;
    el.innerHTML = "";
    const box = document.createElement("div"); box.className = "ld-day-box";
    const prev = document.createElement("button"); prev.className = "ladder-btn"; prev.type = "button"; prev.textContent = "‹";
    const lbl = document.createElement("span"); lbl.className = "ld-day-lbl";
    const rng = document.createElement("input"); rng.type = "range"; rng.min = minOff; rng.max = maxOff; rng.value = 0;
    const next = document.createElement("button"); next.className = "ladder-btn"; next.type = "button"; next.textContent = "›";
    const today = document.createElement("button"); today.className = "ladder-btn"; today.type = "button"; today.textContent = "Today";
    box.append(prev, lbl, rng, next, today);
    el.appendChild(box);
    const update = () => {
      const d = new Date(base); d.setDate(d.getDate() + offset);
      rng.value = offset;
      lbl.textContent = d.toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "long", year: "numeric" });
      L.setDay(iso(d), el);
    };
    prev.addEventListener("click", () => { offset = Math.max(minOff, offset - 1); update(); });
    next.addEventListener("click", () => { offset = Math.min(maxOff, offset + 1); update(); });
    today.addEventListener("click", () => { offset = 0; update(); });
    rng.addEventListener("input", () => { offset = parseInt(rng.value, 10) || 0; update(); });
    update();
  });
})();
"""

const JS_TIMELOG = raw"""
(() => {
  const L = window.Ladder;
  const hhmm = d => String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");
  const fmtMin = m => { const h = Math.floor(m / 60), mm = Math.round(m % 60); return h > 0 ? (h + " h " + mm + " min") : (mm + " min"); };
  L.register("timelog", (el, data) => {
    // The summary of a task that's done has no clock
    if (!data || data.done) return;
    const stretches = (data.stretches || []).map(s => Object.assign({}, s));
    const named = !!data.named, noted = data.noted !== false, task = data.task || "";
    const tbl = el.querySelector("table"); if (!tbl) return;
    const bar = document.createElement("div"); bar.className = "ladder-bar";
    const inp = document.createElement("input"); inp.className = "ladder-input"; inp.placeholder = "Task name…"; inp.style.flex = "1";
    const clock = document.createElement("span"); clock.className = "ld-tl-clock"; clock.textContent = "00:00:00";
    const btn = document.createElement("button"); btn.className = "ladder-btn primary"; btn.type = "button"; btn.textContent = "Start";
    // A log that's for one task has no field for a task
    if (task) { inp.style.display = "none"; clock.style.marginLeft = "auto"; }
    bar.append(inp, clock, btn);
    el.insertBefore(bar, tbl);
    let running = null, timer = 0;

    const render = () => {
      const tbody = tbl.querySelector("tbody"), tfoot = tbl.querySelector("tfoot");
      if (!tbody || !tfoot) return;
      let lastDay = "";
      tbody.innerHTML = stretches.map(s => {
        const d = s.day === lastDay ? "" : s.day; lastDay = s.day;
        return "<tr><td>" + L.esc(d) + "</td>" + (named ? "<td>" + L.esc(s.who || "") + "</td>" : "") + "<td>" + L.esc(s.from) + "</td><td>" + L.esc(s.to) +
               "</td>" + (noted ? "<td>" + L.esc(s.task) + "</td>" : "") + '<td class="num">' + L.esc(fmtMin(s.minutes)) + "</td></tr>";
      }).join("");
      let total = 0;
      stretches.forEach(s => { total += s.minutes; });
      tfoot.innerHTML = '<tr><th colspan="' + (3 + (named ? 1 : 0) + (noted ? 1 : 0)) + '">Total</th><th class="num">' + L.esc(fmtMin(total)) + "</th></tr>";
    };
    const tick = () => {
      if (!running) return;
      const secs = Math.floor((Date.now() - running.started) / 1000);
      const h = Math.floor(secs / 3600), m = Math.floor((secs % 3600) / 60), s = secs % 60;
      clock.textContent = [h, m, s].map(n => String(n).padStart(2, "0")).join(":");
      running.row.minutes = Math.max(1, Math.round(secs / 60));
    };
    btn.addEventListener("click", () => {
      if (!running) {
        const now = new Date();
        const last = stretches[stretches.length - 1];
        const row = { day: now.toLocaleDateString(undefined, { day: "numeric", month: "short" }), who: last ? last.who || "" : "", from: hhmm(now), to: "now", minutes: 0, task: task ? "" : inp.value.trim() || "Work" };
        stretches.push(row);
        running = { started: Date.now(), row };
        btn.textContent = "Stop"; btn.classList.remove("primary");
        timer = setInterval(tick, 1000);
        render();
      } else {
        clearInterval(timer);
        const now = new Date();
        running.row.to = hhmm(now);
        running.row.minutes = Math.max(1, Math.round((Date.now() - running.started) / 60000));
        running = null; clock.textContent = "00:00:00";
        btn.textContent = "Start"; btn.classList.add("primary");
        render();
      }
    });
  });
})();
"""

const DATA_CSS = Dict{Symbol,String}(
  :sheet => CSS_SHEET,
  :spreadsheet => CSS_SPREADSHEET,
  :table => CSS_TABLE,
  :form => CSS_FORM,
  :save => CSS_SAVE,
  :sparkline => CSS_SPARKLINE,
  :chart => CSS_CHART,
  :board => CSS_BOARD,
  :calendar => CSS_CALENDAR,
  :schedule => CSS_SCHEDULE,
  :day => CSS_DAY,
  :timelog => CSS_TIMELOG,
)

const DATA_JS = Dict{Symbol,String}(
  :formula => JS_FORMULA,
  :spreadsheet => JS_SPREADSHEET,
  :table => JS_TABLE,
  :form => JS_FORM,
  :save => JS_SAVE,
  :sparkline => JS_SPARKLINE,
  :board => JS_BOARD,
  :calendar => JS_CALENDAR,
  :schedule => JS_SCHEDULE,
  :day => JS_DAY,
  :timelog => JS_TIMELOG,
)
